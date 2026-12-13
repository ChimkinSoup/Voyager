import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/features/gaia/companion/gaia_app.dart';
import 'package:voyager/features/gaia/companion/gaia_controller.dart';
import 'package:voyager/features/gaia/companion/gaia_notch.dart';

import 'fakes/gaia_fakes.dart';

/// A message's right-click menu offers the part under the pointer, and takes
/// what's selected (GAIA_HLD.md §9.3).
void main() {
  final at = DateTime.utc(2026, 11, 7);
  late FakeGaiaPipe companion;

  Future<GaiaController> pump(
    WidgetTester tester,
    String asked,
    String reply, {
    List<GaiaQuotePart> quotes = const [],
  }) async {
    tester.view.physicalSize = const Size(1000, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final main = FakeGaiaPipe.main();
    main
      ..onLaunch = (end, _) {
        companion = end;
      }
      ..onRequest = (method, params) async => switch (method) {
        'hello' => {
          'aborted': false,
          'accent': 0xFF7C9EFF,
          'deviceId': 'laptop',
          'settings': GaiaSettings.initial().toJson(),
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
        'messages' => [
          for (var seq = 0; seq < 2; seq++)
            GaiaMessage(
              id: 'm$seq',
              chatId: 'c1',
              seq: seq,
              role: seq.isEven
                  ? GaiaMessageRole.user
                  : GaiaMessageRole.assistant,
              parts: [
                GaiaTextPart(seq == 0 ? asked : reply),
                if (seq == 0) ...quotes,
              ],
              status: GaiaMessageStatus.complete,
              createdAt: at,
              updatedAt: at,
            ).toJson(),
        ],
        'drafts' => <Object?>[],
        _ => null,
      };
    await main.startCompanion();
    final controller = GaiaController(
      pipe: companion,
      window: FakeGaiaWindow(),
      runners: {kGaiaClaudeCodeAdapter: FakeClaudeRunner()},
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

  Finder text(String text) => find.byWidgetPredicate(
    (widget) => widget is RichText && widget.text.toPlainText() == text,
  );

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> rightClick(WidgetTester tester, Offset at) async {
    await tester.tapAt(
      at,
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await settle(tester);
  }

  /// Selects the word at [at].
  Future<void> doubleClick(WidgetTester tester, Offset at) async {
    await tester.tapAt(at, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(at, kind: PointerDeviceKind.mouse);
    await settle(tester);
  }

  final windows = TargetPlatformVariant.only(TargetPlatform.windows);

  testWidgets('a heading attaches its section', (tester) async {
    final controller = await pump(
      tester,
      'Question',
      'Intro\n\n## Setup\n\nSteps\n\n## Usage\n\nMore',
    );
    await rightClick(tester, tester.getCenter(text('Setup')));
    expect(find.text('Copy section'), findsOneWidget);
    expect(find.text('Attach as context'), findsOneWidget);
    await tester.tap(find.text('Attach section'));
    await settle(tester);
    expect(controller.draftQuotes.single.text, '## Setup\n\nSteps');
    expect(controller.draftQuotes.single.role, GaiaMessageRole.assistant);
    expect(find.text('Gaia: Setup'), findsOneWidget);
  }, variant: windows);

  testWidgets('a heading over the whole message offers no section', (
    tester,
  ) async {
    await pump(tester, 'Question', '# Title\n\nBody\n\n## Sub\n\nMore');
    await rightClick(tester, tester.getCenter(text('Title')));
    expect(find.text('Copy message'), findsOneWidget);
    expect(find.text('Copy section'), findsNothing);
    expect(find.text('Attach section'), findsNothing);
  }, variant: windows);

  testWidgets("what's selected is attached alone, from either side", (
    tester,
  ) async {
    final controller = await pump(tester, 'Asking', 'Answer');
    for (final word in ['Answer', 'Asking']) {
      // Past the last menu's fade.
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      final at = word == 'Answer'
          ? tester.getCenter(text(word))
          : tester.getCenter(
              find.byWidgetPredicate(
                (widget) =>
                    widget is EditableText && widget.controller.text == word,
              ),
            );
      await doubleClick(tester, at);
      await rightClick(tester, at);
      expect(find.text('Attach as context'), findsNothing);
      await tester.tap(find.text('Attach selection'));
      await settle(tester);
      expect(controller.draftQuotes.last.text, word);
    }
    expect(controller.draftQuotes, hasLength(2));
  }, variant: windows);

  testWidgets('the quote hotkey attaches what is selected, from either side, '
      'and the composer takes the focus', (tester) async {
    final controller = await pump(tester, 'Asking', 'Answer');
    Future<void> quote() async {
      companion.onEvent!('quote', {});
      await settle(tester);
    }

    await quote();
    expect(controller.draftQuotes, isEmpty);
    for (final word in ['Answer', 'Asking']) {
      final at = word == 'Answer'
          ? tester.getCenter(text(word))
          : tester.getCenter(
              find.byWidgetPredicate(
                (widget) =>
                    widget is EditableText && widget.controller.text == word,
              ),
            );
      await doubleClick(tester, at);
      await quote();
      expect(controller.draftQuotes.last.text, word);
      final field = FocusManager.instance.primaryFocus!.context!
          .findAncestorStateOfType<EditableTextState>()!;
      expect(field.widget.controller, controller.draft);
    }
    // In the composer now, with nothing selected in the chat.
    await quote();
    expect(controller.draftQuotes, hasLength(2));
  }, variant: windows);

  testWidgets('the quote hotkey attaches nothing while a card stands in for '
      'the composer', (tester) async {
    final controller = await pump(tester, 'Asking', 'Answer');
    Future<void> quoteUnder(String card) async {
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      controller.notifyListeners();
      await settle(tester);
      expect(find.text(card), findsOneWidget);
      await doubleClick(tester, tester.getCenter(text('Answer')));
      companion.onEvent!('quote', {});
      await settle(tester);
      expect(controller.draftQuotes, isEmpty);
    }

    controller.draining = 1;
    await quoteUnder('Gaia has 1 run in progress');
    controller
      ..draining = null
      ..aborted = true;
    await quoteUnder('Gaia is aborted');

    // The composer back, the same selection attaches.
    controller.aborted = false;
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    controller.notifyListeners();
    await settle(tester);
    await doubleClick(tester, tester.getCenter(text('Answer')));
    companion.onEvent!('quote', {});
    await settle(tester);
    expect(controller.draftQuotes.single.text, 'Answer');
  }, variant: windows);

  testWidgets('a selection across an equation survives a right-click off its '
      'glyphs', (tester) async {
    final controller = await pump(
      tester,
      'Question',
      'Alpha beta\n\n\$\$\\frac{a}{b}\$\$\n\nZeta eta',
    );
    final alpha = tester.getRect(text('Alpha beta'));
    final zeta = tester.getRect(text('Zeta eta'));
    final drag = await tester.startGesture(
      alpha.centerLeft + const Offset(2, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump(const Duration(milliseconds: 50));
    await drag.moveTo(zeta.center);
    await tester.pump(const Duration(milliseconds: 50));
    await drag.up();
    await settle(tester);
    // Between the paragraphs, on the equation's line.
    await rightClick(
      tester,
      Offset(alpha.left + 4, (alpha.bottom + zeta.top) / 2),
    );
    expect(find.text('Attach as context'), findsNothing);
    await tester.tap(find.text('Attach selection'));
    await settle(tester);
    expect(controller.draftQuotes.single.text, startsWith('Alpha beta'));
    expect(controller.draftQuotes.single.text, contains('frac'));
  }, variant: windows);

  testWidgets('a sent quote opens to the whole of it, and closes again', (
    tester,
  ) async {
    await pump(
      tester,
      'Why?',
      'Because.',
      quotes: const [
        GaiaQuotePart(
          role: GaiaMessageRole.assistant,
          text: 'First line\n\nThe rest',
        ),
      ],
    );
    final chip = find.text(
      const GaiaQuotePart(
        role: GaiaMessageRole.assistant,
        text: 'First line\n\nThe rest',
      ).label,
    );
    expect(text('The rest'), findsNothing);
    await tester.tap(chip);
    await settle(tester);
    expect(text('The rest'), findsOneWidget);
    await tester.tap(chip);
    await settle(tester);
    expect(text('The rest'), findsNothing);
  });

  testWidgets("an opened quote's selection gets Gaia's menu", (tester) async {
    const quote = GaiaQuotePart(
      role: GaiaMessageRole.assistant,
      text: 'First line\n\nThe rest',
    );
    await pump(tester, 'Why?', 'Because.', quotes: const [quote]);
    await tester.tap(find.text(quote.label));
    await settle(tester);
    final at = tester.getCenter(text('The rest'));
    await doubleClick(tester, at);
    await rightClick(tester, at);
    expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
    expect(find.byType(GaiaMenu), findsOneWidget);
  }, variant: windows);

  testWidgets('a quote on the draft shows the whole of it on hover', (
    tester,
  ) async {
    final controller = await pump(
      tester,
      'Asking',
      [
        'Answer',
        for (var line = 1; line <= 5; line++) 'Line $line',
      ].join('\n\n'),
    );
    controller.attachMessage(controller.messages.last);
    await settle(tester);
    // A few lines of it, trailing off.
    const preview = 'Answer\nLine 1\nLine 2\nLine 3…';
    expect(find.byTooltip(preview), findsOneWidget);
    // Shown on hover: narrower than the window, centred on its chip.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.text('Gaia: Answer')));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    final shown = tester.getRect(
      find.ancestor(of: text(preview), matching: find.byType(Container)).first,
    );
    expect(shown.width, lessThanOrEqualTo(480));
    expect(
      shown.center.dx,
      moreOrLessEquals(
        tester
            .getCenter(
              find.ancestor(
                of: find.text('Gaia: Answer'),
                matching: find.byType(Tooltip),
              ),
            )
            .dx,
        epsilon: 1,
      ),
    );
    await mouse.moveTo(Offset.zero);
    await tester.pump(const Duration(seconds: 2));
    // Zoomed in, still centred on its chip.
    controller.zoom.step(1);
    await tester.pump(const Duration(seconds: 1));
    await mouse.moveTo(tester.getCenter(find.text('Gaia: Answer')));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    {
      final shown = tester.getRect(
        find
            .ancestor(of: text(preview), matching: find.byType(Container))
            .first,
      );
      expect(shown.width, lessThanOrEqualTo(480));
      expect(
        shown.center.dx,
        moreOrLessEquals(
          tester
              .getCenter(
                find.ancestor(
                  of: find.text('Gaia: Answer'),
                  matching: find.byType(Tooltip),
                ),
              )
              .dx,
          epsilon: 1,
        ),
      );
    }
    await mouse.moveTo(Offset.zero);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('a code block copies alone, elsewhere all of them', (
    tester,
  ) async {
    await pump(
      tester,
      'Question',
      'Intro\n\n```\nfirst\n```\n\n```\nsecond\n```',
    );
    await rightClick(tester, tester.getCenter(text('first')));
    expect(find.text('Copy code'), findsOneWidget);
    expect(find.text('Copy all code'), findsNothing);
    await rightClick(tester, tester.getCenter(text('Intro')));
    expect(find.text('Copy code'), findsNothing);
    expect(find.text('Copy all code'), findsOneWidget);
  }, variant: windows);

  testWidgets("a message's highlight ends with its line", (tester) async {
    const line = 'Short line';
    const asked = '$line\n\nA second line, longer than the first by a lot';
    await pump(tester, asked, 'Answer');
    final state = tester
        .stateList<EditableTextState>(find.byType(EditableText))
        .firstWhere((state) => state.textEditingValue.text == asked);
    final editable = state.renderEditable;
    final end = editable
        .getLocalRectForCaret(const TextPosition(offset: line.length))
        .left;
    // With the line's break and without.
    for (final to in [line.length, line.length + 1]) {
      final boxes = editable.getBoxesForSelection(
        TextSelection(baseOffset: 6, extentOffset: to),
      );
      expect(boxes, isNotEmpty);
      for (final box in boxes) {
        expect(box.right, lessThanOrEqualTo(end + 1), reason: 'to $to');
      }
    }
  }, variant: windows);
}
