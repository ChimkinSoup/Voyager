// Mobile fix pass BUG-781 to BUG-786 (OnePlus 12R audit M21 and M22): what a
// restore's Undo, an import, a kill and a first sign-in leave in the cloud, and
// the conflict dialog in landscape.

import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/constants/todo_constants.dart';
import 'package:voyager/core/dev/remote_sync_compare_service.dart';
import 'package:voyager/core/dev/sync_compare_logger.dart';
import 'package:voyager/core/sync/debouncer.dart';
import 'package:voyager/core/sync/firestore_collections.dart';
import 'package:voyager/core/sync/firestore_document_mapper.dart';
import 'package:voyager/core/sync/outbox_sync_worker.dart';
import 'package:voyager/core/sync/remote_sync_service.dart';
import 'package:voyager/core/sync/sync_engine.dart';
import 'package:voyager/core/widgets/labeled_text_field.dart';
import 'package:voyager/core/widgets/voyager_scroll_view.dart';
import 'package:voyager/data/database/app_database.dart';
import 'package:voyager/data/remote/firebase_auth_repository.dart';
import 'package:voyager/data/remote/in_memory_sync.dart';
import 'package:voyager/data/repositories/drift_repositories.dart';
import 'package:voyager/domain/models/journal_models.dart';
import 'package:voyager/domain/models/settings_models.dart';
import 'package:voyager/domain/models/sync_conflict.dart';
import 'package:voyager/domain/models/todo_models.dart';
import 'package:voyager/domain/repositories/repositories.dart';
import 'package:voyager/features/dev/dev_sync_compare_tile.dart';
import 'package:voyager/features/sync/sync_conflict_banner.dart';
import 'package:voyager/features/todo/held_todo_task_store.dart';
import 'package:voyager/features/todo/todo_page.dart';

import 'fakes/fake_weather_api_client.dart';
import 'narrow_window_harness.dart';

final _at = DateTime.utc(2026, 12, 1, 12);

final android = TargetPlatformVariant.only(TargetPlatform.android);

/// Counts operation-log reads, and can stop answering writes to the log as
/// Firestore does offline: they are kept, and never acknowledged.
class _Server extends InMemorySyncRepository {
  int singleLogReads = 0;
  int batchedLogReads = 0;
  bool offline = false;
  bool failPurge = false;
  int _logWrites = 0;
  int mostLogWritesAtOnce = 0;

  @override
  Future<List<SyncOperation>> listOperations(String documentId) {
    singleLogReads++;
    return super.listOperations(documentId);
  }

  @override
  Future<Map<String, List<SyncOperation>>> listOperationsForDocuments(
    List<String> documentIds,
  ) async {
    batchedLogReads++;
    return {for (final id in documentIds) id: await super.listOperations(id)};
  }

  @override
  Future<int> deleteOperationsForDocument(String documentId) {
    if (failPurge) throw StateError('no connection');
    return super.deleteOperationsForDocument(documentId);
  }

  @override
  Future<void> appendOperationGroup(List<SyncOperation> operations) async {
    _logWrites++;
    if (_logWrites > mostLogWritesAtOnce) mostLogWritesAtOnce = _logWrites;
    await super.appendOperationGroup(operations);
    if (offline) return Completer<void>().future;
    await Future<void>.delayed(const Duration(milliseconds: 1));
    _logWrites--;
  }
}

/// A comparison held at its first group of entries.
class _SlowCompare extends RemoteSyncCompareService {
  _SlowCompare(AppDatabase db)
    : super(
        journalRepository: DriftJournalRepository(db),
        todoRepository: DriftTodoRepository(db),
        syncRepository: InMemorySyncRepository(),
        logger: SyncCompareLogger(),
      );

  final read = Completer<void>();
  bool Function()? stopped;

  @override
  Future<JournalCompareReport?> compareAllJournalEntries({
    void Function(int done, int total)? onProgress,
    bool Function()? stopped,
  }) async {
    this.stopped = stopped;
    onProgress!(30, 384);
    await read.future;
    throw StateError('the connection went away');
  }
}

RemoteSyncService _service(
  AppDatabase db,
  SyncRepository server,
  String deviceId, {
  Duration debounce = Duration.zero,
}) => RemoteSyncService(
  syncRepository: server,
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
    syncRepository: server,
    deviceId: deviceId,
    debouncer: Debouncer(delay: Duration.zero),
  ),
  deviceId: deviceId,
  uploadDebounceDelay: debounce,
);

/// The outbox as `main.dart` wires it.
OutboxSyncWorker _outbox(AppDatabase db, RemoteSyncService service) {
  OutboxSyncWorker.initialize(
    db,
    FakeFirebaseFirestore(),
    () => 'user-1',
    yieldDelay: Duration.zero,
    pushDocument: (collection, documentId, {forceCrdtOverwrite = false}) =>
        service.pushOutboxDocument(
          collection,
          documentId,
          forceCrdtOverwrite: forceCrdtOverwrite,
        ),
    withOperationLogs: service.withOperationLogs,
  );
  return OutboxSyncWorker.instance;
}

JournalEntry _entry(String id, {String body = 'typed on the subway'}) =>
    JournalEntry(
      id: id,
      journalId: 'journal-1',
      title: 'Title $id',
      body: body,
      entryDate: _at,
      createdAt: _at,
      updatedAt: _at,
    );

TodoTask _task(String id, {String listId = legacyTodoListId}) => TodoTask(
  id: id,
  listId: listId,
  title: 'Task $id',
  notes: 'notes',
  createdAt: _at,
  updatedAt: _at,
);

TodoListModel _list(String id) =>
    TodoListModel(id: id, name: 'List $id', createdAt: _at, updatedAt: _at);

Future<void> _settled() =>
    Future<void>.delayed(const Duration(milliseconds: 100));

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  test('BUG-781: undoing a restore keeps its deletions, here and on a fresh '
      'sign-in', () async {
    final server = _Server();
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    final service = _service(db, server, 'phone');
    addTearDown(service.dispose);
    final journals = DriftJournalRepository(db);
    final todos = DriftTodoRepository(db);
    await journals.upsertJournal(
      Journal(id: 'journal-1', name: 'J', createdAt: _at, updatedAt: _at),
    );
    await todos.upsertList(_list(legacyTodoListId));
    await service.pushRecords(FirestoreCollections.journals, [
      (await journals.getJournal('journal-1'))!,
    ]);
    await service.pushRecords(
      FirestoreCollections.todoLists,
      await todos.listLists(),
    );

    // What an import does: the backup's payload at a higher version.
    Future<void> restore(int version, {required bool deleted}) async {
      final stamp = {
        'version': version,
        'deletedAt': deleted ? _at.toIso8601String() : null,
      };
      final entry = mergeJournalEntryFromRemote({
        ...journalEntryToFirestore(_entry('e')),
        ...stamp,
      }, 'e');
      final task = mergeTodoTaskFromRemote({
        ...todoTaskToFirestore(_task('t')),
        ...stamp,
      }, 't');
      await journals.upsertEntry(entry);
      await todos.upsertTask(task);
      await service.pushRestoredRecords(FirestoreCollections.journalEntries, [
        entry,
      ]);
      await service.pushRestoredRecords(FirestoreCollections.todoTasks, [task]);
    }

    await restore(6, deleted: false);
    expect((await todos.getTask('t'))!.listId, legacyTodoListId);
    await restore(7, deleted: true);

    // The relaunch's pull.
    await service.pullAll();
    expect((await journals.getEntry('e'))!.deletedAt, isNotNull);
    expect((await todos.getTask('t'))!.deletedAt, isNotNull);

    final freshDb = AppDatabase.inMemory();
    addTearDown(freshDb.close);
    final fresh = _service(freshDb, server, 'reinstalled');
    addTearDown(fresh.dispose);
    await fresh.pullAll();
    expect(
      (await DriftJournalRepository(freshDb).getEntry('e'))!.deletedAt,
      isNotNull,
    );
    expect(
      (await DriftTodoRepository(freshDb).getTask('t'))!.deletedAt,
      isNotNull,
    );
  });

  group('BUG-783: the app dies before a save has uploaded', () {
    late AppDatabase db;
    late _Server server;
    setUp(() {
      db = AppDatabase.inMemory();
      server = _Server()..offline = true;
    });
    tearDown(() => db.close());

    Future<Set<String>> owed() async => {
      for (final row in await db.select(db.pendingUploadsTable).get())
        row.documentId,
    };

    /// The next launch, online.
    Future<void> relaunch() async {
      server.offline = false;
      final service = _service(db, server, 'phone');
      addTearDown(service.dispose);
      await _outbox(db, service).startDraining();
    }

    test('offline, the next launch sends it', () async {
      final service = _service(db, server, 'phone');
      _outbox(db, service);
      await DriftJournalRepository(db).upsertEntry(_entry('e'));
      await DriftTodoRepository(db).upsertTask(_task('t'));
      await DriftTodoRepository(db).upsertTask(_task('sorted'));
      service.pushJournalEntryNow(_entry('e'));
      service.pushTodoTaskInBackground(_task('t'));
      unawaited(service.pushTodoTasksBatch([_task('sorted')]));
      await _settled();
      expect(
        await server.getDocument(FirestoreCollections.journalEntries, 'e'),
        isNull,
      );
      expect(await owed(), containsAll({'e', 't'}));

      await relaunch();
      final entry = await server.getDocument(
        FirestoreCollections.journalEntries,
        'e',
      );
      expect(entry?['body'], 'typed on the subway');
      for (final id in ['t', 'sorted']) {
        expect(
          await server.getDocument(FirestoreCollections.todoTasks, id),
          isNotNull,
          reason: id,
        );
      }
      expect(await owed(), isEmpty);

      // The log took the text once, though both launches sent it.
      final other = AppDatabase.inMemory();
      addTearDown(other.close);
      final reader = _service(other, server, 'desktop');
      addTearDown(reader.dispose);
      await reader.pullAll();
      expect(
        (await DriftJournalRepository(other).getEntry('e'))!.body,
        'typed on the subway',
      );
    });

    test('inside the upload debounce, the next launch sends it', () async {
      final service = _service(
        db,
        server,
        'phone',
        debounce: const Duration(minutes: 1),
      );
      _outbox(db, service);
      await service.saveJournalEntryThenScheduleUpload(
        entryId: 'e',
        saveLocal: () => DriftJournalRepository(db).upsertEntry(_entry('e')),
      );
      await _settled();
      expect(await owed(), {'e'});
      await relaunch();
      expect(
        await server.getDocument(FirestoreCollections.journalEntries, 'e'),
        isNotNull,
      );
      service.cancelDocument(FirestoreCollections.journalEntries, 'e');
    });

    test('a save that uploads leaves nothing owed, and one made while it '
        'does stays owed', () async {
      server.offline = false;
      final service = _service(db, server, 'phone');
      addTearDown(service.dispose);
      final outbox = _outbox(db, service);
      await DriftJournalRepository(db).upsertEntry(_entry('e'));
      service.pushJournalEntryNow(_entry('e'));
      service.pushJournalEntryNow(_entry('e', body: 'typed on'));
      // A drain that meets the uploads waits for them, then has nothing to do.
      await Future<void>.delayed(Duration.zero);
      await outbox.startDraining();
      await _settled();
      expect(await owed(), isEmpty);
      final operations = await server.listOperations('e');
      expect(operations, hasLength(2));
    });
  });

  group('a permanent cloud delete with an edit still to upload', () {
    const collection = FirestoreCollections.journalEntries;
    late AppDatabase db;
    late _Server server;
    late RemoteSyncService service;
    late OutboxSyncWorker outbox;

    setUp(() async {
      db = AppDatabase.inMemory();
      server = _Server();
      service = _service(
        db,
        server,
        'phone',
        debounce: const Duration(minutes: 1),
      );
      outbox = _outbox(db, service);
      final journals = DriftJournalRepository(db);
      await journals.upsertEntry(_entry('e'));
      service.pushJournalEntryNow(_entry('e'));
      await _settled();
      expect(await server.getDocument(collection, 'e'), isNotNull);
      await service.saveJournalEntryThenScheduleUpload(
        entryId: 'e',
        saveLocal: () => journals.upsertEntry(_entry('e', body: 'edited')),
      );
      await _settled();
      expect(await db.select(db.pendingUploadsTable).get(), hasLength(1));
    });
    tearDown(() async {
      service.dispose();
      await db.close();
    });

    test('is not undone by the next drain', () async {
      await service.permanentlyDeleteFromRemote(
        collection: collection,
        documentId: 'e',
      );
      await outbox.startDraining();
      await _settled();
      expect(await server.getDocument(collection, 'e'), isNull);
      expect(await server.listOperations('e'), isEmpty);
      expect(await db.select(db.pendingUploadsTable).get(), isEmpty);
      expect((await DriftJournalRepository(db).getEntry('e'))!.body, 'edited');
    });

    test('is not undone by a drain that meets it', () async {
      final purge = service.permanentlyDeleteFromRemote(
        collection: collection,
        documentId: 'e',
      );
      await outbox.startDraining();
      await purge;
      await _settled();
      expect(await server.getDocument(collection, 'e'), isNull);
      expect(await server.listOperations('e'), isEmpty);
    });

    test('keeps the edit owed when the delete fails', () async {
      server.failPurge = true;
      await expectLater(
        service.permanentlyDeleteFromRemote(
          collection: collection,
          documentId: 'e',
        ),
        throwsStateError,
      );
      expect(await db.select(db.pendingUploadsTable).get(), hasLength(1));
    });
  });

  test("BUG-782: an import's tasks drain several at a time, their logs read "
      '30 to a query', () async {
    final server = _Server();
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    final service = _service(db, server, 'phone');
    addTearDown(service.dispose);
    final outbox = _outbox(db, service);
    final todos = DriftTodoRepository(db);
    for (var i = 0; i < 70; i++) {
      await todos.upsertTask(_task('t$i'));
      await outbox.enqueue(
        collection: FirestoreCollections.todoTasks,
        documentId: 't$i',
      );
    }
    await outbox.startDraining();
    expect(await db.select(db.pendingUploadsTable).get(), isEmpty);
    final docs = await server.listCollectionDocuments(
      FirestoreCollections.todoTasks,
    );
    expect(docs, hasLength(70));
    expect(server.singleLogReads, 0);
    expect(server.batchedLogReads, 3);
    expect(server.mostLogWritesAtOnce, 8);
  });

  test('BUG-784: comparing every journal entry reads their logs 30 to a '
      'query', () async {
    final server = _Server();
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    final service = _service(db, server, 'phone');
    addTearDown(service.dispose);
    final journals = DriftJournalRepository(db);
    final entries = [for (var i = 0; i < 70; i++) _entry('e$i')];
    for (final entry in entries) {
      await journals.upsertEntry(entry);
    }
    await service.pushRestoredRecords(
      FirestoreCollections.journalEntries,
      entries,
    );
    // One whose cloud copy differs.
    await journals.upsertEntry(_entry('e7', body: 'changed here'));
    server
      ..singleLogReads = 0
      ..batchedLogReads = 0;

    TestWidgetsFlutterBinding.ensureInitialized();
    final report = await RemoteSyncCompareService(
      journalRepository: journals,
      todoRepository: DriftTodoRepository(db),
      syncRepository: server,
      logger: SyncCompareLogger(),
    ).compareAllJournalEntries();

    expect(report!.results, hasLength(70));
    expect(report.matchedCount, 69);
    final mismatch = report.results.singleWhere((r) => !r.matched);
    expect(mismatch.diffs.map((d) => d.field), ['body']);
    expect(mismatch.remoteCharOpCount, 'typed on the subway'.length);
    expect(server.singleLogReads, 0);
    expect(server.batchedLogReads, 3);

    // Counted as it goes, and stopped on the way.
    final counts = <String>[];
    server.batchedLogReads = 0;
    final stopped =
        await RemoteSyncCompareService(
          journalRepository: journals,
          todoRepository: DriftTodoRepository(db),
          syncRepository: server,
          logger: SyncCompareLogger(),
        ).compareAllJournalEntries(
          onProgress: (done, total) => counts.add('$done/$total'),
          stopped: () => counts.length >= 2,
        );
    expect(stopped, isNull);
    expect(counts.first, '0/70');
  });

  testWidgets(
    "BUG-784: the comparison counts the entries it has read, and Stop "
    'ends it',
    (tester) async {
      await loadRealFonts(tester);
      tester.view.physicalSize = const Size(361, 794);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final db = AppDatabase.inMemory();
      addTearDown(db.close);
      final service = _SlowCompare(db);
      final overflows = await collectOverflows(() async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              syncRepositoryProvider.overrideWithValue(
                InMemorySyncRepository(),
              ),
              weatherApiClientProvider.overrideWithValue(
                FakeWeatherApiClient(),
              ),
              authRepositoryProvider.overrideWithValue(
                InMemoryAuthRepository(),
              ),
              remoteSyncCompareServiceProvider.overrideWithValue(service),
            ],
            child: const MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(child: DevSyncCompareSection()),
              ),
            ),
          ),
        );
        Future<void> frames() async {
          for (var i = 0; i < 10; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 5)),
            );
            await tester.pump(const Duration(milliseconds: 50));
          }
        }

        await frames();
        await tester.tap(find.text('Compare all journal entries'));
        await frames();
        expect(find.text('Reading edit histories · 30 of 384'), findsOneWidget);
        await tester.tap(find.text('Stop'));
        await tester.pump();
        expect(find.text('Stop'), findsNothing);
        expect(service.stopped!(), isTrue);
        // What it was still reading arrives, and nothing is made of it.
        service.read.complete();
        await frames();
        expect(find.byType(AlertDialog), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 5));
      });
      expect(overflows, isEmpty);
    },
    variant: android,
  );

  testWidgets('BUG-785: landscape with the keyboard up, the conflict dialog '
      'shows the merge field', (tester) async {
    await loadRealFonts(tester);
    tester.view.physicalSize = const Size(794, 361);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final conflict = SyncConflict(
      id: 'todo_tasks_t',
      collection: FirestoreCollections.todoTasks,
      documentId: 't',
      localPayloadJson: '{}',
      remotePayloadJson: '{}',
      detectedAt: _at,
      localTitle: 'Task',
      remoteTitle: 'Task',
      localText: 'mine',
      remoteText: 'theirs',
    );
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    final overflows = await collectOverflows(() async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            syncRepositoryProvider.overrideWithValue(InMemorySyncRepository()),
            weatherApiClientProvider.overrideWithValue(FakeWeatherApiClient()),
            syncConflictsProvider.overrideWith((ref) async => [conflict]),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => const SyncConflictResolutionDialog(),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      final field = find.descendant(
        of: find.byType(LabeledTextField),
        matching: find.byType(EditableText),
      );
      await tester.ensureVisible(field);
      await tester.pump();
      await tester.tap(field);
      await tester.pump();
      final state = tester.state<EditableTextState>(field);
      for (var i = 1; i <= 15; i++) {
        tester.view.viewInsets = FakeViewPadding(bottom: 230 * i / 15);
        await tester.pump(const Duration(milliseconds: 16));
      }
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(tester.state<EditableTextState>(field), same(state));
      expect(state.widget.focusNode.hasFocus, isTrue);
      final caret = state.renderEditable.getLocalRectForCaret(
        state.textEditingValue.selection.extent,
      );
      final top = state.renderEditable.localToGlobal(caret.topLeft).dy;
      final viewport = tester.getRect(
        find
            .ancestor(of: field, matching: find.byType(VoyagerScrollView))
            .first,
      );
      expect(viewport.height, greaterThan(60));
      expect(viewport.bottom, lessThanOrEqualTo(361 - 230));
      expect(top, greaterThanOrEqualTo(viewport.top));
      expect(top + caret.height, lessThanOrEqualTo(viewport.bottom));
      // The buttons are still reached, at the end of the scroll.
      expect(find.text('Use merged text'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    });
    expect(overflows, isEmpty);
  }, variant: android);

  testWidgets('a conflict found while the dialog is open leaves the one being '
      'merged on screen', (tester) async {
    SyncConflict conflict(String id, DateTime detectedAt) => SyncConflict(
      id: 'todo_tasks_$id',
      collection: FirestoreCollections.todoTasks,
      documentId: id,
      localPayloadJson: '{}',
      remotePayloadJson: '{}',
      detectedAt: detectedAt,
      localTitle: 'Task $id',
      remoteTitle: 'Task $id',
      localText: 'mine $id',
      remoteText: 'theirs $id',
    );
    final a = conflict('a', _at);
    final b = conflict('b', _at.add(const Duration(minutes: 1)));
    var stored = [a];
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        syncRepositoryProvider.overrideWithValue(InMemorySyncRepository()),
        weatherApiClientProvider.overrideWithValue(FakeWeatherApiClient()),
        syncConflictsProvider.overrideWith((ref) async => stored),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: SyncConflictResolutionDialog()),
      ),
    );
    await tester.pumpAndSettle();
    final field = find.descendant(
      of: find.byType(LabeledTextField),
      matching: find.byType(EditableText),
    );
    await tester.enterText(field, 'merged by hand');

    // Newest first, as the repository lists them.
    stored = [b, a];
    container.invalidate(syncConflictsProvider);
    await tester.pumpAndSettle();
    expect(find.text('2 conflicts remaining'), findsOneWidget);
    expect(find.text('Title: Task a'), findsNWidgets(2));
    expect(
      tester.widget<EditableText>(field).controller.text,
      'merged by hand',
    );

    // Resolved: on to the one left.
    stored = [b];
    container.invalidate(syncConflictsProvider);
    await tester.pumpAndSettle();
    expect(find.text('Title: Task b'), findsNWidgets(2));
    expect(tester.widget<EditableText>(field).controller.text, 'mine b');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('BUG-786: a task held for a first pull is added by the next '
      'launch', (tester) async {
    final directory = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('held'),
    ))!;
    addTearDown(() => directory.deleteSync(recursive: true));
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    final auth = InMemoryAuthRepository();
    await auth.signInWithEmail('qa@example.com', 'password');
    final kept = File(
      '${directory.path}/held_todo_tasks_'
      '${Uri.encodeComponent(auth.currentUserId!)}.json',
    );

    Future<void> frames() async {
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 60));
      }
    }

    Future<ProviderContainer> launch({
      required bool pulling,
      AppDatabase? database,
    }) async {
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(database ?? db),
          authRepositoryProvider.overrideWithValue(auth),
          syncRepositoryProvider.overrideWithValue(InMemorySyncRepository()),
          weatherApiClientProvider.overrideWithValue(FakeWeatherApiClient()),
          heldTodoTaskStoreProvider.overrideWithValue(
            HeldTodoTaskStore(directory: () async => directory),
          ),
        ],
      );
      container.read(startupPullPendingProvider.notifier).state = pulling;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: TodoPage())),
        ),
      );
      await frames();
      return container;
    }

    Future<void> kill(ProviderContainer container) async {
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.pump(const Duration(seconds: 5));
    }

    var app = await launch(pulling: true);
    await tester.enterText(find.byType(EditableText).first, 'midpull task');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await frames();
    expect(kept.existsSync(), isTrue);
    await kill(app);

    // Another account signing in next doesn't get it.
    await auth.signInWithEmail('other@example.com', 'password');
    final otherDb = AppDatabase.inMemory();
    addTearDown(otherDb.close);
    final otherRepo = DriftTodoRepository(otherDb);
    app = await launch(pulling: false, database: otherDb);
    await otherRepo.upsertList(_list('theirs'));
    app.invalidate(todoListsProvider);
    await frames();
    expect(await otherRepo.listTasks('theirs'), isEmpty);
    expect(kept.existsSync(), isTrue, reason: 'still kept for its account');
    await kill(app);
    await auth.signInWithEmail('qa@example.com', 'password');

    // The next launch's page can be up before its pull has begun.
    final repo = DriftTodoRepository(db);
    app = await launch(pulling: false);
    expect(await repo.listLists(), isEmpty, reason: 'no built-in list yet');
    app.read(startupPullPendingProvider.notifier).state = true;
    await frames();
    expect(find.textContaining('1 task will be added'), findsOneWidget);
    await repo.upsertList(_list('pulled'));
    app.invalidate(todoListsProvider);
    app.read(startupPullPendingProvider.notifier).state = false;
    await frames();
    expect((await repo.listTasks('pulled')).map((t) => t.title), [
      'midpull task',
    ]);
    expect(kept.existsSync(), isFalse);
    await kill(app);

    // Nothing left to add a second time.
    app = await launch(pulling: false);
    expect(await repo.listTasks('pulled'), hasLength(1));
    await kill(app);
  });
}
