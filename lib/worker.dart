// Dedicated Dart entry point. No Flutter engine or Supabase session in this worker.
import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';
import 'package:l1ft_core/l1ft_core.dart';
import 'package:web/web.dart' as web;

import 'transfer_ranges.dart';

@JS('self')
external web.DedicatedWorkerGlobalScope get scope;

void emit(String type, [JSAny? data]) =>
    scope.postMessage([type.toJS, data].toJS);

Future<TransferLane> connect(String ticket, int lane) async {
  final scheme = scope.location.protocol == 'https:' ? 'wss' : 'ws';
  final ws = web.WebSocket(
    '$scheme://${scope.location.host}/v2/web',
    ['l1ft'.toJS, '$ticket.$lane'.toJS].toJS,
  );
  final stream = StreamController<Object>();
  final closed = Completer<void>();
  ws.binaryType = 'arraybuffer';
  ws.onmessage = ((web.MessageEvent event) {
    final v = event.data!;
    if (v.isA<JSString>()) {
      stream.add((v as JSString).toDart);
    } else if (v.isA<JSArrayBuffer>()) {
      stream.add((v as JSArrayBuffer).toDart.asUint8List());
    } else {
      ws.close();
    }
  }).toJS;
  ws.onclose = ((web.Event _) {
    stream.close();
    closed.complete();
  }).toJS;
  return TransferLane(stream.stream, (bytes) => ws.send(bytes.toJS), () {
    ws.close();
    return closed.future;
  });
}

class Staging {
  final TransferManifest manifest;
  final String id;
  Staging(this.manifest, this.id);
  web.FileSystemDirectoryHandle? root;
  final files = <web.FileSystemFileHandle>[];
  final handles = <web.FileSystemSyncAccessHandle>[];
  final memory = <Uint8List>[];

  Future<void> open() async {
    // Bounded fallback for browsers without synchronous OPFS.
    if (manifest.size <= 16 * 1024 * 1024) {
      memory.addAll(manifest.entries.map((entry) => Uint8List(entry.size)));
      return;
    }
    root = await scope.navigator.storage.getDirectory().toDart;
    final folder = await root!
        .getDirectoryHandle(id, web.FileSystemGetDirectoryOptions(create: true))
        .toDart;
    for (var i = 0; i < manifest.entries.length; i++) {
      final file = await folder
          .getFileHandle('$i', web.FileSystemGetFileOptions(create: true))
          .toDart;
      files.add(file);
      handles.add(await file.createSyncAccessHandle().toDart);
    }
  }

  Future<void> write(TransferBlock block, List<int> data) async {
    if (memory.isNotEmpty) {
      memory[block.file].setRange(
        block.offset,
        block.offset + data.length,
        data,
      );
    } else {
      final bytes = data is Uint8List ? data : Uint8List.fromList(data);
      final written = handles[block.file].write(
        bytes.toJS,
        web.FileSystemReadWriteOptions(at: block.offset),
      );
      if (written != bytes.length) throw StateError('Short write');
    }
  }

  Future<JSArray<web.Blob>> publish() async {
    if (memory.isNotEmpty)
      return memory.map((b) => web.Blob([b.toJS].toJS)).toList().toJS;
    for (final handle in handles) {
      handle.flush();
    }
    close();
    final outputs = <web.Blob>[];
    for (final file in files) {
      final blob = await file.getFile().toDart;
      if (blob.size != manifest.entries[outputs.length].size)
        throw StateError('Size mismatch');
      outputs.add(blob);
    }
    return outputs.toJS;
  }

  void close() {
    while (handles.isNotEmpty) {
      handles.removeLast().close();
    }
  }
}

TransferEngine? engine;
final published = Completer<void>();
Future<void> run(JSObject msg) async {
  String field(String name) => (msg[name] as JSString).toDart;
  final m = TransferManifest.decode(field('manifest'));
  final inputs = (msg['inputs'] as JSArray<web.Blob>?)?.toDart;
  final session = TransferKeys.forWorker(
    field('room'),
    (msg['key'] as JSUint8Array).toDart,
  );
  final stage = Staging(m, field('folder'));
  final watch = Stopwatch()..start();
  final total = m.size;
  final ranges = m.isText || total == 0 ? null : TransferRangeTracker(m);
  var last = -100;
  engine = TransferEngine(session, m, (bytes, index) {
    final now = watch.elapsedMilliseconds;
    if (now - last < 100 && bytes != total) return;
    last = now;
    // Keep the original header, followed by merged [start, end) pairs.
    emit(
      'progress',
      [
        bytes.toJS,
        index.toJS,
        now.toJS,
        if (ranges != null)
          for (final r in ranges.snapshot(bytes)) ...[
            r.start.toJS,
            r.endExclusive.toJS,
          ],
      ].toJS,
    );
  }, onBlockCompleted: ranges?.add);
  try {
    if (inputs == null && !m.isText) await stage.open();
    await engine!.exchange(
      lanes: (msg['lanes'] as JSNumber).toDartInt,
      connect: (lane) => connect(field('ticket'), lane),
      read: inputs == null
          ? null
          : (block) async {
              final slice = inputs[block.file].slice(
                block.offset,
                block.offset + block.size,
              );
              return (await slice.arrayBuffer().toDart).toDart.asUint8List();
            },
      write: stage.write,
      commit: (text) async {
        if (text != null) {
          emit('text', text.toJS);
        } else {
          emit('files', await stage.publish());
        }
        await published.future.timeout(const Duration(seconds: 10));
      },
    );
    emit('done');
  } finally {
    stage.close();
  }
}

void main() {
  // cryptography 2.9 probes window.isSecureContext, unavailable in a worker.
  Cryptography.instance = DartCryptography();
  scope.onmessage = ((web.MessageEvent event) {
    final data = event.data!;
    if (data.isA<JSString>()) {
      if ((data as JSString).toDart == 'commit') {
        if (!published.isCompleted) published.complete();
      } else {
        engine?.cancel();
      }
      return;
    }
    run(data as JSObject).catchError((Object _) => emit('error'));
  }).toJS;
  emit('ready');
}
