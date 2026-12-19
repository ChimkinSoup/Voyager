// With a mouse, a slow click on an Analytics row opens its popup as a quick one
// does; the row lifts only when the mouse moves after the hold.

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/data/database/app_database.dart';
import 'package:voyager/data/remote/in_memory_sync.dart';
import 'package:voyager/domain/models/analytics_models.dart';
import 'package:voyager/domain/models/enums.dart';
import 'package:voyager/features/analytics/analytics_page.dart';

import 'fakes/fake_weather_api_client.dart';

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  testWidgets('a held drag moves a row, a slow click opens it', (tester) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        syncRepositoryProvider.overrideWithValue(InMemorySyncRepository()),
        weatherApiClientProvider.overrideWithValue(FakeWeatherApiClient()),
      ],
    );
    addTearDown(container.dispose);
    final now = DateTime.utc(2026, 10, 1);
    for (var i = 0; i < 3; i++) {
      await container
          .read(trackerRepositoryProvider)
          .upsertTracker(
            StatisticTracker(
              id: 't$i',
              name: 'Tracker $i',
              type: TrackerType.integer,
              cadence: TrackerCadence.daily,
              sortOrder: i,
              createdAt: now,
              updatedAt: now,
            ),
          );
    }
    await container.read(settingsProvider.future);
    await container.read(allJournalEntriesProvider.future);
    await container.read(trackersProvider.future);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: VoyagerTheme.dark(),
          home: const Scaffold(body: AnalyticsPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Offset at(int i) => tester.getCenter(find.text('Tracker $i'));
    Future<TestGesture> hold(int i) async {
      final mouse = await tester.startGesture(
        at(i),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 300));
      return mouse;
    }

    final popup = find.byWidgetPredicate(
      (w) => w.runtimeType.toString() == '_StatisticDetailPopup',
    );

    final by = at(2) - at(0) + const Offset(0, 12);
    final drag = await hold(0);
    for (var i = 0; i < 10; i++) {
      await drag.moveBy(by / 10);
      await tester.pump(const Duration(milliseconds: 16));
    }
    await drag.up();
    await tester.pumpAndSettle();
    expect(popup, findsNothing);
    expect(at(0).dy, greaterThan(at(2).dy));

    await (await hold(1)).up();
    await tester.pumpAndSettle();
    expect(popup, findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
