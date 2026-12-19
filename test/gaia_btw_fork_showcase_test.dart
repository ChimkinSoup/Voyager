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
    'Very long answer',
    'Half-hidden question',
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

  testWidgets('the growing blur forks every chat too', (tester) async {
    await pump(tester, const Size(1400, 900));
    await tapChip(tester, 'Growing');
    for (final style in const ['Soft focus', 'Dissolve']) {
      for (final chat in chats) {
        await tapChip(tester, chat);
        await tapChip(tester, style);
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump(const Duration(milliseconds: 150));
        for (var ms = 0; ms < 3000; ms += 50) {
          await tester.pump(const Duration(milliseconds: 50));
          expect(tester.takeException(), isNull, reason: '$style, $chat');
        }
        expect(find.byTooltip('Continue as a chat'), findsNothing);
      }
    }
    await tester.pumpWidget(const SizedBox());
  });

  for (final (style, stays) in const [
    ('Land, then scroll', false),
    ('Open at the question', true),
  ]) {
    testWidgets('$style lands the question in view', (tester) async {
      await pump(tester, const Size(1400, 900));
      // Its own landing, not the chat opening at the answer's lines.
      await tapChip(tester, 'Held back');
      const question = 'Walk me through a whole bake day, start to finish.';
      for (final chat in const ['Long answer', 'Half-hidden question']) {
        await tapChip(tester, chat);
        await tapChip(tester, style);
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump(const Duration(milliseconds: 150));
        // Landed, and only the new chat's left.
        for (var ms = 0; ms < 800; ms += 50) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        // The chat's header, after the sidebar's row.
        final top = tester
            .getRect(
              find
                  .ancestor(
                    of: find.textContaining('(btw)').last,
                    matching: find.byType(Container),
                  )
                  .first,
            )
            .bottom;
        expect(
          tester.getRect(find.text(question)).top,
          greaterThan(top),
          reason: chat,
        );
        await tester.pump(const Duration(seconds: 1));
        final after = tester.getRect(find.text(question));
        if (stays) {
          expect(after.top, greaterThan(top), reason: chat);
        } else if (chat == 'Long answer') {
          expect(after.bottom, lessThan(top), reason: chat);
        } else {
          // Half of it above the top again.
          expect(after.top, lessThan(top), reason: chat);
          expect(after.bottom, greaterThan(top), reason: chat);
        }
      }
      await tester.pumpWidget(const SizedBox());
    });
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

  testWidgets('the hint says it is forking from the click until the panel '
      'has gone, never back to the keys', (tester) async {
    await pump(tester, const Size(1400, 900));
    await tapChip(tester, '1 s');
    await tapChip(tester, 'Soft focus');
    // The replay's pause, then halfway through making the fork.
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Forking…'), findsOneWidget);
    // Made, and the panel on its way out.
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byTooltip('Continue as a chat'), findsOneWidget);
    expect(find.text('Forking…'), findsOneWidget);
    expect(find.text('Alt+F to fork · Esc to close'), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    expect(find.byTooltip('Continue as a chat'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
