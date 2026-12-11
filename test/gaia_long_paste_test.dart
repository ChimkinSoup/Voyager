import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/features/gaia/companion/gaia_app.dart';
import 'package:voyager/features/gaia/companion/gaia_attachments.dart';
import 'package:voyager/features/gaia/companion/gaia_commands.dart';
import 'package:voyager/features/gaia/companion/gaia_controller.dart';
import 'package:voyager/features/gaia/companion/gaia_image_thumb.dart';
import 'package:voyager/features/gaia/companion/gaia_paste_card.dart';
import 'package:voyager/features/gaia/companion/gaia_text_field.dart';

import 'fakes/gaia_fakes.dart';
import 'narrow_window_harness.dart';

/// A paste too long to lay out goes in the draft as a card, and back in
/// its token's place when sent.
void main() {
  final long = List.filled(kGaiaPasteChars, 'x').join();

  group('GaiaDraftController', () {
    GaiaDraftController draft(List<String> runs) => GaiaDraftController(
      (_) => null,
      collapse: (run) {
        if (run.length < 5) return null;
        runs.add(run);
        return '[P]';
      },
    );

    test('puts the token in place of a long run, the caret after it', () {
      final runs = <String>[];
      final controller = draft(runs)
        ..value = const TextEditingValue(
          text: 'ab',
          selection: TextSelection.collapsed(offset: 1),
        );
      controller.value = const TextEditingValue(
        text: 'a12345b',
        selection: TextSelection.collapsed(offset: 6),
      );
      expect(runs, ['12345']);
      expect(controller.text, 'a[P]b');
      expect(controller.selection, const TextSelection.collapsed(offset: 4));
    });

    test('leaves typing and short pastes as text', () {
      final runs = <String>[];
      final controller = draft(runs)..text = 'abc';
      controller.text = 'abcd';
      controller.text = 'abcd12';
      expect(runs, isEmpty);
      expect(controller.text, 'abcd12');
    });

    test('a run over a selection it replaces', () {
      final runs = <String>[];
      final controller = draft(runs)..text = 'a-b';
      controller.value = const TextEditingValue(
        text: 'a123456b',
        selection: TextSelection.collapsed(offset: 7),
      );
      expect(runs, ['123456']);
      expect(controller.text, 'a[P]b');
      expect(controller.selection, const TextSelection.collapsed(offset: 4));
    });

    group('deletes a token whole', () {
      GaiaDraftController at(String text) =>
          GaiaDraftController((_) => null)..text = text;

      test('backspace after it', () {
        final controller = at('see [pasted text 1] ok');
        controller.value = const TextEditingValue(
          text: 'see [pasted text 1 ok',
          selection: TextSelection.collapsed(offset: 18),
        );
        expect(controller.text, 'see  ok');
        expect(controller.selection, const TextSelection.collapsed(offset: 4));
      });

      test('Delete before it', () {
        final controller = at('see [image 2]');
        controller.value = const TextEditingValue(
          text: 'see image 2]',
          selection: TextSelection.collapsed(offset: 4),
        );
        expect(controller.text, 'see ');
      });

      test('but not a stray [ backspaced just before it', () {
        final controller = at('[[image 1] hi');
        controller.value = const TextEditingValue(
          text: '[image 1] hi',
          selection: TextSelection.collapsed(offset: 0),
        );
        expect(controller.text, '[image 1] hi');
      });

      test('a word deleted back into it', () {
        final controller = at('[pasted text 1] 12');
        controller.value = const TextEditingValue(
          text: '[pasted text ',
          selection: TextSelection.collapsed(offset: 13),
        );
        expect(controller.text, '');
      });

      test('a selection cut across it, replaced by typing', () {
        final controller = at('ab [image 1] cd');
        controller.value = const TextEditingValue(
          text: 'abxage 1] cd',
          selection: TextSelection.collapsed(offset: 3),
        );
        expect(controller.text, 'abx cd');
        expect(controller.selection, const TextSelection.collapsed(offset: 3));
      });

      test('typing inside it goes in after it', () {
        final controller = at('a [image 1] b');
        controller.value = const TextEditingValue(
          text: 'a [imxage 1] b',
          selection: TextSelection.collapsed(offset: 6),
        );
        expect(controller.text, 'a [image 1]x b');
        expect(controller.selection, const TextSelection.collapsed(offset: 12));
      });

      test('a long paste inside it becomes a card after it', () {
        final controller = GaiaDraftController(
          (_) => null,
          collapse: (run) => run == '123456' ? '[P]' : null,
        )..text = '[image 1]';
        controller.value = const TextEditingValue(
          text: '[ima123456ge 1]',
          selection: TextSelection.collapsed(offset: 10),
        );
        expect(controller.text, '[image 1][P]');
        expect(controller.selection, const TextSelection.collapsed(offset: 12));
      });

      test('a selection across it replaced by a longer text', () {
        final controller = at('ab [image 1] cd');
        controller.value = const TextEditingValue(
          text: 'ab [imhello there cd',
          selection: TextSelection.collapsed(offset: 17),
        );
        expect(controller.text, 'ab hello there cd');
        expect(controller.selection, const TextSelection.collapsed(offset: 14));
      });

      test('leaves deletions beside it, and a new text, alone', () {
        final controller = at('[image 1] ab');
        controller.text = '[image 1]b';
        expect(controller.text, '[image 1]b');
        controller.text = '[image 2] x';
        expect(controller.text, '[image 2] x');
      });

      test("another chat's draft loads as it is, whatever it shares with "
          'the one before', () {
        final controller = at('see [image 1] now');
        controller.load(
          const TextEditingValue(
            text: 'see [i',
            selection: TextSelection.collapsed(offset: 6),
          ),
        );
        expect(controller.text, 'see [i');
      });
    });
  });

  test('gaiaPasteTooLong counts characters or lines', () {
    expect(gaiaPasteTooLong(long), isTrue);
    expect(gaiaPasteTooLong(long.substring(1)), isFalse);
    expect(
      gaiaPasteTooLong(List.filled(kGaiaPasteLines + 1, 'a').join('\n')),
      isTrue,
    );
    expect(
      gaiaPasteTooLong(List.filled(kGaiaPasteLines, 'a').join('\n')),
      isFalse,
    );
  });

  test('gaiaRelabelPastes numbers on from the draft joined', () {
    final (text, pastes) = gaiaRelabelPastes(
      'see [pasted text 1] and [pasted text 2]',
      const [
        GaiaPastePart(label: 1, text: 'one'),
        GaiaPastePart(label: 2, text: 'two'),
      ],
      after: const [GaiaPastePart(label: 1, text: 'had')],
    );
    expect(text, 'see [pasted text 2] and [pasted text 3]');
    expect(
      [for (final paste in pastes) (paste.label, paste.text)],
      [(2, 'one'), (3, 'two')],
    );
  });

  test('a draft keeps its pastes through JSON', () {
    final at = DateTime.utc(2026, 12, 9);
    final draft = GaiaDraft(
      id: 'c1',
      text: 'x [pasted text 1]',
      pastes: const [GaiaPastePart(label: 1, text: 'pasted')],
      createdAt: at,
      updatedAt: at,
    );
    final back = GaiaDraft.fromJson(draft.toJson());
    expect(back.pastes.single.label, 1);
    expect(back.pastes.single.text, 'pasted');
    expect(back.isEmpty, isFalse);
  });

  test('a message keeps its pastes as parts, whole in its text', () {
    final at = DateTime.utc(2026, 12, 9);
    final message = GaiaMessage.fromJson(
      GaiaMessage(
        id: 'm1',
        chatId: 'c1',
        seq: 0,
        role: GaiaMessageRole.user,
        parts: const [
          GaiaTextPart('see [pasted text 1]'),
          GaiaPastePart(label: 1, text: 'pasted'),
        ],
        status: GaiaMessageStatus.complete,
        createdAt: at,
        updatedAt: at,
      ).toJson(),
    );
    expect(message.shownText, 'see [pasted text 1]');
    expect(message.text, 'see pasted');
    expect(message.parts.whereType<GaiaPastePart>().single.label, 1);
  });

  group('composer', () {
    late List<GaiaMessage> puts;
    late List<GaiaChat> chatsPut;
    late FakeClaudeRunner runner;

    final at = DateTime.utc(2026, 11, 14);

    GaiaChat chat(String id) => GaiaChat(
      id: id,
      title: id,
      createdAt: at,
      updatedAt: at,
      lastMessageAt: at,
      tier: GaiaTier.standard,
    );

    Future<GaiaController> pump(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1100, 800);
      tester.view.devicePixelRatio = 1;
      await loadRealFonts(tester);
      addTearDown(tester.view.reset);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('window_manager'),
        (call) async => false,
      );
      late FakeGaiaPipe companion;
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
          'chats' => [chat('c1').toJson(), chat('c2').toJson()],
          'messages' || 'drafts' || 'btws' => <Object?>[],
          'putChat' => () {
            chatsPut.add(
              GaiaChat.fromJson(
                (params['chat']! as Map).cast<String, Object?>(),
              ),
            );
            return null;
          }(),
          'putMessage' => () {
            puts.add(
              GaiaMessage.fromJson(
                (params['message']! as Map).cast<String, Object?>(),
              ),
            );
            return null;
          }(),
          _ => null,
        };
      await main.startCompanion();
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
      await tester.tap(find.byType(GaiaTextField));
      await tester.pump();
      return controller;
    }

    Future<void> paste(WidgetTester tester, String text) async {
      final field = tester.state<EditableTextState>(find.byType(EditableText));
      final value = field.textEditingValue;
      final at = value.selection.isValid
          ? value.selection.end
          : value.text.length;
      final next = value.text.replaceRange(at, at, text);
      field.userUpdateTextEditingValue(
        TextEditingValue(
          text: next,
          selection: TextSelection.collapsed(offset: at + text.length),
        ),
        SelectionChangedCause.keyboard,
      );
      await tester.pump();
    }

    Future<void> send(WidgetTester tester) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump();
    }

    setUp(() {
      puts = [];
      chatsPut = [];
      // Its reply an error, short, so the message stays in view.
      runner = FakeClaudeRunner()..sendError = StateError('offline');
    });

    testWidgets('a long paste is a card, and sent whole in its place', (
      tester,
    ) async {
      final controller = await pump(tester);
      await paste(tester, 'Look: ');
      await paste(tester, long);
      await paste(tester, ' thanks');
      expect(controller.draft.text, 'Look: [pasted text 1] thanks');
      expect(find.byType(GaiaPasteCard), findsOneWidget);
      await send(tester);
      final sent = puts.firstWhere(
        (message) => message.role == GaiaMessageRole.user,
      );
      // Kept as its token and a part; the agent got it whole.
      expect(sent.shownText, 'Look: [pasted text 1] thanks');
      expect(sent.parts.whereType<GaiaPastePart>().single.text, long);
      expect(sent.text, 'Look: $long thanks');
      expect(runner.sent.last.prompt, contains('Look: $long thanks'));
      expect(controller.draftPastes, isEmpty);
      // In the chat, a card above its bubble.
      await tester.pump(const Duration(seconds: 2));
      expect(find.byType(GaiaPasteCard), findsOneWidget);
      expect(find.textContaining('Look: [pasted text 1] thanks'), findsOne);
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets("a new chat's title is the paste's token, not its text", (
      tester,
    ) async {
      final controller = await pump(tester);
      controller.newChat();
      await tester.pump();
      await paste(tester, long);
      await paste(tester, ' what is this?');
      await send(tester);
      expect(chatsPut.first.title, '[pasted text 1] what is this?');
      await tester.pump(const Duration(seconds: 2));
    });

    for (final (words, other) in [('Look: ', 'Look: '), ('Look: ', 'See: ')]) {
      testWidgets("Up and Down show each entry's own paste, labelled alike "
          '(${words == other ? 'same' : 'other'} words)', (tester) async {
        final controller = await pump(tester);
        final a = List.filled(kGaiaPasteChars, 'a').join();
        final b = List.filled(kGaiaPasteChars + 1, 'b').join();
        for (final (prefix, run) in [(words, a), (other, b)]) {
          // As pasted: the draft's controller takes in the run on its own.
          controller.draft.text = prefix;
          controller.draft.text = '$prefix$run';
          await tester.pump();
          await send(tester);
          await tester.pump(const Duration(seconds: 2));
        }
        // The draft's card: the only one with a close button.
        String shown() => tester
            .widget<GaiaPasteCard>(
              find.byWidgetPredicate(
                (widget) => widget is GaiaPasteCard && widget.onRemove != null,
              ),
            )
            .paste
            .text;
        await tester.tap(find.byType(GaiaTextField));
        for (final (key, run) in [
          (LogicalKeyboardKey.arrowUp, b),
          (LogicalKeyboardKey.arrowUp, a),
          (LogicalKeyboardKey.arrowDown, b),
        ]) {
          await tester.sendKeyEvent(key);
          await tester.pump();
          expect(controller.shownPastes.single.text, run);
          expect(shown(), run);
        }
        await tester.pump(const Duration(seconds: 2));
      });
    }

    testWidgets('Up brings a sent paste back as a card', (tester) async {
      final controller = await pump(tester);
      await paste(tester, 'Look: ');
      await paste(tester, long);
      await send(tester);
      await tester.pump(const Duration(seconds: 2));
      final entry = controller.history.entries.last;
      expect(entry.text, 'Look: [pasted text 1]');
      expect(entry.pastes.single.text, long);
      await tester.tap(find.byType(GaiaTextField));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(controller.draft.text, 'Look: [pasted text 1]');
      expect(controller.shownPastes.single.text, long);
      // The sent message's card and the draft's.
      expect(find.byType(GaiaPasteCard), findsNWidgets(2));
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('Edit & resend brings its pastes back as cards', (
      tester,
    ) async {
      final controller = await pump(tester);
      await paste(tester, 'Look: ');
      await paste(tester, long);
      await send(tester);
      await tester.pump(const Duration(seconds: 2));
      controller.editMessage(
        controller.messages.firstWhere(
          (message) => message.role == GaiaMessageRole.user,
        ),
      );
      await tester.pump();
      expect(controller.draft.text, 'Look: [pasted text 1]');
      expect(controller.shownPastes.single.text, long);
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets("a sent paste's card opens the whole of it", (tester) async {
      await pump(tester);
      final lines = [for (var i = 0; i < 300; i++) 'line $i of the log'];
      await paste(tester, lines.join('\n'));
      await send(tester);
      await tester.pump(const Duration(seconds: 2));
      await tester.tap(find.byType(GaiaPasteCard));
      await tester.pumpAndSettle();
      expect(find.text('line 0 of the log'), findsOneWidget);
      expect(find.text('300 lines'), findsWidgets);
      // Only what's in view is built; the end scrolls into it.
      expect(find.text('line 299 of the log'), findsNothing);
      await tester.dragUntilVisible(
        find.text('line 299 of the log'),
        find.byType(ListView).last,
        const Offset(0, -2000),
      );
      expect(find.text('line 299 of the log'), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
    });

    testWidgets('a short paste stays text', (tester) async {
      final controller = await pump(tester);
      await paste(tester, 'short paste');
      expect(controller.draft.text, 'short paste');
      expect(find.byType(GaiaPasteCard), findsNothing);
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('the card closes with its token, and undo brings both back', (
      tester,
    ) async {
      final controller = await pump(tester);
      await paste(tester, long);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(GaiaPasteCard),
          matching: find.byIcon(Icons.close),
        ),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(controller.draft.text, isEmpty);
      expect(find.byType(GaiaPasteCard), findsNothing);
      controller.draftUndo.undo();
      await tester.pump();
      expect(controller.draft.text, '[pasted text 1]');
      expect(find.byType(GaiaPasteCard), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets(
      'an image goes with its typed token, and undo brings both back',
      (tester) async {
        final controller = await pump(tester);
        await tester.runAsync(() async {
          await controller.attachImage(Uint8List.fromList([1, 2, 3]));
          // The undo history's pause, on the real clock this ran on.
          await Future<void>.delayed(const Duration(milliseconds: 600));
        });
        await tester.pump();
        expect(controller.draft.text, '[image 1] ');
        expect(find.byType(GaiaImageThumb), findsOneWidget);
        // Past the undo history's pause, so each edit is a step.
        await tester.pump(const Duration(seconds: 1));

        // Typing inside the token neither breaks it nor loses the image.
        tester.testTextInput.updateEditingValue(
          const TextEditingValue(
            text: '[imaQge 1] ',
            selection: TextSelection.collapsed(offset: 5),
          ),
        );
        await tester.pump();
        expect(controller.draft.text, '[image 1]Q ');
        expect(controller.draftImages, hasLength(1));
        await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
        await tester.pump(const Duration(seconds: 1));
        expect(controller.draft.text, '[image 1] ');
        expect(controller.draftImages, hasLength(1));

        await tester.sendKeyEvent(LogicalKeyboardKey.end);
        await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
        await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
        await tester.pump(const Duration(seconds: 2));
        expect(controller.draft.text, isEmpty);
        expect(controller.draftImages, isEmpty);
        expect(find.byType(GaiaImageThumb), findsNothing);

        for (var i = 0; i < 5; i++) {
          if (controller.draft.text.contains('[image 1]')) break;
          controller.draftUndo.undo();
          await tester.pump();
        }
        await tester.pump();
        expect(controller.draftImages.single.label, 1);
        expect(find.byType(GaiaImageThumb), findsOneWidget);

        // A draft emptied from code, as a /btw does, keeps its images.
        controller.draft.clear();
        await tester.pump();
        expect(controller.draftImages, hasLength(1));
        await tester.pump(const Duration(seconds: 2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets(
      "an image whose token went is forgotten with the chat's undo steps",
      (tester) async {
        final controller = await pump(tester);
        await tester.runAsync(() async {
          await controller.attachImage(Uint8List.fromList([1, 2, 3]));
          await Future<void>.delayed(const Duration(milliseconds: 600));
        });
        await tester.pump(const Duration(seconds: 1));
        await tester.sendKeyEvent(LogicalKeyboardKey.end);
        await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
        await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
        await tester.pump(const Duration(seconds: 2));
        expect(controller.draft.text, isEmpty);

        // Away, its file is deleted; back, undo can't name it again.
        await tester.runAsync(() => controller.selectChat('c2'));
        await tester.pump();
        await tester.runAsync(() => controller.selectChat('c1'));
        await tester.pump();
        for (var i = 0; i < 5; i++) {
          if (controller.draft.text.contains('[image 1]')) break;
          controller.draftUndo.undo();
          await tester.pump();
        }
        expect(controller.draft.text, isNot(contains('[image 1]')));
        expect(controller.draftImages, isEmpty);
        await tester.pump(const Duration(seconds: 2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets('pastes go with their draft to another chat and back', (
      tester,
    ) async {
      final controller = await pump(tester);
      await paste(tester, long);
      await tester.runAsync(() => controller.selectChat('c2'));
      await tester.pump();
      expect(find.byType(GaiaPasteCard), findsNothing);
      await tester.runAsync(() => controller.selectChat('c1'));
      await tester.pump();
      expect(controller.draft.text, '[pasted text 1]');
      expect(controller.draftPastes.single.text, long);
      expect(find.byType(GaiaPasteCard), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
    });
  });
}
