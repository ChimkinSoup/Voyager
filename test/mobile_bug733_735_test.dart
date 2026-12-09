// Mobile fix pass BUG-733 to BUG-735 (OnePlus 12R audit M17): the calendar's
// workout icon in a phone's month cell, fast taps on the split's cycle length,
// and the planner's small buttons. The Photos half of the pass (BUG-736 to
// BUG-743) is in photo_series_page_test.dart, beside its harness.

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/data/database/app_database.dart';
import 'package:voyager/data/remote/in_memory_sync.dart';
import 'package:voyager/data/repositories/drift_repositories.dart';
import 'package:voyager/domain/models/workout_models.dart';
import 'package:voyager/features/calendar/calendar_day_grid.dart';
import 'package:voyager/features/workout/workout_page.dart';

import 'fakes/fake_weather_api_client.dart';
import 'narrow_window_harness.dart' show loadRealFonts;

final android = TargetPlatformVariant.only(TargetPlatform.android);

/// The OnePlus 12R in portrait.
const _phone = Size(361, 794);

Future<void> _phoneView(WidgetTester tester) async {
  await loadRealFonts(tester);
  tester.view.physicalSize = _phone;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

Future<void> _settle(WidgetTester tester, {int frames = 12}) async {
  for (var i = 0; i < frames; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 80));
  }
}

/// The seeded plans, the split shown.
Future<(ProviderContainer, DriftWorkoutRepository)> _container(
  WidgetTester tester,
) async {
  final db = AppDatabase.inMemory();
  addTearDown(db.close);
  final repo = DriftWorkoutRepository(db);
  final container = ProviderContainer(
    overrides: [
      databaseProvider.overrideWithValue(db),
      syncRepositoryProvider.overrideWithValue(InMemorySyncRepository()),
      weatherApiClientProvider.overrideWithValue(FakeWeatherApiClient()),
    ],
  );
  addTearDown(container.dispose);
  await tester.runAsync(repo.ensureSeeded);
  container.read(workoutPlannerModeProvider.notifier).state =
      WorkoutPlanMode.cycle;
  return (container, repo);
}

Future<void> _pumpPlanner(WidgetTester tester, ProviderContainer c) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        theme: VoyagerTheme.dark(),
        home: const Scaffold(body: WorkoutPage()),
      ),
    ),
  );
  await _settle(tester);
}

Future<int> _cycleLength(DriftWorkoutRepository repo) async =>
    (await repo.listPlans())
        .firstWhere((p) => p.mode == WorkoutPlanMode.cycle)
        .cycleLength;

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  testWidgets("BUG-733: a workout's icon fits beside today's number in a "
      "phone's month cell", (tester) async {
    await loadRealFonts(tester);
    final today = DateTime.now();
    await tester.pumpWidget(
      MaterialApp(
        theme: VoyagerTheme.dark(),
        home: Center(
          // A 361 dp phone's cell less its margins, border and padding.
          child: SizedBox(
            key: const ValueKey('cell'),
            width: 35,
            child: CalendarDayNumber(
              date: today,
              month: today,
              fontSize: 15,
              atStart: true,
              leading: const CalendarWorkoutIcon(fontSize: 15),
            ),
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    final cell = tester.getRect(find.byKey(const ValueKey('cell')));
    final number = tester.getRect(find.text('${today.day}'));
    expect(number.right, lessThanOrEqualTo(cell.right));
    expect(find.byType(Icon), findsOneWidget);
  });

  testWidgets("BUG-734: taps on the cycle length's + faster than its saves "
      'each count', (tester) async {
    await _phoneView(tester);
    final (c, repo) = await _container(tester);
    await _pumpPlanner(tester, c);
    final before = (await tester.runAsync(() => _cycleLength(repo)))!;

    final plus = find.byTooltip('Longer cycle');
    for (var i = 0; i < 3; i++) {
      await tester.tap(plus);
      await tester.pump();
    }
    expect(find.text('${before + 3}-day'), findsOneWidget);
    await _settle(tester);

    expect(await tester.runAsync(() => _cycleLength(repo)), before + 3);
    expect(find.text('${before + 3}-day'), findsOneWidget);
  });

  testWidgets("BUG-735: the cycle length's steppers and a day's play button "
      'are 48 dp on a phone', (tester) async {
    await _phoneView(tester);
    final (c, _) = await _container(tester);
    await tester.runAsync(() async {
      final repo = c.read(workoutRepositoryProvider);
      final cycle = (await repo.listPlans()).firstWhere(
        (p) => p.mode == WorkoutPlanMode.cycle,
      );
      await repo.setActivePlan(cycle.id);
      // A day with something on it has a play button.
      final now = DateTime.now().toUtc();
      await repo.upsertPlanEntry(
        WorkoutPlanEntry(
          id: 'day1',
          planId: cycle.id,
          dayIndex: 0,
          exerciseId: (await repo.listExercises()).first.id,
          createdAt: now,
          updatedAt: now,
        ),
      );
    });
    c.invalidate(workoutPlansProvider);
    await _pumpPlanner(tester, c);

    expect(tester.takeException(), isNull);
    for (final tooltip in [
      'Shorter cycle',
      'Longer cycle',
      'Start this workout',
    ]) {
      final size = tester.getSize(find.byTooltip(tooltip).first);
      expect(size.width, greaterThanOrEqualTo(48), reason: tooltip);
      expect(size.height, greaterThanOrEqualTo(48), reason: tooltip);
    }
  }, variant: android);
}
