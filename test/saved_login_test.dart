@TestOn('browser')
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:l1ft/main.dart';
import 'package:l1ft/saved_login.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const sample = (email: 'test@example.invalid', password: ' 密码🔑 "abc" ');

class _MemoryStore extends SavedLoginStore {
  SavedLogin? value;
  Completer<SavedLogin?>? pending;
  @override
  Future<SavedLogin?> read() async =>
      pending == null ? value : await pending!.future;
  @override
  Future<void> save(SavedLogin login) async => value = login;
  @override
  Future<void> clear() async => value = null;
}

class _Auth extends Fake implements GoTrueClient {
  bool fail = false;

  AuthResponse login() {
    if (fail) throw const AuthException('invalid');
    return AuthResponse.fromJson({
      'user': {'id': 'user'},
      'access_token': 'test',
      'token_type': 'bearer',
    });
  }

  @override
  Future<AuthResponse> signInWithPassword({
    String? email,
    String? phone,
    required String password,
    String? captchaToken,
  }) async => login();

  @override
  Future<void> signInWithOtp({
    String? email,
    String? phone,
    String? emailRedirectTo,
    bool? shouldCreateUser,
    Map<String, dynamic>? data,
    String? captchaToken,
    OtpChannel channel = OtpChannel.sms,
  }) async {}

  @override
  Future<AuthResponse> verifyOTP({
    String? email,
    String? phone,
    String? token,
    required OtpType type,
    String? redirectTo,
    String? captchaToken,
    String? tokenHash,
  }) async => login();
}

void main() {
  test(
    'IndexedDB round trip, replacement and removal with Web Crypto',
    () async {
      const store = SavedLoginStore();
      await store.clear();
      addTearDown(store.clear);
      expect(await store.read(), isNull);
      await store.save(sample);
      expect(await store.read(), sample);
      const replacement = (email: 'other@example.invalid', password: 'x');
      await store.save(replacement);
      expect(await store.read(), replacement);
      await store.clear();
      expect(await store.read(), isNull);
    },
  );

  late _MemoryStore store;
  late _Auth auth;
  setUp(() {
    store = _MemoryStore();
    auth = _Auth();
  });

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Login(key: UniqueKey(), auth: auth, store: store),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String label) async {
    final target = find.text(label);
    await tester.ensureVisible(target);
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  final fields = find.byType(TextField);
  String text(WidgetTester tester, int i) =>
      tester.widget<TextField>(fields.at(i)).controller!.text;
  bool checked(WidgetTester tester) =>
      tester.widget<Checkbox>(find.byType(Checkbox)).value!;
  const label = '在此浏览器保存邮箱和密码';

  testWidgets('opt in, restore, failed login, then successful opt out', (
    tester,
  ) async {
    await open(tester);
    expect(checked(tester), isFalse);
    await tester.enterText(fields.first, sample.email);
    await tester.enterText(fields.last, sample.password);
    await tap(tester, label);
    expect(store.value, isNull);
    await tap(tester, '登录');
    expect(store.value, sample);
    await open(tester);
    expect(checked(tester), isTrue);
    expect(text(tester, 0), sample.email);
    expect(text(tester, 1), sample.password);
    expect(tester.widget<TextField>(fields.last).obscureText, isTrue);
    await tap(tester, label);
    auth.fail = true;
    await tap(tester, '登录');
    expect(store.value, sample);
    auth.fail = false;
    await tap(tester, '登录');
    expect(store.value, isNull);
    await open(tester);
    expect(checked(tester), isFalse);
    expect(text(tester, 0), isEmpty);
    expect(text(tester, 1), isEmpty);
  });

  testWidgets(
    'switching accounts removes the previous password from the form',
    (tester) async {
      store.value = sample;
      await open(tester);
      await tester.enterText(fields.first, 'other@example.invalid');
      await tester.pump();
      expect(text(tester, 1), isEmpty);
      expect(checked(tester), isFalse);
      expect(store.value, sample);
    },
  );

  testWidgets('a delayed read cannot overwrite typed credentials', (
    tester,
  ) async {
    store.pending = Completer<SavedLogin?>();
    await open(tester);
    await tester.enterText(fields.first, 'new@example.invalid');
    store.pending!.complete(sample);
    await tester.pumpAndSettle();
    expect(text(tester, 0), 'new@example.invalid');
    expect(text(tester, 1), isEmpty);
    expect(checked(tester), isFalse);
  });

  testWidgets('only successful OTP verification removes the saved login', (
    tester,
  ) async {
    store.value = sample;
    await open(tester);
    await tap(tester, '使用邮箱验证码登录');
    expect(find.byType(Checkbox), findsNothing);
    await tap(tester, '发送验证码');
    expect(store.value, sample);
    expect(text(tester, 1), isEmpty);
    await tester.enterText(fields.last, '123456');
    await tap(tester, '登录');
    expect(store.value, isNull);
  });
}
