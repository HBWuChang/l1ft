import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:l1ft/transfer_progress_bar.dart';
import 'package:l1ft/transfer_ranges.dart';
import 'package:l1ft_core/l1ft_core.dart';

void main() {
  test('out-of-order blocks merge across empty files before the final ACK', () {
    const chunk = TransferEngine.chunk;
    final manifest = TransferManifest('files', [
      (name: 'a', size: chunk + 5),
      (name: 'empty', size: 0),
      (name: 'b', size: chunk + 7),
    ]);
    final tracker = TransferRangeTracker(manifest)
      ..add((file: 2, offset: 0, size: chunk))
      ..add((file: 1, offset: 0, size: 0))
      ..add((file: 0, offset: 0, size: chunk));
    final first = tracker.snapshot(2 * chunk);
    tracker.add((file: 0, offset: chunk, size: 5));
    expect(first, [
      (start: 0, endExclusive: chunk),
      (start: chunk + 5, endExclusive: 2 * chunk + 5),
    ]);
    expect(tracker.snapshot(2 * chunk + 5), [
      (start: 0, endExclusive: 2 * chunk + 5),
    ]);
    expect(tracker.snapshot(manifest.size), [
      (start: 0, endExclusive: manifest.size),
    ]);
  });

  testWidgets('progress paints real gaps, long lists and the final ACK', (
    tester,
  ) async {
    Future<void> show(
      int? bytes,
      List<TransferRange>? ranges, {
      int total = 100,
    }) async {
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: ProgressIndicatorTheme(
                data: const ProgressIndicatorThemeData(
                  color: Colors.black,
                  linearTrackColor: Colors.white,
                ),
                child: SizedBox(
                  width: 200,
                  child: TransferProgressBar(
                    bytes: bytes,
                    total: total,
                    ranges: ranges,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    final linear = find.byType(LinearProgressIndicator);
    await show(null, null);
    expect(tester.widget<LinearProgressIndicator>(linear).value, isNull);
    await show(10, null);
    expect(tester.widget<LinearProgressIndicator>(linear).value, 0.1);
    await show(0, null, total: 0);
    expect(tester.widget<LinearProgressIndicator>(linear).value, 1);

    await show(30, [
      (start: 0, endExclusive: 10),
      (start: 80, endExclusive: 100),
    ]);
    await tester.pumpAndSettle();
    final bar = find.byType(TransferProgressBar);
    final track = find.descendant(of: bar, matching: find.byType(CustomPaint));
    // flutter test --platform chrome does not serve compiled shader assets.
    if (!kIsWeb) {
      expect(
        track,
        paints..something(
          (name, args) =>
              name == #drawRRect &&
              (args.last as Paint).shader is ui.FragmentShader,
        ),
      );
    }
    Future<List<int>?> samples() => tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.descendant(of: bar, matching: find.byType(RepaintBoundary)),
      );
      final image = await boundary.toImage();
      try {
        final data = (await image.toByteData())!;
        return [
          for (final x in [12, 82, 162, 190])
            data.getUint8((image.width * 2 + x) * 4),
        ];
      } finally {
        image.dispose();
      }
    });
    expect(await samples(), [0, 255, 0, 0]);
    await show(34, [
      for (var i = 0; i < 17; i++) (start: i * 5, endExclusive: i * 5 + 2),
    ]);
    expect(await samples(), [0, 0, 0, 255]);
    await show(100, [(start: 0, endExclusive: 100)]);
    expect(await samples(), [0, 0, 0, 0]);
  });
}
