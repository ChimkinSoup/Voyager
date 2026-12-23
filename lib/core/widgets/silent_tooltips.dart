import 'package:flutter/material.dart';

/// Tooltips below this never show, but still name their control for a screen
/// reader: `TooltipVisibility(visible: false)` took that label away too
/// (BUG-802).
///
/// Needs an [Overlay] above it, as any visible [Tooltip] does.
class SilentTooltips extends StatelessWidget {
  const SilentTooltips({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return TooltipVisibility(
      visible: true,
      child: TooltipTheme(
        data: Theme.of(context).tooltipTheme.copyWith(
          waitDuration: const Duration(days: 1),
          triggerMode: TooltipTriggerMode.manual,
          // A tooltip with a wait of its own, or one entered straight from a
          // tooltip that shows, still opens: it draws nothing.
          textStyle: const TextStyle(color: Colors.transparent),
          decoration: const BoxDecoration(),
        ),
        child: child,
      ),
    );
  }
}

/// Tooltips below this show again, inside [SilentTooltips].
class ShownTooltips extends StatelessWidget {
  const ShownTooltips({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return TooltipVisibility(
      visible: true,
      child: TooltipTheme(data: Theme.of(context).tooltipTheme, child: child),
    );
  }
}
