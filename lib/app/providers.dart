import 'dart:async';
import 'dart:io' show Directory;
import 'dart:math' show Random;
import 'dart:ui';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:voyager/app/auth_notifier.dart';
import 'package:voyager/core/constants/default_color_palette.dart';
import 'package:voyager/core/dev/cache_status.dart';
import 'package:voyager/core/dev/dev_flags.dart';
import 'package:voyager/core/dev/dev_settings_controller.dart';
import 'package:voyager/core/dev/fps_monitor_controller.dart';
import 'package:voyager/core/dev/full_sync_check.dart';
import 'package:voyager/core/dev/todo_sort_debug_logger.dart';
import 'package:voyager/core/dev/journal_debug_logger.dart';
import 'package:voyager/core/dev/remote_sync_compare_service.dart';
import 'package:voyager/core/dev/sync_compare_logger.dart';
import 'package:voyager/core/dev/warmup_tracker.dart';
import 'package:voyager/core/reminders/reminder_engine.dart';
import 'package:voyager/core/reminders/reminder_os_notifier.dart';
import 'package:voyager/core/secure_vault/secure_vault.dart';
import 'package:voyager/core/secure_vault/secure_vault_service.dart';
import 'package:voyager/core/secure_vault/vault_media_service.dart';
import 'package:voyager/core/snippets/snippet_enabled_scope.dart';
import 'package:voyager/core/snippets/snippet_index.dart';
import 'package:voyager/core/spellcheck/autocorrect_enabled_scope.dart';
import 'package:voyager/core/spellcheck/dictionary_loader.dart';
import 'package:voyager/core/spellcheck/voyager_spell_check_service.dart';
import 'package:voyager/core/media/media_service.dart';
import 'package:voyager/core/media/media_transfer_worker.dart';
import 'package:voyager/core/media/remote_media_sync_publisher.dart';
import 'package:voyager/core/sync/connectivity_status.dart';
import 'package:voyager/core/sync/firestore_collections.dart';
import 'package:voyager/core/sync/firestore_write_gate.dart';
import 'package:voyager/core/sync/journal_write_coordinator.dart';
import 'package:voyager/core/sync/local_account_store.dart';
import 'package:voyager/core/sync/remote_sync_service.dart';
import 'package:voyager/domain/services/character_op_session.dart';
import 'package:voyager/core/sync/sync_activity.dart';
import 'package:voyager/core/sync/sync_engine.dart';
import 'package:voyager/core/sync/sync_watermark_store.dart';
import 'package:voyager/core/sync/synced_write_notifier.dart';
import 'package:voyager/core/utils/calendar_days.dart';
import 'package:voyager/core/utils/ids.dart';
import 'package:voyager/core/utils/journal_tags.dart';
import 'package:voyager/domain/models/ranking_models.dart';
import 'package:voyager/domain/models/reminder_models.dart';
import 'package:voyager/data/database/app_database.dart';
import 'package:voyager/core/platform/app_data_directory.dart';
import 'package:voyager/core/platform/dev_profile.dart';
import 'package:voyager/core/platform/platform_info.dart';
import 'package:voyager/core/widgets/geometric_texture.dart';
import 'package:voyager/core/widgets/geometric_texture_settings.dart';
import 'package:voyager/core/widgets/petal_field.dart';
import 'package:voyager/data/remote/cloud_function_weather_client.dart';
import 'package:voyager/data/remote/dev_openweather_client.dart';
import 'package:voyager/data/remote/firebase_auth_repository.dart';
import 'package:voyager/data/remote/firebase_media_storage.dart';
import 'package:voyager/data/remote/firebase_rest_media_storage.dart';
import 'package:voyager/data/remote/firestore_sync_repository.dart';
import 'package:voyager/data/remote/geoapify_client.dart';
import 'package:voyager/data/remote/http_callable_client.dart';
import 'package:voyager/data/remote/leetcode_api_client.dart';
import 'package:voyager/firebase_options.dart';
import 'package:voyager/data/repositories/drift_repositories.dart';
import 'package:voyager/data/services/media_file_store.dart';
import 'package:voyager/data/services/vault_media_file_store.dart';
import 'package:voyager/data/services/quotes_loader.dart';
import 'package:voyager/domain/models/sync_conflict.dart';
import 'package:voyager/domain/models/analytics_models.dart';
import 'package:voyager/domain/models/calendar_models.dart';
import 'package:voyager/domain/models/contribution_room_models.dart';
import 'package:voyager/domain/models/enums.dart';
import 'package:voyager/domain/models/finance_models.dart';
import 'package:voyager/domain/models/job_models.dart';
import 'package:voyager/domain/models/journal_models.dart';
import 'package:voyager/domain/models/leetcode_api_models.dart';
import 'package:voyager/domain/models/leetcode_models.dart';
import 'package:voyager/domain/models/life_tracker_models.dart';
import 'package:voyager/domain/models/media_models.dart';
import 'package:voyager/domain/models/notification_models.dart';
import 'package:voyager/domain/models/photo_series_models.dart';
import 'package:voyager/domain/models/settings_models.dart';
import 'package:voyager/domain/models/study_models.dart';
import 'package:voyager/domain/models/todo_models.dart';
import 'package:voyager/domain/models/weather_models.dart';
import 'package:voyager/domain/models/workout_models.dart';
import 'package:voyager/domain/repositories/repositories.dart';
import 'package:voyager/features/photo_series/photo_series_providers.dart';
import 'package:voyager/features/settings/services/auto_backup_service.dart';
import 'package:voyager/features/settings/services/folder_backup_service.dart';
import 'package:voyager/features/settings/services/heat_watch_log.dart';
import 'package:voyager/features/settings/services/heat_watch_monitor.dart';
import 'package:voyager/features/settings/services/backup_collections.dart';
import 'package:voyager/features/settings/services/color_replacement_service.dart';
import 'package:voyager/features/settings/services/data_export_service.dart';
import 'package:voyager/features/settings/services/data_import_service.dart';
import 'package:voyager/features/trash/trash_service.dart';
import 'package:voyager/domain/repositories/media_storage.dart';
import 'package:voyager/domain/repositories/weather_api_client.dart';
import 'package:voyager/domain/services/analytics_service.dart';
import 'package:voyager/domain/services/periodic_prompt_service.dart';
import 'package:voyager/domain/services/quote_bank.dart';
import 'package:voyager/domain/services/search_service.dart';
import 'package:voyager/domain/services/study_deck_graph.dart';
import 'package:voyager/domain/services/weather_service.dart';
import 'package:voyager/features/calendar/calendar_todo_markers.dart';
import 'package:voyager/features/gaia/remote/gaia_device_keys.dart';

const _fallbackDeviceId = 'local-device';

/// What [deviceIdProvider] holds until the bootstrap has read the real id.
const kUnresolvedDeviceId = _fallbackDeviceId;
const _useCloudFunctions = bool.fromEnvironment(
  'USE_CLOUD_FUNCTIONS',
  defaultValue: true,
);
const _openWeatherApiKey = String.fromEnvironment('OPENWEATHER_API_KEY');
const _geoapifyApiKey = String.fromEnvironment('GEOAPIFY_API_KEY');

/// Null without a key: the rankings map and place search are unavailable, and
/// stored locations still read.
final geoapifyClientProvider = Provider<GeoapifyClient?>((ref) {
  if (_geoapifyApiKey.isEmpty) return null;
  return GeoapifyClient(apiKey: _geoapifyApiKey);
});

/// Opens the real on-disk voyager.sqlite (see [AppDatabase.create]) — not a
/// test double. Any ProviderScope-based test (e.g. one that pumps
/// [VoyagerApp] or another widget tree that reaches this provider) MUST
/// override it with `AppDatabase.inMemory()`, or the test reads/writes your
/// actual app data. Worse, real persisted settings can enable the
/// Timer-driven background animation (geometric wave / petal field), which
/// never stops rescheduling itself — pumpAndSettle() has no timeout, so it
/// spins forever, ballooning memory and disk I/O. See test/widget_test.dart
/// for the override pattern.
final databaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase.create();
  ref.onDispose(db.close);
  return db;
});

final journalRepositoryProvider = Provider<JournalRepository>((ref) {
  return DriftJournalRepository(
    ref.watch(databaseProvider),
    syncActivity: ref.read(syncActivityProvider),
  );
});

final dreamRepositoryProvider = Provider<DreamRepository>((ref) {
  return DriftDreamRepository(
    ref.watch(databaseProvider),
    syncActivity: ref.read(syncActivityProvider),
  );
});

final todoRepositoryProvider = Provider<TodoRepository>((ref) {
  return DriftTodoRepository(
    ref.watch(databaseProvider),
    syncActivity: ref.read(syncActivityProvider),
  );
});

/// Routes local writes in the repository-driven collections to the sync layer.
///
/// Deliberately depends on nothing: the repositories below take it, and
/// [remoteSyncServiceProvider] — which is built from those repositories —
/// registers itself on it. Reaching back to the service from here instead
/// would close the loop, and Riverpod rejects that as a circular dependency.
final syncedWriteNotifierProvider = Provider<SyncedWriteNotifier>((ref) {
  return SyncedWriteNotifier();
});

final calendarRepositoryProvider = Provider<CalendarRepository>((ref) {
  return DriftCalendarRepository(
    ref.watch(databaseProvider),
    syncedWrites: ref.watch(syncedWriteNotifierProvider),
  );
});

final trackerRepositoryProvider = Provider<TrackerRepository>((ref) {
  return DriftTrackerRepository(
    ref.watch(databaseProvider),
    syncedWrites: ref.watch(syncedWriteNotifierProvider),
  );
});

final financeRepositoryProvider = Provider<FinanceRepository>((ref) {
  return DriftFinanceRepository(
    ref.watch(databaseProvider),
    syncedWrites: ref.watch(syncedWriteNotifierProvider),
  );
});

final leetCodeRepositoryProvider = Provider<LeetCodeRepository>((ref) {
  return DriftLeetCodeRepository(
    ref.watch(databaseProvider),
    syncActivity: ref.read(syncActivityProvider),
  );
});

final studyRepositoryProvider = Provider<StudyRepository>((ref) {
  return DriftStudyRepository(
    ref.watch(databaseProvider),
    syncActivity: ref.read(syncActivityProvider),
  );
});

final workoutRepositoryProvider = Provider<WorkoutRepository>((ref) {
  return DriftWorkoutRepository(
    ref.watch(databaseProvider),
    syncActivity: ref.read(syncActivityProvider),
  );
});

final jobRepositoryProvider = Provider<JobRepository>((ref) {
  return DriftJobRepository(
    ref.watch(databaseProvider),
    syncActivity: ref.read(syncActivityProvider),
  );
});

final rankingRepositoryProvider = Provider<RankingRepository>((ref) {
  return DriftRankingRepository(
    ref.watch(databaseProvider),
    syncActivity: ref.read(syncActivityProvider),
  );
});

final notificationRepositoryProvider = Provider<NotificationRepository>((ref) {
  return DriftNotificationRepository(
    ref.watch(databaseProvider),
    syncedWrites: ref.watch(syncedWriteNotifierProvider),
  );
});

final reminderRepositoryProvider = Provider<ReminderRepository>((ref) {
  return DriftReminderRepository(
    ref.watch(databaseProvider),
    syncedWrites: ref.watch(syncedWriteNotifierProvider),
  );
});

final bucketListRepositoryProvider = Provider<BucketListRepository>((ref) {
  return DriftBucketListRepository(
    ref.watch(databaseProvider),
    syncedWrites: ref.watch(syncedWriteNotifierProvider),
  );
});

final settingsRepositoryProvider = Provider<SettingsRepository>((ref) {
  return DriftSettingsRepository(
    ref.watch(databaseProvider),
    syncedWrites: ref.watch(syncedWriteNotifierProvider),
  );
});

final mediaRepositoryProvider = Provider<MediaRepository>((ref) {
  return DriftMediaRepository(
    ref.watch(databaseProvider),
    syncActivity: ref.read(syncActivityProvider),
  );
});

/// The on-disk blob cache. Held app-wide so the documents directory is
/// resolved once rather than on every attach.
final mediaFileStoreProvider = Provider<MediaFileStore>((ref) {
  return MediaFileStore();
});

final mediaStorageProvider = Provider<MediaStorage>((ref) {
  // The admitted account, for the reason [syncRepositoryProvider] gives.
  String? currentUid() => ref.read(authNotifierProvider).userId;
  // Windows's firebase_storage runs on the C++ SDK, which deadlocks when
  // two transfers finish at once (see FirebaseRestMediaStorage).
  if (isWindows) {
    final client = http.Client();
    ref.onDispose(client.close);
    return FirebaseRestMediaStorage(httpClient: client, currentUid: currentUid);
  }
  return FirebaseMediaStorage(currentUid: currentUid);
});

/// The media module's front door — see [MediaService].
///
/// The transfer worker and the sync publisher are attached *after*
/// construction rather than passed in: the worker needs the service (to reach
/// the file store and to announce progress) and the service needs the worker
/// (to wake the queues), so one of the two edges has to be tied afterwards.
/// The publisher is deferred for the same reason `dataImportServiceProvider`
/// reads its sync service lazily — building the whole sync stack just to
/// attach an image would be work done for nothing.
// Explicitly typed, both here and on the worker below, to break the static
// inference cycle the two form. There is no cycle in the provider graph
// either, but only because the worker *reads* this provider rather than
// watching it — see the note there, and do not turn that read back into a
// watch.
final ChangeNotifierProvider<MediaService> mediaServiceProvider =
    ChangeNotifierProvider<MediaService>((ref) {
      final service = MediaService(
        repository: ref.watch(mediaRepositoryProvider),
        fileStore: ref.watch(mediaFileStoreProvider),
        readSettings: () => ref.read(settingsRepositoryProvider).getSettings(),
      );
      // Assigned as statements rather than a cascade: `..x = () => f()` binds
      // the next `..` to f()'s return value, not to `service`.
      service.uploadScheduler = () =>
          ref.read(mediaTransferWorkerProvider).drainUploads();
      service.downloadScheduler = () =>
          ref.read(mediaTransferWorkerProvider).drainDownloads();
      service.publisher = RemoteMediaSyncPublisher(
        () => ref.read(remoteSyncServiceProvider),
      );
      return service;
    });

final Provider<MediaTransferWorker> mediaTransferWorkerProvider =
    Provider<MediaTransferWorker>((ref) {
      final worker = MediaTransferWorker(
        repository: ref.watch(mediaRepositoryProvider),
        // Read, not watched, for two reasons. Watching records an edge from
        // this provider to the service, and the service's schedulers read
        // this one back — a loop Riverpod refuses in debug, which failed
        // every attach the moment an upload was queued. Watching a
        // *ChangeNotifier* also rebuilds this provider on every
        // `notifyListeners`, so attaching an image would throw the worker
        // away mid-drain, taking its re-entrancy guards and attempt counts
        // with it and letting a second drain start on the same asset.
        service: ref.read(mediaServiceProvider),
        storage: ref.watch(mediaStorageProvider),
        readSettings: () => ref.read(settingsRepositoryProvider).getSettings(),
      );
      ref.onDispose(worker.dispose);
      return worker;
    });

/// The ids of documents in [collection] that have at least one live image.
///
/// One query per collection rather than one per row: deciding whether to draw
/// a 10px icon on fifty task rows should not cost fifty reference lookups.
/// Watched rather than read so attaching or removing an image updates the
/// rows without the page having to be rebuilt from somewhere else.
final mediaOwnersWithImagesProvider =
    FutureProvider.family<Set<String>, String>((ref, collection) async {
      final service = ref.watch(mediaServiceProvider);
      final references = await service.repository.listReferences();
      final owners = {
        for (final reference in references)
          if (reference.collection == collection) reference.documentId,
      };
      // The same set when nothing changed, so pages watching it through
      // `select` skip the rebuild: every transfer and attach anywhere
      // notifies the service, and the pages are large.
      final previous = ref.state.valueOrNull;
      return previous != null && setEquals(previous, owners)
          ? previous
          : owners;
    });

/// How much disk the image cache is using, for the settings readout.
final mediaStorageUsageProvider = FutureProvider<MediaStorageUsage>((ref) {
  // Watched rather than read: attaching or purging an image changes the
  // number, and the settings page should not need re-opening to see it.
  return ref.watch(mediaServiceProvider).storageUsage();
});

/// True when free disk has fallen under 5% — the warning the design requires.
final mediaDiskLowProvider = FutureProvider<bool>((ref) {
  return ref.watch(mediaFileStoreProvider).isDiskLow();
});

final photoSeriesRepositoryProvider = Provider<PhotoSeriesRepository>((ref) {
  return DriftPhotoSeriesRepository(
    ref.watch(databaseProvider),
    syncedWrites: ref.watch(syncedWriteNotifierProvider),
  );
});

/// The queued prompts drain mode no longer sends (GAIA_HLD.md §13).
final gaiaReplacedLogProvider = FutureProvider<GaiaReplacedLog>(
  (ref) => GaiaReplacedLog.load(),
);

final gaiaRepositoryProvider = Provider<GaiaRepository>((ref) {
  return DriftGaiaRepository(
    ref.watch(databaseProvider),
    syncedWrites: ref.watch(syncedWriteNotifierProvider),
    // Only a desktop drains.
    onQueueReplaced: !isWindows
        ? null
        : (was) async {
            try {
              await (await ref.read(gaiaReplacedLogProvider.future)).add(was);
            } catch (error, stackTrace) {
              // The user's edit or delete is still written.
              FlutterError.reportError(
                FlutterErrorDetails(
                  exception: error,
                  stack: stackTrace,
                  library: 'gaiaRepositoryProvider',
                  context: ErrorDescription('while noting a replaced prompt'),
                ),
              );
            }
          },
  );
});

/// The Secure Vault's images and their transfers — see [VaultMediaService].
final vaultMediaServiceProvider = ChangeNotifierProvider<VaultMediaService>((
  ref,
) {
  return VaultMediaService(
    repository: ref.watch(photoSeriesRepositoryProvider),
    fileStore: VaultMediaFileStore(),
    storage: ref.watch(mediaStorageProvider),
    readSettings: () => ref.read(settingsRepositoryProvider).getSettings(),
    imagesPulledWholeAt: () async {
      final syncRepository = ref.read(syncRepositoryProvider);
      if (syncRepository is! FirestoreSyncRepository) return null;
      final mark = await DriftSyncWatermarkStore(
        ref.read(databaseProvider),
        syncRepository.userId,
      ).read(FirestoreCollections.photoCheckInImages);
      return mark?.lastFullPullAt;
    },
  );
});

final syncConflictRepositoryProvider = Provider<SyncConflictRepository>((ref) {
  return DriftSyncConflictRepository(ref.watch(databaseProvider));
});

/// Every synced collection, in the order a restore has to write them.
final backupCollectionsProvider = Provider<List<BackupCollection>>((ref) {
  return buildBackupCollections(
    journalRepository: ref.watch(journalRepositoryProvider),
    dreamRepository: ref.watch(dreamRepositoryProvider),
    todoRepository: ref.watch(todoRepositoryProvider),
    leetCodeRepository: ref.watch(leetCodeRepositoryProvider),
    studyRepository: ref.watch(studyRepositoryProvider),
    workoutRepository: ref.watch(workoutRepositoryProvider),
    calendarRepository: ref.watch(calendarRepositoryProvider),
    trackerRepository: ref.watch(trackerRepositoryProvider),
    financeRepository: ref.watch(financeRepositoryProvider),
    notificationRepository: ref.watch(notificationRepositoryProvider),
    reminderRepository: ref.watch(reminderRepositoryProvider),
    bucketListRepository: ref.watch(bucketListRepositoryProvider),
    settingsRepository: ref.watch(settingsRepositoryProvider),
    jobRepository: ref.watch(jobRepositoryProvider),
    rankingRepository: ref.watch(rankingRepositoryProvider),
    mediaRepository: ref.watch(mediaRepositoryProvider),
    photoSeriesRepository: ref.watch(photoSeriesRepositoryProvider),
    gaiaRepository: ref.watch(gaiaRepositoryProvider),
  );
});

final colorReplacementServiceProvider = Provider<ColorReplacementService>((
  ref,
) {
  return ColorReplacementService(
    db: ref.watch(databaseProvider),
    collections: ref.watch(backupCollectionsProvider),
    // Read lazily, as the import service does: the sweep uploads only after
    // its transaction commits, and building the sync service before then
    // would be work done for nothing on a color nothing turns out to use.
    pushRecords: (collection, records) =>
        ref.read(remoteSyncServiceProvider).pushRecords(collection, records),
  );
});

final trashServiceProvider = Provider<TrashService>((ref) {
  return TrashService(
    db: ref.watch(databaseProvider),
    collections: ref.watch(backupCollectionsProvider),
    // Read lazily, as the import service does: nothing uploads until a
    // restore or an erase has committed.
    push: (collection, records) => ref
        .read(remoteSyncServiceProvider)
        .pushTrashRecords(collection, records),
    restoreMedia: (owner, documentId, parentDeletedAt) => ref
        .read(mediaServiceProvider)
        .restoreReferencesDetachedSince(owner, documentId, parentDeletedAt),
  );
});

/// Everything in the trash, newest deletion first.
///
/// One of the data providers a sync tick invalidates, so a delete, restore or
/// erase made on another device shows up while the trash is open.
final trashItemsProvider = FutureProvider.autoDispose<List<TrashItem>>((ref) {
  return ref.watch(trashServiceProvider).list();
});

final dataExportServiceProvider = Provider<DataExportService>((ref) {
  return DataExportService(
    db: ref.watch(databaseProvider),
    collections: ref.watch(backupCollectionsProvider),
    settingsRepository: ref.watch(settingsRepositoryProvider),
    mediaRepository: ref.watch(mediaRepositoryProvider),
    mediaFileStore: ref.watch(mediaFileStoreProvider),
    vaultMedia: ref.watch(vaultMediaServiceProvider.notifier),
  );
});

final dataImportServiceProvider = Provider<DataImportService>((ref) {
  return DataImportService(
    db: ref.watch(databaseProvider),
    collections: ref.watch(backupCollectionsProvider),
    settingsRepository: ref.watch(settingsRepositoryProvider),
    // Read lazily: the restore uploads only after its transaction commits, and
    // building the sync service before then would be work done for nothing on
    // an import that turns out to change nothing.
    pushRecords: (collection, records) async {
      await ref
          .read(remoteSyncServiceProvider)
          .pushRestoredRecords(collection, records);
      // Restored photos the server says are in Storage, fetched as a pull's
      // would be; and those the backup carried, sent to this account's.
      if (collection == FirestoreCollections.vaultBlobs) {
        ref.read(vaultMediaServiceProvider).notifyChanged();
        unawaited(ref.read(vaultMediaServiceProvider).drainDownloads());
        unawaited(ref.read(vaultMediaServiceProvider).queueLocalOnlyUploads());
      }
    },
    pushSettings: (settings) =>
        ref.read(remoteSyncServiceProvider).pushSettings(settings),
    dropRecords: (collection, records) => ref
        .read(remoteSyncServiceProvider)
        .dropRestoredRecords(collection, records),
    mediaRepository: ref.watch(mediaRepositoryProvider),
    mediaFileStore: ref.watch(mediaFileStoreProvider),
    vaultMedia: ref.watch(vaultMediaServiceProvider.notifier),
  );
});

/// Daily verified backups and guarded restores — AUTO_BACKUP_HLD.md. Started
/// by [VoyagerApp]. Everything is read lazily so the service is built once and
/// its timers are never torn down by an unrelated provider rebuilding.
final autoBackupServiceProvider = ChangeNotifierProvider<AutoBackupService>((
  ref,
) {
  final service = AutoBackupService(
    // App-private and never under Documents, which OneDrive may be syncing
    // (§8.1). One folder per account, so each lists, restores and rotates
    // only backups of its own data.
    directory: () => ref.read(localAccountStoreProvider).backupsDirectory(),
    exporter: () => ref.read(dataExportServiceProvider),
    importer: () => ref.read(dataImportServiceProvider),
    freeBytes: (path) => ref.read(mediaFileStoreProvider).freeBytesAt(path),
    pullPending: () => ref.read(startupPullPendingProvider),
    restoreIncomplete: () =>
        ref.read(localAccountStoreProvider).restoreIncomplete(),
  );
  ref.listen<bool>(startupPullPendingProvider, (_, pending) {
    if (!pending) service.pullEnded();
  });
  return service;
});

/// Scheduled backups of user-chosen folders — FOLDER_BACKUP_HLD.md. Windows
/// only; started by [VoyagerApp]. Read lazily for the same reason as
/// [autoBackupServiceProvider].
final folderBackupServiceProvider = ChangeNotifierProvider<FolderBackupService>(
  (ref) {
    return FolderBackupService(
      // Device-local, beside Voyager's own backups' state (§10.1).
      directory: () async =>
          Directory(p.join((await appSupportRoot()).path, 'folder_backups')),
      freeBytes: (path) => ref.read(mediaFileStoreProvider).freeBytesAt(path),
      notify: (key, title, body) => ref
          .read(reminderOsNotifierProvider)
          .showNow(
            PlannedReminderAlert(
              sourceKey: key,
              title: title,
              body: body,
              fireAt: DateTime.now(),
            ),
          ),
    );
  },
);

/// Alerts when the HeatWatch logger stops recording. Windows only; started by
/// [VoyagerApp].
final heatWatchMonitorProvider = Provider<HeatWatchMonitor>((ref) {
  final monitor = HeatWatchMonitor(
    read: () => readHeatWatchHealth(heatWatchLogDir()),
    notify: (key, title, body) => ref
        .read(reminderOsNotifierProvider)
        .showNow(
          PlannedReminderAlert(
            sourceKey: key,
            title: title,
            body: body,
            fireAt: DateTime.now(),
          ),
        ),
  );
  ref.onDispose(monitor.dispose);
  return monitor;
});

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  return FirebaseAuthRepository(
    FirebaseAuth.instanceFor(app: voyagerFirebaseApp),
  );
});

/// Checks a signed-in account against the owner of this device's local data
/// before it is let in — see `admitAccount`. Null admits at once: only the
/// app overrides it, so a test reading [authNotifierProvider] never reaches
/// the database through it, let alone wipes one.
final accountAdmissionProvider = Provider<AccountAdmission?>((ref) => null);

/// Whether anyone is signed in, for what holds back while nobody is, such as
/// the reminder engine (BUG-355). True unless overridden: only the app
/// overrides it from [authNotifierProvider], so a test reading the engine
/// never reaches Firebase through it.
final signedInProvider = Provider<bool>((ref) => true);

final authNotifierProvider = ChangeNotifierProvider<AuthNotifier>((ref) {
  return AuthNotifier(
    ref.watch(authRepositoryProvider),
    admit: ref.watch(accountAdmissionProvider),
  );
});

final localAccountStoreProvider = Provider<LocalAccountStore>((ref) {
  return LocalAccountStore(
    ref.watch(databaseProvider),
    dataDirectory: appDataDirectory,
    backupsRoot: _backupsRoot,
  );
});

Future<Directory> _backupsRoot() async =>
    Directory(p.join((await appSupportRoot()).path, 'backups'));

final deviceIdProvider = StateProvider<String>((ref) => _fallbackDeviceId);

final syncActivityProvider = ChangeNotifierProvider<SyncActivityController>((
  ref,
) {
  final controller = SyncActivityController(
    settingsRepository: ref.watch(settingsRepositoryProvider),
    saveSettings: (settings) =>
        ref.read(settingsProvider.notifier).saveSettings(settings),
  );
  unawaited(controller.loadFromSettings());
  ref.listen<AsyncValue<AppSettings>>(settingsProvider, (previous, next) {
    next.whenData(controller.applySettings);
  });
  return controller;
});

/// The single gate every Firestore write in the app passes through.
///
/// Deliberately independent of auth, unlike [syncRepositoryProvider]. The gate
/// bounds writes handed to the Firestore *client*, which is a process-wide
/// singleton with one write stream and one local queue — so a repository
/// rebuilt on sign-out and sign-in must not arrive with a fresh allowance on
/// top of a queue that never drained. That is the same mistake
/// [FirestoreWriteGate.hasStartupBacklog] exists to stop across restarts.
///
/// [OutboxSyncWorker] reads this too: it writes straight to Firestore rather
/// than through the repository, so a gate private to the repository would
/// leave the app's overflow path as the one unbounded writer.
final firestoreWriteGateProvider = Provider<FirestoreWriteGate>((ref) {
  final gate = FirestoreWriteGate(
    waitForPendingWrites: FirebaseFirestore.instanceFor(
      app: voyagerFirebaseApp,
    ).waitForPendingWrites,
  );
  ref.onDispose(gate.dispose);
  return gate;
});

/// Overridable so tests can build a real [FirestoreSyncRepository] on a fake.
final firestoreProvider = Provider<FirebaseFirestore>(
  (ref) => FirebaseFirestore.instanceFor(app: voyagerFirebaseApp),
);

final syncRepositoryProvider = Provider<SyncRepository>((ref) {
  // The admitted account, not Firebase's current user: until the admission
  // has made the local data this account's, syncing it would pull into, and
  // push from, another account's store.
  final uid = ref.watch(authNotifierProvider.select((auth) => auth.userId));
  if (uid == null) return NoOpSyncRepository();
  final repository = FirestoreSyncRepository(
    ref.watch(firestoreProvider),
    uid,
    writeGate: ref.watch(firestoreWriteGateProvider),
  );
  ref.onDispose(repository.close);
  return repository;
});

/// Watches whether the sync backend is reachable, for the shell's offline
/// badge.
///
/// Rebuilt with [syncRepositoryProvider], so signing in or out swaps the probe
/// along with the repository behind it. While signed out that repository is a
/// no-op whose ping always succeeds — a local-only session is never reported
/// as offline, because there is nothing it is failing to reach.
///
/// [DevFlags.forceOffline] is read inside the probe (not watched), so flipping
/// the Dev toggle does not rebuild this controller or reset its schedule —
/// the next due probe fails the same way an unreachable Firestore would.
final connectivityStatusProvider =
    ChangeNotifierProvider<ConnectivityStatusController>((ref) {
      final ping = ref.watch(syncRepositoryProvider).ping;
      return ConnectivityStatusController(
        probe: () async {
          if (DevFlags.forceOffline) {
            throw StateError('DevFlags.forceOffline');
          }
          await ping();
        },
      );
    });

final syncEngineProvider = Provider<SyncEngine>((ref) {
  final engine = SyncEngine(
    syncRepository: ref.watch(syncRepositoryProvider),
    deviceId: ref.watch(deviceIdProvider),
    syncActivity: ref.read(syncActivityProvider),
  );
  ref.onDispose(engine.dispose);
  return engine;
});

final weatherApiClientProvider = Provider<WeatherApiClient>((ref) {
  // Only the two fields this reads. Watching the whole settings row rebuilt
  // the client on every settings save, and with it [weatherServiceProvider]
  // and [remoteSyncServiceProvider], which is built from it — see there.
  final direct = ref.watch(
    settingsProvider.select(
      (s) => (
        use: s.valueOrNull?.devUseDirectOpenWeather ?? false,
        key: s.valueOrNull?.devOpenWeatherApiKey,
      ),
    ),
  );
  if (kDebugMode && direct.use) {
    final key =
        direct.key?.trim() ??
        (_openWeatherApiKey.isNotEmpty ? _openWeatherApiKey : null);
    if (key != null && key.isNotEmpty) {
      return DevOpenWeatherClient(apiKey: key);
    }
  } else if (!kDebugMode &&
      !_useCloudFunctions &&
      _openWeatherApiKey.isNotEmpty) {
    return DevOpenWeatherClient(apiKey: _openWeatherApiKey);
  }
  if (isWindows) {
    return CloudFunctionWeatherClient.fromHttp(
      HttpCallableClient(
        projectId: DefaultFirebaseOptions.currentPlatform.projectId,
      ),
    );
  }
  return CloudFunctionWeatherClient.fromFunctions(
    FirebaseFunctions.instanceFor(app: voyagerFirebaseApp),
  );
});

final weatherServiceProvider = Provider<WeatherService>((ref) {
  final weatherApiClient = ref.watch(weatherApiClientProvider);
  return WeatherService(
    settingsRepository: ref.watch(settingsRepositoryProvider),
    syncRepository: ref.watch(syncRepositoryProvider),
    weatherApiClient: weatherApiClient,
    deviceId: ref.watch(deviceIdProvider),
    mergeForecastLocally: weatherApiClient is DevOpenWeatherClient,
  );
});

/// Character operations recorded since each document's last upload.
///
/// Held here rather than inside [RemoteSyncService] so they outlive it: the
/// service is rebuilt whenever a dependency changes, and its disposal cleared
/// the registry — every operation typed since the last upload, gone, with the
/// text still on screen and in SQLite and never again re-emitted.
final charOpRegistryProvider = Provider<CharacterOpRegistry>(
  (ref) => CharacterOpRegistry(),
);

final remoteSyncServiceProvider = Provider<RemoteSyncService>((ref) {
  // Read, not watched: [forceConflictUi] is kept current by the listener
  // below. Watching rebuilt — and disposed — this service on every settings
  // save, including the ones page navigation makes, and the startup
  // `ref.invalidate(settingsProvider)` landed right after live sync started,
  // disposing the controller it had just started.
  final settings = ref.read(settingsProvider).valueOrNull;
  final syncRepository = ref.watch(syncRepositoryProvider);
  final container = ref.container;
  final service = RemoteSyncService(
    syncRepository: syncRepository,
    journalRepository: ref.watch(journalRepositoryProvider),
    dreamRepository: ref.watch(dreamRepositoryProvider),
    todoRepository: ref.watch(todoRepositoryProvider),
    leetCodeRepository: ref.watch(leetCodeRepositoryProvider),
    studyRepository: ref.watch(studyRepositoryProvider),
    workoutRepository: ref.watch(workoutRepositoryProvider),
    jobRepository: ref.watch(jobRepositoryProvider),
    rankingRepository: ref.watch(rankingRepositoryProvider),
    calendarRepository: ref.watch(calendarRepositoryProvider),
    trackerRepository: ref.watch(trackerRepositoryProvider),
    financeRepository: ref.watch(financeRepositoryProvider),
    notificationRepository: ref.watch(notificationRepositoryProvider),
    reminderRepository: ref.watch(reminderRepositoryProvider),
    bucketListRepository: ref.watch(bucketListRepositoryProvider),
    mediaRepository: ref.watch(mediaRepositoryProvider),
    photoSeriesRepository: ref.watch(photoSeriesRepositoryProvider),
    gaiaRepository: ref.watch(gaiaRepositoryProvider),
    settingsRepository: ref.watch(settingsRepositoryProvider),
    syncEngine: ref.watch(syncEngineProvider),
    syncConflictRepository: ref.watch(syncConflictRepositoryProvider),
    onConflictStored: () => container.invalidate(syncConflictsProvider),
    syncActivity: ref.read(syncActivityProvider),
    charOpRegistry: ref.watch(charOpRegistryProvider),
    deviceId: ref.watch(deviceIdProvider),
    forceConflictUi: settings?.devForceConflictUi ?? false,
    watermarkStore: syncRepository is FirestoreSyncRepository
        ? DriftSyncWatermarkStore(
            ref.watch(databaseProvider),
            syncRepository.userId,
          )
        : null,
  );
  ref.listen<AsyncValue<AppSettings>>(settingsProvider, (previous, next) {
    next.whenData((s) => service.forceConflictUi = s.devForceConflictUi);
  });
  // Repository-driven uploads (calendars, trackers, finance, the notification
  // inbox, the bucket list, tag colors, custom words, settings) reach the
  // service through here. Anything written before this point was buffered and
  // replays now.
  final syncedWrites = ref.watch(syncedWriteNotifierProvider);
  syncedWrites.onWrite = (collection, records) {
    if (collection == FirestoreCollections.counterAdjustments) {
      service.pushCounterAdjustments(records);
      return;
    }
    unawaited(service.pushRecords(collection, records));
  };
  // Cleared before a rebuild installs the next service's handler, so a
  // disposed service is never the one a write is handed to.
  ref.onDispose(() => syncedWrites.onWrite = null);
  ref.onDispose(service.dispose);
  return service;
});

final journalWriteCoordinatorProvider = Provider<JournalWriteCoordinator>((
  ref,
) {
  return JournalWriteCoordinator(
    journalRepository: ref.watch(journalRepositoryProvider),
    remoteSync: ref.watch(remoteSyncServiceProvider),
    onEntrySaved: () => invalidateJournalEntryProviders(ref),
  );
});

final dreamWriteCoordinatorProvider = Provider<DreamWriteCoordinator>((ref) {
  return DreamWriteCoordinator(
    dreamRepository: ref.watch(dreamRepositoryProvider),
    remoteSync: ref.watch(remoteSyncServiceProvider),
  );
});

/// App-scoped journal list cache invalidation (safe after widget dispose).
final journalEntryCacheInvalidatorProvider = Provider<void Function()>((ref) {
  return () => invalidateJournalEntryProviders(ref);
});

// Typed: [remoteSyncServiceProvider] refreshes it and it reads that one back.
final FutureProvider<List<SyncConflict>> syncConflictsProvider =
    FutureProvider<List<SyncConflict>>((ref) async {
      return ref.watch(remoteSyncServiceProvider).listConflicts();
    });

final firestorePullServiceProvider = Provider<RemoteSyncService>(
  (ref) => ref.watch(remoteSyncServiceProvider),
);

final liveSyncProvider = Provider<LiveSyncController>((ref) {
  final controller = LiveSyncController(
    remoteSync: ref.watch(remoteSyncServiceProvider),
    syncRepository: ref.watch(syncRepositoryProvider),
    onChanged: (collection) {
      invalidateProvidersForRemoteChange(ref, collection);
      // An entry another device just wrote may carry a quote this journal
      // should now hold back.
      ref.invalidate(quoteHistoryProvider);
      switch (collection) {
        case FirestoreCollections.todoTasks:
          ref.read(remoteTodoTasksEpochProvider.notifier).state++;
        // A pull writes the media rows straight to the repository, which
        // tells no one: an image added, removed or reordered on another
        // device never reached an entry already open here (BUG-260).
        case FirestoreCollections.mediaAssets ||
            FirestoreCollections.mediaReferences:
          ref.read(mediaServiceProvider).notifyChanged();
          // Background prefetch means images learned while running too, not
          // only those the startup pull brought (BUG-263). Settings checked
          // inside.
          unawaited(ref.read(mediaTransferWorkerProvider).prefetchMissing());
        // Thumbnails are fetched as soon as they are learned of.
        case FirestoreCollections.vaultBlobs:
          ref.read(vaultMediaServiceProvider).notifyChanged();
          unawaited(ref.read(vaultMediaServiceProvider).drainDownloads());
        // The image switches sync, so turning uploads (or prefetch) on on
        // another device has to start what the switch starts there: this
        // device may hold images kept local while uploads were off (BUG-262).
        // Both check the settings inside.
        case FirestoreCollections.settings:
          unawaited(ref.read(mediaServiceProvider).queueLocalOnlyUploads());
          unawaited(ref.read(mediaTransferWorkerProvider).prefetchMissing());
          unawaited(
            ref.read(vaultMediaServiceProvider).queueLocalOnlyUploads(),
          );
          unawaited(ref.read(vaultMediaServiceProvider).drainDownloads());
      }
    },
  );
  ref.onDispose(controller.dispose);
  return controller;
});

final cachedCurrentWeatherProvider = Provider<WeatherSnapshot?>((ref) {
  final settings = ref.watch(settingsProvider.settled).valueOrNull;
  if (settings == null) return null;
  return ref.read(weatherServiceProvider).readCachedSnapshot(settings);
});

final currentWeatherProvider = FutureProvider<WeatherSnapshot?>((ref) async {
  ref.watch(settingsProvider.settled);
  return ref.read(weatherServiceProvider).refreshIfNeeded();
});

final weatherForecastProvider = FutureProvider<WeatherForecast?>((ref) async {
  ref.watch(
    settingsProvider.select(
      (async) => (
        async.valueOrNull?.weatherLat,
        async.valueOrNull?.weatherLon,
        async.valueOrNull?.weatherLocationUpdatedAt,
        async.valueOrNull?.devUseDirectOpenWeather,
      ),
    ),
  );
  return ref.read(weatherServiceProvider).fetchForecastIfNeeded();
});

/// Last daily card selected in the forecast popup (calendar date, local).
final weatherForecastLastDayProvider = StateProvider<DateTime?>((ref) => null);

/// In-memory chart colors so legend updates without refetching forecast data.
final weatherChartColorsProvider = StateProvider<({int? temp, int? rain})>(
  (ref) => (temp: null, rain: null),
);

final searchServiceProvider = Provider((_) => SearchService());
final analyticsServiceProvider = Provider((_) => AnalyticsService());
final periodicPromptServiceProvider = Provider((_) => PeriodicPromptService());

final quoteBankProvider = StateProvider<QuoteBank>(
  (ref) => QuoteBank(const []),
);

/// The user's own quotes, newest first.
final customQuotesProvider = FutureProvider<List<CustomQuote>>((ref) {
  return ref.watch(settingsRepositoryProvider).getCustomQuotes();
});

/// Everything a new journal entry can draw from: the user's own quotes, plus
/// the bundled ones unless [AppSettings.customQuotesOnly] is on. The
/// browse-and-pick dialog lists exactly this.
final quotePoolProvider = FutureProvider<List<Quote>>((ref) async {
  // `selectAsync`, not a plain watch: it waits for settings to actually load
  // rather than reading the loading state as false and rebuilding a moment
  // later, and it leaves the pool alone when some *other* setting changes —
  // a rebuild there would needlessly rebuild [QuoteBank] and re-query its
  // history.
  final customOnly = await ref.watch(
    settingsProvider.selectAsync((s) => s.customQuotesOnly),
  );
  final bundled = customOnly
      ? const <Quote>[]
      : await ref.watch(bundledQuotesProvider.future);
  final custom = await ref.watch(customQuotesProvider.future);
  return [for (final q in custom) q.toQuote(), ...bundled];
});

final bundledQuotesProvider = FutureProvider<List<Quote>>((ref) {
  ref.keepAlive();
  return loadQuotesFromAssets();
});

/// When each journal last drew each quote, from the local entries. Kept in
/// step with this device's draws by [QuoteBank] itself; invalidated after the
/// startup pull and each live-sync change, which bring in draws made on other
/// devices.
final quoteHistoryProvider = FutureProvider<Map<String, Map<String, DateTime>>>(
  (ref) {
    ref.keepAlive();
    return ref.read(journalRepositoryProvider).lastQuoteUseByJournal();
  },
);

/// Rebuilds [quoteBankProvider] whenever the pool or the history changes, so a
/// quote the user just added is immediately eligible to be drawn.
final quotesLoadedProvider = FutureProvider<void>((ref) async {
  ref.keepAlive();
  // A rebuild that starts while this one is still waiting must win even if
  // this one finishes last; otherwise it installs a bank over the old pool.
  var superseded = false;
  ref.onDispose(() => superseded = true);
  final (quotes, lastUsed) = await (
    ref.watch(quotePoolProvider.future),
    ref.watch(quoteHistoryProvider.future),
  ).wait;
  if (superseded) return;
  ref.read(quoteBankProvider.notifier).state = QuoteBank(
    quotes,
    lastUsed: lastUsed,
  );
});

/// The call in progress. On a fresh install the bootstrap and Gaia ask at
/// once, and each minting its own id left Gaia keyed to one that was never
/// saved.
Future<String>? _ensuringDeviceId;

Future<String> ensureDeviceId(SettingsRepository settingsRepository) =>
    _ensuringDeviceId ??= _ensureDeviceId(
      settingsRepository,
    ).whenComplete(() => _ensuringDeviceId = null);

Future<String> _ensureDeviceId(SettingsRepository settingsRepository) async {
  final settings = await settingsRepository.getSettings();
  if (settings.deviceId != null && settings.deviceId!.isNotEmpty) {
    return settings.deviceId!;
  }
  final id = newId();
  await settingsRepository.saveSettings(settings.copyWith(deviceId: id));
  return id;
}

final googleCalendarSyncProvider = Provider((ref) {
  return GoogleCalendarSyncService(
    ref.watch(syncRepositoryProvider),
    ref.watch(calendarRepositoryProvider),
    ref.watch(deviceIdProvider),
  );
});

final lazyLoadProvider = Provider((ref) {
  return LazyLoadService(ref.watch(journalRepositoryProvider));
});

final backgroundSyncOrchestratorProvider = Provider((ref) {
  return BackgroundSyncOrchestrator(
    journalRepository: ref.watch(journalRepositoryProvider),
    dreamRepository: ref.watch(dreamRepositoryProvider),
    todoRepository: ref.watch(todoRepositoryProvider),
    calendarRepository: ref.watch(calendarRepositoryProvider),
    trackerRepository: ref.watch(trackerRepositoryProvider),
    financeRepository: ref.watch(financeRepositoryProvider),
    leetCodeRepository: ref.watch(leetCodeRepositoryProvider),
    studyRepository: ref.watch(studyRepositoryProvider),
    workoutRepository: ref.watch(workoutRepositoryProvider),
    jobRepository: ref.watch(jobRepositoryProvider),
    rankingRepository: ref.watch(rankingRepositoryProvider),
    notificationRepository: ref.watch(notificationRepositoryProvider),
    reminderRepository: ref.watch(reminderRepositoryProvider),
    bucketListRepository: ref.watch(bucketListRepositoryProvider),
    settingsRepository: ref.watch(settingsRepositoryProvider),
    // Read, not watched: the purge runs once per launch, and rebuilding the
    // orchestrator every time an image changes would buy nothing.
    mediaPurge: (now) => ref
        .read(mediaServiceProvider)
        .purgeExpired(now, storage: ref.read(mediaStorageProvider)),
    vaultMediaPurge: (now) =>
        ref.read(vaultMediaServiceProvider).purgeExpired(now),
  );
});

/// The app's settings row.
///
/// A notifier rather than a plain [FutureProvider] purely so [saveSettings]
/// exists — see its doc for what that buys.
class SettingsNotifier extends AsyncNotifier<AppSettings> {
  @override
  Future<AppSettings> build() {
    ref.keepAlive();
    return ref.watch(settingsRepositoryProvider).getSettings();
  }

  /// Persists [settings] and publishes it in the same step.
  ///
  /// The alternative — write, then `ref.invalidate(settingsProvider)` — costs
  /// every watcher *two* rebuilds for one change: one when the provider goes
  /// into its refreshing state, and one when the re-read row comes back off
  /// the disk a frame or more later. Every page in the shell watches this
  /// provider and they all stay mounted behind the navigation shell, so that
  /// second pass is a whole-app rebuild for a value this method is already
  /// holding.
  ///
  /// Published *before* the await, not after. A menu row computes its delta
  /// against the current settings, so while the write was in flight a second
  /// tap read the pre-write value and its whole-object save silently undid the
  /// first — two deltas against one base, each cancelling the other.
  /// Publishing first makes each delta apply to the outcome of the one before
  /// it.
  ///
  /// The two snippet lists are published as they currently are, not as
  /// [settings] carries them: the repository doesn't write them (see
  /// [saveSnippets]), so a caller holding an older copy must not make a
  /// snippet that arrived since disappear from the screen.
  ///
  /// The inbox tracker and note orders are taken from this notifier's state
  /// for a similar reason: [saveInboxTrackerOrder] and [saveInboxNoteOrder]
  /// set them without telling anyone, so a caller's copy of the settings can
  /// predate them.
  Future<void> saveSettings(AppSettings settings) async {
    settings = settings.copyWith(
      inboxTrackerOrder: state.valueOrNull?.inboxTrackerOrder,
      inboxPinnedNoteOrder: state.valueOrNull?.inboxPinnedNoteOrder,
      inboxSecureNoteOrder: state.valueOrNull?.inboxSecureNoteOrder,
    );
    final current = state.valueOrNull;
    state = AsyncData(
      current == null
          ? settings
          : settings.copyWith(
              snippets: current.snippets,
              jobExperienceSnippets: current.jobExperienceSnippets,
              // Not written by the repository either; an older copy would
              // flip the inbox's Log stats section against the stored value.
              inboxLogStatsExpanded: current.inboxLogStatsExpanded,
              assetValuationsExpanded: current.assetValuationsExpanded,
            ),
    );
    await ref.read(settingsRepositoryProvider).saveSettings(settings);
  }

  /// Persists [AppSettings.inboxTrackerOrder] and takes it into this
  /// notifier's state without notifying: a publish would rebuild every page in
  /// the shell on each drop of a Log stats row. The list, the only reader,
  /// rebuilds itself. Set before the await, so it reads the new order at once.
  Future<void> saveInboxTrackerOrder(List<String> ids) async {
    final current = state.valueOrNull;
    if (current != null) {
      _quiet = true;
      try {
        state = AsyncData(current.copyWith(inboxTrackerOrder: ids));
      } finally {
        _quiet = false;
      }
    }
    await ref.read(settingsRepositoryProvider).saveInboxTrackerOrder(ids);
  }

  /// [saveInboxTrackerOrder] for the inbox's Reminders, or its Secure Notes
  /// when [secure].
  Future<void> saveInboxNoteOrder(
    List<String> ids, {
    required bool secure,
  }) async {
    final current = state.valueOrNull;
    if (current != null) {
      _quiet = true;
      try {
        state = AsyncData(
          secure
              ? current.copyWith(inboxSecureNoteOrder: ids)
              : current.copyWith(inboxPinnedNoteOrder: ids),
        );
      } finally {
        _quiet = false;
      }
    }
    await ref
        .read(settingsRepositoryProvider)
        .saveInboxNoteOrder(ids, secure: secure);
  }

  /// Set while [saveInboxTrackerOrder] or [saveInboxNoteOrder] updates the
  /// state.
  bool _quiet = false;

  @override
  bool updateShouldNotify(
    AsyncValue<AppSettings> previous,
    AsyncValue<AppSettings> next,
  ) => !_quiet && super.updateShouldNotify(previous, next);

  /// Persists the user's edit to [AppSettings.snippets] — [before] is the list
  /// the editor started from, [after] the one it produced — as a change to
  /// just the snippets it touched, then publishes the stored list.
  Future<void> saveSnippets(List<Snippet> before, List<Snippet> after) async {
    final current = state.valueOrNull;
    if (current != null) state = AsyncData(current.copyWith(snippets: after));
    final repository = ref.read(settingsRepositoryProvider);
    await repository.applySnippetEdit(before, after);
    final stored = [
      for (final record in await repository.getSnippetRecords()) record.item,
    ];
    final latest = state.valueOrNull;
    if (latest != null) state = AsyncData(latest.copyWith(snippets: stored));
  }

  /// [saveSnippets] for [AppSettings.jobExperienceSnippets].
  Future<void> saveJobExperienceSnippets(
    List<JobExperienceSnippet> before,
    List<JobExperienceSnippet> after,
  ) async {
    final current = state.valueOrNull;
    if (current != null) {
      state = AsyncData(current.copyWith(jobExperienceSnippets: after));
    }
    final repository = ref.read(settingsRepositoryProvider);
    await repository.applyJobExperienceSnippetEdit(before, after);
    final stored = [
      for (final record in await repository.getJobExperienceSnippetRecords())
        record.item,
    ];
    final latest = state.valueOrNull;
    if (latest != null) {
      state = AsyncData(latest.copyWith(jobExperienceSnippets: stored));
    }
  }
}

final settingsProvider = AsyncNotifierProvider<SettingsNotifier, AppSettings>(
  SettingsNotifier.new,
);

final colorPaletteProvider = Provider<List<int>>((ref) {
  return ref.watch(settingsProvider.settled).valueOrNull?.colorPalette ??
      defaultColorPalette;
});

/// The user's snippet settings in the form every text field reads them.
///
/// A provider rather than a plain read so the [SnippetIndex] — which buckets
/// triggers for the keystroke path — is compiled once per settings change and
/// then shared by every mounted field, instead of being rebuilt on each app
/// rebuild.
///
/// An unrelated settings write must not reach a field, because re-publishing
/// the index tears down whatever tabstop session that field has open. Two
/// things enforce that, and both are needed:
///
///  * the [select] here, which holds the snippet list by identity —
///    [AppSettings.copyWith] passes the same instance through when snippets
///    are not the field being changed, so a toggle elsewhere stops right here;
///  * [SnippetIndex]'s value equality, for `ref.invalidate(settingsProvider)`,
///    which re-reads the row and so *does* hand back a new list instance. The
///    index compiled from it compares equal, so [SnippetScopeData] does too and
///    `updateShouldNotify` stays false.
final snippetScopeProvider = Provider<SnippetScopeData>((ref) {
  final config = ref.watch(
    settingsProvider.select((async) {
      final settings = async.valueOrNull;
      return (
        enabled: settings?.snippetsEnabled ?? false,
        expandKey: settings?.snippetExpandKey,
        snippets: settings?.snippets,
      );
    }),
  );
  final expandKey = config.expandKey;
  final snippets = config.snippets;
  if (expandKey == null || snippets == null) return SnippetScopeData.disabled;
  return SnippetScopeData(
    enabled: config.enabled,
    expandKey: expandKey,
    index: SnippetIndex.from(snippets),
  );
});

/// The user's autocorrect setting, paired with the dictionary it corrects
/// against.
///
/// The service travels with the flag because `VimTextScope`, which owns the
/// per-field sessions, has no Riverpod ref of its own — see
/// [AutocorrectScopeData]. It is a single long-lived instance, so this
/// provider only re-publishes when the *flag* moves.
final autocorrectScopeProvider = Provider<AutocorrectScopeData>((ref) {
  final enabled = ref.watch(
    settingsProvider.select((async) => async.valueOrNull?.autocorrectEnabled),
  );
  if (enabled == null) return AutocorrectScopeData.disabled;
  return AutocorrectScopeData(
    enabled: enabled,
    service: ref.watch(voyagerSpellCheckServiceProvider),
  );
});

/// The active theme mode. Watched narrowly so a theme flip rebuilds
/// [MaterialApp] but nothing else re-derives from it.
final themeModeProvider = Provider<AppThemeMode>((ref) {
  return ref.watch(
    settingsProvider.select((s) => s.value?.themeMode ?? AppThemeMode.dark),
  );
});

/// Live petal-field parameters, sourced from settings. Unlike the geometric
/// params there is no debounced write-back notifier here — the petal settings
/// are only ever changed from the settings page, which saves directly.
final petalFieldParamsProvider = Provider<PetalFieldParams>((ref) {
  final s = ref.watch(settingsProvider.settled).valueOrNull;
  if (s == null) return PetalFieldParams.defaults;
  return PetalFieldParams(
    color: Color(s.petalColor),
    minorColors: s.minorPetalColors.map(Color.new).toList(),
    maxPetals: s.petalMaxCount,
    fallSpeed: s.petalFallSpeed,
    windFrequency: s.petalWindFrequency,
    windStrength: s.petalWindStrength,
  );
});

final journalsProvider = FutureProvider((ref) {
  ref.keepAlive();
  return ref.watch(journalRepositoryProvider).listJournals();
});

final journalEntriesProvider = FutureProvider((ref) {
  ref.keepAlive();
  return ref.watch(lazyLoadProvider).loadRecentEntries();
});

/// Every live entry, newest first. Shares the journal page's read of the same
/// rows rather than reading them all a second time (BUG-281).
final allJournalEntriesProvider = FutureProvider((ref) {
  ref.keepAlive();
  return ref.watch(journalListEntriesProvider(allJournalEntriesScope).future);
});

/// Journal entry list scope: [allJournalEntriesScope] for recent entries across
/// all journals, otherwise a specific journal id for that journal's full list.
const allJournalEntriesScope = '__all__';

final _journalEntryProviders = <ProviderOrFamily>[
  journalEntriesProvider,
  allJournalEntriesProvider,
  journalListEntriesProvider,
  journalEntryCountsProvider,
  journalAllEntryIdsProvider,
];

void invalidateJournalEntryProviders(Ref ref) {
  for (final provider in _journalEntryProviders) {
    ref.invalidate(provider);
  }
}

final journalEntryCountsProvider = FutureProvider<Map<String, int>>((
  ref,
) async {
  ref.keepAlive();
  return ref.watch(journalRepositoryProvider).countEntriesByJournal();
});

/// All persisted journal entry IDs, **including deleted ones**.
/// Used by the journal page to evict stale in-memory pending entries that were
/// soft-deleted (e.g. by an import), which wouldn't appear in the
/// non-deleted [journalListEntriesProvider] list.
final journalAllEntryIdsProvider = FutureProvider<Set<String>>((ref) {
  ref.keepAlive();
  return ref.watch(journalRepositoryProvider).getAllEntryIds();
});

final journalListEntriesProvider =
    FutureProvider.family<List<JournalEntry>, String>((ref, scope) {
      ref.keepAlive();
      final repo = ref.watch(journalRepositoryProvider);
      if (scope == allJournalEntriesScope) {
        return repo.listEntries();
      }
      return repo.listEntries(journalId: scope);
    });

final allDreamEntriesProvider = FutureProvider((ref) {
  ref.keepAlive();
  return ref
      .watch(dreamRepositoryProvider)
      .getAllEntries(includeDeleted: false);
});

final todoListsProvider = FutureProvider((ref) {
  ref.keepAlive();
  return ref.watch(todoRepositoryProvider).listLists();
});

final todoTasksProvider = FutureProvider.family<List<TodoTask>, String>((
  ref,
  listId,
) {
  ref.keepAlive();
  return ref.watch(todoRepositoryProvider).listTasks(listId);
});

/// Moves on each time live sync brings in tasks written on another device.
/// Subtasks have no provider of their own, so the To-Do page's subtask counts
/// and the edit panel's list re-read them on it (BUG-251).
final remoteTodoTasksEpochProvider = StateProvider<int>((ref) => 0);

final allTodoTasksProvider = FutureProvider<List<TodoTask>>((ref) async {
  ref.keepAlive();
  final lists = await ref.watch(todoListsProvider.future);
  final all = <TodoTask>[];
  for (final list in lists) {
    // Route through the per-list family provider (instead of calling the
    // repository directly) so this reuses its cache: invalidating this
    // provider alone — which happens on every save — no longer forces a
    // re-query of every list's tasks, only the ones whose own
    // todoTasksProvider(listId) was actually invalidated.
    all.addAll(await ref.watch(todoTasksProvider(list.id).future));
  }
  return all;
});

final todoListStatsProvider =
    FutureProvider<Map<String, ({int active, int completed})>>((ref) async {
      ref.keepAlive();
      final lists = await ref.watch(todoListsProvider.future);
      final stats = <String, ({int active, int completed})>{};
      for (final list in lists) {
        final tasks = await ref.watch(todoTasksProvider(list.id).future);
        stats[list.id] = (
          active: tasks.where((t) => !t.completed).length,
          completed: tasks.where((t) => t.completed).length,
        );
      }
      return stats;
    });

final calendarsProvider = FutureProvider((ref) {
  ref.keepAlive();
  return ref.watch(calendarRepositoryProvider).listCalendars();
});

/// Calendar events scope: `null` = "All calendars" (union of every calendar's
/// events), otherwise a specific calendar id for that calendar's events only.
final calendarEventsProvider =
    FutureProvider.family<List<CalendarEvent>, String?>((ref, calendarId) {
      ref.keepAlive();
      final repo = ref.watch(calendarRepositoryProvider);
      if (calendarId == null) return repo.listEvents();
      return repo.listEvents(calendarId: calendarId);
    });

/// Every event the calendar page draws for the scope it has open.
///
/// `null` is the all-view, exactly [calendarEventsProvider]'s. A calendar id
/// is the host: its own events plus those of every live calendar it overlays
/// ([visibleOverlayCalendarIds]). Overlay events are borrowed, not copied, and
/// the union is flat. [calendarEventsProvider] itself stays "owned by this
/// calendar" for counts, deletes and backups.
///
/// Only the host's overlay ids are selected out of [calendarsProvider] — joined,
/// since a fresh List never compares equal — so renaming or recolouring a
/// calendar does not re-query every event.
final calendarViewEventsProvider =
    FutureProvider.family<List<CalendarEvent>, String?>((
      ref,
      calendarId,
    ) async {
      ref.keepAlive();
      if (calendarId == null) {
        return ref.watch(calendarEventsProvider(null).future);
      }
      final overlayIds = await ref.watch(
        calendarsProvider.selectAsync(
          (calendars) =>
              visibleOverlayCalendarIds(calendarId, calendars).join(','),
        ),
      );
      final lists = await Future.wait([
        ref.watch(calendarEventsProvider(calendarId).future),
        if (overlayIds.isNotEmpty)
          for (final id in overlayIds.split(','))
            ref.watch(calendarEventsProvider(id).future),
      ]);
      return [for (final list in lists) ...list];
    });

final calendarTodoMarkersProvider = FutureProvider<List<CalendarTodoMarker>>((
  ref,
) async {
  ref.keepAlive();
  final tasks = await ref.watch(allTodoTasksProvider.future);
  final lists = await ref.watch(todoListsProvider.future);
  final settings =
      ref.watch(settingsProvider.settled).value ?? const AppSettings();
  final listColors = {for (final list in lists) list.id: list.colorValue};
  return buildCalendarTodoMarkers(
    tasks,
    listColors,
    fallbackColorValue: settings.accentColor,
    hideCompleted: settings.hideCompletedTasks,
  );
});

final trackersProvider = FutureProvider((ref) {
  ref.keepAlive();
  return ref.watch(trackerRepositoryProvider).listTrackers();
});

/// All non-deleted ledger transactions, newest first.
final transactionsProvider = FutureProvider<List<FinancialTransaction>>((ref) {
  ref.keepAlive();
  return ref.watch(financeRepositoryProvider).listTransactions();
});

/// All non-deleted tracked LeetCode problems, newest-solved first.
final leetcodeProblemsProvider = FutureProvider<List<LeetCodeProblem>>((ref) {
  ref.keepAlive();
  return ref.watch(leetCodeRepositoryProvider).listProblems();
});

/// Every review the user has graded in a Review Deck session, live rows only.
/// Bucketed into days by the activity chart and calendar.
final leetcodeReviewLogProvider = FutureProvider<List<LeetCodeReviewLog>>((
  ref,
) {
  ref.keepAlive();
  return ref.watch(leetCodeRepositoryProvider).listReviewLogs();
});

final leetCodeApiClientProvider = Provider<LeetCodeApiClient>((ref) {
  final client = LeetCodeApiClient();
  ref.onDispose(client.close);
  return client;
});

/// Folders/decks directly under [parentFolderId] (null = root level), per
/// the breadcrumb-stack navigation model in STUDY.md.
final studyFoldersProvider = FutureProvider.family<List<StudyFolder>, String?>((
  ref,
  parentFolderId,
) {
  ref.keepAlive();
  return ref
      .watch(studyRepositoryProvider)
      .listFolders(parentFolderId: parentFolderId);
});

/// Single-folder lookup by id, used to render breadcrumb pill labels for the
/// current navigation stack without loading a whole level's children.
final studyFolderByIdProvider = FutureProvider.family<StudyFolder?, String>((
  ref,
  id,
) {
  ref.keepAlive();
  return ref.watch(studyRepositoryProvider).getFolder(id);
});

final studyDecksProvider = FutureProvider.family<List<StudyDeck>, String?>((
  ref,
  parentFolderId,
) {
  ref.keepAlive();
  return ref
      .watch(studyRepositoryProvider)
      .listDecks(parentFolderId: parentFolderId);
});

final studyDeckByIdProvider = FutureProvider.family<StudyDeck?, String>((
  ref,
  id,
) {
  ref.keepAlive();
  return ref.watch(studyRepositoryProvider).getDeck(id);
});

final studyCardsProvider = FutureProvider.family<List<StudyCard>, String>((
  ref,
  deckId,
) {
  ref.keepAlive();
  return ref.watch(studyRepositoryProvider).listCards(deckId);
});

/// Every live card in the library, flattened across decks and folders. Backs
/// the Hub's "study everything due" entry point, which works from a set of
/// card ids that can span decks rather than from one deck's roster.
final studyAllCardsProvider = FutureProvider<List<StudyCard>>((ref) {
  ref.keepAlive();
  return ref.watch(studyRepositoryProvider).getAllCards(includeDeleted: false);
});

/// The randomness a study or LeetCode session shuffles its queue with when it
/// opens. Tests override it to pin the deck's order.
final sessionShuffleRandomProvider = Provider<Random>((ref) => Random());

/// Every live deck in the library, flattened across folders — the names a
/// linked card's source label and a placeholder's title read live.
final studyAllDecksProvider = FutureProvider<List<StudyDeck>>((ref) {
  ref.keepAlive();
  return ref.watch(studyRepositoryProvider).getAllDecks(includeDeleted: false);
});

/// Every live deck-in-deck link (STUDY_DECK_LINKS_HLD.md).
final studyDeckLinksProvider = FutureProvider<List<StudyDeckLink>>((ref) {
  ref.keepAlive();
  return ref.watch(studyRepositoryProvider).listDeckLinks();
});

/// Decks, cards and links resolved together, so every surface that asks what
/// a deck's effective card set is gets the same answer from one pass.
final studyDeckGraphProvider = FutureProvider<StudyDeckGraph>((ref) async {
  final decks = await ref.watch(studyAllDecksProvider.future);
  final cards = await ref.watch(studyAllCardsProvider.future);
  final links = await ref.watch(studyDeckLinksProvider.future);
  return StudyDeckGraph(decks: decks, cards: cards, links: links);
});

/// The images attached to one study card, split by the face they sit on and
/// ordered as the carousel shows them.
typedef StudyCardImages = ({List<MediaAsset> front, List<MediaAsset> back});

/// Every study card's front and back gallery, in one pass.
///
/// One query for the whole library rather than a load per card: the deck
/// grid renders a hundred tiles at a time and each of them has to know
/// whether its side carries images. Keyed by card id; a card with no images
/// is simply absent.
///
/// Watches [mediaServiceProvider] so attaching, removing or reordering an
/// image re-runs this — which is what repaints the editor's preview and the
/// session card without either of them tracking a transfer.
final studyCardImagesProvider = FutureProvider<Map<String, StudyCardImages>>((
  ref,
) async {
  final service = ref.watch(mediaServiceProvider);
  final references = await service.repository.listReferences();
  final byCard = <String, List<MediaReference>>{};
  for (final reference in references) {
    if (reference.collection != FirestoreCollections.studyCards) continue;
    if (reference.facet != MediaFacet.front &&
        reference.facet != MediaFacet.back) {
      continue;
    }
    byCard.putIfAbsent(reference.documentId, () => []).add(reference);
  }
  final images = <String, StudyCardImages>{};
  for (final entry in byCard.entries) {
    final ordered = entry.value
      ..sort((a, b) {
        final bySortOrder = a.sortOrder.compareTo(b.sortOrder);
        return bySortOrder != 0
            ? bySortOrder
            : a.createdAt.compareTo(b.createdAt);
      });
    images[entry.key] = (
      front: await service.assetsFor([
        for (final r in ordered)
          if (r.facet == MediaFacet.front) r,
      ]),
      back: await service.assetsFor([
        for (final r in ordered)
          if (r.facet == MediaFacet.back) r,
      ]),
    );
  }
  return images;
});

/// Global Study Hub header stats.
///
/// No `pendingToday` here. STUDY.md's "cards pending review today" is shown by
/// the Hub's own Study button, which derives both the number and the id set it
/// hands the session from [studyAllCardsProvider] — one list, so the button can
/// never offer to study a count different from the one it shows. A second
/// `countDueCards()` here would be a full scan of `study_cards` on every
/// invalidation, resolved against a different `now`, for a figure nothing
/// renders.
final studyStatsProvider =
    FutureProvider<({int reviewedToday, int reviewedTotal})>((ref) async {
      final repo = ref.watch(studyRepositoryProvider);
      final reviewedToday = await repo.countCardsReviewedToday();
      final reviewedTotal = await repo.countCardsReviewedTotal();
      return (reviewedToday: reviewedToday, reviewedTotal: reviewedTotal);
    });

/// Per-deck tile stats shown in the library grid and Workbench header.
///
/// [total] and [due] count the deck's effective set — its own cards plus every
/// enabled link's, recursively, each card once (STUDY_DECK_LINKS_HLD.md §8).
/// [own] is the native share of [total].
final studyDeckStatsProvider =
    FutureProvider.family<({int own, int total, int due}), String>((
      ref,
      deckId,
    ) async {
      final graph = await ref.watch(studyDeckGraphProvider.future);
      final cards = graph.effectiveCards(deckId);
      final now = utcNow();
      return (
        own: graph.ownCards(deckId).length,
        total: cards.length,
        due: cards.where((c) => !c.dueAt.isAfter(now)).length,
      );
    });

/// Creates the two plans and the starter exercise library. Every workout
/// provider below waits on this, so the planner can never render against a
/// half-seeded database on first launch.
final workoutSeedProvider = FutureProvider<void>((ref) async {
  ref.keepAlive();
  await ref.watch(workoutRepositoryProvider).ensureSeeded();
});

final exercisesProvider = FutureProvider<List<Exercise>>((ref) async {
  ref.keepAlive();
  await ref.watch(workoutSeedProvider.future);
  return ref.watch(workoutRepositoryProvider).listExercises();
});

final workoutPlansProvider = FutureProvider<List<WorkoutPlan>>((ref) async {
  ref.keepAlive();
  await ref.watch(workoutSeedProvider.future);
  return ref.watch(workoutRepositoryProvider).listPlans();
});

/// The plan that decides what "today's workout" is. Null only in the window
/// before seeding completes.
///
/// Two offline devices can each activate a different plan and both come out
/// of sync flagged active. The most recently changed one wins, so every
/// device resolves the tie the same way instead of by SQLite row order.
final activeWorkoutPlanProvider = Provider<WorkoutPlan?>((ref) {
  final plans = ref.watch(workoutPlansProvider.settled).valueOrNull;
  if (plans == null || plans.isEmpty) return null;
  WorkoutPlan? newest;
  for (final plan in plans) {
    if (!plan.isActive) continue;
    if (newest == null || plan.updatedAt.isAfter(newest.updatedAt)) {
      newest = plan;
    }
  }
  return newest ?? plans.first;
});

final workoutPlanEntriesProvider =
    FutureProvider.family<List<WorkoutPlanEntry>, String>((ref, planId) async {
      ref.keepAlive();
      await ref.watch(workoutSeedProvider.future);
      return ref.watch(workoutRepositoryProvider).listPlanEntries(planId);
    });

final workoutSessionsProvider = FutureProvider<List<WorkoutSession>>((
  ref,
) async {
  ref.keepAlive();
  return ref.watch(workoutRepositoryProvider).listSessions();
});

/// The in-progress workout, if any. Drives the floating island's existence.
final activeWorkoutSessionProvider = FutureProvider<WorkoutSession?>((
  ref,
) async {
  ref.keepAlive();
  return ref.watch(workoutRepositoryProvider).getActiveSession();
});

final workoutSetLogsProvider =
    FutureProvider.family<List<WorkoutSetLog>, String>((ref, sessionId) {
      ref.keepAlive();
      return ref
          .watch(workoutRepositoryProvider)
          .listSetLogs(sessionId: sessionId);
    });

/// Every completed set of one exercise across all time, for the detail view's
/// sparkline and volume heatmap.
final exerciseSetLogsProvider =
    FutureProvider.family<List<WorkoutSetLog>, String>((ref, exerciseId) {
      ref.keepAlive();
      return ref
          .watch(workoutRepositoryProvider)
          .listSetLogs(exerciseId: exerciseId);
    });

/// Local calendar days that carry at least one finished workout with a
/// completed set. Backs both the calendar day icon and the analytics "worked
/// out" boolean, so the two can never disagree about what counts.
///
/// Enforced here rather than at finish time so sessions that arrive through
/// sync, or were finished before the rule existed, are held to it too.
final workoutDaysProvider = FutureProvider<Set<DateTime>>((ref) async {
  ref.keepAlive();
  final sessions = await ref.watch(workoutSessionsProvider.future);
  final withWork = await ref
      .watch(workoutRepositoryProvider)
      .listSessionIdsWithCompletedSets();
  return {
    for (final session in sessions)
      if (session.endedAt != null && withWork.contains(session.id))
        workoutCalendarDate(session.date),
  };
});

/// App-scoped invalidator, safe to call after the widget that captured it has
/// been disposed — which the exercise detail view needs when it flushes a
/// pending form-cue edit on the way out.
final workoutCacheInvalidatorProvider = Provider<void Function()>((ref) {
  return () => invalidateWorkoutProviders(ref);
});

/// Every read provider that a workout write can invalidate. Listed once so
/// the [Ref] and [WidgetRef] entry points below cannot fall out of step —
/// which they would, silently leaving one call site showing stale numbers.
final _workoutDataProviders = <ProviderOrFamily>[
  exercisesProvider,
  workoutPlansProvider,
  workoutPlanEntriesProvider,
  workoutSessionsProvider,
  activeWorkoutSessionProvider,
  workoutSetLogsProvider,
  exerciseSetLogsProvider,
  workoutDaysProvider,
];

void invalidateWorkoutProviders(Ref ref) {
  for (final provider in _workoutDataProviders) {
    ref.invalidate(provider);
  }
}

/// Widget-side counterpart of [invalidateWorkoutProviders].
void invalidateWorkoutProvidersFrom(WidgetRef ref) {
  for (final provider in _workoutDataProviders) {
    ref.invalidate(provider);
  }
}

/// [invalidateWorkoutProviders] for a caller holding a container — a soft
/// delete's undo, which outlives the widget that asked for the delete.
void invalidateWorkoutProvidersIn(ProviderContainer container) {
  for (final provider in _workoutDataProviders) {
    container.invalidate(provider);
  }
}

/// Seeds the stage list and the company typeahead the first time anything
/// reads them. Every Jobs provider below waits on it, so no page can render
/// against a half-seeded pipeline.
final jobSeedProvider = FutureProvider<void>((ref) async {
  ref.keepAlive();
  await ref.watch(jobRepositoryProvider).ensureSeeded();
});

final jobApplicationsProvider = FutureProvider<List<JobApplication>>((
  ref,
) async {
  ref.keepAlive();
  await ref.watch(jobSeedProvider.future);
  return ref.watch(jobRepositoryProvider).listApplications();
});

final jobStagesProvider = FutureProvider<List<JobStage>>((ref) async {
  ref.keepAlive();
  await ref.watch(jobSeedProvider.future);
  return ref.watch(jobRepositoryProvider).listStages();
});

final jobCompaniesProvider = FutureProvider<List<JobCompany>>((ref) async {
  ref.keepAlive();
  await ref.watch(jobSeedProvider.future);
  return ref.watch(jobRepositoryProvider).listCompanies();
});

final jobCategoriesProvider = FutureProvider<List<JobCategory>>((ref) async {
  ref.keepAlive();
  await ref.watch(jobSeedProvider.future);
  return ref.watch(jobRepositoryProvider).listCategories();
});

final jobSeasonsProvider = FutureProvider<List<JobSeason>>((ref) async {
  ref.keepAlive();
  await ref.watch(jobSeedProvider.future);
  return ref.watch(jobRepositoryProvider).listSeasons();
});

/// One application's status timeline, for the editor panel. Auto-disposed:
/// only the open panel shows one, and a cached entry for every application
/// ever opened would also be re-queried on every sync tick.
final jobStatusEventsProvider = FutureProvider.autoDispose
    .family<List<JobStatusEvent>, String>((ref, id) async {
      return ref.watch(jobRepositoryProvider).listStatusEvents(id);
    });

/// Every category the user has made, archived ones included — the strip hides
/// them, but the manage sheet has to be able to list them.
final rankingCategoriesProvider = FutureProvider<List<RankingCategory>>((
  ref,
) async {
  ref.keepAlive();
  return ref.watch(rankingRepositoryProvider).listCategories();
});

/// One category's entries, ranked and unranked together. The page splits them
/// into its two sections; the split is derived, so it does not belong here.
final rankingParentsProvider =
    FutureProvider.family<List<RankingParent>, String>((ref, categoryId) async {
      ref.keepAlive();
      return ref.watch(rankingRepositoryProvider).listParents(categoryId);
    });

/// Every child in one category, keyed by parent id.
///
/// Fetched per category rather than per parent because the list rows need
/// their own child counts and scored-progress the moment the page paints —
/// one query per visible row would be a query storm on a long list.
final rankingChildrenByParentProvider =
    FutureProvider.family<Map<String, List<RankingChild>>, String>((
      ref,
      categoryId,
    ) async {
      ref.keepAlive();
      final repository = ref.watch(rankingRepositoryProvider);
      // Which entries there are, not what they say: an edit to one entry
      // leaves every child where it was, and re-listing them all for it — a
      // query per entry — rebuilt the whole page a second time after each
      // save. Joined because a selected value is compared with `==`, which a
      // fresh List never passes.
      final parentIds = await ref.watch(
        rankingParentsProvider(categoryId).selectAsync(
          (parents) => [for (final parent in parents) parent.id].join(','),
        ),
      );
      final byParent = <String, List<RankingChild>>{};
      if (parentIds.isEmpty) return byParent;
      // One query for the category, grouped here, rather than one per entry:
      // a 400-entry category cost 400 sequential reads.
      for (final parentId in parentIds.split(',')) {
        byParent[parentId] = <RankingChild>[];
      }
      for (final child in await repository.listChildrenOfCategory(categoryId)) {
        byParent[child.parentId]?.add(child);
      }
      return byParent;
    });

/// How many live entries each category holds, for the category picker.
///
/// One grouped count rather than watching every category's entry list: those
/// lists are kept alive, so opening the picker once used to hold every
/// category's entries in memory for the rest of the session.
final rankingParentCountsProvider =
    FutureProvider.autoDispose<Map<String, int>>(
      (ref) => ref.watch(rankingRepositoryProvider).countParentsByCategory(),
    );

/// The sum of each entry's and unit's repeat-count deltas, by id — read
/// through `rankingCountTotal`. One map for every category: the rows are a
/// handful of integers, and a tap re-reads only this. Kept out of
/// [_rankingDataProviders] so an edit that can't move a count doesn't re-sum
/// them all; a sync tick and a restore still reach it below.
final rankingCountsProvider = FutureProvider<Map<String, int>>(
  (ref) => ref.watch(rankingRepositoryProvider).sumCountsByEntry(),
);

final _rankingDataProviders = <ProviderOrFamily>[
  rankingCategoriesProvider,
  rankingParentsProvider,
  rankingChildrenByParentProvider,
  rankingParentCountsProvider,
];

void invalidateRankingProviders(Ref ref) {
  for (final provider in _rankingDataProviders) {
    ref.invalidate(provider);
  }
}

/// Widget-side counterpart of [invalidateRankingProviders].
void invalidateRankingProvidersFrom(WidgetRef ref) {
  for (final provider in _rankingDataProviders) {
    ref.invalidate(provider);
  }
}

/// [invalidateRankingProviders] for work that outlives the widget that started
/// it — a soft delete unmounts the row it deleted, and that row's `WidgetRef`
/// throws from then on.
void invalidateRankingProvidersIn(ProviderContainer container) {
  for (final provider in _rankingDataProviders) {
    container.invalidate(provider);
  }
}

final _jobDataProviders = <ProviderOrFamily>[
  jobApplicationsProvider,
  jobStagesProvider,
  jobCompaniesProvider,
  jobCategoriesProvider,
  jobSeasonsProvider,
  jobStatusEventsProvider,
];

void invalidateJobProviders(Ref ref) {
  for (final provider in _jobDataProviders) {
    ref.invalidate(provider);
  }
}

/// Widget-side counterpart of [invalidateJobProviders].
void invalidateJobProvidersFrom(WidgetRef ref) {
  for (final provider in _jobDataProviders) {
    ref.invalidate(provider);
  }
}

/// Every read provider a pull of the repository-driven collections can make
/// stale — calendars, analytics, finance, the notification inbox, the bucket
/// list, tag colors, custom words and settings.
final _secondaryDataProviders = <ProviderOrFamily>[
  calendarsProvider,
  calendarEventsProvider,
  calendarTodoMarkersProvider,
  trackersProvider,
  trackerValuesProvider,
  counterAdjustmentsProvider,
  transactionsProvider,
  subscriptionsProvider,
  budgetsProvider,
  financeCategoriesProvider,
  assetsProvider,
  assetValuationsProvider,
  contributionRoomsProvider,
  assetRoomEventsProvider,
  savingsGoalsProvider,
  goalAllocationsProvider,
  pinnedNotesProvider,
  secureNotesProvider,
  secureVaultHeaderProvider,
  notificationDismissalsProvider,
  notificationFeedProvider,
  scheduledReminderRulesProvider,
  entityRemindersProvider,
  reminderDeliveryStatesProvider,
  deviceRegistrationsProvider,
  thisDeviceRegistrationProvider,
  reminderLogsProvider,
  bucketListItemsProvider,
  tagColorsProvider,
  customWordsProvider,
  customQuotesProvider,
  flaggedWordsProvider,
  ..._jobDataProviders,
  ..._rankingDataProviders,
  rankingCountsProvider,
  settingsProvider,
  trashItemsProvider,
  // A restore writes images without going through MediaService, so the
  // Settings readout kept "0 images" until something else refreshed it
  // (BUG-209).
  mediaStorageUsageProvider,
];

void invalidateSecondaryDataProviders(Ref ref) {
  for (final provider in _secondaryDataProviders) {
    ref.invalidate(provider);
  }
}

/// Every read provider in the app, for the two things that can rewrite any
/// collection at once: a live sync tick and a backup restore.
final _primaryDataProviders = <ProviderOrFamily>[
  journalsProvider,
  todoListsProvider,
  todoTasksProvider,
  allTodoTasksProvider,
  todoListStatsProvider,
  syncConflictsProvider,
  leetcodeProblemsProvider,
  leetcodeReviewLogProvider,
  studyFolderByIdProvider,
  studyFoldersProvider,
  studyDeckByIdProvider,
  studyDecksProvider,
  studyCardsProvider,
  studyAllCardsProvider,
  studyAllDecksProvider,
  studyDeckLinksProvider,
  studyStatsProvider,
  studyDeckStatsProvider,
  allDreamEntriesProvider,
];

void invalidateAllDataProviders(Ref ref) {
  invalidateJournalEntryProviders(ref);
  for (final provider in _primaryDataProviders) {
    ref.invalidate(provider);
  }
  invalidateWorkoutProviders(ref);
  invalidateSecondaryDataProviders(ref);
}

/// The providers a live sync tick of [collection] can make stale.
///
/// Reloading every provider for each change cost a steady stream of journal
/// entries from another device (one a second) over a CPU core and a third of
/// the frame rate, growing with the account (BUG-281). A journal pull writes
/// entries, revives their journal (BUG-278), and can quarantine a conflict or
/// tombstone a row the trash lists. Photo Series' pages read a stream of the
/// database, which needs no reload, so its collections reload only the trash,
/// conflicts and the vault header a reset's retire may have counted under
/// (BUG-312). Other collections still reload everything.
///
/// Through the container: in a debug build `ref.invalidate` first builds a
/// provider no one has read, so each change read the whole trash (every
/// collection) and the recent-entries list with no one showing them.
void invalidateProvidersForRemoteChange(Ref ref, String collection) {
  final container = ref.container;
  switch (collection) {
    case FirestoreCollections.journals || FirestoreCollections.journalEntries:
      for (final provider in _journalEntryProviders) {
        container.invalidate(provider);
      }
      container.invalidate(journalsProvider);
      container.invalidate(syncConflictsProvider);
      container.invalidate(trashItemsProvider);
    case FirestoreCollections.vaultBlobs ||
        FirestoreCollections.photoSeries ||
        FirestoreCollections.photoSeriesAngles ||
        FirestoreCollections.photoCheckIns ||
        FirestoreCollections.photoCheckInImages:
      container.invalidate(syncConflictsProvider);
      container.invalidate(trashItemsProvider);
      container.invalidate(secureVaultHeaderProvider);
    // Gaia's page and the companion read streams of the database too.
    case FirestoreCollections.gaiaChats ||
        FirestoreCollections.gaiaMessages ||
        FirestoreCollections.gaiaSettings ||
        FirestoreCollections.gaiaDrafts ||
        FirestoreCollections.gaiaMemories ||
        FirestoreCollections.gaiaQueue ||
        FirestoreCollections.gaiaBtw ||
        FirestoreCollections.gaiaProjects ||
        FirestoreCollections.gaiaMemoryTopics ||
        FirestoreCollections.gaiaRoutines ||
        FirestoreCollections.gaiaRuns:
      container.invalidate(syncConflictsProvider);
      container.invalidate(trashItemsProvider);
    default:
      invalidateAllDataProviders(ref);
  }
}

/// An async provider as its watchers need it: an invalidate's refresh reads the
/// same as the value it is refreshing.
///
/// Invalidating a provider first publishes "loading, previous value kept", then
/// the new value. A watcher reading `.valueOrNull` or `.when` renders the same
/// thing for the first as for what it already showed, but still rebuilds for
/// it — every save rebuilt each page watching the data twice. Mapped back to
/// plain data, the first notice compares equal and is dropped.
extension SettledAsyncValue<T> on ProviderListenable<AsyncValue<T>> {
  ProviderListenable<AsyncValue<T>> get settled => select(
    (value) => value.isLoading && value.hasValue
        ? AsyncData<T>(value.requireValue)
        : value,
  );
}

/// The four lists above, for the entry points that take them all at once.
final _allDataProviders = <ProviderOrFamily>{
  ..._journalEntryProviders,
  ..._primaryDataProviders,
  ..._workoutDataProviders,
  ..._secondaryDataProviders,
};

/// Widget-side counterpart of [invalidateAllDataProviders].
void invalidateAllDataProvidersFrom(WidgetRef ref) {
  for (final provider in _allDataProviders) {
    ref.invalidate(provider);
  }
}

/// [invalidateAllDataProvidersFrom] for work that can outlive the widget that
/// started it, whose `ref` is unusable once it is disposed.
void invalidateAllDataProvidersIn(ProviderContainer container) {
  for (final provider in _allDataProviders) {
    container.invalidate(provider);
  }
}

/// [invalidateAllDataProvidersIn], completing once each of them in use holds
/// its new value.
///
/// An invalidated async provider keeps its previous value while it reloads,
/// and [SettledAsyncValue.settled] hands that to watchers as data. A page
/// remounted inside that window reads the data from before: after an account
/// switch, the previous account's — the Journal page opened its last entry
/// and held it until the new account's pull (BUG-005).
///
/// The providers built on them are waited for too: they keep their previous
/// value the same way, until something reads them.
///
/// Never throws. A reload that fails, or hasn't finished by
/// [_reloadDeadline], is reported and the rest goes ahead: that provider may
/// still show what it held before (an error keeps the previous value too),
/// but a sign-in or restore stuck on it would be worse.
Future<void> reloadAllDataProvidersIn(ProviderContainer container) async {
  final elements = <ProviderElementBase<Object?>>{};
  void collect(ProviderElementBase<Object?> element) {
    if (!elements.add(element)) return;
    element.visitChildren(elementVisitor: collect, notifierVisitor: (_) {});
  }

  for (final element in container.getAllProviderElements().toList()) {
    if (_allDataProviders.contains(element.origin) ||
        _allDataProviders.contains(element.origin.from)) {
      collect(element);
    }
  }
  invalidateAllDataProvidersIn(container);

  // Listening is what makes an invalidated provider rebuild.
  final subscriptions = <ProviderSubscription<Object?>>[];
  try {
    final reloads = <Future<void>>[];
    for (final element in elements) {
      final done = Completer<void>();
      reloads.add(done.future);
      subscriptions.add(
        container.listen<Object?>(element.origin, (_, next) {
          if (next is AsyncValue && next.isLoading) return;
          if (done.isCompleted) return;
          if (next is AsyncError) {
            done.completeError(next.error, next.stackTrace);
          } else {
            done.complete();
          }
        }, fireImmediately: true),
      );
    }
    await Future.wait(reloads).timeout(_reloadDeadline);
  } catch (error, stack) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'providers',
        context: ErrorDescription('while reloading the data providers'),
      ),
    );
  } finally {
    for (final subscription in subscriptions) {
      subscription.close();
    }
  }
}

const _reloadDeadline = Duration(seconds: 10);

/// Total published LeetCode problem counts per difficulty, used as the
/// progress rings' denominators. Not persisted locally — on fetch failure
/// the ring UI degrades gracefully rather than blocking the page.
/// Autodispose so that [KeepAliveLink.close] means something: on a plain
/// provider the element is never disposed, so `keepAlive` is a no-op and a
/// settled error is cached for the life of the process either way.
final leetcodeQuestionCountsProvider =
    FutureProvider.autoDispose<LeetCodeQuestionCounts>((ref) async {
      // Hold a *successful* answer past the last listener — the published
      // counts move a handful of times a week. A failure is not worth caching
      // at all: a settled error never re-runs on its own, and this is usually
      // first read while the dashboard paints, often in the app's first
      // seconds before Wi-Fi has associated. One failure there used to pin the
      // rings' denominators off until the app was restarted.
      final link = ref.keepAlive();
      try {
        return await ref.watch(leetCodeApiClientProvider).fetchQuestionCounts();
      } catch (_) {
        link.close();
        rethrow;
      }
    });

/// Shared tag -> ARGB color map (reused across journal + finance tagging),
/// in the tint the current theme should paint.
///
/// Stored colors are canonical — one palette, whatever the theme — so that a
/// synced row can't be fought over by two devices in two themes (see
/// [colorForTag]). The light-palette swap belongs on the way *out*, and doing
/// it here rather than at each call site is what keeps a tag the same color in
/// the breakdown, the budget rows and the `#` popup.
final tagColorsProvider = FutureProvider<Map<String, int>>((ref) async {
  ref.keepAlive();
  final brightness = ref.watch(themeModeProvider) == AppThemeMode.light
      ? Brightness.light
      : Brightness.dark;
  final stored = await ref.watch(settingsRepositoryProvider).getTagColors();
  return {
    for (final entry in stored.entries)
      entry.key: resolveTagColor(entry.value, brightness),
  };
});

/// Bundled default spellcheck dictionary (~93k English words, from SCOWL).
final dictionaryProvider = FutureProvider<Set<String>>((ref) {
  ref.keepAlive();
  return loadDictionaryFromAssets();
});

/// User-added spellcheck dictionary words. Synced: the rows go up through the
/// repository's [SyncedWriteNotifier] path, and a removal travels as a
/// tombstone so it reaches the user's other devices. Managed in the Dictionary
/// settings dialog, and added to from the misspelling popup.
final customWordsProvider = FutureProvider<Set<String>>((ref) {
  ref.keepAlive();
  return ref.watch(settingsRepositoryProvider).getCustomWords();
});

/// Words the user has flagged as wrong for them, mapped to the replacement
/// each one stores (`FLAGGED_WORDS.md`). Synced and tombstoned exactly like
/// [customWordsProvider]; the checker subtracts these from `bundled u custom`,
/// so a live row here is what makes a word the bundled list accepts squiggle.
final flaggedWordsProvider = FutureProvider<Map<String, String?>>((ref) {
  ref.keepAlive();
  return ref.watch(settingsRepositoryProvider).getFlaggedWords();
});

/// Single long-lived [VoyagerSpellCheckService] instance kept in sync with
/// [dictionaryProvider]/[customWordsProvider]. Read (not watched) by text
/// field widgets, since the service mutates its internal word sets in place
/// rather than requiring a rebuild when the dictionary/custom words change.
final voyagerSpellCheckServiceProvider = Provider<VoyagerSpellCheckService>((
  ref,
) {
  ref.keepAlive();
  final service = VoyagerSpellCheckService();
  ref.listen(
    dictionaryProvider,
    (_, next) => next.whenData(service.updateDictionary),
    fireImmediately: true,
  );
  ref.listen(
    customWordsProvider,
    (_, next) => next.whenData(service.updateCustomWords),
    fireImmediately: true,
  );
  ref.listen(
    flaggedWordsProvider,
    (_, next) => next.whenData(service.updateFlaggedWords),
    fireImmediately: true,
  );
  return service;
});

/// All non-deleted recurring subscriptions, soonest-due first.
final subscriptionsProvider = FutureProvider<List<Subscription>>((ref) {
  ref.keepAlive();
  return ref.watch(financeRepositoryProvider).listSubscriptions();
});

/// All non-deleted tag budgets, alphabetical by tag.
final budgetsProvider = FutureProvider<List<Budget>>((ref) {
  ref.keepAlive();
  return ref.watch(financeRepositoryProvider).listBudgets();
});

/// Tag-grouping categories used by the macro analytics breakdown.
final financeCategoriesProvider = FutureProvider<List<FinanceCategory>>((ref) {
  ref.keepAlive();
  return ref.watch(financeRepositoryProvider).listCategories();
});

/// Tracked assets contributing to net worth, alphabetical by name.
final assetsProvider = FutureProvider<List<Asset>>((ref) {
  ref.keepAlive();
  return ref.watch(financeRepositoryProvider).listAssets();
});

/// Every asset valuation, newest first.
final assetValuationsProvider = FutureProvider<List<AssetValuation>>((ref) {
  ref.keepAlive();
  return ref.watch(financeRepositoryProvider).listAssetValuations();
});

/// Savings goals in creation order.
final savingsGoalsProvider = FutureProvider<List<SavingsGoal>>((ref) {
  ref.keepAlive();
  return ref.watch(financeRepositoryProvider).listSavingsGoals();
});

/// Contribution rooms, alphabetical by name.
final contributionRoomsProvider = FutureProvider<List<ContributionRoom>>((ref) {
  ref.keepAlive();
  return ref.watch(financeRepositoryProvider).listContributionRooms();
});

/// Every contribution-room event, newest first.
final assetRoomEventsProvider = FutureProvider<List<AssetRoomEvent>>((ref) {
  ref.keepAlive();
  return ref.watch(financeRepositoryProvider).listAssetRoomEvents();
});

/// Every goal allocation, newest first.
final goalAllocationsProvider = FutureProvider<List<GoalAllocation>>((ref) {
  ref.keepAlive();
  return ref.watch(financeRepositoryProvider).listGoalAllocations();
});

/// Bumped each minute by the app root's timer (main.dart), so [todayProvider]
/// reads the clock again. The timer lives on a widget, not in a provider, so
/// it ends with the widget tree.
final minuteTickProvider = StateProvider<int>((ref) => 0);

/// Today's [journalDay] for a day starting at the given hour; 0 is the plain
/// calendar day. Shell pages stay mounted, so a page left open overnight
/// watches this to move to the new day. Re-read on each [minuteTickProvider]
/// rather than timed to the boundary, so a sleep or clock change catches up;
/// watchers hear of it only when the day changes.
final todayProvider = Provider.autoDispose.family<DateTime, int>((
  ref,
  dayStartHour,
) {
  ref.watch(minuteTickProvider);
  return journalDay(DateTime.now(), dayStartHour);
});

/// [todayProvider] under the user's "Day starts at".
final journalTodayProvider = Provider.autoDispose<DateTime>(
  (ref) => ref.watch(
    todayProvider(
      ref.watch(settingsProvider.settled).valueOrNull?.dayStartHour ?? 0,
    ),
  ),
);

final trackerValuesProvider = FutureProvider.family((
  ref,
  String trackerId,
) async {
  ref.keepAlive();
  // The built-in trackers are virtual: their values are derived from the
  // user's journal entries rather than stored in the tracker table. They run
  // through today, so they're recomputed when the day turns over.
  Future<int> dayStartHour() async {
    final hour = await ref.watch(
      settingsProvider.selectAsync((s) => s.dayStartHour),
    );
    ref.watch(todayProvider(hour));
    return hour;
  }

  if (trackerId == kJournalEntriesTrackerId) {
    final entries = await ref.watch(allJournalEntriesProvider.future);
    return journalEntriesTrackerValues(
      entries,
      dayStartHour: await dayStartHour(),
    );
  }
  if (trackerId == kStreakTrackerId) {
    final entries = await ref.watch(allJournalEntriesProvider.future);
    return streakTrackerValues(entries, dayStartHour: await dayStartHour());
  }
  if (trackerId == kWordCountTrackerId) {
    final entries = await ref.watch(allJournalEntriesProvider.future);
    final analytics = ref.watch(analyticsServiceProvider);
    return wordCountTrackerValues(
      entries,
      countWords: analytics.countWords,
      dayStartHour: await dayStartHour(),
    );
  }
  if (trackerId == kDreamLoggedTrackerId) {
    final entries = await ref.watch(allDreamEntriesProvider.future);
    return dreamLoggedTrackerValues(
      entries,
      dayStartHour: await dayStartHour(),
    );
  }
  if (trackerId == kWorkedOutTrackerId) {
    return workedOutTrackerValues(await ref.watch(workoutDaysProvider.future));
  }
  // Selected, not watched whole: only the fields read below, so a star toggle
  // or a reorder doesn't refetch every tracker's values.
  final selected = await ref.watch(
    trackersProvider.selectAsync((trackers) {
      for (final t in trackers) {
        if (t.id == trackerId) {
          return (type: t.type, cadence: t.cadence, createdAt: t.createdAt);
        }
      }
      return null;
    }),
  );
  if (selected?.type == TrackerType.counter) {
    final trackers = await ref.read(trackersProvider.future);
    final tracker = trackers.firstWhere((t) => t.id == trackerId);
    final adjustments = await ref.watch(
      counterAdjustmentsProvider(trackerId).future,
    );
    // The series runs through today; recompute when the day turns over.
    ref.watch(todayProvider(0));
    return counterSeriesValues(tracker, adjustments, today: DateTime.now());
  }
  // Readings logged under another type stay stored but out of view: a number
  // isn't a "no" to a Boolean tracker. They come back if the type is changed
  // back, as off-cadence rows do; writes keep them (see [otherTypeReadings]).
  final values = await ref
      .watch(trackerRepositoryProvider)
      .listValues(trackerId);
  final type = selected?.type;
  if (type == null) return values;
  return values.where((v) => hasReadingOfType(v, type)).toList();
});

/// A counter tracker's live change rows. See [CounterAdjustment].
final counterAdjustmentsProvider = FutureProvider.family((
  ref,
  String trackerId,
) {
  ref.keepAlive();
  return ref.watch(trackerRepositoryProvider).listAdjustments(trackerId);
});

/// App-scoped invalidator for one tracker's cached values, safe to call after
/// the widget that captured it has been disposed.
///
/// The analytics page's editor callbacks fire from the popover's completion,
/// which can outlive the row that opened it — the shell branch changes, the
/// tracker is deleted from another surface, the list rebuilds the row out of
/// existence — and a `ConsumerWidget`'s [WidgetRef] is its element, so
/// invalidating through one there throws on a deactivated element.
///
/// It also settles an inconsistency: the sparkline paths invalidated only
/// [trackerValuesProvider] while the heatmap paths also invalidated
/// [pendingStatEntriesProvider]. Harmless, since the latter watches the
/// former, but a difference with no reason behind it.
final trackerCacheInvalidatorProvider = Provider<void Function(String)>((ref) {
  return (trackerId) {
    ref.invalidate(trackerValuesProvider(trackerId));
    ref.invalidate(pendingStatEntriesProvider);
  };
});

/// Number of trackers with no entry recorded for the period today falls in:
/// today itself for a daily tracker, this week, month or year for the rest.
/// Feeds the notification bell's semi-important state.
final pendingStatEntriesProvider = FutureProvider<int>((ref) async {
  ref.keepAlive();
  final trackers = await ref.watch(trackersProvider.future);
  final prompt = ref.watch(periodicPromptServiceProvider);
  // Kept alive, so recompute when the day (and with it the period) turns over.
  ref.watch(todayProvider(0));
  final today = DateTime.now();
  // Counters are never "due": there's no value for a day to be missing.
  final dueTrackers = trackers.where(
    (t) => t.type != TrackerType.counter && t.deletedAt == null,
  );
  var pending = 0;
  for (final tracker in dueTrackers) {
    final values = await ref.watch(trackerValuesProvider(tracker.id).future);
    final period = prompt.trackerPeriodStartFor(today, tracker.cadence);
    if (!hasValueForPeriod(values, period)) pending++;
  }
  return pending;
});

final pinnedNotesProvider = FutureProvider<List<PinnedNote>>((ref) {
  ref.keepAlive();
  return ref.watch(notificationRepositoryProvider).listPinnedNotes();
});

/// Secure Notes as stored — ciphertext. Read through
/// `secureNoteTextsProvider` while the vault is unlocked.
final secureNotesProvider = FutureProvider<List<SecureNote>>((ref) {
  return ref.watch(notificationRepositoryProvider).listSecureNotes();
});

/// This device's copy of the Secure Notes vault header; null with no vault.
final secureVaultHeaderProvider = FutureProvider<SecureVaultHeader?>((ref) {
  return ref.watch(secureVaultServiceProvider).localHeader();
});

final secureVaultServiceProvider = Provider<SecureVaultService>((ref) {
  return SecureVaultService(
    repository: ref.watch(notificationRepositoryProvider),
    photoSeries: ref.watch(photoSeriesRepositoryProvider),
    sync: ref.watch(syncRepositoryProvider),
  );
});

final scheduledReminderRulesProvider =
    FutureProvider<List<ScheduledReminderRule>>((ref) {
      ref.keepAlive();
      return ref.watch(reminderRepositoryProvider).listRules();
    });

final entityRemindersProvider = FutureProvider<List<EntityReminder>>((ref) {
  ref.keepAlive();
  return ref.watch(reminderRepositoryProvider).listEntityReminders();
});

final reminderDeliveryStatesProvider =
    FutureProvider<List<ReminderDeliveryState>>((ref) {
      ref.keepAlive();
      return ref.watch(reminderRepositoryProvider).listDeliveryStates();
    });

final deviceRegistrationsProvider = FutureProvider<List<DeviceRegistration>>((
  ref,
) {
  ref.keepAlive();
  return ref.watch(reminderRepositoryProvider).listDevices();
});

/// This installation's registration, tombstone included: a registration
/// removed in Settings silences reminders here (see `registerThisDevice`).
final thisDeviceRegistrationProvider = FutureProvider<DeviceRegistration?>((
  ref,
) {
  return ref
      .watch(reminderRepositoryProvider)
      .getDevice(ref.watch(deviceIdProvider));
});

/// One reminder source's history, newest first, keyed by its source key.
final reminderLogsProvider =
    FutureProvider.family<List<ReminderDeliveryLog>, String>((ref, stateId) {
      return ref
          .watch(reminderRepositoryProvider)
          .listLogs(deliveryStateId: stateId);
    });

final bucketListItemsProvider = FutureProvider<List<BucketListItem>>((ref) {
  ref.keepAlive();
  return ref.watch(bucketListRepositoryProvider).listItems();
});

/// Precomputed Life Tracker blossom stats that would otherwise require a full
/// table scan (tasks conquered, lifetime mood average). Deriving them from the
/// already-cached [allTodoTasksProvider]/[allJournalEntriesProvider] rather
/// than querying the database directly means the tree canvas's per-frame leaf
/// sway animation never triggers a recompute — only an actual task/journal
/// change does.
final lifeTrackerStatsProvider = FutureProvider<LifeTrackerCachedStats>((
  ref,
) async {
  ref.keepAlive();
  final tasks = await ref.watch(allTodoTasksProvider.future);
  final entries = await ref.watch(allJournalEntriesProvider.future);
  final journals = await ref.watch(journalsProvider.future);

  final tasksConquered = tasks.where((t) => t.completed).length;

  // The average follows the mood bar: a journal with the chrome hidden keeps
  // its stored moods but stops contributing them, and toggling it back on
  // re-includes those same values with no entry edits.
  final moodJournalIds = journals
      .where((j) => j.showMood)
      .map((j) => j.id)
      .toSet();
  final moods = entries
      .where(
        (e) =>
            e.deletedAt == null &&
            e.mood != null &&
            moodJournalIds.contains(e.journalId),
      )
      .map((e) => e.mood!)
      .toList();
  final lifetimeMood = moods.isEmpty
      ? null
      : moods.reduce((a, b) => a + b) / moods.length;

  return LifeTrackerCachedStats(
    tasksConquered: tasksConquered,
    lifetimeMood: lifetimeMood,
  );
});

class LifeTrackerCachedStats {
  const LifeTrackerCachedStats({
    required this.tasksConquered,
    required this.lifetimeMood,
  });

  final int tasksConquered;

  /// Average of the non-null entry moods belonging to journals whose mood bar
  /// is on ([Journal.showMood]), or null if none qualify. Hiding the bar only
  /// drops a journal from this average — its entries keep their moods.
  final double? lifetimeMood;
}

final notificationDismissalsProvider = FutureProvider<Set<String>>((ref) {
  ref.keepAlive();
  return ref.watch(notificationRepositoryProvider).listDismissals();
});

/// Every task/event/bill currently urgent enough to notify about, plus a row
/// per review queue with cards due, sorted soonest-due first, before
/// dismissals are applied. A queue whose page is hidden from the rail gets no
/// row: the page was put away on purpose, and the row would open it.
final notificationFeedProvider = FutureProvider<List<NotificationFeedItem>>((
  ref,
) async {
  ref.keepAlive();
  final tasks = await ref.watch(allTodoTasksProvider.future);
  final events = await ref.watch(calendarEventsProvider(null).future);
  final bills = await ref.watch(subscriptionsProvider.future);
  final hiddenPages = (await ref.watch(settingsProvider.future)).hiddenNavPages;
  return buildNotificationFeed(
    tasks: tasks,
    events: events,
    bills: bills,
    studyCards: hiddenPages.contains('/study')
        ? const []
        : await ref.watch(studyAllCardsProvider.future),
    leetCodeProblems: hiddenPages.contains('/leetcode')
        ? const []
        : await ref.watch(leetcodeProblemsProvider.future),
    photoSeries: hiddenPages.contains(kPhotoSeriesPath)
        ? PhotoSeriesSnapshot.empty
        : await ref.watch(photoSeriesSnapshotProvider.future),
    now: DateTime.now(),
  );
});

final visibleNotificationFeedProvider =
    FutureProvider<List<NotificationFeedItem>>((ref) async {
      final feed = await ref.watch(notificationFeedProvider.future);
      final dismissed = await ref.watch(notificationDismissalsProvider.future);
      return feed
          .where((item) => !dismissed.contains(item.dismissalKey))
          .toList();
    });

final hiddenNotificationFeedProvider =
    FutureProvider<List<NotificationFeedItem>>((ref) async {
      final feed = await ref.watch(notificationFeedProvider.future);
      final dismissed = await ref.watch(notificationDismissalsProvider.future);
      return feed
          .where((item) => dismissed.contains(item.dismissalKey))
          .toList();
    });

/// Idle/semi/important state driving the nav-rail bell's dot. A pending daily
/// tracker entry counts as semi-important even though it has no row of its
/// own in the feed (it's surfaced via the popover's embedded Analytics
/// section instead). Review rows never light it: a study backlog is there
/// most days, and a bell that is always lit stops saying anything.
final notificationBadgeStateProvider = Provider<NotificationUrgency?>((ref) {
  final feed = [
    for (final item
        in ref.watch(visibleNotificationFeedProvider.settled).valueOrNull ??
            const <NotificationFeedItem>[])
      if (item.type != NotificationItemType.review) item,
  ];
  final pendingStats =
      ref.watch(pendingStatEntriesProvider.settled).valueOrNull ?? 0;
  final backupsFailing = ref.watch(
    autoBackupServiceProvider.select((s) => s.status?.failing ?? false),
  );
  final folderBackupAlert = ref.watch(
    folderBackupServiceProvider.select(
      (s) => s.status?.sources.any((source) => source.alert != null) ?? false,
    ),
  );
  if (backupsFailing ||
      folderBackupAlert ||
      feed.any((i) => i.urgency == NotificationUrgency.important)) {
    return NotificationUrgency.important;
  }
  if (feed.isNotEmpty || pendingStats > 0) return NotificationUrgency.semi;
  return null;
});

final geometricShaderProvider = FutureProvider<FragmentProgram?>((ref) async {
  ref.keepAlive();
  try {
    return await FragmentProgram.fromAsset('shaders/geometric_texture.frag');
  } catch (e, st) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: e,
        stack: st,
        library: 'geometric_texture',
        context: ErrorDescription('loading geometric texture shader'),
      ),
    );
    return null;
  }
});

/// Compiled paper-grain shader for the light theme. Same graceful-degradation
/// contract as [geometricShaderProvider]: null on failure, flat fill downstream.
final paperShaderProvider = FutureProvider<FragmentProgram?>((ref) async {
  ref.keepAlive();
  try {
    return await FragmentProgram.fromAsset('shaders/paper_texture.frag');
  } catch (e, st) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: e,
        stack: st,
        library: 'paper_texture',
        context: ErrorDescription('loading paper texture shader'),
      ),
    );
    return null;
  }
});

/// Live-tunable geometric texture parameters (persisted in local settings).
class GeometricTextureParamsNotifier
    extends StateNotifier<GeometricTextureParams> {
  GeometricTextureParamsNotifier(this._ref)
    : super(GeometricTextureParams.defaults) {
    _ref.listen<AsyncValue<AppSettings>>(settingsProvider, (_, next) {
      next.whenData(syncFromSettings);
    });
    final cached = _ref.read(settingsProvider).valueOrNull;
    if (cached != null) {
      syncFromSettings(cached);
    }
  }

  final Ref _ref;
  Timer? _saveTimer;

  void syncFromSettings(AppSettings settings) {
    final next = geometricTextureParamsFromSettings(settings);
    if (next != state) {
      state = next;
    }
  }

  void update(GeometricTextureParams params) {
    state = params;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 250), () {
      unawaited(_persist(params));
    });
  }

  Future<void> resetToDefaults() async {
    _saveTimer?.cancel();
    state = GeometricTextureParams.defaults;
    await _persist(GeometricTextureParams.defaults);
  }

  Future<void> _persist(GeometricTextureParams params) async {
    final repo = _ref.read(settingsRepositoryProvider);
    final settings = await repo.getSettings();
    await _ref
        .read(settingsProvider.notifier)
        .saveSettings(appSettingsWithGeometricTextureParams(settings, params));
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    super.dispose();
  }
}

final geometricTextureParamsProvider =
    StateNotifierProvider<
      GeometricTextureParamsNotifier,
      GeometricTextureParams
    >((ref) => GeometricTextureParamsNotifier(ref));

/// Live-tunable geometric texture wave parameters (persisted in local settings).
class GeometricWaveParamsNotifier extends StateNotifier<GeometricWaveParams> {
  GeometricWaveParamsNotifier(this._ref) : super(GeometricWaveParams.defaults) {
    _ref.listen<AsyncValue<AppSettings>>(settingsProvider, (_, next) {
      next.whenData(syncFromSettings);
    });
    final cached = _ref.read(settingsProvider).valueOrNull;
    if (cached != null) {
      syncFromSettings(cached);
    }
  }

  final Ref _ref;
  Timer? _saveTimer;

  void syncFromSettings(AppSettings settings) {
    final next = geometricWaveParamsFromSettings(settings);
    if (next != state) {
      state = next;
    }
  }

  void update(GeometricWaveParams params) {
    state = params;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 250), () {
      unawaited(_persist(params));
    });
  }

  Future<void> resetToDefaults() async {
    _saveTimer?.cancel();
    state = GeometricWaveParams.defaults;
    await _persist(GeometricWaveParams.defaults);
  }

  Future<void> _persist(GeometricWaveParams params) async {
    final repo = _ref.read(settingsRepositoryProvider);
    final settings = await repo.getSettings();
    await _ref
        .read(settingsProvider.notifier)
        .saveSettings(appSettingsWithGeometricWaveParams(settings, params));
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    super.dispose();
  }
}

final geometricWaveParamsProvider =
    StateNotifierProvider<GeometricWaveParamsNotifier, GeometricWaveParams>(
      (ref) => GeometricWaveParamsNotifier(ref),
    );

/// True from the moment a sign-in's startup pull is scheduled until it ends,
/// however it ends. Set by the app's bootstrap. To-Do holds a task typed
/// while it has no lists and this is on, rather than creating its built-in
/// list over the account's lists that are still on their way (BUG-221).
final startupPullPendingProvider = StateProvider<bool>((ref) => false);

/// Whether the dev-menu geometric texture slider panel is expanded.
final devGeometricTexturePanelOpenProvider = StateProvider<bool>(
  (ref) => false,
);

/// Whether the dev-menu geometric wave slider panel is expanded.
final devGeometricWavePanelOpenProvider = StateProvider<bool>((ref) => false);

/// Whether the dev-menu leaf design gallery is expanded.
final devLeafGalleryPanelOpenProvider = StateProvider<bool>((ref) => false);

/// Whether the dev-menu confetti animation gallery is expanded.
final devConfettiGalleryPanelOpenProvider = StateProvider<bool>((ref) => false);

/// Whether the dev-menu sound gallery is expanded.
final devSoundGalleryPanelOpenProvider = StateProvider<bool>((ref) => false);

/// Dev-only: when true the background is replaced with a row-fade visualiser
/// that shows the dark<->regular shade transition in isolation. Not persisted —
/// always off on a fresh launch so it can't be left on by accident.
final geometricDebugRowFadeProvider = StateProvider<bool>((ref) => false);

final shellDataWarmupProvider = FutureProvider<void>((ref) async {
  ref.keepAlive();
  if (DevFlags.disableCache) return;
  final listsFuture = ref.read(todoListsProvider.future);

  await Future.wait<void>([
    ref.read(geometricShaderProvider.future).then((_) {}),
    ref.read(paperShaderProvider.future).then((_) {}),
    ref.read(quotesLoadedProvider.future),
    ref.read(dictionaryProvider.future).then((_) {}),
    ref.read(customWordsProvider.future).then((_) {}),
    ref.read(flaggedWordsProvider.future).then((_) {}),
    ref.read(settingsProvider.future).then((_) {}),
    ref.read(journalsProvider.future).then((_) {}),
    ref.read(journalEntriesProvider.future).then((_) {}),
    ref.read(journalEntryCountsProvider.future).then((_) {}),
    ref.read(calendarEventsProvider(null).future).then((_) {}),
    ref.read(trackersProvider.future).then((_) {}),
    listsFuture.then((lists) async {
      await Future.wait<void>([
        ref.read(allTodoTasksProvider.future).then((_) {}),
        ...lists.map(
          (list) => ref.read(todoTasksProvider(list.id).future).then((_) {}),
        ),
      ]);
    }),
    ref.read(journalsProvider.future).then((journals) async {
      await Future.wait<void>([
        ref
            .read(journalListEntriesProvider(allJournalEntriesScope).future)
            .then((_) {}),
        ...journals.map(
          (journal) => ref
              .read(journalListEntriesProvider(journal.id).future)
              .then((_) {}),
        ),
      ]);
    }),
    ref.read(pinnedNotesProvider.future).then((_) {}),
    ref.read(notificationDismissalsProvider.future).then((_) {}),
    ref.read(notificationFeedProvider.future).then((_) {}),
    ref.read(visibleNotificationFeedProvider.future).then((_) {}),
    ref.read(hiddenNotificationFeedProvider.future).then((_) {}),
  ]);
});

final journalDebugLoggerProvider = ChangeNotifierProvider<JournalDebugLogger>((
  ref,
) {
  final controller = JournalDebugLogger(
    settingsRepository: ref.watch(settingsRepositoryProvider),
    journalRepository: ref.watch(journalRepositoryProvider),
    saveSettings: (settings) =>
        ref.read(settingsProvider.notifier).saveSettings(settings),
  );
  unawaited(controller.loadFromSettings());
  ref.listen<AsyncValue<AppSettings>>(settingsProvider, (previous, next) {
    next.whenData(controller.applySettings);
  });
  return controller;
});

final todoSortDebugLoggerProvider = ChangeNotifierProvider<TodoSortDebugLogger>(
  (ref) {
    final controller = TodoSortDebugLogger(
      settingsRepository: ref.watch(settingsRepositoryProvider),
      todoRepository: ref.watch(todoRepositoryProvider),
      saveSettings: (settings) =>
          ref.read(settingsProvider.notifier).saveSettings(settings),
    );
    unawaited(controller.loadFromSettings());
    ref.listen<AsyncValue<AppSettings>>(settingsProvider, (previous, next) {
      next.whenData(controller.applySettings);
    });
    return controller;
  },
);

final devSettingsProvider = ChangeNotifierProvider<DevSettingsController>((
  ref,
) {
  final controller = DevSettingsController(
    settingsRepository: ref.watch(settingsRepositoryProvider),
    saveSettings: (settings) =>
        ref.read(settingsProvider.notifier).saveSettings(settings),
  );
  unawaited(controller.loadFromSettings());
  ref.listen<AsyncValue<AppSettings>>(settingsProvider, (previous, next) {
    next.whenData(controller.applySettings);
  });
  return controller;
});

final syncCompareLoggerProvider = ChangeNotifierProvider<SyncCompareLogger>((
  ref,
) {
  return SyncCompareLogger();
});

/// Starts/stops with the dev "Show FPS counter" toggle — its ticker only runs
/// while the overlay is actually visible.
final fpsMonitorProvider = ChangeNotifierProvider<FpsMonitorController>((ref) {
  final controller = FpsMonitorController();
  ref.onDispose(controller.dispose);
  ref.listen<bool>(devSettingsProvider.select((s) => s.showFpsCounter), (
    previous,
    showFpsCounter,
  ) {
    if (showFpsCounter) {
      controller.start();
    } else {
      controller.stop();
    }
  }, fireImmediately: true);
  return controller;
});

final remoteSyncCompareServiceProvider = Provider<RemoteSyncCompareService>((
  ref,
) {
  return RemoteSyncCompareService(
    journalRepository: ref.watch(journalRepositoryProvider),
    todoRepository: ref.watch(todoRepositoryProvider),
    syncRepository: ref.watch(syncRepositoryProvider),
    logger: ref.watch(syncCompareLoggerProvider),
  );
});

/// This session's last "Compare all journal entries" run and the account it
/// ran on: what the Dev purge offers to delete (BUG-219).
final lastJournalCompareProvider =
    StateProvider<({String uid, JournalCompareReport report})?>((ref) => null);

final fullSyncCheckProvider = Provider<FullSyncCheck>((ref) {
  return FullSyncCheck(
    collections: ref.watch(backupCollectionsProvider),
    syncRepository: ref.watch(syncRepositoryProvider),
    media: ref.watch(mediaRepositoryProvider),
    photoSeries: ref.watch(photoSeriesRepositoryProvider),
  );
});

final warmupTrackerProvider = ChangeNotifierProvider<WarmupTracker>((ref) {
  return WarmupTracker();
});

final cacheStatusSnapshotProvider = Provider<CacheStatusSnapshot>((ref) {
  if (DevFlags.disableCache) return const CacheStatusSnapshot(items: []);

  final warmup = ref.watch(warmupTrackerProvider);

  final items = <CacheItemStatus>[
    cacheStatusFromWarmup('Startup sync', warmup.stateFor('Startup sync')),
    cacheStatusFromWarmup('Weather warmup', warmup.stateFor('Weather warmup')),
    cacheStatusFromAsync('Quotes', ref.watch(quotesLoadedProvider)),
    cacheStatusFromAsync('Settings', ref.watch(settingsProvider)),
    cacheStatusFromAsync('Journals', ref.watch(journalsProvider)),
    cacheStatusFromAsync('Journal entries', ref.watch(journalEntriesProvider)),
    cacheStatusFromAsync(
      'Calendar events',
      ref.watch(calendarEventsProvider(null)),
    ),
    cacheStatusFromAsync('Trackers', ref.watch(trackersProvider)),
    cacheStatusFromAsync('Current weather', ref.watch(currentWeatherProvider)),
    cacheStatusFromAsync(
      'Weather forecast',
      ref.watch(weatherForecastProvider),
    ),
    cacheStatusFromAsync('Shell warmup', ref.watch(shellDataWarmupProvider)),
  ];

  final listsAsync = ref.watch(todoListsProvider.settled);
  items.add(cacheStatusFromAsync('Todo lists', listsAsync));

  final lists = listsAsync.valueOrNull;
  if (lists != null) {
    items.add(
      cacheStatusFromAsync('All tasks', ref.watch(allTodoTasksProvider)),
    );
    for (final list in lists) {
      items.add(
        cacheStatusFromAsync(
          'Tasks: ${list.name}',
          ref.watch(todoTasksProvider(list.id)),
        ),
      );
    }
  }

  return CacheStatusSnapshot(items: items);
});
