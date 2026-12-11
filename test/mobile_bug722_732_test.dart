// Mobile fix pass BUG-722 to BUG-732 (OnePlus 12R audit M17): Workout on a
// phone — the week board, a plan card's menu by touch, the target editor and
// the exercise picker over the keyboard, the library strip's scrolling, the
// live workout's header, island and panel, the rest's end in the background,
// set rows in history and the detail view, Back in history, and the planner
// at a large font.

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/reminders/reminder_engine.dart';
import 'package:voyager/core/reminders/reminder_os_notifier.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/utils/ids.dart';
import 'package:voyager/data/database/app_database.dart';
import 'package:voyager/data/remote/in_memory_sync.dart';
import 'package:voyager/data/repositories/drift_repositories.dart';
import 'package:voyager/domain/models/workout_models.dart';
import 'package:voyager/features/workout/active_workout_view.dart';
import 'package:voyager/features/workout/exercise_detail_view.dart';
import 'package:voyager/features/workout/workout_day_column.dart';
import 'package:voyager/features/workout/workout_exercise_panel.dart';
import 'package:voyager/features/workout/workout_exercise_picker.dart';
import 'package:voyager/features/workout/workout_history.dart';
import 'package:voyager/features/workout/workout_island.dart';
import 'package:voyager/features/workout/workout_overlay.dart';
import 'package:voyager/features/workout/workout_page.dart';
import 'package:voyager/features/workout/workout_session_controller.dart';
import 'package:voyager/features/workout/workout_target_editor.dart';

import 'fakes/fake_weather_api_client.dart';
import 'narrow_window_harness.dart' show loadRealFonts;

final android = TargetPlatformVariant.only(TargetPlatform.android);

/// The OnePlus 12R in portrait.
const _phone = Size(361, 794);

Future<void> _phoneView(
  WidgetTester tester, {
  double textScale = 1,
  double keyboard = 0,
}) async {
  await loadRealFonts(tester);
  tester.view.physicalSize = _phone;
  tester.view.devicePixelRatio = 1.0;
  tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

Future<void> _settle(WidgetTester tester, {int frames = 12}) async {
  for (var i = 0; i < frames; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 80));
  }
}

class _RecordingOs extends NoopReminderOsNotifier {
  final calls = <String>[];
  DateTime? restEnd;

  @override
  Future<void> scheduleRestEnd(DateTime at) async {
    calls.add('schedule');
    restEnd = at;
  }

  @override
  Future<void> cancelRestEnd() async => calls.add('cancel');
}

final _bench = Exercise(
  id: 'bench',
  name: 'Bench Press',
  targetSets: 3,
  targetReps: 8,
  targetWeightKg: 60,
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

/// Bench Press planned on Tuesday and on Day 1, five more movements in the
/// library, and one finished session.
Future<(ProviderContainer, DriftWorkoutRepository)> _container(
  WidgetTester tester, {
  _RecordingOs? os,
}) async {
  final db = AppDatabase.inMemory();
  addTearDown(db.close);
  final repo = DriftWorkoutRepository(db);
  final container = ProviderContainer(
    overrides: [
      databaseProvider.overrideWithValue(db),
      syncRepositoryProvider.overrideWithValue(InMemorySyncRepository()),
      weatherApiClientProvider.overrideWithValue(FakeWeatherApiClient()),
      if (os != null) reminderOsNotifierProvider.overrideWithValue(os),
    ],
  );
  addTearDown(container.dispose);
  await tester.runAsync(() async {
    final now = utcNow();
    await repo.ensureSeeded();
    await repo.upsertExercise(_bench);
    for (var i = 1; i <= 5; i++) {
      await repo.upsertExercise(
        Exercise(
          id: 'lib$i',
          name: 'Library $i',
          sortOrder: i,
          createdAt: now,
          updatedAt: now,
        ),
      );
    }
    final plans = await repo.listPlans();
    final weekly = plans.firstWhere((p) => p.mode == WorkoutPlanMode.weekly);
    final cycle = plans.firstWhere((p) => p.mode == WorkoutPlanMode.cycle);
    await repo.setActivePlan(weekly.id);
    for (final (id, planId, day) in [
      ('tue', weekly.id, 2),
      ('day1', cycle.id, 0),
    ]) {
      await repo.upsertPlanEntry(
        WorkoutPlanEntry(
          id: id,
          planId: planId,
          dayIndex: day,
          exerciseId: 'bench',
          createdAt: now,
          updatedAt: now,
        ),
      );
    }
    final started = DateTime.utc(2026, 12, 8, 18);
    await repo.createSessionWithLogs(
      WorkoutSession(
        id: 'past',
        date: workoutStoredDate(DateTime(2026, 12, 8)),
        startedAt: started,
        endedAt: started,
        createdAt: started,
        updatedAt: started,
      ),
      [
        for (var i = 0; i < 3; i++)
          WorkoutSetLog(
            id: 'set$i',
            sessionId: 'past',
            exerciseId: 'bench',
            exerciseOrder: 0,
            setIndex: i,
            weightKg: 60,
            reps: 8,
            plannedWeightKg: 60,
            plannedReps: 8,
            createdAt: started,
            updatedAt: started,
          ),
      ],
    );
  });
  return (container, repo);
}

Future<void> _pump(
  WidgetTester tester,
  ProviderContainer container,
  Widget home,
) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(theme: VoyagerTheme.dark(), home: home),
    ),
  );
  await _settle(tester);
}

/// A page with one button that runs [open].
Widget _opener(void Function(BuildContext context) open) => Scaffold(
  body: Builder(
    builder: (context) => Center(
      child: ElevatedButton(
        onPressed: () => open(context),
        child: const Text('open'),
      ),
    ),
  ),
);

Future<void> _startWorkout(WidgetTester tester, ProviderContainer c) async {
  await tester.runAsync(() async {
    final plan = (await c.read(
      workoutPlansProvider.future,
    )).firstWhere((p) => p.mode == WorkoutPlanMode.weekly);
    c.read(workoutSessionControllerProvider.notifier);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await c
        .read(workoutSessionControllerProvider.notifier)
        .startFromPlan(plan: plan, dayIndex: 2, date: DateTime.now());
  });
}

Future<List<WorkoutPlanEntry>> _weeklyEntries(
  DriftWorkoutRepository repo,
) async {
  final plans = await repo.listPlans();
  return repo.listPlanEntries(
    plans.firstWhere((p) => p.mode == WorkoutPlanMode.weekly).id,
  );
}

Finder _planCard() => find.descendant(
  of: find.byType(WorkoutDayColumn),
  matching: find.text('Bench Press'),
);

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  testWidgets('BUG-722: on a phone the week is a list of days down the page', (
    tester,
  ) async {
    await _phoneView(tester);
    final (c, _) = await _container(tester);
    await _pump(tester, c, const Scaffold(body: WorkoutPage()));

    expect(tester.takeException(), isNull);
    final column = find.byType(WorkoutDayColumn).first;
    expect(tester.getSize(column).width, greaterThan(300));
    expect(find.text('Mon'), findsOneWidget);
    expect(find.text('Tue'), findsOneWidget);
    // A day with nothing planned is one line, so several fit on screen.
    expect(
      tester.getRect(find.text('Tue')).top,
      greaterThan(tester.getRect(find.text('Mon')).bottom),
    );
    expect(tester.getSize(column).height, lessThan(80));
    final card = tester.renderObject<RenderParagraph>(_planCard());
    expect(card.didExceedMaxLines, isFalse);
  });

  testWidgets('on a phone, Week and Split boards mounted together share no '
      'scroll controller', (tester) async {
    await _phoneView(tester);
    final (c, _) = await _container(tester);
    await _pump(tester, c, const Scaffold(body: WorkoutPage()));

    await tester.tap(find.text('Split'));
    await _settle(tester);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Week'));
    await _settle(tester);
    expect(tester.takeException(), isNull);
    // A second list on the route's controller makes its `position` throw
    // "ScrollController attached to multiple scroll views".
    final primary = PrimaryScrollController.maybeOf(
      tester.element(find.byType(WorkoutPage)),
    );
    expect(primary?.positions.length ?? 0, lessThan(2));
  });

  testWidgets('BUG-723: a long press on a plan card opens its menu, whose '
      'Remove from day removes it', (tester) async {
    await _phoneView(tester);
    final (c, repo) = await _container(tester);
    await _pump(tester, c, const Scaffold(body: WorkoutPage()));

    await tester.longPress(_planCard());
    await _settle(tester, frames: 4);
    expect(find.text('Edit sets and drops'), findsOneWidget);
    await tester.tap(find.text('Remove from day'));
    await _settle(tester);

    final entries = await tester.runAsync(() => _weeklyEntries(repo));
    expect(entries!.where((e) => e.id == 'tue'), isEmpty);
  }, variant: android);

  testWidgets('BUG-724: the target editor scrolls above the keyboard and '
      'Save is reachable', (tester) async {
    await _phoneView(tester, keyboard: 330);
    final (c, _) = await _container(tester);
    ExerciseTarget? result;
    await _pump(
      tester,
      c,
      _opener((context) async {
        result = await showExerciseTargetEditor(
          context,
          exercise: _bench,
          unit: WeightUnit.lb,
        );
      }),
    );
    await tester.tap(find.text('open'));
    await _settle(tester);

    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Save'));
    await _settle(tester, frames: 2);
    expect(tester.getRect(find.text('Save')).bottom, lessThan(794 - 330));
    await tester.tap(find.text('Save'));
    await _settle(tester);
    expect(result?.sets, 3);
  }, variant: android);

  testWidgets('BUG-725: a sideways swipe on a library card scrolls the strip; '
      'an upward one still drops it on a day', (tester) async {
    await _phoneView(tester);
    final (c, repo) = await _container(tester);
    await _pump(tester, c, const Scaffold(body: WorkoutPage()));

    final chip = find.byType(ExerciseChip).first;
    final id = tester.widget<ExerciseChip>(chip).exercise.id;
    Future<int> placed() async {
      final entries = await tester.runAsync(() => _weeklyEntries(repo));
      return entries!.where((e) => e.exerciseId == id).length;
    }

    final before = await placed();
    final gesture = await tester.startGesture(tester.getCenter(chip));
    await gesture.moveBy(const Offset(0, -30));
    await tester.pump();
    await gesture.moveTo(tester.getCenter(find.byType(WorkoutDayColumn).first));
    await tester.pump();
    await gesture.up();
    await _settle(tester);
    expect(await placed(), before + 1);

    final strip = find
        .ancestor(of: chip, matching: find.byType(Scrollable))
        .first;
    await tester.drag(chip, const Offset(-150, 0));
    await _settle(tester, frames: 4);
    expect(
      tester.state<ScrollableState>(strip).position.pixels,
      greaterThan(50),
    );
  });

  testWidgets('BUG-726: the rest countdown stays whole in a phone-width '
      'header', (tester) async {
    await _phoneView(tester);
    final (c, _) = await _container(tester);
    await _startWorkout(tester, c);
    await _pump(
      tester,
      c,
      const Scaffold(
        body: Center(child: SizedBox(width: 329, child: ActiveWorkoutView())),
      ),
    );
    c.read(workoutSessionControllerProvider.notifier).startRest(15);
    await tester.pump();

    final rest = find.textContaining('Rest 0:1');
    expect(rest, findsOneWidget);
    expect(
      tester.renderObject<RenderParagraph>(rest).didExceedMaxLines,
      isFalse,
    );
    c.read(workoutSessionControllerProvider.notifier).cancelRest();
    await tester.pump();
  });

  testWidgets('BUG-727: a rest running as the app goes to the background '
      'rings at its end, taken back as the app returns', (tester) async {
    await _phoneView(tester);
    final os = _RecordingOs();
    final (c, _) = await _container(tester, os: os);
    await _startWorkout(tester, c);
    await _pump(
      tester,
      c,
      const Scaffold(body: Stack(children: [WorkoutOverlay()])),
    );
    final binding = tester.binding;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

    // No rest: nothing to ring.
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    expect(os.calls, isEmpty);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    os.calls.clear();

    c.read(workoutSessionControllerProvider.notifier).startRest(60);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(os.calls, ['schedule']);
    expect(os.restEnd, c.read(workoutSessionControllerProvider).restEndsAt);

    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(os.calls, ['schedule', 'cancel']);
    c.read(workoutSessionControllerProvider.notifier).cancelRest();
    await tester.pump();
  });

  testWidgets('BUG-728: the exercise picker sits above the keyboard', (
    tester,
  ) async {
    await _phoneView(tester, keyboard: 380);
    final (c, _) = await _container(tester);
    await _pump(tester, c, _opener((context) => showExercisePicker(context)));
    await tester.tap(find.text('open'));
    await _settle(tester);

    expect(tester.takeException(), isNull);
    const keyboardTop = 794.0 - 380;
    final rows = find.byType(ListTile).evaluate().where((e) {
      final box = e.renderObject! as RenderBox;
      return box.localToGlobal(Offset(0, box.size.height)).dy <= keyboardTop;
    });
    expect(rows.length, greaterThanOrEqualTo(3));
  }, variant: android);

  testWidgets('BUG-729: on a phone the island leaves the inbox bell clear, '
      'and the expanded panel stops above the bottom bar', (tester) async {
    await _phoneView(tester);
    final (c, _) = await _container(tester);
    await _startWorkout(tester, c);
    await _pump(
      tester,
      c,
      const Scaffold(body: Stack(children: [WorkoutOverlay()])),
    );
    // A rest widens the island.
    c.read(workoutSessionControllerProvider.notifier).startRest(60);
    await tester.pump();
    expect(
      tester.getRect(find.byType(InkWell).first).right,
      lessThanOrEqualTo(361 - 68 - 8),
    );

    c.read(workoutSessionControllerProvider.notifier).expand();
    await _settle(tester, frames: 20);
    expect(
      tester.getRect(find.byType(ActiveWorkoutView)).bottom,
      lessThanOrEqualTo(794 - 56 - 8),
    );
    c.read(workoutSessionControllerProvider.notifier).cancelRest();
    await tester.pump();
  });

  testWidgets('BUG-761: at font size 2.0 the island is no taller than at '
      '1.3', (tester) async {
    await _phoneView(tester);
    final (c, _) = await _container(tester);
    await _startWorkout(tester, c);
    Future<double> islandHeight(double textScale) async {
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      await _pump(
        tester,
        c,
        const Scaffold(body: Stack(children: [WorkoutOverlay()])),
      );
      return tester.getSize(find.byType(WorkoutIsland)).height;
    }

    // Capped as the status strip's other boxes are: at 2.0 it grew to about
    // 60 dp, over the Workout toolbar's first row.
    expect(await islandHeight(2), await islandHeight(1.3));
  });

  testWidgets('BUG-730: a history session fits a phone, its title on one '
      'line', (tester) async {
    await _phoneView(tester);
    final (c, _) = await _container(tester);
    await _pump(tester, c, _opener((context) => openWorkoutHistory(context)));
    await tester.tap(find.text('open'));
    await _settle(tester);
    await tester.tap(find.text('Tue, Dec 8, 2026'));
    await _settle(tester);

    expect(find.text('Set 3'), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.text('Workout')).height, lessThan(40));
  }, variant: android);

  testWidgets('BUG-730: the detail view\'s set rows fit a phone', (
    tester,
  ) async {
    await _phoneView(tester);
    final (c, _) = await _container(tester);
    await _pump(
      tester,
      c,
      _opener((context) => openExerciseDetailView(context, _bench)),
    );
    await tester.tap(find.text('open'));
    await _settle(tester);

    expect(find.text('Set 3'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: android);

  testWidgets('BUG-731: Back from a history session returns to the list', (
    tester,
  ) async {
    await _phoneView(tester);
    final (c, _) = await _container(tester);
    await _pump(tester, c, _opener((context) => openWorkoutHistory(context)));
    await tester.tap(find.text('open'));
    await _settle(tester);
    await tester.tap(find.text('Tue, Dec 8, 2026'));
    await _settle(tester);
    expect(find.text('Set 1'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(find.text('Set 1'), findsNothing);
    expect(find.text('Tue, Dec 8, 2026'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(find.text('Tue, Dec 8, 2026'), findsNothing);
  }, variant: android);

  testWidgets('BUG-732: at font size 2.0 the planner scrolls and the board '
      'keeps its height', (tester) async {
    await _phoneView(tester, textScale: 2);
    final (c, _) = await _container(tester);
    c.read(workoutPlannerModeProvider.notifier).state = WorkoutPlanMode.cycle;
    // The height the shell leaves the page: the status strip above it and the
    // bottom bar below take ~150 dp of the phone's 794.
    await _pump(
      tester,
      c,
      const Scaffold(
        body: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(height: 640, child: WorkoutPage()),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(
      tester
          .getSize(
            find
                .ancestor(
                  of: find.byType(WorkoutDayColumn).first,
                  matching: find.byType(ListView),
                )
                .first,
          )
          .height,
      greaterThan(250),
    );
  });
}
