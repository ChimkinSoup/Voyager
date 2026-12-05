import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/features/gaia/companion/gaia_app.dart';
import 'package:voyager/features/gaia/companion/gaia_controller.dart';

import 'fakes/gaia_fakes.dart';
import 'narrow_window_harness.dart';

/// A temporary chat's header fits a floater, beside a project's crumb and
/// the untested CLI's and memories' chips.
void main() {
  final at = DateTime.utc(2026, 11, 24);

  // The narrowest floater at 150% zoom, then at 100%.
  for (final width in [373.0, 560.0, 1200.0]) {
    testWidgets('fits a ${width.toInt()} wide floater', (tester) async {
      await loadRealFonts(tester);
      tester.view.physicalSize = Size(width, 460);
      tester.view.devicePixelRatio = 1;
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
        ..onRequest = (method, params) async {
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
                  title: 'Trip planning',
                  createdAt: at,
                  updatedAt: at,
                  lastMessageAt: at,
                  tier: GaiaTier.standard,
                  temporaryAt: at,
                  projectId: 'p1',
                ).toJson(),
              ];
            case 'projects':
              return [
                GaiaProject(
                  id: 'p1',
                  name: 'A project with quite a long name',
                  folders: const {'desk': 'D:/Project'},
                  createdAt: at,
                  updatedAt: at,
                ).toJson(),
              ];
            case 'messages' || 'btws' || 'drafts':
              return <Object?>[];
          }
          return null;
        };
      await main.startCompanion();
      final controller = GaiaController(
        pipe: companion,
        window: FakeGaiaWindow(),
        runners: {kGaiaClaudeCodeAdapter: FakeClaudeRunner()},
        cliVersions: {kGaiaClaudeCodeAdapter: () async => (2, 2, 0)},
        exit: (_) {},
      )..unreadableClis = {kGaiaClaudeCodeAdapter};
      await tester.runAsync(() async {
        await controller.start();
        await controller.onHotkey('small');
        await controller.selectChat('c1');
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      controller.inboxCount = controller.memoryAlertAt;
      await tester.pumpWidget(GaiaApp(controller: controller));
      await tester.pump(const Duration(seconds: 1));
      expect(controller.currentChat?.temporary, isTrue);
      expect(find.byIcon(Icons.hourglass_empty), findsOneWidget);
      expect(find.byIcon(Icons.inbox_outlined), findsOneWidget);
      expect(find.byIcon(Icons.warning_amber), findsOneWidget);
      // Its label where there's room for it; an overflow fails the test as
      // it's laid out.
      expect(
        find.text('Temporary'),
        width < 1000 ? findsNothing : findsOneWidget,
      );
    });
  }
}
