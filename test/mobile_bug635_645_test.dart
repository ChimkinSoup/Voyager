// Mobile fix pass BUG-635 to BUG-645 (OnePlus 12R audit M10 and M11):
// Analytics touch targets, midnight, large text and the keyboard, and the
// Finance ledger's touch routes.

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/utils/ids.dart';
import 'package:voyager/data/database/app_database.dart';
import 'package:voyager/data/remote/in_memory_sync.dart';
import 'package:voyager/data/repositories/drift_repositories.dart';
import 'package:voyager/domain/models/analytics_models.dart';
import 'package:voyager/domain/models/enums.dart';
import 'package:voyager/domain/models/finance_models.dart';
import 'package:voyager/domain/models/journal_models.dart';
import 'package:voyager/features/analytics/analytics_page.dart';
import 'package:voyager/features/finance/finance_budget_panel.dart';
import 'package:voyager/features/finance/finance_page.dart';
import 'package:voyager/features/finance/finance_ui_prefs.dart';

import 'fakes/fake_weather_api_client.dart';
import 'narrow_window_harness.dart';

const _phone = Size(361, 794);

final android = TargetPlatformVariant.only(TargetPlatform.android);

/// The day the page reckons as today, moved by the BUG-636 test.
final _fakeToday = StateProvider<DateTime>((ref) => DateTime(2026, 12, 4));

StatisticTracker _tracker(
  String id,
  String name,
  TrackerType type, {
  TrackerStyle? style,
}) {
  final now = DateTime.now().toUtc();
  return StatisticTracker(
    id: id,
    createdAt: now,
    updatedAt: now,
    name: name,
    type: type,
    cadence: TrackerCadence.daily,
    trackingStyle: style,
  );
}

Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await settle(tester);
}

Future<ProviderContainer> _container(
  WidgetTester tester, {
  Size size = _phone,
  bool fakeToday = false,
}) async {
  await loadRealFonts(tester);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final db = AppDatabase.inMemory();
  final container = ProviderContainer(
    overrides: [
      databaseProvider.overrideWithValue(db),
      syncRepositoryProvider.overrideWithValue(InMemorySyncRepository()),
      weatherApiClientProvider.overrideWithValue(FakeWeatherApiClient()),
      deviceIdProvider.overrideWith((ref) => 'device-a'),
      financeUiPrefsStoreProvider.overrideWithValue(
        MemoryFinanceUiPrefsStore(),
      ),
      if (fakeToday)
        todayProvider.overrideWith((ref, _) => ref.watch(_fakeToday)),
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

/// The heatmap squares on screen, top row first.
Finder get _squares =>
    find.byWidgetPredicate((w) => w.runtimeType.toString() == '_HeatmapSquare');

/// One transaction in [tags], dated [day].
Future<void> _addExpense(
  WidgetTester tester,
  ProviderContainer container,
  String note,
  DateTime day,
  List<String> tags,
) => tester.runAsync(() async {
  final now = utcNow();
  await DriftFinanceRepository(
    container.read(databaseProvider),
  ).upsertTransaction(
    FinancialTransaction(
      id: 'txn-$note',
      createdAt: now,
      updatedAt: now,
      type: TransactionType.expense,
      amountCents: 1200,
      occurredAt: day,
      note: note,
      tags: tags,
    ),
  );
});

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  testWidgets('BUG-635: counter buttons are 48 dp, and a tap beside or under '
      'a heatmap square edits it', (tester) async {
    final container = await _container(tester);
    await _addTracker(
      tester,
      container,
      _tracker('c', 'Pushups', TrackerType.counter),
      counterStart: 3,
    );
    await _addTracker(
      tester,
      container,
      _tracker('p', 'Pages', TrackerType.integer),
    );
    await _pump(tester, container, const AnalyticsPage());
    for (final tooltip in ['Decrease', 'Increase']) {
      final size = tester.getSize(find.byTooltip(tooltip));
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    }
    // Pages is the last heatmap row. The square widget spans its whole cell:
    // the square, the 4 dp gap to its right, and the date line under it.
    final cell = tester.getRect(_squares.last);
    for (final spot in [
      Offset(cell.right - 2, cell.top + 4),
      Offset(cell.center.dx - 2, cell.bottom - 3),
    ]) {
      await tester.tapAt(spot);
      await _settle(tester);
      expect(find.text('Value'), findsOneWidget, reason: 'tap at $spot');
      await tester.tap(find.text('Cancel'));
      await _settle(tester);
    }
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-636: a new day rebuilds the heatmap rows of a page left '
      'open', (tester) async {
    final container = await _container(tester, fakeToday: true);
    await _addTracker(
      tester,
      container,
      _tracker('p', 'Pages', TrackerType.integer),
    );
    await _pump(tester, container, const AnalyticsPage());
    Widget pagesRow() => tester.widget(
      find
          .ancestor(
            of: find.text('Pages'),
            matching: find.byWidgetPredicate(
              (w) => w.runtimeType.toString() == '_HeatmapRow',
            ),
          )
          .first,
    );
    final before = pagesRow();
    container.read(_fakeToday.notifier).state = DateTime(2026, 12, 5);
    await _settle(tester);
    expect(identical(pagesRow(), before), isFalse);
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-638: landscape with the keyboard up, the New tracker '
      'dialog shows its Name field', (tester) async {
    final container = await _container(tester, size: const Size(794, 361));
    final overflows = await collectOverflows(() async {
      await _pump(tester, container, const AnalyticsPage());
      await tester.tap(find.byTooltip('New tracker'));
      await _settle(tester);
      final field = tester.state<EditableTextState>(
        find.byType(EditableText).first,
      );
      tester.view.viewInsets = const FakeViewPadding(bottom: 250);
      await _settle(tester);
      // The same field, still focused: rebuilding it as the keyboard rose
      // closed the keyboard again on the phone.
      expect(
        tester.state<EditableTextState>(find.byType(EditableText).first),
        same(field),
      );
      expect(field.widget.focusNode.hasFocus, isTrue);
      // The autofocused Name field, the first in the dialog.
      final name = tester.getRect(find.byType(EditableText).first);
      expect(name.height, greaterThan(14));
      expect(name.bottom, lessThanOrEqualTo(361 - 250));
      // Create is still reached, at the end of the scroll.
      expect(find.text('Create'), findsOneWidget);
      await _unmount(tester);
    });
    expect(overflows, isEmpty);
  }, variant: android);

  for (final scale in [1.3, 2.0]) {
    testWidgets('BUG-639: at font scale $scale the stat chips keep whole '
        'words and nothing overflows', (tester) async {
      final container = await _container(tester);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final now = DateTime.now().toUtc();
      await tester.runAsync(() async {
        final journals = DriftJournalRepository(
          container.read(databaseProvider),
        );
        await journals.upsertJournal(
          Journal(id: 'j', name: 'J', createdAt: now, updatedAt: now),
        );
        for (var i = 0; i < 10; i++) {
          final day = now.subtract(Duration(days: i));
          await journals.upsertEntry(
            JournalEntry(
              id: 'e$i',
              journalId: 'j',
              title: 'Day $i',
              body: 'words',
              mood: 3 + i % 7,
              entryDate: day,
              timestamp: day,
              createdAt: day,
              updatedAt: day,
            ),
          );
        }
      });
      await _addTracker(
        tester,
        container,
        _tracker('g', 'Minutes of guitar practice', TrackerType.integer),
      );
      await _addTracker(
        tester,
        container,
        _tracker('f', 'Feeling ok?', TrackerType.enumType),
      );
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
        counterStart: 12,
      );
      final overflows = await collectOverflows(() async {
        await _pump(tester, container, const AnalyticsPage());
        expect(find.textContaining('Mood'), findsWidgets);
        final line = 12 * scale * 1.6;
        for (final label in ['Entries', 'Words', 'Tasks']) {
          expect(
            tester.getSize(find.text(label)).height,
            lessThan(line),
            reason: '$label is on one line',
          );
        }
        await _unmount(tester);
      });
      expect(overflows, isEmpty);
    }, variant: android);
  }

  testWidgets('BUG-640: with the keyboard up the value editor sits above it', (
    tester,
  ) async {
    final container = await _container(tester);
    await _addTracker(
      tester,
      container,
      _tracker('p', 'Pages', TrackerType.integer),
    );
    await _pump(tester, container, const AnalyticsPage());
    await tester.tap(_squares.last);
    await _settle(tester);
    expect(find.text('Value'), findsOneWidget);
    const keyboard = 600.0;
    tester.view.viewInsets = const FakeViewPadding(bottom: keyboard);
    await _settle(tester);
    for (final button in ['Save', 'Cancel']) {
      expect(
        tester.getRect(find.text(button)).bottom,
        lessThanOrEqualTo(_phone.height - keyboard),
        reason: button,
      );
    }
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-642: the tracker dialog has no Show on calendar switch', (
    tester,
  ) async {
    final container = await _container(tester);
    await _pump(tester, container, const AnalyticsPage());
    await tester.tap(find.byTooltip('New tracker'));
    await _settle(tester);
    expect(find.text('New statistic tracker'), findsOneWidget);
    expect(find.text('Show on calendar'), findsNothing);
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-643: long-press on a ledger row opens its menu and '
      'deletes nothing', (tester) async {
    final container = await _container(tester);
    final today = DateTime.now();
    await _addExpense(tester, container, 'Lunch', today, const ['food']);
    await _pump(tester, container, const FinancePage());
    await tester.longPress(find.text('Lunch'));
    await _settle(tester);
    expect(find.text('Duplicate'), findsOneWidget);
    expect(find.text('Convert to deposit'), findsOneWidget);
    final live = await tester.runAsync(
      () => container.read(financeRepositoryProvider).listTransactions(),
    );
    expect(live!.map((t) => t.note), contains('Lunch'));
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-644: at phone width a breakdown filter shows, and clears '
      'on a tap', (tester) async {
    final container = await _container(tester);
    final today = DateTime.now();
    await _addExpense(tester, container, 'Rent', today, const ['home']);
    await _addExpense(tester, container, 'Pizza', today, const ['food']);
    await _pump(tester, container, const FinancePage());
    await tester.tap(find.text('Analytics'));
    await _settle(tester);
    await tester.tap(find.text('Tag'));
    await _settle(tester);
    await tester.ensureVisible(find.text('home').first);
    await _settle(tester);
    await tester.tap(find.text('home').first);
    await _settle(tester);
    final filter = find.text('Filtering: home');
    expect(filter, findsOneWidget);
    expect(tester.getSize(filter).width, greaterThan(60));
    await tester.ensureVisible(filter);
    await _settle(tester);
    await tester.tap(filter);
    await _settle(tester);
    expect(filter, findsNothing);
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-645: View expenses scrolls the phone ledger to the '
      'filtered rows', (tester) async {
    final container = await _container(tester);
    final today = DateTime.now();
    for (var i = 0; i < 6; i++) {
      await _addExpense(
        tester,
        container,
        'Other $i',
        DateTime(today.year, today.month, today.day),
        const ['misc'],
      );
    }
    for (var i = 1; i <= 5; i++) {
      await _addExpense(
        tester,
        container,
        i == 1 ? 'Pad see ew' : 'Curry $i',
        DateTime(today.year, today.month, today.day - i),
        const ['thai'],
      );
    }
    await tester.runAsync(() async {
      final now = utcNow();
      final repo = container.read(financeRepositoryProvider);
      // Enough budgets that the panels fill the screen, as on a phone.
      for (final tag in ['thai', 'misc', 'rent', 'gym']) {
        await repo.upsertBudget(
          Budget(
            id: 'b-$tag',
            createdAt: now,
            updatedAt: now,
            tag: tag,
            limitCents: 20000,
          ),
        );
      }
    });
    await _pump(tester, container, const FinancePage());
    final budget = find.descendant(
      of: find.byType(BudgetPanel),
      matching: find.text('#thai'),
    );
    await tester.ensureVisible(budget);
    await _settle(tester);
    await tester.longPress(budget);
    await _settle(tester);
    await tester.tap(find.text('View expenses'));
    await _settle(tester);
    // The panels are scrolled out of the ledger's view, so the matching rows
    // start at its top (a day header, then the first row).
    final viewport = tester.getRect(
      find
          .ancestor(
            of: find.text('Pad see ew'),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    final row = tester.getRect(find.text('Pad see ew'));
    expect(row.bottom, lessThanOrEqualTo(viewport.top + 120));
    await _unmount(tester);
  }, variant: android);
}
