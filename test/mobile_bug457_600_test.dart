// Mobile fix pass BUG-457, BUG-459, BUG-600 (OnePlus 12R audit M7): the To-Do
// page's touch targets, focus through a rotation, and scrolling the task
// panel over its subtasks.

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:irondash_message_channel/irondash_message_channel.dart';
// ignore: implementation_imports
import 'package:super_native_extensions/src/native/context.dart';
import 'package:voyager/data/repositories/drift_repositories.dart';
import 'package:voyager/domain/models/todo_models.dart';
import 'package:voyager/features/todo/todo_edit_panel.dart';

import 'support/todo_page_harness.dart';

Future<void> _pump(WidgetTester tester, {int frames = 8}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

void _phone(WidgetTester tester, [Size size = const Size(361, 794)]) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _openTask(WidgetTester tester, String title) async {
  await tester.tap(find.text(title).first);
  await _pump(tester, frames: 10);
  expect(find.byType(TodoEditPanel), findsOneWidget);
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await _pump(tester, frames: 20);
}

Future<void> _seedSubtasks(DriftTodoRepository repo, int count) async {
  final now = DateTime.now().toUtc();
  for (var i = 0; i < count; i++) {
    await repo.upsertTask(
      TodoTask(
        id: 'sub-$i',
        listId: todoHarnessListId,
        parentTaskId: 'task-00000',
        title: 'Sub $i',
        sortOrder: 1000000 + i,
        createdAt: now,
        updatedAt: now,
      ),
    );
  }
}

Future<List<String>> _subtaskOrder(DriftTodoRepository repo) async {
  final subs = await repo.listSubtasks('task-00000');
  subs.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
  return [for (final s in subs) s.title];
}

Finder _inPanel(Finder finder) => find.descendant(
  of: find.byType(TodoEditPanel),
  matching: finder,
  skipOffstage: false,
);

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    // The panel's gallery strip is a drop target, which registers its formats
    // with a native channel a widget test doesn't have.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('dev.irondash.engine_context'),
          (_) async => 1,
        );
    (superNativeExtensionsContext as MockMessageChannelContext)
      ..registerMockMethodCallHandler('DropManager', (_) async => null)
      ..registerMockMethodCallHandler('DragManager', (_) async => null);
  });

  final android = TargetPlatformVariant.only(TargetPlatform.android);

  testWidgets(
    'BUG-600: a swipe over the subtasks scrolls the panel; a long press lifts one',
    (tester) async {
      _phone(tester, const Size(361, 460));
      final db = await pumpTodoPage(
        tester,
        active: 2,
        done: 0,
        seedExtra: (repo) => _seedSubtasks(repo, 6),
      );
      final repo = DriftTodoRepository(db);
      await _openTask(tester, 'Task 0');
      await _pump(tester, frames: 10);
      final before = await _subtaskOrder(repo);

      final sub = _inPanel(find.text('Sub 1', skipOffstage: false));
      await tester.ensureVisible(sub);
      await _pump(tester);
      final top = tester.getRect(sub).top;
      await tester.drag(sub, const Offset(0, 150));
      await _pump(tester, frames: 20);
      expect(await _subtaskOrder(repo), before);
      expect(tester.getRect(sub).top, greaterThan(top), reason: 'scrolled');

      // Held, then dragged down: it moves.
      final moving = _inPanel(find.text('Sub 0', skipOffstage: false));
      await tester.ensureVisible(moving);
      await _pump(tester);
      final gesture = await tester.startGesture(tester.getCenter(moving));
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(const Offset(0, 12));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await _pump(tester, frames: 20);
      expect(await _subtaskOrder(repo), isNot(before));
      await _unmount(tester);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 700)),
      );
      await _pump(tester, frames: 4);
    },
    variant: android,
  );

  testWidgets('BUG-457: the panel and list header buttons are 48 on a phone', (
    tester,
  ) async {
    _phone(tester);
    await pumpTodoPage(tester, active: 1, done: 0, seedSecondList: true);
    await _openTask(tester, 'Task 0');
    for (final tooltip in ['Close', 'Add subtask', 'Manage lists']) {
      final size = tester.getSize(find.byTooltip(tooltip).last);
      expect(size.width, greaterThanOrEqualTo(48), reason: tooltip);
      expect(size.height, greaterThanOrEqualTo(48), reason: tooltip);
    }
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-459: a rotation keeps the Notes field focused', (
    tester,
  ) async {
    _phone(tester);
    await pumpTodoPage(tester, active: 1, done: 0);
    await _openTask(tester, 'Task 0');
    final notes = _inPanel(find.byType(EditableText)).at(1);
    await tester.tap(notes);
    await _pump(tester);
    EditableTextState notesState() =>
        tester.state(_inPanel(find.byType(EditableText)).at(1));
    expect(notesState().widget.focusNode.hasFocus, isTrue);

    _phone(tester, const Size(794, 361));
    await _pump(tester, frames: 10);
    _phone(tester);
    await _pump(tester, frames: 10);
    expect(notesState().widget.focusNode.hasFocus, isTrue);
    await _unmount(tester);
  }, variant: android);
}
