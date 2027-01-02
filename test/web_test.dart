@TestOn('browser')
library;

import 'dart:js_interop';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:l1ft/main.dart';
import 'package:l1ft/theme.dart';
import 'package:l1ft/transfer.dart';
import 'package:l1ft_core/l1ft_core.dart';

void main() {
  test('worker message preserves offsets beyond 4 GiB and the old header', () {
    const offset = 0x100000000;
    final manifest = TransferManifest('files', [
      (name: 'a', size: offset),
      (name: 'b', size: 7),
    ]);
    final job = Job('a', {}, manifest, 2);
    expect(job.bytes, isNull);
    job.updateProgress(
      [7, 1, 99, offset, offset + 7].map((v) => v.toJS).toList().toJS,
    );
    expect(job.bytes, 7);
    expect(job.index, 1);
    expect(job.rate, 70);
    expect(job.ranges, [(start: offset, endExclusive: offset + 7)]);
    job.updateProgress([7.toJS, 1.toJS, 99.toJS].toJS);
    expect(job.ranges, isNull);
  });

  test('browser accent defaults and selection', () {
    expect(seedFromAccent(''), const Color(0xffcae250));
    expect(seedFromAccent('rgb(0, 117, 255)'), fallbackSeed);
    expect(seedFromAccent('rgb(35, 43, 190)'), const Color(0xff232bbe));
  });
  test('text manifest uses UTF-8 length', () {
    final input = Parcel.text('中文🙂');
    expect(input.manifest.size, 10);
    expect(input.manifest.kind, 'text');
  });
  testWidgets('login supports narrow screens, system theme and OTP', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(355, 670);
    tester.view.devicePixelRatio = 1;
    final dispatcher = tester.binding.platformDispatcher;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      dispatcher.clearPlatformBrightnessTestValue();
    });
    dispatcher.platformBrightnessTestValue = Brightness.light;
    await tester.pumpWidget(
      MaterialApp(
        theme: transferTheme(fallbackSeed, Brightness.light),
        darkTheme: transferTheme(fallbackSeed, Brightness.dark),
        home: const Login(),
      ),
    );
    expect(
      Theme.of(tester.element(find.byType(Login))).brightness,
      Brightness.light,
    );
    dispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    expect(
      Theme.of(tester.element(find.byType(Login))).brightness,
      Brightness.dark,
    );
    await tester.tap(find.text('使用邮箱验证码登录'));
    await tester.pumpAndSettle();
    expect(find.text('发送验证码'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
