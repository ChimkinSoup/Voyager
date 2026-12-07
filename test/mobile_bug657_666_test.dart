// Mobile fix pass BUG-657 to BUG-666 (OnePlus 12R audit M11, M12): Finance
// labels and cards at phone width, the asset sheet's selection handles, and
// the Life page's labels and bucket list on a phone.

import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/utils/ids.dart';
import 'package:voyager/data/database/app_database.dart';
import 'package:voyager/data/remote/in_memory_sync.dart';
import 'package:voyager/data/repositories/drift_repositories.dart';
import 'package:voyager/domain/models/enums.dart';
import 'package:voyager/domain/models/finance_models.dart';
import 'package:voyager/features/finance/finance_asset_modal.dart';
import 'package:voyager/features/finance/finance_contribution_room_modal.dart';
import 'package:voyager/features/finance/finance_page.dart';
import 'package:voyager/features/finance/finance_ui_prefs.dart';
import 'package:voyager/domain/models/life_tracker_models.dart';
import 'package:voyager/domain/models/settings_models.dart';
import 'package:voyager/features/life_tracker/bucket_list_popup.dart';
import 'package:voyager/features/life_tracker/life_tracker_page.dart';
import 'package:voyager/features/life_tracker/life_tracker_providers.dart';
import 'package:voyager/features/life_tracker/life_tree_popover.dart';
import 'package:voyager/features/life_tracker/stat_leader_label.dart';
import 'package:voyager/features/life_tracker/weeping_cherry_canvas.dart';

import 'fakes/fake_weather_api_client.dart';
import 'narrow_window_harness.dart';

const _phone = Size(361, 794);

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

/// Whether [finder]'s text breaks only between words: its longest word fits.
void _wholeWords(WidgetTester tester, Finder finder) {
  final paragraph = tester.renderObject<RenderParagraph>(finder);
  expect(
    paragraph.getMinIntrinsicWidth(double.infinity),
    lessThanOrEqualTo(paragraph.size.width + 0.5),
    reason: 'broke inside a word: ${paragraph.text.toPlainText()}',
  );
}

/// Whether [finder]'s text is laid out on one line, with nothing cut.
void _oneLine(WidgetTester tester, Finder finder) {
  final paragraph = tester.renderObject<RenderParagraph>(finder);
  expect(
    paragraph.getMaxIntrinsicWidth(double.infinity),
    lessThanOrEqualTo(paragraph.size.width + 0.5),
    reason: 'broke inside a word: ${paragraph.text.toPlainText()}',
  );
}

Asset _asset() {
  final now = utcNow();
  return Asset(id: 'a-1', createdAt: now, updatedAt: now, name: 'Index fund');
}

/// A page with one button that runs [open] with a context and a ref.
Future<void> _pumpOpener(
  WidgetTester tester,
  ProviderContainer container,
  void Function(BuildContext context, WidgetRef ref) open,
) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: VoyagerTheme.forMode(AppThemeMode.dark),
        home: Scaffold(
          body: Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () => open(context, ref),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await _settle(tester);
  await tester.tap(find.text('open'));
  await _settle(tester);
}

class _FixedSettings extends SettingsNotifier {
  _FixedSettings(this.settings);

  final AppSettings settings;

  @override
  Future<AppSettings> build() async => settings;
}

const _lifeSize = Size(361, 642);

/// The Life page on a phone with a birth date. Never pumpAndSettle it: the
/// canopy's ticker never stops.
Future<void> _pumpLife(WidgetTester tester) async {
  await loadRealFonts(tester);
  // A monospace face as wide as the phone's (0.6 em) in the labels' family:
  // without it the test draws them in a square glyph.
  await tester.runAsync(() async {
    final loader = FontLoader(labelMonoFamily)
      ..addFont(
        File(
          r'C:\Windows\Fonts\cour.ttf',
        ).readAsBytes().then((bytes) => ByteData.view(bytes.buffer)),
      );
    await loader.load();
  });
  tester.view.physicalSize = _lifeSize;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final db = AppDatabase.inMemory();
  addTearDown(db.close);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        syncRepositoryProvider.overrideWithValue(InMemorySyncRepository()),
        weatherApiClientProvider.overrideWithValue(FakeWeatherApiClient()),
        settingsProvider.overrideWith(
          () => _FixedSettings(AppSettings(birthDate: DateTime(1990, 6, 15))),
        ),
        lifeTrackerStatsProvider.overrideWith(
          (ref) async =>
              const LifeTrackerCachedStats(tasksConquered: 12, lifetimeMood: 5),
        ),
        lifeClockProvider.overrideWith((ref) => DateTime(2026, 12, 4, 12)),
      ],
      child: MaterialApp(
        theme: ThemeData.light(),
        home: const Scaffold(body: LifeTrackerPage()),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
}

/// The bucket list in its tree popover, as the Life page opens it.
Future<DriftBucketListRepository> _openBucketList(
  WidgetTester tester, {
  Size size = const Size(361, 794),
  double topInset = 0,
  double keyboard = 0,
  List<BucketListItem> items = const [],
}) async {
  await loadRealFonts(tester);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.view.padding = FakeViewPadding(top: topInset);
  tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
  addTearDown(tester.view.reset);
  final db = AppDatabase.inMemory();
  addTearDown(db.close);
  final repo = DriftBucketListRepository(db);
  for (final item in items) {
    await tester.runAsync(() => repo.upsertItem(item));
  }
  final container = ProviderContainer(
    overrides: [
      databaseProvider.overrideWithValue(db),
      syncRepositoryProvider.overrideWithValue(InMemorySyncRepository()),
      weatherApiClientProvider.overrideWithValue(FakeWeatherApiClient()),
    ],
  );
  addTearDown(container.dispose);
  await tester.runAsync(() => container.read(bucketListItemsProvider.future));
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: VoyagerTheme.forMode(AppThemeMode.dark),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showTreePopover<void>(
                context: context,
                anchorGlobalCenter: size.center(Offset.zero),
                width: 480,
                height: 460,
                builder: (_) => const BucketListPopup(accentColor: Colors.pink),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return repo;
}

BucketListItem _item(String title, {bool completed = false, String? note}) {
  final now = utcNow();
  return BucketListItem(
    id: 'item-$title',
    title: title,
    sortOrder: 0,
    createdAt: now,
    updatedAt: now,
    completed: completed,
    completedAt: completed ? now : null,
    note: note,
  );
}

Finder _editable(String text) => find.byWidgetPredicate(
  (w) => w is EditableText && w.controller.text == text,
);

/// The completion circle of the row titled [title].
Finder _circle(String title) => find
    .descendant(
      of: find.ancestor(of: find.text(title), matching: find.byType(Row)).last,
      matching: find.byType(GestureDetector),
    )
    .first;

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets(
      'BUG-657: Finance labels stay whole words at text scale $scale',
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final container = await _container(tester);
        await _addTxn(tester, container, 'Lunch', DateTime.now());
        await _pump(tester, container);
        for (final tab in ['Ledger', 'Analytics', 'Goals']) {
          _oneLine(tester, find.text(tab));
        }
        if (scale == 1.0) {
          final paragraph = tester.renderObject<RenderParagraph>(
            find.textContaining('vs last month'),
          );
          expect(paragraph.didExceedMaxLines, isFalse);
        }
        await tester.tap(find.textContaining('Net flow ·'));
        await _settle(tester);
        _oneLine(tester, find.text('Month'));
        await _unmount(tester);
      },
      variant: android,
    );
  }

  testWidgets('BUG-658: a goal card takes the phone\'s width', (tester) async {
    final container = await _container(tester);
    await _addGoal(tester, container);
    await _pump(tester, container);
    await tester.tap(find.text('Goals'));
    await _settle(tester);
    final card = find
        .ancestor(of: find.text('Japan trip'), matching: find.byType(Container))
        .first;
    expect(tester.getSize(card).width, greaterThan(_phone.width - 40));
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-659: the room-remaining hint is not cut', (tester) async {
    final container = await _container(tester);
    await _pumpOpener(
      tester,
      container,
      (context, ref) =>
          showContributionRoomModal(context, ref, asset: _asset()),
    );
    final hint = find.textContaining('carry-forward');
    expect(
      tester.renderObject<RenderParagraph>(hint).didExceedMaxLines,
      isFalse,
    );
    await _unmount(tester);
  }, variant: android);

  testWidgets(
    'BUG-660: a drag on the asset sheet hides the selection handles',
    (tester) async {
      final container = await _container(tester, size: const Size(361, 420));
      await _pumpOpener(
        tester,
        container,
        (context, ref) => showAssetModal(context, ref, existing: _asset()),
      );
      final name = _editable('Index fund');
      await tester.tap(name);
      await _settle(tester);
      final state = tester.state<EditableTextState>(name);
      expect(state.selectionOverlay?.handlesAreVisible, isTrue);
      await tester.drag(find.text('Update asset'), const Offset(0, -150));
      await _settle(tester);
      expect(state.selectionOverlay?.handlesAreVisible ?? false, isFalse);
      await _unmount(tester);
    },
    variant: android,
  );

  testWidgets('BUG-661: the bucket list opens from beside the trunk and from '
      'a label', (tester) async {
    await _pumpLife(tester);
    final trunk = weepingTrunkPath(_lifeSize).getBounds();
    await tester.tapAt(Offset(trunk.center.dx + 16, trunk.center.dy));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Bucket List'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Bucket List'), findsNothing);
    final label = find.text('[ BUCKET LIST ]');
    expect(tester.getSize(label.hitTestable()).height, greaterThan(0));
    await tester.tap(label);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Bucket List'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: android);

  testWidgets('BUG-662: stat names are whole words and figures readable', (
    tester,
  ) async {
    await _pumpLife(tester);
    for (final label in tester.widgetList<StatLeaderLabel>(
      find.byType(StatLeaderLabel),
    )) {
      _wholeWords(tester, find.text('[ ${label.name.toUpperCase()} ]'));
      final value = find.text(label.value);
      final drawn = tester.getRect(value).height;
      final laidOut = tester.renderObject<RenderParagraph>(value).size.height;
      expect(drawn / laidOut, greaterThan(0.8), reason: label.value);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: android);

  testWidgets('BUG-663: the first row sits right under the heading', (
    tester,
  ) async {
    await _openBucketList(tester, topInset: 45, items: [_item('Sail')]);
    final gap =
        tester.getRect(find.text('Sail')).top -
        tester.getRect(find.text('Bucket List')).bottom;
    expect(gap, lessThan(30));
  });

  testWidgets('BUG-664: Back on the note cancels the completion, and a quick '
      'second tap leaves the dialog open', (tester) async {
    final repo = await _openBucketList(tester, items: [_item('Sail')]);
    await tester.tap(_circle('Sail'));
    await tester.pumpAndSettle();
    expect(find.text('Add a note?'), findsOneWidget);
    // The second tap of a double tap lands outside the dialog.
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('Add a note?'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'Windy');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Add a note?'), findsNothing);
    final item = await tester.runAsync(() => repo.getItem('item-Sail'));
    expect(item!.completed, isFalse);
    expect(item.note, isNull);
  });

  testWidgets('BUG-665: completing again shows the note it already has', (
    tester,
  ) async {
    await _openBucketList(
      tester,
      items: [_item('Sail', completed: true, note: 'Windy day')],
    );
    await tester.tap(_circle('Sail'));
    await tester.pumpAndSettle();
    await tester.tap(_circle('Sail'));
    await tester.pumpAndSettle();
    expect(find.text('Add a note?'), findsOneWidget);
    expect(_editable('Windy day'), findsOneWidget);
  });

  testWidgets('BUG-666: landscape, as the keyboard rises the add field and '
      'the note field keep focus and stay in view', (tester) async {
    const keyboard = 170.0;
    const size = Size(794, 361);
    await _openBucketList(
      tester,
      size: size,
      topInset: 24,
      items: [
        for (final t in ['Sail', 'Climb', 'Dive', 'Ski']) _item(t),
      ],
    );
    // Raised after the field took focus, as on the phone: a layout that
    // switched under the field rebuilt it and closed the keyboard again.
    Future<EditableTextState> raiseKeyboard(Finder field) async {
      final before = tester.state<EditableTextState>(field);
      expect(before.widget.focusNode.hasFocus, isTrue);
      tester.view.viewInsets = const FakeViewPadding(bottom: keyboard);
      await tester.pumpAndSettle();
      final after = tester.state<EditableTextState>(field);
      expect(after, same(before));
      expect(after.widget.focusNode.hasFocus, isTrue);
      final rect = tester.getRect(
        find.ancestor(of: field, matching: find.byType(TextField)).first,
      );
      expect(rect.height, greaterThan(30));
      expect(rect.top, greaterThanOrEqualTo(24));
      expect(rect.bottom, lessThanOrEqualTo(size.height - keyboard));
      return after;
    }

    // On a phone the field isn't focused on open (BUG-671): tapped, as there.
    await tester.tap(find.byType(EditableText).last);
    await tester.pumpAndSettle();
    await raiseKeyboard(find.byType(EditableText).last);
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    await tester.tap(_circle('Sail'));
    await tester.pumpAndSettle();
    final note = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(EditableText),
    );
    await raiseKeyboard(note);
    expect(
      tester
          .getSize(
            find.ancestor(of: note, matching: find.byType(TextField)).first,
          )
          .height,
      greaterThanOrEqualTo(48),
    );
  });
}
