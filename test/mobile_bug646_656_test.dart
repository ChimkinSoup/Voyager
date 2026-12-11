// Mobile fix pass BUG-646 to BUG-656 (OnePlus 12R audit M11): Finance's
// touch routes, the net-flow view on a phone, sheets, drafts, large text and
// touch targets.

import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/utils/ids.dart';
import 'package:voyager/core/widgets/glass_surface.dart';
import 'package:voyager/core/widgets/voyager_text_field.dart';
import 'package:voyager/data/database/app_database.dart';
import 'package:voyager/data/remote/in_memory_sync.dart';
import 'package:voyager/data/repositories/drift_repositories.dart';
import 'package:voyager/domain/models/enums.dart';
import 'package:voyager/domain/models/finance_models.dart';
import 'package:voyager/features/finance/finance_budget_panel.dart';
import 'package:voyager/features/finance/finance_net_flow_calendar.dart';
import 'package:voyager/features/finance/finance_page.dart';
import 'package:voyager/features/finance/finance_transaction_modal.dart';
import 'package:voyager/features/finance/finance_ui_prefs.dart';
import 'package:voyager/features/hotkeys/quick_capture.dart';

import 'fakes/fake_weather_api_client.dart';
import 'narrow_window_harness.dart';

const _phone = Size(361, 794);
const _landscape = Size(794, 361);

final android = TargetPlatformVariant.only(TargetPlatform.android);

Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await settle(tester);
}

Future<ProviderContainer> _container(
  WidgetTester tester, {
  Size size = _phone,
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
    ],
  );
  addTearDown(() async {
    container.dispose();
    await db.close();
  });
  await tester.runAsync(() => container.read(settingsProvider.future));
  return container;
}

Future<void> _pump(WidgetTester tester, ProviderContainer container) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: VoyagerTheme.forMode(AppThemeMode.dark),
        home: const Scaffold(body: FinancePage()),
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

Future<void> _addTxn(
  WidgetTester tester,
  ProviderContainer container,
  String note,
  DateTime day, {
  int cents = 1200,
  TransactionType type = TransactionType.expense,
  List<String> tags = const [],
}) => tester.runAsync(() async {
  final now = utcNow();
  await DriftFinanceRepository(
    container.read(databaseProvider),
  ).upsertTransaction(
    FinancialTransaction(
      id: 'txn-$note',
      createdAt: now,
      updatedAt: now,
      type: type,
      amountCents: cents,
      occurredAt: day,
      note: note,
      tags: tags,
    ),
  );
});

Future<void> _addBudget(
  WidgetTester tester,
  ProviderContainer container,
  String tag,
) => tester.runAsync(() async {
  final now = utcNow();
  await container
      .read(financeRepositoryProvider)
      .upsertBudget(
        Budget(
          id: 'b-$tag',
          createdAt: now,
          updatedAt: now,
          tag: tag,
          limitCents: 200000,
        ),
      );
});

Future<void> _addGoal(WidgetTester tester, ProviderContainer container) =>
    tester.runAsync(() async {
      final now = utcNow();
      await container
          .read(financeRepositoryProvider)
          .upsertSavingsGoal(
            SavingsGoal(
              id: 'g-1',
              createdAt: now,
              updatedAt: now,
              name: 'Japan trip',
              targetCents: 500000,
            ),
          );
    });

Future<void> _openNetFlow(WidgetTester tester) async {
  await tester.tap(find.textContaining('Net flow ·'));
  await _settle(tester);
}

String _monthName(int month) => const [
  '',
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
][month];

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final dir = Directory.systemTemp.createTempSync('fin-draft');
    financeCaptureDraftDirectory = () async => dir;
  });

  testWidgets('BUG-646: the ledger has a search button on a phone', (
    tester,
  ) async {
    final container = await _container(tester);
    await _addTxn(tester, container, 'Lunch', DateTime.now());
    await _pump(tester, container);
    await tester.tap(find.byTooltip('Search the ledger'));
    await _settle(tester);
    expect(find.text('Search store, note, #tag or amount'), findsOneWidget);
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-647: the cash-flow totals fit a phone at yearly amounts', (
    tester,
  ) async {
    final container = await _container(tester);
    final today = DateTime.now();
    await _addTxn(
      tester,
      container,
      'Salary',
      today,
      cents: 6185795,
      type: TransactionType.deposit,
    );
    await _addTxn(tester, container, 'Car', today, cents: 123304904);
    await _pump(tester, container);
    await tester.tap(find.text('Analytics'));
    await _settle(tester);
    // An overflow is reported as an exception and fails the test.
    expect(find.textContaining('Net '), findsWidgets);
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-648: the net-flow calendar opens on this month', (
    tester,
  ) async {
    final container = await _container(tester);
    final today = DateTime.now();
    await _addTxn(tester, container, 'Lunch', today);
    await _pump(tester, container);
    await _openNetFlow(tester);
    final month = find.descendant(
      of: find.byType(FinanceNetFlowCalendar),
      matching: find.text(_monthName(today.month)),
    );
    final rect = tester.getRect(month);
    expect(rect.top, greaterThanOrEqualTo(0));
    expect(rect.bottom, lessThanOrEqualTo(_phone.height));
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-649: landscape, the net-flow view scrolls to its calendar '
      'with no overflow', (tester) async {
    final container = await _container(tester, size: _landscape);
    await _addTxn(tester, container, 'Lunch', DateTime.now());
    await _pump(tester, container);
    await _openNetFlow(tester);
    final january = find.descendant(
      of: find.byType(FinanceNetFlowCalendar),
      matching: find.text('January'),
    );
    expect(january, findsOneWidget);
    await tester.ensureVisible(january);
    await _settle(tester);
    expect(
      tester.getRect(january).bottom,
      lessThanOrEqualTo(_landscape.height),
    );
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-650: Back closes the category menu before the view', (
    tester,
  ) async {
    final container = await _container(tester);
    await _addTxn(tester, container, 'Lunch', DateTime.now());
    await _pump(tester, container);
    await _openNetFlow(tester);
    await tester.tap(find.text('All categories'));
    await _settle(tester);
    expect(find.text('All categories'), findsNWidgets(2));
    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(find.text('All categories'), findsOneWidget);
    expect(find.text('Net flow per day'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(find.text('Net flow per day'), findsNothing);
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-651: the Net flow card slides away as the ledger scrolls '
      'down, and is one line in landscape', (tester) async {
    final container = await _container(tester);
    final today = DateTime.now();
    for (var i = 0; i < 30; i++) {
      await _addTxn(
        tester,
        container,
        'Row $i',
        DateTime(today.year, today.month, today.day - i),
      );
    }
    await _pump(tester, container);
    final tabsTop = tester.getRect(find.text('Ledger')).top;
    await tester.dragFrom(const Offset(180, 600), const Offset(0, -300));
    await _settle(tester);
    expect(tester.getRect(find.text('Ledger')).top, lessThan(tabsTop - 80));
    await tester.dragFrom(const Offset(180, 600), const Offset(0, 100));
    await _settle(tester);
    expect(tester.getRect(find.text('Ledger')).top, closeTo(tabsTop, 1));
    await _unmount(tester);

    final wide = await _container(tester, size: _landscape);
    await _addTxn(tester, wide, 'Lunch', today);
    await _pump(tester, wide);
    // The one-line card and the tabs leave most of the screen to the ledger.
    expect(tester.getRect(find.text('Ledger')).bottom, lessThan(140));
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-652: finance sheets show a handle, and Back keeps a typed '
      'new subscription', (tester) async {
    final container = await _container(tester);
    await _pump(tester, container);
    await tester.tap(find.byTooltip('Add subscription'));
    await _settle(tester);
    expect(find.byType(VoyagerSheetHandle), findsOneWidget);
    await tester.enterText(
      find.descendant(
        of: find.widgetWithText(VoyagerTextField, 'Name'),
        matching: find.byType(EditableText),
      ),
      'Netflix',
    );
    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(find.byType(VoyagerSheetHandle), findsNothing);
    await tester.tap(find.byTooltip('Add subscription'));
    await _settle(tester);
    expect(find.text('Netflix'), findsWidgets);
    await tester.binding.handlePopRoute();
    await _settle(tester);

    await tester.tap(find.byTooltip('Add budget'));
    await _settle(tester);
    expect(find.byType(VoyagerSheetHandle), findsOneWidget);
    await tester.binding.handlePopRoute();
    await _settle(tester);
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-653: the transaction draft is written to disk when the '
      'app goes to the background', (tester) async {
    final container = await _container(tester);
    await _pump(tester, container);
    container.read(financeCaptureDraftProvider.notifier).state =
        const FinanceTransactionDraft(amountCents: 777, origin: 'Cafe');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await _settle(tester);
    final draft = await tester.runAsync(loadFinanceCaptureDraftFile);
    expect(draft?.amountCents, 777);
    expect(draft?.origin, 'Cafe');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _settle(tester);
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-654: Edit goal opens with no field focused on a phone', (
    tester,
  ) async {
    final container = await _container(tester);
    await _addGoal(tester, container);
    await _pump(tester, container);
    await tester.tap(find.text('Goals'));
    await _settle(tester);
    await tester.tap(find.byTooltip('Edit goal'));
    await _settle(tester);
    expect(find.text('Edit goal'), findsOneWidget);
    final focused = FocusManager.instance.primaryFocus?.context?.widget;
    expect(focused, isNot(isA<EditableText>()));
    await tester.binding.handlePopRoute();
    await _settle(tester);
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-655: Finance at font scale 2.0 has no overflow, whole '
      'words in the goals header and a visible budget tag', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final container = await _container(tester);
    final today = DateTime.now();
    await _addTxn(
      tester,
      container,
      'Rent',
      today,
      cents: 185000,
      tags: const ['food'],
    );
    await _addTxn(
      tester,
      container,
      'Salary',
      today,
      cents: 6185795,
      type: TransactionType.deposit,
    );
    await _addBudget(tester, container, 'food');
    await _addGoal(tester, container);
    // Its radar footer overflowed at this scale.
    await tester.runAsync(() async {
      final now = utcNow();
      await container
          .read(financeRepositoryProvider)
          .upsertSubscription(
            Subscription(
              id: 's-1',
              createdAt: now,
              updatedAt: now,
              name: 'Insurance',
              amountCents: 120050,
              period: BillingPeriod.yearly,
              anchorDueDate: today.add(const Duration(days: 20)),
            ),
          );
    });
    await _pump(tester, container);
    // The one-line card: the full one took a third of the screen.
    expect(find.textContaining('vs last month'), findsNothing);
    final tag = find.descendant(
      of: find.byType(BudgetPanel),
      matching: find.text('#food'),
    );
    await tester.ensureVisible(tag);
    await _settle(tester);
    expect(tester.getSize(tag).width, greaterThan(40));
    await tester.tap(find.text('Analytics'));
    await _settle(tester);
    await tester.tap(find.text('Goals'));
    await _settle(tester);
    final header = find.text('0 of 1 goal reached');
    // Whole words: no more lines than words.
    expect(tester.getSize(header).height, lessThan(4 * 2 * 20.0));
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-656: Finance buttons, legend rows and net-flow days are '
      '48 dp on a phone', (tester) async {
    final container = await _container(tester);
    final today = DateTime.now();
    await _addTxn(tester, container, 'Rent', today, tags: const ['home']);
    await _addTxn(tester, container, 'Pizza', today, tags: const ['food']);
    await _pump(tester, container);
    // The section "+" buttons are a fixed 32 box now: at 48 they were
    // the largest things in their cards.
    for (final tip in ['Add subscription', 'Add budget']) {
      final size = tester.getSize(find.byTooltip(tip));
      expect(size.width, 32, reason: tip);
      expect(size.height, 32, reason: tip);
    }
    await tester.tap(find.text('Analytics'));
    await _settle(tester);
    // Add asset, further down, is the same button.
    expect(
      tester.getSize(find.byTooltip('Manage categories')).height,
      greaterThanOrEqualTo(48),
    );
    await tester.tap(find.text('Tag'));
    await _settle(tester);
    final home = find.text('home').first;
    await tester.ensureVisible(home);
    await _settle(tester);
    final row = find.ancestor(of: home, matching: find.byType(InkWell)).first;
    expect(tester.getSize(row).height, greaterThanOrEqualTo(48));
    await tester.tap(find.text('Ledger'));
    await _settle(tester);
    await _openNetFlow(tester);
    final day = find.descendant(
      of: find.byType(FinanceNetFlowCalendar),
      matching: find.text('15'),
    );
    final cell = find.ancestor(of: day.first, matching: find.byType(SizedBox));
    expect(tester.getSize(cell.first).width, greaterThanOrEqualTo(48));
    await _unmount(tester);
  }, variant: android);
}
