import 'package:flutter/material.dart';
import 'package:voyager/features/gaia/companion/gaia_debug.dart';

/// The animation debug panel over the chat: for each of Gaia's own
/// animations under review, the new one or the one before it, changed live.
class GaiaAnimPanel extends StatelessWidget {
  const GaiaAnimPanel({super.key, required this.debug});

  final GaiaDebug debug;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface.withValues(alpha: 0.88),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: theme.colorScheme.outline.withValues(alpha: 0.35),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 6, 10),
        child: SizedBox(
          width: 310,
          child: DefaultTextStyle.merge(
            style: theme.textTheme.bodySmall,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Animation debug',
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      iconSize: 14,
                      tooltip: 'Close',
                      onPressed: () => debug.setAnimPanel(false),
                    ),
                  ],
                ),
                const Text('Side questions, / palette, dialogs, search and title menus'),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final motion in GaiaLiftMotion.values)
                      ChoiceChip(
                        label: Text(switch (motion) {
                          GaiaLiftMotion.lift => 'Lift',
                          GaiaLiftMotion.slide => 'Original',
                        }),
                        visualDensity: VisualDensity.compact,
                        selected: debug.liftMotion == motion,
                        onSelected: (_) => debug.setLiftMotion(motion),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(switch (debug.liftMotion) {
                  GaiaLiftMotion.lift =>
                    'Each at full size rises 24 px as it fades in, whole, '
                        'and sinks back fading out; the dock flush on the '
                        'composer; title menus drop 24 px instead. Frosted '
                        'ones fade their frosting too.',
                  GaiaLiftMotion.slide =>
                    'The dock and palette slide up out of the composer, '
                        "the palette's rows one by one, the dock 2 px above "
                        'and wider than its box; dialogs fade; search grows '
                        'out of its middle; title menus grow out of their '
                        'corner.',
                }, style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
