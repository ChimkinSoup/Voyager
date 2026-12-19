import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/features/gaia/adapters/claude_code/claude_code_events.dart';
import 'package:flutter/material.dart';
import 'package:voyager/features/gaia/companion/gaia_activity_chip.dart';
import 'package:voyager/features/gaia/companion/gaia_app.dart';
import 'package:voyager/features/gaia/companion/gaia_btw.dart';
import 'package:voyager/features/gaia/companion/gaia_button.dart';
import 'package:voyager/features/gaia/companion/gaia_composer_box.dart';
import 'package:voyager/features/gaia/companion/gaia_controller.dart';
import 'package:voyager/features/gaia/companion/gaia_debug.dart';
import 'package:voyager/features/gaia/companion/gaia_file_card.dart';
import 'package:voyager/features/gaia/companion/gaia_markdown.dart';
import 'package:voyager/features/gaia/companion/gaia_notch.dart';
import 'package:voyager/features/gaia/companion/gaia_orb.dart';
import 'package:voyager/features/gaia/companion/gaia_steady_list.dart';
import 'package:voyager/features/gaia/companion/gaia_text_field.dart';
import 'package:voyager/features/gaia/companion/gaia_window.dart';
import 'package:voyager/features/gaia/gaia_text_settings.dart';

import 'fakes/gaia_fakes.dart';

/// The side questions' chip and dock (GAIA_BTW_HLD.md §8): the chip opens
/// them at the newest, Up and Down move along them, and X clears them.
void main() {
  final at = DateTime.utc(2026, 11, 9);

  GaiaBtw btw(String id, String question, String answer, int minutes) =>
      GaiaBtw(
        id: id,
        chatId: 'c1',
        question: question,
        answer: answer,
        status: GaiaMessageStatus.complete,
        anchorSeq: 1,
        deviceId: 'laptop',
        createdAt: at.add(Duration(minutes: minutes)),
        updatedAt: at.add(Duration(minutes: minutes)),
      );

  late List<String> requests;
  late List<GaiaBtw> stored;
  late FakeClaudeRunner runner;

  Future<GaiaController> pump(
    WidgetTester tester, {
    int count = 2,
    List<GaiaBtw>? btws,
    List<GaiaMessage> messages = const [],
    Size size = const Size(1100, 800),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('window_manager'),
      (call) async => false,
    );
    requests = [];
    stored =
        btws ??
        (count == 2
            ? [
                btw('b1', 'Older question?', 'Older answer.', 0),
                btw('b2', 'Newer question?', 'Newer answer.', 1),
              ]
            : [
                for (var i = 1; i <= count; i++)
                  btw('b$i', 'Question $i?', 'Answer $i.', i),
              ]);
    late FakeGaiaPipe companion;
    final main = FakeGaiaPipe.main();
    main
      ..onLaunch = (end, _) {
        companion = end;
      }
      ..onRequest = (method, params) async {
        requests.add(method);
        switch (method) {
          case 'hello':
            return {
              'aborted': false,
              'accent': 0xFF7C9EFF,
              'deviceId': 'laptop',
              'settings': GaiaSettings.initial().toJson(),
            };
          case 'chats':
            return [
              GaiaChat(
                id: 'c1',
                title: 'Parser',
                createdAt: at,
                updatedAt: at,
                lastMessageAt: at,
                tier: GaiaTier.standard,
              ).toJson(),
            ];
          case 'messages':
            return [for (final message in messages) message.toJson()];
          case 'btws':
            return [for (final btw in stored) btw.toJson()];
          case 'clearBtws':
            final ids = [for (final btw in stored) btw.id];
            stored = [];
            return ids;
          case 'drafts':
            return <Object?>[];
          case 'remember':
            return {'saved': true};
        }
        return null;
      };
    await main.startCompanion();
    runner = FakeClaudeRunner();
    final controller = GaiaController(
      pipe: companion,
      window: FakeGaiaWindow(),
      runners: {kGaiaClaudeCodeAdapter: runner},
      cliVersions: {kGaiaClaudeCodeAdapter: () async => (2, 1, 310)},
      exit: (_) {},
    );
    await tester.runAsync(() async {
      await controller.start();
      await controller.openWindow();
      await controller.selectChat('c1');
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpWidget(GaiaApp(controller: controller));
    await tester.pump(const Duration(seconds: 1));
    return controller;
  }

  String answerShown(WidgetTester tester) =>
      tester.widget<GaiaMarkdown>(find.byType(GaiaMarkdown).last).text;

  testWidgets('the settings panel covers what floats over the chat', (
    tester,
  ) async {
    final controller = await pump(tester);
    Future<void> openPanel() async {
      await tester.runAsync(() => controller.openPanel());
      await tester.pump(const Duration(seconds: 1));
    }

    await tester.tap(find.text('2 btws'));
    await tester.pumpAndSettle();
    final dock = find.text('Newer question?');
    expect(dock.hitTestable(), findsWidgets);
    await openPanel();
    expect(dock.hitTestable(), findsNothing);
    controller.closePanel();
    await tester.pump(const Duration(seconds: 1));

    // Open in a floater, the palette is still open in the Gaia window the
    // panel brings up.
    await tester.runAsync(() => controller.onHotkey('large'));
    controller.draft.text = '/';
    controller.draft.selection = const TextSelection.collapsed(offset: 1);
    await tester.pump(const Duration(seconds: 1));
    final row = find.descendant(
      of: find.byType(GaiaPalette),
      matching: find.textContaining('/', findRichText: true),
    );
    expect(row.hitTestable(), findsWidgets);
    await openPanel();
    expect(controller.layout, GaiaMode.window);
    expect(row.hitTestable(), findsNothing);

    // Kept underneath, for when it closes.
    controller.closePanel();
    await tester.pump(const Duration(seconds: 1));
    expect(row.hitTestable(), findsWidgets);
  });

  testWidgets('a right-click menu closes as the settings panel opens', (
    tester,
  ) async {
    final controller = await pump(tester);
    await tester.tap(
      find.text('Parser').first,
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(GaiaMenu), findsOneWidget);
    await tester.runAsync(() => controller.openPanel());
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(GaiaMenu), findsNothing);
  });

  testWidgets('the chip opens them at the newest; the keys move and clear', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('2 btws'), findsOneWidget);
    final field = tester.getRect(find.byType(GaiaComposerBox));

    await tester.tap(find.text('2 btws'));
    await tester.pumpAndSettle();
    expect(find.text('Newer question?'), findsWidgets);
    expect(answerShown(tester), 'Newer answer.');

    // Floating on the field's top edge, as wide as it, with nothing pushed
    // up and no dialog over the chat; its clear is Gaia's.
    expect(find.byType(ModalBarrier), findsOneWidget);
    expect(tester.getRect(find.byType(GaiaComposerBox)), field);
    // On the box itself, inside the room its glow takes.
    final dock = tester.getRect(find.byType(GaiaBtwDock));
    expect(dock.bottom, field.top + kGaiaFieldGlow);
    expect(dock.left, field.left + kGaiaFieldGlow);
    expect(dock.right, field.right - kGaiaFieldGlow);
    expect(
      find.descendant(
        of: find.byTooltip('Clear history (Alt+X)'),
        matching: find.byType(GaiaButton),
      ),
      findsOneWidget,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(answerShown(tester), 'Older answer.');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(answerShown(tester), 'Newer answer.');

    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyX);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    expect(requests, contains('clearBtws'));
    expect(
      find.text(
        'No side questions in this chat yet. Ask one with /btw <question>.',
      ),
      findsOneWidget,
    );
    expect(find.text('Cleared side questions'), findsOneWidget);

    // Esc closes it; with none left, so does the chip.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('2 btws'), findsNothing);
  });

  testWidgets('five show; Up and Down from the composer move along them, '
      'scrolling the one selected into view', (tester) async {
    await pump(tester, count: 8);
    await tester.tap(find.text('8 btws'));
    await tester.pumpAndSettle();
    final list = find.descendant(
      of: find.byType(GaiaBtwDock),
      matching: find.byType(ListView),
    );
    bool shown(String question) {
      final row = find.descendant(of: list, matching: find.text(question));
      if (row.evaluate().isEmpty) return false;
      final box = tester.getRect(list);
      final rect = tester.getRect(row);
      return rect.top >= box.top && rect.bottom <= box.bottom;
    }

    // Newest first: 8 down to 4 in view, 3 below.
    expect([
      for (var i = 8; i >= 4; i--) shown('Question $i?'),
    ], everyElement(isTrue));
    expect(shown('Question 3?'), isFalse);

    // In the composer, the arrows still go to them.
    await tester.tap(find.byType(GaiaTextField));
    await tester.pumpAndSettle();
    for (var i = 0; i < 6; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    expect(answerShown(tester), 'Answer 2.');
    expect(shown('Question 2?'), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(answerShown(tester), 'Answer 3.');
  });

  testWidgets('a letter types rather than acting; a wrapped draft keeps the '
      'arrows; Esc from the composer closes them', (tester) async {
    final controller = await pump(tester);
    await tester.tap(find.text('2 btws'));
    await tester.pumpAndSettle();

    // From the panel, F goes to the composer, not to a fork.
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.pumpAndSettle();
    expect(controller.draft.text, 'f');
    expect(find.byType(GaiaBtwDock), findsOneWidget);
    expect(answerShown(tester), 'Newer answer.');

    // A draft wrapped over lines, with none broken: Down is the caret's.
    await tester.enterText(find.byType(GaiaTextField), 'word ' * 80);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(answerShown(tester), 'Newer answer.');

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(GaiaMarkdown), findsNothing);
  });

  testWidgets('with Vim, Esc in Insert goes to Normal; the next closes them', (
    tester,
  ) async {
    final controller = await pump(tester);
    controller.textSettings.value = const GaiaTextSettings(vim: true);
    await tester.pumpAndSettle();
    await tester.tap(find.text('2 btws'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(GaiaTextField));
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('NORMAL'), findsOneWidget);
    expect(find.byType(GaiaBtwDock), findsOneWidget);
    expect(answerShown(tester), 'Newer answer.');

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(GaiaMarkdown), findsNothing);
  });

  testWidgets('a shorter answer shows whole, with no scrollbar', (
    tester,
  ) async {
    final long = [for (var i = 1; i <= 9; i++) 'Paragraph $i of it.'];
    final controller = await pump(
      tester,
      btws: [btw('b1', 'Long?', long.join('\n\n'), 0)],
      size: const Size(1100, 560),
    );
    controller.openBtws();
    await tester.pumpAndSettle();
    expect(answerShown(tester), long.join('\n\n'));

    final answer = find.descendant(
      of: find.byType(GaiaBtwDock),
      matching: find.byType(SingleChildScrollView),
    );
    final position = tester
        .state<ScrollableState>(
          find.descendant(of: answer, matching: find.byType(Scrollable)).first,
        )
        .position;
    expect(position.maxScrollExtent, 0);
    expect(
      find.descendant(of: answer, matching: find.byType(Scrollbar)),
      findsNothing,
    );
    // Under the header still.
    expect(tester.getRect(find.byType(GaiaBtwDock)).top, greaterThan(53));
  });

  testWidgets('a long answer stops at 420px and scrolls, the list aside', (
    tester,
  ) async {
    final long = [for (var i = 1; i <= 40; i++) 'Paragraph $i of it.'];
    final controller = await pump(
      tester,
      btws: [
        btw('b1', 'Short?', 'Short.', 0),
        btw('b2', 'Long?', long.join('\n\n'), 1),
      ],
      size: const Size(1100, 1200),
    );
    controller.openBtws();
    await tester.pumpAndSettle();
    expect(answerShown(tester), long.join('\n\n'));

    final answer = find.descendant(
      of: find.byType(GaiaBtwDock),
      matching: find.byType(SingleChildScrollView),
    );
    expect(tester.getSize(answer).height, 420);
    final position = tester
        .state<ScrollableState>(
          find.descendant(of: answer, matching: find.byType(Scrollable)).first,
        )
        .position;
    expect(position.maxScrollExtent, greaterThan(0));
  });

  testWidgets('a streaming answer stays at its end, unless scrolled up', (
    tester,
  ) async {
    final controller = await pump(tester, btws: []);
    runner.turns.add([
      const ClaudeTextStart(),
      const ClaudeTextDelta('Paragraph 0.'),
    ]);
    controller.send('/btw a long one?');
    await tester.pump(const Duration(seconds: 1));
    final id = controller.btwsFor('c1').single.id;
    final position = tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.descendant(
                  of: find.byType(GaiaBtwDock),
                  matching: find.byType(SingleChildScrollView),
                ),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;
    Future<void> stream(int from, {bool follows = true}) async {
      for (var i = from; i < from + 20; i++) {
        runner.play('btw:$id', ClaudeTextDelta('\n\nParagraph $i.'));
        // In the very frame it grows: never painted past its end.
        await tester.pump();
        if (follows) expect(position.pixels, position.maxScrollExtent);
      }
    }

    await stream(1);
    expect(position.maxScrollExtent, greaterThan(0));
    expect(position.pixels, position.maxScrollExtent);

    // Scrolled up, it's left there.
    await tester.drag(
      find.descendant(
        of: find.byType(GaiaBtwDock),
        matching: find.byType(SingleChildScrollView),
      ),
      const Offset(0, 200),
    );
    await tester.pump();
    final at = position.pixels;
    expect(at, lessThan(position.maxScrollExtent));
    await stream(21, follows: false);
    expect(position.pixels, at);

    // Back at the end, it follows again.
    position.jumpTo(position.maxScrollExtent);
    await stream(41);
    expect(position.pixels, position.maxScrollExtent);
    await controller.stopBtw(id);
    await tester.pump();
  });

  testWidgets('one held up says so, until it answers', (tester) async {
    final controller = await pump(tester, btws: []);
    runner.turns.add([]);
    controller.send('/btw a stalled one?');
    await tester.pump(const Duration(seconds: 1));
    final id = controller.btwsFor('c1').single.id;
    final quiet = find.textContaining('the connection may have dropped');
    expect(find.text('Answering…'), findsOneWidget);
    expect(quiet, findsNothing);

    // Nothing at all from the CLI: asked again, once.
    await tester.pump(const Duration(seconds: 20));
    expect(quiet, findsOneWidget);
    expect(find.text('Answering…'), findsNothing);
    runner.turns.add([]);
    await tester.pump(const Duration(seconds: 23));
    expect(runner.sent, hasLength(1));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(find.text('No response, asked again. Waiting…'), findsOneWidget);
    expect(runner.stopped, ['btw:$id']);
    expect(runner.sent, hasLength(2));
    expect(runner.sent.last.prompt, runner.sent.first.prompt);
    await tester.pump(const Duration(seconds: 60));
    expect(runner.sent, hasLength(2));
    expect(find.text('No response, asked again. Waiting…'), findsOneWidget);

    // It noticed.
    runner.play('btw:$id', const ClaudeRetry(attempt: 1, maxRetries: 10));
    await tester.pump();
    expect(find.text('Connection lost, retrying (1/10)…'), findsOneWidget);
    expect(quiet, findsNothing);

    // Thinking, however long, isn't a stall.
    runner.play('btw:$id', const ClaudeMessageStart());
    await tester.pump(const Duration(seconds: 60));
    expect(find.text('Answering…'), findsOneWidget);

    // Cut off partway, then quiet, then answered.
    runner.play('btw:$id', const ClaudeTextStart(block: 0));
    runner.play('btw:$id', const ClaudeTextDelta('Half'));
    await tester.pump(const Duration(seconds: 3));
    final waiting = find.textContaining('Waiting for more…');
    expect(waiting, findsNothing);
    await tester.pump(const Duration(seconds: 2));
    expect(waiting, findsOneWidget);
    await tester.pump(const Duration(seconds: 15));
    expect(quiet, findsOneWidget);
    expect(waiting, findsNothing);
    runner.play('btw:$id', const ClaudeAbandoned(0));
    await tester.pump();
    expect(find.text('Connection dropped, retrying…'), findsOneWidget);
    runner.play('btw:$id', const ClaudeTextDelta('Whole'));
    await tester.pump();
    expect(find.textContaining('dropped'), findsNothing);
    expect(answerShown(tester), 'Whole');

    await controller.stopBtw(id);
    await tester.pump(const Duration(seconds: 30));
    expect(find.textContaining('dropped'), findsNothing);
  });

  testWidgets("a reply whose text goes quiet says so and its orb thinks, until "
      'more comes (BUG-798)', (tester) async {
    final controller = await pump(tester, btws: []);
    runner.turns.add([
      const ClaudeMessageStart(),
      const ClaudeTextStart(block: 0),
      const ClaudeTextDelta('Half'),
    ]);
    unawaited(controller.send('a question'));
    // Real time too: a run's start writes files.
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    final waiting = find.textContaining('Waiting for more…');
    GaiaOrbState orb() => tester
        .widgetList<GaiaOrb>(find.byType(GaiaOrb))
        .lastWhere((orb) => orb.state != GaiaOrbState.glyph)
        .state;
    expect(waiting, findsNothing);
    expect(orb(), GaiaOrbState.speaking);

    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(waiting, findsOneWidget);
    expect(orb(), GaiaOrbState.thinking);

    // A retry says more.
    runner.play('c1', const ClaudeRetry(attempt: 1, maxRetries: 10));
    await tester.pump();
    expect(waiting, findsNothing);
    expect(find.text('Connection lost, retrying (1/10)…'), findsOneWidget);

    runner.play('c1', const ClaudeTextDelta(' and whole'));
    await tester.pump();
    expect(waiting, findsNothing);
    expect(orb(), GaiaOrbState.speaking);

    // A tool running isn't text gone quiet.
    runner.play('c1', const ClaudeToolUse('Bash', id: 't1', block: 1));
    await tester.pump(const Duration(seconds: 10));
    expect(waiting, findsNothing);
    unawaited(controller.stop('c1'));
    await tester.pump(const Duration(seconds: 10));
    expect(waiting, findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(hours: 3));
  });

  testWidgets('stopped as it is asked again, it is not', (tester) async {
    final controller = await pump(tester, btws: []);
    runner.turns.add([]);
    controller.send('/btw a stalled one?');
    await tester.pump(const Duration(seconds: 1));
    final id = controller.btwsFor('c1').single.id;
    await controller.stopBtw(id);
    await tester.pump(const Duration(seconds: 60));
    expect(runner.sent, hasLength(1));
  });

  testWidgets('one thinking past 30 seconds is not asked again', (
    tester,
  ) async {
    final controller = await pump(tester, btws: []);
    runner.turns.add([const ClaudeMessageStart()]);
    controller.send('/btw a hard one?');
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 60));
    expect(runner.sent, hasLength(1));
    expect(find.text('Answering…'), findsOneWidget);
    await controller.stopBtw(controller.btwsFor('c1').single.id);
    await tester.pump();
  });

  testWidgets('the debug menu shows each thing that holds one up', (
    tester,
  ) async {
    final controller = await pump(tester, btws: []);
    controller.previewBtws();
    await tester.pump(const Duration(seconds: 1));
    // Up from the newest, past the one streaming.
    for (final line in [
      'API Error: Unable to connect',
      'Connection dropped, retrying…',
      'API error 529, retrying in',
      'Connection lost, retrying now (3/10)…',
      'Connection lost, retrying in',
      'No response, asked again. Waiting…',
      'Waiting for more…',
      'No response for a while',
      'No response for a while',
      'Answering…',
      'Answering on Laptop…',
    ]) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining(line), findsOneWidget, reason: line);
    }
    await controller.clearBtws();
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('retrying'), findsNothing);
  });

  testWidgets('a failed or stopped one has Retry, which asks it again as a new '
      "one, with its quotes and not the draft's", (tester) async {
    final controller = await pump(
      tester,
      btws: [
        btw('b1', 'Answered?', 'Yes.', 0),
        GaiaBtw(
          id: 'b2',
          chatId: 'c1',
          question: 'Failed?',
          quotes: const [
            GaiaQuotePart(role: GaiaMessageRole.user, text: 'its own'),
          ],
          status: GaiaMessageStatus.error,
          error: 'boom',
          anchorSeq: 1,
          deviceId: 'laptop',
          createdAt: at.add(const Duration(minutes: 1)),
          updatedAt: at.add(const Duration(minutes: 1)),
        ),
      ],
    );
    controller.openBtws();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('boom'), findsOneWidget);
    controller.draftQuotes.add(
      const GaiaQuotePart(role: GaiaMessageRole.user, text: 'the draft'),
    );

    runner.turns.add([]);
    await tester.tap(find.text('Retry'));
    await tester.pump(const Duration(seconds: 1));
    final again = controller.btwsFor('c1').last;
    expect(again.id, isNot('b2'));
    expect(again.question, 'Failed?');
    expect(again.quotes.single.text, 'its own');
    expect(runner.sent.single.prompt, contains('its own'));
    expect(controller.draftQuotes.single.text, 'the draft');
    expect(controller.btwsFor('c1')[1].status, GaiaMessageStatus.error);
    // The panel's at the new one, with no Retry while it answers.
    expect(find.text('Answering…'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);

    // Stopped, as it's stored.
    stored.add(again.copyWith(status: GaiaMessageStatus.cancelled));
    await controller.stopBtw(again.id);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Stopped.'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);

    await controller.revealBtw('c1', 'b1');
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Yes.'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('a row lights under the mouse', (tester) async {
    await pump(tester);
    await tester.tap(find.text('2 btws'));
    await tester.pumpAndSettle();
    Color? color() =>
        tester.widget<Text>(find.text('Older question?')).style?.color;
    expect(color(), isNot(Colors.white));

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.text('Older question?')));
    await tester.pumpAndSettle();
    expect(color(), Colors.white);
  });

  testWidgets('a code block\'s copy button shows its tooltip on hover', (
    tester,
  ) async {
    await pump(
      tester,
      btws: [btw('b1', 'Code?', 'Here:\n\n```\nfoo()\n```', 0)],
    );
    await tester.tap(find.text('1 btw'));
    await tester.pumpAndSettle();

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.byTooltip('Copy code')));
    // Past Gaia's tooltip wait.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Copy code'), findsOneWidget);
  });

  // The composer's chips float over the chat's foot (GAIA_BTW_HLD.md §8.2).
  final chat = [
    for (var seq = 1; seq <= 20; seq++)
      GaiaMessage(
        id: 'm$seq',
        chatId: 'c1',
        seq: seq,
        role: seq.isOdd ? GaiaMessageRole.user : GaiaMessageRole.assistant,
        parts: [
          GaiaTextPart(
            [for (var i = 0; i < 6; i++) 'line $i of $seq'].join('\n\n'),
          ),
        ],
        status: GaiaMessageStatus.complete,
        createdAt: at,
        updatedAt: at,
      ),
  ];
  Rect lastLine(WidgetTester tester) => tester.getRect(
    find.textContaining('line 5 of 20', findRichText: true).last,
  );

  testWidgets('at the bottom, the last message clears the chips by as much '
      'as it clears the field without them', (tester) async {
    await pump(tester, btws: [], messages: chat);
    await tester.pumpAndSettle();
    final field = tester.getRect(find.byType(GaiaComposerBox));
    final bare = field.top - lastLine(tester).bottom;

    await pump(tester, messages: chat);
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(GaiaComposerBox)), field);
    // As far under the top chip as under the field without it.
    final chip = tester.getRect(find.byType(GaiaBtwChip));
    expect(chip.top - lastLine(tester).bottom, closeTo(bare, 0.5));
  });

  testWidgets('scrolled up, the text runs under the chips, and stays put '
      'as one comes', (tester) async {
    final controller = await pump(tester, messages: chat);
    await tester.pumpAndSettle();
    await tester.drag(find.byType(GaiaSteadyList), const Offset(0, 300));
    await tester.pumpAndSettle();
    final field = tester.getRect(find.byType(GaiaComposerBox));
    final chip = tester.getRect(find.text('2 btws'));
    // The list runs on down to the field, under the chips.
    expect(
      tester.getRect(find.byType(GaiaSteadyList)).bottom,
      closeTo(field.top, 0.5),
    );
    expect(chip.bottom, lessThan(field.top));
    final line = find.textContaining('line 0 of 19', findRichText: true);
    final before = tester.getRect(line.last);

    controller.attachMessage(chat[3]);
    await tester.pumpAndSettle();
    expect(tester.getRect(line.last), before);
    // Still clickable over the text.
    await tester.tap(find.text('2 btws'));
    await tester.pumpAndSettle();
    expect(answerShown(tester), 'Newer answer.');
  });

  testWidgets("the draft's attachments and context are in the composer's box, "
      'under the btw chip', (tester) async {
    final controller = await pump(tester, messages: chat);
    await tester.pumpAndSettle();
    final bare = tester.getRect(find.byType(GaiaComposerBox));
    await controller.attachPaths(['C:/notes.txt']);
    controller.attachMessage(chat.first);
    await tester.pumpAndSettle();

    final box = tester.getRect(find.byType(GaiaComposerBox));
    final file = tester.getRect(find.byType(GaiaFileCard));
    final quote = tester.getRect(
      find.descendant(
        of: find.byType(GaiaComposerBox),
        matching: find.byIcon(Icons.format_quote),
      ),
    );
    final text = tester.getRect(find.byType(GaiaTextField));
    expect(box.bottom, bare.bottom);
    expect(tester.getRect(find.byType(GaiaBtwChip)).bottom, box.top - 8);
    expect(file.top, greaterThan(box.top));
    expect(quote.top, greaterThan(file.bottom));
    expect(text.top, greaterThan(quote.bottom));
    // The file's name stops short of its close button.
    expect(
      tester.getRect(find.text('notes.txt')).right,
      lessThan(
        tester
            .getRect(
              find.descendant(
                of: find.byType(GaiaFileCard),
                matching: find.byType(GaiaButton),
              ),
            )
            .left,
      ),
    );

    // Part of the field: a click between them goes to the text, and taking
    // one off leaves it there.
    bool focused() => tester
        .state<EditableTextState>(
          find.descendant(
            of: find.byType(GaiaComposerBox),
            matching: find.byType(EditableText),
          ),
        )
        .widget
        .focusNode
        .hasFocus;
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    expect(focused(), isFalse);
    await tester.tapAt(Offset(box.right - 20, file.center.dy));
    await tester.pump();
    expect(focused(), isTrue);
    await tester.tap(
      find.descendant(
        of: find.byType(GaiaFileCard),
        matching: find.byType(GaiaButton),
      ),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(controller.draftFiles, isEmpty);
    expect(focused(), isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('many attachments scroll in a small window', (tester) async {
    final controller = await pump(
      tester,
      messages: chat,
      size: const Size(420, 480),
    );
    await controller.attachPaths([for (var i = 0; i < 12; i++) 'C:/f$i.txt']);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final box = tester.getRect(find.byType(GaiaComposerBox));
    expect(box.height, lessThan(300));
    expect(
      tester.getRect(find.byType(GaiaFileCard).last).top,
      greaterThan(box.bottom),
    );

    // At the window's smallest, with the text at its tallest.
    tester.view.physicalSize = const Size(420, 360);
    controller.draft.text = List.filled(9, 'line').join('\n');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      tester.getRect(find.byType(GaiaTextField)).bottom,
      lessThanOrEqualTo(tester.getRect(find.byType(GaiaComposerBox)).bottom),
    );
    // The undo history's timer.
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('scrolled up, the to-bottom button rises only over what floats '
      'under it', (tester) async {
    final controller = await pump(tester, messages: chat);
    await tester.pumpAndSettle();
    await tester.drag(find.byType(GaiaSteadyList), const Offset(0, 300));
    await tester.pumpAndSettle();
    Rect button() => tester.getRect(
      find
          .ancestor(
            of: find.byIcon(Icons.keyboard_double_arrow_down_rounded),
            matching: find.byType(Material),
          )
          .first,
    );
    final field = tester.getRect(find.byType(GaiaComposerBox));
    // The btws chip is off to the left: nothing's under it.
    expect(button().bottom, closeTo(field.top - 20, 0.5));

    // A quote goes in the composer's box, which it stays over.
    controller.attachMessage(
      chat.first.copyWith(parts: [GaiaTextPart('a long quote ' * 20)]),
    );
    await tester.pumpAndSettle();
    final box = tester.getRect(find.byType(GaiaComposerBox));
    expect(box.top, lessThan(field.top));
    expect(button().bottom, closeTo(box.top - 20, 0.5));

    // In a narrow window the chips run under it.
    tester.view.physicalSize = const Size(380, 800);
    await controller.toggleDrain();
    await tester.pumpAndSettle();
    final chip = tester.getRect(find.byType(GaiaBtwChip));
    expect(chip.right, greaterThan(button().left));
    expect(button().bottom, closeTo(chip.top - 20, 0.5));
  });

  testWidgets('the arrows move along them', (tester) async {
    await pump(tester);
    await tester.tap(find.text('2 btws'));
    await tester.pumpAndSettle();
    expect(find.text('Older question?'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(answerShown(tester), 'Older answer.');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
  });

  testWidgets('/btw alone opens them', (tester) async {
    final controller = await pump(tester);
    controller.send('/btw');
    await tester.pumpAndSettle();
    expect(answerShown(tester), 'Newer answer.');
  });

  testWidgets('/btw picked from the palette with no question opens them', (
    tester,
  ) async {
    final controller = await pump(tester);
    await tester.enterText(find.byType(GaiaTextField), '/btw');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(GaiaMarkdown), findsWidgets);
    expect(answerShown(tester), 'Newer answer.');
    expect(controller.draft.text, '');
  });

  testWidgets('/btw picked over only a quote chip fills in /btw, for the '
      'question to follow', (tester) async {
    final controller = await pump(tester);
    final at = DateTime.utc(2026, 12, 11);
    controller.attachMessage(
      GaiaMessage(
        id: 'quoted',
        chatId: 'c1',
        seq: 1,
        role: GaiaMessageRole.assistant,
        parts: const [GaiaTextPart('a quote')],
        status: GaiaMessageStatus.complete,
        createdAt: at,
        updatedAt: at,
      ),
    );
    await tester.enterText(find.byType(GaiaTextField), '/btw');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(controller.btwPanelOpen, isFalse);
    expect(controller.draft.text, '/btw ');
    expect(controller.draftQuotes.single.text, 'a quote');
    // Past the undo history's half-second throttle on the last edit.
    await tester.pump(const Duration(milliseconds: 500));
  });

  testWidgets('a quote on a card opens to the whole of it', (tester) async {
    await pump(
      tester,
      btws: [
        btw('b1', 'Older question?', 'Older answer.', 0),
        GaiaBtw(
          id: 'b2',
          chatId: 'c1',
          question: 'Newer question?',
          answer: 'Newer answer.',
          status: GaiaMessageStatus.complete,
          anchorSeq: 1,
          deviceId: 'laptop',
          createdAt: at.add(const Duration(minutes: 1)),
          updatedAt: at.add(const Duration(minutes: 1)),
          quotes: const [
            GaiaQuotePart(
              role: GaiaMessageRole.assistant,
              text: 'Quoted\n\nIn full',
            ),
          ],
        ),
      ],
    );
    await tester.tap(find.text('2 btws'));
    await tester.pumpAndSettle();
    final shown = find.byWidgetPredicate(
      (widget) => widget is RichText && widget.text.toPlainText() == 'In full',
    );
    expect(shown, findsNothing);
    await tester.tap(find.textContaining('Quoted'));
    await tester.pumpAndSettle();
    expect(shown, findsOneWidget);
    // As wide as the card's question, however short its lines.
    final block = find
        .ancestor(of: shown, matching: find.byType(Container))
        .first;
    expect(
      tester.getSize(block).width,
      tester.getSize(find.text('Newer question?').last).width,
    );
  });

  testWidgets('/btw typed again, while they show, closes them', (tester) async {
    final controller = await pump(tester);
    Future<void> typeBtw() async {
      await tester.enterText(find.byType(GaiaTextField), '/btw');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
    }

    await typeBtw();
    expect(controller.btwPanelOpen, isTrue);
    await typeBtw();
    expect(controller.btwPanelOpen, isFalse);
    expect(controller.draft.text, '');
    await typeBtw();
    expect(controller.btwPanelOpen, isTrue);
  });

  testWidgets('Esc slides them away; closed from the palette, they go at '
      'once', (tester) async {
    await pump(tester);
    final dock = find.text('Newer question?');
    await tester.tap(find.text('2 btws'));
    await tester.pumpAndSettle();

    // By Esc: still there a few frames in, on their way out.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(dock, findsWidgets);
    await tester.pumpAndSettle();
    expect(dock, findsNothing);

    // By /btw from the palette: gone as it's sent, never back out from
    // under the palette to leave.
    await tester.tap(find.text('2 btws'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(GaiaTextField), '/btw');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(dock, findsNothing);
    await tester.pumpAndSettle();
    // Past the undo history's half-second throttle on the last edit.
    await tester.pump(const Duration(milliseconds: 500));
  });

  testWidgets('/btw picked after a draft keeps its trailing space', (
    tester,
  ) async {
    final controller = await pump(tester);
    Future<void> pick(String text) async {
      await tester.enterText(find.byType(GaiaTextField), text);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
    }

    await pick('hi /btw');
    expect(controller.draft.text, '/btw hi ');
    // Picked again, it comes off.
    await pick('/btw hi /btw');
    expect(controller.draft.text, 'hi ');
    // Past the undo history's half-second throttle on the last edit.
    await tester.pump(const Duration(milliseconds: 500));
  });

  testWidgets('the palette stands in for them while it shows', (tester) async {
    final controller = await pump(tester);
    await tester.tap(find.text('2 btws'));
    await tester.pumpAndSettle();
    expect(find.byType(GaiaMarkdown), findsWidgets);

    await tester.enterText(find.byType(GaiaTextField), '/');
    await tester.pump();
    expect(find.byType(GaiaPalette), findsOneWidget);
    expect(find.byType(GaiaMarkdown), findsNothing);
    expect(controller.btwPanelOpen, isTrue);

    await tester.enterText(find.byType(GaiaTextField), '');
    await tester.pumpAndSettle();
    expect(find.byType(GaiaPalette), findsNothing);
    expect(answerShown(tester), 'Newer answer.');
    // Past the undo history's half-second throttle on the last edit.
    await tester.pump(const Duration(milliseconds: 500));
  });

  for (final motion in GaiaLiftMotion.values) {
    testWidgets('they come in as they open (${motion.name}), but neither they '
        'nor the palette animates as one stands in for the other', (
      tester,
    ) async {
      final controller = await pump(tester);
      await controller.debug.setLiftMotion(motion);
      await tester.tap(find.text('2 btws'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      final coming = tester.getSize(find.byType(GaiaBtwDock)).height;
      final clip = find.descendant(
        of: find.byType(GaiaBtwDock),
        matching: find.byType(ClipRect),
      );
      final comingWidth = tester.getSize(clip.first).width;
      final fading = tester
          .widget<Opacity>(
            find
                .descendant(
                  of: find.byType(GaiaBtwDock),
                  matching: find.byType(Opacity),
                )
                .first,
          )
          .opacity;
      await tester.pumpAndSettle();
      final open = tester.getSize(find.byType(GaiaBtwDock)).height;
      switch (motion) {
        case GaiaLiftMotion.slide:
          expect(coming, lessThan(open));
        case GaiaLiftMotion.lift:
          // At its size from the start, fading in as it rises.
          expect(coming, open);
          expect(fading, inExclusiveRange(0, 1));
      }
      // Full width from the start: they come up, not out of a corner.
      expect(comingWidth, tester.getSize(clip.first).width);

      // On the field, over the chip.
      final bottom = tester.getRect(find.byType(GaiaBtwDock)).bottom;

      await tester.enterText(find.byType(GaiaTextField), '/');
      await tester.pump();
      final first = tester.getSize(find.byType(GaiaPalette));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(GaiaPalette)), first);
      // Just where they were, not up over the chip as it is without them.
      expect(tester.getRect(find.byType(GaiaPalette)).bottom, bottom);

      await tester.enterText(find.byType(GaiaTextField), '');
      await tester.pump();
      expect(tester.getSize(find.byType(GaiaBtwDock)).height, open);
      await tester.pumpAndSettle();
      // Past the undo history's half-second throttle on the last edit.
      await tester.pump(const Duration(milliseconds: 500));
    });
  }

  testWidgets('a click in the composer keeps them open; one outside both '
      'closes them', (tester) async {
    final controller = await pump(tester);
    await tester.tap(find.text('2 btws'));
    await tester.pumpAndSettle();
    expect(controller.btwPanelOpen, isTrue);

    await tester.tap(find.byType(GaiaTextField));
    await tester.pumpAndSettle();
    expect(controller.btwPanelOpen, isTrue);

    await tester.tapAt(const Offset(550, 120));
    await tester.pumpAndSettle();
    expect(controller.btwPanelOpen, isFalse);
    expect(find.byType(GaiaMarkdown), findsNothing);
  });

  testWidgets('they open again at the one last viewed', (tester) async {
    final controller = await pump(tester);
    controller.openBtws();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(answerShown(tester), 'Older answer.');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    controller.openBtws();
    await tester.pumpAndSettle();
    expect(answerShown(tester), 'Older answer.');
  });

  for (final motion in GaiaLiftMotion.values) {
    testWidgets('they stay open, at the one viewed, from the window to a '
        'floater and back (${motion.name}), without coming in again', (
      tester,
    ) async {
      final controller = await pump(tester);
      await controller.debug.setLiftMotion(motion);
      controller.openBtws();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(answerShown(tester), 'Older answer.');

      for (final key in ['large', 'window']) {
        await tester.runAsync(() => controller.onHotkey(key));
        await tester.pump();
        // Simply there, at once: not rising or fading in again.
        final shown = find.descendant(
          of: find.byType(GaiaBtwDock),
          matching: find.byType(Opacity),
        );
        expect(shown, findsWidgets);
        expect(tester.widget<Opacity>(shown.first).opacity, 1);
        await tester.pumpAndSettle();
        expect(controller.btwPanelOpen, isTrue, reason: key);
        expect(answerShown(tester), 'Older answer.', reason: key);
      }

      // And they close as before.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(controller.btwPanelOpen, isFalse);
      expect(find.byType(GaiaMarkdown), findsNothing);
    });
  }

  testWidgets('what was opened in a reply stays open from the window to a '
      'floater and back; each opens on its own', (tester) async {
    final reply = GaiaMessage(
      id: 'm1',
      chatId: 'c1',
      seq: 1,
      role: GaiaMessageRole.assistant,
      parts: [
        const GaiaActivityPart(['Bash', 'Bash'], details: ['ls -la', 'pwd']),
        const GaiaRecallPart([(id: 'r1', text: 'Likes tea', topic: null)]),
        const GaiaCardPart(
          id: 'card1',
          kind: GaiaCardKind.control,
          state: GaiaCardState.accepted,
          tool: 'activity',
          input: {
            'activity': true,
            'app': 'Gmail',
            'total': 1,
            'steps': [
              {'label': 'Click Button "Archive"', 'resolved': true},
            ],
          },
          answer: {
            'ran': 1,
            'committed': {'steps': 1},
          },
        ),
        const GaiaTextPart('Done.'),
      ],
      status: GaiaMessageStatus.complete,
      createdAt: at,
      updatedAt: at,
    );
    final controller = await pump(tester, messages: [reply]);
    final tools = find.text('ls -la');
    final memory = find.text('Likes tea');
    final steps = find.text('Click Button "Archive"');
    expect(tools, findsNothing);
    expect(memory, findsNothing);
    expect(steps, findsNothing);

    await tester.tap(
      find.descendant(
        of: find.byType(GaiaActivityChip),
        matching: find.byIcon(Icons.build_outlined),
      ),
    );
    await tester.tap(find.text('Recalled 1 memory'));
    await tester.tap(find.text('1 action in Gmail'));
    await tester.pumpAndSettle();
    expect(tools, findsOneWidget);
    expect(memory, findsOneWidget);
    expect(steps, findsOneWidget);

    for (final key in ['large', 'window']) {
      await tester.runAsync(() => controller.onHotkey(key));
      await tester.pumpAndSettle();
      expect(tools, findsOneWidget, reason: key);
      expect(memory, findsOneWidget, reason: key);
      expect(steps, findsOneWidget, reason: key);
    }

    // Closed, they stay closed through it too; and one closed alone leaves
    // the others open.
    await tester.tap(find.text('Recalled 1 memory'));
    await tester.pumpAndSettle();
    await tester.runAsync(() => controller.onHotkey('large'));
    await tester.pumpAndSettle();
    expect(memory, findsNothing);
    expect(tools, findsOneWidget);
    expect(steps, findsOneWidget);
  });

  testWidgets('mid-reply, the button sends /btw, /queue and /remember rather '
      'than stopping the reply', (tester) async {
    final controller = await pump(tester);
    // A reply that hangs, mid-stream.
    runner.turns.add([
      const ClaudeTextStart(),
      const ClaudeTextDelta('Working on it'),
    ]);
    controller.send('Do the thing');
    await tester.pump(const Duration(seconds: 1));
    expect(controller.currentRunning, isTrue);
    expect(find.byIcon(Icons.stop), findsOneWidget);

    controller.draft.text = '/btw what is it doing?';
    await tester.pump();
    runner.turns.add([
      const ClaudeTextStart(),
      const ClaudeTextDelta('Partly'),
    ]);
    // The last: the one fading in over the one going.
    await tester.tap(find.byIcon(Icons.arrow_upward).last);
    await tester.pump(const Duration(seconds: 1));
    expect(runner.stopped, isEmpty);
    expect(controller.currentRunning, isTrue);
    expect(controller.draft.text, '');
    expect(
      controller.btwsFor('c1').map((btw) => btw.question),
      contains('what is it doing?'),
    );

    // So do /queue and /remember, which also never stop the reply.
    for (final (draft, method) in [
      ('/queue then this', 'enqueue'),
      ('/remember I like tea', 'remember'),
    ]) {
      controller.draft.text = draft;
      await tester.pump();
      await tester.tap(find.byIcon(Icons.arrow_upward).last);
      await tester.pump(const Duration(seconds: 1));
      expect(requests, contains(method), reason: draft);
      expect(runner.stopped, isEmpty, reason: draft);
      expect(controller.currentRunning, isTrue, reason: draft);
      expect(controller.draft.text, '', reason: draft);
    }

    // Any other draft: the button is the reply's stop again.
    controller.draft.text = 'later';
    await tester.pump();
    // Once send has faded out.
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(find.byIcon(Icons.arrow_upward), findsNothing);

    // Both runs ended, so none of their timers outlives the test.
    for (final btw in controller.btwsFor('c1')) {
      if (controller.btwRunning(btw.id)) unawaited(controller.stopBtw(btw.id));
    }
    unawaited(controller.stop('c1'));
    await tester.pump(const Duration(seconds: 10));
  });
}
