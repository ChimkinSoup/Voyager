// Mobile fix pass BUG-667 to BUG-677 (OnePlus 12R audit M12, M13): the
// bucket list's drafts, targets and keyboard, the Life labels at a large font,
// and LeetCode's activity calendar, overlays, Track sheet and session header
// on a phone.

import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/sync/remote_sync_service.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/utils/ids.dart';
import 'package:voyager/core/widgets/glass_button.dart';
import 'package:voyager/core/widgets/glass_surface.dart';
import 'package:voyager/core/widgets/top_chrome_inset.dart';
import 'package:voyager/data/database/app_database.dart';
import 'package:voyager/data/remote/in_memory_sync.dart';
import 'package:voyager/data/repositories/drift_repositories.dart';
import 'package:voyager/domain/models/life_tracker_models.dart';
import 'package:voyager/domain/models/settings_models.dart';
import 'package:voyager/features/leetcode/leetcode_activity_bubble.dart';
import 'package:voyager/features/leetcode/leetcode_activity_calendar.dart';
import 'package:voyager/features/leetcode/leetcode_activity_data.dart';
import 'package:voyager/features/leetcode/leetcode_detail_view.dart';
import 'package:voyager/features/leetcode/leetcode_track_draft_store.dart';
import 'package:voyager/features/leetcode/leetcode_track_modal.dart';
import 'package:voyager/features/life_tracker/bucket_list_popup.dart';
import 'package:voyager/features/life_tracker/life_tracker_page.dart';
import 'package:voyager/features/life_tracker/life_tracker_providers.dart';
import 'package:voyager/features/life_tracker/life_tree_popover.dart';
import 'package:voyager/features/life_tracker/stat_leader_label.dart';
import 'package:voyager/features/study/study_history_controls.dart';

import 'fakes/fake_weather_api_client.dart';
import 'narrow_window_harness.dart';

final android = TargetPlatformVariant.only(TargetPlatform.android);

class _FixedSettings extends SettingsNotifier {
  _FixedSettings(this.settings);

  final AppSettings settings;

  @override
  Future<AppSettings> build() async => settings;
}

class _NoopRemoteSync implements RemoteSyncService {
  @override
  noSuchMethod(Invocation invocation) => null;
}

const _lifeSize = Size(361, 642);

/// The Life page on a phone with a birth date. Never pumpAndSettle it: the
/// canopy's ticker never stops.
Future<void> _pumpLife(WidgetTester tester) async {
  await loadRealFonts(tester);
  // A monospace face as wide as the phone's (0.6 em) in the labels' family.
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
          (ref) async => const LifeTrackerCachedStats(
            tasksConquered: 451,
            lifetimeMood: 5,
          ),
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

/// The bucket list in its tree popover, as the Life page opens it, behind an
/// "open" button that opens it again.
Future<DriftBucketListRepository> _openBucketList(
  WidgetTester tester, {
  Size size = const Size(361, 794),
  double keyboard = 0,
  List<BucketListItem> items = const [],
}) async {
  await loadRealFonts(tester);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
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

Future<void> _settleWrites(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await tester.pumpAndSettle();
}

BucketListItem _item(String title, {int order = 0, String? note}) {
  final now = utcNow();
  return BucketListItem(
    id: 'item-$title',
    title: title,
    sortOrder: order,
    createdAt: now,
    updatedAt: now,
    note: note,
  );
}

Finder _editable(String text) => find.byWidgetPredicate(
  (w) => w is EditableText && w.controller.text == text,
);

/// The add field: the popup's last text field.
Finder get _addField => find.byType(EditableText).last;

/// The completion circle of the row titled [title].
Finder _circle(String title) => find
    .descendant(
      of: find.ancestor(of: find.text(title), matching: find.byType(Row)).last,
      matching: find.byType(GestureDetector),
    )
    .first;

/// The activity year view's calendar on a phone, with one solve today.
Future<void> _pumpCalendar(WidgetTester tester) async {
  tester.view.physicalSize = const Size(361, 640);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        settingsProvider.overrideWith(
          () => _FixedSettings(const AppSettings()),
        ),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: LeetCodeActivityCalendar(
            byDay: {today: const LeetCodeDayCounts(easy: 2)},
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

const _monthNames = [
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
];

/// Today's cell in its own month's tile. A day number can also show in the
/// spill of a neighbouring month: the previous month's spill (22 and up)
/// comes before it, the next month's (14 and below) after.
Finder _todayCell() {
  final now = DateTime.now();
  final inTile = find.descendant(
    of: find.ancestor(
      of: find.text(_monthNames[now.month]),
      matching: find.byType(Card),
    ),
    matching: find.text('${now.day}'),
  );
  return now.day <= 14 ? inTile.first : inTile.last;
}

/// A phone-sized page with a button that opens a new Track sheet.
Future<void> _openTrackSheet(WidgetTester tester) async {
  await loadRealFonts(tester);
  tester.view.physicalSize = const Size(361, 794);
  tester.view.devicePixelRatio = 1;
  tester.view.padding = const FakeViewPadding(top: 45);
  addTearDown(tester.view.reset);
  final db = AppDatabase.inMemory();
  addTearDown(db.close);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        syncRepositoryProvider.overrideWithValue(InMemorySyncRepository()),
        remoteSyncServiceProvider.overrideWithValue(_NoopRemoteSync()),
        leetCodeTrackDraftStoreProvider.overrideWithValue(
          MemoryLeetCodeTrackDraftStore(),
        ),
        settingsProvider.overrideWith(
          () => _FixedSettings(const AppSettings()),
        ),
      ],
      child: MaterialApp(
        theme: VoyagerTheme.forMode(AppThemeMode.dark),
        home: Scaffold(
          body: Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () => showLeetCodeTrackModal(context, ref),
              child: const Text('track'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('track'));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  testWidgets('BUG-667: a rename still open when the app is hidden is saved', (
    tester,
  ) async {
    final repo = await _openBucketList(tester, items: [_item('Sail')]);
    await tester.tap(find.text('Sail'));
    await tester.pumpAndSettle();
    await tester.enterText(_editable('Sail'), 'Sail far');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await _settleWrites(tester);
    final item = await tester.runAsync(() => repo.getItem('item-Sail'));
    expect(item!.title, 'Sail far');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  }, variant: android);

  testWidgets('BUG-667: text typed in the add field is there when the list '
      'opens again', (tester) async {
    await _openBucketList(tester);
    await tester.enterText(_addField, 'Skydive');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Bucket List'), findsNothing);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(_editable('Skydive'), findsOneWidget);
  }, variant: android);

  for (final scale in [1.3, 2.0]) {
    testWidgets('BUG-668: stat labels keep clear of each other at text scale '
        '$scale', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _pumpLife(tester);
      final labels = find.byType(StatLeaderLabel);
      final count = labels.evaluate().length;
      expect(count, 7);
      for (var i = 0; i < count; i++) {
        for (var j = i + 1; j < count; j++) {
          final a = tester.widget<StatLeaderLabel>(labels.at(i));
          final b = tester.widget<StatLeaderLabel>(labels.at(j));
          if (a.onLeft != b.onLeft) continue;
          final overlap = tester
              .getRect(labels.at(i))
              .intersect(tester.getRect(labels.at(j)));
          expect(
            overlap.height <= 0 || overlap.width <= 0,
            isTrue,
            reason: '${a.name} runs into ${b.name}',
          );
        }
        // Names stay on one line rather than breaking mid-word.
        final name = tester.widget<StatLeaderLabel>(labels.at(i)).name;
        final paragraph = tester.renderObject<RenderParagraph>(
          find.text('[ ${name.toUpperCase()} ]'),
        );
        expect(
          paragraph.getMaxIntrinsicWidth(double.infinity),
          lessThanOrEqualTo(paragraph.size.width + 0.5),
          reason: name,
        );
      }
      await tester.pumpWidget(const SizedBox.shrink());
    }, variant: android);
  }

  testWidgets('BUG-668: the bucket list heading fits at text scale 2.0', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _openBucketList(tester, items: [_item('Sail')]);
    final title = tester.getRect(find.text('Bucket List'));
    final count = tester.getRect(find.text('0 of 1 done'));
    expect(title.intersect(count).height <= 0, isTrue);
    expect(count.right, lessThanOrEqualTo(361));
  }, variant: android);

  testWidgets('BUG-669: the circle takes a tap 13 dp from its centre, and the '
      'delete and note buttons are 48 dp', (tester) async {
    await _openBucketList(tester, items: [_item('Sail')]);
    final close = find.ancestor(
      of: find.byIcon(Icons.close),
      matching: find.byType(IconButton),
    );
    expect(tester.getSize(close).height, greaterThanOrEqualTo(48));
    expect(tester.getSize(close).width, greaterThanOrEqualTo(48));
    final circle = tester.getCenter(_circle('Sail'));
    await tester.tapAt(circle + const Offset(13, 0));
    await tester.pumpAndSettle();
    expect(find.text('Add a note?'), findsOneWidget);
    for (final label in ['Skip', 'Save']) {
      final button = find.ancestor(
        of: find.text(label),
        matching: find.byType(GlassButton),
      );
      expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
    }
    // Side by side, not stretched across the dialog and stacked.
    expect(
      tester.getCenter(find.text('Skip')).dy,
      tester.getCenter(find.text('Save')).dy,
    );
  }, variant: android);

  testWidgets('BUG-670: adding to a long list scrolls to the new row', (
    tester,
  ) async {
    await _openBucketList(
      tester,
      keyboard: 300,
      items: [
        for (var i = 0; i < 14; i++)
          _item(
            'Item $i',
            order: i,
            note: i.isEven ? 'A note long enough to wrap over two lines' : null,
          ),
      ],
    );
    await tester.enterText(_addField, 'Zebra');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await _settleWrites(tester);
    await tester.pumpAndSettle();
    expect(find.text('Zebra').hitTestable(), findsOneWidget);
    // Gboard drops and comes back up after the add: the list shrinks under
    // the new row again.
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(find.text('Zebra').hitTestable(), findsOneWidget);
    // Until the user scrolls it.
    await tester.drag(find.text('Item 13'), const Offset(0, 200));
    await tester.pumpAndSettle();
    expect(find.text('Zebra').hitTestable(), findsNothing);
  }, variant: android);

  testWidgets('BUG-671: on a phone the list opens without the keyboard', (
    tester,
  ) async {
    await _openBucketList(tester, items: [_item('Sail')]);
    final field = tester.widget<EditableText>(_addField);
    expect(field.focusNode.hasFocus, isFalse);
  }, variant: android);

  testWidgets('BUG-671: on desktop the add field still takes the typing', (
    tester,
  ) async {
    await _openBucketList(tester, items: [_item('Sail')]);
    final field = tester.widget<EditableText>(_addField);
    expect(field.focusNode.hasFocus, isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('BUG-672: a tap on a day shows its bubble, a second hides it', (
    tester,
  ) async {
    await _pumpCalendar(tester);
    expect(find.byType(LeetCodeActivityBubble), findsNothing);
    await tester.tap(_todayCell());
    await tester.pumpAndSettle();
    expect(find.byType(LeetCodeActivityBubble), findsOneWidget);
    await tester.tap(_todayCell());
    await tester.pumpAndSettle();
    expect(find.byType(LeetCodeActivityBubble), findsNothing);
  }, variant: android);

  testWidgets('BUG-673: the year opens at the current month', (tester) async {
    await _pumpCalendar(tester);
    final now = DateTime.now();
    expect(find.text(_monthNames[now.month]).hitTestable(), findsOneWidget);
  }, variant: android);

  test('BUG-674: the zoom card rests inside the safe area', () {
    const screen = Rect.fromLTWH(0, 0, 361, 794);
    const safe = EdgeInsets.only(top: 45, bottom: 24);
    final rect = leetCodeZoomRect(screen, safe);
    expect(rect.top, greaterThanOrEqualTo(45));
    expect(rect.bottom, lessThanOrEqualTo(794 - 24));
    // Without insets, as before.
    expect(leetCodeZoomRect(screen), screen.deflate(18.05));
  });

  testWidgets('BUG-675: toasts start below the Track sheet\'s buttons while '
      'it is open', (tester) async {
    await _openTrackSheet(tester);
    final close = tester.getRect(find.byTooltip('Close'));
    expect(45 + 8 + topChromeInset.value, greaterThanOrEqualTo(close.bottom));
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Close'), findsNothing);
    expect(topChromeInset.value, 0);
  }, variant: android);

  testWidgets('BUG-676: a drag on the new Track sheet\'s handle closes it', (
    tester,
  ) async {
    await _openTrackSheet(tester);
    final handle = tester.getRect(find.byType(VoyagerSheetHandle));
    await tester.dragFrom(
      Offset(handle.center.dx + 60, handle.top + 8),
      const Offset(0, 500),
    );
    await tester.pumpAndSettle();
    expect(find.byType(VoyagerSheetHandle), findsNothing);
  }, variant: android);

  for (final scale in [1.0, 2.0]) {
    testWidgets('BUG-677: the session header keeps its buttons on a phone at '
        'text scale $scale', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      tester.view.physicalSize = const Size(361, 794);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final title in [
        const Text('New 3   Learning 0   Review 5'),
        const Text('Cram mode'),
      ]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  children: [
                    StudySessionHeader(
                      onClose: () {},
                      title: title,
                      actions: [
                        IconButton(
                          onPressed: () {},
                          tooltip: 'Cheat sheet',
                          icon: const Icon(Icons.menu_book),
                        ),
                        StudyHistoryControls(onUndo: () {}, onRedo: () {}),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        for (final tip in ['Cheat sheet', 'Previous card (U)', 'Redo (R)']) {
          expect(
            tester.getRect(find.byTooltip(tip)).right,
            lessThanOrEqualTo(361 - 24),
          );
        }
        expect(
          tester.getRect(find.byWidget(title)).right,
          lessThanOrEqualTo(361 - 24 + 0.5),
        );
      }
    });
  }
}
