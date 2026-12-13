import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:voyager/core/dev/error_logger.dart';
import 'package:voyager/core/sync/firestore_collections.dart';
import 'package:voyager/core/sync/firestore_document_mapper.dart';
import 'package:voyager/core/sync/firestore_writable.dart';
import 'package:voyager/core/sync/firestore_write_gate.dart';
import 'package:voyager/core/sync/note_sync.dart';
import 'package:voyager/core/sync/sync_error_classification.dart';
import 'package:voyager/core/sync/sync_foreground_service.dart';
import 'package:voyager/data/database/app_database.dart';
import 'package:voyager/data/remote/firestore_sync_repository.dart'
    show FirestoreSyncRepository, firestoreWriteChunkSize;
import 'package:voyager/data/repositories/drift_repositories.dart';
import 'package:voyager/domain/services/character_operation.dart';

/// Re-uploads one document through the app's ordinary save path — see
/// [OutboxSyncWorker.pushDocument].
///
/// [forceCrdtOverwrite] replays a deferred wholesale text rewrite instead of an
/// ordinary re-upload — see [PendingUploadsTable.crdtOverwrite].
typedef OutboxDocumentPusher =
    Future<void> Function(
      String collection,
      String documentId, {
      bool forceCrdtOverwrite,
    });

/// Runs [push], which re-uploads [documentIds] through an
/// [OutboxDocumentPusher], with what those uploads must read first fetched
/// together — see [OutboxSyncWorker.withOperationLogs].
typedef OutboxPushPreparer =
    Future<void> Function(
      String collection,
      List<String> documentIds,
      Future<void> Function() push,
    );

class OutboxSyncWorker {
  OutboxSyncWorker(
    this._db,
    this._firestore,
    this._userId, {
    this.yieldDelay = const Duration(seconds: 2),
    this.pushDocument,
    this.withOperationLogs,
    this.beforeDrain,
    FirestoreWriteGate? writeGate,
  }) : _writeGate =
           writeGate ??
           FirestoreWriteGate(
             waitForPendingWrites: _firestore.waitForPendingWrites,
           ) {
    _gateWasClosed = _writeGate.isPaused;
    _writeGate.addListener(_onWriteGateChanged);
  }

  final AppDatabase _db;
  final FirebaseFirestore _firestore;

  /// The account the queued rows upload to: the app passes the admitted one
  /// (`AuthNotifier.userId`). The rows carry no account of their own, so
  /// Firebase's current user would be wrong whenever the signed-in account is
  /// not yet the owner of the local data — it would deliver the previous
  /// account's queued edits into its cloud copy (BUG-005).
  final String? Function() _userId;
  final Duration yieldDelay;

  /// Bounds the writes this worker hands Firestore — see [FirestoreWriteGate].
  ///
  /// Production passes `firestoreWriteGateProvider`, which is the same gate
  /// the sync repository uses: one write stream deserves one count, and two
  /// independent allowances add up to neither of them. The fallback exists so
  /// a worker built standalone (tests) is bounded rather than unbounded.
  final FirestoreWriteGate _writeGate;

  /// How a document in one of [FirestoreCollections.crdtBacked] is re-sent.
  ///
  /// Those documents cannot be recovered with a plain `set` on the mirror. A
  /// pull prefers the CRDT-resolved payload whenever `sync_operations` holds
  /// anything for the document, so writing only the mirror leaves it newer than
  /// the log — and the log wins on the very next pull, on every device. The
  /// user watched their offline edit appear at startup and then vanish.
  ///
  /// Routing them back through the normal save path (which writes an
  /// operation-log entry alongside the mirror, at the current sequence) is the
  /// only place that knows this device's id and sequence counter, so it is
  /// injected rather than reimplemented here.
  ///
  /// When it is absent — a worker built standalone, as in tests — those
  /// documents fall back to the plain batched write. That recovers the mirror
  /// but not the ordering guarantee, so production always wires this.
  final OutboxDocumentPusher? pushDocument;

  /// Reads the operation logs of a group of documents before [pushDocument]
  /// re-sends each of them — `RemoteSyncService.withOperationLogs` in the app.
  final OutboxPushPreparer? withOperationLogs;

  /// How many documents' logs one read covers: Firestore's cap on an `in`
  /// filter.
  static const _pushGroupSize = 30;

  /// How many [pushDocument] uploads run at once. One at a time, an imported
  /// backup's entries and tasks went up at 35 a minute (BUG-782). Below the
  /// write gate's allowance while an earlier session's queue may be unsent,
  /// so saves made meanwhile still get through it.
  static const _pushConcurrency = 8;

  /// Runs before each drain sends anything — `RemoteSyncService.catchUpIfAway`
  /// in the app, which pulls first when this device has been away long enough
  /// that its queued edits could land on a deletion the other devices no
  /// longer hold. When it throws, the drain waits for the next one rather than
  /// sending edits that have not met the server's state.
  final Future<void> Function()? beforeDrain;

  bool _isDraining = false;

  /// Last seen [FirestoreWriteGate.isPaused], so the reopening *edge* can be
  /// told apart from the stream of notifications the gate emits for every
  /// write it admits and releases.
  late bool _gateWasClosed;

  /// Drains as soon as the gate reopens.
  ///
  /// [startDraining] breaks out of its loop when the gate is shut, because
  /// pushing refused rows back at a stopped queue only bounces them into the
  /// queue they came from. Nothing then resumed it: the drain is otherwise
  /// only started at launch, on sign-in, on app resume and on the
  /// offline→online edge, and a gate that reopens mid-session is none of
  /// those. Rows sat queued until the user happened to alt-tab away and back.
  ///
  /// This matters most for the case the gate's stall latch exists for, where
  /// reopening is triggered by a `waitForPendingWrites` probe resolving — an
  /// event with no user-visible cause at all.
  void _onWriteGateChanged() {
    final closed = _writeGate.isPaused;
    final reopened = _gateWasClosed && !closed;
    _gateWasClosed = closed;
    if (!reopened) return;
    // Nothing to drain for a user who isn't there, and `startDraining` would
    // only break on the same check.
    if (_userId() == null) return;
    // Idempotent — a drain already running simply keeps going.
    unawaited(startDraining());
  }

  /// How long a queued upload keeps being retried before it is parked. Bounds
  /// the damage from an error this code fails to recognise as permanent.
  static const maxRetryAge = Duration(days: 7);

  static OutboxSyncWorker? _instance;

  static OutboxSyncWorker get instance {
    if (_instance == null) {
      throw StateError('OutboxSyncWorker has not been initialized.');
    }
    return _instance!;
  }

  static bool get isInitialized => _instance != null;

  static void initialize(
    AppDatabase db,
    FirebaseFirestore firestore,
    String? Function() userId, {
    Duration yieldDelay = const Duration(seconds: 2),
    OutboxDocumentPusher? pushDocument,
    OutboxPushPreparer? withOperationLogs,
    Future<void> Function()? beforeDrain,
    FirestoreWriteGate? writeGate,
  }) {
    _instance = OutboxSyncWorker(
      db,
      firestore,
      userId,
      yieldDelay: yieldDelay,
      pushDocument: pushDocument,
      withOperationLogs: withOperationLogs,
      beforeDrain: beforeDrain,
      writeGate: writeGate,
    );
    final early = List.of(_beforeInitialize);
    _beforeInitialize.clear();
    unawaited(Future.forEach(early, (record) => record()));
  }

  /// Records made before [initialize] ran, which happens a frame after
  /// launch. Dropping them lost a failed upload from the first frame with
  /// nothing left to say it was owed; they are replayed in order instead.
  ///
  /// Only held once [holdRecordsUntilInitialized] says an [initialize] is
  /// coming — the app does, at launch. Anywhere that never initializes (most
  /// tests) they would pile up and be replayed into whichever worker is built
  /// next.
  static final _beforeInitialize = <Future<void> Function()>[];
  static bool _holdEarlyRecords = false;

  static void holdRecordsUntilInitialized() => _holdEarlyRecords = true;

  static bool _heldForInitialize(Future<void> Function() record) {
    if (isInitialized) return false;
    if (_holdEarlyRecords) _beforeInitialize.add(record);
    return true;
  }

  /// Completes once no drain is running — before the local data is wiped,
  /// so a round already under way can't re-queue a row into the empty store.
  Future<void> get idle => _drain?.future ?? Future.value();
  Completer<void>? _drain;

  /// How many rows this drain has cleared, and who hears of each.
  var _cleared = 0;
  void Function()? _onCleared;

  Future<void> startDraining() async {
    if (_isDraining) return;
    _isDraining = true;
    final drain = _drain = Completer<void>();
    final backgroundJob = SyncForegroundService.instance.begin();
    _cleared = 0;

    try {
      if (_userId() != null) {
        try {
          await beforeDrain?.call();
        } catch (error, stackTrace) {
          debugPrint('[sync] outbox held back, catch-up pull failed: $error');
          ErrorLogger.instance.record(
            error,
            stackTrace,
            context: 'sync: catch-up pull before draining the outbox',
          );
          return;
        }
      }
      while (true) {
        final userId = _userId();
        if (userId == null) {
          // User not logged in, stop draining.
          break;
        }

        // Firestore is already holding more unacknowledged writes than it
        // should, and this queue is where refused writes land — pushing them
        // back at it now just bounces them straight into the queue they came
        // from. Stop; the next drain picks them up once the gate reopens.
        if (_writeGate.isPaused) break;

        // 1. Query exactly 500 retryable items from Outbox. Rows carrying a
        // failureReason were abandoned deliberately and are kept only as a
        // record, so they must not re-enter the drain.
        final pendingList =
            await (_db.select(_db.pendingUploadsTable)
                  ..where((t) => t.failureReason.isNull())
                  ..orderBy([(t) => OrderingTerm.asc(t.addedAt)])
                  ..limit(500))
                .get();

        if (pendingList.isEmpty) break; // Queue is empty, we are done!
        final queued = await _db.pendingUploadsTable
            .count(where: (t) => t.failureReason.isNull())
            .getSingle();
        final total = _cleared + queued;
        _onCleared = () => backgroundJob.report(_cleared, total);
        _onCleared!();
        // Only re-queues after this read count as newer than what the round
        // is about to send — see [_clearPending].
        _requeuedDuringRound.clear();

        // 2. Resolve each row to the write it stands for. Rows whose entity is
        // gone locally have nothing to upload and are just cleared.
        //
        // Grouped by collection first: several collections can only be read
        // out of SQLite as a whole list, so resolving row by row would rescan
        // the same table once per queued row.
        final byCollection = <String, List<PendingUploadData>>{};
        for (final pending in pendingList) {
          byCollection
              .putIfAbsent(pending.collectionName, () => [])
              .add(pending);
        }

        final uploads = <_PendingUpload>[];
        final orphans = <PendingUploadData>[];
        var pushed = false;

        for (final entry in byCollection.entries) {
          // Signed out during the round: what is left stays queued for the
          // account's next sign-in — see the push below.
          if (_userId() != userId) break;
          final collection = entry.key;

          // Documents with a character-operation log go back out through the
          // app's own save path rather than as a bare mirror write — see
          // [pushDocument]. So do Gaia messages, whose chunks must land
          // before the message.
          final pusher = pushDocument;
          if (pusher != null &&
              (FirestoreCollections.crdtBacked.contains(collection) ||
                  collection == FirestoreCollections.gaiaMessages)) {
            // Same stand-down as the top of the round: every push below is a
            // write through the gate.
            bool stopped() => _writeGate.isPaused || _userId() != userId;
            for (var i = 0; i < entry.value.length; i += _pushGroupSize) {
              if (stopped()) break;
              final group = entry.value.skip(i).take(_pushGroupSize).toList();
              var next = 0;
              Future<void> pushOneByOne() async {
                while (next < group.length && !stopped()) {
                  final pending = group[next++];
                  try {
                    await pusher(
                      collection,
                      pending.documentId,
                      forceCrdtOverwrite: pending.crdtOverwrite,
                    );
                    // A sign-out during the push swaps in a sync service whose
                    // writes return without sending anything, so this push may
                    // have gone nowhere. The row stays queued; sending it again
                    // on the next sign-in is harmless (BUG-225).
                    if (_userId() != userId) return;
                    // Also the right outcome for a row whose entity is gone:
                    // the push is a no-op and the row has nothing left to
                    // stand for.
                    await _clearPending([pending]);
                    pushed = true;
                  } catch (error) {
                    // A sign-out's refusal, not the row's: keep it queued.
                    if (_userId() != userId) return;
                    if (await _handleUploadFailure(pending, error)) {
                      pushed = true;
                    }
                  }
                }
              }

              Future<void> push() => Future.wait([
                for (var n = 0; n < _pushConcurrency; n++) pushOneByOne(),
              ]);
              final prepare = withOperationLogs;
              if (prepare == null ||
                  !FirestoreCollections.crdtBacked.contains(collection)) {
                await push();
              } else {
                await prepare(collection, [
                  for (final pending in group) pending.documentId,
                ], push);
              }
            }
            continue;
          }

          // Settings upload as a read-then-write of only what is newer here,
          // which a batch can't express — see
          // [FirestoreSyncRepository.writeSettings].
          if (collection == FirestoreCollections.settings) {
            final settings = await DriftSettingsRepository(_db).getSettings();
            for (final pending in entry.value) {
              if (_writeGate.isPaused) break;
              try {
                await _writeGate.run(
                  () => FirestoreSyncRepository.writeSettings(
                    _firestore,
                    _firestore.doc(
                      'users/$userId/$collection/'
                      '${FirestoreCollections.settingsDocumentId}',
                    ),
                    settings,
                  ),
                );
                await _clearPending([pending]);
                pushed = true;
              } catch (error) {
                // A sign-out's refusal, not the row's: keep it queued.
                if (_userId() != userId) break;
                if (await _handleUploadFailure(pending, error)) pushed = true;
              }
            }
            continue;
          }

          // Notes upload only over the server copy this device last saw,
          // which a batch can't express either — see [uploadNote].
          if (_noteUploaderFor(collection, userId) case final upload?) {
            for (final pending in entry.value) {
              if (_writeGate.isPaused) break;
              final firestoreId = firestoreDocumentIdForLocal(
                collection,
                pending.documentId,
              );
              try {
                await upload(
                  pending.documentId,
                  (decide) => _writeGate.run(
                    () => FirestoreSyncRepository.writeAfterReadingDoc(
                      _firestore,
                      _firestore.doc('users/$userId/$collection/$firestoreId'),
                      decide,
                    ),
                  ),
                );
                await _clearPending([pending]);
                pushed = true;
              } catch (error) {
                // A sign-out's refusal, not the row's: keep it queued.
                if (_userId() != userId) break;
                if (await _handleUploadFailure(pending, error)) pushed = true;
              }
            }
            continue;
          }

          final Map<String, Map<String, dynamic>> payloads;
          try {
            payloads = await _payloadsFor(collection, {
              for (final pending in entry.value) pending.documentId,
            });
          } catch (error, stackTrace) {
            // One collection whose rows can't be read back must not stop every
            // other collection's uploads. Its rows stay queued for next time.
            debugPrint(
              '[sync] outbox could not resolve $collection: $error\n$stackTrace',
            );
            continue;
          }
          for (final pending in entry.value) {
            final data = payloads[pending.documentId];
            if (data == null) {
              orphans.add(pending);
              continue;
            }
            final firestoreId = firestoreDocumentIdForLocal(
              collection,
              pending.documentId,
            );
            final Map<String, dynamic> stamped;
            try {
              // Stamped like any other upload, or incremental pulls and live
              // listeners on other devices never see this change.
              stamped = FirestoreSyncRepository.stamped(data);
            } on SyncPayloadUnwritableException catch (error) {
              // A mapper bug, not the connection's: parked, so the row stops
              // here instead of ending the app at every launch.
              debugPrint(
                '[sync] outbox parked $collection/${pending.documentId}: '
                '$error',
              );
              if (await _handleUploadFailure(pending, error)) pushed = true;
              continue;
            }
            uploads.add(
              _PendingUpload(
                pending: pending,
                reference: _firestore.doc(
                  'users/$userId/$collection/$firestoreId',
                ),
                data: stamped,
              ),
            );
          }
        }

        if (_userId() != userId) break;

        // 3. Commit to Cloud, in chunks rather than as one batch of the whole
        // round — see [firestoreWriteChunkSize]. A round is up to 500 rows,
        // which is the batch API's ceiling and well past what the write stream
        // will carry; handing it that much at once is what wedged sync in the
        // first place. Chunking also narrows the blast radius below, since a
        // batch is all-or-nothing.
        var committed = false;
        var chunkFailed = false;
        for (var i = 0; i < uploads.length; i += firestoreWriteChunkSize) {
          // Signed out since the last chunk: the rest would go out without
          // the account's sign-in, be refused, and be parked for good. They
          // stay queued for its next sign-in instead (BUG-225).
          if (_userId() != userId) break;
          final end = i + firestoreWriteChunkSize;
          final chunk = uploads.sublist(
            i,
            end < uploads.length ? end : uploads.length,
          );
          final batch = _firestore.batch();
          for (final upload in chunk) {
            batch.set(upload.reference, upload.data, SetOptions(merge: true));
          }
          try {
            await _writeGate.run(batch.commit, weight: chunk.length);
          } catch (error) {
            // Refused because the account signed out during the commit: not
            // the rows' fault, so they are left queued rather than parked.
            if (_userId() != userId) break;
            // The batch is all-or-nothing, so a single rejected document
            // fails every document beside it and the error doesn't say which
            // one. Re-send them individually to find out: the healthy ones
            // still get through, and the offender can be parked instead of
            // being retried forever at the head of the queue.
            chunkFailed = true;
            if (await _drainIndividually(chunk)) committed = true;
            continue;
          }

          // 4. Remove successful items from local Outbox
          await _clearPending(chunk.map((u) => u.pending).toList());
          committed = true;
        }
        await _clearPending(orphans);

        if (chunkFailed) {
          // Nothing cleared and nothing parked means every row failed for a
          // reason that may pass later. Stop rather than spin on them —
          // unless something this round already shrank the queue.
          if (!committed && !pushed) break;
          await Future.delayed(yieldDelay);
          continue;
        }

        // Every row in this round failed for a reason that may pass later, so
        // the next query would return the same 500 rows and spin. Without this
        // the pushed-document branch above could loop forever on its own,
        // since it never reaches the batch's own guard.
        if (uploads.isEmpty && orphans.isEmpty && !pushed) break;

        // Yield to prevent OS throttling
        await Future.delayed(yieldDelay);
      }
    } catch (e) {
      // Network error, pause draining. It will resume on next app startup.
      print("Outbox drain paused due to error: $e");
    } finally {
      _isDraining = false;
      _onCleared = null;
      backgroundJob.end();
      drain.complete();
    }
  }

  Future<void> Function(String id, NoteTransaction transact)? _noteUploaderFor(
    String collection,
    String userId,
  ) => switch (collection) {
    FirestoreCollections.pinnedNotes => (id, transact) => uploadNote(
      pinnedNoteSyncStore(DriftNotificationRepository(_db)),
      id,
      transact,
    ),
    FirestoreCollections.secureNotes => (id, transact) => uploadNote(
      secureNoteSyncStore(
        DriftNotificationRepository(_db),
        serverHeader: () async =>
            (await _firestore
                    .doc(
                      'users/$userId/${FirestoreCollections.secureVault}/'
                      '${FirestoreCollections.secureVaultHeaderId}',
                    )
                    .get())
                .data(),
      ),
      id,
      transact,
    ),
    _ => null,
  };

  /// [_payloadsFor], for a pull checking what it brought against this device's
  /// rows — see `RemoteSyncService._repushWinningCopies`.
  Future<Map<String, Map<String, dynamic>>> localPayloadsFor(
    String collection,
    Set<String> documentIds,
  ) => _payloadsFor(collection, documentIds);

  /// The write each of [documentIds] stands for in [collection], keyed by
  /// local id. Ids whose entity is gone locally are simply absent.
  ///
  /// Every collection the app syncs is resolvable here. Leaving most of them
  /// out was what made [recordFailure] park them instead of queueing them: a
  /// transaction, a calendar event or an accent colour written while the
  /// network was flaky reached SQLite, never reached Firestore, and — because
  /// the local row then wins every later merge on version and `updatedAt` —
  /// was never repaired by a pull either.
  Future<Map<String, Map<String, dynamic>>> _payloadsFor(
    String collection,
    Set<String> documentIds,
  ) async {
    if (documentIds.isEmpty) return const {};

    /// Indexes a whole collection once, for repositories that can only be read
    /// as a list.
    Map<String, Map<String, dynamic>> fromList<T>(
      List<T> records,
      String Function(T) id,
      Map<String, dynamic> Function(T) toFirestore,
    ) {
      return {
        for (final record in records)
          if (documentIds.contains(id(record))) id(record): toFirestore(record),
      };
    }

    /// Resolves ids one at a time, for repositories with an indexed getter.
    Future<Map<String, Map<String, dynamic>>> byId<T>(
      Future<T?> Function(String) get,
      Map<String, dynamic> Function(T) toFirestore,
    ) async {
      final payloads = <String, Map<String, dynamic>>{};
      for (final id in documentIds) {
        final record = await get(id);
        if (record != null) payloads[id] = toFirestore(record);
      }
      return payloads;
    }

    switch (collection) {
      case FirestoreCollections.journals:
        return byId(DriftJournalRepository(_db).getJournal, journalToFirestore);
      case FirestoreCollections.journalEntries:
        return byId(
          DriftJournalRepository(_db).getEntry,
          journalEntryToFirestore,
        );
      case FirestoreCollections.dreamEntries:
        return byId(DriftDreamRepository(_db).getEntry, dreamEntryToFirestore);
      case FirestoreCollections.todoLists:
        return fromList(
          await DriftTodoRepository(_db).listLists(includeDeleted: true),
          (list) => list.id,
          todoListToFirestore,
        );
      case FirestoreCollections.todoTasks:
        return byId(DriftTodoRepository(_db).getTask, todoTaskToFirestore);
      case FirestoreCollections.todoTaskCompletions:
        return byId(
          DriftTodoRepository(_db).getCompletion,
          todoTaskCompletionToFirestore,
        );
      case FirestoreCollections.leetcodeProblems:
        return byId(
          DriftLeetCodeRepository(_db).getProblem,
          leetCodeProblemToFirestore,
        );
      case FirestoreCollections.leetcodeReviewLog:
        return byId(
          DriftLeetCodeRepository(_db).getReviewLog,
          leetCodeReviewLogToFirestore,
        );
      case FirestoreCollections.leetcodeCheatTabs:
        return byId(
          DriftLeetCodeRepository(_db).getCheatTab,
          leetCodeCheatTabToFirestore,
        );
      case FirestoreCollections.leetcodeCheatSections:
        return byId(
          DriftLeetCodeRepository(_db).getCheatSection,
          leetCodeCheatSectionToFirestore,
        );
      case FirestoreCollections.leetcodeCheatEntries:
        return byId(
          DriftLeetCodeRepository(_db).getCheatEntry,
          leetCodeCheatEntryToFirestore,
        );
      case FirestoreCollections.studyFolders:
        return byId(
          DriftStudyRepository(_db).getFolder,
          studyFolderToFirestore,
        );
      case FirestoreCollections.studyDecks:
        return byId(DriftStudyRepository(_db).getDeck, studyDeckToFirestore);
      case FirestoreCollections.studyCards:
        return byId(DriftStudyRepository(_db).getCard, studyCardToFirestore);
      case FirestoreCollections.studyReviewLog:
        return fromList(
          await DriftStudyRepository(_db).getAllReviewLogs(),
          (log) => log.id,
          studyReviewLogToFirestore,
        );
      case FirestoreCollections.studyDeckLinks:
        return byId(
          DriftStudyRepository(_db).getDeckLink,
          studyDeckLinkToFirestore,
        );
      case FirestoreCollections.exercises:
        return byId(
          DriftWorkoutRepository(_db).getExercise,
          exerciseToFirestore,
        );
      case FirestoreCollections.workoutPlans:
        return byId(
          DriftWorkoutRepository(_db).getPlan,
          workoutPlanToFirestore,
        );
      case FirestoreCollections.workoutPlanEntries:
        return byId(
          DriftWorkoutRepository(_db).getPlanEntry,
          workoutPlanEntryToFirestore,
        );
      case FirestoreCollections.workoutSessions:
        return byId(
          DriftWorkoutRepository(_db).getSession,
          workoutSessionToFirestore,
        );
      case FirestoreCollections.workoutSetLogs:
        return byId(
          DriftWorkoutRepository(_db).getSetLog,
          workoutSetLogToFirestore,
        );
      case FirestoreCollections.jobApplications:
        return byId(
          DriftJobRepository(_db).getApplication,
          jobApplicationToFirestore,
        );
      case FirestoreCollections.jobStatusEvents:
        return fromList(
          await DriftJobRepository(_db).getAllStatusEvents(),
          (event) => event.id,
          jobStatusEventToFirestore,
        );
      case FirestoreCollections.jobStages:
        return fromList(
          await DriftJobRepository(_db).getAllStages(),
          (stage) => stage.id,
          jobStageToFirestore,
        );
      case FirestoreCollections.jobCompanies:
        return fromList(
          await DriftJobRepository(_db).getAllCompanies(),
          (company) => company.id,
          jobCompanyToFirestore,
        );
      case FirestoreCollections.jobCategories:
        return fromList(
          await DriftJobRepository(_db).getAllCategories(),
          (category) => category.id,
          jobCategoryToFirestore,
        );
      case FirestoreCollections.rankingCategories:
        return byId(
          DriftRankingRepository(_db).getCategory,
          rankingCategoryToFirestore,
        );
      case FirestoreCollections.rankingParents:
        return byId(
          DriftRankingRepository(_db).getParent,
          rankingParentToFirestore,
        );
      case FirestoreCollections.rankingChildren:
        return byId(
          DriftRankingRepository(_db).getChild,
          rankingChildToFirestore,
        );
      case FirestoreCollections.rankingCounts:
        return byId(
          DriftRankingRepository(_db).getCount,
          rankingCountToFirestore,
        );
      case FirestoreCollections.jobSeasons:
        return fromList(
          await DriftJobRepository(_db).getAllSeasons(),
          (season) => season.id,
          jobSeasonToFirestore,
        );
      case FirestoreCollections.customQuotes:
        return byId(
          DriftSettingsRepository(_db).getCustomQuote,
          customQuoteToFirestore,
        );
      case FirestoreCollections.calendars:
        return byId(
          DriftCalendarRepository(_db).getCalendar,
          calendarToFirestore,
        );
      case FirestoreCollections.calendarEvents:
        return byId(
          DriftCalendarRepository(_db).getEvent,
          calendarEventToFirestore,
        );
      case FirestoreCollections.trackers:
        return byId(DriftTrackerRepository(_db).getTracker, trackerToFirestore);
      case FirestoreCollections.trackerValues:
        return byId(
          DriftTrackerRepository(_db).getValue,
          trackerValueToFirestore,
        );
      case FirestoreCollections.counterAdjustments:
        return byId(
          DriftTrackerRepository(_db).getAdjustment,
          counterAdjustmentToFirestore,
        );
      case FirestoreCollections.transactions:
        return fromList(
          await DriftFinanceRepository(
            _db,
          ).listTransactions(includeDeleted: true),
          (record) => record.id,
          transactionToFirestore,
        );
      case FirestoreCollections.subscriptions:
        return fromList(
          await DriftFinanceRepository(
            _db,
          ).listSubscriptions(includeDeleted: true),
          (record) => record.id,
          subscriptionToFirestore,
        );
      case FirestoreCollections.budgets:
        return fromList(
          await DriftFinanceRepository(_db).listBudgets(includeDeleted: true),
          (record) => record.id,
          budgetToFirestore,
        );
      case FirestoreCollections.financeCategories:
        return fromList(
          await DriftFinanceRepository(
            _db,
          ).listCategories(includeDeleted: true),
          (record) => record.id,
          financeCategoryToFirestore,
        );
      case FirestoreCollections.assets:
        return fromList(
          await DriftFinanceRepository(_db).listAssets(includeDeleted: true),
          (record) => record.id,
          assetToFirestore,
        );
      case FirestoreCollections.assetValuations:
        return fromList(
          await DriftFinanceRepository(
            _db,
          ).listAssetValuations(includeDeleted: true),
          (record) => record.id,
          assetValuationToFirestore,
        );
      case FirestoreCollections.contributionRooms:
        return fromList(
          await DriftFinanceRepository(
            _db,
          ).listContributionRooms(includeDeleted: true),
          (record) => record.id,
          contributionRoomToFirestore,
        );
      case FirestoreCollections.assetRoomEvents:
        return byId(
          DriftFinanceRepository(_db).getAssetRoomEvent,
          assetRoomEventToFirestore,
        );
      case FirestoreCollections.savingsGoals:
        return fromList(
          await DriftFinanceRepository(
            _db,
          ).listSavingsGoals(includeDeleted: true),
          (record) => record.id,
          savingsGoalToFirestore,
        );
      case FirestoreCollections.goalAllocations:
        return fromList(
          await DriftFinanceRepository(
            _db,
          ).listGoalAllocations(includeDeleted: true),
          (record) => record.id,
          goalAllocationToFirestore,
        );
      case FirestoreCollections.mediaAssets:
        return byId(DriftMediaRepository(_db).getAsset, mediaAssetToFirestore);
      case FirestoreCollections.mediaReferences:
        return byId(
          DriftMediaRepository(_db).getReference,
          mediaReferenceToFirestore,
        );
      case FirestoreCollections.vaultBlobs:
        return byId(
          DriftPhotoSeriesRepository(_db).getBlob,
          vaultBlobToFirestore,
        );
      case FirestoreCollections.photoSeries:
        return byId(
          DriftPhotoSeriesRepository(_db).getSeries,
          photoSeriesToFirestore,
        );
      case FirestoreCollections.photoSeriesAngles:
        return byId(
          DriftPhotoSeriesRepository(_db).getAngle,
          photoSeriesAngleToFirestore,
        );
      case FirestoreCollections.photoCheckIns:
        return byId(
          DriftPhotoSeriesRepository(_db).getCheckIn,
          photoCheckInToFirestore,
        );
      case FirestoreCollections.photoCheckInImages:
        return byId(
          DriftPhotoSeriesRepository(_db).getImage,
          photoCheckInImageToFirestore,
        );
      case FirestoreCollections.pinnedNotes:
        return byId(
          DriftNotificationRepository(_db).getPinnedNote,
          pinnedNoteToFirestore,
        );
      case FirestoreCollections.secureNotes:
        return byId(
          DriftNotificationRepository(_db).getSecureNote,
          secureNoteToFirestore,
        );
      case FirestoreCollections.dismissedNotifications:
        return byId(
          DriftNotificationRepository(_db).getDismissal,
          dismissedNotificationToFirestore,
        );
      case FirestoreCollections.deviceRegistrations:
        return byId(
          DriftReminderRepository(_db).getDevice,
          deviceRegistrationToFirestore,
        );
      case FirestoreCollections.scheduledReminderRules:
        return byId(
          DriftReminderRepository(_db).getRule,
          scheduledReminderRuleToFirestore,
        );
      case FirestoreCollections.entityReminders:
        return byId(
          DriftReminderRepository(_db).getEntityReminder,
          entityReminderToFirestore,
        );
      case FirestoreCollections.reminderDeliveryStates:
        return byId(
          DriftReminderRepository(_db).getDeliveryState,
          reminderDeliveryStateToFirestore,
        );
      case FirestoreCollections.reminderDeliveryLogs:
        return byId(
          DriftReminderRepository(_db).getLog,
          reminderDeliveryLogToFirestore,
        );
      case FirestoreCollections.bucketListItems:
        return byId(
          DriftBucketListRepository(_db).getItem,
          bucketListItemToFirestore,
        );
      case FirestoreCollections.tagColors:
        return byId(
          DriftSettingsRepository(_db).getTagColorRecord,
          tagColorToFirestore,
        );
      case FirestoreCollections.customWords:
        return byId(
          DriftSettingsRepository(_db).getCustomWordRecord,
          customWordToFirestore,
        );
      case FirestoreCollections.flaggedWords:
        return byId(
          DriftSettingsRepository(_db).getFlaggedWordRecord,
          flaggedWordToFirestore,
        );
      case FirestoreCollections.gaiaChats:
        return byId(DriftGaiaRepository(_db).getChat, gaiaChatToFirestore);
      case FirestoreCollections.gaiaMessages:
        return byId(
          DriftGaiaRepository(_db).getMessage,
          gaiaMessageToFirestore,
        );
      case FirestoreCollections.gaiaSettings:
        return byId(
          (_) => DriftGaiaRepository(_db).getSettingsRecord(),
          gaiaSettingsToFirestore,
        );
      case FirestoreCollections.gaiaDrafts:
        return byId(DriftGaiaRepository(_db).getDraft, gaiaDraftToFirestore);
      case FirestoreCollections.gaiaMemories:
        return byId(DriftGaiaRepository(_db).getMemory, gaiaMemoryToFirestore);
      case FirestoreCollections.gaiaQueue:
        return byId(
          DriftGaiaRepository(_db).getQueueItem,
          gaiaQueueItemToFirestore,
        );
      case FirestoreCollections.gaiaBtw:
        return byId(DriftGaiaRepository(_db).getBtw, gaiaBtwToFirestore);
      case FirestoreCollections.gaiaProjects:
        return byId(
          DriftGaiaRepository(_db).getProject,
          gaiaProjectToFirestore,
        );
      case FirestoreCollections.gaiaMemoryTopics:
        return byId(
          DriftGaiaRepository(_db).getMemoryTopic,
          gaiaMemoryTopicToFirestore,
        );
      case FirestoreCollections.gaiaRoutines:
        return byId(
          DriftGaiaRepository(_db).getRoutine,
          gaiaRoutineToFirestore,
        );
      case FirestoreCollections.gaiaRuns:
        return byId(DriftGaiaRepository(_db).getRun, gaiaRunToFirestore);
      case FirestoreCollections.snippets:
        return byId(
          DriftSettingsRepository(_db).getSnippetRecord,
          snippetToFirestore,
        );
      case FirestoreCollections.jobExperienceSnippets:
        return byId(
          DriftSettingsRepository(_db).getJobExperienceSnippetRecord,
          jobExperienceSnippetToFirestore,
        );
      default:
        return const {};
    }
  }

  /// Writes each queued upload on its own so one rejected document can't take
  /// the rest of the batch down with it.
  ///
  /// Returns whether the queue actually shrank — either because a write landed
  /// or because a row was parked. A false return means every row failed for a
  /// reason that might clear up later, and the caller should stop rather than
  /// retry them immediately.
  Future<bool> _drainIndividually(List<_PendingUpload> uploads) async {
    var progressed = false;
    for (final upload in uploads) {
      try {
        await _writeGate.run(
          () => upload.reference.set(upload.data, SetOptions(merge: true)),
        );
        await _clearPending([upload.pending]);
        progressed = true;
      } catch (error) {
        if (await _handleUploadFailure(upload.pending, error)) {
          progressed = true;
        }
      }
    }
    return progressed;
  }

  /// Returns whether the row was parked (and so left the retry queue).
  Future<bool> _handleUploadFailure(
    PendingUploadData pending,
    Object error,
  ) async {
    if (classifySyncFailure(error) == SyncFailureKind.permanent) {
      await park(
        collection: pending.collectionName,
        documentId: pending.documentId,
        reason: describeSyncFailure(error),
        crdtOverwrite: pending.crdtOverwrite,
      );
      return true;
    }

    // A refusal from the write gate, or a write it gave up waiting on, says
    // the connection is stopped — nothing about the document. Ageing those out
    // parked every row of a queue that stayed wedged for a week, and parked
    // rows are never drained again.
    if (error is SyncBackpressureException || error is TimeoutException) {
      return false;
    }
    // The row was another store's, wiped since (BUG-269).
    if (error is AbandonedWriteException) return false;

    // Classification defaults to "transient" for anything it doesn't
    // recognise, so without an age cap a misclassified permanent failure would
    // retry on every launch forever. [enqueue] deliberately leaves `addedAt`
    // alone on a re-queue, which is what makes this age mean anything.
    final age = DateTime.now().toUtc().difference(pending.addedAt.toUtc());
    if (age > maxRetryAge) {
      await park(
        collection: pending.collectionName,
        documentId: pending.documentId,
        reason:
            'Gave up after ${maxRetryAge.inDays} days of retries. '
            '${describeSyncFailure(error)}',
      );
      return true;
    }

    // Otherwise leave it queued for the next drain.
    return false;
  }

  ///
  /// A row queued again while the round was sending it stays: that re-queue is
  /// a newer failure — an edit refused after this round read the row — and the
  /// round's upload carried the older content.
  Future<void> _clearPending(List<PendingUploadData> rows) async {
    final keys = await _loadRowKeys();
    for (final row in rows) {
      final key = _rowKey(row.collectionName, row.documentId);
      if (_requeuedDuringRound.contains(key)) continue;
      keys.remove(key);
      await (_db.delete(_db.pendingUploadsTable)..where(
            (t) =>
                t.documentId.equals(row.documentId) &
                t.collectionName.equals(row.collectionName),
          ))
          .go();
      _cleared++;
      _onCleared?.call();
    }
  }

  /// Collections [_payloadsFor] knows how to rebuild a write for, plus the
  /// settings document, which the drain uploads on its own.
  ///
  /// A queued row for anything else could never be drained, so failures in
  /// those collections are parked rather than queued — an unretryable row that
  /// looks retryable is worse than an honest record of the failure.
  ///
  /// That is now every collection the app syncs, plus the settings document.
  /// While it held only four, the seventeen collections that upload through
  /// `SyncedWriteNotifier` — every finance table, calendars, trackers, pinned
  /// notes, tag colours — had no retry path at all, and nothing else re-pushed
  /// them: the backfill runs once per device and a pull never triggers a push.
  static final drainableCollections = {
    ...FirestoreCollections.records,
    FirestoreCollections.settings,
  };

  String _rowKey(String collection, String documentId) =>
      '$collection/$documentId';

  /// Keys of every row in the table, so the common case — a document that has
  /// never failed — costs no query on the success path.
  ///
  /// Loaded once and shared: two first callers each loading the table used to
  /// race, and the later assignment dropped the key the other had added.
  Future<Set<String>>? _rowKeys;

  Future<Set<String>> _loadRowKeys() {
    return _rowKeys ??= _db
        .select(_db.pendingUploadsTable)
        .get()
        .then(
          (rows) => {
            for (final row in rows) _rowKey(row.collectionName, row.documentId),
          },
        );
  }

  /// Keys queued since the drain round in progress read its rows.
  final _requeuedDuringRound = <String>{};

  /// Queues [documentId] for a later retry after an upload failed for a reason
  /// that may not recur.
  ///
  /// [crdtOverwrite] marks the row as a deferred wholesale text rewrite. It is
  /// sticky: an ordinary re-queue of the same document never clears it, because
  /// the plain re-upload it stands for would leave the stale operation log
  /// behind — and that log wins over the document on the next pull.
  ///
  /// [unsentEdits] replaces the edits the row holds; empty leaves them, since
  /// a re-queue by a caller that knows of none doesn't mean they were sent.
  Future<void> enqueue({
    required String collection,
    required String documentId,
    bool crdtOverwrite = false,
    List<CharacterOperation> unsentEdits = const [],
  }) async {
    final edits = unsentEdits.isEmpty
        ? const Value<String?>.absent()
        : Value<String?>(CharacterOperation.listToJsonString(unsentEdits));
    _requeuedDuringRound.add(_rowKey(collection, documentId));
    (await _loadRowKeys()).add(_rowKey(collection, documentId));
    await _db
        .into(_db.pendingUploadsTable)
        .insert(
          PendingUploadsTableCompanion.insert(
            documentId: documentId,
            collectionName: collection,
            addedAt: Value(DateTime.now().toUtc()),
            failureReason: const Value(null),
            crdtOverwrite: Value(crdtOverwrite),
            unsentEdits: edits,
          ),
          // An existing row keeps its original `addedAt`. Refreshing it on
          // every re-queue is what let a row outlive [maxRetryAge] forever:
          // each failed upload of a document the user is still editing queued
          // it again with a fresh timestamp, so its age reset faster than the
          // cap could ever expire it — and, since the drain works in `addedAt`
          // order, it kept jumping the queue too.
          //
          // `failureReason` is still cleared: a document parked earlier that
          // has started failing in a retryable way belongs back in the queue.
          onConflict: DoUpdate(
            (_) => PendingUploadsTableCompanion(
              failureReason: const Value(null),
              crdtOverwrite: crdtOverwrite
                  ? const Value(true)
                  : const Value.absent(),
              unsentEdits: edits,
            ),
          ),
        );
  }

  /// Whether [documentId] has a row, queued or parked.
  Future<bool> isQueued({
    required String collection,
    required String documentId,
  }) async => (await _loadRowKeys()).contains(_rowKey(collection, documentId));

  /// Forgets any queued or parked row for [documentId], because it has now
  /// uploaded successfully.
  Future<void> clearFor({
    required String collection,
    required String documentId,
  }) async {
    final keys = await _loadRowKeys();
    if (!keys.remove(_rowKey(collection, documentId))) return;
    await (_db.delete(_db.pendingUploadsTable)..where(
          (t) =>
              t.documentId.equals(documentId) &
              t.collectionName.equals(collection),
        ))
        .go();
  }

  /// Records that [documentId] could not be uploaded and won't be retried.
  ///
  /// The row stays in the table rather than being deleted, so the fact that
  /// this document never reached the server survives a restart.
  Future<void> park({
    required String collection,
    required String documentId,
    required String reason,
    bool crdtOverwrite = false,
  }) async {
    (await _loadRowKeys()).add(_rowKey(collection, documentId));
    final now = DateTime.now().toUtc();
    await _db
        .into(_db.pendingUploadsTable)
        .insert(
          PendingUploadsTableCompanion.insert(
            documentId: documentId,
            collectionName: collection,
            addedAt: Value(now),
            failureReason: Value(reason),
            crdtOverwrite: Value(crdtOverwrite),
          ),
          // Spelled out rather than insertOnConflictUpdate so an existing row's
          // `crdtOverwrite` survives being parked: leaving the column absent
          // leaves it untouched, and parking an ordinary failure must not
          // downgrade a row that still owes the server a text rewrite.
          onConflict: DoUpdate(
            (_) => PendingUploadsTableCompanion(
              addedAt: Value(now),
              failureReason: Value(reason),
              crdtOverwrite: crdtOverwrite
                  ? const Value(true)
                  : const Value.absent(),
            ),
          ),
        );
    print('Sync parked $collection/$documentId: $reason');
  }

  /// Uploads that were abandoned, newest first.
  Future<List<PendingUploadData>> listParked() {
    return (_db.select(_db.pendingUploadsTable)
          ..where((t) => t.failureReason.isNotNull())
          ..orderBy([(t) => OrderingTerm.desc(t.addedAt)]))
        .get();
  }

  /// Queues a failed upload without requiring callers to hold the database.
  ///
  /// No-ops before [initialize] — in tests and in the signed-out state there
  /// is no outbox to queue into.
  static Future<void> recordFailure({
    required String collection,
    required String documentId,
    required Object error,
  }) async {
    if (_heldForInitialize(
      () => recordFailure(
        collection: collection,
        documentId: documentId,
        error: error,
      ),
    )) {
      return;
    }
    // Made for a store wiped for another account since: queuing it would put
    // the old account's change in the new one's outbox (BUG-269).
    if (error is AbandonedWriteException) return;
    final permanent = classifySyncFailure(error) == SyncFailureKind.permanent;
    if (permanent || !drainableCollections.contains(collection)) {
      await instance.park(
        collection: collection,
        documentId: documentId,
        reason: permanent
            ? describeSyncFailure(error)
            : 'No automatic retry for $collection. '
                  '${describeSyncFailure(error)}',
      );
    } else {
      await instance.enqueue(collection: collection, documentId: documentId);
    }
  }

  /// Defers a wholesale CRDT text rewrite that could not be published now.
  ///
  /// Unlike [recordFailure] this is not a reaction to a rejected upload: the
  /// document is on disk and correct, and what is missing is the remote
  /// operation-log rewrite that only a reachable server can be given. The row
  /// carries that intent so the drain replays the rewrite rather than a plain
  /// re-upload, which would leave the stale log to win the next pull.
  static Future<void> recordCrdtOverwrite({
    required String collection,
    required String documentId,
  }) async {
    if (_heldForInitialize(
      () => recordCrdtOverwrite(collection: collection, documentId: documentId),
    )) {
      return;
    }
    await instance.enqueue(
      collection: collection,
      documentId: documentId,
      crdtOverwrite: true,
    );
  }

  /// Queues [documentId] because this device holds a change the server does
  /// not have, found by something other than a failed upload — a pull that
  /// kept local text newer than the operation log. The replay re-derives the
  /// missing operations from the row.
  static Future<void> recordOwedUpload({
    required String collection,
    required String documentId,
  }) async {
    if (_heldForInitialize(
      () => recordOwedUpload(collection: collection, documentId: documentId),
    )) {
      return;
    }
    await instance.enqueue(collection: collection, documentId: documentId);
  }

  /// The edits kept with [documentId]'s row — see [enqueue].
  static Future<List<CharacterOperation>> unsentEditsFor({
    required String collection,
    required String documentId,
  }) async {
    if (!isInitialized) return const [];
    final db = instance._db;
    final row =
        await (db.select(db.pendingUploadsTable)..where(
              (t) =>
                  t.documentId.equals(documentId) &
                  t.collectionName.equals(collection),
            ))
            .getSingleOrNull();
    final edits = row?.unsentEdits;
    return edits == null
        ? const []
        : CharacterOperation.listFromJsonString(edits);
  }

  /// [recordOwedUpload] for several documents, in one transaction.
  static Future<void> recordOwedUploads({
    required String collection,
    required Iterable<String> documentIds,
    Map<String, List<CharacterOperation>> unsentEdits = const {},
  }) async {
    if (_heldForInitialize(
      () => recordOwedUploads(
        collection: collection,
        documentIds: documentIds,
        unsentEdits: unsentEdits,
      ),
    )) {
      return;
    }
    final worker = instance;
    // Before the transaction: [enqueue] in it would wait for a load another
    // caller started, which waits for the transaction.
    await worker._loadRowKeys();
    await worker._db.transaction(() async {
      for (final documentId in documentIds) {
        await worker.enqueue(
          collection: collection,
          documentId: documentId,
          unsentEdits: unsentEdits[documentId] ?? const [],
        );
      }
    });
  }

  /// Clears a document's queued or parked row after it uploaded successfully,
  /// so a past failure doesn't linger as a false report.
  static Future<void> recordSuccess({
    required String collection,
    required String documentId,
  }) async {
    // Held in order with the records above, so an early failure that a later
    // upload fixed doesn't come back as a row.
    if (_heldForInitialize(
      () => recordSuccess(collection: collection, documentId: documentId),
    )) {
      return;
    }
    await instance.clearFor(collection: collection, documentId: documentId);
  }
}

/// A queued upload paired with the write it resolved to.
class _PendingUpload {
  const _PendingUpload({
    required this.pending,
    required this.reference,
    required this.data,
  });

  final PendingUploadData pending;

  /// Where the document lives remotely, which is not always
  /// `pending.documentId` — see [firestoreDocumentIdForLocal].
  final DocumentReference<Map<String, dynamic>> reference;

  final Map<String, dynamic> data;
}
