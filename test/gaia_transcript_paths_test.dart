import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/features/gaia/companion/gaia_controller.dart';

import 'fakes/gaia_fakes.dart';

/// The chat menu's Copy transcript paths: each session's file on this
/// device, under the account that ran it.
void main() {
  testWidgets('lists each session by its file, or why there is none', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final root = await Directory.systemTemp.createTemp('gaia_transcripts');
      addTearDown(() => root.delete(recursive: true));
      final a = p.join(root.path, 'a');
      final b = p.join(root.path, 'b');
      final kept = File(p.join(b, 'projects', 'C--ws', 's2.jsonl'));
      await kept.create(recursive: true);
      await Directory(p.join(a, 'projects', 'C--ws')).create(recursive: true);
      final accounts = [
        GaiaAccount(
          id: kGaiaDefaultAccountId,
          label: 'Alpha',
          adapter: kGaiaClaudeCodeAdapter,
          dir: a,
        ),
        GaiaAccount(
          id: 'b',
          label: 'Beta',
          adapter: kGaiaClaudeCodeAdapter,
          dir: b,
        ),
      ];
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
            'settings': {
              ...GaiaSettings.initial().toJson(),
              'accounts': [for (final account in accounts) account.toJson()],
            },
          },
          'chats' || 'messages' || 'drafts' => <Object?>[],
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
      await controller.start();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final at = DateTime.utc(2026, 12, 1);
      final chat = GaiaChat(
        id: 'c1',
        title: 'The chat',
        createdAt: at,
        updatedAt: at,
        lastMessageAt: at,
        tier: GaiaTier.standard,
        agentSessions: const {
          'laptop/claude_code': GaiaAgentSession(sessionId: 's1', lastSeq: 1),
          'laptop/claude_code/b': GaiaAgentSession(sessionId: 's2', lastSeq: 3),
          'phone/claude_code': GaiaAgentSession(sessionId: 's3', lastSeq: 2),
        },
      );
      expect(
        await controller.transcriptPaths(chat),
        'Gaia chat "The chat" (id c1)\n'
        'claude_code: s1 (no file on this device)\n'
        'claude_code/b: ${kept.path}\n'
        'claude_code: s3 (no file on this device)',
      );
    });
  });
}
