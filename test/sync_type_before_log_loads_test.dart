import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/core/sync/debouncer.dart';
import 'package:voyager/core/sync/firestore_collections.dart';
import 'package:voyager/core/sync/remote_sync_service.dart';
import 'package:voyager/core/sync/sync_engine.dart';
import 'package:voyager/core/utils/ids.dart';
import 'package:voyager/data/database/app_database.dart';
import 'package:voyager/data/remote/in_memory_sync.dart';
import 'package:voyager/data/repositories/drift_repositories.dart';
import 'package:voyager/domain/models/journal_models.dart';
import 'package:voyager/domain/models/settings_models.dart';

/// An [InMemorySyncRepository] whose operation-log reads can be held, standing
/// in for a phone with a cold Firestore cache fetching an entry's log.
class _SlowLogSyncRepository extends InMemorySyncRepository {
  Completer<void>? hold;

  @override
  Future<List<SyncOperation>> listOperations(String documentId) async {
    final gate = hold;
    if (gate != null) await gate.future;
    return super.listOperations(documentId);
  }
}

/// Typing into an entry before the editor has loaded its operation log.
///
/// A phone opened an entry written on the desktop and typed before the log
/// arrived. The session was seeded from the on-screen text at positions only
/// that phone had, so its typing went up anchored on them and sorted before
/// the whole entry everywhere else. When the log arrived it was folded in
/// beside the seed, and the phone showed, saved and later uploaded the entry
/// twice.
void main() {
  late _SlowLogSyncRepository syncRepo;
  const collection = FirestoreCollections.journalEntries;
  const original = 'Woke up late. Worked on CS245.';
  const typed = '\n\nWent to the gym.';

  RemoteSyncService buildService(AppDatabase db, String deviceId) {
    return RemoteSyncService(
      syncRepository: syncRepo,
      journalRepository: DriftJournalRepository(db),
      dreamRepository: DriftDreamRepository(db),
      todoRepository: DriftTodoRepository(db),
      leetCodeRepository: DriftLeetCodeRepository(db),
      studyRepository: DriftStudyRepository(db),
      workoutRepository: DriftWorkoutRepository(db),
      jobRepository: DriftJobRepository(db),
      rankingRepository: DriftRankingRepository(db),
      calendarRepository: DriftCalendarRepository(db),
      trackerRepository: DriftTrackerRepository(db),
      financeRepository: DriftFinanceRepository(db),
      notificationRepository: DriftNotificationRepository(db),
      reminderRepository: DriftReminderRepository(db),
      bucketListRepository: DriftBucketListRepository(db),
      mediaRepository: DriftMediaRepository(db),
      photoSeriesRepository: DriftPhotoSeriesRepository(db),
      gaiaRepository: DriftGaiaRepository(db),
      settingsRepository: DriftSettingsRepository(db),
      syncEngine: SyncEngine(
        syncRepository: syncRepo,
        deviceId: deviceId,
        debouncer: Debouncer(delay: Duration.zero),
        retryPolicy: const SyncRetryPolicy(maxAttempts: 1),
      ),
      syncConflictRepository: DriftSyncConflictRepository(db),
      deviceId: deviceId,
      uploadDebounceDelay: Duration.zero,
    );
  }

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 50));

  Future<void> typeAndSave(
    RemoteSyncService service,
    DriftJournalRepository repo,
    String id, {
    required String before,
    required String after,
  }) async {
    service.recordJournalTextChange(entryId: id, before: before, after: after);
    await service.saveJournalEntryThenScheduleUpload(
      entryId: id,
      saveLocal: () async {
        final current = await repo.getEntry(id);
        await repo.upsertEntry(current!.copyWith(body: after));
      },
    );
    await service.flushDocumentLocal(collection, id);
  }

  late AppDatabase dbDesktop;
  late AppDatabase dbPhone;
  late DriftJournalRepository desktopRepo;
  late DriftJournalRepository phoneRepo;
  late RemoteSyncService desktop;
  late RemoteSyncService phone;
  const id = 'entry-1';

  setUp(() async {
    syncRepo = _SlowLogSyncRepository();
    dbDesktop = AppDatabase.inMemory();
    dbPhone = AppDatabase.inMemory();
    desktopRepo = DriftJournalRepository(dbDesktop);
    phoneRepo = DriftJournalRepository(dbPhone);
    desktop = buildService(dbDesktop, 'desktop');
    phone = buildService(dbPhone, 'phone');

    // The desktop writes the entry character by character, as its editor does.
    final now = utcNow();
    await desktopRepo.upsertEntry(
      JournalEntry(
        id: id,
        journalId: 'journal-1',
        title: '',
        body: '',
        entryDate: now,
        createdAt: now,
        updatedAt: now,
      ),
    );
    await desktop.prepareEditingSession(
      collection: collection,
      documentId: id,
      initialText: '',
    );
    await typeAndSave(desktop, desktopRepo, id, before: '', after: original);
    await desktop.flushDocument(collection, id);
    await settle();

    // The phone pulls it, then opens it with the log slow to arrive.
    await phone.pullJournalEntries();
    expect((await phoneRepo.getEntry(id))!.body, original);
  });

  tearDown(() async {
    await dbDesktop.close();
    await dbPhone.close();
  });

  /// Opens the entry on the phone and types [typed] at its end while the
  /// log is still being fetched; the fetch lands only after the save's upload
  /// has started.
  Future<void> typeBeforeTheLogLoads() async {
    final hold = syncRepo.hold = Completer<void>();
    final opening = phone.prepareEditingSession(
      collection: collection,
      documentId: id,
      initialText: original,
    );
    await typeAndSave(
      phone,
      phoneRepo,
      id,
      before: original,
      after: original + typed,
    );
    syncRepo.hold = null;
    hold.complete();
    await opening;
    await phone.flushDocument(collection, id);
    await settle();
  }

  /// The desktop prepends [desktopAdds] the phone has not pulled, then the
  /// phone makes [phoneEdits] (each the editor's text after one edit) while
  /// the log is still being fetched.
  Future<void> typeBeforeAnAheadLogLoads(
    String desktopAdds,
    List<String> phoneEdits,
  ) async {
    await typeAndSave(
      desktop,
      desktopRepo,
      id,
      before: original,
      after: desktopAdds + original,
    );
    await desktop.flushDocument(collection, id);
    await settle();

    final hold = syncRepo.hold = Completer<void>();
    final opening = phone.prepareEditingSession(
      collection: collection,
      documentId: id,
      initialText: original,
    );
    var before = original;
    for (final after in phoneEdits) {
      await typeAndSave(phone, phoneRepo, id, before: before, after: after);
      before = after;
    }
    syncRepo.hold = null;
    hold.complete();
    await opening;
    await settle();
    await phone.flushDocument(collection, id);
    await settle();
    await desktop.pullJournalEntries();
  }

  test('typing is kept when the log is ahead of the phone', () async {
    await typeBeforeAnAheadLogLoads('Today: ', [original + typed]);

    expect(
      phone.charOpRegistry.session(collection, id)!.text,
      'Today: $original$typed',
    );
    expect((await desktopRepo.getEntry(id))!.body, 'Today: $original$typed');
  });

  test('edits in two places while the log loads both land', () async {
    const middle = 'Woke up late (again). Worked on CS245.';
    await typeBeforeAnAheadLogLoads('Today: ', [middle, middle + typed]);

    expect(
      phone.charOpRegistry.session(collection, id)!.text,
      'Today: $middle$typed',
    );
    expect((await desktopRepo.getEntry(id))!.body, 'Today: $middle$typed');
  });

  test('an upload held for the log sends the text saved while it '
      'waited', () async {
    const more = ' Then read.';
    final hold = syncRepo.hold = Completer<void>();
    final opening = phone.prepareEditingSession(
      collection: collection,
      documentId: id,
      initialText: original,
    );
    await typeAndSave(
      phone,
      phoneRepo,
      id,
      before: original,
      after: original + typed,
    );
    await settle();
    // Saved while the first save's upload waits; nothing schedules another.
    phone.recordJournalTextChange(
      entryId: id,
      before: original + typed,
      after: original + typed + more,
    );
    final current = await phoneRepo.getEntry(id);
    await phoneRepo.upsertEntry(
      current!.copyWith(body: original + typed + more),
    );
    syncRepo.hold = null;
    hold.complete();
    await opening;
    await settle();

    final uploaded = await syncRepo.getDocument(collection, id);
    expect(uploaded!['body'], original + typed + more);
  });

  test('typing lands where it was typed on the other device', () async {
    await typeBeforeTheLogLoads();

    await desktop.pullJournalEntries();
    expect((await desktopRepo.getEntry(id))!.body, original + typed);
  });

  test('the phone does not double the entry when the desktop edits '
      'next', () async {
    await typeBeforeTheLogLoads();

    await desktop.pullJournalEntries();
    final desktopText = (await desktopRepo.getEntry(id))!.body;
    await typeAndSave(
      desktop,
      desktopRepo,
      id,
      before: desktopText,
      after: '$desktopText!',
    );
    await desktop.flushDocument(collection, id);
    await settle();

    await phone.pullJournalEntries();
    expect(
      phone.charOpRegistry.session(collection, id)!.text,
      '$original$typed!',
    );
    expect((await phoneRepo.getEntry(id))!.body, '$original$typed!');

    // Whatever the phone sends next, the desktop still sees one copy.
    final phoneText = (await phoneRepo.getEntry(id))!.body;
    await typeAndSave(
      phone,
      phoneRepo,
      id,
      before: phoneText,
      after: '$phoneText?',
    );
    await phone.flushDocument(collection, id);
    await settle();
    await desktop.pullJournalEntries();
    expect((await desktopRepo.getEntry(id))!.body, '$original$typed!?');
  });
}
