import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:l1ft_core/l1ft_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:web/web.dart' as web;
import 'config.dart';
import 'saved_login.dart';
import 'transfer.dart';
import 'transfer_progress_bar.dart';
import 'theme.dart';
import 'quota.dart';

const title = TextStyle(fontSize: 19, fontWeight: FontWeight.w600);
const hint = TextStyle(fontSize: 14, height: 1.5);
const gap = SizedBox(height: 16, width: 16);
const small = SizedBox(height: 8, width: 8);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (anonKey.isEmpty) {
    runApp(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: Text('缺少 SUPABASE_ANON_KEY，请使用 tool/build.sh 构建。'),
          ),
        ),
      ),
    );
    return;
  }
  await Supabase.initialize(
    url: supabaseUrl,
    publishableKey: anonKey,
    authOptions: const FlutterAuthClientOptions(
      detectSessionInUri: false,
      persistSession: false,
    ),
  );
  runApp(const App());
}

String size(int n) {
  if (n < 1024) return '$n B';
  if (n < 1048576) return '${(n / 1024).toStringAsFixed(1)} KB';
  if (n < 1073741824) return '${(n / 1048576).toStringAsFixed(1)} MB';
  return '${(n / 1073741824).toStringAsFixed(2)} GB';
}

String describe(TransferManifest m) =>
    '${m.isText
        ? "文本"
        : m.entries.length == 1
        ? m.entries.first.name
        : "${m.entries.length} 个文件"} · ${size(m.size)}';

class App extends StatefulWidget {
  const App({super.key});
  @override
  State<App> createState() => _AppState();
}

class _AppState extends State<App> with WidgetsBindingObserver {
  Color seed = browserSeed();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  void refresh() {
    final next = browserSeed();
    if (next != seed) setState(() => seed = next);
  }

  @override
  void didChangePlatformBrightness() => refresh();
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final client = Supabase.instance.client;
    return MaterialApp(
      title: 'L1FT · 跨设备传输',
      debugShowCheckedModeBanner: false,
      theme: transferTheme(seed, Brightness.light),
      darkTheme: transferTheme(seed, Brightness.dark),
      themeMode: ThemeMode.system,
      home: StreamBuilder<AuthState>(
        stream: client.auth.onAuthStateChange,
        builder: (_, state) {
          final user = client.auth.currentUser;
          return user == null ? const Login() : Home(key: ValueKey(user.id));
        },
      ),
    );
  }
}

Widget brand(BuildContext context) {
  final colors = Theme.of(context).colorScheme;
  return Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: colors.primaryContainer,
          borderRadius: BorderRadius.circular(15),
        ),
        child: Icon(
          Icons.swap_horiz_rounded,
          color: colors.onPrimaryContainer,
          size: 32,
        ),
      ),
      const SizedBox(width: 12),
      Text(
        'L1FT',
        style: TextStyle(
          fontWeight: FontWeight.w900,
          letterSpacing: 0.5,
          fontSize: 26,
          color: colors.onSurface,
        ),
      ),
    ],
  );
}

class Login extends StatefulWidget {
  const Login({super.key, this.auth, this.store = const SavedLoginStore()});
  final GoTrueClient? auth;
  final SavedLoginStore store;

  @override
  State<Login> createState() => _LoginState();
}

class _LoginState extends State<Login> {
  final email = TextEditingController(), secret = TextEditingController();
  bool otp = false, sent = false, busy = false, visible = false;
  bool remember = false, edited = false, hasSavedLogin = false;
  String? filledEmail;
  String error = '';

  @override
  void initState() {
    super.initState();
    restoreLogin();
  }

  Future<void> restoreLogin() async {
    try {
      final saved = await widget.store.read();
      if (!mounted || saved == null) return;
      setState(() {
        hasSavedLogin = true;
        if (edited ||
            busy ||
            otp ||
            email.text.isNotEmpty ||
            secret.text.isNotEmpty) {
          return;
        }
        email.text = saved.email;
        filledEmail = saved.email;
        secret.text = saved.password;
        remember = true;
      });
    } catch (_) {
      if (mounted && !edited) setState(() => error = '无法读取本机登录信息，请手动登录');
    }
  }

  @override
  void dispose() {
    email.dispose();
    secret.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (busy) return;
    final address = email.text.trim();
    if (!address.contains('@') || ((!otp || sent) && secret.text.isEmpty)) {
      setState(() => error = '请填写完整的登录信息');
      return;
    }
    final auth = widget.auth ?? Supabase.instance.client.auth;
    final store = widget.store;
    final messenger = ScaffoldMessenger.of(context);
    final input = secret.text;
    final save = !otp && remember;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      if (otp && !sent) {
        await auth.signInWithOtp(email: address, shouldCreateUser: false);
        sent = true;
        return;
      }
      final result = otp
          ? await auth.verifyOTP(
              type: OtpType.email,
              email: address,
              token: input.trim(),
            )
          : await auth.signInWithPassword(email: address, password: input);
      if (result.session == null) throw const AuthException('No session');
      // The auth stream may have already replaced this form with Home.
      try {
        if (save) {
          await store.save((email: address, password: input));
        } else {
          await store.clear();
        }
      } catch (_) {
        if (messenger.mounted) {
          messenger.showSnackBar(
            SnackBar(
              content: Text(
                save ? '登录成功，但无法在本机保存账号和密码' : '登录成功，但无法清除本机登录信息，请清除此网站的数据',
              ),
            ),
          );
        }
      }
    } on AuthException catch (e) {
      error = e.statusCode == '429'
          ? '请求过于频繁，请稍后重试'
          : otp
          ? '请检查邮箱或验证码后重试'
          : '请检查邮箱和密码后重试';
    } catch (_) {
      error = '连接失败，请检查网络后重试';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final form = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(child: brand(context)),
        const SizedBox(height: 32),
        Text(
          '跨设备传输',
          textAlign: TextAlign.center,
          style: Theme.of(
            context,
          ).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w600),
        ),
        small,
        Text(
          sent ? '验证码已发至邮箱，请查收' : '登录同一个 Listen1 账号，收发文件和文本',
          textAlign: TextAlign.center,
          style: hint.copyWith(color: colors.onSurfaceVariant),
        ),
        const SizedBox(height: 32),
        TextField(
          controller: email,
          onChanged: (value) {
            edited = true;
            if (filledEmail != null && filledEmail != value.trim()) {
              secret.clear();
              setState(() {
                filledEmail = null;
                remember = false;
              });
            }
          },
          enabled: !busy && !sent,
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.email],
          decoration: const InputDecoration(
            labelText: '邮箱',
            prefixIcon: Icon(Icons.mail_outline),
          ),
        ),
        gap,
        if (!otp || sent) ...[
          TextField(
            controller: secret,
            onChanged: (_) => edited = true,
            enabled: !busy,
            obscureText: !otp && !visible,
            onSubmitted: (_) => submit(),
            autofillHints: [
              otp ? AutofillHints.oneTimeCode : AutofillHints.password,
            ],
            decoration: InputDecoration(
              labelText: otp ? '验证码' : '密码',
              prefixIcon: const Icon(Icons.lock_outline),
              suffixIcon: otp
                  ? null
                  : IconButton(
                      tooltip: '显示或隐藏密码',
                      icon: Icon(
                        visible
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                      ),
                      onPressed: () => setState(() => visible = !visible),
                    ),
            ),
          ),
          if (otp) gap,
        ],
        if (!otp) ...[
          CheckboxListTile(
            value: remember,
            onChanged: busy
                ? null
                : (value) => setState(() {
                    edited = true;
                    remember = value ?? false;
                  }),
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: EdgeInsets.zero,
            title: const Text('在此浏览器保存邮箱和密码'),
            subtitle: Text(
              !remember && hasSavedLogin
                  ? '本次登录成功后将清除已保存的邮箱和密码'
                  : '仅建议在个人设备上使用',
            ),
          ),
          small,
        ] else if (hasSavedLogin) ...[
          const Text('验证码登录成功后将清除已保存的邮箱和密码', style: hint),
          small,
        ],
        if (error.isNotEmpty) ...[
          Text(error, style: TextStyle(color: colors.error)),
          small,
        ],
        FilledButton(
          onPressed: busy ? null : submit,
          child: Text(
            busy
                ? '请稍候…'
                : otp && !sent
                ? '发送验证码'
                : '登录',
          ),
        ),
        small,
        TextButton(
          onPressed: busy
              ? null
              : () => setState(() {
                  otp = !otp;
                  edited = true;
                  visible = false;
                  remember = false;
                  filledEmail = null;
                  sent = false;
                  secret.clear();
                  error = '';
                }),
          child: Text(otp ? '使用密码登录' : '使用邮箱验证码登录'),
        ),
        const SizedBox(height: 24),
        Text(
          '仅在此页面保持登录',
          textAlign: TextAlign.center,
          style: hint.copyWith(color: colors.onSurfaceVariant),
        ),
      ],
    );
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(26),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 390),
              child: form,
            ),
          ),
        ),
      ),
    );
  }
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  ColorScheme get colors => Theme.of(context).colorScheme;
  final client = Supabase.instance.client;
  late final c = TransferController(client)..addListener(redraw);
  final note = TextEditingController();
  final subs = <StreamSubscription>[];
  final scroll = ScrollController();
  Parcel? files;
  String? selected;
  bool text = false;
  Job? last;
  void redraw() {
    if (!mounted) return;
    if (last != c.job) {
      last = c.job;
      if (scroll.hasClients) scroll.jumpTo(0);
    }
    setState(() {});
  }

  @override
  void initState() {
    super.initState();
    c.update();
    subs.add(
      web.document.body!.onDragOver.listen((event) => event.preventDefault()),
    );
    subs.add(
      web.document.body!.onDrop.listen((event) {
        event.preventDefault();
        choose((event as web.DragEvent).dataTransfer?.files);
      }),
    );
    subs.add(
      web.document.body!.onPaste.listen((event) {
        final list = event.clipboardData?.files;
        if (list != null && list.length > 0) {
          event.preventDefault();
          choose(list, image: list.item(0)!.type.startsWith('image/'));
        }
      }),
    );
  }

  @override
  void dispose() {
    for (final s in subs) {
      s.cancel();
    }
    c.dispose();
    note.dispose();
    scroll.dispose();
    super.dispose();
  }

  void choose(web.FileList? list, {bool image = false}) {
    if (!mounted || c.job != null || list == null || list.length == 0) return;
    try {
      final parcel = Parcel.files([
        for (var i = 0; i < list.length; i++) list.item(i)!,
      ], image: image);
      setState(() {
        files = parcel;
        text = false;
      });
      c.update('');
    } catch (_) {
      c.update('请选择不超过 128 个文件，并检查文件名');
    }
  }

  void pick() {
    final input = web.HTMLInputElement()
      ..type = 'file'
      ..multiple = true;
    input.onChange.first.then((_) => choose(input.files));
    input.click();
  }

  void send(Data peer) {
    try {
      final parcel = text ? Parcel.text(note.text) : files!;
      c.send(peer, parcel);
    } catch (_) {
      c.update('文本最多 4 MiB，请缩短后重试');
    }
  }

  Future<void> settings() async {
    var name = c.name;
    var lanes = c.parallel, deny = c.refuse;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, refresh) => AlertDialog(
          title: const Text('此设备'),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                initialValue: name,
                onChanged: (v) => name = v,
                maxLength: 40,
                decoration: const InputDecoration(labelText: '设备名称'),
              ),
              Text('发送并发数 · $lanes'),
              Slider(
                value: lanes.toDouble(),
                min: 1,
                max: 64,
                divisions: 63,
                onChanged: (v) => refresh(() => lanes = v.round()),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: deny,
                title: const Text('拒绝接收'),
                onChanged: (v) => refresh(() => deny = v),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    if (mounted && ok == true) c.settings(name, lanes, deny);
  }

  Widget panel(List<Widget> children, {Color? color}) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(22),
    decoration: BoxDecoration(
      color: color ?? colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(24),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );
  Widget active(Job j) {
    final ask = !j.sending && !j.accepted;
    return panel([
      Text('${j.peer["name"]} · ${j.status}', style: title),
      small,
      Text(describe(j.manifest), style: hint),
      if (ask && j.manifest.entries.length > 1)
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 140),
          child: SingleChildScrollView(
            child: Text(j.manifest.entries.map((e) => e.name).join('\n')),
          ),
        ),
      if (j.accepted) ...[
        gap,
        TransferProgressBar(
          bytes: j.bytes,
          total: j.manifest.size,
          ranges: j.ranges,
        ),
        small,
        Text(
          '${j.index + 1}/${j.manifest.entries.length}   ${size(j.bytes ?? 0)} / ${size(j.manifest.size)}   ·   ${size(j.rate)}/s',
        ),
      ],
      gap,
      Wrap(
        spacing: 12,
        children: [
          if (ask)
            FilledButton(onPressed: () => c.accept(j), child: const Text('接收')),
          OutlinedButton(
            onPressed: () => c.cancel(j),
            child: Text(ask ? '拒绝' : '取消传输'),
          ),
        ],
      ),
    ], color: colors.secondaryContainer);
  }

  Widget compose() => panel([
    const Text('发送内容', style: title),
    gap,
    SegmentedButton<bool>(
      segments: const [
        ButtonSegment(
          value: false,
          label: Text('文件'),
          icon: Icon(Icons.folder_outlined),
        ),
        ButtonSegment(
          value: true,
          label: Text('文本'),
          icon: Icon(Icons.notes_rounded),
        ),
      ],
      selected: {text},
      onSelectionChanged: (v) => setState(() => text = v.first),
    ),
    gap,
    if (text)
      TextField(
        controller: note,
        minLines: 5,
        maxLines: 8,
        onChanged: (_) => setState(() {}),
        decoration: const InputDecoration(hintText: '输入或粘贴文本'),
      )
    else ...[
      Material(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: pick,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                Icon(
                  Icons.drive_folder_upload_outlined,
                  size: 44,
                  color: colors.primary,
                ),
                small,
                Text(
                  files == null ? '点击选择或拖放文件' : describe(files!.manifest),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: colors.primary,
                  ),
                ),
                small,
                Text(files == null ? '也可以直接粘贴图片' : '点击重新选择', style: hint),
              ],
            ),
          ),
        ),
      ),
      if (files != null)
        TextButton(
          onPressed: () => setState(() => files = null),
          child: const Text('清空选择'),
        ),
    ],
    gap,
    const Text('内容加密传输，文件名和大小对同账号设备可见。', style: hint),
  ]);
  Widget destinations() {
    final peer = c.peers[selected];
    final policy = text ? 'text' : 'files';
    final canSend =
        c.online &&
        peer != null &&
        peer[policy] != 'deny' &&
        (text ? note.text.isNotEmpty : files != null);
    return panel([
      Row(
        children: [
          Expanded(child: Text('在线设备 · ${c.peers.length}', style: title)),
          IconButton(
            tooltip: '刷新设备',
            onPressed: c.online ? c.track : c.join,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      if (c.peers.isEmpty)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 28),
          child: Text('在另一台设备上打开 Listen1 或本网页，登录同一账号即可连接。', style: hint),
        ),
      for (final p in c.peers.values)
        ListTile(
          enabled: p[policy] != 'deny',
          selected: p['id'] == selected,
          selectedTileColor: colors.secondaryContainer,
          selectedColor: colors.onSecondaryContainer,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          onTap: () => setState(() => selected = p['id']),
          leading: Icon(
            ['ios', 'android'].contains(p['os'])
                ? Icons.smartphone
                : Icons.computer,
          ),
          title: Text(p['name']),
          subtitle: Text(
            '${p["os"]} · ${switch (p[policy]) {
              "deny" => "拒绝接收",
              "automatic" => "自动接收",
              _ => "每次确认",
            }}',
          ),
          trailing: Icon(
            p['id'] == selected ? Icons.check_circle : Icons.circle_outlined,
          ),
        ),
      gap,
      FilledButton.icon(
        onPressed: canSend ? () => send(peer) : null,
        icon: const Icon(Icons.send_rounded),
        label: const Text('发送'),
      ),
    ]);
  }

  Widget receipt(Receipt r) => panel([
    Row(
      children: [
        Expanded(child: Text(describe(r.manifest), style: title)),
        IconButton(
          tooltip: '移除此记录及临时文件',
          onPressed: () => c.discard(r),
          icon: const Icon(Icons.close),
        ),
      ],
    ),
    if (r.text != null) ...[
      ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 190),
        child: SingleChildScrollView(child: SelectableText(r.text!)),
      ),
      TextButton(
        onPressed: () async {
          try {
            await Clipboard.setData(ClipboardData(text: r.text!));
            c.update('已复制');
          } catch (_) {
            c.update('请手动选择文本复制');
          }
        },
        child: const Text('复制文本'),
      ),
    ] else
      for (final (i, e) in r.manifest.entries.indexed)
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(e.name),
          subtitle: Text(size(e.size)),
          trailing: FilledButton.tonalIcon(
            onPressed: () => r.download(i),
            icon: const Icon(Icons.download),
            label: const Text('保存'),
          ),
        ),
  ]);
  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width > 790;
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          controller: scroll,
          padding: EdgeInsets.all(wide ? 36 : 16),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 960),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      brand(context),
                      const Spacer(),
                      QuotaRing(load: c.loadQuota),
                      IconButton(
                        tooltip: '设备设置',
                        onPressed: settings,
                        icon: const Icon(Icons.tune),
                      ),
                      IconButton(
                        tooltip: '退出当前页面的账号',
                        onPressed: c.job != null
                            ? null
                            : () async {
                                try {
                                  await client.auth.signOut(
                                    scope: SignOutScope.local,
                                  );
                                } catch (_) {
                                  c.update('退出失败，请关闭页面');
                                }
                              },
                        icon: const Icon(Icons.logout),
                      ),
                    ],
                  ),
                  const SizedBox(height: 32),
                  Text(
                    c.name,
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  small,
                  Wrap(
                    spacing: 16,
                    runSpacing: 6,
                    children: [
                      Text(
                        c.online ? '● 设备在线' : '○ 正在连接…',
                        style: TextStyle(color: colors.primary),
                      ),
                      Text(client.auth.currentUser?.email ?? '', style: hint),
                    ],
                  ),
                  gap,
                  if (c.notice.isNotEmpty) ...[
                    Text(
                      c.notice,
                      style: TextStyle(color: colors.primary, fontSize: 16),
                    ),
                    gap,
                  ],
                  if (c.job != null)
                    active(c.job!)
                  else if (wide)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: compose()),
                        gap,
                        Expanded(child: destinations()),
                      ],
                    )
                  else ...[
                    compose(),
                    gap,
                    destinations(),
                  ],
                  if (c.receipts.isNotEmpty) ...[
                    gap,
                    const Text('已接收 · 请在关闭或刷新页面前保存', style: hint),
                    for (final r in c.receipts) ...[small, receipt(r)],
                  ],
                  gap,
                  const Text(
                    '传输期间请保持页面打开',
                    textAlign: TextAlign.center,
                    style: hint,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
