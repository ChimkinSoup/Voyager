import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/features/gaia/companion/gaia_app.dart';
import 'package:voyager/features/gaia/companion/gaia_btw_fork.dart';
import 'package:voyager/features/gaia/companion/gaia_controller.dart';
import 'package:voyager/features/gaia/companion/gaia_pinned_prompt.dart';

import 'fakes/gaia_fakes.dart';

/// A side question forked from its panel flies into its new chat.
void main() {
  final at = DateTime.utc(2026, 11, 9);

  GaiaBtw btw(
    String id,
    String question,
    String answer,
    int minutes, {
    int anchorSeq = 1,
  }) => GaiaBtw(
    id: id,
    chatId: 'c1',
    question: question,
    answer: answer,
    status: GaiaMessageStatus.complete,
    anchorSeq: anchorSeq,
    deviceId: 'laptop',
    createdAt: at.add(Duration(minutes: minutes)),
    updatedAt: at.add(Duration(minutes: minutes)),
  );

  late List<String> requests;
  late FakeGaiaPipe host;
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
    final main = host = FakeGaiaPipe.main();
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

  List<GaiaMessage> chat(int count) => [
    for (var seq = 0; seq < count; seq++)
      GaiaMessage(
        id: 'm$seq',
        chatId: 'c1',
        seq: seq,
        role: seq.isEven ? GaiaMessageRole.user : GaiaMessageRole.assistant,
        parts: [
          GaiaTextPart(
            [for (var i = 0; i < 3; i++) 'line $i of $seq'].join('\n\n'),
          ),
        ],
        status: GaiaMessageStatus.complete,
        createdAt: at,
        updatedAt: at,
      ),
  ];

  final longAnswer = [
    for (var i = 0; i < 60; i++) 'Answer line $i.',
  ].join('\n\n');

  Finder line0() => find.textContaining('Answer line 0.', findRichText: true);

  /// How far the fork's tile in the sidebar has grown in, 0 to 1.
  double sidebarGrown(WidgetTester tester) => tester
      .widgetList<Align>(
        find.ancestor(
          of: find.text('Parser (btw)'),
          matching: find.byType(Align),
        ),
      )
      .map((align) => align.heightFactor)
      .nonNulls
      .fold(1.0, min);

  /// Where the old chat's picture is cut from, mid-flight; 0 if it isn't.
  double oldShown(WidgetTester tester) {
    final flight = find.byType(GaiaBtwForkFlight);
    if (flight.evaluate().isEmpty) return 0;
    final clip = tester.widget<ClipRect>(
      find
          .ancestor(
            of: find
                .descendant(of: flight, matching: find.byType(RawImage))
                .first,
            matching: find.byType(ClipRect),
          )
          .first,
    );
    return clip.clipper?.getClip(const Size(2000, 2000)).top ?? 0;
  }

  Future<void> fork(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Continue as a chat (Alt+F)'));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
  }

  for (final (name, answer, anchor) in [
    ('a short answer', 'A short answer.', 5),
    ('a long answer', longAnswer, 5),
    ('an earlier anchor', 'A short answer.', 1),
  ]) {
    testWidgets('flies into its new chat with $name', (tester) async {
      final controller = await pump(
        tester,
        btws: [
          btw('b1', 'What is the question?', answer, 0, anchorSeq: anchor),
        ],
        messages: chat(6),
      );
      await tester.tap(find.text('1 btw'));
      await tester.pumpAndSettle();
      final before = answer == longAnswer
          ? tester.getTopLeft(line0().first)
          : null;
      await fork(tester);
      var flew = false;
      var shared = 0.0;
      final grown = <double>[];
      for (var i = 0; i < 14; i++) {
        await tester.pump(const Duration(milliseconds: 60));
        flew |= find.byType(GaiaBtwForkFlight).evaluate().isNotEmpty;
        grown.add(sidebarGrown(tester));
        shared = max(shared, oldShown(tester));
        expect(tester.takeException(), isNull);
      }
      await tester.pump(const Duration(seconds: 1));
      expect(flew, isTrue);
      // The old chat's picture kept only below the history the fork copies,
      // which the new chat shows itself, rather than two copies over each
      // other.
      // A long answer's chat opens too far from the old one's for its
      // history to follow: the two fade across one after the other instead.
      if (answer != longAnswer) expect(shared, greaterThan(0));
      // Its tile in the sidebar grew in under its chat with it.
      expect(grown.first, lessThan(0.05));
      expect(grown.any((g) => g > 0.2 && g < 0.8), isTrue);
      expect(sidebarGrown(tester), 1);
      expect(find.byType(GaiaBtwForkFlight), findsNothing);
      expect(controller.currentChat?.title, 'Parser (btw)');
      expect(find.text('What is the question?'), findsOneWidget);
      if (before != null) {
        // Opened at the answer, not at the chat's end: its first line in
        // view, no lower than the panel had it, under the question.
        final after = tester.getTopLeft(line0());
        expect(after.dy, inInclusiveRange(0, before.dy));
        expect(
          tester.getTopLeft(find.text('What is the question?')).dy,
          lessThan(after.dy),
        );
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets("holds a refresh the host asks for mid-flight until it lands", (
    tester,
  ) async {
    // The fork's own save has the host say its chats changed; refreshed
    // mid-flight, all of Gaia would be built again under the flight.
    await pump(
      tester,
      btws: [btw('b1', 'What is the question?', 'A short answer.', 0)],
      messages: chat(6),
    );
    await tester.tap(find.text('1 btw'));
    await tester.pumpAndSettle();
    await fork(tester);
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.byType(GaiaBtwForkFlight), findsOneWidget);
    final asked = requests.where((method) => method == 'chats').length;
    host.notify('changed');
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.byType(GaiaBtwForkFlight), findsOneWidget);
    expect(requests.where((method) => method == 'chats').length, asked);
    for (var i = 0; i < 14; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(GaiaBtwForkFlight), findsNothing);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    expect(requests.where((method) => method == 'chats').length, asked + 1);
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
  });

  test('its motion is smooth from frame to frame, over a long way', () {
    // 120 frames a second, over 200 px: each frame's step close to the mean
    // of its neighbours', as the curve has it (0.09 px at most), rather than
    // over a pixel either way of it.
    final frames = (kGaiaBtwForkDuration.inMicroseconds / 1e6 * 120).ceil();
    final at = [
      for (var i = 0; i <= frames; i++) 200 * gaiaBtwForkMoved(i / frames),
    ];
    final steps = [for (var i = 1; i < at.length; i++) at[i] - at[i - 1]];
    for (var i = 1; i < steps.length - 1; i++) {
      expect(
        (steps[i] - (steps[i - 1] + steps[i + 1]) / 2).abs(),
        lessThan(0.2),
        reason: 'frame $i',
      );
    }
  });

  testWidgets('what was over the chat fades out, and back in once landed', (
    tester,
  ) async {
    await pump(
      tester,
      btws: [btw('b1', 'What is the question?', longAnswer, 0)],
      messages: chat(6),
    );
    await tester.tap(find.text('1 btw'));
    await tester.pumpAndSettle();
    expect(find.byType(GaiaPinnedPrompt), findsOneWidget);
    await fork(tester);
    final toBottom = find.byIcon(Icons.keyboard_double_arrow_down_rounded);
    double? shown() => toBottom.evaluate().isEmpty
        ? null
        : tester
              .widget<FadeTransition>(
                find
                    .ancestor(
                      of: toBottom,
                      matching: find.byType(FadeTransition),
                    )
                    .first,
              )
              .opacity
              .value;

    var pinnedGoing = false;
    final after = <double>[];
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 30));
      final flight = find.byType(GaiaBtwForkFlight);
      // The old chat's pinned prompt, kept in place in the flight to fade.
      pinnedGoing |= tester
          .widgetList<ClipRect>(
            find.descendant(of: flight, matching: find.byType(ClipRect)),
          )
          .any((clip) => '${clip.clipper.runtimeType}' == '_Within');
      final opacity = shown();
      if (flight.evaluate().isEmpty && opacity != null) after.add(opacity);
      expect(tester.takeException(), isNull);
    }
    expect(pinnedGoing, isTrue);
    // Not at once: from faint to full.
    expect(after.first, lessThan(0.5));
    expect(after.last, 1);
  });

  testWidgets('its history settles with the question, not after it', (
    tester,
  ) async {
    await pump(
      tester,
      btws: [
        btw('b1', 'What is the question?', 'A short answer.', 0, anchorSeq: 5),
      ],
      messages: chat(6),
    );
    await tester.tap(find.text('1 btw'));
    await tester.pumpAndSettle();
    await fork(tester);
    final flight = find.byType(GaiaBtwForkFlight);
    final question = find.descendant(
      of: flight,
      matching: find.text('What is the question?'),
    );
    final history = find.textContaining('line 2 of 5', findRichText: true);
    final frames = <({double question, double history})>[];
    for (var i = 0; i < 100; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      if (frames.isNotEmpty && flight.evaluate().isEmpty) break;
      if (question.evaluate().isEmpty) continue;
      frames.add((
        question: tester.getTopLeft(question.first).dy,
        history: tester.getTopLeft(history.last).dy,
      ));
    }
    expect(frames, isNotEmpty);
    // Where the question's landed, the history's there too, so the question
    // isn't left too close under it as it moves away.
    final landed = frames.last;
    for (final frame in frames) {
      if ((frame.question - landed.question).abs() < 1) {
        expect(frame.history, closeTo(landed.history, 4));
      }
    }
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('lands where its messages are, though the chat moves under it', (
    tester,
  ) async {
    await pump(
      tester,
      btws: [
        btw('b1', 'What is the question?', 'A short answer.', 0, anchorSeq: 5),
      ],
      messages: chat(6),
    );
    await tester.tap(find.text('1 btw'));
    await tester.pumpAndSettle();
    await fork(tester);
    final flight = find.byType(GaiaBtwForkFlight);
    final flying = find.descendant(
      of: flight,
      matching: find.text('What is the question?'),
    );
    double? last;
    for (var i = 0; i < 400; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      // The chat's foot moved mid-flight, as the panel closing moves it
      // once the flight's measured.
      if (i == 8) tester.view.physicalSize = const Size(1100, 780);
      if (last != null && flight.evaluate().isEmpty) break;
      if (flying.evaluate().isNotEmpty) {
        last = tester.getTopLeft(flying.first).dy;
      }
    }
    expect(last, isNotNull);
    final landed = tester.getTopLeft(find.text('What is the question?')).dy;
    expect(last, closeTo(landed, 1.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'starts its history where it was, though the chat moves under it',
    (tester) async {
      await pump(
        tester,
        btws: [
          btw(
            'b1',
            'What is the question?',
            'A short answer.',
            0,
            anchorSeq: 5,
          ),
        ],
        messages: chat(6),
      );
      await tester.tap(find.text('1 btw'));
      await tester.pumpAndSettle();
      final history = find.textContaining('line 2 of 5', findRichText: true);
      final before = tester.getTopLeft(history.last).dy;
      await fork(tester);
      final flight = find.byType(GaiaBtwForkFlight);
      final flying = find.descendant(
        of: flight,
        matching: find.text('What is the question?'),
      );
      final size = tester.view.physicalSize;
      final ys = <double>[];
      for (var i = 0; i < 100; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        if (ys.isNotEmpty && flight.evaluate().isEmpty) break;
        if (flying.evaluate().isEmpty) continue;
        ys.add(tester.getTopLeft(history.last).dy);
        // The chat's foot moving down a little each frame once the flight's
        // measured, as the panel closing moves it.
        if (ys.length <= 10) {
          tester.view.physicalSize =
              size + Offset(0, 4.0 * ys.length * tester.view.devicePixelRatio);
        }
      }
      expect(ys, isNotEmpty);
      // It only goes up from where the old chat had it, never down first.
      for (final y in ys) {
        expect(y, lessThan(before + 1));
      }
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('paints the new chat while it waits to fly, clipped away', (
    tester,
  ) async {
    await pump(
      tester,
      btws: [btw('b1', 'What is the question?', 'A short answer.', 0)],
      messages: chat(6),
    );
    await tester.tap(find.text('1 btw'));
    await tester.pumpAndSettle();
    await fork(tester);
    // Clipped to nothing rather than unpainted, so the flight's first frame
    // doesn't paint the whole chat for the first time.
    bool clippedAway() => find
        .byWidgetPredicate(
          (widget) =>
              widget is ClipRect &&
              widget.clipper?.getClip(const Size(100, 100)) == Rect.zero,
        )
        .evaluate()
        .isNotEmpty;
    GaiaBtwForkFlight flight() =>
        tester.widget<GaiaBtwForkFlight>(find.byType(GaiaBtwForkFlight));
    await tester.pump();
    expect(flight().places, isNull);
    expect(clippedAway(), isTrue);
    var placed = false;
    for (var i = 0; i < 10 && !placed; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      placed = flight().places != null;
    }
    expect(placed, isTrue);
    expect(clippedAway(), isFalse);
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('draws a flight unseen once before the first fork', (
    tester,
  ) async {
    GaiaBtwForkWarmUp.done = false;
    addTearDown(() => GaiaBtwForkWarmUp.done = true);
    final controller = await pump(
      tester,
      btws: [btw('b1', 'What is the question?', 'A short answer.', 0)],
      messages: chat(6),
    );
    await tester.tap(find.text('1 btw'));
    await tester.pump();
    await tester.pump();
    expect(find.byType(GaiaBtwForkWarmUp), findsOneWidget);
    expect(GaiaBtwForkWarmUp.done, isTrue);
    // Its pictures are drawn for real, out of the test's fake time.
    for (
      var i = 0;
      i < 200 && find.byType(GaiaBtwForkWarmUp).evaluate().isNotEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.byType(GaiaBtwForkWarmUp), findsNothing);
    // Only once: the panel shown again doesn't draw it again.
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.tap(find.text('1 btw'));
    await tester.pump();
    await tester.pump();
    expect(find.byType(GaiaBtwForkWarmUp), findsNothing);
    // And the fork still flies.
    await tester.pumpAndSettle();
    await fork(tester);
    await tester.pump();
    expect(find.byType(GaiaBtwForkFlight), findsOneWidget);
    await tester.pumpAndSettle();
    expect(controller.currentChat?.title, 'Parser (btw)');
    expect(tester.takeException(), isNull);
  });

  testWidgets('forks without flying under reduced motion', (tester) async {
    final controller = await pump(
      tester,
      btws: [btw('b1', 'What is the question?', 'A short answer.', 0)],
      messages: chat(6),
    );
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.tap(find.text('1 btw'));
    await tester.pumpAndSettle();
    await fork(tester);
    await tester.pump();
    expect(find.byType(GaiaBtwForkFlight), findsNothing);
    await tester.pumpAndSettle();
    expect(controller.currentChat?.title, 'Parser (btw)');
    expect(find.text('What is the question?'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
