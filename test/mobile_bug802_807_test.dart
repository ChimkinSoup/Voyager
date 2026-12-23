import 'dart:ui' show CheckedState;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/widgets/context_menu.dart';
import 'package:voyager/core/widgets/date_selector_popover.dart';
import 'package:voyager/core/widgets/datetime_selector_popover.dart';
import 'package:voyager/core/widgets/glass_button.dart';
import 'package:voyager/core/widgets/voyager_toast.dart';

import 'date_picker_settings_scope.dart';
import 'narrow_window_harness.dart' show loadRealFonts;
import 'support/todo_page_harness.dart';

/// Fixes from the 2026-12-20 mobile fix pass (BUG-802 … BUG-807), on the test
/// binding's default platform, Android. The large-text layouts of the workout
/// history and the cheat sheet are in their own files.
void main() {
  testWidgets('BUG-803: a task names its checkbox and star, with their state', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpTodoPage(tester, active: 1, done: 0);
    expect(
      find.semantics.byPredicate(
        (node) =>
            node.label.startsWith('Task ') &&
            node.flagsCollection.isChecked == CheckedState.isFalse,
      ),
      findsOne,
    );
    expect(
      find.semantics.byPredicate(
        (node) => node.label == 'Star' && node.flagsCollection.isButton,
      ),
      findsOne,
    );
    handle.dispose();
  });

  testWidgets('BUG-803: a row with a menu is one node, not a box around one', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ContextMenuRegion(
            itemsBuilder: () => const [],
            child: ListTile(title: const Text('Row'), onTap: () {}),
          ),
        ),
      ),
    );
    final row = tester.getSemantics(find.text('Row')).getSemanticsData();
    expect(row.hasAction(SemanticsAction.tap), isTrue);
    expect(row.hasAction(SemanticsAction.longPress), isTrue);
    expect(
      find.semantics.byPredicate(
        (node) =>
            node.label.isEmpty &&
            node.getSemanticsData().hasAction(SemanticsAction.tap),
      ),
      findsNothing,
    );
    handle.dispose();
  });

  testWidgets('BUG-804: a toast action is its own button, not the screen', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            context = c;
            return const Scaffold();
          },
        ),
      ),
    );
    showVoyagerToast(
      context,
      message: 'Entry deleted',
      actions: [VoyagerToastAction(label: 'Undo', onPressed: () {})],
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    final undo = tester.getSemantics(find.text('Undo'));
    expect(undo.flagsCollection.isButton, isTrue);
    expect(undo.label, 'Undo');
    final button = tester.getSize(
      find.ancestor(of: find.text('Undo'), matching: find.byType(GlassButton)),
    );
    expect(undo.rect.width, lessThanOrEqualTo(button.width + 1));
    expect(undo.rect.height, lessThanOrEqualTo(button.height + 1));
    await tester.pumpWidget(const SizedBox());
    handle.dispose();
  });

  group('BUG-807: the date pickers hold their layout at a 2.0 font size', () {
    Future<void> pump(WidgetTester tester, Size size, Widget picker) async {
      tester.view.physicalSize = const Size(361, 794);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await loadRealFonts(tester);
      await tester.pumpWidget(
        datePickerSettingsScope(
          MaterialApp(
            theme: VoyagerTheme.dark(),
            home: Scaffold(
              body: Center(
                child: SizedBox.fromSize(size: size, child: picker),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    void expectDaysWhole(WidgetTester tester) {
      expect(tester.takeException(), isNull);
      final day = tester.renderObject<RenderParagraph>(find.text('26').first);
      expect(day.size.height, greaterThanOrEqualTo(day.textSize.height));
      expect(
        day.getMaxIntrinsicWidth(double.infinity),
        lessThanOrEqualTo(day.size.width + 0.01),
        reason: 'the day is on one line',
      );
    }

    testWidgets('date', (tester) async {
      await pump(
        tester,
        kDateSelectorPopoverSize,
        DateSelectorPopover(
          initialStartDate: DateTime(2026, 11, 26),
          initialEndDate: DateTime(2026, 11, 26),
          singleDateMode: true,
        ),
      );
      expectDaysWhole(tester);
    });

    testWidgets('date and time', (tester) async {
      await pump(
        tester,
        Size(345, kDateTimeSelectorPopoverSize.height),
        DateTimeSelectorPopover(initialDateTime: DateTime(2026, 11, 26, 12)),
      );
      expectDaysWhole(tester);
      final editable = tester.state<EditableTextState>(
        find.byType(EditableText),
      );
      final render = editable.renderEditable;
      expect(
        render.getMaxIntrinsicWidth(double.infinity),
        lessThanOrEqualTo(render.size.width),
        reason: 'the time field shows the whole time',
      );
    });
  });
}
