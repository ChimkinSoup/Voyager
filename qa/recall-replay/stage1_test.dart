// Recall replay, stage 1 (GAIA_MEMORY_TOPICS_HLD.md §4.2): scores every case in
// cases.json against the stores export_stores.py wrote, with the real
// gaiaRecallCandidates, into out/stage1.json. Run from the repo root:
//   flutter test qa/recall-replay/stage1_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/features/gaia/host/gaia_memories.dart';

void main() {
  test('recall replay stage 1', () {
    const dir = 'qa/recall-replay';
    final cases = jsonDecode(File('$dir/cases.json').readAsStringSync()) as List;
    final out = <String, Object>{};
    final t0 = DateTime.utc(2026);
    for (final storeName in ['juno', 'qa']) {
      final store =
          jsonDecode(File('$dir/out/store_$storeName.json').readAsStringSync())
              as Map;
      final tree = GaiaTopicTree([
        for (final t in store['topics'] as List)
          GaiaMemoryTopic(
            id: t['id'] as String,
            name: t['name'] as String,
            parentId: t['parentId'] as String?,
            createdAt: t0,
            updatedAt: t0,
          ),
      ]);
      // Pinned ones are in the system prompt, not recalled.
      final memories = [
        for (final m in store['memories'] as List)
          if (m['pinned'] != true)
            GaiaMemory(
              id: m['id'] as String,
              text: m['text'] as String,
              tags: [...(m['tags'] as List).cast<String>()],
              topicIds: [...(m['topicIds'] as List).cast<String>()],
              status: GaiaMemoryStatus.active,
              createdAt: t0,
              updatedAt: t0,
            ),
      ];
      for (final c in cases.cast<Map>().where((c) => c['store'] == storeName)) {
        final project = c['project'] as String?;
        final home =
            project == null ? const <String>{} : tree.subtree(project);
        final message = c['message'] as String;
        final image = (c['imageText'] as String?) ?? '';
        final text = [message, if (image.isNotEmpty) image].join('\n\n');
        final all = gaiaRecallCandidates(
          memories,
          tree,
          text,
          message: message,
          home: home,
          limit: 100000,
        );
        out[c['id'] as String] = {
          'ranked': [
            for (final x in all)
              {
                'id': x.memory.id,
                'score': x.score,
                'strength': x.strength,
                'rare': x.rare,
                'strong': gaiaRecallStrong(x),
              },
          ],
          'paths': {
            for (final m in memories)
              m.id: gaiaMemoryTopicPath(m, tree, prefer: home) ?? 'Unsorted',
          },
        };
      }
    }
    File('$dir/out/stage1.json').writeAsStringSync(jsonEncode(out));
  });
}
