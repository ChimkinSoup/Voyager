import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/features/gaia/companion/gaia_btw_fork_showcase.dart';

/// The debug menu's look at how a side question could turn into a chat.
void main() {
  Future<void> pump(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: const Scaffold(body: GaiaBtwForkShowcase()),
      ),
    );
  }

  Future<void> tapChip(WidgetTester tester, String label) async {
    final chip = find.widgetWithText(ChoiceChip, label);
    await tester.ensureVisible(chip);
    await tester.pump();
    await tester.tap(chip);
    await tester.pump();
  }

  const chats = [
    'Short answer',
    'Code',
    'Long answer',
    'Asked mid-chat',
    'Several, with a quote',
    'Long question',
    'Almost empty chat',
  ];

  for (final style in GaiaBtwForkStyle.values) {
    for (final size in const [Size(1400, 900), Size(560, 760)]) {
      testWidgets('${style.label} forks every chat at ${size.width}', (
        tester,
      ) async {
        await pump(tester, size);
        for (final chat in chats) {
          await tapChip(tester, chat);
          // Picking a style plays it: the panel open, then the fork.
          await tapChip(tester, style.label);
          expect(find.byTooltip('Continue as a chat'), findsOneWidget);
          await tester.pump(const Duration(milliseconds: 600));
          await tester.pump(const Duration(milliseconds: 150));
          for (var ms = 0; ms < 3000; ms += 50) {
            await tester.pump(const Duration(milliseconds: 50));
            expect(tester.takeException(), isNull, reason: '$chat at $ms ms');
          }
          expect(find.byTooltip('Continue as a chat'), findsNothing);
          expect(find.textContaining('(btw)'), findsWidgets);
        }
        await tester.pumpWidget(const SizedBox());
      });
    }
  }

  testWidgets('opens from the menu, and closing it mid-play ends its slow '
      'motion', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: const Scaffold(body: GaiaBtwForkStudies()),
      ),
    );
    await tester.tap(find.text('Open the showcase'));
    await tester.pumpAndSettle();
    await tapChip(tester, '¼×');
    expect(timeDilation, 4);
    await tester.tap(find.byTooltip('Continue as a chat'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.byTooltip('Close'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(find.byType(GaiaBtwForkShowcase), findsNothing);
    expect(timeDilation, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the panel waits for the fork, but not as it is now', (
    tester,
  ) async {
    await pump(tester, const Size(1400, 900));
    await tapChip(tester, '1 s');
    Future<void> midway(String style) async {
      await tapChip(tester, style);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 500));
    }

    await midway('Glide');
    expect(find.text('Forking…'), findsOneWidget);
    await midway('Current');
    expect(find.text('Forking…'), findsNothing);
    expect(find.byTooltip('Continue as a chat'), findsNothing);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpWidget(const SizedBox());
  });
}
