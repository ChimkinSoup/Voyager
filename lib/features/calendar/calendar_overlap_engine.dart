import 'dart:math' show max;
import 'package:flutter/material.dart';

import 'package:voyager/domain/models/calendar_models.dart';
import 'package:voyager/domain/services/calendar_recurrence.dart';
import 'package:voyager/domain/services/recurrence_engine.dart';
import 'package:voyager/features/calendar/calendar_day_entries.dart';
import 'package:voyager/features/calendar/calendar_day_grid.dart';
import 'package:voyager/features/calendar/calendar_todo_markers.dart';

/// Layout slot for one item inside a day column (fractions are 0–1 of column width).
class CalendarOverlapSlot {
  const CalendarOverlapSlot({
    required this.left,
    required this.width,
    required this.top,
    required this.height,
    required this.entry,
    this.overflow = const [],
  });

  final double left;
  final double width;
  final double top;
  final double height;
  final CalendarDayEntry entry;

  /// The entries its overlap had no room for, listed behind a "+N" on this one.
  final List<CalendarDayEntry> overflow;
}

/// Narrowest an overlapping block gets: below this there is no title to read
/// and little to tap (BUG-604).
const calendarWeekMinOverlapWidth = 24.0;

class _OverlapItem {
  _OverlapItem({
    required this.entry,
    required this.startMinutes,
    required this.endMinutes,
    required this.index,
  });

  final CalendarDayEntry entry;
  final double startMinutes;
  final double endMinutes;
  final int index;

  int column = 0;
  int clusterColumns = 1;
  List<CalendarDayEntry> overflow = const [];

  double get minutes => endMinutes - startMinutes;
}

double _minutesFromMidnight(DateTime time) =>
    time.hour * 60.0 + time.minute + time.second / 60.0;

/// Minute-of-day the occurrence of [event] that covers [day] ends at.
///
/// [CalendarEvent.start]/[end] are the *anchor's* instants, so for a repeating
/// event they sit on some earlier day than [day]. Clamping them against [day]
/// directly collapses every later occurrence to a 30-minute stub at midnight
/// and inverts its interval, which then also stops it clustering with anything
/// it overlaps — so the occurrence is resolved onto [day] first.
double _eventEndMinutes(CalendarEvent event, DateTime day) {
  final occurrenceStart = calendarOccurrenceStartOn(event, day);
  if (occurrenceStart == null) {
    return _minutesFromMidnight(event.start.toLocal()) + 30;
  }
  final shift =
      epochDay(occurrenceStart) -
      epochDay(DateUtils.dateOnly(event.start.toLocal()));
  final localStart = addDaysKeepingTime(event.start, shift);
  final localEnd = addDaysKeepingTime(event.end, shift);
  final dayStart = DateTime(day.year, day.month, day.day);
  final dayEnd = addDays(dayStart, 1);

  final effectiveStart = localStart.isBefore(dayStart) ? dayStart : localStart;
  final effectiveEnd = localEnd.isAfter(dayEnd) ? dayEnd : localEnd;
  if (!effectiveEnd.isAfter(effectiveStart)) {
    return _minutesFromMidnight(effectiveStart) + 30;
  }
  return _minutesFromMidnight(effectiveEnd);
}

List<_OverlapItem> _overlapItemsForDay({
  required DateTime day,
  required List<CalendarEvent> events,
  required List<CalendarTodoMarker> todos,
  required double pxPerHour,
  required double taskBarHeight,
}) {
  final taskMinutes = taskBarHeight / pxPerHour * 60.0;
  final items = <_OverlapItem>[];
  var index = 0;

  for (final event in events) {
    if (!calendarEventOnDay(event, day) ||
        event.isFullDay ||
        DateUtils.dateOnly(event.start.toLocal()) !=
            DateUtils.dateOnly(event.end.toLocal()))
      continue;
    final start = event.start.toLocal();
    items.add(
      _OverlapItem(
        entry: CalendarDayEntry.timedEvent(event, day: day),
        startMinutes: _minutesFromMidnight(start),
        endMinutes: _eventEndMinutes(event, day),
        index: index++,
      ),
    );
  }

  for (final marker in todos) {
    if (!calendarTodoOnDay(marker, day)) continue;
    final start = marker.dueDate.toLocal();
    final startMinutes = _minutesFromMidnight(start);
    items.add(
      _OverlapItem(
        entry: CalendarDayEntry.todo(marker, day: day),
        startMinutes: startMinutes,
        endMinutes: startMinutes + taskMinutes,
        index: index++,
      ),
    );
  }

  items.sort((a, b) {
    final byStart = a.startMinutes.compareTo(b.startMinutes);
    if (byStart != 0) return byStart;
    return a.index.compareTo(b.index);
  });

  return items;
}

bool _itemsOverlap(_OverlapItem a, _OverlapItem b) =>
    a.startMinutes < b.endMinutes && b.startMinutes < a.endMinutes;

List<List<_OverlapItem>> _buildClusters(List<_OverlapItem> items) {
  final clusters = <List<_OverlapItem>>[];
  final assigned = List<bool>.filled(items.length, false);

  for (var i = 0; i < items.length; i++) {
    if (assigned[i]) continue;
    final cluster = <_OverlapItem>[items[i]];
    assigned[i] = true;
    var expanded = true;
    while (expanded) {
      expanded = false;
      for (var j = 0; j < items.length; j++) {
        if (assigned[j]) continue;
        final overlapsCluster = cluster.any((c) => _itemsOverlap(c, items[j]));
        if (overlapsCluster) {
          cluster.add(items[j]);
          assigned[j] = true;
          expanded = true;
        }
      }
    }
    clusters.add(cluster);
  }

  return clusters;
}

void _layoutCluster(List<_OverlapItem> cluster, int columnLimit) {
  cluster.sort((a, b) {
    final byStart = a.startMinutes.compareTo(b.startMinutes);
    if (byStart != 0) return byStart;
    return a.index.compareTo(b.index);
  });

  final columnEnds = <double>[];
  var maxColumns = 0;

  for (final item in cluster) {
    var assigned = -1;
    for (var col = 0; col < columnEnds.length; col++) {
      if (columnEnds[col] <= item.startMinutes) {
        assigned = col;
        break;
      }
    }
    if (assigned == -1) {
      assigned = columnEnds.length;
      columnEnds.add(item.endMinutes);
    } else {
      columnEnds[assigned] = item.endMinutes;
    }
    item.column = assigned;
    maxColumns = max(maxColumns, assigned + 1);
  }

  for (final item in cluster) {
    item.clusterColumns = maxColumns.clamp(1, columnLimit);
  }
  if (maxColumns <= columnLimit) return;
  // Each on a block of the last column it overlaps, so its "+N" is beside
  // it: the longest, where the "+N" at its foot is furthest from a title.
  // There is always one: a later column is only opened while every earlier
  // one is still running.
  final last = [
    for (final item in cluster)
      if (item.column == columnLimit - 1) item,
  ];
  for (final item in cluster) {
    if (item.column < columnLimit) continue;
    final host = last
        .where((block) => _itemsOverlap(block, item))
        .reduce((a, b) => b.minutes > a.minutes ? b : a);
    host.overflow = [...host.overflow, item.entry];
  }
}

/// Assigns side-by-side columns for overlapping timed events and tasks, as
/// many as [columnWidth] has room for.
List<CalendarOverlapSlot> layoutDayColumn({
  required DateTime day,
  required List<CalendarEvent> events,
  required List<CalendarTodoMarker> todos,
  required double pxPerHour,
  required double taskBarHeight,
  double columnWidth = double.maxFinite,
}) {
  final items = _overlapItemsForDay(
    day: day,
    events: events,
    todos: todos,
    pxPerHour: pxPerHour,
    taskBarHeight: taskBarHeight,
  );
  if (items.isEmpty) return const [];

  for (final cluster in _buildClusters(items)) {
    _layoutCluster(cluster, max(1, columnWidth ~/ calendarWeekMinOverlapWidth));
  }

  return [
    for (final item in items)
      if (item.column < item.clusterColumns)
        CalendarOverlapSlot(
          left: item.column / item.clusterColumns,
          width: 1 / item.clusterColumns,
          top: item.startMinutes / 60.0 * pxPerHour,
          height: item.entry.isTodo
              ? taskBarHeight
              : max(
                  taskBarHeight,
                  (item.endMinutes - item.startMinutes) / 60.0 * pxPerHour,
                ),
          entry: item.entry,
          overflow: item.overflow,
        ),
  ];
}
