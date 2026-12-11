import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:voyager/core/theme/app_fonts.dart';
import 'package:voyager/core/theme/palette_color.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/domain/models/calendar_models.dart';
import 'package:voyager/domain/models/todo_models.dart';
import 'package:voyager/domain/services/calendar_recurrence.dart';
import 'package:voyager/domain/services/recurrence_engine.dart';
import 'package:voyager/features/calendar/calendar_day_grid.dart';

/// A calendar-visible todo task with list color resolved for rendering.
class CalendarTodoMarker {
  const CalendarTodoMarker({
    required this.taskId,
    required this.listId,
    required this.colorValue,
    required this.dueDate,
    required this.sortKey,
    this.title,
    this.hasNotes = false,
    this.completedSubtaskCount = 0,
    this.totalSubtaskCount = 0,
    this.completed = false,
  });

  final String taskId;
  final String listId;
  final int colorValue;
  final DateTime dueDate;
  final DateTime sortKey;
  final String? title;
  final bool hasNotes;
  final int completedSubtaskCount;
  final int totalSubtaskCount;
  final bool completed;
}

const calendarTodoIconSize = 12.0;

/// Horizontal offset between overlapping todo icons (newer icons shift left).
const calendarTodoIconOverlapStep = 5.0;

const calendarMaxTodoIconsPerDay = 8;

/// Fixed visual height for todo bars in the week timeline.
const calendarWeekTaskBarHeight = 18.0;

/// Week timeline scale — one hour in pixels.
const calendarWeekPxPerHour = 60.0;

/// Minimum pinned all-day shelf height in the week timeline.
const calendarWeekAllDayShelfHeight = 22.0;

/// Height of one all-day event row in the pinned shelf.
const calendarWeekAllDayEventRowHeight = 22.0;

/// Extra inset below weekday labels before bordered day columns begin.
const calendarWeekDayColumnTopInset = 6.0;

/// Inset above the panel bottom before bordered day columns end.
const calendarWeekDayColumnBottomInset = 8.0;

/// Left time-label gutter width in the week timeline.
const calendarWeekTimeGutterWidth = 52.0;

/// Horizontal inset for the week grid — matches month-view [MonthTitleHeader.cardPadding].
const calendarWeekHorizontalPadding = 8.0;

/// Gap below weekday labels in the week timeline.
const calendarWeekHeaderGap = 8.0;

/// Padding above weekday labels — sized with [calendarWeekHeaderGap] + inset for vertical balance.
const calendarWeekHeaderTopPadding = 14.0;

/// Weekday label font size in the week timeline (smaller than month view).
const calendarWeekWeekdayFontSize = 11.0;

/// Font size for the pinned "MMM d" date row below week day columns.
const calendarWeekDayDateLabelFontSize = 11.0;

/// Gap between bordered day columns and the date label row.
const calendarWeekDayDateLabelGap = 4.0;

/// Top/bottom padding inside the scrollable timeline so hour labels are not clipped.
const calendarWeekTimelineScrollPadding = 24.0;

/// Total scrollable timeline height for a 24-hour day.
const calendarWeekTimelineHeight = calendarWeekPxPerHour * 24.0;

/// Scroll content height including top/bottom label padding.
double calendarWeekTimelineScrollContentHeight() =>
    calendarWeekTimelineHeight + calendarWeekTimelineScrollPadding * 2;

/// Default scroll offset for the week timeline — 7:30 AM in the timed grid.
double calendarWeekDefaultScrollOffset() {
  return calendarWeekTimelineScrollPadding + 7.5 * calendarWeekPxPerHour;
}

bool calendarWeekAllDayShelfEvent(CalendarEvent event) {
  return event.isFullDay ||
      DateUtils.dateOnly(event.start.toLocal()) !=
          DateUtils.dateOnly(event.end.toLocal());
}

List<CalendarEvent> calendarWeekAllDayShelfEventsFor({
  required List<CalendarEvent> events,
  required List<DateTime> weekDays,
}) {
  return events
      .where(
        (e) =>
            calendarWeekAllDayShelfEvent(e) &&
            weekDays.any((day) => calendarEventOnDay(e, day)),
      )
      .toList();
}

/// Assigns consistent row indices across the week for overlapping shelf events.
List<List<CalendarEvent?>> calendarPackWeekAllDayShelf({
  required List<CalendarEvent> events,
  required List<DateTime> weekDays,
}) {
  return calendarPackWeekEvents(
    weekDays,
    calendarWeekAllDayShelfEventsFor(events: events, weekDays: weekDays),
  );
}

/// Most rows the pinned all-day shelf grows to. A busier day shows the first
/// rows and a "+N more" in the last, as a month cell does, so the timeline
/// below keeps its height for the whole week.
const calendarWeekAllDayShelfMaxRows = 3;

int calendarWeekAllDayShelfRowCount(List<List<CalendarEvent?>> packedColumns) {
  var maxRows = 0;
  for (final column in packedColumns) {
    if (column.length > maxRows) maxRows = column.length;
  }
  return maxRows.clamp(0, calendarWeekAllDayShelfMaxRows);
}

/// Whether one shelf column has more rows than the shelf shows, so its last
/// row is a "+N more" instead of an event.
bool calendarWeekAllDayShelfFolds(List<CalendarEvent?> column, int rowCount) =>
    rowCount > 0 && column.skip(rowCount).any((e) => e != null);

/// Whether row [row] of shelf column [c] is folded into "+N more". False for
/// a column outside the week, so callers can ask about either neighbour.
bool calendarWeekAllDayShelfRowFolded(
  List<List<CalendarEvent?>> packed,
  int rowCount,
  int c,
  int row,
) =>
    c >= 0 &&
    c < packed.length &&
    row == rowCount - 1 &&
    calendarWeekAllDayShelfFolds(packed[c], rowCount);

/// The events one shelf column folds into its "+N more" row: everything from
/// the last row down. Empty when the column fits.
List<CalendarEvent> calendarWeekAllDayShelfOverflow(
  List<CalendarEvent?> column,
  int rowCount,
) {
  if (!calendarWeekAllDayShelfFolds(column, rowCount)) return const [];
  return column.skip(rowCount - 1).whereType<CalendarEvent>().toList();
}

/// Pinned all-day shelf height for [rowCount] rows (see
/// [calendarWeekAllDayShelfRowCount]).
double calendarWeekAllDayShelfHeightForRows(int rowCount) => rowCount == 0
    ? calendarWeekAllDayShelfHeight
    : rowCount * calendarWeekAllDayEventRowHeight;

/// Pinned all-day shelf height for the visible week, up to
/// [calendarWeekAllDayShelfMaxRows] rows.
double calendarWeekAllDayShelfHeightFor({
  required List<CalendarEvent> events,
  required List<DateTime> weekDays,
}) {
  final packed = calendarPackWeekAllDayShelf(
    events: events,
    weekDays: weekDays,
  );
  return calendarWeekAllDayShelfHeightForRows(
    calendarWeekAllDayShelfRowCount(packed),
  );
}

/// Last attached offset, or [lastKnownOffset] when detached or multiply attached.
double calendarWeekEffectiveScrollOffset(
  ScrollController controller,
  double lastKnownOffset,
) {
  if (!controller.hasClients || controller.positions.length != 1) {
    return lastKnownOffset;
  }
  return controller.offset;
}

/// Visual progress for todo icons during year↔month morph (0 = hidden, 1 = full).
double calendarMorphTodoIconProgress({
  required bool morphReverse,
  required double styleT,
}) {
  final t = styleT.clamp(0.0, 1.0);
  if (morphReverse) {
    return Curves.easeOut.transform(t);
  }
  return Curves.easeIn.transform(t);
}

List<CalendarTodoMarker> buildCalendarTodoMarkers(
  Iterable<TodoTask> tasks,
  Map<String, int?> listColors, {
  required int fallbackColorValue,
  bool hideCompleted = false,
}) {
  final taskList = tasks.toList();
  final subtasksByParent = <String, List<TodoTask>>{};
  for (final task in taskList) {
    final parentId = task.parentTaskId;
    if (parentId != null) {
      subtasksByParent.putIfAbsent(parentId, () => []).add(task);
    }
  }

  final markers = <CalendarTodoMarker>[];
  for (final task in taskList) {
    // A completed task stays on the grid in its completed style, where it can
    // be unticked (BUG-080), unless the user hides completed tasks.
    if (task.isSubtask || task.dueDate == null) continue;
    if (hideCompleted && task.completed) continue;
    final subs = subtasksByParent[task.id] ?? const <TodoTask>[];
    markers.add(
      CalendarTodoMarker(
        taskId: task.id,
        listId: task.listId,
        colorValue: listColors[task.listId] ?? fallbackColorValue,
        dueDate: task.dueDate!,
        sortKey: task.dueDateSetAt ?? task.createdAt,
        title: task.title,
        hasNotes: task.notes != null && task.notes!.trim().isNotEmpty,
        completedSubtaskCount: subs.where((s) => s.completed).length,
        totalSubtaskCount: subs.length,
        completed: task.completed,
      ),
    );
  }
  return markers;
}

bool calendarTodoOnDay(CalendarTodoMarker marker, DateTime day) {
  final due = marker.dueDate.toLocal();
  return due.year == day.year && due.month == day.month && due.day == day.day;
}

List<CalendarTodoMarker> calendarTodoMarkersForDay(
  Iterable<CalendarTodoMarker> markers,
  DateTime day,
) {
  return markers.where((marker) => calendarTodoOnDay(marker, day)).toList()
    ..sort((a, b) => a.dueDate.compareTo(b.dueDate));
}

/// Overlapping check-fat icons for month/week day cells (bottom-right).
class CalendarDayTodoIcons extends StatelessWidget {
  const CalendarDayTodoIcons({
    super.key,
    required this.markers,
    this.iconSize = calendarTodoIconSize,
    this.maxIcons = calendarMaxTodoIconsPerDay,
    this.overlapStep = calendarTodoIconOverlapStep,
  });

  final List<CalendarTodoMarker> markers;
  final double iconSize;
  final int maxIcons;
  final double overlapStep;

  @override
  Widget build(BuildContext context) {
    if (markers.isEmpty) return const SizedBox.shrink();

    // Open tasks take the few icon slots first: a morning of completed tasks
    // mustn't hide the one still to do.
    final visible = [
      ...markers.where((m) => !m.completed),
      ...markers.where((m) => m.completed),
    ].take(maxIcons).toList();
    final count = visible.length;
    final width = iconSize + (count - 1) * overlapStep;

    return SizedBox(
      width: width,
      height: iconSize,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (var i = 0; i < count; i++)
            Positioned(
              right: (count - 1 - i) * overlapStep,
              bottom: 0,
              child: Icon(
                PhosphorIconsFill.checkFat,
                size: iconSize,
                color: paletteColor(
                  visible[i].colorValue,
                  context,
                ).withValues(alpha: visible[i].completed ? 0.4 : 1.0),
              ),
            ),
        ],
      ),
    );
  }
}

/// Thin todo row for month cells and week timeline bars.
class CalendarDayTodoBar extends StatelessWidget {
  const CalendarDayTodoBar({
    super.key,
    required this.marker,
    required this.fontSize,
    this.height,
    this.compact = false,
  });

  final CalendarTodoMarker marker;
  final double fontSize;
  final double? height;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final barHeight = height ?? (compact ? fontSize + 2 : fontSize + 4);
    final color = paletteColor(marker.colorValue, context);
    return Container(
      height: barHeight,
      padding: EdgeInsets.symmetric(horizontal: compact ? 2 : 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: marker.completed ? 0.25 : 0.55),
        borderRadius: BorderRadius.circular(calendarEventCornerRadius),
        border: Border.all(
          color: color.withValues(alpha: marker.completed ? 0.5 : 0.85),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final iconSize = fontSize.clamp(8, 14).toDouble();
          if (width < iconSize) {
            return const SizedBox.shrink();
          }

          final showText = width >= iconSize + (compact ? 4 : 8);
          final showMeta = !compact && width >= iconSize + 48;

          return Row(
            children: [
              Icon(PhosphorIconsFill.checkFat, size: iconSize, color: color),
              if (showText) ...[
                SizedBox(width: compact ? 2 : 4),
                Expanded(
                  child: Text(
                    marker.title ?? 'Task',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppFonts.style(
                      fontSize: fontSize,
                      height: 1,
                      decoration: marker.completed
                          ? TextDecoration.lineThrough
                          : null,
                    ),
                  ),
                ),
              ],
              if (showMeta && marker.hasNotes) ...[
                const SizedBox(width: 4),
                Icon(
                  PhosphorIconsFill.note,
                  size: fontSize.clamp(8, 12),
                  color: color,
                ),
              ],
              if (showMeta && marker.totalSubtaskCount > 0) ...[
                const SizedBox(width: 4),
                Text(
                  '${marker.completedSubtaskCount} | ${marker.totalSubtaskCount}',
                  style: AppFonts.style(fontSize: fontSize - 1, height: 1),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// Day-view row for a single due todo.
class CalendarDayTodoTile extends StatelessWidget {
  const CalendarDayTodoTile({super.key, required this.marker});

  final CalendarTodoMarker marker;

  @override
  Widget build(BuildContext context) {
    return CalendarDayTodoBar(marker: marker, fontSize: 12, compact: true);
  }
}

/// Week-timeline task bar with metadata.
class CalendarWeekTaskBar extends StatelessWidget {
  const CalendarWeekTaskBar({
    super.key,
    required this.marker,
    required this.onTap,
  });

  final CalendarTodoMarker marker;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = paletteColor(marker.colorValue, context).withAlpha(255);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(4),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final height = constraints.maxHeight;
            final decoration = BoxDecoration(
              color: color.withValues(alpha: marker.completed ? 0.5 : 1.0),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: color),
            );

            if (width < 18) {
              return DecoratedBox(
                decoration: decoration,
                child: const SizedBox.expand(),
              );
            }

            final compact = width < 40 || height < 22;
            final showMeta = width >= 72 && height >= 22;
            final hPad = compact ? 2.0 : 4.0;
            final iconSize = compact ? 8.0 : 10.0;
            final gap = compact ? 2.0 : 4.0;
            final showText = width >= iconSize + gap + 8;
            final contentColor = onColorLabel(color);

            return Container(
              padding: EdgeInsets.symmetric(horizontal: hPad),
              decoration: decoration,
              child: Row(
                children: [
                  Icon(
                    PhosphorIconsFill.checkFat,
                    size: iconSize,
                    color: contentColor,
                  ),
                  if (showText) ...[
                    SizedBox(width: gap),
                    Expanded(
                      child: Text(
                        marker.title ?? 'Task',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppFonts.style(
                          fontSize: compact ? 9 : 10,
                          fontWeight: FontWeight.w500,
                          height: 1.0,
                          color: contentColor,
                          decoration: marker.completed
                              ? TextDecoration.lineThrough
                              : null,
                        ),
                      ),
                    ),
                  ],
                  if (showMeta && marker.hasNotes) ...[
                    const SizedBox(width: 4),
                    Icon(PhosphorIconsFill.note, size: 11, color: contentColor),
                  ],
                  if (showMeta && marker.totalSubtaskCount > 0) ...[
                    const SizedBox(width: 4),
                    Text(
                      '${marker.completedSubtaskCount} | ${marker.totalSubtaskCount}',
                      style: AppFonts.style(
                        fontSize: 10,
                        height: 1,
                        color: contentColor,
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Whether [CalendarWeekEventBlock]'s segment on [day] runs on into the
/// neighbouring column on its left and right — square-capped, and stretched
/// across the gap between columns.
(bool left, bool right) calendarWeekEventBridges(
  CalendarEvent event, {
  DateTime? day,
  bool isFirstColumn = false,
  bool isLastColumn = false,
}) {
  if (day == null) return (false, false);
  // The caps belong to the *occurrence* covering [day], not to the series
  // anchor. Comparing against the anchor leaves every occurrence of a
  // repeating multi-day event past the first bridged at both ends — and
  // since showText is `!bridgeLeft`, its title then never appears at all.
  final occurrenceStart = calendarOccurrenceStartOn(event, day);
  if (occurrenceStart == null) return (false, false);
  // epochDay, not difference().inDays: the latter is a day short across a
  // fall-back transition, which can flatten a real multi-day event.
  final span =
      epochDay(DateUtils.dateOnly(event.end.toLocal())) -
      epochDay(DateUtils.dateOnly(event.start.toLocal()));
  if (span <= 0) return (false, false);
  final currentDay = DateUtils.dateOnly(day);
  final isStart = currentDay == occurrenceStart;
  final isEnd = currentDay == addDays(occurrenceStart, span);
  return (!isStart && !isFirstColumn, !isEnd && !isLastColumn);
}

/// Week-timeline event block.
class CalendarWeekEventBlock extends StatelessWidget {
  const CalendarWeekEventBlock({
    super.key,
    required this.event,
    this.day,
    this.margin = 0,
    this.isFirstColumn = false,
    this.isLastColumn = false,
    required this.onTap,
    this.highlighted = false,
  });

  final CalendarEvent event;
  final DateTime? day;
  final double margin;
  final bool isFirstColumn;
  final bool isLastColumn;
  final VoidCallback onTap;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final color = paletteColor(event.colorValue, context).withAlpha(255);
    final done = calendarEventDoneOn(event, day ?? event.start);

    final (bridgeLeft, bridgeRight) = calendarWeekEventBridges(
      event,
      day: day,
      isFirstColumn: isFirstColumn,
      isLastColumn: isLastColumn,
    );

    const radius = calendarEventCornerRadius;
    final leftRadius = bridgeLeft ? 0.0 : radius;
    final rightRadius = bridgeRight ? 0.0 : radius;

    return LayoutBuilder(
      builder: (context, constraints) {
        final overlap = 2.0;
        final extraLeft = bridgeLeft ? margin + overlap : 0.0;
        final extraRight = bridgeRight ? margin + overlap : 0.0;
        final totalWidth = constraints.maxWidth + extraLeft + extraRight;
        // Show the title at the event's start day, and also at the first
        // visible column when the event continues from the previous week.
        // bridgeLeft is false whenever this column has a rounded left cap,
        // which is exactly the set of columns where the title should appear.
        final showText = !bridgeLeft && totalWidth >= 12;

        final borderRadius = BorderRadius.only(
          topLeft: Radius.circular(leftRadius),
          topRight: Radius.circular(rightRadius),
          bottomLeft: Radius.circular(leftRadius),
          bottomRight: Radius.circular(rightRadius),
        );

        return OverflowBox(
          maxWidth: totalWidth,
          minWidth: totalWidth,
          alignment: bridgeLeft && bridgeRight
              ? Alignment.center
              : bridgeLeft
              ? Alignment.centerRight
              : bridgeRight
              ? Alignment.centerLeft
              : Alignment.center,
          child: CalendarInteractiveEventTap(
            eventColor: color,
            borderRadius: borderRadius,
            highlighted: highlighted,
            onTap: onTap,
            eventId: calendarEventTapKey(event, day),
            isSegmentStart: !bridgeLeft,
            isSegmentEnd: !bridgeRight,
            // DecoratedBox, not Container.decoration: a done event's outline
            // would otherwise inset the title by its width.
            child: DecoratedBox(
              decoration: calendarEventFillDecoration(
                color,
                alpha: calendarEventBarFillAlpha,
                borderRadius: borderRadius,
                hollow: done,
              ),
              child: Container(
                width: totalWidth,
                height: constraints.maxHeight,
                padding: EdgeInsets.symmetric(
                  horizontal: totalWidth < 24
                      ? 2
                      : calendarEventTitleInset(context, 6),
                  vertical: 4,
                ),
                child: showText
                    ? Text(
                        event.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: calendarEventTitleSize(context, 10),
                          color: calendarEventLabelColor(color, hollow: done),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          ),
        );
      },
    );
  }
}
