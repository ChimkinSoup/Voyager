import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/constants/workout_constants.dart';
import 'package:voyager/core/theme/voyager_list_item_surface.dart';
import 'package:voyager/core/theme/voyager_spacing.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/widgets/confirm_dialog.dart';
import 'package:voyager/core/widgets/glass_button.dart';
import 'package:voyager/core/widgets/voyager_text_field.dart';
import 'package:voyager/domain/models/workout_models.dart';
import 'package:voyager/features/workout/exercise_detail_view.dart';
import 'package:voyager/features/workout/workout_exercise_picker.dart';
import 'package:voyager/features/workout/workout_island.dart';
import 'package:voyager/features/workout/workout_session_controller.dart';
import 'package:voyager/features/workout/workout_units.dart';
import 'package:voyager/features/workout/workout_wheel_pair.dart';

/// Height below which the panel's body switches the wheels from five visible
/// rows to three — the body's natural height with five-row wheels and a
/// single-segment set, measured in the real fonts.
const double _roomyWheelsMinHeight = 722;

/// Every completed set of [exerciseId] from the last finished session that
/// had any, one list per placement in planned order — see
/// [lastPerformedSets].
final _lastTimeSetsProvider = Provider.autoDispose
    .family<List<List<WorkoutSetLog>>, String>((ref, exerciseId) {
      final logs = ref
          .watch(exerciseSetLogsProvider(exerciseId).settled)
          .valueOrNull;
      final sessions = ref.watch(workoutSessionsProvider.settled).valueOrNull;
      if (logs == null || sessions == null) return const [];
      return lastPerformedSets(logs, sessions);
    });

/// Last time's sets for the placement of [set]: the nth placement of a
/// movement today matches its nth placement then, or the last one when it was
/// placed fewer times.
List<WorkoutSetLog> _lastTimeForPlacement(
  List<List<WorkoutSetLog>> placements,
  List<WorkoutSetLog> logs,
  WorkoutSetLog set,
) {
  if (placements.isEmpty) return const [];
  final earlier = {
    for (final l in logs)
      if (l.exerciseId == set.exerciseId && l.exerciseOrder < set.exerciseOrder)
        l.exerciseOrder,
  };
  return placements[math.min(earlier.length, placements.length - 1)];
}

/// What was lifted last time in the same position as the set at [position]
/// of its exercise — the last set when there were fewer then — or null when
/// the movement has no finished history.
WorkoutSetLog? _lastTimeFor(List<WorkoutSetLog> lastTime, int position) {
  if (lastTime.isEmpty || position < 0) return null;
  return lastTime[position.clamp(0, lastTime.length - 1)];
}

String _formatLastTime(WorkoutSetLog set, WeightUnit unit) =>
    '${unit.formatKilograms(set.weightKg)} × ${set.reps}'
    '${set.hasDrops ? ' ↓' : ''}';

/// The expanded live workout: two wheels, the set list for the current
/// movement, and the controls to log it.
class ActiveWorkoutView extends ConsumerWidget {
  const ActiveWorkoutView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(workoutSessionControllerProvider);
    final controller = ref.read(workoutSessionControllerProvider.notifier);
    final settings = ref.watch(settingsProvider.settled).valueOrNull;
    final unit = settings?.weightUnit ?? WeightUnit.lb;
    final theme = Theme.of(context);

    final set = state.currentSet;
    final exercise = state.currentExercise;
    final lastTime = set == null
        ? const <WorkoutSetLog>[]
        : _lastTimeForPlacement(
            ref.watch(_lastTimeSetsProvider(set.exerciseId)),
            state.logs,
            set,
          );
    final lastForCurrent = set == null
        ? null
        : _lastTimeFor(
            lastTime,
            state.currentExerciseSets.indexWhere((s) => s.id == set.id),
          );

    return Material(
      color: theme.colorScheme.surface,
      borderRadius: const BorderRadius.vertical(bottom: Radius.circular(24)),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        bottom: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _Header(state: state, controller: controller),
            if (set == null || exercise == null)
              Padding(
                padding: const EdgeInsets.all(VoyagerSpacing.xl),
                child: Column(
                  children: [
                    const Text(
                      'Every set is done — finish when you are ready.',
                    ),
                    const SizedBox(height: VoyagerSpacing.md),
                    _AddExerciseButton(controller: controller),
                  ],
                ),
              )
            else
              // Never scrolls: the whole set has to be in view mid-lift. When
              // the window is too short, the wheels drop to three rows first,
              // and whatever still doesn't fit is scaled down to the space.
              Flexible(
                child: LayoutBuilder(
                  builder: (context, constraints) => FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.topCenter,
                    child: SizedBox(
                      width: constraints.maxWidth,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(
                          VoyagerSpacing.xl,
                          0,
                          VoyagerSpacing.xl,
                          VoyagerSpacing.xl,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _CurrentExerciseTitle(
                              exercise: exercise,
                              state: state,
                            ),
                            const SizedBox(height: VoyagerSpacing.md),
                            WorkoutWheelPair(
                              key: ValueKey('${set.id}-${state.segmentIndex}'),
                              weightKg:
                                  state.currentSegment?.weightKg ??
                                  set.weightKg,
                              reps: state.currentSegment?.reps ?? set.reps,
                              unit: unit,
                              visibleItems:
                                  constraints.maxHeight < _roomyWheelsMinHeight
                                  ? 3
                                  : 5,
                              deviatesFromPlan: set.deviatesFromPlanIn(unit),
                              onInteraction: controller.cancelRest,
                              onWeightChanged: (kg) =>
                                  controller.updateCurrentSet(weightKg: kg),
                              onRepsChanged: (reps) =>
                                  controller.updateCurrentSet(reps: reps),
                            ),
                            if (set.deviatesFromPlanIn(unit))
                              Padding(
                                padding: const EdgeInsets.only(
                                  top: VoyagerSpacing.xs,
                                ),
                                child: Text(
                                  'Planned '
                                  '${unit.formatKilogramsWithUnit(set.plannedWeightKg)}'
                                  ' × ${set.plannedReps}'
                                  '${set.plannedDropSegments.isEmpty ? '' : ' + drops'}'
                                  ' — just for today',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: theme.colorScheme.primary,
                                  ),
                                ),
                              ),
                            if (lastForCurrent != null)
                              Padding(
                                padding: const EdgeInsets.only(
                                  top: VoyagerSpacing.xs,
                                ),
                                child: Text(
                                  'Last ${_formatLastTime(lastForCurrent, unit)}',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: theme.colorScheme.onSurface
                                        .withValues(alpha: 0.55),
                                  ),
                                ),
                              ),
                            const SizedBox(height: VoyagerSpacing.md),
                            _DropSegmentsPanel(
                              set: set,
                              unit: unit,
                              segmentIndex: state.segmentIndex,
                              controller: controller,
                            ),
                            const SizedBox(height: VoyagerSpacing.lg),
                            _SetCountField(
                              key: ValueKey(set.exerciseOrder),
                              count: state.currentExerciseSets.length,
                              onChanged: controller.setCurrentExerciseSetCount,
                            ),
                            const SizedBox(height: VoyagerSpacing.lg),
                            _SetRow(
                              state: state,
                              unit: unit,
                              controller: controller,
                              lastTime: lastTime,
                            ),
                            TextButton.icon(
                              onPressed:
                                  state.currentExerciseSets.every(
                                    (s) => s.completed,
                                  )
                                  ? null
                                  : () => controller.skipExercise(
                                      set.exerciseOrder,
                                    ),
                              icon: const Icon(
                                PhosphorIconsRegular.skipForward,
                                size: 14,
                              ),
                              label: const Text('Skip exercise'),
                            ),
                            const SizedBox(height: VoyagerSpacing.sm),
                            GlassButton(
                              icon: const Icon(
                                PhosphorIconsFill.check,
                                size: 16,
                              ),
                              label: 'Complete set',
                              color: theme.colorScheme.primary,
                              // A done set is reached only on purpose, to
                              // correct it; completing it again does nothing.
                              onPressed: set.completed
                                  ? null
                                  : controller.completeCurrentSet,
                            ),
                            const SizedBox(height: VoyagerSpacing.lg),
                            _ExerciseStrip(
                              state: state,
                              controller: controller,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.state, required this.controller});

  final ActiveWorkoutState state;
  final WorkoutSessionController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        VoyagerSpacing.lg,
        VoyagerSpacing.md,
        VoyagerSpacing.sm,
        VoyagerSpacing.sm,
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: controller.collapse,
            icon: const Icon(PhosphorIconsRegular.caretUp, size: 20),
            tooltip: 'Minimise to the island',
          ),
          Expanded(child: _HeaderStatus(state: state)),
          GlassButton(
            label: 'Finish',
            dense: true,
            color: theme.colorScheme.primary,
            onPressed: () => _finish(context),
          ),
          const SizedBox(width: VoyagerSpacing.xs),
          IconButton(
            onPressed: () => _discard(context),
            icon: const Icon(PhosphorIconsRegular.trash, size: 18),
            tooltip: 'Discard workout',
          ),
        ],
      ),
    );
  }

  Future<void> _finish(BuildContext context) async {
    final remaining = state.logs.length - state.completedCount;
    if (remaining > 0) {
      final confirmed = await showConfirmDialog(
        context,
        title: 'Finish with $remaining set${remaining == 1 ? '' : 's'} left?',
        message:
            'Unfinished sets stay unfinished — they will not count toward '
            'your volume.',
        confirmLabel: 'Finish',
      );
      if (!confirmed) return;
    }
    await controller.finish();
  }

  Future<void> _discard(BuildContext context) async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Discard this workout?',
      message:
          'Everything logged in this session is removed, and the day will not '
          'be marked as worked out.',
    );
    if (!confirmed) return;
    await controller.discard();
  }
}

/// "3 of 10 sets done", and while a rest runs its countdown beside it: this
/// is where the next set is dialled in, and the rest showed only on the
/// collapsed island (BUG-202). Turning a wheel still ends the rest, and the
/// countdown going is the sign that it did.
class _HeaderStatus extends StatefulWidget {
  const _HeaderStatus({required this.state});

  final ActiveWorkoutState state;

  @override
  State<_HeaderStatus> createState() => _HeaderStatusState();
}

class _HeaderStatusState extends State<_HeaderStatus> {
  /// A once-a-second timer, only while resting, rather than a ticker: the
  /// text changes once a second and nothing here animates.
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _syncTick();
  }

  @override
  void didUpdateWidget(covariant _HeaderStatus oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncTick();
  }

  void _syncTick() {
    if (widget.state.restEndsAt == null) {
      _tick?.cancel();
      _tick = null;
    } else {
      _tick ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final state = widget.state;
    final endsAt = state.restEndsAt;
    final remaining = endsAt?.difference(DateTime.now());
    final style = theme.textTheme.labelLarge?.copyWith(
      color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
    );
    final done = Text(
      '${state.completedCount} of ${state.logs.length} sets done',
      textAlign: TextAlign.center,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    if (remaining == null || remaining <= Duration.zero) return done;
    // The countdown takes a line of its own where the two don't fit side by
    // side: a phone's header cut it to "…" (BUG-726).
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: VoyagerSpacing.md,
      children: [
        done,
        Text(
          'Rest ${formatRestRemaining(remaining)}',
          maxLines: 1,
          style: style?.copyWith(
            color: theme.colorScheme.primary,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

/// The movement being lifted. Tapping it opens the same zoomed analytics page
/// a card in the planner does — "tap an exercise, get its history" holds
/// everywhere, including mid-set.
class _CurrentExerciseTitle extends StatelessWidget {
  const _CurrentExerciseTitle({required this.exercise, required this.state});

  final Exercise exercise;
  final ActiveWorkoutState state;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sets = state.currentExerciseSets;
    final position = sets.indexWhere((s) => s.id == state.currentSet?.id) + 1;

    return Builder(
      builder: (titleContext) => InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => openExerciseDetailView(titleContext, exercise),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: VoyagerSpacing.sm,
            vertical: VoyagerSpacing.xs,
          ),
          child: Column(
            children: [
              Text(
                exercise.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineSmall,
              ),
              Text(
                'Set $position of ${sets.length}',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Sets is the one number that stays typed — the spec is explicit, and it is
/// the value you either know exactly or don't touch at all.
class _SetCountField extends StatefulWidget {
  const _SetCountField({
    super.key,
    required this.count,
    required this.onChanged,
  });

  final int count;
  final ValueChanged<int> onChanged;

  @override
  State<_SetCountField> createState() => _SetCountFieldState();
}

class _SetCountFieldState extends State<_SetCountField> {
  late final TextEditingController _controller = TextEditingController(
    text: '${widget.count}',
  );

  @override
  void didUpdateWidget(covariant _SetCountField oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Only reflect an external change (a set added, or a shrink refused
    // because a set was already logged) — never overwrite what is being typed.
    if (widget.count != oldWidget.count &&
        _controller.text != '${widget.count}') {
      _controller.text = '${widget.count}';
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final value = int.tryParse(_controller.text.trim());
    if (value == null || value < 1) {
      _controller.text = '${widget.count}';
      return;
    }
    widget.onChanged(value);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text('Sets', style: theme.textTheme.labelLarge),
        const SizedBox(width: VoyagerSpacing.md),
        SizedBox(
          width: 76,
          child: VoyagerTextField(
            controller: _controller,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            onSubmitted: (_) => _submit(),
          ),
        ),
        const SizedBox(width: VoyagerSpacing.sm),
        IconButton(
          onPressed: _submit,
          icon: const Icon(PhosphorIconsRegular.check, size: 16),
          tooltip: 'Apply set count',
          visualDensity: VisualDensity.compact,
        ),
      ],
    );
  }
}

/// One chip per set of the current exercise. Completed sets show what was
/// actually lifted, so glancing down answers "what did I just do?".
class _SetRow extends StatelessWidget {
  const _SetRow({
    required this.state,
    required this.unit,
    required this.controller,
    required this.lastTime,
  });

  final ActiveWorkoutState state;
  final WeightUnit unit;
  final WorkoutSessionController controller;

  /// Last session's sets of this movement, for the hint on sets still to do.
  final List<WorkoutSetLog> lastTime;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = VoyagerColors.of(context);
    final accent = theme.colorScheme.primary;
    final currentId = state.currentSet?.id;

    return Wrap(
      spacing: VoyagerSpacing.sm,
      runSpacing: VoyagerSpacing.sm,
      alignment: WrapAlignment.center,
      children: [
        for (final (index, set) in state.currentExerciseSets.indexed)
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => set.completed
                ? controller.uncompleteSet(set.id)
                : controller.focusSet(set.id),
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: VoyagerSpacing.md,
                vertical: VoyagerSpacing.sm,
              ),
              decoration: BoxDecoration(
                color: set.completed
                    ? accent.withValues(alpha: 0.16)
                    : theme.colorScheme.surfaceContainerHighest.withValues(
                        alpha: 0.5,
                      ),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  // Same focus outline sidebar rows and calendar bars use for
                  // "this is the one you're on", carried at 1.5px so it still
                  // outweighs the hairline on the sets either side.
                  color: set.id == currentId
                      ? VoyagerListItemSurface.focusBorderColor(context)
                      : colors.hairline,
                  width: set.id == currentId ? 1.5 : 1,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    set.completed
                        ? PhosphorIconsFill.checkCircle
                        : PhosphorIconsRegular.circle,
                    size: 14,
                    color: set.completed
                        ? accent
                        : theme.colorScheme.onSurface.withValues(alpha: 0.4),
                  ),
                  const SizedBox(width: VoyagerSpacing.xs),
                  Text(
                    set.completed
                        ? '${unit.formatKilograms(set.weightKg)} × ${set.reps}'
                              '${set.hasDrops ? ' ↓' : ''}'
                        : 'Set ${index + 1}${set.hasDrops ? ' ↓' : ''}',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: set.deviatesFromPlanIn(unit) && set.completed
                          ? accent
                          : theme.colorScheme.onSurface,
                    ),
                  ),
                  if (!set.completed && _lastTimeFor(lastTime, index) != null)
                    Text(
                      ' · last ${_formatLastTime(_lastTimeFor(lastTime, index)!, unit)}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurface.withValues(
                          alpha: 0.55,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// Top + drops for the focused set. One complete control still covers the
/// whole chain; wheels edit whichever segment is selected here.
class _DropSegmentsPanel extends StatelessWidget {
  const _DropSegmentsPanel({
    required this.set,
    required this.unit,
    required this.segmentIndex,
    required this.controller,
  });

  final WorkoutSetLog set;
  final WeightUnit unit;
  final int segmentIndex;
  final WorkoutSessionController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final segments = set.allSegments;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < segments.length; i++)
          InkWell(
            onTap: () => controller.focusSegment(i),
            borderRadius: BorderRadius.circular(8),
            child: Container(
              margin: const EdgeInsets.only(bottom: VoyagerSpacing.xs),
              padding: const EdgeInsets.symmetric(
                horizontal: VoyagerSpacing.sm,
                vertical: VoyagerSpacing.xs,
              ),
              decoration: BoxDecoration(
                color: segmentIndex == i
                    ? accent.withValues(alpha: 0.12)
                    : null,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: segmentIndex == i ? accent : Colors.transparent,
                ),
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: 56,
                    child: Text(
                      i == 0 ? 'Top' : 'Drop $i',
                      style: theme.textTheme.labelMedium,
                    ),
                  ),
                  Expanded(
                    child: Text(
                      '${unit.formatKilogramsWithUnit(segments[i].weightKg)}'
                      ' × ${segments[i].reps}',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                  if (i > 0)
                    IconButton(
                      onPressed: () =>
                          controller.removeDropFromCurrentSet(i - 1),
                      icon: const Icon(PhosphorIconsRegular.x, size: 14),
                      tooltip: 'Remove drop',
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: set.dropSegments.length >= kMaxDropsPerSet
                ? null
                : () => controller.addDropToCurrentSet(unit),
            icon: const Icon(PhosphorIconsRegular.caretDown, size: 14),
            label: const Text('Add drop'),
          ),
        ),
      ],
    );
  }
}

/// Jump between this session's movements, drag one to reorder them, or add
/// one that wasn't planned. Reordering and adding change today only.
class _ExerciseStrip extends StatelessWidget {
  const _ExerciseStrip({required this.state, required this.controller});

  final ActiveWorkoutState state;
  final WorkoutSessionController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = VoyagerColors.of(context);
    final currentOrder = state.currentSet?.exerciseOrder;
    final placements = state.sessionExercises;

    return SizedBox(
      height: 36,
      child: ReorderableListView(
        scrollDirection: Axis.horizontal,
        // A press is a jump, so a drag has to be held for first.
        buildDefaultDragHandles: false,
        onReorderItem: controller.moveExercise,
        footer: _AddExerciseButton(controller: controller),
        children: [
          for (final (index, (:order, :exercise)) in placements.indexed)
            ReorderableDelayedDragStartListener(
              key: ValueKey(order),
              index: index,
              child: Padding(
                padding: const EdgeInsets.only(right: VoyagerSpacing.sm),
                child: InkWell(
                  borderRadius: BorderRadius.circular(VoyagerTheme.fieldRadius),
                  onTap: () {
                    // Land on the first set of that exercise still to be done,
                    // falling back to its first set once it's all logged.
                    final sets = state.logs.where(
                      (l) => l.exerciseOrder == order,
                    );
                    if (sets.isEmpty) return;
                    final target = sets.firstWhere(
                      (l) => !l.completed,
                      orElse: () => sets.first,
                    );
                    controller.focusSet(target.id);
                  },
                  child: Tooltip(
                    message: 'Hold and drag to reorder',
                    waitDuration: const Duration(milliseconds: 800),
                    child: Container(
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(
                        horizontal: VoyagerSpacing.md,
                      ),
                      decoration: BoxDecoration(
                        color: order == currentOrder
                            ? theme.colorScheme.primary.withValues(alpha: 0.14)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(
                          VoyagerTheme.fieldRadius,
                        ),
                        border: Border.all(
                          color: order == currentOrder
                              ? theme.colorScheme.primary.withValues(alpha: 0.6)
                              : colors.hairline,
                        ),
                      ),
                      // Capped, or one long name filled the strip and
                      // pushed the rest out of reach (BUG-205).
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 200),
                        child: Text(
                          exercise.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Adds a movement from the library to today's session only.
class _AddExerciseButton extends StatelessWidget {
  const _AddExerciseButton({required this.controller});

  final WorkoutSessionController controller;

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      onPressed: () async {
        final exercise = await showExercisePicker(context);
        if (exercise != null) await controller.addExercise(exercise);
      },
      icon: const Icon(PhosphorIconsRegular.plus, size: 14),
      label: const Text('Exercise'),
    );
  }
}
