// Mobile fix pass BUG-774 to BUG-780 (OnePlus 12R, M21): taps outside a
// long-press menu, the weather location's offline error and its regions, the
// accent as text in Light, and Import Backup's check before its question.
// BUG-777 is in auto_backup_service_test.dart. BUG-779 (the sounds' audio
// context) has no test: the plugin doesn't run under `flutter test`.

import 'dart:io';
import 'dart:math' as math;

import 'package:archive/archive.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/widgets/context_menu.dart';
import 'package:voyager/data/database/app_database.dart';
import 'package:voyager/data/remote/in_memory_sync.dart';
import 'package:voyager/data/repositories/drift_repositories.dart';
import 'package:voyager/domain/models/settings_models.dart';
import 'package:voyager/domain/services/weather_service.dart';
import 'package:voyager/features/settings/backup_list_dialog.dart';
import 'package:voyager/features/settings/weather_location_tile.dart';
import 'package:voyager/features/shell/shell_bottom_nav.dart';

import 'fakes/fake_weather_api_client.dart';

typedef _Place = ({double lat, double lon, String label});

/// Finds only what it is given, and throws [error] for the rest.
class _Geocoder extends FakeWeatherApiClient {
  _Geocoder(this.places, {Object? error})
    : error = error ?? Exception('Location not found.');

  final Map<String, String> places;
  final Object error;

  @override
  Future<_Place> geocode(String query) async {
    geocodeCalls++;
    final label = places[query];
    if (label == null) throw error;
    return (lat: 1.0, lon: 2.0, label: label);
  }
}

class _FunctionsError extends FirebaseFunctionsException {
  _FunctionsError({required super.code, required super.message});

  @override
  String toString() => '[firebase_functions/$code] $message\n#0 _extractReply';
}

double _contrast(Color a, Color b) {
  final (x, y) = (a.computeLuminance(), b.computeLuminance());
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  group('BUG-774: a tap outside a context menu', () {
    Future<List<String>> pump(WidgetTester tester) async {
      final tapped = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                ContextMenuRegion(
                  items: [ContextMenuItem(label: 'Replace…', onTap: () {})],
                  child: const SizedBox(
                    width: 300,
                    height: 48,
                    child: Text('a swatch'),
                  ),
                ),
                const SizedBox(height: 300),
                TextButton(
                  onPressed: () => tapped.add('remove'),
                  child: const Text('remove'),
                ),
              ],
            ),
          ),
        ),
      );
      return tapped;
    }

    testWidgets('opened by touch only closes it', (tester) async {
      final tapped = await pump(tester);
      await tester.longPress(find.text('a swatch'));
      await tester.pumpAndSettle();
      expect(find.text('Replace…'), findsOneWidget);

      await tester.tap(find.text('remove'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.text('Replace…'), findsNothing);
      expect(tapped, isEmpty);

      await tester.tap(find.text('remove'));
      expect(tapped, ['remove']);
    }, variant: TargetPlatformVariant.all());

    testWidgets('opened by a right-click also lands', (tester) async {
      final tapped = await pump(tester);
      await tester.tap(find.text('a swatch'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('Replace…'), findsOneWidget);

      await tester.tap(find.text('remove'));
      await tester.pumpAndSettle();
      expect(find.text('Replace…'), findsNothing);
      expect(tapped, ['remove']);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  });

  group('the weather location', () {
    Future<void> save(
      WidgetTester tester,
      FakeWeatherApiClient client,
      String query,
    ) async {
      final db = AppDatabase.inMemory();
      addTearDown(db.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            syncRepositoryProvider.overrideWithValue(InMemorySyncRepository()),
            weatherApiClientProvider.overrideWithValue(client),
          ],
          child: MaterialApp(
            theme: VoyagerTheme.dark(),
            home: Scaffold(
              body: WeatherLocationTile(settings: const AppSettings()),
            ),
          ),
        ),
      );
      await tester.enterText(find.byType(EditableText), query);
      await tester.tap(find.text('Save location'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
    }

    Future<void> unmount(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 31));
    }

    testWidgets('BUG-775: offline says so, without the exception', (
      tester,
    ) async {
      await save(
        tester,
        _Geocoder(
          {},
          error: _FunctionsError(code: 'unavailable', message: 'UNAVAILABLE'),
        ),
        'Toronto, CA',
      );
      expect(
        find.text(
          "Couldn't reach the weather service. Check your connection and try "
          'again.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('firebase_functions'), findsNothing);
      await unmount(tester);
    });

    testWidgets('BUG-775: a place not found says only that', (tester) async {
      await save(
        tester,
        _Geocoder(
          {},
          error: _FunctionsError(
            code: 'not-found',
            message: 'Location not found.',
          ),
        ),
        'Zzqqxx',
      );
      expect(find.text('Location not found.'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('BUG-776: a region that had to be dropped is said', (
      tester,
    ) async {
      await save(
        tester,
        _Geocoder({'Hamilton, New Zealand': 'Hamilton, Ontario, CA'}),
        'Hamilton, New Zealand',
      );
      expect(
        find.textContaining('Saved as Hamilton, Ontario, CA.'),
        findsOneWidget,
      );
      await unmount(tester);
    });

    Future<({String label, bool asTyped})> saved(
      _Geocoder client,
      String query,
    ) async {
      final db = AppDatabase.inMemory();
      addTearDown(db.close);
      return WeatherService(
        settingsRepository: DriftSettingsRepository(db),
        syncRepository: InMemorySyncRepository(),
        weatherApiClient: client,
        deviceId: 'test-device',
      ).saveLocation(query);
    }

    test('BUG-776: "Waterloo, Ontario" is the one in Ontario', () async {
      final client = _Geocoder({
        'Waterloo, Ontario': 'Waterloo, Iowa, US',
        'Waterloo, Ontario, CA': 'Waterloo, Ontario, CA',
      });
      expect(await saved(client, 'Waterloo, Ontario'), (
        label: 'Waterloo, Ontario, CA',
        asTyped: true,
      ));
    });

    test('BUG-776: a place found as typed is asked for once', () async {
      for (final query in ['Chicago', 'Chicago, US', 'Chicago, illinois']) {
        final client = _Geocoder({query: 'Chicago, Illinois, US'});
        expect((await saved(client, query)).asTyped, isTrue);
        expect(client.geocodeCalls, 1, reason: query);
      }
    });

    test('a country typed by name matches the code in the label', () async {
      for (final (query, label) in [
        ('Paris, France', 'Paris, Ile-de-France, FR'),
        ('Chicago, U.S.A.', 'Chicago, Illinois, US'),
        ('Chicago, Illinois, United States', 'Chicago, Illinois, US'),
        ('Amsterdam, The Netherlands', 'Amsterdam, North Holland, NL'),
        ('Istanbul, Türkiye', 'Istanbul, TR'),
        ("Abidjan, Côte d'Ivoire", 'Abidjan, CI'),
        ('Tbilisi, Georgia', 'Tbilisi, GE'),
        ('Atlanta, Georgia', 'Atlanta, Georgia, US'),
      ]) {
        final client = _Geocoder({query: label});
        expect((await saved(client, query)).asTyped, isTrue, reason: query);
        expect(client.geocodeCalls, 1, reason: query);
      }
      // Another country's place is still not the one typed.
      final other = _Geocoder({'Paris, France': 'Paris, Texas, US'});
      expect((await saved(other, 'Paris, France')).asTyped, isFalse);
    });
  });

  testWidgets('BUG-778: in Light a pale accent is darkened where it is text', (
    tester,
  ) async {
    const accent = Color(0xFFA6D189);
    final theme = VoyagerTheme.light(accent: accent);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Column(
            children: [
              ShellNavItem(
                icon: PhosphorIconsRegular.checkSquare,
                label: 'To-Do',
                selected: true,
                accent: accent,
                onTap: () {},
              ),
              SegmentedButton<int>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: 0, label: Text('Ledger')),
                  ButtonSegment(
                    value: 1,
                    icon: Icon(PhosphorIconsRegular.chartLine),
                    label: Text('Analytics'),
                  ),
                ],
                selected: const {0},
                onSelectionChanged: (_) {},
              ),
              const DefaultTabController(
                length: 2,
                child: TabBar(
                  tabs: [
                    Tab(text: 'Account'),
                    Tab(text: 'Data'),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final label in ['To-Do', 'Analytics', 'Account']) {
      final color = DefaultTextStyle.of(
        tester.element(find.text(label)),
      ).style.color!;
      expect(
        _contrast(color, theme.scaffoldBackgroundColor),
        greaterThanOrEqualTo(4.5),
        reason: label,
      );
    }
    final navIcon = tester
        .widget<Icon>(find.byIcon(PhosphorIconsRegular.checkSquare))
        .color!;
    final segmentIcon = IconTheme.of(
      tester.element(find.byIcon(PhosphorIconsRegular.chartLine)),
    ).color!;
    for (final color in [navIcon, segmentIcon]) {
      expect(
        _contrast(color, theme.scaffoldBackgroundColor),
        greaterThanOrEqualTo(3),
      );
    }
  });

  testWidgets('BUG-780: a ZIP that is no backup is refused without asking to '
      'replace anything', (tester) async {
    late File file;
    await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('voyager_bug780');
      addTearDown(() => dir.delete(recursive: true));
      final zip = Archive()..addFile(ArchiveFile('readme.txt', 2, [104, 105]));
      file = File('${dir.path}/readme.zip');
      await file.writeAsBytes(ZipEncoder().encode(zip)!);
    });
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: VoyagerTheme.dark(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => confirmAndRestoreBackup(context, file),
                child: const Text('import'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('import'));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Restore backup'), findsNothing);
    expect(
      find.textContaining('Import failed: This ZIP has no manifest.json'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
  });
}
