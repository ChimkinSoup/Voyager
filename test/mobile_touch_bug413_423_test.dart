import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/widgets/contextual_popover.dart';
import 'package:voyager/core/widgets/datetime_selector_popover.dart';
import 'package:voyager/core/widgets/notched_field_border.dart';
import 'package:voyager/core/widgets/tag_highlighted_text_field.dart';
import 'package:voyager/routing/popup_route_observer.dart';

import 'narrow_window_harness.dart';

/// Fixes from the 2026-11-28 mobile fix pass (BUG-413 … BUG-423), on the test
/// binding's default platform, Android.
void main() {
  void phoneSize(WidgetTester tester, {Size size = const Size(361, 794)}) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  group('BUG-413: closing a popup leaves the keyboard as it was', () {
    final field = FocusNode();
    tearDownAll(field.dispose);

    Future<BuildContext> pumpPage(WidgetTester tester) async {
      phoneSize(tester);
      late BuildContext button;
      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: [PopupRouteObserver()],
          home: Scaffold(
            body: Column(
              children: [
                TextField(focusNode: field),
                Builder(
                  builder: (context) {
                    button = context;
                    return const SizedBox(width: 40, height: 40);
                  },
                ),
              ],
            ),
          ),
        ),
      );
      return button;
    }

    Future<void> openAndClose(WidgetTester tester, BuildContext button) async {
      final popover = showContextualPopover<void>(
        context: button,
        buttonContext: button,
        builder: (_) => const SizedBox(height: 100, child: Text('popover')),
      );
      await tester.pumpAndSettle();
      expect(find.text('popover'), findsOneWidget);
      Navigator.of(button).pop();
      await tester.pumpAndSettle();
      await popover;
    }

    testWidgets('a field whose keyboard was put away does not take focus '
        'back', (tester) async {
      final button = await pumpPage(tester);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      field.requestFocus();
      await tester.pump();
      // Back puts the keyboard away; the field keeps its focus.
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pump();
      expect(field.hasFocus, isTrue);

      await openAndClose(tester, button);

      expect(field.hasFocus, isFalse);
    });

    testWidgets('a field typed in on a hardware keyboard keeps its focus', (
      tester,
    ) async {
      final button = await pumpPage(tester);
      field.requestFocus();
      await tester.pump();

      await openAndClose(tester, button);

      expect(field.hasFocus, isTrue);
    });

    testWidgets('a field typed in with the keyboard up gets its focus back', (
      tester,
    ) async {
      final button = await pumpPage(tester);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      field.requestFocus();
      await tester.pump();

      await openAndClose(tester, button);

      expect(field.hasFocus, isTrue);
    });
  });

  group('BUG-420 / BUG-422: the date-and-time picker on a phone', () {
    Future<void> open(WidgetTester tester, Size size) async {
      phoneSize(tester, size: size);
      await loadRealFonts(tester);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: VoyagerTheme.dark(),
            home: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: TextButton(
                    onPressed: () => showContextualPopover<DateTimePick>(
                      context: context,
                      buttonContext: context,
                      width: kDateTimeSelectorPopoverSize.width,
                      height: kDateTimeSelectorPopoverSize.height,
                      builder: (_) => DateTimeSelectorPopover(
                        initialDateTime: DateTime(2026, 11, 26, 12),
                      ),
                    ),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byType(DateTimeSelectorPopover), findsOneWidget);
    }

    testWidgets('opens without focusing its time field', (tester) async {
      await open(tester, const Size(361, 794));
      final focused = FocusManager.instance.primaryFocus?.context;
      expect(
        focused?.findAncestorStateOfType<EditableTextState>(),
        isNull,
        reason: 'a focused field raises the soft keyboard over the calendar',
      );
    });

    testWidgets('the spinner fits, and the time field shows the whole time', (
      tester,
    ) async {
      await open(tester, const Size(361, 794));
      expect(tester.takeException(), isNull);
      final editable = tester.state<EditableTextState>(
        find.byType(EditableText),
      );
      expect(editable.textEditingValue.text, '12:00 PM');
      final render = editable.renderEditable;
      expect(
        render.getMaxIntrinsicWidth(double.infinity),
        lessThanOrEqualTo(render.size.width),
      );
    });

    testWidgets('fits at 360×640', (tester) async {
      await open(tester, const Size(360, 640));
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('BUG-414: typing in a body box shorter than the image fan '
      'keeps the line in view', (tester) async {
    // The journal body with the keyboard up on a phone: about 83 dp tall,
    // with room past the last line for the fan in its corner.
    phoneSize(tester);
    final controller = TextEditingController(text: 'body');
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 330,
                height: 83,
                child: TagHighlightedTextField(
                  controller: controller,
                  focusNode: focus,
                  expands: true,
                  maxLines: null,
                  scrollPastEnd: 82,
                  keyboardType: TextInputType.multiline,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(EditableText));
    await tester.pump();

    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'bodyx',
        selection: TextSelection.collapsed(offset: 5),
      ),
    );
    await tester.pumpAndSettle();

    final editable = tester.state<EditableTextState>(find.byType(EditableText));
    final caret = editable.renderEditable.getLocalRectForCaret(
      const TextPosition(offset: 5),
    );
    expect(caret.center.dy, greaterThan(0), reason: 'scrolled out the top');
  });

  testWidgets('BUG-423: at font scale 2.0 a floated label sits on the border '
      'inside a notch as wide as it', (tester) async {
    phoneSize(tester);
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(361, 794),
            textScaler: TextScaler.linear(2),
          ),
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                height: 80,
                child: NotchedFieldBorder(
                  focusNode: focus,
                  label: 'Title',
                  hasContent: true,
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final field = tester.getRect(find.byType(NotchedFieldBorder));
    final label = tester.getRect(find.text('Title'));
    expect(label.center.dy, moreOrLessEquals(field.top, epsilon: 1.5));
  });
}
