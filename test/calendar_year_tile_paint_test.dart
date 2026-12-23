// The year view paints a tile's days in one go (BUG-797). The zoom's own cells
// are still widgets, so the two have to look the same where they hand over.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/core/theme/app_fonts.dart';
import 'package:voyager/domain/models/calendar_models.dart';
import 'package:voyager/domain/services/calendar_recurrence.dart';
import 'package:voyager/features/calendar/calendar_day_grid.dart';

void main() {
  // The real font: the test one's square digits wrap in a 12 px circle.
  setUpAll(
    () =>
        (FontLoader(AppFonts.family)..addFont(
              File(
                'assets/Iosevka-Thin/Iosevka-Aile-Light-01.ttf',
              ).readAsBytes().then(ByteData.sublistView),
            ))
            .load(),
  );
  final now = DateTime.now();
  final month = DateTime(now.year, now.month);
  CalendarEvent event(String id, int day, int color, {int days = 0}) =>
      CalendarEvent(
        id: id,
        createdAt: now,
        updatedAt: now,
        calendarId: 'c',
        title: id,
        start: DateTime(now.year, now.month, day),
        end: DateTime(now.year, now.month, day + days),
        isFullDay: true,
        colorValue: color,
      );
  final events = [
    event('a', 3, 0xFFE57373, days: 4),
    event('b', 4, 0xFF64B5F6),
    event('c', 4, 0xFF81C784),
    event('d', 4, 0xFFFFB74D),
    event('e', 28, 0xFFBA68C8, days: 9),
  ];

  Future<Uint8List> pixels(WidgetTester tester, Size size, Widget child) async {
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Material(
          child: Center(
            child: RepaintBoundary(
              key: key,
              child: SizedBox.fromSize(size: size, child: child),
            ),
          ),
        ),
      ),
    );
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    return (await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 4);
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      return data!.buffer.asUint8List();
    }))!;
  }

  for (final (name, size) in [
    ('a phone tile', const Size(96, 84)),
    ('a desktop tile', const Size(280, 170)),
  ]) {
    for (final accent in [null, const Color(0xFF8FB8E0)]) {
      testWidgets('$name matches the widget cells, accent $accent', (
        tester,
      ) async {
        final labels = CalendarYearDayLabels(
          ThemeData.dark().textTheme.bodyMedium!,
          TextScaler.noScaling,
          TextDirection.ltr,
        );
        addTearDown(labels.dispose);
        final cells = await pixels(
          tester,
          size,
          MonthDayGrid(
            month: month,
            events: events,
            indicators: const [],
            weekStartsMonday: true,
            style: MonthDayCellStyle.compact,
            accentColor: accent,
          ),
        );
        final painted = await pixels(
          tester,
          size,
          CalendarYearTileDays(
            month: month,
            events: normalizeCalendarEvents(events),
            weekStartsMonday: true,
            labels: labels,
            accentColor: accent,
          ),
        );
        expect(painted.length, cells.length);
        var off = 0;
        var drawn = 0;
        for (var i = 0; i < cells.length; i += 4) {
          if (cells[i + 3] > 0) drawn++;
          for (var c = 0; c < 4; c++) {
            if ((cells[i + c] - painted[i + c]).abs() > 40) {
              off++;
              break;
            }
          }
        }
        expect(drawn, greaterThan(500), reason: 'something was drawn');
        // Edges may round differently; nothing may be missing or moved.
        expect(off / drawn, lessThan(0.01));
      });
    }
  }
}
