import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:voyager/core/layout/window_size_class.dart';
import 'package:voyager/core/motion/motion.dart';
import 'package:voyager/core/reminders/reminder_engine.dart';
import 'package:voyager/core/theme/voyager_spacing.dart';
import 'package:voyager/core/widgets/top_chrome_inset.dart';
import 'package:voyager/features/shell/shell_nav_theme.dart';
import 'package:voyager/features/workout/active_workout_view.dart';
import 'package:voyager/features/workout/workout_island.dart';
import 'package:voyager/features/workout/workout_session_controller.dart';

/// Shell-level host for the live workout. Mounted once by [AppShell] above
/// every page, which is what makes the island survive navigation — a page-owned
/// overlay would be torn down the moment you switched sections.
///
/// Collapsed it is a pill pinned to the top. Expanded it grows downward from
/// that pill into the full active-workout panel, and collapsing reverses the
/// same motion, so the two states read as one object changing size rather than
/// two screens swapping.
class WorkoutOverlay extends ConsumerStatefulWidget {
  const WorkoutOverlay({super.key});

  @override
  ConsumerState<WorkoutOverlay> createState() => _WorkoutOverlayState();
}

class _WorkoutOverlayState extends ConsumerState<WorkoutOverlay>
    with SingleTickerProviderStateMixin {
  /// 0 = island, 1 = expanded. Driven by a spring rather than a curve so
  /// tapping the island mid-collapse retargets from wherever it is instead of
  /// snapping back to the start.
  late final SpringMotion _expansion = SpringMotion(
    vsync: this,
    spring: VoyagerSpring.drawer,
  );
  var _lastExpanded = false;

  /// Measures the collapsed pill, which is what toasts have to clear. The
  /// expanded panel is most of the window, so there is no below to move them
  /// to — they keep the island's offset and land over the panel's top edge.
  final _islandKey = GlobalKey();
  var _publishScheduled = false;

  /// A rest left running in the background ends with a notification: the
  /// in-app sound can't play there, and nothing else said the rest was over
  /// (BUG-727). Taken back as the app returns, rung or not.
  late final AppLifecycleListener _lifecycle = AppLifecycleListener(
    onHide: () {
      final endsAt = ref.read(workoutSessionControllerProvider).restEndsAt;
      if (endsAt == null || !endsAt.isAfter(DateTime.now())) return;
      unawaited(ref.read(reminderOsNotifierProvider).scheduleRestEnd(endsAt));
    },
    onShow: () =>
        unawaited(ref.read(reminderOsNotifierProvider).cancelRestEnd()),
  );

  @override
  void initState() {
    super.initState();
    _lifecycle;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    // Post-frame because a notifier fired from here would rebuild the toast
    // overlay mid-teardown. Ordered before any replacement shell's own first
    // publish, so it cannot clear a value that has already been re-raised.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => topChromeInset.value = 0,
    );
    _expansion.dispose();
    super.dispose();
  }

  /// Publishes the island's height after this frame has laid it out.
  ///
  /// Post-frame on two counts: the pill has no size until it is laid out, and
  /// the toast stack listening on the other end cannot be rebuilt from inside
  /// this build. Collapsed to one pending callback so a rebuilding island —
  /// the rest ring ticks every frame — does not queue one per frame.
  void _schedulePublish() {
    if (_publishScheduled) return;
    _publishScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _publishScheduled = false;
      if (!mounted) return;
      // No context while the island is off: nothing is holding the top.
      final height = _islandKey.currentContext?.size?.height;
      final inset = height == null ? 0.0 : height + VoyagerSpacing.sm;
      if (topChromeInset.value != inset) topChromeInset.value = inset;
    });
  }

  void _syncExpansion(bool expanded) {
    if (expanded == _lastExpanded) return;
    _lastExpanded = expanded;
    final target = expanded ? 1.0 : 0.0;
    if (VoyagerMotion.reduced(context)) {
      _expansion.jumpTo(target);
      return;
    }
    _expansion.animateTo(target);
  }

  @override
  Widget build(BuildContext context) {
    final isLive = ref.watch(
      workoutSessionControllerProvider.select((s) => s.isLive),
    );
    final expanded = ref.watch(
      workoutSessionControllerProvider.select((s) => s.expanded),
    );
    final controller = ref.read(workoutSessionControllerProvider.notifier);

    if (!isLive) {
      // Nothing to host — and importantly no ticker left running behind the
      // rest of the app.
      _lastExpanded = false;
      _expansion.jumpTo(0);
      _schedulePublish();
      return const SizedBox.shrink();
    }

    _syncExpansion(expanded);
    _schedulePublish();
    final topInset = MediaQuery.paddingOf(context).top;
    final reduced = VoyagerMotion.reduced(context);
    final compact = context.isCompactWidth;

    return Positioned(
      top: topInset + VoyagerSpacing.sm,
      left: 0,
      right: 0,
      child: AnimatedBuilder(
        animation: _expansion.controller,
        builder: (context, _) {
          final t = _expansion.value.clamp(0.0, 1.0);
          return Align(
            alignment: Alignment.topCenter,
            child: Stack(
              alignment: Alignment.topCenter,
              children: [
                // Both layers stay mounted through the transition and cross-
                // fade: rebuilding the panel from scratch on every expand would
                // reset the wheels mid-motion.
                IgnorePointer(
                  ignoring: t > 0.5,
                  child: Opacity(
                    opacity: (1 - t * 2).clamp(0.0, 1.0),
                    child: Padding(
                      // On a phone the island sits in the status strip, and
                      // stops short of its inbox bell (BUG-729).
                      padding: EdgeInsets.only(
                        left: VoyagerSpacing.lg,
                        right: compact
                            ? _compactBellClearance
                            : VoyagerSpacing.lg,
                      ),
                      // Capped as the strip's other fixed boxes are
                      // (BUG-397): past it the island grew out of the strip
                      // over the page's first row (BUG-761).
                      child: MediaQuery.withClampedTextScaling(
                        maxScaleFactor: compact ? 1.3 : double.infinity,
                        child: WorkoutIsland(
                          key: _islandKey,
                          onTap: controller.expand,
                        ),
                      ),
                    ),
                  ),
                ),
                if (t > 0.001)
                  IgnorePointer(
                    ignoring: t < 0.5,
                    child: Opacity(
                      opacity: ((t - 0.5) * 2).clamp(0.0, 1.0),
                      child: _ExpandingPanel(
                        t: t,
                        reduced: reduced,
                        compact: compact,
                        child: const ActiveWorkoutView(),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// The compact status strip's inbox bell (68 wide) and its padding.
const double _compactBellClearance = 68 + VoyagerSpacing.sm * 2;

/// Grows the panel downward from the island's footprint: the top edge stays
/// put and the body unrolls beneath it, which is what makes the expansion read
/// as the pill opening rather than a sheet flying in.
class _ExpandingPanel extends StatelessWidget {
  const _ExpandingPanel({
    required this.t,
    required this.reduced,
    required this.compact,
    required this.child,
  });

  final double t;
  final bool reduced;

  /// Whether the shell has a bottom bar, which the panel stops above
  /// (BUG-729).
  final bool compact;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final width = size.width;
    // Capped so the panel doesn't stretch to the full width of a desktop
    // window, where a centred column of controls is easier to work through.
    final maxWidth = width < 560 ? width - VoyagerSpacing.lg * 2 : 520.0;

    final panel = ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: maxWidth,
        // Everything below the island's top edge, less a margin: the panel
        // doesn't scroll, so every pixel it is denied shrinks it.
        maxHeight:
            size.height -
            MediaQuery.paddingOf(context).top -
            VoyagerSpacing.sm -
            (compact
                ? shellNavItemHeight +
                      VoyagerSpacing.sm +
                      MediaQuery.paddingOf(context).bottom +
                      VoyagerSpacing.sm
                : VoyagerSpacing.xl),
      ),
      child: child,
    );

    if (reduced) return panel;

    return Align(
      alignment: Alignment.topCenter,
      // heightFactor drives the reveal, so the panel is genuinely clipped
      // shorter during the transition rather than being scaled — scaling would
      // squash the type on the way down.
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(24)),
        child: Align(
          alignment: Alignment.topCenter,
          heightFactor: Curves.easeOut.transform(t).clamp(0.02, 1.0),
          child: panel,
        ),
      ),
    );
  }
}
