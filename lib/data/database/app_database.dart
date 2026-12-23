import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:voyager/core/constants/calendar_constants.dart';
import 'package:voyager/core/constants/default_color_palette.dart';
import 'package:voyager/core/constants/hotkey_defaults.dart';
import 'package:voyager/core/constants/job_constants.dart';
import 'package:voyager/core/constants/workout_constants.dart';
import 'package:voyager/core/platform/app_data_directory.dart';
import 'package:voyager/core/utils/calendar_days.dart'
    show recordedInstant, storedCalendarDay;
import 'package:voyager/domain/jobs/job_queries.dart';
import 'package:voyager/domain/models/gaia_models.dart'
    show kGaiaDefaultUtilityModel;
import 'package:voyager/domain/models/job_models.dart' show jobCalendarDay;
import 'package:voyager/domain/models/journal_models.dart' show kDefaultMood;
import 'package:voyager/domain/models/leetcode_models.dart';
import 'package:voyager/domain/models/workout_models.dart'
    show kDefaultTargetReps, kDefaultTargetSets;
import 'package:voyager/domain/models/settings_models.dart'
    show JobExperienceSnippet, Snippet, defaultPetalColor;
import 'package:voyager/domain/models/calendar_models.dart'
    show CalendarDoneMark;
import 'package:voyager/domain/models/todo_models.dart'
    show TodoTask, legacyDueHasTime;
import 'package:voyager/domain/services/calendar_recurrence.dart'
    show decodeExceptionDates, encodeDoneMarks;
import 'package:voyager/domain/services/color_palette_codec.dart';
import 'package:voyager/domain/services/periodic_prompt_service.dart'
    show weeklyTrackerStorageAnchor;

part 'app_database.g.dart';

class JournalsTable extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  IntColumn get colorValue => integer().nullable()();
  BoolColumn get guidedJournaling =>
      boolean().withDefault(const Constant(false))();
  IntColumn get promptCycleDays => integer().withDefault(const Constant(7))();
  BoolColumn get showMood => boolean().withDefault(const Constant(true))();
  BoolColumn get showWeather => boolean().withDefault(const Constant(true))();
  BoolColumn get showQuotes => boolean().withDefault(const Constant(true))();
  BoolColumn get includeInAllView =>
      boolean().withDefault(const Constant(true))();

  /// An [OnThisDayCadence] name.
  TextColumn get onThisDayCadence =>
      text().withDefault(const Constant('off'))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Covers `lastQuoteUseByJournal`, which runs on the startup path.
@TableIndex.sql(kJournalQuoteUseIndexSql)
class JournalEntriesTable extends Table {
  TextColumn get id => text()();
  TextColumn get journalId => text()();
  TextColumn get title => text()();
  TextColumn get body => text()();
  TextColumn get richBodyJson => text().nullable()();
  DateTimeColumn get entryDate => dateTime()();

  /// The recording device's UTC offset at [entryDate]; see `recordedWallClock`.
  IntColumn get utcOffsetMinutes => integer().nullable()();
  DateTimeColumn get timestamp => dateTime().nullable()();
  TextColumn get tagsJson => text().withDefault(const Constant('[]'))();
  IntColumn get mood => integer().nullable()();
  TextColumn get quoteId => text().nullable()();
  TextColumn get customQuote => text().nullable()();
  TextColumn get weatherIcon => text().nullable()();
  TextColumn get guidedPrompt => text().nullable()();

  /// See [JournalEntry.origin].
  TextColumn get origin => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class DreamEntriesTable extends Table {
  TextColumn get id => text()();
  TextColumn get title => text()();
  TextColumn get body => text()();
  TextColumn get notes => text().nullable()();
  DateTimeColumn get entryDate => dateTime()();

  /// The recording device's UTC offset at [entryDate]; see `recordedWallClock`.
  IntColumn get utcOffsetMinutes => integer().nullable()();
  TextColumn get tagsJson => text().withDefault(const Constant('[]'))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class LeetCodeProblemsTable extends Table {
  TextColumn get id => text()();
  TextColumn get questionId => text().nullable()();
  TextColumn get questionFrontendId => text().nullable()();
  TextColumn get title => text()();
  TextColumn get titleSlug => text().nullable()();
  TextColumn get difficulty => text()();
  TextColumn get tagsJson => text().withDefault(const Constant('[]'))();

  /// Problem statement for the flashcard front. Nullable so existing rows
  /// stay null until the user edits or re-fetches from LeetCode.
  TextColumn get description => text().nullable()();

  /// JSON array of worked examples, one string each. Existing rows default to
  /// an empty array — "no examples" — until the user adds some by hand.
  TextColumn get examplesJson => text().withDefault(const Constant('[]'))();

  /// JSON array of solutions, one object each — the write-up (approach,
  /// complexity, explanation, code, notes) for every way the user has solved
  /// this problem. The source of truth for all of them.
  TextColumn get solutionsJson => text().withDefault(const Constant('[]'))();

  /// The single solution a problem could hold before this table learned about
  /// alternatives. Migration 77 folded these into [solutionsJson], which is
  /// what every read goes through now; writes keep mirroring solution 1 here
  /// so the columns stay truthful rather than frozen at their last value.
  TextColumn get algorithm => text().withDefault(const Constant(''))();
  TextColumn get timeComplexity => text().nullable()();
  TextColumn get spaceComplexity => text().nullable()();
  TextColumn get explanation => text().withDefault(const Constant(''))();
  TextColumn get codeLanguage => text().withDefault(const Constant('python'))();
  TextColumn get code => text().withDefault(const Constant(''))();
  TextColumn get notes => text().nullable()();
  DateTimeColumn get solvedAt => dateTime()();

  /// The solving device's UTC offset at [solvedAt]; see `recordedWallClock`.
  IntColumn get utcOffsetMinutes => integer().nullable()();

  /// SRS review state for the Review Deck, mirroring [StudyCardsTable]'s.
  /// `dueAt` is nullable rather than backfilled: a null reads as "due now",
  /// which is exactly right both for a freshly tracked problem and for every
  /// problem tracked before the deck learned to schedule.
  RealColumn get interval => real().withDefault(const Constant(0))();
  RealColumn get ease => real().withDefault(const Constant(2.5))();
  DateTimeColumn get dueAt => dateTime().nullable()();
  IntColumn get reviewCount => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// One graded pass over a problem in a Review Deck session — the per-day
/// history [LeetCodeProblemsTable.reviewCount] only ever held the total of.
/// See [LeetCodeReviewLog], and [StudyReviewLogTable], which this mirrors.
class LeetCodeReviewLogTable extends Table {
  TextColumn get id => text()();
  TextColumn get problemId => text()();
  TextColumn get grade => text()();
  DateTimeColumn get reviewedAt => dateTime()();

  /// Bumped only by a delete or a restore — the other columns never change
  /// once the row is written. See [LeetCodeReviewLog].
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class TodoListsTable extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  IntColumn get colorValue => integer().nullable()();

  /// Whether this list's tasks join the combined "All tasks" list. Excluding a
  /// list hides it from that view only; its tasks stay in search and on the
  /// calendar.
  BoolColumn get includeInAllView =>
      boolean().withDefault(const Constant(true))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

// The two ways this table is ever queried. Without them every listTasks() and
// listSubtasks() call is a full table scan — and listTasks() runs per list on
// several hot paths.
@TableIndex(name: 'idx_todo_tasks_list_id', columns: {#listId})
@TableIndex(name: 'idx_todo_tasks_parent_task_id', columns: {#parentTaskId})
class TodoTasksTable extends Table {
  TextColumn get id => text()();
  TextColumn get listId => text()();
  TextColumn get parentTaskId => text().nullable()();
  TextColumn get title => text()();
  TextColumn get notes => text().nullable()();
  DateTimeColumn get dueDate => dateTime().nullable()();

  /// See [TodoTask.dueHasTime].
  BoolColumn get dueHasTime => boolean().withDefault(const Constant(false))();
  BoolColumn get completed => boolean().withDefault(const Constant(false))();

  /// See [TodoTask.completedAt].
  DateTimeColumn get completedAt => dateTime().nullable()();

  /// The ticking device's UTC offset at [completedAt].
  IntColumn get completedUtcOffsetMinutes => integer().nullable()();
  BoolColumn get starred => boolean().withDefault(const Constant(false))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  DateTimeColumn get dueDateSetAt => dateTime().nullable()();

  /// Repeat pattern. See [RecurrenceRule.toStorage].
  TextColumn get recurrence => text().withDefault(const Constant('none'))();

  /// The due date the pattern is measured from, frozen when the repeat was set.
  ///
  /// Not just [dueDate]: rolling a "monthly on the 31st" task forward lands it
  /// on Feb 28, and re-anchoring there would drag every later occurrence to the
  /// 28th. Holding the original anchor is what lets March return to the 31st.
  DateTimeColumn get recurrenceAnchor => dateTime().nullable()();

  /// See [TodoTask.origin].
  TextColumn get origin => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// One tick of a task's checkbox. See [TodoTaskCompletion], and
/// [LeetCodeReviewLogTable], which this mirrors.
class TodoTaskCompletionsTable extends Table {
  TextColumn get id => text()();
  TextColumn get taskId => text()();
  DateTimeColumn get completedAt => dateTime()();

  /// The ticking device's UTC offset at [completedAt].
  IntColumn get utcOffsetMinutes => integer().nullable()();
  DateTimeColumn get dueDate => dateTime().nullable()();

  /// Bumped by an un-tick and by a re-tick of the same occurrence. See
  /// [TodoTaskCompletion].
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class CalendarsTable extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  IntColumn get colorValue => integer().nullable()();

  /// JSON array of the calendar ids drawn alongside this one. See
  /// [Calendar.overlayCalendarIds].
  TextColumn get overlayCalendarIds =>
      text().withDefault(const Constant('[]'))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class CalendarEventsTable extends Table {
  TextColumn get id => text()();
  TextColumn get calendarId =>
      text().withDefault(const Constant(legacyCalendarId))();
  TextColumn get title => text()();
  DateTimeColumn get start => dateTime()();
  DateTimeColumn get end => dateTime()();

  /// The setting device's UTC offset at [start]; see `recordedWallClock`.
  IntColumn get utcOffsetMinutes => integer().nullable()();
  BoolColumn get isFullDay => boolean().withDefault(const Constant(true))();
  IntColumn get colorValue =>
      integer().withDefault(const Constant(0xFF7C9EFF))();
  TextColumn get notes => text().withDefault(const Constant(''))();
  TextColumn get source => text().withDefault(const Constant('local'))();
  TextColumn get externalId => text().nullable()();
  TextColumn get recurrence => text().withDefault(const Constant('none'))();

  /// Inclusive last local date an occurrence may start on. Set when a series is
  /// truncated by "this and all future events".
  DateTimeColumn get recurrenceEndDate => dateTime().nullable()();

  /// Comma-separated `yyyy-MM-dd` occurrence starts this series skips, written
  /// by "this event only" deletes and edits.
  TextColumn get exceptionDates => text().withDefault(const Constant(''))();

  /// Set on a row that is one occurrence detached from a series: the id of the
  /// series it came from, and the occurrence start it stands in for.
  TextColumn get recurrenceParentId => text().nullable()();
  DateTimeColumn get recurrenceDate => dateTime().nullable()();

  /// Marked done as a whole — see [CalendarEvent.isDone].
  BoolColumn get isDone => boolean().withDefault(const Constant(false))();

  /// A series' done marks as JSON — see [encodeDoneMarks].
  TextColumn get doneMarks => text().withDefault(const Constant(''))();

  /// See [CalendarEvent.origin].
  TextColumn get origin => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class TrackersTable extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get type => text()();
  TextColumn get cadence => text()();
  IntColumn get colorValue =>
      integer().withDefault(const Constant(0xFF7C9EFF))();
  BoolColumn get showOnCalendar =>
      boolean().withDefault(const Constant(false))();
  IntColumn get integerCap => integer().nullable()();
  IntColumn get defaultInt => integer().withDefault(const Constant(0))();
  BoolColumn get defaultBool => boolean().withDefault(const Constant(false))();
  TextColumn get enumOptionsJson => text().withDefault(const Constant('[]'))();
  TextColumn get defaultEnumOption => text().nullable()();
  TextColumn get trackingStyle => text().nullable()();
  BoolColumn get fitAxisToData =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get starred => boolean().withDefault(const Constant(false))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class TrackerValuesTable extends Table {
  TextColumn get id => text()();
  TextColumn get trackerId => text()();
  DateTimeColumn get periodStart => dateTime()();
  RealColumn get intValue => real().nullable()();
  BoolColumn get boolValue => boolean().nullable()();
  TextColumn get enumValue => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// A counter tracker's changes: one device's net change on one day. See
/// `CounterAdjustment`.
@TableIndex(
  name: 'idx_counter_adjustments_tracker_day',
  columns: {#trackerId, #day},
)
class CounterAdjustmentsTable extends Table {
  TextColumn get id => text()();
  TextColumn get trackerId => text()();
  DateTimeColumn get day => dateTime()();
  TextColumn get deviceId => text()();
  IntColumn get delta => integer()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class TransactionsTable extends Table {
  TextColumn get id => text()();
  TextColumn get type => text()();
  IntColumn get amountCents => integer()();
  TextColumn get origin => text().nullable()();
  TextColumn get note => text().nullable()();
  TextColumn get tagsJson => text().withDefault(const Constant('[]'))();
  DateTimeColumn get occurredAt => dateTime()();

  /// The recording device's UTC offset at [occurredAt]; see `recordedWallClock`.
  IntColumn get utcOffsetMinutes => integer().nullable()();
  TextColumn get roomEventId => text().nullable()();
  TextColumn get subscriptionId => text().nullable()();
  DateTimeColumn get settlesDueDate => dateTime().nullable()();
  DateTimeColumn get paidThroughBefore => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class SubscriptionsTable extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  IntColumn get amountCents => integer()();
  TextColumn get period => text()();
  DateTimeColumn get anchorDueDate => dateTime()();
  DateTimeColumn get paidThroughDate => dateTime().nullable()();
  IntColumn get colorValue =>
      integer().withDefault(const Constant(0xFF7C9EFF))();
  TextColumn get note => text().nullable()();
  TextColumn get store => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class BudgetsTable extends Table {
  TextColumn get id => text()();
  TextColumn get tag => text()();
  IntColumn get limitCents => integer()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class FinanceCategoriesTable extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  IntColumn get colorValue =>
      integer().withDefault(const Constant(0xFF7C9EFF))();
  TextColumn get tagsJson => text().withDefault(const Constant('[]'))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class AssetsTable extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get note => text().nullable()();
  IntColumn get colorValue =>
      integer().withDefault(const Constant(0xFF7C9EFF))();
  TextColumn get contributionRoomId => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class ContributionRoomsTable extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  IntColumn get baselineRemainingCents => integer()();
  DateTimeColumn get baselineAsOf => dateTime()();

  /// `[{"fromYear": 2026, "cents": 700000}, …]`, ascending.
  TextColumn get annualLimitsJson => text().withDefault(const Constant('[]'))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class AssetRoomEventsTable extends Table {
  TextColumn get id => text()();
  TextColumn get assetId => text()();
  TextColumn get roomId => text()();
  TextColumn get kind => text()();
  IntColumn get amountCents => integer()();
  DateTimeColumn get occurredAt => dateTime()();

  /// The recording device's UTC offset at [occurredAt]; see `recordedWallClock`.
  IntColumn get utcOffsetMinutes => integer().nullable()();
  TextColumn get transactionId => text().nullable()();
  TextColumn get valuationId => text().nullable()();
  TextColumn get counterAssetId => text().nullable()();
  TextColumn get transferGroupId => text().nullable()();
  TextColumn get note => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class AssetValuationsTable extends Table {
  TextColumn get id => text()();
  TextColumn get assetId => text()();
  IntColumn get valueCents => integer()();
  DateTimeColumn get asOf => dateTime()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class SavingsGoalsTable extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  IntColumn get targetCents => integer()();
  IntColumn get colorValue =>
      integer().withDefault(const Constant(0xFF7C9EFF))();
  TextColumn get note => text().nullable()();
  DateTimeColumn get targetDate => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class GoalAllocationsTable extends Table {
  TextColumn get id => text()();
  TextColumn get goalId => text()();
  IntColumn get amountCents => integer()();
  DateTimeColumn get allocatedAt => dateTime()();
  TextColumn get note => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class PinnedNotesTable extends Table {
  TextColumn get id => text()();
  TextColumn get body => text()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
  IntColumn get version => integer().withDefault(const Constant(0))();

  /// The server version this row was last in step with — see
  /// `resolveNoteSync`. Null when it isn't known, which falls back to the
  /// later-save-wins rule once.
  IntColumn get syncedVersion => integer().nullable()();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Secure Notes: each body is AES-GCM ciphertext under the vault's data key
/// (see `SecureVault`), never plaintext. Syncs like [PinnedNotesTable],
/// conflict check included.
class SecureNotesTable extends Table {
  TextColumn get id => text()();

  /// Base64, GCM tag included.
  TextColumn get ciphertext => text()();
  TextColumn get nonce => text()();

  /// The vault the note was sealed under. A note from any other vault — one
  /// since reset — is never shown.
  TextColumn get vaultId => text()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
  IntColumn get version => integer().withDefault(const Constant(0))();
  IntColumn get syncedVersion => integer().nullable()();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// This device's copy of the Secure Notes vault header — one row, so the
/// vault can be unlocked offline.
class SecureVaultHeaderTable extends Table {
  IntColumn get id => integer()();
  TextColumn get vaultId => text()();
  IntColumn get headerVersion => integer()();

  /// The whole header as JSON, as `SecureVaultHeader.toJson` writes it.
  TextColumn get headerJson => text()();

  /// Notes made on this device that a reset elsewhere left behind, not yet
  /// told to the user. This device's alone; never synced.
  IntColumn get lostNoteCount => integer().withDefault(const Constant(0))();

  /// Vault photos made on this device that a reset elsewhere retired before
  /// they reached Storage, not yet told to the user (BUG-310). This device's
  /// alone; never synced.
  IntColumn get lostPhotoCount => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {id};
}

class DismissedNotificationsTable extends Table {
  /// `'$itemId|$urgencyTierName'` — see [NotificationFeedItem.dismissalKey].
  TextColumn get id => text()();
  DateTimeColumn get dismissedAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
  IntColumn get version => integer().withDefault(const Constant(0))();

  /// Set when the row is un-dismissed. A dismissal has to be able to travel to
  /// another device as "no longer dismissed", and a pull only ever sees the
  /// documents that exist — a hard delete would simply never arrive.
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Installations signed in to the account, so a reminder can be aimed at some
/// devices and not others (`SCHEDULED_REMINDERS_HLD.md` §4.1).
///
/// [id] is the device id `ensureDeviceId` persists, which is why a
/// registration needs no separate key of its own.
class DeviceRegistrationsTable extends Table {
  TextColumn get id => text()();
  TextColumn get displayName => text()();

  /// [DevicePlatform] by name. Text, not an index: a registration synced from
  /// a future build naming a platform this one has never heard of has to round
  /// trip rather than land as some arbitrary neighbour.
  TextColumn get platform => text()();
  DateTimeColumn get lastSeenAt => dateTime()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// The Inbox's Scheduled reminders (§4.2).
class ScheduledReminderRulesTable extends Table {
  TextColumn get id => text()();
  TextColumn get title => text()();
  TextColumn get body => text().nullable()();
  BoolColumn get enabled => boolean().withDefault(const Constant(true))();

  /// [ReminderScheduleKind] by name.
  TextColumn get scheduleKind => text()();

  /// Minutes from local midnight, 0–1439.
  IntColumn get localTimeMinutes => integer()();

  /// Weekly weekdays as a comma-separated list of `DateTime.monday`…`sunday`.
  TextColumn get weeklyWeekdays => text().withDefault(const Constant(''))();

  /// `yyyy-MM-dd` for a once rule. Text rather than an instant: as an instant
  /// each device would read the date back shifted by its own UTC offset.
  TextColumn get onceLocalDate => text().nullable()();

  /// Target device ids, comma separated. Empty means every device.
  TextColumn get targetDeviceIds => text().withDefault(const Constant('[]'))();
  DateTimeColumn get armedAt => dateTime()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// The bell on a todo or calendar event (§4.5). [id] is `reminderSourceKey`
/// of the entity.
class EntityRemindersTable extends Table {
  TextColumn get id => text()();

  /// [ReminderSourceKind] by name.
  TextColumn get sourceKind => text()();
  TextColumn get entityId => text()();
  BoolColumn get enabled => boolean().withDefault(const Constant(true))();

  /// Minutes before the entity's base time. 0 is "at time".
  IntColumn get offsetMinutes => integer().withDefault(const Constant(0))();
  DateTimeColumn get armedAt => dateTime()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// What the user last did about a reminder source (§4.3): one row per source,
/// which is what keeps a rule down to one sticky however many days go
/// unacknowledged.
///
/// No tombstone column. Nothing deletes a delivery state — a newer occurrence
/// replaces the row in place — so there is no removal to carry to the other
/// devices.
class ReminderDeliveryStatesTable extends Table {
  /// `reminderSourceKey` of the source.
  TextColumn get id => text()();

  /// [ReminderSourceKind] by name.
  TextColumn get sourceKind => text()();
  TextColumn get sourceId => text()();

  /// The occurrence the action was taken on; a mismatch against the current
  /// occurrence is what lets a natural fire replace a snooze.
  TextColumn get occurrenceKey => text()();

  /// [ReminderDeliveryStatus] by name.
  TextColumn get status => text()();
  DateTimeColumn get snoozeUntil => dateTime().nullable()();
  DateTimeColumn get ackedAt => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {id};
}

/// One line of a reminder's debug history (§4.6).
@TableIndex(
  name: 'idx_reminder_delivery_logs_state_id',
  columns: {#deliveryStateId},
)
class ReminderDeliveryLogsTable extends Table {
  TextColumn get id => text()();
  TextColumn get deliveryStateId => text()();

  /// [ReminderSourceKind] by name.
  TextColumn get sourceKind => text()();
  TextColumn get sourceId => text()();
  TextColumn get occurrenceKey => text()();

  /// [ReminderLogEvent] by name.
  TextColumn get eventType => text()();
  TextColumn get deviceId => text()();
  DateTimeColumn get at => dateTime()();
  TextColumn get detail => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();

  /// Soft-deletable only so that trimming a long history reaches the other
  /// devices; nothing else deletes a log line.
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// The Life Tracker bubble's bucket list.
class BucketListItemsTable extends Table {
  TextColumn get id => text()();
  TextColumn get title => text()();
  TextColumn get note => text().nullable()();
  BoolColumn get completed => boolean().withDefault(const Constant(false))();
  DateTimeColumn get completedAt => dateTime().nullable()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class SettingsTable extends Table {
  IntColumn get id => integer().withDefault(const Constant(1))();
  IntColumn get accentColor =>
      integer().withDefault(const Constant(0xFF7C9EFF))();
  TextColumn get themeMode => text().withDefault(const Constant('dark'))();
  IntColumn get petalColor =>
      integer().withDefault(const Constant(defaultPetalColor))();
  TextColumn get minorPetalColorsJson => text().nullable()();
  IntColumn get petalMaxCount => integer().withDefault(const Constant(160))();
  RealColumn get petalFallSpeed => real().withDefault(const Constant(38.86))();
  RealColumn get petalWindFrequency =>
      real().withDefault(const Constant(0.12))();
  RealColumn get petalWindStrength =>
      real().withDefault(const Constant(16.88))();
  BoolColumn get weekStartsOnMonday =>
      boolean().withDefault(const Constant(true))();
  IntColumn get dayStartHour => integer().withDefault(const Constant(0))();
  BoolColumn get showQuotes => boolean().withDefault(const Constant(true))();
  BoolColumn get customQuotesOnly =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get showDefaultTrackersInGrid =>
      boolean().withDefault(const Constant(true))();
  BoolColumn get showDefaultTrackersInCalendar =>
      boolean().withDefault(const Constant(true))();
  TextColumn get journalHotkey =>
      text().withDefault(const Constant(defaultJournalHotkey))();
  TextColumn get todoHotkey =>
      text().withDefault(const Constant(defaultTodoHotkey))();
  TextColumn get financeHotkey =>
      text().withDefault(const Constant(defaultFinanceHotkey))();
  TextColumn get reminderHotkey =>
      text().withDefault(const Constant(defaultReminderHotkey))();
  TextColumn get calendarHotkey =>
      text().withDefault(const Constant(defaultCalendarHotkey))();
  TextColumn get noteHotkey =>
      text().withDefault(const Constant(defaultNoteHotkey))();
  TextColumn get calendarNavigateLeftKey =>
      text().withDefault(const Constant(defaultCalendarNavigateLeftKey))();
  TextColumn get calendarNavigateRightKey =>
      text().withDefault(const Constant(defaultCalendarNavigateRightKey))();
  BoolColumn get timelineModeYearZero =>
      boolean().withDefault(const Constant(true))();
  IntColumn get birthYear => integer().nullable()();
  DateTimeColumn get birthDate => dateTime().nullable()();
  BoolColumn get alertOnPeriodicPrompts =>
      boolean().withDefault(const Constant(false))();
  IntColumn get alertTimeHour => integer().withDefault(const Constant(9))();
  BoolColumn get hideCompletedTasks =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get taskCompleteSoundEnabled =>
      boolean().withDefault(const Constant(true))();
  BoolColumn get soundsEnabled => boolean().withDefault(const Constant(true))();
  BoolColumn get vimModeEnabled =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get snippetsEnabled =>
      boolean().withDefault(const Constant(true))();

  /// Whether prose fields fix obvious typos on a boundary key. See
  /// AUTOCORRECT.md §10 — on by default, like snippets.
  BoolColumn get autocorrectEnabled =>
      boolean().withDefault(const Constant(true))();
  BoolColumn get capsLockIndicatorEnabled =>
      boolean().withDefault(const Constant(true))();

  /// Whether attached images may be uploaded to Firebase Storage at all.
  ///
  /// Off means images stay on the device that made them forever: other
  /// devices still learn that an image exists (the asset row and its
  /// references sync as ordinary documents) but can never obtain the bytes.
  BoolColumn get mediaRemoteUploadsEnabled =>
      boolean().withDefault(const Constant(true))();

  /// Whether image bytes may be downloaded at all — both the background
  /// prefetch and an on-demand fetch when something is on screen. Off shows
  /// the "Download disabled" empty state instead of a spinner that can never
  /// resolve.
  BoolColumn get mediaRemoteDownloadsEnabled =>
      boolean().withDefault(const Constant(true))();

  /// Whether to proactively pull every synced image after a document sync,
  /// rather than waiting for one to be looked at. Meaningless while
  /// [mediaRemoteDownloadsEnabled] is off, which is why it is gated on it
  /// rather than merged with it.
  BoolColumn get mediaBackgroundPrefetchEnabled =>
      boolean().withDefault(const Constant(true))();

  /// [SnippetExpandKey] name — 'tab' or 'space'.
  TextColumn get snippetExpandKey =>
      text().withDefault(const Constant('tab'))();

  /// Legacy: the snippet list as a JSON array, from before snippets became
  /// records in [SnippetsTable]. The v115 migration moves it there and clears
  /// it; nothing reads or writes it since.
  TextColumn get snippetsJson => text().nullable()();
  TextColumn get deviceId => text().nullable()();
  TextColumn get lastViewedJournalId => text().nullable()();
  TextColumn get lastViewedTodoListId => text().nullable()();

  /// The calendar the calendar page reopens into. Its all-view twin is
  /// [calendarShowAllCalendars], split apart for the same reason the journal
  /// and todo pair is (see below).
  TextColumn get lastViewedCalendarId => text().nullable()();

  /// The category the rankings page reopens into. Device-local like the other
  /// lastViewed* ids; a stale one falls back to the first active category.
  TextColumn get lastViewedRankingCategoryId => text().nullable()();

  /// The cheat sheet tab this device was last on, and the section ids it has
  /// collapsed, as a JSON array.
  ///
  /// Device-local: both are deliberately absent from `settingsSyncPayload`,
  /// which is what keeps writing them from moving [updatedAt] — that clock is
  /// reserved for synced fields, and letting a tab switch move it would let
  /// merely opening the sheet overwrite a preference another device changed
  /// more recently.
  ///
  /// A stale id is expected rather than exceptional: the tab may have been
  /// deleted on another device, or not yet pulled to this one. Readers fall
  /// back to the first tab by position, and collapsed ids for dead sections
  /// are inert until a write prunes them.
  TextColumn get leetCodeCheatLastTabId => text().nullable()();
  TextColumn get leetCodeCheatCollapsedSectionsJson =>
      text().withDefault(const Constant('[]'))();

  /// The journal the journal page always opens into, overriding
  /// [lastViewedJournalId] and [journalShowAllEntries]. Null means "restore
  /// whatever was last open", which is the behaviour this column replaced.
  TextColumn get defaultJournalId => text().nullable()();

  /// The todo list the todo page always opens into, overriding
  /// [lastViewedTodoListId] and [todoShowAllTasks]. The [defaultJournalId]
  /// twin, kept as its own column for the same reason.
  TextColumn get defaultTodoListId => text().nullable()();

  /// The calendar the calendar page always opens into, overriding
  /// [lastViewedCalendarId] and [calendarShowAllCalendars], and where a
  /// deleted calendar's events go. The [defaultTodoListId] twin.
  TextColumn get defaultCalendarId => text().nullable()();
  // Kept separate from the lastViewed* ids above rather than folded into them
  // as a sentinel: the all-view and "which one was I actually in" are two
  // independent facts, and storing them in one column loses the second, which
  // is what decides where a new entry/task created from the all-view lands.
  BoolColumn get journalShowAllEntries =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get todoShowAllTasks =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get calendarShowAllCalendars =>
      boolean().withDefault(const Constant(false))();
  TextColumn get weatherLocationLabel => text().nullable()();
  RealColumn get weatherLat => real().nullable()();
  RealColumn get weatherLon => real().nullable()();
  TextColumn get weatherIcon => text().nullable()();
  DateTimeColumn get weatherFetchedAt => dateTime().nullable()();
  IntColumn get weatherConditionCode => integer().nullable()();
  RealColumn get weatherTempC => real().nullable()();
  DateTimeColumn get weatherLocationUpdatedAt => dateTime().nullable()();
  BoolColumn get devUseDirectOpenWeather =>
      boolean().withDefault(const Constant(false))();
  TextColumn get devOpenWeatherApiKey => text().nullable()();
  BoolColumn get devShowSyncLocalSaves =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get devShowSyncUploads =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get devShowSyncDownloads =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get devShowCacheStatus =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get devShowCalendarZoomPrewarm =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get devShowCalendarInstantViewSwitch =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get devSlowCalendarAnimations =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get devTodoSortDebugLog =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get devJournalDebugLog =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get devForceConflictUi =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get devShowConflictDocumentIds =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get devShowJournalRemotePullButton =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get devShowFpsCounter =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get devDisableCache =>
      boolean().withDefault(const Constant(false))();
  TextColumn get weatherForecastJson => text().nullable()();
  IntColumn get weatherChartTempColor => integer().nullable()();
  IntColumn get weatherChartRainColor => integer().nullable()();
  RealColumn get weatherChartCurveTension =>
      real().withDefault(const Constant(0.22))();
  TextColumn get colorPaletteJson => text().nullable()();
  RealColumn get journalEntryListWidth => real().nullable()();
  RealColumn get editSidePanelWidth => real().nullable()();
  RealColumn get geometricTextureScale =>
      real().withDefault(const Constant(15.0))();
  RealColumn get geometricTextureIntensity =>
      real().withDefault(const Constant(0.67))();
  RealColumn get geometricTextureFocalSpread =>
      real().withDefault(const Constant(1.1))();
  RealColumn get geometricTextureFocalPointX =>
      real().withDefault(const Constant(0.1))();
  RealColumn get geometricTextureFocalPointY =>
      real().withDefault(const Constant(0.5))();
  RealColumn get geometricTextureVariationFloor =>
      real().withDefault(const Constant(0.8))();
  BoolColumn get geometricWaveEnabled =>
      boolean().withDefault(const Constant(false))();
  TextColumn get geometricWaveShape =>
      text().withDefault(const Constant('linear'))();
  RealColumn get geometricWaveDirectionDegrees =>
      real().withDefault(const Constant(135.0))();
  RealColumn get geometricWaveSpeed =>
      real().withDefault(const Constant(0.3))();
  RealColumn get geometricWaveWidth =>
      real().withDefault(const Constant(0.02))();
  RealColumn get geometricWavePeriod =>
      real().withDefault(const Constant(5.9))();
  RealColumn get geometricWavePopHoldSeconds =>
      real().withDefault(const Constant(2.25))();
  RealColumn get geometricWavePopScale =>
      real().withDefault(const Constant(1.5))();
  RealColumn get geometricWavePopBrightness =>
      real().withDefault(const Constant(0.4))();
  RealColumn get geometricWaveMaskDensity =>
      real().withDefault(const Constant(0.22))();
  RealColumn get geometricWaveMaskClusterScale =>
      real().withDefault(const Constant(1.0))();
  RealColumn get geometricWaveTwinkleSparsity =>
      real().withDefault(const Constant(0.37))();
  RealColumn get geometricWaveShadowLightDegrees =>
      real().withDefault(const Constant(315.0))();
  RealColumn get geometricWaveShadowOffset =>
      real().withDefault(const Constant(0.105))();
  RealColumn get geometricWaveShadowSoftness =>
      real().withDefault(const Constant(0.3))();
  RealColumn get geometricWaveShadowStrength =>
      real().withDefault(const Constant(0.1))();
  RealColumn get geometricWavePopBrightnessVariance =>
      real().withDefault(const Constant(0.75))();
  RealColumn get geometricWaveTiltAmount =>
      real().withDefault(const Constant(0.5))();
  RealColumn get geometricWaveTiltShading =>
      real().withDefault(const Constant(0.5))();
  RealColumn get geometricWaveMassLagSeconds =>
      real().withDefault(const Constant(0.25))();
  RealColumn get geometricWaveMassSpring =>
      real().withDefault(const Constant(0.35))();
  BoolColumn get geometricWaveScatterMode =>
      boolean().withDefault(const Constant(true))();
  RealColumn get geometricWaveScatterLitAmount =>
      real().withDefault(const Constant(0.025))();
  TextColumn get navPageOrderJson => text().nullable()();

  /// JSON list of hidden nav page paths. Null only on rows from before v129,
  /// which read as [defaultHiddenNavPages]; an empty list means none hidden.
  TextColumn get hiddenNavPagesJson => text().nullable()();
  TextColumn get startupPageMode =>
      text().withDefault(const Constant('first'))();
  TextColumn get customStartupPage => text().nullable()();
  TextColumn get lastSeenNavPage => text().nullable()();
  BoolColumn get todoCompletedSectionExpanded =>
      boolean().withDefault(const Constant(true))();

  /// Whether the notification inbox's Log stats section is open. Device-local
  /// like [todoCompletedSectionExpanded].
  BoolColumn get inboxLogStatsExpanded =>
      boolean().withDefault(const Constant(false))();

  /// Whether the asset sheet's Valuations list is open, one state for every
  /// asset. Device-local like [todoCompletedSectionExpanded].
  BoolColumn get assetValuationsExpanded =>
      boolean().withDefault(const Constant(false))();

  /// [AppSettings.inboxTrackerOrder] as a JSON list, null when empty.
  TextColumn get inboxTrackerOrderJson => text().nullable()();

  /// [AppSettings.inboxPinnedNoteOrder] as a JSON list, null when empty.
  TextColumn get inboxPinnedNoteOrderJson => text().nullable()();

  /// [AppSettings.inboxSecureNoteOrder] as a JSON list, null when empty.
  TextColumn get inboxSecureNoteOrderJson => text().nullable()();
  BoolColumn get showAnnualizedSubscriptionCost =>
      boolean().withDefault(const Constant(false))();

  /// Jobs table columns the user has switched off, as a JSON list of column
  /// ids. Stores the hidden set rather than the visible one so a column added
  /// to a later build shows up by default instead of silently staying off.
  TextColumn get jobsHiddenColumnsJson => text().nullable()();

  /// Whether the Jobs page starts with archived applications shown (§3.1).
  BoolColumn get jobsIncludeArchived =>
      boolean().withDefault(const Constant(false))();

  /// Rankings categories whose Queue section the user has collapsed, as a JSON
  /// list of category ids. The collapsed set rather than the expanded one, so
  /// a category that appears from another device opens expanded.
  TextColumn get rankingsCollapsedQueueCategoriesJson => text().nullable()();

  /// Rankings categories showing their map instead of their list, and the
  /// ones switched off on the All categories map, as JSON lists of ids.
  TextColumn get rankingsMapViewCategoriesJson => text().nullable()();
  TextColumn get rankingsMapHiddenCategoriesJson => text().nullable()();

  /// Where this device was last found, for the rankings map to open on.
  RealColumn get rankingsDeviceLatitude => real().nullable()();
  RealColumn get rankingsDeviceLongitude => real().nullable()();

  /// Profile links the Jobs header copies to the clipboard (§3.4). Null means
  /// the slot is unset and its button is not rendered.
  TextColumn get jobProfileLinkedInUrl => text().nullable()();
  TextColumn get jobProfileGitHubUrl => text().nullable()();
  TextColumn get jobProfilePortfolioUrl => text().nullable()();

  /// Legacy, like [snippetsJson]: moved into [JobExperienceSnippetsTable] by
  /// the v115 migration.
  TextColumn get jobExperienceSnippetsJson => text().nullable()();
  RealColumn get dreamSplitWidth => real().nullable()();

  /// Width of the workout planner's exercise library rail. Device-local like
  /// [journalEntryListWidth] — it is sized for this screen.
  RealColumn get workoutLibraryWidth => real().nullable()();
  BoolColumn get showDreamStatistics =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get dreamNotesPinned =>
      boolean().withDefault(const Constant(false))();
  TextColumn get leetcodeUsername => text().nullable()();
  BoolColumn get showNeetCode150 =>
      boolean().withDefault(const Constant(true))();

  /// What a LeetCode Study or Cram session leaves off the card — see
  /// [AppSettings.leetCodeHideDifficulty] and friends.
  BoolColumn get leetCodeHideDifficulty =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get leetCodeHideTags =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get leetCodeHideQuestionName =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get leetCodeHideDescription =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get leetCodeHideExamples =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get leetCodeHideComplexity =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get leetCodeHideCode =>
      boolean().withDefault(const Constant(false))();

  /// [AppSettings.leetCodeEnableScratchCode].
  BoolColumn get leetCodeEnableScratchCode =>
      boolean().withDefault(const Constant(false))();
  TextColumn get srsFailKey =>
      text().withDefault(const Constant(defaultStudyFailKey))();
  TextColumn get srsHardKey =>
      text().withDefault(const Constant(defaultStudyHardKey))();
  TextColumn get srsGoodKey =>
      text().withDefault(const Constant(defaultStudyGoodKey))();
  TextColumn get srsEasyKey =>
      text().withDefault(const Constant(defaultStudyEasyKey))();

  /// [WeightUnit] name — 'kg' or 'lb'. Display only; storage is kilograms.
  TextColumn get weightUnit => text().withDefault(const Constant('lb'))();
  BoolColumn get workoutRestTimerEnabled =>
      boolean().withDefault(const Constant(false))();
  IntColumn get workoutRestSeconds =>
      integer().withDefault(const Constant(90))();
  BoolColumn get showWorkoutsOnCalendar =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get showWorkoutStatistics =>
      boolean().withDefault(const Constant(false))();

  /// When a *synced* setting last changed on some device — the whole-document
  /// last-write-wins clock for [settingsSyncPayload]. Device-local writes
  /// (weather cache, dev flags, window state) deliberately leave it alone, so
  /// merely opening the app can't overwrite a preference another device
  /// changed more recently.
  ///
  /// Null until a synced setting is actually changed. That matters on a fresh
  /// install: stamping the default row with "now" would make untouched
  /// defaults the newest settings in the account and overwrite the real ones
  /// before the first pull ever ran.
  DateTimeColumn get updatedAt => dateTime().nullable()();

  /// `settingKey -> ISO instant` — see `AppSettings.fieldUpdatedAt`. Null on a
  /// row from before per-setting stamps, which keeps "every setting changed at
  /// [updatedAt]" distinct from "no setting chosen yet" (`{}`).
  TextColumn get fieldUpdatedAtJson => text().nullable()();

  /// Which one-time upload of the newly synced collections this device has
  /// run — see `FirestoreCollections.syncBackfillVersion`. Device-local, so it
  /// stays out of [settingsSyncPayload].
  IntColumn get syncBackfillVersion =>
      integer().withDefault(const Constant(0))();

  /// The account whose data this device's local store holds — see
  /// `LocalAccountStore`. Device-local, so it stays out of
  /// [settingsSyncPayload]. Null on a store no account has claimed yet.
  TextColumn get localOwnerUid => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class TagColorsTable extends Table {
  TextColumn get tag => text()();
  IntColumn get colorValue => integer()();

  /// Carries no `deletedAt`: a tag's color can be re-picked but never removed,
  /// so there is no deletion for another device to hear about.
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
  IntColumn get version => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {tag};
}

class CustomWordsTable extends Table {
  TextColumn get word => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
  IntColumn get version => integer().withDefault(const Constant(0))();

  /// Set when the word is removed from the dictionary, so the removal reaches
  /// other devices instead of the word reappearing on their next pull.
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {word};
}

/// Words the user has flagged as wrong for them, per `FLAGGED_WORDS.md`.
///
/// Deliberately *not* a row in [CustomWordsTable]: a row there means "allow",
/// and a tombstone there means "stop allowing this extra" — neither of which
/// can express "deny a word the bundled list has".
class FlaggedWordsTable extends Table {
  TextColumn get word => text()();

  /// The word finishing this token rewrites to, or null for a flag with no
  /// replacement. Clearing it keeps the flag.
  TextColumn get replacement => text().nullable()();

  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
  IntColumn get version => integer().withDefault(const Constant(0))();

  /// Set when the flag is lifted, so a bundled word becoming allowed again
  /// reaches other devices instead of being re-flagged on their next pull.
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {word};
}

/// Quotes the user wrote, added to the pool a new journal entry draws from.
///
/// Unlike [CustomWordsTable] this is a synced collection, so it carries the
/// id/timestamps/version/deletedAt shape every synced table has rather than
/// keying on its own content — the text is editable, and a device that renamed
/// a quote has to be able to say *which* quote it renamed.
class CustomQuotesTable extends Table {
  TextColumn get id => text()();
  TextColumn get quote => text()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// The user's text-expansion snippets, one synced record each — see
/// `SyncedListItem` for why they left the settings row.
class SnippetsTable extends Table {
  TextColumn get id => text()();
  TextColumn get trigger => text()();
  TextColumn get replacement => text()();
  BoolColumn get autoExpand => boolean().withDefault(const Constant(false))();
  BoolColumn get wordBoundary => boolean().withDefault(const Constant(false))();
  RealColumn get position => real()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// The Jobs header's experience snippets, one synced record each, ordered by
/// [position] — the first three are the header's chips.
class JobExperienceSnippetsTable extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get description => text()();
  RealColumn get position => real()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class SyncConflictsTable extends Table {
  TextColumn get id => text()();
  TextColumn get collection => text()();
  TextColumn get documentId => text()();
  TextColumn get localPayloadJson => text()();
  TextColumn get remotePayloadJson => text()();
  TextColumn get localTitle => text().nullable()();
  TextColumn get remoteTitle => text().nullable()();
  TextColumn get localText => text().nullable()();
  TextColumn get remoteText => text().nullable()();
  DateTimeColumn get detectedAt => dateTime()();

  /// [SyncConflictReason.storageValue]; null for rows written before the
  /// detector recorded which of its checks fired.
  TextColumn get reason => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('PendingUploadData')
class PendingUploadsTable extends Table {
  TextColumn get documentId => text()();
  TextColumn get collectionName => text()();
  DateTimeColumn get addedAt => dateTime().withDefault(currentDateAndTime)();

  /// Null while the upload is still queued for retry.
  ///
  /// Set once the failure is known to be unfixable by retrying — the row then
  /// stays as a durable record that this document never reached the server,
  /// and the drain skips it so one rejected document can't stall the queue
  /// behind it.
  TextColumn get failureReason => text().nullable()();

  /// Marks a row that stands for a wholesale CRDT text overwrite rather than an
  /// ordinary re-upload.
  ///
  /// The Search popup rewrites a body without an editing session, so publishing
  /// it means wiping the document's remote operation log and re-seeding it —
  /// and that can only be done against a reachable server, since Firestore
  /// answers both the wipe and the log listing from the local cache while
  /// offline. When the wipe can't be proven, the publish is deferred here
  /// instead of being attempted on top of a log this device cannot see; the
  /// drain replays it through
  /// [RemoteSyncService.forceOverwriteJournalEntryText].
  BoolColumn get crdtOverwrite =>
      boolean().withDefault(const Constant(false))();

  /// The edits this upload owes, as a JSON list of character operations, for
  /// a document another device also wrote in. The saved text alone can't say
  /// whether a character missing from it was deleted here or never seen, so a
  /// restart raised a conflict over the user's own deletion (BUG-788).
  TextColumn get unsentEdits => text().nullable()();

  @override
  Set<Column> get primaryKey => {documentId, collectionName};
}

/// Device-local: how far each collection's startup pull has got, per account.
///
/// Lives in the database rather than beside it so it can never claim rows the
/// database doesn't hold — replace the file and the marks go with it.
class SyncWatermarksTable extends Table {
  TextColumn get userId => text()();
  TextColumn get collection => text()();

  /// The next pull asks only for documents the server wrote after this.
  DateTimeColumn get changedSince => dateTime()();

  /// When this collection was last pulled whole.
  DateTimeColumn get lastFullPullAt => dateTime()();

  @override
  Set<Column> get primaryKey => {userId, collection};
}

class StudyFoldersTable extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get parentFolderId => text().nullable()();
  IntColumn get colorValue => integer().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class StudyDecksTable extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get parentFolderId => text().nullable()();
  IntColumn get colorValue => integer().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class StudyCardsTable extends Table {
  TextColumn get id => text()();
  TextColumn get deckId => text()();
  TextColumn get frontText => text()();
  TextColumn get backText => text()();
  RealColumn get interval => real().withDefault(const Constant(0))();
  RealColumn get ease => real().withDefault(const Constant(2.5))();
  DateTimeColumn get dueAt => dateTime()();
  IntColumn get reviewCount => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// The exercise library. Every set ever logged points back at one of these
/// rows, which is what makes a movement's whole history queryable from the
/// detail view regardless of which plan or day it was performed under.
class ExercisesTable extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get formCues => text().withDefault(const Constant(''))();
  IntColumn get colorValue => integer().nullable()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  /// The movement's target, shared by every day it is planned on. Held here
  /// rather than on the placement so editing it once changes it everywhere.
  IntColumn get targetSets => integer().withDefault(const Constant(3))();
  IntColumn get targetReps => integer().withDefault(const Constant(8))();
  RealColumn get targetWeightKg => real().withDefault(const Constant(0))();

  /// `inherit` | `custom` — see [WorkoutPrescriptionMode]. Custom means the
  /// three targets above are superseded by [setPrescriptionsJson].
  TextColumn get prescriptionMode =>
      text().withDefault(const Constant('inherit'))();

  /// JSON list of set prescriptions when [prescriptionMode] is custom. Held
  /// here rather than on the placement so a movement's drop sets follow it
  /// onto every day it is planned on.
  TextColumn get setPrescriptionsJson =>
      text().withDefault(const Constant('[]'))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class WorkoutPlansTable extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();

  /// [WorkoutPlanMode] name — 'weekly' or 'cycle'.
  TextColumn get mode => text().withDefault(const Constant('weekly'))();
  IntColumn get cycleLength => integer().withDefault(const Constant(4))();
  DateTimeColumn get cycleAnchor => dateTime()();
  BoolColumn get isActive => boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Gives every pre-v85 entry the midpoint mood that entries created since then
/// are stamped with, so the lifetime average and the slider stop distinguishing
/// "never recorded" from "neutral".
///
/// Skips tombstones: a soft-deleted entry has had its content wiped on purpose,
/// and writing a mood back onto one would resurrect a field the delete cleared.
///
/// Bumps `version` alongside the write. The merge in
/// `firestore_document_mapper.dart` resolves per-entry metadata by version
/// first, so without the bump the remote copy — still holding a null mood at
/// the same version — would both re-win on the next pull and register as a
/// hard metadata collision in `sync_conflict_detector.dart`. `updated_at` is
/// deliberately left alone: this is a migration, not an edit the user made.
const String kJournalMoodBackfillSql =
    '''
UPDATE journal_entries_table
SET mood = $kDefaultMood, version = version + 1
WHERE mood IS NULL AND deleted_at IS NULL
''';

/// Partial and covering: `lastQuoteUseByJournal` filters on exactly this
/// `WHERE` and reads only these columns, so it never touches the table.
/// `deleted_at` is always null here but still has to be listed — SQLite
/// won't treat the index as covering for a column the query names but the
/// index lacks.
const String kJournalQuoteUseIndexSql = '''
CREATE INDEX IF NOT EXISTS idx_journal_entries_quote_use
ON journal_entries_table (journal_id, quote_id, created_at, deleted_at)
WHERE deleted_at IS NULL AND quote_id IS NOT NULL
''';

/// Lifts the pre-v68 per-placement targets up onto the movement they belong
/// to, so an existing split doesn't reset to 3 × 8 the moment targets go
/// global.
///
/// Most recently edited placement wins: several days planning the same lift at
/// different weights cannot all survive the collapse to one global number, and
/// the newest is the likeliest intent. Named rather than inlined so
/// `workout_test.dart` can run the real statement against a legacy-shaped
/// table — a typo'd column here throws on app start, after the point where the
/// user could do anything about it.
const String kWorkoutTargetBackfillSql = '''
UPDATE exercises_table SET
  target_sets = COALESCE((
    SELECT e.sets FROM workout_plan_entries_table e
    WHERE e.exercise_id = exercises_table.id AND e.deleted_at IS NULL
    ORDER BY e.updated_at DESC LIMIT 1
  ), target_sets),
  target_reps = COALESCE((
    SELECT e.reps FROM workout_plan_entries_table e
    WHERE e.exercise_id = exercises_table.id AND e.deleted_at IS NULL
    ORDER BY e.updated_at DESC LIMIT 1
  ), target_reps),
  target_weight_kg = COALESCE((
    SELECT e.weight_kg FROM workout_plan_entries_table e
    WHERE e.exercise_id = exercises_table.id AND e.deleted_at IS NULL
    ORDER BY e.updated_at DESC LIMIT 1
  ), target_weight_kg)
''';

/// Lifts the per-placement set recipes onto the movement they belong to, so
/// existing drop sets survive the move from "custom for this day" to "how this
/// lift is performed".
///
/// Most recently edited placement wins, for the same reason
/// [kWorkoutTargetBackfillSql] picks that one: several days prescribing the
/// same lift differently cannot all survive the collapse to one recipe, and
/// the newest is the likeliest intent.
///
/// Bumps `version` so the migrated row outranks the remote copy — which still
/// carries the recipe on the *entry* — on the next push. `updated_at` is left
/// alone: this is a migration, not an edit the user made.
const String kWorkoutPrescriptionBackfillSql = '''
UPDATE exercises_table SET
  prescription_mode = 'custom',
  set_prescriptions_json = COALESCE((
    SELECT e.set_prescriptions_json FROM workout_plan_entries_table e
    WHERE e.exercise_id = exercises_table.id AND e.deleted_at IS NULL
      AND e.prescription_mode = 'custom'
    ORDER BY e.updated_at DESC LIMIT 1
  ), set_prescriptions_json),
  version = version + 1
WHERE EXISTS (
  SELECT 1 FROM workout_plan_entries_table e
  WHERE e.exercise_id = exercises_table.id AND e.deleted_at IS NULL
    AND e.prescription_mode = 'custom'
    AND e.set_prescriptions_json NOT IN ('', '[]')
)
''';

/// A placement — which movement sits on which day, in what order. Every
/// number it is performed at lives on [ExercisesTable], uniform targets and
/// custom set recipes alike.
class WorkoutPlanEntriesTable extends Table {
  TextColumn get id => text()();
  TextColumn get planId => text()();
  IntColumn get dayIndex => integer()();
  TextColumn get exerciseId => text()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class WorkoutSessionsTable extends Table {
  TextColumn get id => text()();
  TextColumn get planId => text().nullable()();
  IntColumn get dayIndex => integer().nullable()();
  DateTimeColumn get date => dateTime()();
  DateTimeColumn get startedAt => dateTime()();

  /// Null while the workout is live. The active session lives in the database
  /// rather than in memory so the floating island survives an app restart.
  DateTimeColumn get endedAt => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

@TableIndex(name: 'idx_workout_set_logs_session_id', columns: {#sessionId})
@TableIndex(name: 'idx_workout_set_logs_exercise_id', columns: {#exerciseId})
class WorkoutSetLogsTable extends Table {
  TextColumn get id => text()();
  TextColumn get sessionId => text()();
  TextColumn get exerciseId => text()();
  IntColumn get exerciseOrder => integer().withDefault(const Constant(0))();
  IntColumn get setIndex => integer().withDefault(const Constant(0))();
  RealColumn get weightKg => real().withDefault(const Constant(0))();
  IntColumn get reps => integer().withDefault(const Constant(0))();
  RealColumn get plannedWeightKg => real().withDefault(const Constant(0))();
  IntColumn get plannedReps => integer().withDefault(const Constant(0))();

  /// JSON list of drop segments after the top weight/reps columns.
  TextColumn get dropSegmentsJson => text().withDefault(const Constant('[]'))();
  TextColumn get plannedDropSegmentsJson =>
      text().withDefault(const Constant('[]'))();
  BoolColumn get completed => boolean().withDefault(const Constant(false))();
  DateTimeColumn get completedAt => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Deck-in-deck membership edges — see [StudyDeckLink]. No card rows are
/// touched by linking, so this is the whole of the feature's storage.
class StudyDeckLinksTable extends Table {
  TextColumn get id => text()();
  TextColumn get parentDeckId => text()();
  TextColumn get childDeckId => text()();
  BoolColumn get enabled => boolean().withDefault(const Constant(true))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class StudyReviewLogTable extends Table {
  TextColumn get id => text()();
  TextColumn get cardId => text()();
  TextColumn get grade => text()();
  DateTimeColumn get reviewedAt => dateTime()();

  /// Bumped only by a delete or a restore — the other columns never change
  /// once the row is written. See [StudyReviewLog].
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Job applications. `company` and `status` are free strings rather than
/// foreign keys: deleting a stage or a company suggestion must leave the
/// applications that referenced it readable, not dangling.
class JobApplicationsTable extends Table {
  TextColumn get id => text()();
  TextColumn get company => text()();
  TextColumn get title => text()();
  TextColumn get status => text()();
  DateTimeColumn get dateApplied => dateTime()();
  TextColumn get applicationUrl => text().nullable()();
  TextColumn get notes => text().nullable()();

  /// JSON array of season ids, one per cycle this application is filed under.
  /// Empty array for "no season". Replaced the single `season_id` column in
  /// migration 99 — an application can sit in more than one cycle at once.
  TextColumn get seasonIdsJson => text().withDefault(const Constant('[]'))();

  /// `stampKey -> ISO instant`, one per field — see `JobFieldStamps`.
  TextColumn get fieldUpdatedAtJson =>
      text().withDefault(const Constant('{}'))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Append-only status timeline. Stores the display strings as they read when
/// the move happened, so renaming a stage never rewrites history.
class JobStatusEventsTable extends Table {
  TextColumn get id => text()();
  TextColumn get applicationId => text()();
  TextColumn get fromStatus => text().nullable()();
  TextColumn get toStatus => text()();
  DateTimeColumn get changedAt => dateTime()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Pipeline stages. [sortOrder] is display order only — transitions are
/// unconstrained in both directions.
class JobStagesTable extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  /// Null until the user picks one, which is what leaves the stage on the
  /// position-derived colour the header falls back to.
  IntColumn get colorValue => integer().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// The company typeahead list. [categoryId] carries the at-most-one-category
/// assignment directly rather than through a join table.
class JobCompaniesTable extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get categoryId => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class JobCategoriesTable extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  IntColumn get colorValue => integer()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class JobSeasonsTable extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  /// Null while the season is still running. Set when the cycle is retired,
  /// which archives every application filed under it at once.
  DateTimeColumn get archivedAt => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// One row per unique blob of image bytes — see [MediaAsset].
///
/// [contentHash] is indexed rather than made the primary key: dedupe looks a
/// blob up by hash on every ingest, but the id is what references quote, and
/// it has to survive the bytes being replaced.
@TableIndex(name: 'idx_media_assets_content_hash', columns: {#contentHash})
class MediaAssetsTable extends Table {
  TextColumn get id => text()();
  TextColumn get contentHash => text()();
  IntColumn get byteSize => integer()();
  TextColumn get mimeType => text()();
  IntColumn get width => integer()();
  IntColumn get height => integer()();

  /// [MediaUploadState] / [MediaDownloadState] by `name`, not index — the
  /// enum's declaration order is then free to change without rewriting rows.
  TextColumn get uploadState =>
      text().withDefault(const Constant('localOnly'))();
  TextColumn get downloadState =>
      text().withDefault(const Constant('present'))();

  /// Why the last transfer gave up, kept for the retry UI.
  TextColumn get failureReason => text().nullable()();

  /// When the refcount last hit zero. Distinct from [deletedAt] so that an
  /// asset which becomes referenced again keeps its bytes — see
  /// [MediaAsset.unreferencedAt].
  DateTimeColumn get unreferencedAt => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// One encrypted image and its thumbnail — see [VaultBlob]. Its files are
/// named by [id], so no path is stored.
class VaultBlobsTable extends Table {
  TextColumn get id => text()();
  TextColumn get vaultId => text()();
  IntColumn get width => integer()();
  IntColumn get height => integer()();
  IntColumn get byteSize => integer()();
  IntColumn get thumbByteSize => integer()();

  /// By `name`, as on [MediaAssetsTable].
  TextColumn get uploadState =>
      text().withDefault(const Constant('localOnly'))();
  TextColumn get downloadState =>
      text().withDefault(const Constant('present'))();
  TextColumn get thumbDownloadState =>
      text().withDefault(const Constant('present'))();
  TextColumn get failureReason => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// A recurring photo series — see [PhotoSeries].
class PhotoSeriesTable extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();

  /// By `name`, a [TrackerCadence].
  TextColumn get cadence => text().withDefault(const Constant('weekly'))();
  BoolColumn get reminderEnabled =>
      boolean().withDefault(const Constant(true))();
  IntColumn get reminderMinutes =>
      integer().withDefault(const Constant(9 * 60))();
  IntColumn get reminderWeekday => integer().withDefault(const Constant(1))();
  IntColumn get reminderMonthDay => integer().withDefault(const Constant(1))();
  IntColumn get reminderMonth => integer().withDefault(const Constant(1))();
  IntColumn get playbackFps => integer().withDefault(const Constant(4))();

  /// By `name`, a [PhotoHideStyle].
  TextColumn get hideStyle => text().withDefault(const Constant('blur'))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// One of a series' angles — see [PhotoSeriesAngle].
class PhotoSeriesAnglesTable extends Table {
  TextColumn get id => text()();
  TextColumn get seriesId => text()();
  TextColumn get name => text()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  TextColumn get referenceImageId => text().nullable()();
  RealColumn get frameAspect => real().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// One check-in of a series — see [PhotoCheckIn]. [takenOn] is UTC midnight
/// of the calendar date.
class PhotoCheckInsTable extends Table {
  TextColumn get id => text()();
  TextColumn get seriesId => text()();
  DateTimeColumn get takenOn => dateTime()();
  TextColumn get noteCiphertext => text().nullable()();
  TextColumn get noteNonce => text().nullable()();
  TextColumn get vaultId => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// A check-in's photo of one angle — see [PhotoCheckInImage].
class PhotoCheckInImagesTable extends Table {
  TextColumn get id => text()();
  TextColumn get checkInId => text()();
  TextColumn get angleId => text()();
  TextColumn get blobId => text()();
  RealColumn get alignScale => real().withDefault(const Constant(1))();
  RealColumn get alignRotation => real().withDefault(const Constant(0))();
  RealColumn get alignDx => real().withDefault(const Constant(0))();
  RealColumn get alignDy => real().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// A Storage object a purge owes a delete, by its path under the user's
/// prefix (`media/{hash}`, `vault_media/{id}`). Written with the purge that
/// drops its row, and kept until the delete lands, so an offline or failed
/// one is retried rather than left in Storage for good.
class PendingRemoteDeletesTable extends Table {
  TextColumn get path => text()();
  DateTimeColumn get addedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {path};
}

/// One row per placement of an asset on a parent document — see
/// [MediaReference].
///
/// Indexed both ways because both directions are hot: a surface asks "what
/// images does this document have" on every open, and the refcount GC asks
/// "does anything still point at this asset" on every detach.
@TableIndex(
  name: 'idx_media_references_owner',
  columns: {#collection, #documentId},
)
@TableIndex(name: 'idx_media_references_media_id', columns: {#mediaId})
class MediaReferencesTable extends Table {
  TextColumn get id => text()();
  TextColumn get mediaId => text()();
  TextColumn get collection => text()();
  TextColumn get documentId => text()();

  /// [MediaFacet] by `name`.
  TextColumn get facet => text().withDefault(const Constant('gallery'))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  IntColumn get displayWidthPx => integer().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// One kind of thing the user ranks, and the whole shape of it: scales,
/// child units, image surfaces, and the two field templates.
///
/// The templates are JSON rather than rows of their own because a template is
/// never read apart from its category, and a field removed from one has to
/// survive as an orphan the editor can offer back — a table would either lose
/// it or need a tombstone column doing the same job with more moving parts.
class RankingCategoriesTable extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  IntColumn get colorValue => integer()();

  /// Key into `rankingCategoryIcons`, not a code point: the icon package is
  /// free to move those between versions.
  TextColumn get iconKey => text().withDefault(const Constant('star'))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  BoolColumn get childUnitsEnabled =>
      boolean().withDefault(const Constant(false))();
  TextColumn get childUnitLabel =>
      text().withDefault(const Constant('Episode'))();
  BoolColumn get imagesOnParent =>
      boolean().withDefault(const Constant(true))();
  BoolColumn get imagesOnChild =>
      boolean().withDefault(const Constant(false))();
  IntColumn get parentScoreMax => integer().withDefault(const Constant(5))();
  IntColumn get childScoreMax => integer().withDefault(const Constant(5))();

  /// [RankingScorePrecision] by `name`. Replaced the two half-step booleans in
  /// schema 100, which had no way to spell a tenth.
  TextColumn get parentScorePrecision =>
      text().withDefault(const Constant('half'))();
  TextColumn get childScorePrecision =>
      text().withDefault(const Constant('half'))();
  TextColumn get parentTemplateJson =>
      text().withDefault(const Constant('[]'))();
  TextColumn get childTemplateJson =>
      text().withDefault(const Constant('[]'))();

  /// The ranked list's sort, per category. Lives here rather than in a page
  /// prefs table so it syncs with the category it belongs to.
  TextColumn get sortMode =>
      text().withDefault(const Constant('overallScore'))();
  TextColumn get sortFieldId => text().nullable()();
  BoolColumn get sortAscending =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get locationEnabled =>
      boolean().withDefault(const Constant(false))();

  /// Whether entries carry a "where I stopped" bookmark on one of their
  /// units. Only offered while [childUnitsEnabled].
  BoolColumn get progressEnabled =>
      boolean().withDefault(const Constant(false))();

  /// Whether entries, and units, carry a repeat count. See `RankingCount`.
  BoolColumn get parentCountEnabled =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get childCountEnabled =>
      boolean().withDefault(const Constant(false))();

  /// Set = hidden from the picker and view-only. Not [deletedAt]: archiving
  /// does not cascade.
  DateTimeColumn get archivedAt => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// One tracked entry. A null [overallScore] is the whole of what "unranked"
/// means, so the page's two sections can never disagree with the data.
@TableIndex(name: 'idx_ranking_parents_category', columns: {#categoryId})
class RankingParentsTable extends Table {
  TextColumn get id => text()();
  TextColumn get categoryId => text()();
  TextColumn get title => text()();
  RealColumn get overallScore => real().nullable()();
  TextColumn get notes => text().withDefault(const Constant(''))();

  /// `fieldId -> {score?, notes?}` against the category's parent template.
  TextColumn get fieldValuesJson => text().withDefault(const Constant('{}'))();

  /// Structured classification tags, as a JSON array of names without the
  /// leading `#`. A column rather than a join table: they are only ever read
  /// with the parent they hang off, and the one query anyone wants of them is
  /// "what does this category use", which is a scan of parents either way.
  TextColumn get tagsJson => text().withDefault(const Constant('[]'))();

  /// The entry's `RankingLocation`s as a JSON array. A column for the reason
  /// [tagsJson] is one: they are only read with their parent, and the map
  /// reads parents anyway.
  TextColumn get locationsJson => text().withDefault(const Constant('[]'))();

  /// The unit the user stopped in, and how far into it. One pointer on the
  /// entry rather than a flag per unit, so there can never be two.
  TextColumn get progressChildId => text().nullable()();
  IntColumn get progressSeconds => integer().nullable()();

  /// [RankingStatus] by `name`. Only read while unranked.
  TextColumn get status => text().withDefault(const Constant('queued'))();
  BoolColumn get starred => boolean().withDefault(const Constant(false))();
  IntColumn get queueSortOrder => integer().withDefault(const Constant(0))();

  /// `stampKey -> ISO instant`, one per field — see `RankingFieldStamps`.
  TextColumn get fieldUpdatedAtJson =>
      text().withDefault(const Constant('{}'))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// One device's net change to an entry's or unit's repeat count. See
/// `RankingCount`.
@TableIndex(name: 'idx_ranking_counts_entry', columns: {#entryId})
class RankingCountsTable extends Table {
  TextColumn get id => text()();
  TextColumn get entryId => text()();
  TextColumn get deviceId => text()();
  IntColumn get delta => integer()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// One unit under a parent — an episode, a dish. Flat, ordered by
/// [sortOrder] alone.
@TableIndex(name: 'idx_ranking_children_parent', columns: {#parentId})
class RankingChildrenTable extends Table {
  TextColumn get id => text()();
  TextColumn get parentId => text()();
  TextColumn get name => text()();
  RealColumn get overallScore => real().nullable()();
  TextColumn get notes => text().withDefault(const Constant(''))();
  TextColumn get fieldValuesJson => text().withDefault(const Constant('{}'))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  /// Same as [RankingParentsTable.fieldUpdatedAtJson].
  TextColumn get fieldUpdatedAtJson =>
      text().withDefault(const Constant('{}'))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// One tab of the LeetCode cheat sheet. [languageKey] is a
/// `leetCodeCodeLanguages` key or null — null means "no highlighting",
/// which is what makes a "Patterns" or "Big-O" tab legal.
class LeetCodeCheatTabsTable extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get languageKey => text().nullable()();
  RealColumn get position => real()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// One section heading under a tab. Exactly one level of these — the sheet has
/// no sub-sections.
@TableIndex(name: 'idx_leetcode_cheat_sections_tab', columns: {#tabId})
class LeetCodeCheatSectionsTable extends Table {
  TextColumn get id => text()();
  TextColumn get tabId => text()();
  TextColumn get name => text()();
  RealColumn get position => real()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// One command, what it does, and optionally its complexity.
///
/// A record per entry rather than a blob per section: two devices editing
/// different commands — the realistic case by a wide margin — then never
/// conflict at all, which is what lets the sheet skip the character-level CRDT.
@TableIndex(name: 'idx_leetcode_cheat_entries_section', columns: {#sectionId})
class LeetCodeCheatEntriesTable extends Table {
  TextColumn get id => text()();
  TextColumn get sectionId => text()();
  TextColumn get command => text()();

  /// Null, not empty string, when unset — a row without one collapses its
  /// label column rather than drawing an empty one.
  TextColumn get label => text().nullable()();
  TextColumn get description => text().withDefault(const Constant(''))();

  /// Null, not empty string, when unset — the badge's presence is the flag.
  TextColumn get complexity => text().nullable()();
  RealColumn get position => real()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// A Gaia chat (GAIA_HLD.md §8). Its messages are their own records, so a
/// chat document stays small however long the conversation runs.
class GaiaChatsTable extends Table {
  TextColumn get id => text()();
  TextColumn get title => text()();
  DateTimeColumn get lastMessageAt => dateTime()();
  BoolColumn get pinned => boolean().withDefault(const Constant(false))();

  /// `{sessionKey: {sessionId, lastSeq}}`, one native CLI session per device,
  /// adapter and account — see `gaiaSessionKey`.
  TextColumn get agentSessionsJson =>
      text().withDefault(const Constant('{}'))();

  /// The tier it last used (`GaiaTier.name`); null before its first message.
  TextColumn get tier => text().nullable()();

  /// The last message the memory curator read (GAIA_HLD.md §11).
  IntColumn get curatedSeq => integer().withDefault(const Constant(-1))();

  /// Drain mode (GAIA_HLD.md §13).
  BoolColumn get drain => boolean().withDefault(const Constant(false))();

  /// `{deviceId: {seeScreen, at}}` (GAIA_HLD.md §8, §15.6).
  TextColumn get grantsJson => text().withDefault(const Constant('{}'))();

  /// A fork's native session not made yet, as `GaiaForkRecord` JSON
  /// (GAIA_FORKING_HLD.md §5.3). This device's alone: never synced.
  TextColumn get forkJson => text().nullable()();

  /// The original chat a fork was made from (GAIA_FORKING_HLD.md §7).
  TextColumn get forkOf => text().nullable()();

  /// `[{from, to, forkId, by}]`, the messages rewinds dropped
  /// (GAIA_REWIND_HLD.md §5).
  TextColumn get rewindsJson => text().withDefault(const Constant('[]'))();

  /// The project it's in (GAIA_PROJECTS_HLD.md §2); null for none.
  TextColumn get projectId => text().nullable()();

  /// What it's about, for `project_chats` (GAIA_PROJECTS_HLD.md §5.5).
  TextColumn get summary => text().nullable()();

  /// The last message [summary] covers.
  IntColumn get summarizedSeq => integer().withDefault(const Constant(-1))();

  /// Where it was dragged to in the sidebar, and when (`GaiaChat.order`).
  RealColumn get listOrder => real().nullable()();
  DateTimeColumn get orderedAt => dateTime().nullable()();

  /// When it was archived (`GaiaChat.archivedAt`).
  DateTimeColumn get archivedAt => dateTime().nullable()();

  /// When `/temp` made it temporary (GAIA_TEMP_HLD.md §2).
  DateTimeColumn get temporaryAt => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// A named group of Gaia chats (GAIA_PROJECTS_HLD.md §2).
class GaiaProjectsTable extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();

  /// `{deviceId: path}`, its folder on each device (GAIA_PROJECTS_HLD.md §4).
  TextColumn get foldersJson => text().withDefault(const Constant('{}'))();

  /// Where it was dragged to in the sidebar, and when (`GaiaProject.order`).
  RealColumn get listOrder => real().nullable()();
  DateTimeColumn get orderedAt => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// A Gaia routine (GAIA_ROUTINES_HLD.md §5.1), its fields as `GaiaRoutine`'s
/// JSON.
class GaiaRoutinesTable extends Table {
  TextColumn get id => text()();
  TextColumn get bodyJson => text()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// A run of a Gaia routine (GAIA_ROUTINES_HLD.md §5.2), its fields as
/// `GaiaRoutineRun`'s JSON.
class GaiaRunsTable extends Table {
  TextColumn get id => text()();
  TextColumn get bodyJson => text()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// A queued Gaia prompt (GAIA_HLD.md §13): a chat's, or the global queue's
/// when [chatId] is null.
class GaiaQueueTable extends Table {
  TextColumn get id => text()();
  TextColumn get chatId => text().nullable()();
  TextColumn get body => text()();
  RealColumn get sortOrder => real()();
  DateTimeColumn get consumedAt => dateTime().nullable()();
  TextColumn get signer => text().nullable()();
  TextColumn get signature => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// One message of a Gaia chat, in `seq` order. Immutable once it stops
/// streaming, apart from soft delete.
@TableIndex(name: 'idx_gaia_messages_chat', columns: {#chatId, #seq})
class GaiaMessagesTable extends Table {
  TextColumn get id => text()();
  TextColumn get chatId => text()();
  IntColumn get seq => integer()();
  TextColumn get role => text()();

  /// The ordered `parts[]` as JSON.
  TextColumn get partsJson => text()();
  TextColumn get status => text()();
  TextColumn get model => text().nullable()();

  /// The adapter that wrote a reply.
  TextColumn get adapter => text().nullable()();

  /// The account that wrote a reply; null from before accounts.
  TextColumn get account => text().nullable()();
  TextColumn get error => text().nullable()();
  BoolColumn get needsInput => boolean().withDefault(const Constant(false))();

  /// The session's context when a reply finished, in tokens.
  IntColumn get contextTokens => integer().nullable()();

  /// The reply's model's context window, in tokens.
  IntColumn get contextWindow => integer().nullable()();

  /// A fork's copy: the message it was first copied from
  /// (GAIA_FORKING_HLD.md §2).
  TextColumn get origin => text().nullable()();

  /// The title of the chapter the message starts (GAIA_CHAPTERS_HLD.md §3).
  TextColumn get chapter => text().nullable()();

  /// Sent as a command the CLI runs itself (BUG-799).
  BoolColumn get nativeCommand =>
      boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// A side question about a Gaia chat (GAIA_BTW_HLD.md §2): never one of its
/// messages. Immutable once it stops streaming, apart from soft delete.
@TableIndex(name: 'idx_gaia_btw_chat', columns: {#chatId, #createdAt})
class GaiaBtwTable extends Table {
  TextColumn get id => text()();
  TextColumn get chatId => text()();
  TextColumn get question => text()();
  TextColumn get answer => text().withDefault(const Constant(''))();
  TextColumn get status => text()();
  TextColumn get error => text().nullable()();

  /// The chat's last message it saw as the chat's history; -1 for none.
  IntColumn get anchorSeq => integer()();

  /// The device that answered it, and that device's name.
  TextColumn get deviceId => text()();
  TextColumn get device => text().withDefault(const Constant(''))();
  TextColumn get tier => text().nullable()();
  TextColumn get model => text().nullable()();
  TextColumn get adapter => text().nullable()();
  TextColumn get account => text().nullable()();

  /// `GaiaBtwSession` as JSON: its own CLI session, for forking it; null
  /// for none.
  TextColumn get sessionJson => text().nullable()();

  /// Its quotes' parts as a JSON list; null for none.
  TextColumn get quotesJson => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Gaia's settings: one row, `GaiaSettings.singletonId`.
class GaiaSettingsTable extends Table {
  TextColumn get id => text()();
  TextColumn get gaiaMd => text().withDefault(const Constant(''))();
  BoolColumn get notifyOnDone => boolean().withDefault(const Constant(true))();

  /// `[GaiaAgent]` as JSON; null for the defaults.
  TextColumn get agentsJson => text().nullable()();

  /// `{tier: agentId}`; null for the defaults.
  TextColumn get tiersJson => text().nullable()();
  TextColumn get lastTier => text().withDefault(const Constant('standard'))();

  /// Null for the last used tier.
  TextColumn get defaultTier => text().nullable()();
  TextColumn get claudeConfigDir => text().withDefault(const Constant(''))();

  /// `[GaiaAccount]` as JSON (§6.1).
  TextColumn get accountsJson => text().withDefault(const Constant('[]'))();

  /// `{adapter: accountId}` as JSON (§6.5).
  TextColumn get currentAccountsJson =>
      text().withDefault(const Constant('{}'))();
  TextColumn get utilityModel =>
      text().withDefault(const Constant(kGaiaDefaultUtilityModel))();
  BoolColumn get autoRoute => boolean().withDefault(const Constant(true))();
  TextColumn get routerRubric => text().withDefault(const Constant(''))();

  /// `[GaiaCommand]` as JSON.
  TextColumn get commandsJson => text().withDefault(const Constant('[]'))();

  /// `{keybind: combo}` as JSON.
  TextColumn get keybindsJson => text().withDefault(const Constant('{}'))();
  BoolColumn get windowContext => boolean().withDefault(const Constant(true))();

  /// A JSON list of names and hosts; null for the defaults.
  TextColumn get contextExclusionsJson => text().nullable()();
  BoolColumn get autoAcceptCurator =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get splitGaiaRight =>
      boolean().withDefault(const Constant(false))();
  TextColumn get userName => text().withDefault(const Constant(''))();
  IntColumn get memoryAlertAt => integer().withDefault(const Constant(100))();
  BoolColumn get tidyMemories => boolean().withDefault(const Constant(false))();
  TextColumn get tidyMemoriesDevice => text().withDefault(const Constant(''))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// A Gaia chat's unsent draft (GAIA_HLD.md §9.3), by its chat's id, or
/// `GaiaDraft.newChatId` for a new chat's.
class GaiaDraftsTable extends Table {
  TextColumn get id => text()();
  TextColumn get body => text().withDefault(const Constant(''))();
  IntColumn get caret => integer().withDefault(const Constant(-1))();

  /// `[GaiaDraftImageRecord]` as JSON.
  TextColumn get imagesJson => text().withDefault(const Constant('[]'))();

  /// `[GaiaFilePart]` as JSON.
  TextColumn get filesJson => text().withDefault(const Constant('[]'))();

  /// `[GaiaPastePart]` as JSON.
  TextColumn get pastesJson => text().withDefault(const Constant('[]'))();

  /// `[GaiaQuotePart]` as JSON.
  TextColumn get quotesJson => text().withDefault(const Constant('[]'))();

  /// The new chat's draft only (`GaiaDraft.projectId`, `.temporary`).
  TextColumn get projectId => text().nullable()();
  BoolColumn get temporary => boolean().withDefault(const Constant(false))();

  /// `GaiaTier.name` picked for the next message; null for none.
  TextColumn get tier => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// One of Gaia's memories (GAIA_HLD.md §11).
class GaiaMemoriesTable extends Table {
  TextColumn get id => text()();
  TextColumn get body => text()();

  /// A JSON list.
  TextColumn get tagsJson => text().withDefault(const Constant('[]'))();
  TextColumn get sourceChatId => text().nullable()();

  /// `GaiaMemoryStatus.name`.
  TextColumn get status => text()();

  /// The project it belongs to (GAIA_PROJECTS_HLD.md §6); null for global.
  TextColumn get projectId => text().nullable()();

  /// A JSON list of the topics it's in (GAIA_MEMORY_TOPICS_HLD.md §3.1).
  TextColumn get topicIdsJson => text().withDefault(const Constant('[]'))();

  /// In every session's system prompt (GAIA_MEMORY_TOPICS_HLD.md §3.3).
  BoolColumn get pinned => boolean().withDefault(const Constant(false))();

  /// `{name, parentId}`, a new topic offered for it; null for none.
  TextColumn get suggestedTopicJson => text().nullable()();

  /// For a proposal, the memory it would update
  /// (GAIA_MEMORY_TOPICS_HLD.md §27.3); null for none.
  TextColumn get replacesId => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// A topic Gaia's memories are filed under (GAIA_MEMORY_TOPICS_HLD.md §3.1).
class GaiaMemoryTopicsTable extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();

  /// Its parent; null for a root topic.
  TextColumn get parentId => text().nullable()();

  /// The project it belongs to while they're linked (§7).
  TextColumn get projectId => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Which memories were recalled in which chat, on this device only
/// (GAIA_MEMORY_TOPICS_HLD.md §3.3): what pin suggestions count.
class GaiaRecallHistoryTable extends Table {
  TextColumn get memoryId => text()();
  TextColumn get chatId => text()();
  DateTimeColumn get recalledAt => dateTime()();

  @override
  Set<Column> get primaryKey => {memoryId, chatId};
}

/// What this device remembers about the Memories tab's suggestions
/// (GAIA_MEMORY_TOPICS_HLD.md §23): a memory the curator flagged as a pin,
/// a pin suggestion put off with Not now until [until], and two topics
/// kept apart. Local, like the recall history the pin suggestions count.
class GaiaMemoryHintsTable extends Table {
  TextColumn get kind => text()();
  TextColumn get subject => text()();
  DateTimeColumn get until => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {kind, subject};
}

/// The weekly sweep's suggestions (GAIA_MEMORY_TOPICS_HLD.md §27.4), shown
/// on the desktop that ran it. Local, like the hints.
class GaiaMemorySuggestionsTable extends Table {
  TextColumn get id => text()();
  TextColumn get kind => text()();
  TextColumn get memoryIdsJson => text().withDefault(const Constant('[]'))();
  TextColumn get topicIdsJson => text().withDefault(const Constant('[]'))();
  TextColumn get body => text().nullable()();
  TextColumn get why => text().nullable()();
  TextColumn get placementJson => text().nullable()();
  DateTimeColumn get madeAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

@DriftDatabase(
  // Gaia's message search (GAIA_HLD.md §17), an FTS5 table. Declared to drift
  // rather than created by hand, so it is in `allTables` and an account
  // wipe empties it with everything else.
  include: {'gaia_search.drift'},
  tables: [
    JournalsTable,
    JournalEntriesTable,
    DreamEntriesTable,
    TodoListsTable,
    TodoTasksTable,
    TodoTaskCompletionsTable,
    CalendarsTable,
    CalendarEventsTable,
    TrackersTable,
    TrackerValuesTable,
    CounterAdjustmentsTable,
    SettingsTable,
    TagColorsTable,
    SyncConflictsTable,
    PendingUploadsTable,
    TransactionsTable,
    SubscriptionsTable,
    BudgetsTable,
    FinanceCategoriesTable,
    AssetsTable,
    AssetValuationsTable,
    ContributionRoomsTable,
    AssetRoomEventsTable,
    SavingsGoalsTable,
    GoalAllocationsTable,
    PinnedNotesTable,
    SecureNotesTable,
    SecureVaultHeaderTable,
    DismissedNotificationsTable,
    DeviceRegistrationsTable,
    ScheduledReminderRulesTable,
    EntityRemindersTable,
    ReminderDeliveryStatesTable,
    ReminderDeliveryLogsTable,
    CustomWordsTable,
    FlaggedWordsTable,
    CustomQuotesTable,
    SnippetsTable,
    JobExperienceSnippetsTable,
    BucketListItemsTable,
    LeetCodeProblemsTable,
    LeetCodeReviewLogTable,
    StudyFoldersTable,
    StudyDecksTable,
    StudyCardsTable,
    StudyReviewLogTable,
    StudyDeckLinksTable,
    ExercisesTable,
    WorkoutPlansTable,
    WorkoutPlanEntriesTable,
    WorkoutSessionsTable,
    WorkoutSetLogsTable,
    JobApplicationsTable,
    JobStatusEventsTable,
    JobStagesTable,
    JobCompaniesTable,
    JobCategoriesTable,
    JobSeasonsTable,
    MediaAssetsTable,
    MediaReferencesTable,
    VaultBlobsTable,
    PendingRemoteDeletesTable,
    PhotoSeriesTable,
    PhotoSeriesAnglesTable,
    PhotoCheckInsTable,
    PhotoCheckInImagesTable,
    RankingCategoriesTable,
    RankingParentsTable,
    RankingChildrenTable,
    RankingCountsTable,
    LeetCodeCheatTabsTable,
    LeetCodeCheatSectionsTable,
    LeetCodeCheatEntriesTable,
    SyncWatermarksTable,
    GaiaChatsTable,
    GaiaMessagesTable,
    GaiaSettingsTable,
    GaiaDraftsTable,
    GaiaMemoriesTable,
    GaiaQueueTable,
    GaiaBtwTable,
    GaiaProjectsTable,
    GaiaMemoryTopicsTable,
    GaiaRecallHistoryTable,
    GaiaMemoryHintsTable,
    GaiaMemorySuggestionsTable,
    GaiaRoutinesTable,
    GaiaRunsTable,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.e);

  @override
  int get schemaVersion => 214;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    beforeOpen: (details) async {
      if (details.wasCreated) return;
      await _backfillNullBools();
    },
    onUpgrade: (migrator, from, to) async {
      if (from < 2) {
        await migrator.addColumn(
          settingsTable,
          settingsTable.hideCompletedTasks,
        );
      }
      if (from < 3) {
        await _backfillNullBools();
      }
      if (from < 4) {
        await migrator.addColumn(
          journalEntriesTable,
          journalEntriesTable.richBodyJson,
        );
      }
      if (from < 5) {
        await migrator.addColumn(journalsTable, journalsTable.colorValue);
        await migrator.addColumn(todoListsTable, todoListsTable.colorValue);
        await migrator.addColumn(todoTasksTable, todoTasksTable.parentTaskId);
        await migrator.addColumn(todoTasksTable, todoTasksTable.starred);
        await migrator.addColumn(todoTasksTable, todoTasksTable.sortOrder);
        await _backfillNullBools();
      }
      if (from < 6) {
        await migrator.addColumn(settingsTable, settingsTable.deviceId);
        await migrator.addColumn(
          settingsTable,
          settingsTable.weatherLocationLabel,
        );
        await migrator.addColumn(settingsTable, settingsTable.weatherLat);
        await migrator.addColumn(settingsTable, settingsTable.weatherLon);
        await migrator.addColumn(settingsTable, settingsTable.weatherIcon);
        await migrator.addColumn(settingsTable, settingsTable.weatherFetchedAt);
        await migrator.addColumn(
          settingsTable,
          settingsTable.weatherConditionCode,
        );
        await migrator.addColumn(settingsTable, settingsTable.weatherTempC);
      }
      if (from < 7) {
        await migrator.addColumn(
          settingsTable,
          settingsTable.weatherLocationUpdatedAt,
        );
      }
      if (from < 8) {
        await migrator.addColumn(
          settingsTable,
          settingsTable.devUseDirectOpenWeather,
        );
        await migrator.addColumn(
          settingsTable,
          settingsTable.devOpenWeatherApiKey,
        );
      }
      if (from < 9) {
        await migrator.addColumn(
          settingsTable,
          settingsTable.weatherForecastJson,
        );
      }
      if (from < 10) {
        await migrator.addColumn(
          settingsTable,
          settingsTable.weatherChartTempColor,
        );
        await migrator.addColumn(
          settingsTable,
          settingsTable.weatherChartRainColor,
        );
      }
      if (from < 11) {
        await migrator.addColumn(settingsTable, settingsTable.colorPaletteJson);
        await customStatement(
          'UPDATE settings_table SET color_palette_json = ? WHERE color_palette_json IS NULL',
          [encodeColorPaletteJson(defaultColorPalette)],
        );
      }
      if (from < 12) {
        await customStatement(
          'UPDATE settings_table SET todo_hotkey = ? WHERE todo_hotkey = ?',
          [defaultTodoHotkey, legacyTodoHotkey],
        );
        await customStatement(
          'UPDATE settings_table SET journal_hotkey = ? WHERE journal_hotkey = ?',
          [defaultJournalHotkey, legacyJournalHotkey],
        );
      }
      if (from < 13) {
        await migrator.addColumn(
          settingsTable,
          settingsTable.lastViewedJournalId,
        );
      }
      if (from < 14) {
        await migrator.addColumn(
          settingsTable,
          settingsTable.devShowSyncUploads,
        );
        await migrator.addColumn(
          settingsTable,
          settingsTable.devShowSyncDownloads,
        );
      }
      if (from < 15) {
        await migrator.addColumn(
          settingsTable,
          settingsTable.devShowSyncLocalSaves,
        );
      }
      if (from < 16) {
        await migrator.addColumn(
          settingsTable,
          settingsTable.journalEntryListWidth,
        );
      }
      if (from < 17) {
        await migrator.addColumn(
          settingsTable,
          settingsTable.devShowCacheStatus,
        );
      }
      if (from < 18) {
        await migrator.addColumn(
          settingsTable,
          settingsTable.devShowCalendarZoomPrewarm,
        );
      }
      if (from < 19) {
        await migrator.addColumn(
          settingsTable,
          settingsTable.devShowCalendarInstantViewSwitch,
        );
      }
      if (from < 20) {
        // Guard against duplicate-column error if the column was already added
        // by a previous partial migration (e.g. after a hot restart mid-run).
        try {
          await migrator.addColumn(
            settingsTable,
            settingsTable.weatherChartCurveTension,
          );
        } on Exception catch (_) {
          // Column already exists — safe to proceed.
        }
      }
      if (from < 21) {
        await migrator.addColumn(
          settingsTable,
          settingsTable.calendarNavigateLeftKey,
        );
        await migrator.addColumn(
          settingsTable,
          settingsTable.calendarNavigateRightKey,
        );
      }
      if (from < 22) {
        await migrator.addColumn(
          settingsTable,
          settingsTable.lastViewedTodoListId,
        );
        await migrator.addColumn(
          calendarEventsTable,
          calendarEventsTable.recurrence,
        );
      }
      if (from < 23) {
        await migrator.addColumn(todoTasksTable, todoTasksTable.dueDateSetAt);
      }
      if (from < 24) {
        await migrator.addColumn(
          settingsTable,
          settingsTable.devTodoSortDebugLog,
        );
      }
      if (from < 25) {
        await migrator.addColumn(journalsTable, journalsTable.version);
        await migrator.addColumn(
          journalEntriesTable,
          journalEntriesTable.version,
        );
        await migrator.addColumn(todoListsTable, todoListsTable.version);
        await migrator.addColumn(todoTasksTable, todoTasksTable.version);
      }
      if (from < 26) {
        await migrator.addColumn(
          settingsTable,
          settingsTable.devJournalDebugLog,
        );
      }
      if (from < 27) {
        await migrator.createTable(syncConflictsTable);
        await migrator.addColumn(
          settingsTable,
          settingsTable.devForceConflictUi,
        );
      }
      if (from < 28) {
        await migrator.addColumn(
          settingsTable,
          settingsTable.devShowConflictDocumentIds,
        );
      }
      if (from < 29) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.geometricTextureScale,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.geometricTextureIntensity,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.geometricTextureFocalSpread,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.geometricTextureFocalPointX,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.geometricTextureFocalPointY,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.geometricTextureVariationFloor,
        );
      }
      if (from < 30) {
        await migrator.createTable(pendingUploadsTable);
      }
      if (from < 31) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.devShowJournalRemotePullButton,
        );
      }
      if (from < 32) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.devSlowCalendarAnimations,
        );
      }
      if (from < 33) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.navPageOrderJson,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.startupPageMode,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.customStartupPage,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.lastSeenNavPage,
        );
      }
      if (from < 34) {
        await migrator.addColumn(trackersTable, trackersTable.trackingStyle);
      }
      if (from < 35) {
        await migrator.deleteTable('ranking_configs_table');
        await migrator.deleteTable('ranking_values_table');
        await _dropSettingsColumnIfExists(migrator, 'ranking_color_start');
        await _dropSettingsColumnIfExists(migrator, 'ranking_color_end');
      }
      if (from < 36) {
        await migrator.addColumn(trackersTable, trackersTable.starred);
        await migrator.addColumn(trackersTable, trackersTable.sortOrder);
      }
      if (from < 37) {
        await migrator.createTable(calendarsTable);
        await migrator.addColumn(
          calendarEventsTable,
          calendarEventsTable.calendarId,
        );
        final now = DateTime.now().toUtc();
        await into(calendarsTable).insertOnConflictUpdate(
          CalendarsTableCompanion(
            id: const Value(legacyCalendarId),
            name: const Value('Calendar'),
            colorValue: const Value(0xFF7C9EFF),
            createdAt: Value(now),
            updatedAt: Value(now),
          ),
        );
        // Defensive backfill in case the ADD COLUMN default isn't retroactively
        // applied to pre-existing rows on this platform/SQLite version.
        await customStatement(
          'UPDATE calendar_events_table SET calendar_id = ? WHERE calendar_id IS NULL',
          [legacyCalendarId],
        );
      }
      if (from < 38) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.geometricWaveEnabled,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.geometricWaveShape,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.geometricWaveDirectionDegrees,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.geometricWaveSpeed,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.geometricWaveWidth,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.geometricWavePeriod,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.geometricWavePopHoldSeconds,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.geometricWavePopScale,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.geometricWavePopBrightness,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.geometricWaveMaskDensity,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.geometricWaveMaskClusterScale,
        );
      }
      if (from < 39) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.geometricWaveTwinkleSparsity,
        );
      }
      if (from < 40) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.geometricWaveShadowLightDegrees,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.geometricWaveShadowOffset,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.geometricWaveShadowSoftness,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.geometricWaveShadowStrength,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.geometricWavePopBrightnessVariance,
        );
      }
      if (from < 41) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.geometricWaveTiltAmount,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.geometricWaveTiltShading,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.geometricWaveMassLagSeconds,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.geometricWaveMassSpring,
        );
      }
      if (from < 42) {
        // The radiance/light-bleed effect was removed. Schema 41 shipped its
        // two columns, so local DBs that already ran it still carry them.
        await _dropSettingsColumnIfExists(
          migrator,
          'geometric_wave_radiance_strength',
        );
        await _dropSettingsColumnIfExists(
          migrator,
          'geometric_wave_radiance_radius',
        );
      }
      if (from < 43) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.geometricWaveScatterMode,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.geometricWaveScatterLitAmount,
        );
      }
      if (from < 44) {
        // v44 briefly shipped a single combined `show_default_trackers_in_
        // analytics` toggle. It was split into separate grid/calendar toggles
        // in v45, handled below (which also drops the old column).
      }
      if (from < 45) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.showDefaultTrackersInGrid,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.showDefaultTrackersInCalendar,
        );
        // Carry over the old combined preference where it exists, otherwise
        // default both to on. Guarded so it's a no-op when the legacy column
        // was never created.
        final hadLegacy = await customSelect(
          "SELECT 1 FROM pragma_table_info('settings_table') "
          "WHERE name = 'show_default_trackers_in_analytics'",
        ).get();
        if (hadLegacy.isNotEmpty) {
          await customStatement(
            'UPDATE settings_table SET '
            'show_default_trackers_in_grid = '
            'COALESCE(show_default_trackers_in_analytics, 1), '
            'show_default_trackers_in_calendar = '
            'COALESCE(show_default_trackers_in_analytics, 1)',
          );
          await _dropSettingsColumnIfExists(
            migrator,
            'show_default_trackers_in_analytics',
          );
        }
        // Ensure non-null values even if the columns pre-existed from branch
        // churn (which skips the ADD COLUMN that applies the Dart default).
        await customStatement(
          'UPDATE settings_table SET show_default_trackers_in_grid = 1 '
          'WHERE show_default_trackers_in_grid IS NULL',
        );
        await customStatement(
          'UPDATE settings_table SET show_default_trackers_in_calendar = 1 '
          'WHERE show_default_trackers_in_calendar IS NULL',
        );
      }
      if (from < 46) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.todoCompletedSectionExpanded,
        );
      }
      if (from < 47) {
        await migrator.createTable(transactionsTable);
      }
      if (from < 48) {
        await migrator.createTable(subscriptionsTable);
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.showAnnualizedSubscriptionCost,
        );
      }
      if (from < 49) {
        await migrator.createTable(budgetsTable);
      }
      if (from < 50) {
        await migrator.createTable(financeCategoriesTable);
        await migrator.createTable(assetsTable);
        await migrator.createTable(assetValuationsTable);
      }
      if (from < 51) {
        await migrator.createTable(savingsGoalsTable);
        await migrator.createTable(goalAllocationsTable);
      }
      if (from < 52) {
        await _addSettingsColumnIfNotExists(migrator, settingsTable.themeMode);
        await _addSettingsColumnIfNotExists(migrator, settingsTable.petalColor);
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.petalMaxCount,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.petalFallSpeed,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.petalWindFrequency,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.petalWindStrength,
        );
      }
      if (from < 53) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.devShowFpsCounter,
        );
      }
      if (from < 54) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.minorPetalColorsJson,
        );
      }
      if (from < 55) {
        await migrator.createTable(dreamEntriesTable);
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.dreamSplitWidth,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.showDreamStatistics,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.dreamNotesPinned,
        );
      }
      if (from < 56) {
        await migrator.createTable(pinnedNotesTable);
        await migrator.createTable(dismissedNotificationsTable);
      }
      if (from < 57) {
        // Drift has always serialised DateTime as unix seconds (integer) by
        // default.  Switch to ISO-8601 text storage so that sub-second
        // precision is preserved end-to-end.  This migration rewrites every
        // existing integer timestamp in place; new writes go through the text
        // path once build_runner regenerates app_database.g.dart with the
        // store_date_time_values_as_text: true option from build.yaml.
        //
        // The WHERE typeof(col) = 'integer' guard makes the update idempotent:
        // if the column already holds a text value (e.g. the migration was
        // partially applied on a dev build), the row is skipped rather than
        // double-converted.
        await _migrateUnixSecondsToIsoText();
      }
      if (from < 58) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.devDisableCache,
        );
      }
      if (from < 59) {
        await migrator.createTable(customWordsTable);
      }
      if (from < 60) {
        await _addSettingsColumnIfNotExists(migrator, settingsTable.birthDate);
        await migrator.createTable(bucketListItemsTable);
      }
      if (from < 61) {
        await migrator.createTable(leetCodeProblemsTable);
      }
      if (from < 62) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.leetcodeUsername,
        );
      }
      if (from < 63) {
        await migrator.createTable(studyFoldersTable);
        await migrator.createTable(studyDecksTable);
        await migrator.createTable(studyCardsTable);
        await migrator.createTable(studyReviewLogTable);
        await _addSettingsColumnIfNotExists(migrator, settingsTable.srsFailKey);
        await _addSettingsColumnIfNotExists(migrator, settingsTable.srsHardKey);
        await _addSettingsColumnIfNotExists(migrator, settingsTable.srsGoodKey);
        await _addSettingsColumnIfNotExists(migrator, settingsTable.srsEasyKey);
      }
      if (from < 64) {
        // Guard against duplicate-column error: anyone upgrading from below
        // 63 already gets colorValue from the from-<63 createTable step
        // above, since that step builds the table from its current (not
        // historical) column set.
        await _addColumnIfNotExists(
          migrator,
          'study_folders_table',
          studyFoldersTable,
          studyFoldersTable.colorValue,
        );
        await _addColumnIfNotExists(
          migrator,
          'study_decks_table',
          studyDecksTable,
          studyDecksTable.colorValue,
        );
      }
      if (from < 65) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.journalShowAllEntries,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.todoShowAllTasks,
        );
        // The journal page used to record the all-journals view by writing the
        // sentinel 'ALL_JOURNALS' into last_viewed_journal_id, which overwrote
        // the id of the journal actually last open. Split the two facts apart;
        // the concrete id is unrecoverable for these rows, so it goes null and
        // the page falls back to the default journal exactly once.
        await customStatement(
          "UPDATE settings_table SET journal_show_all_entries = 1, "
          "last_viewed_journal_id = NULL "
          "WHERE last_viewed_journal_id = 'ALL_JOURNALS'",
        );
      }
      // No step 66: it added a `global_sort_order` column to todo_tasks_table
      // to remember drags in the "All tasks" view. That view derives its order
      // instead (see `resolveGlobalTaskOrder`) and is not reorderable, so the
      // column is gone. Databases that already took step 66 keep the unused
      // column — Drift names columns explicitly, so a stray nullable one is
      // inert, and dropping it would cost a table rebuild for nothing.
      if (from < 67) {
        await migrator.createTable(exercisesTable);
        await migrator.createTable(workoutPlansTable);
        await migrator.createTable(workoutPlanEntriesTable);
        await migrator.createTable(workoutSessionsTable);
        await migrator.createTable(workoutSetLogsTable);
        await _addSettingsColumnIfNotExists(migrator, settingsTable.weightUnit);
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.workoutRestTimerEnabled,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.workoutRestSeconds,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.showWorkoutsOnCalendar,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.showWorkoutStatistics,
        );
      }
      if (from < 68) {
        // Targets moved off the placement and onto the movement, so editing
        // a lift's weight changes it on every day of every plan at once.
        await _addColumnIfNotExists(
          migrator,
          'exercises_table',
          exercisesTable,
          exercisesTable.targetSets,
        );
        await _addColumnIfNotExists(
          migrator,
          'exercises_table',
          exercisesTable,
          exercisesTable.targetReps,
        );
        await _addColumnIfNotExists(
          migrator,
          'exercises_table',
          exercisesTable,
          exercisesTable.targetWeightKg,
        );
        // Only a database that actually reached v67 has the old per-entry
        // columns to carry over; one upgrading from further back had its
        // plan-entry table created above from the current (column-less)
        // schema, and reading them would be a SQL error.
        if (from >= 67) {
          await customStatement(kWorkoutTargetBackfillSql);
          // Rebuilds the table from its current schema, dropping the three
          // columns that no longer exist in Dart.
          await migrator.alterTable(TableMigration(workoutPlanEntriesTable));
        }
      }
      if (from < 69) {
        await _addColumnIfNotExists(
          migrator,
          'settings_table',
          settingsTable,
          settingsTable.vimModeEnabled,
        );
      }
      if (from < 70) {
        await migrator.createTable(customQuotesTable);
      }
      if (from < 71) {
        await _addColumnIfNotExists(
          migrator,
          'pending_uploads_table',
          pendingUploadsTable,
          pendingUploadsTable.failureReason,
        );
      }
      if (from < 72) {
        for (final column in [
          leetCodeProblemsTable.interval,
          leetCodeProblemsTable.ease,
          leetCodeProblemsTable.dueAt,
          leetCodeProblemsTable.reviewCount,
        ]) {
          await _addColumnIfNotExists(
            migrator,
            'leet_code_problems_table',
            leetCodeProblemsTable,
            column,
          );
        }
      }
      if (from < 73) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.showNeetCode150,
        );
      }
      if (from < 74) {
        await _addColumnIfNotExists(
          migrator,
          'leet_code_problems_table',
          leetCodeProblemsTable,
          leetCodeProblemsTable.description,
        );
      }
      if (from < 75) {
        await _addColumnIfNotExists(
          migrator,
          'leet_code_problems_table',
          leetCodeProblemsTable,
          leetCodeProblemsTable.examplesJson,
        );
      }
      // Everything the sync layer needs from the collections that used to be
      // local-only: a version/updatedAt pair to order two devices' edits, and
      // a deletedAt so a removal can travel instead of the row reappearing on
      // the next pull.
      if (from < 76) {
        await _addColumnIfNotExists(
          migrator,
          'calendar_events_table',
          calendarEventsTable,
          calendarEventsTable.version,
        );
        await _addColumnIfNotExists(
          migrator,
          'trackers_table',
          trackersTable,
          trackersTable.version,
        );
        await _addColumnIfNotExists(
          migrator,
          'tracker_values_table',
          trackerValuesTable,
          trackerValuesTable.version,
        );
        // The non-null `updatedAt` columns can't go through addColumn: their
        // schema default is CURRENT_TIMESTAMP, and SQLite rejects ADD COLUMN
        // with a non-constant default outright. They're added with a constant
        // instead and then seeded from the timestamp each table already has,
        // so a migrated row's "last changed" is its real age rather than the
        // moment of the upgrade.
        await _addTimestampColumnIfNotExists(
          'pinned_notes_table',
          'updated_at',
          seedFrom: 'created_at',
        );
        for (final column in [
          pinnedNotesTable.version,
          pinnedNotesTable.deletedAt,
        ]) {
          await _addColumnIfNotExists(
            migrator,
            'pinned_notes_table',
            pinnedNotesTable,
            column,
          );
        }
        await _addTimestampColumnIfNotExists(
          'dismissed_notifications_table',
          'updated_at',
          seedFrom: 'dismissed_at',
        );
        for (final column in [
          dismissedNotificationsTable.version,
          dismissedNotificationsTable.deletedAt,
        ]) {
          await _addColumnIfNotExists(
            migrator,
            'dismissed_notifications_table',
            dismissedNotificationsTable,
            column,
          );
        }
        for (final column in [
          bucketListItemsTable.version,
          bucketListItemsTable.deletedAt,
        ]) {
          await _addColumnIfNotExists(
            migrator,
            'bucket_list_items_table',
            bucketListItemsTable,
            column,
          );
        }
        // Tag colors and custom words have no timestamp of their own to seed
        // from, so migrated rows start at the epoch: the oldest possible
        // edit, which any real change on any device then wins against.
        await _addTimestampColumnIfNotExists('tag_colors_table', 'updated_at');
        await _addColumnIfNotExists(
          migrator,
          'tag_colors_table',
          tagColorsTable,
          tagColorsTable.version,
        );
        await _addTimestampColumnIfNotExists(
          'custom_words_table',
          'created_at',
        );
        await _addTimestampColumnIfNotExists(
          'custom_words_table',
          'updated_at',
        );
        for (final column in [
          customWordsTable.version,
          customWordsTable.deletedAt,
        ]) {
          await _addColumnIfNotExists(
            migrator,
            'custom_words_table',
            customWordsTable,
            column,
          );
        }
        await _addSettingsColumnIfNotExists(migrator, settingsTable.updatedAt);
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.syncBackfillVersion,
        );
      }
      if (from < 77) {
        await _addColumnIfNotExists(
          migrator,
          'leet_code_problems_table',
          leetCodeProblemsTable,
          leetCodeProblemsTable.solutionsJson,
        );
        await _foldLeetCodeSolutionColumns();
      }
      if (from < 78) {
        await _addColumnIfNotExists(
          migrator,
          'sync_conflicts_table',
          syncConflictsTable,
          syncConflictsTable.reason,
        );
      }
      if (from < 79) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.snippetsEnabled,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.snippetExpandKey,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.snippetsJson,
        );
      }
      if (from < 80) {
        for (final column in [
          settingsTable.leetCodeHideDifficulty,
          settingsTable.leetCodeHideTags,
          settingsTable.leetCodeHideQuestionName,
          settingsTable.leetCodeHideDescription,
          settingsTable.leetCodeHideExamples,
          settingsTable.leetCodeHideComplexity,
          settingsTable.leetCodeHideCode,
        ]) {
          await _addSettingsColumnIfNotExists(migrator, column);
        }
      }
      if (from < 81) {
        for (final column in [
          journalsTable.showMood,
          journalsTable.showWeather,
          journalsTable.showQuotes,
          journalsTable.includeInAllView,
        ]) {
          await _addColumnIfNotExists(
            migrator,
            'journals_table',
            journalsTable,
            column,
          );
        }
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.defaultJournalId,
        );
      }
      if (from < 82) {
        await _addColumnIfNotExists(
          migrator,
          'todo_lists_table',
          todoListsTable,
          todoListsTable.includeInAllView,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.defaultTodoListId,
        );
      }
      if (from < 83) {
        for (final column in [
          calendarEventsTable.recurrenceEndDate,
          calendarEventsTable.exceptionDates,
          calendarEventsTable.recurrenceParentId,
          calendarEventsTable.recurrenceDate,
        ]) {
          await _addColumnIfNotExists(
            migrator,
            'calendar_events_table',
            calendarEventsTable,
            column,
          );
        }
        for (final column in [
          todoTasksTable.recurrence,
          todoTasksTable.recurrenceAnchor,
        ]) {
          await _addColumnIfNotExists(
            migrator,
            'todo_tasks_table',
            todoTasksTable,
            column,
          );
        }
      }
      if (from < 84) {
        await migrator.createTable(jobApplicationsTable);
        await migrator.createTable(jobStatusEventsTable);
        await migrator.createTable(jobStagesTable);
        await migrator.createTable(jobCompaniesTable);
        await migrator.createTable(jobCategoriesTable);
        await migrator.createTable(jobSeasonsTable);
        for (final column in [
          settingsTable.jobsHiddenColumnsJson,
          settingsTable.jobsIncludeArchived,
        ]) {
          await _addSettingsColumnIfNotExists(migrator, column);
        }
      }
      if (from < 85) {
        await customStatement(kJournalMoodBackfillSql);
      }
      if (from < 86) {
        // preStarSortOrder was written on every star toggle and never read
        // back: unstarring re-places the task from scratch (see _applyUnstar)
        // rather than restoring the recorded position.
        await _dropTodoTaskColumnIfExists(migrator, 'pre_star_sort_order');
        // Declared via @TableIndex, so createAll() covers fresh databases;
        // existing ones need them made here.
        await customStatement(
          'CREATE INDEX IF NOT EXISTS idx_todo_tasks_list_id '
          'ON todo_tasks_table (list_id)',
        );
        await customStatement(
          'CREATE INDEX IF NOT EXISTS idx_todo_tasks_parent_task_id '
          'ON todo_tasks_table (parent_task_id)',
        );
      }
      if (from < 87) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.capsLockIndicatorEnabled,
        );
      }
      if (from < 88) {
        await _addColumnIfNotExists(
          migrator,
          'pending_uploads_table',
          pendingUploadsTable,
          pendingUploadsTable.crdtOverwrite,
        );
      }
      if (from < 89) {
        await _deleteVirtualTrackerValues();
        await _reanchorWeeklyTrackerValuesToMonday();
      }
      if (from < 90) {
        await migrator.createTable(mediaAssetsTable);
        await migrator.createTable(mediaReferencesTable);
        // Declared via @TableIndex, so createAll() covers fresh databases;
        // existing ones need them made here.
        await customStatement(
          'CREATE INDEX IF NOT EXISTS idx_media_assets_content_hash '
          'ON media_assets_table (content_hash)',
        );
        await customStatement(
          'CREATE INDEX IF NOT EXISTS idx_media_references_owner '
          'ON media_references_table (collection, document_id)',
        );
        await customStatement(
          'CREATE INDEX IF NOT EXISTS idx_media_references_media_id '
          'ON media_references_table (media_id)',
        );
        for (final column in [
          settingsTable.mediaRemoteUploadsEnabled,
          settingsTable.mediaRemoteDownloadsEnabled,
          settingsTable.mediaBackgroundPrefetchEnabled,
        ]) {
          await _addSettingsColumnIfNotExists(migrator, column);
        }
      }
      if (from < 91) {
        // Seasons used to *mean* archived — an application was archived iff it
        // carried a season id. Existing seasons come across un-archived, so
        // the applications already filed under one return to the active list
        // and the user archives the cycle themselves when it ends.
        await _addColumnIfNotExists(
          migrator,
          'job_seasons_table',
          jobSeasonsTable,
          jobSeasonsTable.archivedAt,
        );
      }
      if (from < 92) {
        // Left null on every existing stage: an unset colour is what keeps the
        // position-derived one the header already showed, so upgrading does
        // not repaint a pipeline the user never asked to change.
        await _addColumnIfNotExists(
          migrator,
          'job_stages_table',
          jobStagesTable,
          jobStagesTable.colorValue,
        );
      }
      if (from < 93) {
        for (final column in [
          settingsTable.jobProfileLinkedInUrl,
          settingsTable.jobProfileGitHubUrl,
          settingsTable.jobProfilePortfolioUrl,
        ]) {
          await _addSettingsColumnIfNotExists(migrator, column);
        }
      }
      if (from < 94) {
        await migrator.createTable(rankingCategoriesTable);
        await migrator.createTable(rankingParentsTable);
        await migrator.createTable(rankingChildrenTable);
        // Declared via @TableIndex, so createAll() covers fresh databases;
        // existing ones need them made here.
        await customStatement(
          'CREATE INDEX IF NOT EXISTS idx_ranking_parents_category '
          'ON ranking_parents_table (category_id)',
        );
        await customStatement(
          'CREATE INDEX IF NOT EXISTS idx_ranking_children_parent '
          'ON ranking_children_table (parent_id)',
        );
      }
      if (from < 95) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.rankingsCollapsedQueueCategoriesJson,
        );
      }
      if (from < 96) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.lastViewedCalendarId,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.calendarShowAllCalendars,
        );
      }
      if (from < 97) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.leetCodeEnableScratchCode,
        );
      }
      if (from < 98) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.autocorrectEnabled,
        );
      }
      if (from < 99) {
        await _addColumnIfNotExists(
          migrator,
          'job_applications_table',
          jobApplicationsTable,
          jobApplicationsTable.seasonIdsJson,
        );
        await _foldJobApplicationSeasonColumn();
        await _dropJobApplicationColumnIfExists(migrator, 'season_id');
      }
      if (from < 100) {
        await _addColumnIfNotExists(
          migrator,
          'ranking_categories_table',
          rankingCategoriesTable,
          rankingCategoriesTable.parentScorePrecision,
        );
        await _addColumnIfNotExists(
          migrator,
          'ranking_categories_table',
          rankingCategoriesTable,
          rankingCategoriesTable.childScorePrecision,
        );
        await _foldRankingHalfStepColumns();
        await _dropRankingCategoryColumnIfExists(
          migrator,
          'parent_half_steps_enabled',
        );
        await _dropRankingCategoryColumnIfExists(
          migrator,
          'child_half_steps_enabled',
        );
      }
      if (from < 101) {
        await _addColumnIfNotExists(
          migrator,
          'ranking_parents_table',
          rankingParentsTable,
          rankingParentsTable.tagsJson,
        );
      }
      if (from < 102) {
        // The review log used to be append-only. Undoing a grade now takes its
        // row back, which needs a tombstone the delete can win on.
        await _addColumnIfNotExists(
          migrator,
          'study_review_log_table',
          studyReviewLogTable,
          studyReviewLogTable.version,
        );
        await _addColumnIfNotExists(
          migrator,
          'study_review_log_table',
          studyReviewLogTable,
          studyReviewLogTable.deletedAt,
        );
      }
      if (from < 103) {
        await migrator.createTable(flaggedWordsTable);
      }
      // 104 added a calendars_table.show_in_default flag that was replaced by
      // overlay lists before it shipped; only development databases reached
      // it, and this step takes the column back out of them.
      if (from < 105) {
        await _addColumnIfNotExists(
          migrator,
          'calendars_table',
          calendarsTable,
          calendarsTable.overlayCalendarIds,
        );
        final staleFlag = await customSelect(
          "SELECT 1 FROM pragma_table_info('calendars_table') "
          "WHERE name = 'show_in_default'",
        ).get();
        if (staleFlag.isNotEmpty) {
          await customStatement(
            'ALTER TABLE calendars_table DROP COLUMN show_in_default',
          );
        }
      }
      if (from < 106) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.jobExperienceSnippetsJson,
        );
      }
      if (from < 107) {
        await migrator.createTable(studyDeckLinksTable);
      }
      if (from < 108) {
        // Nullable with no backfill: bills whose anchor the old log-payment
        // path already re-anchored have lost their original day of month —
        // Feb 28 is indistinguishable from a bill genuinely due the 28th — so
        // they keep the day they have and simply stop drifting from here.
        await _addColumnIfNotExists(
          migrator,
          'subscriptions_table',
          subscriptionsTable,
          subscriptionsTable.paidThroughDate,
        );
      }
      if (from < 109) {
        // Nullable with no backfill: an old note may name a store, but it may
        // just as well be "Dinner with friends", and there is no telling which.
        await _addColumnIfNotExists(
          migrator,
          'transactions_table',
          transactionsTable,
          transactionsTable.origin,
        );
      }
      if (from < 110) {
        // No backfill: a missing stamp already reads as the row's updatedAt,
        // which is as much as anything knows about when an old field changed.
        await _addColumnIfNotExists(
          migrator,
          'ranking_parents_table',
          rankingParentsTable,
          rankingParentsTable.fieldUpdatedAtJson,
        );
        await _addColumnIfNotExists(
          migrator,
          'ranking_children_table',
          rankingChildrenTable,
          rankingChildrenTable.fieldUpdatedAtJson,
        );
      }
      if (from < 111) {
        // No backfill, as for rankings: a missing stamp already reads as the
        // row's updatedAt.
        await _addColumnIfNotExists(
          migrator,
          'job_applications_table',
          jobApplicationsTable,
          jobApplicationsTable.fieldUpdatedAtJson,
        );
        await _moveJobDatesAppliedToUtcDays();
        await _rekeyJobSeeds('job_stages_table', {
          for (final name in jobSeedStages) name: jobSeedStageId(name),
        });
        await _rekeyJobSeeds('job_companies_table', {
          for (final name in jobSeedCompanies) name: jobSeedCompanyId(name),
        });
        for (final table in [
          'job_stages_table',
          'job_seasons_table',
          'job_categories_table',
        ]) {
          await _renumberTiedJobSortOrders(table);
        }
      }
      if (from < 112) {
        // Additive only: an existing asset is untracked and an existing
        // transaction unlinked, which is what null already reads as.
        await migrator.createTable(contributionRoomsTable);
        await migrator.createTable(assetRoomEventsTable);
        await _addColumnIfNotExists(
          migrator,
          'assets_table',
          assetsTable,
          assetsTable.contributionRoomId,
        );
        await _addColumnIfNotExists(
          migrator,
          'transactions_table',
          transactionsTable,
          transactionsTable.roomEventId,
        );
      }
      if (from < 113) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.editSidePanelWidth,
        );
      }
      if (from < 114) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.customQuotesOnly,
        );
      }
      if (from < 115) {
        await migrator.createTable(snippetsTable);
        await migrator.createTable(jobExperienceSnippetsTable);
        await _moveSnippetListsIntoTables();
      }
      if (from < 116) {
        // This step also added `prescription_mode` and `set_prescriptions_json`
        // to the plan-entry table. v117 moved both onto the movement, so they
        // are no longer Dart columns and cannot be named here; a database that
        // did run v116 still has them, and v117 reads them once before
        // dropping the pair.
        await _addColumnIfNotExists(
          migrator,
          'workout_set_logs_table',
          workoutSetLogsTable,
          workoutSetLogsTable.dropSegmentsJson,
        );
        await _addColumnIfNotExists(
          migrator,
          'workout_set_logs_table',
          workoutSetLogsTable,
          workoutSetLogsTable.plannedDropSegmentsJson,
        );
      }
      if (from < 117) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.workoutLibraryWidth,
        );
        // Set recipes moved off the placement and onto the movement, so a
        // lift's drop sets follow it onto every day it is planned on.
        await _addColumnIfNotExists(
          migrator,
          'exercises_table',
          exercisesTable,
          exercisesTable.prescriptionMode,
        );
        await _addColumnIfNotExists(
          migrator,
          'exercises_table',
          exercisesTable,
          exercisesTable.setPrescriptionsJson,
        );
        // Guarded on the column rather than on `from`: a migration test
        // rewinds `user_version` on a current-schema database, where the old
        // placement columns are already gone and reading them is a SQL error.
        if (await _columnExists(
          'workout_plan_entries_table',
          'set_prescriptions_json',
        )) {
          await customStatement(kWorkoutPrescriptionBackfillSql);
          // Rebuilds the table from its current schema, dropping the two
          // columns that no longer exist in Dart.
          await migrator.alterTable(TableMigration(workoutPlanEntriesTable));
        }
      }
      if (from < 118) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.financeHotkey,
        );
      }
      if (from < 119) {
        await migrator.createTable(deviceRegistrationsTable);
        await migrator.createTable(scheduledReminderRulesTable);
        await migrator.createTable(entityRemindersTable);
        await migrator.createTable(reminderDeliveryStatesTable);
        await migrator.createTable(reminderDeliveryLogsTable);
        // Declared via @TableIndex, so createAll() covers fresh databases;
        // existing ones need it made here.
        await customStatement(
          'CREATE INDEX IF NOT EXISTS idx_reminder_delivery_logs_state_id '
          'ON reminder_delivery_logs_table (delivery_state_id)',
        );
      }
      if (from < 120) {
        // Nothing to backfill: a problem's past reviews were only ever counted,
        // never dated, so the activity chart's reviewed line starts here.
        await migrator.createTable(leetCodeReviewLogTable);
      }
      if (from < 121) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.reminderHotkey,
        );
      }
      if (from < 122) {
        await migrator.createTable(leetCodeCheatTabsTable);
        await migrator.createTable(leetCodeCheatSectionsTable);
        await migrator.createTable(leetCodeCheatEntriesTable);
        // Declared via @TableIndex, so createAll() covers fresh databases;
        // existing ones need them made here.
        await customStatement(
          'CREATE INDEX IF NOT EXISTS idx_leetcode_cheat_sections_tab '
          'ON leet_code_cheat_sections_table (tab_id)',
        );
        await customStatement(
          'CREATE INDEX IF NOT EXISTS idx_leetcode_cheat_entries_section '
          'ON leet_code_cheat_entries_table (section_id)',
        );
        // Device-local, so no backfill: an existing row gets null and '[]',
        // which read as "no tab remembered" and "nothing collapsed".
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.leetCodeCheatLastTabId,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.leetCodeCheatCollapsedSectionsJson,
        );
      }
      // Only a database that was already at 122 needs this: an older one got
      // the table from the block above, and `createTable` builds today's
      // shape with the column already in it.
      //
      // Null for every existing row, which reads as "no label" — the column it
      // feeds collapses, so rows written before this look exactly as they did.
      if (from >= 122 && from < 123) {
        await migrator.addColumn(
          leetCodeCheatEntriesTable,
          leetCodeCheatEntriesTable.label,
        );
      }
      if (from < 124) {
        // Declared via @TableIndex, so createAll() covers fresh databases.
        // Every live-workout read filters set logs by one of these.
        await customStatement(
          'CREATE INDEX IF NOT EXISTS idx_workout_set_logs_session_id '
          'ON workout_set_logs_table (session_id)',
        );
        await customStatement(
          'CREATE INDEX IF NOT EXISTS idx_workout_set_logs_exercise_id '
          'ON workout_set_logs_table (exercise_id)',
        );
      }
      // Every existing journal reads 'off', so nothing resurfaces until the
      // user opts a journal in.
      if (from < 125) {
        await _addColumnIfNotExists(
          migrator,
          'journals_table',
          journalsTable,
          journalsTable.onThisDayCadence,
        );
      }
      // Empty, so the first pull after this is a full one.
      if (from < 126) {
        await migrator.createTable(syncWatermarksTable);
      }
      // Rebuilds the table so `int_value` takes REAL affinity; existing whole
      // numbers copy across unchanged.
      if (from < 127) {
        await migrator.alterTable(TableMigration(trackerValuesTable));
      }
      // Nothing to backfill: when an already-completed task was ticked was
      // never recorded, so its completedAt stays null and the history starts
      // here.
      if (from < 128) {
        await _addColumnIfNotExists(
          migrator,
          'todo_tasks_table',
          todoTasksTable,
          todoTasksTable.completedAt,
        );
        await migrator.createTable(todoTaskCompletionsTable);
      }
      if (from < 129) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.hiddenNavPagesJson,
        );
      }
      // Declared via @TableIndex, so createAll() covers fresh databases;
      // existing ones need it made here.
      if (from < 130) {
        await customStatement(kJournalQuoteUseIndexSql);
      }
      if (from < 131) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.lastViewedRankingCategoryId,
        );
      }
      if (from < 132) {
        await _addColumnIfNotExists(
          migrator,
          'ranking_categories_table',
          rankingCategoriesTable,
          rankingCategoriesTable.locationEnabled,
        );
        await _addColumnIfNotExists(
          migrator,
          'ranking_parents_table',
          rankingParentsTable,
          rankingParentsTable.locationsJson,
        );
      }
      if (from < 133) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.rankingsMapViewCategoriesJson,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.rankingsMapHiddenCategoriesJson,
        );
      }
      // 133 also stored where the rankings map was left; the map now keeps
      // that only for the run, and opens on where the device was last found.
      if (from < 134) {
        await _dropSettingsColumnIfExists(
          migrator,
          'rankings_map_viewport_json',
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.rankingsDeviceLatitude,
        );
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.rankingsDeviceLongitude,
        );
      }
      if (from < 135) {
        await _addColumnIfNotExists(
          migrator,
          'calendar_events_table',
          calendarEventsTable,
          calendarEventsTable.isDone,
        );
      }
      // 135 kept a series' done occurrences as a bare date list, which two
      // devices' edits could only overwrite; 136 keeps a timestamped mark per
      // date so they merge.
      if (from < 136) {
        await _addColumnIfNotExists(
          migrator,
          'calendar_events_table',
          calendarEventsTable,
          calendarEventsTable.doneMarks,
        );
        await _foldCalendarDoneDatesColumn(migrator);
      }
      if (from < 137) {
        await _addColumnIfNotExists(
          migrator,
          'subscriptions_table',
          subscriptionsTable,
          subscriptionsTable.store,
        );
      }
      if (from < 138) {
        await migrator.createTable(counterAdjustmentsTable);
        // Declared via @TableIndex, so createAll() covers fresh databases;
        // existing ones need it made here.
        await customStatement(
          'CREATE INDEX IF NOT EXISTS idx_counter_adjustments_tracker_day '
          'ON counter_adjustments_table (tracker_id, day)',
        );
      }
      if (from < 139) {
        await _addColumnIfNotExists(
          migrator,
          'settings_table',
          settingsTable,
          settingsTable.fieldUpdatedAtJson,
        );
      }
      if (from < 140) {
        await _addColumnIfNotExists(
          migrator,
          'settings_table',
          settingsTable,
          settingsTable.localOwnerUid,
        );
      }
      if (from < 141) {
        await moveStarterExercisesToFixedIds();
      }
      if (from < 142) {
        await _addColumnIfNotExists(
          migrator,
          'ranking_categories_table',
          rankingCategoriesTable,
          rankingCategoriesTable.progressEnabled,
        );
        await _addColumnIfNotExists(
          migrator,
          'ranking_parents_table',
          rankingParentsTable,
          rankingParentsTable.progressChildId,
        );
        await _addColumnIfNotExists(
          migrator,
          'ranking_parents_table',
          rankingParentsTable,
          rankingParentsTable.progressSeconds,
        );
      }
      if (from < 143) {
        await migrator.createTable(rankingCountsTable);
        // Declared via @TableIndex, so createAll() covers fresh databases;
        // createTable doesn't make it.
        await customStatement(
          'CREATE INDEX IF NOT EXISTS idx_ranking_counts_entry '
          'ON ranking_counts_table (entry_id)',
        );
        await _addColumnIfNotExists(
          migrator,
          'ranking_categories_table',
          rankingCategoriesTable,
          rankingCategoriesTable.parentCountEnabled,
        );
        await _addColumnIfNotExists(
          migrator,
          'ranking_categories_table',
          rankingCategoriesTable,
          rankingCategoriesTable.childCountEnabled,
        );
      }
      if (from < 144) {
        await _addColumnIfNotExists(
          migrator,
          'transactions_table',
          transactionsTable,
          transactionsTable.subscriptionId,
        );
        await _addColumnIfNotExists(
          migrator,
          'transactions_table',
          transactionsTable,
          transactionsTable.settlesDueDate,
        );
        await _addColumnIfNotExists(
          migrator,
          'transactions_table',
          transactionsTable,
          transactionsTable.paidThroughBefore,
        );
      }
      if (from < 145) {
        // A development build ran the v144 step before paid_through_before
        // was part of it, leaving databases at 144 without the column (and
        // every transaction insert failing). Re-check all three.
        for (final column in [
          transactionsTable.subscriptionId,
          transactionsTable.settlesDueDate,
          transactionsTable.paidThroughBefore,
        ]) {
          await _addColumnIfNotExists(
            migrator,
            'transactions_table',
            transactionsTable,
            column,
          );
        }
      }
      if (from < 146) {
        // Older builds marked an asset `localOnly` when an upload found no
        // bytes here. Without bytes that now reads as "only on another
        // device", which is never fetched (BUG-261), so they go back to what a
        // pulled asset is. The startup pull re-marks the ones whose document
        // says they really are not in Storage.
        await customStatement(
          "UPDATE media_assets_table SET upload_state = 'uploaded' "
          "WHERE upload_state = 'localOnly' AND download_state != 'present'",
        );
      }
      if (from < 147) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.inboxLogStatsExpanded,
        );
      }
      // 148 added a tracker column for the inbox order, since moved to
      // settings; a database that ran it keeps the unused column.
      if (from < 149) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.inboxTrackerOrderJson,
        );
      }
      if (from < 150) {
        await _addColumnIfNotExists(
          migrator,
          'pinned_notes_table',
          pinnedNotesTable,
          pinnedNotesTable.syncedVersion,
        );
        // A note with nothing waiting in the outbox is in step with the
        // server at its own version. One still owed an upload has no known
        // base, and keeps the later-save-wins rule for that upload rather than
        // being mistaken for a conflict.
        await customStatement(
          'UPDATE pinned_notes_table SET synced_version = version '
          'WHERE id NOT IN (SELECT document_id FROM pending_uploads_table '
          "WHERE collection_name = 'pinned_notes')",
        );
      }
      if (from < 151) {
        await migrator.createTable(secureNotesTable);
        await migrator.createTable(secureVaultHeaderTable);
      }
      if (from < 152) {
        await _addColumnIfNotExists(
          migrator,
          'secure_vault_header_table',
          secureVaultHeaderTable,
          secureVaultHeaderTable.lostNoteCount,
        );
      }
      if (from < 153) {
        for (final column in [
          settingsTable.inboxPinnedNoteOrderJson,
          settingsTable.inboxSecureNoteOrderJson,
        ]) {
          await _addSettingsColumnIfNotExists(migrator, column);
        }
      }
      if (from < 154) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.calendarHotkey,
        );
      }
      if (from < 155) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.assetValuationsExpanded,
        );
      }
      if (from < 156) {
        await _addColumnIfNotExists(
          migrator,
          'todo_tasks_table',
          todoTasksTable,
          todoTasksTable.dueHasTime,
        );
        await _backfillTodoDueHasTime();
      }
      if (from < 157) {
        await migrator.createTable(vaultBlobsTable);
      }
      if (from < 158) {
        await migrator.createTable(pendingRemoteDeletesTable);
      }
      if (from < 159) {
        await migrator.createTable(photoSeriesTable);
        await migrator.createTable(photoSeriesAnglesTable);
        await migrator.createTable(photoCheckInsTable);
        await migrator.createTable(photoCheckInImagesTable);
      }
      if (from < 160) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.dayStartHour,
        );
      }
      if (from < 161) {
        await _addColumnIfNotExists(
          migrator,
          'secure_vault_header_table',
          secureVaultHeaderTable,
          secureVaultHeaderTable.lostPhotoCount,
        );
      }
      if (from < 162) {
        await _addColumnIfNotExists(
          migrator,
          'photo_series_table',
          photoSeriesTable,
          photoSeriesTable.hideStyle,
        );
      }
      if (from < 163) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.taskCompleteSoundEnabled,
        );
      }
      if (from < 164) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.soundsEnabled,
        );
      }
      if (from < 165) {
        await _moveDateOnlyFieldsToUtcDays(const [
          (
            'todo_tasks_table',
            ['due_date', 'recurrence_anchor'],
            'due_has_time = 0',
          ),
          ('calendar_events_table', ['recurrence_end_date'], ''),
          ('tracker_values_table', ['period_start'], ''),
          ('counter_adjustments_table', ['day'], ''),
          (
            'transactions_table',
            ['settles_due_date', 'paid_through_before'],
            '',
          ),
          ('subscriptions_table', ['anchor_due_date', 'paid_through_date'], ''),
          ('asset_valuations_table', ['as_of'], ''),
          ('savings_goals_table', ['target_date'], ''),
          ('goal_allocations_table', ['allocated_at'], ''),
          ('settings_table', ['birth_date'], ''),
        ]);
        await _addColumnIfNotExists(
          migrator,
          'journal_entries_table',
          journalEntriesTable,
          journalEntriesTable.utcOffsetMinutes,
        );
        await _addColumnIfNotExists(
          migrator,
          'dream_entries_table',
          dreamEntriesTable,
          dreamEntriesTable.utcOffsetMinutes,
        );
        await _addColumnIfNotExists(
          migrator,
          'transactions_table',
          transactionsTable,
          transactionsTable.utcOffsetMinutes,
        );
        await _addColumnIfNotExists(
          migrator,
          'asset_room_events_table',
          assetRoomEventsTable,
          assetRoomEventsTable.utcOffsetMinutes,
        );
        await _stampRecordedOffsets(const [
          ('journal_entries_table', 'entry_date', 'utc_offset_minutes'),
          ('dream_entries_table', 'entry_date', 'utc_offset_minutes'),
          ('transactions_table', 'occurred_at', 'utc_offset_minutes'),
          ('asset_room_events_table', 'occurred_at', 'utc_offset_minutes'),
        ]);
      }
      if (from < 166) {
        // The same two moves for the rest of the records that name a day:
        // task ticks and LeetCode solves keep the offset they were made at,
        // and calendar events become wall-clock times (see
        // CalendarEvent.start), their override date a UTC-midnight day.
        await _addColumnIfNotExists(
          migrator,
          'todo_tasks_table',
          todoTasksTable,
          todoTasksTable.completedUtcOffsetMinutes,
        );
        await _addColumnIfNotExists(
          migrator,
          'todo_task_completions_table',
          todoTaskCompletionsTable,
          todoTaskCompletionsTable.utcOffsetMinutes,
        );
        await _addColumnIfNotExists(
          migrator,
          'leet_code_problems_table',
          leetCodeProblemsTable,
          leetCodeProblemsTable.utcOffsetMinutes,
        );
        await _addColumnIfNotExists(
          migrator,
          'calendar_events_table',
          calendarEventsTable,
          calendarEventsTable.utcOffsetMinutes,
        );
        await _moveDateOnlyFieldsToUtcDays(const [
          ('calendar_events_table', ['recurrence_date'], ''),
        ]);
        await _stampRecordedOffsets(const [
          ('todo_tasks_table', 'completed_at', 'completed_utc_offset_minutes'),
          ('todo_task_completions_table', 'completed_at', 'utc_offset_minutes'),
          ('leet_code_problems_table', 'solved_at', 'utc_offset_minutes'),
          ('calendar_events_table', 'start', 'utc_offset_minutes'),
        ]);
        await _alignEventEndsToStartOffset();
      }
      if (from < 167) {
        await _addSettingsColumnIfNotExists(
          migrator,
          settingsTable.defaultCalendarId,
        );
      }
      if (from < 168) {
        await _addColumnIfNotExists(
          migrator,
          'trackers_table',
          trackersTable,
          trackersTable.fitAxisToData,
        );
      }
      if (from < 169) {
        await migrator.createTable(gaiaChatsTable);
        await migrator.createTable(gaiaMessagesTable);
        await migrator.createTable(gaiaSettingsTable);
        await migrator.create(gaiaMessageSearch);
      }
      if (from == 169) {
        // Search rows now sit at their message's rowid
        // (`DriftGaiaRepository.upsertMessage`); renumber those written before.
        await customStatement(
          'CREATE TEMP TABLE gaia_search_renumber AS '
          'SELECT m.rowid AS r, s.body, s.message_id, s.chat_id '
          'FROM gaia_message_search s '
          'JOIN gaia_messages_table m ON m.id = s.message_id',
        );
        await customStatement('DELETE FROM gaia_message_search');
        await customStatement(
          'INSERT INTO gaia_message_search (rowid, body, message_id, chat_id) '
          'SELECT r, body, message_id, chat_id FROM gaia_search_renumber',
        );
        await customStatement('DROP TABLE gaia_search_renumber');
      }
      if (from >= 169 && from < 171) {
        // Gaia Phase 2: agents and tiers (GAIA_HLD.md §7).
        await _addColumnIfNotExists(
          migrator,
          'gaia_chats_table',
          gaiaChatsTable,
          gaiaChatsTable.tier,
        );
        await _addColumnIfNotExists(
          migrator,
          'gaia_messages_table',
          gaiaMessagesTable,
          gaiaMessagesTable.adapter,
        );
        for (final column in [
          gaiaSettingsTable.agentsJson,
          gaiaSettingsTable.tiersJson,
          gaiaSettingsTable.lastTier,
        ]) {
          await _addColumnIfNotExists(
            migrator,
            'gaia_settings_table',
            gaiaSettingsTable,
            column,
          );
        }
      }
      if (from >= 169 && from < 177) {
        // Gaia Phase 3: focused-window context (GAIA_HLD.md §15.4).
        for (final column in [
          gaiaSettingsTable.windowContext,
          gaiaSettingsTable.contextExclusionsJson,
        ]) {
          await _addColumnIfNotExists(
            migrator,
            'gaia_settings_table',
            gaiaSettingsTable,
            column,
          );
        }
      }
      if (from >= 169 && from < 176) {
        // The Claude account Gaia runs on (GAIA_HLD.md §6.1).
        await _addColumnIfNotExists(
          migrator,
          'gaia_settings_table',
          gaiaSettingsTable,
          gaiaSettingsTable.claudeConfigDir,
        );
      }
      if (from >= 172 && from < 176) {
        // The utility model moved from Gemini to Claude Code (§5.1).
        await customStatement(
          "UPDATE gaia_settings_table SET utility_model = 'claude-haiku-5-5' "
          "WHERE utility_model LIKE 'gemini%'",
        );
      }
      if (from >= 169 && from < 175) {
        // Gaia Phase 2: rebindable keys (GAIA_HLD.md §9.1, §15.1).
        await _addColumnIfNotExists(
          migrator,
          'gaia_settings_table',
          gaiaSettingsTable,
          gaiaSettingsTable.keybindsJson,
        );
      }
      if (from >= 169 && from < 174) {
        // Gaia Phase 2: slash commands (GAIA_HLD.md §9.2).
        await _addColumnIfNotExists(
          migrator,
          'gaia_settings_table',
          gaiaSettingsTable,
          gaiaSettingsTable.commandsJson,
        );
      }
      if (from >= 169 && from < 173) {
        await _addColumnIfNotExists(
          migrator,
          'gaia_messages_table',
          gaiaMessagesTable,
          gaiaMessagesTable.contextTokens,
        );
      }
      if (from >= 169 && from < 172) {
        // Gaia Phase 2: the utility model and router (GAIA_HLD.md §5.1, §7.2).
        for (final column in [
          gaiaSettingsTable.utilityModel,
          gaiaSettingsTable.autoRoute,
          gaiaSettingsTable.routerRubric,
        ]) {
          await _addColumnIfNotExists(
            migrator,
            'gaia_settings_table',
            gaiaSettingsTable,
            column,
          );
        }
      }
      if (from < 178) {
        // Gaia's per-chat drafts, kept and synced (GAIA_HLD.md §9.3).
        await migrator.createTable(gaiaDraftsTable);
      }
      if (from < 179) {
        // Who made the row (GAIA_HLD.md §10). Nullable with no backfill:
        // nothing Gaia-made exists before this.
        await _addColumnIfNotExists(
          migrator,
          'todo_tasks_table',
          todoTasksTable,
          todoTasksTable.origin,
        );
        await _addColumnIfNotExists(
          migrator,
          'calendar_events_table',
          calendarEventsTable,
          calendarEventsTable.origin,
        );
        await _addColumnIfNotExists(
          migrator,
          'journal_entries_table',
          journalEntriesTable,
          journalEntriesTable.origin,
        );
      }
      if (from >= 169 && from < 180) {
        // Gaia's default tier (GAIA_HLD.md §7.2).
        await _addColumnIfNotExists(
          migrator,
          'gaia_settings_table',
          gaiaSettingsTable,
          gaiaSettingsTable.defaultTier,
        );
      }
      if (from >= 169 && from < 181) {
        // Gaia Phase 5: the memory curator (GAIA_HLD.md §11).
        await _addColumnIfNotExists(
          migrator,
          'gaia_chats_table',
          gaiaChatsTable,
          gaiaChatsTable.curatedSeq,
        );
        await _addColumnIfNotExists(
          migrator,
          'gaia_settings_table',
          gaiaSettingsTable,
          gaiaSettingsTable.autoAcceptCurator,
        );
      }
      if (from < 181) {
        // Gaia's memories (GAIA_HLD.md §11).
        await migrator.createTable(gaiaMemoriesTable);
      }
      if (from >= 169 && from < 182) {
        // Gaia Phase 7: drain mode (GAIA_HLD.md §13).
        await _addColumnIfNotExists(
          migrator,
          'gaia_chats_table',
          gaiaChatsTable,
          gaiaChatsTable.drain,
        );
      }
      if (from < 182) {
        // Gaia's prompt queue (GAIA_HLD.md §13).
        await migrator.createTable(gaiaQueueTable);
      }
      if (from >= 169 && from < 183) {
        // Gaia Phase 8B: accounts (GAIA_HLD.md §6.1).
        for (final column in [
          gaiaSettingsTable.accountsJson,
          gaiaSettingsTable.currentAccountsJson,
        ]) {
          await _addColumnIfNotExists(
            migrator,
            'gaia_settings_table',
            gaiaSettingsTable,
            column,
          );
        }
        await _addColumnIfNotExists(
          migrator,
          'gaia_messages_table',
          gaiaMessagesTable,
          gaiaMessagesTable.account,
        );
      }
      if (from >= 169 && from < 184) {
        // Which side the split hotkey puts Gaia on (GAIA_HLD.md §15.1).
        await _addColumnIfNotExists(
          migrator,
          'gaia_settings_table',
          gaiaSettingsTable,
          gaiaSettingsTable.splitGaiaRight,
        );
      }
      if (from >= 169 && from < 185) {
        // Gaia Phase 9B: per-device grants (GAIA_HLD.md §15.6).
        await _addColumnIfNotExists(
          migrator,
          'gaia_chats_table',
          gaiaChatsTable,
          gaiaChatsTable.grantsJson,
        );
      }
      if (from >= 169 && from < 186) {
        // The context tooltip's window size.
        await _addColumnIfNotExists(
          migrator,
          'gaia_messages_table',
          gaiaMessagesTable,
          gaiaMessagesTable.contextWindow,
        );
      }
      if (from >= 169 && from < 187) {
        // Gaia's native forks (GAIA_FORKING_HLD.md §5.3).
        await _addColumnIfNotExists(
          migrator,
          'gaia_chats_table',
          gaiaChatsTable,
          gaiaChatsTable.forkJson,
        );
        await _addColumnIfNotExists(
          migrator,
          'gaia_messages_table',
          gaiaMessagesTable,
          gaiaMessagesTable.origin,
        );
      }
      if (from >= 169 && from < 188) {
        // Forks listed under their original chat (GAIA_FORKING_HLD.md §7).
        await _addColumnIfNotExists(
          migrator,
          'gaia_chats_table',
          gaiaChatsTable,
          gaiaChatsTable.forkOf,
        );
      }
      if (from >= 169 && from < 189) {
        // What rewinds dropped (GAIA_REWIND_HLD.md §5).
        await _addColumnIfNotExists(
          migrator,
          'gaia_chats_table',
          gaiaChatsTable,
          gaiaChatsTable.rewindsJson,
        );
      }
      if (from >= 169 && from < 190) {
        // Chapters (GAIA_CHAPTERS_HLD.md §3).
        await _addColumnIfNotExists(
          migrator,
          'gaia_messages_table',
          gaiaMessagesTable,
          gaiaMessagesTable.chapter,
        );
      }
      if (from < 191) {
        // Side questions (GAIA_BTW_HLD.md §2, §9).
        await migrator.createTable(gaiaBtwTable);
        await customStatement(
          'CREATE INDEX IF NOT EXISTS idx_gaia_btw_chat '
          'ON gaia_btw_table (chat_id, created_at)',
        );
        await migrator.create(gaiaBtwSearch);
      }
      if (from >= 191 && from < 192) {
        // A side question's own session (GAIA_BTW_HLD.md §7).
        await _addColumnIfNotExists(
          migrator,
          'gaia_btw_table',
          gaiaBtwTable,
          gaiaBtwTable.sessionJson,
        );
      }
      if (from < 193) {
        // Projects (GAIA_PROJECTS_HLD.md §2).
        await migrator.createTable(gaiaProjectsTable);
      }
      if (from >= 169 && from < 193) {
        await _addColumnIfNotExists(
          migrator,
          'gaia_chats_table',
          gaiaChatsTable,
          gaiaChatsTable.projectId,
        );
      }
      if (from >= 169 && from < 194) {
        // Chat summaries (GAIA_PROJECTS_HLD.md §5.5).
        await _addColumnIfNotExists(
          migrator,
          'gaia_chats_table',
          gaiaChatsTable,
          gaiaChatsTable.summary,
        );
        await _addColumnIfNotExists(
          migrator,
          'gaia_chats_table',
          gaiaChatsTable,
          gaiaChatsTable.summarizedSeq,
        );
      }
      if (from >= 193 && from < 195) {
        // Project folders (GAIA_PROJECTS_HLD.md §4).
        await _addColumnIfNotExists(
          migrator,
          'gaia_projects_table',
          gaiaProjectsTable,
          gaiaProjectsTable.foldersJson,
        );
      }
      if (from >= 181 && from < 196) {
        // Project memories (GAIA_PROJECTS_HLD.md §6).
        await _addColumnIfNotExists(
          migrator,
          'gaia_memories_table',
          gaiaMemoriesTable,
          gaiaMemoriesTable.projectId,
        );
      }
      if (from >= 169 && from < 197) {
        // Chats dragged in the sidebar.
        await _addColumnIfNotExists(
          migrator,
          'gaia_chats_table',
          gaiaChatsTable,
          gaiaChatsTable.listOrder,
        );
        await _addColumnIfNotExists(
          migrator,
          'gaia_chats_table',
          gaiaChatsTable,
          gaiaChatsTable.orderedAt,
        );
      }
      if (from >= 193 && from < 197) {
        // Projects dragged in the sidebar.
        await _addColumnIfNotExists(
          migrator,
          'gaia_projects_table',
          gaiaProjectsTable,
          gaiaProjectsTable.listOrder,
        );
        await _addColumnIfNotExists(
          migrator,
          'gaia_projects_table',
          gaiaProjectsTable,
          gaiaProjectsTable.orderedAt,
        );
      }
      if (from >= 169 && from < 198) {
        // New-chat greetings call the user by name (GAIA_GREETINGS_HLD.md §3).
        await _addColumnIfNotExists(
          migrator,
          'gaia_settings_table',
          gaiaSettingsTable,
          gaiaSettingsTable.userName,
        );
      }
      if (from < 199) {
        // The quick-note hotkey.
        await _addSettingsColumnIfNotExists(migrator, settingsTable.noteHotkey);
      }
      if (from >= 169 && from < 200) {
        // Archived chats.
        await _addColumnIfNotExists(
          migrator,
          'gaia_chats_table',
          gaiaChatsTable,
          gaiaChatsTable.archivedAt,
        );
      }
      if (from < 201) {
        // Memory topics (GAIA_MEMORY_TOPICS_HLD.md §3, §8).
        await migrator.createTable(gaiaMemoryTopicsTable);
        await migrator.createTable(gaiaRecallHistoryTable);
      }
      if (from >= 181 && from < 201) {
        await _addColumnIfNotExists(
          migrator,
          'gaia_memories_table',
          gaiaMemoriesTable,
          gaiaMemoriesTable.topicIdsJson,
        );
        await _addColumnIfNotExists(
          migrator,
          'gaia_memories_table',
          gaiaMemoriesTable,
          gaiaMemoriesTable.pinned,
        );
        await _addColumnIfNotExists(
          migrator,
          'gaia_memories_table',
          gaiaMemoriesTable,
          gaiaMemoriesTable.suggestedTopicJson,
        );
      }
      if (from < 202) {
        // Pin and merge suggestions (GAIA_MEMORY_TOPICS_HLD.md §23).
        await migrator.createTable(gaiaMemoryHintsTable);
      }
      if (from >= 169 && from < 203) {
        // The inbox alert's threshold (GAIA_SETTINGS_HLD.md §5.5).
        await _addColumnIfNotExists(
          migrator,
          'gaia_settings_table',
          gaiaSettingsTable,
          gaiaSettingsTable.memoryAlertAt,
        );
      }
      if (from >= 169 && from < 204) {
        // Temporary chats (GAIA_TEMP_HLD.md §2).
        await _addColumnIfNotExists(
          migrator,
          'gaia_chats_table',
          gaiaChatsTable,
          gaiaChatsTable.temporaryAt,
        );
      }
      if (from >= 181 && from < 205) {
        // "Update this?" proposals (GAIA_MEMORY_TOPICS_HLD.md §27.3).
        await _addColumnIfNotExists(
          migrator,
          'gaia_memories_table',
          gaiaMemoriesTable,
          gaiaMemoriesTable.replacesId,
        );
      }
      if (from < 206) {
        // The weekly sweep's suggestions (GAIA_MEMORY_TOPICS_HLD.md §27.4).
        await migrator.createTable(gaiaMemorySuggestionsTable);
      }
      if (from >= 169 && from < 206) {
        // Tidy memories weekly (§27.5).
        await _addColumnIfNotExists(
          migrator,
          'gaia_settings_table',
          gaiaSettingsTable,
          gaiaSettingsTable.tidyMemories,
        );
      }
      if (from >= 169 && from < 207) {
        // The device that sweeps (§27.5).
        await _addColumnIfNotExists(
          migrator,
          'gaia_settings_table',
          gaiaSettingsTable,
          gaiaSettingsTable.tidyMemoriesDevice,
        );
      }
      if (from < 208) {
        // Routines and their runs (GAIA_ROUTINES_HLD.md §5).
        await migrator.createTable(gaiaRoutinesTable);
        await migrator.createTable(gaiaRunsTable);
      }
      if (from >= 178 && from < 209) {
        // The new chat's project and /temp, and a tier pick, kept with
        // the draft.
        await _addColumnIfNotExists(
          migrator,
          'gaia_drafts_table',
          gaiaDraftsTable,
          gaiaDraftsTable.projectId,
        );
        await _addColumnIfNotExists(
          migrator,
          'gaia_drafts_table',
          gaiaDraftsTable,
          gaiaDraftsTable.temporary,
        );
        await _addColumnIfNotExists(
          migrator,
          'gaia_drafts_table',
          gaiaDraftsTable,
          gaiaDraftsTable.tier,
        );
      }
      if (from >= 169 && from < 210) {
        // Long pastes kept with the draft as cards.
        await _addColumnIfNotExists(
          migrator,
          'gaia_drafts_table',
          gaiaDraftsTable,
          gaiaDraftsTable.pastesJson,
        );
      }
      if (from >= 191 && from < 211) {
        // Quotes a side question was asked with (GAIA_BTW_HLD.md §8.4).
        await _addColumnIfNotExists(
          migrator,
          'gaia_btw_table',
          gaiaBtwTable,
          gaiaBtwTable.quotesJson,
        );
      }
      if (from >= 169 && from < 211) {
        // Quote chips kept with each chat's draft.
        await _addColumnIfNotExists(
          migrator,
          'gaia_drafts_table',
          gaiaDraftsTable,
          gaiaDraftsTable.quotesJson,
        );
      }
      if (from < 212) {
        // Edits an upload still owes (BUG-788).
        await _addColumnIfNotExists(
          migrator,
          'pending_uploads_table',
          pendingUploadsTable,
          pendingUploadsTable.unsentEdits,
        );
      }
      if (from >= 169 && from < 213) {
        // Messages sent as CLI commands (BUG-799).
        await _addColumnIfNotExists(
          migrator,
          'gaia_messages_table',
          gaiaMessagesTable,
          gaiaMessagesTable.nativeCommand,
        );
      }
      if (from >= 182 && from < 214) {
        // Who wrote a queued prompt, signed, for drain mode (GA-001).
        for (final column in [
          gaiaQueueTable.signer,
          gaiaQueueTable.signature,
        ]) {
          await _addColumnIfNotExists(
            migrator,
            'gaia_queue_table',
            gaiaQueueTable,
            column,
          );
        }
      }
    },
  );

  /// v141 (BUG-204): starters used to be seeded under random ids, only into
  /// an empty table, and never uploaded until edited; they are now seeded
  /// under fixed ids on every device ([starterExerciseId]). Runs once, on a
  /// database from before that, so it knows which starters this device
  /// seeded the old way, and settles each one:
  ///
  /// - An old starter still exactly as seeded that a plan entry or set log
  ///   uses becomes a normal record: version 1, queued for upload, so the
  ///   other devices can resolve what points at it.
  /// - An unused one is replaced by its fixed-id seed.
  /// - Any other starter — already used under its old id, edited, deleted
  ///   (its tombstone perhaps purged since), or never seeded here — gets a
  ///   fixed-id tombstone, queued for upload at version 0 and stamped now.
  ///   Seeding is insert-or-ignore, so that keeps the fixed-id copy from
  ///   appearing beside the old row, or coming back after a delete, here
  ///   and on every device it reaches; an edit to that copy elsewhere still
  ///   outranks it.
  ///
  /// A database whose exercise table is empty never seeded anything, and
  /// seeds normally.
  Future<void> moveStarterExercisesToFixedIds() async {
    final rows = await select(exercisesTable).get();
    if (rows.isEmpty) return;
    final entryIds = selectOnly(workoutPlanEntriesTable, distinct: true)
      ..addColumns([workoutPlanEntriesTable.exerciseId]);
    final logIds = selectOnly(workoutSetLogsTable, distinct: true)
      ..addColumns([workoutSetLogsTable.exerciseId]);
    final referenced = {
      for (final row in await entryIds.get())
        row.read(workoutPlanEntriesTable.exerciseId)!,
      for (final row in await logIds.get())
        row.read(workoutSetLogsTable.exerciseId)!,
    };
    final now = DateTime.now().toUtc();

    Future<void> owe(String id) => into(pendingUploadsTable).insert(
      PendingUploadsTableCompanion.insert(
        documentId: id,
        collectionName: 'exercises',
      ),
      mode: InsertMode.insertOrIgnore,
    );

    for (final (index, name) in kStarterExercises.indexed) {
      final asSeeded = [
        for (final row in rows)
          if (row.name == name && _isUntouchedOldStarter(row, index)) row,
      ];
      final unused = <String>{};
      for (final row in asSeeded) {
        if (referenced.contains(row.id)) {
          await (update(
            exercisesTable,
          )..where((t) => t.id.equals(row.id))).write(
            ExercisesTableCompanion(
              version: const Value(1),
              updatedAt: Value(now),
            ),
          );
          await owe(row.id);
        } else {
          await (delete(
            exercisesTable,
          )..where((t) => t.id.equals(row.id))).go();
          unused.add(row.id);
        }
      }
      final id = starterExerciseId(name);
      // Live only where an unused old starter was all this device had of it.
      final live =
          unused.isNotEmpty &&
          rows.every((row) => row.name != name || unused.contains(row.id));
      final inserted = await into(exercisesTable).insert(
        ExercisesTableCompanion.insert(
          id: id,
          name: name,
          sortOrder: Value(index),
          createdAt: live ? kStarterExerciseSeedEpoch : now,
          updatedAt: live ? kStarterExerciseSeedEpoch : now,
          deletedAt: Value(live ? null : now),
        ),
        mode: InsertMode.insertOrIgnore,
      );
      if (!live && inserted != 0) await owe(id);
    }
  }

  /// A starter as the old scheme seeded it, with nothing changed since.
  /// Version 0 alone doesn't say so: an exercise made in the library is saved
  /// at version 0 too, and uploaded. Seeding ran before anything could be
  /// made, so one made in the library always sorts after the starters.
  static bool _isUntouchedOldStarter(ExercisesTableData row, int index) =>
      !row.id.startsWith('seed-') &&
      row.version == 0 &&
      row.deletedAt == null &&
      row.sortOrder == index &&
      row.formCues.isEmpty &&
      row.colorValue == null &&
      row.targetSets == kDefaultTargetSets &&
      row.targetReps == kDefaultTargetReps &&
      row.targetWeightKg == 0 &&
      row.prescriptionMode == 'inherit' &&
      (row.setPrescriptionsJson.isEmpty || row.setPrescriptionsJson == '[]');

  /// v115: copies the two JSON snippet lists out of the settings row into
  /// their own tables, in list order, then clears the columns.
  ///
  /// Version 0 and the settings row's clock, so a copy of the same snippet
  /// another device already uploaded — possibly edited since — outranks this
  /// one on the first pull, and only the newer of two unedited copies wins.
  Future<void> _moveSnippetListsIntoTables() async {
    final row = await customSelect(
      'SELECT snippets_json, job_experience_snippets_json, updated_at '
      'FROM settings_table WHERE id = 1',
    ).getSingleOrNull();
    if (row == null) return;
    final stamp =
        row.read<DateTime?>('updated_at')?.toUtc() ?? DateTime.now().toUtc();

    final snippetsJson = row.read<String?>('snippets_json');
    if (snippetsJson != null) {
      final snippets = Snippet.listFromJson(jsonDecode(snippetsJson));
      for (var i = 0; i < snippets.length; i++) {
        final snippet = snippets[i];
        await into(snippetsTable).insertOnConflictUpdate(
          SnippetsTableCompanion.insert(
            id: snippet.id,
            trigger: snippet.trigger,
            replacement: snippet.replacement,
            autoExpand: Value(snippet.autoExpand),
            wordBoundary: Value(snippet.wordBoundary),
            position: i.toDouble(),
            createdAt: stamp,
            updatedAt: stamp,
          ),
        );
      }
    }

    final jobsJson = row.read<String?>('job_experience_snippets_json');
    if (jobsJson != null) {
      final snippets = JobExperienceSnippet.listFromJson(jsonDecode(jobsJson));
      for (var i = 0; i < snippets.length; i++) {
        final snippet = snippets[i];
        await into(jobExperienceSnippetsTable).insertOnConflictUpdate(
          JobExperienceSnippetsTableCompanion.insert(
            id: snippet.id,
            name: snippet.name,
            description: snippet.description,
            position: i.toDouble(),
            createdAt: stamp,
            updatedAt: stamp,
          ),
        );
      }
    }

    await customStatement(
      'UPDATE settings_table SET snippets_json = NULL, '
      'job_experience_snippets_json = NULL WHERE id = 1',
    );
  }

  /// Rewrites every application's `date_applied` from the instant of a local
  /// midnight to UTC midnight of the same calendar day — see `jobCalendarDay`.
  ///
  /// The day is read off the stored text rather than through this device's
  /// zone wherever the text carries it: `2026-09-09T00:00:00.000 -04:00` is
  /// the writer's own wall clock, and converting it here would shift it on a
  /// device that has since moved zones. Only the `…Z` form, which has lost
  /// the writer's zone, is read locally.
  ///
  /// Written through the typed API (see the Drift date storage note) and at a
  /// bumped version, so the repaired value outranks the old one on the next
  /// pull.
  Future<void> _moveJobDatesAppliedToUtcDays() async {
    final rows = await customSelect(
      'SELECT id, date_applied, version FROM job_applications_table',
    ).get();
    for (final row in rows) {
      final raw = row.data['date_applied'];
      if (raw is! String) continue;
      final DateTime day;
      if (raw.endsWith('Z')) {
        final parsed = DateTime.tryParse(raw);
        if (parsed == null) continue;
        day = jobCalendarDay(parsed);
      } else {
        final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(raw);
        if (match == null) continue;
        day = DateTime.utc(
          int.parse(match.group(1)!),
          int.parse(match.group(2)!),
          int.parse(match.group(3)!),
        );
      }
      if (raw == day.toIso8601String()) continue;
      await (update(
        jobApplicationsTable,
      )..where((t) => t.id.equals(row.read<String>('id')))).write(
        JobApplicationsTableCompanion(
          dateApplied: Value(day),
          version: Value(row.read<int>('version') + 1),
        ),
      );
    }
  }

  /// v165: rewrites the remaining date-only columns from the instant of a
  /// local midnight to UTC midnight of the same calendar day, as
  /// [_moveJobDatesAppliedToUtcDays] did for jobs — see `storedCalendarDay`.
  /// A task's due date and anchor only when it has no time of day.
  ///
  /// The day is read off the stored text wherever the text carries the
  /// writer's offset, so a device that has moved zones since still gets the
  /// day it was written for; only the `…Z` form is read in this device's
  /// zone. At a bumped version (bar settings and counters — see below), so
  /// the repaired value outranks the old one on the next pull.
  ///
  /// [fields] lists each table's columns and the rows to take (a `WHERE`
  /// clause, or empty for all).
  Future<void> _moveDateOnlyFieldsToUtcDays(
    List<(String, List<String>, String)> fields,
  ) async {
    for (final (table, columns, where) in fields) {
      final rows = await customSelect(
        'SELECT rowid AS rid, ${columns.join(', ')} FROM $table'
        '${where.isEmpty ? '' : ' WHERE $where'}',
      ).get();
      for (final row in rows) {
        final sets = <String>[];
        final args = <Object?>[];
        for (final column in columns) {
          final raw = row.data[column];
          if (raw is! String) continue;
          final DateTime day;
          if (raw.endsWith('Z')) {
            final parsed = DateTime.tryParse(raw);
            if (parsed == null) continue;
            day = storedCalendarDay(parsed);
          } else {
            final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(raw);
            if (match == null) continue;
            day = DateTime.utc(
              int.parse(match.group(1)!),
              int.parse(match.group(2)!),
              int.parse(match.group(3)!),
            );
          }
          final text = day.toIso8601String();
          if (raw == text) continue;
          sets.add('$column = ?');
          args.add(text);
        }
        if (sets.isEmpty) continue;
        // Not settings, which have no version, nor counter adjustments,
        // whose day already syncs as a `yyyy-MM-dd` key: bumping each
        // device's delta row there changes nothing remote and ties its
        // version with that device's next tap.
        if (table != 'settings_table' && table != 'counter_adjustments_table') {
          sets.add('version = version + 1');
        }
        await customStatement(
          'UPDATE $table SET ${sets.join(', ')} WHERE rowid = ?',
          [...args, row.read<int>('rid')],
        );
      }
    }
  }

  /// v165: fills the new `utc_offset_minutes` beside each journal and dream
  /// entry's date and each transaction's and room event's, so they keep the
  /// day and time they were written at wherever they are read
  /// (`recordedWallClock`).
  ///
  /// Taken from the stored text where it carries the writer's offset (Drift
  /// writes a local `DateTime` as `… -04:00`); the `…Z` form a pull or a Trash
  /// restore left has lost it, and takes this device's offset at that
  /// instant — the zone it has been showing in. The version is left alone:
  /// another device fills its own copy the same way, and the field travels
  /// with the record's next edit.
  ///
  /// [fields] names each table's moment column and the offset column beside
  /// it. A row whose moment is null (an open task) is left without one.
  Future<void> _stampRecordedOffsets(
    List<(String, String, String)> fields,
  ) async {
    final offsetPattern = RegExp(r' ?([+-])(\d{2}):(\d{2})$');
    for (final (table, column, offsetColumn) in fields) {
      final rows = await customSelect(
        'SELECT rowid AS rid, $column FROM $table '
        'WHERE $offsetColumn IS NULL',
      ).get();
      for (final row in rows) {
        final raw = row.data[column];
        if (raw is! String) continue;
        final int minutes;
        final match = offsetPattern.firstMatch(raw);
        if (match != null) {
          final sign = match.group(1) == '-' ? -1 : 1;
          minutes =
              sign *
              (int.parse(match.group(2)!) * 60 + int.parse(match.group(3)!));
        } else {
          final parsed = DateTime.tryParse(raw);
          if (parsed == null) continue;
          minutes = parsed.toLocal().timeZoneOffset.inMinutes;
        }
        await customStatement(
          'UPDATE $table SET $offsetColumn = ? WHERE rowid = ?',
          [minutes, row.read<int>('rid')],
        );
      }
    }
  }

  /// v166: re-stores each event's `end` at its start's offset, the one both
  /// ends are read at now, keeping the wall-clock time it showed — so a
  /// multi-day event across a DST change still ends at the hour it did. The
  /// wall clock is the stored text's own where it carries an offset, this
  /// device's local time for the `…Z` form.
  Future<void> _alignEventEndsToStartOffset() async {
    final rows = await customSelect(
      'SELECT rowid AS rid, "end", utc_offset_minutes FROM calendar_events_table '
      'WHERE utc_offset_minutes IS NOT NULL',
    ).get();
    final wallPattern = RegExp(
      r'^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(?:\.(\d{1,6}))?',
    );
    for (final row in rows) {
      final raw = row.data['end'];
      if (raw is! String) continue;
      final parsed = DateTime.tryParse(raw);
      if (parsed == null) continue;
      final DateTime wall;
      final match = raw.endsWith('Z') ? null : wallPattern.firstMatch(raw);
      if (match == null) {
        wall = parsed.toLocal();
      } else {
        int part(int i) => int.parse(match.group(i)!);
        final fraction = (match.group(7) ?? '').padRight(6, '0');
        wall = DateTime(
          part(1),
          part(2),
          part(3),
          part(4),
          part(5),
          part(6),
          0,
          int.parse(fraction),
        );
      }
      final aligned = recordedInstant(
        wall,
        row.read<int>('utc_offset_minutes'),
      );
      if (aligned.isAtSameMomentAs(parsed)) continue;
      await customStatement(
        'UPDATE calendar_events_table SET "end" = ? WHERE rowid = ?',
        [aligned.toIso8601String(), row.read<int>('rid')],
      );
    }
  }

  /// Moves the rows seeding created onto the name-derived ids seeding uses
  /// now (`jobSeedStageId` / `jobSeedCompanyId`), so a seed this device holds
  /// and the same seed on another device are one document.
  ///
  /// A seed row is told apart from one the user added by its `created_at`:
  /// seeding writes every row of a run at one instant, and no two rows the
  /// user adds share one.
  ///
  /// Only rows still at version 0 move. A row at a later version has been
  /// pushed under its old id, and moving it would bring that document back as
  /// a duplicate; its seed id gets a tombstone instead, so per-id seeding does
  /// not add a second copy. A tombstone at version 0 moves like a live row —
  /// it is what keeps a deleted seed from coming back.
  Future<void> _rekeyJobSeeds(
    String table,
    Map<String, String> seedIdByName,
  ) async {
    final rows = await customSelect(
      'SELECT id, name, created_at, version, deleted_at FROM $table',
    ).get();
    final idByKey = {
      for (final entry in seedIdByName.entries)
        jobCompanyKey(entry.key): (name: entry.key, id: entry.value),
    };
    final existingIds = {for (final row in rows) row.read<String>('id')};
    final instantCounts = <String, int>{};
    for (final row in rows) {
      if (!idByKey.containsKey(jobCompanyKey(row.read<String>('name')))) {
        continue;
      }
      final instant = row.read<String>('created_at');
      instantCounts[instant] = (instantCounts[instant] ?? 0) + 1;
    }

    final seedRowsById = <String, List<QueryRow>>{};
    for (final row in rows) {
      final seed = idByKey[jobCompanyKey(row.read<String>('name'))];
      if (seed == null) continue;
      if ((instantCounts[row.read<String>('created_at')] ?? 0) < 2) continue;
      seedRowsById.putIfAbsent(seed.id, () => []).add(row);
    }

    for (final MapEntry(key: seedId, value: seedRows) in seedRowsById.entries) {
      if (existingIds.contains(seedId)) continue;
      final untouched =
          [
            for (final row in seedRows)
              if (row.read<int>('version') == 0) row,
          ]..sort((a, b) {
            final aLive = a.data['deleted_at'] == null ? 0 : 1;
            final bLive = b.data['deleted_at'] == null ? 0 : 1;
            return aLive - bLive;
          });
      if (untouched.isEmpty) {
        await customInsert(
          'INSERT INTO $table (id, name, created_at, updated_at, version, '
          'deleted_at) VALUES (?, ?, ?, ?, 0, ?)',
          variables: [
            Variable.withString(seedId),
            Variable.withString(seedRows.first.read<String>('name')),
            Variable.withString(jobSeedEpoch.toIso8601String()),
            Variable.withString(jobSeedEpoch.toIso8601String()),
            Variable.withString(jobSeedEpoch.toIso8601String()),
          ],
        );
        continue;
      }
      await customStatement('UPDATE $table SET id = ? WHERE id = ?', [
        seedId,
        untouched.first.read<String>('id'),
      ]);
      // A second untouched live copy of the same seed was never pushed, so
      // it can simply go.
      for (final extra in untouched.skip(1)) {
        if (extra.data['deleted_at'] != null) continue;
        await customStatement('DELETE FROM $table WHERE id = ?', [
          extra.read<String>('id'),
        ]);
      }
    }
  }

  /// Renumbers the live rows of [table] 0..n-1 when two of them share a
  /// `sort_order`, keeping their current order with `created_at` breaking the
  /// tie. SQLite leaves the order of tied rows undefined, so they could swap
  /// between reads. Bumps the version of every row it moves.
  Future<void> _renumberTiedJobSortOrders(String table) async {
    final rows = await customSelect(
      'SELECT id, sort_order, version FROM $table WHERE deleted_at IS NULL '
      'ORDER BY sort_order, created_at',
    ).get();
    final orders = [for (final row in rows) row.read<int>('sort_order')];
    if (orders.toSet().length == orders.length) return;
    for (var i = 0; i < rows.length; i++) {
      if (orders[i] == i) continue;
      await customStatement(
        'UPDATE $table SET sort_order = ?, version = ? WHERE id = ?',
        [i, rows[i].read<int>('version') + 1, rows[i].read<String>('id')],
      );
    }
  }

  /// Rewrites the two half-step booleans a category used to carry into the
  /// precision names that replaced them: on became `half`, off became
  /// `integers`. Tenths is new, so no existing row can be one.
  ///
  /// Done in SQL because the mapping is a two-case CASE and there is no shape
  /// to get wrong — but only for rows the old column actually reached, so a
  /// database created fresh on schema 100 is left with its column default.
  Future<void> _foldRankingHalfStepColumns() async {
    for (final (legacy, target) in [
      ('parent_half_steps_enabled', 'parent_score_precision'),
      ('child_half_steps_enabled', 'child_score_precision'),
    ]) {
      final exists = await customSelect(
        "SELECT 1 FROM pragma_table_info('ranking_categories_table') "
        'WHERE name = ?',
        variables: [Variable.withString(legacy)],
      ).get();
      if (exists.isEmpty) continue;
      await customStatement(
        'UPDATE ranking_categories_table SET $target = '
        "CASE WHEN $legacy = 0 THEN 'integers' ELSE 'half' END",
      );
    }
  }

  Future<void> _dropRankingCategoryColumnIfExists(
    Migrator migrator,
    String columnName,
  ) async {
    final exists = await customSelect(
      "SELECT 1 FROM pragma_table_info('ranking_categories_table') "
      'WHERE name = ?',
      variables: [Variable.withString(columnName)],
    ).get();
    if (exists.isNotEmpty) {
      await migrator.dropColumn(rankingCategoriesTable, columnName);
    }
  }

  /// Rewrites the one season an application could be filed under — the single
  /// `season_id` column it lived in before an application could belong to more
  /// than one cycle — into the `season_ids_json` list every read goes through
  /// now. A row with no season becomes an empty list.
  ///
  /// Done in SQL rather than in Dart: the value is a bare id, so the list is
  /// just the id wrapped in quotes and brackets, and there is no shape to get
  /// wrong.
  Future<void> _foldJobApplicationSeasonColumn() async {
    final exists = await customSelect(
      "SELECT 1 FROM pragma_table_info('job_applications_table') "
      "WHERE name = 'season_id'",
    ).get();
    if (exists.isEmpty) return;
    await customStatement(
      "UPDATE job_applications_table "
      "SET season_ids_json = json_array(season_id) "
      "WHERE season_id IS NOT NULL AND season_id != ''",
    );
  }

  /// Skips DROP COLUMN when the local DB doesn't have it (e.g. after branch
  /// churn, or a database old enough to predate the column's own ADD).
  Future<void> _dropJobApplicationColumnIfExists(
    Migrator migrator,
    String columnName,
  ) async {
    final exists = await customSelect(
      "SELECT 1 FROM pragma_table_info('job_applications_table') WHERE name = ?",
      variables: [Variable.withString(columnName)],
    ).get();
    if (exists.isNotEmpty) {
      await migrator.dropColumn(jobApplicationsTable, columnName);
    }
  }

  /// Rewrites every problem's one-and-only solution — the flat columns it was
  /// stored in before problems could hold alternatives — into the
  /// `solutions_json` list that reads go through now.
  ///
  /// Done in Dart rather than in SQL: the shape has to match exactly what
  /// [LeetCodeSolution.fromJson] expects, and building it from the same
  /// helper the importer and the sync merge use is what guarantees that.
  /// A problem with every field blank gets an empty list — it had no solution
  /// to carry over.
  Future<void> _foldLeetCodeSolutionColumns() async {
    final rows = await customSelect(
      'SELECT id, algorithm, time_complexity, space_complexity, explanation, '
      'code_language, code, notes FROM leet_code_problems_table',
    ).get();
    for (final row in rows) {
      final solutions = leetCodeSolutionsFromLegacyFields(
        algorithm: row.read<String?>('algorithm'),
        timeComplexity: row.read<String?>('time_complexity'),
        spaceComplexity: row.read<String?>('space_complexity'),
        explanation: row.read<String?>('explanation'),
        codeLanguage: row.read<String?>('code_language'),
        code: row.read<String?>('code'),
        notes: row.read<String?>('notes'),
      );
      await customUpdate(
        'UPDATE leet_code_problems_table SET solutions_json = ? WHERE id = ?',
        variables: [
          Variable.withString(
            jsonEncode([for (final s in solutions) s.toJson()]),
          ),
          Variable.withString(row.read<String>('id')),
        ],
        updates: {leetCodeProblemsTable},
      );
    }
  }

  /// Rewrites v135's `done_dates` list into `done_marks`, each date marked
  /// done as of the row's last update, then drops the old column.
  Future<void> _foldCalendarDoneDatesColumn(Migrator migrator) async {
    if (!await _columnExists('calendar_events_table', 'done_dates')) return;
    final rows = await customSelect(
      'SELECT id, done_dates, updated_at FROM calendar_events_table '
      "WHERE done_dates <> ''",
    ).get();
    for (final row in rows) {
      final at = row.read<DateTime>('updated_at').toUtc();
      await customStatement(
        'UPDATE calendar_events_table SET done_marks = ? WHERE id = ?',
        [
          encodeDoneMarks({
            for (final date in decodeExceptionDates(
              row.read<String>('done_dates'),
            ))
              date: CalendarDoneMark(done: true, at: at),
          }),
          row.read<String>('id'),
        ],
      );
    }
    await migrator.dropColumn(calendarEventsTable, 'done_dates');
  }

  /// v156: due dates used to mark "no time" as local midnight. Sets
  /// [TodoTask.dueHasTime] on every row that reads as having a time under
  /// that rule; the rest keep the column's default of no time. Not uploaded:
  /// a cloud copy without the field is read by the same rule.
  Future<void> _backfillTodoDueHasTime() async {
    final rows = await customSelect(
      'SELECT id, due_date FROM todo_tasks_table WHERE due_date IS NOT NULL',
    ).get();
    final timed = [
      for (final row in rows)
        if (legacyDueHasTime(row.read<DateTime>('due_date')))
          row.read<String>('id'),
    ];
    // In chunks, under SQLite's cap on bound parameters per statement.
    const chunk = 500;
    for (var i = 0; i < timed.length; i += chunk) {
      final ids = timed.sublist(
        i,
        i + chunk < timed.length ? i + chunk : timed.length,
      );
      await customUpdate(
        'UPDATE todo_tasks_table SET due_has_time = 1 '
        'WHERE id IN (${List.filled(ids.length, '?').join(', ')})',
        variables: [for (final id in ids) Variable.withString(id)],
        updates: {todoTasksTable},
      );
    }
  }

  /// Skips ADD COLUMN when the local DB already has it (e.g. after branch churn,
  /// or because an earlier createTable step in the same upgrade run already
  /// built the table with this column from its current schema).
  Future<void> _addColumnIfNotExists(
    Migrator migrator,
    String tableName,
    TableInfo table,
    GeneratedColumn<Object> column,
  ) async {
    if (!await _columnExists(tableName, column.name)) {
      await migrator.addColumn(table, column);
    }
  }

  Future<bool> _columnExists(String tableName, String columnName) async {
    final rows = await customSelect(
      "SELECT 1 FROM pragma_table_info('$tableName') WHERE name = ?",
      variables: [Variable.withString(columnName)],
    ).get();
    return rows.isNotEmpty;
  }

  /// Adds a non-nullable `DateTime` column to an existing table.
  ///
  /// [Migrator.addColumn] can't: these columns declare `CURRENT_TIMESTAMP` as
  /// their schema default so that freshly created rows get a real timestamp,
  /// and SQLite rejects `ALTER TABLE … ADD COLUMN` with a non-constant
  /// default. The column is added with the epoch as a constant default and
  /// then seeded from [seedFrom] — another timestamp column on the same
  /// table — where the table has one to seed from.
  ///
  /// The literal matches how drift stores date times in this database
  /// (`storeDateTimeAsText`): an ISO-8601 string in UTC.
  Future<void> _addTimestampColumnIfNotExists(
    String tableName,
    String columnName, {
    String? seedFrom,
  }) async {
    final exists = await customSelect(
      "SELECT 1 FROM pragma_table_info('$tableName') WHERE name = ?",
      variables: [Variable.withString(columnName)],
    ).get();
    if (exists.isNotEmpty) return;

    await customStatement(
      "ALTER TABLE $tableName ADD COLUMN $columnName TEXT NOT NULL "
      "DEFAULT '1970-01-01T00:00:00.000Z'",
    );
    if (seedFrom != null) {
      await customStatement(
        'UPDATE $tableName SET $columnName = $seedFrom '
        'WHERE $seedFrom IS NOT NULL',
      );
    }
  }

  /// Skips ADD COLUMN when the local DB already has it (e.g. after branch churn).
  Future<void> _addSettingsColumnIfNotExists(
    Migrator migrator,
    GeneratedColumn<Object> column,
  ) async {
    final exists = await customSelect(
      "SELECT 1 FROM pragma_table_info('settings_table') WHERE name = ?",
      variables: [Variable.withString(column.name)],
    ).get();
    if (exists.isEmpty) {
      await migrator.addColumn(settingsTable, column);
    }
  }

  /// Skips DROP COLUMN when the local DB doesn't have it (e.g. a database old
  /// enough to predate the column's own ADD, which this migration removed).
  Future<void> _dropTodoTaskColumnIfExists(
    Migrator migrator,
    String columnName,
  ) async {
    final exists = await customSelect(
      "SELECT 1 FROM pragma_table_info('todo_tasks_table') WHERE name = ?",
      variables: [Variable.withString(columnName)],
    ).get();
    if (exists.isNotEmpty) {
      await migrator.dropColumn(todoTasksTable, columnName);
    }
  }

  /// Skips DROP COLUMN when the local DB doesn't have it (e.g. after branch churn).
  Future<void> _dropSettingsColumnIfExists(
    Migrator migrator,
    String columnName,
  ) async {
    final exists = await customSelect(
      "SELECT 1 FROM pragma_table_info('settings_table') WHERE name = ?",
      variables: [Variable.withString(columnName)],
    ).get();
    if (exists.isNotEmpty) {
      await migrator.dropColumn(settingsTable, columnName);
    }
  }

  Future<void> _backfillNullBools() async {
    await customStatement(
      'UPDATE settings_table SET hide_completed_tasks = 0 WHERE hide_completed_tasks IS NULL',
    );
    await customStatement(
      'UPDATE todo_tasks_table SET completed = 0 WHERE completed IS NULL',
    );
    await customStatement(
      'UPDATE todo_tasks_table SET starred = 0 WHERE starred IS NULL',
    );
    // Columns added via _addSettingsColumnIfNotExists (or the weatherChartCurveTension
    // try/catch) can be left NULL forever if the column already existed on disk from
    // branch churn, since the guard then skips the ADD COLUMN that would apply the
    // Dart-side default. Backfill them unconditionally so a non-nullable read never
    // hits a null-check crash regardless of migration history.
    await customStatement(
      'UPDATE settings_table SET weather_chart_curve_tension = 0.22 WHERE weather_chart_curve_tension IS NULL',
    );
    await customStatement(
      'UPDATE settings_table SET dev_show_journal_remote_pull_button = 0 WHERE dev_show_journal_remote_pull_button IS NULL',
    );
    await customStatement(
      'UPDATE settings_table SET journal_show_all_entries = 0 WHERE journal_show_all_entries IS NULL',
    );
    await customStatement(
      'UPDATE settings_table SET todo_show_all_tasks = 0 WHERE todo_show_all_tasks IS NULL',
    );
    await customStatement(
      'UPDATE settings_table SET dev_show_fps_counter = 0 WHERE dev_show_fps_counter IS NULL',
    );
    await customStatement(
      'UPDATE settings_table SET snippets_enabled = 1 WHERE snippets_enabled IS NULL',
    );
    await customStatement(
      'UPDATE settings_table SET custom_quotes_only = 0 WHERE custom_quotes_only IS NULL',
    );
    await customStatement(
      "UPDATE settings_table SET snippet_expand_key = 'tab' WHERE snippet_expand_key IS NULL",
    );
    for (final column in [
      'leet_code_hide_difficulty',
      'leet_code_hide_tags',
      'leet_code_hide_question_name',
      'leet_code_hide_description',
      'leet_code_hide_examples',
      'leet_code_hide_complexity',
      'leet_code_hide_code',
    ]) {
      await customStatement(
        'UPDATE settings_table SET $column = 0 WHERE $column IS NULL',
      );
    }
    for (final column in [
      'show_mood',
      'show_weather',
      'show_quotes',
      'include_in_all_view',
    ]) {
      await customStatement(
        'UPDATE journals_table SET $column = 1 WHERE $column IS NULL',
      );
    }
    await customStatement(
      'UPDATE todo_lists_table SET include_in_all_view = 1 '
      'WHERE include_in_all_view IS NULL',
    );
    await customStatement(
      'UPDATE settings_table SET dev_slow_calendar_animations = 0 WHERE dev_slow_calendar_animations IS NULL',
    );
    await customStatement(
      'UPDATE settings_table SET geometric_texture_scale = 10.0 WHERE geometric_texture_scale IS NULL',
    );
    await customStatement(
      'UPDATE settings_table SET geometric_texture_intensity = 0.85 WHERE geometric_texture_intensity IS NULL',
    );
    await customStatement(
      'UPDATE settings_table SET geometric_texture_focal_spread = 1.0 WHERE geometric_texture_focal_spread IS NULL',
    );
    await customStatement(
      'UPDATE settings_table SET geometric_texture_focal_point_x = 1.0 WHERE geometric_texture_focal_point_x IS NULL',
    );
    await customStatement(
      'UPDATE settings_table SET geometric_texture_focal_point_y = 0.5 WHERE geometric_texture_focal_point_y IS NULL',
    );
    await customStatement(
      'UPDATE settings_table SET geometric_texture_variation_floor = 0.75 WHERE geometric_texture_variation_floor IS NULL',
    );
    await customStatement(
      "UPDATE settings_table SET startup_page_mode = 'first' WHERE startup_page_mode IS NULL",
    );
    await customStatement(
      'UPDATE settings_table SET geometric_wave_enabled = 0 WHERE geometric_wave_enabled IS NULL',
    );
    await customStatement(
      "UPDATE settings_table SET geometric_wave_shape = 'linear' WHERE geometric_wave_shape IS NULL",
    );
    await customStatement(
      'UPDATE settings_table SET geometric_wave_direction_degrees = 135.0 WHERE geometric_wave_direction_degrees IS NULL',
    );
    await customStatement(
      'UPDATE settings_table SET geometric_wave_speed = 0.4 WHERE geometric_wave_speed IS NULL',
    );
    await customStatement(
      'UPDATE settings_table SET geometric_wave_width = 0.08 WHERE geometric_wave_width IS NULL',
    );
    await customStatement(
      'UPDATE settings_table SET geometric_wave_period = 7.0 WHERE geometric_wave_period IS NULL',
    );
    await customStatement(
      'UPDATE settings_table SET geometric_wave_pop_hold_seconds = 0.6 WHERE geometric_wave_pop_hold_seconds IS NULL',
    );
    await customStatement(
      'UPDATE settings_table SET geometric_wave_pop_scale = 1.4 WHERE geometric_wave_pop_scale IS NULL',
    );
    await customStatement(
      'UPDATE settings_table SET geometric_wave_pop_brightness = 0.32 WHERE geometric_wave_pop_brightness IS NULL',
    );
    await customStatement(
      'UPDATE settings_table SET geometric_wave_mask_density = 0.5 WHERE geometric_wave_mask_density IS NULL',
    );
    await customStatement(
      'UPDATE settings_table SET geometric_wave_mask_cluster_scale = 5.0 WHERE geometric_wave_mask_cluster_scale IS NULL',
    );
    await customStatement(
      'UPDATE settings_table SET geometric_wave_twinkle_sparsity = 0.15 WHERE geometric_wave_twinkle_sparsity IS NULL',
    );
    await customStatement(
      'UPDATE settings_table SET show_annualized_subscription_cost = 0 WHERE show_annualized_subscription_cost IS NULL',
    );
    await customStatement(
      "UPDATE settings_table SET weight_unit = 'lb' WHERE weight_unit IS NULL",
    );
    await customStatement(
      'UPDATE settings_table SET workout_rest_timer_enabled = 0 WHERE workout_rest_timer_enabled IS NULL',
    );
    await customStatement(
      'UPDATE settings_table SET workout_rest_seconds = 90 WHERE workout_rest_seconds IS NULL',
    );
    await customStatement(
      'UPDATE settings_table SET show_workouts_on_calendar = 0 WHERE show_workouts_on_calendar IS NULL',
    );
    await customStatement(
      'UPDATE settings_table SET show_workout_statistics = 0 WHERE show_workout_statistics IS NULL',
    );
  }

  /// Converts every unix-second INTEGER timestamp in all tables to ISO-8601
  /// text. Called once during the schema-v57 migration.  The format string
  /// produces e.g. "2026-07-28T02:36:57Z" which [DateTime.parse] accepts.
  Future<void> _migrateUnixSecondsToIsoText() async {
    // Helper: all non-nullable datetime columns across all tables.
    const nonNullable = <(String, String)>[
      ('journals_table', 'created_at'),
      ('journals_table', 'updated_at'),
      ('journal_entries_table', 'entry_date'),
      ('journal_entries_table', 'created_at'),
      ('journal_entries_table', 'updated_at'),
      ('dream_entries_table', 'entry_date'),
      ('dream_entries_table', 'created_at'),
      ('dream_entries_table', 'updated_at'),
      ('todo_lists_table', 'created_at'),
      ('todo_lists_table', 'updated_at'),
      ('todo_tasks_table', 'created_at'),
      ('todo_tasks_table', 'updated_at'),
      ('calendars_table', 'created_at'),
      ('calendars_table', 'updated_at'),
      ('calendar_events_table', 'start'),
      ('calendar_events_table', 'end'),
      ('calendar_events_table', 'created_at'),
      ('calendar_events_table', 'updated_at'),
      ('trackers_table', 'created_at'),
      ('trackers_table', 'updated_at'),
      ('tracker_values_table', 'period_start'),
      ('tracker_values_table', 'created_at'),
      ('tracker_values_table', 'updated_at'),
      ('transactions_table', 'occurred_at'),
      ('transactions_table', 'created_at'),
      ('transactions_table', 'updated_at'),
      ('subscriptions_table', 'anchor_due_date'),
      ('subscriptions_table', 'created_at'),
      ('subscriptions_table', 'updated_at'),
      ('budgets_table', 'created_at'),
      ('budgets_table', 'updated_at'),
      ('finance_categories_table', 'created_at'),
      ('finance_categories_table', 'updated_at'),
      ('assets_table', 'created_at'),
      ('assets_table', 'updated_at'),
      ('asset_valuations_table', 'as_of'),
      ('asset_valuations_table', 'created_at'),
      ('asset_valuations_table', 'updated_at'),
      ('savings_goals_table', 'created_at'),
      ('savings_goals_table', 'updated_at'),
      ('goal_allocations_table', 'allocated_at'),
      ('goal_allocations_table', 'created_at'),
      ('goal_allocations_table', 'updated_at'),
      ('pinned_notes_table', 'created_at'),
      ('dismissed_notifications_table', 'dismissed_at'),
      ('sync_conflicts_table', 'detected_at'),
      ('pending_uploads_table', 'added_at'),
    ];

    // Nullable datetime columns — same conversion, NULL rows are
    // implicitly skipped by the WHERE typeof(...) = 'integer' guard.
    const nullable = <(String, String)>[
      ('journals_table', 'deleted_at'),
      ('journal_entries_table', 'timestamp'),
      ('journal_entries_table', 'deleted_at'),
      ('dream_entries_table', 'deleted_at'),
      ('todo_lists_table', 'deleted_at'),
      ('todo_tasks_table', 'due_date'),
      ('todo_tasks_table', 'due_date_set_at'),
      ('todo_tasks_table', 'deleted_at'),
      ('calendars_table', 'deleted_at'),
      ('calendar_events_table', 'deleted_at'),
      ('trackers_table', 'deleted_at'),
      ('tracker_values_table', 'deleted_at'),
      ('transactions_table', 'deleted_at'),
      ('subscriptions_table', 'deleted_at'),
      ('budgets_table', 'deleted_at'),
      ('finance_categories_table', 'deleted_at'),
      ('assets_table', 'deleted_at'),
      ('asset_valuations_table', 'deleted_at'),
      ('savings_goals_table', 'target_date'),
      ('savings_goals_table', 'deleted_at'),
      ('goal_allocations_table', 'deleted_at'),
      ('settings_table', 'weather_fetched_at'),
      ('settings_table', 'weather_location_updated_at'),
    ];

    for (final (table, col) in [...nonNullable, ...nullable]) {
      await customStatement(
        "UPDATE $table "
        "SET $col = strftime('%Y-%m-%dT%H:%M:%SZ', CAST($col AS INTEGER), 'unixepoch') "
        "WHERE typeof($col) = 'integer'",
      );
    }
  }

  /// Removes rows written under a virtual tracker's id.
  ///
  /// The built-in "Journal Entries", "Best Streak", "Words", "Dream Logged"
  /// and "Worked Out" trackers are derived at display time —
  /// `trackerValuesProvider` short-circuits their ids and never reads this
  /// table — but the analytics page's sparkline editor had no guard, so
  /// tapping the Streak or Words chart wrote real rows that nothing could
  /// ever read back. They also accumulated forever: `purgeExpiredDeleted`
  /// only deletes rows carrying a `deletedAt`, and these have none.
  Future<void> _deleteVirtualTrackerValues() async {
    // `substr` rather than `LIKE '__default_%'`: `_` is a single-character
    // wildcard to LIKE, and the ESCAPE clause that would fix it needs a
    // backslash literal in a Dart string inside a SQL string. This says
    // exactly what it means.
    await customStatement(
      "DELETE FROM tracker_values_table "
      "WHERE substr(tracker_id, 1, 10) = '__default_'",
    );
  }

  /// Re-files every weekly tracker value on a Monday.
  ///
  /// Weekly values used to be stored on whichever weekday the
  /// `weekStartsOnMonday` *display* setting named, and flipping it re-anchored
  /// the whole table — so a per-device preference repartitioned synced data.
  /// Storage is now pinned to Monday (`kTrackerStorageWeekStartsMonday`), and
  /// the Sunday-anchored rows a previous flip left behind would otherwise be
  /// invisible to every lookup, which all match on an exact date.
  ///
  /// Two repairs in one pass:
  ///  * the *round to the nearest local midnight* step undoes
  ///    `periodStartFor`'s old `subtract(Duration(days: n))`, which landed at
  ///    23:00 the day before across a DST spring-forward and floored the week
  ///    onto the wrong date;
  ///  * mapping through `+1 day` picks the Monday-anchored week holding six of
  ///    the old Sunday-anchored week's seven days, which is also the week each
  ///    row's *id* was already derived from.
  ///
  /// A no-op for rows already anchored to Monday, so it is safe whatever the
  /// device's setting was.
  Future<void> _reanchorWeeklyTrackerValuesToMonday() async {
    final weekly = await (select(
      trackersTable,
    )..where((t) => t.cadence.equals('weekly'))).get();
    if (weekly.isEmpty) return;

    final rows = await (select(
      trackerValuesTable,
    )..where((v) => v.trackerId.isIn(weekly.map((t) => t.id).toList()))).get();

    for (final row in rows) {
      final local = row.periodStart;
      // A no-op for a row already on a Monday, so an up-to-date database pays
      // no sync traffic.
      final anchored = weeklyTrackerStorageAnchor(local);
      if (anchored == local) continue;

      // Written through drift's own mapping rather than a hand-built string:
      // this database stores date times as local wall time with an explicit
      // offset, which is not something to reproduce by hand in SQL.
      await (update(
        trackerValuesTable,
      )..where((v) => v.id.equals(row.id))).write(
        TrackerValuesTableCompanion(
          periodStart: Value(anchored),
          updatedAt: Value(DateTime.now().toUtc()),
          // Bumped so the repair outranks the stale copy still on the server
          // rather than being reverted by the next pull.
          version: Value(row.version + 1),
        ),
      );
    }
  }

  static AppDatabase create() {
    return AppDatabase(_openConnection());
  }

  /// Streams close synchronously: a widget test's fake clock never fires the
  /// timer drift otherwise waits on, and [close] then hangs once any query
  /// stream (Gaia's page watches several) has been listened to.
  static AppDatabase inMemory() {
    return AppDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
  }
}

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    // Resolve the path on this isolate — path_provider needs the platform
    // channel, which only exists here.
    final dir = await appDataDirectory();
    final file = File(p.join(dir.path, 'voyager.sqlite'));
    // Run sqlite on its own isolate. NativeDatabase's FFI calls are
    // synchronous under their Futures, so on the UI isolate every read and
    // write blocks whatever frame it lands in — a task completion, for
    // instance, fires several writes plus a re-read of every list right while
    // the row is animating. In the background the UI isolate only pays for the
    // message hop.
    return NativeDatabase.createInBackground(
      file,
      // Wait out another connection's lock instead of failing the write at
      // once. Without it, anything else reading the file — a DB browser, a
      // backup tool — holding a shared lock at the wrong moment threw
      // "database is locked" straight out of a sync pull.
      setup: (db) => db.execute('PRAGMA busy_timeout = 5000;'),
    );
  });
}
