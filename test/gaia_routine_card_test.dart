import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/features/gaia/companion/gaia_app.dart';
import 'package:voyager/features/gaia/companion/gaia_controller.dart';
import 'package:voyager/features/gaia/companion/gaia_routine_card.dart';
import 'package:voyager/features/gaia/companion/gaia_routine_panel.dart';

import 'fakes/gaia_fakes.dart';

/// `/routine`'s card with open tabs imported, in a floater.
void main() {
  for (final size in [const Size(560, 720), const Size(500, 420)]) {
    testWidgets('imported tabs scroll inside the card at $size', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('window_manager'),
        (call) async => false,
      );
      late FakeGaiaPipe companion;
      final now = DateTime.utc(2026, 11, 27);
      final routine = GaiaRoutine(
        id: 'r1',
        createdAt: now,
        updatedAt: now,
        name: 'Job applier',
        instructions: 'Apply.',
        projectId: 'p1',
        skipRules: '',
      );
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
          'chats' || 'messages' || 'btws' || 'drafts' || 'runs' => <Object?>[],
          'routines' => [routine.toJson()],
          'browserTabs' => [
            for (var i = 0; i < 8; i++)
              {'title': 'Posting $i', 'url': 'https://example.com/$i'},
          ],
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
        // On screen, so what eases in the composer runs.
        await controller.openWindow();
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pumpWidget(GaiaApp(controller: controller));
      await tester.pump(const Duration(seconds: 1));
      await tester.runAsync(() => controller.openRoutineLaunch('job applier'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      await tester.ensureVisible(find.text('Import open tabs'));
      await tester.tap(find.text('Import open tabs'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Posting 7'), findsOneWidget);
      // No overflow or ListTile assertion, and Start on screen under the
      // rows.
      expect(tester.takeException(), isNull);
      expect(
        tester.getBottomLeft(find.text('Start')).dy,
        lessThanOrEqualTo(size.height),
      );
    });
  }

  // The card going rebuilt the composer, and the old portals' dispose
  // detached the new ones' controllers: `/` matched but showed nothing.
  testWidgets('the / palette shows after the routine card goes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(560, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('window_manager'),
      (call) async => false,
    );
    late FakeGaiaPipe companion;
    final now = DateTime.utc(2026, 12, 1);
    final routine = GaiaRoutine(
      id: 'r1',
      createdAt: now,
      updatedAt: now,
      name: 'Job applier',
      instructions: 'Apply.',
      projectId: 'p1',
      skipRules: '',
    );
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
        'chats' || 'messages' || 'btws' || 'drafts' || 'runs' => <Object?>[],
        'routines' => [routine.toJson()],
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
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpWidget(GaiaApp(controller: controller));
    await tester.pump(const Duration(seconds: 1));
    Future<void> expectPalette() async {
      await tester.enterText(find.byType(EditableText).last, '/ne');
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const ValueKey('/new')), findsOneWidget);
      await tester.enterText(find.byType(EditableText).last, '');
      await tester.pump(const Duration(seconds: 1));
    }

    // Each time the card comes or goes.
    await expectPalette();
    await tester.runAsync(() => controller.openRoutineLaunch('job applier'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(GaiaRoutineCard), findsOneWidget);
    await expectPalette();
    controller.closeRoutineLaunch();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(GaiaRoutineCard), findsNothing);
    await expectPalette();
  });

  // The test font draws each letter a square, so "I submitted it" alone is
  // 220 wide here: narrow, but not the panel's 200 minimum, which the live
  // check covered.
  testWidgets('a parked item wraps its buttons in a narrow routine panel, '
      'with no overflow (BUG-499)', (tester) async {
    tester.view.physicalSize = const Size(288, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late FakeGaiaPipe companion;
    final main = FakeGaiaPipe.main()
      ..onLaunch = (end, _) {
        companion = end;
      }
      ..onRequest = (method, params) async => null;
    await main.startCompanion();
    final controller = GaiaController(
      pipe: companion,
      window: FakeGaiaWindow(),
      runners: {kGaiaClaudeCodeAdapter: FakeClaudeRunner()},
      cliVersions: {kGaiaClaudeCodeAdapter: () async => (2, 1, 310)},
      exit: (_) {},
    );
    final now = DateTime.utc(2026, 11, 29);
    const item = GaiaRunItem(
      url: 'https://example.com/jobs/1',
      status: GaiaRunItemStatus.ready,
      reason: 'Stopped at Submit.',
    );
    final run = GaiaRoutineRun(
      id: 'run1',
      createdAt: now,
      updatedAt: now,
      routineId: 'r1',
      deviceId: 'laptop',
      startedAt: now,
      items: const [item],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          // The panel's list padding, 14 a side.
          body: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: GaiaParkedItem(controller: controller, run: run, item: item),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('I submitted it'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });
}
