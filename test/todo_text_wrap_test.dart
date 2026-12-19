// Long to-do text wraps instead of being cut off: the task row's title, and
// the fields a title or subtask is typed into, which still behave as one line
// of text (Enter submits, a pasted line break is dropped).

import 'dart:math' as math;

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/widgets/labeled_text_field.dart';
import 'package:voyager/data/database/app_database.dart';
import 'package:voyager/data/remote/in_memory_sync.dart';
import 'package:voyager/data/repositories/drift_repositories.dart';
import 'package:voyager/domain/models/todo_models.dart';
import 'package:voyager/features/todo/todo_edit_panel.dart';
import 'package:voyager/features/todo/todo_subtask_draft_store.dart';

import 'fakes/fake_weather_api_client.dart';
import 'support/todo_page_harness.dart';

const _long =
    'Call the landlord about the leaking kitchen tap and ask whether the '
    'plumber can come on Thursday morning before work';

/// Selects everything in [field] and checks the highlight it paints covers
/// the text's own boxes and nothing past the end of a wrapped line.
Future<void> _expectHighlightHugsText(WidgetTester tester, Finder field) async {
  final state = tester.state<EditableTextState>(
    find.descendant(of: field, matching: find.byType(EditableText)),
  );
  expect(state.widget.focusNode.hasFocus, isTrue);
  const all = TextSelection(baseOffset: 0, extentOffset: _long.length);
  state.widget.controller.selection = all;
  await tester.pump();

  final editable = state.renderEditable;
  final color = editable.selectionColor!.toARGB32();
  final painted = <Rect>[];
  expect(
    editable,
    paints..everything((method, args) {
      if (method == #drawRect && (args[1] as Paint).color.toARGB32() == color) {
        painted.add(args[0] as Rect);
      }
      return true;
    }),
  );
  // Laid out apart from the field: the boxes RenderEditable reports follow
  // the field's own width style, so they would agree with a wrong highlight.
  final painter = TextPainter(
    text: editable.text,
    textDirection: TextDirection.ltr,
    textScaler: editable.textScaler,
    strutStyle: editable.strutStyle,
  )..layout(maxWidth: editable.size.width - editable.cursorWidth - 1);
  addTearDown(painter.dispose);
  final text = [
    for (final box in painter.getBoxesForSelection(all)) box.toRect(),
  ];
  expect(text.length, greaterThan(1), reason: 'the text should wrap');
  expect(painted.length, text.length);
  for (var i = 0; i < text.length; i++) {
    // A space the line wrapped at hangs past the paragraph, where the field
    // clips its highlight.
    final right = math.min(text[i].right, painter.width);
    expect(painted[i].right, moreOrLessEquals(right, epsilon: 1));
  }
}

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  testWidgets('a long task title wraps in the list instead of an ellipsis', (
    tester,
  ) async {
    await pumpTodoPage(
      tester,
      active: 1,
      done: 0,
      seedExtra: (repo) async {
        final now = DateTime.now().toUtc();
        await repo.upsertTask(
          TodoTask(
            id: 'long',
            listId: todoHarnessListId,
            title: _long,
            sortOrder: 0,
            createdAt: now,
            updatedAt: now,
          ),
        );
      },
    );

    final paragraph = tester.renderObject<RenderParagraph>(
      find.text(_long, findRichText: true).first,
    );
    expect(paragraph.didExceedMaxLines, isFalse);
    final lines = paragraph
        .getBoxesForSelection(
          const TextSelection(baseOffset: 0, extentOffset: _long.length),
        )
        .map((b) => b.top)
        .toSet();
    expect(lines.length, greaterThan(1), reason: 'the title should wrap');
  });

  testWidgets('a wrapped subtask highlights only its text', (tester) async {
    final now = DateTime.utc(2026);
    final parent = TodoTask(
      id: 'parent',
      listId: todoHarnessListId,
      title: 'Parent',
      createdAt: now,
      updatedAt: now,
    );
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    final repo = DriftTodoRepository(db);
    await repo.upsertTask(parent);
    await repo.upsertTask(
      TodoTask(
        id: 'sub',
        listId: todoHarnessListId,
        parentTaskId: parent.id,
        title: _long,
        createdAt: now,
        updatedAt: now,
      ),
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
    final panel = find.byType(TodoEditPanel);
    final line = find.descendant(of: panel, matching: find.text(_long));
    await tester.ensureVisible(line);
    await tester.pump();
    await tester.tap(line);
    await tester.pump();
    await tester.pump();

    await _expectHighlightHugsText(
      tester,
      find.descendant(
        of: panel,
        matching: find.byWidgetPredicate(
          (w) => w is TextField && w.controller?.text == _long,
        ),
      ),
    );
  });

  group('LabeledTextField softWrap', () {
    Future<void> pump(
      WidgetTester tester,
      TextEditingController controller, {
      ValueChanged<String>? onSubmitted,
    }) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 220,
              child: LabeledTextField(
                label: 'Title',
                controller: controller,
                softWrap: true,
                textInputAction: TextInputAction.next,
                onSubmitted: onSubmitted,
              ),
            ),
          ),
        ),
      ),
    );

    testWidgets('grows to show long text', (tester) async {
      final controller = TextEditingController(text: 'Short');
      addTearDown(controller.dispose);
      await pump(tester, controller);
      final short = tester.getSize(find.byType(TextField)).height;

      controller.text = _long;
      await tester.pump();
      expect(
        tester.getSize(find.byType(TextField)).height,
        greaterThan(short * 1.5),
      );
    });

    testWidgets('highlights only its text', (tester) async {
      final controller = TextEditingController(text: _long);
      addTearDown(controller.dispose);
      await pump(tester, controller);
      await tester.tap(find.byType(TextField));
      await tester.pump();
      await _expectHighlightHugsText(tester, find.byType(TextField));
    });

    testWidgets('stays one line of text: Enter submits, no line breaks', (
      tester,
    ) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      String? submitted;
      await pump(tester, controller, onSubmitted: (v) => submitted = v);

      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.keyboardType, TextInputType.text);

      await tester.enterText(find.byType(TextField), 'one\ntwo');
      expect(controller.text, 'onetwo');

      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pump();
      expect(submitted, 'onetwo');
    });
  });
}
