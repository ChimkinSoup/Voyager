// The "+" beside "Add subtask" matches the field's first line, and stays that
// tall when the text wraps onto more lines.

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/core/widgets/glass_button.dart';
import 'package:voyager/core/widgets/notched_field_border.dart';
import 'package:voyager/features/todo/todo_edit_panel.dart';

import 'support/todo_page_harness.dart';

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  testWidgets(
    'the add-subtask button keeps its one-line height when the text wraps',
    (tester) async {
      tester.view.physicalSize = const Size(900, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await pumpTodoPage(tester, active: 1, done: 0);
      await tester.tap(find.text('Task 0'));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 120));
      }

      final input = find.ancestor(
        of: find.descendant(
          of: find.byType(TodoEditPanel),
          matching: find.text('Add subtask'),
        ),
        matching: find.byType(TextField),
      );
      final element = tester.element(input);
      final field = find.ancestor(
        of: find.byElementPredicate((e) => e == element),
        matching: find.byType(NotchedFieldBorder),
      );
      final button = find.byWidgetPredicate(
        (w) => w is GlassButton && w.tooltip == 'Add subtask',
      );

      final oneLine = tester.getRect(field);
      final before = tester.getRect(button);
      expect(before.top, closeTo(oneLine.top, 0.5));
      expect(before.height, closeTo(oneLine.height, 0.5));

      await tester.enterText(input, 'a long subtask title ' * 12);
      await tester.pump();

      final wrapped = tester.getRect(field);
      final after = tester.getRect(button);
      expect(wrapped.height, greaterThan(oneLine.height + 10));
      expect(after.height, before.height);
      expect(after.top, closeTo(wrapped.top, 0.5));
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.android,
    }),
  );
}
