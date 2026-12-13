import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:voyager/core/constants/app_constants.dart';
import 'package:voyager/core/dev/perf_stall_logger.dart';
import 'package:voyager/core/layout/window_size_class.dart';
import 'package:voyager/core/motion/motion.dart';
import 'package:voyager/core/sync/pending_flush_registry.dart';
import 'package:voyager/core/sync/sync_activity.dart';
import 'package:voyager/core/sync/sync_foreground_service.dart';
import 'package:voyager/core/theme/voyager_spacing.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/utils/time_format.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/widgets/weather_icon.dart';
import 'package:voyager/domain/models/settings_models.dart';
import 'package:voyager/features/calendar/calendar_page.dart';
import 'package:voyager/features/dev/dev_cache_status_tile.dart';
import 'package:voyager/features/dev/dev_fps_counter_tile.dart';
import 'package:voyager/features/hotkeys/quick_capture.dart';
import 'package:voyager/features/notifications/notification_bell.dart';
import 'package:voyager/features/notifications/notification_inbox_popover.dart';
import 'package:voyager/features/notifications/scheduled_reminders_section.dart';
import 'package:voyager/features/journal/geometric_texture_warmup.dart';
import 'package:voyager/features/shell/shell_back_interceptor.dart';
import 'package:voyager/features/shell/shell_bottom_nav.dart';
import 'package:voyager/features/shell/shell_destinations.dart';
import 'package:voyager/features/shell/shell_keyboard_shortcuts.dart';
import 'package:voyager/features/shell/shell_nav_theme.dart';
import 'package:voyager/features/shell/shell_page_transition.dart';
import 'package:voyager/features/shell/weather_chart_transition_warmup.dart';
import 'package:voyager/features/shell/weather_forecast_sheet.dart';
import 'package:voyager/core/widgets/voyager_scroll_view.dart';
import 'package:voyager/features/workout/workout_overlay.dart';

class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.child});

  /// Branch container from [StatefulShellRoute] (a [StatefulNavigationShell]).
  final Widget child;

  StatefulNavigationShell get _navigationShell =>
      child as StatefulNavigationShell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The reminder hotkey's in-app path. It lives here rather than on a page
    // because no page owns reminders: the editor opens over whatever is
    // showing, the same one the Inbox's Scheduled section opens.
    ref.listen<QuickCaptureRequest?>(quickCaptureRequestProvider, (_, request) {
      if (request?.kind != QuickCaptureKind.reminder) return;
      final container = ProviderScope.containerOf(context, listen: false);
      unawaited(
        showScheduledReminderEditor(
          context,
          draft: ref.read(scheduledReminderDraftProvider),
          onDraft: (draft) => storeScheduledReminderDraft(container, draft),
        ),
      );
    });
    final settings =
        ref.watch(settingsProvider.settled).value ?? const AppSettings();
    final orderedDestinations = getVisibleDestinations(settings);
    final navigationShell = _navigationShell;
    final index = navigationShell.currentIndex;
    final accent = Color(settings.accentColor);
    final content = _ShellBranchChangeFlusher(branchIndex: index, child: child);

    return ShellKeyboardShortcuts(
      navigationShell: navigationShell,
      orderedDestinations: orderedDestinations,
      settings: settings,
      // When a branch has something of its own to pop, go_router routes the
      // gesture to that branch's navigator and this never fires. Reaching
      // here means the section is at its root, and Back should step back
      // through sections before it leaves the app.
      child: _ShellPopScope(
        onBack: () => _handleSystemBack(navigationShell, orderedDestinations),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            // Warm up calendar morph shaders immediately after login — before the
            // user navigates to the calendar — so the first transition is smooth.
            const CalendarMorphWarmup(),
            const GeometricTextureWarmup(),
            const WeatherChartTransitionWarmup(),
            const NotificationPopoverWarmup(),
            Scaffold(
              backgroundColor: Colors.transparent,
              body: context.isCompactWidth
                  ? _CompactShell(accent: accent, child: content)
                  : _ExpandedShell(
                      selectedIndex: index,
                      accent: accent,
                      orderedDestinations: orderedDestinations,
                      onDestinationSelected: navigationShell.goBranch,
                      child: content,
                    ),
              // In the Scaffold's own slot rather than under the body, so the
              // soft keyboard covers the bar instead of pushing it up over
              // the page: the room above the keyboard is the page's (BUG-398).
              bottomNavigationBar: context.isCompactWidth
                  ? ShellBottomNav(
                      selectedIndex: index,
                      accent: accent,
                      onDestinationSelected: navigationShell.goBranch,
                      orderedDestinations: orderedDestinations,
                    )
                  : null,
            ),
            // Above the page content and outside the branch containers, so a
            // live workout's island stays put no matter which section is on
            // screen — that persistence is the whole point of the island.
            const WorkoutOverlay(),
            const CacheStatusOverlay(),
            const FpsCounterOverlay(),
          ],
        ),
      ),
    );
  }
}

/// A [PopScope] that never lets the shell pop, registered on the route go_router
/// asks.
///
/// The shell's own route sits in the navigator of the [ShellRoute] that adds
/// the desktop window frame (`app_router.dart`), which go_router never asks:
/// with no branch able to pop, it sends Back to the root navigator, whose
/// route holds that whole outer shell. A [PopScope] here registered on the
/// inner route, so Back closed the app (BUG-392). This registers on the route
/// of the navigator the shell sits in.
class _ShellPopScope extends StatefulWidget {
  const _ShellPopScope({required this.onBack, required this.child});

  final VoidCallback onBack;
  final Widget child;

  @override
  State<_ShellPopScope> createState() => _ShellPopScopeState();
}

class _ShellPopScopeState extends State<_ShellPopScope> {
  late final _entry = _ShellPopEntry(() => widget.onBack());
  ModalRoute<Object?>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(Navigator.of(context).context);
    if (route == _route) return;
    _route?.unregisterPopEntry(_entry);
    _route = route?..registerPopEntry(_entry);
  }

  @override
  void dispose() {
    _route?.unregisterPopEntry(_entry);
    _entry.canPopNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _ShellPopEntry extends PopEntry<Object?> {
  _ShellPopEntry(this.onBack);

  final VoidCallback onBack;

  @override
  final ValueNotifier<bool> canPopNotifier = ValueNotifier(false);

  @override
  void onPopInvokedWithResult(bool didPop, Object? result) {
    if (!didPop) onBack();
  }
}

/// Android Back at the root of a section.
///
/// Steps back to the user's first section rather than closing the app, which
/// is what a phone user expects from a bottom bar, and only exits once they
/// are already there.
void _handleSystemBack(
  StatefulNavigationShell navigationShell,
  List<OrderedDestination> orderedDestinations,
) {
  // A surface showing a sub-view in place gets to close it first.
  if (ShellBackInterceptors.instance.handle()) return;

  final homeIndex = orderedDestinations.isEmpty
      ? 0
      : orderedDestinations.first.originalIndex;
  if (navigationShell.currentIndex != homeIndex) {
    navigationShell.goBranch(homeIndex);
    return;
  }
  if (SyncForegroundService.instance.keepAliveOnBack()) return;
  SystemNavigator.pop();
}

/// The desktop composition: persistent left rail, content beside it.
class _ExpandedShell extends StatelessWidget {
  const _ExpandedShell({
    required this.selectedIndex,
    required this.accent,
    required this.orderedDestinations,
    required this.onDestinationSelected,
    required this.child,
  });

  final int selectedIndex;
  final Color accent;
  final List<OrderedDestination> orderedDestinations;
  final ValueChanged<int> onDestinationSelected;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Row(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 4, 8),
            child: _VoyagerNavigationRail(
              selectedIndex: selectedIndex,
              accent: accent,
              onDestinationSelected: onDestinationSelected,
              orderedDestinations: orderedDestinations,
            ),
          ),
          const SizedBox(width: shellRailGutter),
          const VerticalDivider(width: 1),
          Expanded(child: child),
        ],
      ),
    );
  }
}

/// The phone composition: one pane with a status strip above it. The
/// navigation below it is the Scaffold's [ShellBottomNav].
///
/// The rail's shoulder items — clock, weather, sync activity, notifications —
/// move to the top strip rather than disappearing. They are shell-level
/// information on both shells; only their axis changes.
class _CompactShell extends StatelessWidget {
  const _CompactShell({required this.accent, required this.child});

  final Color accent;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        SafeArea(bottom: false, child: _CompactStatusStrip(accent: accent)),
        // The strip has already taken the status bar's inset: left in, every
        // list that pads itself by default added it again under the strip.
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            child: SafeArea(top: false, bottom: false, child: child),
          ),
        ),
      ],
    );
  }
}

class _CompactStatusStrip extends StatelessWidget {
  const _CompactStatusStrip({required this.accent});

  final Color accent;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: shellCompactStripHeight,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: VoyagerSpacing.sm),
        child: Row(
          children: [
            // Clipped rather than overflowing when the strip is narrower than
            // everything in it: a frame of a screen-size change gave it 190 px
            // (BUG-415). The indicators on the right keep their room.
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                physics: const NeverScrollableScrollPhysics(),
                child: Row(
                  children: [
                    const _ClockText(),
                    const SizedBox(width: VoyagerSpacing.md),
                    _WeatherButton(axis: Axis.horizontal),
                  ],
                ),
              ),
            ),
            const _ConnectivityIndicator(),
            const SizedBox(width: VoyagerSpacing.xs),
            const _SyncActivityIndicator(axis: Axis.horizontal),
            const SizedBox(width: VoyagerSpacing.xs),
            NotificationBell(accent: accent),
          ],
        ),
      ),
    );
  }
}

/// Flushes in-memory edits when the user switches main sections.
class _ShellBranchChangeFlusher extends ConsumerStatefulWidget {
  const _ShellBranchChangeFlusher({
    required this.branchIndex,
    required this.child,
  });

  final int branchIndex;
  final Widget child;

  @override
  ConsumerState<_ShellBranchChangeFlusher> createState() =>
      _ShellBranchChangeFlusherState();
}

class _ShellBranchChangeFlusherState
    extends ConsumerState<_ShellBranchChangeFlusher> {
  @override
  void didUpdateWidget(covariant _ShellBranchChangeFlusher oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.branchIndex != widget.branchIndex) {
      FocusManager.instance.primaryFocus?.unfocus();
      unawaited(PendingFlushRegistry.instance.flushAll());

      final currentPath = shellPathForIndex(widget.branchIndex);
      PerfStallLogger.instance.breadcrumb('switched page to $currentPath');
      // Straight to the repository: nothing on screen shows this, and
      // publishing it through [settingsProvider] would rebuild every page
      // watching settings in the middle of the switch animation.
      unawaited(
        ref.read(settingsRepositoryProvider).saveLastSeenNavPage(currentPath),
      );
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _VoyagerNavigationRail extends StatelessWidget {
  const _VoyagerNavigationRail({
    required this.selectedIndex,
    required this.accent,
    required this.onDestinationSelected,
    required this.orderedDestinations,
  });

  final int selectedIndex;
  final Color accent;
  final ValueChanged<int> onDestinationSelected;
  final List<OrderedDestination> orderedDestinations;

  @override
  Widget build(BuildContext context) {
    // Clock, weather, sync and the inbox bell sit outside the scroll view so a
    // rail with more destinations than fit still shows them: only the
    // destination list itself scrolls, between two fixed shoulders.
    return SizedBox(
      width: 72,
      // A landscape phone with the keyboard up leaves less height than the
      // shoulders alone need, so below the floor the whole rail scrolls
      // rather than overflowing (BUG-385).
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          primary: false,
          child: SizedBox(
            height: math.max(constraints.maxHeight, _railMinHeight),
            child: Column(
              children: [
                _RailClockWeather(accent: accent),
                const SizedBox(height: 18),
                Expanded(
                  child: _RailDestinationList(
                    child: Column(
                      children: [
                        for (final item in orderedDestinations)
                          Padding(
                            // Keyed so hiding or reordering destinations keeps
                            // the selection on the same button instead of
                            // shifting it.
                            key: ValueKey(item.originalIndex),
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: ExcludeFocus(
                              child: _RailDestinationButton(
                                icon: item.dest.icon,
                                label: item.dest.label,
                                selected: item.originalIndex == selectedIndex,
                                accent: accent,
                                onTap: () =>
                                    onDestinationSelected(item.originalIndex),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                const _ConnectivityIndicator(),
                const SizedBox(height: 4),
                const _SyncActivityIndicator(axis: Axis.vertical),
                NotificationBell(accent: accent),
                const SizedBox(height: 4),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The rail's height floor: its shoulders take ~195px, and this leaves room
/// for a destination between them.
const double _railMinHeight = 260;

/// Depth of the rail list's edge fades; see [_RailDestinationList].
@visibleForTesting
const double railFadeDepth = 14;

/// The rail's scrolling destination list, softened at whichever end is holding
/// content back.
///
/// The list is squeezed between two fixed shoulders, so with more destinations
/// than fit it has to cut one off — and a hard clip against the clock or the
/// inbox bell reads as a rendering fault rather than as "there is more here".
/// A gradient over the last [_fade] logical pixels says the same thing the way
/// a scroll view should.
///
/// Each end's fade ramps in over its own first [_fade] pixels of travel rather
/// than switching on, so an end that is already at rest stays perfectly sharp:
/// a rail short enough to fit every destination never fades at all, and one
/// scrolled to its bottom fades only its top.
class _RailDestinationList extends StatefulWidget {
  const _RailDestinationList({required this.child});

  final Widget child;

  @override
  State<_RailDestinationList> createState() => _RailDestinationListState();
}

class _RailDestinationListState extends State<_RailDestinationList> {
  /// Depth of the gradient, and the travel over which it reaches full strength.
  static const double _fade = railFadeDepth;

  final ScrollController _controller = ScrollController();

  double _topFade = 0;
  double _bottomFade = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _syncFades() {
    if (!mounted) return;
    final position = _controller.hasClients ? _controller.position : null;
    final top = position == null
        ? 0.0
        : ((position.pixels - position.minScrollExtent) / _fade).clamp(
            0.0,
            1.0,
          );
    final bottom = position == null
        ? 0.0
        : ((position.maxScrollExtent - position.pixels) / _fade).clamp(
            0.0,
            1.0,
          );
    if (top == _topFade && bottom == _bottomFade) return;
    setState(() {
      _topFade = top;
      _bottomFade = bottom;
    });
  }

  @override
  Widget build(BuildContext context) {
    // Scroll notifications cover the pointer moving the list; this covers the
    // dimensions changing under it — the first layout, and the destination set
    // being reordered or trimmed in settings. It settles after one pass,
    // because a sync that changes nothing doesn't rebuild.
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncFades());

    final list = NotificationListener<ScrollNotification>(
      onNotification: (_) {
        // The rail growing under a scrolled list settles the position back
        // from inside layout, which notifies here mid-frame — too late to
        // setState, so that one waits for the frame to finish.
        if (SchedulerBinding.instance.schedulerPhase ==
            SchedulerPhase.persistentCallbacks) {
          WidgetsBinding.instance.addPostFrameCallback((_) => _syncFades());
        } else {
          _syncFades();
        }
        return false;
      },
      child: VoyagerScrollView(controller: _controller, child: widget.child),
    );

    // Always masked, even with both fades off: swapping the wrapper in and out
    // would remount the list and every button, losing the scroll position.
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (rect) {
        // Both ramps have to fit inside the rail with room to spare, or the
        // stops stop ascending and the gradient throws.
        final depth = math.min(_fade, rect.height / 3);
        final ratio = rect.height == 0 ? 0.0 : depth / rect.height;
        return LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            const Color(0xFFFFFFFF).withValues(alpha: 1 - _topFade),
            const Color(0xFFFFFFFF),
            const Color(0xFFFFFFFF),
            const Color(0xFFFFFFFF).withValues(alpha: 1 - _bottomFade),
          ],
          stops: [0, ratio, 1 - ratio, 1],
        ).createShader(rect);
      },
      child: list,
    );
  }
}

/// The shell's offline badge — nothing at all while the backend is reachable.
///
/// Only the degraded state is worth chrome. A dot that is green all day trains
/// the eye to stop reading it, and by the time it matters it has become part
/// of the furniture; an icon that appears only when something is wrong is
/// noticed the once it needs to be. It sits in the same shoulder as the sync
/// activity slots because it answers the same question they do — is my work
/// leaving this machine — just over a longer horizon.
class _ConnectivityIndicator extends ConsumerWidget {
  const _ConnectivityIndicator();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final connectivity = ref.watch(connectivityStatusProvider);
    final touch = switch (theme.platform) {
      TargetPlatform.android ||
      TargetPlatform.iOS ||
      TargetPlatform.fuchsia => true,
      _ => false,
    };

    return AnimatedSwitcher(
      duration: VoyagerMotion.reduced(context)
          ? VoyagerMotion.crossfade
          : const Duration(milliseconds: 220),
      child: connectivity.isOnline
          ? const SizedBox.shrink()
          : Tooltip(
              message:
                  'Offline — changes are saved on this device and sync when '
                  'the connection returns. ${touch ? 'Tap' : 'Click'} to '
                  'check again.',
              child: Semantics(
                // The tooltip already reads as its label.
                button: true,
                child: InkWell(
                  onTap: connectivity.isRetrying
                      ? null
                      : () => unawaited(connectivity.retryNow()),
                  customBorder: const CircleBorder(),
                  child: Padding(
                    // A 48 px wide target for a finger, as tall as the
                    // phone's 40 px status strip; the same 20 px icon.
                    padding: EdgeInsets.symmetric(
                      horizontal: touch ? 14 : 4,
                      vertical: touch ? 10 : 4,
                    ),
                    // Dimmed while the check is out, so a click visibly does
                    // something even when the answer is "still offline".
                    child: AnimatedOpacity(
                      duration: const Duration(milliseconds: 120),
                      opacity: connectivity.isRetrying ? 0.4 : 1,
                      child: PhosphorIcon(
                        PhosphorIconsDuotone.wifiSlash,
                        size: 20,
                        // The one themed role that reads as "attention"
                        // against the rail in both light and dark, unlike the
                        // fixed accent colors the sync slots below still use.
                        color: theme.colorScheme.error,
                      ),
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}

class _SyncActivityIndicator extends ConsumerWidget {
  const _SyncActivityIndicator({required this.axis});

  final Axis axis;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activity = ref.watch(syncActivityProvider);
    final hasActivity =
        activity.eventFor(SyncActivityDirection.localSave) != null ||
        activity.eventFor(SyncActivityDirection.upload) != null ||
        activity.eventFor(SyncActivityDirection.download) != null;
    if (!hasActivity) return const SizedBox.shrink();

    // NOTE: these three colors fail contrast on the light theme (audit P1).
    // Left as-is here on purpose — retheming them is `/impeccable colorize`'s
    // scope, and this pass only changes the axis they lay out on.
    final slots = <Widget>[
      _SyncActivitySlotIcon(
        slotKey: 'local',
        event: activity.eventFor(SyncActivityDirection.localSave),
        tooltipPrefix: 'Saved locally',
        icon: PhosphorIconsRegular.floppyDisk,
        color: Colors.lightGreenAccent,
      ),
      _SyncActivitySlotIcon(
        slotKey: 'upload',
        event: activity.eventFor(SyncActivityDirection.upload),
        tooltipPrefix: 'Uploaded',
        icon: PhosphorIconsRegular.cloudArrowUp,
        color: Colors.lightBlueAccent,
      ),
      _SyncActivitySlotIcon(
        slotKey: 'download',
        event: activity.eventFor(SyncActivityDirection.download),
        tooltipPrefix: 'Checked',
        icon: PhosphorIconsRegular.cloudArrowDown,
        color: Colors.redAccent,
      ),
    ];

    if (axis == Axis.horizontal) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < slots.length; i++) ...[
            if (i > 0) const SizedBox(width: 4),
            slots[i],
          ],
        ],
      );
    }

    return SizedBox(
      width: 28,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < slots.length; i++) ...[
            if (i > 0) const SizedBox(height: 4),
            slots[i],
          ],
        ],
      ),
    );
  }
}

class _SyncActivitySlotIcon extends StatelessWidget {
  const _SyncActivitySlotIcon({
    required this.slotKey,
    required this.event,
    required this.tooltipPrefix,
    required this.icon,
    required this.color,
  });

  final String slotKey;
  final SyncActivityEvent? event;
  final String tooltipPrefix;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final visible = event != null;
    return SizedBox(
      height: 20,
      width: 20,
      child: IgnorePointer(
        ignoring: !visible,
        child: AnimatedOpacity(
          key: visible ? ValueKey('$slotKey-${event!.sequence}') : null,
          opacity: visible ? 1 : 0,
          duration: const Duration(milliseconds: 120),
          child: Tooltip(
            message: visible ? '$tooltipPrefix ${event!.collection}' : '',
            child: Icon(icon, color: color, size: 20),
          ),
        ),
      ),
    );
  }
}

class _RailDestinationButton extends StatefulWidget {
  const _RailDestinationButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.accent,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;

  @override
  State<_RailDestinationButton> createState() => _RailDestinationButtonState();
}

class _RailDestinationButtonState extends State<_RailDestinationButton> {
  var _hovered = false;

  /// One [AnimatedContainer] carries both fills, but they want different
  /// clocks — selection settles with the page it summons, hover has to answer
  /// the pointer immediately. Whichever changed last sets the duration.
  Duration _fillDuration = shellNavHoverDuration;

  @override
  void initState() {
    super.initState();
    if (widget.selected) _reveal(Duration.zero);
  }

  @override
  void didUpdateWidget(covariant _RailDestinationButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected != widget.selected) {
      _fillDuration = shellNavSelectionDuration(context);
      // Under the pointer means it was clicked: it's already in view, and
      // scrolling now would slide it out from under the cursor mid-click.
      if (widget.selected && !_hovered) {
        _reveal(VoyagerMotion.reduced(context) ? Duration.zero : _fillDuration);
      }
    }
  }

  /// Scrolls the rail just far enough to show this destination, so a page
  /// reached by shortcut or on launch is never selected off-screen. The
  /// margin keeps it clear of the list's edge fades too.
  void _reveal(Duration duration) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final box = context.findRenderObject() as RenderBox?;
      box?.showOnScreen(
        rect: const EdgeInsets.symmetric(
          vertical: _RailDestinationListState._fade,
        ).inflateRect(Offset.zero & box.size),
        duration: duration,
        curve: Curves.easeOut,
      );
    });
  }

  void _setHovered(bool hovered) {
    if (_hovered == hovered) return;
    setState(() {
      _hovered = hovered;
      _fillDuration = shellNavHoverDuration;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selectionDuration = shellNavSelectionDuration(context);
    final foreground = widget.selected
        ? themedLabelInk(theme, widget.accent)
        : theme.colorScheme.onSurface;
    final backgroundColor = widget.selected
        ? shellNavSelectedFill(theme)
        : _hovered
        ? shellNavHoverFill(theme)
        : Colors.transparent;

    return Semantics(
      button: true,
      selected: widget.selected,
      label: widget.label,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          onTap: widget.onTap,
          onHover: _setHovered,
          borderRadius: BorderRadius.circular(18),
          hoverColor: Colors.transparent,
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          child: AnimatedContainer(
            duration: _fillDuration,
            curve: Curves.easeOut,
            width: shellNavItemWidth,
            height: shellNavItemHeight,
            decoration: BoxDecoration(
              color: backgroundColor,
              borderRadius: BorderRadius.circular(18),
              border: widget.selected
                  ? Border.all(
                      color: widget.accent.withValues(alpha: accentBorderAlpha),
                      width: 1.0,
                    )
                  : null,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // Icon and label carry the accent, so they are as much the
                // selection indicator as the fill is and settle on its clock.
                TweenAnimationBuilder<Color?>(
                  tween: ColorTween(end: foreground),
                  duration: selectionDuration,
                  curve: Curves.easeOut,
                  builder: (context, color, _) =>
                      Icon(widget.icon, size: 24, color: color),
                ),
                const SizedBox(height: 3),
                AnimatedDefaultTextStyle(
                  duration: selectionDuration,
                  curve: Curves.easeOut,
                  style:
                      theme.textTheme.labelSmall?.copyWith(
                        color: foreground,
                        fontSize: 10,
                      ) ??
                      const TextStyle(),
                  // Capped as the bottom bar's label is (BUG-397): the box
                  // keeps its fixed height, which font 2.0 overflowed (BUG-622).
                  child: MediaQuery.withClampedTextScaling(
                    maxScaleFactor: 1.3,
                    child: Text(
                      widget.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RailClockWeather extends StatelessWidget {
  const _RailClockWeather({required this.accent});

  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const _ClockText(),
          const SizedBox(height: 8),
          _WeatherButton(axis: Axis.vertical),
        ],
      ),
    );
  }
}

/// Owns the once-a-minute clock tick. Kept separate from the weather button so
/// the tick repaints four characters rather than the whole shoulder of the
/// rail.
class _ClockText extends StatefulWidget {
  const _ClockText();

  @override
  State<_ClockText> createState() => _ClockTextState();
}

class _ClockTextState extends State<_ClockText> {
  late String _time;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _time = formatTime12Hour(DateTime.now());
    _scheduleTick();
  }

  /// Fires just after the next minute boundary rather than on a fixed period
  /// from mount, which left the clock up to a period behind the system clock.
  /// A timer that fires a hair early reads the old minute and simply
  /// reschedules for the boundary a moment away.
  void _scheduleTick() {
    final now = DateTime.now();
    final untilNextMinute =
        const Duration(minutes: 1) -
        Duration(
          seconds: now.second,
          milliseconds: now.millisecond,
          microseconds: now.microsecond,
        );
    _timer = Timer(untilNextMinute, () {
      if (!mounted) return;
      setState(() => _time = formatTime12Hour(DateTime.now()));
      _scheduleTick();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Scaled down to the rail's width rather than wrapping to two lines at a
    // large font (BUG-622).
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 300),
        child: Text(
          _time,
          key: ValueKey(_time),
          maxLines: 1,
          style: theme.textTheme.titleMedium?.copyWith(
            color: theme.colorScheme.onSurface,
          ),
        ),
      ),
    );
  }
}

class _WeatherButton extends ConsumerStatefulWidget {
  const _WeatherButton({required this.axis});

  final Axis axis;

  @override
  ConsumerState<_WeatherButton> createState() => _WeatherButtonState();
}

class _WeatherButtonState extends ConsumerState<_WeatherButton> {
  var _hovered = false;

  @override
  Widget build(BuildContext context) {
    final weatherAsync = ref.watch(currentWeatherProvider.settled);
    final cachedWeather = ref.watch(cachedCurrentWeatherProvider);
    final weather = weatherAsync.valueOrNull ?? cachedWeather;
    final icon = weather?.icon;
    // Unknown while settings load: assume set, so a configured rail doesn't
    // flash the unset pin on startup.
    final locationSet =
        ref.watch(settingsProvider.settled).valueOrNull?.hasWeatherLocation ??
        true;
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    final horizontal = widget.axis == Axis.horizontal;

    final iconWidget = locationSet
        ? WeatherIcon(icon, size: 22)
        : const WeatherLocationUnsetIcon(size: 22);
    final tempWidget = weather?.tempC == null
        ? null
        : Text(
            '${weather!.tempC!.round()}°',
            style: theme.textTheme.labelSmall?.copyWith(
              color: onSurface,
              fontSize: 10,
            ),
          );

    final button = Semantics(
      button: true,
      label: locationSet ? 'Weather forecast' : 'Set a weather location',
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          onTap: () => showWeatherForecastSheet(context),
          onHover: (hovered) {
            if (_hovered != hovered) {
              setState(() => _hovered = hovered);
            }
          },
          borderRadius: BorderRadius.circular(18),
          hoverColor: Colors.transparent,
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 90),
            constraints: horizontal
                ? const BoxConstraints(minWidth: 48, minHeight: 40)
                : const BoxConstraints.tightFor(
                    width: shellNavItemWidth,
                    height: shellNavItemHeight,
                  ),
            padding: horizontal
                ? const EdgeInsets.symmetric(horizontal: VoyagerSpacing.sm)
                : EdgeInsets.zero,
            decoration: BoxDecoration(
              color: _hovered ? shellNavHoverFill(theme) : Colors.transparent,
              borderRadius: BorderRadius.circular(18),
            ),
            child: horizontal
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      iconWidget,
                      if (tempWidget != null) ...[
                        const SizedBox(width: VoyagerSpacing.xs),
                        tempWidget,
                      ],
                    ],
                  )
                : Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      iconWidget,
                      if (tempWidget != null) ...[
                        const SizedBox(height: VoyagerSpacing.xs),
                        tempWidget,
                      ],
                    ],
                  ),
          ),
        ),
      ),
    );
    // The button's Semantics label already says it; the tooltip announcing it
    // too had screen readers read it twice.
    return locationSet
        ? button
        : Tooltip(
            message: 'Set a weather location',
            excludeFromSemantics: true,
            child: button,
          );
  }
}
