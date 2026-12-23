// Regressions for the save/sync defects catalogued in SAVING.md.
//
// Each group names the finding it covers and asserts the behaviour that was
// wrong, not the shape of the fix — so a future refactor is free to move the
// code as long as saves keep landing.

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart' show TextEditingValue, TextSelection;
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/core/dev/perf_stall_logger.dart';
import 'package:voyager/core/sync/debouncer.dart';
import 'package:voyager/core/sync/firestore_collections.dart';
import 'package:voyager/core/sync/firestore_document_mapper.dart';
import 'package:voyager/core/sync/pending_text_merge.dart';
import 'package:voyager/core/sync/remote_sync_service.dart';
import 'package:voyager/core/sync/soft_delete_policy.dart';
import 'package:voyager/core/sync/sync_engine.dart';
import 'package:voyager/core/sync/synced_write_notifier.dart';
import 'package:voyager/data/database/app_database.dart';
import 'package:voyager/data/remote/in_memory_sync.dart';
import 'package:voyager/data/repositories/drift_repositories.dart';
import 'package:voyager/domain/models/calendar_models.dart';
import 'package:voyager/domain/models/dream_models.dart';
import 'package:voyager/domain/models/journal_models.dart';
import 'package:voyager/domain/models/ranking_models.dart';
import 'package:voyager/domain/models/settings_models.dart';
import 'package:voyager/domain/models/todo_models.dart';
import 'package:voyager/domain/services/character_op_session.dart';

/// Counts the reads a pull actually spends, so "the snapshot already carried
/// this document" is an assertion rather than a hope.
class _CountingSyncRepository extends InMemorySyncRepository {
  int documentReads = 0;
  int operationQueries = 0;

  /// When set, the next matching call throws instead of answering.
  String? failGetDocumentFor;

  /// When set, document writes wait for it — a device that has gone offline.
  Completer<void>? holdWrites;

  /// When set, document writes land but are never acknowledged: the write
  /// gate gives up waiting, while Firestore still delivers them.
  bool timeOutWrites = false;

  @override
  Future<void> upsertDocument(
    String collection,
    String id,
    Map<String, dynamic> data,
  ) async {
    await holdWrites?.future;
    await super.upsertDocument(collection, id, data);
    if (timeOutWrites) throw TimeoutException('unacknowledged');
  }

  @override
  Future<Map<String, dynamic>?> getDocument(String collection, String id) {
    documentReads++;
    if (failGetDocumentFor == id) {
      failGetDocumentFor = null;
      throw StateError('read failed');
    }
    return super.getDocument(collection, id);
  }

  /// When set, runs once before the next operation-log read answers.
  Future<void> Function()? beforeNextListOperations;

  @override
  Future<List<SyncOperation>> listOperations(String documentId) async {
    operationQueries++;
    final before = beforeNextListOperations;
    beforeNextListOperations = null;
    await before?.call();
    return super.listOperations(documentId);
  }
}

/// One device: its own database, wired to the shared server.
class _Device {
  _Device(this.server, this.deviceId) {
    db = AppDatabase.inMemory();
    syncedWrites = SyncedWriteNotifier();
    journals = DriftJournalRepository(db);
    dreams = DriftDreamRepository(db);
    todos = DriftTodoRepository(db);
    calendars = DriftCalendarRepository(db, syncedWrites: syncedWrites);
    settings = DriftSettingsRepository(db, syncedWrites: syncedWrites);

    sync = RemoteSyncService(
      syncRepository: server,
      journalRepository: journals,
      dreamRepository: dreams,
      todoRepository: todos,
      leetCodeRepository: DriftLeetCodeRepository(db),
      studyRepository: DriftStudyRepository(db),
      workoutRepository: DriftWorkoutRepository(db),
      jobRepository: DriftJobRepository(db),
      rankingRepository: DriftRankingRepository(db),
      calendarRepository: calendars,
      trackerRepository: DriftTrackerRepository(db),
      financeRepository: DriftFinanceRepository(db),
      notificationRepository: DriftNotificationRepository(db),
      reminderRepository: DriftReminderRepository(db),
      bucketListRepository: DriftBucketListRepository(db),
      mediaRepository: DriftMediaRepository(db),
      photoSeriesRepository: DriftPhotoSeriesRepository(db),
      gaiaRepository: DriftGaiaRepository(db),
      settingsRepository: settings,
      syncEngine: SyncEngine(
        syncRepository: server,
        deviceId: deviceId,
        debouncer: Debouncer(delay: Duration.zero),
      ),
      deviceId: deviceId,
      uploadDebounceDelay: Duration.zero,
    );

    syncedWrites.onWrite = (collection, records) =>
        _uploads.add(sync.pushRecords(collection, records));
  }

  final InMemorySyncRepository server;
  final String deviceId;
  late final AppDatabase db;
  late final SyncedWriteNotifier syncedWrites;
  late final DriftJournalRepository journals;
  late final DriftDreamRepository dreams;
  late final DriftTodoRepository todos;
  late final DriftCalendarRepository calendars;
  late final DriftSettingsRepository settings;
  late final RemoteSyncService sync;

  final _uploads = <Future<void>>[];

  Future<void> settle() async {
    while (_uploads.isNotEmpty) {
      final pending = List.of(_uploads);
      _uploads.clear();
      await Future.wait(pending);
    }
  }

  Future<void> close() => db.close();
}

/// A body or notes editor, reduced to what sync sees of it: every keystroke
/// recorded against the character session, and remote changes merged in
/// through the pending-merge listener.
class _Editor {
  _Editor(this.device, this.record, String text)
    : value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );

  final _Device device;
  final void Function(String before, String after) record;
  TextEditingValue value;

  /// Off for an editor that cannot take a remote change as it arrives —
  /// one whose text no longer lines up with it — leaving it for the flush.
  bool takesMerges = true;

  String get text => value.text;

  void type(String insert, {int? at}) {
    final offset = at ?? value.selection.baseOffset;
    final before = text;
    final after = before.replaceRange(offset, offset, insert);
    value = TextEditingValue(
      text: after,
      selection: TextSelection.collapsed(offset: offset + insert.length),
    );
    record(before, after);
  }

  bool onMerge(PendingTextMergeEvent event) {
    if (!takesMerges) return false;
    final merged = event.mergedInto(value);
    if (merged == null) return false;
    value = merged;
    return true;
  }
}

void main() {
  final now = DateTime.utc(2026, 8, 14, 12);

  JournalEntry entry({String id = 'entry-1', String body = 'hello'}) =>
      JournalEntry(
        id: id,
        journalId: 'journal-1',
        title: 'Title',
        body: body,
        entryDate: now,
        createdAt: now,
        updatedAt: now,
      );

  DreamEntry dream(String body) => DreamEntry(
    id: 'doc-1',
    title: 'Title',
    body: body,
    entryDate: now,
    createdAt: now,
    updatedAt: now,
  );

  TodoTask task(String notes) => TodoTask(
    id: 'doc-1',
    listId: 'list-1',
    title: 'Title',
    notes: notes,
    createdAt: now,
    updatedAt: now,
  );

  group('self-echo suppression (findings #10, #11)', () {
    late _CountingSyncRepository server;
    late _Device device;

    setUp(() {
      server = _CountingSyncRepository();
      device = _Device(server, 'device-a');
    });

    tearDown(() => device.close());

    /// Writes a calendar and waits for the upload that mark accompanies.
    Future<Map<String, dynamic>> pushCalendar(
      String name, {
      String id = 'cal-1',
    }) async {
      await device.calendars.upsertCalendar(
        Calendar(id: id, name: name, createdAt: now, updatedAt: now),
      );
      await device.settle();
      return (await server.getDocument(FirestoreCollections.calendars, id))!;
    }

    test('our own write coming back is not applied again', () async {
      final stored = await pushCalendar('Work');
      final readsBefore = server.documentReads;

      // What the snapshot listener delivers: the document we just wrote.
      final applied = await device.sync.pullForCollection(
        FirestoreCollections.calendars,
        documentIds: {'cal-1'},
        documentData: {'cal-1': stored},
      );

      expect(
        applied,
        isFalse,
        reason: 'the echo of our own write should not count as a change',
      );
      expect(
        server.documentReads,
        readsBefore,
        reason: 'a suppressed echo must not spend a read either',
      );
    });

    test(
      'another device changing the same document inside the window still lands',
      () async {
        final stored = await pushCalendar('Work');

        // Device B renames it immediately afterwards — inside the old
        // fifteen-second blanket window, which swallowed this entirely and
        // left the two devices diverged with nothing to redeliver it.
        final applied = await device.sync.pullForCollection(
          FirestoreCollections.calendars,
          documentIds: {'cal-1'},
          documentData: {
            'cal-1': {...stored, 'name': 'Home', 'version': 99},
          },
        );

        expect(applied, isTrue);
        expect((await device.calendars.getCalendar('cal-1'))?.name, 'Home');
      },
    );

    test('a journal save suppresses its own echo too', () async {
      // The path finding #11 called the largest source of avoidable reads:
      // every journal, dream, todo, study, workout and LeetCode save marked
      // itself only *after* awaiting the write, by which time the snapshot
      // listener had already been and gone.
      await device.journals.upsertEntry(entry());
      device.sync.pushJournalEntryNow(entry());
      await pumpEventQueue();

      final stored = (await server.getDocument(
        FirestoreCollections.journalEntries,
        'entry-1',
      ))!;
      final opsBefore = server.operationQueries;

      final applied = await device.sync.pullForCollection(
        FirestoreCollections.journalEntries,
        documentIds: {'entry-1'},
        documentData: {'entry-1': stored},
      );

      expect(applied, isFalse);
      expect(
        server.operationQueries,
        opsBefore,
        reason: 'a suppressed echo must not spend the CRDT query either',
      );
    });

    test('the server confirming our write is still our echo', () async {
      final stored = await pushCalendar('Work');

      // Firestore delivers one write twice: from the local cache, then again
      // once the server has filled in its write time — same content both times.
      for (final delivery in ['local cache', 'server confirmation']) {
        final applied = await device.sync.pullForCollection(
          FirestoreCollections.calendars,
          documentIds: {'cal-1'},
          documentData: {'cal-1': stored},
        );
        expect(applied, isFalse, reason: 'the $delivery delivery');
      }
    });

    test('an echo is ours whatever order its nested keys come back in', () async {
      // Firestore returns every map sorted by key. A ranking entry nests two —
      // its field values, and field stamps kept in the order they were set —
      // so its echo never matched, and every score save reloaded the app twice.
      final parent = RankingParent(
        id: 'parent-1',
        categoryId: 'category-1',
        title: 'Show',
        overallScore: 8,
        fieldValues: const {'field-1': RankingFieldValue(score: 3, notes: 'x')},
        fieldUpdatedAt: {
          'title': now,
          'overallScore': now,
          'fv:field-1:score': now,
        },
        createdAt: now,
        updatedAt: now,
      );
      await DriftRankingRepository(device.db).upsertParent(parent);
      device.sync.pushRankingParent(parent);
      await pumpEventQueue();
      final stored = (await server.getDocument(
        FirestoreCollections.rankingParents,
        'parent-1',
      ))!;

      Object? sortedKeys(Object? value) => switch (value) {
        Map() => {
          for (final key in value.keys.cast<String>().toList()..sort())
            key: sortedKeys(value[key]),
        },
        List() => [for (final item in value) sortedKeys(item)],
        _ => value,
      };

      final applied = await device.sync.pullForCollection(
        FirestoreCollections.rankingParents,
        documentIds: {'parent-1'},
        documentData: {'parent-1': sortedKeys(stored)! as Map<String, dynamic>},
      );
      expect(applied, isFalse);
    });

    test(
      'an earlier write confirmed after the next one is marked is still ours',
      () async {
        // Back-to-back uploads on a slow network: the server's confirmation of
        // the first write arrives once the second has already been marked.
        // Compared against only the newest mark, it read as a foreign edit,
        // dropped the mark, and the second write's own echo then reloaded
        // every provider too.
        final first = await pushCalendar('Work');
        final second = await pushCalendar('Home');

        for (final (label, stored) in [
          ('the earlier write', first),
          ('the later write', second),
        ]) {
          final applied = await device.sync.pullForCollection(
            FirestoreCollections.calendars,
            documentIds: {'cal-1'},
            documentData: {'cal-1': stored},
          );
          expect(applied, isFalse, reason: '$label is our own echo');
        }
        expect((await device.calendars.getCalendar('cal-1'))?.name, 'Home');
      },
    );

    test(
      'content of an older write arriving after a newer echo is not ours',
      () async {
        // Another device writing back what our first push said — re-uploading
        // what it pulled, or toggling back — once our second push has been
        // confirmed. Matched against the stale first mark, it was skipped and
        // the devices diverged.
        final first = await pushCalendar('Work');
        final second = await pushCalendar('Home');

        await device.sync.pullForCollection(
          FirestoreCollections.calendars,
          documentIds: {'cal-1'},
          documentData: {'cal-1': second},
        );
        final applied = await device.sync.pullForCollection(
          FirestoreCollections.calendars,
          documentIds: {'cal-1'},
          documentData: {'cal-1': first},
        );

        expect(applied, isTrue);
      },
    );

    test(
      'a delivery matching two pushes clears the marks between them',
      () async {
        // Done, undone, done again while a pull was running: the listener
        // keeps only the newest copy, so only the last push is delivered. Taken
        // as the first push, the undone mark between them survived and
        // swallowed another device undoing it for real.
        final first = await pushCalendar('Work');
        final undone = await pushCalendar('Home');
        final last = await pushCalendar('Work');
        expect(last, first, reason: 'the two pushes carry the same content');

        final echoed = await device.sync.pullForCollection(
          FirestoreCollections.calendars,
          documentIds: {'cal-1'},
          documentData: {'cal-1': last},
        );
        expect(echoed, isFalse);

        final applied = await device.sync.pullForCollection(
          FirestoreCollections.calendars,
          documentIds: {'cal-1'},
          documentData: {'cal-1': undone},
        );
        expect(applied, isTrue);
      },
    );

    test(
      'a foreign edit clears our marks, so reverting to our content lands',
      () async {
        // Another device edits, then undoes back to what we pushed. The leftover
        // mark matched the undo and skipped it, leaving us on the edit.
        final stored = await pushCalendar('Work');

        final edited = await device.sync.pullForCollection(
          FirestoreCollections.calendars,
          documentIds: {'cal-1'},
          documentData: {
            'cal-1': {...stored, 'name': 'Home', 'version': 99},
          },
        );
        expect(edited, isTrue);

        final reverted = await device.sync.pullForCollection(
          FirestoreCollections.calendars,
          documentIds: {'cal-1'},
          documentData: {'cal-1': stored},
        );
        expect(reverted, isTrue);
      },
    );

    test('a mark kept after its echo does not eat the next change', () async {
      final stored = await pushCalendar('Work');

      await device.sync.pullForCollection(
        FirestoreCollections.calendars,
        documentIds: {'cal-1'},
        documentData: {'cal-1': stored},
      );

      // The mark outlives its echo, for the server's redelivery of the same
      // content, but a different document after it is still not ours.
      final applied = await device.sync.pullForCollection(
        FirestoreCollections.calendars,
        documentIds: {'cal-1'},
        documentData: {
          'cal-1': {...stored, 'name': 'Home', 'version': 99},
        },
      );

      expect(applied, isTrue);
      expect((await device.calendars.getCalendar('cal-1'))?.name, 'Home');
    });

    test(
      'an expired mark is not an echo, even before a sweep drops it',
      () async {
        var at = Duration.zero;
        device.sync.echoClock = () => at;
        final stored = await pushCalendar('Work');

        // No write since, so no sweep has run: the pull ages the mark itself.
        at = const Duration(seconds: 16);
        final applied = await device.sync.pullForCollection(
          FirestoreCollections.calendars,
          documentIds: {'cal-1'},
          documentData: {'cal-1': stored},
        );

        expect(applied, isTrue);
      },
    );

    test(
      'a write held offline past the window is still ours once confirmed',
      () async {
        // Wi-Fi off while typing: Firestore holds the write until the network
        // is back and confirms it then. Aged from the mark, the confirmation
        // read as another device's edit, and an entry open in the editor had
        // that "edit" injected into text that already held it — doubled.
        var at = Duration.zero;
        device.sync.echoClock = () => at;
        server.holdWrites = Completer<void>();
        final pushed = pushCalendar('Work');
        await pumpEventQueue();
        expect(device.sync.selfEchoMarkCount, 1, reason: 'marked, write held');

        at = const Duration(minutes: 5);
        server.holdWrites!.complete();
        final stored = await pushed;

        at += const Duration(seconds: 14);
        final applied = await device.sync.pullForCollection(
          FirestoreCollections.calendars,
          documentIds: {'cal-1'},
          documentData: {'cal-1': stored},
        );
        expect(applied, isFalse);
      },
    );

    test('a write that timed out is still ours once confirmed', () async {
      // Offline past the write gate's timeout: it stops waiting, but Firestore
      // keeps the write and confirms it when the network is back.
      var at = Duration.zero;
      device.sync.echoClock = () => at;
      server.timeOutWrites = true;
      try {
        await pushCalendar('Work');
      } on TimeoutException {
        // What the gate throws; the write is still queued.
      }
      server.timeOutWrites = false;
      final stored = (await server.getDocument(
        FirestoreCollections.calendars,
        'cal-1',
      ))!;

      at = const Duration(minutes: 5);
      final applied = await device.sync.pullForCollection(
        FirestoreCollections.calendars,
        documentIds: {'cal-1'},
        documentData: {'cal-1': stored},
      );
      expect(applied, isFalse);
    });

    test('expired marks are swept at most once a window', () async {
      // Marks for documents that are never pulled back — a signed-out session —
      // are only ever dropped by the sweep a write runs.
      var at = Duration.zero;
      device.sync.echoClock = () => at;
      Future<void> pushAt(int seconds, String id) {
        at = Duration(seconds: seconds);
        return pushCalendar('Work', id: id);
      }

      await pushAt(0, 'cal-a');
      await pushAt(1, 'cal-b');
      await pushAt(15, 'cal-c');
      expect(device.sync.selfEchoMarkCount, 2, reason: 'cal-a swept at 15s');

      await pushAt(20, 'cal-d');
      expect(
        device.sync.selfEchoMarkCount,
        3,
        reason: 'cal-b expired at 16s, but the last sweep was only 5s ago',
      );

      await pushAt(30, 'cal-e');
      expect(
        device.sync.selfEchoMarkCount,
        2,
        reason: 'cal-b and cal-c swept at 30s',
      );
    });

    group('with the perf stall log on', () {
      final logger = PerfStallLogger.instance;
      final defaultDirectory = PerfStallLogger.directory;

      setUpAll(TestWidgetsFlutterBinding.ensureInitialized);

      setUp(() {
        final dir = Directory.systemTemp.createTempSync('echo_breadcrumbs');
        PerfStallLogger.directory = () async => dir.path;
        addTearDown(() async {
          await logger.setEnabled(false);
          // Let the queued "stopped" line land before the directory goes.
          await logger.readLog();
          PerfStallLogger.directory = defaultDirectory;
          dir.deleteSync(recursive: true);
        });
      });

      Future<String> mismatchBreadcrumb(Map<String, dynamic> stored) async {
        await device.sync.pullForCollection(
          FirestoreCollections.calendars,
          documentIds: {'cal-1'},
          documentData: {
            'cal-1': {...stored, 'name': 'Home', 'version': 99},
          },
        );
        return logger.breadcrumbMessages.singleWhere(
          (message) => message.startsWith('echo MISMATCH'),
        );
      }

      test('a change after our marks expired says so', () async {
        await logger.setEnabled(true);
        var at = Duration.zero;
        device.sync.echoClock = () => at;
        final stored = await pushCalendar('Work');

        at = const Duration(seconds: 16);
        await device.sync.pullForCollection(
          FirestoreCollections.calendars,
          documentIds: {'cal-1'},
          documentData: {'cal-1': stored},
        );

        expect(
          logger.breadcrumbMessages,
          contains(startsWith('remote change after our echo marks expired')),
        );
      });

      test('a mismatch names the fields that differ', () async {
        await logger.setEnabled(true);
        final stored = await pushCalendar('Work');

        expect(
          await mismatchBreadcrumb(stored),
          contains('name: pushed "Work" (String), got "Home" (String)'),
        );
      });

      test(
        'a mark made before logging was on still logs its mismatch',
        () async {
          final stored = await pushCalendar('Work');
          await logger.setEnabled(true);

          expect(
            await mismatchBreadcrumb(stored),
            contains('marked before logging was on'),
          );
        },
      );
    });
  });

  group('live sync reuses the snapshot payload (finding #12)', () {
    test('a pull given the document spends no extra read', () async {
      final server = _CountingSyncRepository();
      final device = _Device(server, 'device-a');
      addTearDown(device.close);

      await device.calendars.upsertCalendar(
        Calendar(id: 'cal-1', name: 'Work', createdAt: now, updatedAt: now),
      );
      await device.settle();

      final stored = await server.getDocument(
        FirestoreCollections.calendars,
        'cal-1',
      );
      final readsBefore = server.documentReads;

      // A different device's edit, delivered with its payload.
      await device.sync.pullForCollection(
        FirestoreCollections.calendars,
        documentIds: {'cal-1'},
        documentData: {
          'cal-1': {...stored!, 'name': 'Home', 'version': 9},
        },
      );

      expect(server.documentReads, readsBefore);
      final local = await device.calendars.getCalendar('cal-1');
      expect(local?.name, 'Home');
    });
  });

  group('operation log is only kept where it is read (finding #13)', () {
    test('a journal entry still writes one', () async {
      final server = _CountingSyncRepository();
      final device = _Device(server, 'device-a');
      addTearDown(device.close);

      await device.journals.upsertEntry(entry());
      device.sync.pushJournalEntryNow(entry());
      await pumpEventQueue();

      expect(await server.listOperations('entry-1'), isNotEmpty);
    });

    test('a plain record writes none', () async {
      final server = _CountingSyncRepository();
      final device = _Device(server, 'device-a');
      addTearDown(device.close);

      await device.journals.upsertJournal(
        Journal(id: 'journal-1', name: 'Diary', createdAt: now, updatedAt: now),
      );
      device.sync.pushJournal(
        Journal(id: 'journal-1', name: 'Diary', createdAt: now, updatedAt: now),
      );
      await pumpEventQueue();

      expect(
        await server.listOperations('journal-1'),
        isEmpty,
        reason: 'journals carry no collaborative text',
      );
    });

    test('every collection is classified one way or the other', () {
      expect(
        FirestoreCollections.snapshotOnly.intersection(
          FirestoreCollections.crdtBacked,
        ),
        isEmpty,
      );
      expect({
        ...FirestoreCollections.snapshotOnly,
        ...FirestoreCollections.crdtBacked,
      }, FirestoreCollections.records);
    });
  });

  group(
    'pending character operations survive a failed upload (finding #3)',
    () {
      test('they are still pending after the write throws', () {
        final session = CharacterOpSession(clientId: 'device-a');
        session.recordTextChange('', 'hi');

        final taken = session.takePendingOps();
        expect(taken, isNotEmpty);
        expect(session.takePendingOps(), isEmpty);

        session.restorePendingOps(taken);
        expect(
          session.takePendingOps().map((op) => op.id),
          taken.map((op) => op.id),
        );
      });

      test('operations recorded during the failed upload still follow', () {
        final session = CharacterOpSession(clientId: 'device-a');
        session.recordTextChange('', 'ab');
        final inFlight = session.takePendingOps();

        // The user kept typing while the upload was in the air.
        session.recordTextChange('ab', 'abc');

        session.restorePendingOps(inFlight);
        final pending = session.takePendingOps();

        expect(pending.length, 3);
        expect(
          pending.take(2).map((op) => op.id),
          inFlight.map((op) => op.id),
          reason: 'the restored operations must come first',
        );
      });
    },
  );

  group('startup purge runs after the pull (finding #8)', () {
    test(
      'an expired tombstone pulled in is removed in the same pass',
      () async {
        final server = InMemorySyncRepository();
        final device = _Device(server, 'device-a');
        addTearDown(device.close);

        final policy = const SoftDeletePolicy();
        final longGone = policy
            .purgeCutoff(DateTime.now().toUtc())
            .subtract(const Duration(days: 5));

        // Another device deleted this months ago; the tombstone is still on the
        // server and the pull will faithfully bring it back.
        await server.upsertDocument(
          FirestoreCollections.journalEntries,
          'entry-old',
          journalEntryToFirestore(
            entry(id: 'entry-old').copyWith(deletedAt: longGone),
          ),
        );

        var purgeRan = false;
        await SyncEngine(
          syncRepository: server,
          deviceId: 'device-a',
          debouncer: Debouncer(delay: Duration.zero),
        ).pullOnStartup(
          pullFromRemote: () => device.sync.pullJournalEntries(),
          purgeExpiredDeleted: () async {
            purgeRan = true;
            await device.journals.purgeExpiredDeleted(DateTime.now().toUtc());
          },
          localRefresh: () async {},
        );

        expect(purgeRan, isTrue);
        expect(
          await device.journals.getEntry('entry-old'),
          isNull,
          reason:
              'purging before the pull left the row to be re-inserted and sit '
              'there until the next launch',
        );
      },
    );
  });

  group('a restore outranks the old operation log (finding #7)', () {
    test('pushing restored records writes the text onto the log', () async {
      final server = InMemorySyncRepository();
      final device = _Device(server, 'device-a');
      addTearDown(device.close);

      // The text as it was before the accident, with a log describing it.
      await device.journals.upsertEntry(entry(body: 'the original body'));
      device.sync.recordJournalTextChange(
        entryId: 'entry-1',
        before: '',
        after: 'the original body',
      );
      device.sync.pushJournalEntryNow(entry(body: 'the original body'));
      await pumpEventQueue();
      expect(await server.listOperations('entry-1'), isNotEmpty);

      // The restore writes the recovered row and uploads it.
      final restored = entry(body: 'recovered from backup');
      await device.journals.upsertEntry(restored, recordLocalActivity: false);
      await device.sync.pushRestoredRecords(
        FirestoreCollections.journalEntries,
        [restored],
      );

      // The pull that used to undo the recovery.
      await device.sync.pullJournalEntries();
      expect(
        (await device.journals.getEntry('entry-1'))?.body,
        'recovered from backup',
      );
    });
  });

  test('a restore larger than one batch uploads every record', () async {
    final server = InMemorySyncRepository();
    final device = _Device(server, 'device-a');
    addTearDown(device.close);

    final restored = [
      for (var i = 0; i < 40; i++) entry(id: 'entry-$i', body: 'body $i'),
    ];
    for (final record in restored) {
      await device.journals.upsertEntry(record, recordLocalActivity: false);
    }
    await device.sync.pushRestoredRecords(
      FirestoreCollections.journalEntries,
      restored,
    );

    for (var i = 0; i < 40; i++) {
      final doc = await server.getDocument(
        FirestoreCollections.journalEntries,
        'entry-$i',
      );
      expect(doc?['body'], 'body $i');
      expect(await server.listOperations('entry-$i'), isNotEmpty);
    }
  });

  test('a Search save over an open session survives a pull landing while '
      'the log is fetched', () async {
    final server = _CountingSyncRepository();
    final device = _Device(server, 'device-a');
    addTearDown(device.close);

    // Typed and sent: the session holds the log's text, nothing pending.
    await device.journals.upsertEntry(entry());
    device.sync.recordJournalTextChange(
      entryId: 'entry-1',
      before: '',
      after: 'hello',
    );
    device.sync.pushJournalEntryNow(entry());
    await pumpEventQueue();

    // The Search popup saves the row, then publishes it.
    final edited = entry().copyWith(body: 'edited in search');
    await device.journals.upsertEntry(edited, recordLocalActivity: false);
    // A change from elsewhere lands while the log is fetched (not this
    // device's own echo, which a pull skips).
    server.beforeNextListOperations = () async {
      final doc = (await server.getDocument(
        FirestoreCollections.journalEntries,
        'entry-1',
      ))!;
      await device.sync.pullForCollection(
        FirestoreCollections.journalEntries,
        documentIds: {'entry-1'},
        documentData: {
          'entry-1': {...doc, 'title': 'Retitled elsewhere'},
        },
      );
    };
    await device.sync.forceOverwriteJournalEntryText(edited);

    expect(
      (await device.journals.getEntry('entry-1'))?.body,
      'edited in search',
    );
  });

  test('a Search save over an open session uploads a log that spells the newer '
      'row an autosave wrote meanwhile', () async {
    final server = _CountingSyncRepository();
    final device = _Device(server, 'device-a');
    addTearDown(device.close);
    await device.journals.upsertEntry(entry());
    device.sync.recordJournalTextChange(
      entryId: 'entry-1',
      before: '',
      after: 'hello',
    );
    device.sync.pushJournalEntryNow(entry());
    await pumpEventQueue();

    final edited = entry().copyWith(body: 'edited in search');
    await device.journals.upsertEntry(edited, recordLocalActivity: false);
    // The editor's autosave lands while the log is fetched.
    server.beforeNextListOperations = () =>
        device.sync.saveJournalEntryThenScheduleUpload(
          entryId: 'entry-1',
          saveLocal: () async => device.journals.upsertEntry(
            (await device.journals.getEntry(
              'entry-1',
            ))!.copyWith(body: 'typed in the editor'),
          ),
        );
    await device.sync.forceOverwriteJournalEntryText(edited);
    await pumpEventQueue();

    expect(
      (await device.journals.getEntry('entry-1'))?.body,
      'typed in the editor',
    );
    // Another device rebuilds the text from the log.
    final other = _Device(server, 'device-b');
    addTearDown(other.close);
    await other.sync.pullForCollection(FirestoreCollections.journalEntries);
    expect(
      (await other.journals.getEntry('entry-1'))?.body,
      'typed in the editor',
    );
  });

  group('permanent delete clears the right operations (finding #16)', () {
    test('a legacy-id journal deletes its own log', () async {
      final server = InMemorySyncRepository();
      final device = _Device(server, 'device-a');
      addTearDown(device.close);

      // Operations are filed under the Firestore id, which for this collection
      // is not the local id.
      const localId = 'journal-1';
      final firestoreId = firestoreDocumentIdForLocal(
        FirestoreCollections.journals,
        localId,
      );
      await server.appendOperation(
        SyncOperation(
          id: 'op-1',
          documentId: firestoreId,
          sequence: 1,
          payload: '{}',
          deviceId: 'device-a',
          timestamp: now,
        ),
      );

      final deleted = await device.sync.permanentlyDeleteFromRemote(
        collection: FirestoreCollections.journals,
        documentId: localId,
      );

      expect(deleted, 1);
      expect(await server.listOperations(firestoreId), isEmpty);
    });
  });

  // BUG-239: the cloud keeps whichever upload lands last, whatever its
  // stamps. A device whose later note lost that race kept it locally and never
  // sent it again, so it and the cloud disagreed for good.
  test('a dream note that outranks the cloud copy is sent again', () async {
    final server = InMemorySyncRepository();
    final a = _Device(server, 'device-a');
    addTearDown(a.close);
    final earlier = DateTime.utc(2026, 8, 14, 12, 0, 1);
    final later = DateTime.utc(2026, 8, 14, 12, 0, 2);
    final mine = dream(
      'Dream body stays.',
    ).copyWith(notes: 'note by A', version: 1, bumpVersion: false);
    await a.dreams.upsertEntry(
      DreamEntry(
        id: mine.id,
        title: mine.title,
        body: mine.body,
        notes: mine.notes,
        entryDate: mine.entryDate,
        createdAt: mine.createdAt,
        updatedAt: later,
        version: 1,
      ),
    );
    // B's earlier note, uploaded after A's.
    final theirs = DreamEntry(
      id: mine.id,
      title: mine.title,
      body: mine.body,
      notes: 'note by B',
      entryDate: mine.entryDate,
      createdAt: mine.createdAt,
      updatedAt: earlier,
      version: 1,
    );
    await server.upsertDocument(
      FirestoreCollections.dreamEntries,
      'doc-1',
      dreamEntryToFirestore(theirs),
    );

    await a.sync.pullForCollection(
      FirestoreCollections.dreamEntries,
      documentIds: {'doc-1'},
      documentData: {
        'doc-1': (await server.getDocument(
          FirestoreCollections.dreamEntries,
          'doc-1',
        ))!,
      },
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect((await a.dreams.getEntry('doc-1'))?.notes, 'note by A');
    final cloud = await server.getDocument(
      FirestoreCollections.dreamEntries,
      'doc-1',
    );
    expect(cloud?['notes'], 'note by A');
  });

  // BUG-239: both devices' saves landed on the same clock tick, so every copy
  // carried the same version and `updatedAt`. The remote copy won such a tie,
  // so each device took the other's note and they never agreed.
  for (final lastUpload in ['A', 'B']) {
    test('dream notes saved at the same stamps converge '
        '($lastUpload uploaded last)', () async {
      final server = InMemorySyncRepository();
      final a = _Device(server, 'device-a');
      final b = _Device(server, 'device-b');
      addTearDown(a.close);
      addTearDown(b.close);
      final stamp = DateTime.utc(2026, 8, 14, 12, 0, 1);
      DreamEntry copy(String notes) => DreamEntry(
        id: 'doc-1',
        title: 'Dream',
        body: 'Dream body stays.',
        notes: notes,
        entryDate: stamp,
        createdAt: stamp,
        updatedAt: stamp,
        version: 1,
      );
      final first = lastUpload == 'A' ? b : a;
      final last = lastUpload == 'A' ? a : b;
      final firstNote = lastUpload == 'A' ? 'note by B' : 'note by A';
      await a.dreams.upsertEntry(copy('note by A'));
      await b.dreams.upsertEntry(copy('note by B'));

      Future<void> pull(_Device device) async {
        await device.sync.pullForCollection(
          FirestoreCollections.dreamEntries,
          documentIds: {'doc-1'},
          documentData: {
            'doc-1': (await server.getDocument(
              FirestoreCollections.dreamEntries,
              'doc-1',
            ))!,
          },
        );
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }

      // The first upload lands and the other device takes it in; then that
      // device's own upload, sent with its own note, lands over it. Each then
      // sees whatever the cloud holds, until nothing moves.
      first.sync.pushDreamEntryNow(copy(firstNote));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await pull(last);
      last.sync.pushDreamEntryNow(copy('note by $lastUpload'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await pull(first);
      await pull(last);
      await pull(first);

      final cloud = await server.getDocument(
        FirestoreCollections.dreamEntries,
        'doc-1',
      );
      final notesA = (await a.dreams.getEntry('doc-1'))?.notes;
      final notesB = (await b.dreams.getEntry('doc-1'))?.notes;
      expect(notesA, notesB);
      expect(cloud?['notes'], notesA);
    });
  }

  // BUG-239, seen in the app: one device's operation was sent last, so the log
  // resolves to its copy, but the other's document write landed last, so the
  // cloud document holds the other copy. The device whose write landed last
  // never hears of the other's (its own pending write hid it), and a pull that
  // read only the log found nothing to do.
  for (final landedLast in ['A', 'B']) {
    test('a dream note the operation log and the document disagree on '
        'converges ($landedLast landed last)', () async {
      final server = InMemorySyncRepository();
      final a = _Device(server, 'device-a');
      final b = _Device(server, 'device-b');
      addTearDown(a.close);
      addTearDown(b.close);
      final stamp = DateTime.utc(2026, 8, 14, 12, 0, 1);
      DreamEntry copy(String notes) => DreamEntry(
        id: 'doc-1',
        title: 'Dream',
        body: 'Dream body stays.',
        notes: notes,
        entryDate: stamp,
        createdAt: stamp,
        updatedAt: stamp,
        version: 1,
      );
      await a.dreams.upsertEntry(copy('note by A'));
      await b.dreams.upsertEntry(copy('note by B'));
      final sentFirst = landedLast == 'A' ? a : b;
      final sentLast = landedLast == 'A' ? b : a;
      sentFirst.sync.pushDreamEntryNow(copy('note by $landedLast'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      sentLast.sync.pushDreamEntryNow(
        copy(landedLast == 'A' ? 'note by B' : 'note by A'),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      // The first device's document write lands after the other's.
      await server.upsertDocument(
        FirestoreCollections.dreamEntries,
        'doc-1',
        dreamEntryToFirestore(copy('note by $landedLast')),
      );

      Future<void> pull(_Device device) async {
        await device.sync.pullForCollection(
          FirestoreCollections.dreamEntries,
          documentIds: {'doc-1'},
          documentData: {
            'doc-1': (await server.getDocument(
              FirestoreCollections.dreamEntries,
              'doc-1',
            ))!,
          },
        );
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }

      // Only the device whose write landed first hears of the other's.
      await pull(sentLast);
      await pull(sentFirst);
      await pull(sentLast);

      final cloud = await server.getDocument(
        FirestoreCollections.dreamEntries,
        'doc-1',
      );
      final notesA = (await a.dreams.getEntry('doc-1'))?.notes;
      final notesB = (await b.dreams.getEntry('doc-1'))?.notes;
      expect(notesA, notesB);
      expect(cloud?['notes'], notesA);
    });
  }

  group('an open editor merges remote text through its session', () {
    late _CountingSyncRepository server;
    late _Device a;
    late _Device b;

    setUp(() {
      server = _CountingSyncRepository();
      a = _Device(server, 'device-a');
      b = _Device(server, 'device-b');
    });

    tearDown(() async {
      await a.close();
      await b.close();
    });

    /// Every kind of text two devices edit together, as its editor and its
    /// saves reach sync. The document is always `doc-1`.
    final kinds = [
      _TextKind(
        name: 'journal body',
        collection: FirestoreCollections.journalEntries,
        saveLocally: (device, text) =>
            device.journals.upsertEntry(entry(id: 'doc-1', body: text)),
        upload: (device, text) async =>
            device.sync.pushJournalEntryNow(entry(id: 'doc-1', body: text)),
        record: (device, before, after) => device.sync.recordJournalTextChange(
          entryId: 'doc-1',
          before: before,
          after: after,
        ),
      ),
      _TextKind(
        name: 'dream body',
        collection: FirestoreCollections.dreamEntries,
        saveLocally: (device, text) => device.dreams.upsertEntry(dream(text)),
        upload: (device, text) async =>
            device.sync.pushDreamEntryNow(dream(text)),
        record: (device, before, after) => device.sync.recordDreamTextChange(
          entryId: 'doc-1',
          before: before,
          after: after,
        ),
      ),
      _TextKind(
        name: 'todo notes',
        collection: FirestoreCollections.todoTasks,
        saveLocally: (device, text) => device.todos.upsertTask(task(text)),
        upload: (device, text) => device.sync.pushTodoTaskNow(task(text)),
        record: (device, before, after) => device.sync.recordTodoNotesChange(
          taskId: 'doc-1',
          before: before,
          after: after,
        ),
      ),
    ];
    final journal = kinds.first;

    /// Opens doc-1 on [device] the way its page does.
    Future<_Editor> openEditor(
      _Device device,
      _TextKind kind,
      String text,
    ) async {
      await kind.saveLocally(device, text);
      await device.sync.prepareEditingSession(
        collection: kind.collection,
        documentId: 'doc-1',
        initialText: text,
      );
      device.sync.setDocumentEditing(
        collection: kind.collection,
        documentId: 'doc-1',
        isEditing: true,
      );
      final editor = _Editor(
        device,
        (before, after) => kind.record(device, before, after),
        text,
      );
      device.sync.addPendingTextMergeListener(
        collection: kind.collection,
        documentId: 'doc-1',
        listener: editor.onMerge,
      );
      return editor;
    }

    /// Saves and uploads what [editor] shows, as an autosave would.
    Future<void> save(_Editor editor, _TextKind kind) async {
      await kind.saveLocally(editor.device, editor.text);
      await kind.upload(editor.device, editor.text);
      await pumpEventQueue();
    }

    /// What the snapshot listener hands [device] for doc-1.
    Future<bool> deliver(_Device device, String collection) async =>
        device.sync.pullForCollection(
          collection,
          documentIds: {'doc-1'},
          documentData: {
            'doc-1': (await server.getDocument(collection, 'doc-1'))!,
          },
        );

    for (final kind in kinds) {
      test(
        '${kind.name}: our own write coming back unrecognised does not double '
        'the text',
        () async {
          // Wi-Fi off, or a restart in between: the confirmation of our own
          // upload arrives with no echo mark to recognise it by.
          var at = Duration.zero;
          a.sync.echoClock = () => at;
          final editor = await openEditor(a, kind, 'hello');
          await save(editor, kind);
          at = const Duration(hours: 1);
          // Leaves "hello" as the last remote text seen.
          await deliver(a, kind.collection);

          editor.type(' world');
          await save(editor, kind);
          editor.type('!!'); // Typed after that upload, not sent yet.

          at = const Duration(hours: 2);
          await deliver(a, kind.collection);

          expect(editor.text, 'hello world!!');
        },
      );

      test(
        '${kind.name}: started empty, its first upload coming back late does '
        'not copy the text in again ahead of itself',
        () async {
          // The "I'm Free!" entry (10-08): the last remote text seen was the
          // new entry's "", and the upload made while typing paused at `"As`
          // came back unrecognised after more was typed. Diffed from "", all
          // of it went in again at the start: P + P + C.
          var at = Duration.zero;
          a.sync.echoClock = () => at;
          final editor = await openEditor(a, kind, '');
          await save(editor, kind);
          at = const Duration(hours: 1);
          await deliver(a, kind.collection);

          editor.type('the question only stated "As');
          await save(editor, kind);
          editor.type('sume 2 students"');
          // The autosave stores it at once; the upload is what lags.
          await kind.saveLocally(a, editor.text);

          at = const Duration(hours: 2);
          await deliver(a, kind.collection);

          expect(editor.text, 'the question only stated "Assume 2 students"');
        },
      );
    }

    test("another device's text lands once, and the caret stays put", () async {
      final editor = await openEditor(a, journal, 'hello world');
      await save(editor, journal);
      editor.value = const TextEditingValue(
        text: 'hello world',
        selection: TextSelection.collapsed(offset: 5),
      );

      final other = await openEditor(b, journal, 'hello world');
      other.type('Hi, ', at: 0);
      other.type(', friend', at: other.text.length);
      await save(other, journal);

      await deliver(a, journal.collection);

      expect(editor.text, 'Hi, hello world, friend');
      expect(
        editor.value.selection,
        const TextSelection.collapsed(offset: 9),
        reason: 'still after "hello": moved by the insert before it only',
      );
      expect(
        await a.sync.applyPendingJournalEntryTextMerge(
          entryId: 'doc-1',
          currentLocalText: editor.text,
        ),
        isNull,
        reason: 'applied live, so the final flush must not apply it again',
      );
    });

    /// [device] restores doc-1's journal body to [text], as a backup restore
    /// writes the row and then uploads it.
    Future<void> restore(_Device device, String text) async {
      final current = (await device.journals.getEntry('doc-1'))!;
      final restored = current.copyWith(body: text, bumpVersion: true);
      await device.journals.upsertEntry(restored, recordLocalActivity: false);
      await device.sync.pushRestoredRecords(
        FirestoreCollections.journalEntries,
        [restored],
      );
      await pumpEventQueue();
    }

    void close(_Device device) => device.sync.setDocumentEditing(
      collection: journal.collection,
      documentId: 'doc-1',
      isEditing: false,
    );

    Future<String?> body(_Device device) async =>
        (await device.journals.getEntry('doc-1'))?.body;

    /// Opens doc-1 on [device] over the row it already holds, as the page
    /// does after a pull: unlike [openEditor], nothing is written first.
    Future<_Editor> reopen(_Device device) async {
      final text = (await body(device))!;
      await device.sync.prepareEditingSession(
        collection: journal.collection,
        documentId: 'doc-1',
        initialText: text,
      );
      device.sync.setDocumentEditing(
        collection: journal.collection,
        documentId: 'doc-1',
        isEditing: true,
      );
      final editor = _Editor(
        device,
        (before, after) => journal.record(device, before, after),
        text,
      );
      device.sync.addPendingTextMergeListener(
        collection: journal.collection,
        documentId: 'doc-1',
        listener: editor.onMerge,
      );
      return editor;
    }

    /// An autosave of [editor] at the row's own version.
    Future<void> autosave(_Editor editor) async {
      final row = (await editor.device.journals.getEntry('doc-1'))!;
      final saved = row.copyWith(body: editor.text, bumpVersion: false);
      await editor.device.journals.upsertEntry(saved);
      editor.device.sync.pushJournalEntryNow(saved);
      await pumpEventQueue();
    }

    test('a restore is written onto the log, so typing elsewhere afterwards '
        'keeps the restored text on every device (BUG-270)', () async {
      await a.journals.upsertEntry(
        entry(id: 'doc-1', body: 'body 01').copyWith(bumpVersion: true),
      );
      final editor = await reopen(a);
      await autosave(editor);
      editor.type(' AFTERX');
      await save(editor, journal);
      close(a);
      await deliver(b, journal.collection);

      await restore(a, 'body 01');
      expect(await server.listOperations('doc-1'), isNotEmpty);
      await deliver(b, journal.collection);
      expect(await body(b), 'body 01');

      final other = await reopen(b);
      other.type(' bkeep');
      await autosave(other);
      await deliver(a, journal.collection);
      expect(await body(a), 'body 01 bkeep');

      // A device that signs in later builds the text from the cloud.
      final c = _Device(server, 'device-c');
      addTearDown(c.close);
      await deliver(c, journal.collection);
      expect(await body(c), 'body 01 bkeep');
    });

    test('an editor open on another device takes the restored text, and its '
        'typing adds to it (BUG-271)', () async {
      await a.journals.upsertEntry(
        entry(id: 'doc-1', body: 'body 02').copyWith(bumpVersion: true),
      );
      final editor = await reopen(a);
      await autosave(editor);
      close(a);
      await deliver(b, journal.collection);
      final other = await reopen(b);
      other.type(' AFTERB');
      await autosave(other);
      await deliver(a, journal.collection);

      await restore(a, 'body 02');
      await deliver(b, journal.collection);
      expect(other.text, 'body 02');

      other.type(' bkeep');
      await autosave(other);
      await deliver(a, journal.collection);
      expect(await body(a), 'body 02 bkeep');
      expect(
        (await server.getDocument(journal.collection, 'doc-1'))?['body'],
        'body 02 bkeep',
      );
    });

    test('typing that meets a restore merges with it, and the devices end '
        'agreeing (BUG-272)', () async {
      await a.journals.upsertEntry(
        entry(id: 'doc-1', body: 'body 01').copyWith(bumpVersion: true),
      );
      final editor = await reopen(a);
      await autosave(editor);
      close(a);
      await deliver(b, journal.collection);
      final other = await reopen(b);
      other.type(' AFTERX');
      await autosave(other);
      await deliver(a, journal.collection);

      // Typed on B before it hears of the restore, and sent after it.
      other.type(' bconc');
      await restore(a, 'body 01');
      final restoredDoc = (await server.getDocument(
        journal.collection,
        'doc-1',
      ))!;
      await autosave(other);
      await b.sync.pullForCollection(
        journal.collection,
        documentIds: {'doc-1'},
        documentData: {'doc-1': restoredDoc},
      );
      await deliver(a, journal.collection);
      expect(other.text, 'body 01 bconc');
      expect(await body(a), 'body 01 bconc');

      // B keeps typing: A follows, and the copies agree.
      other.type(' bafter');
      await autosave(other);
      await deliver(a, journal.collection);
      expect(await body(a), 'body 01 bconc bafter');
      final cloud = (await server.getDocument(journal.collection, 'doc-1'))!;
      expect(cloud['body'], 'body 01 bconc bafter');
      expect(
        (await a.journals.getEntry('doc-1'))!.version,
        (await b.journals.getEntry('doc-1'))!.version,
      );
    });

    test('remote typing an editor on the restoring device had not taken yet '
        'is not merged back over the restore (BUG-272, seen in the app)', () async {
      await a.journals.upsertEntry(
        entry(id: 'doc-1', body: 'body 01').copyWith(bumpVersion: true),
      );
      final editor = await reopen(a);
      await autosave(editor);
      await deliver(b, journal.collection);
      // A's editor stays open, but is not taking merges as they arrive.
      editor.takesMerges = false;
      final other = await reopen(b);
      other.type(' bkeep');
      await autosave(other);
      await deliver(a, journal.collection);

      await restore(a, 'body 01');

      expect(
        await a.sync.applyPendingJournalEntryTextMerge(
          entryId: 'doc-1',
          currentLocalText: 'body 01',
        ),
        isNull,
        reason: 'typing the restore replaced came back through the buffer',
      );
    });

    test('a restore over a log with no characters yet does not add a second '
        'copy of the text an editor elsewhere seeded (BUG-282)', () async {
      // An entry written without an editor (an import, a seed) has no
      // characters in its log. B's editor seeds its text under shared ids;
      // A's restore recorded the same text from nothing, under fresh ids, and
      // the two copies interleaved on every device.
      await a.journals.upsertEntry(
        entry(id: 'doc-1', body: 'body 01').copyWith(bumpVersion: true),
      );
      a.sync.pushJournalEntryNow((await a.journals.getEntry('doc-1'))!);
      await pumpEventQueue();
      await deliver(b, journal.collection);
      final other = await reopen(b);
      for (final ch in ' bone btwo'.split('')) {
        other.type(ch);
      }

      await restore(a, 'body 01');
      await autosave(other);
      await deliver(b, journal.collection);
      await autosave(other);
      await deliver(a, journal.collection);

      expect(other.text, 'body 01 bone btwo');
      expect(await body(a), 'body 01 bone btwo');
      expect(await body(b), 'body 01 bone btwo');
    });

    test('changes left for the flush all land, not just the last', () async {
      final editor = await openEditor(a, journal, 'hello world');
      await save(editor, journal);
      editor.takesMerges = false;

      final other = await openEditor(b, journal, 'hello world');
      other.type('Hi, ', at: 0);
      await save(other, journal);
      await deliver(a, journal.collection);
      other.type(', friend', at: other.text.length);
      await save(other, journal);
      await deliver(a, journal.collection);

      expect(
        (await a.sync.applyPendingJournalEntryTextMerge(
          entryId: 'doc-1',
          currentLocalText: editor.text,
        ))?.body,
        'Hi, hello world, friend',
      );
    });

    test(
      'a caret after our character stays there when theirs shares its spot',
      () async {
        // Both devices type after "hello" at once: the two characters get the
        // same fractional position, told apart only by id.
        final editor = await openEditor(a, journal, 'hello world');
        await save(editor, journal);
        final other = await openEditor(b, journal, 'hello world');

        editor.type('!', at: 5);
        other.type('?', at: 5);
        await save(other, journal);

        await deliver(a, journal.collection);

        expect(editor.text, anyOf('hello!? world', 'hello?! world'));
        final caret = editor.value.selection.baseOffset;
        expect(editor.text[caret - 1], '!');
      },
    );

    test('a change the editor already shows is not merged again', () async {
      // No session, and our own typing back with a stale baseline: the
      // editor already shows it, so nothing is left for the final flush.
      await journal.saveLocally(a, 'hello');
      a.sync.setDocumentEditing(
        collection: journal.collection,
        documentId: 'doc-1',
        isEditing: true,
      );
      final editor = _Editor(a, (_, _) {}, 'hello');
      a.sync.addPendingTextMergeListener(
        collection: journal.collection,
        documentId: 'doc-1',
        listener: editor.onMerge,
      );
      await server.upsertDocument(
        journal.collection,
        'doc-1',
        journalEntryToFirestore(entry(id: 'doc-1', body: 'hello')),
      );
      await deliver(a, journal.collection);

      editor.type(' world');
      await server.upsertDocument(
        journal.collection,
        'doc-1',
        journalEntryToFirestore(
          entry(id: 'doc-1', body: 'hello world').copyWith(version: 5),
        ),
      );
      await deliver(a, journal.collection);
      editor.type('!');

      final flushed = await a.sync.applyPendingJournalEntryTextMerge(
        entryId: 'doc-1',
        currentLocalText: editor.text,
      );
      expect(flushed?.body ?? editor.text, 'hello world!');
    });

    test('an open editor nobody is typing in still shows the change', () async {
      // Focus in the title: the body is open but not being edited, so the
      // pull stores the change itself. The body kept the old text, and the
      // next keystroke there dropped the change on this device only.
      final editor = await openEditor(a, journal, 'hello world');
      await save(editor, journal);
      a.sync.setDocumentEditing(
        collection: journal.collection,
        documentId: 'doc-1',
        isEditing: false,
      );

      final other = await openEditor(b, journal, 'hello world');
      other.type('Hi, ', at: 0);
      await save(other, journal);
      await deliver(a, journal.collection);

      expect(editor.text, 'Hi, hello world');
      expect(editor.value.selection, const TextSelection.collapsed(offset: 15));

      editor.type('!');
      await save(editor, journal);
      await deliver(b, journal.collection);
      expect((await a.journals.getEntry('doc-1'))?.body, 'Hi, hello world!');
      expect(other.text, 'Hi, hello world!');
    });

    test('a document with no operation log merges its snapshot', () async {
      // The session is open, but nothing has been uploaded with operations:
      // the text is the snapshot's alone, which the session never sees.
      final editor = await openEditor(a, journal, 'hello');
      await server.upsertDocument(
        journal.collection,
        'doc-1',
        journalEntryToFirestore(entry(id: 'doc-1', body: 'hello')),
      );
      await deliver(a, journal.collection);
      await server.upsertDocument(
        journal.collection,
        'doc-1',
        journalEntryToFirestore(
          entry(id: 'doc-1', body: 'hello there').copyWith(version: 5),
        ),
      );

      await deliver(a, journal.collection);

      expect(editor.text, 'hello there');
    });

    test('BUG-220: a snapshot change to an entry just opened reaches its '
        'editor', () async {
      // Opened, and nothing pulled for it since: the buffer has no remote
      // text to diff from. It used the new text as its own baseline, saw no
      // change, and the editor kept the old text; the next keystroke then
      // uploaded it over the change.
      final editor = await openEditor(a, journal, 'hello');
      await server.upsertDocument(
        journal.collection,
        'doc-1',
        journalEntryToFirestore(
          entry(id: 'doc-1', body: 'hello there').copyWith(version: 5),
        ),
      );

      await deliver(a, journal.collection);
      expect(editor.text, 'hello there');

      editor.type('!');
      await save(editor, journal);
      expect((await a.journals.getEntry('doc-1'))?.body, 'hello there!');
    });

    test('BUG-220: an entry opened but not typed in takes a newer snapshot, '
        'and typing then keeps it', () async {
      // The entry's log holds a snapshot only, so opening it seeds a session
      // whose characters are all pending. Those counted as text this device
      // owed: the pull kept the old body under the new version, and the next
      // keystroke uploaded the old text over the other device's.
      await journal.saveLocally(a, 'hello');
      await journal.upload(a, 'hello');
      await pumpEventQueue();
      final editor = await openEditor(a, journal, 'hello');
      a.sync.setDocumentEditing(
        collection: journal.collection,
        documentId: 'doc-1',
        isEditing: false,
      );

      b.sync.pushJournalEntryNow(
        entry(id: 'doc-1', body: 'hello there').copyWith(version: 5),
      );
      await pumpEventQueue();
      await deliver(a, journal.collection);

      expect((await a.journals.getEntry('doc-1'))?.body, 'hello there');
      expect(editor.text, 'hello there');

      editor.type('!');
      await save(editor, journal);
      await deliver(b, journal.collection);
      expect((await b.journals.getEntry('doc-1'))?.body, 'hello there!');
    });

    test('BUG-220: an untouched entry taking another device\'s typing does not '
        'double it', () async {
      // Both devices opened the snapshot-only entry, so both seeded; the
      // other one typed and uploaded its seed and edit. Re-seeding here from
      // the pulled text minted a second copy of every character.
      await journal.saveLocally(a, 'hello');
      await journal.upload(a, 'hello');
      await pumpEventQueue();
      final editor = await openEditor(a, journal, 'hello');
      a.sync.setDocumentEditing(
        collection: journal.collection,
        documentId: 'doc-1',
        isEditing: false,
      );
      await deliver(b, journal.collection);
      final other = await openEditor(b, journal, 'hello');
      other.type(' there');
      await save(other, journal);

      await deliver(a, journal.collection);
      expect(editor.text, 'hello there');

      editor.type('!', at: editor.text.length);
      await save(editor, journal);
      await deliver(b, journal.collection);
      expect((await a.journals.getEntry('doc-1'))?.body, 'hello there!');
      expect(other.text, 'hello there!');
    });

    test('BUG-220: a snapshot at the same revision leaves an untouched '
        'session\'s text owed', () async {
      // The seed can hold text typed offline before a restart; only a newer
      // revision may replace it.
      final editor = await openEditor(a, journal, 'hello offline');
      a.sync.setDocumentEditing(
        collection: journal.collection,
        documentId: 'doc-1',
        isEditing: false,
      );
      await journal.upload(b, 'hello');
      await pumpEventQueue();

      await deliver(a, journal.collection);

      expect((await a.journals.getEntry('doc-1'))?.body, 'hello offline');
      expect(editor.text, 'hello offline');
    });

    test('BUG-220: our own older snapshot coming back keeps what was typed '
        'since', () async {
      final editor = await openEditor(a, journal, 'hello');
      editor.type(' X');
      await a.journals.upsertEntry(
        entry(id: 'doc-1', body: editor.text).copyWith(version: 3),
      );
      await server.upsertDocument(
        journal.collection,
        'doc-1',
        journalEntryToFirestore(
          // Stamped when it was saved, before the typing since.
          entry(id: 'doc-1', body: 'hello').copyWith(
            version: 2,
            updatedAt: now.subtract(const Duration(seconds: 5)),
          ),
        ),
      );

      await deliver(a, journal.collection);

      expect(editor.text, 'hello X');
    });

    test('BUG-421: an untouched entry deleted and restored still takes '
        'another device\'s typing', () async {
      // The delete's and the restore's uploads take the session's pending
      // seed with them, so the log holds characters from then on. Another
      // device's editor sends characters too, which land; only a bare
      // snapshot written over such a log (the audit's stand-in for a second
      // device) is outranked by them.
      await journal.saveLocally(a, 'hello');
      await journal.upload(a, 'hello');
      await pumpEventQueue();
      final editor = await openEditor(a, journal, 'hello');
      a.sync.setDocumentEditing(
        collection: journal.collection,
        documentId: 'doc-1',
        isEditing: false,
      );
      final deleted = entry(
        id: 'doc-1',
        body: 'hello',
      ).copyWith(version: 2, deletedAt: now);
      await a.journals.upsertEntry(deleted);
      a.sync.pushJournalEntryNow(deleted);
      await pumpEventQueue();
      final restored = entry(id: 'doc-1', body: 'hello').copyWith(version: 3);
      await a.journals.upsertEntry(restored);
      a.sync.pushJournalEntryNow(restored);
      await pumpEventQueue();

      await deliver(b, journal.collection);
      final other = await openEditor(b, journal, 'hello');
      other.type(' there');
      await save(other, journal);
      await deliver(a, journal.collection);

      expect((await a.journals.getEntry('doc-1'))?.body, 'hello there');
      expect(editor.text, 'hello there');
    });

    for (final kind in kinds) {
      test(
        'BUG-235: ${kind.name} with no operation log, opened and typed in '
        'on both devices before either log arrived, is not doubled',
        () async {
          // Each device seeds the stored text when the log is empty. Seeds
          // minted under each device's own id were two copies of every
          // character, and the merge kept both.
          await kind.saveLocally(a, 'hello');
          await kind.saveLocally(b, 'hello');
          final onA = await openEditor(a, kind, 'hello');
          final onB = await openEditor(b, kind, 'hello');
          onA.type(' a', at: 5);
          onB.type('b ', at: 0);
          await save(onA, kind);
          await deliver(b, kind.collection);
          await save(onB, kind);
          await deliver(a, kind.collection);

          expect(onA.text, 'b hello a');
          expect(onB.text, 'b hello a');
        },
      );
    }

    test('with no session yet, the text diff still merges', () async {
      // Opened, but the operation log has not loaded: there is no session to
      // fold into, so the last remote text seen stays the baseline.
      await journal.saveLocally(a, 'hello');
      a.sync.setDocumentEditing(
        collection: journal.collection,
        documentId: 'doc-1',
        isEditing: true,
      );
      final editor = _Editor(a, (_, _) {}, 'hello');
      a.sync.addPendingTextMergeListener(
        collection: journal.collection,
        documentId: 'doc-1',
        listener: editor.onMerge,
      );
      await server.upsertDocument(
        journal.collection,
        'doc-1',
        journalEntryToFirestore(entry(id: 'doc-1', body: 'hello')),
      );
      await deliver(a, journal.collection);
      await server.upsertDocument(
        journal.collection,
        'doc-1',
        journalEntryToFirestore(
          entry(id: 'doc-1', body: 'hello there').copyWith(version: 5),
        ),
      );

      await deliver(a, journal.collection);

      expect(editor.text, 'hello there');
    });
  });
}

/// One kind of collaboratively edited text — see the open-editor group.
class _TextKind {
  const _TextKind({
    required this.name,
    required this.collection,
    required this.saveLocally,
    required this.upload,
    required this.record,
  });

  final String name;
  final String collection;
  final Future<void> Function(_Device device, String text) saveLocally;
  final Future<void> Function(_Device device, String text) upload;
  final void Function(_Device device, String before, String after) record;
}
