// Mobile fix pass BUG-624 to BUG-634 (OnePlus 12R audit M10 and the BUG-612
// fix pass): Analytics at phone width, the inbox's Log stats, the
// keyboard over popovers, and Search in landscape.

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/widgets/contextual_popover.dart';
import 'package:voyager/data/database/app_database.dart';
import 'package:voyager/data/remote/in_memory_sync.dart';
import 'package:voyager/domain/models/analytics_models.dart';
import 'package:voyager/domain/models/enums.dart';
import 'package:voyager/domain/models/journal_models.dart';
import 'package:voyager/data/repositories/drift_repositories.dart';
import 'package:voyager/features/analytics/analytics_page.dart';
import 'package:voyager/features/analytics/tracker_entry_row.dart';
import 'package:voyager/features/search/search_page.dart';

import 'fakes/fake_weather_api_client.dart';
import 'narrow_window_harness.dart';

const _phone = Size(361, 794);

final android = TargetPlatformVariant.only(TargetPlatform.android);

StatisticTracker _tracker(
  String id,
  String name,
  TrackerType type, {
  TrackerStyle? style,
  TrackerCadence cadence = TrackerCadence.daily,
  List<String> options = const [],
}) {
  final now = DateTime.now().toUtc();
  return StatisticTracker(
    id: id,
    createdAt: now,
    updatedAt: now,
    name: name,
    type: type,
    cadence: cadence,
    trackingStyle: style,
    enumOptions: options,
  );
}

/// Lets drift writes and reads finish, then rebuilds.
Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await settle(tester);
}

Future<ProviderContainer> _container(WidgetTester tester) async {
  await loadRealFonts(tester);
  tester.view.physicalSize = _phone;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final db = AppDatabase.inMemory();
  final container = ProviderContainer(
    overrides: [
      databaseProvider.overrideWithValue(db),
      syncRepositoryProvider.overrideWithValue(InMemorySyncRepository()),
      weatherApiClientProvider.overrideWithValue(FakeWeatherApiClient()),
      deviceIdProvider.overrideWith((ref) => 'device-a'),
    ],
  );
  addTearDown(() async {
    container.dispose();
    await db.close();
  });
  await tester.runAsync(() => container.read(settingsProvider.future));
  return container;
}

Future<void> _pump(
  WidgetTester tester,
  ProviderContainer container,
  Widget home,
) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: VoyagerTheme.forMode(AppThemeMode.dark),
        home: Scaffold(body: home),
      ),
    ),
  );
  await _settle(tester);
  await _settle(tester);
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 10));
}

Future<void> _addTracker(
  WidgetTester tester,
  ProviderContainer container,
  StatisticTracker tracker, {
  int counterStart = 0,
}) async {
  await tester.runAsync(() async {
    final repo = container.read(trackerRepositoryProvider);
    if (tracker.type == TrackerType.counter) {
      await repo.createCounter(
        tracker,
        startingValue: counterStart,
        deviceId: 'device-a',
      );
    } else {
      await repo.upsertTracker(tracker);
    }
  });
  container.invalidate(trackersProvider);
}

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  testWidgets('BUG-624: Search in landscape with the keyboard up has no '
      'overflow', (tester) async {
    await loadRealFonts(tester);
    tester.view.physicalSize = const Size(794, 361);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDatabase.inMemory();
    final now = DateTime.now().toUtc();
    final journals = DriftJournalRepository(db);
    await tester.runAsync(() async {
      await journals.upsertJournal(
        Journal(id: 'j', name: 'J', createdAt: now, updatedAt: now),
      );
      await journals.upsertEntry(
        JournalEntry(
          id: 'e',
          journalId: 'j',
          title: 'Bulk 299',
          body: 'common word',
          entryDate: now,
          timestamp: now,
          createdAt: now,
          updatedAt: now,
        ),
      );
    });
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        syncRepositoryProvider.overrideWithValue(InMemorySyncRepository()),
        weatherApiClientProvider.overrideWithValue(FakeWeatherApiClient()),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    final overflows = await collectOverflows(() async {
      await _pump(tester, container, const SearchPage());
      await tester.enterText(find.byType(EditableText).first, 'common');
      await _settle(tester);
      expect(find.text('1 match'), findsOneWidget);
      // The phone's keyboard in landscape leaves the results ~15 dp.
      tester.view.viewInsets = const FakeViewPadding(bottom: 250);
      await _settle(tester);
      await _unmount(tester);
    });
    expect(overflows, isEmpty);
  }, variant: android);

  testWidgets('BUG-625: the edit dialog deletes the tracker, with undo', (
    tester,
  ) async {
    final container = await _container(tester);
    await _addTracker(
      tester,
      container,
      _tracker('t1', 'Pages', TrackerType.integer),
    );
    await _pump(tester, container, const AnalyticsPage());
    await tester.tap(find.byIcon(PhosphorIconsRegular.pencilSimple).first);
    await _settle(tester);
    expect(find.text('Edit statistic tracker'), findsOneWidget);
    await tester.tap(find.text('Delete'));
    await _settle(tester);
    expect(find.text('Delete statistic?'), findsOneWidget);
    await tester.tap(find.text('Delete').last);
    await _settle(tester);
    await _settle(tester);
    expect(find.text('Edit statistic tracker'), findsNothing);
    final left = await tester.runAsync(
      () => container.read(trackerRepositoryProvider).listTrackers(),
    );
    expect(left!.where((t) => t.id == 't1'), isEmpty);
    expect(find.text('Undo'), findsOneWidget);
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-626/627: sparkline and counter cards fit a phone, with a '
      'wide chart', (tester) async {
    final container = await _container(tester);
    await _addTracker(
      tester,
      container,
      _tracker(
        'w',
        'Weight',
        TrackerType.integer,
        style: TrackerStyle.consecutive,
      ),
    );
    await _addTracker(
      tester,
      container,
      _tracker('c', 'Pushups', TrackerType.counter),
      counterStart: 1234,
    );
    final overflows = await collectOverflows(() async {
      await _pump(tester, container, const AnalyticsPage());
      expect(find.text('1234'), findsOneWidget);
      final charts = find.byType(LineChart);
      expect(charts, findsNWidgets(2));
      for (final chart in charts.evaluate()) {
        expect(
          tester.getSize(find.byWidget(chart.widget)).width,
          greaterThan(250),
        );
      }
      // The counter's pencil is inside the screen.
      for (final pencil
          in find.byIcon(PhosphorIconsRegular.pencilSimple).evaluate()) {
        expect(
          tester.getRect(find.byWidget(pencil.widget)).right,
          lessThanOrEqualTo(_phone.width),
        );
      }
      await _unmount(tester);
    });
    expect(overflows, isEmpty);
  }, variant: android);

  testWidgets('BUG-628: the year calendar shows two months a row on a phone', (
    tester,
  ) async {
    final container = await _container(tester);
    await _addTracker(
      tester,
      container,
      _tracker('p', 'Pages', TrackerType.integer),
    );
    final overflows = await collectOverflows(() async {
      await _pump(tester, container, const AnalyticsPage());
      await tester.tap(find.text('Pages'));
      await _settle(tester);
      final jan = tester.getRect(find.text('January'));
      final feb = tester.getRect(find.text('February'));
      final mar = tester.getRect(find.text('March'));
      expect(feb.top, jan.top);
      expect(mar.top, greaterThan(jan.bottom));
      expect(find.text('September'), findsOneWidget);
      await _unmount(tester);
    });
    expect(overflows, isEmpty);
  }, variant: android);

  testWidgets('BUG-629: a popover with the keyboard up ends above it', (
    tester,
  ) async {
    tester.view.physicalSize = _phone;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showContextualPopoverAt<void>(
                context: context,
                targetRect: const Rect.fromLTWH(10, 10, 40, 40),
                width: 300,
                builder: (_) => SingleChildScrollView(
                  child: Column(
                    children: [
                      for (var i = 0; i < 30; i++)
                        SizedBox(height: 40, child: Text('row $i')),
                      const TextField(key: ValueKey('last')),
                    ],
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.showKeyboard(find.byKey(const ValueKey('last')));
    const keyboard = 300.0;
    tester.view.viewInsets = const FakeViewPadding(bottom: keyboard);
    await tester.pumpAndSettle();
    final list = tester.getRect(find.byType(SingleChildScrollView));
    expect(list.bottom, lessThanOrEqualTo(_phone.height - keyboard));
    // The focused field was scrolled into the room left.
    final field = tester.getRect(find.byKey(const ValueKey('last')));
    expect(field.bottom, lessThanOrEqualTo(_phone.height - keyboard));
  }, variant: android);

  testWidgets('BUG-630: a Dropdown row shows the chosen date\'s value', (
    tester,
  ) async {
    final container = await _container(tester);
    final tracker = _tracker(
      'd',
      'Mood',
      TrackerType.enumType,
      options: const ['Okay', 'Good', 'Bad'],
    );
    await _addTracker(tester, container, tracker);
    final today = DateTime.now();
    final day = DateTime(today.year, today.month, today.day);
    await tester.runAsync(
      () => container
          .read(trackerRepositoryProvider)
          .upsertValue(
            TrackerValue(
              id: 'v',
              trackerId: 'd',
              periodStart: day,
              enumValue: 'Good',
              createdAt: today.toUtc(),
              updatedAt: today.toUtc(),
            ),
          ),
    );
    final date = ValueNotifier(day);
    await _pump(
      tester,
      container,
      ValueListenableBuilder(
        valueListenable: date,
        builder: (_, d, _) => TrackerEntryRow(tracker: tracker, date: d),
      ),
    );
    expect(find.text('Good'), findsOneWidget);
    date.value = day.subtract(const Duration(days: 1));
    await _settle(tester);
    expect(find.text('Good'), findsNothing);
    date.value = day;
    await _settle(tester);
    expect(find.text('Good'), findsOneWidget);
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-631: a counter row fits a four-digit total', (tester) async {
    final container = await _container(tester);
    final tracker = _tracker('c', 'Pushups', TrackerType.counter);
    await _addTracker(tester, container, tracker, counterStart: 1234);
    final overflows = await collectOverflows(() async {
      await _pump(
        tester,
        container,
        Center(
          child: SizedBox(
            width: 300,
            child: TrackerEntryRow(tracker: tracker, date: DateTime.now()),
          ),
        ),
      );
      expect(find.text('1234'), findsOneWidget);
      await _unmount(tester);
    });
    expect(overflows, isEmpty);
  }, variant: android);

  testWidgets('BUG-632: on a phone the counter history is part of the popup\'s '
      'scroll, with no gap', (tester) async {
    final container = await _container(tester);
    await _addTracker(
      tester,
      container,
      _tracker('c', 'Pushups', TrackerType.counter),
      counterStart: 3,
    );
    await _pump(tester, container, const AnalyticsPage());
    // The status bar's inset, which the list used to pad itself with.
    tester.view.padding = const FakeViewPadding(top: 120);
    await tester.tap(find.text('Pushups'));
    await _settle(tester);
    final history = tester.getRect(find.text('HISTORY'));
    final row = tester.getRect(find.byTooltip('Erase this day'));
    expect(row.top - history.bottom, lessThan(24));
    final list = tester.widget<ListView>(
      find.ancestor(
        of: find.byTooltip('Erase this day'),
        matching: find.byType(ListView),
      ),
    );
    expect(list.physics, isA<NeverScrollableScrollPhysics>());
    await _unmount(tester);
  }, variant: android);

  testWidgets('on a phone a long counter history shows 60 rows, then more', (
    tester,
  ) async {
    final container = await _container(tester);
    await _addTracker(
      tester,
      container,
      _tracker('c', 'Pushups', TrackerType.counter),
    );
    final today = DateTime.now();
    await tester.runAsync(() async {
      final repo = container.read(trackerRepositoryProvider);
      for (var i = 0; i < 70; i++) {
        await repo.adjustCounter(
          trackerId: 'c',
          day: DateTime(today.year, today.month, today.day - i),
          deviceId: 'device-a',
          delta: 1,
        );
      }
    });
    await _pump(tester, container, const AnalyticsPage());
    await tester.tap(find.text('Pushups'));
    await _settle(tester);
    expect(find.byTooltip('Erase this day'), findsNWidgets(60));
    await tester.ensureVisible(find.text('Show more'));
    await tester.tap(find.text('Show more'));
    await _settle(tester);
    expect(find.byTooltip('Erase this day'), findsNWidgets(70));
    expect(find.text('Show more'), findsNothing);
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-633: the display style labels fit on one line', (
    tester,
  ) async {
    final container = await _container(tester);
    await _pump(tester, container, const AnalyticsPage());
    await tester.tap(find.byTooltip('New tracker'));
    await _settle(tester);
    for (final label in ['Heatmap', 'Sparkline']) {
      expect(tester.getSize(find.text(label)).height, lessThan(24));
    }
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-634: detail chart dates never overlap', (tester) async {
    final container = await _container(tester);
    await _addTracker(
      tester,
      container,
      _tracker(
        'w',
        'Weight',
        TrackerType.integer,
        style: TrackerStyle.consecutive,
      ),
    );
    await _pump(tester, container, const AnalyticsPage());
    await tester.tap(find.text('Weight'));
    await _settle(tester);
    final date = RegExp(r'^[A-Z][a-z]{2} \d{1,2}$');
    final rects = [
      for (final e
          in find
              .byWidgetPredicate(
                (w) => w is Text && date.hasMatch(w.data ?? ''),
              )
              .evaluate())
        tester.getRect(find.byWidget(e.widget)),
    ]..sort((a, b) => a.left.compareTo(b.left));
    expect(rects.length, greaterThan(3));
    // Each chart's labels share a row; none runs into the next.
    for (var i = 1; i < rects.length; i++) {
      if (rects[i].top != rects[i - 1].top) continue;
      expect(rects[i].left, greaterThanOrEqualTo(rects[i - 1].right));
    }
    await _unmount(tester);
  }, variant: android);
}
