// BUG-801: a subtask Gaia changes must show in an open edit panel. The panel
// re-reads its subtasks only when the remote-tasks epoch moves, and Gaia's
// writes didn't move it.

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/data/database/app_database.dart';
import 'package:voyager/data/remote/in_memory_sync.dart';
import 'package:voyager/data/repositories/drift_repositories.dart';
import 'package:voyager/domain/models/todo_models.dart';
import 'package:voyager/features/gaia/host/gaia_app_writes.dart';
import 'package:voyager/features/todo/todo_edit_panel.dart';

import 'fakes/fake_weather_api_client.dart';

final _now = DateTime.utc(2026, 1, 1);

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  testWidgets('an open panel shows a subtask Gaia edited', (tester) async {
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    final repo = DriftTodoRepository(db);
    final parent = TodoTask(
      id: 't1',
      listId: 'list-1',
      title: 'CS245 FINAL EXAM',
      createdAt: _now,
      updatedAt: _now,
    );
    final subtask = TodoTask(
      id: 'sub-0',
      listId: 'list-1',
      parentTaskId: 't1',
      title: 'Old blurb',
      createdAt: _now,
      updatedAt: _now,
    );
    await repo.upsertTask(parent);
    await repo.upsertTask(subtask);
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        syncRepositoryProvider.overrideWithValue(InMemorySyncRepository()),
        weatherApiClientProvider.overrideWithValue(FakeWeatherApiClient()),
      ],
    );
    addTearDown(container.dispose);
    await container.read(settingsProvider.future);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 420,
              height: 900,
              child: TodoEditPanel(
                task: parent,
                listColor: 0xFF3366FF,
                onClose: () {},
                onChanged: () {},
                onToggleCompleted: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Old blurb'), findsOneWidget);

    await tester.runAsync(
      () => GaiaAppWrites(
        container,
      ).saveTasks([subtask.copyWith(title: 'Merged blurb')]),
    );
    await tester.pumpAndSettle();

    expect(find.text('Merged blurb'), findsOneWidget);
    expect(find.text('Old blurb'), findsNothing);
  });
}
