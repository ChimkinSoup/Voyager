// Mobile fix pass BUG-787 to BUG-792 (OnePlus 12R audit M22 and its fix
// passes): the restore toast over the page, false conflicts after a kill and
// their banner, Life's day count across a clock change, and Workout and To-Do
// in landscape.

import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/constants/todo_constants.dart';
import 'package:voyager/core/sync/debouncer.dart';
import 'package:voyager/core/sync/firestore_collections.dart';
import 'package:voyager/core/sync/outbox_sync_worker.dart';
import 'package:voyager/core/sync/pull_progress_toast.dart';
import 'package:voyager/core/sync/remote_sync_service.dart';
import 'package:voyager/core/sync/sync_engine.dart';
import 'package:voyager/core/utils/ids.dart';
import 'package:voyager/data/database/app_database.dart';
import 'package:voyager/data/remote/firebase_auth_repository.dart';
import 'package:voyager/data/remote/in_memory_sync.dart';
import 'package:voyager/data/repositories/drift_repositories.dart';
import 'package:voyager/domain/models/journal_models.dart';
import 'package:voyager/domain/models/settings_models.dart';
import 'package:voyager/domain/models/sync_conflict.dart';
import 'package:voyager/domain/models/todo_models.dart';
import 'package:voyager/domain/models/workout_models.dart';
import 'package:voyager/domain/repositories/repositories.dart';
import 'package:voyager/features/life_tracker/life_tracker_stats.dart';
import 'package:voyager/features/sync/sync_conflict_banner.dart';
import 'package:voyager/features/todo/todo_page.dart';
import 'package:voyager/features/workout/workout_page.dart';

import 'fakes/fake_weather_api_client.dart';
import 'narrow_window_harness.dart';

final _at = DateTime.utc(2026, 10, 1, 12);

final android = TargetPlatformVariant.only(TargetPlatform.android);

/// Can stop answering writes to the log as Firestore does offline: they are
/// kept, and never acknowledged.
class _Server extends InMemorySyncRepository {
  bool offline = false;

  @override
  Future<void> appendOperationGroup(List<SyncOperation> operations) async {
    await super.appendOperationGroup(operations);
    if (offline) return Completer<void>().future;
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
  syncConflictRepository: DriftSyncConflictRepository(db),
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

Future<void> _settled() =>
    Future<void>.delayed(const Duration(milliseconds: 60));

const _text = 'P26 pull journal written on the desktop';

/// An entry's text as another device wrote it, pulled here and then edited in
/// an editor while offline, with the app killed before the edits upload.
class _KilledEdit {
  final server = _Server();
  final db = AppDatabase.inMemory();
  final desktopDb = AppDatabase.inMemory();
  late final desktop = _service(desktopDb, server, 'desktop');
  late final journals = DriftJournalRepository(db);

  JournalEntry entry(String body) => JournalEntry(
    id: 'e',
    journalId: 'journal-1',
    title: 'Title',
    body: body,
    entryDate: _at,
    createdAt: _at,
    updatedAt: utcNow(),
  );

  Future<void> edit(
    RemoteSyncService service,
    DriftJournalRepository journals,
    String before,
    String after,
  ) async {
    service.recordJournalTextChange(entryId: 'e', before: before, after: after);
    await service.saveJournalEntryThenScheduleUpload(
      entryId: 'e',
      saveLocal: () => journals.upsertEntry(entry(after)),
    );
    await _settled();
  }

  Future<void> writtenOnDesktop() async {
    final desktopJournals = DriftJournalRepository(desktopDb);
    _outbox(desktopDb, desktop);
    await desktop.prepareEditingSession(
      collection: FirestoreCollections.journalEntries,
      documentId: 'e',
      initialText: '',
    );
    await edit(desktop, desktopJournals, '', _text);
  }

  /// Types each of [texts] in turn, offline.
  Future<void> editedHereAndKilled(List<String> texts) async {
    final service = _service(db, server, 'phone');
    _outbox(db, service);
    await service.pullAll();
    expect((await journals.getEntry('e'))!.body, _text);
    await service.prepareEditingSession(
      collection: FirestoreCollections.journalEntries,
      documentId: 'e',
      initialText: _text,
    );
    server.offline = true;
    var before = _text;
    for (final text in texts) {
      await edit(service, journals, before, text);
      before = text;
    }
    server.offline = false;
  }

  /// The next launch, online.
  RemoteSyncService relaunch() {
    final service = _service(db, server, 'phone');
    _outbox(db, service);
    return service;
  }

  Future<String> textElsewhere() async {
    final other = AppDatabase.inMemory();
    addTearDown(other.close);
    final reader = _service(other, server, 'tablet');
    addTearDown(reader.dispose);
    await reader.pullAll();
    return (await DriftJournalRepository(other).getEntry('e'))!.body;
  }

  Future<void> close() async {
    desktop.dispose();
    await db.close();
    await desktopDb.close();
  }
}

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  testWidgets('BUG-787: on a phone the restore toast shrinks to a thin bar, '
      'then says it is done', (tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            ctx = context;
            return const Scaffold();
          },
        ),
      ),
    );
    PullProgressToast start() => PullProgressToast(
      () => Overlay.of(ctx, rootOverlay: true),
      restoring: true,
    );
    final bar = find.byType(LinearProgressIndicator);

    final toast = start()..report(10, 100);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(find.textContaining('10 of 100'), findsOneWidget);
    expect(bar, findsNothing);
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('Restoring'), findsNothing);
    expect(tester.getSize(bar).height, 3);
    toast.report(50, 100);
    await tester.pump();
    expect(tester.widget<LinearProgressIndicator>(bar).value, 0.5);
    toast
      ..report(100, 100)
      ..complete();
    await tester.pump();
    expect(bar, findsNothing);
    expect(find.text('Restored 100 items'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 1));

    // A pull that fails takes the bar with it.
    final failed = start()..report(10, 100);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(seconds: 1));
    expect(bar, findsOneWidget);
    failed.cancel();
    await tester.pump();
    expect(bar, findsNothing);
    await tester.pump(const Duration(seconds: 1));
  }, variant: android);

  group("BUG-788: another device's text edited offline, then a kill", () {
    late _KilledEdit it;
    setUp(() => it = _KilledEdit());
    tearDown(() => it.close());

    // The first edit is in Firestore's own queue; the later ones nowhere.
    const edits = [
      'P26 pull journal writ on the desktop',
      'P26 pull journal writ on the top',
      'P26 pull, journal writ on the top',
    ];

    test('the outbox sends the edits, with no conflict', () async {
      await it.writtenOnDesktop();
      await it.editedHereAndKilled(edits);
      final service = it.relaunch();
      addTearDown(service.dispose);
      await OutboxSyncWorker.instance.startDraining();
      expect(await service.listConflicts(), isEmpty);
      expect(await it.textElsewhere(), edits.last);
      expect(await it.db.select(it.db.pendingUploadsTable).get(), isEmpty);
    });

    test('so does a launch that pulls and reopens the entry first', () async {
      await it.writtenOnDesktop();
      await it.editedHereAndKilled(edits);
      final service = it.relaunch();
      addTearDown(service.dispose);
      await service.prepareEditingSession(
        collection: FirestoreCollections.journalEntries,
        documentId: 'e',
        initialText: edits.last,
      );
      await service.pullAll();
      await OutboxSyncWorker.instance.startDraining();
      await _settled();
      expect(await service.listConflicts(), isEmpty);
      expect((await it.journals.getEntry('e'))!.body, edits.last);
      expect(await it.textElsewhere(), edits.last);
    });

    test('text the other device added since is still not deleted', () async {
      await it.writtenOnDesktop();
      await it.editedHereAndKilled(edits);
      _outbox(it.desktopDb, it.desktop);
      await it.edit(
        it.desktop,
        DriftJournalRepository(it.desktopDb),
        _text,
        '$_text, and more',
      );
      final service = it.relaunch();
      addTearDown(service.dispose);
      await OutboxSyncWorker.instance.startDraining();
      expect(await it.textElsewhere(), contains(', and more'));
    });
  });

  test('BUG-788: an outbox from before the fix gains the column and keeps its '
      'rows', () async {
    final dir = Directory.systemTemp.createTempSync('voyager_bug788_migration');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/voyager.sqlite');
    final old = AppDatabase(NativeDatabase(file));
    await old.customStatement(
      'ALTER TABLE pending_uploads_table DROP COLUMN unsent_edits',
    );
    await old.customStatement(
      "INSERT INTO pending_uploads_table (document_id, collection_name) "
      "VALUES ('e1', 'journal_entries')",
    );
    await old.customStatement('PRAGMA user_version = 211');
    await old.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    final row = await upgraded.select(upgraded.pendingUploadsTable).getSingle();
    await upgraded.close();
    expect(row.documentId, 'e1');
    expect(row.unsentEdits, isNull);
  });

  testWidgets('BUG-789: a conflict the outbox finds shows the banner at once', (
    tester,
  ) async {
    final it = _KilledEdit();
    addTearDown(it.close);
    await tester.runAsync(() async {
      await it.writtenOnDesktop();
      // A row rewritten with no editor, so with no edits kept.
      await it.journals.upsertEntry(it.entry('rewritten here'));
    });
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(it.db),
        syncRepositoryProvider.overrideWithValue(it.server),
        weatherApiClientProvider.overrideWithValue(FakeWeatherApiClient()),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: SyncConflictBanner())),
      ),
    );
    Future<void> frames() async {
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(_settled);
        await tester.pump();
      }
    }

    await frames();
    expect(find.text('Conflicting edits detected.'), findsNothing);
    await tester.runAsync(
      () => container
          .read(remoteSyncServiceProvider)
          .pushOutboxDocument(FirestoreCollections.journalEntries, 'e'),
    );
    await frames();
    expect(find.text('Conflicting edits detected.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  });

  test('BUG-790: the day-based Life stats turn over at midnight, whichever '
      'side of a clock change the birth date is', () {
    String value(LifeStat stat, DateTime birth, DateTime now) =>
        resolveLifeStat(
          stat: stat,
          birthDate: birth,
          now: now,
          tasksConquered: 0,
          lifetimeMood: null,
          moodKnown: true,
        ).value;
    // Born on a Saturday in summer time, read in winter; then the reverse.
    for (final (birth, saturday) in [
      (DateTime(1990, 6, 16), DateTime(2026, 12, 12)),
      (DateTime(1990, 1, 13), DateTime(2026, 7, 11)),
    ]) {
      final before = saturday.subtract(const Duration(minutes: 8));
      final after = saturday.add(const Duration(minutes: 1));
      const stat = LifeStat.weeksRemaining;
      final turned = value(stat, birth, after);
      expect(value(stat, birth, before), isNot(turned));
      expect(
        value(stat, birth, saturday.add(const Duration(hours: 12))),
        turned,
      );
    }
  });

  testWidgets('BUG-791: beside the exercise panel in landscape, the week is a '
      'list of days', (tester) async {
    await loadRealFonts(tester);
    tester.view.physicalSize = const Size(700, 361);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    final repo = DriftWorkoutRepository(db);
    await tester.runAsync(() async {
      await repo.ensureSeeded();
      await repo.upsertExercise(
        Exercise(id: 'row', name: 'M20 Row', createdAt: _at, updatedAt: _at),
      );
      final weekly = (await repo.listPlans()).firstWhere(
        (p) => p.mode == WorkoutPlanMode.weekly,
      );
      await repo.setActivePlan(weekly.id);
      await repo.upsertPlanEntry(
        WorkoutPlanEntry(
          id: 'tue',
          planId: weekly.id,
          dayIndex: 2,
          exerciseId: 'row',
          createdAt: _at,
          updatedAt: _at,
        ),
      );
    });
    final overflows = await collectOverflows(() async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            syncRepositoryProvider.overrideWithValue(InMemorySyncRepository()),
            weatherApiClientProvider.overrideWithValue(FakeWeatherApiClient()),
          ],
          child: const MaterialApp(home: Scaffold(body: WorkoutPage())),
        ),
      );
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 80));
      }
      expect(
        tester.getRect(find.text('Tue')).top,
        greaterThan(tester.getRect(find.text('Mon')).bottom),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    });
    expect(overflows, isEmpty);
  }, variant: android);

  testWidgets('BUG-792: landscape with the keyboard up, the To-Do page gives '
      "up the conflict banner's room", (tester) async {
    await loadRealFonts(tester);
    tester.view.physicalSize = const Size(700, 337);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    final repo = DriftTodoRepository(db);
    await tester.runAsync(
      () => repo.upsertList(
        TodoListModel(
          id: legacyTodoListId,
          name: 'To-do',
          createdAt: _at,
          updatedAt: _at,
        ),
      ),
    );
    final conflict = SyncConflict(
      id: 'todo_tasks_t',
      collection: FirestoreCollections.todoTasks,
      documentId: 't',
      localPayloadJson: '{}',
      remotePayloadJson: '{}',
      detectedAt: _at,
    );
    final banner = find.text('Conflicting edits detected.');
    final overflows = await collectOverflows(() async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            authRepositoryProvider.overrideWithValue(InMemoryAuthRepository()),
            syncRepositoryProvider.overrideWithValue(InMemorySyncRepository()),
            weatherApiClientProvider.overrideWithValue(FakeWeatherApiClient()),
            syncConflictsProvider.overrideWith((ref) async => [conflict]),
          ],
          child: const MaterialApp(home: Scaffold(body: TodoPage())),
        ),
      );
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 80));
      }
      expect(banner, findsOneWidget);
      final field = find.byType(EditableText).first;
      await tester.tap(field);
      await tester.pump();
      final state = tester.state<EditableTextState>(field);
      for (var i = 1; i <= 15; i++) {
        tester.view.viewInsets = FakeViewPadding(bottom: 230 * i / 15);
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(banner, findsNothing);
      // The field kept its focus, and is above the keyboard.
      expect(tester.state<EditableTextState>(field), same(state));
      expect(state.widget.focusNode.hasFocus, isTrue);
      expect(tester.getRect(field).bottom, lessThanOrEqualTo(337 - 230));
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pump();
      await tester.pump();
      expect(banner, findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    });
    expect(overflows, isEmpty);
  }, variant: android);
}
