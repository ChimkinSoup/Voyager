import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kDoubleTapTimeout;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/core/media/media_clipboard.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/features/gaia/adapters/claude_code/claude_code_events.dart';
import 'package:voyager/features/gaia/companion/gaia_app.dart';
import 'package:voyager/features/gaia/companion/gaia_button.dart';
import 'package:voyager/features/gaia/companion/gaia_controller.dart';
import 'package:voyager/features/gaia/companion/gaia_controls.dart';
import 'package:voyager/features/gaia/companion/gaia_debug.dart';
import 'package:voyager/features/gaia/companion/gaia_debug_menu.dart';
import 'package:voyager/features/gaia/companion/gaia_markdown.dart';
import 'package:voyager/features/gaia/host/gaia_window_context.dart'
    show kGaiaMinimumWidth;
import 'package:voyager/features/gaia/usage/gaia_usage.dart';
import 'package:voyager/features/gaia/usage/gaia_usage_limits.dart';

import 'fakes/gaia_fakes.dart';
import 'narrow_window_harness.dart' show loadRealFonts;

class _Source implements GaiaUsageSource {
  _Source(this.used);

  /// Each account's five-hour share used, by id; below 0, none can be read.
  final Map<String, double> used;

  @override
  Future<GaiaUsageRead> read({
    required GaiaRunAuth runs,
    required GaiaAccount account,
  }) async => (used[account.id] ?? 0) < 0
      ? const GaiaUsageRead(GaiaUsageHealth.offline)
      : GaiaUsageRead(
          GaiaUsageHealth.ok,
          usage: GaiaUsage([
            GaiaUsageWindow(
              kind: GaiaUsageKind.session,
              used: used[account.id] ?? 0.2,
              resetsAt: DateTime.now().add(const Duration(hours: 2)),
              observedAt: DateTime.now(),
            ),
          ]),
        );
}

class _SignedOutSource implements GaiaUsageSource {
  @override
  Future<GaiaUsageRead> read({
    required GaiaRunAuth runs,
    required GaiaAccount account,
  }) async => const GaiaUsageRead(GaiaUsageHealth.signedOut);
}

const _a = GaiaAccount(
  id: kGaiaDefaultAccountId,
  label: 'Alpha',
  adapter: kGaiaClaudeCodeAdapter,
  dir: r'C:\a',
);
const _b = GaiaAccount(
  id: 'b',
  label: 'Beta',
  adapter: kGaiaClaudeCodeAdapter,
  dir: r'C:\b',
);
const _sol = GaiaAgent(
  id: 'sol',
  label: 'Codex Sol',
  model: 'gpt-sol',
  adapter: kGaiaCodexAdapter,
);

/// The low warning in the status line and the exhausted decision card over
/// the composer (GAIA_HLD.md §6.5).
void main() {
  final at = DateTime.utc(2026, 11, 1);
  late FakeGaiaPipe companion;

  Future<(GaiaController, FakeClaudeRunner)> pump(
    WidgetTester tester, {
    required Map<String, double> used,
    List<GaiaAccount> accounts = const [_a, _b],
    bool codex = false,
    bool codexInstalled = true,
    bool codexSignedOut = false,
    List<GaiaMessage> messages = const [],
  }) async {
    tester.view.physicalSize = const Size(1000, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Asked of from the window buttons, heard when a test leaves fake time.
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('window_manager'),
      (call) async => false,
    );
    final main = FakeGaiaPipe.main();
    final settings = GaiaSettings.initial();
    main
      ..onLaunch = (end, _) {
        companion = end;
      }
      ..onRequest = (method, params) async => switch (method) {
        'hello' => {
          'aborted': false,
          'accent': 0xFF7C9EFF,
          'deviceId': 'laptop',
          'settings': {
            ...settings.toJson(),
            'accounts': [for (final account in accounts) account.toJson()],
            if (codex) ...{
              'agents': [
                ...settings.agents.map((agent) => agent.toJson()),
                _sol.toJson(),
              ],
              'tiers': {
                ...settings.tiers.map((tier, id) => MapEntry(tier.name, id)),
                'deep': 'sol',
              },
            },
          },
        },
        'chats' => [
          GaiaChat(
            id: 'c1',
            title: 'The chat',
            createdAt: at,
            updatedAt: at,
            lastMessageAt: at,
            tier: GaiaTier.standard,
          ).toJson(),
        ],
        'messages' => [for (final message in messages) message.toJson()],
        'drafts' => <Object?>[],
        _ => null,
      };
    await main.startCompanion();
    final runner = FakeClaudeRunner();
    final controller = GaiaController(
      pipe: companion,
      window: FakeGaiaWindow(),
      runners: {
        kGaiaClaudeCodeAdapter: runner,
        if (codex) kGaiaCodexAdapter: FakeClaudeRunner(),
      },
      cliVersions: {
        kGaiaClaudeCodeAdapter: () async => (2, 1, 310),
        kGaiaCodexAdapter: () async => codexInstalled ? (0, 166, 0) : null,
      },
      usageSources: {
        kGaiaClaudeCodeAdapter: _Source(used),
        if (codexSignedOut) kGaiaCodexAdapter: _SignedOutSource(),
      },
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
    return (controller, runner);
  }

  // The card's reset timer and the widgets' timers go with these.
  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  }

  Finder composer() => find.widgetWithText(TextField, 'Message Gaia');

  Finder lowTip() => find.byWidgetPredicate(
    (widget) =>
        widget is Tooltip && (widget.message ?? '').contains(' is low: '),
  );

  Finder rings() => find.byWidgetPredicate(
    (widget) => widget.runtimeType.toString() == '_UsageRing',
  );

  ({bool low, bool offered}) ring(int index) {
    final widget = rings().evaluate().elementAt(index).widget as dynamic;
    return (low: widget.low as bool, offered: widget.offered as bool);
  }

  GaiaMessage interrupted(String text) => GaiaMessage(
    id: 'm1',
    chatId: 'c1',
    seq: 1,
    role: GaiaMessageRole.assistant,
    parts: [GaiaTextPart(text)],
    status: GaiaMessageStatus.error,
    error: "You've hit your session limit · resets 4pm",
    createdAt: at,
    updatedAt: at,
    adapter: kGaiaClaudeCodeAdapter,
  );

  GaiaMessage asked(String text) => GaiaMessage(
    id: 'm0',
    chatId: 'c1',
    seq: 0,
    role: GaiaMessageRole.user,
    parts: [GaiaTextPart(text)],
    status: GaiaMessageStatus.complete,
    createdAt: at,
    updatedAt: at,
  );

  testWidgets('the quote hotkey over the limit card attaches nothing, and '
      'the card takes the focus', (tester) async {
    final (controller, _) = await pump(
      tester,
      used: {kGaiaDefaultAccountId: 1},
      messages: [asked('Asking'), interrupted('Answer')],
    );
    expect(controller.limitCard, isNotNull);
    final word = tester.getCenter(
      find.byWidgetPredicate(
        (widget) =>
            widget is EditableText && widget.controller.text == 'Asking',
      ),
    );
    await tester.tapAt(word, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(word, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(seconds: 1));
    final selected = FocusManager.instance.primaryFocus!.context!
        .findAncestorStateOfType<EditableTextState>()!
        .textEditingValue;
    expect(selected.selection.textInside(selected.text), 'Asking');

    companion.onEvent!('quote', {});
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(controller.draftQuotes, isEmpty);
    expect(FocusManager.instance.primaryFocus!.debugLabel, 'gaia limit card');

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(seconds: 1));
    expect(controller.limitCard, isNull, reason: 'dismissed');
    expect(composer(), findsOneWidget);
    await finish(tester);
  });

  testWidgets('a low account warns in the status line; its ring is rose', (
    tester,
  ) async {
    final (controller, _) = await pump(
      tester,
      used: {kGaiaDefaultAccountId: 0.93},
    );
    expect(find.text('5-hour limit: 7% left'), findsOneWidget);
    final tip = lowTip().evaluate().single.widget as Tooltip;
    expect(tip.message, contains('(Alpha) is low: 7% of the 5-hour'));
    expect(tip.message, contains("Click Beta's ring"));
    expect(composer(), findsOneWidget);
    // Nothing floats over the chat for it.
    expect(find.textContaining('Switch to'), findsNothing);
    expect(ring(0), (low: true, offered: false));
    expect(ring(1), (low: false, offered: true));

    await tester.tap(rings().last);
    await tester.pump(const Duration(seconds: 1));
    expect(controller.currentAccount(kGaiaClaudeCodeAdapter), _b);
    expect(find.text('5-hour limit: 7% left'), findsNothing);
    expect(ring(0), (low: false, offered: false));
    expect(ring(1), (low: false, offered: false));
    await finish(tester);
  });

  testWidgets('a click on the warning leaves its hint open', (tester) async {
    await pump(tester, used: {kGaiaDefaultAccountId: 0.93});
    final text = find.text('5-hour limit: 7% left');
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(text));
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(text));
    await tester.pump(const Duration(seconds: 2));
    final hint = find.textContaining('(Alpha) is low: 7%');
    expect(hint, findsOneWidget);

    await mouse.down(tester.getCenter(text));
    await mouse.up();
    await tester.pump(const Duration(seconds: 1));
    expect(hint, findsOneWidget);
    await finish(tester);
  });

  testWidgets('with no account that is not low, none is offered', (
    tester,
  ) async {
    await pump(tester, used: {kGaiaDefaultAccountId: 0.93, 'b': 0.95});
    expect(find.text('5-hour limit: 7% left'), findsOneWidget);
    final tip = lowTip().evaluate().single.widget as Tooltip;
    expect(tip.message, isNot(contains('Click')));
    expect(ring(1).offered, isFalse);
    await finish(tester);
  });

  testWidgets('an offered account with no numbers is still marked', (
    tester,
  ) async {
    await pump(tester, used: {kGaiaDefaultAccountId: 0.93, 'b': -1});
    final tip = lowTip().evaluate().single.widget as Tooltip;
    expect(tip.message, contains("Click Beta's ring"));
    expect(ring(1).offered, isTrue);
    await finish(tester);
  });

  testWidgets('the context count stays beside the warning', (tester) async {
    await loadRealFonts(tester);
    await pump(
      tester,
      used: {kGaiaDefaultAccountId: 0.93},
      messages: [
        GaiaMessage(
          id: 'm1',
          chatId: 'c1',
          seq: 1,
          role: GaiaMessageRole.assistant,
          parts: const [GaiaTextPart('Hi')],
          status: GaiaMessageStatus.complete,
          createdAt: at,
          updatedAt: at,
          contextTokens: 84000,
          contextWindow: 200000,
        ),
      ],
    );
    expect(find.text('5-hour limit: 7% left'), findsOneWidget);
    expect(find.text('84k context'), findsOneWidget);
    final text = find.text('5-hour limit: 7% left');
    expect(
      tester.renderObject<RenderParagraph>(text).didExceedMaxLines,
      isFalse,
    );

    // At the window's narrowest there's no room for both: the warning stays
    // whole, alone.
    tester.view.physicalSize = const Size(kGaiaMinimumWidth, 640);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('84k context'), findsNothing);
    expect(
      tester.renderObject<RenderParagraph>(text).didExceedMaxLines,
      isFalse,
    );
    await finish(tester);
  });

  testWidgets('the context count stays on one line beside the sidebar', (
    tester,
  ) async {
    await loadRealFonts(tester);
    await pump(
      tester,
      used: const {},
      messages: [
        GaiaMessage(
          id: 'm1',
          chatId: 'c1',
          seq: 1,
          role: GaiaMessageRole.assistant,
          parts: const [GaiaTextPart('Hi')],
          status: GaiaMessageStatus.complete,
          createdAt: at,
          updatedAt: at,
          contextTokens: 105000,
          contextWindow: 200000,
        ),
      ],
    );
    // Squeezed by the sidebar, the status line has less room than the
    // count needs.
    tester.view.physicalSize = const Size(460, 640);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final count = tester.renderObject<RenderParagraph>(
      find.text('105k context'),
    );
    final lines = count
        .getBoxesForSelection(
          const TextSelection(baseOffset: 0, extentOffset: 12),
        )
        .map((box) => box.top)
        .toSet();
    expect(lines, hasLength(1));
    await finish(tester);
  });

  testWidgets('beside the sidebar, the tier picker leaves its account out', (
    tester,
  ) async {
    await loadRealFonts(tester);
    final (controller, _) = await pump(
      tester,
      used: const {},
      messages: [
        GaiaMessage(
          id: 'm1',
          chatId: 'c1',
          seq: 1,
          role: GaiaMessageRole.assistant,
          parts: const [GaiaTextPart('Hi')],
          status: GaiaMessageStatus.complete,
          createdAt: at,
          updatedAt: at,
          contextTokens: 105000,
          contextWindow: 200000,
        ),
      ],
    );
    final account = find.textContaining('20% used', findRichText: true);
    expect(account, findsOneWidget);

    // Opened in a narrow window, the sidebar squeezes the chat: the account
    // goes as it slides in, so the line never runs past its end, and the
    // context count stays whole.
    tester.view.physicalSize = const Size(640, 640);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.view_sidebar_outlined));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
    }
    expect(controller.sidebar.edge.value, greaterThan(0));
    expect(account, findsNothing);
    expect(
      tester
          .renderObject<RenderParagraph>(find.text('105k context'))
          .didExceedMaxLines,
      isFalse,
    );

    // And comes back once the window widens again.
    tester.view.physicalSize = const Size(1000, 640);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(account, findsOneWidget);
    await finish(tester);
  });

  testWidgets('the screen warning shows over it until the next send', (
    tester,
  ) async {
    final (controller, _) = await pump(
      tester,
      used: {kGaiaDefaultAccountId: 0.93},
    );
    await tester.runAsync(controller.toggleSeeScreen);
    await tester.pump();
    expect(find.textContaining('could leak'), findsOneWidget);
    expect(find.text('5-hour limit: 7% left'), findsNothing);
    // The ring keeps it in sight meanwhile, and its tooltip says why.
    expect(ring(0).low, isTrue);
    expect(
      (rings().evaluate().first.widget as dynamic).message as String?,
      contains('(Alpha) is low: 7%'),
    );

    await tester.runAsync(controller.toggleSeeScreen);
    await tester.pump();
    expect(find.text('5-hour limit: 7% left'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('a small window keeps the short warning on one line', (
    tester,
  ) async {
    await loadRealFonts(tester);
    await pump(tester, used: {kGaiaDefaultAccountId: 0.93});
    // After pump, which sizes the window itself.
    tester.view.physicalSize = const Size(kGaiaMinimumWidth, 640);
    await tester.pump();
    expect(tester.takeException(), isNull);
    final text = find.text('5-hour limit: 7% left');
    expect(text, findsOneWidget);
    // Shown whole, not cut to an ellipsis.
    expect(
      tester.renderObject<RenderParagraph>(text).didExceedMaxLines,
      isFalse,
    );
    await finish(tester);
  });

  testWidgets('an exhausted account replaces the composer; Esc dismisses', (
    tester,
  ) async {
    await pump(tester, used: {kGaiaDefaultAccountId: 1});
    expect(composer(), findsNothing);
    expect(find.textContaining('is out of usage'), findsOneWidget);
    expect(find.text('Switch to Beta'), findsOneWidget);
    // Nothing was interrupted here, so there's nothing to send again.
    expect(find.text('Resend my last message'), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(seconds: 1));
    expect(composer(), findsOneWidget);
    expect(find.textContaining('is out of usage'), findsNothing);
    await finish(tester);
  });

  testWidgets('Ctrl+Enter takes the first option with no second dialog', (
    tester,
  ) async {
    final (controller, _) = await pump(
      tester,
      used: {kGaiaDefaultAccountId: 1},
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
    await tester.pump(const Duration(seconds: 1));
    expect(controller.currentAccount(kGaiaClaudeCodeAdapter), _b);
    expect(composer(), findsOneWidget);
    expect(find.byType(GaiaDialog), findsNothing);
    await finish(tester);
  });

  testWidgets('coming back to the window gives the card its keys again', (
    tester,
  ) async {
    final (controller, _) = await pump(
      tester,
      used: {kGaiaDefaultAccountId: 1},
    );
    // The window lost it, and the card came up or stayed with none.
    FocusManager.instance.primaryFocus?.unfocus();
    controller.focused.value = false;
    await tester.pump();
    controller.focused.value = true;
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
    await tester.pump(const Duration(seconds: 1));
    expect(controller.currentAccount(kGaiaClaudeCodeAdapter), _b);
    await finish(tester);
  });

  testWidgets('a question card answers with the keys after coming up without '
      'the focus', (tester) async {
    final (controller, _) = await pump(
      tester,
      used: {kGaiaDefaultAccountId: 0},
      messages: [asked('Which colour?'), _question(at)],
    );
    expect(controller.openCard?.id, 'q1');
    // Shown for the card without the focus, so nothing gave the composer
    // any; the click into the window then focuses it.
    FocusManager.instance.primaryFocus?.unfocus();
    controller.focused.value = false;
    await tester.pump();
    controller.focused.value = true;
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
    await tester.pump();
    expect(controller.cardPicks('q1'), {1});
    await finish(tester);
  });

  testWidgets('with the focus elsewhere in Gaia, the keys still answer a '
      'question card', (tester) async {
    final (controller, runner) = await pump(
      tester,
      used: {kGaiaDefaultAccountId: 0},
      messages: [asked('Which colour?'), _question(at)],
    );
    // Off the composer, as a click on a button or the chat leaves it.
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    expect(
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorStateOfType<EditableTextState>(),
      isNull,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
    await tester.pump();
    expect(controller.cardPicks('q1'), {1});

    await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    expect(controller.openCard, isNull, reason: 'answered');
    expect(runner.sent, isNotEmpty, reason: 'the answer went as a message');
    await finish(tester);
  });

  testWidgets('a multi-select question keeps its picks until Enter or '
      'Answer', (tester) async {
    final (controller, runner) = await pump(
      tester,
      used: {kGaiaDefaultAccountId: 0},
      messages: [asked('Which colour?'), _question(at, multiSelect: true)],
    );
    final answer = find.widgetWithText(GaiaButton, 'Answer');
    expect(tester.widget<GaiaButton>(answer).onPressed, isNull);

    await tester.tap(find.text('Red'));
    await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
    await tester.pump();
    expect(controller.cardPicks('q1'), {0, 1});
    expect(controller.openCard?.id, 'q1', reason: 'still open');
    expect(tester.widget<GaiaButton>(answer).onPressed, isNotNull);

    // In the composer, with nothing typed: plain Enter answers.
    controller.focusComposer();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    expect(controller.openCard, isNull, reason: 'answered');
    expect(runner.sent.single.prompt, contains('Red, Blue'));
    await finish(tester);
  });

  testWidgets('a single-select question: a digit only picks, for Enter to '
      'answer', (tester) async {
    final (controller, runner) = await pump(
      tester,
      used: {kGaiaDefaultAccountId: 0},
      messages: [asked('Which colour?'), _question(at)],
    );
    final answer = find.widgetWithText(GaiaButton, 'Answer');
    expect(tester.widget<GaiaButton>(answer).onPressed, isNull);

    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
    await tester.pump();
    expect(controller.cardPicks('q1'), {1}, reason: 'the typo replaced');
    expect(controller.openCard?.id, 'q1', reason: 'still open');
    expect(tester.widget<GaiaButton>(answer).onPressed, isNotNull);

    controller.focusComposer();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    expect(controller.openCard, isNull, reason: 'answered');
    expect(runner.sent.single.prompt, contains('Blue'));
    await finish(tester);
  });

  testWidgets('a single-select question: a click answers it at once', (
    tester,
  ) async {
    final (controller, runner) = await pump(
      tester,
      used: {kGaiaDefaultAccountId: 0},
      messages: [asked('Which colour?'), _question(at)],
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
    await tester.pump();
    await tester.tap(find.text('Red'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    expect(controller.openCard, isNull, reason: 'answered');
    expect(runner.sent.single.prompt, contains('Red'));
    expect(runner.sent.single.prompt, isNot(contains('Blue')));
    await finish(tester);
  });

  group('a click in Gaia', () {
    /// The composer's field: the one on the draft, whatever its hint.
    bool composerFocused(WidgetTester tester, GaiaController controller) =>
        tester
            .widgetList<EditableText>(find.byType(EditableText))
            .singleWhere((field) => field.controller == controller.draft)
            .focusNode
            .hasFocus;

    testWidgets('on the chat, gives the composer the focus', (tester) async {
      final (controller, _) = await pump(
        tester,
        used: {kGaiaDefaultAccountId: 0},
        messages: [asked('Which colour?'), _question(at)],
      );
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      expect(composerFocused(tester, controller), isFalse);

      await tester.tap(find.text('Which colour?', findRichText: true).first);
      // Once it's clear the click isn't a double click's first.
      await tester.pump(kDoubleTapTimeout);
      expect(composerFocused(tester, controller), isTrue);
      await finish(tester);
    });

    testWidgets('dragging over the chat text leaves its selection', (
      tester,
    ) async {
      final (controller, _) = await pump(
        tester,
        used: {kGaiaDefaultAccountId: 0},
        messages: [asked('Which colour?'), _question(at)],
      );
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();

      final text = find.text('Which colour?', findRichText: true).first;
      final gesture = await tester.startGesture(
        tester.getTopLeft(text) + const Offset(2, 6),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await gesture.moveTo(tester.getTopRight(text) + const Offset(-2, 6));
      await tester.pump();
      await gesture.up();
      await tester.pump();
      expect(composerFocused(tester, controller), isFalse);
      await finish(tester);
    });
  });

  group('type to focus', () {
    testWidgets('a letter typed off the composer goes in it, at its caret, '
        'and it takes the focus', (tester) async {
      final (controller, _) = await pump(
        tester,
        used: {kGaiaDefaultAccountId: 0},
      );
      controller.draft.value = const TextEditingValue(
        text: 'ac',
        selection: TextSelection.collapsed(offset: 1),
      );
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
      await tester.pump();
      expect(controller.draft.text, 'abc');
      expect(controller.draft.selection.baseOffset, 2);
      final field = tester
          .widgetList<EditableText>(find.byType(EditableText))
          .singleWhere((field) => field.controller == controller.draft);
      expect(field.focusNode.hasFocus, isTrue);
      await finish(tester);
    });

    testWidgets('Ctrl+V off the composer pastes in it, and it takes the '
        'focus', (tester) async {
      final (controller, _) = await pump(
        tester,
        used: {kGaiaDefaultAccountId: 0},
      );
      gaiaClipboard = _TextClipboard();
      addTearDown(() => gaiaClipboard = const MediaClipboard());
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => switch (call.method) {
          'Clipboard.getData' => {'text': 'pasted'},
          'Clipboard.hasStrings' => {'value': true},
          _ => null,
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
      await tester.pump();
      await tester.pump();
      expect(controller.draft.text, 'pasted');
      final field = tester
          .widgetList<EditableText>(find.byType(EditableText))
          .singleWhere((field) => field.controller == controller.draft);
      expect(field.focusNode.hasFocus, isTrue);
      await finish(tester);
    });

    testWidgets('a triple click on a line of code keeps the focus, so Ctrl+C '
        'copies it without its line break', (tester) async {
      await pump(
        tester,
        used: {kGaiaDefaultAccountId: 0},
        messages: [
          asked('how?'),
          GaiaMessage(
            id: 'm1',
            chatId: 'c1',
            seq: 1,
            role: GaiaMessageRole.assistant,
            parts: [GaiaTextPart('Run:\n\n```bash\ncd /tmp\nls -la\n```')],
            status: GaiaMessageStatus.complete,
            createdAt: at,
            updatedAt: at,
            adapter: kGaiaClaudeCodeAdapter,
          ),
        ],
      );
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final code = tester.getRect(
        find
            .descendant(
              of: find.byType(GaiaCodeBlock),
              matching: find.byType(RichText),
            )
            .last,
      );
      // The second line.
      final line = Offset(code.left + 20, code.top + code.height * 3 / 4);
      Future<void> click() async {
        final gesture = await tester.startGesture(
          line,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump(const Duration(milliseconds: 40));
        await gesture.up();
        await tester.pump(const Duration(milliseconds: 60));
      }

      for (var i = 0; i < 3; i++) {
        await click();
      }
      await tester.pump(const Duration(milliseconds: 500));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
      await tester.pump();
      // Not the line break after it, which a terminal would run it on.
      expect(copied, 'ls -la');
      await finish(tester);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('a Ctrl chord types nothing', (tester) async {
      final (controller, _) = await pump(
        tester,
        used: {kGaiaDefaultAccountId: 0},
      );
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
      await tester.pump();
      expect(controller.draft.text, isEmpty);
      await finish(tester);
    });
  });

  testWidgets('coming back to the window leaves a focused field its focus', (
    tester,
  ) async {
    final (controller, _) = await pump(
      tester,
      used: {kGaiaDefaultAccountId: 0},
    );
    final other = FocusNode();
    addTearDown(other.dispose);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Column(
          children: [
            Focus(focusNode: other, child: const SizedBox()),
            Expanded(child: GaiaApp(controller: controller)),
          ],
        ),
      ),
    );
    other.requestFocus();
    await tester.pump();
    controller.focused.value = false;
    await tester.pump();
    controller.focused.value = true;
    await tester.pump();

    expect(other.hasPrimaryFocus, isTrue);
    await finish(tester);
  });

  testWidgets(
    'the card carries the §7.5 warning and the resend, on by default',
    (tester) async {
      final (controller, runner) = await pump(
        tester,
        used: {kGaiaDefaultAccountId: 1},
        messages: [asked('Write the plan'), interrupted('The plan so')],
      );
      // The partial answer, and what stopped it.
      expect(find.textContaining('The plan so'), findsOneWidget);
      expect(find.textContaining('Stopped at the usage limit'), findsOneWidget);
      expect(find.textContaining('prompt cache is lost'), findsOneWidget);
      expect(find.text('Resend my last message'), findsOneWidget);

      controller.draft.text = 'kept draft';
      runner.turns.add(const [
        ClaudeResult(sessionId: 's', isError: false, text: ''),
      ]);
      await tester.runAsync(() async {
        await tester.tap(find.text('Switch to Beta'));
        await tester.pump();
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump(const Duration(seconds: 1));

      expect(runner.accounts.single, _b);
      expect(runner.sent.single.prompt, endsWith('Write the plan'));
      expect(controller.draft.text, 'kept draft');
      await finish(tester);
    },
  );

  testWidgets('unticked, the switch sends nothing', (tester) async {
    final (controller, runner) = await pump(
      tester,
      used: {kGaiaDefaultAccountId: 1},
      messages: [asked('Write the plan'), interrupted('The plan so')],
    );
    await tester.tap(find.text('Resend my last message'));
    await tester.pump();
    await tester.tap(find.text('Switch to Beta'));
    await tester.pump(const Duration(seconds: 1));
    expect(controller.currentAccount(kGaiaClaudeCodeAdapter), _b);
    expect(runner.sent, isEmpty);
    await finish(tester);
  });

  testWidgets('with no other account, another provider is offered', (
    tester,
  ) async {
    final (controller, _) = await pump(
      tester,
      accounts: const [_a],
      used: {kGaiaDefaultAccountId: 1},
      codex: true,
    );
    expect(find.text('Deep (Codex Sol)'), findsOneWidget);
    // Another tier on the same provider isn't: it's out too.
    expect(find.textContaining('Quick ('), findsNothing);

    await tester.tap(find.text('Deep (Codex Sol)'));
    await tester.pump(const Duration(seconds: 1));
    expect(controller.nextTier, GaiaTier.deep);
    expect(composer(), findsOneWidget);
    await finish(tester);
  });

  testWidgets('a provider that is signed out or not installed is not offered', (
    tester,
  ) async {
    await pump(
      tester,
      accounts: const [_a],
      used: {kGaiaDefaultAccountId: 1},
      codex: true,
      codexSignedOut: true,
    );
    expect(find.text('Deep (Codex Sol)'), findsNothing);
    expect(find.text('Usage has run out'), findsOneWidget);
    await finish(tester);

    await pump(
      tester,
      accounts: const [_a],
      used: {kGaiaDefaultAccountId: 1},
      codex: true,
      codexInstalled: false,
    );
    expect(find.text('Deep (Codex Sol)'), findsNothing);
    expect(find.text('Usage has run out'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('with nothing to offer, it says when usage is back', (
    tester,
  ) async {
    await pump(
      tester,
      accounts: const [_a],
      used: {kGaiaDefaultAccountId: 1},
      messages: [asked('Write the plan'), interrupted('The plan so')],
    );
    expect(find.text('Usage has run out'), findsOneWidget);
    expect(find.textContaining('Resets at'), findsOneWidget);
    expect(find.textContaining('Switch to'), findsNothing);
    expect(find.text('Resend my last message'), findsNothing);
    expect(find.text('Dismiss'), findsOneWidget);
    await finish(tester);
  });

  GaiaLimitPreview previewNamed(String label) => gaiaLimitPreviews().values
      .expand((previews) => previews)
      .singleWhere((preview) => preview.label == label);

  test('the short warning names its limit, then what is left', () {
    GaiaUsageWindow window(GaiaUsageKind kind, {String? model}) =>
        GaiaUsageWindow(kind: kind, used: 0.97, observedAt: at, model: model);
    expect(gaiaLowShort(window(GaiaUsageKind.weekly)), 'Weekly limit: 3% left');
    expect(
      gaiaLowShort(window(GaiaUsageKind.weeklyModel, model: 'Sonnet')),
      'Weekly Sonnet limit: 3% left',
    );
  });

  test('every preview has a label of its own', () {
    final labels = [
      for (final previews in gaiaLimitPreviews().values)
        for (final preview in previews) preview.label,
    ];
    expect(labels.toSet(), hasLength(labels.length));
  });

  testWidgets('every preview shows in the composer without overflowing', (
    tester,
  ) async {
    final (controller, _) = await pump(tester, used: const {});
    for (final previews in gaiaLimitPreviews().values) {
      for (final preview in previews) {
        controller.previewLimit(preview);
        await tester.pump(const Duration(seconds: 1));
        expect(tester.takeException(), isNull, reason: preview.label);
        expect(
          composer(),
          preview.card == null ? findsOneWidget : findsNothing,
          reason: preview.label,
        );
        expect(
          lowTip(),
          preview.low == null ? findsNothing : findsOneWidget,
          reason: preview.label,
        );
      }
    }
    await finish(tester);
  });

  testWidgets('each card preview says what its case calls for', (tester) async {
    final (controller, _) = await pump(tester, used: const {});
    Future<void> show(String label) async {
      controller.previewLimit(previewNamed(label));
      await tester.pump(const Duration(seconds: 1));
    }

    await show('1: several accounts');
    expect(find.text('Switch to Account B'), findsOneWidget);
    expect(find.text('Switch to Account C'), findsOneWidget);
    expect(find.text('Resend my last message'), findsOneWidget);
    expect(find.textContaining('Current context: 84k'), findsOneWidget);

    await show('2: two tiers');
    expect(find.text('Quick (Codex Mini)'), findsOneWidget);
    expect(find.text('Deep (Codex Sol)'), findsOneWidget);
    expect(find.textContaining('tool history'), findsOneWidget);

    await show('3: several accounts');
    expect(find.text('Usage has run out'), findsOneWidget);
    expect(find.textContaining('Account B resets at'), findsOneWidget);

    await show('3: one account, no reset known');
    expect(find.textContaining("It isn't known when"), findsOneWidget);
    await finish(tester);
  });

  testWidgets('picked from the menu, a card shows and has the keys', (
    tester,
  ) async {
    final (controller, _) = await pump(tester, used: const {});
    await tester.tap(composer());
    await tester.pump();
    unawaited(
      showGaiaDebugMenu(
        tester.element(find.byType(Scaffold).first),
        controller,
      ),
    );
    await tester.pump(const Duration(seconds: 1));

    final chip = find.widgetWithText(ChoiceChip, '3: several accounts');
    await tester.dragUntilVisible(
      chip,
      find
          .descendant(
            of: find.byType(Dialog),
            matching: find.byType(Scrollable),
          )
          .first,
      const Offset(0, -400),
      maxIteration: 100,
    );
    await tester.ensureVisible(chip);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(chip);
    // One frame to start the dialog's closing, one to finish it.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(Dialog), findsNothing);
    expect(find.text('Usage has run out'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(seconds: 1));
    expect(controller.limitPreview, isNull);
    expect(composer(), findsOneWidget);
    await finish(tester);
  });

  testWidgets('a low preview turns the current ring rose and offers none', (
    tester,
  ) async {
    final (controller, _) = await pump(tester, used: const {});
    controller.previewLimit(previewNamed('Low: another account free'));
    await tester.pump(const Duration(seconds: 1));
    expect(lowTip(), findsOneWidget);
    expect(ring(0), (low: true, offered: false));
    expect(ring(1), (low: false, offered: false));

    controller.previewLimit(null);
    await tester.pump(const Duration(seconds: 1));
    expect(ring(0), (low: false, offered: false));
    await finish(tester);
  });

  testWidgets('every account out: a line each, soonest at the top', (
    tester,
  ) async {
    final (controller, _) = await pump(tester, used: const {});
    controller.previewLimit(previewNamed('3: several accounts'));
    await tester.pump(const Duration(seconds: 1));
    double y(String text) => tester.getTopLeft(find.textContaining(text)).dy;
    expect(y('Account B resets at'), lessThan(y('Account A resets at')));
    expect(y('Account A resets at'), lessThan(y('Account C resets at')));

    controller.previewLimit(previewNamed('2: every account out'));
    await tester.pump(const Duration(seconds: 1));
    expect(y('Account B resets at'), lessThan(y('Account A resets at')));
    expect(y('Account A resets at'), lessThan(y('prompt cache is lost')));
    await finish(tester);
  });

  testWidgets("another account free: the line is the current account's reset", (
    tester,
  ) async {
    final (controller, _) = await pump(tester, used: const {});
    const account = GaiaAccount(
      id: 'a',
      label: 'Account A',
      adapter: kGaiaClaudeCodeAdapter,
      dir: '',
    );
    const other = GaiaAccount(
      id: 'b',
      label: 'Account B',
      adapter: kGaiaClaudeCodeAdapter,
      dir: '',
    );
    const free = GaiaAccount(
      id: 'c',
      label: 'Account C',
      adapter: kGaiaClaudeCodeAdapter,
      dir: '',
    );
    final now = DateTime.now();
    controller.previewLimit(
      GaiaLimitPreview(
        'A and B out, C free',
        card: GaiaLimitCard(
          agent: const GaiaAgent(
            id: 'sonnet',
            label: 'Sonnet',
            adapter: kGaiaClaudeCodeAdapter,
            model: 'sonnet',
          ),
          account: account,
          named: true,
          accounts: const [free],
          tiers: const [],
          resets: [
            (account: other, at: now.add(const Duration(hours: 2))),
            (account: account, at: now.add(const Duration(hours: 4))),
          ],
          resend: false,
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('Account A resets at'), findsOneWidget);
    expect(find.textContaining('Account B resets at'), findsNothing);
    await finish(tester);
  });

  testWidgets('the context has a line of its own, under the warning', (
    tester,
  ) async {
    final (controller, _) = await pump(tester, used: const {});
    controller.previewLimit(previewNamed('1: one account, interrupted'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Current context: 84k tokens.'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Current context: 84k tokens.')).dy,
      greaterThan(tester.getBottomLeft(find.textContaining('cache')).dy - 1),
    );
    await finish(tester);
  });

  testWidgets('the resend row hovers as a rounded box around its text', (
    tester,
  ) async {
    final (controller, _) = await pump(tester, used: const {});
    controller.previewLimit(previewNamed('1: one account, interrupted'));
    await tester.pump(const Duration(seconds: 1));
    final label = find.text('Resend my last message');
    final row = find.ancestor(of: label, matching: find.byType(InkWell)).first;
    expect(tester.widget<InkWell>(row).borderRadius, BorderRadius.circular(6));
    // The same gap either side of the checkbox and its text.
    final box = find.descendant(of: row, matching: find.byType(GaiaCheckbox));
    expect(
      tester.getTopRight(row).dx - tester.getTopRight(label).dx,
      tester.getTopLeft(box).dx - tester.getTopLeft(row).dx,
    );
    await finish(tester);
  });

  testWidgets('a short card lines up with a long one', (tester) async {
    final (controller, _) = await pump(tester, used: const {});
    Future<double> titleLeft(String label, String title) async {
      controller.previewLimit(previewNamed(label));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      return tester.getTopLeft(find.textContaining(title)).dx;
    }

    final long = await titleLeft('1: several accounts', 'is out of usage');
    expect(await titleLeft('3: one account', 'Usage has run out'), long);
    expect(
      await titleLeft('1: new chat, no reset known', 'is out of usage'),
      long,
    );
    await finish(tester);
  });

  testWidgets('a card with nothing to explain has no empty line', (
    tester,
  ) async {
    final (controller, _) = await pump(tester, used: const {});
    controller.previewLimit(previewNamed('2: new chat, no reset known'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('is out of usage'), findsOneWidget);
    expect(find.text(''), findsNothing);
    await finish(tester);
  });

  testWidgets('a preview takes no action: it only closes', (tester) async {
    final (controller, runner) = await pump(
      tester,
      used: const {},
      messages: [asked('Write the plan'), interrupted('The plan so')],
    );
    final account = controller.currentAccount(kGaiaClaudeCodeAdapter);
    final tier = controller.nextTier;
    Future<void> expectClosed() async {
      await tester.pump(const Duration(seconds: 1));
      expect(controller.limitPreview, isNull);
      expect(controller.currentAccount(kGaiaClaudeCodeAdapter), account);
      expect(controller.nextTier, tier);
      expect(runner.sent, isEmpty);
    }

    controller.previewLimit(previewNamed('1: one account, interrupted'));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Switch to Account B'));
    await expectClosed();

    controller.previewLimit(previewNamed('2: one tier, interrupted'));
    await tester.pump(const Duration(seconds: 1));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
    await expectClosed();

    controller.previewLimit(previewNamed('3: one account'));
    await tester.pump(const Duration(seconds: 1));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await expectClosed();
    // Not dismissed for real: a limit on the account would still show its card.
    await finish(tester);
  });

  testWidgets('with two accounts out, the soonest reset is named', (
    tester,
  ) async {
    await pump(tester, used: {kGaiaDefaultAccountId: 1, 'b': 1});
    expect(find.text('Usage has run out'), findsOneWidget);
    expect(find.textContaining('Alpha resets at'), findsOneWidget);
    expect(find.textContaining('Beta resets at'), findsOneWidget);
    await finish(tester);
  });
}

/// An open question card with two options, as Gaia left it.
GaiaMessage _question(DateTime at, {bool multiSelect = false}) => GaiaMessage(
  id: 'm1',
  chatId: 'c1',
  seq: 1,
  role: GaiaMessageRole.assistant,
  parts: [
    GaiaCardPart(
      id: 'q1',
      kind: GaiaCardKind.question,
      question: 'Which colour?',
      options: const [
        (label: 'Red', description: ''),
        (label: 'Blue', description: ''),
      ],
      multiSelect: multiSelect,
    ),
  ],
  status: GaiaMessageStatus.complete,
  createdAt: at,
  updatedAt: at,
  adapter: kGaiaClaudeCodeAdapter,
);

/// A clipboard with text on it and no image: the composer pastes the text.
class _TextClipboard extends MediaClipboard {
  @override
  Future<({bool hasText, bool hasImage})> peek() async =>
      (hasText: true, hasImage: false);
}
