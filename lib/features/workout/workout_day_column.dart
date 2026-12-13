import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:voyager/core/layout/touch_target.dart';
import 'package:voyager/core/motion/motion.dart';
import 'package:voyager/core/platform/platform_info.dart';
import 'package:voyager/core/theme/voyager_spacing.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/widgets/context_menu.dart';
import 'package:voyager/domain/models/workout_models.dart';
import 'package:voyager/features/workout/exercise_detail_view.dart';
import 'package:voyager/features/workout/workout_actions.dart';
import 'package:voyager/features/workout/workout_prescription_editor.dart';
import 'package:voyager/features/workout/workout_target_editor.dart';
import 'package:voyager/features/workout/workout_exercise_panel.dart';
import 'package:voyager/features/workout/workout_units.dart';

/// An entry being dragged off one day toward another.
class PlanEntryDragData {
  const PlanEntryDragData(this.entry);

  final WorkoutPlanEntry entry;
}

/// One day slot of a plan: a drop target with the exercises planned on it.
///
/// Used unchanged by both planner modes — the week grid lays seven of these
/// out in a row, the split timeline scrolls N of them horizontally. Only the
/// header text differs, which is why it comes in as a parameter rather than
/// being derived here.
class WorkoutDayColumn extends ConsumerStatefulWidget {
  const WorkoutDayColumn({
    super.key,
    required this.planId,
    required this.dayIndex,
    required this.title,
    this.subtitle,
    required this.entries,
    required this.exercisesById,
    required this.unit,
    this.isToday = false,
    this.onStart,
    this.fitContent = false,
  });

  final String planId;
  final int dayIndex;
  final String title;
  final String? subtitle;

  /// Entries on this day, already ordered.
  final List<WorkoutPlanEntry> entries;

  final Map<String, Exercise> exercisesById;
  final WeightUnit unit;
  final bool isToday;

  /// Null when this day can't be started right now (nothing planned, or a
  /// workout is already live).
  final VoidCallback? onStart;

  /// As tall as its cards, for a phone's list of days, instead of filling a
  /// column's height: a rest day is then one line with "Rest" beside its name.
  final bool fitContent;

  @override
  ConsumerState<WorkoutDayColumn> createState() => _WorkoutDayColumnState();
}

class _WorkoutDayColumnState extends ConsumerState<WorkoutDayColumn> {
  var _hovering = false;

  /// On the day's last card, to tell a drop below it from one in a gap.
  final _lastCardKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = VoyagerColors.of(context);
    final accent = theme.colorScheme.primary;

    return DragTarget<Object>(
      onWillAcceptWithDetails: (details) {
        final data = details.data;
        return data is ExerciseDragData || data is PlanEntryDragData;
      },
      onAcceptWithDetails: (details) => _accept(details.data, details.offset),
      onMove: (_) {
        if (!_hovering) setState(() => _hovering = true);
      },
      onLeave: (_) {
        if (_hovering) setState(() => _hovering = false);
      },
      builder: (context, candidate, rejected) {
        final active = _hovering && candidate.isNotEmpty;
        return AnimatedContainer(
          duration: VoyagerMotion.reduced(context)
              ? Duration.zero
              : const Duration(milliseconds: 160),
          curve: VoyagerSpring.snappyCurve,
          padding: const EdgeInsets.all(VoyagerSpacing.sm),
          decoration: BoxDecoration(
            color: active
                ? accent.withValues(alpha: 0.10)
                : theme.colorScheme.surface.withValues(alpha: 0.32),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: active
                  ? accent.withValues(alpha: 0.75)
                  : widget.isToday
                  ? accent.withValues(alpha: 0.4)
                  : colors.hairline,
              width: active ? 1.5 : 1,
            ),
          ),
          child: widget.fitContent
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _header(
                      theme,
                      accent,
                      emptyHint: active || widget.entries.isEmpty
                          ? _EmptyDayHint(active: active)
                          : null,
                    ),
                    for (var i = 0; i < widget.entries.length; i++) ...[
                      SizedBox(
                        height: i == 0 ? VoyagerSpacing.sm : VoyagerSpacing.xs,
                      ),
                      KeyedSubtree(
                        key: i == widget.entries.length - 1
                            ? _lastCardKey
                            : null,
                        child: _dropAbove(
                          widget.entries[i],
                          accent,
                          _PlanEntryCard(
                            entry: widget.entries[i],
                            exercise: widget
                                .exercisesById[widget.entries[i].exerciseId],
                            unit: widget.unit,
                          ),
                        ),
                      ),
                    ],
                    // Room to drop below the last card while a drag is over
                    // the day: the card padding alone is too thin to hit, and
                    // a card from this day only goes last from down here.
                    if (active && widget.entries.isNotEmpty)
                      const SizedBox(height: 48),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _header(theme, accent),
                    const SizedBox(height: VoyagerSpacing.sm),
                    Expanded(
                      child: widget.entries.isEmpty
                          ? _EmptyDayHint(active: active)
                          : ListView.separated(
                              padding: EdgeInsets.zero,
                              itemCount: widget.entries.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: VoyagerSpacing.xs),
                              itemBuilder: (context, i) => KeyedSubtree(
                                key: i == widget.entries.length - 1
                                    ? _lastCardKey
                                    : null,
                                child: _dropAbove(
                                  widget.entries[i],
                                  accent,
                                  _PlanEntryCard(
                                    entry: widget.entries[i],
                                    exercise:
                                        widget.exercisesById[widget
                                            .entries[i]
                                            .exerciseId],
                                    unit: widget.unit,
                                  ),
                                ),
                              ),
                            ),
                    ),
                  ],
                ),
        );
      },
    );
  }

  Widget _header(ThemeData theme, Color accent, {Widget? emptyHint}) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: widget.isToday
                      ? themedLabelInk(theme, accent)
                      : theme.colorScheme.onSurface.withValues(alpha: 0.85),
                  fontWeight: widget.isToday
                      ? FontWeight.w700
                      : FontWeight.w600,
                ),
              ),
              if (widget.subtitle != null)
                Text(
                  widget.subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
                  ),
                ),
            ],
          ),
        ),
        ?emptyHint,
        if (widget.onStart != null)
          IconButton(
            onPressed: widget.onStart,
            icon: const Icon(PhosphorIconsFill.play, size: 15),
            color: accent,
            tooltip: 'Start this workout',
            // A fingertip's 48 on a phone (BUG-735).
            visualDensity: isAndroid ? null : VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: isAndroid
                ? kMinTouchTarget
                : const BoxConstraints(minWidth: 28, minHeight: 28),
          ),
      ],
    );
  }

  /// A placed card dropped on [entry]'s card goes just above it, which is how
  /// a day is put in order (BUG-203); dropped below the day's last card it
  /// goes last (see [_accept]). A card dropped on itself is taken here too,
  /// and stays put, rather than falling through to the day.
  Widget _dropAbove(WorkoutPlanEntry entry, Color accent, Widget card) {
    return DragTarget<PlanEntryDragData>(
      onAcceptWithDetails: (details) {
        setState(() => _hovering = false);
        WorkoutActions(
          ref,
        ).movePlanEntryBefore(entry: details.data.entry, before: entry);
      },
      builder: (context, candidate, rejected) {
        final marked = candidate.any((data) => data?.entry.id != entry.id);
        return DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(
                color: marked ? accent : Colors.transparent,
                width: 2,
              ),
            ),
          ),
          child: card,
        );
      },
    );
  }

  /// A card from this day let go anywhere but on a card or below the last
  /// one — a gap between cards, the header — is a drag given up, and stays
  /// put. From another day it goes last wherever it lands.
  Future<void> _accept(Object data, Offset at) async {
    setState(() => _hovering = false);
    final actions = WorkoutActions(ref);
    if (data is PlanEntryDragData &&
        data.entry.dayIndex == widget.dayIndex &&
        !_isBelowLastCard(at)) {
      return;
    }
    if (data is ExerciseDragData) {
      await actions.addExerciseToDay(
        planId: widget.planId,
        dayIndex: widget.dayIndex,
        exerciseId: data.exercise.id,
      );
    } else if (data is PlanEntryDragData) {
      await actions.movePlanEntry(entry: data.entry, dayIndex: widget.dayIndex);
    }
  }

  /// [at] is the pointer (the feedback is anchored on it), in global
  /// coordinates.
  bool _isBelowLastCard(Offset at) {
    final box = _lastCardKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached) return true;
    return at.dy > box.localToGlobal(Offset(0, box.size.height)).dy;
  }
}

class _EmptyDayHint extends StatelessWidget {
  const _EmptyDayHint({required this.active});

  final bool active;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Text(
        active ? 'Drop here' : 'Rest',
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurface.withValues(
            alpha: active ? 0.8 : 0.32,
          ),
        ),
      ),
    );
  }
}

class _PlanEntryCard extends ConsumerWidget {
  const _PlanEntryCard({
    required this.entry,
    required this.exercise,
    required this.unit,
  });

  final WorkoutPlanEntry entry;

  /// Null if the exercise was deleted out from under the entry on another
  /// device before its tombstone arrived.
  final Exercise? exercise;
  final WeightUnit unit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final resolved = exercise;
    if (resolved == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final colors = VoyagerColors.of(context);

    final card = Container(
      padding: const EdgeInsets.symmetric(
        horizontal: VoyagerSpacing.sm,
        vertical: VoyagerSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            resolved.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            exerciseSummaryLine(resolved, unit),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
            ),
          ),
        ],
      ),
    );

    return ContextMenuRegion(
      itemsBuilder: () => [
        ContextMenuItem(
          label: 'Edit target everywhere',
          icon: PhosphorIconsRegular.slidersHorizontal,
          onTap: () => _edit(context, ref, resolved),
        ),
        ContextMenuItem(
          label: 'Edit sets and drops',
          icon: PhosphorIconsRegular.listNumbers,
          onTap: () => _editCustom(context, ref, resolved),
        ),
        ContextMenuItem(
          label: 'Remove from day',
          icon: PhosphorIconsRegular.trash,
          isDestructive: true,
          onTap: () => WorkoutActions(ref).deletePlanEntry(entry.id),
        ),
      ],
      child: Builder(
        builder: (cardContext) => Draggable<PlanEntryDragData>(
          data: PlanEntryDragData(entry),
          dragAnchorStrategy: pointerDragAnchorStrategy,
          feedback: _EntryDragFeedback(label: resolved.name),
          childWhenDragging: Opacity(opacity: 0.3, child: card),
          child: GestureDetector(
            onTap: () => openExerciseDetailView(cardContext, resolved),
            child: GestureDetector(
              // A mouse's long press edits the target. A finger's is the
              // menu's, the only touch route to "Edit sets and drops" and
              // "Remove from day" (BUG-723).
              supportedDevices: const {PointerDeviceKind.mouse},
              onLongPress: () => _edit(cardContext, ref, resolved),
              child: card,
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _edit(
    BuildContext context,
    WidgetRef ref,
    Exercise resolved,
  ) async {
    final result = await showExerciseTargetEditor(
      context,
      exercise: resolved,
      unit: unit,
    );
    if (result == null) return;
    await WorkoutActions(ref).saveExerciseTarget(
      resolved,
      sets: result.sets,
      reps: result.reps,
      weightKg: result.weightKg,
    );
  }

  Future<void> _editCustom(
    BuildContext context,
    WidgetRef ref,
    Exercise resolved,
  ) => editExercisePrescription(context, ref, resolved, unit);
}

/// One line describing what a movement is prescribed at, for the cards that
/// only have room for one.
String exerciseSummaryLine(Exercise exercise, WeightUnit unit) {
  if (exercise.isCustomPrescription) {
    final n = exercise.setPrescriptions.length;
    final hasDrops = exercise.setPrescriptions.any((p) => p.hasDrops);
    return hasDrops ? '$n sets (drops)' : '$n sets';
  }
  return '${exercise.targetSets} × ${exercise.targetReps}'
      '${exercise.targetWeightKg > 0 ? ' · ${unit.formatKilogramsWithUnit(exercise.targetWeightKg)}' : ''}';
}

class _EntryDragFeedback extends StatelessWidget {
  const _EntryDragFeedback({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = VoyagerColors.of(context);
    return Transform.translate(
      offset: const Offset(-56, -18),
      child: Material(
        color: Colors.transparent,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: VoyagerSpacing.md,
            vertical: VoyagerSpacing.sm,
          ),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: theme.colorScheme.primary.withValues(alpha: 0.6),
            ),
            boxShadow: colors.surfaceShadow(blurRadius: 16),
          ),
          child: Text(label, style: theme.textTheme.bodySmall),
        ),
      ),
    );
  }
}
