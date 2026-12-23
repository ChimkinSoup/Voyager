import 'dart:async';
import 'dart:convert';

// ignore_for_file: prefer_initializing_formals
import 'package:firebase_core/firebase_core.dart' show FirebaseException;
import 'package:flutter/foundation.dart';
import 'package:voyager/core/dev/error_logger.dart';
import 'package:voyager/core/dev/perf_stall_logger.dart';
import 'package:voyager/core/constants/app_constants.dart';
import 'package:voyager/core/dev/dev_flags.dart';
import 'package:voyager/core/soft_delete/erasure.dart';
import 'package:voyager/core/sync/char_ops_encoder.dart';
import 'package:voyager/core/sync/crdt_document_resolver.dart';
import 'package:voyager/core/constants/calendar_constants.dart';
import 'package:voyager/core/constants/journal_constants.dart';
import 'package:voyager/core/constants/todo_constants.dart';
import 'package:voyager/core/sync/unsent_text.dart';
import 'package:voyager/core/utils/ids.dart';
import 'package:voyager/core/utils/journal_tags.dart';
import 'package:voyager/core/sync/firestore_collections.dart';
import 'package:voyager/core/sync/firestore_document_mapper.dart';
import 'package:voyager/core/sync/synced_write_notifier.dart';
import 'package:voyager/core/sync/note_sync.dart';
import 'package:voyager/core/sync/outbox_sync_worker.dart';
import 'package:voyager/core/sync/pending_text_merge.dart';
import 'package:voyager/core/sync/photo_series_settle.dart';
import 'package:voyager/core/sync/scroll_activity_gate.dart';
import 'package:voyager/core/sync/soft_delete_policy.dart';
import 'package:voyager/core/sync/text_delta_injector.dart';
import 'package:voyager/core/sync/sync_activity.dart';
import 'package:voyager/core/sync/sync_conflict_detector.dart';
import 'package:voyager/core/sync/sync_engine.dart';
import 'package:voyager/core/sync/sync_watermark_store.dart';
import 'package:voyager/domain/models/sync_conflict.dart';
import 'package:voyager/domain/services/character_op_session.dart';
import 'package:voyager/domain/services/character_operation.dart';
import 'package:voyager/domain/services/character_sequence_crdt_merger.dart';
import 'package:voyager/domain/models/analytics_models.dart';
import 'package:voyager/domain/models/calendar_models.dart';
import 'package:voyager/domain/models/contribution_room_models.dart';
import 'package:voyager/domain/models/dream_models.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/domain/models/enums.dart';
import 'package:voyager/domain/models/finance_models.dart';
import 'package:voyager/domain/models/job_models.dart';
import 'package:voyager/domain/models/journal_models.dart';
import 'package:voyager/domain/models/leetcode_cheat_models.dart';
import 'package:voyager/domain/models/leetcode_models.dart';
import 'package:voyager/domain/models/life_tracker_models.dart';
import 'package:voyager/domain/models/notification_models.dart';
import 'package:voyager/domain/models/ranking_models.dart';
import 'package:voyager/domain/models/reminder_models.dart';
import 'package:voyager/domain/models/settings_models.dart';
import 'package:voyager/domain/models/soft_deletable.dart';
import 'package:voyager/domain/models/study_models.dart';
import 'package:voyager/domain/services/periodic_prompt_service.dart'
    show
        isOnWeeklyTrackerMonday,
        kTrackerStorageWeekStartsMonday,
        weeklyTrackerStorageAnchor;
import 'package:voyager/domain/services/study_deck_graph.dart';
import 'package:voyager/domain/models/workout_models.dart';
import 'package:voyager/domain/models/todo_models.dart';
import 'package:voyager/data/remote/firestore_sync_repository.dart';
import 'package:voyager/domain/models/media_models.dart';
import 'package:voyager/domain/models/photo_series_models.dart';
import 'package:voyager/domain/repositories/repositories.dart';

class RemoteSyncService {
  RemoteSyncService({
    required SyncRepository syncRepository,
    required JournalRepository journalRepository,
    required DreamRepository dreamRepository,
    required TodoRepository todoRepository,
    required LeetCodeRepository leetCodeRepository,
    required StudyRepository studyRepository,
    required WorkoutRepository workoutRepository,
    required JobRepository jobRepository,
    required RankingRepository rankingRepository,
    required CalendarRepository calendarRepository,
    required TrackerRepository trackerRepository,
    required FinanceRepository financeRepository,
    required NotificationRepository notificationRepository,
    required ReminderRepository reminderRepository,
    required BucketListRepository bucketListRepository,
    required MediaRepository mediaRepository,
    required PhotoSeriesRepository photoSeriesRepository,
    required GaiaRepository gaiaRepository,
    required SettingsRepository settingsRepository,
    required SyncEngine syncEngine,
    SyncConflictRepository? syncConflictRepository,
    this.onConflictStored,
    SyncActivityController? syncActivity,
    CrdtDocumentResolver? crdtResolver,
    CharacterOpRegistry? charOpRegistry,
    SyncConflictDetector? conflictDetector,
    SyncWatermarkStore? watermarkStore,
    Duration uploadDebounceDelay = const Duration(seconds: syncDebounceSeconds),
    this.deviceId = 'local-device',
    this.forceConflictUi = false,
  }) : _syncRepository = syncRepository,
       _journalRepository = journalRepository,
       _dreamRepository = dreamRepository,
       _todoRepository = todoRepository,
       _leetCodeRepository = leetCodeRepository,
       _studyRepository = studyRepository,
       _workoutRepository = workoutRepository,
       _jobRepository = jobRepository,
       _rankingRepository = rankingRepository,
       _calendarRepository = calendarRepository,
       _trackerRepository = trackerRepository,
       _financeRepository = financeRepository,
       _notificationRepository = notificationRepository,
       _reminderRepository = reminderRepository,
       _bucketListRepository = bucketListRepository,
       _mediaRepository = mediaRepository,
       _photoSeriesRepository = photoSeriesRepository,
       _gaiaRepository = gaiaRepository,
       _settingsRepository = settingsRepository,
       _syncEngine = syncEngine,
       _syncConflictRepository = syncConflictRepository,
       _syncActivity = syncActivity,
       _crdtResolver = crdtResolver ?? CrdtDocumentResolver(),
       _charOpRegistry = charOpRegistry ?? CharacterOpRegistry(),
       _ownsCharOpRegistry = charOpRegistry == null,
       _conflictDetector = conflictDetector ?? SyncConflictDetector(),
       _watermarkStore = watermarkStore ?? MemorySyncWatermarkStore(),
       _charMerger = CharacterSequenceCrdtMerger(),
       _uploadDebounceDelay = uploadDebounceDelay;

  /// Hears of each conflict as it is stored. A pull refreshes the conflict
  /// banner when it ends, but the outbox stores conflicts too (BUG-789).
  final void Function()? onConflictStored;

  final SyncRepository _syncRepository;
  final JournalRepository _journalRepository;
  final DreamRepository _dreamRepository;
  final TodoRepository _todoRepository;
  final LeetCodeRepository _leetCodeRepository;
  final StudyRepository _studyRepository;
  final WorkoutRepository _workoutRepository;
  final JobRepository _jobRepository;
  final RankingRepository _rankingRepository;
  final CalendarRepository _calendarRepository;
  final TrackerRepository _trackerRepository;
  final FinanceRepository _financeRepository;
  final NotificationRepository _notificationRepository;
  final ReminderRepository _reminderRepository;
  final BucketListRepository _bucketListRepository;
  final MediaRepository _mediaRepository;
  final PhotoSeriesRepository _photoSeriesRepository;
  final GaiaRepository _gaiaRepository;
  final SettingsRepository _settingsRepository;
  final SyncEngine _syncEngine;
  final SyncConflictRepository? _syncConflictRepository;
  final SyncActivityController? _syncActivity;
  final CrdtDocumentResolver _crdtResolver;
  final CharacterOpRegistry _charOpRegistry;

  /// False when the registry was handed in, in which case it outlives this
  /// service — see `charOpRegistryProvider`.
  final bool _ownsCharOpRegistry;
  final SyncConflictDetector _conflictDetector;
  final SyncWatermarkStore _watermarkStore;

  /// Each collection's [SyncWatermark.changedSince] as of its last pull, so
  /// [LiveSyncController] can listen from where the pull left off.
  final Map<String, DateTime> _changedSince = {};

  /// How often a collection is pulled whole regardless of its watermark.
  ///
  /// The safety net for writes the watermark can't see: one from a build that
  /// predates the server write time (a `merge` upsert keeps the old stamp),
  /// or an operation-log entry whose document write never followed.
  static const _fullPullInterval = Duration(days: 7);

  /// How far behind this device's clock a full pull sets the mark when no
  /// document it found carries a server write time. Generous because the
  /// only cost is re-pulling what changed in that window.
  static const _clockAllowance = Duration(hours: 1);
  final CharacterSequenceCrdtMerger _charMerger;
  final Duration _uploadDebounceDelay;
  final String deviceId;
  bool forceConflictUi;
  var _forceNextDownloadConflict = false;
  final Map<String, Timer> _activeDebouncers = {};
  final Map<String, Future<void>> _localSaveChains = {};
  final Map<String, Future<void> Function()> _pendingRemoteSaves = {};

  /// The collection and id behind each [_pendingRemoteSaves] key, which the
  /// key's `collection_id` spelling cannot be split back into.
  final Map<String, ({String collection, String documentId})>
  _pendingRemoteSaveTargets = {};

  /// Each document's uploads, one at a time — see [_runRemoteSave].
  final Map<String, Future<void>> _remoteSaveChains = {};
  final Map<String, int> _localSaveGenerations = {};
  final Set<String> _activelyEditedDocuments = {};

  /// Documents [permanentlyDeleteFromRemote] is purging. Their removal reaches
  /// live sync while the operation log is still being deleted, and a re-seed
  /// started from it then loaded the old log (BUG-247): the purge re-seeds
  /// them itself once the log is gone.
  final Set<String> _purgingDocuments = {};
  final PendingTextMergeBuffer _pendingTextMergeBuffer =
      PendingTextMergeBuffer();

  /// Operation-log length that triggers compaction — see
  /// [compactOperationLog]. High enough that ordinary editing never pays for
  /// it, low enough that resolving a document stays cheap.
  static const operationLogCompactionThreshold = 200;

  /// How stale every other device's operations must be before this one will
  /// rewrite the shared log.
  static const _compactionForeignWriteCooloff = Duration(hours: 24);

  /// Documents with compaction in flight, so two overlapping triggers can't
  /// both write a baseline and delete each other's.
  final Set<String> _compactingDocuments = {};

  /// What this device recently pushed for a document, oldest first, keyed by
  /// [documentKey].
  ///
  /// Every push inside [_selfEchoWindow] is kept, not just the latest. When
  /// uploads run back to back — a slow network after waking — the server's
  /// confirmation of one write arrives after the next write has been marked,
  /// and a single mark compared it against the newer content, called it a
  /// foreign edit and reloaded every provider.
  ///
  /// Firestore's snapshot listener fires for our own writes, not just for
  /// changes from other devices. The local-cache copy of a write is left out
  /// at the source ([SyncRepository.watchCollection]), but the server's
  /// confirmation still arrives looking like any other change, so
  /// [LiveSyncController] would otherwise CRDT-merge and re-write every
  /// document we just saved a second time. Since we already hold the freshest
  /// local state for anything we just pushed, that echo is safe to skip.
  ///
  /// Matched on *content*, not on time. A mark that suppressed anything
  /// arriving within a fixed window would also swallow a genuine edit another
  /// device made inside it — and because consuming removes the entry, nothing
  /// would ever redeliver it: two devices on one todo list would silently
  /// diverge. Comparing the delivered document against what we pushed skips
  /// only our own echo and lets everything else through.
  final Map<String, List<_SelfEcho>> _selfEchoes = {};

  /// How long a mark stays eligible. Only a backstop now that the test is
  /// content-based — it bounds the map rather than deciding correctness.
  static const _selfEchoWindow = Duration(seconds: 15);

  /// When [_markSelfEcho] last swept every document's expired marks.
  Duration? _lastSelfEchoSweep;

  final _echoStopwatch = Stopwatch()..start();

  /// The time echo marks are stamped and aged by. Monotonic, so a wall clock
  /// stepped back by time sync can neither expire a live mark nor keep a stale
  /// one. Replaceable so tests can step past [_selfEchoWindow] without waiting
  /// it out.
  @visibleForTesting
  late Duration Function() echoClock = () => _echoStopwatch.elapsed;

  /// How many echo marks are held across every document.
  @visibleForTesting
  int get selfEchoMarkCount =>
      _selfEchoes.values.fold(0, (count, echoes) => count + echoes.length);

  void _markSelfEcho(
    String collection,
    String localDocumentId,
    Map<String, dynamic> payload,
  ) {
    final now = echoClock();
    // Swept at most once per window, so a signed-out session (whose pulls
    // never consume anything) can't accumulate one entry per document forever,
    // without a batch upload rescanning every mark for each document it writes.
    // [_consumeSelfEcho] drops expired marks itself, so this only bounds memory.
    final lastSweep = _lastSelfEchoSweep;
    if (lastSweep == null || now - lastSweep >= _selfEchoWindow) {
      _lastSelfEchoSweep = now;
      _selfEchoes.removeWhere((_, echoes) {
        echoes.removeWhere((echo) => _isExpired(echo, now));
        return echoes.isEmpty;
      });
    }
    _selfEchoes
        .putIfAbsent(documentKey(collection, localDocumentId), () => [])
        .add(
          _SelfEcho(
            keys: payload.keys.toList(growable: false),
            fingerprint: _payloadFingerprint(payload),
            payload: PerfStallLogger.instance.enabled ? payload : null,
          ),
        );
  }

  /// A mark ages only once its write has finished. Firestore holds a write
  /// made offline until the network is back and confirms it then, however
  /// long that took — so a window counted from the mark expired our own
  /// offline typing before its confirmation arrived, the confirmation read as
  /// another device's edit, and an entry open in the editor had that "edit"
  /// injected into text that already held it: the typing appeared twice.
  static bool _isExpired(_SelfEcho echo, Duration now) {
    final settledAt = echo.settledAt;
    return settledAt != null && now - settledAt >= _selfEchoWindow;
  }

  /// Runs [write] for the marks [localDocumentIds] hold right now, then starts
  /// their [_selfEchoWindow].
  ///
  /// Marks still in flight from an earlier write to the same document are
  /// settled too: uploads to one document run one at a time, so that write has
  /// finished by the time this one has.
  Future<void> _settleEchoesAfter(
    String collection,
    Iterable<String> localDocumentIds,
    Future<void> Function() write,
  ) async {
    final marks = _unsettledEchoes(collection, localDocumentIds);
    try {
      await write();
    } catch (error) {
      _settleEchoes(marks, error: error);
      rethrow;
    }
    _settleEchoes(marks);
  }

  List<_SelfEcho> _unsettledEchoes(
    String collection,
    Iterable<String> localDocumentIds,
  ) => [
    for (final id in localDocumentIds)
      ...?_selfEchoes[documentKey(collection, id)]?.where(
        (echo) => echo.settledAt == null,
      ),
  ];

  /// Starts [marks]' window — unless their write timed out: Firestore still
  /// holds that write and confirms it once it gets through, so its marks wait
  /// for that, or for the next write to the document.
  void _settleEchoes(List<_SelfEcho> marks, {Object? error}) {
    if (error is TimeoutException) return;
    final now = echoClock();
    for (final mark in marks) {
      mark.settledAt ??= now;
    }
  }

  /// Whether [remote] is the echo of our own recent write to this document.
  bool _consumeSelfEcho(
    String collection,
    String localDocumentId,
    Map<String, dynamic>? remote,
  ) {
    final key = documentKey(collection, localDocumentId);
    final echoes = _selfEchoes[key];
    final now = echoClock();
    final hadMarks = echoes != null && echoes.isNotEmpty;
    echoes?.removeWhere((echo) => _isExpired(echo, now));
    if (echoes == null || echoes.isEmpty) {
      _selfEchoes.remove(key);
      PerfStallLogger.instance.breadcrumb(
        hadMarks
            ? 'remote change after our echo marks expired (a slow '
                  'confirmation, or another device): $key'
            : 'remote change with no echo mark (another device, or an '
                  'unmarked write): $key',
      );
      return false;
    }
    if (remote == null) return false;

    // Uploads write with `merge: true`, so the stored document is a superset of
    // what we sent. Comparing only the keys we actually pushed is what makes a
    // field some other writer left on the document (the weather cache on
    // `settings`, say) stop looking like a foreign edit.
    // Marks for one document nearly always push the same keys, so the remote
    // is fingerprinted again only when a mark's keys differ from the last.
    List<String>? fingerprintedKeys;
    String? remoteFingerprint;
    bool isEchoOf(_SelfEcho echo) {
      if (!listEquals(echo.keys, fingerprintedKeys)) {
        fingerprintedKeys = echo.keys;
        remoteFingerprint = _payloadFingerprint({
          for (final key in echo.keys)
            if (remote.containsKey(key)) key: remote[key],
        });
      }
      return remoteFingerprint == echo.fingerprint;
    }

    // On a match, the matched mark and newer ones are kept: the same
    // confirmation can come round again — a failed pull re-reads it, a
    // restarted listener resends it — and it is still ours. Older marks are
    // dropped, since the document has moved past them; left in place, a later
    // write that happens to restore their content would be skipped as ours.
    // The newest match is taken for the same reason: when two pushes carried
    // the same content, the document is at the later one, and a coalesced
    // delivery may be all that arrives of the pushes in between. A mismatch is
    // a foreign edit, which supersedes every mark.
    final matched = echoes.lastIndexWhere(isEchoOf);
    if (matched < 0) {
      if (PerfStallLogger.instance.enabled) {
        _breadcrumbEchoMismatch(key, echoes.last, remote);
      }
      _selfEchoes.remove(key);
      return false;
    }
    echoes.removeRange(0, matched);
    return true;
  }

  /// Names the fields that kept [remote] from matching what was pushed, so the
  /// perf stall log can say why an echo of our own write reloaded the app.
  void _breadcrumbEchoMismatch(
    String key,
    _SelfEcho echo,
    Map<String, dynamic> remote,
  ) {
    String show(Object? value) {
      final text = '${jsonEncode(_sortedKeys(value))} (${value.runtimeType})';
      return text.length > 120 ? '${text.substring(0, 120)}...' : text;
    }

    final pushed = echo.payload;
    final differing = [
      if (pushed == null)
        'marked before logging was on, so the pushed fields were not kept'
      else
        for (final field in echo.keys)
          if (!remote.containsKey(field))
            '$field: missing remotely'
          else if (jsonEncode(_sortedKeys(remote[field])) !=
              jsonEncode(_sortedKeys(pushed[field])))
            '$field: pushed ${show(pushed[field])}, '
                'got ${show(remote[field])}',
    ];
    PerfStallLogger.instance.breadcrumb(
      'echo MISMATCH (treated as a foreign edit): $key -- '
      '${differing.join('; ')}',
    );
  }

  /// A payload rendered so two of them compare equal when their contents are.
  ///
  /// Keys are sorted because a document coming back from Firestore carries no
  /// promise about the order its fields arrive in — nested maps' included:
  /// a ranking's field values and stamps are written in the order they were
  /// set and come back sorted, and sorting only the top level made every
  /// ranking echo look like another device's edit.
  String _payloadFingerprint(Map<String, dynamic> payload) =>
      jsonEncode(_sortedKeys(payload));

  static Object? _sortedKeys(Object? value) => switch (value) {
    Map() => {
      for (final key in value.keys.cast<String>().toList()..sort())
        key: _sortedKeys(value[key]),
    },
    List() => [for (final item in value) _sortedKeys(item)],
    _ => value,
  };

  CharacterOpRegistry get charOpRegistry => _charOpRegistry;

  void recordJournalTextChange({
    required String entryId,
    required String before,
    required String after,
  }) {
    _recordTextChange(
      FirestoreCollections.journalEntries,
      entryId,
      before: before,
      after: after,
    );
  }

  void recordDreamTextChange({
    required String entryId,
    required String before,
    required String after,
  }) {
    _recordTextChange(
      FirestoreCollections.dreamEntries,
      entryId,
      before: before,
      after: after,
    );
  }

  void recordTodoNotesChange({
    required String taskId,
    required String before,
    required String after,
  }) {
    _recordTextChange(
      FirestoreCollections.todoTasks,
      taskId,
      before: before,
      after: after,
    );
  }

  /// Records an editor's edit from [before] to [after] against the session.
  ///
  /// The session is supposed to spell [before] already, and when it does this
  /// is a plain diff. When it doesn't — the session has absorbed another
  /// device's characters the editor is not showing yet, or the editor was
  /// re-seeded by a route the session never saw — diffing [before] against it
  /// used to fall through to `resetFromText`, which re-seeds every character
  /// under fresh ids at fresh positions while the old ones stay live in the
  /// shared log: the whole document twice on the next merge. The user's edit is
  /// re-applied onto the session's own text instead, so only what they typed
  /// becomes operations.
  void _recordTextChange(
    String collection,
    String documentId, {
    required String before,
    required String after,
  }) {
    final session = _charOpRegistry.session(collection, documentId);
    // The editor is still fetching the log. A session seeded from the
    // on-screen text now would hold characters at positions only this device
    // has: typing anchored on them sorts before the whole document everywhere
    // else, and the log, folded in when it lands, sits beside the seed — the
    // text twice. The edit is recorded against the log once it arrives.
    final key = documentKey(collection, documentId);
    if (session == null && _preparingSessions.containsKey(key)) {
      (_editsAwaitingLog[key] ??= []).add((before: before, after: after));
      return;
    }
    final current = session?.text;
    // The editor catching up to text the session already holds — a pull it
    // has absorbed, re-seeded into the field — is not an edit.
    if (current != null && current != before && current == after) return;
    final rebased = current != null && current != before;
    _charOpRegistry.recordTextChange(
      collection: collection,
      documentId: documentId,
      clientId: deviceId,
      before: current ?? before,
      after: rebased
          ? _rebaseEdit(onto: current, before: before, after: after)
          : after,
    );
    // The editor lacks text the session holds, and its row is saved from what
    // it shows: another device's text stayed missing on this device for good
    // while the session, the cloud and the other device kept it (BUG-258).
    // Shown once the editor has finished taking this edit, so the edit it is
    // recording isn't diffed against text it hasn't stored yet.
    if (rebased) {
      scheduleMicrotask(() {
        final text = _charOpRegistry.session(collection, documentId)?.text;
        if (text == null) return;
        _pendingTextMergeBuffer.catchUpEditor(
          collection: collection,
          documentId: documentId,
          editorText: after,
          sessionText: text,
        );
      });
    }
  }

  /// Replaces what an open editor shows with [text] from SQLite.
  ///
  /// Diffed from the session's own text rather than from what the editor held:
  /// after a pull the session has already absorbed the operations that produced
  /// [text], so there is usually nothing to record at all. Recording the
  /// editor's old text against [text] is what re-inserted another device's
  /// characters as this device's own.
  void reanchorEditorText({
    required String collection,
    required String documentId,
    required String text,
  }) {
    final session = _charOpRegistry.session(collection, documentId);
    if (session == null || session.text == text) return;
    _charOpRegistry.recordTextChange(
      collection: collection,
      documentId: documentId,
      clientId: deviceId,
      before: session.text,
      after: text,
    );
  }

  /// [after] is [before] with one contiguous edit; returns [onto] with that
  /// same edit applied where it can be placed unambiguously.
  ///
  /// Text the edit did not touch is never removed: a deletion inside a span
  /// where [before] and [onto] disagree is applied only if the deleted text can
  /// be found there, and an insertion there lands at the start of the span.
  static String _rebaseEdit({
    required String onto,
    required String before,
    required String after,
  }) {
    var start = 0;
    while (start < before.length &&
        start < after.length &&
        before.codeUnitAt(start) == after.codeUnitAt(start)) {
      start++;
    }
    var beforeEnd = before.length;
    var afterEnd = after.length;
    while (beforeEnd > start &&
        afterEnd > start &&
        before.codeUnitAt(beforeEnd - 1) == after.codeUnitAt(afterEnd - 1)) {
      beforeEnd--;
      afterEnd--;
    }
    final deleted = before.substring(start, beforeEnd);
    final inserted = after.substring(start, afterEnd);

    var shared = 0;
    while (shared < before.length &&
        shared < onto.length &&
        before.codeUnitAt(shared) == onto.codeUnitAt(shared)) {
      shared++;
    }
    var sharedTail = 0;
    while (sharedTail < before.length - shared &&
        sharedTail < onto.length - shared &&
        before.codeUnitAt(before.length - 1 - sharedTail) ==
            onto.codeUnitAt(onto.length - 1 - sharedTail)) {
      sharedTail++;
    }

    final int at;
    var removeLength = deleted.length;
    if (beforeEnd <= shared) {
      at = start;
    } else if (start >= before.length - sharedTail) {
      at = onto.length - (before.length - start);
    } else {
      final found = deleted.isEmpty ? -1 : onto.indexOf(deleted, shared);
      if (found >= 0 && found + deleted.length <= onto.length - sharedTail) {
        at = found;
      } else {
        at = shared;
        removeLength = 0;
      }
    }
    return onto.replaceRange(at, at + removeLength, inserted);
  }

  Future<List<SyncConflict>> listConflicts() async {
    final repo = _syncConflictRepository;
    if (repo == null) return const [];
    return repo.listConflicts();
  }

  /// Opens an editing session on the document's *current* operation log and
  /// diffs [target] onto it, so the resolution uploads only the delta.
  ///
  /// Every resolution path used to seed this session from the `_remoteCharOps`
  /// frozen into the conflict row instead. That snapshot is taken at detection
  /// time, so by the time the user picks a side its live operations can be
  /// stale — anchors tombstoned since are still live in it. A fractional index
  /// is a pure function of its two anchors, so inserting against stale anchors
  /// regenerates positions the real chain already uses. Colliding positions
  /// are what raised the conflict to begin with, which made resolving one a
  /// way to seed the next.
  ///
  /// Diffing from the session's own reconstruction rather than the conflict's
  /// recorded remote text matters for the same reason: the diff indices are
  /// applied to the loaded operations, and only that text is guaranteed to
  /// line up with them.
  Future<void> _rebaseCharOpsOnLiveChain({
    required String collection,
    required String documentId,
    required String target,
  }) async {
    final firestoreId = firestoreDocumentIdForLocal(collection, documentId);
    var ops = await _listRemoteCharOps(firestoreId);
    Map<String, dynamic>? cloud;
    if (ops.isEmpty &&
        _charOpRegistry.session(collection, documentId) == null) {
      cloud = await _syncRepository.getDocument(collection, firestoreId);
      // A device appends its operations before it mirrors the text, so any
      // characters this text holds are in the log by now. Seeding them while
      // ignoring that log would upload them a second time.
      ops = await _listRemoteCharOps(firestoreId);
    }
    // Folded into an open editor's session rather than replacing it: loading
    // a fresh session threw away the keystrokes it had not uploaded yet.
    if (_charOpRegistry.session(collection, documentId) != null) {
      _charOpRegistry.absorbRemote(collection, documentId, ops);
    } else if (ops.isEmpty) {
      // No characters in the log yet: an editor opening the document seeds
      // the cloud's text under ids every device derives alike. Recorded from
      // nothing instead, the target went up as a second copy of that text
      // under fresh ids, and the two interleaved (BUG-282).
      _charOpRegistry.ensureSession(
        collection: collection,
        documentId: documentId,
        clientId: deviceId,
        initialText:
            cloud?[FirestoreCollections.crdtTextField(collection)] as String? ??
            '',
        markSeedsAsPending: true,
      );
    } else {
      _charOpRegistry.loadSession(
        collection: collection,
        documentId: documentId,
        clientId: deviceId,
        operations: ops,
      );
    }
    final session = _charOpRegistry.session(collection, documentId);
    if (session == null) return;
    _charOpRegistry.recordTextChange(
      collection: collection,
      documentId: documentId,
      clientId: deviceId,
      before: session.text,
      after: target,
    );
  }

  Future<void> resolveConflictKeepLocal(SyncConflict conflict) async {
    final repo = _syncConflictRepository;
    if (repo == null) return;
    if (conflict.collection == FirestoreCollections.journalEntries) {
      final local = await _journalRepository.getEntry(conflict.documentId);
      if (local != null) {
        await _rebaseCharOpsOnLiveChain(
          collection: FirestoreCollections.journalEntries,
          documentId: conflict.documentId,
          target: local.body,
        );
        await _uploadJournalEntryNow(local, bumpVersion: true);
      }
    } else if (conflict.collection == FirestoreCollections.dreamEntries) {
      final local = await _dreamRepository.getEntry(conflict.documentId);
      if (local != null) {
        await _rebaseCharOpsOnLiveChain(
          collection: FirestoreCollections.dreamEntries,
          documentId: conflict.documentId,
          target: local.body,
        );
        await _uploadDreamEntryNow(local, bumpVersion: true);
      }
    } else if (conflict.collection == FirestoreCollections.todoTasks) {
      final local = await _findTodoTask(conflict.documentId);
      if (local != null) {
        await _rebaseCharOpsOnLiveChain(
          collection: FirestoreCollections.todoTasks,
          documentId: conflict.documentId,
          target: local.notes ?? '',
        );
        await _uploadTodoTaskNow(local, bumpVersion: true);
      }
    }
    await repo.deleteConflict(conflict.id);
  }

  Future<void> resolveConflictKeepRemote(SyncConflict conflict) async {
    final repo = _syncConflictRepository;
    if (repo == null) return;
    final remote =
        jsonDecode(conflict.remotePayloadJson) as Map<String, dynamic>;
    if (conflict.collection == FirestoreCollections.journalEntries) {
      final local = await _journalRepository.getEntry(conflict.documentId);
      final merged = mergeJournalEntryFromRemote(
        remote,
        conflict.documentId,
        local: local,
      );
      await _journalRepository.upsertEntry(merged, recordLocalActivity: false);

      await _rebaseCharOpsOnLiveChain(
        collection: FirestoreCollections.journalEntries,
        documentId: conflict.documentId,
        target: merged.body,
      );
      await _uploadJournalEntryNow(merged, bumpVersion: true);
    } else if (conflict.collection == FirestoreCollections.dreamEntries) {
      final local = await _dreamRepository.getEntry(conflict.documentId);
      final merged = mergeDreamEntryFromRemote(
        remote,
        conflict.documentId,
        local: local,
      );
      await _dreamRepository.upsertEntry(merged, recordLocalActivity: false);

      await _rebaseCharOpsOnLiveChain(
        collection: FirestoreCollections.dreamEntries,
        documentId: conflict.documentId,
        target: merged.body,
      );
      await _uploadDreamEntryNow(merged, bumpVersion: true);
    } else if (conflict.collection == FirestoreCollections.todoTasks) {
      final local = await _findTodoTask(conflict.documentId);
      final merged = mergeTodoTaskFromRemote(
        remote,
        conflict.documentId,
        local: local,
      );
      await _todoRepository.upsertTask(merged, recordLocalActivity: false);

      await _rebaseCharOpsOnLiveChain(
        collection: FirestoreCollections.todoTasks,
        documentId: conflict.documentId,
        target: merged.notes ?? '',
      );
      await _uploadTodoTaskNow(merged, bumpVersion: true);
    }
    await repo.deleteConflict(conflict.id);
  }

  Future<void> resolveConflictManualMerge(
    SyncConflict conflict, {
    required String mergedText,
  }) async {
    final repo = _syncConflictRepository;
    if (repo == null) return;
    if (conflict.collection == FirestoreCollections.journalEntries) {
      final local = await _journalRepository.getEntry(conflict.documentId);
      if (local == null) return;
      final updated = local.copyWith(
        body: mergedText,
        tags: extractTags(mergedText),
        bumpVersion: true,
      );
      await _journalRepository.upsertEntry(updated, recordLocalActivity: false);

      await _rebaseCharOpsOnLiveChain(
        collection: FirestoreCollections.journalEntries,
        documentId: conflict.documentId,
        target: mergedText,
      );
      await _uploadJournalEntryNow(updated, bumpVersion: true);
    } else if (conflict.collection == FirestoreCollections.dreamEntries) {
      final local = await _dreamRepository.getEntry(conflict.documentId);
      if (local == null) return;
      final updated = local.copyWith(
        body: mergedText,
        tags: extractTags(mergedText),
        bumpVersion: true,
      );
      await _dreamRepository.upsertEntry(updated, recordLocalActivity: false);

      await _rebaseCharOpsOnLiveChain(
        collection: FirestoreCollections.dreamEntries,
        documentId: conflict.documentId,
        target: mergedText,
      );
      await _uploadDreamEntryNow(updated, bumpVersion: true);
    } else if (conflict.collection == FirestoreCollections.todoTasks) {
      final local = await _findTodoTask(conflict.documentId);
      if (local == null) return;
      final updated = local.copyWith(
        notes: mergedText.isEmpty ? null : mergedText,
        clearNotes: mergedText.isEmpty,
        bumpVersion: true,
      );
      await _todoRepository.upsertTask(updated, recordLocalActivity: false);

      await _rebaseCharOpsOnLiveChain(
        collection: FirestoreCollections.todoTasks,
        documentId: conflict.documentId,
        target: mergedText,
      );
      await _uploadTodoTaskNow(updated, bumpVersion: true);
    }
    await repo.deleteConflict(conflict.id);
  }

  Future<void> resolveAllConflictsKeepLocal() async {
    final conflicts = await listConflicts();
    for (final conflict in List<SyncConflict>.from(conflicts)) {
      await resolveConflictKeepLocal(conflict);
    }
  }

  Future<void> resolveAllConflictsKeepRemote() async {
    final conflicts = await listConflicts();
    for (final conflict in List<SyncConflict>.from(conflicts)) {
      await resolveConflictKeepRemote(conflict);
    }
  }

  /// Hard-deletes a document and its char-op history from Firestore.
  ///
  /// Clears local quarantine/conflict state but does not remove the local row.
  /// Returns how many [sync_operations] rows were deleted.
  ///
  /// Holds the document's upload chain throughout, so a save already under way
  /// lands before the delete and an outbox drain can't send the document
  /// again behind it.
  Future<int> permanentlyDeleteFromRemote({
    required String collection,
    required String documentId,
  }) async {
    cancelDocument(collection, documentId);
    await flushDocument(collection, documentId);

    var operationsDeleted = 0;
    (Object, StackTrace)? failure;
    await _runInDocumentChains(collection, [documentId], () async {
      try {
        operationsDeleted = await _deleteFromRemoteNow(collection, documentId);
      } catch (error, stackTrace) {
        // Kept out of the chain, which must not fail, for the caller.
        failure = (error, stackTrace);
      }
    });
    if (failure case (final error, final stackTrace)?) {
      Error.throwWithStackTrace(error, stackTrace);
    }
    return operationsDeleted;
  }

  Future<int> _deleteFromRemoteNow(String collection, String documentId) async {
    final firestoreDocId = firestoreDocumentIdForLocal(collection, documentId);
    final key = documentKey(collection, documentId);
    _purgingDocuments.add(key);
    final int operationsDeleted;
    try {
      // Before the delete, so no device can see the document gone without
      // the record being there to find (see [FirestoreCollections.purges]).
      await _syncRepository.upsertDocument(
        FirestoreCollections.purges,
        '${collection}__$firestoreDocId',
        {
          'collection': collection,
          'documentId': firestoreDocId,
          'deviceId': deviceId,
        },
      );
      // A chunked Gaia message's chunks hold its text, out of the document.
      final gaiaChunks = collection == FirestoreCollections.gaiaMessages
          ? gaiaMessagePartChunks(
              await _syncRepository.getDocument(collection, firestoreDocId) ??
                  const {},
            )
          : 0;
      await _syncRepository.deleteDocument(collection, firestoreDocId);
      for (var n = 0; n < gaiaChunks; n++) {
        await _syncRepository.deleteDocument(
          FirestoreCollections.gaiaMessageChunks,
          gaiaMessageChunkId(firestoreDocId, n),
        );
      }
      // The Firestore id, not the local one: the uploads store operations
      // under whatever id the document itself lives at, and for a legacy-id
      // journal or todo list the two differ. Passing the local id there
      // matched nothing, so the document's entire operation history stayed
      // behind — ready to be resolved back over any later document that
      // reuses the id.
      operationsDeleted = await _syncRepository.deleteOperationsForDocument(
        firestoreDocId,
      );
      // The cancelled save is still owed on the outbox, and the next drain
      // would upload the document again.
      await _recordUploaded(collection, documentId);
      await _reseedAfterLogLoss(collection, documentId);
    } finally {
      _purgingDocuments.remove(key);
    }

    final conflictRepo = _syncConflictRepository;
    if (conflictRepo != null) {
      await conflictRepo.deleteConflictsForDocument(collection, documentId);
    }

    return operationsDeleted;
  }

  /// Rebuilds an open editing session once the document's operation log is
  /// gone from the server — purged here, or deleted from Firestore by another
  /// device ([firestoreDocId] arriving removed through live sync).
  ///
  /// The session still holds operations it believes the log has. Left alone,
  /// it went on uploading only the characters typed next, so the log spelled
  /// those alone: a device rebuilding the text from it lost everything before
  /// them, and its own later typing landed among the other device's text at
  /// positions that no longer existed (BUG-247). Prepared afresh instead, an
  /// empty log seeds the whole text as pending — under ids every device
  /// derives alike, so two devices re-seeding the same text don't double it —
  /// and a log another device has already re-published is loaded and diffed,
  /// like any document being opened.
  Future<void> forgetRemovedDocument(
    String collection,
    String firestoreDocId,
  ) async {
    if (!FirestoreCollections.crdtBacked.contains(collection)) return;
    final documentId = _localDocumentId(collection, firestoreDocId);
    if (_purgingDocuments.contains(documentKey(collection, documentId))) {
      return;
    }
    await _reseedAfterLogLoss(collection, documentId);
  }

  /// [forgetRemovedDocument] for a [FirestoreCollections.purges] record
  /// another device wrote.
  ///
  /// Waits for this device's own pending writes first: operations it had in
  /// flight land in the purged log after the purge, and a re-seed that read
  /// the log before they arrived would not know about them, which leaves
  /// characters in the log no session accounts for. Never throws.
  Future<void> forgetPurgedDocument(Map<String, dynamic> record) async {
    if (record['deviceId'] == deviceId) return;
    await _syncRepository.waitForPendingWrites().catchError((_) {});
    await forgetRemovedDocument(
      record['collection'] as String,
      record['documentId'] as String,
    );
  }

  /// Never throws: a purge has already succeeded by the time this runs, and
  /// live sync fires it unawaited.
  Future<void> _reseedAfterLogLoss(String collection, String documentId) async {
    final session = _charOpRegistry.session(collection, documentId);
    _charOpRegistry.removeSession(collection, documentId);
    _pendingTextMergeBuffer.clearDocument(collection, documentId);
    if (session == null) return;
    try {
      await prepareEditingSession(
        collection: collection,
        documentId: documentId,
        initialText: session.text,
      );
    } catch (error, stackTrace) {
      debugPrint('[sync] re-seed for $documentId failed: $error');
      ErrorLogger.instance.record(
        error,
        stackTrace,
        context: 'sync: re-seed after log loss for $collection/$documentId',
      );
      // The log couldn't be read, but it is gone or being rebuilt from the
      // same seed ids, so seeding the text as pending is what an empty read
      // would have done. Without a session the next keystroke opened one
      // with no pending seeds, and the log spelled only the new characters.
      _charOpRegistry.ensureSession(
        collection: collection,
        documentId: documentId,
        clientId: deviceId,
        initialText: session.text,
        markSeedsAsPending: true,
      );
    }
  }

  /// Publishes a wholesale text rewrite of [entry] — the Search popup's save,
  /// where no sequential CRDT session was ever maintained — and returns the row
  /// that was actually written.
  ///
  /// Returns the published row rather than nothing, and persists it before
  /// uploading it, because the two must stay on the same version. Uploading a
  /// `copyWith(bumpVersion: true)` that never reached SQLite left the remote
  /// copy at `N+1` against a local row still at `N`, and `remoteVersionWins`
  /// then resolved every later pull in the remote's favour — reverting offline
  /// edits made after the save. See [_uploadJournalEntryNow]'s note.
  ///
  /// [queueOnFailure] is false when the outbox is the caller: a failure there
  /// must propagate so the drain can retry or park the row it already holds,
  /// rather than queueing a second one.
  Future<JournalEntry> forceOverwriteJournalEntryText(
    JournalEntry entry, {
    bool queueOnFailure = true,
    int? savesSeen,
  }) async {
    const collection = FirestoreCollections.journalEntries;
    savesSeen ??= localSaveCount(collection, entry.id);
    // Not chained like the ordinary saves, so held here — see [catchUpIfAway].
    if (_heldForCatchUp case final held?) await held;

    // Another surface — the journal editor — owns this document's chain and
    // holds operations it has not uploaded yet. `resetSession` replaces a
    // session unconditionally (unlike `ensureSession`'s putIfAbsent), so the
    // wipe-and-reseed below would throw those away: the next upload would drain
    // the blank replacement, and the following `recordTextChange` would start a
    // fresh chain whose sequence counter restarts at 0 and sorts *before* the
    // surviving one. Rebasing composes with the live chain instead, which is
    // what conflict resolution does with the same problem, and leaves the
    // session in place for the editor to keep writing into.
    //
    // The row is written once the session holds its text, not before: a pull
    // landing while the log was fetched found a session with nothing owed and
    // wrote the log's older text over the row.
    if (_charOpRegistry.session(collection, entry.id) != null) {
      await _rebaseCharOpsOnLiveChain(
        collection: collection,
        documentId: entry.id,
        target: entry.body,
      );
      final (published, saves) = await _persistPublishedRevision(
        entry,
        savesSeen,
      );
      // A newer row may be going out instead: the log must spell that one.
      reanchorEditorText(
        collection: collection,
        documentId: published.id,
        text: published.body,
      );
      await _uploadJournalEntryNow(published);
      await _recordPublished(collection, published.id, saves);
      return published;
    }

    // Wiping the log and re-seeding it from '' is only sound once the wipe is
    // known to have happened. Firestore answers reads from the local cache
    // while offline, so this used to return 0 with the remote log fully intact
    // and the reseed then stacked the whole body on top of the surviving chain
    // — the duplicated text this method exists to prevent.
    // `deleteOperationsForDocument` now forces a server round-trip and throws
    // instead of lying, which turns that silent corruption into a deferral.
    // Attempted before anything is written locally: a deferral must leave the
    // row exactly as it found it, or each pass of the outbox drain would bump
    // the version again and the retries alone would inflate it.
    try {
      await _syncRepository.deleteOperationsForDocument(entry.id);
    } catch (error, stackTrace) {
      if (!queueOnFailure) rethrow;
      // Nothing is written and nothing is uploaded here on purpose. The row
      // the caller already persisted outranks the remote copy on version, and
      // the remote log is untouched, so no device loses anything; the rewrite
      // is simply owed to the server until the outbox can prove the wipe.
      await OutboxSyncWorker.recordCrdtOverwrite(
        collection: collection,
        documentId: entry.id,
      );
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'RemoteSyncService',
          context: ErrorDescription(
            'while wiping the operation log for ${entry.id}; the text rewrite '
            'was queued for a later attempt',
          ),
        ),
      );
      return entry;
    }

    final (published, saves) = await _persistPublishedRevision(
      entry,
      savesSeen,
    );
    _charOpRegistry.resetSession(
      collection: collection,
      documentId: published.id,
      clientId: deviceId,
      text: '',
    );
    _charOpRegistry.recordTextChange(
      collection: collection,
      documentId: published.id,
      clientId: deviceId,
      before: '',
      after: published.body,
    );
    // No second bump: `published` is what SQLite holds.
    try {
      await _uploadJournalEntryNow(published);
    } catch (_) {
      // The log is already wiped and nothing has replaced it, so this device
      // is the only holder of the rewrite. The seed operations stay pending in
      // the session, but a session does not survive a restart; the outbox row
      // does, and replaying it re-publishes from the row.
      if (queueOnFailure) {
        await OutboxSyncWorker.recordCrdtOverwrite(
          collection: collection,
          documentId: published.id,
        );
      }
      rethrow;
    }

    _charOpRegistry.removeSession(collection, published.id);
    await _recordPublished(collection, published.id, saves);
    return published;
  }

  /// The revision [forceOverwriteJournalEntryText] publishes, written to SQLite
  /// before it is uploaded so the two can never disagree on version, with the
  /// save count it was taken at.
  ///
  /// Built on the stored row instead of [entry] when this device has saved
  /// since [savesSeen]: the wipe before it can take long, and writing [entry]
  /// then would undo what was typed meanwhile (BUG-796).
  Future<(JournalEntry, int)> _persistPublishedRevision(
    JournalEntry entry,
    int savesSeen,
  ) {
    const collection = FirestoreCollections.journalEntries;
    // Counted as this joins the queue: a save queued behind it isn't in what
    // it publishes.
    final saves = localSaveCount(collection, entry.id);
    return _behindLocalSaves(collection, entry.id, () async {
      final newer = saves == savesSeen
          ? null
          : await _journalRepository.getEntry(entry.id);
      final published = (newer ?? entry).copyWith(bumpVersion: true);
      await _journalRepository.upsertEntry(
        published,
        recordLocalActivity: false,
      );
      return (published, saves);
    });
  }

  /// [forceOverwriteJournalEntryText] for a dream: the Search page's dream
  /// popup saves a body without ever having held a sequential CRDT session,
  /// and `dreamEntries` is CRDT-backed too (see
  /// [FirestoreCollections.crdtBacked]), so the same wipe-and-reseed is owed.
  ///
  /// Every note on the journal version applies here — why the published row is
  /// persisted before it is uploaded, why an open editor's live chain is
  /// rebased rather than replaced, and why a failed wipe writes nothing and
  /// queues instead.
  Future<DreamEntry> forceOverwriteDreamEntryText(
    DreamEntry entry, {
    bool queueOnFailure = true,
    int? savesSeen,
  }) async {
    const collection = FirestoreCollections.dreamEntries;
    savesSeen ??= localSaveCount(collection, entry.id);
    // See [forceOverwriteJournalEntryText].
    if (_heldForCatchUp case final held?) await held;

    if (_charOpRegistry.session(collection, entry.id) != null) {
      await _rebaseCharOpsOnLiveChain(
        collection: collection,
        documentId: entry.id,
        target: entry.body,
      );
      final (published, saves) = await _persistPublishedDreamRevision(
        entry,
        savesSeen,
      );
      // See [forceOverwriteJournalEntryText].
      reanchorEditorText(
        collection: collection,
        documentId: published.id,
        text: published.body,
      );
      await _uploadDreamEntryNow(published);
      await _recordPublished(collection, published.id, saves);
      return published;
    }

    try {
      await _syncRepository.deleteOperationsForDocument(entry.id);
    } catch (error, stackTrace) {
      if (!queueOnFailure) rethrow;
      await OutboxSyncWorker.recordCrdtOverwrite(
        collection: collection,
        documentId: entry.id,
      );
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'RemoteSyncService',
          context: ErrorDescription(
            'while wiping the operation log for dream ${entry.id}; the text '
            'rewrite was queued for a later attempt',
          ),
        ),
      );
      return entry;
    }

    final (published, saves) = await _persistPublishedDreamRevision(
      entry,
      savesSeen,
    );
    _charOpRegistry.resetSession(
      collection: collection,
      documentId: published.id,
      clientId: deviceId,
      text: '',
    );
    _charOpRegistry.recordTextChange(
      collection: collection,
      documentId: published.id,
      clientId: deviceId,
      before: '',
      after: published.body,
    );
    try {
      await _uploadDreamEntryNow(published);
    } catch (_) {
      if (queueOnFailure) {
        await OutboxSyncWorker.recordCrdtOverwrite(
          collection: collection,
          documentId: published.id,
        );
      }
      rethrow;
    }

    _charOpRegistry.removeSession(collection, published.id);
    await _recordPublished(collection, published.id, saves);
    return published;
  }

  /// [_persistPublishedRevision] for a dream.
  Future<(DreamEntry, int)> _persistPublishedDreamRevision(
    DreamEntry entry,
    int savesSeen,
  ) {
    const collection = FirestoreCollections.dreamEntries;
    // See [_persistPublishedRevision].
    final saves = localSaveCount(collection, entry.id);
    return _behindLocalSaves(collection, entry.id, () async {
      final newer = saves == savesSeen
          ? null
          : await _dreamRepository.getEntry(entry.id);
      final published = (newer ?? entry).copyWith(bumpVersion: true);
      await _dreamRepository.upsertEntry(published, recordLocalActivity: false);
      return (published, saves);
    });
  }

  /// Hard-deletes a journal entry from Firestore (if present) and this device.
  Future<({int remoteOperationsDeleted, bool localDeleted})>
  purgeJournalEntryEverywhere(String entryId) async {
    var remoteOperationsDeleted = 0;
    try {
      remoteOperationsDeleted = await permanentlyDeleteFromRemote(
        collection: FirestoreCollections.journalEntries,
        documentId: entryId,
      );
    } on Object {
      // Remote may already be gone; still remove the local row.
    }

    final localEntry = await _journalRepository.getEntry(entryId);
    if (localEntry != null) {
      await _journalRepository.hardDeleteEntry(entryId);
    }

    return (
      remoteOperationsDeleted: remoteOperationsDeleted,
      localDeleted: localEntry != null,
    );
  }

  /// Hard-deletes a dream entry from Firestore (if present) and this device.
  Future<({int remoteOperationsDeleted, bool localDeleted})>
  purgeDreamEntryEverywhere(String entryId) async {
    var remoteOperationsDeleted = 0;
    try {
      remoteOperationsDeleted = await permanentlyDeleteFromRemote(
        collection: FirestoreCollections.dreamEntries,
        documentId: entryId,
      );
    } on Object {
      // Remote may already be gone; still remove the local row.
    }

    final localEntry = await _dreamRepository.getEntry(entryId);
    if (localEntry != null) {
      await _dreamRepository.hardDeleteEntry(entryId);
    }

    return (
      remoteOperationsDeleted: remoteOperationsDeleted,
      localDeleted: localEntry != null,
    );
  }

  String documentKey(String collection, String documentId) {
    return '${collection}_$documentId';
  }

  Future<void> saveLocalThenScheduleUpload({
    required String collection,
    required String documentId,
    required Future<void> Function() saveLocal,
    required Future<void> Function() saveRemote,
  }) {
    final key = documentKey(collection, documentId);
    final generation = (_localSaveGenerations[key] ?? 0) + 1;
    _localSaveGenerations[key] = generation;

    final previous = _localSaveChains[key] ?? Future<void>.value();
    late final Future<void> next;
    next = previous
        .catchError((_) {
          // Keep the queue moving after a failed save; FlutterError already
          // reports async failures at call sites that await this future.
        })
        .then((_) async {
          if (_localSaveGenerations[key] != generation) {
            return;
          }
          final callStart = DevFlags.verboseSync ? DateTime.now() : null;
          await saveLocal();
          if (callStart != null) {
            final elapsed = DateTime.now().difference(callStart).inMilliseconds;
            debugPrint('[sync] local save for $key took ${elapsed}ms');
          }
          if (_localSaveGenerations[key] == generation) {
            _scheduleRemoteUpload(collection, documentId, saveRemote);
          }
        });
    _localSaveChains[key] = next.whenComplete(() {
      if (identical(_localSaveChains[key], next)) {
        _localSaveChains.remove(key);
      }
    });
    return next;
  }

  /// How many local saves [documentId] has had queued. Taken before reading a
  /// row to publish, it tells [forceOverwriteJournalEntryText] whether a newer
  /// save has come in since.
  int localSaveCount(String collection, String documentId) =>
      _localSaveGenerations[documentKey(collection, documentId)] ?? 0;

  /// Runs [write] behind the document's queued local saves and ahead of later
  /// ones, so it can't overwrite a save it never saw.
  Future<T> _behindLocalSaves<T>(
    String collection,
    String documentId,
    Future<T> Function() write,
  ) {
    final key = documentKey(collection, documentId);
    final previous = _localSaveChains[key] ?? Future<void>.value();
    final next = previous.catchError((_) {}).then((_) => write());
    _localSaveChains[key] = next.then((_) {}, onError: (_) {});
    return next;
  }

  /// Clears the document's outbox row after a publish, unless something was
  /// saved since [savesPublished]: the row then stands for that newer save.
  Future<void> _recordPublished(
    String collection,
    String documentId,
    int savesPublished,
  ) async {
    if (localSaveCount(collection, documentId) != savesPublished) return;
    await OutboxSyncWorker.recordSuccess(
      collection: collection,
      documentId: documentId,
    );
  }

  Future<void> saveJournalEntryThenScheduleUpload({
    required String entryId,
    required Future<void> Function() saveLocal,
  }) {
    return saveLocalThenScheduleUpload(
      collection: FirestoreCollections.journalEntries,
      documentId: entryId,
      saveLocal: saveLocal,
      saveRemote: () async {
        final latest = await _journalRepository.getEntry(entryId);
        // A deleted entry has nothing left to upload: its deletion went out on
        // its own path, the save that scheduled this was dropped (see
        // [JournalWriteCoordinator.saveEntry]), and re-sending it here would
        // carry an open editor's keystrokes into its log — or, for an erase,
        // wipe the log again.
        if (latest != null && latest.deletedAt == null) {
          await _uploadJournalEntryNow(latest);
        }
      },
    );
  }

  Future<void> saveDreamEntryThenScheduleUpload({
    required String entryId,
    required Future<void> Function() saveLocal,
  }) {
    return saveLocalThenScheduleUpload(
      collection: FirestoreCollections.dreamEntries,
      documentId: entryId,
      saveLocal: saveLocal,
      saveRemote: () async {
        final latest = await _dreamRepository.getEntry(entryId);
        // See [saveJournalEntryThenScheduleUpload].
        if (latest != null && latest.deletedAt == null) {
          await _uploadDreamEntryNow(latest);
        }
      },
    );
  }

  Future<void> saveTodoTaskThenScheduleUpload(TodoTask task) {
    return saveLocalThenScheduleUpload(
      collection: FirestoreCollections.todoTasks,
      documentId: task.id,
      saveLocal: () async {
        // A save from a panel still open on a task deleted since — on
        // another device, or erased from the trash — would write its text
        // into the trashed or emptied row (BUG-245, BUG-248).
        final current = await _findTodoTask(task.id);
        if (current?.deletedAt != null) return;
        await _todoRepository.upsertTask(task);
      },
      saveRemote: () async {
        final latest = await _findTodoTask(task.id);
        // See [saveJournalEntryThenScheduleUpload].
        if (latest != null && latest.deletedAt == null) {
          await _uploadTodoTaskNow(latest);
        }
      },
    );
  }

  /// Settles [key]'s local writes, then runs its pending upload and waits for
  /// it.
  ///
  /// Through [_runRemoteSave], like every other upload: this is reached from
  /// teardown and from fire-and-forget panel closes, and running the save bare
  /// let a failure escape to the zone with nothing queued to retry it — the
  /// pending save had already been taken off [_pendingRemoteSaves].
  Future<void> flushPending(String key) async {
    await _localSaveChains[key]?.catchError((_) {});
    final remoteSave = _pendingRemoteSaves.remove(key);
    final target = _pendingRemoteSaveTargets.remove(key);
    _activeDebouncers.remove(key)?.cancel();
    if (remoteSave != null && target != null) {
      await _runRemoteSave(target.collection, target.documentId, remoteSave);
    }
  }

  Future<void> flushDocument(String collection, String documentId) {
    return flushPending(documentKey(collection, documentId));
  }

  /// Waits for [documentId]'s queued local writes to reach SQLite, and for
  /// nothing else.
  ///
  /// The half of [flushPending] that never touches the network. Callers that
  /// only need the document to be safely on disk before they act on it — an
  /// editor changing its selection, a delete about to read the row back — want
  /// this and not the upload, which with offline persistence never completes
  /// while Firestore is unreachable.
  ///
  /// A pending upload is left scheduled. It re-reads the row from SQLite when
  /// it runs, so it always carries whatever this settled, not the text it was
  /// queued for. Cancel it with [cancelDocument] if it must not run at all.
  Future<void> settleLocalWrites(String collection, String documentId) async {
    await _localSaveChains[documentKey(collection, documentId)]?.catchError(
      (_) {},
    );
  }

  /// [settleLocalWrites], then starts the pending upload without waiting for
  /// the server to acknowledge it.
  ///
  /// The commitment-point flush for a text editor: everything typed is on disk
  /// when this returns, and the round-trip is handed to the background through
  /// the same [_runRemoteSave] the debounce timer uses, so a failure is still
  /// recorded on the outbox. [flushDocument] awaits that round-trip instead,
  /// which on an unreachable server blocks the caller indefinitely.
  Future<void> flushDocumentLocal(String collection, String documentId) async {
    await settleLocalWrites(collection, documentId);
    final key = documentKey(collection, documentId);
    final remoteSave = _pendingRemoteSaves.remove(key);
    _pendingRemoteSaveTargets.remove(key);
    _activeDebouncers.remove(key)?.cancel();
    if (remoteSave != null) {
      unawaited(_runRemoteSave(collection, documentId, remoteSave));
    }
  }

  Future<void> flushAllPending() async {
    final keys = <String>{
      ..._activeDebouncers.keys,
      ..._pendingRemoteSaves.keys,
      ..._localSaveChains.keys,
    };
    await Future.wait(keys.map(flushPending));
  }

  void cancelPending(String key) {
    _activeDebouncers.remove(key)?.cancel();
    _pendingRemoteSaves.remove(key);
    _pendingRemoteSaveTargets.remove(key);
  }

  void cancelDocument(String collection, String documentId) {
    cancelPending(documentKey(collection, documentId));
  }

  void setDocumentEditing({
    required String collection,
    required String documentId,
    required bool isEditing,
  }) {
    final key = documentKey(collection, documentId);
    if (isEditing) {
      _activelyEditedDocuments.add(key);
    } else {
      _activelyEditedDocuments.remove(key);
    }
  }

  /// Editors fetching their document's log, by [documentKey]: their edits
  /// wait in [_editsAwaitingLog] and their uploads wait for the fetch.
  final Map<String, Future<void>> _preparingSessions = {};

  /// The edits an editor made while its document's log was being fetched,
  /// in order: each is one contiguous edit, as [_rebaseEdit] needs.
  final Map<String, List<({String before, String after})>> _editsAwaitingLog =
      {};

  Future<void> prepareEditingSession({
    required String collection,
    required String documentId,
    required String initialText,
  }) {
    if (_charOpRegistry.session(collection, documentId) != null) {
      return Future.value();
    }
    final key = documentKey(collection, documentId);
    return _preparingSessions[key] ??=
        _prepareEditingSession(
          collection: collection,
          documentId: documentId,
          initialText: initialText,
        ).whenComplete(() {
          _preparingSessions.remove(key);
          // A failed fetch leaves its typing here; the next open starts from
          // the editor's text, not this.
          _editsAwaitingLog.remove(key);
        });
  }

  Future<void> _prepareEditingSession({
    required String collection,
    required String documentId,
    required String initialText,
  }) async {
    final unsent = await OutboxSyncWorker.unsentEditsFor(
      collection: collection,
      documentId: documentId,
    );
    // Opening an entry is the one moment the whole operation log is already
    // being read, so the compaction check below costs no extra round-trip.
    final rawOps = await _syncRepository.listOperations(documentId);
    // The engine's counter restarts at 0 every launch, and `sequence` is the
    // primary sort key for replaying a log. Opening a document is the one
    // moment its whole log is in hand, so this is a free chance to lift the
    // counter above everything already written — without it, this session's
    // operations sort before the previous session's and replay in the wrong
    // order.
    for (final op in rawOps) {
      _syncEngine.ensureSequenceAbove(op.sequence);
    }
    final ops = _charMerger.mergeOperations(const [], rawOps);
    final typed = _editsAwaitingLog.remove(documentKey(collection, documentId));
    // Another path opened a session from the log while this one fetched it —
    // an upload recovering lost operations. It is anchored, so the typing is
    // recorded against it, as any edit to a session that moved on is.
    if (_charOpRegistry.session(collection, documentId) != null) {
      if (typed != null) _replayEditsAwaitingLog(collection, documentId, typed);
      return;
    }

    if (ops.isNotEmpty) {
      _loadSessionWithUnsent(
        collection,
        documentId,
        operations: ops,
        unsent: unsent,
        text: initialText,
      );
      // If the reconstructed op-chain text doesn't match what's actually
      // on screen/in SQLite (e.g. an earlier session's final char-ops were
      // never flushed to remote before an app restart), diff from the
      // stale reconstructed text to the known-good text *on the loaded
      // session* rather than discarding it and reseeding from scratch.
      // Reseeding created a second, disconnected set of char ops (fresh
      // ids/positions) for text that already had live ops on the remote
      // chain — since those old ops were never tombstoned, merging the two
      // later re-included both, interleaving every character twice. Diffing
      // in place reuses the existing ids for the unchanged span and tombs
      // only the parts that actually differ.
      //
      // Only when the difference is this device's own, though. The log is just
      // as often *ahead* of SQLite — another device edited and this one has not
      // pulled yet — and diffing then tombstoned the other device's text as if
      // this device had deleted it, everywhere, on the next upload. Characters
      // another client wrote are never deleted from here: the document is
      // pulled instead, which brings SQLite and the editor up to the log.
      final loaded = _charOpRegistry.session(collection, documentId);
      if (loaded != null &&
          loaded.text != initialText &&
          loaded
              .opsReplacedBy(initialText)
              .any((op) => op.clientId != deviceId)) {
        // An editor opened on the row before the pull shows none of that
        // text, and its saves left it out of the row for good (BUG-258). With
        // nothing of this device's own missing from the log, the editor takes
        // the log's text now; otherwise the pull below works out what this
        // device owes, and the next keystroke brings the editor up.
        // Typed while the log loaded, the replay below brings it up instead.
        if (typed == null && _containsInOrder(loaded.text, initialText)) {
          _pendingTextMergeBuffer.catchUpEditor(
            collection: collection,
            documentId: documentId,
            editorText: initialText,
            sessionText: loaded.text,
          );
        }
        unawaited(
          pullForCollection(
            collection,
            documentIds: {firestoreDocumentIdForLocal(collection, documentId)},
          ).catchError((Object error, StackTrace stackTrace) {
            debugPrint('[sync] catch-up pull for $documentId failed: $error');
            ErrorLogger.instance.record(
              error,
              stackTrace,
              context: 'sync: catch-up pull for $collection/$documentId',
            );
            return false;
          }),
        );
      } else if (loaded != null && loaded.text != initialText) {
        _charOpRegistry.recordTextChange(
          collection: collection,
          documentId: documentId,
          clientId: deviceId,
          before: loaded.text,
          after: initialText,
        );
      }
    } else {
      // No remote ops exist yet — brand-new document.  Upload the full seed
      // so other devices have a complete CRDT chain to merge against later.
      // This is the ONLY code path where seeds are marked as pending; every
      // other path (e.g. the race path where the user typed before this async
      // fetch completed) must NOT upload seeds, because the remote already
      // has an authoritative chain and re-seeding would create a second set
      // of ops at the same fractional positions with different IDs — exactly
      // the collision that doubles every character on merge.
      _charOpRegistry.ensureSession(
        collection: collection,
        documentId: documentId,
        clientId: deviceId,
        initialText: initialText,
        markSeedsAsPending: true,
      );
    }
    // The session now spells the text the editor opened on, or the log's
    // text where that is ahead; what was typed since goes on top, an edit
    // at a time.
    if (typed != null) _replayEditsAwaitingLog(collection, documentId, typed);

    unawaited(_compactInBackground(collection, documentId, rawOps));
  }

  /// Records [edits], typed while the log loaded, against the session, each
  /// re-applied onto its text where that differs, then shows the editor the
  /// session's text if it lacks any of it.
  void _replayEditsAwaitingLog(
    String collection,
    String documentId,
    List<({String before, String after})> edits,
  ) {
    for (final (:before, :after) in edits) {
      final current = _charOpRegistry.session(collection, documentId)!.text;
      if (current != before && current == after) continue;
      _charOpRegistry.recordTextChange(
        collection: collection,
        documentId: documentId,
        clientId: deviceId,
        before: current,
        after: current == before
            ? after
            : _rebaseEdit(onto: current, before: before, after: after),
      );
    }
    _pendingTextMergeBuffer.catchUpEditor(
      collection: collection,
      documentId: documentId,
      editorText: edits.last.after,
      sessionText: _charOpRegistry.session(collection, documentId)!.text,
    );
  }

  bool isDocumentEditing(String collection, String documentId) {
    return _activelyEditedDocuments.contains(
      documentKey(collection, documentId),
    );
  }

  /// Folds [operations] into the document's character session and reports
  /// the change as an open editor should take it, or null when there is no
  /// session to fold into yet — or no operation log: the document's text is
  /// then the snapshot's, which the session never sees.
  ///
  /// Read off the session itself rather than diffed from the last remote text
  /// seen. The session holds every character the editor shows, by id, so this
  /// device's own characters coming back change nothing, however late they
  /// arrive and whether or not an echo mark recognised them — where the text
  /// diff took a stale baseline as the starting point and re-inserted our own
  /// offline typing into the editor that already held it.
  ({String before, String after, int Function(int offset) mapOffset})?
  _absorbForEditor(
    String collection,
    String documentId,
    List<CharacterOperation> operations,
  ) {
    final session = _charOpRegistry.session(collection, documentId);
    if (session == null || operations.isEmpty) return null;
    final before = session.text;
    // Opened but never typed in, with no log then: the session's characters
    // are this device's unuploaded seed of the old text. Folded in beside
    // another device's, both copies would show, and upload, doubled. The
    // session becomes the log's characters instead (BUG-220).
    if (session.onlySeedPending &&
        operations.any((op) => op.clientId != session.clientId)) {
      _charOpRegistry.loadSession(
        collection: collection,
        documentId: documentId,
        clientId: session.clientId,
        operations: operations,
      );
      final after = _charOpRegistry.session(collection, documentId)!.text;
      return (
        before: before,
        after: after,
        mapOffset: (offset) => offset.clamp(0, after.length),
      );
    }
    // Absorbing swaps in a fresh list rather than editing this one, so it
    // still reads as before when [mapOffset] runs in the merge listener.
    final liveBefore = session.liveOps;
    session.absorbRemote(operations);
    return (
      before: before,
      after: session.text,
      // The character left of the offset, found again by its id.
      mapOffset: (offset) {
        final i = offset.clamp(0, liveBefore.length);
        return i == 0 ? 0 : session.offsetAfter(liveBefore[i - 1]);
      },
    );
  }

  /// Puts a pulled change into the document's open editor when nobody is
  /// editing it — focus in another field. Left alone, the editor kept the old
  /// text while the row and session moved on, and typing there later diffed
  /// that old text against the session: this device lost the remote change
  /// while the other device kept it.
  void _showInOpenEditor(
    String collection,
    String documentId,
    ({String before, String after, int Function(int offset) mapOffset})?
    absorbed,
  ) {
    if (absorbed == null) return;
    _pendingTextMergeBuffer.showRemoteChange(
      collection: collection,
      documentId: documentId,
      previousRemoteText: absorbed.before,
      remoteText: absorbed.after,
      mapOffset: absorbed.mapOffset,
    );
  }

  void addPendingTextMergeListener({
    required String collection,
    required String documentId,
    required PendingTextMergeListener listener,
  }) {
    _pendingTextMergeBuffer.addListener(collection, documentId, listener);
  }

  void removePendingTextMergeListener({
    required String collection,
    required String documentId,
    required PendingTextMergeListener listener,
  }) {
    _pendingTextMergeBuffer.removeListener(collection, documentId, listener);
  }

  /// Applies buffered remote text into SQLite before a final local flush.
  Future<JournalEntry?> applyPendingJournalEntryTextMerge({
    required String entryId,
    required String currentLocalText,
  }) async {
    final pending = _pendingTextMergeBuffer.take(
      FirestoreCollections.journalEntries,
      entryId,
    );
    if (pending == null) return null;

    final body = TextDeltaInjector.injectRemoteDelta(
      localText: currentLocalText,
      oldRemoteText: pending.previousRemoteText,
      newRemoteText: pending.remoteText,
    );
    // Behind this entry's queued local saves, so the row merged into is the
    // latest one rather than one a save is about to overwrite.
    await settleLocalWrites(FirestoreCollections.journalEntries, entryId);
    final local = await _journalRepository.getEntry(entryId);
    // Never into a deleted row: see [JournalWriteCoordinator.saveEntry].
    if (local == null || local.deletedAt != null) return null;

    final merged = local.copyWith(
      body: body,
      // From the merged body: the remote's tags describe only its side.
      tags: extractTags(body),
      richBodyJson: pending.remoteRichBodyJson ?? local.richBodyJson,
      bumpVersion: false,
      // Not a save of this device's: stamped now, the row outranked any
      // remote edit made before this moment and not yet pulled (BUG-256).
      updatedAt: local.updatedAt,
    );
    await _journalRepository.upsertEntry(merged);
    _pendingTextMergeBuffer.recordRemoteText(
      FirestoreCollections.journalEntries,
      entryId,
      body,
    );
    return merged;
  }

  /// Applies buffered remote text into SQLite before a final local flush.
  Future<DreamEntry?> applyPendingDreamEntryTextMerge({
    required String entryId,
    required String currentLocalText,
  }) async {
    final pending = _pendingTextMergeBuffer.take(
      FirestoreCollections.dreamEntries,
      entryId,
    );
    if (pending == null) return null;

    final body = TextDeltaInjector.injectRemoteDelta(
      localText: currentLocalText,
      oldRemoteText: pending.previousRemoteText,
      newRemoteText: pending.remoteText,
    );
    await settleLocalWrites(FirestoreCollections.dreamEntries, entryId);
    final local = await _dreamRepository.getEntry(entryId);
    // Never into a deleted row: see [JournalWriteCoordinator.saveEntry].
    if (local == null || local.deletedAt != null) return null;

    final merged = local.copyWith(
      body: body,
      tags: extractTags(body),
      bumpVersion: false,
      // See [applyPendingJournalEntryTextMerge].
      updatedAt: local.updatedAt,
    );
    await _dreamRepository.upsertEntry(merged);
    _pendingTextMergeBuffer.recordRemoteText(
      FirestoreCollections.dreamEntries,
      entryId,
      body,
    );
    return merged;
  }

  /// Applies buffered remote notes into SQLite before a final local flush.
  Future<TodoTask?> applyPendingTodoTaskNotesMerge({
    required String taskId,
    required String currentLocalNotes,
  }) async {
    final pending = _pendingTextMergeBuffer.take(
      FirestoreCollections.todoTasks,
      taskId,
    );
    if (pending == null) return null;

    final notes = TextDeltaInjector.injectRemoteDelta(
      localText: currentLocalNotes,
      oldRemoteText: pending.previousRemoteText,
      newRemoteText: pending.remoteText,
    );
    final local = await _findTodoTask(taskId);
    // Never into a deleted row: see [JournalWriteCoordinator.saveEntry].
    if (local == null || local.deletedAt != null) return null;

    final merged = local.copyWith(
      notes: notes.isEmpty ? null : notes,
      clearNotes: notes.isEmpty,
      bumpVersion: false,
      // See [applyPendingJournalEntryTextMerge].
      updatedAt: local.updatedAt,
    );
    await _todoRepository.upsertTask(merged);
    _pendingTextMergeBuffer.recordRemoteText(
      FirestoreCollections.todoTasks,
      taskId,
      notes,
    );
    return merged;
  }

  /// Pulls everything first when this device has been out of touch for longer
  /// than tombstones are kept — see [OutboxSyncWorker.beforeDrain].
  ///
  /// The other devices purge a deleted row 30 days after the delete. What
  /// still records the deletion after that is its tombstone in Firestore, and
  /// a device coming back after longer than that would otherwise upload its
  /// offline edits straight over it: Firestore writes don't compare versions,
  /// and no device is left holding the tombstone to put it back. Pulling first
  /// lets the tombstone meet those edits on this device, under the usual
  /// version rule, before anything is sent.
  ///
  /// "Out of touch" is read off the full pulls: a device that syncs at all
  /// pulls every collection whole at least every [_fullPullInterval].
  ///
  /// Every other upload waits while this runs (see [_runInDocumentChains]),
  /// so an edit made in the first moments after such a device reconnects
  /// can't slip out ahead of the pull either.
  Future<void> catchUpIfAway() {
    final running = _catchUp;
    if (running != null) return running;
    final run = runZoned(_catchUpIfAway, zoneValues: {_catchingUpKey: true});
    _catchUp = run;
    return run.whenComplete(() {
      if (identical(_catchUp, run)) _catchUp = null;
    });
  }

  Future<void> _catchUpIfAway() async {
    final cutoff = const SoftDeletePolicy().purgeCutoff(DateTime.now().toUtc());
    for (final collection in FirestoreCollections.records) {
      final mark = await _watermarkStore.read(collection);
      if (mark != null && mark.lastFullPullAt.isBefore(cutoff)) {
        // A pull served from the cache never saw the tombstones it is here
        // for.
        return pullAllFromServer();
      }
    }
  }

  /// The [catchUpIfAway] in progress, if any.
  Future<void>? _catchUp;

  /// What an upload starting now has to wait for: the [catchUpIfAway] in
  /// progress, unless the upload is that catch-up's own. A failed catch-up
  /// lets it through; the outbox drain stays held instead.
  Future<void>? get _heldForCatchUp {
    final catchUp = _catchUp;
    if (catchUp == null || Zone.current[_catchingUpKey] == true) return null;
    return catchUp.catchError((Object _) {});
  }

  /// Marks the zone [catchUpIfAway] runs in. The uploads its own pull makes —
  /// the backfill — must not wait for it to finish.
  static const _catchingUpKey = #remoteSyncCatchingUp;

  /// Zone key under which [pullAllFromServer] collects the collections
  /// whose listing came from the local cache rather than the server.
  static const _servedFromCacheKey = #remoteSyncServedFromCache;

  /// Zone key under which [_pullCollection] hands the document being applied
  /// its already-fetched operation log, so [_listRemoteCharOps] does not ask
  /// for it a second time. Taken on first use: a later read in the same apply
  /// (a rebase after an upload) must see the live log.
  static const _fetchedOperationLogKey = #remoteSyncFetchedOperationLog;

  /// Zone key under which [_pullCollection] hands the document being applied
  /// the document as stored, beside the copy resolved from its operation log.
  /// The two can disagree: the log keeps the last upload *sent*, the document
  /// the last one to land.
  static const _pulledDocumentKey = #remoteSyncPulledDocument;

  /// How many operation logs a pull has in flight at once.
  static const _operationLogConcurrency = 16;

  /// How many operation logs one query asks for: Firestore's cap on an `in`
  /// filter. 312 tasks deleted at once, one query each, took a startup pull
  /// 648 s on Windows' single worker.
  static const _operationLogBatchSize = 30;

  /// How many of those queries a pull has in flight at once. Each can carry
  /// 30 long-lived logs of operations up to ~1 MB apiece, and Windows runs
  /// them on one worker anyway, so a few keep the memory near the 8 MB pages
  /// of [SyncRepository.listAllOperations] at little cost in time (not yet
  /// measured).
  static const _operationLogBatchConcurrency = 4;

  /// Zone key under which [pullAll] shares one read of every operation log
  /// among the collections it pulls whole — see [_operationLogsFor].
  static const _allOperationsKey = #remoteSyncAllOperations;

  /// How many logs a collection's pull must resolve before it starts
  /// the read of every operation log, which costs the whole account's logs
  /// however few it needs. Against one query per document (~0.1 s each,
  /// BUG-002) it paid for itself from about 240 documents; against batches of
  /// [_operationLogBatchSize] it rarely does. On a 1,053-log account
  /// (18,611 operations, 122 MB; debug build, 2026-10-24) the read took
  /// 116 s, while 312 of its longest-lived logs (9,548 operations) took
  /// 14-45 s in batches. So only a pull needing nearly every log reads them
  /// all.
  static const allOperationsMinDocuments = 1000;

  /// Whether any collection has been pulled on this device before — false
  /// only when the next pull is a restore onto an empty device.
  Future<bool> hasPulledBefore() async {
    for (final collection in FirestoreCollections.records) {
      if (await _watermarkStore.read(collection) != null) return true;
    }
    return false;
  }

  /// [onProgress] hears how many listed documents have been applied (or
  /// found unchanged) out of how many have been listed so far. The total grows
  /// while collections are still being listed.
  ///
  /// One at a time: two pulls share Firestore's one worker, so a second only
  /// slows the first (BUG-002). A call made while one runs waits for it and
  /// then pulls once more — what changed after the running one listed — and
  /// every call made in that wait shares the follow-up. Only the call that
  /// starts a pull hears its [onProgress].
  Future<void> pullAll({void Function(int done, int total)? onProgress}) =>
      _pullAll(onProgress);

  /// [pullAll], completing with the collections its pull listed from the
  /// cache: every caller sharing a pull hears them, whoever started it.
  Future<List<String>> _pullAll(
    void Function(int done, int total)? onProgress,
  ) {
    final running = _runningPull;
    if (running == null) return _startPull(onProgress);
    return _queuedPull ??= running
        .catchError((Object _) => const <String>[])
        .then((_) {
          _queuedPull = null;
          return _startPull(onProgress);
        });
  }

  /// [pullAll], failing as `unavailable` if any collection was listed from
  /// Firestore's cache: it answers from there without complaint while its
  /// connection is still coming back.
  Future<void> pullAllFromServer() async {
    final fromCache = await _pullAll(null);
    if (fromCache.isEmpty) return;
    throw FirebaseException(
      plugin: 'cloud_firestore',
      code: 'unavailable',
      message: 'Pull served from the cache: ${fromCache.join(', ')}',
    );
  }

  Future<List<String>>? _runningPull;
  Future<List<String>>? _queuedPull;

  Future<List<String>> _startPull(
    void Function(int done, int total)? onProgress,
  ) {
    final fromCache = <String>[];
    final pull = runZoned(
      () => _pull(onProgress),
      zoneValues: {_servedFromCacheKey: fromCache},
    ).then((_) => fromCache);
    _runningPull = pull;
    pull.whenComplete(() {
      if (identical(_runningPull, pull)) _runningPull = null;
    }).ignore();
    trackPull(pull);
    return pull;
  }

  /// Pulls running in any instance. Signing out replaces this service but
  /// does not stop a pull it started, which keeps writing the account's
  /// documents into SQLite until it ends.
  static final _pullsInFlight = <Future<void>>{};

  @visibleForTesting
  static void trackPull(Future<void> pull) {
    _pullsInFlight.add(pull);
    pull
        .whenComplete(() => _pullsInFlight.remove(pull))
        .catchError((Object _) {});
  }

  /// Completes once no pull is running in any instance — before the local
  /// data is wiped for another account, so a pull the previous account
  /// started cannot write into the emptied store (BUG-005).
  static Future<void> get pullsIdle async {
    while (_pullsInFlight.isNotEmpty) {
      await Future.wait([
        for (final pull in _pullsInFlight) pull.catchError((Object _) {}),
      ]);
      // A turn of the event loop, so a pull queued behind the one just
      // finished (see [pullAll]) has started, and is counted, before the
      // set is checked again.
      await Future<void>(() {});
    }
  }

  Future<void> _pull(void Function(int done, int total)? onProgress) async {
    if (forceConflictUi) {
      _forceNextDownloadConflict = true;
    }
    final timings = <_PullTiming>[];
    final allOperations = _AllOperations();
    final stopwatch = Stopwatch()..start();
    try {
      await runZoned(
        () =>
            Future.wait<void>([pullJournalAndTodoData(), pullSecondaryData()]),
        zoneValues: {
          _pullTimingsKey: timings,
          _recentOperationsKey: _RecentOperations(),
          _allOperationsKey: allOperations,
          if (onProgress != null) _pullProgressKey: _PullProgress(onProgress),
        },
      );
      // After the pull, never before — see [backfillSyncedCollections].
      await backfillSyncedCollections();
    } finally {
      // Whatever no collection took — logs of documents nothing listed — is
      // not kept alive by a timer that outlives the pull in its zone.
      allOperations.query = null;
      debugPrint(_describePull(stopwatch.elapsed, timings));
    }
  }

  /// Zone key under which [pullAll] collects each collection's [_PullTiming].
  /// A zone rather than a field so an overlapping pull (a reconnect landing
  /// during the startup one) keeps its own list.
  static const _pullTimingsKey = #remoteSyncPullTimings;

  /// Zone key under which [pullAll] counts documents for its `onProgress`.
  static const _pullProgressKey = #remoteSyncPullProgress;

  /// Zone key under which [pullAll] shares one query for recent operations
  /// among the collections it pulls — see [_unchangedSinceLastFullPull].
  static const _recentOperationsKey = #remoteSyncRecentOperations;

  /// One line for the log: the total, then the slowest collections, which is
  /// where any time worth winning back will be.
  static String _describePull(Duration elapsed, List<_PullTiming> timings) {
    final documents = timings.fold<int>(0, (sum, t) => sum + t.documents);
    final full = timings.where((t) => t.full).length;
    final slowest = [...timings]
      ..sort((a, b) => b.elapsed.compareTo(a.elapsed));
    final top = slowest
        .take(5)
        .map(
          (t) =>
              '${t.collection} ${t.elapsed.inMilliseconds}ms '
              '(${t.documents}${t.full ? ', full' : ''})',
        )
        .join(', ');
    return '[sync] pullAll took ${elapsed.inMilliseconds}ms: $documents docs '
        'from ${timings.length} collections, $full pulled whole. '
        'Slowest: $top';
  }

  /// Each of [documentIds]' operation logs, for a collection's pull.
  ///
  /// A collection's [full] pull resolves every document it lists (less those
  /// a weekly one can skip), and one query per document was most of a
  /// restore: ~800 logs, 16 at a time, on Firestore's one worker on Windows
  /// (BUG-002). A weekly full pull of an account edited that week skips
  /// nothing and paid the same: 603 logs took 88 s against 17 s for the read,
  /// and an incremental pull after a bulk delete too: 312 long-lived tasks'
  /// logs took 648 s. So inside [pullAll], once a pull has
  /// [allOperationsMinDocuments] logs to resolve, it takes them from one
  /// paged read of every log, which any other collection pulled whole then
  /// shares, however few it needs. A smaller incremental pull doesn't: a
  /// batch or two of its own beats waiting minutes on that read.
  /// Each takes its logs out of that read, so what was applied isn't held
  /// until the pull ends.
  /// That read can miss what reached a log
  /// while it ran, so a query taken now — after this collection was listed —
  /// for the logs written since the newest operation as the read began names
  /// those, and they are fetched on their own as before. Everything else,
  /// and every log when either read fails, goes through
  /// [_fetchOperationLogs].
  Future<Map<String, Future<List<SyncOperation>>>> _operationLogsFor(
    List<String> documentIds, {
    required bool full,
  }) async {
    final shared = Zone.current[_allOperationsKey] as _AllOperations?;
    if (shared == null ||
        documentIds.isEmpty ||
        ((shared.query == null || !full) &&
            documentIds.length < allOperationsMinDocuments)) {
      return _fetchOperationLogs(documentIds);
    }
    // Null once it has failed: recorded here once, not by every collection
    // sharing it.
    final all = await (shared.query ??= _syncRepository
        .listAllOperations()
        .then<
          ({
            Map<String, List<SyncOperation>> logs,
            DateTime? newestWriteAtStart,
          })?
        >(
          (all) => all,
          onError: (Object error, StackTrace stackTrace) {
            _recordAllOperationsFailure(error, stackTrace);
            return null;
          },
        ));
    final since = all?.newestWriteAtStart;
    // No stamped operation to measure from, so nothing to say which logs
    // moved since.
    if (all == null || since == null) return _fetchOperationLogs(documentIds);
    final Set<String> moved;
    try {
      moved = await _syncRepository.listOperationDocumentIdsSince(since);
    } catch (error, stackTrace) {
      _recordAllOperationsFailure(error, stackTrace);
      return _fetchOperationLogs(documentIds);
    }
    // Taken, not read: a document belongs to one collection, and a moved log
    // is fetched afresh anyway.
    final taken = {for (final id in documentIds) id: all.logs.remove(id)};
    return {
      for (final id in documentIds)
        if (!moved.contains(id)) id: Future.value(taken[id] ?? const []),
      ..._fetchOperationLogs([
        for (final id in documentIds)
          if (moved.contains(id)) id,
      ]),
    };
  }

  static void _recordAllOperationsFailure(Object error, StackTrace stackTrace) {
    debugPrint('[sync] reading every operation log failed: $error');
    ErrorLogger.instance.record(
      error,
      stackTrace,
      context: 'sync: reading every operation log',
    );
  }

  /// Each of [documentIds]' operation logs, fetched [_operationLogBatchSize]
  /// to a query, at most [_operationLogBatchConcurrency] queries at a time.
  Map<String, Future<List<SyncOperation>>> _fetchOperationLogs(
    List<String> documentIds,
  ) {
    final completers = {
      for (final id in documentIds) id: Completer<List<SyncOperation>>(),
    };
    final queue = completers.keys.toList();
    var next = 0;
    Future<void> worker() async {
      while (next < queue.length) {
        final batch = queue.sublist(
          next,
          next + _operationLogBatchSize > queue.length
              ? queue.length
              : next + _operationLogBatchSize,
        );
        next += batch.length;
        try {
          final logs = await _syncRepository.listOperationsForDocuments(batch);
          for (final id in batch) {
            completers[id]!.complete(logs[id] ?? const []);
          }
        } catch (error, stackTrace) {
          for (final id in batch) {
            completers[id]!.completeError(error, stackTrace);
          }
        }
      }
    }

    for (var i = 0; i < _operationLogBatchConcurrency; i++) {
      unawaited(worker());
    }
    return {
      for (final entry in completers.entries)
        // A pull that throws partway never awaits the rest; their failures
        // must not surface as unhandled errors.
        entry.key: entry.value.future..ignore(),
    };
  }

  /// Runs [pulls] one after another. [pullAll] runs chains of these side by
  /// side; inside one, parents land before children, so the orphan filter in
  /// a read query never hides a row whose parent simply has not landed yet.
  static Future<void> _inOrder(List<Future<bool> Function()> pulls) async {
    for (final pull in pulls) {
      await pull();
    }
  }

  Future<void> pullJournalAndTodoData() async {
    await Future.wait<void>([
      _inOrder([pullJournals, pullJournalEntries]),
      pullDreamEntries(),
      _inOrder([pullTodoLists, pullTodoTasks, pullTodoTaskCompletions]),
      _inOrder([pullLeetCodeProblems, pullLeetCodeReviewLog]),
      _inOrder([
        pullLeetCodeCheatTabs,
        pullLeetCodeCheatSections,
        pullLeetCodeCheatEntries,
      ]),
      _inOrder([
        pullStudyFolders,
        pullStudyDecks,
        pullStudyCards,
        pullStudyReviewLog,
        pullStudyDeckLinks,
      ]),
      _inOrder([
        pullExercises,
        pullWorkoutPlans,
        pullWorkoutPlanEntries,
        pullWorkoutSessions,
        pullWorkoutSetLogs,
      ]),
      pullCustomQuotes(),
    ]);
  }

  /// The watermark [LiveSyncController] should listen from, or null to
  /// listen to the whole collection.
  DateTime? changedSinceFor(String collection) => _changedSince[collection];

  /// Returns whether anything was actually applied — false when every id in
  /// [documentIds] turned out to be a self-echo of our own recent write (see
  /// [_consumeSelfEcho]). [LiveSyncController] uses this to decide whether a
  /// UI refresh is warranted: invalidating every data provider in the app on
  /// every save (including saves that only echoed themselves back) is what
  /// was causing the todo list to rebuild a second time on top of its own
  /// already-batched refresh.
  Future<bool> pullForCollection(
    String collection, {
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) async {
    switch (collection) {
      case FirestoreCollections.journals:
        return pullJournals(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.journalEntries:
        return pullJournalEntries(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.dreamEntries:
        return pullDreamEntries(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.todoLists:
        return pullTodoLists(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.todoTasks:
        return pullTodoTasks(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.todoTaskCompletions:
        return pullTodoTaskCompletions(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.leetcodeProblems:
        return pullLeetCodeProblems(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.mediaAssets:
        return pullMediaAssets(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.mediaReferences:
        return pullMediaReferences(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.vaultBlobs:
        return pullVaultBlobs(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.photoSeries:
        return pullPhotoSeries(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.photoSeriesAngles:
        return pullPhotoSeriesAngles(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.photoCheckIns:
        return pullPhotoCheckIns(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.photoCheckInImages:
        return pullPhotoCheckInImages(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.gaiaChats:
        return pullGaiaChats(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.gaiaMessages:
        return pullGaiaMessages(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.gaiaSettings:
        return pullGaiaSettings(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.gaiaDrafts:
        return pullGaiaDrafts(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.gaiaMemories:
        return pullGaiaMemories(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.gaiaQueue:
        return pullGaiaQueue(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.gaiaBtw:
        return pullGaiaBtw(documentIds: documentIds, documentData: documentData);
      case FirestoreCollections.gaiaProjects:
        return pullGaiaProjects(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.gaiaMemoryTopics:
        return pullGaiaMemoryTopics(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.gaiaRoutines:
        return pullGaiaRoutines(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.gaiaRuns:
        return pullGaiaRuns(documentIds: documentIds, documentData: documentData);
      case FirestoreCollections.studyFolders:
        return pullStudyFolders(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.studyDecks:
        return pullStudyDecks(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.studyCards:
        return pullStudyCards(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.leetcodeReviewLog:
        return pullLeetCodeReviewLog(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.leetcodeCheatTabs:
        return pullLeetCodeCheatTabs(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.leetcodeCheatSections:
        return pullLeetCodeCheatSections(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.leetcodeCheatEntries:
        return pullLeetCodeCheatEntries(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.studyReviewLog:
        return pullStudyReviewLog(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.studyDeckLinks:
        return pullStudyDeckLinks(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.exercises:
        return pullExercises(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.workoutPlans:
        return pullWorkoutPlans(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.workoutPlanEntries:
        return pullWorkoutPlanEntries(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.workoutSessions:
        return pullWorkoutSessions(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.workoutSetLogs:
        return pullWorkoutSetLogs(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.jobApplications:
        return pullJobApplications(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.jobStatusEvents:
        return pullJobStatusEvents(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.jobStages:
        return pullJobStages(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.jobCompanies:
        return pullJobCompanies(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.jobCategories:
        return pullJobCategories(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.jobSeasons:
        return pullJobSeasons(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.rankingCategories:
        return pullRankingCategories(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.rankingParents:
        return pullRankingParents(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.rankingChildren:
        return pullRankingChildren(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.rankingCounts:
        return pullRankingCounts(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.customQuotes:
        return pullCustomQuotes(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.calendars:
        return pullCalendars(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.calendarEvents:
        return pullCalendarEvents(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.trackers:
        return pullTrackers(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.trackerValues:
        return pullTrackerValues(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.counterAdjustments:
        return pullCounterAdjustments(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.transactions:
        return pullTransactions(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.subscriptions:
        return pullSubscriptions(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.budgets:
        return pullBudgets(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.financeCategories:
        return pullFinanceCategories(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.assets:
        return pullAssets(documentIds: documentIds, documentData: documentData);
      case FirestoreCollections.assetValuations:
        return pullAssetValuations(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.savingsGoals:
        return pullSavingsGoals(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.goalAllocations:
        return pullGoalAllocations(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.contributionRooms:
        return pullContributionRooms(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.assetRoomEvents:
        return pullAssetRoomEvents(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.pinnedNotes:
        return pullPinnedNotes(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.secureNotes:
        return pullSecureNotes(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.secureVault:
        return pullSecureVaultHeader();
      case FirestoreCollections.dismissedNotifications:
        return pullDismissedNotifications(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.deviceRegistrations:
        return pullDeviceRegistrations(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.scheduledReminderRules:
        return pullScheduledReminderRules(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.entityReminders:
        return pullEntityReminders(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.reminderDeliveryStates:
        return pullReminderDeliveryStates(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.reminderDeliveryLogs:
        return pullReminderDeliveryLogs(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.bucketListItems:
        return pullBucketListItems(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.tagColors:
        return pullTagColors(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.customWords:
        return pullCustomWords(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.snippets:
        return pullSnippets(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.jobExperienceSnippets:
        return pullJobExperienceSnippets(
          documentIds: documentIds,
          documentData: documentData,
        );
      case FirestoreCollections.flaggedWords:
        return pullFlaggedWords(
          documentIds: documentIds,
          documentData: documentData,
        );
      // The settings document is watched as a one-document collection; the
      // weather service writes to it too, so a tick here often means nothing
      // changed for us and [pullSettings] says so.
      case FirestoreCollections.settings:
        return pullSettings();
    }
    return false;
  }

  Future<bool> pullCustomQuotes({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.customQuotes,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _settingsRepository.getCustomQuote(id);
        final merged = mergeCustomQuoteFromRemote(data, id, local: local);
        await _settingsRepository.upsertCustomQuote(
          merged,
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullJournals({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.journals,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _journalRepository.getJournal(id);
        final merged = mergeJournalFromRemote(data, id, local: local);
        await _journalRepository.upsertJournal(
          merged,
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullLeetCodeProblems({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.leetcodeProblems,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _leetCodeRepository.getProblem(id);
        final merged = mergeLeetCodeProblemFromRemote(data, id, local: local);
        await _leetCodeRepository.upsertProblem(
          merged,
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullTodoTaskCompletions({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.todoTaskCompletions,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        // Resolved against the local row, as the LeetCode review log is: an
        // un-tick tombstones a row, and a stale remote revision would
        // otherwise bring it back.
        final local = await _todoRepository.getCompletion(id);
        final merged = mergeTodoTaskCompletionFromRemote(
          data,
          id,
          local: local,
        );
        await _todoRepository.logCompletion(merged, recordLocalActivity: false);
      },
    );
  }

  Future<bool> pullLeetCodeReviewLog({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.leetcodeReviewLog,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        // Resolved against the local row: a log row can be taken back by an
        // undo, and without the local copy a stale remote revision would
        // un-delete a grade the user undid here.
        final local = await _leetCodeRepository.getReviewLog(id);
        final merged = mergeLeetCodeReviewLogFromRemote(data, id, local: local);
        await _leetCodeRepository.logReview(merged, recordLocalActivity: false);
      },
    );
  }

  Future<bool> pullLeetCodeCheatTabs({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.leetcodeCheatTabs,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _leetCodeRepository.getCheatTab(id);
        final merged = mergeLeetCodeCheatTabFromRemote(data, id, local: local);
        await _leetCodeRepository.upsertCheatTab(
          merged,
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullLeetCodeCheatSections({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.leetcodeCheatSections,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _leetCodeRepository.getCheatSection(id);
        final merged = mergeLeetCodeCheatSectionFromRemote(
          data,
          id,
          local: local,
        );
        await _leetCodeRepository.upsertCheatSection(
          merged,
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullLeetCodeCheatEntries({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.leetcodeCheatEntries,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _leetCodeRepository.getCheatEntry(id);
        final merged = mergeLeetCodeCheatEntryFromRemote(
          data,
          id,
          local: local,
        );
        await _leetCodeRepository.upsertCheatEntry(
          merged,
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullExercises({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.exercises,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _workoutRepository.getExercise(id);
        final merged = mergeExerciseFromRemote(data, id, local: local);
        await _workoutRepository.upsertExercise(
          merged,
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullWorkoutPlans({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.workoutPlans,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _workoutRepository.getPlan(id);
        final merged = mergeWorkoutPlanFromRemote(data, id, local: local);
        await _workoutRepository.upsertPlan(merged, recordLocalActivity: false);
      },
    );
  }

  Future<bool> pullWorkoutPlanEntries({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.workoutPlanEntries,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _workoutRepository.getPlanEntry(id);
        final merged = mergeWorkoutPlanEntryFromRemote(data, id, local: local);
        await _workoutRepository.upsertPlanEntry(
          merged,
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullWorkoutSessions({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.workoutSessions,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _workoutRepository.getSession(id);
        final merged = mergeWorkoutSessionFromRemote(data, id, local: local);
        await _workoutRepository.upsertSession(
          merged,
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullWorkoutSetLogs({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.workoutSetLogs,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _workoutRepository.getSetLog(id);
        final merged = mergeWorkoutSetLogFromRemote(data, id, local: local);
        await _workoutRepository.upsertSetLog(
          merged,
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullJobApplications({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.jobApplications,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _jobRepository.getApplication(id);
        final result = resolveJobApplicationFromRemote(data, id, local: local);
        await _jobRepository.upsertApplication(
          result.merged,
          recordLocalActivity: false,
        );
        // See [pullRankingParents].
        if (result.localWon) pushJobApplication(result.merged);
      },
    );
  }

  Future<bool> pullJobStatusEvents({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.jobStatusEvents,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        // Timeline entries are append-only and keyed by their own uuid, so
        // there is nothing to look up a local copy for — the remote row either
        // is this row or does not exist here yet.
        final merged = mergeJobStatusEventFromRemote(data, id);
        await _jobRepository.upsertStatusEvent(
          merged,
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullJobStages({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.jobStages,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final stages = await _jobRepository.getAllStages();
        final local = stages.cast<JobStage?>().firstWhere(
          (s) => s!.id == id,
          orElse: () => null,
        );
        final merged = mergeJobStageFromRemote(data, id, local: local);
        await _jobRepository.upsertStage(merged, recordLocalActivity: false);
      },
    );
  }

  Future<bool> pullJobCompanies({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.jobCompanies,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final companies = await _jobRepository.getAllCompanies();
        final local = companies.cast<JobCompany?>().firstWhere(
          (c) => c!.id == id,
          orElse: () => null,
        );
        final merged = mergeJobCompanyFromRemote(data, id, local: local);
        await _jobRepository.upsertCompany(merged, recordLocalActivity: false);
      },
    );
  }

  Future<bool> pullJobCategories({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.jobCategories,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final categories = await _jobRepository.getAllCategories();
        final local = categories.cast<JobCategory?>().firstWhere(
          (c) => c!.id == id,
          orElse: () => null,
        );
        final merged = mergeJobCategoryFromRemote(data, id, local: local);
        await _jobRepository.upsertCategory(merged, recordLocalActivity: false);
      },
    );
  }

  Future<bool> pullJobSeasons({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.jobSeasons,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final seasons = await _jobRepository.getAllSeasons();
        final local = seasons.cast<JobSeason?>().firstWhere(
          (s) => s!.id == id,
          orElse: () => null,
        );
        final merged = mergeJobSeasonFromRemote(data, id, local: local);
        await _jobRepository.upsertSeason(merged, recordLocalActivity: false);
      },
    );
  }

  Future<bool> pullRankingCategories({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.rankingCategories,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _rankingRepository.getCategory(id);
        final merged = mergeRankingCategoryFromRemote(data, id, local: local);
        await _rankingRepository.upsertCategory(
          merged,
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullRankingParents({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.rankingParents,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _rankingRepository.getParent(id);
        final result = resolveRankingParentFromRemote(data, id, local: local);
        await _rankingRepository.upsertParent(
          result.merged,
          recordLocalActivity: false,
        );
        // This device kept a field the document did not have, so it is the
        // only one holding the merged row until it uploads it.
        if (result.localWon) pushRankingParent(result.merged);
      },
    );
  }

  Future<bool> pullRankingChildren({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.rankingChildren,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _rankingRepository.getChild(id);
        final result = resolveRankingChildFromRemote(data, id, local: local);
        await _rankingRepository.upsertChild(
          result.merged,
          recordLocalActivity: false,
        );
        // See [pullRankingParents].
        if (result.localWon) pushRankingChild(result.merged);
      },
    );
  }

  Future<bool> pullRankingCounts({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.rankingCounts,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _rankingRepository.getCount(id);
        await _rankingRepository.upsertCount(
          mergeRankingCountFromRemote(data, id, local: local),
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullMediaAssets({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.mediaAssets,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _mediaRepository.getAsset(id);
        final merged = mergeMediaAssetFromRemote(data, id, local: local);
        await _mediaRepository.upsertAsset(merged, recordLocalActivity: false);
        // The upsert sets transfer state on insert only, and what the
        // document says about the cloud copy changes it on a row this device
        // already has (BUG-261).
        if (local != null &&
            (merged.uploadState != local.uploadState ||
                merged.downloadState != local.downloadState)) {
          await _mediaRepository.updateAssetTransferState(
            id,
            uploadState: merged.uploadState,
            downloadState: merged.downloadState,
            clearFailureReason: merged.failureReason == null,
          );
        }
      },
    );
  }

  Future<bool> pullVaultBlobs({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) async {
    final changed = await _pullCollection(
      FirestoreCollections.vaultBlobs,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) => _applyVaultBlob(id, data),
    );
    // As [pullSecureNotes]: a device that missed a reset may have uploaded
    // into the old vault. Only rows just pulled can be new to retire; a
    // header change retires through [pullSecureVaultHeader].
    final retired = changed
        ? await retireVaultBlobs(
            _notificationRepository,
            _photoSeriesRepository,
          )
        : 0;
    return changed || retired > 0;
  }

  Future<void> _applyVaultBlob(String id, Map<String, dynamic> data) async {
    final local = await _photoSeriesRepository.getBlob(id);
    final merged = mergeVaultBlobFromRemote(data, id, local: local);
    await _photoSeriesRepository.upsertBlob(merged, recordLocalActivity: false);
    // Transfer state is set on insert only — see [pullMediaAssets].
    if (local != null &&
        (merged.uploadState != local.uploadState ||
            merged.downloadState != local.downloadState ||
            merged.thumbDownloadState != local.thumbDownloadState)) {
      await _photoSeriesRepository.updateBlobTransferState(
        id,
        uploadState: merged.uploadState,
        downloadState: merged.downloadState,
        thumbDownloadState: merged.thumbDownloadState,
        clearFailureReason: merged.failureReason == null,
      );
    }
  }

  Future<bool> pullGaiaChats({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.gaiaChats,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _gaiaRepository.getChat(id);
        await _gaiaRepository.upsertChat(
          mergeGaiaChatFromRemote(data, id, local: local, deviceId: deviceId),
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullGaiaMessages({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.gaiaMessages,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _gaiaRepository.getMessage(id);
        final chunks = gaiaMessagePartChunks(data);
        final full = chunks > 0 && gaiaMessageRemoteWins(data, local)
            ? joinGaiaMessageChunks(data, await _gaiaMessageChunks(id, chunks))
            : data;
        await _gaiaRepository.upsertMessage(
          mergeGaiaMessageFromRemote(full, id, local: local),
          recordLocalActivity: false,
        );
      },
    );
  }

  /// A message's [count] chunks, in order. One missing fails the message's
  /// pull rather than applying it without its parts.
  Future<List<Map<String, dynamic>>> _gaiaMessageChunks(String id, int count) {
    return Future.wait([
      for (var n = 0; n < count; n++)
        _syncRepository
            .getDocument(
              FirestoreCollections.gaiaMessageChunks,
              gaiaMessageChunkId(id, n),
            )
            .then(
              (chunk) =>
                  chunk ??
                  (throw StateError('Gaia message $id is missing chunk $n')),
            ),
    ]);
  }

  Future<bool> pullGaiaSettings({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.gaiaSettings,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        if (id != GaiaSettings.singletonId) return;
        final local = await _gaiaRepository.getSettingsRecord();
        await _gaiaRepository.upsertSettings(
          mergeGaiaSettingsFromRemote(data, local: local),
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullGaiaDrafts({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.gaiaDrafts,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _gaiaRepository.getDraft(id);
        final merged = mergeGaiaDraftFromRemote(data, id, local: local);
        if (identical(merged, local)) return;
        await _gaiaRepository.upsertDraft(merged, recordLocalActivity: false);
      },
    );
  }

  Future<bool> pullGaiaProjects({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.gaiaProjects,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _gaiaRepository.getProject(id);
        final merged = mergeGaiaProjectFromRemote(
          data,
          id,
          local: local,
          deviceId: deviceId,
        );
        if (identical(merged, local)) return;
        await _gaiaRepository.upsertProject(merged, recordLocalActivity: false);
      },
    );
  }

  Future<bool> pullGaiaRoutines({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.gaiaRoutines,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _gaiaRepository.getRoutine(id);
        final merged = mergeGaiaRoutineFromRemote(data, id, local: local);
        if (identical(merged, local)) return;
        await _gaiaRepository.upsertRoutine(merged, recordLocalActivity: false);
      },
    );
  }

  Future<bool> pullGaiaRuns({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.gaiaRuns,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _gaiaRepository.getRun(id);
        final merged = mergeGaiaRunFromRemote(data, id, local: local);
        if (identical(merged, local)) return;
        await _gaiaRepository.upsertRun(merged, recordLocalActivity: false);
      },
    );
  }

  Future<bool> pullGaiaMemoryTopics({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.gaiaMemoryTopics,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _gaiaRepository.getMemoryTopic(id);
        final merged = mergeGaiaMemoryTopicFromRemote(data, id, local: local);
        if (identical(merged, local)) return;
        await _gaiaRepository.upsertMemoryTopic(
          merged,
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullGaiaMemories({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.gaiaMemories,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _gaiaRepository.getMemory(id);
        final merged = mergeGaiaMemoryFromRemote(data, id, local: local);
        if (identical(merged, local)) return;
        await _gaiaRepository.upsertMemory(merged, recordLocalActivity: false);
      },
    );
  }

  Future<bool> pullGaiaQueue({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.gaiaQueue,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _gaiaRepository.getQueueItem(id);
        final merged = mergeGaiaQueueItemFromRemote(data, id, local: local);
        if (identical(merged, local)) return;
        await _gaiaRepository.upsertQueueItem(
          merged,
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullGaiaBtw({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.gaiaBtw,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _gaiaRepository.getBtw(id);
        final merged = mergeGaiaBtwFromRemote(data, id, local: local);
        if (identical(merged, local)) return;
        await _gaiaRepository.upsertBtw(merged, recordLocalActivity: false);
      },
    );
  }

  Future<bool> pullPhotoSeries({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) async {
    final pulled = <String>{};
    final changed = await _pullCollection(
      FirestoreCollections.photoSeries,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _photoSeriesRepository.getSeries(id);
        await _photoSeriesRepository.upsertSeries(
          mergePhotoSeriesFromRemote(data, id, local: local),
          recordLocalActivity: false,
        );
        pulled.add(id);
      },
    );
    // A series removed elsewhere takes an angle put back here before its
    // removal was heard of.
    if (changed) {
      await settlePhotoSeries(_photoSeriesRepository, seriesIds: pulled);
    }
    return changed;
  }

  Future<bool> pullPhotoSeriesAngles({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) async {
    final pulled = <String>{};
    final changed = await _pullCollection(
      FirestoreCollections.photoSeriesAngles,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _photoSeriesRepository.getAngle(id);
        await _photoSeriesRepository.upsertAngle(
          mergePhotoSeriesAngleFromRemote(data, id, local: local),
          recordLocalActivity: false,
        );
        pulled.add(id);
      },
    );
    // Two devices' removals can leave a series with no angle, or a photo
    // saved elsewhere on an angle removed here (BUG-307, BUG-308).
    if (changed) {
      await settlePhotoSeries(_photoSeriesRepository, angleIds: pulled);
    }
    return changed;
  }

  Future<bool> pullPhotoCheckIns({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) async {
    final pulled = <String>{};
    final changed = await _pullCollection(
      FirestoreCollections.photoCheckIns,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _photoSeriesRepository.getCheckIn(id);
        await _photoSeriesRepository.upsertCheckIn(
          mergePhotoCheckInFromRemote(data, id, local: local),
          recordLocalActivity: false,
        );
        pulled.add(id);
      },
    );
    // An edit from elsewhere can revive a check-in deleted here with its
    // photos (BUG-311), and a delete take photos put back here before it
    // was heard of.
    if (changed) {
      await settlePhotoSeries(_photoSeriesRepository, checkInIds: pulled);
    }
    // A note sealed under a vault reset elsewhere, as [pullVaultBlobs].
    final retired = changed
        ? await retireVaultBlobs(
            _notificationRepository,
            _photoSeriesRepository,
          )
        : 0;
    return changed || retired > 0;
  }

  Future<bool> pullPhotoCheckInImages({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) async {
    final checkInIds = <String>{};
    final newImageIds = <String>{};
    final changed = await _pullCollection(
      FirestoreCollections.photoCheckInImages,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _photoSeriesRepository.getImage(id);
        final image = mergePhotoCheckInImageFromRemote(data, id, local: local);
        await _photoSeriesRepository.upsertImage(
          image,
          recordLocalActivity: false,
        );
        checkInIds.add(image.checkInId);
        if (local == null) newImageIds.add(id);
      },
    );
    // Photos two devices saved at once, each sound on its own (BUG-306,
    // BUG-307, BUG-311).
    if (changed) {
      await settlePhotoSeries(
        _photoSeriesRepository,
        imageCheckInIds: documentIds == null ? null : checkInIds,
        newImageIds: newImageIds,
      );
    }
    // An image showing a blob already retired, as [pullVaultBlobs]: on a
    // fresh pull the images land last, after the blobs' retire has run.
    final retired = changed
        ? await retireVaultBlobs(
            _notificationRepository,
            _photoSeriesRepository,
          )
        : 0;
    return changed || retired > 0;
  }

  Future<bool> pullMediaReferences({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.mediaReferences,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _mediaRepository.getReference(id);
        final merged = mergeMediaReferenceFromRemote(data, id, local: local);
        await _mediaRepository.upsertReference(
          merged,
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullStudyFolders({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.studyFolders,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _studyRepository.getFolder(id);
        final merged = mergeStudyFolderFromRemote(data, id, local: local);
        await _studyRepository.upsertFolder(merged, recordLocalActivity: false);
      },
    );
  }

  Future<bool> pullStudyDecks({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.studyDecks,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _studyRepository.getDeck(id);
        final merged = mergeStudyDeckFromRemote(data, id, local: local);
        await _studyRepository.upsertDeck(merged, recordLocalActivity: false);
      },
    );
  }

  Future<bool> pullStudyCards({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.studyCards,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _studyRepository.getCard(id);
        final merged = mergeStudyCardFromRemote(data, id, local: local);
        await _studyRepository.upsertCard(merged, recordLocalActivity: false);
      },
    );
  }

  Future<bool> pullStudyReviewLog({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.studyReviewLog,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        // Resolved against the local row: a log row can now be taken back, and
        // without the local copy a stale remote revision would un-delete a
        // grade the user undid here.
        final local = await _studyRepository.getReviewLog(id);
        final merged = mergeStudyReviewLogFromRemote(data, id, local: local);
        await _studyRepository.logReview(merged, recordLocalActivity: false);
      },
    );
  }

  Future<bool> pullStudyDeckLinks({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) async {
    final applied = await _pullCollection(
      FirestoreCollections.studyDeckLinks,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _studyRepository.getDeckLink(id);
        final merged = mergeStudyDeckLinkFromRemote(data, id, local: local);
        await _studyRepository.upsertDeckLink(
          merged,
          recordLocalActivity: false,
        );
      },
    );
    if (applied) await _breakStudyDeckLinkCycles();
    return applied;
  }

  /// Linking refuses cycles locally, but two devices can each add half of one
  /// while apart. Once both halves are here, the newest link in the loop is
  /// tombstoned and pushed — the same one on every device, since
  /// [studyDeckLinksClosingCycles] depends only on the rows.
  Future<void> _breakStudyDeckLinkCycles() async {
    final closing = studyDeckLinksClosingCycles(
      await _studyRepository.listDeckLinks(),
    );
    for (final link in closing) {
      await _studyRepository.softDeleteDeckLink(link.id);
      final tombstone = await _studyRepository.getDeckLink(link.id);
      if (tombstone != null) pushStudyDeckLink(tombstone);
    }
  }

  Future<bool> pullJournalEntries({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.journalEntries,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      localRow: _journalRepository.getEntry,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _journalRepository.getEntry(id);
        if (await _applyErasure(
          FirestoreCollections.journalEntries,
          id,
          data,
          localDeletedAt: local?.deletedAt,
          adopt: () => _journalRepository.upsertEntry(
            mergeJournalEntryFromRemote(data, id, local: local),
            recordLocalActivity: false,
          ),
        )) {
          return;
        }
        final remoteOperations = await _listRemoteOperations(id);
        final remoteCharOps = _charMerger.mergeOperations(
          const [],
          remoteOperations,
        );
        final absorbed = _absorbForEditor(
          FirestoreCollections.journalEntries,
          id,
          remoteCharOps,
        );
        final force = _forceNextDownloadConflict;
        if (force) _forceNextDownloadConflict = false;

        final detection = _conflictDetector.detectJournalEntryConflict(
          local: local,
          remoteData: data,
          remoteCharOps: remoteCharOps,
          forceConflict: force,
        );
        if (detection.isConflict) {
          if (local == null) {
            final fallbackEntry = mergeJournalEntryFromRemote(
              data,
              id,
              local: null,
            );
            await _journalRepository.upsertEntry(
              fallbackEntry,
              recordLocalActivity: false,
            );
          }
          final payloadWithOps = Map<String, dynamic>.from(data);
          payloadWithOps['_remoteCharOps'] = remoteCharOps
              .map((o) => o.toJson())
              .toList();

          await _quarantineConflict(
            collection: FirestoreCollections.journalEntries,
            documentId: id,
            reason: detection.reason,
            local: local == null
                ? null
                : SyncConflictDetector.payloadJson(
                    journalEntryToFirestore(local),
                  ),
            remote: SyncConflictDetector.payloadJson(payloadWithOps),
            localTitle: local?.title,
            remoteTitle: data['title'] as String?,
            localText: local?.body,
            remoteText: data['body'] as String?,
          );
          return;
        }

        await _clearConflictSettledElsewhere(
          FirestoreCollections.journalEntries,
          id,
          data,
        );
        var merged = mergeJournalEntryFromRemote(
          data,
          id,
          local: local,
          crdtText: fromCrdt ? CrdtTextFields.fromJournalPayload(data) : null,
        );
        // A deletion that wins is taken whole, text included: the editor
        // leaves the entry and its saves are dropped (BUG-246), so text kept
        // here would stay on this device's trashed copy alone.
        final editing =
            local != null &&
            isDocumentEditing(FirestoreCollections.journalEntries, id) &&
            !(merged.deletedAt != null && local.deletedAt == null);
        if (editing) {
          _pendingTextMergeBuffer.bufferWhileEditing(
            collection: FirestoreCollections.journalEntries,
            documentId: id,
            remoteText: absorbed?.after ?? merged.body,
            previousRemoteText: absorbed?.before,
            // Only for a newer revision: our own older write coming back
            // diffed from the row would undo typing saved since (BUG-220).
            localText:
                _localIsNewer(
                  data,
                  version: local.version,
                  updatedAt: local.updatedAt,
                  deletedAt: local.deletedAt,
                )
                ? null
                : local.body,
            remoteRichBodyJson: merged.richBodyJson,
            remoteTags: absorbed == null
                ? merged.tags
                : extractTags(absorbed.after),
            mapOffset: absorbed?.mapOffset,
          );
          // The pulled stamps kept: restamped "now", the row outranked the
          // copy it came from, and was sent back for nothing.
          merged = merged.copyWith(
            body: local.body,
            richBodyJson: local.richBodyJson,
            tags: local.tags,
            bumpVersion: false,
            updatedAt: merged.updatedAt,
          );
        } else {
          _pendingTextMergeBuffer.recordRemoteText(
            FirestoreCollections.journalEntries,
            id,
            merged.body,
          );
          final owed =
              local == null ||
                  !fromCrdt ||
                  // A deleted row owes no text: saves into one are dropped,
                  // so what it holds is only what it had when the deletion
                  // met it. Its text is the log's, as on every other device
                  // (BUG-245, BUG-246).
                  merged.deletedAt != null ||
                  local.deletedAt != null
              ? null
              : await _textOwedByThisDevice(
                  FirestoreCollections.journalEntries,
                  id,
                  localText: local.body,
                  logText: merged.body,
                  logOperations: remoteOperations,
                  localSavedAt: local.updatedAt,
                  localIsNewer: _localIsNewer(
                    data,
                    version: local.version,
                    updatedAt: local.updatedAt,
                    deletedAt: local.deletedAt,
                  ),
                  localIsSameRevision: _localIsSameRevision(
                    data,
                    version: local.version,
                    updatedAt: local.updatedAt,
                  ),
                );
          if (owed != null) {
            merged = JournalEntry(
              id: merged.id,
              journalId: merged.journalId,
              title: merged.title,
              body: owed,
              richBodyJson: owed == local!.body
                  ? local.richBodyJson
                  : merged.richBodyJson,
              entryDate: merged.entryDate,
              utcOffsetMinutes: merged.utcOffsetMinutes,
              timestamp: merged.timestamp,
              tags: extractTags(owed),
              mood: merged.mood,
              quoteId: merged.quoteId,
              customQuote: merged.customQuote,
              weatherIcon: merged.weatherIcon,
              guidedPrompt: merged.guidedPrompt,
              origin: merged.origin,
              createdAt: merged.createdAt,
              updatedAt: merged.updatedAt,
              version: merged.version,
              deletedAt: merged.deletedAt,
            );
          }
        }
        await _journalRepository.upsertEntry(
          merged,
          recordLocalActivity: false,
        );
        // Only for an entry this pull brought or moved on: one already here
        // and unchanged predates the journal's delete (its own tombstone is
        // still on its way), and reviving for it undid the delete.
        if (merged.deletedAt == null &&
            (local == null || merged.version > local.version)) {
          await _reviveJournalOf(merged);
        }
        if (!editing) {
          _showInOpenEditor(FirestoreCollections.journalEntries, id, absorbed);
        }
      },
    );
  }

  /// A live entry in a deleted journal was written there by a device that had
  /// not heard of the delete yet: no page lists it, and the trash showed the
  /// journal as empty (BUG-278). The journal comes back, as a restore from
  /// the trash would bring it, the same way on every device that pulls it.
  /// An erased journal stays erased.
  Future<void> _reviveJournalOf(JournalEntry entry) async {
    final journal = await _journalRepository.getJournal(entry.journalId);
    final deletedAt = journal?.deletedAt;
    if (journal == null || deletedAt == null || isErasedAt(deletedAt)) return;
    final revived = journal.copyWith(clearDeletedAt: true);
    await _journalRepository.upsertJournal(revived);
    pushJournal(revived);
  }

  Future<bool> pullDreamEntries({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.dreamEntries,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      localRow: _dreamRepository.getEntry,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _dreamRepository.getEntry(id);
        if (await _applyErasure(
          FirestoreCollections.dreamEntries,
          id,
          data,
          localDeletedAt: local?.deletedAt,
          adopt: () => _dreamRepository.upsertEntry(
            mergeDreamEntryFromRemote(data, id, local: local),
            recordLocalActivity: false,
          ),
        )) {
          return;
        }
        final remoteOperations = await _listRemoteOperations(id);
        final remoteCharOps = _charMerger.mergeOperations(
          const [],
          remoteOperations,
        );
        final absorbed = _absorbForEditor(
          FirestoreCollections.dreamEntries,
          id,
          remoteCharOps,
        );
        final force = _forceNextDownloadConflict;
        if (force) _forceNextDownloadConflict = false;

        final detection = _conflictDetector.detectDreamEntryConflict(
          local: local,
          remoteData: data,
          remoteCharOps: remoteCharOps,
          forceConflict: force,
        );
        if (detection.isConflict) {
          if (local == null) {
            final fallbackEntry = mergeDreamEntryFromRemote(
              data,
              id,
              local: null,
            );
            await _dreamRepository.upsertEntry(
              fallbackEntry,
              recordLocalActivity: false,
            );
          }
          final payloadWithOps = Map<String, dynamic>.from(data);
          payloadWithOps['_remoteCharOps'] = remoteCharOps
              .map((o) => o.toJson())
              .toList();

          await _quarantineConflict(
            collection: FirestoreCollections.dreamEntries,
            documentId: id,
            reason: detection.reason,
            local: local == null
                ? null
                : SyncConflictDetector.payloadJson(
                    dreamEntryToFirestore(local),
                  ),
            remote: SyncConflictDetector.payloadJson(payloadWithOps),
            localTitle: local?.title,
            remoteTitle: data['title'] as String?,
            localText: local?.body,
            remoteText: data['body'] as String?,
          );
          return;
        }

        await _clearConflictSettledElsewhere(
          FirestoreCollections.dreamEntries,
          id,
          data,
        );
        var merged = mergeDreamEntryFromRemote(
          data,
          id,
          local: local,
          crdtText: fromCrdt ? CrdtTextFields.fromDreamPayload(data) : null,
        );
        // See the journal entry pull: a winning deletion is taken whole.
        final editing =
            local != null &&
            isDocumentEditing(FirestoreCollections.dreamEntries, id) &&
            !(merged.deletedAt != null && local.deletedAt == null);
        if (editing) {
          _pendingTextMergeBuffer.bufferWhileEditing(
            collection: FirestoreCollections.dreamEntries,
            documentId: id,
            remoteText: absorbed?.after ?? merged.body,
            previousRemoteText: absorbed?.before,
            localText:
                _localIsNewer(
                  data,
                  version: local.version,
                  updatedAt: local.updatedAt,
                  deletedAt: local.deletedAt,
                )
                ? null
                : local.body,
            remoteTags: absorbed == null
                ? merged.tags
                : extractTags(absorbed.after),
            mapOffset: absorbed?.mapOffset,
          );
          // See the journal entry pull.
          merged = merged.copyWith(
            body: local.body,
            tags: local.tags,
            bumpVersion: false,
            updatedAt: merged.updatedAt,
          );
        } else {
          _pendingTextMergeBuffer.recordRemoteText(
            FirestoreCollections.dreamEntries,
            id,
            merged.body,
          );
          final owed =
              local == null ||
                  !fromCrdt ||
                  // A deleted row owes no text: saves into one are dropped,
                  // so what it holds is only what it had when the deletion
                  // met it. Its text is the log's, as on every other device
                  // (BUG-245, BUG-246).
                  merged.deletedAt != null ||
                  local.deletedAt != null
              ? null
              : await _textOwedByThisDevice(
                  FirestoreCollections.dreamEntries,
                  id,
                  localText: local.body,
                  logText: merged.body,
                  logOperations: remoteOperations,
                  localSavedAt: local.updatedAt,
                  localIsNewer: _localIsNewer(
                    data,
                    version: local.version,
                    updatedAt: local.updatedAt,
                    deletedAt: local.deletedAt,
                  ),
                  localIsSameRevision: _localIsSameRevision(
                    data,
                    version: local.version,
                    updatedAt: local.updatedAt,
                  ),
                );
          if (owed != null) {
            merged = DreamEntry(
              id: merged.id,
              title: merged.title,
              body: owed,
              notes: merged.notes,
              entryDate: merged.entryDate,
              utcOffsetMinutes: merged.utcOffsetMinutes,
              tags: extractTags(owed),
              createdAt: merged.createdAt,
              updatedAt: merged.updatedAt,
              version: merged.version,
              deletedAt: merged.deletedAt,
            );
          }
        }
        // The note and title are settled against the document as stored, not
        // [data]: that comes from the operation log, which keeps the last
        // upload *sent*, while the document keeps the last to *land*, and the
        // two often hold different devices' copies. When this device's copy
        // outranks the document's but differs from it, the other device's
        // upload landed after ours although ours is the later edit, and each
        // device kept its own note (or title) and the cloud the other's, for
        // good (BUG-239); sent again, ours is what the cloud and the other
        // device end on. When the document's outranks ours, it is taken. At
        // equal stamps the note picks the copy, the same on every device.
        final stored =
            Zone.current[_pulledDocumentKey] as Map<String, dynamic>? ?? data;
        var resend = false;
        if (local != null &&
            (((stored['notes'] as String?) ?? '') != (merged.notes ?? '') ||
                (stored['title'] as String? ?? merged.title) != merged.title)) {
          resend =
              _localIsSameRevision(
                stored,
                version: merged.version,
                updatedAt: merged.updatedAt,
              )
              ? !dreamRemoteWinsTie(stored, merged)
              : _localIsNewer(
                  stored,
                  version: merged.version,
                  updatedAt: merged.updatedAt,
                  deletedAt: merged.deletedAt,
                );
          if (!resend) {
            merged = DreamEntry(
              id: merged.id,
              title: stored['title'] as String? ?? merged.title,
              body: merged.body,
              notes: stored['notes'] as String?,
              entryDate: merged.entryDate,
              utcOffsetMinutes: merged.utcOffsetMinutes,
              tags: merged.tags,
              createdAt: merged.createdAt,
              updatedAt:
                  parseFirestoreDate(stored['updatedAt']) ?? merged.updatedAt,
              version: parseVersion(stored),
              deletedAt: merged.deletedAt,
            );
          }
        }
        await _dreamRepository.upsertEntry(merged, recordLocalActivity: false);
        if (!editing) {
          _showInOpenEditor(FirestoreCollections.dreamEntries, id, absorbed);
        }
        if (resend) pushDreamEntry(merged);
      },
    );
  }

  Future<bool> pullTodoLists({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.todoLists,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final lists = await _todoRepository.listLists(includeDeleted: true);
        final local = lists.cast<TodoListModel?>().firstWhere(
          (list) => list!.id == id,
          orElse: () => null,
        );
        final merged = mergeTodoListFromRemote(data, id, local: local);
        await _todoRepository.upsertList(merged, recordLocalActivity: false);
      },
    );
  }

  Future<bool> pullTodoTasks({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) async {
    // A scoped pull only touches a handful of ids, so a per-id lookup is
    // cheaper than building an index of every task in every list; a full
    // pull still benefits from loading the index once up front.
    final localTasks = documentIds == null ? await _loadTaskIndex() : null;
    return _pullCollection(
      FirestoreCollections.todoTasks,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      localRow: (id) async => localTasks != null
          ? localTasks[id]
          : await _todoRepository.getTask(id),
      apply: (id, data, {required fromCrdt}) async {
        try {
          final local = localTasks != null
              ? localTasks[id]
              : await _todoRepository.getTask(id);
          if (await _applyErasure(
            FirestoreCollections.todoTasks,
            id,
            data,
            localDeletedAt: local?.deletedAt,
            adopt: () async {
              final merged = mergeTodoTaskFromRemote(data, id, local: local);
              await _todoRepository.upsertTask(
                merged,
                recordLocalActivity: false,
              );
              localTasks?[id] = merged;
            },
          )) {
            return;
          }
          final remoteOperations = await _listRemoteOperations(id);
          final remoteCharOps = _charMerger.mergeOperations(
            const [],
            remoteOperations,
          );
          final absorbed = _absorbForEditor(
            FirestoreCollections.todoTasks,
            id,
            remoteCharOps,
          );
          final force = _forceNextDownloadConflict;
          if (force) _forceNextDownloadConflict = false;

          final detection = _conflictDetector.detectTodoTaskConflict(
            local: local,
            remoteData: data,
            remoteCharOps: remoteCharOps,
            forceConflict: force,
          );
          if (detection.isConflict) {
            final payloadWithOps = Map<String, dynamic>.from(data);
            payloadWithOps['_remoteCharOps'] = remoteCharOps
                .map((o) => o.toJson())
                .toList();

            await _quarantineConflict(
              collection: FirestoreCollections.todoTasks,
              documentId: id,
              reason: detection.reason,
              local: local == null
                  ? null
                  : SyncConflictDetector.payloadJson(
                      todoTaskToFirestore(local),
                    ),
              remote: SyncConflictDetector.payloadJson(payloadWithOps),
              localTitle: local?.title,
              remoteTitle: data['title'] as String?,
              localText: local?.notes,
              remoteText: data['notes'] as String?,
            );
            return;
          }

          await _clearConflictSettledElsewhere(
            FirestoreCollections.todoTasks,
            id,
            data,
          );
          var merged = mergeTodoTaskFromRemote(
            data,
            id,
            local: local,
            crdtText: fromCrdt ? CrdtTextFields.fromTodoPayload(data) : null,
          );
          // See the journal entry pull: a winning deletion is taken whole.
          final editing =
              local != null &&
              isDocumentEditing(FirestoreCollections.todoTasks, id) &&
              !(merged.deletedAt != null && local.deletedAt == null);
          if (editing) {
            _pendingTextMergeBuffer.bufferWhileEditing(
              collection: FirestoreCollections.todoTasks,
              documentId: id,
              remoteText: absorbed?.after ?? merged.notes ?? '',
              previousRemoteText: absorbed?.before,
              localText:
                  _localIsNewer(
                    data,
                    version: local.version,
                    updatedAt: local.updatedAt,
                    deletedAt: local.deletedAt,
                  )
                  ? null
                  : local.notes ?? '',
              mapOffset: absorbed?.mapOffset,
            );
            // See the journal entry pull.
            merged = merged.copyWith(
              notes: local.notes,
              bumpVersion: false,
              updatedAt: merged.updatedAt,
            );
          } else {
            _pendingTextMergeBuffer.recordRemoteText(
              FirestoreCollections.todoTasks,
              id,
              merged.notes ?? '',
            );
            final owed =
                local == null ||
                    !fromCrdt ||
                    // See the journal entry pull: a deleted row owes no text.
                    merged.deletedAt != null ||
                    local.deletedAt != null
                ? null
                : await _textOwedByThisDevice(
                    FirestoreCollections.todoTasks,
                    id,
                    localText: local.notes ?? '',
                    logText: merged.notes ?? '',
                    logOperations: remoteOperations,
                    localSavedAt: local.updatedAt,
                    localIsNewer: _localIsNewer(
                      data,
                      version: local.version,
                      updatedAt: local.updatedAt,
                      deletedAt: local.deletedAt,
                    ),
                    localIsSameRevision: _localIsSameRevision(
                      data,
                      version: local.version,
                      updatedAt: local.updatedAt,
                    ),
                  );
            if (owed != null) {
              merged = TodoTask(
                id: merged.id,
                listId: merged.listId,
                title: merged.title,
                notes: owed.isEmpty ? null : owed,
                dueDate: merged.dueDate,
                dueHasTime: merged.dueHasTime,
                completed: merged.completed,
                completedAt: merged.completedAt,
                completedUtcOffsetMinutes: merged.completedUtcOffsetMinutes,
                starred: merged.starred,
                sortOrder: merged.sortOrder,
                dueDateSetAt: merged.dueDateSetAt,
                parentTaskId: merged.parentTaskId,
                recurrence: merged.recurrence,
                recurrenceAnchor: merged.recurrenceAnchor,
                origin: merged.origin,
                createdAt: merged.createdAt,
                updatedAt: merged.updatedAt,
                version: merged.version,
                deletedAt: merged.deletedAt,
              );
            }
          }
          await _todoRepository.upsertTask(merged, recordLocalActivity: false);
          localTasks?[id] = merged;
          if (!editing) {
            _showInOpenEditor(FirestoreCollections.todoTasks, id, absorbed);
          }
        } on StateError {
          // Skip malformed remote documents.
        }
      },
    );
  }

  Future<bool> _pullCollection(
    String collection, {
    required Future<void> Function(
      String id,
      Map<String, dynamic> data, {
      required bool fromCrdt,
    })
    apply,
    Set<String>? onlyFirestoreDocumentIds,
    Map<String, Map<String, dynamic>>? documentData,
    bool resolveCrdt = true,
    Future<SoftDeletable?> Function(String localId)? localRow,
  }) async {
    _syncActivity?.recordDownloadCheck(collection);
    // Reads hit the same Firestore native call path as writes — defer them
    // too, or a live-sync pull triggered by another device's edit could
    // still stall an in-progress scroll the same way an un-gated write did.
    await ScrollActivityGate.instance.waitUntilIdle();

    final List<({String id, Map<String, dynamic> data})> docs;
    SyncWatermark? advance;
    Stopwatch? stopwatch;
    // TEMP timing: tells whether a slow startup sync is down to a slow
    // network (the listing below) or something else (waiting on op logs,
    // resolving CRDTs), split out in the [sync-timing] line after the pull.
    // Delete every line marked "TEMP timing" before the final release.
    Duration? listedAt; // TEMP timing
    final logWait = Stopwatch(); // TEMP timing
    final resolveWait = Stopwatch(); // TEMP timing
    var full = false;
    DateTime? previousFullPullAt;
    if (onlyFirestoreDocumentIds != null) {
      final scoped = <({String id, Map<String, dynamic> data})>[];
      for (final firestoreDocId in onlyFirestoreDocumentIds) {
        final localDocId = _localDocumentId(collection, firestoreDocId);
        // The snapshot that told us this id changed carried the document with
        // it. Only ids handed over without one cost a round trip.
        final data =
            documentData?[firestoreDocId] ??
            await _syncRepository.getDocument(collection, firestoreDocId);
        if (data == null) continue;
        if (_consumeSelfEcho(collection, localDocId, data)) {
          if (DevFlags.verboseSync) {
            debugPrint('[sync] skip self-echo $collection/$localDocId');
          }
          continue;
        }
        scoped.add((id: firestoreDocId, data: data));
      }
      docs = scoped;
    } else {
      stopwatch = Stopwatch()..start();
      final listed = await _listChangedDocuments(collection);
      listedAt = stopwatch.elapsed; // TEMP timing
      docs = listed.documents;
      advance = listed.advance;
      full = listed.full;
      previousFullPullAt = listed.previousFullPullAt;
    }

    String operationLogId(({String id, Map<String, dynamic> data}) doc) =>
        _firestoreDocumentId(
          collection,
          _localDocumentId(collection, doc.data['id'] as String? ?? doc.id),
        );
    // Snapshot-only collections never wrote an operation log, so resolving
    // one would spend an indexed query per document to learn nothing. The
    // rest are all requested up front, in batches — or, past a few hundred,
    // read in one go (see [_operationLogsFor]): one round trip per document,
    // back to back, was nearly all of a full pull (456 todo tasks took 81 s).
    // The apply loop below still runs in order; only the waiting overlaps.
    final unchanged = !resolveCrdt || localRow == null
        ? const <String>{}
        : full
        ? previousFullPullAt == null
              ? const <String>{}
              : await _unchangedSinceLastFullPull(
                  collection,
                  docs,
                  since: previousFullPullAt,
                  operationLogId: operationLogId,
                  localRow: localRow,
                )
        // A deletion this device already holds at the listed revision, most
        // often its own coming back: applying it changes nothing, and a
        // deleted row owes no text (see the journal entry pull).
        : await _heldAtListedRevision(
            collection,
            docs,
            localRow: localRow,
            deletedOnly: true,
          );
    final toApply = [
      for (final doc in docs)
        if (!unchanged.contains(doc.id)) doc,
    ];
    final progress = onlyFirestoreDocumentIds == null
        ? Zone.current[_pullProgressKey] as _PullProgress?
        : null;
    progress?.listed(docs.length, alreadyDone: unchanged.length);
    final operationLogs = resolveCrdt
        ? await _operationLogsFor([
            for (final doc in toApply) operationLogId(doc),
          ], full: full)
        : const <String, Future<List<SyncOperation>>>{};

    final pulled = <String, Map<String, dynamic>>{};
    for (final doc in toApply) {
      final firestoreDocId = doc.data['id'] as String? ?? doc.id;
      final localDocId = _localDocumentId(collection, firestoreDocId);
      final logId = operationLogId(doc);
      logWait.start(); // TEMP timing
      final operationLog = resolveCrdt ? await operationLogs[logId]! : null;
      logWait.stop(); // TEMP timing
      resolveWait.start(); // TEMP timing
      final crdtPayload = operationLog != null
          ? await _crdtResolver.resolvePayload(
              _syncRepository,
              logId,
              collection: collection,
              remoteOperations: operationLog,
            )
          : null;
      resolveWait.stop(); // TEMP timing
      final remote = _normalizeRemoteDocument(
        collection,
        crdtPayload ?? doc.data,
      );
      await runZoned(
        () => apply(localDocId, remote, fromCrdt: crdtPayload != null),
        zoneValues: {
          _fetchedOperationLogKey: <String, List<SyncOperation>>{
            logId: ?operationLog,
          },
          _pulledDocumentKey: doc.data,
        },
      );
      // What the server holds, not what the operation log resolved to: the
      // log's metadata is the last upload *sent*, the document the last to
      // *land*, and it is the document a stale copy has overwritten.
      pulled[localDocId] = _normalizeRemoteDocument(collection, doc.data);
      progress?.applied();
    }
    await _repushWinningCopies(collection, pulled);
    // Only once every document has been applied: a pull that threw partway
    // must be asked for the same documents again.
    if (advance != null) {
      await _watermarkStore.write(collection, advance);
      _changedSince[collection] = advance.changedSince;
    }
    // TEMP timing
    if (stopwatch != null && stopwatch.elapsedMilliseconds >= 1000) {
      debugPrint(
        '[sync-timing] $collection total ${stopwatch.elapsedMilliseconds}ms '
        '(${docs.length} docs, ${toApply.length} applied, '
        '${resolveCrdt ? operationLogs.length : 0} op logs): '
        'listing ${listedAt?.inMilliseconds}ms, '
        'op-log wait ${logWait.elapsedMilliseconds}ms, '
        'crdt resolve ${resolveWait.elapsedMilliseconds}ms',
      );
    }
    if (stopwatch != null) {
      (Zone.current[_pullTimingsKey] as List<_PullTiming>?)?.add(
        _PullTiming(
          collection: collection,
          documents: docs.length,
          full: full,
          elapsed: stopwatch.elapsed,
        ),
      );
    }
    return docs.isNotEmpty;
  }

  /// What changed in [collection] since its watermark — everything, when it
  /// has none or its last full pull is [_fullPullInterval] old — and the
  /// watermark to store once it has been applied, or null when the listing
  /// came from the local cache and can't vouch for the server.
  Future<
    ({
      List<({String id, Map<String, dynamic> data})> documents,
      SyncWatermark? advance,
      bool full,
      DateTime? previousFullPullAt,
    })
  >
  _listChangedDocuments(String collection) async {
    final mark = await _watermarkStore.read(collection);
    if (mark != null) _changedSince[collection] = mark.changedSince;
    final startedAt = DateTime.now().toUtc();
    final full =
        mark == null ||
        startedAt.difference(mark.lastFullPullAt) >= _fullPullInterval;
    final listed = await _syncRepository.listChangedDocuments(
      collection,
      since: full ? null : mark.changedSince,
    );
    if (!listed.fromServer) {
      (Zone.current[_servedFromCacheKey] as List<String>?)?.add(collection);
      return (
        documents: listed.documents,
        advance: null,
        full: full,
        previousFullPullAt: mark?.lastFullPullAt,
      );
    }
    // The newest write seen is safe on any clock: whatever the server writes
    // next is stamped after it. Without one, a full pull falls back on this
    // device's clock, well behind, and an incremental one stays where it was.
    final changedSince =
        listed.newestWrite ??
        (full ? startedAt.subtract(_clockAllowance) : mark.changedSince);
    return (
      documents: listed.documents,
      advance: SyncWatermark(
        changedSince: changedSince,
        lastFullPullAt: full ? startedAt : mark.lastFullPullAt,
      ),
      full: full,
      previousFullPullAt: mark?.lastFullPullAt,
    );
  }

  /// The listed documents a full pull can leave alone: this device holds each
  /// at the listed revision, and its operation log has gained nothing since
  /// the last full pull resolved it.
  ///
  /// Resolving every document's log was nearly all of a full pull: 806 logs
  /// took 395 s on Windows, where Firestore runs each query on one worker
  /// (BUG-002). The logs a full pull is there to catch are the few that moved
  /// without their document following (see [_fullPullInterval]), and one
  /// query for the operations the server took in since the last full pull
  /// names those — by the server's write time, not the writer's clock, so an
  /// edit queued offline for days still counts from when it arrived.
  /// If that query fails, nothing is skipped.
  Future<Set<String>> _unchangedSinceLastFullPull(
    String collection,
    List<({String id, Map<String, dynamic> data})> docs, {
    required DateTime since,
    required String Function(({String id, Map<String, dynamic> data}) doc)
    operationLogId,
    required Future<SoftDeletable?> Function(String localId) localRow,
  }) async {
    final Set<String> moved;
    try {
      moved = await _operationDocumentIdsWrittenSince(
        since.subtract(_clockAllowance),
      );
    } catch (error, stackTrace) {
      debugPrint('[sync] recent operations for $collection failed: $error');
      ErrorLogger.instance.record(
        error,
        stackTrace,
        context: 'sync: recent operations for $collection',
      );
      return const {};
    }
    return _heldAtListedRevision(collection, [
      for (final doc in docs)
        if (!moved.contains(operationLogId(doc))) doc,
    ], localRow: localRow);
  }

  /// Those of [docs] this device holds at the listed revision and deletion,
  /// and no editor has open — only deleted ones when [deletedOnly].
  Future<Set<String>> _heldAtListedRevision(
    String collection,
    List<({String id, Map<String, dynamic> data})> docs, {
    required Future<SoftDeletable?> Function(String localId) localRow,
    bool deletedOnly = false,
  }) async {
    final candidates = [
      for (final doc in docs)
        if (!deletedOnly || parseFirestoreDate(doc.data['deletedAt']) != null)
          (
            doc: doc,
            localId: _localDocumentId(
              collection,
              doc.data['id'] as String? ?? doc.id,
            ),
          ),
    ];
    // Read side by side: one at a time held every operation-log request
    // behind hundreds of back-to-back local reads.
    final locals = await Future.wait([
      for (final candidate in candidates) localRow(candidate.localId),
    ]);
    final unchanged = <String>{};
    for (var i = 0; i < candidates.length; i++) {
      final (:doc, :localId) = candidates[i];
      final local = locals[i];
      // An open editor absorbs what a pull brings; leave it the whole path.
      if (_charOpRegistry.session(collection, localId) != null ||
          isDocumentEditing(collection, localId)) {
        continue;
      }
      if (local == null ||
          !_localIsSameRevision(
            doc.data,
            version: local.version,
            updatedAt: local.updatedAt,
          )) {
        continue;
      }
      final remoteDeletedAt = parseFirestoreDate(doc.data['deletedAt']);
      final sameDeletion = remoteDeletedAt == null
          ? local.deletedAt == null
          : local.deletedAt != null &&
                remoteDeletedAt.isAtSameMomentAs(local.deletedAt!);
      if (sameDeletion) unchanged.add(doc.id);
    }
    return unchanged;
  }

  /// [SyncRepository.listOperationDocumentIdsSince], asked once per [pullAll]
  /// rather than once per collection: the query spans every collection's
  /// operations, and a full pull lists journal, dream and todo side by side.
  ///
  /// The first caller reaches a further [_clockAllowance] back, so a sibling
  /// whose last full pull started up to that much earlier can reuse it.
  Future<Set<String>> _operationDocumentIdsWrittenSince(DateTime from) {
    final shared = Zone.current[_recentOperationsKey] as _RecentOperations?;
    if (shared == null) {
      return _syncRepository.listOperationDocumentIdsSince(from);
    }
    final cached = shared.query;
    if (cached != null && !cached.from.isAfter(from)) return cached.ids;
    final reach = from.subtract(_clockAllowance);
    final ids = _syncRepository.listOperationDocumentIdsSince(reach);
    shared.query = (from: reach, ids: ids);
    return ids;
  }

  /// Whether the local row outranks the resolved remote snapshot [data] —
  /// the inverse of `remoteVersionWins`.
  bool _localIsNewer(
    Map<String, dynamic> data, {
    required int version,
    required DateTime updatedAt,
    required DateTime? deletedAt,
  }) {
    return !remoteVersionWins(
      remoteVersion: parseVersion(data),
      localVersion: version,
      remoteUpdated: parseFirestoreDate(data['updatedAt']),
      localUpdated: updatedAt,
      remoteDeleted: parseFirestoreDate(data['deletedAt']) != null,
      localDeleted: deletedAt != null,
    );
  }

  /// Whether the local row is the very revision the resolved snapshot [data]
  /// describes: same version, same `updatedAt`.
  bool _localIsSameRevision(
    Map<String, dynamic> data, {
    required int version,
    required DateTime updatedAt,
  }) {
    final remoteUpdated = parseFirestoreDate(data['updatedAt']);
    return parseVersion(data) == version &&
        remoteUpdated != null &&
        remoteUpdated.isAtSameMomentAs(updatedAt);
  }

  /// Whether every character of [part] appears in [whole], in order.
  static bool _containsInOrder(String whole, String part) {
    var i = 0;
    for (var j = 0; j < whole.length && i < part.length; j++) {
      if (whole.codeUnitAt(j) == part.codeUnitAt(i)) i++;
    }
    return i == part.length;
  }

  /// Text a pull must keep instead of the log's [logText], or null when the
  /// log's text is the right one to write.
  ///
  /// A pull resolving a collaborative document takes its text from the
  /// operation log, bypassing the version comparison every other field goes
  /// through — correct for a log that has everything, and destructive for one
  /// that is missing what this device typed. That is the normal state of an
  /// offline edit: its operations were refused or never sent, live only in
  /// memory, and are gone after a restart. The pull then wrote the log's older
  /// text over the row, and the outbox replay re-read that reverted row and
  /// published it.
  ///
  /// Three things say this device has text the log lacks: operations still
  /// pending in its session (the session has absorbed the log by now, so its
  /// text is the merge of both), a local row that outranks the resolved
  /// snapshot and disagrees with it — which, with no session, can only be
  /// operations lost from memory — or a row at the snapshot's own revision
  /// holding every character of the log's text and more. The last is a row
  /// written without operations (a recovery straight into SQLite) and then
  /// published as it stood: the snapshot carries the row's version and
  /// `updatedAt`, so the row no longer outranks it, while the log still spells
  /// the older text. Only a strict superset qualifies — a row at the same
  /// revision that lacks some of the log's characters may be stale, and the
  /// log must win it. The latter two are queued so the replay re-derives the
  /// missing operations from the row.
  ///
  /// A quarantined conflict on the document also keeps the row as it is: the
  /// conflict's "keep mine" resolves from the row, so writing the log's text
  /// over it first would make that choice publish the other side.
  Future<String?> _textOwedByThisDevice(
    String collection,
    String documentId, {
    required String localText,
    required String logText,
    required bool localIsNewer,
    required bool localIsSameRevision,
    List<SyncOperation>? logOperations,
    DateTime? localSavedAt,
  }) async {
    if (localText != logText &&
        await _syncConflictRepository?.getConflict(
              '${collection}_$documentId',
            ) !=
            null) {
      return localText;
    }
    final session = _charOpRegistry.session(collection, documentId);
    // Edits of this device's own that no upload is queued for: after a
    // restart, characters saved here and never sent that the reopened editor
    // folded back in. The resolved text already shows them on this device, so
    // nothing below finds them owed, and with nothing new to save they stayed
    // in memory until the app closed (BUG-238).
    if (session != null &&
        session.hasPendingOps &&
        !session.onlySeedPending &&
        !_pendingRemoteSaves.containsKey(documentKey(collection, documentId))) {
      _scheduleOwedUpload(collection, documentId);
    }
    // Saved here but never sent — the app was killed inside the upload
    // debounce — and moved on by another device since: nothing in memory owes
    // the characters any more, the row alone holds them (BUG-238). An editor
    // reopened on the row since holds them only as its seed, or not at all
    // when it loaded the log; one with edits of its own owes those instead.
    final unsent =
        logOperations == null ||
            localSavedAt == null ||
            localText == logText ||
            localIsNewer ||
            localIsSameRevision ||
            (session != null &&
                session.hasPendingOps &&
                !session.onlySeedPending)
        ? null
        : await textWithUnsentEdits(
            localText: localText,
            logText: session == null ? logText : null,
            operations: logOperations,
            savedAt: localSavedAt,
          );
    // The search awaits an isolate: an editor that took edits of its own in
    // the meantime owes those instead, and reloading it would drop them.
    if (unsent != null &&
        !(session != null &&
            session.hasPendingOps &&
            !session.onlySeedPending)) {
      if (session != null) {
        // Reloaded from the log, not edited where it stands: a seed of the
        // row's text uploaded beside the log would double it (BUG-220), so the
        // unsent characters go in as edits on top of the log's own.
        final before = session.text;
        _charOpRegistry.loadSession(
          collection: collection,
          documentId: documentId,
          clientId: deviceId,
          operations: _charMerger.mergeOperations(const [], logOperations!),
        );
        final reloaded = _charOpRegistry.session(collection, documentId)!;
        reloaded.recordTextChange(reloaded.text, unsent);
        _pendingTextMergeBuffer.showRemoteChange(
          collection: collection,
          documentId: documentId,
          previousRemoteText: before,
          remoteText: unsent,
        );
      }
      unawaited(
        OutboxSyncWorker.recordOwedUpload(
          collection: collection,
          documentId: documentId,
        ),
      );
      _scheduleOwedUpload(collection, documentId);
      return unsent;
    }
    // Opened but never typed in, and the log still a snapshot: the pending
    // seed is a copy of the old text, not an edit owed. Kept, it won over a
    // newer revision from another device and went up over it on the next
    // keystroke (BUG-220). The session and the open editor take the pulled
    // text instead. (A log with characters replaced the seed already, in
    // [_absorbForEditor].)
    if (session != null &&
        session.onlySeedPending &&
        session.text != logText &&
        !localIsNewer &&
        !localIsSameRevision) {
      final before = session.text;
      session.resetFromText(logText);
      _pendingTextMergeBuffer.showRemoteChange(
        collection: collection,
        documentId: documentId,
        previousRemoteText: before,
        remoteText: logText,
      );
    }
    if (session != null && session.hasPendingOps && session.text != logText) {
      return session.text;
    }
    // A session holding the log's text with nothing pending has sent every
    // character this device wrote, so a newer row differs from the log only by
    // what another device wrote since: typing that met a restore here, whose
    // row outranked it, was otherwise held off this device for good (BUG-272).
    final allSent =
        session != null && !session.hasPendingOps && session.text == logText;
    if (localText != logText &&
        !allSent &&
        (localIsNewer ||
            (localIsSameRevision && _containsInOrder(localText, logText)))) {
      if (session == null) {
        unawaited(
          OutboxSyncWorker.recordOwedUpload(
            collection: collection,
            documentId: documentId,
          ),
        );
      }
      return localText;
    }
    return null;
  }

  /// Uploads a document the pull found this device owes text for, once the
  /// pull has written the merged row: through the same debounced path a save
  /// takes, so it runs after the row it sends is on disk.
  void _scheduleOwedUpload(String collection, String documentId) {
    _scheduleRemoteUpload(
      collection,
      documentId,
      () => _resendDocument(collection, documentId),
    );
  }

  String _firestoreDocumentId(String collection, String localId) {
    return firestoreDocumentIdForLocal(collection, localId);
  }

  String _localDocumentId(String collection, String firestoreId) {
    if (collection == FirestoreCollections.journals) {
      return journalDocumentIdFromFirestore(firestoreId);
    }
    if (collection == FirestoreCollections.todoLists) {
      return todoListDocumentIdFromFirestore(firestoreId);
    }
    if (collection == FirestoreCollections.calendars) {
      return calendarDocumentIdFromFirestore(firestoreId);
    }
    if (encodedIdCollections.contains(collection)) {
      return decodeDocumentId(firestoreId) ?? firestoreId;
    }
    return firestoreId;
  }

  Map<String, dynamic> _normalizeRemoteDocument(
    String collection,
    Map<String, dynamic> data,
  ) {
    final normalized = Map<String, dynamic>.from(data);
    if (collection == FirestoreCollections.journals &&
        normalized['id'] is String) {
      normalized['id'] = journalDocumentIdFromFirestore(
        normalized['id'] as String,
      );
    }
    if (collection == FirestoreCollections.todoLists &&
        normalized['id'] is String) {
      normalized['id'] = todoListDocumentIdFromFirestore(
        normalized['id'] as String,
      );
    }
    if (collection == FirestoreCollections.journalEntries &&
        normalized['journalId'] is String) {
      normalized['journalId'] = journalReferenceIdFromFirestore(
        normalized['journalId'] as String,
      );
    }
    if (collection == FirestoreCollections.todoTasks &&
        normalized['listId'] is String) {
      normalized['listId'] = todoListDocumentIdFromFirestore(
        normalized['listId'] as String,
      );
    }
    return normalized;
  }

  Future<Map<String, TodoTask>> _loadTaskIndex() async {
    final index = <String, TodoTask>{};
    final lists = await _todoRepository.listLists(includeDeleted: true);
    for (final list in lists) {
      final tasks = await _todoRepository.listTasks(
        list.id,
        includeDeleted: true,
        topLevelOnly: false,
      );
      for (final task in tasks) {
        index[task.id] = task;
      }
    }
    return index;
  }

  void pushJournal(Journal journal) {
    cancelDocument(FirestoreCollections.journals, journal.id);
    unawaited(
      _runRemoteSave(
        FirestoreCollections.journals,
        journal.id,
        () => _uploadJournalNow(journal),
      ),
    );
  }

  void pushLeetCodeProblem(LeetCodeProblem problem) {
    cancelDocument(FirestoreCollections.leetcodeProblems, problem.id);
    unawaited(
      _runRemoteSave(
        FirestoreCollections.leetcodeProblems,
        problem.id,
        () => _uploadLeetCodeProblemNow(problem),
      ),
    );
  }

  void pushTodoTaskCompletion(TodoTaskCompletion completion) {
    cancelDocument(FirestoreCollections.todoTaskCompletions, completion.id);
    unawaited(
      _runRemoteSave(
        FirestoreCollections.todoTaskCompletions,
        completion.id,
        () => _uploadTodoTaskCompletionNow(completion),
      ),
    );
  }

  void pushLeetCodeReviewLog(LeetCodeReviewLog log) {
    cancelDocument(FirestoreCollections.leetcodeReviewLog, log.id);
    unawaited(
      _runRemoteSave(
        FirestoreCollections.leetcodeReviewLog,
        log.id,
        () => _uploadLeetCodeReviewLogNow(log),
      ),
    );
  }

  void pushLeetCodeCheatTab(LeetCodeCheatTab tab) {
    cancelDocument(FirestoreCollections.leetcodeCheatTabs, tab.id);
    unawaited(
      _runRemoteSave(
        FirestoreCollections.leetcodeCheatTabs,
        tab.id,
        () => _uploadRecordNow(
          collection: FirestoreCollections.leetcodeCheatTabs,
          localId: tab.id,
          payload: leetCodeCheatTabToFirestore(tab),
        ),
      ),
    );
  }

  void pushLeetCodeCheatSection(LeetCodeCheatSection section) {
    cancelDocument(FirestoreCollections.leetcodeCheatSections, section.id);
    unawaited(
      _runRemoteSave(
        FirestoreCollections.leetcodeCheatSections,
        section.id,
        () => _uploadRecordNow(
          collection: FirestoreCollections.leetcodeCheatSections,
          localId: section.id,
          payload: leetCodeCheatSectionToFirestore(section),
        ),
      ),
    );
  }

  /// Batched counterpart to [pushLeetCodeCheatSection]: a renormalized
  /// reorder, and the cascade that goes with deleting the tab they sit in.
  Future<void> pushLeetCodeCheatSectionsBatch(
    List<LeetCodeCheatSection> sections,
  ) async {
    if (sections.isEmpty) return;
    for (final section in sections) {
      cancelDocument(FirestoreCollections.leetcodeCheatSections, section.id);
    }
    final payloads = {
      for (final section in sections)
        section.id: leetCodeCheatSectionToFirestore(section),
    };
    for (final entry in payloads.entries) {
      _markSelfEcho(
        FirestoreCollections.leetcodeCheatSections,
        entry.key,
        entry.value,
      );
    }
    await _runRemoteBatchSave(
      FirestoreCollections.leetcodeCheatSections,
      payloads,
    );
  }

  void pushLeetCodeCheatEntry(LeetCodeCheatEntry entry) {
    cancelDocument(FirestoreCollections.leetcodeCheatEntries, entry.id);
    unawaited(
      _runRemoteSave(
        FirestoreCollections.leetcodeCheatEntries,
        entry.id,
        () => _uploadRecordNow(
          collection: FirestoreCollections.leetcodeCheatEntries,
          localId: entry.id,
          payload: leetCodeCheatEntryToFirestore(entry),
        ),
      ),
    );
  }

  /// Batched counterpart to [pushLeetCodeCheatEntry].
  Future<void> pushLeetCodeCheatEntriesBatch(
    List<LeetCodeCheatEntry> entries,
  ) async {
    if (entries.isEmpty) return;
    for (final entry in entries) {
      cancelDocument(FirestoreCollections.leetcodeCheatEntries, entry.id);
    }
    final payloads = {
      for (final entry in entries)
        entry.id: leetCodeCheatEntryToFirestore(entry),
    };
    for (final entry in payloads.entries) {
      _markSelfEcho(
        FirestoreCollections.leetcodeCheatEntries,
        entry.key,
        entry.value,
      );
    }
    await _runRemoteBatchSave(
      FirestoreCollections.leetcodeCheatEntries,
      payloads,
    );
  }

  void pushCustomQuote(CustomQuote quote) {
    cancelDocument(FirestoreCollections.customQuotes, quote.id);
    unawaited(
      _runRemoteSave(
        FirestoreCollections.customQuotes,
        quote.id,
        () => _uploadCustomQuoteNow(quote),
      ),
    );
  }

  void pushMediaAsset(MediaAsset asset) {
    cancelDocument(FirestoreCollections.mediaAssets, asset.id);
    unawaited(
      _runRemoteSave(
        FirestoreCollections.mediaAssets,
        asset.id,
        () => _uploadRecordNow(
          collection: FirestoreCollections.mediaAssets,
          localId: asset.id,
          payload: mediaAssetToFirestore(asset),
        ),
      ),
    );
  }

  void pushMediaReference(MediaReference reference) {
    cancelDocument(FirestoreCollections.mediaReferences, reference.id);
    unawaited(
      _runRemoteSave(
        FirestoreCollections.mediaReferences,
        reference.id,
        () => _uploadRecordNow(
          collection: FirestoreCollections.mediaReferences,
          localId: reference.id,
          payload: mediaReferenceToFirestore(reference),
        ),
      ),
    );
  }

  void pushStudyFolder(StudyFolder folder) {
    cancelDocument(FirestoreCollections.studyFolders, folder.id);
    unawaited(
      _runRemoteSave(
        FirestoreCollections.studyFolders,
        folder.id,
        () => _uploadStudyFolderNow(folder),
      ),
    );
  }

  void pushStudyDeck(StudyDeck deck) {
    cancelDocument(FirestoreCollections.studyDecks, deck.id);
    unawaited(
      _runRemoteSave(
        FirestoreCollections.studyDecks,
        deck.id,
        () => _uploadStudyDeckNow(deck),
      ),
    );
  }

  void pushStudyCard(StudyCard card) {
    cancelDocument(FirestoreCollections.studyCards, card.id);
    unawaited(
      _runRemoteSave(
        FirestoreCollections.studyCards,
        card.id,
        () => _uploadStudyCardNow(card),
      ),
    );
  }

  void pushStudyDeckLink(StudyDeckLink link) {
    cancelDocument(FirestoreCollections.studyDeckLinks, link.id);
    unawaited(
      _runRemoteSave(
        FirestoreCollections.studyDeckLinks,
        link.id,
        () => _uploadRecordNow(
          collection: FirestoreCollections.studyDeckLinks,
          localId: link.id,
          payload: studyDeckLinkToFirestore(link),
        ),
      ),
    );
  }

  /// Batched counterpart to [pushStudyCard] for a set of cards that only
  /// need a plain snapshot upload (e.g. after a multi-select move) — see
  /// [pushTodoTasksBatch] for why batching matters for cascading writes.
  Future<void> pushStudyCardsBatch(List<StudyCard> cards) async {
    if (cards.isEmpty) return;
    for (final card in cards) {
      cancelDocument(FirestoreCollections.studyCards, card.id);
    }
    final payloads = {
      for (final card in cards) card.id: studyCardToFirestore(card),
    };
    for (final entry in payloads.entries) {
      _markSelfEcho(FirestoreCollections.studyCards, entry.key, entry.value);
    }
    await _runRemoteBatchSave(FirestoreCollections.studyCards, payloads);
  }

  void pushExercise(Exercise exercise) {
    cancelDocument(FirestoreCollections.exercises, exercise.id);
    unawaited(
      _runRemoteSave(
        FirestoreCollections.exercises,
        exercise.id,
        () => _uploadExerciseNow(exercise),
      ),
    );
  }

  void pushWorkoutPlan(WorkoutPlan plan) {
    cancelDocument(FirestoreCollections.workoutPlans, plan.id);
    unawaited(
      _runRemoteSave(
        FirestoreCollections.workoutPlans,
        plan.id,
        () => _uploadWorkoutPlanNow(plan),
      ),
    );
  }

  void pushWorkoutPlanEntry(WorkoutPlanEntry entry) {
    cancelDocument(FirestoreCollections.workoutPlanEntries, entry.id);
    unawaited(
      _runRemoteSave(
        FirestoreCollections.workoutPlanEntries,
        entry.id,
        () => _uploadWorkoutPlanEntryNow(entry),
      ),
    );
  }

  void pushWorkoutSession(WorkoutSession session) {
    cancelDocument(FirestoreCollections.workoutSessions, session.id);
    unawaited(
      _runRemoteSave(
        FirestoreCollections.workoutSessions,
        session.id,
        () => _uploadWorkoutSessionNow(session),
      ),
    );
  }

  void pushWorkoutSetLog(WorkoutSetLog log) {
    cancelDocument(FirestoreCollections.workoutSetLogs, log.id);
    unawaited(
      _runRemoteSave(
        FirestoreCollections.workoutSetLogs,
        log.id,
        () => _uploadWorkoutSetLogNow(log),
      ),
    );
  }

  /// Batched counterpart to [pushWorkoutSetLog]. Materialising a session
  /// writes every set of every planned exercise at once — see
  /// [pushTodoTasksBatch] for why that must not become N round-trips.
  Future<void> pushWorkoutSetLogsBatch(List<WorkoutSetLog> logs) async {
    if (logs.isEmpty) return;
    for (final log in logs) {
      cancelDocument(FirestoreCollections.workoutSetLogs, log.id);
    }
    final payloads = {
      for (final log in logs) log.id: workoutSetLogToFirestore(log),
    };
    for (final entry in payloads.entries) {
      _markSelfEcho(
        FirestoreCollections.workoutSetLogs,
        entry.key,
        entry.value,
      );
    }
    await _runRemoteBatchSave(FirestoreCollections.workoutSetLogs, payloads);
  }

  void pushJobApplication(JobApplication application) {
    cancelDocument(FirestoreCollections.jobApplications, application.id);
    unawaited(
      _runRemoteSave(
        FirestoreCollections.jobApplications,
        application.id,
        () => _uploadRecordNow(
          collection: FirestoreCollections.jobApplications,
          localId: application.id,
          payload: jobApplicationToFirestore(application),
        ),
      ),
    );
  }

  /// Batched counterpart to [pushJobApplication], for the operations that
  /// rewrite many applications at once — deleting a season un-archives
  /// everything filed under it.
  Future<void> pushJobApplicationsBatch(
    List<JobApplication> applications,
  ) async {
    if (applications.isEmpty) return;
    for (final application in applications) {
      cancelDocument(FirestoreCollections.jobApplications, application.id);
    }
    final payloads = {
      for (final application in applications)
        application.id: jobApplicationToFirestore(application),
    };
    for (final entry in payloads.entries) {
      _markSelfEcho(
        FirestoreCollections.jobApplications,
        entry.key,
        entry.value,
      );
    }
    await _runRemoteBatchSave(FirestoreCollections.jobApplications, payloads);
  }

  void pushJobStatusEvent(JobStatusEvent event) {
    cancelDocument(FirestoreCollections.jobStatusEvents, event.id);
    unawaited(
      _runRemoteSave(
        FirestoreCollections.jobStatusEvents,
        event.id,
        () => _uploadRecordNow(
          collection: FirestoreCollections.jobStatusEvents,
          localId: event.id,
          payload: jobStatusEventToFirestore(event),
        ),
      ),
    );
  }

  /// Batched counterpart to [pushJobStatusEvent]. Deleting an application
  /// tombstones its whole timeline in one go.
  Future<void> pushJobStatusEventsBatch(List<JobStatusEvent> events) async {
    if (events.isEmpty) return;
    for (final event in events) {
      cancelDocument(FirestoreCollections.jobStatusEvents, event.id);
    }
    final payloads = {
      for (final event in events) event.id: jobStatusEventToFirestore(event),
    };
    for (final entry in payloads.entries) {
      _markSelfEcho(
        FirestoreCollections.jobStatusEvents,
        entry.key,
        entry.value,
      );
    }
    await _runRemoteBatchSave(FirestoreCollections.jobStatusEvents, payloads);
  }

  void pushJobStage(JobStage stage) {
    cancelDocument(FirestoreCollections.jobStages, stage.id);
    unawaited(
      _runRemoteSave(
        FirestoreCollections.jobStages,
        stage.id,
        () => _uploadRecordNow(
          collection: FirestoreCollections.jobStages,
          localId: stage.id,
          payload: jobStageToFirestore(stage),
        ),
      ),
    );
  }

  /// Batched counterpart to [pushJobStage]: one drag in the stage list
  /// renumbers every stage it moved past.
  Future<void> pushJobStagesBatch(List<JobStage> stages) async {
    if (stages.isEmpty) return;
    for (final stage in stages) {
      cancelDocument(FirestoreCollections.jobStages, stage.id);
    }
    final payloads = {
      for (final stage in stages) stage.id: jobStageToFirestore(stage),
    };
    for (final entry in payloads.entries) {
      _markSelfEcho(FirestoreCollections.jobStages, entry.key, entry.value);
    }
    await _runRemoteBatchSave(FirestoreCollections.jobStages, payloads);
  }

  void pushRankingCategory(RankingCategory category) {
    cancelDocument(FirestoreCollections.rankingCategories, category.id);
    unawaited(
      _runRemoteSave(
        FirestoreCollections.rankingCategories,
        category.id,
        () => _uploadRecordNow(
          collection: FirestoreCollections.rankingCategories,
          localId: category.id,
          payload: rankingCategoryToFirestore(category),
        ),
      ),
    );
  }

  /// Batched counterpart to [pushRankingCategory]: one drag in the category
  /// strip renumbers every category it moved past.
  Future<void> pushRankingCategoriesBatch(
    List<RankingCategory> categories,
  ) async {
    if (categories.isEmpty) return;
    for (final category in categories) {
      cancelDocument(FirestoreCollections.rankingCategories, category.id);
    }
    final payloads = {
      for (final category in categories)
        category.id: rankingCategoryToFirestore(category),
    };
    for (final entry in payloads.entries) {
      _markSelfEcho(
        FirestoreCollections.rankingCategories,
        entry.key,
        entry.value,
      );
    }
    await _runRemoteBatchSave(FirestoreCollections.rankingCategories, payloads);
  }

  void pushRankingParent(RankingParent parent) {
    cancelDocument(FirestoreCollections.rankingParents, parent.id);
    unawaited(
      _runRemoteSave(
        FirestoreCollections.rankingParents,
        parent.id,
        () => _uploadRecordNow(
          collection: FirestoreCollections.rankingParents,
          localId: parent.id,
          payload: rankingParentToFirestore(parent),
        ),
      ),
    );
  }

  /// Batched counterpart to [pushRankingParent]. A queue drag renumbers a run
  /// of entries, and deleting a category tombstones every entry in it at once.
  Future<void> pushRankingParentsBatch(List<RankingParent> parents) async {
    if (parents.isEmpty) return;
    for (final parent in parents) {
      cancelDocument(FirestoreCollections.rankingParents, parent.id);
    }
    final payloads = {
      for (final parent in parents) parent.id: rankingParentToFirestore(parent),
    };
    for (final entry in payloads.entries) {
      _markSelfEcho(
        FirestoreCollections.rankingParents,
        entry.key,
        entry.value,
      );
    }
    await _runRemoteBatchSave(FirestoreCollections.rankingParents, payloads);
  }

  void pushRankingChild(RankingChild child) {
    cancelDocument(FirestoreCollections.rankingChildren, child.id);
    unawaited(
      _runRemoteSave(
        FirestoreCollections.rankingChildren,
        child.id,
        () => _uploadRecordNow(
          collection: FirestoreCollections.rankingChildren,
          localId: child.id,
          payload: rankingChildToFirestore(child),
        ),
      ),
    );
  }

  /// Batched counterpart to [pushRankingChild]: a child reorder, and the
  /// cascade that goes with deleting the parent they hang off.
  Future<void> pushRankingChildrenBatch(List<RankingChild> children) async {
    if (children.isEmpty) return;
    for (final child in children) {
      cancelDocument(FirestoreCollections.rankingChildren, child.id);
    }
    final payloads = {
      for (final child in children) child.id: rankingChildToFirestore(child),
    };
    for (final entry in payloads.entries) {
      _markSelfEcho(
        FirestoreCollections.rankingChildren,
        entry.key,
        entry.value,
      );
    }
    await _runRemoteBatchSave(FirestoreCollections.rankingChildren, payloads);
  }

  void pushJobCompany(JobCompany company) {
    cancelDocument(FirestoreCollections.jobCompanies, company.id);
    unawaited(
      _runRemoteSave(
        FirestoreCollections.jobCompanies,
        company.id,
        () => _uploadRecordNow(
          collection: FirestoreCollections.jobCompanies,
          localId: company.id,
          payload: jobCompanyToFirestore(company),
        ),
      ),
    );
  }

  /// Batched counterpart to [pushJobCompany]: deleting a category clears it
  /// off every company that was filed under it, and the seed list is written
  /// in one go on first run.
  Future<void> pushJobCompaniesBatch(List<JobCompany> companies) async {
    if (companies.isEmpty) return;
    for (final company in companies) {
      cancelDocument(FirestoreCollections.jobCompanies, company.id);
    }
    final payloads = {
      for (final company in companies)
        company.id: jobCompanyToFirestore(company),
    };
    for (final entry in payloads.entries) {
      _markSelfEcho(FirestoreCollections.jobCompanies, entry.key, entry.value);
    }
    await _runRemoteBatchSave(FirestoreCollections.jobCompanies, payloads);
  }

  void pushJobCategory(JobCategory category) {
    cancelDocument(FirestoreCollections.jobCategories, category.id);
    unawaited(
      _runRemoteSave(
        FirestoreCollections.jobCategories,
        category.id,
        () => _uploadRecordNow(
          collection: FirestoreCollections.jobCategories,
          localId: category.id,
          payload: jobCategoryToFirestore(category),
        ),
      ),
    );
  }

  void pushJobSeason(JobSeason season) {
    cancelDocument(FirestoreCollections.jobSeasons, season.id);
    unawaited(
      _runRemoteSave(
        FirestoreCollections.jobSeasons,
        season.id,
        () => _uploadRecordNow(
          collection: FirestoreCollections.jobSeasons,
          localId: season.id,
          payload: jobSeasonToFirestore(season),
        ),
      ),
    );
  }

  /// Batched counterpart to [pushJobSeason]: one drag in the season list
  /// renumbers every season it moved past.
  Future<void> pushJobSeasonsBatch(List<JobSeason> seasons) async {
    if (seasons.isEmpty) return;
    for (final season in seasons) {
      cancelDocument(FirestoreCollections.jobSeasons, season.id);
    }
    final payloads = {
      for (final season in seasons) season.id: jobSeasonToFirestore(season),
    };
    for (final entry in payloads.entries) {
      _markSelfEcho(FirestoreCollections.jobSeasons, entry.key, entry.value);
    }
    await _runRemoteBatchSave(FirestoreCollections.jobSeasons, payloads);
  }

  void pushStudyReviewLog(StudyReviewLog log) {
    cancelDocument(FirestoreCollections.studyReviewLog, log.id);
    unawaited(
      _runRemoteSave(
        FirestoreCollections.studyReviewLog,
        log.id,
        () => _uploadStudyReviewLogNow(log),
      ),
    );
  }

  void pushJournalEntry(JournalEntry entry) {
    _scheduleRemoteUpload(
      FirestoreCollections.journalEntries,
      entry.id,
      () => _uploadJournalEntryNow(entry),
    );
  }

  void pushJournalEntryNow(JournalEntry entry) {
    cancelDocument(FirestoreCollections.journalEntries, entry.id);
    unawaited(
      _runRemoteSave(
        FirestoreCollections.journalEntries,
        entry.id,
        () => _uploadJournalEntryNow(entry),
      ),
    );
  }

  void pushDreamEntry(DreamEntry entry) {
    _scheduleRemoteUpload(
      FirestoreCollections.dreamEntries,
      entry.id,
      () => _uploadDreamEntryNow(entry),
    );
  }

  void pushDreamEntryNow(DreamEntry entry) {
    cancelDocument(FirestoreCollections.dreamEntries, entry.id);
    unawaited(
      _runRemoteSave(
        FirestoreCollections.dreamEntries,
        entry.id,
        () => _uploadDreamEntryNow(entry),
      ),
    );
  }

  void pushTodoList(TodoListModel list) {
    cancelDocument(FirestoreCollections.todoLists, list.id);
    unawaited(
      _runRemoteSave(
        FirestoreCollections.todoLists,
        list.id,
        () => _uploadTodoListNow(list),
      ),
    );
  }

  /// Uploads [task] and hands the failure back to the caller.
  ///
  /// Deliberately *not* wrapped in [_runRemoteSave], unlike its siblings: this
  /// is the form the callers that can handle a failure use, and two of them
  /// need it to throw. [TodoWriteCoordinator.saveTask] runs it inside a
  /// [_runRemoteSave] of its own, which would otherwise record success for a
  /// write that failed and clear the outbox row standing for it; the To-Do
  /// page's cascade attaches its own `catchError` to re-queue the rows it was
  /// pushing. Call sites that cannot await it want
  /// [pushTodoTaskInBackground] instead.
  ///
  /// Not chained itself, so held here while [catchUpIfAway] pulls. Called from
  /// inside a [_runRemoteSave], it finds the catch-up already over: that save
  /// was held at the chain's entry.
  Future<void> pushTodoTaskNow(TodoTask task) async {
    if (_heldForCatchUp case final held?) await held;
    cancelDocument(FirestoreCollections.todoTasks, task.id);
    return _uploadTodoTaskNow(task);
  }

  /// [pushTodoTaskNow] for the call sites that fire and forget.
  ///
  /// Dropping the future from [pushTodoTaskNow] loses the failure twice over:
  /// it escapes to the zone as an unhandled error, and — worse — the task is
  /// never queued for a retry, so an edit made while sync is paused is simply
  /// never uploaded and nothing anywhere records that. Routing through
  /// [_runRemoteSave] puts it on the outbox like every other push.
  void pushTodoTaskInBackground(TodoTask task) {
    cancelDocument(FirestoreCollections.todoTasks, task.id);
    unawaited(
      _runRemoteSave(
        FirestoreCollections.todoTasks,
        task.id,
        () => _uploadTodoTaskNow(task),
      ),
    );
  }

  /// Batched counterpart to [pushTodoTaskNow] for a set of tasks that only
  /// need a plain snapshot upload — no pending char-ops (title/notes edits go
  /// through [pushTodoTaskNow] individually so their char-ops are preserved).
  /// Use this for sort-order-only cascades: uncompleting one task in a large
  /// list can shift every row below it, and pushing each shifted row as its
  /// own immediate Firestore write floods the UI isolate with dozens of
  /// concurrent round-trips right as the local save lands.
  Future<void> pushTodoTasksBatch(List<TodoTask> tasks) async {
    if (tasks.isEmpty) return;
    for (final task in tasks) {
      cancelDocument(FirestoreCollections.todoTasks, task.id);
    }
    final payloads = {
      for (final task in tasks) task.id: todoTaskToFirestore(task),
    };
    for (final entry in payloads.entries) {
      _markSelfEcho(FirestoreCollections.todoTasks, entry.key, entry.value);
    }
    // Keeps its operation-log entry, unlike the other batch pushes: todo tasks
    // carry collaborative notes, and a mirror newer than the log would simply
    // be resolved away on the next pull.
    await _runRemoteBatchSave(
      FirestoreCollections.todoTasks,
      payloads,
      logOperation: true,
    );
  }

  void pushTodoTaskTitleDebounced(TodoTask task) {
    _scheduleRemoteUpload(
      FirestoreCollections.todoTasks,
      task.id,
      () => _uploadTodoTaskNow(task),
    );
  }

  Future<void> pushJournalById(String id) async {
    final journal = await _journalRepository.getJournal(id);
    if (journal == null) return;
    cancelDocument(FirestoreCollections.journals, journal.id);
    await _runRemoteSave(
      FirestoreCollections.journals,
      journal.id,
      () => _uploadJournalNow(journal),
    );
  }

  Future<TodoTask?> _findTodoTask(String taskId) {
    return _todoRepository.getTask(taskId);
  }

  /// Re-sends a document the outbox queued after an earlier upload failed.
  ///
  /// Only the collections that keep a character-operation log come through
  /// here — see [OutboxSyncWorker.pushDocument] for why they cannot simply be
  /// written back as a document mirror. Going through the ordinary upload path
  /// gets them an operation-log entry at the current sequence, so the log is
  /// never left describing an older text than the document beside it.
  ///
  /// Gaia messages come through here too, so their chunks go up before the
  /// message (see [_putGaiaMessageChunks]), which a batched mirror write
  /// can't order.
  ///
  /// A document that no longer exists locally is a no-op: the queued row has
  /// nothing left to stand for.
  ///
  /// Waits its turn among the document's own uploads: a save is on the outbox
  /// from before it starts ([_oweUploads]), so a drain meets ones still under
  /// way. One that landed in the meantime leaves nothing to send.
  Future<void> pushOutboxDocument(
    String collection,
    String documentId, {
    bool forceCrdtOverwrite = false,
  }) async {
    final behind = _remoteSaveChains.containsKey(
      documentKey(collection, documentId),
    );
    (Object, StackTrace)? failure;
    await _runInDocumentChains(collection, [documentId], () async {
      try {
        if (behind &&
            OutboxSyncWorker.isInitialized &&
            !await OutboxSyncWorker.instance.isQueued(
              collection: collection,
              documentId: documentId,
            )) {
          return;
        }
        await _resendDocument(
          collection,
          documentId,
          forceCrdtOverwrite: forceCrdtOverwrite,
        );
      } catch (error, stackTrace) {
        // Kept out of the chain, which must not fail, for the drain.
        failure = (error, stackTrace);
      }
    });
    if (failure case (final error, final stackTrace)?) {
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  /// Runs [body], whose [pushOutboxDocument]s find the operation logs of
  /// [documentIds] already fetched, all in one query: one query each took
  /// 1.7 s a document on a phone (BUG-782).
  Future<void> withOperationLogs(
    String collection,
    List<String> documentIds,
    Future<void> Function() body,
  ) async {
    // A document with a session doesn't read its log.
    final ids = [
      for (final id in documentIds)
        if (_charOpRegistry.session(collection, id) == null)
          _firestoreDocumentId(collection, id),
    ];
    final logs = <String, List<SyncOperation>>{};
    if (ids.isNotEmpty) {
      try {
        final fetched = await _syncRepository.listOperationsForDocuments(ids);
        for (final id in ids) {
          logs[id] = fetched[id] ?? const [];
        }
      } catch (error) {
        // Each document then asks for its own, and fails on its own.
        debugPrint('[sync] operation logs for $collection not read: $error');
      }
    }
    await runZoned(body, zoneValues: {_fetchedOperationLogKey: logs});
  }

  Future<void> _resendDocument(
    String collection,
    String documentId, {
    bool forceCrdtOverwrite = false,
  }) async {
    cancelDocument(collection, documentId);
    final savesSeen = localSaveCount(collection, documentId);
    switch (collection) {
      case FirestoreCollections.journalEntries:
        final entry = await _journalRepository.getEntry(documentId);
        if (entry == null) return;
        if (isErasedAt(entry.deletedAt)) {
          await _publishErasure(
            collection,
            documentId,
            journalEntryToFirestore(entry),
          );
          return;
        }
        if (forceCrdtOverwrite) {
          // A rewrite the Search popup could not publish when it was made —
          // see [forceOverwriteJournalEntryText]. Failures propagate so the
          // drain retries or parks the row it is already holding.
          await forceOverwriteJournalEntryText(
            entry,
            queueOnFailure: false,
            savesSeen: savesSeen,
          );
          return;
        }
        if (entry.deletedAt == null &&
            !await _recoverLostOperations(
              collection,
              documentId,
              text: entry.body,
              title: entry.title,
              payload: journalEntryToFirestore(entry),
            )) {
          return;
        }
        await _uploadJournalEntryNow(entry);
      case FirestoreCollections.dreamEntries:
        final entry = await _dreamRepository.getEntry(documentId);
        if (entry == null) return;
        if (isErasedAt(entry.deletedAt)) {
          await _publishErasure(
            collection,
            documentId,
            dreamEntryToFirestore(entry),
          );
          return;
        }
        if (forceCrdtOverwrite) {
          // A rewrite the Search popup's dream dialog could not publish when
          // it was made — see [forceOverwriteDreamEntryText].
          await forceOverwriteDreamEntryText(
            entry,
            queueOnFailure: false,
            savesSeen: savesSeen,
          );
          return;
        }
        if (entry.deletedAt == null &&
            !await _recoverLostOperations(
              collection,
              documentId,
              text: entry.body,
              title: entry.title,
              payload: dreamEntryToFirestore(entry),
            )) {
          return;
        }
        await _uploadDreamEntryNow(entry);
      case FirestoreCollections.todoTasks:
        final task = await _findTodoTask(documentId);
        if (task == null) return;
        if (isErasedAt(task.deletedAt)) {
          await _publishErasure(
            collection,
            documentId,
            todoTaskToFirestore(task),
          );
          return;
        }
        if (task.deletedAt == null &&
            !await _recoverLostOperations(
              collection,
              documentId,
              text: task.notes ?? '',
              title: task.title,
              payload: todoTaskToFirestore(task),
            )) {
          return;
        }
        await _uploadTodoTaskNow(task);
      case FirestoreCollections.gaiaMessages:
        final message = await _gaiaRepository.getMessage(documentId);
        if (message == null) return;
        final split = splitGaiaMessagePayload(gaiaMessageToFirestore(message));
        await _putGaiaMessageChunks(
          split.chunks,
          erased: [if (isErasedAt(message.deletedAt)) documentId],
        );
        _markSelfEcho(collection, documentId, split.document);
        await _settleEchoesAfter(
          collection,
          [documentId],
          () => _syncEngine.syncDocumentImmediately(
            collection: collection,
            documentId: documentId,
            payload: split.document,
            logOperation: false,
          ),
        );
    }
  }

  /// Re-derives the operations a queued document's text needs when the
  /// session that recorded them is gone — a restart, most often.
  ///
  /// A replay used to upload the row with whatever the session held, which
  /// after a restart is nothing: a snapshot newer than the log, and a log
  /// whose text wins the next pull on every device because a pull takes text
  /// from the log. Diffing the log's text to the row's puts the missing
  /// characters back in it.
  ///
  /// Returns false, having quarantined a conflict, when that diff would delete
  /// characters another device wrote. The row and the log have both moved
  /// since this device last uploaded, and deleting text the user never saw is
  /// not a choice to make silently; the conflict keeps both sides. Characters
  /// this device is known to have deleted don't count: the outbox kept those
  /// edits, and they are replayed first (BUG-788).
  ///
  /// Not run for a soft-deleted row: what goes back up then is the deletion,
  /// which another device's text in the log has no quarrel with. Quarantining
  /// it held the tombstone back while that device's live copy stayed in the
  /// cloud (BUG-245).
  Future<bool> _recoverLostOperations(
    String collection,
    String documentId, {
    required String text,
    required String title,
    required Map<String, dynamic> payload,
  }) async {
    if (_charOpRegistry.session(collection, documentId) != null) return true;
    final unsent = await OutboxSyncWorker.unsentEditsFor(
      collection: collection,
      documentId: documentId,
    );
    final ops = await _listRemoteCharOps(
      firestoreDocumentIdForLocal(collection, documentId),
    );
    if (_charOpRegistry.session(collection, documentId) != null) return true;
    if (ops.isEmpty) {
      _charOpRegistry.ensureSession(
        collection: collection,
        documentId: documentId,
        clientId: deviceId,
        initialText: text,
        markSeedsAsPending: true,
      );
      return true;
    }
    _loadSessionWithUnsent(
      collection,
      documentId,
      operations: ops,
      unsent: unsent,
      text: text,
    );
    final session = _charOpRegistry.session(collection, documentId)!;
    if (session.text == text) return true;
    if (session.opsReplacedBy(text).any((op) => op.clientId != deviceId)) {
      final logText = session.text;
      _charOpRegistry.removeSession(collection, documentId);
      final textField = FirestoreCollections.crdtTextField(collection);
      await _quarantineConflict(
        collection: collection,
        documentId: documentId,
        reason: SyncConflictReason.hardMetadataCollision,
        local: SyncConflictDetector.payloadJson(payload),
        remote: SyncConflictDetector.payloadJson({
          ...payload,
          textField: logText,
          '_remoteCharOps': [for (final op in ops) op.toJson()],
        }),
        localTitle: title,
        remoteTitle: title,
        localText: text,
        remoteText: logText,
      );
      return false;
    }
    _charOpRegistry.recordTextChange(
      collection: collection,
      documentId: documentId,
      clientId: deviceId,
      before: session.text,
      after: text,
    );
    return true;
  }

  /// Opens the document's session on its log, with the [unsent] edits an
  /// earlier run left on the outbox put back, for a document saved as [text].
  ///
  /// Left out where [text] would still delete another device's characters with
  /// them in: that device has written since, and the log is compared as it is.
  void _loadSessionWithUnsent(
    String collection,
    String documentId, {
    required List<CharacterOperation> operations,
    required List<CharacterOperation> unsent,
    required String text,
  }) {
    void load() => _charOpRegistry.loadSession(
      collection: collection,
      documentId: documentId,
      clientId: deviceId,
      operations: operations,
    );
    load();
    if (unsent.isEmpty) return;
    final session = _charOpRegistry.session(collection, documentId)!;
    if (session.text == text) return;
    session.replayUnsent(unsent);
    if (session.opsReplacedBy(text).any((op) => op.clientId != deviceId)) {
      load();
    }
  }

  void _scheduleRemoteUpload(
    String collection,
    String documentId,
    Future<void> Function() remoteSave,
  ) {
    final key = documentKey(collection, documentId);
    _activeDebouncers.remove(key)?.cancel();
    // Once per wait, not once per autosave: the row stays until the save runs.
    // Unless it keeps the edits themselves, which each save adds to.
    if (!_pendingRemoteSaves.containsKey(key) ||
        (_charOpRegistry
                .session(collection, documentId)
                ?.unsentEdits
                .isNotEmpty ??
            false)) {
      unawaited(_oweUploads(collection, [documentId]));
    }
    _pendingRemoteSaves[key] = remoteSave;
    _pendingRemoteSaveTargets[key] = (
      collection: collection,
      documentId: documentId,
    );
    _activeDebouncers[key] = Timer(_uploadDebounceDelay, () {
      final save = _pendingRemoteSaves.remove(key);
      _pendingRemoteSaveTargets.remove(key);
      _activeDebouncers.remove(key);
      if (save != null) {
        unawaited(_runRemoteSave(collection, documentId, save));
      }
    });
  }

  /// Runs an unawaited upload — debounced or immediate — making sure a
  /// failure lands somewhere.
  ///
  /// These uploads are deliberately not awaited by their callers, so without
  /// this an exception would escape to the zone as an unhandled error and the
  /// document would simply stay unsynced with nothing recording that it had
  /// tried. Transient failures go back on the outbox for a later attempt;
  /// permanent ones are parked so they stop consuming retries but remain
  /// visible.
  ///
  /// Uploads of one document run one at a time, in the order they were
  /// started. Run concurrently, two things went wrong under exactly the load
  /// the write gate exists for: a retry of an older snapshot could land after
  /// a newer one had, regressing the server copy to a lower version this
  /// device would never repair; and an older upload acknowledged late cleared
  /// the outbox row a newer, refused upload of the same document had just
  /// queued, so the newer edit was owed to nobody.
  Future<void> _runRemoteSave(
    String collection,
    String documentId,
    Future<void> Function() remoteSave,
  ) {
    final key = documentKey(collection, documentId);
    _waitingSaves.update(key, (count) => count + 1, ifAbsent: () => 1);
    final owed = _oweUploads(collection, [documentId]);
    return _runInDocumentChains(collection, [documentId], () async {
      await owed;
      final waiting = _waitingSaves[key]! - 1;
      if (waiting == 0) {
        _waitingSaves.remove(key);
      } else {
        _waitingSaves[key] = waiting;
      }
      await _runRemoteSaveNow(collection, documentId, remoteSave);
    });
  }

  /// How many [_runRemoteSave]s of each document have been asked for and not
  /// started.
  final Map<String, int> _waitingSaves = {};

  /// Puts documents about to upload on the outbox, so a save the app dies
  /// before finishing is sent by the next launch (BUG-783).
  ///
  /// Only the collections with an operation log need it. Their upload is two
  /// writes, the second issued once the server has the first: killed offline,
  /// the first is in Firestore's own saved queue and the second nowhere. The
  /// other collections' one write is in that queue as soon as it is made.
  Future<void> _oweUploads(
    String collection,
    Iterable<String> documentIds,
  ) async {
    if (!FirestoreCollections.crdtBacked.contains(collection)) return;
    try {
      await OutboxSyncWorker.recordOwedUploads(
        collection: collection,
        documentIds: documentIds,
        unsentEdits: {
          for (final id in documentIds)
            id: ?_charOpRegistry.session(collection, id)?.unsentEdits,
        },
      );
    } catch (error, stackTrace) {
      // The upload itself still goes ahead.
      ErrorLogger.instance.record(
        error,
        stackTrace,
        context: 'sync: queuing $collection before its upload',
      );
    }
  }

  /// Takes an uploaded document off the outbox, unless a later save of it is
  /// still to run: the row is owed for that one too.
  Future<void> _recordUploaded(String collection, String documentId) async {
    final key = documentKey(collection, documentId);
    if (_waitingSaves.containsKey(key) ||
        _pendingRemoteSaves.containsKey(key)) {
      return;
    }
    await OutboxSyncWorker.recordSuccess(
      collection: collection,
      documentId: documentId,
    );
  }

  /// Runs [upload] once every upload already started for any of [documentIds]
  /// has finished, and holds each of their chains until it has.
  ///
  /// Batches and single saves share the chains: a batch carrying an older copy
  /// of a document otherwise raced a newer single save of it, and whichever
  /// was acknowledged last won the server — or cleared the outbox row the
  /// other had queued. [upload] must not throw; every caller routes its own
  /// failure to the outbox.
  Future<void> _runInDocumentChains(
    String collection,
    Iterable<String> documentIds,
    Future<void> Function() upload,
  ) {
    // Held *before* joining the chains: a held upload sitting in a document's
    // chain would make the catch-up's own upload of that document wait for it,
    // and each would wait forever.
    if (_heldForCatchUp case final catchUp?) {
      return catchUp.then(
        (_) => _runInDocumentChains(collection, documentIds, upload),
      );
    }
    final keys = {
      for (final documentId in documentIds) documentKey(collection, documentId),
    };
    final previous = [for (final key in keys) ?_remoteSaveChains[key]];
    late final Future<void> next;
    next = (previous.isEmpty ? Future<void>.value() : Future.wait(previous))
        .then((_) => upload());
    for (final key in keys) {
      _remoteSaveChains[key] = next;
    }
    unawaited(
      next.whenComplete(() {
        for (final key in keys) {
          if (identical(_remoteSaveChains[key], next)) {
            _remoteSaveChains.remove(key);
          }
        }
      }),
    );
    return next;
  }

  Future<void> _runRemoteSaveNow(
    String collection,
    String documentId,
    Future<void> Function() remoteSave,
  ) async {
    try {
      await remoteSave();
      await _recordUploaded(collection, documentId);
    } catch (error, stackTrace) {
      debugPrint(
        '[sync] upload failed for $collection/$documentId: $error\n$stackTrace',
      );
      await OutboxSyncWorker.recordFailure(
        collection: collection,
        documentId: documentId,
        error: error,
      );
    }
  }

  /// [_runRemoteSave] for a batch: the rows are already written locally at a
  /// higher version, so a batch that failed without reaching the outbox would
  /// never be uploaded, and no later pull would repair the difference.
  Future<void> _runRemoteBatchSave(
    String collection,
    Map<String, Map<String, dynamic>> payloads, {
    bool logOperation = false,
  }) {
    // Settled inside, where the failure is caught: an upload in a document
    // chain must not throw, or the next one in the chain is skipped.
    final echoes = _unsettledEchoes(collection, payloads.keys);
    return _runInDocumentChains(
      collection,
      payloads.keys,
      () => _runRemoteBatchSaveNow(
        collection,
        payloads,
        logOperation: logOperation,
        echoes: echoes,
      ),
    );
  }

  Future<void> _runRemoteBatchSaveNow(
    String collection,
    Map<String, Map<String, dynamic>> payloads, {
    required bool logOperation,
    required List<_SelfEcho> echoes,
  }) async {
    await _oweUploads(collection, payloads.keys);
    try {
      await _syncEngine.syncDocumentsImmediately(
        collection: collection,
        payloadsByDocumentId: payloads,
        logOperation: logOperation,
      );
      _settleEchoes(echoes);
      for (final documentId in payloads.keys) {
        await _recordUploaded(collection, documentId);
      }
    } catch (error, stackTrace) {
      _settleEchoes(echoes, error: error);
      debugPrint(
        '[sync] batch upload failed for $collection '
        '(${payloads.length} documents): $error\n$stackTrace',
      );
      for (final documentId in payloads.keys) {
        await OutboxSyncWorker.recordFailure(
          collection: collection,
          documentId: documentId,
          error: error,
        );
      }
    }
  }

  /// Uploads one plain record — no collaborative text, so no operation-log
  /// entry and no CRDT resolution on the way back down. See
  /// [FirestoreCollections.snapshotOnly].
  ///
  /// [localId] and [firestoreId] differ only for the two legacy-id collections;
  /// the self-echo mark is keyed by the local id because that is what a pull
  /// resolves an incoming document to.
  Future<void> _uploadRecordNow({
    required String collection,
    required String localId,
    required Map<String, dynamic> payload,
    String? firestoreId,
  }) async {
    // Marked *before* the write, not after. `set()` resolves on server
    // acknowledgement, and the snapshot listener delivers that same
    // confirmation with no promise of coming second — so a mark written
    // afterwards can be too late for its own echo, and land in place to
    // swallow the next, genuine change instead. Exactly backwards from what
    // it is for.
    _markSelfEcho(collection, localId, payload);
    await _settleEchoesAfter(
      collection,
      [localId],
      () => _syncEngine.syncDocumentImmediately(
        collection: collection,
        documentId: firestoreId ?? localId,
        payload: payload,
        logOperation: false,
      ),
    );
  }

  /// Uploads a document whose text two devices can edit at once, carrying the
  /// character operations recorded since the last upload.
  ///
  /// The operations are handed back to the session if the write fails.
  /// [CharacterOpRegistry.takePendingOps] clears unconditionally, so without
  /// this an upload that threw — offline, rejected, oversized — dropped them
  /// for good: they remain in the session's reconstructed text, so no later
  /// keystroke re-emits them, and the paragraph typed offline never reaches
  /// `sync_operations` at all.
  Future<void> _uploadCrdtDocumentNow({
    required String collection,
    required String documentId,
    required Map<String, dynamic> payload,
    Future<Map<String, dynamic>?> Function()? rebuildPayload,
  }) async {
    // An erased row goes out through the one path that also clears its log.
    // Uploading it here would append this device's pending operations — the
    // text the erase exists to remove — to the log it is about to lose.
    if (isErasedPayload(payload)) {
      await _publishErasure(collection, documentId, payload);
      return;
    }
    // Typing done while the editor fetched the log becomes operations only
    // when the fetch lands; sent before then, the text went up without them.
    final preparing = _preparingSessions[documentKey(collection, documentId)];
    if (preparing != null) {
      await preparing.catchError((Object _) {});
      // [payload] was built before the wait; the operations taken below
      // include typing saved during it, so the text has to be as new.
      payload = await rebuildPayload?.call() ?? payload;
      if (isErasedPayload(payload)) {
        await _publishErasure(collection, documentId, payload);
        return;
      }
    }
    final charOps = _charOpRegistry.takePendingOps(collection, documentId);
    _markSelfEcho(collection, documentId, payload);
    try {
      await _settleEchoesAfter(
        collection,
        [documentId],
        () => _syncEngine.syncDocumentImmediately(
          collection: collection,
          documentId: documentId,
          payload: payload,
          charOps: charOps,
        ),
      );
    } catch (_) {
      _charOpRegistry.restorePendingOps(collection, documentId, charOps);
      rethrow;
    }
    _charOpRegistry.session(collection, documentId)?.confirmSentOps(charOps);
  }

  /// [entry] is uploaded as-is unless a version bump is actually asked for.
  ///
  /// `copyWith` has no way to preserve [JournalEntry.updatedAt] — it always
  /// stamps `now` — so calling it purely to leave the version alone used to
  /// publish a document whose `updatedAt` was the *upload* time rather than
  /// the *edit* time. That made the remote copy unconditionally newer than the
  /// row it came from, and since the autosave path uploads at an unchanged
  /// version, `remoteVersionWins` falls through to the `updatedAt` tie-break
  /// and resolved every later pull in the remote's favour — reverting offline
  /// edits made after the upload. The bump-requesting callers (conflict
  /// resolution, first publish) do want a fresh revision, so they still copy.
  Future<void> _uploadJournalEntryNow(
    JournalEntry entry, {
    bool bumpVersion = false,
  }) {
    Map<String, dynamic> toPayload(JournalEntry entry) =>
        journalEntryToFirestore(
          bumpVersion ? entry.copyWith(bumpVersion: true) : entry,
        );
    return _uploadCrdtDocumentNow(
      collection: FirestoreCollections.journalEntries,
      documentId: entry.id,
      payload: toPayload(entry),
      rebuildPayload: () async {
        final latest = await _journalRepository.getEntry(entry.id);
        return latest == null ? null : toPayload(latest);
      },
    );
  }

  /// [entry] is uploaded as-is unless a version bump is actually asked for —
  /// same hazard, and same reasoning, as [_uploadJournalEntryNow] above.
  Future<void> _uploadDreamEntryNow(
    DreamEntry entry, {
    bool bumpVersion = false,
  }) {
    Map<String, dynamic> toPayload(DreamEntry entry) => dreamEntryToFirestore(
      bumpVersion ? entry.copyWith(bumpVersion: true) : entry,
    );
    return _uploadCrdtDocumentNow(
      collection: FirestoreCollections.dreamEntries,
      documentId: entry.id,
      payload: toPayload(entry),
      rebuildPayload: () async {
        final latest = await _dreamRepository.getEntry(entry.id);
        return latest == null ? null : toPayload(latest);
      },
    );
  }

  Future<void> _uploadJournalNow(Journal journal) {
    return _uploadRecordNow(
      collection: FirestoreCollections.journals,
      localId: journal.id,
      firestoreId: journalDocumentIdForFirestore(journal.id),
      payload: journalToFirestore(journal),
    );
  }

  Future<void> _uploadLeetCodeProblemNow(LeetCodeProblem problem) {
    return _uploadRecordNow(
      collection: FirestoreCollections.leetcodeProblems,
      localId: problem.id,
      payload: leetCodeProblemToFirestore(problem),
    );
  }

  Future<void> _uploadTodoTaskCompletionNow(TodoTaskCompletion completion) {
    return _uploadRecordNow(
      collection: FirestoreCollections.todoTaskCompletions,
      localId: completion.id,
      payload: todoTaskCompletionToFirestore(completion),
    );
  }

  Future<void> _uploadLeetCodeReviewLogNow(LeetCodeReviewLog log) {
    return _uploadRecordNow(
      collection: FirestoreCollections.leetcodeReviewLog,
      localId: log.id,
      payload: leetCodeReviewLogToFirestore(log),
    );
  }

  Future<void> _uploadCustomQuoteNow(CustomQuote quote) {
    return _uploadRecordNow(
      collection: FirestoreCollections.customQuotes,
      localId: quote.id,
      payload: customQuoteToFirestore(quote),
    );
  }

  Future<void> _uploadStudyFolderNow(StudyFolder folder) {
    return _uploadRecordNow(
      collection: FirestoreCollections.studyFolders,
      localId: folder.id,
      payload: studyFolderToFirestore(folder),
    );
  }

  Future<void> _uploadStudyDeckNow(StudyDeck deck) {
    return _uploadRecordNow(
      collection: FirestoreCollections.studyDecks,
      localId: deck.id,
      payload: studyDeckToFirestore(deck),
    );
  }

  Future<void> _uploadStudyCardNow(StudyCard card) {
    return _uploadRecordNow(
      collection: FirestoreCollections.studyCards,
      localId: card.id,
      payload: studyCardToFirestore(card),
    );
  }

  Future<void> _uploadStudyReviewLogNow(StudyReviewLog log) {
    return _uploadRecordNow(
      collection: FirestoreCollections.studyReviewLog,
      localId: log.id,
      payload: studyReviewLogToFirestore(log),
    );
  }

  Future<void> _uploadExerciseNow(Exercise exercise) {
    return _uploadRecordNow(
      collection: FirestoreCollections.exercises,
      localId: exercise.id,
      payload: exerciseToFirestore(exercise),
    );
  }

  Future<void> _uploadWorkoutPlanNow(WorkoutPlan plan) {
    return _uploadRecordNow(
      collection: FirestoreCollections.workoutPlans,
      localId: plan.id,
      payload: workoutPlanToFirestore(plan),
    );
  }

  Future<void> _uploadWorkoutPlanEntryNow(WorkoutPlanEntry entry) {
    return _uploadRecordNow(
      collection: FirestoreCollections.workoutPlanEntries,
      localId: entry.id,
      payload: workoutPlanEntryToFirestore(entry),
    );
  }

  Future<void> _uploadWorkoutSessionNow(WorkoutSession session) {
    return _uploadRecordNow(
      collection: FirestoreCollections.workoutSessions,
      localId: session.id,
      payload: workoutSessionToFirestore(session),
    );
  }

  Future<void> _uploadWorkoutSetLogNow(WorkoutSetLog log) {
    return _uploadRecordNow(
      collection: FirestoreCollections.workoutSetLogs,
      localId: log.id,
      payload: workoutSetLogToFirestore(log),
    );
  }

  Future<void> _uploadTodoListNow(TodoListModel list) {
    return _uploadRecordNow(
      collection: FirestoreCollections.todoLists,
      localId: list.id,
      firestoreId: todoListDocumentIdForFirestore(list.id),
      payload: todoListToFirestore(list),
    );
  }

  Future<void> _uploadTodoTaskNow(TodoTask task, {bool bumpVersion = false}) {
    // As-is unless a bump is asked for, like [_uploadJournalEntryNow]:
    // `copyWith` stamps `updatedAt`, so the server copy looked newer than
    // the row at the same version and won tie-breaks against later local
    // edits that don't bump.
    Map<String, dynamic> toPayload(TodoTask task) => todoTaskToFirestore(
      bumpVersion ? task.copyWith(bumpVersion: true) : task,
    );
    return _uploadCrdtDocumentNow(
      collection: FirestoreCollections.todoTasks,
      documentId: task.id,
      payload: toPayload(task),
      rebuildPayload: () async {
        final latest = await _findTodoTask(task.id);
        return latest == null ? null : toPayload(latest);
      },
    );
  }

  void dispose() {
    for (final timer in _activeDebouncers.values) {
      timer.cancel();
    }
    _activeDebouncers.clear();
    // Queued, not dropped and not run. A save pending here has already reached
    // SQLite and is owed to the server; clearing it left nothing — no upload,
    // no outbox row — to say so. Running it here is no better: this service is
    // disposed because a dependency changed, most often the sync repository
    // itself as auth resolves, and the upload would go out through the one
    // being replaced — a signed-out no-op that reports success. The outbox
    // drains through whichever repository is current.
    for (final target in _pendingRemoteSaveTargets.values) {
      unawaited(
        OutboxSyncWorker.recordOwedUpload(
          collection: target.collection,
          documentId: target.documentId,
        ),
      );
    }
    _pendingRemoteSaves.clear();
    _pendingRemoteSaveTargets.clear();
    _localSaveChains.clear();
    _localSaveGenerations.clear();
    _activelyEditedDocuments.clear();
    _selfEchoes.clear();
    if (_ownsCharOpRegistry) _charOpRegistry.clear();
  }

  Future<List<CharacterOperation>> _listRemoteCharOps(String documentId) async {
    return _charMerger.mergeOperations(
      const [],
      await _listRemoteOperations(documentId),
    );
  }

  Future<List<SyncOperation>> _listRemoteOperations(String documentId) async {
    final fetched =
        Zone.current[_fetchedOperationLogKey]
            as Map<String, List<SyncOperation>>?;
    return fetched?.remove(documentId) ??
        await _syncRepository.listOperations(documentId);
  }

  /// Collapses a document's operation log into one baseline group.
  ///
  /// Nothing prunes the log otherwise: every save appends, and resolving a
  /// document reads all of it, so an entry edited over months accumulates
  /// operations — and read cost, memory and merge time with them — without
  /// bound. Compaction replaces the accumulated log with a single group
  /// holding the live characters and the resolved snapshot, discarding
  /// tombstones for characters nobody can see any more.
  ///
  /// Returns whether it actually compacted.
  Future<bool> compactOperationLog(
    String documentId, {
    required String collection,
    List<SyncOperation>? knownOperations,
  }) async {
    if (!_compactingDocuments.add(documentId)) return false;
    try {
      final ops =
          knownOperations ?? await _syncRepository.listOperations(documentId);
      if (ops.length < operationLogCompactionThreshold) return false;

      // Compaction is pure housekeeping, and it is expensive twice over: a
      // baseline group close to a megabyte, then a delete for every operation
      // it supersedes. Neither is worth generating while writes are already
      // queued unsent — and [_compactingDocuments] cannot stop it happening,
      // because that guard lives in memory and a restart empties it. An
      // afternoon of hot restarts against a stalled connection therefore ran
      // this once per launch, each time piling another baseline onto a queue
      // that had not moved since the last one. Standing down instead costs a
      // log that stays long for another session, which is what the threshold
      // is for. See [SyncRepository.hasUnsentWriteBacklog].
      if (_syncRepository.hasUnsentWriteBacklog) return false;

      // Rewriting the log drops tombstones, so a device that is mid-edit could
      // re-send a character this one believes deleted. Requiring every foreign
      // operation to be stale makes that practically impossible without
      // needing a distributed lock.
      final now = DateTime.now().toUtc();
      final foreignWriteIsRecent = ops.any(
        (op) =>
            op.deviceId != deviceId &&
            now.difference(op.timestamp) < _compactionForeignWriteCooloff,
      );
      if (foreignWriteIsRecent) return false;

      final resolvedJson = _charMerger.applyMergedPayload(
        ops,
        textField: FirestoreCollections.crdtTextField(collection),
      );
      if (resolvedJson.isEmpty) return false;
      final snapshot = jsonDecode(resolvedJson);
      if (snapshot is! Map<String, dynamic>) return false;

      final live = _charMerger
          .mergeOperations(const [], ops)
          .where((op) => !op.deleted)
          .toList();

      final supersededIds = [for (final op in ops) op.id];
      final sequence =
          ops.fold<int>(0, (highest, op) {
            return op.sequence > highest ? op.sequence : highest;
          }) +
          1;
      final baseId = '${deviceId}_${documentId}_compact_$sequence';
      final timestamp = DateTime.now().toUtc();
      // Always over [charOpEncodeIsolateThreshold] in practice — compaction
      // doesn't run below 200 operations — so this reliably lands on a
      // background isolate. It matters here more than anywhere: compaction is
      // kicked off by [prepareEditingSession], i.e. while an entry is opening.
      final encoded = await encodeCharOpPayloads(
        charOps: live,
        snapshot: snapshot,
        groupId: baseId,
        maxPayloadBytes: maxOperationPayloadBytes,
      );
      final baseline = [
        for (var i = 0; i < encoded.length; i++)
          SyncOperation(
            id: encoded.length == 1 ? baseId : '${baseId}_c$i',
            documentId: documentId,
            sequence: sequence,
            payload: encoded[i],
            deviceId: deviceId,
            timestamp: timestamp,
          ),
      ];

      // Baseline first, superseded operations second. Interrupted in between,
      // the log holds both — which resolves to exactly the same text, since
      // the baseline reuses the ids and fractional positions of the very
      // operations it replaces, so merging them is a union of equals. Deleting
      // first would open a window where the log is simply gone.
      await _syncRepository.appendOperationGroup(baseline);
      await _syncRepository.deleteOperations(documentId, supersededIds);
      return true;
    } finally {
      _compactingDocuments.remove(documentId);
    }
  }

  Future<void> _compactInBackground(
    String collection,
    String documentId,
    List<SyncOperation> ops,
  ) async {
    try {
      await compactOperationLog(
        documentId,
        collection: collection,
        knownOperations: ops,
      );
    } catch (error, stackTrace) {
      // Housekeeping must never take editing down with it.
      debugPrint(
        '[sync] op-log compaction failed for $documentId: $error\n$stackTrace',
      );
    }
  }

  /// Clears this device's quarantine of a broken operation log that another
  /// device has since resolved: the log now replays cleanly, and the copy
  /// pulled is newer than the one the conflict was recorded against. Kept, the
  /// conflict held the old text here at the cloud's version, and resolving it
  /// from its stale snapshot reverted the other device's resolution on every
  /// device, even with "Keep Remote" (BUG-276). Only a broken log: any other
  /// conflict stands for text of this device's own.
  Future<void> _clearConflictSettledElsewhere(
    String collection,
    String documentId,
    Map<String, dynamic> data,
  ) async {
    final repo = _syncConflictRepository;
    if (repo == null) return;
    final conflict = await repo.getConflict('${collection}_$documentId');
    if (conflict == null ||
        conflict.reason != SyncConflictReason.corruptedOpChain) {
      return;
    }
    final Map<String, dynamic> snapshot;
    try {
      snapshot = jsonDecode(conflict.remotePayloadJson) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    // The stored document as well as the log's copy: the log's metadata is
    // the last upload sent, which can trail the document that landed.
    final stored =
        Zone.current[_pulledDocumentKey] as Map<String, dynamic>? ?? data;
    final settled = parseVersion(snapshot);
    if (parseVersion(data) <= settled && parseVersion(stored) <= settled) {
      return;
    }
    await repo.deleteConflict(conflict.id);
  }

  Future<void> _quarantineConflict({
    required String collection,
    required String documentId,
    required SyncConflictReason? reason,
    required String? local,
    required String remote,
    required String? localTitle,
    required String? remoteTitle,
    required String? localText,
    required String? remoteText,
  }) async {
    final repo = _syncConflictRepository;
    if (repo == null) return;
    await repo.upsertConflict(
      SyncConflict(
        id: '${collection}_$documentId',
        collection: collection,
        documentId: documentId,
        reason: reason,
        localPayloadJson: local ?? '{}',
        remotePayloadJson: remote,
        localTitle: localTitle,
        remoteTitle: remoteTitle,
        localText: localText,
        remoteText: remoteText,
        detectedAt: DateTime.now().toUtc(),
      ),
    );
    onConflictStored?.call();
  }

  // -------------------------------------------------------------------------
  // Calendars, analytics, finance, the notification inbox, the bucket list,
  // tag colors, custom words and the settings document.
  //
  // Uploads here arrive through [SyncedWriteNotifier] instead of an explicit
  // push call at every edit site — see that class for why. All of it is
  // snapshot-only: no operation-log entry on the way up, and no CRDT
  // resolution on the way down (see [FirestoreCollections.snapshotOnly]).
  // -------------------------------------------------------------------------

  /// Uploads records a repository just wrote locally.
  ///
  /// Failures land on the outbox exactly as the debounced per-entity uploads
  /// do, so a write lost to a dropped connection is still recorded somewhere.
  Future<void> pushRecords(String collection, List<Object> records) async {
    if (collection == FirestoreCollections.settings) {
      if (records.last is DebouncedSettingsWrite) {
        pushSettingsDebounced();
      } else {
        // The settings pushed below are the newest write, so they already
        // carry whatever a waiting debounced upload would have sent.
        cancelDocument(
          FirestoreCollections.settings,
          FirestoreCollections.settingsDocumentId,
        );
      }
      final settings = records.whereType<AppSettings>().lastOrNull;
      if (settings != null) await pushSettings(settings);
      return;
    }
    if (collection == FirestoreCollections.pinnedNotes) {
      await _pushNotes(_pinnedNoteStore, records);
      return;
    }
    if (collection == FirestoreCollections.secureNotes) {
      await _pushNotes(_secureNoteStore, records);
      return;
    }
    if (collection == FirestoreCollections.secureVault) {
      final header = records.last;
      if (header is Map<String, dynamic>)
        await _pushRestoredVaultHeader(header);
      return;
    }

    final payloads = <String, Map<String, dynamic>>{};
    // Outbox rows are keyed by the *local* id throughout — that is what
    // `_runRemoteSave` queues, and what the drain needs to look the entity back
    // up in SQLite. Recording these by Firestore id instead left the encoded-id
    // collections (tag colors, custom words, dismissed notifications) with rows
    // that could never be matched, and so never cleared.
    final localIds = <String>[];
    final gaiaChunks = <String, Map<String, dynamic>>{};
    final erasedGaiaMessages = <String>[];
    for (final record in records) {
      final document = _recordDocument(collection, record);
      if (document == null) continue;
      var payload = document.payload;
      if (collection == FirestoreCollections.gaiaMessages) {
        final split = splitGaiaMessagePayload(payload);
        payload = split.document;
        gaiaChunks.addAll(split.chunks);
        if (isErasedPayload(payload)) erasedGaiaMessages.add(document.id);
      }
      payloads[_firestoreDocumentId(collection, document.id)] = payload;
      localIds.add(document.id);
      _markSelfEcho(collection, document.id, payload);
    }
    if (payloads.isEmpty) return;

    // Settled inside, as in [_runRemoteBatchSave].
    final echoes = _unsettledEchoes(collection, localIds);
    await _runInDocumentChains(
      collection,
      localIds,
      () => _pushRecordsNow(
        collection,
        payloads,
        localIds,
        echoes,
        before: gaiaChunks.isEmpty && erasedGaiaMessages.isEmpty
            ? null
            : () => _putGaiaMessageChunks(
                gaiaChunks,
                erased: erasedGaiaMessages,
              ),
      ),
    );
  }

  /// Writes Gaia message chunks ([splitGaiaMessagePayload]) ahead of their
  /// messages, so a device that pulls a message finds them. An erased
  /// message's chunks are deleted instead: the erase empties the message
  /// document, and the chunks would still hold its text.
  Future<void> _putGaiaMessageChunks(
    Map<String, Map<String, dynamic>> chunks, {
    Iterable<String> erased = const [],
  }) async {
    // One write each: a batch of ~800 KB chunks would pass Firestore's 10 MiB
    // request limit.
    for (final MapEntry(:key, :value) in chunks.entries) {
      await _syncRepository.upsertDocument(
        FirestoreCollections.gaiaMessageChunks,
        key,
        value,
      );
    }
    for (final id in erased) {
      final remote = await _syncRepository.getDocument(
        FirestoreCollections.gaiaMessages,
        id,
      );
      final count = remote == null ? 0 : gaiaMessagePartChunks(remote);
      for (var n = 0; n < count; n++) {
        await _syncRepository.deleteDocument(
          FirestoreCollections.gaiaMessageChunks,
          gaiaMessageChunkId(id, n),
        );
      }
    }
  }

  /// Puts a vault header a backup restored back on an account that has none.
  /// A header already there is never replaced: changing one is
  /// `SecureVaultService`'s, by transactions that check what they replace.
  Future<void> _pushRestoredVaultHeader(Map<String, dynamic> header) async {
    try {
      await _syncRepository.writeAfterReading(
        FirestoreCollections.secureVault,
        FirestoreCollections.secureVaultHeaderId,
        (remote) => remote == null ? header : null,
      );
    } catch (error) {
      // Not queued: the next restore, or the vault's own setup, tries again.
      debugPrint('[sync] restored vault header not uploaded: $error');
    }
  }

  /// Removes from the server what undoing a restore took back here (see
  /// `BackupCollection.unrestore`): a vault header the restore put on an
  /// account that had none, if the server's is still that vault.
  Future<void> dropRestoredRecords(
    String collection,
    List<Object> records,
  ) async {
    if (collection != FirestoreCollections.secureVault) return;
    for (final header in records.whereType<Map<String, dynamic>>()) {
      try {
        final remote = await _syncRepository.getDocument(
          FirestoreCollections.secureVault,
          FirestoreCollections.secureVaultHeaderId,
        );
        if (remote == null || remote['vaultId'] != header['vaultId']) continue;
        await _syncRepository.deleteDocument(
          FirestoreCollections.secureVault,
          FirestoreCollections.secureVaultHeaderId,
        );
      } catch (error) {
        // Not queued, as [_pushRestoredVaultHeader]: the next pull brings the
        // header back, and the vault with it.
        debugPrint('[sync] restored vault header not removed: $error');
      }
    }
  }

  late final _pinnedNoteStore = pinnedNoteSyncStore(_notificationRepository);
  late final _secureNoteStore = secureNoteSyncStore(
    _notificationRepository,
    serverHeader: () => _syncRepository.getDocument(
      FirestoreCollections.secureVault,
      FirestoreCollections.secureVaultHeaderId,
    ),
  );

  /// [pushRecords] for the note collections, whose uploads are checked
  /// against the server's copy rather than written blind — see [uploadNote].
  Future<void> _pushNotes<T extends SyncedNote>(
    NoteSyncStore<T> store,
    List<Object> records,
  ) async {
    // Signed out, nothing reaches a server, so nothing may count as synced;
    // the full push at sign-in checks these against the server's copies.
    if (_syncRepository is NoOpSyncRepository) return;
    final collection = store.collection;
    for (final note in records.whereType<T>()) {
      _markSelfEcho(collection, note.id, store.toFirestore(note));
      final echoes = _unsettledEchoes(collection, [note.id]);
      await _runInDocumentChains(collection, [note.id], () async {
        try {
          await uploadNote(
            store,
            note.id,
            (decide) => _syncRepository.writeAfterReading(
              collection,
              _firestoreDocumentId(collection, note.id),
              decide,
            ),
          );
          _settleEchoes(echoes);
          _syncActivity?.recordUpload(collection);
          await OutboxSyncWorker.recordSuccess(
            collection: collection,
            documentId: note.id,
          );
        } catch (error, stackTrace) {
          _settleEchoes(echoes, error: error);
          debugPrint(
            '[sync] upload failed for $collection ${note.id}: '
            '$error\n$stackTrace',
          );
          await OutboxSyncWorker.recordFailure(
            collection: collection,
            documentId: note.id,
            error: error,
          );
        }
      });
    }
  }

  Future<void> _pushRecordsNow(
    String collection,
    Map<String, Map<String, dynamic>> payloads,
    List<String> localIds,
    List<_SelfEcho> echoes, {
    Future<void> Function()? before,
  }) async {
    // Signed out, nothing reaches a server, so nothing may count as synced:
    // queued instead, for the same account's sign-in to upload and another
    // account's to count as unsynced. Gaia's companion writes here while the
    // main window is on the sign-in page, and a finished message is never
    // written again to make up for it (BUG-363).
    if (_syncRepository is NoOpSyncRepository) {
      _settleEchoes(echoes);
      for (final documentId in localIds) {
        await OutboxSyncWorker.recordOwedUpload(
          collection: collection,
          documentId: documentId,
        );
      }
      return;
    }
    try {
      await before?.call();
      await _syncEngine.syncDocumentsImmediately(
        collection: collection,
        payloadsByDocumentId: payloads,
        logOperation: false,
      );
      _settleEchoes(echoes);
      for (final documentId in localIds) {
        await OutboxSyncWorker.recordSuccess(
          collection: collection,
          documentId: documentId,
        );
      }
    } catch (error, stackTrace) {
      _settleEchoes(echoes, error: error);
      debugPrint(
        '[sync] upload failed for $collection '
        '${payloads.keys.toList()}: $error\n$stackTrace',
      );
      for (final documentId in localIds) {
        await OutboxSyncWorker.recordFailure(
          collection: collection,
          documentId: documentId,
          error: error,
        );
      }
    }
  }

  /// Uploads counter changes after a second without another tap on the same
  /// row, rather than once per tap: a burst of ten taps is ten writes to one
  /// document, and only the last of them needs to reach the server. Flushed
  /// with every other pending upload on teardown.
  void pushCounterAdjustments(List<Object> records) =>
      _pushDebounced(FirestoreCollections.counterAdjustments, records);

  /// [pushCounterAdjustments] for repeat counts on rankings.
  void pushRankingCounts(List<RankingCount> counts) =>
      _pushDebounced(FirestoreCollections.rankingCounts, counts);

  void _pushDebounced(String collection, List<Object> records) {
    for (final record in records) {
      final document = _recordDocument(collection, record);
      if (document == null) continue;
      _scheduleRemoteUpload(collection, document.id, () async {
        _markSelfEcho(collection, document.id, document.payload);
        await _settleEchoesAfter(
          collection,
          [document.id],
          () => _syncEngine.syncDocumentsImmediately(
            collection: collection,
            payloadsByDocumentId: {
              _firestoreDocumentId(collection, document.id): document.payload,
            },
            logOperation: false,
          ),
        );
      });
    }
  }

  /// Uploads rows the trash just restored or erased (`TRASH_HLD.md`).
  ///
  /// The collections with a character-operation log can't go out as a bare
  /// mirror write: a pull takes their text from the log, which still holds the
  /// tombstone. A restore goes through the collection's own upload, which
  /// writes a log entry, and an erase through [_publishErasure], which clears
  /// the log. Everything else is a plain record push.
  Future<void> pushTrashRecords(String collection, List<Object> records) async {
    if (!FirestoreCollections.crdtBacked.contains(collection)) {
      await pushRecords(collection, records);
      return;
    }
    for (final record in records) {
      final document = _recordDocument(collection, record);
      if (document == null) continue;
      if (isErasedPayload(document.payload)) {
        await _runRemoteSave(
          collection,
          document.id,
          () => _publishErasure(collection, document.id, document.payload),
        );
        continue;
      }
      switch (record) {
        case JournalEntry():
          pushJournalEntryNow(record);
        case DreamEntry():
          pushDreamEntryNow(record);
        case TodoTask():
          pushTodoTaskInBackground(record);
      }
    }
  }

  /// Publishes an erased row of a collection that keeps an operation log:
  /// clears the log, then uploads the emptied document on its own.
  ///
  /// A pull prefers the text the log resolves to over the document, so the
  /// wipe is what actually erases the text on the other devices; the document
  /// is written without a log entry so the empty log stays empty. This
  /// device's session and buffered text for the document go first, or the next
  /// upload would put their characters straight back.
  ///
  /// The wipe needs a reachable server and throws otherwise. The caller's
  /// outbox handling then retries, and the replay comes back here through
  /// [pushOutboxDocument].
  Future<void> _publishErasure(
    String collection,
    String documentId,
    Map<String, dynamic> payload,
  ) async {
    cancelDocument(collection, documentId);
    _charOpRegistry.removeSession(collection, documentId);
    _pendingTextMergeBuffer.clearDocument(collection, documentId);
    final firestoreId = _firestoreDocumentId(collection, documentId);
    await _syncRepository.deleteOperationsForDocument(firestoreId);
    _markSelfEcho(collection, documentId, payload);
    await _settleEchoesAfter(
      collection,
      [documentId],
      () => _syncEngine.syncDocumentImmediately(
        collection: collection,
        documentId: firestoreId,
        payload: payload,
        logOperation: false,
      ),
    );
  }

  /// Handles a pulled document on either side of an erase, for the
  /// collections that keep an operation log. Returns true when it did.
  ///
  /// An incoming erase is adopted as it stands: it already outranks any copy
  /// here, and an open editor's session and buffered text go with it rather
  /// than being run through conflict detection against text that no longer
  /// exists. A copy arriving for a row this device has already erased is not
  /// applied at all — [_repushWinningCopies] puts the erase back on the
  /// server instead.
  Future<bool> _applyErasure(
    String collection,
    String id,
    Map<String, dynamic> data, {
    required DateTime? localDeletedAt,
    required Future<void> Function() adopt,
  }) async {
    if (isErasedAt(localDeletedAt)) return true;
    if (!isErasedPayload(data)) return false;
    cancelDocument(collection, id);
    _charOpRegistry.removeSession(collection, id);
    _pendingTextMergeBuffer.clearDocument(collection, id);
    await adopt();
    return true;
  }

  /// Puts this device's copy back on the server where a pull brought a copy
  /// that lost to it.
  ///
  /// Firestore writes are unconditional, so the server keeps whichever upload
  /// landed last, not the later save: two devices saving one record close
  /// together, or one of them offline, left the cloud on the earlier save
  /// whenever its upload arrived second. The device holding the later copy
  /// kept it — the incoming one loses on version and `updatedAt` — but
  /// nothing corrected the cloud, so the devices disagreed for good and a
  /// device signing in later got the older copy (BUG-241). The same goes for a
  /// tombstone overwritten by a device that saved before it heard of the
  /// deletion, which a device without the row then brought back.
  ///
  /// Only a copy that outranks the server's *strictly* goes back up: on an
  /// exact tie the pull takes the remote copy (see [remoteUpdatedAtWins]), so
  /// re-sending ours as well would leave two devices trading copies forever.
  /// A tombstone also wins a tie with a live copy at its own version. Rows
  /// held in a quarantined conflict are left to the user's choice.
  ///
  /// Queued rather than uploaded here: the outbox already knows how to send
  /// any collection, and for the ones with an operation log its replay is the
  /// path that handles both a lost text and an erase.
  Future<void> _repushWinningCopies(
    String collection,
    Map<String, Map<String, dynamic>> pulled,
  ) async {
    if (pulled.isEmpty || !OutboxSyncWorker.isInitialized) return;
    try {
      final local = await OutboxSyncWorker.instance.localPayloadsFor(
        collection,
        pulled.keys.toSet(),
      );
      var queued = false;
      for (final entry in local.entries) {
        if (!_localCopyOutranks(entry.value, pulled[entry.key]!)) continue;
        // An editor's own save follows anyway, and its pull keeps the
        // editor's text over whatever arrives: two devices both editing
        // would otherwise send copies back and forth for as long as they type.
        // Not for a tombstone: saves into a deleted row are dropped, so no
        // save follows it.
        if (parseFirestoreDate(entry.value['deletedAt']) == null &&
            isDocumentEditing(collection, entry.key)) {
          continue;
        }
        final conflict = await _syncConflictRepository?.getConflict(
          '${collection}_${entry.key}',
        );
        if (conflict != null) continue;
        await OutboxSyncWorker.recordOwedUpload(
          collection: collection,
          documentId: entry.key,
        );
        queued = true;
      }
      if (queued) unawaited(OutboxSyncWorker.instance.startDraining());
    } catch (error, stackTrace) {
      // A pull has already applied everything it brought; failing it here
      // would only make it fetch the same documents again.
      debugPrint('[sync] winning-copy check for $collection failed: $error');
      ErrorLogger.instance.record(
        error,
        stackTrace,
        context: 'sync: winning-copy check after pulling $collection',
      );
    }
  }

  /// Whether [local] beats the server's [remote] copy of one record: the
  /// pull's own rule ([remoteVersionWins]: an erase, an unedited copy or a
  /// deletion meeting a live copy by version, then `updatedAt`, then the
  /// version), with an exact tie going to neither.
  static bool _localCopyOutranks(
    Map<String, dynamic> local,
    Map<String, dynamic> remote,
  ) {
    final localVersion = parseVersion(local);
    final remoteVersion = parseVersion(remote);
    if ((localVersion - remoteVersion).abs() >= kEraseVersionStep ~/ 2 ||
        (localVersion == 0) != (remoteVersion == 0)) {
      return localVersion > remoteVersion;
    }
    final localDeletedAt = parseFirestoreDate(local['deletedAt']);
    final remoteDeletedAt = parseFirestoreDate(remote['deletedAt']);
    // A deletion meeting a live copy: by version first.
    if ((localDeletedAt == null) != (remoteDeletedAt == null) &&
        localVersion != remoteVersion) {
      return localVersion > remoteVersion;
    }
    final localUpdated = parseFirestoreDate(local['updatedAt']);
    final remoteUpdated = parseFirestoreDate(remote['updatedAt']);
    if (localUpdated != null &&
        remoteUpdated != null &&
        !localUpdated.isAtSameMomentAs(remoteUpdated)) {
      return localUpdated.isAfter(remoteUpdated);
    }
    if (localVersion != remoteVersion) return localVersion > remoteVersion;
    // The pull just applied the remote copy wherever it won, so a tombstone
    // still differing from it at the same version and stamp is one it lost
    // to.
    return localDeletedAt != null &&
        (remoteDeletedAt == null ||
            !remoteDeletedAt.isAtSameMomentAs(localDeletedAt));
  }

  /// Uploads records a backup restore just wrote to SQLite.
  ///
  /// Identical to [pushRecords] for plain records. For the collections that
  /// keep a character-operation log, the restored text is written onto that
  /// log as an edit, as conflict resolution does with its chosen text: pulls
  /// prefer the CRDT-resolved payload, so a document whose log still described
  /// the text it replaced lost the restore on the next pull (SAVING.md §7).
  ///
  /// The log used to be wiped instead, and left empty. The next device to
  /// type then logged only its new characters, so every device that rebuilt
  /// the text from the log was left with just those (BUG-270); an editor open
  /// elsewhere never heard its text had been replaced and its next keystroke
  /// put the old text back (BUG-271); and typing that met the restore left
  /// the devices disagreeing for good (BUG-272). Written onto the log, the
  /// restore reaches every device as a remote edit does, open editors
  /// included, and merges with typing it meets.
  Future<void> pushRestoredRecords(
    String collection,
    List<Object> records,
  ) async {
    if (collection == FirestoreCollections.vaultBlobs) {
      await pushRecords(collection, records);
      await _refreshRestoredVaultBlobs(records);
      return;
    }
    if (!FirestoreCollections.crdtBacked.contains(collection)) {
      await pushRecords(collection, records);
      return;
    }
    final saves = <Future<void>>[];
    for (final record in records) {
      final document = _recordDocument(collection, record);
      if (document == null) continue;
      final payload = document.payload;
      // Deleted text is the log's on every device (BUG-245), so only the
      // deletion is written to it. Sent without a log entry, as it once was,
      // an Undo's deletion lost to the restored copy still in the log
      // (BUG-781).
      final deleted = payload['deletedAt'] != null;
      final target =
          payload[FirestoreCollections.crdtTextField(collection)] as String? ??
          '';
      // Remote text an open editor here had not taken in yet predates the
      // restore: merged in afterwards, it put the text the restore replaced
      // straight back.
      if (!deleted) {
        _pendingTextMergeBuffer
          ..clearDocument(collection, document.id)
          ..recordRemoteText(collection, document.id, target);
      }
      // Several at a time: one by one, each waiting on its own log fetch and
      // upload, a large restore held the restore barrier up for minutes. A
      // document's chain still keeps its own uploads in order.
      if (saves.length == _operationLogConcurrency) {
        await Future.wait(saves);
        saves.clear();
      }
      saves.add(
        _runRemoteSave(collection, document.id, () async {
          if (!deleted) {
            await _rebaseCharOpsOnLiveChain(
              collection: collection,
              documentId: document.id,
              target: target,
            );
          }
          await _uploadCrdtDocumentNow(
            collection: collection,
            documentId: document.id,
            payload: payload,
          );
        }),
      );
    }
    await Future.wait(saves);
  }

  /// Takes the server's word on whether restored blobs new to this device
  /// have their files in Storage, which the backup cannot give (see
  /// `buildBackupCollections`). Read straight from the server: a pull would
  /// skip these documents as the echo of the upload just made.
  Future<void> _refreshRestoredVaultBlobs(List<Object> records) async {
    for (final record in records) {
      if (record is! VaultBlob || !record.isOnlyElsewhere) continue;
      try {
        final data = await _syncRepository.getDocument(
          FirestoreCollections.vaultBlobs,
          _firestoreDocumentId(FirestoreCollections.vaultBlobs, record.id),
        );
        if (data != null) await _applyVaultBlob(record.id, data);
      } catch (error, stackTrace) {
        // The restore stands; the blob waits for a sync that says, as
        // before.
        ErrorLogger.instance.record(
          error,
          stackTrace,
          context: 'sync: cloud state of restored vault blob ${record.id}',
        );
      }
    }
  }

  /// The Firestore id and payload for one record, or null if [collection]
  /// isn't one of these or [record] isn't the type it implies.
  ({String id, Map<String, dynamic> payload})? _recordDocument(
    String collection,
    Object record,
  ) {
    switch (collection) {
      case FirestoreCollections.journals:
        if (record is! Journal) return null;
        return (id: record.id, payload: journalToFirestore(record));
      case FirestoreCollections.journalEntries:
        if (record is! JournalEntry) return null;
        return (id: record.id, payload: journalEntryToFirestore(record));
      case FirestoreCollections.dreamEntries:
        if (record is! DreamEntry) return null;
        return (id: record.id, payload: dreamEntryToFirestore(record));
      case FirestoreCollections.todoLists:
        if (record is! TodoListModel) return null;
        return (id: record.id, payload: todoListToFirestore(record));
      case FirestoreCollections.todoTasks:
        if (record is! TodoTask) return null;
        return (id: record.id, payload: todoTaskToFirestore(record));
      case FirestoreCollections.todoTaskCompletions:
        if (record is! TodoTaskCompletion) return null;
        return (id: record.id, payload: todoTaskCompletionToFirestore(record));
      case FirestoreCollections.leetcodeProblems:
        if (record is! LeetCodeProblem) return null;
        return (id: record.id, payload: leetCodeProblemToFirestore(record));
      case FirestoreCollections.leetcodeReviewLog:
        if (record is! LeetCodeReviewLog) return null;
        return (id: record.id, payload: leetCodeReviewLogToFirestore(record));
      case FirestoreCollections.leetcodeCheatTabs:
        if (record is! LeetCodeCheatTab) return null;
        return (id: record.id, payload: leetCodeCheatTabToFirestore(record));
      case FirestoreCollections.leetcodeCheatSections:
        if (record is! LeetCodeCheatSection) return null;
        return (
          id: record.id,
          payload: leetCodeCheatSectionToFirestore(record),
        );
      case FirestoreCollections.leetcodeCheatEntries:
        if (record is! LeetCodeCheatEntry) return null;
        return (id: record.id, payload: leetCodeCheatEntryToFirestore(record));
      case FirestoreCollections.studyFolders:
        if (record is! StudyFolder) return null;
        return (id: record.id, payload: studyFolderToFirestore(record));
      case FirestoreCollections.studyDecks:
        if (record is! StudyDeck) return null;
        return (id: record.id, payload: studyDeckToFirestore(record));
      case FirestoreCollections.studyCards:
        if (record is! StudyCard) return null;
        return (id: record.id, payload: studyCardToFirestore(record));
      case FirestoreCollections.studyReviewLog:
        if (record is! StudyReviewLog) return null;
        return (id: record.id, payload: studyReviewLogToFirestore(record));
      case FirestoreCollections.studyDeckLinks:
        if (record is! StudyDeckLink) return null;
        return (id: record.id, payload: studyDeckLinkToFirestore(record));
      case FirestoreCollections.exercises:
        if (record is! Exercise) return null;
        return (id: record.id, payload: exerciseToFirestore(record));
      case FirestoreCollections.workoutPlans:
        if (record is! WorkoutPlan) return null;
        return (id: record.id, payload: workoutPlanToFirestore(record));
      case FirestoreCollections.workoutPlanEntries:
        if (record is! WorkoutPlanEntry) return null;
        return (id: record.id, payload: workoutPlanEntryToFirestore(record));
      case FirestoreCollections.workoutSessions:
        if (record is! WorkoutSession) return null;
        return (id: record.id, payload: workoutSessionToFirestore(record));
      case FirestoreCollections.workoutSetLogs:
        if (record is! WorkoutSetLog) return null;
        return (id: record.id, payload: workoutSetLogToFirestore(record));
      case FirestoreCollections.jobApplications:
        if (record is! JobApplication) return null;
        return (id: record.id, payload: jobApplicationToFirestore(record));
      case FirestoreCollections.jobStatusEvents:
        if (record is! JobStatusEvent) return null;
        return (id: record.id, payload: jobStatusEventToFirestore(record));
      case FirestoreCollections.jobStages:
        if (record is! JobStage) return null;
        return (id: record.id, payload: jobStageToFirestore(record));
      case FirestoreCollections.jobCompanies:
        if (record is! JobCompany) return null;
        return (id: record.id, payload: jobCompanyToFirestore(record));
      case FirestoreCollections.jobCategories:
        if (record is! JobCategory) return null;
        return (id: record.id, payload: jobCategoryToFirestore(record));
      case FirestoreCollections.jobSeasons:
        if (record is! JobSeason) return null;
        return (id: record.id, payload: jobSeasonToFirestore(record));
      case FirestoreCollections.rankingCategories:
        if (record is! RankingCategory) return null;
        return (id: record.id, payload: rankingCategoryToFirestore(record));
      case FirestoreCollections.rankingParents:
        if (record is! RankingParent) return null;
        return (id: record.id, payload: rankingParentToFirestore(record));
      case FirestoreCollections.rankingChildren:
        if (record is! RankingChild) return null;
        return (id: record.id, payload: rankingChildToFirestore(record));
      case FirestoreCollections.rankingCounts:
        if (record is! RankingCount) return null;
        return (id: record.id, payload: rankingCountToFirestore(record));
      case FirestoreCollections.mediaAssets:
        if (record is! MediaAsset) return null;
        return (id: record.id, payload: mediaAssetToFirestore(record));
      case FirestoreCollections.mediaReferences:
        if (record is! MediaReference) return null;
        return (id: record.id, payload: mediaReferenceToFirestore(record));
      case FirestoreCollections.vaultBlobs:
        if (record is! VaultBlob) return null;
        return (id: record.id, payload: vaultBlobToFirestore(record));
      case FirestoreCollections.photoSeries:
        if (record is! PhotoSeries) return null;
        return (id: record.id, payload: photoSeriesToFirestore(record));
      case FirestoreCollections.photoSeriesAngles:
        if (record is! PhotoSeriesAngle) return null;
        return (id: record.id, payload: photoSeriesAngleToFirestore(record));
      case FirestoreCollections.photoCheckIns:
        if (record is! PhotoCheckIn) return null;
        return (id: record.id, payload: photoCheckInToFirestore(record));
      case FirestoreCollections.photoCheckInImages:
        if (record is! PhotoCheckInImage) return null;
        return (id: record.id, payload: photoCheckInImageToFirestore(record));
      case FirestoreCollections.gaiaChats:
        if (record is! GaiaChat) return null;
        return (id: record.id, payload: gaiaChatToFirestore(record));
      case FirestoreCollections.gaiaMessages:
        if (record is! GaiaMessage) return null;
        return (id: record.id, payload: gaiaMessageToFirestore(record));
      case FirestoreCollections.gaiaSettings:
        if (record is! GaiaSettings) return null;
        return (id: record.id, payload: gaiaSettingsToFirestore(record));
      case FirestoreCollections.gaiaDrafts:
        if (record is! GaiaDraft) return null;
        return (id: record.id, payload: gaiaDraftToFirestore(record));
      case FirestoreCollections.gaiaMemories:
        if (record is! GaiaMemory) return null;
        return (id: record.id, payload: gaiaMemoryToFirestore(record));
      case FirestoreCollections.gaiaQueue:
        if (record is! GaiaQueueItem) return null;
        return (id: record.id, payload: gaiaQueueItemToFirestore(record));
      case FirestoreCollections.gaiaBtw:
        if (record is! GaiaBtw) return null;
        return (id: record.id, payload: gaiaBtwToFirestore(record));
      case FirestoreCollections.gaiaProjects:
        if (record is! GaiaProject) return null;
        return (id: record.id, payload: gaiaProjectToFirestore(record));
      case FirestoreCollections.gaiaMemoryTopics:
        if (record is! GaiaMemoryTopic) return null;
        return (id: record.id, payload: gaiaMemoryTopicToFirestore(record));
      case FirestoreCollections.gaiaRoutines:
        if (record is! GaiaRoutine) return null;
        return (id: record.id, payload: gaiaRoutineToFirestore(record));
      case FirestoreCollections.gaiaRuns:
        if (record is! GaiaRoutineRun) return null;
        return (id: record.id, payload: gaiaRunToFirestore(record));
      case FirestoreCollections.customQuotes:
        if (record is! CustomQuote) return null;
        return (id: record.id, payload: customQuoteToFirestore(record));
      case FirestoreCollections.calendars:
        if (record is! Calendar) return null;
        return (id: record.id, payload: calendarToFirestore(record));
      case FirestoreCollections.calendarEvents:
        if (record is! CalendarEvent) return null;
        return (id: record.id, payload: calendarEventToFirestore(record));
      case FirestoreCollections.trackers:
        if (record is! StatisticTracker) return null;
        return (id: record.id, payload: trackerToFirestore(record));
      case FirestoreCollections.trackerValues:
        if (record is! TrackerValue) return null;
        return (id: record.id, payload: trackerValueToFirestore(record));
      case FirestoreCollections.counterAdjustments:
        if (record is! CounterAdjustment) return null;
        return (id: record.id, payload: counterAdjustmentToFirestore(record));
      case FirestoreCollections.transactions:
        if (record is! FinancialTransaction) return null;
        return (id: record.id, payload: transactionToFirestore(record));
      case FirestoreCollections.subscriptions:
        if (record is! Subscription) return null;
        return (id: record.id, payload: subscriptionToFirestore(record));
      case FirestoreCollections.budgets:
        if (record is! Budget) return null;
        return (id: record.id, payload: budgetToFirestore(record));
      case FirestoreCollections.financeCategories:
        if (record is! FinanceCategory) return null;
        return (id: record.id, payload: financeCategoryToFirestore(record));
      case FirestoreCollections.assets:
        if (record is! Asset) return null;
        return (id: record.id, payload: assetToFirestore(record));
      case FirestoreCollections.assetValuations:
        if (record is! AssetValuation) return null;
        return (id: record.id, payload: assetValuationToFirestore(record));
      case FirestoreCollections.savingsGoals:
        if (record is! SavingsGoal) return null;
        return (id: record.id, payload: savingsGoalToFirestore(record));
      case FirestoreCollections.goalAllocations:
        if (record is! GoalAllocation) return null;
        return (id: record.id, payload: goalAllocationToFirestore(record));
      case FirestoreCollections.contributionRooms:
        if (record is! ContributionRoom) return null;
        return (id: record.id, payload: contributionRoomToFirestore(record));
      case FirestoreCollections.assetRoomEvents:
        if (record is! AssetRoomEvent) return null;
        return (id: record.id, payload: assetRoomEventToFirestore(record));
      case FirestoreCollections.pinnedNotes:
        if (record is! PinnedNote) return null;
        return (id: record.id, payload: pinnedNoteToFirestore(record));
      case FirestoreCollections.secureNotes:
        if (record is! SecureNote) return null;
        return (id: record.id, payload: secureNoteToFirestore(record));
      case FirestoreCollections.dismissedNotifications:
        if (record is! DismissedNotification) return null;
        return (
          id: record.key,
          payload: dismissedNotificationToFirestore(record),
        );
      case FirestoreCollections.deviceRegistrations:
        if (record is! DeviceRegistration) return null;
        return (id: record.id, payload: deviceRegistrationToFirestore(record));
      case FirestoreCollections.scheduledReminderRules:
        if (record is! ScheduledReminderRule) return null;
        return (
          id: record.id,
          payload: scheduledReminderRuleToFirestore(record),
        );
      case FirestoreCollections.entityReminders:
        if (record is! EntityReminder) return null;
        return (id: record.id, payload: entityReminderToFirestore(record));
      case FirestoreCollections.reminderDeliveryStates:
        if (record is! ReminderDeliveryState) return null;
        return (
          id: record.id,
          payload: reminderDeliveryStateToFirestore(record),
        );
      case FirestoreCollections.reminderDeliveryLogs:
        if (record is! ReminderDeliveryLog) return null;
        return (id: record.id, payload: reminderDeliveryLogToFirestore(record));
      case FirestoreCollections.bucketListItems:
        if (record is! BucketListItem) return null;
        return (id: record.id, payload: bucketListItemToFirestore(record));
      case FirestoreCollections.tagColors:
        if (record is! TagColorRecord) return null;
        return (id: record.tag, payload: tagColorToFirestore(record));
      case FirestoreCollections.customWords:
        if (record is! CustomWord) return null;
        return (id: record.word, payload: customWordToFirestore(record));
      case FirestoreCollections.snippets:
        if (record is! SyncedListItem<Snippet>) return null;
        return (id: record.item.id, payload: snippetToFirestore(record));
      case FirestoreCollections.jobExperienceSnippets:
        if (record is! SyncedListItem<JobExperienceSnippet>) return null;
        return (
          id: record.item.id,
          payload: jobExperienceSnippetToFirestore(record),
        );
      case FirestoreCollections.flaggedWords:
        if (record is! FlaggedWord) return null;
        return (id: record.word, payload: flaggedWordToFirestore(record));
    }
    return null;
  }

  Future<bool> pullCalendars({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.calendars,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _calendarRepository.getCalendar(id);
        await _calendarRepository.upsertCalendar(
          mergeCalendarFromRemote(data, id, local: local),
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullCalendarEvents({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.calendarEvents,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _calendarRepository.getEvent(id);
        final merged = mergeCalendarEventFromRemote(data, id, local: local);
        await _calendarRepository.upsertEvent(
          merged,
          // A done mark this device holds that the cloud copy lacks, or holds
          // older, goes back up: uploads merge into the document key by key,
          // so another device's stale copy of a date can have overwritten it.
          recordLocalActivity: !mapEquals(
            merged.doneMarks,
            calendarDoneMarksFromFirestore(data),
          ),
        );
      },
    );
  }

  Future<bool> pullTrackers({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.trackers,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _trackerRepository.getTracker(id);
        await _trackerRepository.upsertTracker(
          mergeTrackerFromRemote(data, id, local: local),
          recordLocalActivity: false,
        );
      },
    );
  }

  /// Counter rows live outside `tracker_values`, so the weekly re-anchoring
  /// in [pullTrackerValues] never sees them: a weekly counter's changes stay
  /// on the days they were made.
  Future<bool> pullCounterAdjustments({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.counterAdjustments,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _trackerRepository.getAdjustment(id);
        await _trackerRepository.upsertAdjustment(
          mergeCounterAdjustmentFromRemote(data, id, local: local),
          recordLocalActivity: false,
        );
      },
    );
  }

  /// Also moves a weekly value the server still holds on a Sunday onto its
  /// Monday (see [kTrackerStorageWeekStartsMonday]) as it is applied, and
  /// uploads the move. Schema step 89 did this once, locally, and a migration
  /// cannot upload — so the server kept the Sunday copies, and a device
  /// restored from it got them back with nothing left to move them.
  Future<bool> pullTrackerValues({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) async {
    final applied = <TrackerValue>[];
    final changed = await _pullCollection(
      FirestoreCollections.trackerValues,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _trackerRepository.getValue(id);
        final merged = mergeTrackerValueFromRemote(data, id, local: local);
        await _trackerRepository.upsertValue(
          merged,
          recordLocalActivity: false,
        );
        applied.add(merged);
      },
    );
    // Only once the whole batch is in, so a Monday value arriving in the same
    // pull as its week's Sunday copy is seen before that copy is moved onto it.
    // Tombstones are skipped: a deleted value's period no longer matters, and
    // moving one would only re-upload it.
    final candidates = [
      for (final value in applied)
        if (value.deletedAt == null &&
            !isOnWeeklyTrackerMonday(value.periodStart))
          value,
    ];
    if (candidates.isEmpty) return changed;

    final weeklyTrackerIds = {
      for (final tracker in await _trackerRepository.listTrackers(
        includeDeleted: true,
      ))
        if (tracker.cadence == TrackerCadence.weekly) tracker.id,
    };
    // Each weekly tracker's live values, read once per pull rather than once
    // per value, and kept current as values move so two can't land on one
    // Monday.
    final valuesByTracker = <String, List<TrackerValue>>{};
    final reanchored = <TrackerValue>[];
    for (final value in candidates) {
      if (!weeklyTrackerIds.contains(value.trackerId)) continue;
      final siblings = valuesByTracker[value.trackerId] ??= [
        ...await _trackerRepository.listValues(value.trackerId),
      ];
      final moved = _reanchoredWeeklyValue(value, siblings);
      if (moved == null) continue;
      await _trackerRepository.upsertValue(moved, recordLocalActivity: false);
      siblings
        ..removeWhere((other) => other.id == moved.id)
        ..add(moved);
      reanchored.add(moved);
    }
    if (reanchored.isNotEmpty) {
      await pushRecords(FirestoreCollections.trackerValues, reanchored);
    }
    return changed;
  }

  /// [value] moved onto its Monday with a bumped version, so the move outranks
  /// the server's copy — or null when its Monday already holds another live
  /// value in [siblings], which moving it would duplicate on every device.
  TrackerValue? _reanchoredWeeklyValue(
    TrackerValue value,
    List<TrackerValue> siblings,
  ) {
    final anchored = weeklyTrackerStorageAnchor(value.periodStart);
    final weekTaken = siblings.any(
      (other) =>
          other.id != value.id && other.periodStart.isAtSameMomentAs(anchored),
    );
    if (weekTaken) return null;
    return TrackerValue(
      id: value.id,
      createdAt: value.createdAt,
      updatedAt: utcNow(),
      version: value.version + 1,
      deletedAt: value.deletedAt,
      trackerId: value.trackerId,
      periodStart: anchored,
      intValue: value.intValue,
      boolValue: value.boolValue,
      enumValue: value.enumValue,
    );
  }

  // The finance repository reads by list rather than by id, so each pull
  // indexes the local rows once up front instead of scanning the table per
  // document.
  Future<bool> pullTransactions({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) async {
    final local = {
      for (final record in await _financeRepository.listTransactions(
        includeDeleted: true,
      ))
        record.id: record,
    };
    return _pullCollection(
      FirestoreCollections.transactions,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        await _financeRepository.upsertTransaction(
          mergeTransactionFromRemote(data, id, local: local[id]),
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullSubscriptions({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) async {
    final local = {
      for (final record in await _financeRepository.listSubscriptions(
        includeDeleted: true,
      ))
        record.id: record,
    };
    return _pullCollection(
      FirestoreCollections.subscriptions,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        await _financeRepository.upsertSubscription(
          mergeSubscriptionFromRemote(data, id, local: local[id]),
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullBudgets({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) async {
    final local = {
      for (final record in await _financeRepository.listBudgets(
        includeDeleted: true,
      ))
        record.id: record,
    };
    return _pullCollection(
      FirestoreCollections.budgets,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        await _financeRepository.upsertBudget(
          mergeBudgetFromRemote(data, id, local: local[id]),
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullFinanceCategories({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) async {
    final local = {
      for (final record in await _financeRepository.listCategories(
        includeDeleted: true,
      ))
        record.id: record,
    };
    return _pullCollection(
      FirestoreCollections.financeCategories,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        await _financeRepository.upsertCategory(
          mergeFinanceCategoryFromRemote(data, id, local: local[id]),
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullAssets({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) async {
    final local = {
      for (final record in await _financeRepository.listAssets(
        includeDeleted: true,
      ))
        record.id: record,
    };
    return _pullCollection(
      FirestoreCollections.assets,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        await _financeRepository.upsertAsset(
          mergeAssetFromRemote(data, id, local: local[id]),
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullAssetValuations({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) async {
    final local = {
      for (final record in await _financeRepository.listAssetValuations(
        includeDeleted: true,
      ))
        record.id: record,
    };
    return _pullCollection(
      FirestoreCollections.assetValuations,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        await _financeRepository.upsertAssetValuation(
          mergeAssetValuationFromRemote(data, id, local: local[id]),
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullSavingsGoals({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) async {
    final local = {
      for (final record in await _financeRepository.listSavingsGoals(
        includeDeleted: true,
      ))
        record.id: record,
    };
    return _pullCollection(
      FirestoreCollections.savingsGoals,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        await _financeRepository.upsertSavingsGoal(
          mergeSavingsGoalFromRemote(data, id, local: local[id]),
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullGoalAllocations({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) async {
    final local = {
      for (final record in await _financeRepository.listGoalAllocations(
        includeDeleted: true,
      ))
        record.id: record,
    };
    return _pullCollection(
      FirestoreCollections.goalAllocations,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        await _financeRepository.upsertGoalAllocation(
          mergeGoalAllocationFromRemote(data, id, local: local[id]),
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullContributionRooms({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) async {
    final local = {
      for (final record in await _financeRepository.listContributionRooms(
        includeDeleted: true,
      ))
        record.id: record,
    };
    return _pullCollection(
      FirestoreCollections.contributionRooms,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        await _financeRepository.upsertContributionRoom(
          mergeContributionRoomFromRemote(data, id, local: local[id]),
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullAssetRoomEvents({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) async {
    final local = {
      for (final record in await _financeRepository.listAssetRoomEvents(
        includeDeleted: true,
      ))
        record.id: record,
    };
    return _pullCollection(
      FirestoreCollections.assetRoomEvents,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        await _financeRepository.upsertAssetRoomEvent(
          mergeAssetRoomEventFromRemote(data, id, local: local[id]),
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullPinnedNotes({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.pinnedNotes,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) =>
          applyRemoteNote(_pinnedNoteStore, id, data),
    );
  }

  Future<bool> pullSecureNotes({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) async {
    final changed = await _pullCollection(
      FirestoreCollections.secureNotes,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) =>
          applyRemoteNote(_secureNoteStore, id, data),
    );
    // A device that missed the reset may still have uploaded into the old
    // vault before it heard of it.
    final retired = await retireSecureNotes(_notificationRepository);
    return changed || retired > 0;
  }

  /// Takes the server's vault header when it is newer than this device's —
  /// see [adoptSecureVaultHeader].
  Future<bool> pullSecureVaultHeader() async {
    final remote = await _syncRepository.getDocument(
      FirestoreCollections.secureVault,
      FirestoreCollections.secureVaultHeaderId,
    );
    if (remote == null) return false;
    final adopted = await adoptSecureVaultHeader(
      _notificationRepository,
      remote,
    );
    // Photo Series' images go with the notes of a vault reset elsewhere.
    final retired = await retireVaultBlobs(
      _notificationRepository,
      _photoSeriesRepository,
    );
    return adopted || retired > 0;
  }

  Future<bool> pullDismissedNotifications({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.dismissedNotifications,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (key, data, {required fromCrdt}) async {
        final local = await _notificationRepository.getDismissal(key);
        await _notificationRepository.upsertDismissal(
          mergeDismissedNotificationFromRemote(data, key, local: local),
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullDeviceRegistrations({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.deviceRegistrations,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _reminderRepository.getDevice(id);
        await _reminderRepository.upsertDevice(
          mergeDeviceRegistrationFromRemote(data, id, local: local),
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullScheduledReminderRules({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.scheduledReminderRules,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _reminderRepository.getRule(id);
        await _reminderRepository.upsertRule(
          mergeScheduledReminderRuleFromRemote(data, id, local: local),
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullEntityReminders({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.entityReminders,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _reminderRepository.getEntityReminder(id);
        await _reminderRepository.upsertEntityReminder(
          mergeEntityReminderFromRemote(data, id, local: local),
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullReminderDeliveryStates({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.reminderDeliveryStates,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _reminderRepository.getDeliveryState(id);
        await _reminderRepository.upsertDeliveryState(
          mergeReminderDeliveryStateFromRemote(data, id, local: local),
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullReminderDeliveryLogs({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.reminderDeliveryLogs,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _reminderRepository.getLog(id);
        await _reminderRepository.upsertLog(
          mergeReminderDeliveryLogFromRemote(data, id, local: local),
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullBucketListItems({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.bucketListItems,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _bucketListRepository.getItem(id);
        await _bucketListRepository.upsertItem(
          mergeBucketListItemFromRemote(data, id, local: local),
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullTagColors({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.tagColors,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (tag, data, {required fromCrdt}) async {
        final local = await _settingsRepository.getTagColorRecord(tag);
        await _settingsRepository.upsertTagColor(
          mergeTagColorFromRemote(data, tag, local: local),
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullCustomWords({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.customWords,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (word, data, {required fromCrdt}) async {
        final local = await _settingsRepository.getCustomWordRecord(word);
        await _settingsRepository.upsertCustomWord(
          mergeCustomWordFromRemote(data, word, local: local),
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullSnippets({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.snippets,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _settingsRepository.getSnippetRecord(id);
        final merged = mergeSnippetFromRemote(data, id, local: local);
        if (merged == null || identical(merged, local)) return;
        await _settingsRepository.upsertSnippetRecord(
          merged,
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullJobExperienceSnippets({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.jobExperienceSnippets,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (id, data, {required fromCrdt}) async {
        final local = await _settingsRepository.getJobExperienceSnippetRecord(
          id,
        );
        final merged = mergeJobExperienceSnippetFromRemote(
          data,
          id,
          local: local,
        );
        if (merged == null || identical(merged, local)) return;
        await _settingsRepository.upsertJobExperienceSnippetRecord(
          merged,
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<bool> pullFlaggedWords({
    Set<String>? documentIds,
    Map<String, Map<String, dynamic>>? documentData,
  }) {
    return _pullCollection(
      FirestoreCollections.flaggedWords,
      onlyFirestoreDocumentIds: documentIds,
      documentData: documentData,
      resolveCrdt: false,
      apply: (word, data, {required fromCrdt}) async {
        final local = await _settingsRepository.getFlaggedWordRecord(word);
        await _settingsRepository.upsertFlaggedWord(
          mergeFlaggedWordFromRemote(data, word, local: local),
          recordLocalActivity: false,
        );
      },
    );
  }

  Future<void> pushSettings(AppSettings settings) async {
    try {
      // Merged into the existing `settings/app` document rather than
      // overwriting it, so the weather location living there survives.
      await _syncRepository.uploadSettings(settings);
      _syncActivity?.recordUpload(FirestoreCollections.settings);
      await OutboxSyncWorker.recordSuccess(
        collection: FirestoreCollections.settings,
        documentId: FirestoreCollections.settingsDocumentId,
      );
    } catch (error, stackTrace) {
      debugPrint('[sync] upload failed for settings: $error\n$stackTrace');
      ErrorLogger.instance.record(
        error,
        stackTrace,
        context: 'sync: settings upload',
      );
      await OutboxSyncWorker.recordFailure(
        collection: FirestoreCollections.settings,
        documentId: FirestoreCollections.settingsDocumentId,
        error: error,
      );
    }
  }

  /// [pushSettings] once the writes stop coming — a drag of inbox notes drops
  /// one row after another, and only the last order needs to reach the
  /// server. The settings are read when the timer fires, so the upload carries
  /// every change made by then.
  ///
  /// Owed on the outbox from the start, not only at teardown: the process can
  /// exit inside the debounce, and [pullSettings] keeps a newer local copy
  /// without uploading it, so nothing else would send it.
  void pushSettingsDebounced() {
    unawaited(
      OutboxSyncWorker.recordOwedUpload(
        collection: FirestoreCollections.settings,
        documentId: FirestoreCollections.settingsDocumentId,
      ),
    );
    _scheduleRemoteUpload(
      FirestoreCollections.settings,
      FirestoreCollections.settingsDocumentId,
      () async {
        await _syncRepository.uploadSettings(
          await _settingsRepository.getSettings(),
        );
        _syncActivity?.recordUpload(FirestoreCollections.settings);
      },
    );
  }

  /// Applies the remote settings document, whole-document last-write-wins.
  ///
  /// Returns whether anything changed, so a live-sync tick triggered by the
  /// weather service's own writes to this document doesn't rebuild the app.
  Future<bool> pullSettings() async {
    _syncActivity?.recordDownloadCheck(FirestoreCollections.settings);
    final remote = await _syncRepository.getRemoteSettings();
    if (remote == null) return false;
    final adopted = await _adoptLegacySnippets(remote);

    final local = await _settingsRepository.getSettings();
    // The weather location rides in the same document, so a location saved
    // on another device reaches a running one here, not only at startup.
    final merged = mergeWeatherLocationFromRemote(
      remote,
      mergeSettingsFromRemote(remote, local),
    );
    if (identical(merged, local)) return adopted;

    await _settingsRepository.saveSettings(merged, recordLocalActivity: false);
    return true;
  }

  /// Takes in snippets that only exist in the settings document's old list
  /// fields — written by a build from before snippets were records, still
  /// running on another device, which never uploads them as records.
  ///
  /// Only ids this device has never had a row for are considered, and each is
  /// checked against its record first: if one exists, another device already
  /// adopted the snippet and may have edited or deleted it since, so the
  /// record wins and nothing is uploaded. Uploads carry no version check, so
  /// if that check can't be made (offline), the snippet waits for a later pull
  /// rather than risking an upload over the newer record.
  Future<bool> _adoptLegacySnippets(
    Map<String, dynamic> settingsDocument,
  ) async {
    final legacy = await _settingsRepository.unknownLegacySnippets(
      settingsDocument,
    );
    var adopted = false;
    for (final record in legacy.snippets) {
      adopted =
          await _adoptLegacyListItem(
            FirestoreCollections.snippets,
            record.item.id,
            record,
            merge: (data) => mergeSnippetFromRemote(data, record.item.id),
            write: (merged) => _settingsRepository.upsertSnippetRecord(
              merged,
              recordLocalActivity: false,
            ),
          ) ||
          adopted;
    }
    for (final record in legacy.jobExperienceSnippets) {
      adopted =
          await _adoptLegacyListItem(
            FirestoreCollections.jobExperienceSnippets,
            record.item.id,
            record,
            merge: (data) =>
                mergeJobExperienceSnippetFromRemote(data, record.item.id),
            write: (merged) =>
                _settingsRepository.upsertJobExperienceSnippetRecord(
                  merged,
                  recordLocalActivity: false,
                ),
          ) ||
          adopted;
    }
    return adopted;
  }

  Future<bool> _adoptLegacyListItem<T>(
    String collection,
    String id,
    SyncedListItem<T> record, {
    required SyncedListItem<T>? Function(Map<String, dynamic> data) merge,
    required Future<void> Function(SyncedListItem<T> record) write,
  }) async {
    final Map<String, dynamic>? existing;
    try {
      existing = await _syncRepository.getDocument(
        collection,
        _firestoreDocumentId(collection, id),
      );
    } catch (error) {
      debugPrint('[sync] legacy $collection $id not adopted yet: $error');
      return false;
    }
    if (existing != null) {
      final merged = merge(existing);
      if (merged == null) return false;
      await write(merged);
      return true;
    }
    await write(record);
    await pushRecords(collection, [record]);
    return true;
  }

  /// Pulls everything that isn't journal/todo-shaped.
  Future<void> pullSecondaryData() async {
    await Future.wait<void>([
      // Settings ahead of the snippet records: its pull adopts snippets still
      // kept in the settings document's legacy lists.
      _inOrder([
        pullSettings,
        pullTagColors,
        pullCustomWords,
        pullFlaggedWords,
        pullSnippets,
        pullJobExperienceSnippets,
      ]),
      _inOrder([
        pullRankingCategories,
        pullRankingParents,
        pullRankingChildren,
        pullRankingCounts,
      ]),
      _inOrder([pullCalendars, pullCalendarEvents]),
      _inOrder([pullTrackers, pullTrackerValues, pullCounterAdjustments]),
      _inOrder([
        pullTransactions,
        pullSubscriptions,
        pullBudgets,
        pullFinanceCategories,
      ]),
      _inOrder([pullAssets, pullAssetValuations]),
      _inOrder([pullContributionRooms, pullAssetRoomEvents]),
      _inOrder([pullSavingsGoals, pullGoalAllocations]),
      pullPinnedNotes(),
      // Blobs and check-ins after the header too, whose retired vaults
      // they go with; containers before what they hold.
      _inOrder([
        pullSecureVaultHeader,
        pullSecureNotes,
        pullVaultBlobs,
        pullPhotoSeries,
        pullPhotoSeriesAngles,
        pullPhotoCheckIns,
        pullPhotoCheckInImages,
      ]),
      pullDismissedNotifications(),
      pullDeviceRegistrations(),
      _inOrder([
        pullScheduledReminderRules,
        pullEntityReminders,
        pullReminderDeliveryStates,
        pullReminderDeliveryLogs,
      ]),
      pullBucketListItems(),
      _inOrder([
        pullJobStages,
        pullJobSeasons,
        pullJobCategories,
        pullJobCompanies,
        pullJobApplications,
        pullJobStatusEvents,
      ]),
      _inOrder([pullMediaAssets, pullMediaReferences]),
      _inOrder([pullGaiaSettings, pullGaiaChats, pullGaiaMessages]),
      pullGaiaDrafts(),
      pullGaiaMemories(),
      pullGaiaQueue(),
      pullGaiaBtw(),
      pullGaiaProjects(),
      pullGaiaMemoryTopics(),
      pullGaiaRoutines(),
      pullGaiaRuns(),
    ]);
  }

  /// Uploads everything in the newly synced collections once, so data that
  /// predates this device syncing them still reaches the account.
  ///
  /// Runs after the pull, never before: by then the local rows are the merged
  /// result of both sides, so uploading them can only bring the server in
  /// line with that merge. Pushing first would let a stale local row
  /// overwrite a newer one from another device, since a push — unlike a pull —
  /// does no version comparison.
  ///
  /// Each version uploads only the collections it added, so a device that
  /// already ran an earlier one doesn't re-upload everything. A new database
  /// never runs it — see [FirestoreCollections.syncBackfillVersion].
  Future<void> backfillSyncedCollections() async {
    final settings = await _settingsRepository.getSettings();
    if (settings.syncBackfillVersion >=
        FirestoreCollections.syncBackfillVersion) {
      return;
    }

    if (settings.syncBackfillVersion < 1) await _backfillVersion1();

    // 2: snippets left the settings document for collections of their own.
    // The v115 migration put this device's lists into them; the pull above
    // has already merged in any copies other devices uploaded first.
    await pushRecords(
      FirestoreCollections.snippets,
      await _settingsRepository.getSnippetRecords(includeDeleted: true),
    );
    await pushRecords(
      FirestoreCollections.jobExperienceSnippets,
      await _settingsRepository.getJobExperienceSnippetRecords(
        includeDeleted: true,
      ),
    );

    // Recorded last, and only on a clean run: an interrupted backfill should
    // be retried on the next launch rather than half-skipped. Re-read rather
    // than reusing the snapshot from the top of this method, which is now
    // stale — the pushes above can have taken a while.
    final current = await _settingsRepository.getSettings();
    await _settingsRepository.saveSettings(
      current.copyWith(
        syncBackfillVersion: FirestoreCollections.syncBackfillVersion,
      ),
      recordLocalActivity: false,
    );
  }

  Future<void> _backfillVersion1() async {
    await pushRecords(
      FirestoreCollections.calendars,
      await _calendarRepository.listCalendars(includeDeleted: true),
    );
    await pushRecords(FirestoreCollections.calendarEvents, [
      for (final event in await _calendarRepository.listEvents(
        includeDeleted: true,
      ))
        // Google-imported events are rebuilt per device and never sync.
        if (event.source != EventSource.google) event,
    ]);

    final trackers = await _trackerRepository.listTrackers(
      includeDeleted: true,
    );
    await pushRecords(FirestoreCollections.trackers, trackers);
    for (final tracker in trackers) {
      await pushRecords(
        FirestoreCollections.trackerValues,
        await _trackerRepository.listValues(tracker.id),
      );
    }

    await pushRecords(
      FirestoreCollections.transactions,
      await _financeRepository.listTransactions(includeDeleted: true),
    );
    await pushRecords(
      FirestoreCollections.subscriptions,
      await _financeRepository.listSubscriptions(includeDeleted: true),
    );
    await pushRecords(
      FirestoreCollections.budgets,
      await _financeRepository.listBudgets(includeDeleted: true),
    );
    await pushRecords(
      FirestoreCollections.financeCategories,
      await _financeRepository.listCategories(includeDeleted: true),
    );
    await pushRecords(
      FirestoreCollections.assets,
      await _financeRepository.listAssets(includeDeleted: true),
    );
    await pushRecords(
      FirestoreCollections.assetValuations,
      await _financeRepository.listAssetValuations(includeDeleted: true),
    );
    await pushRecords(
      FirestoreCollections.savingsGoals,
      await _financeRepository.listSavingsGoals(includeDeleted: true),
    );
    await pushRecords(
      FirestoreCollections.goalAllocations,
      await _financeRepository.listGoalAllocations(includeDeleted: true),
    );

    await pushRecords(
      FirestoreCollections.pinnedNotes,
      await _notificationRepository.listPinnedNotes(includeDeleted: true),
    );
    await pushRecords(
      FirestoreCollections.secureNotes,
      await _notificationRepository.listSecureNotes(includeDeleted: true),
    );
    await pushRecords(
      FirestoreCollections.dismissedNotifications,
      await _notificationRepository.listDismissalRecords(),
    );
    await pushRecords(
      FirestoreCollections.deviceRegistrations,
      await _reminderRepository.listDevices(includeDeleted: true),
    );
    await pushRecords(
      FirestoreCollections.scheduledReminderRules,
      await _reminderRepository.listRules(includeDeleted: true),
    );
    await pushRecords(
      FirestoreCollections.entityReminders,
      await _reminderRepository.listEntityReminders(includeDeleted: true),
    );
    await pushRecords(
      FirestoreCollections.reminderDeliveryStates,
      await _reminderRepository.listDeliveryStates(),
    );
    await pushRecords(
      FirestoreCollections.reminderDeliveryLogs,
      await _reminderRepository.listLogs(includeDeleted: true),
    );
    await pushRecords(
      FirestoreCollections.bucketListItems,
      await _bucketListRepository.listItems(includeDeleted: true),
    );
    await pushRecords(
      FirestoreCollections.tagColors,
      await _settingsRepository.getTagColorRecords(),
    );
    await pushRecords(
      FirestoreCollections.customWords,
      await _settingsRepository.getCustomWordRecords(),
    );
    await pushRecords(
      FirestoreCollections.flaggedWords,
      await _settingsRepository.getFlaggedWordRecords(),
    );
    await pushSettings(await _settingsRepository.getSettings());
  }
}

/// One record of "this device just pushed this" — see
/// [RemoteSyncService._selfEchoes].
class _SelfEcho {
  _SelfEcho({required this.keys, required this.fingerprint, this.payload});

  /// When the write behind the mark finished, by [RemoteSyncService.echoClock];
  /// null while it is still in flight.
  Duration? settledAt;

  /// The fields the upload actually sent, so the comparison can ignore
  /// anything else the merged document happens to hold.
  final List<String> keys;

  final String fingerprint;

  /// What was pushed, kept only while the perf stall log is on, to name the
  /// differing fields on a mismatch.
  final Map<String, dynamic>? payload;
}

class _PullTiming {
  const _PullTiming({
    required this.collection,
    required this.documents,
    required this.full,
    required this.elapsed,
  });

  final String collection;
  final int documents;
  final bool full;
  final Duration elapsed;
}

/// A [RemoteSyncService.pullAll]'s running count, shared by the collections
/// it pulls side by side.
class _PullProgress {
  _PullProgress(this._onProgress);

  final void Function(int done, int total) _onProgress;
  var _done = 0;
  var _total = 0;

  void listed(int count, {required int alreadyDone}) {
    _total += count;
    _done += alreadyDone;
    _onProgress(_done, _total);
  }

  void applied() => _onProgress(++_done, _total);
}

/// A [RemoteSyncService.pullAll]'s one query for recent operations, shared
/// by the collections it pulls side by side.
class _RecentOperations {
  ({DateTime from, Future<Set<String>> ids})? query;
}

/// A [RemoteSyncService.pullAll]'s one read of every operation log, shared
/// by the collections it pulls for the first time. Completes with null when
/// the read failed.
class _AllOperations {
  Future<
    ({Map<String, List<SyncOperation>> logs, DateTime? newestWriteAtStart})?
  >?
  query;
}

class LiveSyncController {
  LiveSyncController({
    required RemoteSyncService remoteSync,
    required SyncRepository syncRepository,
    required void Function(String collection) onChanged,
  }) : _remoteSync = remoteSync,
       _syncRepository = syncRepository,
       _onChanged = onChanged;

  final RemoteSyncService _remoteSync;
  final SyncRepository _syncRepository;

  /// Called with the collection after each pull that changed something.
  final void Function(String collection) _onChanged;
  final List<StreamSubscription<Map<String, Map<String, dynamic>>>>
  _subscriptions = [];
  var _started = false;
  var _pullInFlight = false;
  final _queuedIdsByCollection = <String, Set<String>>{};

  /// The payloads the snapshots arrived with, keyed the same way, so the pull
  /// doesn't have to buy them a second time.
  final _queuedDataByCollection = <String, Map<String, Map<String, dynamic>>>{};

  /// Collections whose last pull threw, and how many times in a row.
  ///
  /// A document that fails every time — malformed, or rejected by rules — must
  /// not be able to spin the drain loop, so retries stop after
  /// [_maxRequeueAttempts] and the batch is dropped with the error already
  /// reported.
  final _requeueAttempts = <String, int>{};
  static const _maxRequeueAttempts = 3;

  /// Ids whose pull failed past [_maxRequeueAttempts], retried with the next
  /// change.
  final _deferredIdsByCollection = <String, Set<String>>{};

  static const _watchedCollections = [
    FirestoreCollections.journals,
    FirestoreCollections.journalEntries,
    FirestoreCollections.dreamEntries,
    FirestoreCollections.todoLists,
    FirestoreCollections.todoTasks,
    FirestoreCollections.todoTaskCompletions,
    FirestoreCollections.leetcodeProblems,
    FirestoreCollections.leetcodeReviewLog,
    FirestoreCollections.leetcodeCheatTabs,
    FirestoreCollections.leetcodeCheatSections,
    FirestoreCollections.leetcodeCheatEntries,
    FirestoreCollections.studyFolders,
    FirestoreCollections.studyDecks,
    FirestoreCollections.studyCards,
    FirestoreCollections.studyReviewLog,
    FirestoreCollections.studyDeckLinks,
    FirestoreCollections.exercises,
    FirestoreCollections.workoutPlans,
    FirestoreCollections.workoutPlanEntries,
    FirestoreCollections.workoutSessions,
    FirestoreCollections.workoutSetLogs,
    FirestoreCollections.customQuotes,
    FirestoreCollections.calendars,
    FirestoreCollections.calendarEvents,
    FirestoreCollections.trackers,
    FirestoreCollections.trackerValues,
    FirestoreCollections.counterAdjustments,
    FirestoreCollections.transactions,
    FirestoreCollections.subscriptions,
    FirestoreCollections.budgets,
    FirestoreCollections.financeCategories,
    FirestoreCollections.assets,
    FirestoreCollections.assetValuations,
    FirestoreCollections.contributionRooms,
    FirestoreCollections.assetRoomEvents,
    FirestoreCollections.savingsGoals,
    FirestoreCollections.goalAllocations,
    FirestoreCollections.pinnedNotes,
    FirestoreCollections.secureNotes,
    // A reset elsewhere has to lock a vault unlocked here before it writes
    // more notes under the old one.
    FirestoreCollections.secureVault,
    FirestoreCollections.dismissedNotifications,
    FirestoreCollections.deviceRegistrations,
    FirestoreCollections.scheduledReminderRules,
    FirestoreCollections.entityReminders,
    FirestoreCollections.reminderDeliveryStates,
    FirestoreCollections.reminderDeliveryLogs,
    FirestoreCollections.bucketListItems,
    FirestoreCollections.jobApplications,
    FirestoreCollections.jobStatusEvents,
    FirestoreCollections.jobStages,
    FirestoreCollections.jobCompanies,
    FirestoreCollections.jobCategories,
    FirestoreCollections.jobSeasons,
    FirestoreCollections.rankingCategories,
    FirestoreCollections.rankingParents,
    FirestoreCollections.rankingChildren,
    FirestoreCollections.rankingCounts,
    FirestoreCollections.mediaAssets,
    FirestoreCollections.mediaReferences,
    FirestoreCollections.vaultBlobs,
    FirestoreCollections.photoSeries,
    FirestoreCollections.photoSeriesAngles,
    FirestoreCollections.photoCheckIns,
    FirestoreCollections.photoCheckInImages,
    FirestoreCollections.tagColors,
    FirestoreCollections.customWords,
    FirestoreCollections.flaggedWords,
    FirestoreCollections.snippets,
    FirestoreCollections.jobExperienceSnippets,
    FirestoreCollections.gaiaChats,
    FirestoreCollections.gaiaMessages,
    FirestoreCollections.gaiaSettings,
    FirestoreCollections.gaiaDrafts,
    FirestoreCollections.gaiaMemories,
    FirestoreCollections.gaiaQueue,
    FirestoreCollections.gaiaBtw,
    FirestoreCollections.gaiaProjects,
    FirestoreCollections.gaiaMemoryTopics,
    FirestoreCollections.gaiaRoutines,
    FirestoreCollections.gaiaRuns,
    FirestoreCollections.settings,
  ];

  void start() {
    if (_started || _syncRepository is NoOpSyncRepository) return;
    _started = true;

    for (final collection in _watchedCollections) {
      _subscriptions.add(
        _syncRepository
            .watchCollection(
              collection,
              changedSince: _remoteSync.changedSinceFor(collection),
            )
            .listen((changed) {
              if (changed.isEmpty) return;
              unawaited(_handleRemoteChange(collection, changed));
            }),
      );
    }
    // Only purges from about now on: editing sessions live in memory, so one
    // from before this launch has none left to rebuild. The hour's margin
    // covers a device clock running ahead of the server's.
    _subscriptions.add(
      _syncRepository
          .watchCollection(
            FirestoreCollections.purges,
            changedSince: DateTime.now().toUtc().subtract(
              const Duration(hours: 1),
            ),
          )
          .listen((records) {
            for (final record in records.values) {
              if (record.isEmpty) continue;
              unawaited(_remoteSync.forgetPurgedDocument(record));
            }
          }),
    );
  }

  Future<void> _handleRemoteChange(
    String collection,
    Map<String, Map<String, dynamic>> changed,
  ) async {
    // Deleted from the server: nothing to pull, but an open editor's session
    // was built on the operation log that went with it.
    final removed = [
      for (final entry in changed.entries)
        if (entry.value.isEmpty) entry.key,
    ];
    if (removed.isNotEmpty) {
      for (final id in removed) {
        // Never throws (see [RemoteSyncService.forgetRemovedDocument]).
        unawaited(_remoteSync.forgetRemovedDocument(collection, id));
      }
      changed = {
        for (final entry in changed.entries)
          if (entry.value.isNotEmpty) entry.key: entry.value,
      };
      if (changed.isEmpty) return;
    }
    // Re-read rather than replayed with their old snapshot data, which is
    // what failed.
    for (final entry in _deferredIdsByCollection.entries) {
      _queuedIdsByCollection
          .putIfAbsent(entry.key, () => <String>{})
          .addAll(entry.value);
    }
    _deferredIdsByCollection.clear();
    _queuedIdsByCollection
        .putIfAbsent(collection, () => <String>{})
        .addAll(changed.keys);
    _queuedDataByCollection
        .putIfAbsent(collection, () => <String, Map<String, dynamic>>{})
        .addAll(changed);
    if (_pullInFlight) return;

    _pullInFlight = true;
    try {
      while (_queuedIdsByCollection.isNotEmpty) {
        final pending = Map<String, Set<String>>.from(_queuedIdsByCollection);
        final pendingData = Map<String, Map<String, Map<String, dynamic>>>.from(
          _queuedDataByCollection,
        );
        _queuedIdsByCollection.clear();
        _queuedDataByCollection.clear();
        for (final entry in pending.entries) {
          try {
            final applied = await _remoteSync.pullForCollection(
              entry.key,
              documentIds: entry.value,
              documentData: pendingData[entry.key],
            );
            _requeueAttempts.remove(entry.key);
            // Skip the refresh entirely when every id in this batch turned
            // out to be an echo of our own write — onChanged invalidates
            // the collection's data providers (for most collections, every
            // one in the app), and callers that
            // triggered the write (e.g. the todo page's completion batch)
            // already do their own narrower, coalesced refresh.
            if (applied) {
              PerfStallLogger.instance.breadcrumb(
                'live sync reloaded data providers: ${entry.key} '
                '(${entry.value.length} id(s))',
              );
              if (DevFlags.verboseSync) {
                debugPrint(
                  '[sync] live-sync onChanged fired for ${entry.key} '
                  '(${entry.value.length} id(s))',
                );
              }
              _onChanged(entry.key);
            } else if (DevFlags.verboseSync) {
              debugPrint(
                '[sync] live-sync onChanged skipped for ${entry.key} '
                '(all ${entry.value.length} id(s) were self-echoes)',
              );
            }
          } catch (error, stackTrace) {
            // The ids were taken off the queue before the pull, and Firestore
            // delivers a docChange exactly once — so dropping them here lost
            // those documents' updates on this device until the next full pull
            // at launch. Put them back, bounded, so a permanently-failing
            // document can't spin the loop instead.
            final attempts = (_requeueAttempts[entry.key] ?? 0) + 1;
            if (attempts <= _maxRequeueAttempts) {
              _requeueAttempts[entry.key] = attempts;
              _queuedIdsByCollection
                  .putIfAbsent(entry.key, () => <String>{})
                  .addAll(entry.value);
              final data = pendingData[entry.key];
              if (data != null) {
                _queuedDataByCollection
                    .putIfAbsent(
                      entry.key,
                      () => <String, Map<String, dynamic>>{},
                    )
                    .addAll(data);
              }
            } else {
              // Out of immediate retries, but not dropped: held until the
              // next change arrives, so a document that fails for a while
              // still lands without waiting for the next launch's full pull.
              _requeueAttempts.remove(entry.key);
              _deferredIdsByCollection
                  .putIfAbsent(entry.key, () => <String>{})
                  .addAll(entry.value);
            }
            FlutterError.reportError(
              FlutterErrorDetails(
                exception: error,
                stack: stackTrace,
                library: 'LiveSyncController',
                context: ErrorDescription('while applying live remote sync'),
              ),
            );
          }
        }
      }
    } finally {
      _pullInFlight = false;
    }
  }

  void dispose() {
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    _queuedIdsByCollection.clear();
    _queuedDataByCollection.clear();
    _requeueAttempts.clear();
    _deferredIdsByCollection.clear();
    _started = false;
  }
}
