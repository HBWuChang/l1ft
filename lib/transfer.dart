import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:l1ft_core/l1ft_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import 'package:web/web.dart' as web;
import 'config.dart';

typedef Data = Map<String, dynamic>;
const uuid = Uuid();
@JS('l1ftTab')
external JSString? get stagingTab;
final tabId = stagingTab?.toDart ?? uuid.v4();

class Parcel {
  final TransferManifest manifest;
  final List<web.Blob> inputs;
  Parcel(this.manifest, this.inputs);
  factory Parcel.text(String text) {
    final blob = web.Blob([text.toJS].toJS);
    return Parcel(TransferManifest('text', [(name: 'text', size: blob.size)]), [
      blob,
    ]);
  }
  factory Parcel.files(List<web.File> files, {bool image = false}) {
    final manifest = TransferManifest(
      image && files.length == 1 ? 'image' : 'files',
      [for (final f in files) (name: f.name, size: f.size)],
    );
    return Parcel(manifest, files);
  }
}

Future<void> clearFolder(String folder) async {
  try {
    final root = await web.window.navigator.storage.getDirectory().toDart;
    await root
        .removeEntry(folder, web.FileSystemRemoveOptions(recursive: true))
        .toDart;
  } catch (_) {
    /* Memory-backed transfers do not create a directory. */
  }
}

class Receipt {
  final String folder;
  final TransferManifest manifest;
  final List<web.Blob> files;
  final String? text;
  Receipt(this.folder, this.manifest, this.files, this.text);
  void download(int i) {
    final url = web.URL.createObjectURL(files[i]);
    web.HTMLAnchorElement()
      ..href = url
      ..download = manifest.entries[i].name
      ..click();
    Timer(const Duration(minutes: 1), () => web.URL.revokeObjectURL(url));
  }

  void discard() => unawaited(clearFolder(folder));
}

class Job {
  final String id;
  final Data peer;
  final TransferManifest manifest;
  final int lanes;
  final Parcel? source;
  final String folder = 'l1ft-$tabId-${uuid.v4()}';
  Job(this.id, this.peer, this.manifest, int requested, {this.source})
    : lanes = TransferEngine.lanesFor(manifest, requested);
  bool get sending => source != null;
  String? remoteKey;
  SimpleKeyPair? pair;
  bool accepted = false;
  Timer? timer;
  web.Worker? worker;
  Receipt? pending;
  int bytes = 0, rate = 0, index = 0;
  String status = '等待对方确认';
  Future<String> prepare() async {
    final local = await X25519().newKeyPair();
    pair = local;
    return base64Encode((await local.extractPublicKey()).bytes);
  }
}

class TransferController extends ChangeNotifier {
  final SupabaseClient client;
  final String device = uuid.v4();
  final String uid;
  final peers = <String, Data>{};
  final seen = <String>{};
  final receipts = <Receipt>[];
  late String name;
  bool online = false, closed = false;
  RealtimeChannel? channel;
  Timer? retry, quotaTimer;
  Job? job;
  String notice = '';
  int parallel = 16;
  double? quota;
  bool refuse = false;
  TransferController(this.client) : uid = client.auth.currentUser!.id {
    name =
        web.window.localStorage.getItem('l1ft.name') ??
        '浏览器 · ${device.substring(0, 4)}';
    join();
    refreshQuota();
    quotaTimer = Timer.periodic(
      const Duration(minutes: 1),
      (_) => refreshQuota(),
    );
  }
  Map<String, String> get headers {
    final session = client.auth.currentSession;
    if (session == null || session.user.id != uid)
      throw StateError('Signed out');
    return {
      'Authorization': 'Bearer ${session.accessToken}',
      'apikey': anonKey,
    };
  }

  void update([String? message]) {
    if (closed) return;
    if (message != null) notice = message;
    notifyListeners();
  }

  Future<void> refreshQuota() async {
    try {
      final res = await http
          .get(Uri.base.resolve('/quota'), headers: headers)
          .timeout(const Duration(seconds: 10));
      final data = jsonDecode(res.body);
      final fraction = [
        (data['requests'] as num) / (data['requestLimit'] as num),
        (data['duration'] as num) / (data['durationLimit'] as num),
      ].reduce((a, b) => a > b ? a : b);
      quota = (1 - fraction).clamp(0.0, 1.0);
      update();
    } catch (_) {
      /* Quota reporting must not interrupt transfers. */
    }
  }

  Future<void> join() async {
    if (closed) return;
    retry?.cancel();
    final old = channel;
    channel = null;
    online = false;
    peers.clear();
    update();
    if (old != null) await client.removeChannel(old);
    if (closed || channel != null) return;
    final next = client.channel(
      'l1ft:v2:$uid',
      opts: RealtimeChannelConfig(
        private: true,
        ack: true,
        key: device,
        enabled: true,
      ),
    );
    channel = next;
    next
        .onPresenceSync((_) {
          if (channel != next) return;
          peers.clear();
          for (final p in next.presenceState()) {
            if (p.key == device || p.presences.isEmpty) continue;
            final data = p.presences.last.payload;
            if (data['name'] is String) peers[p.key] = {...data, 'id': p.key};
          }
          update();
        })
        .onBroadcast(
          event: 'transfer',
          callback: (data) {
            if (channel == next && client.auth.currentUser?.id == uid) {
              final body = data['payload'];
              signal(body is Data ? body : data);
            }
          },
        )
        .subscribe((status, error) {
          if (channel != next) return;
          if (status == RealtimeSubscribeStatus.subscribed) {
            track();
          } else {
            disconnected();
          }
        });
  }

  void disconnected() {
    online = false;
    peers.clear();
    retry?.cancel();
    retry = Timer(const Duration(seconds: 5), join);
    update();
  }

  Future<void> track() async {
    final c = channel;
    if (c == null) return;
    final mode = refuse ? 'deny' : 'ask';
    try {
      final result = await c.track({
        'name': name,
        'os': 'web',
        'files': mode,
        'text': mode,
      });
      if (channel != c) return;
      if (result != ChannelResponse.ok) return disconnected();
      retry?.cancel();
      online = true;
      update();
    } catch (_) {
      if (channel == c) disconnected();
    }
  }

  void settings(String value, int lanes, bool deny) {
    if (value.trim().isNotEmpty) name = value.trim();
    parallel = lanes;
    refuse = deny;
    web.window.localStorage.setItem('l1ft.name', name);
    update();
    track();
  }

  Future<bool> sendSignal(Job j, String action, [Data extra = const {}]) async {
    try {
      final c = channel;
      if (c == null || !c.canPush || client.auth.currentUser?.id != uid)
        return false;
      return await c.sendBroadcastMessage(
            event: 'transfer',
            payload: {
              'from': device,
              'to': j.peer['id'],
              'id': j.id,
              'action': action,
              ...extra,
            },
          ) ==
          ChannelResponse.ok;
    } catch (_) {
      return false;
    }
  }

  void signal(Data data) {
    final id = data['id'], from = data['from'], action = data['action'];
    if (data['to'] != device ||
        from == device ||
        id is! String ||
        from is! String)
      return;
    final j = job;
    if (action == 'offer') {
      final peer = peers[from];
      if (peer == null || data['key'] is! String || !seen.add(id)) return;
      if (seen.length > 128) seen.remove(seen.first);
      try {
        final m = TransferManifest.decode(data['manifest']);
        final incoming = Job(id, peer, m, data['lanes'])
          ..remoteKey = data['key']
          ..status = '请求发送给你';
        if (j != null || refuse) {
          sendSignal(incoming, 'decline');
          return;
        }
        job = incoming;
        incoming.timer = Timer(
          const Duration(seconds: 30),
          () => cancel(incoming, '接收请求已超时'),
        );
        update('');
      } catch (_) {
        return;
      }
    } else if (j != null && j.id == id && j.peer['id'] == from) {
      if (action == 'accept' &&
          j.sending &&
          !j.accepted &&
          j.pair != null &&
          data['key'] is String) {
        j.accepted = true;
        j.remoteKey = data['key'];
        run(j);
      } else if (action == 'decline' || action == 'cancel') {
        finish(j, action == 'decline' ? '对方已拒绝或正在忙' : '对方已取消');
      }
    }
  }

  Future<void> send(Data peer, Parcel source) async {
    if (job != null || !online || !peers.containsKey(peer['id'])) return;
    final j = Job(uuid.v4(), peer, source.manifest, parallel, source: source);
    job = j;
    update('');
    try {
      final key = await j.prepare();
      if (job != j) return;
      j.timer = Timer(const Duration(seconds: 35), () => cancel(j, '对方未响应'));
      final ok = await sendSignal(j, 'offer', {
        'key': key,
        'manifest': j.manifest.encode(),
        'lanes': j.lanes,
      });
      if (!ok && !j.accepted) finish(j, '发送请求失败');
    } catch (_) {
      finish(j, '无法创建传输请求');
    }
  }

  Future<void> accept(Job j) async {
    if (j != job || j.accepted || j.sending) return;
    j.accepted = true;
    j.timer?.cancel();
    j.status = '正在确认';
    update();
    try {
      final key = await j.prepare();
      if (job != j) return;
      if (!await sendSignal(j, 'accept', {'key': key, 'lanes': j.lanes})) {
        cancel(j, '确认失败');
        return;
      }
      await run(j);
    } catch (_) {
      cancel(j, '接收失败');
    }
  }

  Future<void> run(Job j) async {
    if (job != j) return;
    j.timer?.cancel();
    j.status = '正在连接中转服务';
    update();
    try {
      final keys = await TransferKeys.derive(
        j.pair!,
        j.remoteKey!,
        j.id,
        j.manifest,
      );
      final bytes = Uint8List.fromList(await keys.key.extractBytes());
      if (job != j) return;
      final worker = web.Worker(
        (kIsWasm ? 'start_worker.mjs' : 'transfer.js').toJS,
        web.WorkerOptions(type: kIsWasm ? 'module' : 'classic'),
      );
      j.worker = worker;
      j.timer = Timer(const Duration(seconds: 25), () => cancel(j, '连接超时'));
      worker.onerror = ((web.Event _) => cancel(j, '后台传输模块加载失败')).toJS;
      Future<void> handle(web.MessageEvent event) async {
        if (job != j) return;
        final values = (event.data as JSArray<JSAny?>).toDart;
        final type = (values[0] as JSString).toDart;
        final value = values[1];
        try {
          switch (type) {
            case 'ready':
              final res = await http
                  .post(
                    Uri.base.resolve('/v2/ticket'),
                    headers: {
                      ...headers,
                      'X-Room': keys.room,
                      'X-Role': j.sending ? 'send' : 'receive',
                      'X-Lanes': '${j.lanes}',
                    },
                  )
                  .timeout(const Duration(seconds: 12));
              if (job != j) return;
              if (res.statusCode != 200) throw StateError('Ticket unavailable');
              final ticket = jsonDecode(res.body)['ticket'] as String;
              worker.postMessage(
                {
                  'ticket': ticket,
                  'lanes': j.lanes,
                  'key': bytes.toJS,
                  'room': keys.room,
                  'manifest': j.manifest.encode(),
                  'inputs': j.source?.inputs.toJS,
                  'folder': j.folder,
                }.jsify(),
              );
              j.timer?.cancel();
              j.status = j.sending ? '正在发送' : '正在接收';
              update();
            case 'progress':
              final p = (value as JSArray<JSNumber>).toDart;
              j.bytes = p[0].toDartInt;
              j.index = p[1].toDartInt;
              final ms = p[2].toDartInt;
              j.rate = (j.bytes * 1000 / (ms + 1)).round();
              update();
            case 'files':
            case 'text':
              j.pending = Receipt(
                j.folder,
                j.manifest,
                type == 'files' ? (value as JSArray<web.Blob>).toDart : [],
                type == 'text' ? (value as JSString).toDart : null,
              );
              worker.postMessage('commit'.toJS);
            case 'done':
              if (!j.sending) receipts.insert(0, j.pending!);
              finish(
                j,
                j.sending ? '已发送至 ${j.peer["name"]}' : '已接收，请在下方保存',
                success: true,
              );
            case 'error':
              cancel(j, '传输未完成，请检查网络和浏览器存储空间');
          }
        } catch (_) {
          cancel(j, '无法连接中转，请检查登录状态和网络');
        }
      }

      worker.onmessage = ((web.MessageEvent event) {
        unawaited(handle(event));
      }).toJS;
    } catch (_) {
      cancel(j, '无法启动加密传输');
    }
  }

  void cancel(Job j, [String message = '已取消']) {
    if (job != j) return;
    sendSignal(j, !j.sending && !j.accepted ? 'decline' : 'cancel');
    finish(j, message);
  }

  void finish(Job j, String message, {bool success = false}) {
    if (job != j) return;
    job = null;
    j.timer?.cancel();
    j.worker?.terminate();
    if (!success && !j.sending) unawaited(clearFolder(j.folder));
    update(message);
  }

  void discard(Receipt r) {
    receipts.remove(r);
    r.discard();
    update();
  }

  @override
  void dispose() {
    closed = true;
    quotaTimer?.cancel();
    retry?.cancel();
    if (job != null) cancel(job!);
    final c = channel;
    channel = null;
    if (c != null) unawaited(client.removeChannel(c));
    for (final r in receipts) {
      r.discard();
    }
    super.dispose();
  }
}
