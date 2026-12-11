// Long to-do text wraps instead of being cut off: the task row's title, and
// the fields a title or subtask is typed into, which still behave as one line
// of text (Enter submits, a pasted line break is dropped).

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/core/widgets/labeled_text_field.dart';
import 'package:voyager/domain/models/todo_models.dart';

import 'support/todo_page_harness.dart';

const _long =
    'Call the landlord about the leaking kitchen tap and ask whether the '
    'plumber can come on Thursday morning before work';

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
