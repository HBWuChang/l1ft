import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:l1ft/quota.dart';

void main() {
  RelayQuota usage(int requests, double duration) => RelayQuota.fromJson({
    'requests': requests,
    'requestLimit': 100000,
    'duration': duration,
    'durationLimit': 13000,
  });
  testWidgets('quota shows the tighter remaining allowance and reset time', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: QuotaRing(load: () async => usage(5000, 9750))),
      ),
    );
    await tester.pump();
    final ring = find.byType(CircularProgressIndicator);
    expect(tester.widget<CircularProgressIndicator>(ring).value, 0.25);
    await tester.tap(ring);
    await tester.pumpAndSettle();
    for (final text in ['25.0%', '95000 / 100000', '3250.0 / 13000', '08:00']) {
      expect(find.textContaining(text), findsWidgets);
    }
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('retry, low warning and periodic refresh in dark mode', (
    tester,
  ) async {
    var calls = 0;
    final theme = ThemeData.dark();
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: QuotaRing(
            load: () async {
              if (calls++ == 0) throw StateError('offline');
              return usage(calls == 2 ? 100001 : 10000, 0);
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byIcon(Icons.help_outline));
    await tester.pump();
    final ring = find.byType(CircularProgressIndicator);
    expect(tester.widget<CircularProgressIndicator>(ring).value, 0);
    expect(
      tester.widget<CircularProgressIndicator>(ring).color,
      theme.colorScheme.error,
    );
    await tester.pump(const Duration(minutes: 1));
    await tester.pump();
    expect(tester.widget<CircularProgressIndicator>(ring).value, 0.9);
    await tester.pumpWidget(const SizedBox());
  });
}
