import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/layout/touch_target.dart';
import 'package:voyager/core/layout/window_size_class.dart';
import 'package:voyager/core/motion/motion.dart';
import 'package:voyager/core/platform/platform_info.dart';
import 'package:voyager/core/theme/voyager_spacing.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/widgets/contextual_popover.dart';
import 'package:voyager/core/widgets/date_selector_popover.dart';
import 'package:voyager/core/widgets/glass_button.dart';
import 'package:voyager/core/widgets/resizable_pane_divider.dart';
import 'package:voyager/core/widgets/selector_pill.dart';
import 'package:voyager/domain/models/workout_models.dart';
import 'package:voyager/features/workout/workout_actions.dart';
import 'package:voyager/features/workout/workout_day_column.dart';
import 'package:voyager/features/workout/workout_exercise_panel.dart';
import 'package:voyager/features/workout/workout_history.dart';
import 'package:voyager/features/workout/workout_session_controller.dart';

/// Which plan the planner is showing. Independent of which plan is *active*:
/// you can lay out a split while your weekly plan is still the one driving
/// today's workout, and only promote it when it's ready.
final workoutPlannerModeProvider = StateProvider<WorkoutPlanMode>(
  (ref) => WorkoutPlanMode.weekly,
);

class WorkoutPage extends ConsumerWidget {
  const WorkoutPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final plansAsync = ref.watch(workoutPlansProvider.settled);
    final exercisesAsync = ref.watch(exercisesProvider.settled);

    return plansAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('$e')),
      data: (plans) => exercisesAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('$e')),
        data: (exercises) => _Planner(plans: plans, exercises: exercises),
      ),
    );
  }
}

class _Planner extends ConsumerStatefulWidget {
  const _Planner({required this.plans, required this.exercises});

  final List<WorkoutPlan> plans;
  final List<Exercise> exercises;

  @override
  ConsumerState<_Planner> createState() => _PlannerState();
}

class _PlannerState extends ConsumerState<_Planner> {
  /// Null until the stored width arrives (or the divider is first dragged),
  /// which reads as [WorkoutLibraryLayout.defaultWidth].
  double? _libraryWidth;
  double? _dragStartWidth;
  var _dragging = false;

  Future<void> _persistLibraryWidth(double? width) async {
    final settingsRepo = ref.read(settingsRepositoryProvider);
    final settingsNotifier = ref.read(settingsProvider.notifier);
    final settings = await settingsRepo.getSettings();
    if (settings.workoutLibraryWidth == width) return;
    await settingsNotifier.saveSettings(
      width == null
          ? settings.copyWith(clearWorkoutLibraryWidth: true)
          : settings.copyWith(workoutLibraryWidth: width),
    );
  }

  void _resetLibraryWidth() {
    setState(() => _libraryWidth = null);
    unawaited(_persistLibraryWidth(null));
  }

  void _onDragStart(double storedWidth) {
    _dragStartWidth = storedWidth;
    setState(() => _dragging = true);
  }

  /// The rail is on the *right*, so dragging the divider left has to widen it
  /// — hence the subtraction. Clamped as it moves rather than after, so the
  /// divider stops dead at the bound instead of springing back.
  void _onDragUpdate(double totalDelta, double totalWidth) {
    final start = _dragStartWidth;
    if (start == null) return;
    setState(
      () => _libraryWidth = WorkoutLibraryLayout.clampWidth(
        start - totalDelta,
        totalWidth,
      ),
    );
  }

  void _onDragEnd(double totalWidth) {
    final width = _libraryWidth;
    _dragStartWidth = null;
    final settled = width == null
        ? null
        : WorkoutLibraryLayout.clampWidth(width, totalWidth);
    setState(() {
      _libraryWidth = settled;
      _dragging = false;
    });
    unawaited(_persistLibraryWidth(settled));
  }

  @override
  Widget build(BuildContext context) {
    final plans = widget.plans;
    final exercises = widget.exercises;
    final mode = ref.watch(workoutPlannerModeProvider);
    final weeklyPlan = plans
        .where((p) => p.mode == WorkoutPlanMode.weekly)
        .firstOrNull;
    final cyclePlan = plans
        .where((p) => p.mode == WorkoutPlanMode.cycle)
        .firstOrNull;
    final plan = mode == WorkoutPlanMode.weekly ? weeklyPlan : cyclePlan;
    if (plan == null || weeklyPlan == null || cyclePlan == null) {
      // Only reachable in the frame between seeding and the plan list
      // refreshing; a spinner is more honest than an empty board.
      return const Center(child: CircularProgressIndicator());
    }

    final settings = ref.watch(settingsProvider.settled).valueOrNull;
    final unit = settings?.weightUnit ?? WeightUnit.lb;
    // Adopted once, the first time settings resolve: after that the local
    // value is the live one, and re-reading would undo a drag in flight.
    _libraryWidth ??= settings?.workoutLibraryWidth;
    final weekStartsOnMonday = settings?.weekStartsOnMonday ?? true;
    final weeklyEntries =
        ref
            .watch(workoutPlanEntriesProvider(weeklyPlan.id).settled)
            .valueOrNull ??
        const <WorkoutPlanEntry>[];
    final cycleEntries =
        ref
            .watch(workoutPlanEntriesProvider(cyclePlan.id).settled)
            .valueOrNull ??
        const <WorkoutPlanEntry>[];
    final exercisesById = {for (final e in exercises) e.id: e};
    final compact = context.isCompactWidth;

    final board = VoyagerCrossfadeIndex(
      index: mode == WorkoutPlanMode.weekly ? 0 : 1,
      fadeIncoming: false,
      children: [
        _DayBoard(
          plan: weeklyPlan,
          entries: weeklyEntries,
          exercisesById: exercisesById,
          unit: unit,
          weekStartsOnMonday: weekStartsOnMonday,
        ),
        _DayBoard(
          plan: cyclePlan,
          entries: cycleEntries,
          exercisesById: exercisesById,
          unit: unit,
          weekStartsOnMonday: weekStartsOnMonday,
        ),
      ],
    );

    final toolbar = Padding(
      padding: const EdgeInsets.fromLTRB(
        VoyagerSpacing.lg,
        VoyagerSpacing.lg,
        VoyagerSpacing.lg,
        VoyagerSpacing.md,
      ),
      child: _PlannerToolbar(plan: plan),
    );

    if (compact) {
      // The board and the library take what the toolbar leaves, but never
      // less than [_compactBoardFloor]: at a large font the toolbar wraps to
      // five rows and left the board a strip, so below the floor the page
      // scrolls instead (BUG-732).
      return CustomScrollView(
        primary: false,
        slivers: [
          SliverToBoxAdapter(child: toolbar),
          SliverLayoutBuilder(
            builder: (context, constraints) => SliverToBoxAdapter(
              child: SizedBox(
                height: math.max(
                  _compactBoardFloor,
                  constraints.viewportMainAxisExtent -
                      constraints.precedingScrollExtent,
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    VoyagerSpacing.lg,
                    0,
                    VoyagerSpacing.lg,
                    VoyagerSpacing.lg,
                  ),
                  child: Column(
                    children: [
                      Expanded(child: board),
                      const SizedBox(height: VoyagerSpacing.md),
                      WorkoutExercisePanel(
                        axis: Axis.horizontal,
                        exercises: exercises,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        toolbar,
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: VoyagerSpacing.lg),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final totalWidth = constraints.maxWidth;
                final stored =
                    _libraryWidth ?? WorkoutLibraryLayout.defaultWidth;
                // Already bounded during a drag; re-clamping here would
                // fight the pointer on the frame it lands.
                final libraryWidth = _dragging
                    ? stored
                    : WorkoutLibraryLayout.clampWidth(stored, totalWidth);
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: board),
                    ResizablePaneDivider(
                      width: WorkoutLibraryLayout.dividerWidth,
                      showLine: false,
                      onDragStart: () => _onDragStart(libraryWidth),
                      onDragUpdate: (totalDelta) =>
                          _onDragUpdate(totalDelta, totalWidth),
                      onDragEnd: () => _onDragEnd(totalWidth),
                      onDoubleTapReset: _resetLibraryWidth,
                    ),
                    WorkoutExercisePanel(
                      axis: Axis.vertical,
                      exercises: exercises,
                      width: libraryWidth,
                    ),
                  ],
                );
              },
            ),
          ),
        ),
        const SizedBox(height: VoyagerSpacing.lg),
      ],
    );
  }
}

/// The least height a phone gives the board and the library under it.
const double _compactBoardFloor = 480;

class _PlannerToolbar extends ConsumerWidget {
  const _PlannerToolbar({required this.plan});

  final WorkoutPlan plan;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = VoyagerColors.of(context);
    final mode = ref.watch(workoutPlannerModeProvider);

    return Wrap(
      spacing: VoyagerSpacing.sm,
      runSpacing: VoyagerSpacing.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        // The mode toggle: one capsule, two halves, the active one filled.
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: theme.colorScheme.surface.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(VoyagerTheme.fieldRadius),
            border: Border.all(color: colors.hairline),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final option in WorkoutPlanMode.values) ...[
                if (option != WorkoutPlanMode.values.first)
                  const SizedBox(width: 3),
                SelectorPill(
                  label: option == WorkoutPlanMode.weekly ? 'Week' : 'Split',
                  isActive: mode == option,
                  fillWhenActive: true,
                  dense: true,
                  onTap: () =>
                      ref.read(workoutPlannerModeProvider.notifier).state =
                          option,
                ),
              ],
            ],
          ),
        ),
        _ActivePlanButton(plan: plan),
        if (plan.mode == WorkoutPlanMode.cycle) ...[
          _CycleLengthControl(plan: plan),
          _CycleAnchorControl(plan: plan),
        ],
        const AddExerciseButton(),
        const WorkoutHistoryButton(),
        _StartTodayButton(plan: plan),
      ],
    );
  }
}

/// Which plan is driving today's workout, and the press that promotes this one.
///
/// One button in both states rather than a button that turns into a chip, and
/// pinned to the wider of its two labels: the toolbar is a row of pills, and
/// having one of them change shape the instant it is pressed made the press
/// feel like it had landed on something else.
class _ActivePlanButton extends ConsumerWidget {
  const _ActivePlanButton({required this.plan});

  final WorkoutPlan plan;

  static const _activeLabel = 'Active plan';
  static const _inactiveLabel = 'Make active';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final active = plan.isActive;
    // Two offline devices can each activate a different plan, leaving both
    // flagged active after sync. Only a plan that is the *sole* active one is
    // locked, so pressing either resolves the tie.
    final plans =
        ref.watch(workoutPlansProvider.settled).valueOrNull ?? const [];
    final soleActive = active && plans.where((p) => p.isActive).length == 1;
    // What GlassButton gives a plain `label`. Restated here because holding
    // the width takes a `child`, and a child brings its own styling.
    final style = theme.textTheme.labelMedium?.copyWith(
      color: theme.colorScheme.onSurface.withValues(alpha: active ? 0.4 : 1),
      fontWeight: FontWeight.normal,
      letterSpacing: 0.2,
    );

    return GlassButton(
      dense: true,
      color: active ? theme.colorScheme.primary : null,
      tooltip: active
          ? 'This plan drives today\'s workout, the calendar and the '
                'analytics stat'
          : 'Use this plan for today\'s workout, the calendar and the '
                'analytics stat',
      onPressed: soleActive
          ? null
          : () => WorkoutActions(ref).setActivePlan(plan.id),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            active ? PhosphorIconsFill.circle : PhosphorIconsRegular.circle,
            size: 10,
            color: style?.color,
          ),
          const SizedBox(width: 6),
          // A Stack takes the size of its widest child, so the invisible twin
          // holds the slot open at whichever label is longer.
          Stack(
            alignment: Alignment.centerLeft,
            children: [
              Opacity(
                opacity: 0,
                child: Text(
                  active ? _inactiveLabel : _activeLabel,
                  style: style,
                ),
              ),
              Text(active ? _activeLabel : _inactiveLabel, style: style),
            ],
          ),
        ],
      ),
    );
  }
}

/// How many days one repetition of the split covers.
class _CycleLengthControl extends ConsumerStatefulWidget {
  const _CycleLengthControl({required this.plan});

  final WorkoutPlan plan;

  @override
  ConsumerState<_CycleLengthControl> createState() =>
      _CycleLengthControlState();
}

class _CycleLengthControlState extends ConsumerState<_CycleLengthControl> {
  /// The length the last tap asked for, until the plan catches up: a tap
  /// before the previous one's save lands counts from it, not from the plan
  /// both saw (BUG-734).
  int? _requested;

  @override
  void didUpdateWidget(_CycleLengthControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.plan.cycleLength == _requested) _requested = null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = VoyagerColors.of(context);
    final plan = widget.plan;
    final length = _requested ?? plan.cycleLength;

    Future<void> setLength(int next) async {
      final clamped = next.clamp(2, 14);
      if (clamped == length) return;
      setState(() => _requested = clamped);
      try {
        await WorkoutActions(
          ref,
        ).savePlan(plan.copyWith(cycleLength: clamped));
      } catch (_) {
        // Never saved: the plan won't catch up, so the control goes back to it.
        if (mounted) setState(() => _requested = null);
        rethrow;
      }
      // Entries parked on a day that no longer exists are left alone rather
      // than deleted: lengthening the cycle again brings them straight back.
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(VoyagerTheme.fieldRadius),
        border: Border.all(color: colors.hairline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            onPressed: () => setLength(length - 1),
            icon: const Icon(PhosphorIconsRegular.minus, size: 14),
            // A fingertip's 48 on a phone (BUG-735).
            visualDensity: isAndroid ? null : VisualDensity.compact,
            constraints: isAndroid
                ? kMinTouchTarget
                : const BoxConstraints(minWidth: 28, minHeight: 28),
            padding: EdgeInsets.zero,
            tooltip: 'Shorter cycle',
          ),
          Padding(
            // The count sat flush against both steppers, so the three read as
            // one undifferentiated blob and it was easy to press the wrong end.
            padding: const EdgeInsets.symmetric(horizontal: VoyagerSpacing.sm),
            child: Text('$length-day', style: theme.textTheme.labelMedium),
          ),
          IconButton(
            onPressed: () => setLength(length + 1),
            icon: const Icon(PhosphorIconsRegular.plus, size: 14),
            visualDensity: isAndroid ? null : VisualDensity.compact,
            constraints: isAndroid
                ? kMinTouchTarget
                : const BoxConstraints(minWidth: 28, minHeight: 28),
            padding: EdgeInsets.zero,
            tooltip: 'Longer cycle',
          ),
        ],
      ),
    );
  }
}

/// Which calendar date is Day 1. Without it a repeating split has no way to
/// know which of its days today is.
class _CycleAnchorControl extends ConsumerWidget {
  const _CycleAnchorControl({required this.plan});

  final WorkoutPlan plan;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final anchor = workoutCalendarDate(plan.cycleAnchor);
    return Builder(
      builder: (buttonContext) => GlassButton(
        dense: true,
        icon: const Icon(PhosphorIconsRegular.calendarBlank, size: 14),
        label: 'Day 1: ${anchor.month}/${anchor.day}',
        tooltip: 'The date the cycle starts counting from',
        onPressed: () async {
          final range = await showContextualPopover<DateTimeRange>(
            context: buttonContext,
            buttonContext: buttonContext,
            width: kDateSelectorPopoverSize.width,
            height: kDateSelectorPopoverSize.height,
            accentColor: Theme.of(buttonContext).colorScheme.primary,
            builder: (_) => DateSelectorPopover(
              initialStartDate: anchor,
              initialEndDate: anchor,
              singleDateMode: true,
              accentColor: Theme.of(buttonContext).colorScheme.primary,
            ),
          );
          if (range == null) return;
          final start = range.start;
          await WorkoutActions(
            ref,
          ).savePlan(plan.copyWith(cycleAnchor: workoutStoredDate(start)));
        },
      ),
    );
  }
}

/// Starts today's workout from whichever plan is active — not necessarily the
/// one on screen, which is why it reads the active plan rather than [plan].
class _StartTodayButton extends ConsumerWidget {
  const _StartTodayButton({required this.plan});

  final WorkoutPlan plan;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final live = ref.watch(
      workoutSessionControllerProvider.select((s) => s.isLive),
    );
    if (live) {
      return GlassButton(
        dense: true,
        icon: const Icon(PhosphorIconsFill.barbell, size: 15),
        label: 'Resume workout',
        color: Theme.of(context).colorScheme.primary,
        onPressed: () =>
            ref.read(workoutSessionControllerProvider.notifier).expand(),
      );
    }

    final active = ref.watch(activeWorkoutPlanProvider) ?? plan;
    final dayIndex = active.dayIndexForDate(ref.watch(todayProvider(0)));

    return GlassButton(
      dense: true,
      icon: const Icon(PhosphorIconsFill.play, size: 14),
      label: 'Start today',
      color: Theme.of(context).colorScheme.primary,
      onPressed: dayIndex == null
          ? null
          : () {
              // Resolved at the press, not at the last build: the button can
              // have been drawn before midnight.
              final now = DateTime.now();
              final pressedIndex = active.dayIndexForDate(now);
              if (pressedIndex == null) return;
              startWorkoutForDay(
                context,
                ref,
                plan: active,
                dayIndex: pressedIndex,
                date: now,
              );
            },
    );
  }
}

/// Shared entry point for every "start this workout" affordance. Reports the
/// empty-day case rather than silently doing nothing.
Future<void> startWorkoutForDay(
  BuildContext context,
  WidgetRef ref, {
  required WorkoutPlan plan,
  required int dayIndex,
  required DateTime date,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final bool started;
  try {
    started = await ref
        .read(workoutSessionControllerProvider.notifier)
        .startFromPlan(plan: plan, dayIndex: dayIndex, date: date);
  } catch (error) {
    debugPrint('[workout] start failed: $error');
    messenger?.showSnackBar(
      const SnackBar(content: Text('Couldn\'t start the workout')),
    );
    return;
  }
  if (started) return;
  messenger?.showSnackBar(
    const SnackBar(content: Text('Nothing is planned for that day yet')),
  );
}

/// The seven-column week, or the horizontally scrolling Day 1..N split.
class _DayBoard extends ConsumerWidget {
  const _DayBoard({
    required this.plan,
    required this.entries,
    required this.exercisesById,
    required this.unit,
    required this.weekStartsOnMonday,
  });

  final WorkoutPlan plan;
  final List<WorkoutPlanEntry> entries;
  final Map<String, Exercise> exercisesById;
  final WeightUnit unit;
  final bool weekStartsOnMonday;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final live = ref.watch(
      workoutSessionControllerProvider.select((s) => s.isLive),
    );
    final todayIndex = plan.dayIndexForDate(ref.watch(todayProvider(0)));

    Widget columnFor(int dayIndex, {bool fitContent = false}) {
      final dayEntries = [
        for (final entry in entries)
          if (entry.dayIndex == dayIndex) entry,
      ];
      return WorkoutDayColumn(
        planId: plan.id,
        dayIndex: dayIndex,
        title: _titleFor(dayIndex),
        subtitle: _subtitleFor(dayIndex, dayEntries.length),
        entries: dayEntries,
        exercisesById: exercisesById,
        unit: unit,
        isToday: plan.isActive && dayIndex == todayIndex,
        fitContent: fitContent,
        // Every start records today, whichever column it came from: doing
        // Friday's workout on a Wednesday is a Wednesday workout.
        onStart: dayEntries.isEmpty || live
            ? null
            : () => startWorkoutForDay(
                context,
                ref,
                plan: plan,
                dayIndex: dayIndex,
                date: DateTime.now(),
              ),
      );
    }

    // Seven columns in a phone's width are ~45 dp each, too narrow for a day
    // name or a card (BUG-722). Side by side at a readable width, a phone saw
    // two days at once, mostly empty "Rest" space, so a phone lists the days
    // down the page instead, each as tall as what's planned on it.
    Widget dayList(List<int> days) => ListView.separated(
      // Both boards are mounted while VoyagerCrossfadeIndex fades between
      // them; two primary lists would share one PrimaryScrollController.
      primary: false,
      padding: EdgeInsets.zero,
      itemCount: days.length,
      separatorBuilder: (_, _) => const SizedBox(height: VoyagerSpacing.xs),
      itemBuilder: (context, i) => columnFor(days[i], fitContent: true),
    );

    final compact = context.isCompactWidth;
    if (plan.mode == WorkoutPlanMode.weekly) {
      if (compact) return dayList(_weekOrder);
      return LayoutBuilder(
        builder: (context, constraints) {
          // A phone in landscape is wide enough for the exercise panel beside
          // the board, which then has as little room as portrait (BUG-791).
          final columnWidth =
              (constraints.maxWidth - VoyagerSpacing.sm * 6) / 7;
          if (columnWidth < _minWeekColumnWidth) return dayList(_weekOrder);
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final dayIndex in _weekOrder) ...[
                if (dayIndex != _weekOrder.first)
                  const SizedBox(width: VoyagerSpacing.sm),
                Expanded(child: columnFor(dayIndex)),
              ],
            ],
          );
        },
      );
    }

    final days = [for (var i = 0; i < plan.dayCount; i++) i];
    if (compact) return dayList(days);
    return ListView.separated(
      scrollDirection: Axis.horizontal,
      itemCount: days.length,
      separatorBuilder: (_, _) => const SizedBox(width: VoyagerSpacing.sm),
      itemBuilder: (context, i) =>
          SizedBox(width: 190, child: columnFor(days[i])),
    );
  }

  /// Room for a day's name beside its start button on a phone (48).
  static const _minWeekColumnWidth = 100.0;

  /// Stored day indices are 0 = Sunday. The visual order is the only thing
  /// `weekStartsOnMonday` changes, so flipping the setting never re-points an
  /// entry at a different weekday.
  List<int> get _weekOrder => weekStartsOnMonday
      ? const [1, 2, 3, 4, 5, 6, 0]
      : const [0, 1, 2, 3, 4, 5, 6];

  static const _weekdayNames = [
    'Sun',
    'Mon',
    'Tue',
    'Wed',
    'Thu',
    'Fri',
    'Sat',
  ];

  String _titleFor(int dayIndex) => plan.mode == WorkoutPlanMode.weekly
      ? _weekdayNames[dayIndex]
      : 'Day ${dayIndex + 1}';

  String? _subtitleFor(int dayIndex, int count) =>
      count == 0 ? null : '$count exercise${count == 1 ? '' : 's'}';
}
