// Mobile fix pass BUG-688 to BUG-697 (OnePlus 12R audit M14): Rankings on a
// phone — the stats band, Manage, the category dialog's colours, the Count
// stepper, the floating Add button, Back over the entry panel, the rows, and
// the map's Locate, saved fix, buttons and attribution.

import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vector_map_tiles/vector_map_tiles.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/utils/ids.dart';
import 'package:voyager/core/widgets/color_picker_field.dart';
import 'package:voyager/core/widgets/glass_button.dart';
import 'package:voyager/data/database/app_database.dart';
import 'package:voyager/data/remote/geoapify_client.dart';
import 'package:voyager/data/remote/in_memory_sync.dart';
import 'package:voyager/data/repositories/drift_repositories.dart';
import 'package:voyager/domain/models/enums.dart';
import 'package:voyager/domain/models/ranking_models.dart';
import 'package:voyager/features/rankings/rankings_category_dialog.dart';
import 'package:voyager/features/rankings/rankings_edit_panel.dart';
import 'package:voyager/features/rankings/rankings_header.dart';
import 'package:voyager/features/rankings/rankings_map_chrome.dart';
import 'package:voyager/features/rankings/rankings_page.dart';
import 'package:voyager/features/rankings/rankings_providers.dart';
import 'package:voyager/features/rankings/rankings_row.dart';
import 'package:voyager/features/rankings/rankings_score_stars.dart';
import 'package:voyager/features/shell/shell_back_interceptor.dart';

import 'fakes/fake_weather_api_client.dart';
import 'narrow_window_harness.dart';

final android = TargetPlatformVariant.only(TargetPlatform.android);

/// The OnePlus 12R in portrait.
const _phone = Size(361, 794);

final _now = DateTime.utc(2026, 12, 6);

RankingCategory _category({
  String name = 'Restaurants',
  bool locationEnabled = false,
  bool parentCountEnabled = false,
}) => RankingCategory(
  id: newId(),
  name: name,
  colorValue: 0xFF7C9EFF,
  locationEnabled: locationEnabled,
  parentCountEnabled: parentCountEnabled,
  createdAt: _now,
  updatedAt: _now,
);

RankingParent _parent(
  String categoryId,
  String title, {
  double? score,
  List<String> tags = const [],
  List<RankingLocation> locations = const [],
}) => RankingParent(
  id: newId(),
  categoryId: categoryId,
  title: title,
  overallScore: score,
  tags: tags,
  locations: locations,
  createdAt: _now,
  updatedAt: _now,
);

class _BlankTiles extends VectorTileProvider {
  @override
  int get maximumZoom => 14;

  @override
  int get minimumZoom => 0;

  @override
  TileOffset get tileOffset => TileOffset.DEFAULT;

  @override
  Future<Uint8List> provide(TileIdentity tile) async => Uint8List(0);
}

GeoapifyClient _geoapify() => GeoapifyClient(
  apiKey: 'test-key',
  httpClient: MockClient(
    (request) async => http.Response(
      jsonEncode({'results': <Object>[]}),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    ),
  ),
);

/// Answers geolocator's channel: [permission] is a `LocationPermission`
/// index (0 denied, 1 deniedForever, 2 whileInUse).
void _fakeLocation(WidgetTester tester, {required int permission}) {
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('flutter.baseflow.com/geolocator'),
    (call) async => switch (call.method) {
      'checkPermission' || 'requestPermission' => permission,
      'isLocationServiceEnabled' => true,
      _ => null,
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flutter.baseflow.com/geolocator'),
      null,
    ),
  );
}

Future<({AppDatabase db, ProviderContainer container})> _pumpPage(
  WidgetTester tester, {
  required Future<void> Function(DriftRankingRepository repo) seed,
  Size size = _phone,
  double textScale = 1,
  bool map = false,
  ({double latitude, double longitude})? savedDevice,
}) async {
  await loadRealFonts(tester);
  final cache = Directory.systemTemp.createTempSync('voyager_map_tiles');
  addTearDown(() => cache.deleteSync(recursive: true));
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('plugins.flutter.io/path_provider'),
    (call) async => cache.path,
  );
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final db = AppDatabase.inMemory();
  addTearDown(db.close);
  final repo = DriftRankingRepository(db);
  await seed(repo);
  final settingsRepo = DriftSettingsRepository(db);
  final settings = await settingsRepo.getSettings();
  if (map) {
    final categories = await repo.listCategories();
    await settingsRepo.saveSettings(
      settings.copyWith(
        rankingsMapViewCategories: [for (final c in categories) c.id],
      ),
    );
  }
  if (savedDevice != null) {
    await settingsRepo.saveRankingsDeviceLocation(savedDevice);
  }

  final container = ProviderContainer(
    overrides: [
      databaseProvider.overrideWithValue(db),
      syncRepositoryProvider.overrideWithValue(InMemorySyncRepository()),
      weatherApiClientProvider.overrideWithValue(FakeWeatherApiClient()),
      geoapifyClientProvider.overrideWithValue(_geoapify()),
      rankingMapTileProviderProvider.overrideWithValue(_BlankTiles()),
    ],
  );
  addTearDown(container.dispose);
  await container.read(settingsProvider.future);
  final categories = await container.read(rankingCategoriesProvider.future);
  for (final category in categories) {
    await container.read(rankingParentsProvider(category.id).future);
    await container.read(rankingChildrenByParentProvider(category.id).future);
  }

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MediaQuery(
        data: MediaQueryData(
          size: size,
          textScaler: TextScaler.linear(textScale),
        ),
        child: MaterialApp(
          theme: VoyagerTheme.forMode(AppThemeMode.dark),
          home: const RankingsPage(),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (db: db, container: container);
}

/// Lets the map's debounced saves and tile work run out.
Future<void> _settleMap(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 12));
  await tester.pumpAndSettle();
}

Finder _inBand(String text) => find.descendant(
  of: find.byType(RankingsStatsBand),
  matching: find.text(text),
);

Future<void> _openEntry(WidgetTester tester, String title) async {
  await tester.tap(find.descendant(
    of: find.byType(RankingsRow),
    matching: find.text(title),
  ));
  await tester.pumpAndSettle();
  expect(find.byType(RankingsEditPanel), findsOneWidget);
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  for (final scale in [1.0, 2.0]) {
    testWidgets('BUG-688: the stats band fits a phone at text scale $scale, '
        'its category switcher in reach', (tester) async {
      await _pumpPage(
        tester,
        textScale: scale,
        seed: (repo) async {
          final category = _category();
          await repo.upsertCategory(category);
          await repo.upsertParent(_parent(category.id, 'Counter Bistro', score: 4));
        },
      );
      expect(tester.takeException(), isNull);
      final band = tester.getRect(find.byType(RankingsStatsBand));
      for (final text in ['Restaurants', 'In progress', 'Queued']) {
        final rect = tester.getRect(_inBand(text));
        expect(rect.width, greaterThan(0), reason: text);
        expect(rect.right, lessThanOrEqualTo(band.right), reason: text);
      }
      await tester.tap(_inBand('Restaurants'));
      await tester.pumpAndSettle();
      // The switcher's menu lists the category beside its count.
      expect(find.text('Restaurants'), findsNWidgets(2));
    });
  }

  testWidgets('BUG-689: on a phone Manage opens a category in place of the '
      'list, and Back returns to the list', (tester) async {
    await _pumpPage(
      tester,
      seed: (repo) async => repo.upsertCategory(_category()),
    );
    await tester.tap(find.byTooltip('Manage categories and templates'));
    await tester.pumpAndSettle();
    expect(find.text('Entry fields'), findsNothing);
    await tester.tap(find.descendant(
      of: find.byType(ListTile),
      matching: find.text('Restaurants'),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Entry fields'), findsOneWidget);
    expect(tester.getSize(find.text('Entry fields')).width, greaterThan(0));
    expect(tester.takeException(), isNull);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Entry fields'), findsNothing);
    expect(find.text('Manage rankings'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Manage rankings'), findsNothing);
  });

  testWidgets('BUG-690: the colour grid fits four swatches a row on a phone', (
    tester,
  ) async {
    await loadRealFonts(tester);
    tester.view.physicalSize = _phone;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: VoyagerTheme.forMode(AppThemeMode.dark),
        home: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => showRankingCategoryDialog(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final grid = find.byType(ColorPaletteGrid);
    final swatches = find.descendant(of: grid, matching: find.byType(InkWell));
    final firstRow = tester.getRect(swatches.first).top;
    final perRow = [
      for (final e in swatches.evaluate())
        if ((tester.getRect(find.byWidget(e.widget)).top - firstRow).abs() < 1)
          e,
    ].length;
    expect(perRow, greaterThanOrEqualTo(4));
  });

  testWidgets('BUG-691: the Count stepper takes a fingertip on Android', (
    tester,
  ) async {
    await _pumpPage(
      tester,
      seed: (repo) async {
        final category = _category(parentCountEnabled: true);
        await repo.upsertCategory(category);
        await repo.upsertParent(_parent(category.id, 'Counter Bistro'));
      },
    );
    await _openEntry(tester, 'Counter Bistro');
    for (final tip in ['Take one back', 'Add one']) {
      final size = tester.getSize(find.byTooltip(tip).last);
      expect(size.width, greaterThanOrEqualTo(48), reason: tip);
      expect(size.height, greaterThanOrEqualTo(48), reason: tip);
    }
  }, variant: android);

  testWidgets('BUG-692 and BUG-693: on a phone the open panel hides Add, and '
      'Back closes it before leaving the page', (tester) async {
    await _pumpPage(
      tester,
      seed: (repo) async {
        final category = _category();
        await repo.upsertCategory(category);
        await repo.upsertParent(_parent(category.id, 'Counter Bistro'));
      },
    );
    expect(find.byTooltip('Add an entry'), findsOneWidget);
    await _openEntry(tester, 'Counter Bistro');
    expect(find.byTooltip('Add an entry'), findsNothing);

    expect(ShellBackInterceptors.instance.handle(), isTrue);
    await tester.pumpAndSettle();
    expect(find.byType(RankingsEditPanel), findsNothing);
    expect(find.byTooltip('Add an entry'), findsOneWidget);
    // Nothing left to close: Back is the shell's again.
    expect(ShellBackInterceptors.instance.handle(), isFalse);
  });

  testWidgets('BUG-694: a phone row keeps its title and tags readable', (
    tester,
  ) async {
    await _pumpPage(
      tester,
      seed: (repo) async {
        final category = _category(parentCountEnabled: true);
        await repo.upsertCategory(category);
        await repo.upsertParent(
          _parent(category.id, 'Counter Bistro', score: 4, tags: ['thai', 'spicy']),
        );
      },
    );
    final row = find.byType(RankingsRow);
    expect(
      find.descendant(of: row, matching: find.byType(RankingStars)),
      findsNothing,
    );
    final title = tester.renderObject<RenderParagraph>(
      find.descendant(of: row, matching: find.text('Counter Bistro')),
    );
    expect(title.didExceedMaxLines, isFalse);
    for (final tag in ['thai', 'spicy']) {
      final chip = tester.renderObject<RenderParagraph>(
        find.descendant(of: row, matching: find.text(tag)),
      );
      expect(chip.didExceedMaxLines, isFalse, reason: tag);
    }
  }, variant: android);

  testWidgets('BUG-695: Locate refused for good offers the settings, one '
      'toast however many taps', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showRankingsLocateProblem(
              Overlay.of(context, rootOverlay: true),
              message: "Voyager isn't allowed to use your location",
              deniedForever: true,
            ),
            child: const Text('locate'),
          ),
        ),
      ),
    );
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.text('locate'));
      await tester.pump(const Duration(milliseconds: 300));
    }
    await tester.pumpAndSettle();
    expect(
      find.text("Voyager isn't allowed to use your location"),
      findsOneWidget,
    );
    expect(find.text('Open settings'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    // It goes on its own.
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(find.text('Open settings'), findsNothing);
  });

  testWidgets('BUG-696: without the permission the map forgets the saved fix '
      'and opens on the pins', (tester) async {
    _fakeLocation(tester, permission: 1);
    final pumped = await _pumpPage(
      tester,
      map: true,
      savedDevice: (latitude: 10, longitude: 10),
      seed: (repo) async {
        final category = _category(locationEnabled: true);
        await repo.upsertCategory(category);
        await repo.upsertParent(
          _parent(
            category.id,
            'Counter Bistro',
            locations: [
              const RankingLocation(
                id: 'loc-1',
                latitude: 43.47,
                longitude: -80.52,
                address: '1 King Street',
                label: '',
                sortOrder: 0,
              ),
            ],
          ),
        );
      },
    );
    await _settleMap(tester);
    expect(pumped.container.read(rankingDeviceLocationProvider), isNull);
    final stored = await DriftSettingsRepository(pumped.db).getSettings();
    expect(stored.rankingsDeviceLocation, isNull);
    // On the pin, nowhere near the forgotten point.
    final pin = find.byType(RankingsMapPin);
    expect(pin, findsOneWidget);
    final view = tester.getRect(find.byType(RankingsTileLayer).first);
    expect(view.contains(tester.getCenter(pin)), isTrue);
  });

  testWidgets('BUG-697: the map buttons take a fingertip, and Add leaves the '
      'attribution clear', (tester) async {
    _fakeLocation(tester, permission: 0);
    await _pumpPage(
      tester,
      map: true,
      seed: (repo) async {
        final category = _category(locationEnabled: true);
        await repo.upsertCategory(category);
      },
    );
    await _settleMap(tester);
    for (final tip in ['Zoom in', 'Zoom out', 'Fit all pins', 'Show my location']) {
      final size = tester.getSize(find.byTooltip(tip));
      expect(size.width, greaterThanOrEqualTo(48), reason: tip);
    }
    final add = tester.getRect(find.widgetWithText(GlassButton, 'Add'));
    final attribution = tester.getRect(find.byType(RankingsMapAttribution));
    expect(add.overlaps(attribution), isFalse, reason: '$add vs $attribution');
  }, variant: android);
}
