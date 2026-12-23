import 'dart:async';

import 'package:flutter/material.dart';
import 'package:voyager/core/sync/firestore_collections.dart';
import 'package:voyager/core/sync/journal_write_coordinator.dart';
import 'package:voyager/core/sync/outbox_sync_worker.dart';
import 'package:voyager/core/utils/journal_tags.dart';
import 'package:voyager/core/sync/remote_sync_service.dart';
import 'package:voyager/domain/repositories/repositories.dart';
import 'package:voyager/domain/models/journal_models.dart';

/// Search entry editor using the same debounced save pipeline as [JournalPage].
class SearchEntrySaveHelper {
  SearchEntrySaveHelper({
    required this.coordinator,
    required this.remoteSync,
    required this.journalRepository,
  });

  final JournalWriteCoordinator coordinator;
  final RemoteSyncService remoteSync;
  final JournalRepository journalRepository;

  /// Writes the entry to SQLite only; [publishEntry] uploads it. A null [mood]
  /// or [weatherIcon] clears the field.
  ///
  /// With [publishFollows] false — the dialog's autosave — no publish comes
  /// right after: each one wipes and re-seeds the entry's remote operation
  /// log, too costly to do on every pause in typing. The rewrite is recorded
  /// in the outbox instead, so if the app dies before the dialog closes and
  /// publishes, the next drain publishes it from the row.
  ///
  /// Returns the row with the save count it was written at, for
  /// [publishEntry], or null when nothing was written; [onDeleted] says when that is
  /// because the entry has been deleted.
  Future<({JournalEntry entry, int saves})?> saveEntry({
    required JournalEntry baseline,
    required String title,
    required String body,
    required int? mood,
    required String? weatherIcon,
    required String journalId,
    DateTime? entryDate,
    required bool publishFollows,
    VoidCallback? onDeleted,
  }) async {
    JournalEntry? result;
    final int saves;
    try {
      final saving = coordinator.saveEntry(
        entryId: baseline.id,
        bumpVersion: true,
        // An autosave refreshes nothing, as on the Journal page: the publish
        // on close does it once (see [JournalWriteCoordinator.saveEntry]).
        refreshCaches: publishFollows,
        applyDelta: (base) {
          return base.copyWith(
            title: title,
            body: body,
            tags: extractTags(body),
            mood: mood,
            clearMood: mood == null,
            weatherIcon: weatherIcon,
            clearWeatherIcon: weatherIcon == null,
            journalId: journalId,
            entryDate: entryDate ?? base.entryDate,
            bumpVersion: false,
          );
        },
        onSuccess: (saved) {
          result = saved;
        },
        onDeleted: onDeleted,
      );
      // Before the await: queued now, and a later save isn't in this row.
      saves = remoteSync.localSaveCount(
        FirestoreCollections.journalEntries,
        baseline.id,
      );
      await saving;
    } catch (error, stackTrace) {
      // The local write itself failed — a locked database, a missing row
      // (`JournalWriteCoordinator` throws a StateError for that). There is
      // nothing on disk for the caller to show.
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'SearchEntrySaveHelper',
          context: ErrorDescription('while saving entry from Search'),
        ),
      );
      return null;
    }
    final saved = result;
    if (saved == null) return null;
    // The plain upload the save scheduled: see [publishEntry].
    remoteSync.cancelDocument(FirestoreCollections.journalEntries, baseline.id);
    if (!publishFollows) {
      try {
        await OutboxSyncWorker.recordCrdtOverwrite(
          collection: FirestoreCollections.journalEntries,
          documentId: baseline.id,
        );
      } catch (error, stackTrace) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stackTrace,
            library: 'SearchEntrySaveHelper',
            context: ErrorDescription('while queueing an entry from Search'),
          ),
        );
      }
    }
    return (entry: saved, saves: saves);
  }

  /// Publishes [entry], a row [saveEntry] wrote at save count [savesSeen] —
  /// or the newer row, if it was saved again since — and returns what went out
  /// (or [entry] itself if publishing failed), or null — after [onDeleted] —
  /// when the entry has been deleted since.
  Future<JournalEntry?> publishEntry(
    JournalEntry entry, {
    required int savesSeen,
    VoidCallback? onDeleted,
  }) async {
    // Deleted after an autosave landed, most often on another device:
    // publishing [entry] would write the dialog's live copy over the
    // tombstone and upload it, bringing the entry back everywhere.
    final stored = await journalRepository.getEntry(entry.id);
    if (stored?.deletedAt != null) {
      onDeleted?.call();
      return null;
    }
    // The search page doesn't maintain a CRDT editing session, so the
    // debounced upload scheduled above would push empty char-ops — creating
    // a gap in the CRDT history that causes corrupted-op-chain conflicts on
    // next pull.  Cancel that upload and replace it with a full-text CRDT
    // overwrite that wipes stale ops and re-seeds from the current body.
    //
    // Publishing is reported separately from saving on purpose. Both used to
    // share one `catch` that returned null, so a failure here — network,
    // permissions, a rejected batch — discarded a row that was already on
    // disk: the caller skipped `onSaved`, nothing landed in `_localUpdates`,
    // no provider was invalidated, and the result list kept rendering the
    // pre-edit title and body. The edit looked lost, and the stale row it left
    // behind was then used to build delete tombstones.
    try {
      remoteSync.cancelDocument(FirestoreCollections.journalEntries, entry.id);
      return await remoteSync.forceOverwriteJournalEntryText(
        entry,
        savesSeen: savesSeen,
      );
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'SearchEntrySaveHelper',
          context: ErrorDescription('while publishing entry from Search'),
        ),
      );
      return entry;
    }
  }
}
