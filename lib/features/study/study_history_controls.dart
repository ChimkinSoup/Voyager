import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

/// The back/forward pair a session shows in its header, next to the counter.
/// A null callback greys its button out, which is how a session says it has
/// nothing left in that direction — the keys ([StudyKeyboardShortcuts]) go
/// dead at exactly the same moment.
class StudyHistoryControls extends StatelessWidget {
  const StudyHistoryControls({super.key, this.onUndo, this.onRedo});

  final VoidCallback? onUndo;
  final VoidCallback? onRedo;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          onPressed: onUndo,
          tooltip: 'Previous card (U)',
          icon: const Icon(PhosphorIconsRegular.arrowUUpLeft),
        ),
        IconButton(
          onPressed: onRedo,
          tooltip: 'Redo (R)',
          icon: const Icon(PhosphorIconsRegular.arrowUUpRight),
        ),
      ],
    );
  }
}

/// A session's top row: close on the left, [title] centred, [actions] on the
/// right. Narrower than one row needs, the title goes under the buttons,
/// scaled down if it has to be: in one row it overflowed a phone and pushed
/// the history buttons off-screen, leaving no touch route to undo a grade
/// (BUG-677).
class StudySessionHeader extends StatelessWidget {
  const StudySessionHeader({
    super.key,
    required this.onClose,
    required this.title,
    required this.actions,
  });

  final VoidCallback onClose;
  final Widget title;

  /// The three buttons on the right.
  final List<Widget> actions;

  /// Below this the row can't hold a counter between the buttons.
  static const _oneRowWidth = 600.0;

  @override
  Widget build(BuildContext context) {
    final close = IconButton(
      onPressed: onClose,
      icon: const Icon(PhosphorIconsRegular.x),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= _oneRowWidth) {
          return Row(
            children: [
              close,
              // Balances the three buttons on the right, so the title stays
              // centred.
              const SizedBox(width: 96),
              const Spacer(),
              title,
              const Spacer(),
              ...actions,
            ],
          );
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(children: [close, const Spacer(), ...actions]),
            FittedBox(fit: BoxFit.scaleDown, child: title),
          ],
        );
      },
    );
  }
}
