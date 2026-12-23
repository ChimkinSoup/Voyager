import 'dart:math' show max;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:voyager/core/layout/window_size_class.dart';
import 'package:voyager/core/theme/app_fonts.dart';
import 'package:voyager/core/theme/palette_color.dart';
import 'package:voyager/domain/models/calendar_models.dart';
import 'package:voyager/domain/models/enums.dart';
import 'package:voyager/domain/services/calendar_recurrence.dart';
import 'package:voyager/features/calendar/calendar_day_grid.dart';
import 'package:voyager/features/calendar/calendar_day_entries.dart';
import 'package:voyager/features/calendar/calendar_todo_markers.dart';
import 'package:voyager/features/calendar/calendar_week_timeline.dart';

export 'calendar_todo_markers.dart'
    show
        CalendarDayTodoIcons,
        CalendarDayTodoTile,
        CalendarTodoMarker,
        buildCalendarTodoMarkers,
        calendarTodoMarkersForDay,
        calendarTodoOnDay,
        calendarMorphTodoIconProgress,
        calendarWeekPxPerHour,
        calendarWeekTaskBarHeight,
        calendarWeekTimelineHeight,
        calendarWeekTimelineScrollPadding,
        calendarWeekTimelineScrollContentHeight,
        calendarWeekAllDayShelfHeight,
        calendarWeekAllDayEventRowHeight,
        calendarWeekAllDayShelfHeightFor,
        calendarWeekDayColumnTopInset,
        calendarWeekDayColumnBottomInset,
        calendarWeekTimeGutterWidth,
        calendarWeekHeaderGap,
        calendarWeekHeaderTopPadding,
        calendarWeekWeekdayFontSize,
        calendarWeekDayDateLabelFontSize,
        calendarWeekDayDateLabelGap,
        calendarWeekDefaultScrollOffset,
        calendarWeekEffectiveScrollOffset;
export 'calendar_day_entries.dart'
    show
        CalendarDayEntry,
        CalendarDayEntryKind,
        calendarDayEntriesForDay,
        calendarVisibleEntryCount;
export 'calendar_week_timeline.dart'
    show
        CalendarWeekTimeline,
        CalendarWeekLayoutMetrics,
        CalendarWeekDayColumnBorderPainter,
        CalendarWeekTimeGridPainter,
        CalendarWeekDayDateLabel,
        calendarWeekPageBackground,
        calendarWeekBorderedDayColumnRects,
        calendarWeekMorphBorderedDayColumnRects,
        calendarWeekMorphBorderRadius,
        calendarWeekDayDateLabelRowHeight,
        calendarWeekDayDateLabelReservedHeight,
        calendarWeekDayDateLabelRowTopInArea,
        calendarWeekTimelineHeaderBlockHeight,
        calendarWeekHourLineClipPath,
        calendarWeekHourLabel;
export 'calendar_day_grid.dart'
    show
        CalendarDayCell,
        CalendarDayEventDots,
        CalendarFadedEventDots,
        CalendarMorphYearDotsOpacity,
        CalendarDayIndicator,
        CalendarDayNumber,
        MorphDayEventStack,
        MorphDayEventFrozenMetrics,
        calendarMorphEventFrozenMetrics,
        calendarMorphMonthInnerCellHeight,
        MorphWeekdayHeader,
        MonthDayCellStyle,
        MonthDayGrid,
        calendarMonthCellIsNarrow,
        calendarMonthCellLayoutWidth,
        WeekdayHeaderRow,
        WeekdayMorphMetrics,
        weekViewDayCellStyle,
        calendarAdjacentMonthBorderOpacity,
        calendarAdjacentMonthColor,
        calendarSameDay,
        calendarEventOnDay,
        calendarTitleAccentColor,
        calendarWeekdayAccentColor,
        calendarWeekdayFontSizeScale,
        calendarWeekdayLabelStyle,
        calendarWeekdayLabelsMonday,
        calendarWeekdayLabelsSunday,
        monthDayGridWeekdayHeaderGap,
        monthGridDates;

/// Reused across all month-name formatting calls to avoid repeated allocation.
final _mmmmFormat = DateFormat.MMMM();

/// Shortest the calendar area gets before the page scrolls instead: room for
/// a month cell's day number and one titled bar, and for a few hours of the
/// week timeline (BUG-608).
const calendarMinAreaHeight = 380.0;

/// Shared calendar panel fill — month, week, and year tiles use the same tint.
const calendarPanelBackgroundOpacity = 0.08;

Color calendarPanelBackgroundColor(BuildContext context) {
  final theme = Theme.of(context);
  // The palette's field tone — the lightest/most-forward surface tier
  // (lighter than both the app bar and card tones), so the panel fill
  // reads as clearly lifted rather than a faint tint.
  final base =
      theme.inputDecorationTheme.fillColor ??
      theme.cardTheme.color ??
      theme.colorScheme.surface;
  return base.withValues(alpha: calendarPanelBackgroundOpacity);
}

class CalendarGrid extends StatelessWidget {
  const CalendarGrid({
    super.key,
    required this.mode,
    required this.focused,
    required this.events,
    required this.onDayTap,
    required this.onMonthTap,
    this.indicators = const [],
    this.todoMarkers = const [],
    this.workoutDays = const {},
    this.showTodoIcons = true,
    this.weekStartsMonday = true,
    this.monthTileKeyBuilder,
    this.yearTileDayGridKeyBuilder,
    this.hiddenMonth,
    this.monthDayGridKey,
    this.hiddenWeekRow,
    this.showMonthChrome = true,
    this.onPreviousMonth,
    this.onNextMonth,
    this.onEventTap,
    this.onTodoTap,
    this.onWeekSlotTap,
    this.onEntryTap,
    this.entryMenuBuilder,
    this.editingEventId,
    this.weekTimelineScrollController,
    this.highlightedWeekStart,
    this.weekHighlightOpacity = 1,
    this.weekEntryFadeEnabled = true,
    this.yearScrollOffset = 0,
    this.onYearScrolled,
    this.accentColor,
  });

  final CalendarViewMode mode;
  final DateTime focused;
  final List<CalendarEvent> events;
  final List<CalendarDayIndicator> indicators;
  final List<CalendarTodoMarker> todoMarkers;

  /// Local calendar days with a completed workout. Empty unless the calendar
  /// workout setting is on; the year view never receives it.
  final Set<DateTime> workoutDays;
  final void Function(DateTime day) onDayTap;
  final void Function(DateTime month) onMonthTap;
  final bool showTodoIcons;
  final bool weekStartsMonday;
  final GlobalKey Function(DateTime month)? monthTileKeyBuilder;

  /// Provides a [GlobalKey] for the inner [MonthDayGrid] of each year tile,
  /// used to measure source cell positions for the morph animation.
  final GlobalKey Function(DateTime month)? yearTileDayGridKeyBuilder;

  /// Year-view month to render as an invisible placeholder (the "hole" that
  /// the morph foreground cells fill at t=0).
  final DateTime? hiddenMonth;

  /// [GlobalKey] placed on the [MonthDayGrid] inside the full month view,
  /// used to measure destination cell positions for the morph animation.
  final GlobalKey? monthDayGridKey;

  /// Hides one 7-cell row in month view (used during month↔week morph).
  final int? hiddenWeekRow;

  /// When false, renders only the card shell and day grid (no title/weekday row).
  final bool showMonthChrome;
  final VoidCallback? onPreviousMonth;
  final VoidCallback? onNextMonth;
  final CalendarWeekEventTap? onEventTap;
  final void Function(CalendarTodoMarker marker)? onTodoTap;
  final void Function(DateTime day, DateTime time)? onWeekSlotTap;
  final void Function(CalendarDayEntry entry)? onEntryTap;

  /// Builds the right-click menu for an event/todo entry (week + month views).
  final CalendarEntryMenuBuilder? entryMenuBuilder;
  final String? editingEventId;
  final ScrollController? weekTimelineScrollController;
  final DateTime? highlightedWeekStart;
  final double weekHighlightOpacity;
  final bool weekEntryFadeEnabled;

  /// Where the year view starts scrolled to, and where it scrolls from there.
  final double yearScrollOffset;
  final ValueChanged<double>? onYearScrolled;

  /// Selected calendar's color, threaded down to the month title and week
  /// weekday header. Null (e.g. "all calendars" view) keeps the theme accent.
  final Color? accentColor;

  @override
  Widget build(BuildContext context) {
    return switch (mode) {
      CalendarViewMode.week => _WeekGrid(
        focused: focused,
        events: events,
        todoMarkers: todoMarkers,
        workoutDays: workoutDays,
        onEventTap: onEventTap,
        onTodoTap: onTodoTap,
        onSlotTap: onWeekSlotTap,
        entryMenuBuilder: entryMenuBuilder,
        weekStartsMonday: weekStartsMonday,
        scrollController: weekTimelineScrollController,
        editingEventId: editingEventId,
        entryFadeEnabled: weekEntryFadeEnabled,
        accentColor: accentColor,
      ),
      CalendarViewMode.month => _MonthGrid(
        focused: focused,
        events: events,
        indicators: indicators,
        todoMarkers: todoMarkers,
        workoutDays: workoutDays,
        showTodoIcons: showTodoIcons,
        onDayTap: onDayTap,
        onEntryTap: onEntryTap,
        entryMenuBuilder: entryMenuBuilder,
        editingEventId: editingEventId,
        weekStartsMonday: weekStartsMonday,
        dayGridKey: monthDayGridKey,
        hiddenWeekRow: hiddenWeekRow,
        showMonthChrome: showMonthChrome,
        onPreviousMonth: onPreviousMonth,
        onNextMonth: onNextMonth,
        highlightedWeekStart: highlightedWeekStart,
        weekHighlightOpacity: weekHighlightOpacity,
        accentColor: accentColor,
      ),
      CalendarViewMode.year => _YearGrid(
        focused: focused,
        events: events,
        indicators: indicators,
        onDayTap: onDayTap,
        onMonthTap: onMonthTap,
        weekStartsMonday: weekStartsMonday,
        monthTileKeyBuilder: monthTileKeyBuilder,
        dayGridKeyBuilder: yearTileDayGridKeyBuilder,
        hiddenMonth: hiddenMonth,
        initialScrollOffset: yearScrollOffset,
        onScrolled: onYearScrolled,
        accentColor: accentColor,
      ),
    };
  }
}

/// Hour-by-hour view for a single day.
class DayHourGrid extends StatelessWidget {
  const DayHourGrid({
    super.key,
    required this.day,
    required this.events,
    required this.onHourTap,
    this.todoMarkers = const [],
    this.onDayChanged,
  });

  final DateTime day;
  final List<CalendarEvent> events;
  final List<CalendarTodoMarker> todoMarkers;
  final void Function(DateTime hour) onHourTap;
  final ValueChanged<DateTime>? onDayChanged;

  @override
  Widget build(BuildContext context) {
    final dayEvents = events.where((e) => calendarEventOnDay(e, day)).toList()
      ..sort((a, b) => a.start.compareTo(b.start));
    final fullDayEvents = dayEvents
        .where(
          (e) =>
              e.isFullDay ||
              DateUtils.dateOnly(e.start.toLocal()) !=
                  DateUtils.dateOnly(e.end.toLocal()),
        )
        .toList();
    final timedEvents = dayEvents
        .where(
          (e) =>
              !e.isFullDay &&
              DateUtils.dateOnly(e.start.toLocal()) ==
                  DateUtils.dateOnly(e.end.toLocal()),
        )
        .toList();
    final dayTodos = calendarTodoMarkersForDay(todoMarkers, day);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            children: [
              IconButton(
                onPressed: onDayChanged == null
                    ? null
                    : () => onDayChanged!(
                        DateTime(day.year, day.month, day.day - 1),
                      ),
                icon: const Icon(Icons.chevron_left),
                tooltip: 'Previous day',
              ),
              Expanded(
                child: Text(
                  DateFormat.yMMMMEEEEd().format(day),
                  style: Theme.of(context).textTheme.titleMedium,
                  textAlign: TextAlign.center,
                ),
              ),
              IconButton(
                onPressed: onDayChanged == null
                    ? null
                    : () => onDayChanged!(
                        DateTime(day.year, day.month, day.day + 1),
                      ),
                icon: const Icon(Icons.chevron_right),
                tooltip: 'Next day',
              ),
            ],
          ),
        ),
        if (dayTodos.isNotEmpty) ...[
          ...dayTodos.map((marker) => CalendarDayTodoTile(marker: marker)),
          const SizedBox(height: 8),
        ],
        if (fullDayEvents.isNotEmpty) ...[
          ...fullDayEvents.map(
            (event) => _DayEventTile(event: event, day: day, allDay: true),
          ),
          const SizedBox(height: 8),
        ],
        Expanded(
          child: ListView.builder(
            itemCount: 24,
            itemBuilder: (_, hour) {
              final slotStart = DateTime(day.year, day.month, day.day, hour);
              final slotEvents = timedEvents.where((event) {
                final start = event.start.toLocal();
                return start.year == day.year &&
                    start.month == day.month &&
                    start.day == day.day &&
                    start.hour == hour;
              }).toList();
              return InkWell(
                onTap: () => onHourTap(slotStart),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(color: Theme.of(context).dividerColor),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 72,
                        child: Text(
                          DateFormat.jm().format(slotStart),
                          style: AppFonts.style(
                            fontSize: 12,
                            color: Theme.of(
                              context,
                            ).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final event in slotEvents)
                              _DayEventTile(event: event, day: day),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Compact month title with optional prev/next controls hugging the label.
/// Shared by month view and the year↔month morph overlay.
class MonthTitleHeader extends StatelessWidget {
  const MonthTitleHeader({
    super.key,
    required this.month,
    this.onPreviousMonth,
    this.onNextMonth,
    this.navOpacity = 1.0,
    this.navSpread = 1.0,
    this.showTitle = true,
    this.morphTitleStyle,
    this.navCenterY,
    this.titleColor,
  });

  final DateTime month;
  final VoidCallback? onPreviousMonth;
  final VoidCallback? onNextMonth;

  /// Overrides the title's accent color (e.g. the selected calendar's color).
  /// Ignored when [morphTitleStyle] is set.
  final Color? titleColor;

  /// Fades nav controls in/out during the year↔month morph.
  final double navOpacity;

  /// 0 = both arrows stacked on the title centre; 1 = final spread positions.
  final double navSpread;

  /// When false, only navigation controls are painted (morph overlay).
  final bool showTitle;

  /// Lerped title style during morph; uses [titleFontSize] when null.
  final TextStyle? morphTitleStyle;

  /// Y offset from the top of the header row to the vertical centre of the
  /// nav icons. When null, derived from measured title glyph metrics.
  final double? navCenterY;

  static const titleFontSize = 36.0;

  /// [titleFontSize], or a size that leaves a phone's month grid the room: at
  /// 36 the month name took more of the screen than a week of days.
  static double titleFontSizeFor(BuildContext context) =>
      context.isCompactWidth ? 24.0 : titleFontSize;
  static const navIconSize = 24.0;
  static const navTapSize = 32.0;
  static const navSpacing = 8.0;
  static const cardPadding = 8.0;
  static const titleGap = 8.0;
  // Longest English month name — sets a fixed row width so arrow spacing is
  // identical for every month (June, September, etc.).
  static const _widthReferenceMonth = 'September';
  static const heightReferenceText = 'May';

  static const _titleTextHeightBehavior = TextHeightBehavior(
    applyHeightToFirstAscent: true,
    applyHeightToLastDescent: true,
  );

  static const titleTextHeightBehavior = _titleTextHeightBehavior;

  /// Measures the laid-out bounds of [text] for nav alignment.
  static Size measureTitleText(TextStyle titleStyle, String text) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: titleStyle),
      textDirection: TextDirection.ltr,
      textHeightBehavior: _titleTextHeightBehavior,
    )..layout();
    return Size(painter.width, painter.height);
  }

  /// Distance from the top of the laid-out [text] to its cap-height centre.
  static double textVisualCenterDy(TextStyle titleStyle, String text) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: titleStyle),
      textDirection: TextDirection.ltr,
      textHeightBehavior: _titleTextHeightBehavior,
    )..layout();
    final baseline = painter.computeDistanceToActualBaseline(
      TextBaseline.alphabetic,
    );
    final fontSize = titleStyle.fontSize ?? 14;
    return baseline - fontSize * 0.35;
  }

  static TextStyle yearTileMonthNameStyle(
    BuildContext context, {
    Color? titleColor,
  }) {
    return Theme.of(context).textTheme.titleSmall!.copyWith(
      color: calendarTitleAccentColor(context, accentColor: titleColor),
    );
  }

  static TextStyle resolveTitleStyle(
    BuildContext context, {
    TextStyle? morphTitleStyle,
    Color? titleColor,
  }) {
    return morphTitleStyle ??
        Theme.of(context).textTheme.titleSmall!.copyWith(
          fontSize: titleFontSizeFor(context),
          color: calendarTitleAccentColor(context, accentColor: titleColor),
        );
  }

  /// Fixed width of the title + nav row for [titleStyle].
  static double titleRowWidth(TextStyle titleStyle) {
    final painter = TextPainter(
      text: TextSpan(text: _widthReferenceMonth, style: titleStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    return navTapSize + navSpacing + painter.width + navSpacing + navTapSize;
  }

  /// Matches the laid-out height of the title row in [_MonthGrid].
  static double preferredHeight(TextStyle titleStyle) {
    final painter = TextPainter(
      text: TextSpan(text: heightReferenceText, style: titleStyle),
      textDirection: TextDirection.ltr,
      textHeightBehavior: _titleTextHeightBehavior,
    )..layout();
    return max(navTapSize, painter.height);
  }

  /// Top [Y] of the weekday label row in month view (area-local).
  ///
  /// Matches [_MonthGrid]'s card padding + title row + title gap — independent
  /// of which day row is focused during month↔week morph.
  static double weekdayHeaderY(TextStyle titleStyle) {
    return cardPadding + preferredHeight(titleStyle) + titleGap;
  }

  /// Computes the 42 month-view day-cell [Rect]s analytically from [areaSize],
  /// mirroring [_MonthGrid]'s card padding, title row, weekday row, and 6×7 grid.
  static List<Rect> dayCellRects(
    Size areaSize,
    TextStyle titleStyle, {
    TextStyle? weekdayLabelStyle,
  }) {
    final titleHeight = preferredHeight(titleStyle);
    final weekdayStyle = weekdayLabelStyle ?? titleStyle;
    final weekdayBlock = WeekdayHeaderRow.totalHeight(weekdayStyle);
    final gridLeft = cardPadding;
    final gridTop = cardPadding + titleHeight + titleGap + weekdayBlock;
    final gridWidth = areaSize.width - cardPadding * 2;
    final gridHeight = areaSize.height - gridTop - cardPadding;
    final cellW = gridWidth / 7;
    final cellH = gridHeight / 6;

    return List.generate(
      42,
      (i) => Rect.fromLTWH(
        gridLeft + (i % 7) * cellW,
        gridTop + (i ~/ 7) * cellH,
        cellW,
        cellH,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final opacity = navOpacity.clamp(0.0, 1.0);
    final spread = navSpread.clamp(0.0, 1.0);
    final showNav =
        onPreviousMonth != null ||
        onNextMonth != null ||
        spread > 0 ||
        opacity > 0;
    final titleStyle = resolveTitleStyle(
      context,
      morphTitleStyle: morphTitleStyle,
      titleColor: titleColor,
    );
    final monthName = _mmmmFormat.format(month);
    final textSize = measureTitleText(titleStyle, monthName);
    final rowWidth = titleRowWidth(titleStyle);
    final rowHeight = preferredHeight(titleStyle);
    final textLeft = (rowWidth - textSize.width) / 2;
    final textTop = (rowHeight - textSize.height) / 2;
    final textCenterX = textLeft + textSize.width / 2;
    final iconCenterY =
        navCenterY ?? textTop + textVisualCenterDy(titleStyle, monthName);
    final navTop = iconCenterY - navTapSize / 2;
    final leftFinal = 0.0;
    final rightFinal = rowWidth - navTapSize;
    final collapsedLeft = textCenterX - navTapSize / 2;
    final leftPos = collapsedLeft + (leftFinal - collapsedLeft) * spread;
    final rightPos = collapsedLeft + (rightFinal - collapsedLeft) * spread;

    return Center(
      child: SizedBox(
        width: rowWidth,
        height: rowHeight,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            if (showTitle)
              Positioned(
                left: textLeft,
                top: textTop,
                width: textSize.width,
                child: Text(
                  monthName,
                  style: titleStyle,
                  textAlign: TextAlign.center,
                  textHeightBehavior: _titleTextHeightBehavior,
                ),
              ),
            if (showNav) ...[
              Positioned(
                left: leftPos,
                top: navTop,
                width: navTapSize,
                height: navTapSize,
                child: _navControl(
                  icon: PhosphorIconsRegular.caretLeft,
                  tooltip: 'Previous month',
                  onPressed: onPreviousMonth,
                  opacity: opacity,
                ),
              ),
              Positioned(
                left: rightPos,
                top: navTop,
                width: navTapSize,
                height: navTapSize,
                child: _navControl(
                  icon: PhosphorIconsRegular.caretRight,
                  tooltip: 'Next month',
                  onPressed: onNextMonth,
                  opacity: opacity,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _navControl({
    required IconData icon,
    required String tooltip,
    required VoidCallback? onPressed,
    required double opacity,
  }) {
    final iconChild = Opacity(
      opacity: opacity,
      child: Icon(icon, size: navIconSize),
    );
    if (onPressed != null && opacity >= 1) {
      return ExcludeFocus(
        child: IconButton(
          onPressed: onPressed,
          icon: iconChild,
          tooltip: tooltip,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(),
        ),
      );
    }
    return Center(child: iconChild);
  }
}

/// Month title that morphs between year-tile and full month styles.
class MorphMonthTitle extends StatelessWidget {
  const MorphMonthTitle({
    super.key,
    required this.month,
    required this.monthName,
    required this.styleT,
    required this.yearTitleStyle,
    required this.monthTitleStyle,
    this.navOpacity = 0,
    this.navSpread = 0,
    this.navCenterY,
  });

  final DateTime month;
  final String monthName;
  final double styleT;
  final TextStyle yearTitleStyle;
  final TextStyle monthTitleStyle;
  final double navOpacity;
  final double navSpread;

  /// Pre-lerped nav icon vertical centre (distance from top of the title rect).
  /// When provided, [MonthTitleHeader.textVisualCenterDy] is not called on each
  /// build, saving one [TextPainter] per animation frame.
  final double? navCenterY;

  @override
  Widget build(BuildContext context) {
    final titleStyle = TextStyle.lerp(yearTitleStyle, monthTitleStyle, styleT)!;
    final opacity = navOpacity.clamp(0.0, 1.0);
    final spread = navSpread.clamp(0.0, 1.0);
    final showNav = opacity > 0.01;
    final effectiveNavCenterY =
        navCenterY ??
        MonthTitleHeader.textVisualCenterDy(titleStyle, monthName);

    return Stack(
      clipBehavior: Clip.none,
      fit: StackFit.expand,
      children: [
        Align(
          alignment: Alignment.topCenter,
          child: Text(
            monthName,
            style: titleStyle,
            textAlign: TextAlign.center,
            maxLines: 1,
            textHeightBehavior: MonthTitleHeader.titleTextHeightBehavior,
          ),
        ),
        if (showNav)
          MonthTitleHeader(
            month: month,
            navOpacity: opacity,
            navSpread: spread,
            showTitle: false,
            morphTitleStyle: titleStyle,
            navCenterY: effectiveNavCenterY,
          ),
      ],
    );
  }
}

class _MonthGrid extends StatelessWidget {
  const _MonthGrid({
    required this.focused,
    required this.events,
    required this.indicators,
    required this.todoMarkers,
    this.workoutDays = const {},
    required this.showTodoIcons,
    required this.onDayTap,
    required this.weekStartsMonday,
    this.onEntryTap,
    this.entryMenuBuilder,
    this.editingEventId,
    this.dayGridKey,
    this.hiddenWeekRow,
    this.showMonthChrome = true,
    this.onPreviousMonth,
    this.onNextMonth,
    this.highlightedWeekStart,
    this.weekHighlightOpacity = 1,
    this.accentColor,
  });

  final DateTime focused;
  final List<CalendarEvent> events;
  final List<CalendarDayIndicator> indicators;
  final List<CalendarTodoMarker> todoMarkers;
  final Set<DateTime> workoutDays;
  final bool showTodoIcons;
  final void Function(DateTime day) onDayTap;
  final void Function(CalendarDayEntry entry)? onEntryTap;
  final CalendarEntryMenuBuilder? entryMenuBuilder;
  final String? editingEventId;
  final bool weekStartsMonday;

  /// Optional key placed on the inner [MonthDayGrid] for measurement.
  final GlobalKey? dayGridKey;
  final int? hiddenWeekRow;
  final bool showMonthChrome;
  final VoidCallback? onPreviousMonth;
  final VoidCallback? onNextMonth;
  final DateTime? highlightedWeekStart;
  final double weekHighlightOpacity;

  /// Selected calendar's color, applied to the month title. Falls back to
  /// the theme accent when null (e.g. "all calendars" view).
  final Color? accentColor;

  @override
  Widget build(BuildContext context) {
    final chromeSpacer = showMonthChrome
        ? null
        : MonthTitleHeader.preferredHeight(
                MonthTitleHeader.resolveTitleStyle(context),
              ) +
              MonthTitleHeader.titleGap +
              WeekdayHeaderRow.totalHeight(calendarWeekdayLabelStyle(context));

    return Card(
      margin: EdgeInsets.zero,
      color: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
      shape: const RoundedRectangleBorder(side: BorderSide.none),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showMonthChrome) ...[
              MonthTitleHeader(
                month: focused,
                onPreviousMonth: onPreviousMonth,
                onNextMonth: onNextMonth,
                titleColor: accentColor,
              ),
              const SizedBox(height: MonthTitleHeader.titleGap),
              WeekdayHeaderRow(
                weekStartsMonday: weekStartsMonday,
                labelStyle: calendarWeekdayLabelStyle(
                  context,
                  accentColor: accentColor,
                ),
              ),
              const SizedBox(height: monthDayGridWeekdayHeaderGap),
            ] else if (chromeSpacer != null)
              SizedBox(height: chromeSpacer),
            Expanded(
              child: MonthDayGrid(
                key: dayGridKey,
                month: focused,
                events: events,
                indicators: indicators,
                todoMarkers: todoMarkers,
                workoutDays: workoutDays,
                showTodoIcons: showTodoIcons,
                weekStartsMonday: weekStartsMonday,
                style: MonthDayCellStyle.full,
                onDayTap: onDayTap,
                onEntryTap: onEntryTap,
                entryMenuBuilder: entryMenuBuilder,
                editingEventId: editingEventId,
                hiddenWeekRow: hiddenWeekRow,
                highlightedWeekStart: highlightedWeekStart,
                weekHighlightOpacity: weekHighlightOpacity,
                accentColor: accentColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WeekGrid extends StatelessWidget {
  const _WeekGrid({
    required this.focused,
    required this.events,
    required this.todoMarkers,
    this.workoutDays = const {},
    required this.onEventTap,
    required this.onTodoTap,
    required this.onSlotTap,
    required this.weekStartsMonday,
    this.entryMenuBuilder,
    this.scrollController,
    this.editingEventId,
    this.entryFadeEnabled = true,
    this.accentColor,
  });

  final DateTime focused;
  final List<CalendarEvent> events;
  final List<CalendarTodoMarker> todoMarkers;
  final Set<DateTime> workoutDays;
  final CalendarWeekEventTap? onEventTap;
  final void Function(CalendarTodoMarker marker)? onTodoTap;
  final void Function(DateTime day, DateTime time)? onSlotTap;
  final CalendarEntryMenuBuilder? entryMenuBuilder;
  final bool weekStartsMonday;
  final ScrollController? scrollController;
  final String? editingEventId;
  final bool entryFadeEnabled;

  /// Selected calendar's color, applied (faintly) to the weekday header row.
  final Color? accentColor;

  @override
  Widget build(BuildContext context) {
    final start = _weekStart(focused, weekStartsMonday);

    return Card(
      margin: EdgeInsets.zero,
      color: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
      shape: const RoundedRectangleBorder(side: BorderSide.none),
      child: CalendarWeekTimeline(
        weekStart: start,
        events: events,
        todoMarkers: todoMarkers,
        weekStartsMonday: weekStartsMonday,
        scrollController: scrollController,
        onEventTap: onEventTap ?? (_, _) {},
        onTodoTap: onTodoTap ?? (_) {},
        onSlotTap: onSlotTap ?? (_, _) {},
        entryMenuBuilder: entryMenuBuilder,
        editingEventId: editingEventId,
        entryFadeEnabled: entryFadeEnabled,
        weekdayAccentColor: accentColor,
        workoutDays: workoutDays,
      ),
    );
  }
}

/// Geometry of the year view's 3×4 month tiles, shared by the live grid and
/// the zoom into and out of a month.
///
/// The tiles share the area's height, down to the least their day digits can
/// be read at; below that the grid scrolls (BUG-607).
class CalendarYearGridLayout {
  const CalendarYearGridLayout._(this.tileSize, this.maxScroll);

  final Size tileSize;

  /// 0 where all twelve tiles fit the area.
  final double maxScroll;

  static const columns = 3;
  static const _rows = 4;
  static const columnGap = 8.0;
  static const rowGap = 6.0;
  static const tilePadding = 6.0;
  static const _minDayCellHeight = 14.0;

  static CalendarYearGridLayout compute(
    Size areaSize, {
    required TextStyle monthNameStyle,
    required TextStyle weekdayStyle,
  }) {
    const gaps = rowGap * (_rows - 1);
    final minTileHeight =
        tilePadding * 2 +
        MonthTitleHeader.measureTitleText(monthNameStyle, 'June').height +
        MonthTitleHeader.titleGap +
        WeekdayHeaderRow.totalHeight(
          weekdayStyle,
          useSingleLetterLabels: true,
        ) +
        _minDayCellHeight * 6;
    final fitted = (areaSize.height - gaps) / _rows;
    final tileHeight = max(fitted, minTileHeight);
    return CalendarYearGridLayout._(
      Size((areaSize.width - columnGap * (columns - 1)) / columns, tileHeight),
      fitted >= minTileHeight ? 0 : tileHeight * _rows + gaps - areaSize.height,
    );
  }

  /// The tile of the month at [index], with the grid scrolled to the top.
  Rect tileRect(int index) =>
      Offset(
        index % columns * (tileSize.width + columnGap),
        index ~/ columns * (tileSize.height + rowGap),
      ) &
      tileSize;
}

class _YearGrid extends StatefulWidget {
  const _YearGrid({
    required this.focused,
    required this.events,
    required this.indicators,
    required this.onDayTap,
    required this.onMonthTap,
    required this.weekStartsMonday,
    this.monthTileKeyBuilder,
    this.dayGridKeyBuilder,
    this.hiddenMonth,
    this.initialScrollOffset = 0,
    this.onScrolled,
    this.accentColor,
  });

  final DateTime focused;
  final List<CalendarEvent> events;
  final List<CalendarDayIndicator> indicators;
  final void Function(DateTime day) onDayTap;
  final void Function(DateTime month) onMonthTap;
  final bool weekStartsMonday;
  final GlobalKey Function(DateTime month)? monthTileKeyBuilder;

  /// Provides a key for each tile's inner [MonthDayGrid] (for measurement).
  final GlobalKey Function(DateTime month)? dayGridKeyBuilder;

  /// Month to replace with an invisible placeholder — the "hole" that expands
  /// as the background zooms during the morph animation.
  final DateTime? hiddenMonth;

  final double initialScrollOffset;
  final ValueChanged<double>? onScrolled;

  /// Selected calendar's color, applied to each tile's month name.
  final Color? accentColor;

  @override
  State<_YearGrid> createState() => _YearGridState();
}

class _YearGridState extends State<_YearGrid> {
  late final ScrollController _scrollController = ScrollController(
    initialScrollOffset: widget.initialScrollOffset,
  )..addListener(() => widget.onScrolled?.call(_scrollController.offset));

  @override
  void didUpdateWidget(_YearGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    // It follows this grid's own scrolling, so a difference is a resize asking
    // for another offset.
    if (widget.initialScrollOffset == _scrollController.offset) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _scrollController.jumpTo(widget.initialScrollOffset);
    });
  }

  CalendarYearDayLabels? _labels;
  late List<NormalizedCalendarEvent> _normalizedEvents;

  @override
  void dispose() {
    _labels?.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The style a [Text] in a tile would start from.
    final labelStyle = Theme.of(context).textTheme.bodyMedium!.merge(
      MediaQuery.boldTextOf(context)
          ? const TextStyle(fontWeight: FontWeight.bold)
          : null,
    );
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    if (!(_labels?.matches(labelStyle, scaler, direction) ?? false)) {
      _labels?.dispose();
      _labels = CalendarYearDayLabels(labelStyle, scaler, direction);
    }
    _normalizedEvents = normalizeCalendarEvents(widget.events);
    return LayoutBuilder(
      builder: (context, constraints) {
        final layout = CalendarYearGridLayout.compute(
          constraints.biggest,
          monthNameStyle: MonthTitleHeader.yearTileMonthNameStyle(context),
          weekdayStyle: calendarWeekdayLabelStyle(
            context,
            fontSize: MonthDayCellStyle.compact.fontSize,
          ),
        );
        return GridView.builder(
          controller: _scrollController,
          padding: EdgeInsets.zero,
          physics: layout.maxScroll == 0
              ? const NeverScrollableScrollPhysics()
              : null,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: CalendarYearGridLayout.columns,
            mainAxisExtent: layout.tileSize.height,
            mainAxisSpacing: CalendarYearGridLayout.rowGap,
            crossAxisSpacing: CalendarYearGridLayout.columnGap,
          ),
          itemCount: 12,
          itemBuilder: (_, i) => _buildMonthTile(context, i),
        );
      },
    );
  }

  Widget _buildMonthTile(BuildContext context, int i) {
    final monthDate = DateTime(widget.focused.year, i + 1);
    final tileKey = widget.monthTileKeyBuilder?.call(monthDate);

    // Render an invisible placeholder so the grid slot stays occupied
    // but the morph foreground cells can fill the visual hole at t=0.
    final isHidden =
        widget.hiddenMonth != null &&
        monthDate.year == widget.hiddenMonth!.year &&
        monthDate.month == widget.hiddenMonth!.month;
    if (isHidden) {
      return KeyedSubtree(key: tileKey, child: const SizedBox.expand());
    }

    final dayGridKey = widget.dayGridKeyBuilder?.call(monthDate);

    return KeyedSubtree(
      key: tileKey,
      child: RepaintBoundary(
        child: Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          color: Colors.transparent,
          shadowColor: Colors.transparent,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: Theme.of(context).dividerColor),
          ),
          child: InkWell(
            onTap: () => widget.onMonthTap(monthDate),
            canRequestFocus: false,
            child: Padding(
              padding: const EdgeInsets.all(CalendarYearGridLayout.tilePadding),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _mmmmFormat.format(monthDate),
                    style: MonthTitleHeader.yearTileMonthNameStyle(
                      context,
                      titleColor: widget.accentColor,
                    ),
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textHeightBehavior:
                        MonthTitleHeader.titleTextHeightBehavior,
                  ),
                  const SizedBox(height: MonthTitleHeader.titleGap),
                  WeekdayHeaderRow(
                    weekStartsMonday: widget.weekStartsMonday,
                    useSingleLetterLabels: true,
                    labelStyle: calendarWeekdayLabelStyle(
                      context,
                      fontSize: MonthDayCellStyle.compact.fontSize,
                      accentColor: widget.accentColor,
                    ),
                  ),
                  const SizedBox(height: monthDayGridWeekdayHeaderGap),
                  Expanded(
                    child: CalendarYearTileDays(
                      key: dayGridKey,
                      month: monthDate,
                      events: _normalizedEvents,
                      weekStartsMonday: widget.weekStartsMonday,
                      labels: _labels!,
                      accentColor: widget.accentColor,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DayEventTile extends StatelessWidget {
  const _DayEventTile({
    required this.event,
    required this.day,
    this.allDay = false,
  });

  final CalendarEvent event;
  final DateTime day;
  final bool allDay;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      // DecoratedBox, not Container.decoration: a done event's outline would
      // otherwise inset the content by its width.
      child: DecoratedBox(
        decoration: calendarEventFillDecoration(
          paletteColor(event.colorValue, context),
          alpha: calendarDayEventTileFillAlpha,
          borderRadius: BorderRadius.circular(8),
          hollow: calendarEventDoneOn(event, day),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: [
              if (!allDay) ...[
                Text(
                  DateFormat.jm().format(event.start.toLocal()),
                  style: AppFonts.style(fontSize: 11),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(event.title, style: AppFonts.style(fontSize: 12)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

DateTime _weekStart(DateTime date, bool weekStartsMonday) {
  final weekday = date.weekday;
  final offset = weekStartsMonday ? weekday - DateTime.monday : weekday % 7;
  // Field-based subtraction (not Duration), so this stays correct across
  // DST transitions — Duration(days:) is a fixed elapsed-time delta and can
  // land on the wrong calendar day for a local DateTime.
  return DateTime(date.year, date.month, date.day - offset);
}
