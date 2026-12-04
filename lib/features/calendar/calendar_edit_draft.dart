import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:voyager/core/platform/app_data_directory.dart';
import 'package:voyager/domain/models/recurrence_rule.dart';

/// Unsaved edits to an existing event, kept on disk while the app is hidden
/// on Android: the process can be killed before it comes back, and the event
/// panel only holds them in memory (BUG-623). Reopening the same occurrence
/// fills the panel with them again, still unsaved.
@immutable
class CalendarEditDraft {
  const CalendarEditDraft({
    required this.eventId,
    required this.occurrenceStart,
    required this.baseUpdatedAt,
    required this.title,
    required this.notes,
    required this.isFullDay,
    required this.start,
    required this.end,
    required this.colorValue,
    required this.recurrence,
    required this.calendarId,
    required this.reminderOffset,
  });

  final String eventId;

  /// The start of the occurrence the panel showed: a repeating event's draft
  /// belongs to that one.
  final DateTime occurrenceStart;

  /// The event's `updatedAt` when it was opened. A save since (on this device
  /// or another) makes the draft stale.
  final DateTime baseUpdatedAt;

  final String title;
  final String notes;
  final bool isFullDay;
  final DateTime start;
  final DateTime end;
  final int colorValue;
  final RecurrenceRule recurrence;
  final String calendarId;
  final int? reminderOffset;

  Map<String, Object?> toJson() => {
    'eventId': eventId,
    'occurrenceStart': occurrenceStart.toUtc().toIso8601String(),
    'baseUpdatedAt': baseUpdatedAt.toUtc().toIso8601String(),
    'title': title,
    'notes': notes,
    'isFullDay': isFullDay,
    'start': start.toUtc().toIso8601String(),
    'end': end.toUtc().toIso8601String(),
    'colorValue': colorValue,
    'recurrence': recurrence.toStorage(),
    'calendarId': calendarId,
    'reminderOffset': reminderOffset,
  };

  static CalendarEditDraft fromJson(Map<String, Object?> json) =>
      CalendarEditDraft(
        eventId: json['eventId']! as String,
        occurrenceStart: DateTime.parse(json['occurrenceStart']! as String),
        baseUpdatedAt: DateTime.parse(json['baseUpdatedAt']! as String),
        title: json['title']! as String,
        notes: json['notes']! as String,
        isFullDay: json['isFullDay']! as bool,
        start: DateTime.parse(json['start']! as String).toLocal(),
        end: DateTime.parse(json['end']! as String).toLocal(),
        colorValue: json['colorValue']! as int,
        recurrence: RecurrenceRule.parse(json['recurrence'] as String?),
        calendarId: json['calendarId']! as String,
        reminderOffset: json['reminderOffset'] as int?,
      );
}

/// Where the draft is kept, resolved by [loadCalendarEditDraft]. Overridden
/// in tests.
final calendarEditDraftFileProvider = FutureProvider<File>(
  (ref) async =>
      File(p.join((await appSupportRoot()).path, 'calendar_edit_draft.json')),
);

/// The draft as last written, read from disk once by
/// [loadCalendarEditDraft]. One at a time: only one event panel is open.
final calendarEditDraftProvider = StateProvider<CalendarEditDraft?>(
  (ref) => null,
);

/// Reads a draft a killed process left behind, unless one is already held.
Future<void> loadCalendarEditDraft(ProviderContainer container) async {
  CalendarEditDraft? draft;
  try {
    final file = await container.read(calendarEditDraftFileProvider.future);
    if (!await file.exists()) return;
    draft = CalendarEditDraft.fromJson(
      jsonDecode(await file.readAsString()) as Map<String, Object?>,
    );
  } on Object catch (e) {
    // No data directory, or a write cut off by the kill: nothing to restore.
    debugPrint('calendar edit draft: $e');
    return;
  }
  final held = container.read(calendarEditDraftProvider.notifier);
  held.state ??= draft;
}

/// Holds [draft] (null clears it) and writes it through to disk.
///
/// Synchronously: the file is small, and the write has to be done before
/// Android can kill the hidden app.
void storeCalendarEditDraft(
  ProviderContainer container,
  CalendarEditDraft? draft,
) {
  container.read(calendarEditDraftProvider.notifier).state = draft;
  final file = container.read(calendarEditDraftFileProvider).valueOrNull;
  if (file == null) return;
  try {
    if (draft == null) {
      if (file.existsSync()) file.deleteSync();
    } else {
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(jsonEncode(draft.toJson()), flush: true);
    }
  } on FileSystemException catch (e) {
    debugPrint('calendar edit draft: $e');
  }
}
