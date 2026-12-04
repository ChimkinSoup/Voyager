import 'dart:ui' show lerpDouble;

import 'dart:math' show max;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:voyager/core/theme/app_fonts.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/widgets/voyager_scroll_view.dart';
import 'package:voyager/domain/models/calendar_models.dart';
import 'package:voyager/features/calendar/calendar_day_entries.dart';
import 'package:voyager/features/calendar/calendar_day_grid.dart';
import 'package:voyager/features/calendar/calendar_overlap_engine.dart';
import 'package:voyager/features/calendar/calendar_todo_markers.dart';

final _weekDayDateLabelFormat = DateFormat('MMM d');

const _weekDayDateLabelPaddingH = 10.0;
const _weekDayDateLabelPaddingV = 6.0;

TextStyle _weekDayDateLabelTextStyle(TextStyle weekdayStyle) {
  return weekdayStyle.copyWith(
    fontSize: calendarWeekDayDateLabelFontSize,
    fontWeight: FontWeight.w500,
    height: 1,
  );
}

/// Diameter for today's date pill — sized from the widest typical label.
double calendarWeekDayDateLabelTodayDiameter(TextStyle weekdayStyle) {
  final painter = TextPainter(
    text: TextSpan(
      text: 'Sep 30',
      style: _weekDayDateLabelTextStyle(weekdayStyle),
    ),
    textDirection: TextDirection.ltr,
    maxLines: 1,
  )..layout();
  return max(
    painter.width + _weekDayDateLabelPaddingH,
    painter.height + _weekDayDateLabelPaddingV,
  );
}

double _weekDayDateLabelPlainHeight(TextStyle weekdayStyle) {
  final painter = TextPainter(
    text: TextSpan(
      text: 'Sep 30',
      style: _weekDayDateLabelTextStyle(weekdayStyle),
    ),
    textDirection: TextDirection.ltr,
    maxLines: 1,
  )..layout();
  return painter.height;
}

/// Layout height for one week-view date label (accounts for today pill).
double calendarWeekDayDateLabelRowHeight(TextStyle weekdayStyle) {
  return max(
    calendarWeekDayDateLabelTodayDiameter(weekdayStyle),
    _weekDayDateLabelPlainHeight(weekdayStyle),
  );
}

/// Space reserved below bordered day columns for the date label row.
double calendarWeekDayDateLabelReservedHeight(TextStyle weekdayStyle) =>
    calendarWeekDayDateLabelGap +
    calendarWeekDayDateLabelRowHeight(weekdayStyle);

/// Weekday header block height above the day area — matches [CalendarWeekTimeline].
double calendarWeekTimelineHeaderBlockHeight(TextStyle weekdayStyle) =>
    calendarWeekHeaderTopPadding +
    WeekdayHeaderRow.labelHeight(weekdayStyle) +
    calendarWeekHeaderGap;

/// Absolute Y of the date-label row in calendar-area coordinates — matches the
/// live week timeline layout (not month-view card padding).
double calendarWeekDayDateLabelRowTopInArea(
  Size areaSize,
  TextStyle weekdayStyle,
) {
  final headerBlock = calendarWeekTimelineHeaderBlockHeight(weekdayStyle);
  final margin = weekViewDayCellStyle.cellMargin.left;
  final reserved = calendarWeekDayDateLabelReservedHeight(weekdayStyle);
  final dayAreaHeight = areaSize.height - headerBlock;
  final columnBottom =
      dayAreaHeight - margin - calendarWeekDayColumnBottomInset - reserved;
  return headerBlock + columnBottom + calendarWeekDayDateLabelGap;
}

/// "MMM d" label pinned below a week day column (today gets a primary circle).
class CalendarWeekDayDateLabel extends StatelessWidget {
  const CalendarWeekDayDateLabel({
    super.key,
    required this.date,
    this.accentColor,
    this.hasWorkout = false,
  });

  final DateTime date;

  /// Selected calendar's color; fills the "today" circle. Falls back to the
  /// theme accent when null.
  final Color? accentColor;

  /// Whether a workout was completed on this day — already gated by the
  /// "show workouts on the calendar" setting upstream.
  final bool hasWorkout;

  @override
  Widget build(BuildContext context) {
    const fontSize = calendarWeekDayDateLabelFontSize;
    final theme = Theme.of(context);
    final isToday = calendarIsToday(date);
    final accent = accentColor ?? theme.colorScheme.primary;
    final textColor = isToday
        ? (accentColor != null
              ? onColorLabel(accent)
              : theme.colorScheme.onPrimary)
        : theme.colorScheme.onSurfaceVariant;
    final labelText = _weekDayDateLabelFormat.format(date);

    final label = Text(
      labelText,
      maxLines: 1,
      softWrap: false,
      textAlign: TextAlign.center,
      textHeightBehavior: const TextHeightBehavior(
        applyHeightToFirstAscent: false,
        applyHeightToLastDescent: false,
      ),
      style: AppFonts.style(
        fontSize: fontSize,
        fontWeight: FontWeight.w500,
        height: 1,
        color: textColor,
      ),
    );

    // Sits outside the "today" circle rather than inside it: the circle is
    // sized to the text, and squeezing an icon in would either overflow it or
    // force it wider than the column.
    Widget withMarker(Widget child) {
      if (!hasWorkout) return child;
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CalendarWorkoutIcon(fontSize: fontSize, color: accentColor),
          const SizedBox(width: 2),
          child,
        ],
      );
    }

    if (!isToday) return withMarker(label);

    final textStyle = AppFonts.style(
      fontSize: fontSize,
      fontWeight: FontWeight.w500,
      height: 1,
      color: textColor,
    );
    final painter = TextPainter(
      text: TextSpan(text: labelText, style: textStyle),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final diameter = max(
      painter.width + _weekDayDateLabelPaddingH,
      painter.height + _weekDayDateLabelPaddingV,
    );

    return withMarker(
      Container(
        width: diameter,
        height: diameter,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
        child: label,
      ),
    );
  }
}

/// Layout metrics shared by the week timeline and morph geometry.
class CalendarWeekLayoutMetrics {
  const CalendarWeekLayoutMetrics({
    required this.weekdayHeaderHeight,
    required this.allDayShelfHeight,
    required this.timeGutterWidth,
    required this.horizontalPadding,
    required this.columnRects,
    required this.dayColumnRects,
    required this.timelineTop,
    required this.timelineViewportHeight,
    required this.allDayAreaTop,
  });

  final double weekdayHeaderHeight;
  final double allDayShelfHeight;
  final double timeGutterWidth;
  final double horizontalPadding;
  final List<Rect> columnRects;
  final List<Rect> dayColumnRects;
  final double timelineTop;
  final double timelineViewportHeight;

  /// Top Y of the pinned all-day shelf (above bordered timed columns).
  final double allDayAreaTop;

  /// Timeline content area inside a day column's bordered rectangle.
  Rect innerColumnRect(int dayIndex) {
    final outer = columnRects[dayIndex];
    final margin = weekViewDayCellStyle.cellMargin.left;
    return Rect.fromLTRB(
      outer.left + margin,
      outer.top,
      outer.right - margin,
      outer.bottom,
    );
  }

  /// Bordered day column shell (all-day shelf + timeline).
  Rect borderedDayColumnRect(int dayIndex) {
    final outer = dayColumnRects[dayIndex];
    final margin = weekViewDayCellStyle.cellMargin.left;
    return Rect.fromLTRB(
      outer.left + margin,
      outer.top + margin,
      outer.right - margin,
      outer.bottom - margin,
    );
  }

  static CalendarWeekLayoutMetrics compute({
    required Size areaSize,
    required TextStyle weekdayStyle,
    double horizontalPadding = calendarWeekHorizontalPadding,
    double? allDayShelfHeight,
  }) {
    final shelfHeight = allDayShelfHeight ?? calendarWeekAllDayShelfHeight;
    final weekdayHeaderHeight = WeekdayHeaderRow.labelHeight(weekdayStyle);
    final dayAreaTop =
        calendarWeekHeaderTopPadding +
        weekdayHeaderHeight +
        calendarWeekHeaderGap +
        calendarWeekDayColumnTopInset;
    final dateLabelReserved = calendarWeekDayDateLabelReservedHeight(
      weekdayStyle,
    );
    final dayColumnBottom =
        areaSize.height - calendarWeekDayColumnBottomInset - dateLabelReserved;
    final allDayAreaTop = dayAreaTop;
    final timedAreaTop = dayAreaTop + shelfHeight;
    final timedAreaHeight = dayColumnBottom - timedAreaTop;
    final timelineViewportHeight = max(0.0, timedAreaHeight);
    final gridLeft = horizontalPadding;
    final gridWidth = areaSize.width - horizontalPadding * 2;
    final cellW = gridWidth / 7;
    final columnRects = List.generate(
      7,
      (i) => Rect.fromLTWH(
        gridLeft + i * cellW,
        timedAreaTop,
        cellW,
        timelineViewportHeight,
      ),
    );
    final dayColumnRects = List.generate(
      7,
      (i) => Rect.fromLTWH(
        gridLeft + i * cellW,
        timedAreaTop,
        cellW,
        timedAreaHeight,
      ),
    );
    return CalendarWeekLayoutMetrics(
      weekdayHeaderHeight: weekdayHeaderHeight,
      allDayShelfHeight: shelfHeight,
      timeGutterWidth: calendarWeekTimeGutterWidth,
      horizontalPadding: horizontalPadding,
      columnRects: columnRects,
      dayColumnRects: dayColumnRects,
      timelineTop: timedAreaTop,
      timelineViewportHeight: timelineViewportHeight,
      allDayAreaTop: allDayAreaTop,
    );
  }
}

/// [day] is the column that was clicked, which picks the occurrence of a
/// repeating event (BUG-078).
typedef CalendarWeekEventTap = void Function(CalendarEvent event, DateTime day);
typedef CalendarWeekTodoTap = void Function(CalendarTodoMarker marker);
typedef CalendarWeekSlotTap = void Function(DateTime day, DateTime time);

class CalendarWeekTimeline extends StatefulWidget {
  const CalendarWeekTimeline({
    super.key,
    required this.weekStart,
    required this.events,
    required this.todoMarkers,
    required this.weekStartsMonday,
    required this.onEventTap,
    required this.onTodoTap,
    required this.onSlotTap,
    this.entryMenuBuilder,
    this.interactive = true,
    this.initialScrollOffset,
    this.scrollController,
    this.showWeekdayHeader = true,
    this.showDayDateLabels = true,
    this.showTodayHighlight = true,
    this.showEntries = true,
    this.entryFadeEnabled = true,
    this.editingEventId,
    this.weekdayAccentColor,
    this.workoutDays = const {},
  });

  final DateTime weekStart;
  final List<CalendarEvent> events;
  final List<CalendarTodoMarker> todoMarkers;
  final bool weekStartsMonday;
  final CalendarWeekEventTap onEventTap;
  final CalendarWeekTodoTap onTodoTap;
  final CalendarWeekSlotTap onSlotTap;

  /// Builds the right-click menu for an event/todo entry. Null disables it.
  final CalendarEntryMenuBuilder? entryMenuBuilder;
  final bool interactive;
  final double? initialScrollOffset;
  final ScrollController? scrollController;
  final bool showWeekdayHeader;
  final bool showDayDateLabels;

  /// When false, today's column is not filled — the week→month morph cell
  /// paints it instead, so it can travel into the month row.
  final bool showTodayHighlight;

  /// When false, events and todos are not drawn (the layout still makes room
  /// for them) — the week→month morph overlay carries them instead.
  final bool showEntries;

  /// Whether entries fade in on first build. Later week changes fade them in
  /// whenever this is true at the time.
  final bool entryFadeEnabled;
  final String? editingEventId;

  /// Selected calendar's color; the weekday header renders a fainter tint of
  /// it. Falls back to the theme accent when null.
  final Color? weekdayAccentColor;

  /// Local calendar days with a completed workout. Empty when the calendar
  /// workout setting is off.
  final Set<DateTime> workoutDays;

  @override
  State<CalendarWeekTimeline> createState() => _CalendarWeekTimelineState();
}

class _CalendarWeekTimelineState extends State<CalendarWeekTimeline>
    with SingleTickerProviderStateMixin {
  late final ScrollController _scrollController;
  late final bool _ownsScrollController;
  late final AnimationController _entryFadeController;

  // Formats an hour (0-24) as "12 AM", "1 AM", "12 PM", etc. — no ":00".
  static String _hourLabel(int hour) => calendarWeekHourLabel(hour);

  @override
  void initState() {
    super.initState();
    _entryFadeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
      value: widget.entryFadeEnabled ? 0 : 1,
    );
    if (widget.entryFadeEnabled) _entryFadeController.forward();
    if (widget.scrollController != null) {
      _scrollController = widget.scrollController!;
      _ownsScrollController = false;
    } else {
      final maxContent = calendarWeekTimelineScrollContentHeight();
      final offset =
          (widget.initialScrollOffset ?? calendarWeekDefaultScrollOffset())
              .clamp(0.0, maxContent);
      _scrollController = ScrollController(initialScrollOffset: offset);
      _ownsScrollController = true;
    }
  }

  @override
  void didUpdateWidget(CalendarWeekTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.entryFadeEnabled && oldWidget.weekStart != widget.weekStart) {
      _entryFadeController
        ..value = 0
        ..forward();
    }
  }

  @override
  void dispose() {
    _entryFadeController.dispose();
    if (_ownsScrollController) {
      _scrollController.dispose();
    }
    super.dispose();
  }

  void _handleBackgroundTap(
    Offset localPosition,
    List<Rect> timelineColumnRects,
  ) {
    if (!widget.interactive) return;

    final dayIndex = timelineColumnRects.indexWhere(
      (rect) => localPosition.dx >= rect.left && localPosition.dx < rect.right,
    );
    if (dayIndex < 0) return;

    // localPosition is relative to the timed scroll content (includes top padding).
    final timelineY = localPosition.dy - calendarWeekTimelineScrollPadding;
    if (timelineY < 0 || timelineY > calendarWeekTimelineHeight) return;

    final minutes = (timelineY / calendarWeekPxPerHour * 60).floor();
    final clampedMinutes = minutes.clamp(0, 24 * 60 - 1);

    int roundedMinutes = ((clampedMinutes + 15) ~/ 30) * 30;
    if (roundedMinutes >= 24 * 60) {
      roundedMinutes = 24 * 60 - 30;
    }

    final day = DateTime(
      widget.weekStart.year,
      widget.weekStart.month,
      widget.weekStart.day + dayIndex,
    );
    final time = DateTime(
      day.year,
      day.month,
      day.day,
      roundedMinutes ~/ 60,
      roundedMinutes % 60,
    );
    widget.onSlotTap(day, time);
  }

  @override
  Widget build(BuildContext context) {
    final divider = Theme.of(context).dividerColor;
    final onSurfaceVariant = Theme.of(context).colorScheme.onSurfaceVariant;
    final accentColor =
        widget.weekdayAccentColor ?? Theme.of(context).colorScheme.primary;
    final scrollContentHeight = calendarWeekTimelineScrollContentHeight();

    return LayoutBuilder(
      builder: (context, constraints) {
        final weekdayStyle = calendarWeekdayLabelStyle(
          context,
          fontSize: calendarWeekWeekdayFontSize,
          accentColor: widget.weekdayAccentColor,
        );
        final metrics = CalendarWeekLayoutMetrics.compute(
          areaSize: Size(constraints.maxWidth, constraints.maxHeight),
          weekdayStyle: weekdayStyle,
        );
        final weekDays = List.generate(
          7,
          (i) => DateTime(
            widget.weekStart.year,
            widget.weekStart.month,
            widget.weekStart.day + i,
          ),
        );
        final today = DateTime.now();
        final todayIndex = weekDays.indexWhere(
          (d) => calendarSameDay(d, today),
        );

        final packedAllDayShelf = calendarPackWeekAllDayShelf(
          events: widget.events,
          weekDays: weekDays,
        );
        final allDayShelfRowCount = calendarWeekAllDayShelfRowCount(
          packedAllDayShelf,
        );
        final allDayShelfHeight = calendarWeekAllDayShelfHeightForRows(
          allDayShelfRowCount,
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Always reserve the header space so that day-column layout is
            // stable regardless of showWeekdayHeader. The morph animation
            // hides the header via showWeekdayHeader: false while keeping a
            // separate sliding header in the morph layer above.
            Visibility(
              visible: widget.showWeekdayHeader,
              maintainState: true,
              maintainSize: true,
              maintainAnimation: true,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: calendarWeekHeaderTopPadding),
                  Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: metrics.horizontalPadding,
                    ),
                    child: WeekdayHeaderRow(
                      weekStartsMonday: widget.weekStartsMonday,
                      labelStyle: weekdayStyle,
                    ),
                  ),
                  const SizedBox(height: calendarWeekHeaderGap),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: metrics.horizontalPadding,
                ),
                child: LayoutBuilder(
                  builder: (context, dayAreaConstraints) {
                    final dayAreaSize = Size(
                      dayAreaConstraints.maxWidth,
                      dayAreaConstraints.maxHeight,
                    );
                    final cellW = dayAreaSize.width / 7;
                    final margin = weekViewDayCellStyle.cellMargin.left;
                    final borderRadius = weekViewDayCellStyle.borderRadius;
                    final allDayAreaTop =
                        margin + calendarWeekDayColumnTopInset;
                    final timedAreaTop = allDayAreaTop + allDayShelfHeight;
                    final dateLabelRowHeight =
                        calendarWeekDayDateLabelRowHeight(weekdayStyle);
                    final dateLabelReserved =
                        calendarWeekDayDateLabelGap + dateLabelRowHeight;
                    final columnBottom =
                        dayAreaSize.height -
                        margin -
                        calendarWeekDayColumnBottomInset -
                        dateLabelReserved;
                    final dateLabelRowTop =
                        columnBottom + calendarWeekDayDateLabelGap;

                    final borderedDayRects = List.generate(7, (i) {
                      return Rect.fromLTRB(
                        i * cellW + margin,
                        timedAreaTop,
                        (i + 1) * cellW - margin,
                        columnBottom,
                      );
                    });

                    final timelineViewportHeight = max(
                      0.0,
                      columnBottom - timedAreaTop,
                    );

                    final timedViewportColumnRects = borderedDayRects
                        .map(
                          (r) => Rect.fromLTRB(
                            r.left,
                            0,
                            r.right,
                            timelineViewportHeight,
                          ),
                        )
                        .toList();

                    // x-bounds for hit-testing within the timed scroll content.
                    final timelineColumnRects = borderedDayRects
                        .map(
                          (r) => Rect.fromLTWH(
                            r.left,
                            0,
                            r.width,
                            calendarWeekTimelineHeight,
                          ),
                        )
                        .toList();

                    return Stack(
                      clipBehavior: Clip.hardEdge,
                      children: [
                        // ── Bordered day-column rectangles (fixed background) ──
                        Positioned.fill(
                          child: IgnorePointer(
                            child: CustomPaint(
                              painter: CalendarWeekDayColumnBorderPainter(
                                borderedRects: borderedDayRects,
                                color: divider,
                                borderRadius: borderRadius,
                                todayIndex:
                                    widget.showTodayHighlight && todayIndex >= 0
                                    ? todayIndex
                                    : null,
                                todayFillColor: accentColor.withValues(
                                  alpha: calendarWeekTodayHighlightOpacity,
                                ),
                              ),
                            ),
                          ),
                        ),

                        FadeTransition(
                          opacity: _entryFadeController,
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: [
                              // ── Pinned all-day shelf (above bordered timed columns) ──
                              if (widget.showEntries)
                                for (var i = 0; i < 7; i++)
                                  Positioned(
                                    left: i * cellW + margin,
                                    top: allDayAreaTop,
                                    width: cellW - margin * 2,
                                    height: allDayShelfHeight,
                                    child: _AllDayShelfColumn(
                                      day: weekDays[i],
                                      columnEvents: packedAllDayShelf[i],
                                      rowCount: allDayShelfRowCount,
                                      margin: margin,
                                      isFirstColumn: i == 0,
                                      isLastColumn: i == 6,
                                      leftFoldsLastRow:
                                          calendarWeekAllDayShelfRowFolded(
                                            packedAllDayShelf,
                                            allDayShelfRowCount,
                                            i - 1,
                                            allDayShelfRowCount - 1,
                                          ),
                                      rightFoldsLastRow:
                                          calendarWeekAllDayShelfRowFolded(
                                            packedAllDayShelf,
                                            allDayShelfRowCount,
                                            i + 1,
                                            allDayShelfRowCount - 1,
                                          ),
                                      onEventTap: widget.onEventTap,
                                      entryMenuBuilder: widget.entryMenuBuilder,
                                      editingEventId: widget.editingEventId,
                                    ),
                                  ),

                              // ── Scrollable timed grid (12 AM – 12 AM) ──
                              Positioned(
                                left: 0,
                                top: timedAreaTop,
                                right: 0,
                                height: timelineViewportHeight,
                                child: ClipPath(
                                  clipper: _WeekTimedViewportClipper(
                                    columnRects: timedViewportColumnRects,
                                    borderRadius: borderRadius,
                                  ),
                                  child: VoyagerScrollView(
                                    controller: _scrollController,
                                    child: SizedBox(
                                      height: scrollContentHeight,
                                      width: dayAreaSize.width,
                                      child: Stack(
                                        clipBehavior: Clip.none,
                                        children: [
                                          Positioned.fill(
                                            child: GestureDetector(
                                              behavior:
                                                  HitTestBehavior.translucent,
                                              onTapDown: widget.interactive
                                                  ? (d) => _handleBackgroundTap(
                                                      d.localPosition,
                                                      timelineColumnRects,
                                                    )
                                                  : null,
                                              child: const SizedBox.expand(),
                                            ),
                                          ),
                                          if (widget.showEntries)
                                            for (var i = 0; i < 7; i++)
                                              _DayTimedColumn(
                                                day: weekDays[i],
                                                columnRect:
                                                    timelineColumnRects[i],
                                                events: widget.events,
                                                todoMarkers: widget.todoMarkers,
                                                onEventTap: widget.onEventTap,
                                                onTodoTap: widget.onTodoTap,
                                                entryMenuBuilder:
                                                    widget.entryMenuBuilder,
                                                interactive: widget.interactive,
                                                editingEventId:
                                                    widget.editingEventId,
                                              ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),

                        // ── Date labels (MMM d) — chrome, not part of event fade ──
                        if (widget.showDayDateLabels)
                          for (var i = 0; i < 7; i++)
                            Positioned(
                              left: i * cellW,
                              width: cellW,
                              top: dateLabelRowTop,
                              height: dateLabelRowHeight,
                              child: Center(
                                child: CalendarWeekDayDateLabel(
                                  date: weekDays[i],
                                  accentColor: widget.weekdayAccentColor,
                                  hasWorkout: widget.workoutDays.contains(
                                    DateUtils.dateOnly(weekDays[i].toLocal()),
                                  ),
                                ),
                              ),
                            ),

                        // ── Hour-line grid ──
                        Positioned(
                          left: 0,
                          top: timedAreaTop,
                          right: 0,
                          height: timelineViewportHeight,
                          child: IgnorePointer(
                            child: AnimatedBuilder(
                              animation: _scrollController,
                              builder: (context, _) {
                                return CustomPaint(
                                  painter: CalendarWeekTimeGridPainter(
                                    scrollOffset:
                                        calendarWeekEffectiveScrollOffset(
                                          _scrollController,
                                          widget.initialScrollOffset ??
                                              _scrollController
                                                  .initialScrollOffset,
                                        ),
                                    allDayShelfHeight: 0,
                                    borderedClipRects: timedViewportColumnRects,
                                    borderRadius: borderRadius,
                                    lineColor: divider.withValues(alpha: 0.45),
                                    labelColor: onSurfaceVariant,
                                    labelHaloColor: calendarWeekPageBackground(
                                      context,
                                    ),
                                    hourLabelBuilder: _hourLabel,
                                    timelineScrollPadding:
                                        calendarWeekTimelineScrollPadding,
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────

class _AllDayShelfColumn extends StatelessWidget {
  const _AllDayShelfColumn({
    required this.day,
    required this.columnEvents,
    required this.rowCount,
    required this.margin,
    required this.isFirstColumn,
    required this.isLastColumn,
    required this.leftFoldsLastRow,
    required this.rightFoldsLastRow,
    required this.onEventTap,
    this.entryMenuBuilder,
    this.editingEventId,
  });

  final DateTime day;
  final List<CalendarEvent?> columnEvents;
  final int rowCount;
  final double margin;
  final bool isFirstColumn;
  final bool isLastColumn;

  /// Whether the neighbouring column shows "+N more" in the last row, so a
  /// bar there ends at this column instead of bridging into the label.
  final bool leftFoldsLastRow;
  final bool rightFoldsLastRow;
  final CalendarWeekEventTap onEventTap;
  final CalendarEntryMenuBuilder? entryMenuBuilder;
  final String? editingEventId;

  @override
  Widget build(BuildContext context) {
    final overflow = calendarWeekAllDayShelfOverflow(columnEvents, rowCount);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < rowCount; i++)
          SizedBox(
            height: calendarWeekAllDayEventRowHeight,
            child: overflow.isNotEmpty && i == rowCount - 1
                ? _AllDayShelfMoreButton(
                    day: day,
                    events: overflow,
                    onEventTap: onEventTap,
                    entryMenuBuilder: entryMenuBuilder,
                    editingEventId: editingEventId,
                  )
                : i < columnEvents.length && columnEvents[i] != null
                ? calendarEntryContextMenu(
                    builder: entryMenuBuilder,
                    entry: columnEvents[i]!.isFullDay
                        ? CalendarDayEntry.allDayEvent(
                            columnEvents[i]!,
                            day: day,
                          )
                        : CalendarDayEntry.timedEvent(
                            columnEvents[i]!,
                            day: day,
                          ),
                    child: CalendarWeekEventBlock(
                      key: ValueKey('allday-${columnEvents[i]!.id}-$i'),
                      event: columnEvents[i]!,
                      day: day,
                      margin: margin,
                      isFirstColumn:
                          isFirstColumn ||
                          (leftFoldsLastRow && i == rowCount - 1),
                      isLastColumn:
                          isLastColumn ||
                          (rightFoldsLastRow && i == rowCount - 1),
                      highlighted: editingEventId == columnEvents[i]!.id,
                      onTap: () => onEventTap(columnEvents[i]!, day),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
      ],
    );
  }
}

/// The shelf's last row on a day with more all-day events than it shows:
/// opens the rest in the month cell's "+N" popover.
class _AllDayShelfMoreButton extends StatelessWidget {
  const _AllDayShelfMoreButton({
    required this.day,
    required this.events,
    required this.onEventTap,
    this.entryMenuBuilder,
    this.editingEventId,
  });

  final DateTime day;
  final List<CalendarEvent> events;
  final CalendarWeekEventTap onEventTap;
  final CalendarEntryMenuBuilder? entryMenuBuilder;
  final String? editingEventId;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Builder(
      builder: (buttonContext) => Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(4),
          canRequestFocus: false,
          onTap: () => showCalendarOverflowEventsPopover(
            badgeContext: buttonContext,
            day: day,
            overflowEvents: events,
            editingEventId: editingEventId,
            entryMenuBuilder: entryMenuBuilder,
            onEntryTap: (entry) => onEventTap(entry.event!, day),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '+${events.length} more',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppFonts.style(
                  fontSize: 11,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The "+N" at the foot of a block overlapped by more than its day column has
/// room for: opens the rest in the month cell's "+N" popover.
class _OverlapMoreButton extends StatelessWidget {
  const _OverlapMoreButton({
    required this.day,
    required this.entries,
    required this.onEventTap,
    required this.onTodoTap,
    this.entryMenuBuilder,
    this.editingEventId,
  });

  final DateTime day;
  final List<CalendarDayEntry> entries;
  final CalendarWeekEventTap onEventTap;
  final CalendarWeekTodoTap onTodoTap;
  final CalendarEntryMenuBuilder? entryMenuBuilder;
  final String? editingEventId;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Builder(
      builder: (buttonContext) => Material(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(calendarEventCornerRadius),
        child: InkWell(
          borderRadius: BorderRadius.circular(calendarEventCornerRadius),
          canRequestFocus: false,
          onTap: () => showCalendarOverflowEventsPopover(
            badgeContext: buttonContext,
            day: day,
            overflowEvents: [for (final entry in entries) ?entry.event],
            overflowTodos: [for (final entry in entries) ?entry.todo],
            editingEventId: editingEventId,
            entryMenuBuilder: entryMenuBuilder,
            onEntryTap: (entry) => entry.isTodo
                ? onTodoTap(entry.todo!)
                : onEventTap(entry.event!, day),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Center(
              widthFactor: 1,
              child: Text(
                '+${entries.length}',
                style: AppFonts.style(
                  fontSize: 10,
                  height: 1,
                  color: theme.colorScheme.onSurface,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DayTimedColumn extends StatelessWidget {
  const _DayTimedColumn({
    required this.day,
    required this.columnRect,
    required this.events,
    required this.todoMarkers,
    required this.onEventTap,
    required this.onTodoTap,
    required this.interactive,
    this.entryMenuBuilder,
    this.editingEventId,
  });

  final DateTime day;

  /// x-bounds of this column within the timed scroll content.
  final Rect columnRect;
  final List<CalendarEvent> events;
  final List<CalendarTodoMarker> todoMarkers;
  final CalendarWeekEventTap onEventTap;
  final CalendarWeekTodoTap onTodoTap;
  final bool interactive;
  final CalendarEntryMenuBuilder? entryMenuBuilder;
  final String? editingEventId;

  @override
  Widget build(BuildContext context) {
    final slots = layoutDayColumn(
      day: day,
      events: events,
      todos: calendarTodoMarkersForDay(todoMarkers, day),
      pxPerHour: calendarWeekPxPerHour,
      taskBarHeight: calendarWeekTaskBarHeight,
      columnWidth: columnRect.width,
    );

    return Positioned(
      left: columnRect.left,
      top: 0,
      width: columnRect.width,
      height: calendarWeekTimelineScrollContentHeight(),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (final slot in slots)
            Positioned(
              left: slot.left * columnRect.width,
              top: slot.top + calendarWeekTimelineScrollPadding,
              width: slot.width * columnRect.width,
              height: slot.height,
              child: IgnorePointer(
                ignoring: !interactive,
                child: calendarEntryContextMenu(
                  builder: entryMenuBuilder,
                  entry: slot.entry,
                  child: slot.entry.isTodo
                      ? CalendarWeekTaskBar(
                          key: ValueKey('todo-${slot.entry.todo!.taskId}'),
                          marker: slot.entry.todo!,
                          onTap: () => onTodoTap(slot.entry.todo!),
                        )
                      : CalendarWeekEventBlock(
                          key: ValueKey('event-${slot.entry.event!.id}'),
                          event: slot.entry.event!,
                          // The column's day, so a recurring event's press
                          // animation stays on the occurrence that was tapped
                          // rather than firing on every repeat in the week.
                          day: day,
                          highlighted: editingEventId == slot.entry.event!.id,
                          onTap: () => onEventTap(slot.entry.event!, day),
                        ),
                ),
              ),
            ),
          for (final slot in slots)
            if (slot.overflow.isNotEmpty)
              Positioned(
                right: 0,
                top:
                    slot.top +
                    calendarWeekTimelineScrollPadding +
                    slot.height -
                    calendarWeekTaskBarHeight,
                height: calendarWeekTaskBarHeight,
                child: IgnorePointer(
                  ignoring: !interactive,
                  child: _OverlapMoreButton(
                    day: day,
                    entries: slot.overflow,
                    onEventTap: onEventTap,
                    onTodoTap: onTodoTap,
                    entryMenuBuilder: entryMenuBuilder,
                    editingEventId: editingEventId,
                  ),
                ),
              ),
        ],
      ),
    );
  }
}

/// Clips the timed scroll viewport per day column so rounded corners stay
/// visible at the top and bottom while scrolling.
class _WeekTimedViewportClipper extends CustomClipper<Path> {
  const _WeekTimedViewportClipper({
    required this.columnRects,
    required this.borderRadius,
  });

  final List<Rect> columnRects;
  final double borderRadius;

  @override
  Path getClip(Size size) {
    final path = Path();
    for (final rect in columnRects) {
      path.addRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(borderRadius)),
      );
    }
    return path;
  }

  @override
  bool shouldReclip(_WeekTimedViewportClipper old) =>
      old.columnRects != columnRects || old.borderRadius != borderRadius;
}

// ─────────────────────────────────────────────────────────────────────────────

/// Bordered day-column shells matching month-view cell spacing.
class CalendarWeekDayColumnBorderPainter extends CustomPainter {
  const CalendarWeekDayColumnBorderPainter({
    required this.borderedRects,
    required this.color,
    required this.borderRadius,
    this.todayIndex,
    this.todayFillColor,
  });

  final List<Rect> borderedRects;
  final Color color;
  final double borderRadius;
  final int? todayIndex;
  final Color? todayFillColor;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;

    if (todayIndex != null &&
        todayFillColor != null &&
        todayIndex! >= 0 &&
        todayIndex! < borderedRects.length) {
      final fillPaint = Paint()
        ..color = todayFillColor!
        ..style = PaintingStyle.fill;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          borderedRects[todayIndex!],
          Radius.circular(borderRadius),
        ),
        fillPaint,
      );
    }

    for (final rect in borderedRects) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(borderRadius)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(CalendarWeekDayColumnBorderPainter old) =>
      old.color != color ||
      old.borderRadius != borderRadius ||
      old.borderedRects != borderedRects ||
      old.todayIndex != todayIndex ||
      old.todayFillColor != todayFillColor;
}

/// Insets [outerRects] by [margin] on each side.
List<Rect> calendarWeekBorderedDayColumnRects({
  required List<Rect> outerRects,
  required double margin,
}) {
  return outerRects
      .map(
        (outer) => Rect.fromLTRB(
          outer.left + margin,
          outer.top + margin,
          outer.right - margin,
          outer.bottom - margin,
        ),
      )
      .toList();
}

/// Bordered rects for month↔week morph cells as they lerp between layouts.
List<Rect> calendarWeekMorphBorderedDayColumnRects({
  required List<Rect> monthRowRects,
  required List<Rect> weekColumnRects,
  required double t,
}) {
  final margin = lerpDouble(
    MonthDayCellStyle.full.cellMargin.left,
    weekViewDayCellStyle.cellMargin.left,
    t,
  )!;

  return List.generate(7, (i) {
    final outer = Rect.lerp(monthRowRects[i], weekColumnRects[i], t)!;
    return Rect.fromLTRB(
      outer.left + margin,
      outer.top + margin,
      outer.right - margin,
      outer.bottom - margin,
    );
  });
}

double calendarWeekMorphBorderRadius(double t) => lerpDouble(
  MonthDayCellStyle.full.borderRadius,
  weekViewDayCellStyle.borderRadius,
  t,
)!;

/// The tone the page background shows behind the week grid, for the hour
/// labels' outline. In dark mode the geometric texture tints its resting
/// triangles 8 % toward the accent (`ambient` in geometric_texture.frag), so
/// the bare scaffold colour reads as near-black against it; the light theme's
/// paper is the scaffold colour itself.
Color calendarWeekPageBackground(BuildContext context) {
  final theme = Theme.of(context);
  final scaffold = theme.scaffoldBackgroundColor;
  if (theme.brightness == Brightness.light) return scaffold;
  return Color.lerp(scaffold, theme.colorScheme.primary, 0.08)!;
}

/// Formats an hour (0-24) as "12 AM", "1 AM", "12 PM", etc.
String calendarWeekHourLabel(int hour) {
  final h = hour % 12 == 0 ? 12 : hour % 12;
  final suffix = hour % 24 < 12 ? 'AM' : 'PM';
  return '$h $suffix';
}

/// Clip path for hour lines: one outer rounded shell spanning all day columns so
/// lines stay solid across the gaps between days.
Path calendarWeekHourLineClipPath({
  required List<Rect> borderedDayRects,
  required double borderRadius,
}) {
  if (borderedDayRects.isEmpty) return Path();

  final path = Path();
  for (final rect in borderedDayRects) {
    path.addRRect(RRect.fromRectAndRadius(rect, Radius.circular(borderRadius)));
  }
  return path;
}

/// Laid-out hour labels, by text, colour and whether it's the outline.
///
/// The grid painter is rebuilt on every scroll tick, and the 25 labels never
/// change, so each one is laid out once instead of twice per frame.
final _hourLabelLayouts = <(String, Color, bool), TextPainter>{};

TextPainter _hourLabelLayout(
  String label,
  Color color, {
  required bool stroke,
}) {
  return _hourLabelLayouts.putIfAbsent((label, color, stroke), () {
    final base = AppFonts.style(fontSize: 10, height: 1);
    final style = stroke
        ? base.copyWith(
            foreground: Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 3
              ..strokeJoin = StrokeJoin.round
              ..color = color,
          )
        : base.copyWith(color: color);
    return TextPainter(
      text: TextSpan(text: label, style: style),
      textDirection: TextDirection.ltr,
    )..layout();
  });
}

/// Fixed-viewport hour-line + label overlay.
class CalendarWeekTimeGridPainter extends CustomPainter {
  const CalendarWeekTimeGridPainter({
    required this.scrollOffset,
    required this.allDayShelfHeight,
    required this.borderedClipRects,
    required this.borderRadius,
    required this.lineColor,
    required this.labelColor,
    required this.hourLabelBuilder,
    required this.labelHaloColor,
    this.lineOpacity = 1,
    this.timelineScrollPadding = calendarWeekTimelineScrollPadding,
  });

  final double scrollOffset;
  final double allDayShelfHeight;
  final List<Rect> borderedClipRects;
  final double borderRadius;
  final Color lineColor;
  final Color labelColor;
  final String Function(int hour) hourLabelBuilder;

  /// Outline drawn around each hour label, so the label stays readable where
  /// it crosses a light event block (BUG-077). The page background tone
  /// ([calendarWeekPageBackground]): it vanishes on the empty grid and only
  /// shows against a fill.
  final Color labelHaloColor;
  final double lineOpacity;
  final double timelineScrollPadding;

  @override
  void paint(Canvas canvas, Size size) {
    if (lineOpacity <= 0 || borderedClipRects.isEmpty) return;

    canvas.save();
    canvas.clipPath(
      calendarWeekHourLineClipPath(
        borderedDayRects: borderedClipRects,
        borderRadius: borderRadius,
      ),
    );

    final linePaint = Paint()
      ..color = lineColor.withValues(alpha: lineColor.a * lineOpacity)
      ..strokeWidth = 1;

    const leftLineWidth = 18.0;
    const labelGap = 4.0;
    const labelLeft = leftLineWidth + labelGap;

    for (var hour = 0; hour <= 24; hour++) {
      final y =
          allDayShelfHeight +
          timelineScrollPadding +
          hour * calendarWeekPxPerHour -
          scrollOffset;
      if (y < 0 || y > size.height) continue;

      final label = hourLabelBuilder(hour);
      final painter = _hourLabelLayout(label, labelColor, stroke: false);
      final halo = _hourLabelLayout(label, labelHaloColor, stroke: true);

      final labelY = y - painter.height / 2;
      final labelRight = labelLeft + painter.width;

      canvas.drawLine(Offset(0, y), Offset(leftLineWidth, y), linePaint);
      canvas.drawLine(
        Offset(labelRight + labelGap, y),
        Offset(size.width, y),
        linePaint,
      );
      // The cached layouts are opaque; a fading grid fades halo and label
      // together as one layer.
      final fading = lineOpacity < 1;
      if (fading) {
        canvas.saveLayer(
          Rect.fromLTWH(
            labelLeft - 2,
            labelY - 2,
            painter.width + 4,
            painter.height + 4,
          ),
          Paint()..color = Color.fromRGBO(0, 0, 0, lineOpacity),
        );
      }
      halo.paint(canvas, Offset(labelLeft, labelY));
      painter.paint(canvas, Offset(labelLeft, labelY));
      if (fading) canvas.restore();
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(CalendarWeekTimeGridPainter old) =>
      old.scrollOffset != scrollOffset ||
      old.allDayShelfHeight != allDayShelfHeight ||
      old.borderedClipRects != borderedClipRects ||
      old.borderRadius != borderRadius ||
      old.lineColor != lineColor ||
      old.labelHaloColor != labelHaloColor ||
      old.lineOpacity != lineOpacity ||
      old.timelineScrollPadding != timelineScrollPadding;
}
