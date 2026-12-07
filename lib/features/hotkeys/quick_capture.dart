import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:voyager/core/platform/app_data_directory.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:voyager/features/calendar/calendar_event_panel.dart';
import 'package:voyager/features/finance/finance_transaction_modal.dart';
import 'package:voyager/features/notifications/scheduled_reminders_section.dart';

/// What a global hotkey captures.
enum QuickCaptureKind {
  todo('/todo'),
  journal('/journal'),
  finance('/finance'),
  reminder(null),
  calendar('/calendar'),

  /// A quick reminder in the Inbox: a note with no due date.
  note(null);

  const QuickCaptureKind(this.path);

  /// The shell page the in-app path navigates to, or null for a capture no
  /// page owns — the reminder editor opens over whatever page is showing,
  /// and a note goes in the Inbox, which opens over it too.
  final String? path;
}

/// The quick-add bar's unsaved state. Session memory only: nothing here is
/// written anywhere until Enter creates the task.
class TodoCaptureDraft {
  const TodoCaptureDraft({
    this.title = '',
    this.dueDate,
    this.dueHasTime = false,
    this.listId,
    this.listIdBasis,
  });

  final String title;

  /// The picked local date and time, or local midnight for a date alone.
  final DateTime? dueDate;

  /// See [TodoTask.dueHasTime].
  final bool dueHasTime;

  /// A list picked in the bar, or null for the last-touched list.
  final String? listId;

  /// The last-touched list at the moment [listId] was picked. A pick only
  /// stands until the user touches a list somewhere else.
  final String? listIdBasis;

  TodoCaptureDraft copyWith({
    String? title,
    DateTime? dueDate,
    bool? dueHasTime,
    bool clearDueDate = false,
  }) {
    return TodoCaptureDraft(
      title: title ?? this.title,
      dueDate: clearDueDate ? null : (dueDate ?? this.dueDate),
      dueHasTime: clearDueDate ? false : (dueHasTime ?? this.dueHasTime),
      listId: listId,
      listIdBasis: listIdBasis,
    );
  }
}

final todoCaptureDraftProvider = StateProvider<TodoCaptureDraft>(
  (_) => const TodoCaptureDraft(),
);

/// The calendar the calendar page has open, or null on its all-view and before
/// it has restored its saved view. The calendar floater files a new event where
/// the page would, so the two agree on a draft's calendar.
final calendarPageSelectionProvider = StateProvider<String?>((_) => null);

/// The transaction form's unsaved fields, kept across dismissals until a save
/// clears them. Session memory only.
final financeCaptureDraftProvider = StateProvider<FinanceTransactionDraft?>(
  (_) => null,
);

/// Stores a transaction draft handed back by a closing form. Deferred: the
/// form hands it over from `dispose`, mid tree teardown.
void storeFinanceCaptureDraft(
  ProviderContainer container,
  FinanceTransactionDraft? draft,
) {
  scheduleMicrotask(
    () => container.read(financeCaptureDraftProvider.notifier).state = draft,
  );
}

/// Where [saveFinanceCaptureDraftFile] keeps the draft. Tests point it at a
/// temporary directory.
@visibleForTesting
Future<Directory> Function() financeCaptureDraftDirectory = appDataDirectory;

const _financeDraftFileName = 'finance_capture_draft.json';

Future<File> _financeDraftFile() async => File(
  p.join((await financeCaptureDraftDirectory()).path, _financeDraftFileName),
);

/// Writes [draft] to disk, or deletes the file when there is none. Android
/// can end a backgrounded app's process at any time, and with it the draft,
/// which is otherwise held in memory only (BUG-653).
Future<void> saveFinanceCaptureDraftFile(FinanceTransactionDraft? draft) async {
  try {
    final file = await _financeDraftFile();
    if (draft == null) {
      if (await file.exists()) await file.delete();
      return;
    }
    await file.writeAsString(jsonEncode(draft.toJson()), flush: true);
  } catch (error) {
    debugPrint('Finance draft could not be saved: $error');
  }
}

/// The draft [saveFinanceCaptureDraftFile] last wrote, or null.
Future<FinanceTransactionDraft?> loadFinanceCaptureDraftFile() async {
  try {
    final file = await _financeDraftFile();
    if (!await file.exists()) return null;
    return FinanceTransactionDraft.fromJson(
      Map<String, dynamic>.from(jsonDecode(await file.readAsString()) as Map),
    );
  } catch (error) {
    debugPrint('Finance draft could not be read: $error');
    return null;
  }
}

/// The new-reminder editor's unsaved fields, shared by the Inbox's dialog and
/// the hotkey floater until a save clears them. Session memory only.
final scheduledReminderDraftProvider = StateProvider<ScheduledReminderDraft?>(
  (_) => null,
);

/// Stores a reminder draft handed back by a closing editor. Deferred: the
/// editor hands it over from `dispose`, mid tree teardown.
void storeScheduledReminderDraft(
  ProviderContainer container,
  ScheduledReminderDraft? draft,
) {
  scheduleMicrotask(
    () => container.read(scheduledReminderDraftProvider.notifier).state = draft,
  );
}

/// The quick note's unsaved text, shared by the hotkey floater and the
/// Inbox's quick-reminder field until one of them adds it. Session memory
/// only.
final noteCaptureDraftProvider = StateProvider<String>((_) => '');

/// The new-event panel's unsaved fields, kept across the calendar floater's
/// dismissals until a save clears them, and taken up by the calendar page's
/// in-app path. Session memory only.
final calendarCaptureDraftProvider = StateProvider<CalendarEventDraft?>(
  (_) => null,
);

/// Stores a new-event draft handed back by a closing panel. Deferred: the
/// panel hands it over from `dispose`, mid tree teardown.
void storeCalendarCaptureDraft(
  ProviderContainer container,
  CalendarEventDraft? draft,
) {
  scheduleMicrotask(
    () => container.read(calendarCaptureDraftProvider.notifier).state = draft,
  );
}

/// A hotkey pressed while the main window was focused, for the page it names
/// to act on.
///
/// Deliberately not const and without `==`: pressing the same hotkey twice is
/// two requests, and the provider only notifies on a change.
class QuickCaptureRequest {
  QuickCaptureRequest(this.kind) : fromNotepad = false, handled = null;

  /// The journal notepad's app icon handing today's entry over to the app.
  /// Sent twice: [offscreen] first, while the app is still hidden behind the
  /// notepad, so the page has the entry in place before the window comes
  /// back; then again after the notepad's last save, for the page to take up
  /// that text and focus the body.
  QuickCaptureRequest.fromNotepad({required bool offscreen})
    : kind = QuickCaptureKind.journal,
      fromNotepad = true,
      handled = offscreen ? Completer<void>() : null;

  final QuickCaptureKind kind;

  final bool fromNotepad;

  /// For an offscreen notepad request, completed once the page has acted on
  /// it. Null on every other request.
  final Completer<void>? handled;
}

final quickCaptureRequestProvider = StateProvider<QuickCaptureRequest?>(
  (_) => null,
);
