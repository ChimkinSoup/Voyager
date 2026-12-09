import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:voyager/core/theme/palette_color.dart';
import 'package:voyager/core/theme/voyager_spacing.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/widgets/context_menu.dart';
import 'package:voyager/core/soft_delete/soft_delete_toast.dart';
import 'package:voyager/core/widgets/confirm_dialog.dart';
import 'package:voyager/core/widgets/glass_button.dart';
import 'package:voyager/domain/models/workout_models.dart';
import 'package:voyager/features/workout/exercise_detail_view.dart';
import 'package:voyager/features/workout/workout_actions.dart';
import 'package:voyager/features/workout/workout_name_modal.dart';

/// What a drag from the library carries. Wrapped in a type of its own so a
/// day column can tell "a new exercise from the panel" apart from "an entry
/// being moved off another day" without inspecting payload shape.
class ExerciseDragData {
  const ExerciseDragData(this.exercise);

  final Exercise exercise;
}

/// Bounds on the library rail's draggable width, in the shape the journal's
/// [JournalEntryListLayout] uses.
///
/// The cap exists so the rail can't be dragged wide enough to squeeze the
/// board: seven weekday columns stop being readable long before they run out
/// of pixels.
class WorkoutLibraryLayout {
  WorkoutLibraryLayout._();

  static const dividerWidth = 12.0;
  static const defaultWidth = 208.0;
  static const minWidth = 150.0;
  static const maxWidth = 400.0;

  /// What the day board needs to still be a board. At the app's minimum
  /// window this plus [minWidth] and the divider is what fits.
  static const minBoardWidth = 360.0;

  static double _maxAllowed(double totalWidth) =>
      (totalWidth - minBoardWidth - dividerWidth).clamp(minWidth, maxWidth);

  /// A hard bound, applied during the drag as well as after it, so the divider
  /// stops at the edge rather than stretching past and snapping back.
  static double clampWidth(double width, double totalWidth) =>
      width.clamp(minWidth, _maxAllowed(totalWidth));
}

/// The persistent library. Vertical rail on desktop, horizontal strip on a
/// phone — the same cards either way, since what matters is that they are
/// always reachable while a day is in view.
class WorkoutExercisePanel extends ConsumerWidget {
  const WorkoutExercisePanel({
    super.key,
    required this.axis,
    required this.exercises,
    this.width,
  });

  final Axis axis;
  final List<Exercise> exercises;

  /// Rail width when [axis] is vertical. Null takes
  /// [WorkoutLibraryLayout.defaultWidth]; the horizontal strip ignores it and
  /// fills the row it sits in.
  final double? width;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = VoyagerColors.of(context);
    final horizontal = axis == Axis.horizontal;

    final header = Row(
      children: [
        Expanded(
          child: Text(
            'Exercises',
            style: theme.textTheme.labelLarge?.copyWith(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
            ),
          ),
        ),
        IconButton(
          onPressed: () => _createExercise(context, ref),
          icon: const Icon(PhosphorIconsRegular.plus, size: 18),
          tooltip: 'Add exercise',
          visualDensity: VisualDensity.compact,
        ),
      ],
    );

    final cards = [
      for (final exercise in exercises)
        Padding(
          padding: horizontal
              ? const EdgeInsets.only(right: VoyagerSpacing.sm)
              : const EdgeInsets.only(bottom: VoyagerSpacing.sm),
          child: _DraggableExerciseCard(
            exercise: exercise,
            // A phone's strip scrolls sideways, and a card picked up by any
            // swipe that started on it left only the gaps to scroll from
            // (BUG-725). Toward the board is up, so only that lifts it.
            dragAffinity: horizontal ? Axis.vertical : null,
          ),
        ),
    ];

    return Container(
      width: horizontal ? null : (width ?? WorkoutLibraryLayout.defaultWidth),
      padding: const EdgeInsets.all(VoyagerSpacing.md),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: colors.hairline),
      ),
      child: horizontal
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                header,
                const SizedBox(height: VoyagerSpacing.sm),
                SizedBox(
                  height: 64,
                  child: exercises.isEmpty
                      ? const _EmptyLibraryHint()
                      : ListView(
                          scrollDirection: Axis.horizontal,
                          children: cards,
                        ),
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                header,
                const SizedBox(height: VoyagerSpacing.sm),
                Expanded(
                  child: exercises.isEmpty
                      ? const _EmptyLibraryHint()
                      : ListView(children: cards),
                ),
              ],
            ),
    );
  }

  Future<void> _createExercise(BuildContext context, WidgetRef ref) async {
    final name = await showWorkoutNameModal(
      context,
      title: 'New exercise',
      hintText: 'Bench Press',
    );
    if (name == null) return;
    await WorkoutActions(ref).createExercise(name);
  }
}

class _EmptyLibraryHint extends StatelessWidget {
  const _EmptyLibraryHint();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Text(
        'No exercises yet',
        textAlign: TextAlign.center,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
        ),
      ),
    );
  }
}

class _DraggableExerciseCard extends ConsumerWidget {
  const _DraggableExerciseCard({required this.exercise, this.dragAffinity});

  final Exercise exercise;

  /// The [Draggable.affinity]: null lifts the card on any movement.
  final Axis? dragAffinity;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final card = ExerciseChip(exercise: exercise);
    return ContextMenuRegion(
      items: [
        ContextMenuItem(
          label: 'Rename',
          icon: PhosphorIconsRegular.pencilSimple,
          onTap: () => _rename(context, ref),
        ),
        ContextMenuItem(
          label: 'Delete',
          icon: PhosphorIconsRegular.trash,
          isDestructive: true,
          onTap: () => _delete(context, ref),
        ),
      ],
      child: Builder(
        builder: (cardContext) => Draggable<ExerciseDragData>(
          data: ExerciseDragData(exercise),
          affinity: dragAffinity,
          dragAnchorStrategy: pointerDragAnchorStrategy,
          feedback: _DragFeedback(label: exercise.name),
          childWhenDragging: Opacity(opacity: 0.35, child: card),
          child: GestureDetector(
            onTap: () => openExerciseDetailView(cardContext, exercise),
            child: card,
          ),
        ),
      ),
    );
  }

  Future<void> _rename(BuildContext context, WidgetRef ref) async {
    final name = await showWorkoutNameModal(
      context,
      title: 'Rename exercise',
      initialValue: exercise.name,
    );
    if (name == null) return;
    await WorkoutActions(ref).saveExercise(exercise.copyWith(name: name));
  }

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    // Captured before the confirm: the delete unmounts this card, and the toast
    // offering the undo has to outlive it.
    final container = ProviderScope.containerOf(context, listen: false);
    final overlay = Overlay.of(context, rootOverlay: true);

    final confirmed = await showConfirmDialog(
      context,
      title: 'Delete ${exercise.name}?',
      message:
          'It will be removed from every planned day. Sets you have already '
          'logged are kept, so its history stays intact.',
    );
    if (!confirmed) return;

    late final ExerciseDeletion deletion;
    await softDeleteWithUndo(
      overlay: overlay,
      message: deletedMessage(exercise.name, fallback: 'exercise'),
      delete: () async =>
          deletion = await softDeleteExercise(container, exercise.id),
      restore: () => restoreExercise(container, deletion),
    );
  }
}

/// The library's card face — also used as the drag feedback so the thing
/// under the pointer is the thing you picked up.
class ExerciseChip extends StatelessWidget {
  const ExerciseChip({super.key, required this.exercise});

  final Exercise exercise;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = VoyagerColors.of(context);
    final tint = exercise.colorValue == null
        ? theme.colorScheme.primary
        : paletteColor(exercise.colorValue!, context);

    return Container(
      constraints: const BoxConstraints(minWidth: 120),
      padding: const EdgeInsets.symmetric(
        horizontal: VoyagerSpacing.md,
        vertical: VoyagerSpacing.sm + 2,
      ),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.55,
        ),
        borderRadius: BorderRadius.circular(VoyagerTheme.fieldRadius),
        border: Border.all(color: colors.hairline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 3,
            height: 18,
            decoration: BoxDecoration(
              color: tint,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: VoyagerSpacing.sm),
          Flexible(
            child: Text(
              exercise.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium,
            ),
          ),
        ],
      ),
    );
  }
}

class _DragFeedback extends StatelessWidget {
  const _DragFeedback({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = VoyagerColors.of(context);
    // Offset from the pointer so the card isn't hidden under the finger on a
    // touch screen; pointerDragAnchorStrategy puts the origin at the pointer.
    return Transform.translate(
      offset: const Offset(-60, -22),
      child: Material(
        color: Colors.transparent,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: VoyagerSpacing.md,
            vertical: VoyagerSpacing.sm,
          ),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: theme.colorScheme.primary.withValues(alpha: 0.6),
            ),
            boxShadow: colors.surfaceShadow(blurRadius: 18),
          ),
          child: Text(label, style: theme.textTheme.bodyMedium),
        ),
      ),
    );
  }
}

/// Button that opens the "add exercise" flow from outside the panel.
class AddExerciseButton extends ConsumerWidget {
  const AddExerciseButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return GlassButton(
      dense: true,
      icon: const Icon(PhosphorIconsRegular.plus, size: 16),
      label: 'Exercise',
      onPressed: () async {
        final name = await showWorkoutNameModal(
          context,
          title: 'New exercise',
          hintText: 'Bench Press',
        );
        if (name == null) return;
        await WorkoutActions(ref).createExercise(name);
      },
    );
  }
}
