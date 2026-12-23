import 'dart:async';
import 'dart:math' as math;
import 'package:intl/intl.dart';
import 'package:voyager/core/dev/dev_flags.dart';
import 'package:voyager/core/theme/palette_color.dart';
import 'package:voyager/core/theme/voyager_theme.dart';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show OverflowBoxFit;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/utils/calendar_days.dart';
import 'package:voyager/core/utils/ids.dart';
import 'package:voyager/core/widgets/voyager_dropdown_button.dart';
import 'package:voyager/core/widgets/chart_hover_bubble.dart';
import 'package:voyager/core/widgets/color_picker_field.dart';
import 'package:voyager/core/soft_delete/soft_delete_toast.dart';
import 'package:voyager/core/widgets/confirm_dialog.dart';
import 'package:voyager/core/widgets/context_menu.dart';
import 'package:voyager/core/widgets/ctrl_enter_to_submit_scope.dart';
import 'package:voyager/core/widgets/glass_button.dart';
import 'package:voyager/core/widgets/voyager_text_field.dart';
import 'package:voyager/core/widgets/voyager_dialog.dart';
import 'package:voyager/core/widgets/keep_alive_scroll.dart';
import 'package:voyager/core/widgets/rounded_drag_proxy.dart';
import 'package:voyager/core/widgets/scroll_offset_isolate.dart';
import 'package:voyager/domain/models/analytics_models.dart';
import 'package:voyager/domain/services/periodic_prompt_service.dart';
import 'package:voyager/domain/models/enums.dart';
import 'package:voyager/domain/models/settings_models.dart';
import 'package:voyager/domain/services/analytics_service.dart';
import 'package:voyager/domain/repositories/repositories.dart';
import 'package:voyager/features/shell/reveal_request.dart';
import 'package:voyager/features/shell/shell_page_storage_keys.dart';
import 'package:voyager/features/shell/shell_page_transition.dart';
import 'package:voyager/features/analytics/counter_controls.dart';
import 'package:voyager/features/analytics/mood_trend_card.dart';
import 'package:voyager/features/analytics/sparkline_touch.dart';
import 'package:voyager/features/analytics/stat_number_format.dart';
import 'package:voyager/features/analytics/tracker_entry_row.dart';
import 'package:voyager/features/calendar/calendar_keyboard_shortcuts.dart';
import 'package:voyager/features/calendar/calendar_grid.dart'
    show MonthTitleHeader;
import 'package:voyager/features/calendar/calendar_day_grid.dart'
    show
        WeekdayHeaderRow,
        MonthDayCellStyle,
        calendarWeekdayLabelStyle,
        calendarAdjacentMonthTextOpacity,
        monthDayGridWeekdayHeaderGap,
        monthGridDates;
import 'package:flutter/services.dart';
import 'dart:ui' show lerpDouble;
import 'package:voyager/core/layout/hover_inset.dart';
import 'package:voyager/core/layout/touch_target.dart';
import 'package:voyager/core/layout/window_size_class.dart';
import 'package:voyager/core/widgets/voyager_scroll_view.dart';

// ---------------------------------------------------------------------------
// Detail view state
// ---------------------------------------------------------------------------

/// True while a tracker row in the heatmap grid is being drag-reordered.
/// Watched by the hover/tap value popup so it stays hidden for the whole
/// grid during a drag, instead of popping up over whatever square the
/// pointer happens to pass under mid-drag.
final _heatmapDraggingProvider = StateProvider<bool>((_) => false);

/// Paging state for a detail popup's calendar, keyed by tracker.
///
/// Per-tracker and auto-disposing, because a single app-global window meant
/// paging tracker A back four years left tracker B opening four years in the
/// past with nothing to explain it. Disposal also re-runs the initialiser on
/// every open, so a session left running across New Year stops reporting the
/// previous year as the current one.
final _calendarViewYearProvider = StateProvider.autoDispose.family<int, String>(
  (ref, trackerId) => DateTime.now().year,
);

/// Older (top-row) year of the 2-year window shown by [_MonthGridCalendar].
final _calendarViewMonthlyBaseYearProvider = StateProvider.autoDispose
    .family<int, String>((ref, trackerId) => DateTime.now().year - 1);

/// Oldest (leftmost) year of the 10-year window shown by [_YearGridCalendar].
final _calendarViewYearlyBaseYearProvider = StateProvider.autoDispose
    .family<int, String>((ref, trackerId) => DateTime.now().year - 9);

/// Years spanned by [_MonthGridCalendar] (one row per year), and so also how
/// far one page step moves it — paging by the full window means each step
/// lands on a fresh block instead of overlapping what was just on screen.
/// Shared with [_StatisticDetailPopup._page] so the chevrons and the arrow
/// keys can't drift apart from what's actually rendered.
const _monthGridWindowYears = 2;

/// Years spanned by [_YearGridCalendar] (one box per year); same paging rule
/// as [_monthGridWindowYears].
const _yearGridWindowYears = 10;

// ---------------------------------------------------------------------------
// Root page
// ---------------------------------------------------------------------------

class AnalyticsPage extends ConsumerStatefulWidget {
  const AnalyticsPage({super.key});

  @override
  ConsumerState<AnalyticsPage> createState() => _AnalyticsPageState();
}

class _AnalyticsPageState extends ConsumerState<AnalyticsPage> {
  /// The page as last built, and what it was built from.
  Widget? _page;
  Object? _builtFrom;

  /// The tracker grid as last built, and what it was built from. Kept across
  /// page rebuilds so a journal save — the usual reason this page is stale
  /// when it comes back into sight — doesn't rebuild and lay out every
  /// heatmap square again: that was most of a 60ms frame on arrival. Each row
  /// watches its own values, the journal-derived ones included, and rebuilds
  /// itself when they move.
  Widget? _grid;
  Object? _gridBuiltFrom;

  /// Rebuilds only in sight, and only when what it shows has changed.
  ///
  /// It is a preloaded shell branch, so it stays mounted behind every other
  /// section, and every journal save invalidates the entries it watches:
  /// each one recounted the words of every entry and rebuilt every tracker's
  /// heatmap, 12–20ms a time, twice per save, for a page nobody could see.
  /// Out of sight — another section showing, or a hotkey floater up — it
  /// keeps its last build. Coming back into sight flips [TickerMode], which
  /// rebuilds this, and the page is rebuilt only if its inputs moved on in
  /// the meantime, so switching to it costs nothing when they haven't.
  ///
  /// Everything [_buildPage] reads is watched here too, so the subscriptions
  /// stay live while the page is hidden.
  @override
  Widget build(BuildContext context) {
    final inSight = TickerMode.valuesOf(context).enabled;
    final settings = ref.watch(settingsProvider.settled).valueOrNull;
    final inputs = (
      ref.watch(allJournalEntriesProvider.settled),
      ref.watch(trackersProvider.settled),
      ref.watch(analyticsServiceProvider),
      ref.watch(periodicPromptServiceProvider),
      settings,
      (settings?.showDreamStatistics ?? false)
          ? ref.watch(allDreamEntriesProvider.settled)
          : null,
      (settings?.showWorkoutStatistics ?? false)
          ? ref.watch(workoutDaysProvider.settled)
          : null,
      Theme.of(context),
      // The day too: a page kept past midnight otherwise stayed on yesterday,
      // and its last square edited yesterday's value (BUG-636).
      ref.watch(todayProvider(0)),
      ref.watch(journalTodayProvider),
    );
    final page = _page;
    if (page != null && (!inSight || inputs == _builtFrom)) return page;
    _builtFrom = inputs;
    return _page = _buildPage(context);
  }

  Widget _buildPage(BuildContext context) {
    final entriesAsync = ref.watch(allJournalEntriesProvider.settled);
    final trackersAsync = ref.watch(trackersProvider.settled);
    final analytics = ref.watch(analyticsServiceProvider);
    final prompt = ref.watch(periodicPromptServiceProvider);

    final body = trackersAsync.when(
      data: (trackers) => entriesAsync.when(
        data: (entries) {
          final words = entries.fold<int>(
            0,
            (sum, e) => sum + analytics.countWords(e.body),
          );
          // Prepend built-in default trackers (e.g. Journal Entries) when the
          // per-view setting is on. These are virtual — see
          // [buildJournalEntriesTracker] — and each view has its own toggle.
          final settings = ref.watch(settingsProvider.settled).valueOrNull;
          final dayStartHour = settings?.dayStartHour ?? 0;
          final streak = prompt.longestJournalStreak(
            entries,
            dayStartHour: dayStartHour,
          );
          final showDefaultsInGrid =
              settings?.showDefaultTrackersInGrid ?? true;
          final accent = Theme.of(context).colorScheme.primary.toARGB32();
          final defaultTracker = buildJournalEntriesTracker(colorValue: accent);
          final gridTrackers = <StatisticTracker>[
            if (showDefaultsInGrid) defaultTracker,
            ...trackers,
          ];
          final showDreamStats = settings?.showDreamStatistics ?? false;
          final dreamEntriesAsync = showDreamStats
              ? ref.watch(allDreamEntriesProvider.settled)
              : null;
          // Watched so the page moves to the new day when left open.
          final today = ref.watch(todayProvider(0));
          // The Dream Logged tracker's own days, so the chip and its
          // drill-down agree on what counts as a logged dream.
          final todayDay = ref.watch(journalTodayProvider);
          final dreamEntries = dreamEntriesAsync?.valueOrNull;
          final dreamLoggedToday =
              dreamEntries != null &&
              dreamLoggedTrackerValues(
                dreamEntries,
                dayStartHour: dayStartHour,
              ).any((v) => v.periodStart == todayDay);
          final showWorkoutStats = settings?.showWorkoutStatistics ?? false;
          final workoutDays = showWorkoutStats
              ? ref.watch(workoutDaysProvider.settled).valueOrNull
              : null;
          final workedOutToday = workoutDays?.contains(today) ?? false;
          return KeepAliveScrollView(
            storageKey: ShellPageStorageKeys.analyticsList,
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 16),
            children: [
              // ── Macro Stats Row ───────────────────────────────────────
              // Each chip opens the same detail popup a tracker tile does,
              // backed by a virtual tracker derived from journal entries.
              _MacroStatsRow(
                totalEntries: analytics.totalJournalEntries(entries),
                totalWords: words,
                longestStreak: streak,
                analytics: analytics,
                entriesTracker: defaultTracker,
                streakTracker: buildStreakTracker(colorValue: accent),
                wordCountTracker: buildWordCountTracker(colorValue: accent),
                dreamLoggedTracker: showDreamStats
                    ? buildDreamLoggedTracker(colorValue: accent)
                    : null,
                dreamLoggedToday: dreamLoggedToday,
                workedOutTracker: showWorkoutStats
                    ? buildWorkedOutTracker(colorValue: accent)
                    : null,
                workedOutToday: workedOutToday,
              ),
              const SizedBox(height: 12),
              const MoodTrendCard(),
              // ── Tracker grid ──────────────────────────────────────────
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (gridTrackers.isEmpty)
                    const _EmptyTrackersCard()
                  else
                    _gridFor(
                      gridTrackers,
                      // The day too: the rows reckon "today" as they build,
                      // so a grid kept past midnight still ends on yesterday.
                      builtFrom: (
                        trackers,
                        showDefaultsInGrid,
                        accent,
                        today,
                        todayDay,
                      ),
                      analytics: analytics,
                    ),
                ],
              ),
              // Clears the floating New tracker button.
              const SizedBox(height: 80),
            ],
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('$e')),
      ),
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('$e')),
    );
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: GlassButton(
        tooltip: 'New tracker',
        label: 'New tracker',
        icon: const Icon(PhosphorIconsRegular.plus),
        onPressed: () => _createTracker(context, ref),
      ),
      body: body,
    );
  }

  Widget _gridFor(
    List<StatisticTracker> trackers, {
    required Object builtFrom,
    required AnalyticsService analytics,
  }) {
    final key = (builtFrom, analytics);
    final grid = _grid;
    if (grid != null && key == _gridBuiltFrom) return grid;
    _gridBuiltFrom = key;
    return _grid = _GridView(trackers: trackers, analytics: analytics);
  }

  Future<void> _createTracker(BuildContext context, WidgetRef ref) async {
    final result = await showVoyagerDialog<_TrackerDialogResult>(
      context: context,
      builder: (_) => const _TrackerDialog(),
    );
    if (result == null) return;
    final repository = ref.read(trackerRepositoryProvider);
    if (result.tracker.type == TrackerType.counter) {
      await repository.createCounter(
        result.tracker,
        startingValue: result.startingValue,
        deviceId: ref.read(deviceIdProvider),
      );
    } else {
      await repository.upsertTracker(result.tracker);
    }
    ref.invalidate(trackersProvider);
  }
}

// ---------------------------------------------------------------------------
// Macro Stats Row
// ---------------------------------------------------------------------------

class _MacroStatsRow extends StatelessWidget {
  const _MacroStatsRow({
    required this.totalEntries,
    required this.totalWords,
    required this.longestStreak,
    required this.analytics,
    required this.entriesTracker,
    required this.streakTracker,
    required this.wordCountTracker,
    this.dreamLoggedTracker,
    this.dreamLoggedToday = false,
    this.workedOutTracker,
    this.workedOutToday = false,
  });

  final int totalEntries;
  final int totalWords;
  final int longestStreak;
  final AnalyticsService analytics;

  /// The virtual trackers each chip drills into. Built by the caller so the
  /// chips and the popup agree on colour and identity.
  final StatisticTracker entriesTracker;
  final StatisticTracker streakTracker;
  final StatisticTracker wordCountTracker;

  /// Null when the "Show dream statistics in analytics" setting is off, in
  /// which case the 4th chip isn't rendered at all.
  final StatisticTracker? dreamLoggedTracker;
  final bool dreamLoggedToday;

  /// Null when the workout statistic toggle is off — same contract as
  /// [dreamLoggedTracker].
  final StatisticTracker? workedOutTracker;
  final bool workedOutToday;

  static const _minChipWidthWithIcon = 125.0;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final chipCount =
        4 +
        (dreamLoggedTracker == null ? 0 : 1) +
        (workedOutTracker == null ? 0 : 1);
    // Measured here, not in the chip: the row's [IntrinsicHeight] can't lay
    // out a [LayoutBuilder]. Five or six chips at the minimum window size
    // give the icon's room to the value.
    return LayoutBuilder(
      builder: (context, constraints) {
        // Fewer chips a row when a label's longest word wouldn't fit one, as
        // with large text on a phone: it broke mid-word, "Entri/es" (BUG-639).
        final labelStyle = Theme.of(context).textTheme.labelSmall;
        final scaler = MediaQuery.textScalerOf(context);
        var widestWord = 0.0;
        for (final word in _chipLabelWords) {
          final painter = TextPainter(
            text: TextSpan(text: word, style: labelStyle),
            textScaler: scaler,
            textDirection: Directionality.of(context),
          )..layout();
          widestWord = math.max(widestWord, painter.width);
          painter.dispose();
        }
        double widthFor(int perRow) =>
            (constraints.maxWidth - 10 * (perRow - 1)) / perRow;
        var perRow = chipCount;
        while (perRow > 1 && widthFor(perRow) - 30 < widestWord) {
          perRow--;
        }
        final chipWidth = widthFor(perRow);
        final showIcon =
            perRow == chipCount && chipWidth >= _minChipWidthWithIcon;
        final chips = <Widget>[
          _StatChip(
            label: 'Entries',
            value: compactNumberLabel(totalEntries),
            icon: PhosphorIconsRegular.notebook,
            accent: accent,
            showIcon: showIcon,
            onTap: () => _showStatisticDetail(
              context: context,
              tracker: entriesTracker,
              analytics: analytics,
            ),
          ),
          _StatChip(
            label: 'Words',
            value: compactNumberLabel(totalWords),
            icon: PhosphorIconsRegular.textAa,
            accent: accent,
            showIcon: showIcon,
            onTap: () => _showStatisticDetail(
              context: context,
              tracker: wordCountTracker,
              analytics: analytics,
            ),
          ),
          _StatChip(
            label: 'Best Streak',
            value:
                '${compactNumberLabel(longestStreak)} '
                '${longestStreak == 1 ? 'day' : 'days'}',
            icon: PhosphorIconsRegular.flame,
            accent: accent,
            showIcon: showIcon,
            onTap: () => _showStatisticDetail(
              context: context,
              tracker: streakTracker,
              analytics: analytics,
            ),
          ),
          _TasksChip(showIcon: showIcon),
          if (dreamLoggedTracker != null)
            _StatChip(
              label: 'Dream Today',
              value: dreamLoggedToday ? 'Yes' : 'No',
              icon: PhosphorIconsRegular.moonStars,
              accent: accent,
              showIcon: showIcon,
              onTap: () => _showStatisticDetail(
                context: context,
                tracker: dreamLoggedTracker!,
                analytics: analytics,
              ),
            ),
          if (workedOutTracker != null)
            _StatChip(
              label: 'Workout Today',
              value: workedOutToday ? 'Yes' : 'No',
              icon: PhosphorIconsRegular.barbell,
              accent: accent,
              showIcon: showIcon,
              onTap: () => _showStatisticDetail(
                context: context,
                tracker: workedOutTracker!,
                analytics: analytics,
              ),
            ),
        ];
        return Column(
          children: [
            for (var start = 0; start < chips.length; start += perRow) ...[
              if (start > 0) const SizedBox(height: 10),
              IntrinsicHeight(
                child: Row(
                  children: [
                    for (var i = start; i < start + perRow; i++) ...[
                      if (i > start) const SizedBox(width: 10),
                      // An empty slot keeps the last row's chips as wide as
                      // the others.
                      if (i < chips.length)
                        chips[i]
                      else
                        const Expanded(child: SizedBox()),
                    ],
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  /// Every word of every chip label, for the fit check above.
  static const _chipLabelWords = [
    'Entries',
    'Words',
    'Best',
    'Streak',
    'Tasks',
    'Dream',
    'Today',
    'Workout',
  ];
}

/// Open to-do tasks, opening a popup with the completed count too.
///
/// Watches the counts itself rather than through [AnalyticsPage]: every to-do
/// tick moves them, and the page stays mounted behind every other section,
/// so watching them at the page level would rebuild the whole page —
/// tracker grid and all — per tick while To-Do was in use.
class _TasksChip extends ConsumerWidget {
  const _TasksChip({required this.showIcon});

  final bool showIcon;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats = ref.watch(todoListStatsProvider.settled).valueOrNull;
    final open = stats?.values.fold<int>(0, (sum, stat) => sum + stat.active);
    return _StatChip(
      label: 'Tasks',
      value: open == null ? '—' : '${compactNumberLabel(open)} open',
      icon: PhosphorIconsRegular.listChecks,
      accent: Theme.of(context).colorScheme.primary,
      showIcon: showIcon,
      onTap: () => showVoyagerDialog<void>(
        context: context,
        builder: (_) => const _TasksDialog(),
      ),
    );
  }
}

class _TasksDialog extends ConsumerWidget {
  const _TasksDialog();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats = ref.watch(todoListStatsProvider.settled).valueOrNull;
    final open = stats?.values.fold<int>(0, (sum, stat) => sum + stat.active);
    final completed = stats?.values.fold<int>(
      0,
      (sum, stat) => sum + stat.completed,
    );
    String count(int? n) => n == null ? '—' : compactNumberLabel(n);
    final total = (open ?? 0) + (completed ?? 0);
    return AlertDialog(
      title: const Text('Tasks'),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _row(context, 'Open tasks', count(open)),
            _row(context, 'Completed tasks', count(completed)),
            _row(
              context,
              'Completion rate',
              total == 0
                  ? '—'
                  : '${(completed! / total * 100).toStringAsFixed(0)}%',
            ),
          ],
        ),
      ),
      actions: [
        GlassButton(
          dense: true,
          onPressed: () => Navigator.pop(context),
          label: 'Close',
        ),
      ],
    );
  }

  Widget _row(BuildContext context, String label, String value) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: theme.textTheme.bodyMedium),
          Text(
            value,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.bold,
              color: theme.colorScheme.primary,
            ),
          ),
        ],
      ),
    );
  }
}

class _StatChip extends StatelessWidget {
  const _StatChip({
    required this.label,
    required this.value,
    required this.icon,
    required this.accent,
    this.onTap,
    this.showIcon = true,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color accent;
  final VoidCallback? onTap;
  final bool showIcon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Expanded(
      child: Material(
        color: accent.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Ink(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: accent.withValues(alpha: 0.18)),
            ),
            child: Row(
              children: [
                if (showIcon) ...[
                  Icon(icon, size: 18, color: accent),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      // Shrinks rather than lose its end in a narrow chip.
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          value,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                        ),
                      ),
                    ],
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

class _EmptyTrackersCard extends StatelessWidget {
  const _EmptyTrackersCard();

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Icon(
              PhosphorIconsRegular.chartBar,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Text(
                'No trackers yet. Create one to start logging custom stats.',
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Grid View — Sparkline Stack + Heatmap Grid
// ---------------------------------------------------------------------------

class _GridView extends StatelessWidget {
  const _GridView({required this.trackers, required this.analytics});

  final List<StatisticTracker> trackers;
  final AnalyticsService analytics;

  @override
  Widget build(BuildContext context) {
    final consecutive = trackers
        .where((t) => t.effectiveTrackingStyle == TrackerStyle.consecutive)
        .toList();
    final heatmap = trackers
        .where((t) => t.effectiveTrackingStyle != TrackerStyle.consecutive)
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (consecutive.isNotEmpty) ...[
          _SectionLabel(
            icon: PhosphorIconsRegular.chartLineUp,
            label: 'Consecutive',
          ),
          const SizedBox(height: 8),
          _SparklineStack(trackers: consecutive, analytics: analytics),
          if (heatmap.isNotEmpty) ...[
            const SizedBox(height: 16),
            const Divider(height: 1),
            const SizedBox(height: 16),
          ],
        ],
        if (heatmap.isNotEmpty) ...[
          _SectionLabel(
            icon: PhosphorIconsRegular.squaresFour,
            label: 'Heatmap',
          ),
          const SizedBox(height: 8),
          _HeatmapGrid(trackers: heatmap, analytics: analytics),
        ],
      ],
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Icon(icon, size: 14, color: theme.colorScheme.onSurfaceVariant),
        const SizedBox(width: 6),
        Text(
          label.toUpperCase(),
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            letterSpacing: 1.0,
          ),
        ),
      ],
    );
  }
}

/// Makes a whole grid tile — the full bar out to the right edge, not just its
/// label — both the hover target and the tap target for opening [tracker]'s
/// detail popup.
///
/// The tap target sits *behind* the tile's content. The chart and the heatmap
/// squares handle their own taps (which mean "edit this period's value"), so
/// only taps landing in the surrounding chrome fall through to here — one
/// gesture can't mean two things.
///
/// [dragIndex], when set, also makes that same chrome the drag handle for
/// reordering the row at that index: press and hold the chrome to drag, press
/// and release it to open the detail popup. Both gestures hang off the
/// *behind* layer deliberately, so the split follows the hit test rather than
/// a timer — anything the content above claims (the sparkline, a heatmap
/// square) never reaches this layer at all and so can neither drag the row nor
/// open the detail popup. That's what leaves a press on the sparkline itself
/// free to mean "edit this period", however long it's held: fl_chart registers
/// its own tap *and* long-press recognizers, so it wins the pointer over the
/// plot either way.
///
/// Hover is the opposite: its [MouseRegion] sits above everything and doesn't
/// absorb events, because a highlight driven from behind the content would
/// blink out every time the pointer crossed the chart or a square.
///
/// The tile's fill and border come in through [decoration] and are painted by
/// *this* widget, in a layer of their own below the gestures, rather than by
/// the content [builder] returns. That split isn't cosmetic: a decoration is
/// opaque to hit testing wherever its shape covers
/// ([RenderDecoratedBox.hitTestSelf] asks [BoxDecoration.hitTest], which
/// answers for the shape and ignores how transparent the paint is). A
/// decorated `Container` in the content layer therefore swallowed every
/// pointer that landed on chrome before it could reach the layer beneath —
/// which is the whole tile except the chart and the squares, i.e. exactly the
/// region that is supposed to open the popup and start a drag. Neither
/// gesture fired anywhere.
class _StatTile extends ConsumerStatefulWidget {
  const _StatTile({
    required this.tracker,
    required this.analytics,
    required this.decoration,
    required this.builder,
    this.dragIndex,
    this.menuItems = const [],
  });

  final StatisticTracker tracker;
  final AnalyticsService analytics;

  /// Right-click menu items shown on the tile's chrome (the same press-and-hold
  /// drag handle region — never the sparkline or heatmap squares). Empty to
  /// disable the context menu (e.g. built-in default trackers).
  final List<ContextMenuItem> menuItems;

  /// The tile's fill and border for the current hover state. Painted behind
  /// the gesture layer — see the note on hit testing above.
  final BoxDecoration Function(bool hovered) decoration;

  /// The tile's content, *without* a decoration of its own.
  final Widget Function(BuildContext context, bool hovered) builder;

  /// This row's position in its reorderable list, or null when the row isn't
  /// reorderable (or reorders from its own handle elsewhere).
  final int? dragIndex;

  @override
  ConsumerState<_StatTile> createState() => _StatTileState();
}

class _StatTileState extends ConsumerState<_StatTile>
    with SingleTickerProviderStateMixin {
  bool _hovered = false;

  /// Swells in and slowly fades once a reveal has scrolled here, to pick the
  /// row out. Made on the first reveal: most tiles never need one.
  AnimationController? _flash;
  Animation<double>? _flashOpacity;

  /// Quick to rise, a moment at full, then a long settle — so it reads as the
  /// row being pointed at rather than a light switched on and off.
  static final _flashCurve = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween(
        begin: 0.0,
        end: 1.0,
      ).chain(CurveTween(curve: Curves.easeOutCubic)),
      weight: 18,
    ),
    TweenSequenceItem(tween: ConstantTween(1.0), weight: 17),
    TweenSequenceItem(
      tween: Tween(
        begin: 1.0,
        end: 0.0,
      ).chain(CurveTween(curve: Curves.easeInOutCubic)),
      weight: 65,
    ),
  ]);

  @override
  void dispose() {
    _flash?.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    // A request made before this row mounted, e.g. while trackers loaded.
    _reveal(ref.read(revealTrackerRequestProvider));
  }

  /// Answers a tap on this tracker in the inbox's Log stats section: scrolls
  /// the page so this row sits mid-screen, then flashes it. After the frame,
  /// so the route change that came with the request has laid the page out.
  void _reveal(String? trackerId) {
    if (trackerId != widget.tracker.id) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      ref.read(revealTrackerRequestProvider.notifier).state = null;
      // Once the page has arrived: scrolled as it crossfades in, the whole
      // page repaints under the departing one's fade.
      await shellBranchSwitchSettled();
      if (!mounted) return;
      await Scrollable.ensureVisible(
        context,
        alignment: 0.5,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
      // A beat after the scroll settles, so the eye has landed first.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      if (!mounted) return;
      if (_flash == null) {
        final flash = AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 1100),
        );
        setState(() {
          _flash = flash;
          _flashOpacity = _flashCurve.animate(flash);
        });
      }
      unawaited(_flash!.forward(from: 0));
    });
  }

  Color get _flashColor => paletteColor(widget.tracker.colorValue, context);

  @override
  Widget build(BuildContext context) {
    ref.listen<String?>(revealTrackerRequestProvider, (_, id) => _reveal(id));
    Widget tapTarget = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _showStatisticDetail(
        context: context,
        tracker: widget.tracker,
        analytics: widget.analytics,
      ),
    );
    final dragIndex = widget.dragIndex;
    if (dragIndex != null) {
      tapTarget = QuickDelayedDragStartListener(
        index: dragIndex,
        child: tapTarget,
      );
    }
    // Right-click menu lives on this same behind-the-content chrome layer, so it
    // fires only where a drag/tap does — never over the sparkline or squares,
    // which claim the pointer above and so never reach here.
    if (widget.menuItems.isNotEmpty) {
      tapTarget = ContextMenuRegion(items: widget.menuItems, child: tapTarget);
    }
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Stack(
        children: [
          // Bottom of the stack: the tile's fill and border, held clear of
          // hit testing so they can't intercept the gestures below them.
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(decoration: widget.decoration(_hovered)),
            ),
          ),
          if (_flashOpacity case final flashOpacity?)
            Positioned.fill(
              child: IgnorePointer(
                child: FadeTransition(
                  opacity: flashOpacity,
                  // The tile's own hover look, stronger: the row lighting up
                  // as if pointed at, not a box laid over it.
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: _flashColor.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: _flashColor.withValues(alpha: 0.5),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          // Hit-tested only where the content above doesn't claim the pointer.
          Positioned.fill(child: tapTarget),
          widget.builder(context, _hovered),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Sparkline Stack
// ---------------------------------------------------------------------------

/// The consecutive section's rows, as one flat freely-reorderable list.
///
/// Unlike the heatmap — which splits into starred and per-cadence buckets —
/// consecutive trackers reorder as a single group, so a row can be dragged
/// anywhere in the section regardless of its cadence.
///
/// Dragging starts on a *long press anywhere* on the row rather than from a
/// handle. A row is almost entirely chart, and the chart already claims plain
/// hover (tooltip) and plain tap (edit that period); requiring the press to be
/// held is what keeps those three gestures distinguishable on one surface.
class _SparklineStack extends ConsumerStatefulWidget {
  const _SparklineStack({required this.trackers, required this.analytics});

  final List<StatisticTracker> trackers;
  final AnalyticsService analytics;

  @override
  ConsumerState<_SparklineStack> createState() => _SparklineStackState();
}

class _SparklineStackState extends ConsumerState<_SparklineStack> {
  late List<StatisticTracker> _items;

  @override
  void initState() {
    super.initState();
    _items = List.of(widget.trackers)..sort(compareTrackerOrder);
  }

  @override
  void didUpdateWidget(covariant _SparklineStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_sameTrackerIds(widget.trackers, _items)) {
      // Membership changed (tracker added, removed, or switched tracking
      // style) — adopt the incoming set outright.
      _items = List.of(widget.trackers)..sort(compareTrackerOrder);
      return;
    }
    // Same membership: refresh the tracker objects (an edited name or colour)
    // while preserving the current local order, so an in-flight reorder's
    // optimistic UI isn't reverted by an unrelated rebuild before the write
    // finishes.
    final byId = {for (final t in widget.trackers) t.id: t};
    _items = [for (final t in _items) byId[t.id] ?? t];
  }

  /// The most recent [_persist] pass, so a second drag chains onto it rather
  /// than racing it. Two passes overlapping is what let a stale `sortOrder`
  /// skip a write that was still needed.
  Future<void>? _persistInFlight;

  void _handleReorder(int oldIndex, int newIndex) {
    setState(() {
      final item = _items.removeAt(oldIndex);
      _items.insert(newIndex, item);
    });
    _persistInFlight = (_persistInFlight ?? Future<void>.value())
        .then((_) => _persist())
        // A failed pass must not poison the chain — every later drag hangs off
        // it — and an unawaited rejected future is an unhandled async error.
        .catchError((Object error, StackTrace stack) {
          FlutterError.reportError(
            FlutterErrorDetails(
              exception: error,
              stack: stack,
              library: 'analytics',
              context: ErrorDescription('persisting tracker order'),
            ),
          );
        });
    unawaited(_persistInFlight);
  }

  Future<void> _persist() async {
    final repo = ref.read(trackerRepositoryProvider);
    // Snapshotted: [_handleReorder] mutates `_items` in place, so reading it
    // across the awaits below would let a drag landing mid-pass splice rows
    // into `next` out of two different orders.
    final pass = List<StatisticTracker>.of(_items);
    final next = <StatisticTracker>[];
    for (var i = 0; i < pass.length; i++) {
      if (pass[i].sortOrder == i) {
        next.add(pass[i]);
        continue;
      }
      final saved = pass[i].copyWith(sortOrder: i);
      await repo.upsertTracker(saved);
      // Kept in step with disk. The loop used to write a `copyWith` copy and
      // discard it, so `_items[i].sortOrder` went on reporting its pre-drag
      // value until the provider refetch landed — and a second drag arriving
      // in that window compared its new index against that stale number,
      // skipping writes the row still needed and leaving the persisted order
      // different from the one on screen.
      next.add(saved);
    }
    // Only adopt when nothing moved while this pass ran; otherwise the pass
    // chained behind it owns the newer order.
    if (mounted && _sameTrackerOrder(_items, pass)) {
      setState(() => _items = next);
    }
    ref.invalidate(trackersProvider);
  }

  @override
  Widget build(BuildContext context) {
    // The section is mounted only while a consecutive tracker exists, so
    // creating the first one (or undoing the delete of the last) mounts this
    // list fresh into a page that is already scrolled — see
    // [ScrollOffsetIsolate].
    return ScrollOffsetIsolate(
      child: ReorderableListView(
        primary: false,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        buildDefaultDragHandles: false,
        onReorderItem: _handleReorder,
        onReorderStart: (_) =>
            ref.read(_heatmapDraggingProvider.notifier).state = true,
        onReorderEnd: (_) =>
            ref.read(_heatmapDraggingProvider.notifier).state = false,
        proxyDecorator: (child, index, animation) =>
            Material(type: MaterialType.transparency, child: child),
        children: [
          for (var i = 0; i < _items.length; i++)
            _SparklineRow(
              key: ValueKey(_items[i].id),
              tracker: _items[i],
              analytics: widget.analytics,
              // The drag handle is the row's chrome, not the whole row — see
              // [_StatTile]. Wrapping the row itself would have made a hold on
              // the sparkline drag it, stealing the press that means "edit this
              // period".
              dragIndex: i,
            ),
        ],
      ),
    );
  }
}

class _SparklineRow extends ConsumerWidget {
  const _SparklineRow({
    super.key,
    required this.tracker,
    required this.analytics,
    this.dragIndex,
  });

  final StatisticTracker tracker;
  final AnalyticsService analytics;
  final int? dragIndex;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final valuesAsync = ref.watch(trackerValuesProvider(tracker.id).settled);
    final theme = Theme.of(context);
    final color = paletteColor(tracker.colorValue, context);
    final promptService = ref.watch(periodicPromptServiceProvider);
    // Captured here rather than closed over: this is a [ConsumerWidget], so
    // its `ref` is its element and is only valid while that element is
    // mounted — but the editor's onSaved fires from the popover's completion,
    // which can outlive the row. See [trackerCacheInvalidatorProvider].
    final invalidateTrackerCache = ref.read(trackerCacheInvalidatorProvider);

    // The gap between rows lives outside the tile, so the tile's own
    // decoration and gesture layers ([_StatTile]) line up exactly with each
    // other and stop at the visible edge rather than running into the gap.
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: _StatTile(
        tracker: tracker,
        analytics: analytics,
        menuItems: _statTileMenuItems(
          context: context,
          ref: ref,
          tracker: tracker,
        ),
        // Around the sparkline: short press opens the detail popup, hold drags
        // the row. On the sparkline itself both gestures belong to the chart
        // and mean "edit this period".
        dragIndex: dragIndex,
        // Unbordered at rest, like [_HeatmapRow]: the tint alone is enough to
        // read the tile as a card, and the outline drew a box around the
        // tracker's name that nothing else in the list has. It comes back on
        // hover, where it is saying something.
        decoration: (hovered) => BoxDecoration(
          color: color.withValues(alpha: hovered ? 0.12 : 0.06),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: hovered ? color.withValues(alpha: 0.35) : Colors.transparent,
          ),
        ),
        builder: (context, hovered) {
          // Opening the detail popup is handled by the whole-tile hitbox in
          // [_StatTile], so nothing here needs its own tap target — and
          // [IgnorePointer] is what lets that hitbox see the press at all,
          // since a [Text] hit-tests as opaque ([RenderParagraph.hitTestSelf]
          // is unconditionally true) and would otherwise make the entire label
          // column a dead zone.
          Widget labels({required int nameLines}) => IgnorePointer(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  tracker.name,
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: nameLines,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),
                // Deliberately quieter than the name above it: the cadence is
                // context, not the row's identity, and at full strength it
                // competed with the tracker's name.
                Text(
                  tracker.cadence.name,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontSize: 10,
                    color: theme.colorScheme.onSurfaceVariant.withValues(
                      alpha: 0.6,
                    ),
                  ),
                ),
              ],
            ),
          );
          final chart = valuesAsync.when(
            data: (values) {
              final now = DateTime.now();
              final todayPeriod = promptService.trackerPeriodStartFor(
                now,
                tracker.cadence,
              );
              // Start of the period [i] periods before the current one.
              // Calendar days throughout, so every start is local
              // midnight of a real date rather than 23:00 the evening
              // before. See [addCalendarDays].
              DateTime periodsBack(int i) => switch (tracker.cadence) {
                TrackerCadence.daily => addCalendarDays(todayPeriod, -i),
                TrackerCadence.weekly => addCalendarDays(todayPeriod, -i * 7),
                TrackerCadence.monthly => DateTime(
                  todayPeriod.year,
                  todayPeriod.month - i,
                  1,
                ),
                TrackerCadence.yearly => DateTime(todayPeriod.year - i, 1, 1),
              };
              // The window runs from the start of the period
              // [_sparklinePeriods] back to the start of the current one
              // — the day a reading for it is plotted on — so both edges
              // are period starts and carry a label. Everything below
              // measures x as a day offset from [from].
              final from = periodsBack(_sparklinePeriods);
              final totalDays = calendarDaysBetween(from, todayPeriod);
              final spots = analytics.interpolateConsecutive(
                values: values,
                from: from,
                to: todayPeriod,
                // Cover the whole window, not just the default first 365
                // days — otherwise the longer monthly/yearly spans draw only
                // their first year of data, squished onto the left edge.
                maxDays: totalDays,
                upperBound: tracker.integerCap,
                holdBeforeFirst: tracker.fitAxisToData,
              );
              // Period-start anchors across the window, drawn as an
              // invisible zero-height line. fl_chart only hit-tests near a
              // bar's spots, so these let the user tap the sparkline to enter
              // data even when it has no values yet — the chart renders (axes
              // + gridlines) instead of a dead "No data" label.
              final anchors = <FlSpot>[];
              // Every period boundary the window touches, including the
              // one period that opens before it: the window's leading
              // days belong to that period, and [sparklinePeriodAnchorX]
              // splits hover zones on these boundaries.
              final periodStarts = <double>[];
              // Labels every [_sparklineLabelStep] periods, gridlines
              // halfway between them, both on period starts: months and
              // years aren't a fixed number of days, so a fixed-interval
              // axis drifted off the periods it named — a "Nov 29" tick
              // whose hover read December.
              final axisLabels = <({double x, String text})>[];
              final gridXs = <double>[];
              for (var i = 0; ; i++) {
                final periodStart = periodsBack(i);
                final x = calendarDaysBetween(from, periodStart);
                periodStarts.add(x.toDouble());
                if (x < 0) break;
                anchors.add(FlSpot(x.toDouble(), 0));
                if (i % _sparklineLabelStep == 0) {
                  axisLabels.add((
                    x: x.toDouble(),
                    text: _sparklineAxisDate(periodStart, tracker.cadence),
                  ));
                }
                // The edges have the axis border, or nothing, already.
                if (i % (_sparklineLabelStep ~/ 2) == 0 &&
                    i != 0 &&
                    i != _sparklinePeriods) {
                  gridXs.add(x.toDouble());
                }
              }
              final anchorSpots = anchors.reversed.toList();
              final ascendingPeriodStarts = periodStarts.reversed.toList();
              DateTime periodStartOf(DateTime date) =>
                  promptService.trackerPeriodStartFor(date, tracker.cadence);
              // Round the axis out to whole steps so the compact tile shows
              // three evenly spaced, round gridlines instead of an arbitrary
              // 15% headroom above the peak.
              final (
                minY: axisMinY,
                maxY: axisMaxY,
                step: yStep,
              ) = sparklineYAxis(
                spots.map((s) => s.y),
                _sparklineGridLines,
                fitToData: tracker.fitAxisToData,
              );
              // Headroom past the outer gridlines, kept off their labels.
              final yPad = (axisMaxY - axisMinY) * chartYHeadroom;
              final minY = axisMinY - yPad;
              final maxY = axisMaxY + yPad;
              // fl_chart lays the axis titles out *around* the plot
              // (`FlTitlesData.allSidesPadding`), so the plot area is this
              // widget's box inset by whatever each axis reserves — top and
              // right show no titles and so reserve nothing. Hoisted here
              // because the hover bubble maps the touched spot back to a
              // pixel position and has to do it with the very numbers the
              // chart drew with.
              final leftReserved = axisReservedSize(
                -axisMinY > axisMaxY ? axisMinY : axisMaxY,
                9,
                8,
              );
              const bottomReserved = 26.0;
              // Pinned to the window rather than left to fl_chart to infer
              // from the data, for the same reason: an inferred domain the
              // bubble (or the axis labels) had to guess at is one they
              // could guess wrong.
              const minX = 0.0;
              final maxX = totalDays.toDouble();
              // One reading per period, not one per day — see
              // [sparklinePeriodAnchorX].
              double snapX(double rawX) => sparklinePeriodAnchorX(
                rawX: rawX,
                from: from,
                values: values,
                periodStartOf: periodStartOf,
                spots: spots,
                periodStarts: ascendingPeriodStarts,
              );
              return _SparklineTouchScope(
                builder: (context, touch, onTouchChanged, bubbleKeys) {
                  final touchedIndex = touchedSpotIndex(spots, touch?.x);
                  // Hoisted so the touched-spot indicator below can
                  // reference the very same bar instance it's drawn
                  // against.
                  final dataBar = LineChartBarData(
                    spots: spots,
                    isCurved: true,
                    // Keeps the rendered cubic from overshooting past
                    // its own (already range-clamped) spots — see the
                    // detail chart's copy of this for the full why.
                    preventCurveOverShooting: true,
                    color: color.withValues(alpha: 0.9),
                    barWidth: 1.5,
                    dotData: const FlDotData(show: false),
                    belowBarData: _sparklineFill(color),
                    showingIndicators: touchedIndex < 0
                        ? const []
                        : [touchedIndex],
                  );
                  final chart = LineChart(
                    LineChartData(
                      // fl_chart's own tooltip stays off: the bubble is
                      // drawn by [_sparklineHoverBubble] instead, so it
                      // is literally the heatmap's. The indicator line
                      // on the touched spot is a separate setting
                      // ([LineChartBarData.showingIndicators]) and is
                      // still on.
                      showingTooltipIndicators: const [],
                      lineTouchData: LineTouchData(
                        handleBuiltInTouches: false,
                        // Large threshold so hovering anywhere between two
                        // interpolated points still resolves to the nearest
                        // spot instead of leaving "dead" gaps with no tooltip.
                        touchSpotThreshold: 10000,
                        touchCallback:
                            (FlTouchEvent event, LineTouchResponse? response) {
                              _recordSparklineTouch(
                                event,
                                response,
                                onTouchChanged,
                                snapX: snapX,
                              );
                              _openSparklinePeriodEditor(
                                event: event,
                                response: response,
                                context: context,
                                tracker: tracker,
                                from: from,
                                values: values,
                                periodStartOf: periodStartOf,
                                bubbleKeys: bubbleKeys,
                                color: color,
                                onTouchChanged: onTouchChanged,
                                series: spots,
                                snapX: snapX,
                                onSaved: () =>
                                    invalidateTrackerCache(tracker.id),
                              );
                            },
                      ),
                      minX: minX,
                      maxX: maxX,
                      minY: minY,
                      maxY: maxY,
                      // Vertical gridlines sit on period starts, which
                      // fl_chart's fixed-interval grid can't place.
                      extraLinesData: ExtraLinesData(
                        extraLinesOnTop: false,
                        verticalLines: [
                          for (final x in gridXs)
                            VerticalLine(
                              x: x,
                              color: theme.colorScheme.outline.withValues(
                                alpha: 0.1,
                              ),
                              strokeWidth: 1,
                            ),
                        ],
                      ),
                      gridData: FlGridData(
                        show: true,
                        drawVerticalLine: false,
                        horizontalInterval: yStep,
                        getDrawingHorizontalLine: (_) => FlLine(
                          color: theme.colorScheme.outline.withValues(
                            alpha: 0.1,
                          ),
                          strokeWidth: 1,
                        ),
                      ),
                      titlesData: FlTitlesData(
                        rightTitles: const AxisTitles(
                          sideTitles: SideTitles(showTitles: false),
                        ),
                        topTitles: const AxisTitles(
                          sideTitles: SideTitles(showTitles: false),
                        ),
                        // Both axes hold their labels off the plot with
                        // [SideTitleWidget.space]. Without it the "0" on the Y
                        // axis and the first date on the X axis butt up against
                        // the corner and read as one run-together number.
                        leftTitles: AxisTitles(
                          sideTitles: SideTitles(
                            showTitles: true,
                            reservedSize: leftReserved,
                            interval: yStep,
                            minIncluded: false,
                            maxIncluded: false,
                            getTitlesWidget: (v, meta) => SideTitleWidget(
                              meta: meta,
                              space: 8,
                              child: Text(
                                compactNumberLabel(v),
                                maxLines: 1,
                                softWrap: false,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  fontSize: 9,
                                ),
                              ),
                            ),
                          ),
                        ),
                        // Only reserves the strip: the dates in it are
                        // drawn by [_sparklineAxisLabels], on period
                        // starts. The interval just keeps fl_chart from
                        // asking for a title per day.
                        bottomTitles: AxisTitles(
                          sideTitles: SideTitles(
                            showTitles: true,
                            reservedSize: bottomReserved,
                            interval: maxX,
                            getTitlesWidget: (_, _) => const SizedBox.shrink(),
                          ),
                        ),
                      ),
                      borderData: FlBorderData(
                        show: true,
                        border: Border(
                          bottom: BorderSide(
                            color: VoyagerColors.of(context).strongHairline,
                            width: 1,
                          ),
                          left: BorderSide(
                            color: VoyagerColors.of(context).strongHairline,
                            width: 1,
                          ),
                        ),
                      ),
                      lineBarsData: [
                        // barIndex 0 — invisible hit-test anchors.
                        LineChartBarData(
                          spots: anchorSpots,
                          color: Colors.transparent,
                          barWidth: 0,
                          dotData: const FlDotData(show: false),
                        ),
                        // barIndex 1 — the real data curve.
                        dataBar,
                      ],
                    ),
                  );
                  return _sparklineHoverBubble(
                    chart: _sparklineAxisLabels(
                      chart: chart,
                      labels: axisLabels,
                      minX: minX,
                      maxX: maxX,
                      leftReserved: leftReserved,
                      bottomReserved: bottomReserved,
                      space: 8,
                      style: theme.textTheme.labelSmall?.copyWith(fontSize: 8),
                    ),
                    touch: touch,
                    spots: spots,
                    minX: minX,
                    maxX: maxX,
                    minY: minY,
                    maxY: maxY,
                    leftReserved: leftReserved,
                    bottomReserved: bottomReserved,
                    from: from,
                    values: values,
                    tracker: tracker,
                    periodStartOf: periodStartOf,
                    color: color,
                    keys: bubbleKeys,
                  );
                },
              );
            },
            loading: () => const Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
            error: (_, __) => const SizedBox.expand(),
          );
          // A counter's running total, changed for today. The buttons claim
          // their own presses, so neither reaches [_StatTile]'s
          // popup-and-drag layer behind them.
          final stepper = tracker.type == TrackerType.counter
              ? Center(
                  child: CounterStepper(
                    value:
                        valuesAsync.valueOrNull?.lastOrNull?.intValue
                            ?.round() ??
                        0,
                    color: color,
                    textStyle: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                    iconSize: 18,
                    onStep: switch (ref.watch(counterStepProvider)) {
                      final step? => (delta) {
                        unawaited(step(tracker.id, DateTime.now(), delta));
                      },
                      null => null,
                    },
                  ),
                )
              : null;
          final edit = Align(
            alignment: Alignment.centerRight,
            child: IconButton(
              icon: Icon(
                PhosphorIconsRegular.pencilSimple,
                size: 16,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              padding: EdgeInsets.zero,
              constraints: kMinTouchTarget,
              tooltip: 'Edit tracker',
              onPressed: () async {
                final updated = await showVoyagerDialog<_TrackerDialogResult>(
                  context: context,
                  builder: (_) => _TrackerDialog(tracker: tracker),
                );
                if (updated == null) return;
                await ref
                    .read(trackerRepositoryProvider)
                    .upsertTracker(updated.tracker);
                ref.invalidate(trackersProvider);
              },
            ),
          );
          return LayoutBuilder(
            builder: (context, constraints) {
              // On a phone the chart gets a line of its own under the name:
              // beside a 140 dp name column it was ~65 dp for 30 days, and a
              // counter's stepper pushed the pencil out of the card
              // (BUG-626, BUG-627).
              if (constraints.maxWidth < _sparklineStackedBelow) {
                return Container(
                  height: 184,
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Taller with large text, rather than overflowing.
                      ConstrainedBox(
                        constraints: const BoxConstraints(
                          minHeight: kMinInteractiveDimension,
                        ),
                        child: IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(child: labels(nameLines: 1)),
                              ?stepper,
                              edit,
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Expanded(child: chart),
                    ],
                  ),
                );
              }
              return Container(
                height: 120,
                padding: const EdgeInsets.all(12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(width: 140, child: labels(nameLines: 2)),
                    const SizedBox(width: 12),
                    Expanded(child: chart),
                    if (stepper != null) ...[const SizedBox(width: 8), stepper],
                    const SizedBox(width: 12),
                    edit,
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Heatmap Grid
// ---------------------------------------------------------------------------

/// Largest recorded [TrackerValue.intValue] between [fromYear] and [toYear]
/// inclusive, floored at 1.
///
/// Heatmap shading normalises against the window that is actually on screen.
/// [AnalyticsService.rollingMax] measures back from `DateTime.now()` instead,
/// but all three detail calendars page arbitrarily far into the past — so a
/// year that peaked higher than the recent window rendered uniformly maxed
/// (every reading clamping at full alpha) and one that peaked lower rendered
/// washed out. [_HeatmapRow] already derives its window from what it draws.
double _maxIntInYears(List<TrackerValue> values, int fromYear, int toYear) {
  var max = 1.0;
  for (final value in values) {
    final year = value.periodStart.year;
    if (year < fromYear || year > toYear) continue;
    final reading = value.intValue;
    if (reading != null && reading > max) max = reading;
  }
  return max;
}

/// A tracker's recorded values, indexed by calendar day for the detail
/// calendars' cells.
///
/// Every cell used to run two independent O(n) passes over the tracker's
/// entire history: a `firstWhere` for its own record, and a second full scan
/// inside [AnalyticsService.heatmapIntensity], which falls back to counting
/// `allValues` when [hasSingleIntValue] isn't supplied. [_YearHeatmapCalendar]
/// draws 504 cells, so opening one year cost ~1000 linear scans — around 735k
/// comparisons for a two-year-old daily tracker — synchronously on the UI
/// isolate, and again on every paging chevron. [_HeatmapRow] hoisted exactly
/// this out for the grid; the detail calendars never got the same treatment.
///
/// First-wins on duplicate days, matching the `firstWhere`s this replaces and
/// the rule `resolveSparklinePeriod` documents for the same situation.
/// [d] at local midnight — the canonical form every period-start lookup in
/// this feature compares on.
DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

class _TrackerValueIndex {
  _TrackerValueIndex(List<TrackerValue> values)
    : byDay = _indexByDay(values),
      hasSingleIntValue = values.where((v) => v.intValue != null).length == 1;

  static Map<DateTime, TrackerValue> _indexByDay(List<TrackerValue> values) {
    final byDay = <DateTime, TrackerValue>{};
    for (final value in values) {
      byDay.putIfAbsent(dateOnly(value.periodStart), () => value);
    }
    return byDay;
  }

  final Map<DateTime, TrackerValue> byDay;

  /// Precomputed once per calendar rather than per cell — see
  /// [AnalyticsService.heatmapIntensity].
  final bool hasSingleIntValue;

  /// The record filed under [date]'s calendar day, or null.
  TrackerValue? operator [](DateTime date) => byDay[dateOnly(date)];
}

bool _sameTrackerIds(List<StatisticTracker> a, List<StatisticTracker> b) {
  if (a.length != b.length) return false;
  final ids = a.map((t) => t.id).toSet();
  return b.every((t) => ids.contains(t.id));
}

/// Same trackers in the same positions — order-sensitive, unlike
/// [_sameTrackerIds], because a reorder changes only the order.
bool _sameTrackerOrder(List<StatisticTracker> a, List<StatisticTracker> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i].id != b[i].id) return false;
  }
  return true;
}

/// Moves [tracker] to the end of its new group (the starred group if newly
/// starred, otherwise back into its cadence group) when its star is toggled.
Future<void> _toggleTrackerStar(
  WidgetRef ref,
  StatisticTracker tracker,
  List<StatisticTracker> allTrackers,
) async {
  final starring = !tracker.starred;
  final siblings = starring
      ? allTrackers.where((t) => t.starred)
      : allTrackers.where(
          (t) =>
              !t.starred && t.cadence == tracker.cadence && t.id != tracker.id,
        );
  var maxOrder = -1;
  for (final t in siblings) {
    if (t.sortOrder > maxOrder) maxOrder = t.sortOrder;
  }
  await ref
      .read(trackerRepositoryProvider)
      .upsertTracker(
        tracker.copyWith(starred: starring, sortOrder: maxOrder + 1),
      );
  ref.invalidate(trackersProvider);
}

String _cadenceLabel(TrackerCadence cadence) {
  final name = cadence.name;
  return name[0].toUpperCase() + name.substring(1);
}

/// A faint horizontal rule separating groups (starred vs. time-period, or
/// between adjacent time periods) in the heatmap grid. When [label] is set
/// (the name of the section that follows), the rule is cut in the middle
/// to make room for it instead of running underneath the text.
class _HeatmapGroupDivider extends StatelessWidget {
  const _HeatmapGroupDivider({this.label});

  final String? label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lineColor = VoyagerColors.of(context).chartGrid;
    if (label == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Container(height: 1, color: lineColor),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          Expanded(child: Container(height: 1, color: lineColor)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(
              label!,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          Expanded(child: Container(height: 1, color: lineColor)),
        ],
      ),
    );
  }
}

class _HeatmapGrid extends ConsumerWidget {
  const _HeatmapGrid({required this.trackers, required this.analytics});

  final List<StatisticTracker> trackers;
  final AnalyticsService analytics;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Built-in default trackers (e.g. Journal Entries) are virtual and
    // read-only: they can't be starred or reordered, so they're rendered as
    // pinned rows above the reorderable buckets rather than inside one.
    final defaults = trackers.where((t) => t.isDefault).toList();
    final userTrackers = trackers.where((t) => !t.isDefault).toList();

    final starred = userTrackers.where((t) => t.starred).toList()
      ..sort(compareTrackerOrder);

    final byCadence = <TrackerCadence, List<StatisticTracker>>{};
    for (final t in userTrackers.where((t) => !t.starred)) {
      byCadence.putIfAbsent(t.cadence, () => []).add(t);
    }
    for (final group in byCadence.values) {
      group.sort(compareTrackerOrder);
    }
    final cadenceGroups = TrackerCadence.values
        .where((c) => byCadence.containsKey(c))
        .toList();

    void toggleStar(StatisticTracker tracker) {
      unawaited(_toggleTrackerStar(ref, tracker, userTrackers));
    }

    final sections = <Widget>[];
    for (final tracker in defaults) {
      sections.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: _HeatmapRow(
            key: ValueKey(tracker.id),
            tracker: tracker,
            analytics: analytics,
            onToggleStar: () {},
          ),
        ),
      );
    }
    if (defaults.isNotEmpty &&
        (starred.isNotEmpty || cadenceGroups.isNotEmpty)) {
      sections.add(const _HeatmapGroupDivider());
    }
    if (starred.isNotEmpty) {
      // No band behind this group: sitting at the top of the list is what
      // marks it as starred, and the tinted panel it used to sit on shifted
      // every square's apparent colour against the rest of the heatmap.
      sections.add(
        _HeatmapBucket(
          key: const ValueKey('starred'),
          trackers: starred,
          analytics: analytics,
          onToggleStar: toggleStar,
        ),
      );
      if (cadenceGroups.isNotEmpty) {
        sections.add(
          _HeatmapGroupDivider(label: _cadenceLabel(cadenceGroups.first)),
        );
      }
    }
    for (var gi = 0; gi < cadenceGroups.length; gi++) {
      if (gi > 0) {
        sections.add(
          _HeatmapGroupDivider(label: _cadenceLabel(cadenceGroups[gi])),
        );
      }
      sections.add(
        _HeatmapBucket(
          key: ValueKey(cadenceGroups[gi].name),
          trackers: byCadence[cadenceGroups[gi]]!,
          analytics: analytics,
          onToggleStar: toggleStar,
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: sections,
    );
  }
}

// ---------------------------------------------------------------------------
// Heatmap Bucket — one freely-reorderable group (starred, or a single
// cadence). Which groups exist and their relative order (starred, then
// daily < weekly < monthly < yearly) is fixed; only the order *within* a
// group is user-draggable. Each group owns its own [ReorderableListView], so
// an item physically cannot be dragged into a different group's list.
// ---------------------------------------------------------------------------

class _HeatmapBucket extends ConsumerStatefulWidget {
  const _HeatmapBucket({
    super.key,
    required this.trackers,
    required this.analytics,
    required this.onToggleStar,
  });

  final List<StatisticTracker> trackers;
  final AnalyticsService analytics;
  final ValueChanged<StatisticTracker> onToggleStar;

  @override
  ConsumerState<_HeatmapBucket> createState() => _HeatmapBucketState();
}

class _HeatmapBucketState extends ConsumerState<_HeatmapBucket> {
  late List<StatisticTracker> _items;

  @override
  void initState() {
    super.initState();
    _items = List.of(widget.trackers);
  }

  @override
  void didUpdateWidget(covariant _HeatmapBucket oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_sameTrackerIds(widget.trackers, _items)) {
      // Membership changed (tracker added/removed, or starred/unstarred
      // elsewhere) — adopt the incoming order outright.
      _items = List.of(widget.trackers);
      return;
    }
    // Same membership: refresh individual tracker objects (e.g. edited
    // name/color) while preserving the current local drag order, so an
    // in-flight reorder's optimistic UI isn't reverted by an unrelated
    // rebuild before persistence finishes.
    final byId = {for (final t in widget.trackers) t.id: t};
    _items = [for (final t in _items) byId[t.id] ?? t];
  }

  /// The most recent [_persist] pass, so a second drag chains onto it rather
  /// than racing it. Two passes overlapping is what let a stale `sortOrder`
  /// skip a write that was still needed.
  Future<void>? _persistInFlight;

  void _handleReorder(int oldIndex, int newIndex) {
    setState(() {
      final item = _items.removeAt(oldIndex);
      _items.insert(newIndex, item);
    });
    _persistInFlight = (_persistInFlight ?? Future<void>.value())
        .then((_) => _persist())
        // A failed pass must not poison the chain — every later drag hangs off
        // it — and an unawaited rejected future is an unhandled async error.
        .catchError((Object error, StackTrace stack) {
          FlutterError.reportError(
            FlutterErrorDetails(
              exception: error,
              stack: stack,
              library: 'analytics',
              context: ErrorDescription('persisting tracker order'),
            ),
          );
        });
    unawaited(_persistInFlight);
  }

  Future<void> _persist() async {
    final repo = ref.read(trackerRepositoryProvider);
    // Snapshotted: [_handleReorder] mutates `_items` in place, so reading it
    // across the awaits below would let a drag landing mid-pass splice rows
    // into `next` out of two different orders.
    final pass = List<StatisticTracker>.of(_items);
    final next = <StatisticTracker>[];
    for (var i = 0; i < pass.length; i++) {
      if (pass[i].sortOrder == i) {
        next.add(pass[i]);
        continue;
      }
      final saved = pass[i].copyWith(sortOrder: i);
      await repo.upsertTracker(saved);
      // Kept in step with disk. The loop used to write a `copyWith` copy and
      // discard it, so `_items[i].sortOrder` went on reporting its pre-drag
      // value until the provider refetch landed — and a second drag arriving
      // in that window compared its new index against that stale number,
      // skipping writes the row still needed and leaving the persisted order
      // different from the one on screen.
      next.add(saved);
    }
    // Only adopt when nothing moved while this pass ran; otherwise the pass
    // chained behind it owns the newer order.
    if (mounted && _sameTrackerOrder(_items, pass)) {
      setState(() => _items = next);
    }
    ref.invalidate(trackersProvider);
  }

  Widget _row(int i, {required int? dragIndex}) {
    // The drag handle is the row's chrome, not the row itself — see
    // [_StatTile]. Wrapping the whole row in a
    // [ReorderableDragStartListener] claimed the pointer on *down*,
    // before the tap that opens the detail popup could ever complete,
    // and did so over the heatmap squares too — where a press already
    // means "edit this period".
    return Padding(
      key: ValueKey(_items[i].id),
      padding: const EdgeInsets.only(bottom: 6),
      child: _HeatmapRow(
        tracker: _items[i],
        analytics: widget.analytics,
        onToggleStar: () => widget.onToggleStar(_items[i]),
        dragIndex: dragIndex,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // A solo (or empty) bucket has nothing to reorder. Using a plain [Column]
    // avoids nesting a [ReorderableListView]/[CustomScrollView] for the
    // star/unstar path that creates or destroys a period section around a
    // single tracker — that remount was the teleport-up / slide-down + gap
    // glitch after a hot restart.
    if (_items.length <= 1) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < _items.length; i++) _row(i, dragIndex: null),
        ],
      );
    }
    // Crossing the boundary above mounts this list fresh into a page that
    // is already scrolled, so its rows would start off the top of their own
    // viewport and slide down into place. See [ScrollOffsetIsolate].
    return ScrollOffsetIsolate(
      child: ReorderableListView(
        // Nested inside [KeepAliveScrollView]'s ListView — must not claim the
        // primary scroll controller or the first membership change after a hot
        // restart can fight the outer scrollable and jerk the section.
        primary: false,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        buildDefaultDragHandles: false,
        onReorderItem: _handleReorder,
        onReorderStart: (_) =>
            ref.read(_heatmapDraggingProvider.notifier).state = true,
        onReorderEnd: (_) =>
            ref.read(_heatmapDraggingProvider.notifier).state = false,
        proxyDecorator: (child, index, animation) =>
            Material(type: MaterialType.transparency, child: child),
        children: [
          for (var i = 0; i < _items.length; i++) _row(i, dragIndex: i),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Single Heatmap Row
// ---------------------------------------------------------------------------

class _HeatmapRow extends ConsumerWidget {
  const _HeatmapRow({
    super.key,
    required this.tracker,
    required this.analytics,
    required this.onToggleStar,
    this.dragIndex,
  });

  final StatisticTracker tracker;
  final AnalyticsService analytics;
  final VoidCallback onToggleStar;

  /// This row's position in its bucket's reorderable list. Handed to
  /// [_StatTile], which makes the row's chrome both the tap target and the
  /// hold-to-drag handle.
  final int? dragIndex;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final valuesAsync = ref.watch(trackerValuesProvider(tracker.id).settled);
    final theme = Theme.of(context);
    final color = paletteColor(tracker.colorValue, context);

    return valuesAsync.when(
      data: (values) {
        // Build the last 31 period dates for this cadence: six label steps
        // back from today, so the oldest square carries a label too. The
        // trackers derived from entries file them by journal day, so their
        // today is the journal day as well.
        final derivedFromEntries = const {
          kJournalEntriesTrackerId,
          kStreakTrackerId,
          kWordCountTrackerId,
          kDreamLoggedTrackerId,
        }.contains(tracker.id);
        final periods = _lastNPeriods(
          31,
          dayStartHour: derivedFromEntries
              ? ref.watch(settingsProvider.settled).valueOrNull?.dayStartHour ??
                    0
              : 0,
        );

        // Compute rolling max over the exact window being displayed, so
        // normalisation doesn't miss values that fall outside a fixed
        // lookback (e.g. 30 monthly periods span ~2.5 years).
        final windowDays =
            calendarDaysBetween(periods.first, DateTime.now()) + 1;
        final max = analytics.rollingMax(values, days: windowDays);

        // Hoisted out of [_HeatmapSquare] so each of the (up to 30) squares
        // in this row does an O(1) map lookup instead of its own O(n) scan
        // over the full value history, and so the "only one value ever
        // recorded" check inside [AnalyticsService.heatmapIntensity] runs
        // once per row instead of once per square.
        final valuesByDay = <DateTime, TrackerValue>{
          for (final v in values)
            DateTime(
              v.periodStart.year,
              v.periodStart.month,
              v.periodStart.day,
            ): v,
        };
        final hasSingleIntValue =
            values.where((v) => v.intValue != null).length == 1;

        return _StatTile(
          tracker: tracker,
          analytics: analytics,
          menuItems: _statTileMenuItems(
            context: context,
            ref: ref,
            tracker: tracker,
          ),
          dragIndex: dragIndex,
          // The tile has no fill of its own at rest — it only lights up on
          // hover, so the hitbox reads as spanning the whole bar out to the
          // right edge rather than just the label.
          decoration: (hovered) => BoxDecoration(
            color: hovered ? color.withValues(alpha: 0.08) : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: hovered
                  ? color.withValues(alpha: 0.25)
                  : Colors.transparent,
            ),
          ),
          builder: (context, hovered) => Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Label row.
                Row(
                  children: [
                    CircleAvatar(radius: 5, backgroundColor: color),
                    const SizedBox(width: 6),
                    // The name gives way, cut short, when there's no room
                    // for it, as with large text on a phone.
                    Expanded(
                      child: Row(
                        children: [
                          // Inert, and so held clear of the pointer so the
                          // tile's own hitbox ([_StatTile]) gets the press — a
                          // [Text] hit-tests as opaque and would be a dead
                          // zone otherwise.
                          Flexible(
                            child: IgnorePointer(
                              child: Text(
                                tracker.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          IgnorePointer(
                            child: Text(
                              '(${_typeLabel(tracker.type)})',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant
                                    .withValues(alpha: 0.5),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    // Default trackers (e.g. Journal Entries) are virtual and
                    // read-only: no star, edit or reorder affordances.
                    if (!tracker.isDefault) ...[
                      IconButton(
                        icon: Icon(
                          tracker.starred
                              ? PhosphorIconsFill.star
                              : PhosphorIconsRegular.star,
                          size: 14,
                          color: tracker.starred
                              ? color
                              : theme.colorScheme.onSurfaceVariant,
                        ),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                        tooltip: tracker.starred ? 'Unstar' : 'Star',
                        onPressed: onToggleStar,
                      ),
                      const SizedBox(width: 12),
                      IconButton(
                        icon: Icon(
                          PhosphorIconsRegular.pencilSimple,
                          size: 14,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                        tooltip: 'Edit tracker',
                        onPressed: () async {
                          final updated =
                              await showVoyagerDialog<_TrackerDialogResult>(
                                context: context,
                                builder: (_) =>
                                    _TrackerDialog(tracker: tracker),
                              );
                          if (updated == null) return;
                          await ref
                              .read(trackerRepositoryProvider)
                              .upsertTracker(updated.tracker);
                          ref.invalidate(trackersProvider);
                        },
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                // Squares stretched to fill the row width
                LayoutBuilder(
                  builder: (ctx, constraints) {
                    const gap = 4.0;
                    const minSquare = 10.0;
                    // Drop periods rather than shrink squares below what's
                    // legible. The lower clamp means 30 squares demand at
                    // least 30 * (10 + 4) = 420px whatever constraint this
                    // was handed, so under roughly a 476px window the plain
                    // [Row] below overflowed into the yellow/black stripe
                    // band — and nothing prevents that width, since
                    // `main.dart` sets no minimum window size. Trimming the
                    // oldest first keeps the recent data, which is what the
                    // row is for.
                    final fits = math.max(
                      1,
                      (constraints.maxWidth / (minSquare + gap)).floor(),
                    );
                    // Trimmed to a whole number of label steps past the
                    // newest square, so the oldest one shown is labelled; the
                    // squares grow to take up the width that frees.
                    final count = math.min(
                      periods.length,
                      (fits - 1) ~/ 5 * 5 + 1,
                    );
                    final shown = periods.sublist(periods.length - count);
                    final squareSize =
                        ((constraints.maxWidth - gap * shown.length) /
                                shown.length)
                            .clamp(minSquare, 40.0);
                    return Row(
                      children: [
                        for (var i = 0; i < shown.length; i++)
                          Builder(
                            builder: (ctx) {
                              final period = shown[i];
                              final showLabel = (shown.length - 1 - i) % 5 == 0;
                              // The whole cell, gaps and date included, is
                              // the square's tap target (BUG-635). Not for a
                              // read-only row, whose gaps stay the tile's.
                              Widget cell(Widget square) => Padding(
                                padding: const EdgeInsets.only(right: gap),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    square,
                                    const SizedBox(height: 4),
                                    // Under the square, not on it: inert, and
                                    // so kept out of the pointer's way for the
                                    // tile's hitbox (see [_StatTile]).
                                    // Held to the square's width: a date is
                                    // wider than a narrow square, and letting
                                    // it widen its column pushed the row past
                                    // its edge. It spills over the unlabelled
                                    // neighbours instead — rightward only for
                                    // the oldest square, whose left side is
                                    // the tile's edge.
                                    SizedBox(
                                      width: squareSize,
                                      child: OverflowBox(
                                        alignment: i == 0
                                            ? Alignment.centerLeft
                                            : Alignment.center,
                                        maxWidth: double.infinity,
                                        fit: OverflowBoxFit.deferToChild,
                                        child: IgnorePointer(
                                          child: showLabel
                                              ? Text(
                                                  _shortDateLabel(
                                                    period,
                                                    tracker.cadence,
                                                  ),
                                                  // Capped: with large text
                                                  // the dates ran into each
                                                  // other (BUG-639).
                                                  textScaler:
                                                      MediaQuery.textScalerOf(
                                                        ctx,
                                                      ).clamp(
                                                        maxScaleFactor: 1.3,
                                                      ),
                                                  style: theme
                                                      .textTheme
                                                      .labelSmall
                                                      ?.copyWith(
                                                        fontSize: 8,
                                                        color: theme
                                                            .colorScheme
                                                            .onSurfaceVariant
                                                            .withValues(
                                                              alpha: 0.7,
                                                            ),
                                                      ),
                                                )
                                              : const Text(
                                                  '',
                                                  style: TextStyle(fontSize: 8),
                                                ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                              final square = _HeatmapSquare(
                                tracker: tracker,
                                valuesByDay: valuesByDay,
                                hasSingleIntValue: hasSingleIntValue,
                                periodDate: period,
                                maxInPeriod: max,
                                analytics: analytics,
                                size: squareSize,
                                cell: tracker.isDefault ? null : cell,
                              );
                              return tracker.isDefault ? cell(square) : square;
                            },
                          ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
      loading: () =>
          const SizedBox(height: 40, child: LinearProgressIndicator()),
      error: (e, _) => Text('$e'),
    );
  }

  String _shortDateLabel(DateTime date, TrackerCadence cadence) {
    return switch (cadence) {
      TrackerCadence.daily => DateFormat('MMM d').format(date),
      TrackerCadence.weekly => DateFormat('MMM d').format(date),
      TrackerCadence.monthly => DateFormat("MMM ''yy").format(date),
      TrackerCadence.yearly => DateFormat('yyyy').format(date),
    };
  }

  /// Returns the last [n] period start dates for this tracker's cadence,
  /// oldest first. Weekly periods are anchored to the calendar week start
  /// rather than to today's weekday, so a value saved in one view is found by
  /// the other.
  ///
  /// That anchor is [kTrackerStorageWeekStartsMonday], not the display
  /// setting: these dates are matched against stored `periodStart`s, so
  /// following a per-device preference here would make every historical
  /// weekly value disappear the moment it was flipped.
  List<DateTime> _lastNPeriods(int n, {int dayStartHour = 0}) {
    final todayLocal = journalDay(DateTime.now(), dayStartHour);
    final currentWeekStart = addCalendarDays(
      todayLocal,
      -(kTrackerStorageWeekStartsMonday
          ? todayLocal.weekday - DateTime.monday
          : todayLocal.weekday % 7),
    );
    final periods = <DateTime>[];
    for (var i = n - 1; i >= 0; i--) {
      final candidate = switch (tracker.cadence) {
        TrackerCadence.daily => addCalendarDays(todayLocal, -i),
        TrackerCadence.weekly => addCalendarDays(currentWeekStart, -i * 7),
        TrackerCadence.monthly => DateTime(
          todayLocal.year,
          todayLocal.month - i,
          1,
        ),
        TrackerCadence.yearly => DateTime(todayLocal.year - i, 1, 1),
      };
      periods.add(candidate);
    }
    return periods;
  }
}

// ---------------------------------------------------------------------------
// Hover tooltip helpers (Grid + Calendar cells)
// ---------------------------------------------------------------------------

/// Formats a sparkline hover value to at most one decimal place, dropping a
/// trailing `.0` so a whole number reads as `1` rather than `1.0` (while
/// `1.5` stays `1.5`). The plotted line itself keeps full precision — only
/// the label a user hovers is rounded.
///
/// Past [_sparkLabelDigitBudget] whole digits the decimal is dropped
/// altogether and the value is rounded: fl_chart sizes the hover bubble to
/// its text, so `123456.5` makes a bubble wide enough to spill outside the
/// chart. A tenth is noise at that magnitude anyway, so spending the width on
/// it isn't worth it — `123457` reads the same and fits.
/// Opens the single-period editor when [event] is a press *completing* on the
/// sparkline, and does nothing otherwise.
///
/// Both a plain tap and a long press count. A press held over the plot is
/// claimed by fl_chart's own long-press recognizer rather than by the row's
/// drag handle, so without [FlLongPressEnd] here a slow or deliberate press on
/// the chart would land on nothing at all — it can't fall through to the drag,
/// and it wouldn't have opened the editor either.
///
/// The period and its current value come from [resolveSparklinePeriod], the
/// same lookup the hover bubble reads, so the editor always opens on the number
/// the bubble was showing.
///
/// It opens [_MorphPopover] — the very same editor, and the very same
/// animation, a heatmap square uses ([_HoverEditPopoverState._handleTap]),
/// handed the hover bubble's own measured rect. Sharing one implementation is
/// deliberate: the sparkline previously had a lookalike of its own that
/// revealed a static card through a growing clip window, and it drifted out of
/// step with the heatmap's morph until the two no longer matched.
///
/// Anchoring it to the pointer instead — which is what a 1×1 rect at
/// [FlTouchEvent.localPosition] amounts to — meant the editor grew out of
/// wherever the cursor happened to be rather than out of the bubble the user
/// was looking at, and so started somewhere different on every click.
void _openSparklinePeriodEditor({
  required FlTouchEvent event,
  required LineTouchResponse? response,
  required BuildContext context,
  required StatisticTracker tracker,
  required DateTime from,
  required List<TrackerValue> values,
  required DateTime Function(DateTime) periodStartOf,
  required _SparklineBubbleKeys bubbleKeys,
  required Color color,
  required ValueChanged<_SparklineTouch?> onTouchChanged,
  required VoidCallback onSaved,

  /// The whole drawn series, not just this touch's hits — the reading below is
  /// taken at the period's anchor spot, which is rarely the one under the
  /// pointer.
  required List<FlSpot> series,
  required double Function(double rawX) snapX,
}) {
  if (event is! FlTapUpEvent && event is! FlLongPressEnd) return;
  // Virtual trackers are derived at display time from journal entries and
  // workout sessions — [trackerValuesProvider] short-circuits their ids and
  // never queries the table, so a write here lands on a row nothing reads
  // back and the number the user typed vanishes in the same frame. The
  // heatmap path carries this guard as `readOnly`; the sparkline path, which
  // is where the "Best Streak" and "Words" chips open, had none at all.
  if (tracker.isDefault) return;
  // A counter changes only by − and +; its points are derived running totals,
  // and at weekly or coarser resolution one doesn't even name a single day.
  if (tracker.type == TrackerType.counter) return;
  final spots = response?.lineBarSpots;
  if (spots == null || spots.isEmpty) return;
  // Both measured before the bubble is dismissed below — [_hide]'s
  // counterpart here, and for the same reason: once it's gone there's nothing
  // left to measure.
  //
  // Falling back to the pointer when there is no bubble to expand out of: the
  // doc comment above rejects a pointer-anchored rect for the normal case and
  // rightly, but a chart with no recorded values never renders a bubble at
  // all (the hover bubble needs a touched *data* spot, and an empty series
  // has none), so refusing here made a brand-new consecutive tracker
  // impossible to enter data into from the grid. The morph is decoration; the
  // editor is not.
  final anchorRect =
      bubbleKeys.bubbleRect ?? _pointerAnchorRect(context, event);
  if (anchorRect == null) return;
  final anchorDateRect = bubbleKeys.dateRect;
  // The data curve's hit, not `spots.first` — see [_sparklineDataBarSpot].
  final dataSpot = _sparklineDataBarSpot(spots);
  // Snapped to the period's one anchor, exactly as [_recordSparklineTouch]
  // does, so the editor opens on the same point — and therefore the same
  // number — the bubble was showing when it was clicked.
  final anchorX = snapX((dataSpot ?? spots.first).x);
  final anchorIndex = touchedSpotIndex(series, anchorX);
  final anchorY = anchorIndex < 0 ? dataSpot?.y : series[anchorIndex].y;
  final resolved = resolveSparklinePeriod(
    x: anchorX,
    from: from,
    values: values,
    periodStartOf: periodStartOf,
  );
  // Rebuilt here rather than plumbed down from the bubble: the bubble is a
  // pure function of the resolved period, so recomputing from the same
  // [resolveSparklinePeriod] result reproduces exactly the strings on screen,
  // which is what lets the morph's content layer cross-fade out of the very
  // text the user was reading.
  final reading = _sparklineValueReading(
    tracker: tracker,
    value: resolved.value,
    interpolatedY: anchorY,
    onRecordedDay: resolved.onRecordedDay,
    x: anchorX,
    from: from,
    values: values,
  );
  final valueLabel = reading.label;
  // The bubble stands down as the editor takes over, rather than the two
  // overlapping for as long as the editor is up.
  onTouchChanged(null);
  _showMorphPopover(
    context: context,
    tracker: tracker,
    periodDate: resolved.periodStart,
    anchorRect: anchorRect,
    anchorDateRect: anchorDateRect,
    initialValue: resolved.value,
    periodLabel: _tooltipPeriodLabel(resolved.periodStart, tracker.cadence),
    valueLabel: valueLabel,
    valueColor: _sparklineValueColor(
      label: valueLabel,
      isEstimate: reading.isEstimate,
      color: color,
      theme: Theme.of(context),
    ),
    onSaved: onSaved,
  );
}

/// A degenerate 1×1 global rect at the pointer, for
/// [_openSparklinePeriodEditor]'s fallback when no hover bubble exists to
/// morph out of. Null when the event carries no position or the chart has no
/// render object to convert it against.
Rect? _pointerAnchorRect(BuildContext context, FlTouchEvent event) {
  final local = event.localPosition;
  if (local == null) return null;
  final box = context.findRenderObject() as RenderBox?;
  if (box == null || !box.hasSize) return null;
  return Rect.fromCenter(
    center: box.localToGlobal(Offset(local.dx, local.dy)),
    width: 1,
    height: 1,
  );
}

/// A sparkline's hover bubble, stacked over [chart] and anchored to the
/// pointer at [pointer] (null hides it).
///
/// This is the heatmap's bubble, not a lookalike: same [Container] chrome and
/// the same [_tooltipDateValueColumn] content, so the two surfaces stay
/// identical by construction rather than by two sets of matching constants.
/// That's also why fl_chart's own tooltip is switched off at the call sites —
/// it can only paint [TextSpan]s, so it could never render the real column
/// (whose two lines carry different alignments and their own spacing), and
/// matching it by eye would have meant duplicating the styling a third time.
/// The touched-spot indicator line is a separate fl_chart setting and stays on.
///
/// The number comes from [_sparklineValueReading]: the stored record via
/// [resolveSparklinePeriod] when the period was logged, and the touched spot's
/// interpolated `y` when it wasn't. An interpolated reading is greyed out, in
/// the same shade as the dash below — which is what lets the bubble show the
/// curve's own value on a gap while the editor still opens on the empty record
/// underneath it. Periods with nothing to interpolate from
/// (boolean and enum trackers) keep the greyed dash a never-logged heatmap
/// square shows.
Widget _sparklineHoverBubble({
  required Widget chart,
  required _SparklineTouch? touch,
  required List<FlSpot> spots,
  required double minX,
  required double maxX,
  required double minY,
  required double maxY,
  required double leftReserved,
  required double bottomReserved,
  required DateTime from,
  required List<TrackerValue> values,
  required StatisticTracker tracker,
  required DateTime Function(DateTime) periodStartOf,
  required Color color,
  required _SparklineBubbleKeys keys,
}) {
  return Builder(
    builder: (context) {
      final theme = Theme.of(context);
      return LayoutBuilder(
        builder: (context, constraints) {
          if (touch == null) return chart;
          final index = touchedSpotIndex(spots, touch.x);
          if (index < 0) return chart;
          final spot = spots[index];
          final resolved = resolveSparklinePeriod(
            x: touch.x,
            from: from,
            values: values,
            periodStartOf: periodStartOf,
          );
          // `spot.y` is the curve's own value at the touched day, which is the
          // recorded number on a logged day and the interpolated one between
          // logged days — exactly the fallback [_sparklineValueReading] wants.
          // A counter's point is the running total for its whole period, so it
          // reads as that total anywhere in the period, with the period's net
          // change beside it.
          final reading = tracker.type == TrackerType.counter
              ? (
                  label: _counterPeriodLabel(values, resolved.value),
                  isEstimate: false,
                )
              : _sparklineValueReading(
                  tracker: tracker,
                  value: resolved.value,
                  interpolatedY: spot.y,
                  onRecordedDay: resolved.onRecordedDay,
                  x: touch.x,
                  from: from,
                  values: values,
                );
          final valueLabel = reading.label;
          // Anchored to the *touched point on the curve*, never to the
          // pointer. Both identify the same period, but only the spot holds
          // still while the cursor wanders up and down within the tile — and
          // a bubble that slides with the cursor gave the editor a different
          // starting rect on every click, which is what made the morph
          // ([_showMorphPopover]) open from a different place each time.
          final plotWidth = math.max(0.0, constraints.maxWidth - leftReserved);
          final plotHeight = math.max(
            0.0,
            constraints.maxHeight - bottomReserved,
          );
          final spanX = maxX - minX;
          final spotDx =
              leftReserved +
              (spanX == 0 ? 0.0 : (spot.x - minX) / spanX * plotWidth);
          final spotDy =
              plotHeight -
              (maxY == minY
                  ? 0.0
                  : (spot.y - minY) / (maxY - minY) * plotHeight);
          // The bubble always sits above the point, never below.
          //
          // It used to flip below whenever there wasn't room above, which on a
          // compact tile meant almost always: the tile leaves only ~70px of
          // plot and the bubble needs 54px of clearance, so any point in the
          // upper part of the band flipped. The side it landed on therefore
          // tracked the *value* being hovered, and the bubble jumped from one
          // side of the curve to the other as the pointer moved along it.
          //
          // Pinning it above costs an overflow instead: with the point near
          // the top of the plot the bubble extends past the tile and paints
          // over the row above it. That's fine here — the [Stack] below is
          // [Clip.none] and nothing between it and the list clips, and this
          // tile paints after (over) the one above it. Only the topmost row in
          // the viewport can have it cropped, by the scroll view's own edge.
          return Stack(
            clipBehavior: Clip.none,
            children: [
              chart,
              // Placed by [_SparklineBubbleLayout] rather than a [Positioned]
              // with precomputed offsets, because centring the bubble on the
              // point requires half its width — and the bubble is an
              // [IntrinsicWidth] whose width isn't known until it's laid out.
              // A layout delegate is the one place that width is available.
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomSingleChildLayout(
                    delegate: _SparklineBubbleLayout(
                      anchor: Offset(spotDx, spotDy),
                    ),
                    child: IntrinsicWidth(
                      key: keys.bubble,
                      // No Material of its own here —
                      // [_tooltipDateValueColumn] provides one (see that
                      // function's doc comment).
                      child: Container(
                        constraints: const BoxConstraints(minWidth: 64),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: _tooltipBubbleColor(context),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: VoyagerColors.of(context).hairline,
                          ),
                        ),
                        child: _tooltipDateValueColumn(
                          periodLabel: _tooltipPeriodLabel(
                            resolved.periodStart,
                            tracker.cadence,
                          ),
                          valueLabel: valueLabel,
                          valueColor: _sparklineValueColor(
                            label: valueLabel,
                            isEstimate: reading.isEstimate,
                            color: color,
                            theme: theme,
                          ),
                          theme: theme,
                          dateKey: keys.date,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      );
    },
  );
}

/// Centres the sparkline hover bubble on the datapoint it describes, sitting
/// it [_gap] above the point.
///
/// Both offsets need the bubble's real size, which is why this is a layout
/// delegate rather than arithmetic at the call site. The bubble is an
/// [IntrinsicWidth] sized to its own text, so its width varies with the date
/// and value it happens to be showing. The previous code guessed at a fixed
/// 120×46 instead, which was wrong twice over: it centred by half the *guess*
/// rather than half the bubble, leaving it visibly off-centre by however much
/// the guess missed by; and it clamped the right edge to `maxWidth - 120`, so
/// the bubble stopped tracking the curve well before the last datapoint —
/// worst exactly where the sparkline ends.
///
/// Nothing clamps the result to the plot. A bubble centred on a point near
/// either end overhangs the plot's edge by up to half its width, and near the
/// top it overhangs upward; the [Stack] holding it is [Clip.none] and neither
/// [CustomSingleChildLayout] nor anything between here and the list clips, so
/// it paints. Staying glued to the point is worth the overhang — clamping is
/// what produced the drift being fixed here.
class _SparklineBubbleLayout extends SingleChildLayoutDelegate {
  const _SparklineBubbleLayout({required this.anchor});

  /// The datapoint, in the enclosing [Stack]'s coordinates.
  final Offset anchor;

  static const double _gap = 8;

  /// Unbounded, so the bubble keeps sizing to its content exactly as it did
  /// under a [Positioned] with only `left`/`top` set. Passing the parent's
  /// constraints down instead would cap it at the plot's width and let a long
  /// value wrap.
  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      const BoxConstraints();

  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(
    anchor.dx - childSize.width / 2,
    anchor.dy - _gap - childSize.height,
  );

  @override
  bool shouldRelayout(_SparklineBubbleLayout oldDelegate) =>
      oldDelegate.anchor != anchor;
}

/// Holds which period a sparkline's pointer is resting on, as an x coordinate
/// rather than as a captured spot.
///
/// This exists to keep the hover bubble live across an edit. fl_chart's own
/// touch handling (`handleBuiltInTouches`) snapshots the touched [LineBarSpot]
/// *by value* and only replaces it on the next touch event — so saving from
/// the keyboard, where the pointer never moves and no event is produced,
/// leaves both the bubble's text and its anchor position showing pre-edit
/// data until the user jiggles the mouse. Storing only the x and re-resolving
/// it against the freshly built series every frame keeps both live.
///
/// The chart therefore opts out of built-in touch handling and supplies
/// `showingTooltipIndicators` itself; [touchedSpotIndex] does the resolving.
/// Where a sparkline's pointer is: the series x it resolves to, plus its raw
/// position in the chart's own coordinates. The x identifies the period; the
/// position is what the hover bubble anchors itself to.
class _SparklineTouch {
  const _SparklineTouch(this.x, this.position);

  final double x;
  final Offset position;

  @override
  bool operator ==(Object other) =>
      other is _SparklineTouch && other.x == x && other.position == position;

  @override
  int get hashCode => Object.hash(x, position);
}

/// A handle onto the live hover bubble, so a tap can measure the very rect
/// that's on screen and hand it to the editor as its starting point — the same
/// thing [_HoverEditPopoverState._handleTap] does for a heatmap square, and
/// for the same reason: an estimated rect shows up as a small pop the instant
/// the editor opens.
class _SparklineBubbleKeys {
  final GlobalKey bubble = GlobalKey();

  /// The date line inside the bubble. [_MorphPopover] slides the date from
  /// here to its position in the editor, so it needs the text's own rect and
  /// not just the bubble's — the same thing
  /// [_HoverEditPopoverState._measureTooltipDate] provides for a heatmap
  /// square.
  final GlobalKey date = GlobalKey();

  Rect? get bubbleRect => _rectOf(bubble);

  Rect? get dateRect => _rectOf(date);

  static Rect? _rectOf(GlobalKey key) {
    final box = key.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }
}

class _SparklineTouchScope extends StatefulWidget {
  const _SparklineTouchScope({required this.builder});

  final Widget Function(
    BuildContext context,
    _SparklineTouch? touch,
    ValueChanged<_SparklineTouch?> onTouchChanged,
    _SparklineBubbleKeys keys,
  )
  builder;

  @override
  State<_SparklineTouchScope> createState() => _SparklineTouchScopeState();
}

class _SparklineTouchScopeState extends State<_SparklineTouchScope> {
  _SparklineTouch? _touch;
  final _keys = _SparklineBubbleKeys();

  void _setTouch(_SparklineTouch? touch) {
    if (_touch == touch) return;
    setState(() => _touch = touch);
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, _touch, _setTouch, _keys);
}

/// Records the pointer's position from a sparkline touch event, mirroring the
/// show/hide rule fl_chart applies internally: anything that isn't a live
/// interaction (pointer exit, pan end, tap cancel) clears the tooltip.
///
/// Only the real data bar counts. Sparklines also carry an invisible anchor
/// bar (barIndex 0) purely so empty regions stay tappable, and its spots sit
/// at period starts that need not line up with the interpolated curve — so
/// tracking its x would resolve to nothing on the series.
/// The hit's x is snapped through [snapX] before it is recorded, so the tooltip,
/// the touched-spot indicator and the edit popup all resolve to the one point
/// per period [sparklinePeriodAnchorX] picks — see that function for why.
void _recordSparklineTouch(
  FlTouchEvent event,
  LineTouchResponse? response,
  ValueChanged<_SparklineTouch?> onTouchChanged, {
  required double Function(double rawX) snapX,
}) {
  final hits = response?.lineBarSpots;
  final position = event.localPosition;
  // No pointer position means there's nothing to anchor the bubble to — the
  // same non-interactive events that clear the tooltip below.
  if (!event.isInterestedForInteractions ||
      position == null ||
      hits == null ||
      hits.isEmpty) {
    onTouchChanged(null);
    return;
  }
  for (final hit in hits) {
    if (hit.barIndex == _sparklineDataBarIndex) {
      onTouchChanged(_SparklineTouch(snapX(hit.x), position));
      return;
    }
  }
  onTouchChanged(null);
}

/// Index of the real data curve in a sparkline's `lineBarsData`; index 0 is
/// the invisible hit-test anchor line.
const _sparklineDataBarIndex = 1;

/// Horizontal gridlines (including the zero baseline) drawn on a sparkline in
/// the compact grid tile, versus in the large detail popup. The tile is only
/// ~96px of plot height, so more than three lines reads as noise; the popup
/// has the room to be read as a real chart.
const _sparklineGridLines = 3;

const _sparklineDetailGridLines = 6;

/// Periods the grid tile's sparkline spans, and how many periods apart its
/// dated labels sit — whatever the cadence, so a monthly tile covers 30 months
/// labelled every 10. The span is a whole number of label steps so both edges
/// carry one.
const _sparklinePeriods = 30;
const _sparklineLabelStep = 10;

/// Below this tile width a sparkline row puts its chart on a line of its own,
/// under the name, stepper and pencil (BUG-626, BUG-627).
const _sparklineStackedBelow = 480.0;

/// A sparkline axis label for the period starting on [date]: the day for the
/// cadences whose periods are days or weeks, otherwise just the month or year
/// the label stands for.
String _sparklineAxisDate(DateTime date, TrackerCadence cadence) =>
    switch (cadence) {
      TrackerCadence.daily ||
      TrackerCadence.weekly => DateFormat('MMM d').format(date),
      // "Sep '26", not "Sep 26": the bare year reads as a day of the month.
      TrackerCadence.monthly => DateFormat("MMM ''yy").format(date),
      TrackerCadence.yearly => DateFormat('yyyy').format(date),
    };

/// [chart] with dated labels under its X axis, each centred on its own x
/// except one at [maxX], which ends there.
///
/// Drawn here rather than as fl_chart bottom titles because fl_chart can only
/// space those at a fixed interval, and period starts aren't one — months and
/// years run to different numbers of days. The chart still reserves
/// [bottomReserved] for its titles; the labels go into that strip, mapped to
/// pixels exactly as [_sparklineHoverBubble] maps a spot, so each label sits
/// directly under the point a hover beside it resolves to.
Widget _sparklineAxisLabels({
  required Widget chart,
  required List<({double x, String text})> labels,
  required double minX,
  required double maxX,
  required double leftReserved,
  required double bottomReserved,
  required double space,
  required TextStyle? style,
}) {
  return LayoutBuilder(
    builder: (context, constraints) {
      final plotWidth = math.max(0.0, constraints.maxWidth - leftReserved);
      final plotHeight = math.max(0.0, constraints.maxHeight - bottomReserved);
      final spanX = maxX - minX;
      final measureStyle = DefaultTextStyle.of(context).style.merge(style);
      final textScaler = MediaQuery.textScalerOf(context);
      // Newest first, each with where it would sit.
      final all = <({double left, double width, String text})>[
        for (final label in [...labels]..sort((a, b) => b.x.compareTo(a.x)))
          () {
            final painter = TextPainter(
              text: TextSpan(text: label.text, style: measureStyle),
              textDirection: Directionality.of(context),
              textScaler: textScaler,
              maxLines: 1,
            )..layout();
            final width = painter.width;
            painter.dispose();
            final at =
                leftReserved +
                (spanX == 0 ? 0.0 : (label.x - minX) / spanX * plotWidth);
            // The label at the right edge ends there rather than centring
            // on it, which would hang half of it past the chart. The left
            // edge has the Y axis's strip to spill into.
            final left = label.x == maxX ? at - width : at - width / 2;
            return (left: left, width: width, text: label.text);
          }(),
      ];
      // Every [step]th label from the newest, the smallest step whose labels
      // keep clear of each other. On a phone the end-aligned last date and
      // the centred one before it printed over each other (BUG-634).
      var placed = all;
      for (var step = 1; step <= all.length; step++) {
        placed = [for (var i = 0; i < all.length; i += step) all[i]];
        var clear = true;
        for (var i = 1; i < placed.length; i++) {
          if (placed[i].left + placed[i].width + 4 > placed[i - 1].left) {
            clear = false;
            break;
          }
        }
        if (clear) break;
      }
      return Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.none,
        children: [
          chart,
          for (final label in placed)
            Positioned(
              left: label.left,
              top: plotHeight + space,
              child: IgnorePointer(
                child: Text(
                  label.text,
                  maxLines: 1,
                  softWrap: false,
                  style: style,
                ),
              ),
            ),
        ],
      );
    },
  );
}

/// The gradient wash under a sparkline: the tracker's colour at 30% where it
/// meets the line, fading to fully transparent at the baseline, so the series
/// carries visual weight without competing with the line itself.
BarAreaData _sparklineFill(Color color) {
  return BarAreaData(
    show: true,
    gradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [color.withValues(alpha: 0.30), color.withValues(alpha: 0.0)],
    ),
  );
}

String _tooltipPeriodLabel(DateTime date, TrackerCadence cadence) {
  return switch (cadence) {
    TrackerCadence.daily => DateFormat('MMM d, yyyy').format(date),
    TrackerCadence.weekly =>
      'Week of ${DateFormat('MMM d, yyyy').format(date)}',
    TrackerCadence.monthly => DateFormat('MMMM yyyy').format(date),
    TrackerCadence.yearly => DateFormat('yyyy').format(date),
  };
}

/// A text-legible analogue of the heatmap cells' own alpha-based intensity
/// coloring (see e.g. [_HeatmapSquareState.build]): fading a *fill* toward
/// alpha 0 reads as "faint," but doing the same to thin text glyphs makes
/// them unreadable. Desaturating the tracker's color toward grey instead —
/// same hue/lightness, less saturation — gives the same "faint at low
/// values, vivid at high values" read while staying fully opaque.
Color _heatmapValueColor(Color base, double intensity) {
  final hsl = HSLColor.fromColor(base);
  final t = intensity.clamp(0.0, 1.0);
  final saturation = lerpDouble(0.15, hsl.saturation, t)!;
  return hsl.withSaturation(saturation).toColor();
}

/// Intensity at which a heatmap cell starts marking itself as "hot".
const _heatmapHotThreshold = 0.65;

/// A thin border in the cell's own colour, so a capped or highly active
/// period reads as distinct against the dark geometric background rather
/// than just a slightly-less-transparent square.
///
/// Only cells above [_heatmapHotThreshold] get the border, ramping its
/// alpha in from there: if every cell were bordered, none of them would
/// stand out. Returns null below the threshold so callers can fall back to
/// their own default border.
Border? _heatmapHotBorder(Color base, double intensity) {
  final t = intensity.clamp(0.0, 1.0);
  if (t < _heatmapHotThreshold) return null;
  final ramp = (t - _heatmapHotThreshold) / (1 - _heatmapHotThreshold);
  return Border.all(
    color: base.withValues(alpha: 0.55 + 0.45 * ramp),
    width: 1.5,
  );
}

/// The full border rule for a heatmap cell: the hot border once a period is
/// active enough to earn one, a hairline when it merely holds a record, and
/// nothing at all when it was never logged.
///
/// The bare cell is the point: an empty period and one recorded at the very
/// bottom of the scale differ by a few percent of alpha, which the hairline
/// then outlined identically — so both read as "a square with something in
/// it". Dropping the outline on empty cells is what separates them.
Border? _heatmapCellBorder(
  BuildContext context,
  Color base,
  double intensity, {
  required bool hasValue,
}) {
  if (!hasValue) return null;
  return _heatmapHotBorder(base, intensity) ??
      Border.all(color: VoyagerColors.of(context).hairline, width: 1);
}

/// The value line of a hover bubble, for heatmap squares and sparklines alike.
///
/// Shared so the two surfaces can't word the same record differently — null
/// means "nothing logged", which [_tooltipDateValueColumn] renders as the
/// greyed dash.
String? _hoverValueLabel({
  required StatisticTracker tracker,
  required TrackerType type,
  required TrackerValue? value,
}) {
  // The virtual "Journal Entries" tracker is read-only (no tap-to-edit) and
  // reads as journaled / not journaled rather than completed / not completed.
  if (tracker.id == kJournalEntriesTrackerId) {
    return value?.boolValue == true ? 'Journaled' : 'Not journaled';
  }
  if (tracker.id == kDreamLoggedTrackerId) {
    return value?.boolValue == true ? 'Dreamed' : 'No dream';
  }
  // Same treatment as the two above, and for the same reason: this tracker's
  // values are derived from finished workout sessions, so a day with no
  // session produces no [TrackerValue] *by design* — "no record" here means a
  // known "did not work out", not "unknown". Falling through to
  // [_tooltipValueLabel] returned null for those days and rendered the greyed
  // dash that means nothing was logged.
  if (tracker.id == kWorkedOutTrackerId) {
    return value?.boolValue == true ? 'Worked out' : 'No workout';
  }
  return _tooltipValueLabel(type, value);
}

/// A sparkline bubble's value line: what to print, and whether it's read off
/// the curve rather than out of the database.
///
/// A logged period reads as its stored number. A period *between* two logged
/// ones has no record — but the curve still draws a Hermite-interpolated point
/// for it ([AnalyticsService.interpolateConsecutive]) — so the bubble reports
/// that interpolated number instead of the greyed dash it used to show.
///
/// This is the whole point of the sparkline for non-daily cadences. Every day
/// between two recorded period starts is an interpolated point on the curve,
/// and the bubble used to snap each of them back to its period start and print
/// *that period's* stored value — so dragging across a gap showed the
/// left-hand number sitting flat under a curve that was visibly climbing.
///
/// An estimate is marked by colour alone — [_tooltipMutedValueColor], the same
/// grey a never-logged period's dash uses. That's the same signal the editor
/// gives when you click through: it opens on the *stored* value, so an
/// interpolated period gets an empty field. Grey text and an empty box say the
/// one thing, which is why the number needs no marker of its own.
///
/// The colour rides in on the existing `valueColor` argument, so
/// [_MorphPopover]'s reconstruction of the bubble reproduces it without any
/// extra plumbing.
///
/// Only integer trackers interpolate — [AnalyticsService.interpolateConsecutive]
/// reads `intValue` and emits nothing without it — so boolean and enum
/// sparklines have no curve to read and keep the dash.
///
/// With [StatisticTracker.fitAxisToData] the days before the first record are
/// drawn at that record's value, not measured — so those days keep the dash
/// rather than passing the held value off as an estimate.
({String? label, bool isEstimate}) _sparklineValueReading({
  required StatisticTracker tracker,
  required TrackerValue? value,
  required double? interpolatedY,
  required bool onRecordedDay,
  required double x,
  required DateTime from,
  required List<TrackerValue> values,
}) {
  final interpolates = tracker.type == TrackerType.integer;
  final beforeFirstRecord =
      tracker.fitAxisToData &&
      values.every(
        (v) =>
            v.intValue == null || calendarDaysBetween(from, v.periodStart) > x,
      );
  // A record only speaks for the one day it's pinned to. Hovering any other
  // day of its period lands on interpolated curve, so the reading comes off
  // the curve there — see [resolveSparklinePeriod]'s `onRecordedDay`. Boolean
  // and enum trackers draw no curve at all, so their record still covers the
  // whole period.
  final storedLabel = (!interpolates || onRecordedDay)
      ? _hoverValueLabel(tracker: tracker, type: tracker.type, value: value)
      : null;
  return sparklineValueReading(
    storedLabel: storedLabel,
    interpolates: interpolates,
    interpolatedY: beforeFirstRecord ? null : interpolatedY,
  );
}

/// `12 (+3)`: a counter period's running total and its net change, taken
/// from the period before it in [series] — every period has a value, so the
/// previous entry is the previous period.
String? _counterPeriodLabel(List<TrackerValue> series, TrackerValue? value) {
  final total = value?.intValue?.round();
  if (total == null) return null;
  final index = series.indexOf(value!);
  final previous = index > 0 ? series[index - 1].intValue?.round() ?? 0 : 0;
  return '$total (${formatCounterChange(total - previous)})';
}

/// Background fill for the heatmap/sparkline hover bubble.
///
/// This used to reuse the calendar's panel tone, which is only 8% opaque —
/// fine over a calendar's flat grid, but the analytics page paints hover
/// rectangles behind the trackers, and those showed
/// straight through the bubble and made its text hard to read. Opaque here
/// instead, so the bubble reads as sitting above the grid rather than tinting
/// it.
Color _tooltipBubbleColor(BuildContext context) =>
    chartTooltipBubbleColor(context);

/// The greyed-out shade a tooltip's value line takes when it isn't showing
/// something the user recorded — the "–" of a never-logged period, and the
/// interpolated reading of a period between two logged ones.
///
/// One function so the two can't drift: they mean the same thing to the
/// reader ("this isn't your data"), so they have to look the same.
Color _tooltipMutedValueColor(ThemeData theme) =>
    chartTooltipMutedValueColor(theme);

/// The colour a sparkline bubble's value line takes for a given reading: the
/// tracker's own [color] for a record, and the muted grey for an interpolated
/// estimate.
///
/// The grey is the only thing distinguishing an estimate from a record, which
/// is deliberate — it's the same grey the dash uses, and it matches the empty
/// field the editor opens with on a period that was never logged.
Color? _sparklineValueColor({
  required String? label,
  required bool isEstimate,
  required Color color,
  required ThemeData theme,
}) {
  if (label == null) return null;
  return isEstimate ? _tooltipMutedValueColor(theme) : color;
}

/// The touched point on a sparkline's real data curve, or null when the touch
/// only landed on the invisible anchor line.
///
/// [LineTouchResponse.lineBarSpots] can lead with a hit on the anchor bar
/// (barIndex 0), whose spots all sit at `y == 0`. Reading a curve value off
/// `spots.first` would therefore report a flat zero rather than the
/// interpolated number.
LineBarSpot? _sparklineDataBarSpot(List<LineBarSpot>? hits) {
  if (hits == null) return null;
  for (final hit in hits) {
    if (hit.barIndex == _sparklineDataBarIndex) return hit;
  }
  return null;
}

/// A decimal tracker's stat, exact below 1,000 — [compactNumberLabel] rounds
/// to a whole number, which would show a 7.5 high as 8.
String _trackerStatLabel(double value) =>
    value.abs() < 1000 ? formatTrackerNumber(value) : compactNumberLabel(value);

String? _tooltipValueLabel(TrackerType type, TrackerValue? value) {
  if (value == null) return null;
  return switch (type) {
    TrackerType.integer || TrackerType.counter =>
      value.intValue == null ? null : formatTrackerNumber(value.intValue!),
    TrackerType.boolean =>
      value.boolValue == true ? 'Completed' : 'Not completed',
    TrackerType.enumType =>
      (value.enumValue == null || value.enumValue!.isEmpty)
          ? null
          : value.enumValue!,
  };
}

/// The date's compact "tooltip" appearance — same base metrics (font
/// family/height/letterSpacing) as [_editorDateStyle], just a smaller
/// fontSize, rather than an independently-inherited style. Previously this
/// was its own plain `TextStyle(...)` (inheriting whatever ambient
/// font/height/letterSpacing happened to be in scope) while a *second*,
/// separately-defined style was used as the actual starting point for
/// [TextStyle.lerp] in [_MorphPopoverState.build] — the two didn't
/// necessarily agree on anything but fontSize/color, so the date's
/// rendered glyphs visibly changed shape (read as "changing font size")
/// the instant the popover opened, before the lerp had moved at all. Now
/// there's one definition, used for the real hover tooltip's date text,
/// the placeholder that reserves its layout space, and the lerp's t=0
/// endpoint alike, so all three are pixel-identical by construction.
TextStyle _tooltipDateStyle(ThemeData theme) => chartTooltipDateStyle(theme);

TextStyle _editorDateStyle(ThemeData theme) {
  return (theme.textTheme.bodySmall ?? const TextStyle()).copyWith(
    inherit: false,
    color: theme.colorScheme.onSurfaceVariant,
  );
}

/// The tooltip's date + value content, shared verbatim between the real
/// hover tooltip ([_HoverEditPopoverState._show]) and the morph popover's
/// reconstruction of it ([_MorphPopoverState._buildTooltipBubble]) — the
/// two previously duplicated this structure by hand and had drifted apart
/// (the morph popover wrapped its [dateKey] Text in an extra [Align] the
/// real tooltip didn't have), which showed up as the value text visibly
/// shifting position the instant the popover opened. Building both from
/// this single function instead guarantees they lay out identically; only
/// [dateOpacity] differs (0 in the morph popover, where the date is drawn
/// by a separate floating layer instead). (The date does carry an [Align]
/// now — but from here, so both callers get it. See the note on it below
/// for what it's for.)
///
/// Wrapped in its own transparent [Material] (the same
/// `MaterialType.transparency` trick [_MorphPopoverState._buildEditorContent]
/// already uses) rather than relying on an ambient one from a caller: the
/// value [Text] below doesn't set its own `height`/line-height, so it
/// inherits whatever [DefaultTextStyle] happens to be nearest above it — the
/// real tooltip provided one via its own `Material`, but the morph popover's
/// bubble didn't, so the *same* value text resolved a different line-height
/// (and so a different vertical position within its own line box) in the two
/// places even though the text itself was identical. A self-contained
/// `Material` here means both callers get the same ambient style regardless
/// of what surrounds them.
Widget _tooltipDateValueColumn({
  required String periodLabel,
  required String? valueLabel,
  required ThemeData theme,
  Key? dateKey,
  double dateOpacity = 1,
  Color? valueColor,
}) {
  // Body lives in core/widgets/chart_hover_bubble.dart, because the finance
  // charts print the same two lines and drawing them from a second copy is
  // exactly how the two pages would drift apart. Every note above still
  // applies — it is written on the shared function too.
  return chartTooltipDateValueColumn(
    periodLabel: periodLabel,
    valueLabel: valueLabel,
    theme: theme,
    dateKey: dateKey,
    dateOpacity: dateOpacity,
    valueColor: valueColor,
  );
}

/// Wraps [child] with a hover tooltip showing the period label (small,
/// centered) and the value (centered, regular size — a greyed "–" if there's
/// no entry yet). Clicking morphs the same popup in place into the value
/// editor — see [_HoverEditPopover].
Widget _hoverTooltip({
  required BuildContext context,
  required String periodLabel,
  required TrackerType type,
  required TrackerValue? value,
  required StatisticTracker tracker,
  required DateTime periodDate,
  required VoidCallback onSaved,
  required Widget child,
  Color? valueColor,
  Widget Function(Widget square)? cell,
}) {
  final valueLabel = _hoverValueLabel(
    tracker: tracker,
    type: type,
    value: value,
  );
  return _HoverEditPopover(
    periodLabel: periodLabel,
    valueLabel: valueLabel,
    valueColor: valueColor,
    tracker: tracker,
    periodDate: periodDate,
    initialValue: value,
    onSaved: onSaved,
    readOnly: tracker.isDefault,
    cell: cell,
    child: child,
  );
}

/// Wraps [child] with a hover tooltip showing the period label (small,
/// centered) and the value (centered, regular size — a greyed "–" if there's
/// no entry yet). This is a plain, transient overlay entry — the same kind
/// Flutter/this app already renders without issue — kept deliberately
/// simple; the editor (heavier, interactive, longer-lived) is opened as a
/// proper route by [_showMorphPopover] instead of folded into this same
/// overlay entry, since that combination is what triggered overlay/element
/// tree corruption in this app's go_router setup.
class _HoverEditPopover extends ConsumerStatefulWidget {
  const _HoverEditPopover({
    required this.periodLabel,
    required this.valueLabel,
    this.valueColor,
    required this.tracker,
    required this.periodDate,
    required this.initialValue,
    required this.onSaved,
    this.readOnly = false,
    this.cell,
    required this.child,
  });

  final String periodLabel;
  final String? valueLabel;
  final Color? valueColor;
  final StatisticTracker tracker;
  final DateTime periodDate;
  final TrackerValue? initialValue;
  final VoidCallback onSaved;

  /// When true the hover tooltip still shows, but tapping does nothing (the
  /// value can't be edited). Used by virtual default trackers.
  final bool readOnly;
  final Widget child;

  /// Builds the square's whole cell around it — its share of the gaps and
  /// the date under it — so a tap anywhere in the cell edits it. A square a
  /// few dp across was too small a target for a finger (BUG-635). The hover
  /// bubble still anchors to the square itself.
  final Widget Function(Widget square)? cell;

  @override
  ConsumerState<_HoverEditPopover> createState() => _HoverEditPopoverState();
}

class _HoverEditPopoverState extends ConsumerState<_HoverEditPopover> {
  final _key = GlobalKey();
  final _tooltipKey = GlobalKey();
  final _tooltipDateKey = GlobalKey();
  OverlayEntry? _entry;

  /// Links the bubble (in the root overlay) to this cell, so it follows the
  /// cell's live on-screen position. The overlay sits outside the page's
  /// scroll view, so a bubble positioned by absolute coordinates would stay
  /// put while the grid scrolled out from under it, drifting off-centre
  /// until the pointer left the cell and re-entered it.
  final _link = LayerLink();

  /// The tooltip bubble's own on-screen rect (not the cell's) — this is
  /// what the edit popover expands out of. Starts as an estimate and is
  /// corrected to the real measured rect once the bubble has laid out.
  Rect? _lastRect;

  Rect? _measure() {
    final box = _key.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  Rect? _measureTooltip() {
    final box = _tooltipKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  /// The date text's own on-screen rect within the tooltip. Passed straight
  /// into [_MorphPopover] as its starting point for the date, so the morph
  /// popover's date-slide layer has a real position from its very first
  /// frame instead of only after its own post-frame remeasurement — which
  /// otherwise left the date invisible for a frame and made it "pop in"
  /// right as the popover opened.
  Rect? _measureTooltipDate() {
    final box =
        _tooltipDateKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  void _show() {
    if (_entry != null) return;
    // Suppressed for the whole heatmap grid while any row is being
    // drag-reordered, so the pointer passing over other squares mid-drag
    // doesn't pop up a stray value tooltip.
    if (ref.read(_heatmapDraggingProvider)) return;
    final anchor = _measure();
    if (anchor == null) return;
    final theme = Theme.of(context);
    final screen = MediaQuery.sizeOf(context);
    const estWidth = 120.0;
    const estHeight = 46.0;
    const margin = 8.0;

    // Horizontal placement is resolved once here, as a delta from the cell's
    // own left edge: the grid only ever scrolls vertically, so the cell's x
    // can't move while the bubble is up and this stays correct for the whole
    // hover.
    final left = anchor.left
        .clamp(margin, math.max(margin, screen.width - margin - estWidth))
        .toDouble();
    final dx = left - anchor.left;
    // Above the cell when there's room for it, else below. Also decided once:
    // a hovered cell can only drift by its own height before the pointer
    // falls off it, which hides the bubble and re-runs this on re-entry.
    final showAbove = anchor.top - margin - estHeight >= margin;
    _lastRect = Rect.fromLTWH(
      left,
      showAbove ? anchor.top - margin - estHeight : anchor.bottom + margin,
      estWidth,
      estHeight,
    );

    _entry = OverlayEntry(
      // Pinned at the overlay's origin so the follower below contributes no
      // offset of its own, and left unsized so the bubble keeps sizing to its
      // own content.
      builder: (ctx) => Positioned(
        left: 0,
        top: 0,
        child: CompositedTransformFollower(
          link: _link,
          // Vertical placement rides the cell's transform, re-resolved every
          // frame at paint time — that's what keeps the bubble glued to the
          // cell mid-scroll. Anchoring by the bubble's own edge means its real
          // measured height places it; estHeight above only picks the side.
          targetAnchor: showAbove ? Alignment.topLeft : Alignment.bottomLeft,
          followerAnchor: showAbove ? Alignment.bottomLeft : Alignment.topLeft,
          offset: Offset(dx, showAbove ? -margin : margin),
          showWhenUnlinked: false,
          child: IgnorePointer(
            child: IntrinsicWidth(
              key: _tooltipKey,
              // No Material of its own here — [_tooltipDateValueColumn]
              // provides one, so the ambient DefaultTextStyle it resolves is
              // the same regardless of what's around it (see that function's
              // doc comment).
              child: Container(
                constraints: const BoxConstraints(minWidth: 64),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: _tooltipBubbleColor(context),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: VoyagerColors.of(context).hairline),
                ),
                child: _tooltipDateValueColumn(
                  periodLabel: widget.periodLabel,
                  valueLabel: widget.valueLabel,
                  valueColor: widget.valueColor,
                  theme: theme,
                  dateKey: _tooltipDateKey,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    Overlay.of(context, rootOverlay: true).insert(_entry!);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final measured = _measureTooltip();
      if (measured != null) _lastRect = measured;
    });
  }

  void _hide() {
    _entry?.remove();
    _entry = null;
  }

  void _handleTap() {
    // Read-only trackers (e.g. the virtual Journal Entries tracker) show the
    // hover tooltip but can't be edited.
    if (widget.readOnly) return;
    if (ref.read(_heatmapDraggingProvider)) return;
    // Measure the tooltip's actual on-screen rect synchronously rather than
    // trusting [_lastRect] (which starts as an estimate and is only
    // corrected a frame after the tooltip is shown) — otherwise the morph's
    // start rect can be slightly off from what's really on screen, showing
    // up as a small pop/shift right as the animation begins.
    final startRect = _measureTooltip() ?? _lastRect ?? _measure();
    // Measured before [_hide] removes the tooltip's overlay entry (and with
    // it, the render objects being measured).
    final startDateRect = _measureTooltipDate();
    _hide();
    if (startRect != null) {
      _showMorphPopover(
        context: context,
        tracker: widget.tracker,
        periodDate: widget.periodDate,
        anchorRect: startRect,
        anchorDateRect: startDateRect,
        initialValue: widget.initialValue,
        periodLabel: widget.periodLabel,
        valueLabel: widget.valueLabel,
        valueColor: widget.valueColor,
        onSaved: widget.onSaved,
      );
    }
  }

  /// An [OverlayEntry] doesn't rebuild just because the widget that inserted
  /// it did, so a bubble that's already up keeps painting the build it was
  /// inserted with. That goes stale after an edit: saving invalidates the
  /// values provider and *then* pops the editor, which drops the pointer back
  /// onto the cell and re-runs [_show] before the refetch has landed — so the
  /// re-shown bubble captures the pre-edit value, and the rebuild that carries
  /// the new one arrives here, a frame or more later, with no effect on the
  /// entry. Marking it dirty on content change is what lets that rebuild
  /// through.
  ///
  /// Deferred to a post-frame callback rather than done inline: this runs
  /// during the parent's build — and the heatmap builds under a
  /// [LayoutBuilder], so it's a build inside a layout pass — while the entry
  /// lives in the root overlay, a subtree of its own. Marking a widget dirty
  /// mid-build is only legal for a descendant of whatever is currently
  /// building, which the overlay never is, so doing it here throws
  /// "markNeedsBuild() called during build". Waiting for the frame to finish
  /// costs the bubble one frame of staleness, which is invisible.
  @override
  void didUpdateWidget(_HoverEditPopover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_entry == null) return;
    if (widget.periodLabel == oldWidget.periodLabel &&
        widget.valueLabel == oldWidget.valueLabel &&
        widget.valueColor == oldWidget.valueColor) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _entry == null) return;
      _entry!.markNeedsBuild();
      // Re-measured only once the rebuilt bubble has laid out — a different
      // value can change its width ([IntrinsicWidth]), and [_lastRect] is the
      // fallback start rect for the morph animation.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _entry == null) return;
        final measured = _measureTooltip();
        if (measured != null) _lastRect = measured;
      });
    });
  }

  @override
  void dispose() {
    _hide();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Dismiss an already-open tooltip the instant a drag starts anywhere
    // in the grid (not just on this row), matching the [_show] guard above.
    ref.listen(_heatmapDraggingProvider, (_, dragging) {
      if (dragging) _hide();
    });
    final cell = widget.cell;
    if (cell != null) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _handleTap,
        child: cell(
          CompositedTransformTarget(
            link: _link,
            child: MouseRegion(
              key: _key,
              onEnter: (_) => _show(),
              onExit: (_) => _hide(),
              child: widget.child,
            ),
          ),
        ),
      );
    }
    return CompositedTransformTarget(
      link: _link,
      child: MouseRegion(
        key: _key,
        onEnter: (_) => _show(),
        onExit: (_) => _hide(),
        child: GestureDetector(onTap: _handleTap, child: widget.child),
      ),
    );
  }
}

/// Opens [_MorphPopover] with a custom route transition that expands it out
/// from [anchorRect] (the hover tooltip's own on-screen rect). Opening
/// animates; closing is instant (no reverse transition), per design.
Future<void> _showMorphPopover({
  required BuildContext context,
  required StatisticTracker tracker,
  required DateTime periodDate,
  required Rect anchorRect,
  required Rect? anchorDateRect,
  required TrackerValue? initialValue,
  required String periodLabel,
  required String? valueLabel,
  Color? valueColor,
  required VoidCallback onSaved,
}) {
  return Navigator.of(context, rootNavigator: true).push<void>(
    PageRouteBuilder<void>(
      opaque: false,
      barrierColor: Colors.transparent,
      barrierDismissible: false,
      // No built-in route transition — [_MorphPopover] drives its own
      // geometry animation, and only starts moving once it has measured
      // its real end size, so there's never a frame where the route's own
      // clock has run ahead of geometry that isn't known yet.
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (ctx, animation, secondaryAnimation) => _MorphPopover(
        tracker: tracker,
        periodDate: periodDate,
        anchorRect: anchorRect,
        anchorDateRect: anchorDateRect,
        initialValue: initialValue,
        periodLabel: periodLabel,
        valueLabel: valueLabel,
        valueColor: valueColor,
        onSaved: onSaved,
      ),
    ),
  );
}

/// The value editor for a single period, shared by heatmap squares and
/// sparklines alike — both open it out of their own hover bubble, so the two
/// surfaces animate identically by construction rather than by two
/// implementations kept in sync by hand.
///
/// Opened as a real route rather than a raw overlay entry: this app's
/// go_router setup tolerates a simple
/// transient overlay entry (the hover tooltip) and a full interactive route
/// fine individually, but corrupted the element tree when both were merged
/// into one long-lived overlay entry carrying focusable/interactive
/// content.
///
/// The morph itself follows the same technique as the calendar's
/// month↔week transition (see `_MorphLayoutDelegate`/`_MonthWeekMorphLayer`
/// in calendar_page.dart): a single "frame" — just the background, border
/// and shadow, no content — is positioned with [Positioned.fromRect] at
/// `Rect.lerp(tooltipRect, cardRect, t)` every frame, so the *actual shape*
/// on screen moves and resizes continuously from the tooltip's bounds to
/// the card's bounds. It's one shape the whole time, not a static card
/// revealed through a moving clip window. Content (tooltip text vs. the
/// editor form) is a separate cross-fading layer pinned at each end's own
/// position, since unlike the calendar's day cells the two contents aren't
/// similar enough to interpolate directly — but the frame's own continuous
/// motion is what reads as "one popup morphing" rather than two swapping.
class _MorphPopover extends ConsumerStatefulWidget {
  const _MorphPopover({
    required this.tracker,
    required this.periodDate,
    required this.anchorRect,
    required this.anchorDateRect,
    required this.initialValue,
    required this.periodLabel,
    required this.valueLabel,
    this.valueColor,
    required this.onSaved,
  });

  final StatisticTracker tracker;
  final DateTime periodDate;
  final Rect anchorRect;

  /// The date text's on-screen rect within the hover tooltip it's expanding
  /// from, measured synchronously at tap time (see
  /// [_HoverEditPopoverState._measureTooltipDate]). Seeds [_MorphPopoverState.
  /// _tooltipDateRect] immediately, so the date-slide layer has a real start
  /// position from the very first frame instead of only appearing once this
  /// widget's own post-frame remeasurement completes.
  final Rect? anchorDateRect;
  final TrackerValue? initialValue;
  final String periodLabel;
  final String? valueLabel;
  final Color? valueColor;
  final VoidCallback onSaved;

  @override
  ConsumerState<_MorphPopover> createState() => _MorphPopoverState();
}

class _MorphPopoverState extends ConsumerState<_MorphPopover>
    with TickerProviderStateMixin {
  late final TextEditingController _intController;
  bool? _boolValue;
  String? _enumValue;

  /// The state the editor opened with, snapshotted in [initState].
  late final bool? _initialBool;
  late final String? _initialEnum;
  late final String _initialInt;

  /// Set by the first of Save, Delete, Esc or a click outside, so a second
  /// one arriving while the first awaits its write can't write again or pop
  /// the route underneath. Cleared if that write fails, so the popover can
  /// still be closed.
  bool _closing = false;

  Future<void> _closeOnce(Future<void> Function() close) async {
    if (_closing) return;
    _closing = true;
    try {
      await close();
    } catch (_) {
      _closing = false;
      rethrow;
    }
  }

  /// Whether anything was actually edited.
  ///
  /// A never-logged period seeds the editor from the tracker's defaults
  /// (`defaultBool` / `defaultEnumOption`), so the fields alone can't
  /// distinguish "the user chose this" from "the user chose nothing" —
  /// dismissing an untouched boolean editor used to persist `boolValue:
  /// false`, which borders the square, flips its tooltip to "Not completed",
  /// clears the day from the notification bell's pending prompt and drags the
  /// completion rate down. Integer editors were already safe: an empty field
  /// takes the delete/no-op branch in [_save].
  bool get _isDirty => switch (widget.tracker.type) {
    TrackerType.integer => _intController.text.trim() != _initialInt.trim(),
    TrackerType.boolean => _boolValue != _initialBool,
    TrackerType.enumType => _enumValue != _initialEnum,
    // Never opened for a counter — see [_openSparklinePeriodEditor].
    TrackerType.counter => false,
  };

  /// Key on the editor's content only (no frame/decoration of its own) —
  /// it's laid out at its natural size the whole time regardless of the
  /// frame's current animated size, so it can be measured immediately and
  /// never has to reflow into a partially-grown box.
  final _cardKey = GlobalKey();
  Rect? _cardRect;
  bool _morphStarted = false;

  /// Retry budget for [_measure]. A handful of frames is plenty for a subtree
  /// that will lay out at all.
  static const _maxMeasureAttempts = 10;
  int _measureAttempts = 0;

  /// Keys on the date text in each of its two resting spots (tooltip and
  /// editor). Both instances are rendered invisible (opacity 0, kept only
  /// to hold their layout space) — the date itself is drawn by a single
  /// floating layer in [build] that slides between these two measured
  /// rects, so it never disappears/reappears, it just moves.
  final _tooltipDateKey = GlobalKey();
  final _editorDateKey = GlobalKey();
  Rect? _tooltipDateRect;
  Rect? _editorDateRect;

  /// Drives the frame's position+size morph from the tooltip's rect to the
  /// card's rect. Doesn't start until [_cardRect] is known, so there is no
  /// frame where it's animating toward a wrong/placeholder target.
  late final AnimationController _morphController;

  /// Secondary controls (Save/Delete/Cancel) fade in only once the morph
  /// has finished, per design.
  late final AnimationController _controlsController;

  int get _slowMo => DevFlags.slowHeatmapPopoverAnimation ? 10 : 1;

  @override
  void initState() {
    super.initState();
    _intController = TextEditingController(
      text: widget.initialValue?.intValue == null
          ? ''
          : formatTrackerNumber(widget.initialValue!.intValue!),
    );
    _intController.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _intController.text.length,
    );
    _boolValue = widget.initialValue?.boolValue ?? widget.tracker.defaultBool;
    _enumValue =
        widget.initialValue?.enumValue ?? widget.tracker.defaultEnumOption;
    // The opening state, kept so a dismissal can be told apart from an edit
    // that happens to land on the tracker's default — see [_isDirty].
    _initialBool = _boolValue;
    _initialEnum = _enumValue;
    _initialInt = _intController.text;
    // Seed from the tooltip's own already-measured date rect (see
    // [_MorphPopover.anchorDateRect]) so the date-slide layer in [build] can
    // render from frame one instead of waiting for [_measure]'s post-frame
    // remeasurement — otherwise the date is invisible for a frame and then
    // pops in right as the popover opens.
    _tooltipDateRect = widget.anchorDateRect;

    _morphController = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: 240 * _slowMo),
    );
    _controlsController = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: 150 * _slowMo),
    );

    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
  }

  @override
  void dispose() {
    _morphController.dispose();
    _controlsController.dispose();
    _intController.dispose();
    super.dispose();
  }

  /// Measures the editor content's natural size — it's never constrained
  /// by the frame's current animated size (see [_buildEditorContent]), so
  /// this is accurate from the very first frame. Computes the card's
  /// resting position the same way the old hover tooltip positioned
  /// itself (prefer above the anchor, flip below only if there's no room),
  /// then starts the morph exactly once.
  void _measure() {
    if (!mounted) return;
    final box = _cardKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) {
      // Bounded: a content subtree that throws during build never attaches
      // its key, so an unconditional retry re-arms a post-frame callback
      // every frame for the life of the popover.
      if (_measureAttempts++ >= _maxMeasureAttempts) return;
      WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
      return;
    }
    final size = box.size;
    final screen = MediaQuery.sizeOf(context);
    const margin = 8.0;

    var left = widget.anchorRect.left;
    left = left.clamp(
      margin,
      math.max(margin, screen.width - margin - size.width),
    );

    // Share the bottom-left corner with the tooltip rather than floating some
    // distance from it: the card's bottom border lands exactly on the
    // tooltip's bottom border, so the frame's start and end rects touch there
    // and the morph reads as one shape growing upward out of the tooltip
    // instead of leaving a gap.
    //
    // There's deliberately no flip to the tooltip's *top* edge when the card
    // won't fit above. That flip aligned the two top borders instead of the
    // bottom ones, which is a different animation, not a nudged version of the
    // same one — and it fired constantly on sparklines, whose bubble sits
    // above its datapoint and so leaves a card's height of headroom far less
    // often than a heatmap tooltip does. Clamping keeps the bottom borders
    // together for every case that fits and degrades by the smallest possible
    // offset for the few that don't.
    final top = (widget.anchorRect.bottom - size.height)
        .clamp(margin, math.max(margin, screen.height - margin - size.height))
        .toDouble();

    final rect = Offset(left, top) & size;

    // The tooltip content layer is pinned at a constant position
    // (widget.anchorRect), so its date's global rect can be read directly.
    final tooltipDateBox =
        _tooltipDateKey.currentContext?.findRenderObject() as RenderBox?;
    if (tooltipDateBox != null && tooltipDateBox.hasSize) {
      _tooltipDateRect =
          tooltipDateBox.localToGlobal(Offset.zero) & tooltipDateBox.size;
    }

    // The editor content layer is still pinned at widget.anchorRect on this
    // first successful measurement (nothing has set _cardRect yet), so its
    // date's current global position minus that origin gives its offset
    // *within* the card. Re-anchor that offset to the card's real resting
    // position (`rect`) so the target is correct even though the card
    // hasn't actually moved there yet.
    final editorDateBox =
        _editorDateKey.currentContext?.findRenderObject() as RenderBox?;
    if (editorDateBox != null && editorDateBox.hasSize) {
      final localOffset =
          editorDateBox.localToGlobal(Offset.zero) - widget.anchorRect.topLeft;
      _editorDateRect = (rect.topLeft + localOffset) & editorDateBox.size;
    }

    if (rect != _cardRect) {
      setState(() => _cardRect = rect);
    }
    if (!_morphStarted) {
      _morphStarted = true;
      _morphController.forward().whenComplete(() {
        if (mounted) _controlsController.forward();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = paletteColor(widget.tracker.colorValue, context);
    final cardRect = _cardRect ?? widget.anchorRect;
    // Raised clear of the keyboard, which the field's autofocus brings up:
    // a square low on the page opened its editor behind it (BUG-640).
    final media = MediaQuery.of(context);
    final room = media.size.height - media.viewInsets.bottom - 8;
    final lift = _cardRect == null
        ? 0.0
        : math.max(
            0.0,
            math.min(
              cardRect.bottom - room,
              cardRect.top - media.padding.top - 8,
            ),
          );

    return Stack(
      children: [
        // Dismiss tapping outside
        Positioned.fill(
          child: GestureDetector(
            onTap: _handleOutsideTap,
            behavior: HitTestBehavior.opaque,
            child: const SizedBox.expand(),
          ),
        ),
        Positioned.fill(
          child: Transform.translate(
            offset: Offset(0, -lift),
            child: Stack(
              children: [
                // The frame: the one shape that actually moves and resizes from
                // the tooltip's rect to the card's rect, every frame — this is
                // what makes it read as a single popup morphing, not two
                // separate popups shrinking/growing independently.
                AnimatedBuilder(
                  animation: _morphController,
                  builder: (context, _) {
                    final t = Curves.easeInOutCubic.transform(
                      _morphController.value,
                    );
                    final rect = Rect.lerp(widget.anchorRect, cardRect, t)!;
                    return Positioned.fromRect(
                      rect: rect,
                      // The blurred/spread box shadows below are re-rasterized every
                      // tick since their radii are animating — isolating them in
                      // their own compositing layer keeps that repaint from also
                      // repainting the sibling tooltip/editor/date layers in this
                      // Stack, which don't otherwise share a layer with this one.
                      child: RepaintBoundary(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Color.lerp(
                              // Must be the very fill the hover bubble draws with —
                              // this frame starts life sitting exactly on top of it.
                              _tooltipBubbleColor(context),
                              theme.colorScheme.surface,
                              t,
                            ),
                            borderRadius: BorderRadius.lerp(
                              BorderRadius.circular(8),
                              BorderRadius.circular(12),
                              t,
                            ),
                            border: Border.lerp(
                              Border.all(
                                color: VoyagerColors.of(context).hairline,
                              ),
                              Border.all(color: accent, width: 3),
                              t,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: VoyagerColors.of(context).shadow
                                    .withValues(
                                      alpha:
                                          VoyagerColors.of(
                                            context,
                                          ).strongShadowAlpha *
                                          t,
                                    ),
                                blurRadius:
                                    10 *
                                    t *
                                    VoyagerColors.of(context).shadowBlurScale,
                                offset: Offset(0, 4 * t),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
                // Tooltip content — pinned at the tooltip's own rect, fades out
                // early in the morph.
                Positioned(
                  left: widget.anchorRect.left,
                  top: widget.anchorRect.top,
                  child: IgnorePointer(
                    child: FadeTransition(
                      opacity: Tween<double>(begin: 1, end: 0).animate(
                        CurvedAnimation(
                          parent: _morphController,
                          curve: const Interval(0.0, 0.3),
                        ),
                      ),
                      child: _buildTooltipBubble(theme),
                    ),
                  ),
                ),
                // Editor content — pinned at the card's resting position. Stays
                // fully hidden until the frame has completely finished expanding,
                // then fades in via the same controller/timing as the Save/Delete/
                // Cancel row — otherwise its fixed, full size content would appear
                // partway through the expand and overflow the still-growing frame.
                Positioned(
                  left: cardRect.left,
                  top: cardRect.top,
                  child: FadeTransition(
                    opacity: _controlsController,
                    child: _buildEditorContent(theme, accent),
                  ),
                ),
                // The date text — the one piece of content that's continuously
                // visible throughout: instead of fading out of the tooltip and
                // back in on the editor, it slides from its measured resting spot
                // in the tooltip to its measured resting spot in the editor, in
                // lockstep with the frame's own morph.
                // Renders as soon as [_tooltipDateRect] is known (seeded
                // synchronously from [widget.anchorDateRect], so that's frame one)
                // rather than waiting on [_editorDateRect] too — the morph hasn't
                // started at that point anyway (t is still 0), so lerping toward
                // the tooltip's own rect as a placeholder end target is a no-op
                // until [_measure] fills in the real editor-side rect.
                if (_tooltipDateRect != null)
                  AnimatedBuilder(
                    animation: _morphController,
                    builder: (context, _) {
                      final t = Curves.easeInOutCubic.transform(
                        _morphController.value,
                      );
                      final origin = Offset.lerp(
                        _tooltipDateRect!.topLeft,
                        (_editorDateRect ?? _tooltipDateRect!).topLeft,
                        t,
                      )!;
                      return Positioned(
                        left: origin.dx,
                        top: origin.dy,
                        child: IgnorePointer(
                          child: Text(
                            widget.periodLabel,
                            style: TextStyle.lerp(
                              _tooltipDateStyle(theme),
                              _editorDateStyle(theme),
                              t,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTooltipBubble(ThemeData theme) {
    return IntrinsicWidth(
      // constraints outside padding, padding accounting for the frame's own
      // 1px resting border — matches exactly how the real hover tooltip's
      // Container (constraints > decoration [which folds in the border's
      // own inset] > padding) sizes itself, so this reconstruction lines
      // up with it pixel-for-pixel instead of drifting by a couple of px.
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 64),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(11, 7, 11, 7),
          // Shared with the real hover tooltip's own content (see
          // [_tooltipDateValueColumn]) — only the date's opacity differs,
          // since it's drawn here purely to reserve layout space while the
          // visible date text is drawn by the sliding layer in [build].
          child: _tooltipDateValueColumn(
            periodLabel: widget.periodLabel,
            valueLabel: widget.valueLabel,
            valueColor: widget.valueColor,
            theme: theme,
            dateKey: _tooltipDateKey,
            dateOpacity: 0,
          ),
        ),
      ),
    );
  }

  /// Just the editor's content (title row, value editor, buttons) — no
  /// background/border/shadow of its own, since the frame layer in
  /// [build] owns that. Always laid out at its natural width (310) so
  /// [_measure] gets an accurate size regardless of the frame's current
  /// animated size.
  Widget _buildEditorContent(ThemeData theme, Color accent) {
    final content = Material(
      type: MaterialType.transparency,
      child: SizedBox(
        key: _cardKey,
        width: 310,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  // Ellipsised, and the only flexible child in the row: the
                  // card is a fixed 310 wide, so a long tracker name beside a
                  // long period label has nowhere to go and overflowed the
                  // row. The date keeps its natural width because the sliding
                  // layer in [build] animates the real date text onto this
                  // one's measured rect — truncating it would land the slide
                  // on a different string than the one it started from.
                  Expanded(
                    child: Text(
                      widget.tracker.name,
                      style: theme.textTheme.titleSmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  // Invisible — only here to reserve layout space. The
                  // visible date text is drawn by the sliding layer in
                  // [build].
                  Opacity(
                    opacity: 0,
                    child: Text(
                      key: _editorDateKey,
                      widget.periodLabel,
                      style: _editorDateStyle(theme),
                      maxLines: 1,
                      softWrap: false,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _valueEditor(theme, accent),
              const SizedBox(height: 10),
              Row(
                children: [
                  if (widget.initialValue != null)
                    GlassButton(
                      onPressed: _delete,
                      label: 'Delete',
                      color: theme.colorScheme.error,
                      dense: true,
                    ),
                  const Spacer(),
                  GlassButton(
                    onPressed: _save,
                    label: 'Save',
                    color: accent,
                    textColor: onColorLabel(accent),
                    dense: true,
                  ),
                  const SizedBox(width: 8),
                  GlassButton(
                    onPressed: Navigator.of(context).pop,
                    label: 'Cancel',
                    dense: true,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    // Each value editor autofocuses itself (field, switch, option picker), so
    // Space / Enter act on it from the start. Esc goes the way of a click
    // outside: saved if edited, closed either way.
    return Actions(
      actions: {
        DismissIntent: CallbackAction<DismissIntent>(
          onInvoke: (_) => _handleOutsideTap(),
        ),
      },
      child: CtrlEnterToSubmitScope(onSubmit: _save, child: content),
    );
  }

  Widget _valueEditor(ThemeData theme, Color accent) {
    switch (widget.tracker.type) {
      case TrackerType.integer:
        final rawCap = widget.tracker.integerCap;
        // Ordered, not trusted: a tracker can carry a lower limit above its
        // upper one, and `Slider` asserts `min <= max` while `num.clamp`
        // throws outright — both during build, which leaves the editor's
        // subtree throwing instead of showing. See [clampToTrackerRange].
        final minVal = rawCap == null
            ? widget.tracker.defaultInt
            : math.min(widget.tracker.defaultInt, rawCap);
        final cap = rawCap == null
            ? null
            : math.max(widget.tracker.defaultInt, rawCap);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (cap != null) ...[
              Slider(
                min: minVal.toDouble(),
                max: cap.toDouble(),
                // Continuous, not whole-number divisions: snapping would round
                // away a decimal reading the moment the thumb is touched.
                activeColor: accent,
                inactiveColor: accent.withValues(alpha: 0.24),
                value: (double.tryParse(_intController.text) ?? minVal)
                    .clamp(minVal, cap)
                    .toDouble(),
                onChanged: (v) => setState(
                  () => _intController.text = formatTrackerNumber(v),
                ),
              ),
            ],
            VoyagerTextField(
              controller: _intController,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              inputFormatters: [trackerNumberFormatter(signed: false)],
              accentColor: accent,
              // Rebuilds the slider above, which reads this field's text.
              onChanged: cap == null ? null : (_) => setState(() {}),
              onSubmitted: (_) => _save(),
              decoration: const InputDecoration(
                labelText: 'Value',
                isDense: true,
                contentPadding: EdgeInsets.only(
                  left: 16,
                  right: 16,
                  top: 14,
                  bottom: 14,
                ),
              ),
            ),
            if (cap != null) ...[
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.only(left: 16),
                child: Text(
                  '$minVal–$cap',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant.withValues(
                      alpha: 0.6,
                    ),
                  ),
                ),
              ),
            ],
          ],
        );
      case TrackerType.boolean:
        // Enter saves, as it does in the number editor; Space toggles.
        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.enter): _save,
            const SingleActivator(LogicalKeyboardKey.numpadEnter): _save,
          },
          child: SwitchListTile(
            contentPadding: const EdgeInsets.only(left: 6, right: 0),
            dense: true,
            autofocus: true,
            title: const Text('Completed'),
            value: _boolValue ?? false,
            activeColor: accent,
            onChanged: (v) => setState(() => _boolValue = v),
          ),
        );
      // Never opened for a counter — see [_openSparklinePeriodEditor].
      case TrackerType.counter:
        return const SizedBox.shrink();
      case TrackerType.enumType:
        final options = widget.tracker.enumOptions;
        return VoyagerDropdownButtonFormField<String>(
          initialValue: options.contains(_enumValue) ? _enumValue : null,
          accentColor: accent,
          showCaret: false,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Value', isDense: true),
          items: options
              .map((o) => DropdownMenuItem(value: o, child: Text(o)))
              .toList(),
          onChanged: (v) => setState(() => _enumValue = v),
        );
    }
  }

  Future<void> _delete() => _closeOnce(_deleteNow);

  Future<void> _deleteNow() async {
    // Belt and braces alongside the guard in [_openSparklinePeriodEditor]:
    // a virtual tracker's values are derived at display time, so a row
    // written under its id is one nothing ever reads back.
    if (widget.tracker.isDefault) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    // Captured before the editor closes: the toast offering the undo outlives
    // this route, and a `WidgetRef` would not.
    final container = ProviderScope.containerOf(context, listen: false);
    final overlay = Overlay.of(context, rootOverlay: true);
    final navigator = Navigator.of(context);
    final onSaved = widget.onSaved;
    final type = widget.tracker.type;

    final current = widget.initialValue;
    if (current != null) {
      final repository = container.read(trackerRepositoryProvider);
      // The delete button only. Clearing the field and pressing Save also
      // removes the reading (see [_save]), but that is an edit — a toast
      // raised while someone is retyping a number would be noise.
      await softDeleteWithUndo(
        overlay: overlay,
        message: 'Deleted logged value',
        delete: () async {
          await _deleteReading(repository, current, type);
          onSaved();
        },
        restore: () async {
          // Rebuilt rather than `copyWith`'d — not because `copyWith` cannot
          // clear the tombstone (its `_unset` sentinel means it can, unlike
          // the rest of the app's models) but because it offers no way to set
          // an explicit version, and the restore has to outrank the tombstone.
          //
          // The version is resolved against disk rather than against the
          // snapshot — see [restoreVersionFrom].
          final onDisk = await repository.getValue(current.id);
          // A row that only lost this type's reading isn't a tombstone; it
          // counts as restored once that reading is back.
          abortIfAlreadyRestored(
            found: onDisk != null && hasReadingOfType(onDisk, type),
            deletedAt: onDisk?.deletedAt,
          );
          await repository.upsertValue(
            TrackerValue(
              id: current.id,
              createdAt: current.createdAt,
              updatedAt: utcNow(),
              version: restoreVersionFrom(
                preDeleteVersion: current.version,
                currentVersion: onDisk?.version,
              ),
              trackerId: current.trackerId,
              periodStart: current.periodStart,
              intValue: current.intValue,
              boolValue: current.boolValue,
              enumValue: current.enumValue,
            ),
          );
          onSaved();
        },
      );
    }
    navigator.pop();
  }

  Future<void> _save() => _closeOnce(_commit);

  Future<void> _commit() async {
    // See [_delete] — a write under a virtual tracker's id is unreadable.
    if (widget.tracker.isDefault) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    // No dirty check here on purpose — see [_handleOutsideTap]. Pressing Save
    // (or Enter) is an affirmative act, and on a boolean tracker whose
    // `defaultBool` is already `false` it is the *only* way to record a
    // deliberate "no", which is a real state: it breaks the streak, where a
    // period with no record at all merely doesn't extend it.
    final now = utcNow();
    final current = widget.initialValue;
    double? intVal;
    bool? boolVal;
    String? enumVal;

    switch (widget.tracker.type) {
      case TrackerType.integer:
        final text = _intController.text.trim();
        if (text.isEmpty) {
          if (current != null) {
            await _deleteReading(
              ref.read(trackerRepositoryProvider),
              current,
              widget.tracker.type,
            );
            widget.onSaved();
          }
          if (mounted) Navigator.of(context).pop();
          return;
        }
        final raw = double.tryParse(text);
        if (raw == null) {
          Navigator.of(context).pop();
          return;
        }
        intVal = clampToTrackerRange(raw, widget.tracker);
      case TrackerType.boolean:
        boolVal = _boolValue;
      case TrackerType.enumType:
        enumVal = _enumValue;
      // Never opened for a counter — see [_openSparklinePeriodEditor].
      case TrackerType.counter:
        if (mounted) Navigator.of(context).pop();
        return;
    }

    final repo = ref.read(trackerRepositoryProvider);
    final id =
        current?.id ?? trackerValueId(widget.tracker.id, widget.periodDate);
    // Read back from disk rather than trusting [initialValue]: `listValues`
    // filters tombstones out, so re-entering a value on a deleted period
    // arrives here with a null `current` even though the row still exists at
    // a higher version. Writing it at version 0 let the remote tombstone
    // outrank the fresh local value and delete it again on the next pull.
    final onDisk = await repo.getValue(id);
    // A reading logged under another type is hidden, not discarded.
    final kept = otherTypeReadings(onDisk, widget.tracker.type);

    await repo.upsertValue(
      TrackerValue(
        id: id,
        trackerId: widget.tracker.id,
        periodStart: widget.periodDate,
        intValue: intVal ?? kept.intValue,
        boolValue: boolVal ?? kept.boolValue,
        enumValue: enumVal ?? kept.enumValue,
        createdAt: onDisk?.createdAt ?? current?.createdAt ?? now,
        updatedAt: now,
        // A write is a new revision of whatever is already there.
        version: (onDisk?.version ?? 0) + 1,
        // Re-entering a value on a deleted period lifts the tombstone rather
        // than silently inheriting it.
        deletedAt: null,
      ),
    );

    widget.onSaved();
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _handleOutsideTap() => _closeOnce(_dismiss);

  Future<void> _dismiss() async {
    // A dismissal is not an edit. The editor is seeded from the tracker's
    // *defaults* on a period that was never logged, so "untouched" and
    // "deliberately the default value" occupy the same fields — only
    // [_isDirty] can tell them apart. Committing unconditionally meant
    // hovering a never-logged boolean square, clicking it and clicking away
    // persisted `boolValue: false` with no interaction at all: the square
    // gained a border, its tooltip flipped to "Not completed", the day
    // stopped counting toward the notification bell's pending prompt, and the
    // completion rate dropped.
    if (!_isDirty) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    await _commit();
  }
}

// ---------------------------------------------------------------------------
// Single Heatmap Square
// ---------------------------------------------------------------------------

class _HeatmapSquare extends ConsumerStatefulWidget {
  const _HeatmapSquare({
    required this.tracker,
    required this.valuesByDay,
    required this.hasSingleIntValue,
    required this.periodDate,
    required this.maxInPeriod,
    required this.analytics,
    required this.size,
    this.cell,
  });

  final StatisticTracker tracker;

  /// See [_HoverEditPopover.cell].
  final Widget Function(Widget square)? cell;

  /// This tracker's values keyed by calendar day (see [_HeatmapRow.build]) —
  /// an O(1) lookup for this square's [periodDate] instead of each square
  /// independently scanning the full value history.
  final Map<DateTime, TrackerValue> valuesByDay;

  /// Whether this tracker has ever recorded exactly one value, precomputed
  /// once per row (see [_HeatmapRow.build]) instead of re-scanned by
  /// [AnalyticsService.heatmapIntensity] for every square in the row.
  final bool hasSingleIntValue;
  final DateTime periodDate;
  final double maxInPeriod;
  final AnalyticsService analytics;
  final double size;

  @override
  ConsumerState<_HeatmapSquare> createState() => _HeatmapSquareState();
}

class _HeatmapSquareState extends ConsumerState<_HeatmapSquare> {
  TrackerValue? _findValue() {
    return widget.valuesByDay[DateTime(
      widget.periodDate.year,
      widget.periodDate.month,
      widget.periodDate.day,
    )];
  }

  @override
  Widget build(BuildContext context) {
    // Captured, not called through `ref` later: an editor callback can
    // outlive the element that opened it. See
    // [trackerCacheInvalidatorProvider].
    final invalidateTrackerCache = ref.read(trackerCacheInvalidatorProvider);
    final value = _findValue();
    final intensity = widget.analytics.heatmapIntensity(
      type: widget.tracker.type,
      value: value,
      tracker: widget.tracker,
      maxInPeriod: widget.maxInPeriod == 0 ? 1 : widget.maxInPeriod,
      hasSingleIntValue: widget.hasSingleIntValue,
    );
    final color = paletteColor(widget.tracker.colorValue, context);
    final bgColor = intensity == 0
        ? color.withValues(alpha: 0.10)
        : color.withValues(alpha: 0.15 + 0.85 * intensity);

    return _hoverTooltip(
      context: context,
      periodLabel: _tooltipPeriodLabel(
        widget.periodDate,
        widget.tracker.cadence,
      ),
      type: widget.tracker.type,
      value: value,
      tracker: widget.tracker,
      periodDate: widget.periodDate,
      valueColor: value == null ? null : _heatmapValueColor(color, intensity),
      onSaved: () => invalidateTrackerCache(widget.tracker.id),
      cell: widget.cell,
      child: Container(
        width: widget.size,
        height: widget.size,
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(5),
          border: _heatmapCellBorder(
            context,
            color,
            intensity,
            hasValue: value != null,
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Calendar View
// ---------------------------------------------------------------------------

/// Opens [_StatisticDetailPopup] for [tracker] — the large overlay that
/// replaced the old Calendar view mode. Dismissed by tapping the scrim, the
/// close button, or Escape.
// ---------------------------------------------------------------------------
// Right-click context menu for stat tiles
// ---------------------------------------------------------------------------

/// Builds the right-click menu for a stat tile: edit the tracker, view its
/// common statistics, or delete it. Empty for built-in default trackers, which
/// are derived at display time and can't be edited or deleted.
List<ContextMenuItem> _statTileMenuItems({
  required BuildContext context,
  required WidgetRef ref,
  required StatisticTracker tracker,
}) {
  if (tracker.isDefault) return const [];
  return [
    ContextMenuItem(
      label: 'Edit',
      icon: PhosphorIconsRegular.pencilSimple,
      onTap: () => unawaited(_editTracker(context, ref, tracker)),
    ),
    ContextMenuItem(
      label: 'Statistics',
      icon: PhosphorIconsRegular.chartBar,
      onTap: () => _showTrackerStatistics(context, tracker),
    ),
    ContextMenuItem(
      label: 'Delete',
      icon: PhosphorIconsRegular.trash,
      isDestructive: true,
      onTap: () => unawaited(_deleteTracker(context, ref, tracker)),
    ),
  ];
}

Future<void> _editTracker(
  BuildContext context,
  WidgetRef ref,
  StatisticTracker tracker,
) async {
  final updated = await showVoyagerDialog<_TrackerDialogResult>(
    context: context,
    builder: (_) => _TrackerDialog(tracker: tracker),
  );
  if (updated == null) return;
  await ref.read(trackerRepositoryProvider).upsertTracker(updated.tracker);
  ref.invalidate(trackersProvider);
}

Future<void> _deleteTracker(
  BuildContext context,
  WidgetRef ref,
  StatisticTracker tracker, {
  VoidCallback? onConfirmed,
}) async {
  // Captured before the confirm: the delete unmounts the tile that asked for
  // it, and the toast offering the undo has to outlive it.
  final container = ProviderScope.containerOf(context, listen: false);
  final overlay = Overlay.of(context, rootOverlay: true);

  final confirmed = await showConfirmDialog(
    context,
    title: 'Delete statistic?',
    message: '"${tracker.name}" and its logged values will be moved to trash.',
  );
  if (!confirmed) return;
  onConfirmed?.call();
  final repository = container.read(trackerRepositoryProvider);

  await softDeleteWithUndo(
    overlay: overlay,
    message: deletedMessage(tracker.name, fallback: 'statistic'),
    delete: () async {
      await repository.softDeleteTracker(tracker.id);
      container.invalidate(trackersProvider);
    },
    restore: () async {
      // Rebuilt rather than `copyWith`'d: `copyWith` reads
      // `deletedAt ?? this.deletedAt`, so it cannot clear a tombstone.
      //
      // Only the tracker row is tombstoned — `softDeleteTracker` leaves the
      // logged values alone, and they are filtered out by the tracker being
      // gone rather than by tombstones of their own. So putting the tracker
      // back brings its whole history with it.
      //
      // The version is resolved against disk rather than against the snapshot
      // — see [restoreVersionFrom].
      final current = await repository.getTracker(tracker.id);
      abortIfAlreadyRestored(
        found: current != null,
        deletedAt: current?.deletedAt,
      );
      await repository.upsertTracker(
        StatisticTracker(
          id: tracker.id,
          createdAt: tracker.createdAt,
          updatedAt: utcNow(),
          version: restoreVersionFrom(
            preDeleteVersion: tracker.version,
            currentVersion: current?.version,
          ),
          name: tracker.name,
          type: tracker.type,
          cadence: tracker.cadence,
          colorValue: tracker.colorValue,
          showOnCalendar: tracker.showOnCalendar,
          integerCap: tracker.integerCap,
          defaultInt: tracker.defaultInt,
          defaultBool: tracker.defaultBool,
          enumOptions: tracker.enumOptions,
          defaultEnumOption: tracker.defaultEnumOption,
          trackingStyle: tracker.trackingStyle,
          fitAxisToData: tracker.fitAxisToData,
          starred: tracker.starred,
          sortOrder: tracker.sortOrder,
          isDefault: tracker.isDefault,
        ),
      );
      container.invalidate(trackersProvider);
    },
  );
}

void _showTrackerStatistics(BuildContext context, StatisticTracker tracker) {
  showVoyagerDialog<void>(
    context: context,
    builder: (_) => _TrackerStatisticsDialog(tracker: tracker),
  );
}

Future<void> _showStatisticDetail({
  required BuildContext context,
  required StatisticTracker tracker,
  required AnalyticsService analytics,
}) {
  return showVoyagerDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierColor: VoyagerColors.of(context).scrim,
    builder: (_) =>
        _StatisticDetailPopup(tracker: tracker, analytics: analytics),
  );
}

/// Advances [date] by one [cadence] period (used for streak detection).
DateTime _nextTrackerPeriod(DateTime date, TrackerCadence cadence) {
  return switch (cadence) {
    TrackerCadence.daily => DateTime(date.year, date.month, date.day + 1),
    TrackerCadence.weekly => DateTime(date.year, date.month, date.day + 7),
    TrackerCadence.monthly => DateTime(date.year, date.month + 1, date.day),
    TrackerCadence.yearly => DateTime(date.year + 1, date.month, date.day),
  };
}

/// Removes [value]'s reading of [type]. A row that also holds a reading of
/// another type, logged before the tracker's type changed and hidden since,
/// keeps that one and only loses this field; any other row is soft-deleted.
Future<void> _deleteReading(
  TrackerRepository repository,
  TrackerValue value,
  TrackerType type,
) async {
  final kept = otherTypeReadings(value, type);
  if (kept.intValue == null &&
      kept.boolValue == null &&
      kept.enumValue == null) {
    return repository.softDeleteValue(value.id);
  }
  final row = await repository.getValue(value.id) ?? value;
  await repository.upsertValue(
    row.copyWith(
      intValue: kept.intValue,
      boolValue: kept.boolValue,
      enumValue: kept.enumValue,
    ),
  );
}

/// Singular unit noun for a cadence, e.g. "day"/"week"/"month"/"year".
String _cadenceUnit(TrackerCadence cadence) {
  return switch (cadence) {
    TrackerCadence.daily => 'day',
    TrackerCadence.weekly => 'week',
    TrackerCadence.monthly => 'month',
    TrackerCadence.yearly => 'year',
  };
}

/// Longest run of chronologically consecutive periods (each exactly one
/// [_nextTrackerPeriod] step after the previous) in [sortedPeriods], along
/// with the current run — the unbroken run ending at the most recent
/// period, however long ago that period was. [sortedPeriods] must already be
/// sorted ascending and deduplicated to date-only values.
({int longest, int current}) _streakStats(
  List<DateTime> sortedPeriods,
  TrackerCadence cadence,
) {
  if (sortedPeriods.isEmpty) return (longest: 0, current: 0);
  var longest = 1;
  var run = 1;
  for (var i = 1; i < sortedPeriods.length; i++) {
    final expected = _nextTrackerPeriod(sortedPeriods[i - 1], cadence);
    if (sortedPeriods[i] == expected) {
      run++;
    } else {
      run = 1;
    }
    if (run > longest) longest = run;
  }
  return (longest: longest, current: run);
}

/// Extra statistics shown only in the click-through detail popup — how many
/// times the tracker has been recorded (type-aware: a true-count for
/// booleans, a per-option breakdown for enums) and the longest streak of
/// consecutive periods (a true-streak for booleans). Deliberately not shown
/// anywhere else (e.g. the grid tiles or the right-click "Statistics"
/// dialog), per design — this is extra depth for the view the user already
/// opened to look closely at one statistic.
class _DetailStatisticsSection extends ConsumerWidget {
  const _DetailStatisticsSection({required this.tracker});

  final StatisticTracker tracker;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final valuesAsync = ref.watch(trackerValuesProvider(tracker.id).settled);
    // The journal count has no chip of its own; it rides along here.
    final journalCount = tracker.id == kJournalEntriesTrackerId
        ? ref.watch(journalsProvider.settled).valueOrNull?.length
        : null;
    return valuesAsync.when(
      data: (values) => _buildStats(context, values, journalCount),
      loading: () => const SizedBox.shrink(),
      error: (_, __) => const SizedBox.shrink(),
    );
  }

  Widget _buildStats(
    BuildContext context,
    List<TrackerValue> values,
    int? journalCount,
  ) {
    if (values.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);

    final rows = <Widget>[
      if (journalCount != null)
        _row(context, 'Journals', compactNumberLabel(journalCount)),
    ];
    ({int longest, int current}) streak;
    final unit = _cadenceUnit(tracker.cadence);
    String streakLabel(int n) => '$n ${n == 1 ? unit : '${unit}s'}';

    // The virtual Word Count tracker has a value on every day since the first
    // entry (0 on silent days — see [wordCountTrackerValues]), so a value
    // count, streaks and a lowest say nothing; average and highest are taken
    // over the days that have words.
    if (tracker.id == kWordCountTrackerId) {
      final days = values
          .map((v) => v.intValue ?? 0)
          .where((n) => n > 0)
          .toList();
      if (days.isEmpty) return const SizedBox.shrink();
      final average = days.reduce((a, b) => a + b) / days.length;
      final highest = days.reduce((a, b) => a > b ? a : b);
      rows.addAll([
        _row(context, 'Average', average.toStringAsFixed(1)),
        _row(context, 'Highest', compactNumberLabel(highest)),
      ]);
      return _section(theme, rows);
    }

    // The virtual Streak tracker also has a value on every day since the
    // first entry: the length of the run ending that day, 0 on silent days
    // (see [streakTrackerValues]). Its streaks are read off those run lengths
    // (the current one ending at the last journaled day, as [_streakStats]
    // does); a value count, average and lowest would describe calendar days.
    if (tracker.id == kStreakTrackerId) {
      final runs = values.map((v) => (v.intValue ?? 0).toInt()).toList();
      final journaled = runs.where((n) => n > 0).length;
      if (journaled == 0) return const SizedBox.shrink();
      final current = runs.lastWhere((n) => n > 0);
      final longest = runs.reduce((a, b) => a > b ? a : b);
      rows.addAll([
        _row(context, 'Days journaled', compactNumberLabel(journaled)),
        _row(context, 'Current streak', streakLabel(current)),
        _row(context, 'Longest streak', streakLabel(longest)),
      ]);
      return _section(theme, rows);
    }

    // A counter's values are derived too, one running total for every period
    // since creation (see [counterSeriesValues]), so a count and streaks would
    // count graph points rather than changes.
    if (tracker.type == TrackerType.counter) {
      final totals = values.map((v) => v.intValue ?? 0).toList();
      final average = totals.reduce((a, b) => a + b) / totals.length;
      final highest = totals.reduce((a, b) => a > b ? a : b);
      final lowest = totals.reduce((a, b) => a < b ? a : b);
      rows.addAll([
        _row(context, 'Average', formatTrackerNumber(average)),
        _row(context, 'Highest', _trackerStatLabel(highest)),
        _row(context, 'Lowest', _trackerStatLabel(lowest)),
      ]);
      return _section(theme, rows);
    }

    switch (tracker.type) {
      case TrackerType.integer:
      case TrackerType.counter:
        rows.add(
          _row(context, 'Entries logged', compactNumberLabel(values.length)),
        );
        final periods =
            (values.map((v) => dateOnly(v.periodStart)).toSet().toList())
              ..sort();
        streak = _streakStats(periods, tracker.cadence);
        final ints = values.map((v) => v.intValue).whereType<double>().toList();
        if (ints.isNotEmpty) {
          final average = ints.reduce((a, b) => a + b) / ints.length;
          final highest = ints.reduce((a, b) => a > b ? a : b);
          final lowest = ints.reduce((a, b) => a < b ? a : b);
          rows.addAll([
            _row(context, 'Average', formatTrackerNumber(average)),
            _row(context, 'Highest', _trackerStatLabel(highest)),
            _row(context, 'Lowest', _trackerStatLabel(lowest)),
          ]);
        }
      case TrackerType.boolean:
        final trueCount = values.where((v) => v.boolValue == true).length;
        // Virtual default trackers (Journal Entries, Dream Logged, Worked Out)
        // derive their values true-only — a day without one gets no value at
        // all rather than a false — so a true-count is really just a count of
        // the days that have a value, and the completion rate is 100% by
        // construction and says nothing. Real boolean trackers can record a
        // deliberate false (see [_handleOutsideTap]), so both rows stay there.
        rows.add(
          _row(
            context,
            tracker.isDefault ? 'Days logged' : 'Recorded true',
            compactNumberLabel(trueCount),
          ),
        );
        if (!tracker.isDefault) {
          final completionRate = trueCount / values.length * 100;
          rows.add(
            _row(
              context,
              'Completion rate',
              '${completionRate.toStringAsFixed(0)}%',
            ),
          );
        }
        final truePeriods =
            (values
                  .where((v) => v.boolValue == true)
                  .map((v) => dateOnly(v.periodStart))
                  .toSet()
                  .toList())
              ..sort();
        streak = _streakStats(truePeriods, tracker.cadence);
      case TrackerType.enumType:
        for (final option in tracker.enumOptions) {
          final count = values.where((v) => v.enumValue == option).length;
          rows.add(_row(context, option, compactNumberLabel(count)));
        }
        final periods =
            (values.map((v) => dateOnly(v.periodStart)).toSet().toList())
              ..sort();
        streak = _streakStats(periods, tracker.cadence);
    }

    rows.add(_row(context, 'Current streak', streakLabel(streak.current)));
    rows.add(_row(context, 'Longest streak', streakLabel(streak.longest)));

    return _section(theme, rows);
  }

  Widget _section(ThemeData theme, List<Widget> rows) {
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'STATISTICS',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              letterSpacing: 1.0,
            ),
          ),
          const SizedBox(height: 8),
          ...rows,
        ],
      ),
    );
  }

  Widget _row(BuildContext context, String label, String value) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: theme.textTheme.bodyMedium),
          Text(
            value,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.bold,
              color: theme.colorScheme.primary,
            ),
          ),
        ],
      ),
    );
  }
}

/// Summary "common statistics" for a tracker — entries logged, streaks and
/// value aggregates — computed from its recorded values.
class _TrackerStatisticsDialog extends ConsumerWidget {
  const _TrackerStatisticsDialog({required this.tracker});

  final StatisticTracker tracker;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final color = paletteColor(tracker.colorValue, context);
    final valuesAsync = ref.watch(trackerValuesProvider(tracker.id).settled);

    return AlertDialog(
      title: Row(
        children: [
          CircleAvatar(radius: 6, backgroundColor: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              tracker.name.isEmpty ? 'Statistic' : tracker.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 340,
        child: valuesAsync.when(
          data: (values) => _buildStats(context, values),
          loading: () => const SizedBox(
            height: 60,
            child: Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          ),
          error: (e, _) => Text('$e', style: theme.textTheme.bodySmall),
        ),
      ),
      actions: [
        GlassButton(
          onPressed: () => Navigator.of(context).pop(),
          label: 'Close',
          dense: true,
        ),
      ],
    );
  }

  Widget _buildStats(BuildContext context, List<TrackerValue> values) {
    final theme = Theme.of(context);
    if (values.isEmpty) {
      return Text(
        'No values logged yet.',
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      );
    }

    // A counter has a derived running total for every period since creation
    // (see [counterSeriesValues]), so counts, streaks and logged dates would
    // describe graph points rather than changes.
    if (tracker.type == TrackerType.counter) {
      final totals = values.map((v) => v.intValue ?? 0).toList();
      final average = totals.reduce((a, b) => a + b) / totals.length;
      final highest = totals.reduce((a, b) => a > b ? a : b);
      final lowest = totals.reduce((a, b) => a < b ? a : b);
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _row(context, 'Average', formatTrackerNumber(average)),
          _row(context, 'Highest', _trackerStatLabel(highest)),
          _row(context, 'Lowest', _trackerStatLabel(lowest)),
        ],
      );
    }

    // Unique recorded periods (date-only), oldest first — the basis for both
    // the "entries logged" count and the date range.
    final periods =
        (values.map((v) => dateOnly(v.periodStart)).toSet().toList())..sort();

    // A boolean tracker's streak counts only the periods recorded `true`; an
    // explicit "no" breaks it. Counting every recorded period, whatever it
    // held, reported a 7-day streak for a week of explicit "no" answers here
    // while the detail popup — which filters first — reported 0, two
    // different numbers under the same "Longest streak" label.
    //
    // Through the shared helper rather than a second inlined copy: the two
    // had drifted apart on the empty case, the helper returning 0 and the
    // copy seeding both counters at 1.
    final streakPeriods = tracker.type == TrackerType.boolean
        ? (values
              .where((v) => v.boolValue == true)
              .map((v) => dateOnly(v.periodStart))
              .toSet()
              .toList()
            ..sort())
        : periods;
    final streak = _streakStats(streakPeriods, tracker.cadence);
    final longestStreak = streak.longest;
    final currentStreak = streak.current;

    final unit = _cadenceUnit(tracker.cadence);
    String streakLabel(int n) => '$n ${n == 1 ? unit : '${unit}s'}';

    final firstDate = DateFormat.yMMMd().format(periods.first);
    final lastDate = DateFormat.yMMMd().format(periods.last);

    final rows = <Widget>[
      _row(context, 'Entries logged', compactNumberLabel(values.length)),
      _row(context, 'Current streak', streakLabel(currentStreak)),
      _row(context, 'Longest streak', streakLabel(longestStreak)),
    ];

    switch (tracker.type) {
      case TrackerType.integer:
        final ints = values.map((v) => v.intValue).whereType<double>().toList();
        if (ints.isNotEmpty) {
          final total = ints.reduce((a, b) => a + b);
          final highest = ints.reduce((a, b) => a > b ? a : b);
          final average = total / ints.length;
          rows.addAll([
            _row(context, 'Total', _trackerStatLabel(total)),
            _row(context, 'Average', formatTrackerNumber(average)),
            _row(context, 'Highest', _trackerStatLabel(highest)),
          ]);
        }
      case TrackerType.boolean:
        final completed = values.where((v) => v.boolValue == true).length;
        rows.add(
          _row(context, 'Times completed', compactNumberLabel(completed)),
        );
      case TrackerType.enumType:
      case TrackerType.counter:
        break;
    }

    rows.addAll([
      _row(context, 'First logged', firstDate),
      _row(context, 'Last logged', lastDate),
    ]);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: rows,
    );
  }

  Widget _row(BuildContext context, String label, String value) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: theme.textTheme.bodyMedium),
          Text(
            value,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.bold,
              color: theme.colorScheme.primary,
            ),
          ),
        ],
      ),
    );
  }
}

class _StatisticDetailPopup extends ConsumerWidget {
  const _StatisticDetailPopup({required this.tracker, required this.analytics});

  final StatisticTracker tracker;
  final AnalyticsService analytics;

  /// Steps the visible window by [delta] pages (-1 left/earlier, 1
  /// right/later), matching whichever calendar [build] is showing for
  /// [tracker]. The consecutive style renders a line chart with no windowed
  /// range, so there's nothing to page there.
  void _page(WidgetRef ref, StatisticTracker? tracker, int delta) {
    if (tracker == null) return;
    if (tracker.effectiveTrackingStyle == TrackerStyle.consecutive) return;
    if (tracker.cadence == TrackerCadence.monthly) {
      ref
          .read(_calendarViewMonthlyBaseYearProvider(tracker.id).notifier)
          .update((y) => y + _monthGridWindowYears * delta);
    } else if (tracker.cadence == TrackerCadence.yearly) {
      ref
          .read(_calendarViewYearlyBaseYearProvider(tracker.id).notifier)
          .update((y) => y + _yearGridWindowYears * delta);
    } else {
      ref
          .read(_calendarViewYearProvider(tracker.id).notifier)
          .update((y) => y + delta);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final settings =
        ref.watch(settingsProvider.settled).value ?? const AppSettings();
    final color = paletteColor(tracker.colorValue, context);

    // The same widget the Calendar page uses for its own period navigation, so
    // the arrows (and the configurable letter keys) behave identically in both
    // places. It listens on [HardwareKeyboard] rather than a [Focus] node,
    // so it works the moment the popup opens without anything having to take
    // focus first.
    return CalendarKeyboardShortcuts(
      navigateLeftKey: settings.calendarNavigateLeftKey,
      navigateRightKey: settings.calendarNavigateRightKey,
      onNavigate: (delta) => _page(ref, tracker, delta),
      child: Dialog(
        // Fully opaque, unlike the calendar's own translucent panels: this
        // sits directly over the grid it was opened from, and letting the
        // tiles show through would leave the chart competing with a heatmap
        // behind it.
        backgroundColor: theme.colorScheme.surface.withValues(alpha: 1),
        insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 40),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: color.withValues(alpha: 0.25)),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // ── Header ────────────────────────────────────────────
                Row(
                  children: [
                    CircleAvatar(radius: 6, backgroundColor: color),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            tracker.name,
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            '${tracker.cadence.name} · '
                            '${_typeLabel(tracker.type)}',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    // Built-in trackers are derived, not stored — nothing
                    // about them is editable.
                    if (!tracker.isDefault)
                      IconButton(
                        icon: const Icon(
                          PhosphorIconsRegular.pencilSimple,
                          size: 18,
                        ),
                        tooltip: 'Edit tracker',
                        padding: EdgeInsets.zero,
                        constraints: kMinTouchTarget,
                        onPressed: () async {
                          final updated =
                              await showVoyagerDialog<_TrackerDialogResult>(
                                context: context,
                                builder: (_) => _TrackerDialog(
                                  tracker: tracker,
                                  // Nothing left to show here.
                                  onDeleted: () => Navigator.of(context).pop(),
                                ),
                              );
                          if (updated == null) return;
                          await ref
                              .read(trackerRepositoryProvider)
                              .upsertTracker(updated.tracker);
                          ref.invalidate(trackersProvider);
                        },
                      ),
                    IconButton(
                      icon: const Icon(PhosphorIconsRegular.x, size: 18),
                      tooltip: 'Close',
                      padding: EdgeInsets.zero,
                      constraints: kMinTouchTarget,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                // ── Body ──────────────────────────────────────────────
                Flexible(
                  child: VoyagerScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _StatisticDetailBody(
                          tracker: tracker,
                          analytics: analytics,
                        ),
                        _DetailStatisticsSection(tracker: tracker),
                      ],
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

/// Picks the right calendar body for [tracker] — the same dispatch the old
/// Calendar view mode used.
class _StatisticDetailBody extends StatelessWidget {
  const _StatisticDetailBody({required this.tracker, required this.analytics});

  final StatisticTracker tracker;
  final AnalyticsService analytics;

  @override
  Widget build(BuildContext context) {
    if (tracker.type == TrackerType.counter) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ConsecutiveCalendarChart(tracker: tracker, analytics: analytics),
          const SizedBox(height: 20),
          _CounterDetail(tracker: tracker),
        ],
      );
    }
    if (tracker.effectiveTrackingStyle == TrackerStyle.consecutive) {
      return _ConsecutiveCalendarChart(tracker: tracker, analytics: analytics);
    }
    return switch (tracker.cadence) {
      TrackerCadence.monthly => _MonthGridCalendar(
        tracker: tracker,
        analytics: analytics,
      ),
      TrackerCadence.yearly => _YearGridCalendar(
        tracker: tracker,
        analytics: analytics,
      ),
      _ => _YearHeatmapCalendar(tracker: tracker, analytics: analytics),
    };
  }
}

// ---------------------------------------------------------------------------
// Counter calendar and log
// ---------------------------------------------------------------------------

/// A counter's day-by-day view: a month calendar of daily changes, whatever
/// the graph resolution, since changes are stored per day. Selecting today or
/// a past day gives it − and +, which is how past days are changed. Beside it,
/// the log: one erasable row per day whose changes didn't cancel out.
class _CounterDetail extends ConsumerStatefulWidget {
  const _CounterDetail({required this.tracker});

  final StatisticTracker tracker;

  @override
  ConsumerState<_CounterDetail> createState() => _CounterDetailState();
}

class _CounterDetailState extends ConsumerState<_CounterDetail> {
  static const _cellHeight = 52.0;
  static const _logWidth = 260.0;

  /// Rows the phone's history shows at first, and more each Show more:
  /// there it isn't lazy, and a counter used daily for years has a row for
  /// every one of those days.
  static const _logPage = 60;
  var _logShown = _logPage;

  late DateTime _month;
  late DateTime _selected;

  @override
  void initState() {
    super.initState();
    _selected = dateOnly(DateTime.now());
    _month = DateTime(_selected.year, _selected.month);
  }

  Future<void> _erase(DateTime day) async {
    final trackerId = widget.tracker.id;
    // Read up front: the popup can close before the erase lands, and the
    // toast offering the undo outlives it.
    final container = ProviderScope.containerOf(context, listen: false);
    final overlay = Overlay.of(context, rootOverlay: true);
    final repository = container.read(trackerRepositoryProvider);
    final deviceId = container.read(deviceIdProvider);
    var erased = 0;
    await softDeleteWithUndo(
      overlay: overlay,
      message: 'Erased ${DateFormat.yMMMd().format(day)}',
      delete: () async {
        erased = await repository.eraseCounterDay(
          trackerId,
          day,
          deviceId: deviceId,
        );
        container.invalidate(counterAdjustmentsProvider(trackerId));
      },
      restore: () async {
        if (erased == 0) return;
        await repository.adjustCounter(
          trackerId: trackerId,
          day: day,
          deviceId: deviceId,
          delta: erased,
        );
        container.invalidate(counterAdjustmentsProvider(trackerId));
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = paletteColor(widget.tracker.colorValue, context);
    final adjustments =
        ref
            .watch(counterAdjustmentsProvider(widget.tracker.id).settled)
            .valueOrNull ??
        const <CounterAdjustment>[];
    final changes = counterDailyChanges(adjustments);
    final weekStartsMonday =
        ref.watch(settingsProvider.settled).value?.weekStartsOnMonday ?? true;
    final step = ref.watch(counterStepProvider);
    final today = dateOnly(DateTime.now());
    final gridDates = monthGridDates(
      _month,
      weekStartsMonday: weekStartsMonday,
    );
    // The grid's days are consecutive, so one scan for the total before the
    // first of them and a running sum covers every cell.
    final first = gridDates.first;
    var running = counterTotalThrough(
      adjustments,
      DateTime(first.year, first.month, first.day - 1),
    );
    final totals = <DateTime, int>{
      for (final day in gridDates) day: running += changes[day] ?? 0,
    };

    final calendar = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            IconButton(
              icon: const Icon(PhosphorIconsRegular.caretLeft, size: 16),
              tooltip: 'Previous month',
              onPressed: () => setState(
                () => _month = DateTime(_month.year, _month.month - 1),
              ),
            ),
            Expanded(
              child: Text(
                DateFormat.yMMMM().format(_month),
                textAlign: TextAlign.center,
                style: theme.textTheme.titleSmall?.copyWith(color: color),
              ),
            ),
            IconButton(
              icon: const Icon(PhosphorIconsRegular.caretRight, size: 16),
              tooltip: 'Next month',
              onPressed: () => setState(
                () => _month = DateTime(_month.year, _month.month + 1),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        WeekdayHeaderRow(
          weekStartsMonday: weekStartsMonday,
          labelStyle: calendarWeekdayLabelStyle(
            context,
            fontSize: MonthDayCellStyle.compact.fontSize,
          ),
        ),
        const SizedBox(height: 4),
        for (final week in _weeks(gridDates))
          Row(
            children: [
              for (final day in week)
                Expanded(
                  child: _dayCell(
                    context,
                    day: day,
                    change: changes[day] ?? 0,
                    total: totals[day]!,
                    isFuture: day.isAfter(today),
                    color: color,
                  ),
                ),
            ],
          ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: Text(
                DateFormat.yMMMEd().format(_selected),
                style: theme.textTheme.bodyMedium,
              ),
            ),
            CounterStepper(
              value:
                  totals[_selected] ??
                  counterTotalThrough(adjustments, _selected),
              color: color,
              textStyle: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
              onStep: step == null
                  ? null
                  : (delta) =>
                        unawaited(step(widget.tracker.id, _selected, delta)),
            ),
          ],
        ),
      ],
    );

    final logDays = [
      for (final entry in changes.entries)
        if (entry.value != 0) entry.key,
    ]..sort((a, b) => b.compareTo(a));
    // [bounded]: beside the calendar, a box of its own that scrolls. Under
    // it, as on a phone, every row in the popup's own scroll, so a swipe on
    // the list moves the popup and a short list takes only its rows
    // (BUG-632).
    Widget log({required bool bounded}) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'HISTORY',
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            letterSpacing: 1.0,
          ),
        ),
        const SizedBox(height: 8),
        if (logDays.isEmpty)
          Text(
            'No changes yet.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          )
        else
          // Beside the calendar, lazily built and bounded: a counter used
          // daily for years has a row for every one of those days.
          SizedBox(
            height: bounded ? 6 * _cellHeight + 40 : null,
            child: ListView.builder(
              // Not the status bar's inset, which left a blank gap above
              // the first row.
              padding: EdgeInsets.zero,
              shrinkWrap: !bounded,
              physics: bounded ? null : const NeverScrollableScrollPhysics(),
              itemCount: bounded
                  ? logDays.length
                  : math.min(logDays.length, _logShown),
              itemBuilder: (context, i) {
                final day = logDays[i];
                return Row(
                  children: [
                    Expanded(
                      child: Text(
                        DateFormat.yMMMd().format(day),
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                    Text(
                      formatCounterChange(changes[day]!),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: color,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(PhosphorIconsRegular.trash, size: 16),
                      // No confirmation: the erase offers an undo instead.
                      tooltip: 'Erase this day',
                      visualDensity: VisualDensity.compact,
                      // Disabled with the steppers until the device id is
                      // known: the erase is written to this device's row.
                      onPressed: step == null
                          ? null
                          : () => unawaited(_erase(day)),
                    ),
                  ],
                );
              },
            ),
          ),
        if (!bounded && logDays.length > _logShown)
          TextButton(
            onPressed: () => setState(() => _logShown += _logPage),
            child: const Text('Show more'),
          ),
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 2 * _logWidth + 24) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              calendar,
              const SizedBox(height: 20),
              log(bounded: false),
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: calendar),
            const SizedBox(width: 24),
            SizedBox(width: _logWidth, child: log(bounded: true)),
          ],
        );
      },
    );
  }

  static Iterable<List<DateTime>> _weeks(List<DateTime> days) sync* {
    for (var i = 0; i < days.length; i += 7) {
      yield days.sublist(i, i + 7);
    }
  }

  Widget _dayCell(
    BuildContext context, {
    required DateTime day,
    required int change,
    required int total,
    required bool isFuture,
    required Color color,
  }) {
    final theme = Theme.of(context);
    final inMonth = day.month == _month.month;
    return Opacity(
      opacity: isFuture
          ? 0.35
          : inMonth
          ? 1
          : calendarAdjacentMonthTextOpacity,
      child: InkWell(
        // Future days can't be changed, so they can't be selected either.
        onTap: isFuture ? null : () => setState(() => _selected = day),
        borderRadius: BorderRadius.circular(6),
        child: Container(
          height: _cellHeight,
          margin: const EdgeInsets.all(1),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            color: change == 0 ? null : color.withValues(alpha: 0.12),
            border: Border.all(
              color: day == _selected ? color : Colors.transparent,
              width: 1.5,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text('${day.day}', style: theme.textTheme.labelSmall),
              Text(
                change == 0 ? '' : formatCounterChange(change),
                style: theme.textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
              Text(
                isFuture ? '' : '$total',
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: 9,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Consecutive full-screen line chart (Calendar mode)
// ---------------------------------------------------------------------------

class _ConsecutiveCalendarChart extends ConsumerWidget {
  const _ConsecutiveCalendarChart({
    required this.tracker,
    required this.analytics,
  });

  final StatisticTracker tracker;
  final AnalyticsService analytics;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final valuesAsync = ref.watch(trackerValuesProvider(tracker.id).settled);
    final theme = Theme.of(context);
    final color = paletteColor(tracker.colorValue, context);
    final promptService = ref.watch(periodicPromptServiceProvider);
    // Captured here rather than closed over: this is a [ConsumerWidget], so
    // its `ref` is its element and is only valid while that element is
    // mounted — but the editor's onSaved fires from the popover's completion,
    // which can outlive the row. See [trackerCacheInvalidatorProvider].
    final invalidateTrackerCache = ref.read(trackerCacheInvalidatorProvider);

    // The chart spans a fixed number of periods per cadence — 180 days / 49
    // weeks / 24 months / 15 years — labelled every [labelStep] periods. The
    // span is a whole number of label steps, which lands the current period
    // squarely on the final label (instead of a stray, closer "today" label at
    // the right edge — the old 1, 6, 11, 16, 17 problem), and every label sits
    // on a period start, the point a hover beside it resolves to.
    final now = DateTime.now();
    final todayPeriod = promptService.trackerPeriodStartFor(
      now,
      tracker.cadence,
    );
    final (int periods, int labelStep) = switch (tracker.cadence) {
      TrackerCadence.daily => (180, 30),
      TrackerCadence.weekly => (49, 7),
      TrackerCadence.monthly => (24, 4),
      TrackerCadence.yearly => (15, 3),
    };
    DateTime periodsBack(int i) => switch (tracker.cadence) {
      TrackerCadence.daily => addCalendarDays(todayPeriod, -i),
      TrackerCadence.weekly => addCalendarDays(todayPeriod, -i * 7),
      TrackerCadence.monthly => DateTime(
        todayPeriod.year,
        todayPeriod.month - i,
        1,
      ),
      TrackerCadence.yearly => DateTime(todayPeriod.year - i, 1, 1),
    };
    final from = periodsBack(periods);
    final totalDays = calendarDaysBetween(from, todayPeriod);

    return valuesAsync.when(
      data: (values) {
        final spots = analytics.interpolateConsecutive(
          values: values,
          from: from,
          to: todayPeriod,
          maxDays: totalDays,
          upperBound: tracker.integerCap,
          holdBeforeFirst: tracker.fitAxisToData,
        );

        // One anchor per period start across the whole window, rendered as an
        // invisible zero-height line. fl_chart only reports touches near a
        // bar's spots, so these give a tap *anywhere* a nearest period to
        // resolve to — letting the user click the chart to enter data even
        // when it's otherwise empty ("just axes"), without drawing a baseline.
        final anchors = <FlSpot>[];
        // Every period boundary the window touches, including the one period
        // that opens before it: the window's leading days belong to that
        // period, and [sparklinePeriodAnchorX] splits hover zones on these.
        final periodStarts = <double>[];
        final axisLabels = <({double x, String text})>[];
        for (var i = 0; ; i++) {
          final periodStart = periodsBack(i);
          final x = calendarDaysBetween(from, periodStart);
          periodStarts.add(x.toDouble());
          if (x < 0) break;
          anchors.add(FlSpot(x.toDouble(), 0));
          if (i % labelStep == 0) {
            axisLabels.add((
              x: x.toDouble(),
              text: _sparklineAxisDate(periodStart, tracker.cadence),
            ));
          }
        }
        final anchorSpots = anchors.reversed.toList();
        final ascendingPeriodStarts = periodStarts.reversed.toList();

        DateTime periodStartOf(DateTime date) =>
            promptService.trackerPeriodStartFor(date, tracker.cadence);

        // The popup has the height to carry a full six-line scale.
        final (minY: axisMinY, maxY: axisMaxY, step: yStep) = sparklineYAxis(
          spots.map((s) => s.y),
          _sparklineDetailGridLines,
          fitToData: tracker.fitAxisToData,
        );
        // Headroom past the outer gridlines, kept off their labels.
        final yPad = (axisMaxY - axisMinY) * chartYHeadroom;
        final minY = axisMinY - yPad;
        final maxY = axisMaxY + yPad;
        // See the matching note on the grid sparkline: the plot area is the
        // chart's box inset by what the axis titles reserve, and the hover
        // bubble maps spots to pixels with these same numbers.
        final leftReserved = axisReservedSize(
          -axisMinY > axisMaxY ? axisMinY : axisMaxY,
          12,
          10,
        );
        const bottomReserved = 32.0;

        // One reading per period, not one per day — see
        // [sparklinePeriodAnchorX].
        double snapX(double rawX) => sparklinePeriodAnchorX(
          rawX: rawX,
          from: from,
          values: values,
          periodStartOf: periodStartOf,
          spots: spots,
          periodStarts: ascendingPeriodStarts,
        );

        return SizedBox(
          height: 380,
          child: _SparklineTouchScope(
            builder: (context, touch, onTouchChanged, bubbleKeys) {
              final touchedIndex = touchedSpotIndex(spots, touch?.x);
              // Hoisted so the touched-spot indicator below can reference the
              // very same bar instance it's drawn against.
              final dataBar = LineChartBarData(
                spots: spots,
                isCurved: true,
                // The per-day spots are already clamped into the tracker's
                // range, but fl_chart draws a cubic through them, and a cubic
                // isn't bounded by its control points — a steep drop to 0 dips
                // the rendered curve below the axis. This caps the curve's
                // tangents so it stays inside its own data.
                preventCurveOverShooting: true,
                color: color,
                barWidth: 2,
                dotData: FlDotData(show: spots.length <= 15),
                belowBarData: _sparklineFill(color),
                showingIndicators: touchedIndex < 0 ? const [] : [touchedIndex],
              );
              final chart = LineChart(
                LineChartData(
                  // fl_chart's own tooltip stays off: the bubble is drawn
                  // by [_sparklineHoverBubble] instead, so it is literally
                  // the heatmap's. The indicator line on the touched spot
                  // is a separate setting
                  // ([LineChartBarData.showingIndicators]) and is still on.
                  showingTooltipIndicators: const [],
                  lineTouchData: LineTouchData(
                    handleBuiltInTouches: false,
                    // Large threshold so a tap anywhere resolves to the nearest
                    // period anchor rather than leaving dead zones.
                    touchSpotThreshold: 100000,
                    touchCallback:
                        (FlTouchEvent event, LineTouchResponse? response) {
                          _recordSparklineTouch(
                            event,
                            response,
                            onTouchChanged,
                            snapX: snapX,
                          );
                          _openSparklinePeriodEditor(
                            event: event,
                            response: response,
                            context: context,
                            tracker: tracker,
                            from: from,
                            values: values,
                            periodStartOf: periodStartOf,
                            bubbleKeys: bubbleKeys,
                            color: color,
                            onTouchChanged: onTouchChanged,
                            series: spots,
                            snapX: snapX,
                            onSaved: () => invalidateTrackerCache(tracker.id),
                          );
                        },
                  ),
                  minX: 0,
                  maxX: totalDays.toDouble(),
                  minY: minY,
                  maxY: maxY,
                  gridData: FlGridData(
                    show: true,
                    drawVerticalLine: false,
                    horizontalInterval: yStep,
                    getDrawingHorizontalLine: (_) => FlLine(
                      color: theme.colorScheme.outline.withValues(alpha: 0.15),
                      strokeWidth: 1,
                    ),
                  ),
                  titlesData: FlTitlesData(
                    rightTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    topTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    // See the matching note on the grid sparkline: the axes
                    // hold their labels clear of the plot so the Y origin and
                    // the first date label don't collide in the corner.
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: leftReserved,
                        interval: yStep,
                        minIncluded: false,
                        maxIncluded: false,
                        getTitlesWidget: (v, meta) => SideTitleWidget(
                          meta: meta,
                          space: 10,
                          child: Text(
                            compactNumberLabel(v),
                            maxLines: 1,
                            softWrap: false,
                            style: theme.textTheme.labelSmall,
                          ),
                        ),
                      ),
                    ),
                    // Only reserves the strip — see the grid sparkline's.
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: bottomReserved,
                        interval: totalDays.toDouble(),
                        getTitlesWidget: (_, _) => const SizedBox.shrink(),
                      ),
                    ),
                  ),
                  borderData: FlBorderData(show: false),
                  lineBarsData: [
                    // barIndex 0 — invisible hit-test anchors.
                    LineChartBarData(
                      spots: anchorSpots,
                      color: Colors.transparent,
                      barWidth: 0,
                      dotData: const FlDotData(show: false),
                    ),
                    // barIndex 1 — the real data curve.
                    dataBar,
                  ],
                ),
              );
              return _sparklineHoverBubble(
                chart: _sparklineAxisLabels(
                  chart: chart,
                  labels: axisLabels,
                  minX: 0,
                  maxX: totalDays.toDouble(),
                  leftReserved: leftReserved,
                  bottomReserved: bottomReserved,
                  space: 10,
                  style: theme.textTheme.labelSmall,
                ),
                touch: touch,
                spots: spots,
                minX: 0,
                maxX: totalDays.toDouble(),
                minY: minY,
                maxY: maxY,
                leftReserved: leftReserved,
                bottomReserved: bottomReserved,
                from: from,
                values: values,
                tracker: tracker,
                periodStartOf: periodStartOf,
                color: color,
                keys: bubbleKeys,
              );
            },
          ),
        );
      },
      loading: () => const SizedBox(
        height: 280,
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (e, _) => Text('$e'),
    );
  }
}

// ---------------------------------------------------------------------------
// Yearly heatmap calendar
// ---------------------------------------------------------------------------

class _YearHeatmapCalendar extends ConsumerWidget {
  const _YearHeatmapCalendar({required this.tracker, required this.analytics});

  final StatisticTracker tracker;
  final AnalyticsService analytics;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final valuesAsync = ref.watch(trackerValuesProvider(tracker.id).settled);
    final theme = Theme.of(context);
    final year = ref.watch(_calendarViewYearProvider(tracker.id));
    final weekStartsMonday =
        ref.watch(settingsProvider.settled).value?.weekStartsOnMonday ?? true;

    void previousYear() {
      ref
          .read(_calendarViewYearProvider(tracker.id).notifier)
          .update((y) => y - 1);
    }

    void nextYear() {
      ref
          .read(_calendarViewYearProvider(tracker.id).notifier)
          .update((y) => y + 1);
    }

    return valuesAsync.when(
      data: (values) {
        final max = _maxIntInYears(values, year, year);
        // Built once per calendar and passed down, so each cell does an
        // O(1) lookup instead of its own scan over the full history — see
        // [_TrackerValueIndex].
        final index = _TrackerValueIndex(values);

        // Arrow-key paging is handled once for every calendar by
        // [_CalendarView] above — see [_CalendarView._page].
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  icon: const Icon(Icons.chevron_left),
                  tooltip: 'Previous year',
                  onPressed: previousYear,
                ),
                Text(
                  '$year',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.chevron_right),
                  tooltip: 'Next year',
                  onPressed: nextYear,
                ),
              ],
            ),
            const SizedBox(height: 8),
            // Two months a row on a phone: three left ~13 dp a day, too
            // little for a two-digit date or a weekday name (BUG-628).
            LayoutBuilder(
              builder: (context, constraints) {
                final perRow = constraints.maxWidth < 420 ? 2 : 3;
                return Column(
                  children: [
                    for (var row = 0; row < 12 ~/ perRow; row++) ...[
                      if (row > 0) const SizedBox(height: 8),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (var col = 0; col < perRow; col++) ...[
                            if (col > 0) const SizedBox(width: 8),
                            Expanded(
                              child: _HeatmapMonthTile(
                                month: DateTime(year, row * perRow + col + 1),
                                tracker: tracker,
                                index: index,
                                maxInPeriod: max,
                                analytics: analytics,
                                weekStartsMonday: weekStartsMonday,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ],
                );
              },
            ),
          ],
        );
      },
      loading: () => const SizedBox(
        height: 120,
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (e, _) => Text('$e'),
    );
  }
}

// ---------------------------------------------------------------------------
// Yearly heatmap: single month tile (mirrors the Calendar page's year tiles)
// ---------------------------------------------------------------------------

class _HeatmapMonthTile extends StatelessWidget {
  const _HeatmapMonthTile({
    required this.month,
    required this.tracker,
    required this.index,
    required this.maxInPeriod,
    required this.analytics,
    required this.weekStartsMonday,
  });

  final DateTime month;
  final StatisticTracker tracker;
  final _TrackerValueIndex index;
  final double maxInPeriod;
  final AnalyticsService analytics;
  final bool weekStartsMonday;

  static const _monthNames = [
    '',
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  @override
  Widget build(BuildContext context) {
    final cells = monthGridDates(month, weekStartsMonday: weekStartsMonday);

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      color: _tooltipBubbleColor(context),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final daySize = constraints.maxWidth / 7;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _monthNames[month.month],
                  style: MonthTitleHeader.yearTileMonthNameStyle(context),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textHeightBehavior: MonthTitleHeader.titleTextHeightBehavior,
                ),
                const SizedBox(height: MonthTitleHeader.titleGap),
                WeekdayHeaderRow(
                  weekStartsMonday: weekStartsMonday,
                  // "Mon" broke into "M/on" in a phone's ~15 dp days.
                  useSingleLetterLabels: daySize < 20,
                  labelStyle: calendarWeekdayLabelStyle(
                    context,
                    fontSize: MonthDayCellStyle.compact.fontSize,
                  ),
                ),
                const SizedBox(height: monthDayGridWeekdayHeaderGap),
                for (var row = 0; row < 6; row++)
                  Row(
                    children: tracker.cadence == TrackerCadence.weekly
                        ? _weeklyRowCells(
                            row: row,
                            cells: cells,
                            daySize: daySize,
                          )
                        : [
                            for (var col = 0; col < 7; col++)
                              SizedBox(
                                width: daySize,
                                height: daySize,
                                child: _HeatmapDayCell(
                                  tracker: tracker,
                                  date: cells[row * 7 + col],
                                  month: month,
                                  index: index,
                                  maxInPeriod: maxInPeriod,
                                  analytics: analytics,
                                ),
                              ),
                          ],
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// Builds one week-row of cells for a weekly-cadence tracker: the full
  /// row is always rendered as a single continuous block (one value per
  /// calendar week), with the days that spill into an adjacent month
  /// rendered as greyed-out segments within that same block rather than
  /// breaking off into separate cells.
  List<Widget> _weeklyRowCells({
    required int row,
    required List<DateTime> cells,
    required double daySize,
  }) {
    final rowCells = cells.sublist(row * 7, row * 7 + 7);
    return [
      SizedBox(
        width: daySize * 7,
        height: daySize,
        child: _HeatmapWeekBlock(
          tracker: tracker,
          rowCells: rowCells,
          month: month,
          index: index,
          maxInPeriod: maxInPeriod,
          analytics: analytics,
        ),
      ),
    ];
  }
}

// ---------------------------------------------------------------------------
// Yearly heatmap: single day cell (heat fill instead of events)
// ---------------------------------------------------------------------------

class _HeatmapDayCell extends ConsumerStatefulWidget {
  const _HeatmapDayCell({
    required this.tracker,
    required this.date,
    required this.month,
    required this.index,
    required this.maxInPeriod,
    required this.analytics,
  });

  final StatisticTracker tracker;
  final DateTime date;
  final DateTime month;
  final _TrackerValueIndex index;
  final double maxInPeriod;
  final AnalyticsService analytics;

  @override
  ConsumerState<_HeatmapDayCell> createState() => _HeatmapDayCellState();
}

class _HeatmapDayCellState extends ConsumerState<_HeatmapDayCell> {
  TrackerValue? _findValue() => widget.index[widget.date];

  @override
  Widget build(BuildContext context) {
    // Captured, not called through `ref` later: an editor callback can
    // outlive the element that opened it. See
    // [trackerCacheInvalidatorProvider].
    final invalidateTrackerCache = ref.read(trackerCacheInvalidatorProvider);
    final inMonth =
        widget.date.month == widget.month.month &&
        widget.date.year == widget.month.year;
    final value = _findValue();
    final intensity = widget.analytics.heatmapIntensity(
      type: widget.tracker.type,
      value: value,
      tracker: widget.tracker,
      maxInPeriod: widget.maxInPeriod == 0 ? 1 : widget.maxInPeriod,
      hasSingleIntValue: widget.index.hasSingleIntValue,
    );
    final color = paletteColor(widget.tracker.colorValue, context);
    final fade = inMonth ? 1.0 : 0.4;
    // Days spilling in from an adjacent month never take the tracker's colour
    // fill — they render as neutral (faded) cells so only the days that
    // actually belong to this month light up. Their own value shows when that
    // month is in view.
    final bgColor = (!inMonth || value == null)
        ? Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.05 * fade)
        : intensity == 0
        ? color.withValues(alpha: 0.10 * fade)
        : color.withValues(alpha: (0.15 + 0.85 * intensity) * fade);

    return _hoverTooltip(
      context: context,
      periodLabel: _tooltipPeriodLabel(widget.date, TrackerCadence.daily),
      type: widget.tracker.type,
      value: value,
      tracker: widget.tracker,
      periodDate: widget.date,
      valueColor: value == null ? null : _heatmapValueColor(color, intensity),
      onSaved: () => invalidateTrackerCache(widget.tracker.id),
      child: Container(
        margin: const EdgeInsets.all(1),
        padding: const EdgeInsets.all(1),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(
            MonthDayCellStyle.compact.borderRadius,
          ),
          // Spill-in days from an adjacent month render neutral, so they
          // never get a hot border either.
          border: (!inMonth || value == null)
              ? null
              : _heatmapHotBorder(color, intensity),
        ),
        child: Align(
          alignment: Alignment.topLeft,
          child: Text(
            '${widget.date.day}',
            style: TextStyle(
              fontSize: MonthDayCellStyle.compact.fontSize,
              fontWeight: FontWeight.w500,
              color: inMonth
                  ? Theme.of(context).colorScheme.onSurfaceVariant
                  : Theme.of(context).colorScheme.onSurfaceVariant.withValues(
                      alpha: calendarAdjacentMonthTextOpacity,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Weekly heatmap: one merged block per calendar week. Days that spill into
// an adjacent month are rendered as greyed-out segments within the same
// continuous block instead of breaking off into separate cells.
// ---------------------------------------------------------------------------

class _HeatmapWeekBlock extends ConsumerStatefulWidget {
  const _HeatmapWeekBlock({
    required this.tracker,
    required this.rowCells,
    required this.month,
    required this.index,
    required this.maxInPeriod,
    required this.analytics,
  });

  final StatisticTracker tracker;
  final List<DateTime> rowCells;
  final DateTime month;
  final _TrackerValueIndex index;
  final double maxInPeriod;
  final AnalyticsService analytics;

  @override
  ConsumerState<_HeatmapWeekBlock> createState() => _HeatmapWeekBlockState();
}

class _HeatmapWeekBlockState extends ConsumerState<_HeatmapWeekBlock> {
  DateTime get _weekStart => widget.rowCells.first;

  TrackerValue? _findValue() => widget.index[_weekStart];

  bool _inMonth(DateTime d) =>
      d.year == widget.month.year && d.month == widget.month.month;

  @override
  Widget build(BuildContext context) {
    // Captured, not called through `ref` later: an editor callback can
    // outlive the element that opened it. See
    // [trackerCacheInvalidatorProvider].
    final invalidateTrackerCache = ref.read(trackerCacheInvalidatorProvider);
    final theme = Theme.of(context);
    final value = _findValue();
    final intensity = widget.analytics.heatmapIntensity(
      type: widget.tracker.type,
      value: value,
      tracker: widget.tracker,
      maxInPeriod: widget.maxInPeriod == 0 ? 1 : widget.maxInPeriod,
      hasSingleIntValue: widget.index.hasSingleIntValue,
    );
    final color = paletteColor(widget.tracker.colorValue, context);
    final baseAlpha = value == null
        ? 0.05
        : intensity == 0
        ? 0.10
        : 0.15 + 0.85 * intensity;
    final baseColor = value == null ? theme.colorScheme.onSurface : color;

    return _hoverTooltip(
      context: context,
      periodLabel: _tooltipPeriodLabel(_weekStart, TrackerCadence.weekly),
      type: widget.tracker.type,
      value: value,
      tracker: widget.tracker,
      periodDate: _weekStart,
      valueColor: value == null ? null : _heatmapValueColor(color, intensity),
      onSaved: () => invalidateTrackerCache(widget.tracker.id),
      child: Container(
        margin: const EdgeInsets.all(1),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(
            MonthDayCellStyle.compact.borderRadius,
          ),
          // The week reads as one block, so the hot border goes on the block
          // rather than on each of its day segments.
          border: value == null ? null : _heatmapHotBorder(color, intensity),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final d in widget.rowCells)
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(1),
                  color: baseColor.withValues(
                    alpha: baseAlpha * (_inMonth(d) ? 1.0 : 0.4),
                  ),
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: Text(
                      '${d.day}',
                      style: TextStyle(
                        fontSize: MonthDayCellStyle.compact.fontSize,
                        fontWeight: FontWeight.w500,
                        color: _inMonth(d)
                            ? theme.colorScheme.onSurfaceVariant
                            : theme.colorScheme.onSurfaceVariant.withValues(
                                alpha: calendarAdjacentMonthTextOpacity,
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

// ---------------------------------------------------------------------------
// Monthly calendar: 24 boxes (2 rows of 12 months, one row per year)
// ---------------------------------------------------------------------------

class _MonthGridCalendar extends ConsumerWidget {
  const _MonthGridCalendar({required this.tracker, required this.analytics});

  final StatisticTracker tracker;
  final AnalyticsService analytics;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final valuesAsync = ref.watch(trackerValuesProvider(tracker.id).settled);
    final theme = Theme.of(context);
    final baseYear = ref.watch(
      _calendarViewMonthlyBaseYearProvider(tracker.id),
    );

    void previousWindow() {
      ref
          .read(_calendarViewMonthlyBaseYearProvider(tracker.id).notifier)
          .update((y) => y - _monthGridWindowYears);
    }

    void nextWindow() {
      ref
          .read(_calendarViewMonthlyBaseYearProvider(tracker.id).notifier)
          .update((y) => y + _monthGridWindowYears);
    }

    return valuesAsync.when(
      data: (values) {
        final max = _maxIntInYears(
          values,
          baseYear,
          baseYear + _monthGridWindowYears - 1,
        );
        // Built once per calendar and passed down, so each cell does an
        // O(1) lookup instead of its own scan over the full history — see
        // [_TrackerValueIndex].
        final index = _TrackerValueIndex(values);

        // Arrow-key paging is handled once for every calendar by
        // [_CalendarView] above — see [_CalendarView._page].
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  icon: const Icon(Icons.chevron_left),
                  tooltip: 'Earlier years',
                  onPressed: previousWindow,
                ),
                Text(
                  '$baseYear – ${baseYear + _monthGridWindowYears - 1}',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.chevron_right),
                  tooltip: 'Later years',
                  onPressed: nextWindow,
                ),
              ],
            ),
            const SizedBox(height: 16),
            for (var row = 0; row < _monthGridWindowYears; row++) ...[
              if (row > 0) const SizedBox(height: 20),
              Text(
                '${baseYear + row}',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              // Six months a row on a phone, where twelve cut "Jan" to
              // "Ja/n" (BUG-628).
              LayoutBuilder(
                builder: (context, constraints) {
                  final perRow = constraints.maxWidth < 480 ? 6 : 12;
                  return Column(
                    children: [
                      for (var r = 0; r < 12 ~/ perRow; r++) ...[
                        if (r > 0) const SizedBox(height: 8),
                        Row(
                          children: [
                            for (var c = 0; c < perRow; c++) ...[
                              // Between the boxes, so every box is as wide.
                              if (c > 0) const SizedBox(width: 6),
                              Expanded(
                                child: _MonthGridBox(
                                  tracker: tracker,
                                  periodDate: DateTime(
                                    baseYear + row,
                                    r * perRow + c + 1,
                                    1,
                                  ),
                                  index: index,
                                  maxInPeriod: max,
                                  analytics: analytics,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ],
                  );
                },
              ),
            ],
          ],
        );
      },
      loading: () => const SizedBox(
        height: 200,
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (e, _) => Text('$e'),
    );
  }
}

class _MonthGridBox extends ConsumerStatefulWidget {
  const _MonthGridBox({
    required this.tracker,
    required this.periodDate,
    required this.index,
    required this.maxInPeriod,
    required this.analytics,
  });

  final StatisticTracker tracker;
  final DateTime periodDate;
  final _TrackerValueIndex index;
  final double maxInPeriod;
  final AnalyticsService analytics;

  @override
  ConsumerState<_MonthGridBox> createState() => _MonthGridBoxState();
}

class _MonthGridBoxState extends ConsumerState<_MonthGridBox> {
  /// Matched on the canonical month period-start exactly (the 1st), which is
  /// what the day index keys on. Matching year+month alone would also pick up
  /// any daily row recorded in that month, so a tracker toggled from daily to
  /// monthly would surface an arbitrary daily value as the month's — and
  /// overwrite it on edit.
  TrackerValue? _findValue() => widget.index[widget.periodDate];

  @override
  Widget build(BuildContext context) {
    // Captured, not called through `ref` later: an editor callback can
    // outlive the element that opened it. See
    // [trackerCacheInvalidatorProvider].
    final invalidateTrackerCache = ref.read(trackerCacheInvalidatorProvider);
    final theme = Theme.of(context);
    final value = _findValue();
    final intensity = widget.analytics.heatmapIntensity(
      type: widget.tracker.type,
      value: value,
      tracker: widget.tracker,
      maxInPeriod: widget.maxInPeriod == 0 ? 1 : widget.maxInPeriod,
      hasSingleIntValue: widget.index.hasSingleIntValue,
    );
    final color = paletteColor(widget.tracker.colorValue, context);
    final bgColor = value == null
        ? theme.colorScheme.onSurface.withValues(alpha: 0.05)
        : intensity == 0
        ? color.withValues(alpha: 0.10)
        : color.withValues(alpha: 0.15 + 0.85 * intensity);

    return Column(
      children: [
        AspectRatio(
          aspectRatio: 1,
          child: _hoverTooltip(
            context: context,
            periodLabel: _tooltipPeriodLabel(
              widget.periodDate,
              TrackerCadence.monthly,
            ),
            type: widget.tracker.type,
            value: value,
            tracker: widget.tracker,
            periodDate: widget.periodDate,
            valueColor: value == null
                ? null
                : _heatmapValueColor(color, intensity),
            onSaved: () => invalidateTrackerCache(widget.tracker.id),
            child: Container(
              decoration: BoxDecoration(
                color: bgColor,
                borderRadius: BorderRadius.circular(8),
                border: _heatmapCellBorder(
                  context,
                  color,
                  intensity,
                  hasValue: value != null,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          DateFormat('MMM').format(widget.periodDate),
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Yearly calendar: 10 boxes in a single row, one per year
// ---------------------------------------------------------------------------

class _YearGridCalendar extends ConsumerWidget {
  const _YearGridCalendar({required this.tracker, required this.analytics});

  final StatisticTracker tracker;
  final AnalyticsService analytics;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final valuesAsync = ref.watch(trackerValuesProvider(tracker.id).settled);
    final theme = Theme.of(context);
    final baseYear = ref.watch(_calendarViewYearlyBaseYearProvider(tracker.id));

    void previousWindow() {
      ref
          .read(_calendarViewYearlyBaseYearProvider(tracker.id).notifier)
          .update((y) => y - _yearGridWindowYears);
    }

    void nextWindow() {
      ref
          .read(_calendarViewYearlyBaseYearProvider(tracker.id).notifier)
          .update((y) => y + _yearGridWindowYears);
    }

    return valuesAsync.when(
      data: (values) {
        final max = _maxIntInYears(
          values,
          baseYear,
          baseYear + _yearGridWindowYears - 1,
        );
        // Built once per calendar and passed down, so each cell does an
        // O(1) lookup instead of its own scan over the full history — see
        // [_TrackerValueIndex].
        final index = _TrackerValueIndex(values);

        // Arrow-key paging is handled once for every calendar by
        // [_CalendarView] above — see [_CalendarView._page].
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  icon: const Icon(Icons.chevron_left),
                  tooltip: 'Earlier years',
                  onPressed: previousWindow,
                ),
                Text(
                  '$baseYear – ${baseYear + _yearGridWindowYears - 1}',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.chevron_right),
                  tooltip: 'Later years',
                  onPressed: nextWindow,
                ),
              ],
            ),
            const SizedBox(height: 16),
            // Five years a row on a phone, where ten cut "2017" to "20/17"
            // (BUG-628).
            LayoutBuilder(
              builder: (context, constraints) {
                final perRow = constraints.maxWidth < 400
                    ? _yearGridWindowYears ~/ 2
                    : _yearGridWindowYears;
                return Column(
                  children: [
                    for (
                      var r = 0;
                      r < _yearGridWindowYears ~/ perRow;
                      r++
                    ) ...[
                      if (r > 0) const SizedBox(height: 8),
                      Row(
                        children: [
                          for (var c = 0; c < perRow; c++) ...[
                            // Between the boxes, so every box is as wide.
                            if (c > 0) const SizedBox(width: 6),
                            Expanded(
                              child: _YearGridBox(
                                tracker: tracker,
                                periodDate: DateTime(baseYear + r * perRow + c),
                                index: index,
                                maxInPeriod: max,
                                analytics: analytics,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ],
                );
              },
            ),
          ],
        );
      },
      loading: () => const SizedBox(
        height: 200,
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (e, _) => Text('$e'),
    );
  }
}

class _YearGridBox extends ConsumerStatefulWidget {
  const _YearGridBox({
    required this.tracker,
    required this.periodDate,
    required this.index,
    required this.maxInPeriod,
    required this.analytics,
  });

  final StatisticTracker tracker;
  final DateTime periodDate;
  final _TrackerValueIndex index;
  final double maxInPeriod;
  final AnalyticsService analytics;

  @override
  ConsumerState<_YearGridBox> createState() => _YearGridBoxState();
}

class _YearGridBoxState extends ConsumerState<_YearGridBox> {
  /// Matched on the canonical year period-start exactly (Jan 1), which is what
  /// the day index keys on. Matching the year alone would also pick up any
  /// daily/monthly row in that year, so a tracker toggled to yearly would
  /// surface an unrelated value as the year's — and overwrite it on edit.
  TrackerValue? _findValue() => widget.index[widget.periodDate];

  @override
  Widget build(BuildContext context) {
    // Captured, not called through `ref` later: an editor callback can
    // outlive the element that opened it. See
    // [trackerCacheInvalidatorProvider].
    final invalidateTrackerCache = ref.read(trackerCacheInvalidatorProvider);
    final theme = Theme.of(context);
    final value = _findValue();
    final intensity = widget.analytics.heatmapIntensity(
      type: widget.tracker.type,
      value: value,
      tracker: widget.tracker,
      maxInPeriod: widget.maxInPeriod == 0 ? 1 : widget.maxInPeriod,
      hasSingleIntValue: widget.index.hasSingleIntValue,
    );
    final color = paletteColor(widget.tracker.colorValue, context);
    final bgColor = value == null
        ? theme.colorScheme.onSurface.withValues(alpha: 0.05)
        : intensity == 0
        ? color.withValues(alpha: 0.10)
        : color.withValues(alpha: 0.15 + 0.85 * intensity);

    return Column(
      children: [
        AspectRatio(
          aspectRatio: 1,
          child: _hoverTooltip(
            context: context,
            periodLabel: _tooltipPeriodLabel(
              widget.periodDate,
              TrackerCadence.yearly,
            ),
            type: widget.tracker.type,
            value: value,
            tracker: widget.tracker,
            periodDate: widget.periodDate,
            valueColor: value == null
                ? null
                : _heatmapValueColor(color, intensity),
            onSaved: () => invalidateTrackerCache(widget.tracker.id),
            child: Container(
              decoration: BoxDecoration(
                color: bgColor,
                borderRadius: BorderRadius.circular(8),
                border: _heatmapCellBorder(
                  context,
                  color,
                  intensity,
                  hasValue: value != null,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '${widget.periodDate.year}',
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Tracker creation dialog (updated with trackingStyle)
// ---------------------------------------------------------------------------

/// Content padding for the dialog's dense single-line fields. Symmetric on
/// purpose: these used to run `top: 0, bottom: 12`, which squeezed the field
/// to barely more than one line of text and pinned its text against the top
/// border. It also matches the value editor's 10/14 split closely enough that
/// the two dialogs read as the same control.
const _kTrackerFieldPadding = EdgeInsets.symmetric(
  horizontal: 16,
  vertical: 12,
);

/// Gap between the dialog's type-dependent option rows ("Show on calendar",
/// "Default value", "Use limit", "Default checked", "Add option"), which
/// otherwise sit flush against one another with nothing to group them.
const _kTrackerOptionGap = 8.0;

/// What [_TrackerDialog] returns. [startingValue] is only ever non-zero for a
/// new counter.
typedef _TrackerDialogResult = ({StatisticTracker tracker, int startingValue});

class _TrackerDialog extends ConsumerStatefulWidget {
  const _TrackerDialog({this.tracker, this.onDeleted});

  final StatisticTracker? tracker;

  /// Called once the dialog's Delete is confirmed and the dialog has closed,
  /// for a surface showing only this tracker to close as well.
  final VoidCallback? onDeleted;

  @override
  ConsumerState<_TrackerDialog> createState() => _TrackerDialogState();
}

class _TrackerDialogState extends ConsumerState<_TrackerDialog> {
  late final TextEditingController _nameController;
  late final TextEditingController _defaultIntController;
  late final TextEditingController _capController;
  final _startingValueController = TextEditingController(text: '0');
  final _lowerFocusNode = FocusNode();
  final _upperFocusNode = FocusNode();
  final List<TextEditingController> _optionControllers = [];
  final List<FocusNode> _optionFocusNodes = [];
  final _newOptionController = TextEditingController();
  final _newOptionFocusNode = FocusNode();
  final _nameFocusNode = FocusNode();
  String? _optionError;
  String? _nameError;
  String? _capError;
  late TrackerType _type;
  late TrackerCadence _cadence;
  late TrackerStyle _trackingStyle;
  late int _colorValue;
  var _initialized = false;
  late bool _fitAxisToData;
  late bool _hasCap;
  late bool _defaultBool;
  String? _defaultEnumOption;

  @override
  void initState() {
    super.initState();
    final t = widget.tracker;
    _nameController = TextEditingController(text: t?.name ?? '');
    _defaultIntController = TextEditingController(
      text: t?.defaultInt.toString() ?? '0',
    );
    _capController = TextEditingController(
      text: t?.integerCap?.toString() ?? '10',
    );
    _type = t?.type ?? TrackerType.integer;
    _cadence = t?.cadence ?? TrackerCadence.daily;
    _trackingStyle = t?.effectiveTrackingStyle ?? TrackerStyle.independent;
    _colorValue = t?.colorValue ?? 0xFF7C9EFF;
    _fitAxisToData = t?.fitAxisToData ?? false;
    _hasCap = t?.integerCap != null;
    _defaultBool = t?.defaultBool ?? false;
    _defaultEnumOption = t?.defaultEnumOption;
    if (t != null && t.type == TrackerType.enumType) {
      for (final option in t.enumOptions) {
        _optionControllers.add(TextEditingController(text: option));
        _optionFocusNodes.add(FocusNode());
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    if (widget.tracker == null) {
      _colorValue = Theme.of(context).colorScheme.primary.toARGB32();
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _defaultIntController.dispose();
    _capController.dispose();
    _startingValueController.dispose();
    _lowerFocusNode.dispose();
    _upperFocusNode.dispose();
    for (final controller in _optionControllers) {
      controller.dispose();
    }
    for (final focusNode in _optionFocusNodes) {
      focusNode.dispose();
    }
    _newOptionController.dispose();
    _newOptionFocusNode.dispose();
    _nameFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enumOptions = _enumOptions;
    final accent = paletteColor(_colorValue, context);
    final canSubmit = !_waitingForDeviceId(ref.watch(deviceIdProvider));
    // As in Search's dialogs (BUG-613): in landscape with the keyboard up the
    // title and pinned buttons left the fields no height at all, so the name
    // was typed blind (BUG-638). With that little room the buttons end the
    // scrolling content instead. The title goes whenever the window is short,
    // keyboard or not: dropping it as the keyboard rose rebuilt the fields,
    // which closed the keyboard again.
    final media = MediaQuery.of(context);
    final room = media.size.height - media.padding.vertical;
    final short = room < 360;
    final cramped = room - media.viewInsets.bottom < 200;
    final actions = <Widget>[
      // Delete's touch route: on a phone the row's hold-to-reorder takes
      // the long press that opens its menu (BUG-625).
      if (widget.tracker case final tracker? when !tracker.isDefault)
        Row(
          children: [
            GlassButton(
              onPressed: () => _delete(tracker),
              label: 'Delete',
              color: Theme.of(context).colorScheme.error,
              dense: true,
            ),
            const Spacer(),
            GlassButton(
              onPressed: () => Navigator.pop(context),
              label: 'Cancel',
              dense: true,
            ),
            const SizedBox(width: 8),
            GlassButton(
              onPressed: canSubmit ? _submit : null,
              label: 'Save',
              color: accent,
              dense: true,
            ),
          ],
        )
      else ...[
        GlassButton(
          onPressed: () => Navigator.pop(context),
          label: 'Cancel',
          dense: true,
        ),
        GlassButton(
          onPressed: canSubmit ? _submit : null,
          label: widget.tracker != null ? 'Save' : 'Create',
          color: accent,
          dense: true,
        ),
      ],
    ];
    final dialog = AlertDialog(
      insetPadding: cramped
          ? const EdgeInsets.symmetric(horizontal: 24, vertical: 8)
          : null,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: accent, width: 3),
      ),
      elevation: 24,
      // The body is inset by [kHoverRowInset] except for its switch rows, so
      // their hover fill can reach the dialog's padding while their labels
      // line up with the title and fields.
      titlePadding: const EdgeInsets.fromLTRB(
        24 + kHoverRowInset,
        16,
        24 + kHoverRowInset,
        4,
      ),
      contentPadding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
      title: short
          ? null
          : Text(
              widget.tracker != null
                  ? 'Edit statistic tracker'
                  : 'New statistic tracker',
            ),
      content: SizedBox(
        width: 420,
        child: VoyagerScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: kHoverRowInset),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(height: 8),
                    VoyagerTextField(
                      controller: _nameController,
                      focusNode: _nameFocusNode,
                      autofocus: true,
                      accentColor: accent,
                      decoration: const InputDecoration(
                        labelText: 'Name',
                        isDense: true,
                        contentPadding: _kTrackerFieldPadding,
                      ),
                      onChanged: (_) {
                        if (_nameError != null) {
                          setState(() => _nameError = null);
                        }
                      },
                      onSubmitted: (_) => _submit(),
                    ),
                    if (_nameError != null) ...[
                      const SizedBox(height: 6),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          _nameError!,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: Theme.of(context).colorScheme.error,
                              ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    // A counter's type is fixed both ways: one can only be created
                    // as a counter, and never converted to or from one.
                    VoyagerDropdownButtonFormField<TrackerType>(
                      initialValue: _type,
                      accentColor: accent,
                      decoration: const InputDecoration(labelText: 'Type'),
                      items: TrackerType.values
                          .where(
                            (type) =>
                                widget.tracker == null ||
                                (type == TrackerType.counter) ==
                                    (widget.tracker!.type ==
                                        TrackerType.counter),
                          )
                          .map(
                            (type) => DropdownMenuItem(
                              value: type,
                              child: Text(_typeLabel(type)),
                            ),
                          )
                          .toList(),
                      onChanged: widget.tracker?.type == TrackerType.counter
                          ? null
                          : (value) => setState(() => _type = value ?? _type),
                    ),
                    // Readings of the old type are hidden, not converted — see
                    // [trackerValuesProvider].
                    if (widget.tracker != null &&
                        _type != widget.tracker!.type) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Values logged under another type are hidden while this '
                        'tracker is ${_typeLabel(_type)}, and come back if you '
                        'switch the type back.',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    // Only when creating: afterwards the starting value is just the
                    // creation day's row in the counter's log.
                    if (_type == TrackerType.counter &&
                        widget.tracker == null) ...[
                      const SizedBox(height: 12),
                      VoyagerTextField(
                        controller: _startingValueController,
                        keyboardType: const TextInputType.numberWithOptions(
                          signed: true,
                        ),
                        inputFormatters: [
                          trackerNumberFormatter(signed: true, decimal: false),
                        ],
                        accentColor: accent,
                        decoration: const InputDecoration(
                          labelText: 'Starting value',
                          isDense: true,
                          contentPadding: _kTrackerFieldPadding,
                        ),
                        onSubmitted: (_) => _submit(),
                      ),
                    ],
                    // TrackingStyle only for integers
                    if (_type == TrackerType.integer) ...[
                      const SizedBox(height: 12),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Display style',
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                      ),
                      const SizedBox(height: 6),
                      SegmentedButton<TrackerStyle>(
                        showSelectedIcon: false,
                        style: SegmentedButton.styleFrom(
                          selectedForegroundColor: onColorLabel(accent),
                          selectedBackgroundColor: accent,
                        ),
                        // No icons on a phone: beside one the dialog left
                        // each label ~70 dp, and they broke mid-word
                        // ("Heatma/p", BUG-633).
                        segments: [
                          ButtonSegment(
                            value: TrackerStyle.independent,
                            icon: context.isCompactWidth
                                ? null
                                : const Icon(
                                    PhosphorIconsRegular.squaresFour,
                                    size: 16,
                                  ),
                            label: const Text('Heatmap'),
                          ),
                          ButtonSegment(
                            value: TrackerStyle.consecutive,
                            icon: context.isCompactWidth
                                ? null
                                : const Icon(
                                    PhosphorIconsRegular.chartLineUp,
                                    size: 16,
                                  ),
                            label: const Text('Sparkline'),
                          ),
                        ],
                        selected: {_trackingStyle},
                        onSelectionChanged: (set) {
                          if (set.isNotEmpty) {
                            setState(() => _trackingStyle = set.first);
                          }
                        },
                      ),
                    ],
                    const SizedBox(height: 12),
                    VoyagerDropdownButtonFormField<TrackerCadence>(
                      initialValue: _cadence,
                      accentColor: accent,
                      // A counter's changes are stored per day whatever this says;
                      // it only sets how many points the graph has.
                      decoration: InputDecoration(
                        labelText: _type == TrackerType.counter
                            ? 'Graph resolution'
                            : 'Cadence',
                      ),
                      items: TrackerCadence.values
                          .map(
                            (cadence) => DropdownMenuItem(
                              value: cadence,
                              child: Text(cadence.name),
                            ),
                          )
                          .toList(),
                      onChanged: (value) =>
                          setState(() => _cadence = value ?? _cadence),
                    ),
                    const SizedBox(height: 12),
                  ],
                ),
              ),
              if (_type == TrackerType.counter ||
                  (_type == TrackerType.integer &&
                      _trackingStyle == TrackerStyle.consecutive))
                SwitchListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: kHoverRowInset,
                  ),
                  title: const Text('Fit axis to data'),
                  value: _fitAxisToData,
                  activeColor: accent,
                  onChanged: (value) => setState(() => _fitAxisToData = value),
                ),
              if (_type == TrackerType.integer) ...[
                const SizedBox(height: _kTrackerOptionGap),
                if (!_hasCap) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: kHoverRowInset,
                    ),
                    child: VoyagerTextField(
                      controller: _defaultIntController,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(
                          kTrackerNumberMaxDigits,
                        ),
                      ],
                      accentColor: accent,
                      decoration: const InputDecoration(
                        labelText: 'Default value',
                        isDense: true,
                        contentPadding: _kTrackerFieldPadding,
                      ),
                    ),
                  ),
                  const SizedBox(height: _kTrackerOptionGap),
                ],
                SwitchListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: kHoverRowInset,
                  ),
                  title: const Text('Use limit'),
                  value: _hasCap,
                  activeColor: accent,
                  onChanged: (value) {
                    setState(() => _hasCap = value);
                    if (value) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        _upperFocusNode.requestFocus();
                      });
                    }
                  },
                ),
                if (_hasCap) ...[
                  const SizedBox(height: _kTrackerOptionGap),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: kHoverRowInset,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: VoyagerTextField(
                                controller: _defaultIntController,
                                focusNode: _lowerFocusNode,
                                keyboardType: TextInputType.number,
                                inputFormatters: [
                                  FilteringTextInputFormatter.digitsOnly,
                                  LengthLimitingTextInputFormatter(
                                    kTrackerNumberMaxDigits,
                                  ),
                                ],
                                accentColor: accent,
                                decoration: const InputDecoration(
                                  labelText: 'Lower limit',
                                  isDense: true,
                                  contentPadding: _kTrackerFieldPadding,
                                ),
                                onChanged: (_) {
                                  if (_capError != null) {
                                    setState(() => _capError = null);
                                  }
                                },
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              child: Text(
                                '-',
                                style: Theme.of(
                                  context,
                                ).textTheme.titleLarge?.copyWith(color: accent),
                              ),
                            ),
                            Expanded(
                              child: VoyagerTextField(
                                controller: _capController,
                                focusNode: _upperFocusNode,
                                keyboardType: TextInputType.number,
                                inputFormatters: [
                                  FilteringTextInputFormatter.digitsOnly,
                                  LengthLimitingTextInputFormatter(
                                    kTrackerNumberMaxDigits,
                                  ),
                                ],
                                accentColor: accent,
                                decoration: const InputDecoration(
                                  labelText: 'Upper limit',
                                  isDense: true,
                                  contentPadding: _kTrackerFieldPadding,
                                ),
                                onChanged: (_) {
                                  if (_capError != null) {
                                    setState(() => _capError = null);
                                  }
                                },
                              ),
                            ),
                          ],
                        ),
                        if (_capError != null) ...[
                          const SizedBox(height: 4),
                          Padding(
                            padding: const EdgeInsets.only(left: 16),
                            child: Text(
                              _capError!,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
              if (_type == TrackerType.boolean) ...[
                const SizedBox(height: _kTrackerOptionGap),
                SwitchListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: kHoverRowInset,
                  ),
                  title: const Text('Default checked'),
                  value: _defaultBool,
                  activeColor: accent,
                  onChanged: (value) => setState(() => _defaultBool = value),
                ),
              ],
              if (_type == TrackerType.enumType) ...[
                const SizedBox(height: _kTrackerOptionGap),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: kHoverRowInset,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_optionControllers.isNotEmpty) ...[
                        // Mounted only once an option exists, into a dialog body
                        // that may already be scrolled — see
                        // [ScrollOffsetIsolate].
                        ScrollOffsetIsolate(
                          child: ReorderableListView(
                            primary: false,
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            buildDefaultDragHandles: false,
                            onReorderItem: _reorderOptions,
                            proxyDecorator: roundedDragProxy,
                            children: [
                              for (
                                var i = 0;
                                i < _optionControllers.length;
                                i++
                              )
                                Padding(
                                  key: ValueKey(_optionControllers[i]),
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: Row(
                                    children: [
                                      ReorderableDragStartListener(
                                        index: i,
                                        child: Icon(
                                          Icons.drag_handle,
                                          color: Theme.of(context)
                                              .colorScheme
                                              .onSurface
                                              .withValues(alpha: 0.5),
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      Expanded(
                                        child: VoyagerTextField(
                                          controller: _optionControllers[i],
                                          focusNode: _optionFocusNodes[i],
                                          accentColor: accent,
                                          decoration: const InputDecoration(
                                            isDense: true,
                                            contentPadding:
                                                _kTrackerFieldPadding,
                                          ),
                                          onChanged: (_) => setState(() {
                                            _optionError = null;
                                            if (!_enumOptions.contains(
                                              _defaultEnumOption,
                                            )) {
                                              _defaultEnumOption = null;
                                            }
                                          }),
                                        ),
                                      ),
                                      IconButton(
                                        icon: const Icon(
                                          PhosphorIconsRegular.trash,
                                        ),
                                        tooltip: 'Remove option',
                                        onPressed: () => _removeOption(i),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 4),
                      ],
                      VoyagerTextField(
                        key: const ValueKey('new-option-field'),
                        controller: _newOptionController,
                        focusNode: _newOptionFocusNode,
                        accentColor: accent,
                        decoration: const InputDecoration(
                          labelText: 'Add option',
                          isDense: true,
                          contentPadding: _kTrackerFieldPadding,
                        ),
                        onChanged: (_) {
                          if (_optionError != null)
                            setState(() => _optionError = null);
                        },
                        onSubmitted: (_) => _addOption(),
                      ),
                      if (_optionError != null)
                        Padding(
                          padding: const EdgeInsets.only(left: 16, top: 4),
                          child: Text(
                            _optionError!,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      if (enumOptions.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        VoyagerDropdownButtonFormField<String>(
                          initialValue: enumOptions.contains(_defaultEnumOption)
                              ? _defaultEnumOption
                              : null,
                          accentColor: accent,
                          decoration: const InputDecoration(
                            labelText: 'Default option',
                          ),
                          items: enumOptions
                              .map(
                                (option) => DropdownMenuItem(
                                  value: option,
                                  child: Text(option),
                                ),
                              )
                              .toList(),
                          onChanged: (value) =>
                              setState(() => _defaultEnumOption = value),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: kHoverRowInset),
                child: ColorPickerField(
                  label: 'Tracker color',
                  value: _colorValue,
                  maxHeight:
                      paletteViewportHeight(
                        18,
                        visibleRows: 3,
                        clipPartialNextRow: true,
                      ) -
                      4,
                  onChanged: (value) => setState(() => _colorValue = value),
                ),
              ),
              if (cramped) ...[
                const SizedBox(height: 12),
                if (actions.length == 1)
                  actions.single
                else
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      for (var i = 0; i < actions.length; i++) ...[
                        if (i > 0) const SizedBox(width: 8),
                        actions[i],
                      ],
                    ],
                  ),
              ],
            ],
          ),
        ),
      ),
      actions: cramped ? null : actions,
    );
    return CtrlEnterToSubmitScope(
      onSubmit: _submit,
      // The keyboard's inset applied at once, as in Search's dialogs: [Dialog]
      // eases it in after the field has scrolled into view (BUG-613).
      child: SafeArea(
        child: Padding(
          padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
          child: MediaQuery.removeViewInsets(
            context: context,
            removeBottom: true,
            child: dialog,
          ),
        ),
      ),
    );
  }

  /// Asks as the row's menu does; once confirmed, this dialog closes and the
  /// delete goes on with its undo toast.
  void _delete(StatisticTracker tracker) => unawaited(
    _deleteTracker(
      context,
      ref,
      tracker,
      onConfirmed: () {
        Navigator.pop(context);
        widget.onDeleted?.call();
      },
    ),
  );

  /// A new counter's starting value is a row keyed by this device's id, so
  /// creating one before the id resolves would write it under the placeholder
  /// every device shares — see [counterStepProvider].
  bool _waitingForDeviceId(String deviceId) =>
      _type == TrackerType.counter &&
      widget.tracker == null &&
      deviceId == kUnresolvedDeviceId;

  List<String> get _enumOptions => _optionControllers
      .map((controller) => controller.text.trim())
      .where((option) => option.isNotEmpty)
      .toList();

  void _addOption() {
    final text = _newOptionController.text.trim();
    // The field's Enter unfocuses it before this runs; a rejected add hands
    // focus back so the text can be fixed in place.
    if (text.isEmpty) {
      _newOptionFocusNode.requestFocus();
      return;
    }
    if (_enumOptions.contains(text)) {
      setState(() => _optionError = 'This option already exists');
      _newOptionFocusNode.requestFocus();
      return;
    }
    setState(() {
      _optionControllers.add(TextEditingController(text: text));
      _optionFocusNodes.add(FocusNode());
      _newOptionController.clear();
      _optionError = null;
    });
    _newOptionFocusNode.requestFocus();
  }

  void _removeOption(int index) {
    setState(() {
      _optionControllers.removeAt(index).dispose();
      _optionFocusNodes.removeAt(index).dispose();
      _optionError = null;
      if (!_enumOptions.contains(_defaultEnumOption)) {
        _defaultEnumOption = null;
      }
    });
  }

  void _reorderOptions(int oldIndex, int newIndex) {
    if (oldIndex == newIndex) return;
    setState(() {
      final controller = _optionControllers.removeAt(oldIndex);
      final focusNode = _optionFocusNodes.removeAt(oldIndex);
      _optionControllers.insert(newIndex, controller);
      _optionFocusNodes.insert(newIndex, focusNode);
    });
  }

  void _submit() {
    if (_waitingForDeviceId(ref.read(deviceIdProvider))) return;
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _nameError = 'Title cannot be empty');
      _nameFocusNode.requestFocus();
      return;
    }

    if (_type == TrackerType.integer && _hasCap) {
      final lower = int.tryParse(_defaultIntController.text.trim()) ?? 0;
      final upper = int.tryParse(_capController.text.trim());
      // Rejected here rather than left to the consumers: an inverted range
      // makes `num.clamp` throw on every path that reads one of this
      // tracker's values, including during build. The null case is the same
      // guard doing double duty — an emptied "Upper limit" field parses to
      // null and would silently save a tracker with the limit switch on and
      // no limit set.
      if (upper == null || upper < lower) {
        setState(
          () => _capError = upper == null
              ? 'Upper limit is required'
              : 'Upper limit must be at least $lower',
        );
        _upperFocusNode.requestFocus();
        return;
      }
    }

    if (_type == TrackerType.enumType) {
      final pending = _newOptionController.text.trim();
      if (pending.isNotEmpty) {
        if (_enumOptions.contains(pending)) {
          setState(() => _optionError = 'This option already exists');
          _newOptionFocusNode.requestFocus();
          return;
        }
        setState(() {
          _optionControllers.add(TextEditingController(text: pending));
          _optionFocusNodes.add(FocusNode());
          _newOptionController.clear();
        });
      }
    }

    final enumOptions = _enumOptions;
    if (_type == TrackerType.enumType) {
      if (enumOptions.isEmpty) {
        setState(() => _optionError = 'Add at least one option');
        _newOptionFocusNode.requestFocus();
        return;
      }
      if (enumOptions.toSet().length != enumOptions.length) {
        setState(() => _optionError = 'Options must be unique');
        return;
      }
    }
    final now = utcNow();
    final tracker = StatisticTracker(
      id: widget.tracker?.id ?? newId(),
      name: name,
      type: _type,
      cadence: _cadence,
      colorValue: _colorValue,
      // No switch for it: nothing shows a tracker on the calendar (BUG-642).
      // Kept as it was, for the data and other devices.
      showOnCalendar: widget.tracker?.showOnCalendar ?? false,
      integerCap: _type == TrackerType.integer && _hasCap
          ? int.tryParse(_capController.text.trim())
          : null,
      defaultInt: int.tryParse(_defaultIntController.text.trim()) ?? 0,
      defaultBool: _defaultBool,
      enumOptions: enumOptions,
      defaultEnumOption: _defaultEnumOption,
      // Only set trackingStyle for integer type; null for others
      trackingStyle: _type == TrackerType.integer ? _trackingStyle : null,
      // Like trackingStyle, only kept for the types that show its switch.
      fitAxisToData:
          _fitAxisToData &&
          (_type == TrackerType.counter ||
              (_type == TrackerType.integer &&
                  _trackingStyle == TrackerStyle.consecutive)),
      starred: widget.tracker?.starred ?? false,
      sortOrder: widget.tracker?.sortOrder ?? 0,
      createdAt: widget.tracker?.createdAt ?? now,
      updatedAt: now,
      // An edit is a new revision of the tracker, not a brand-new one.
      // Resetting to 0 shipped a rename at v0 against a remote that every
      // star toggle and drag-reorder had already advanced, so the next pull
      // discarded it and restored the old name, colour, cadence and limits.
      version: (widget.tracker?.version ?? 0) + 1,
      // Carried, not dropped: editing a tracker another device deleted
      // would otherwise resurrect it locally and leave the two disagreeing
      // about whether it exists.
      deletedAt: widget.tracker?.deletedAt,
    );
    final _TrackerDialogResult result = (
      tracker: tracker,
      startingValue: _type == TrackerType.counter && widget.tracker == null
          ? int.tryParse(_startingValueController.text.trim()) ?? 0
          : 0,
    );
    Navigator.pop(context, result);
  }
}

// ---------------------------------------------------------------------------
// Shared helpers
// ---------------------------------------------------------------------------

String _typeLabel(TrackerType type) {
  return switch (type) {
    TrackerType.integer => 'Number',
    TrackerType.boolean => 'Boolean',
    TrackerType.enumType => 'Dropdown',
    TrackerType.counter => 'Counter',
  };
}
