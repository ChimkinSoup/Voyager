// A subtask lifts into a drag only after a short hold, and never while its
// text is being edited, where the same press and move selects text. Enter
// shows a renamed subtask's new title at once, never the old one first.

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/widgets/voyager_checkbox.dart';
import 'package:voyager/data/database/app_database.dart';
import 'package:voyager/data/remote/in_memory_sync.dart';
import 'package:voyager/data/repositories/drift_repositories.dart';
import 'package:voyager/domain/models/todo_models.dart';
import 'package:voyager/features/todo/todo_edit_panel.dart';
import 'package:voyager/features/todo/todo_subtask_draft_store.dart';

import 'fakes/fake_weather_api_client.dart';

Future<void> _pumpPanel(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final now = DateTime.utc(2026);
  TodoTask task(String id, {String? parentId, int sortOrder = 0}) => TodoTask(
    id: id,
    listId: 'list',
    parentTaskId: parentId,
    title: id,
    sortOrder: sortOrder,
    createdAt: now,
    updatedAt: now,
  );
  final parent = task('parent');
  final db = AppDatabase.inMemory();
  addTearDown(db.close);
  final repo = DriftTodoRepository(db);
  await repo.upsertTask(parent);
  await repo.upsertTask(task('first subtask', parentId: parent.id));
  await repo.upsertTask(
    task('second subtask', parentId: parent.id, sortOrder: 1),
  );

  final container = ProviderContainer(
    overrides: [
      databaseProvider.overrideWithValue(db),
      syncRepositoryProvider.overrideWithValue(InMemorySyncRepository()),
      weatherApiClientProvider.overrideWithValue(FakeWeatherApiClient()),
      todoSubtaskDraftStoreProvider.overrideWithValue(
        MemoryTodoSubtaskDraftStore(),
      ),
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
  expect(_firstIsOnTop(tester), isTrue);
}

bool _firstIsOnTop(WidgetTester tester) =>
    tester.getTopLeft(find.text('first subtask')).dy <
    tester.getTopLeft(find.text('second subtask')).dy;

/// Presses the pointer at [from] for [hold], then moves it by [by] and lets go.
/// The steps are small, as a real mouse's are: a row drag starts after 1px and
/// a text selection after 2px, so one big step would hide which comes first.
Future<void> _drag(
  WidgetTester tester,
  Offset from, {
  required Duration hold,
  required Offset by,
  PointerDeviceKind kind = PointerDeviceKind.mouse,
}) async {
  final pointer = await tester.startGesture(from, kind: kind);
  await tester.pump(hold);
  final steps = (by.distance / 1.5).ceil();
  for (var i = 0; i < steps; i++) {
    await pointer.moveBy(by / steps.toDouble());
    await tester.pump(const Duration(milliseconds: 16));
  }
  await pointer.up();
  await tester.pumpAndSettle();
  // The new order is saved on a timer of its own.
  await tester.pump(const Duration(milliseconds: 1));
  await tester.pumpAndSettle();
}

/// A phone lifts a row on a long press instead.
final _desktop = TargetPlatformVariant.only(TargetPlatform.windows);

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  testWidgets('Enter shows the new title at once', (tester) async {
    await _pumpPanel(tester);
    await tester.tap(find.text('first subtask'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byWidgetPredicate(
        (w) => w is EditableText && w.controller.text == 'first subtask',
      ),
      'renamed',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.text('first subtask'), findsNothing, reason: 'frame $i');
      expect(find.text('renamed'), findsOneWidget, reason: 'frame $i');
    }
    await tester.pumpAndSettle();
  }, variant: _desktop);

  testWidgets('a held subtask drags', (tester) async {
    await _pumpPanel(tester);
    await _drag(
      tester,
      tester.getCenter(find.text('first subtask')),
      hold: const Duration(milliseconds: 250),
      by: const Offset(0, 90),
    );
    expect(_firstIsOnTop(tester), isFalse);
  }, variant: _desktop);

  testWidgets('a slow click still opens a subtask, or checks it', (
    tester,
  ) async {
    await _pumpPanel(tester);
    await _drag(
      tester,
      tester.getCenter(find.byType(VoyagerCheckbox).last),
      hold: const Duration(milliseconds: 300),
      by: Offset.zero,
    );
    expect(
      tester.widget<VoyagerCheckbox>(find.byType(VoyagerCheckbox).last).value,
      isTrue,
    );

    await _drag(
      tester,
      tester.getCenter(find.text('first subtask')),
      hold: const Duration(milliseconds: 300),
      by: Offset.zero,
    );
    expect(
      find.byWidgetPredicate(
        (w) => w is EditableText && w.controller.text == 'first subtask',
      ),
      findsOneWidget,
    );
  }, variant: _desktop);

  testWidgets('on a phone a long press drags', (tester) async {
    await _pumpPanel(tester);
    await _drag(
      tester,
      tester.getCenter(find.text('first subtask')),
      hold: const Duration(milliseconds: 600),
      by: const Offset(0, 90),
      kind: PointerDeviceKind.touch,
    );
    expect(_firstIsOnTop(tester), isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('a press that moves at once does not drag', (tester) async {
    await _pumpPanel(tester);
    await _drag(
      tester,
      tester.getCenter(find.text('first subtask')),
      hold: const Duration(milliseconds: 100),
      by: const Offset(0, 90),
    );
    expect(_firstIsOnTop(tester), isTrue);
  }, variant: _desktop);

  for (final hold in const [
    Duration(milliseconds: 20),
    Duration(milliseconds: 700),
  ]) {
    testWidgets('editing: a ${hold.inMilliseconds}ms press and move selects '
        'text and does not drag', (tester) async {
      await _pumpPanel(tester);
      await tester.tap(find.text('first subtask'));
      await tester.pumpAndSettle();
      final text = tester.getRect(find.text('first subtask'));
      final controller = tester
          .widget<EditableText>(
            find.byWidgetPredicate(
              (w) => w is EditableText && w.controller.text == 'first subtask',
            ),
          )
          .controller;

      await _drag(
        tester,
        text.centerLeft + const Offset(2, 0),
        hold: hold,
        by: const Offset(80, 0),
      );
      expect(controller.selection.isCollapsed, isFalse);

      await _drag(
        tester,
        text.centerLeft + const Offset(2, 0),
        hold: hold,
        by: const Offset(0, 90),
      );
      expect(_firstIsOnTop(tester), isTrue);
    }, variant: _desktop);
  }
}
