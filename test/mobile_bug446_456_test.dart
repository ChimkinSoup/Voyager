// Mobile fix pass BUG-446 … BUG-456 (OnePlus 12R audit M7): the To-Do page on
// a phone — scrolling, Back, the edit panel's layout, list search and the
// list manager.

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/widgets/context_menu.dart';
import 'package:voyager/data/repositories/drift_repositories.dart';
import 'package:voyager/domain/models/todo_models.dart';
import 'package:voyager/features/shell/shell_back_interceptor.dart';
import 'package:voyager/features/todo/todo_edit_panel.dart';
import 'package:voyager/features/todo/todo_page.dart';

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

Future<List<String>> _order(DriftTodoRepository repo) async {
  final tasks = (await repo.listTasks(
    todoHarnessListId,
  )).where((t) => !t.completed && !t.isSubtask).toList();
  tasks.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
  return [for (final t in tasks) t.title];
}

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  final android = TargetPlatformVariant.only(TargetPlatform.android);

  testWidgets(
    'BUG-446: a swipe on a task row scrolls the list instead of moving the task',
    (tester) async {
      _phone(tester);
      final db = await pumpTodoPage(tester, active: 25, done: 0);
      final repo = DriftTodoRepository(db);
      final before = await _order(repo);

      await tester.fling(find.text('Task 3'), const Offset(0, -300), 1500);
      await _pump(tester, frames: 20);

      expect(await _order(repo), before);
      expect(find.text('Task 0'), findsNothing, reason: 'the list scrolled');
      await _unmount(tester);
    },
    variant: android,
  );

  testWidgets(
    'BUG-446: a long press lifts the row, and letting go in place opens its menu',
    (tester) async {
      _phone(tester);
      final db = await pumpTodoPage(tester, active: 5, done: 0);
      final repo = DriftTodoRepository(db);
      final before = await _order(repo);

      await tester.longPress(find.text('Task 1'));
      await _pump(tester, frames: 10);
      expect(find.text('Delete task'), findsOneWidget);
      expect(await _order(repo), before);

      // A held row dragged down moves instead, with no menu.
      await tester.tapAt(const Offset(5, 5));
      await _pump(tester);
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Task 1')),
      );
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(const Offset(0, 20));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await _pump(tester, frames: 20);
      expect(find.text('Delete task'), findsNothing);
      expect(await _order(repo), isNot(before));
      await _unmount(tester);
      // The reorder's sync waits out ScrollActivityGate, on the real clock.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 700)),
      );
      await _pump(tester, frames: 4);
    },
    variant: android,
  );

  testWidgets('BUG-447: Back closes an open row menu first', (tester) async {
    _phone(tester);
    await pumpTodoPage(tester, active: 3, done: 0);
    await tester.longPress(find.text('Task 1'));
    await _pump(tester);
    expect(find.text('Delete task'), findsOneWidget);
    expect(contextMenuIsOpen, isTrue);

    expect(ShellBackInterceptors.instance.handle(), isTrue);
    await _pump(tester);
    expect(find.text('Delete task'), findsNothing);
    expect(ShellBackInterceptors.instance.handle(), isFalse);
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-448: Back closes the task panel with its edits saved', (
    tester,
  ) async {
    _phone(tester);
    final db = await pumpTodoPage(tester, active: 3, done: 0);
    await _openTask(tester, 'Task 0');
    final title = find.descendant(
      of: find.byType(TodoEditPanel),
      matching: find.byType(EditableText),
    );
    await tester.enterText(title.first, 'Task 0 edited');
    await tester.pump();

    expect(ShellBackInterceptors.instance.handle(), isTrue);
    await _pump(tester, frames: 12);
    expect(find.byType(TodoEditPanel), findsNothing);
    final saved = await DriftTodoRepository(db).getTask('task-00000');
    expect(saved?.title, 'Task 0 edited');
    expect(ShellBackInterceptors.instance.handle(), isFalse);
    await _unmount(tester);
  }, variant: android);

  testWidgets(
    'BUG-449: on a short panel "Add subtask" sits above the subtask rows',
    (tester) async {
      // The phone's height with the keyboard up.
      _phone(tester, const Size(361, 460));
      await pumpTodoPage(
        tester,
        active: 2,
        done: 0,
        seedExtra: (repo) async {
          final now = DateTime.now().toUtc();
          for (var i = 0; i < 2; i++) {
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
        },
      );
      await _openTask(tester, 'Task 0');
      final addSubtask = find.descendant(
        of: find.byType(TodoEditPanel),
        matching: find.text('Add subtask'),
      );
      await tester.ensureVisible(addSubtask);
      await _pump(tester);
      final firstSub = find.text('Sub 0');
      await tester.ensureVisible(firstSub);
      await _pump(tester);
      final fieldBottom = tester
          .getRect(
            find.ancestor(of: addSubtask, matching: find.byType(TextField)),
          )
          .bottom;
      expect(tester.getRect(firstSub).top, greaterThan(fieldBottom));
      await _unmount(tester);
    },
    variant: android,
  );

  // Landscape is the expanded layout with the panel beside the list: no
  // longer "compact", but the panel is narrower than in portrait.
  for (final (way, size) in [
    ('portrait', const Size(361, 794)),
    ('landscape', const Size(794, 361)),
  ]) {
    testWidgets('BUG-450: the due date reads in full on a phone, $way', (
      tester,
    ) async {
      _phone(tester, size);
      final due = DateTime(2026, 11, 28, 9, 30);
      await pumpTodoPage(
        tester,
        active: 1,
        done: 0,
        configureList: (list) => list,
        seedExtra: (repo) async {
          final task = (await repo.getTask('task-00000'))!;
          await repo.upsertTask(
            task.copyWith(dueDate: due.toUtc(), dueHasTime: true),
          );
        },
      );
      await _openTask(tester, 'Task 0');
      final label = find.descendant(
        of: find.byType(TodoEditPanel),
        matching: find.textContaining('Sat, Nov 28 at 9:30'),
      );
      expect(label, findsOneWidget);
      // "Reset due date" wraps under the date rather than taking its room.
      // (The test font's glyphs are far wider than a phone's, so whether the
      // whole label then fits is for the device to show.)
      final reset = tester.getRect(find.text('Reset due date'));
      expect(reset.top, greaterThan(tester.getRect(label).bottom));
      await _unmount(tester);
    }, variant: android);
  }

  testWidgets(
    'BUG-451: the panel\'s list flag says "Move to list", the strip "Paste or tap"',
    (tester) async {
      _phone(tester);
      await pumpTodoPage(tester, active: 1, done: 0, seedSecondList: true);
      await _openTask(tester, 'Task 0');
      expect(find.byTooltip('Move to list'), findsOneWidget);
      expect(find.byTooltip('Move to journal'), findsNothing);
      expect(find.text('Paste or tap'), findsOneWidget);
      await _unmount(tester);
    },
    variant: android,
  );

  testWidgets('BUG-452: a list made in Manage lists opens its settings', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpTodoPage(tester, active: 1, done: 0);
    await tester.tap(find.byTooltip('Manage lists'));
    await _pump(tester);
    await tester.tap(find.text('New list'));
    await _pump(tester);
    await tester.enterText(find.byType(TextField).last, 'Work M7');
    await tester.tap(find.text('Create'));
    await _pump(tester, frames: 12);
    expect(find.text('Work M7'), findsOneWidget);

    final more = find.descendant(
      of: find.ancestor(
        of: find.text('Work M7'),
        matching: find.byType(ListTile),
      ),
      matching: find.byTooltip('More'),
    );
    await tester.tap(more);
    await _pump(tester);
    await tester.tap(find.text('Settings').last);
    await _pump(tester, frames: 12);
    expect(find.text('Work M7 settings'), findsOneWidget);
    await _unmount(tester);
  });

  testWidgets(
    'BUG-453: a search button, the keyboard action steps, no panel over results',
    (tester) async {
      _phone(tester);
      await pumpTodoPage(tester, active: 15, done: 0);
      await tester.tap(find.byTooltip('Search this list'));
      await _pump(tester);
      await tester.enterText(find.byType(TextField).first, 'Task 1');
      await _pump(tester, frames: 12);
      expect(find.text('6 matches'), findsOneWidget);
      expect(find.byType(TodoEditPanel), findsNothing);

      final field = find.byType(TextField).first;
      expect(
        tester.widget<TextField>(field).textInputAction,
        TextInputAction.search,
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await _pump(tester, frames: 12);
      expect(find.byType(TodoEditPanel), findsNothing);
      expect(
        tester.widget<TextField>(field).focusNode?.hasFocus,
        isTrue,
        reason: 'the keyboard stays up for the next step',
      );
      await _unmount(tester);
    },
    variant: android,
  );

  testWidgets(
    'BUG-454: hiding completed tasks with the section shown throws nothing',
    (tester) async {
      await pumpTodoPage(tester, active: 3, done: 2);
      expect(find.textContaining('Completed ('), findsOneWidget);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(TodoPage)),
      );
      final settings = await container.read(settingsProvider.future);
      await container
          .read(settingsProvider.notifier)
          .saveSettings(settings.copyWith(hideCompletedTasks: true));
      await _pump(tester, frames: 12);
      expect(tester.takeException(), isNull);
      expect(find.textContaining('Completed ('), findsNothing);
      await _unmount(tester);
    },
  );

  testWidgets(
    'BUG-455: landscape with the keyboard up lays out without overflowing',
    (tester) async {
      _phone(tester, const Size(794, 361));
      await pumpTodoPage(tester, active: 3, done: 0);
      await _openTask(tester, 'Task 0');
      tester.view.viewInsets = const FakeViewPadding(bottom: 230);
      addTearDown(tester.view.resetViewInsets);
      await _pump(tester, frames: 12);
      expect(tester.takeException(), isNull);
      await _unmount(tester);
    },
    variant: android,
  );

  testWidgets(
    'BUG-456: at font scale 2.0 the empty image strip reads by words',
    (tester) async {
      _phone(tester);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpTodoPage(tester, active: 1, done: 0);
      await _openTask(tester, 'Task 0');
      final label = find.text('No images yet');
      await tester.ensureVisible(label);
      await _pump(tester);
      // The hint took all the width it wanted and left the label a letter's
      // width; now each gets half the strip.
      final strip = tester.getSize(
        find.ancestor(of: label, matching: find.byType(Row)).first,
      );
      expect(tester.getSize(label).width, greaterThan(strip.width / 3));
      await _unmount(tester);
    },
    variant: android,
  );
}
