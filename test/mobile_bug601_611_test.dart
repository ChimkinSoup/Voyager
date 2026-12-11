// Mobile fix pass BUG-601 to BUG-611 (OnePlus 12R audit M8): the Calendar page,
// its event panel and its import dialog on a phone.

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/constants/calendar_constants.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/utils/ids.dart';
import 'package:voyager/core/widgets/voyager_scroll_view.dart';
import 'package:voyager/core/widgets/date_selector_popover.dart';
import 'package:voyager/core/widgets/time_selector_popovers.dart';
import 'package:voyager/data/database/app_database.dart';
import 'package:voyager/data/repositories/drift_repositories.dart';
import 'package:voyager/domain/models/calendar_models.dart';
import 'package:voyager/domain/models/enums.dart';
import 'package:voyager/features/calendar/calendar_day_grid.dart';
import 'package:voyager/features/calendar/calendar_event_panel.dart';
import 'package:voyager/features/calendar/calendar_import_dialog.dart';
import 'package:voyager/features/calendar/calendar_overlap_engine.dart';
import 'package:voyager/features/calendar/calendar_page.dart';
import 'package:voyager/features/calendar/calendar_todo_markers.dart';
import 'package:voyager/features/hotkeys/quick_capture.dart';

import 'narrow_window_harness.dart';

/// The page area of the 361×794 dp phone, inside its status and nav bars.
const _phone = Size(361, 680);
const _smallPhone = Size(360, 530);
const _landscape = Size(700, 320);

final _today = DateUtils.dateOnly(DateTime.now());

CalendarEvent _event(String title, DateTime start, DateTime end) =>
    CalendarEvent(
      id: title,
      createdAt: utcNow(),
      updatedAt: utcNow(),
      calendarId: legacyCalendarId,
      title: title,
      start: start,
      end: end,
      isFullDay: false,
    );

Calendar _calendar(String id, String name) => Calendar(
  id: id,
  name: name,
  colorValue: 0xFF7C9EFF,
  createdAt: utcNow(),
  updatedAt: utcNow(),
);

/// Six events overlapping between 10:00 and 13:00 today.
List<CalendarEvent> _overlapping() => [
  for (var i = 1; i <= 6; i++)
    _event(
      'OV$i',
      _today.add(Duration(hours: 10, minutes: i * 10)),
      _today.add(const Duration(hours: 13)),
    ),
];

Future<(AppDatabase, ProviderContainer)> _pumpPage(
  WidgetTester tester, {
  Size size = _phone,
  double textScale = 1,
  List<CalendarEvent> events = const [],
}) async {
  await loadRealFonts(tester);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final (db, container) = await openHarnessContainer(
    seed: (db) async {
      final repo = DriftCalendarRepository(db);
      await repo.upsertCalendar(_calendar(legacyCalendarId, 'Calendar'));
      for (final event in events) {
        await repo.upsertEvent(event);
      }
    },
  );
  final settings = DriftSettingsRepository(db);
  await settings.saveSettings(
    (await settings.getSettings()).copyWith(
      devShowCalendarInstantViewSwitch: false,
    ),
  );
  container.invalidate(settingsProvider);
  await container.read(settingsProvider.future);
  await container.read(calendarsProvider.future);
  addTearDown(() async {
    container.dispose();
    await db.close();
  });
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: VoyagerTheme.forMode(AppThemeMode.dark),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: const Scaffold(body: CalendarPage()),
      ),
    ),
  );
  await settle(tester);
  return (db, container);
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 5));
}

/// The app takes the keyboard's height off its whole viewport.
void _raiseKeyboard(WidgetTester tester) {
  final size = tester.view.physicalSize;
  tester.view.physicalSize = Size(size.width, size.height - 330);
}

Future<void> _switchTo(WidgetTester tester, String view) async {
  await tester.tap(find.text(view));
  await settle(tester);
  await settle(tester);
}

void _expectTitleUnfocused(WidgetTester tester) {
  final fields = tester.widgetList<EditableText>(
    find.descendant(
      of: find.byType(CalendarEventPanel),
      matching: find.byType(EditableText),
    ),
  );
  expect(fields, isNotEmpty);
  expect(fields.any((field) => field.focusNode.hasFocus), isFalse);
}

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  final android = TargetPlatformVariant.only(TargetPlatform.android);

  // Add event on a phone, where it is its "+" icon alone.
  final addEvent = find.widgetWithIcon(
    OutlinedButton,
    PhosphorIconsRegular.plus,
  );

  testWidgets('BUG-601: the import dialog fits a phone with the keyboard up', (
    tester,
  ) async {
    await loadRealFonts(tester);
    tester.view.physicalSize = const Size(361, 794);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (db, container) = await openHarnessContainer();
    final overflows = await collectOverflows(() async {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: VoyagerTheme.forMode(AppThemeMode.dark),
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => showCalendarImportDialog(
                  context,
                  calendars: [_calendar(legacyCalendarId, 'Calendar')],
                  initialCalendarId: legacyCalendarId,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await settle(tester);
      _raiseKeyboard(tester);
      await settle(tester);
    });
    expect(overflows, isEmpty);
    // Cancel sits below the field, not over it.
    expect(
      tester.getTopLeft(find.text('Cancel')).dy,
      greaterThanOrEqualTo(
        tester.getBottomLeft(find.byType(VoyagerScrollView).first).dy,
      ),
    );
    await _unmount(tester);
    container.dispose();
    await db.close();
  }, variant: android);

  for (final (name, size, scale) in [
    ('361 dp', _phone, 1.0),
    ('360×640', _smallPhone, 1.0),
    ('landscape', _landscape, 1.0),
    ('text at 2.0', _phone, 2.0),
  ]) {
    testWidgets(
      'BUG-602/607/608/609: every view and switch lays out cleanly: $name',
      semanticsEnabled: false,
      (tester) async {
        final overflows = await collectOverflows(() async {
          await _pumpPage(
            tester,
            size: size,
            textScale: scale,
            events: _overlapping(),
          );
          for (final view in ['Week', 'Year', 'Month', 'Year', 'Week']) {
            await tester.tap(find.text(view));
            for (var i = 0; i < 60; i++) {
              await tester.pump(const Duration(milliseconds: 20));
            }
          }
          await _unmount(tester);
        });
        expect(overflows, isEmpty);
      },
      variant: android,
    );
  }

  testWidgets('BUG-602: Add event stays on the page in the week view', (
    tester,
  ) async {
    await _pumpPage(tester);
    await _switchTo(tester, 'Week');
    // On a phone Add event is its "+" alone, inside the 8 dp page margin.
    expect(tester.getRect(addEvent).right, lessThanOrEqualTo(361 - 8));
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-607: zooming out of December leaves all of it on screen', (
    tester,
  ) async {
    await _pumpPage(tester);
    for (var month = _today.month; month < 12; month++) {
      await tester.tap(find.byIcon(PhosphorIconsRegular.caretRight));
      await settle(tester);
    }
    await _switchTo(tester, 'Year');
    final december = find.ancestor(
      of: find.text('December'),
      matching: find.byType(Card),
    );
    expect(
      tester.getRect(december.first).bottom,
      closeTo(_phone.height - 8, 0.5),
    );
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-603: a "+N" badge is clear of its day number', (
    tester,
  ) async {
    final events = [
      for (var day = 10; day <= 28; day++)
        for (var i = 0; i < 6; i++)
          _event(
            'D$day-$i',
            DateTime(_today.year, _today.month, day, 9 + i),
            DateTime(_today.year, _today.month, day, 10 + i),
          ),
    ];
    await _pumpPage(tester, events: events);
    var checked = 0;
    for (final cell in find.byType(CalendarDayCell).evaluate()) {
      final inCell = find.descendant(
        of: find.byElementPredicate((e) => e == cell),
        matching: find.byType(Text),
      );
      final badge = inCell.evaluate().where(
        (e) => (e.widget as Text).data!.startsWith('+'),
      );
      if (badge.isEmpty) continue;
      final number = inCell.evaluate().firstWhere(
        (e) => int.tryParse((e.widget as Text).data!) != null,
      );
      Rect rectOf(Element e) {
        final box = e.renderObject! as RenderBox;
        return box.localToGlobal(Offset.zero) & box.size;
      }

      expect(rectOf(number).right, lessThanOrEqualTo(rectOf(badge.first).left));
      checked++;
    }
    expect(checked, greaterThan(10));
    await _unmount(tester);
  }, variant: android);

  test('BUG-604: a narrow column caps its overlaps behind a "+N"', () {
    List<CalendarOverlapSlot> layout(double width) => layoutDayColumn(
      day: _today,
      events: _overlapping(),
      todos: const [],
      pxPerHour: calendarWeekPxPerHour,
      taskBarHeight: calendarWeekTaskBarHeight,
      columnWidth: width,
    );
    for (final (width, shown) in [(42.0, 1), (80.0, 3), (165.0, 6)]) {
      final slots = layout(width);
      expect(slots, hasLength(shown));
      for (final slot in slots) {
        expect(
          slot.width * width,
          greaterThanOrEqualTo(calendarWeekMinOverlapWidth),
        );
      }
      expect([
        for (final slot in slots) ...slot.overflow,
      ], hasLength(6 - shown));
    }
  });

  test('a "+N" is on a shown block its hidden events overlap', () {
    DateTime at(int hour, [int minute = 0]) =>
        _today.add(Duration(hours: hour, minutes: minute));
    // A chain of overlaps, one column wide: B hides beside A, D beside C.
    final slots = layoutDayColumn(
      day: _today,
      events: [
        _event('A', at(9), at(11)),
        _event('B', at(10), at(12)),
        _event('C', at(11, 30), at(13, 30)),
        _event('D', at(12), at(14)),
      ],
      todos: const [],
      pxPerHour: calendarWeekPxPerHour,
      taskBarHeight: calendarWeekTaskBarHeight,
      columnWidth: 42,
    );
    final overflow = {
      for (final slot in slots)
        slot.entry.event!.title: [
          for (final entry in slot.overflow) entry.event!.title,
        ],
    };
    expect(overflow, {
      'A': ['B'],
      'C': ['D'],
    });
  });

  testWidgets('BUG-604: the week "+N" lists the hidden events', (tester) async {
    await _pumpPage(tester, events: _overlapping());
    await _switchTo(tester, 'Week');
    expect(find.text('OV1'), findsOneWidget);
    expect(find.text('OV2'), findsNothing);
    final more = find.text('+5');
    await tester.ensureVisible(more);
    await settle(tester);
    await tester.tap(more);
    await settle(tester);
    expect(find.text('OV6'), findsOneWidget);
    await tester.tap(find.text('OV6'));
    await settle(tester);
    expect(find.byType(CalendarEventPanel), findsOneWidget);
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-605: a new event panel scrolls to Save above the keyboard', (
    tester,
  ) async {
    final overflows = await collectOverflows(() async {
      await _pumpPage(tester);
      await tester.tap(addEvent);
      await settle(tester);
      _raiseKeyboard(tester);
      await settle(tester);
    });
    expect(overflows, isEmpty);
    final save = find.descendant(
      of: find.byType(CalendarEventPanel),
      matching: find.text('Save'),
    );
    await tester.ensureVisible(save.last);
    await settle(tester);
    expect(tester.getRect(save.last).bottom, lessThan(_phone.height - 330));
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-605: opening an existing event leaves the keyboard down', (
    tester,
  ) async {
    await _pumpPage(tester, events: _overlapping());
    await _switchTo(tester, 'Week');
    await tester.ensureVisible(find.text('OV1'));
    await settle(tester);
    await tester.tap(find.text('OV1'));
    await settle(tester);
    _expectTitleUnfocused(tester);
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-606: picking a date leaves the keyboard down', (
    tester,
  ) async {
    await _pumpPage(tester);
    await tester.tap(addEvent);
    await settle(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(CalendarEventPanel),
        matching: find.textContaining(RegExp(r'^\w{3}, \w{3} \d+$')),
      ),
    );
    await settle(tester);
    final tomorrow = _today.add(const Duration(days: 1));
    Navigator.of(
      tester.element(find.byType(DateSelectorPopover)),
    ).pop(DateTimeRange(start: tomorrow, end: tomorrow));
    await settle(tester);
    _expectTitleUnfocused(tester);
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-606: Done in the time popover leaves the keyboard down', (
    tester,
  ) async {
    await _pumpPage(tester);
    await tester.tap(addEvent);
    await settle(tester);
    await tester.tap(find.byTooltip('All day (on)'));
    await settle(tester);
    await tester.tap(
      find
          .descendant(
            of: find.byType(CalendarEventPanel),
            matching: find.textContaining(RegExp(r'\d [AP]M')),
          )
          .first,
    );
    await settle(tester);
    await tester.tap(find.text('Done'));
    await settle(tester);
    expect(find.byType(TimeRangePopover), findsNothing);
    _expectTitleUnfocused(tester);
    await _unmount(tester);
  }, variant: android);

  for (final background in [false, true]) {
    testWidgets(
      background
          ? 'BUG-610: a new event is written when the app is hidden, once'
          : 'BUG-610: cancelling after the app was hidden takes the event back',
      (tester) async {
        final (db, _) = await _pumpPage(tester);
        final repo = DriftCalendarRepository(db);
        await tester.tap(addEvent);
        await settle(tester);
        final title = find.descendant(
          of: find.byType(CalendarEventPanel),
          matching: find.byType(EditableText),
        );
        await tester.enterText(title.first, 'Draft');
        for (final state in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        expect((await repo.listEvents()).map((e) => e.title), ['Draft']);
        for (final state in [
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        await settle(tester);

        if (background) {
          await tester.enterText(title.first, 'Draft finished');
        }
        final button = find.text(background ? 'Save' : 'Cancel');
        await tester.ensureVisible(button);
        await settle(tester);
        await tester.tap(button);
        await settle(tester);
        await settle(tester);
        expect(
          (await repo.listEvents()).map((e) => e.title),
          background ? ['Draft finished'] : isEmpty,
        );
        await _unmount(tester);
      },
      variant: android,
    );
  }

  testWidgets('BUG-611: a default calendar that arrives late is opened', (
    tester,
  ) async {
    final (db, container) = await _pumpPage(tester);
    expect(container.read(calendarPageSelectionProvider), legacyCalendarId);

    // The pull of a cold sign-in: the setting first, then its calendar.
    final settings = DriftSettingsRepository(db);
    await settings.saveSettings(
      (await settings.getSettings()).copyWith(defaultCalendarId: 'work'),
    );
    container.invalidate(settingsProvider);
    await settle(tester);
    expect(container.read(calendarPageSelectionProvider), legacyCalendarId);
    await DriftCalendarRepository(db).upsertCalendar(_calendar('work', 'Work'));
    container.invalidate(calendarsProvider);
    await settle(tester);
    expect(container.read(calendarPageSelectionProvider), 'work');
    await _unmount(tester);
  }, variant: android);
}
