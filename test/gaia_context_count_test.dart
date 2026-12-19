import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/features/gaia/companion/gaia_context_count.dart';

void main() {
  Future<void> show(
    WidgetTester tester,
    String text, {
    String chat = 'a',
    bool reduced = false,
    GaiaCountFlash look = GaiaCountFlash.sweep,
  }) => tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: Center(
          child: GaiaContextCount(text, key: ValueKey(chat), look: look),
        ),
      ),
    ),
  );

  testWidgets('a changed count is swept once, then rests', (tester) async {
    await show(tester, '84k context');
    expect(tester.hasRunningAnimations, isFalse);
    await show(tester, '84k context');
    expect(tester.hasRunningAnimations, isFalse);
    await show(tester, '91k context');
    expect(tester.hasRunningAnimations, isTrue);
    expect(find.text('91k context'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
  });

  for (final look in GaiaCountFlash.values.skip(1)) {
    testWidgets('${look.label} lights a change once, then rests', (
      tester,
    ) async {
      await show(tester, '84k context', look: look);
      await show(tester, '91k context', look: look);
      expect(tester.hasRunningAnimations, isTrue);
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(milliseconds: 1600));
      await tester.pump();
      expect(tester.hasRunningAnimations, isFalse);
    });
  }

  testWidgets("another chat's count, or a first one, isn't swept", (
    tester,
  ) async {
    await show(tester, '84k context');
    await show(tester, '12k context', chat: 'b');
    expect(tester.hasRunningAnimations, isFalse);
    await show(tester, '', chat: 'c');
    await show(tester, '5k context', chat: 'c');
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('reduced motion only changes the number', (tester) async {
    await show(tester, '84k context', reduced: true);
    await show(tester, '91k context', reduced: true);
    expect(tester.hasRunningAnimations, isFalse);
    expect(find.text('91k context'), findsOneWidget);
  });
}
