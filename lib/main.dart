import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_firestore_platform_interface/cloud_firestore_platform_interface.dart';
// ignore: implementation_imports, not exported; see the dev-profile note in main().
import 'package:cloud_firestore_platform_interface/src/method_channel/method_channel_firestore.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hotkey_manager/hotkey_manager.dart';
import 'package:window_manager/window_manager.dart';
import 'package:voyager/app/account_admission.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/app/voyager_app.dart';
import 'package:voyager/core/platform/app_data_directory.dart';
import 'package:voyager/core/platform/desktop_window.dart';
import 'package:voyager/core/platform/dev_profile.dart';
import 'package:voyager/core/platform/launch_at_login.dart';
import 'package:voyager/core/platform/platform_info.dart';
import 'package:voyager/core/platform/windows_keyboard_workaround.dart';
import 'package:voyager/core/reminders/device_registration.dart';
import 'package:voyager/core/sync/outbox_sync_worker.dart';
import 'package:voyager/core/sync/pull_progress_toast.dart';
import 'package:voyager/core/sync/remote_sync_service.dart';
import 'package:voyager/core/sync/sync_foreground_service.dart';
import 'package:voyager/routing/app_router.dart';
import 'package:voyager/core/tags/tag_palette.dart';
import 'package:voyager/core/dev/dev_flags.dart';
import 'package:voyager/core/dev/error_logger.dart';
import 'package:voyager/core/notifications/notification_history.dart';
import 'package:voyager/core/dev/perf_stall_logger.dart';
import 'package:voyager/core/dev/semantics_reparent_logger.dart';
import 'package:voyager/features/finance/finance_ui_prefs.dart';
import 'package:voyager/features/gaia/companion/gaia_companion_main.dart';
import 'package:voyager/features/gaia/host/gaia_host.dart';
import 'package:voyager/features/settings/settings_tab_memory.dart';
import 'package:voyager/features/hotkeys/floaters/floater_controller.dart';
import 'package:voyager/features/hotkeys/hotkey_service.dart';
import 'package:voyager/features/hotkeys/quick_capture.dart';
import 'package:voyager/data/remote/firestore_sync_repository.dart';
import 'package:voyager/domain/models/settings_models.dart';
import 'package:voyager/domain/repositories/repositories.dart';
import 'package:voyager/domain/services/contribution_room_writer.dart';
import 'package:voyager/firebase_options.dart';

Future<void> main([List<String> args = const []]) async {
  // Gaia's companion process (GAIA_HLD.md §3.2): none of the app's startup.
  if (args.contains('--companion')) return gaiaCompanionMain();
  if (kDebugMode && args.contains('--gaia-dev')) {
    return gaiaCompanionMain(dev: true);
  }
  WidgetsFlutterBinding.ensureInitialized();
  // Before the keyboard workaround, which wraps it and so keeps the known
  // debug-only desync out of the log.
  ErrorLogger.instance.install();
  installSemanticsReparentLogger('voyager');
  // First, so a stall anywhere in startup is on the record too.
  unawaited(PerfStallLogger.instance.restore());
  installWindowsKeyboardWorkaround();
  await configureDesktopWindow(startHidden: args.contains(kStartHiddenArg));
  // Before anything opens the database or a state file, so a move out of
  // Documents is finished first. Copying a large media folder across drives
  // can take a while, so the window says so meanwhile.
  if (await appDataMovePending()) runApp(const _MovingDataApp());
  await appDataDirectory();
  await NotificationHistory.instance.load();
  await SettingsTabMemory.load();
  voyagerFirebaseApp = await Firebase.initializeApp(
    name: devProfile == null ? null : 'voyager-$devProfile',
    options: DefaultFirebaseOptions.currentPlatform,
  );
  if (devProfile != null) {
    // FirebaseFirestore.instanceFor reaches every app through this default
    // platform instance, which is otherwise built lazily on Firebase.app():
    // the [DEFAULT] app, which a profile never creates. Auth and Storage
    // build theirs with no app, so need nothing.
    FirebaseFirestorePlatform.instance = MethodChannelFirebaseFirestore(
      app: voyagerFirebaseApp,
    );
  }
  if (isAndroid) {
    unawaited(
      indexOperationLogCache(
        FirebaseFirestore.instanceFor(app: voyagerFirebaseApp),
      ).catchError((Object error, StackTrace stackTrace) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stackTrace,
            library: 'main',
            context: ErrorDescription('while indexing the Firestore cache'),
          ),
        );
      }),
    );
  }
  // A dev profile registers no hotkeys, and must not drop the normal
  // instance's. Hotkeys are Windows-only: elsewhere the plugin's event
  // channel has no implementation, and touching it logs an error (BUG-384).
  if (devProfile == null && isWindows) {
    try {
      await hotKeyManager.unregisterAll();
    } catch (_) {
      // Ignore if another instance owns global hotkeys.
    }
  }
  if (isWindows) {
    unawaited(
      GaiaHost.instance.start(
        registerHotkeys: devProfile == null,
        show: args.contains('--show-gaia'),
      ),
    );
  }
  // The bootstrap initializes the outbox a frame after launch; an upload that
  // fails before then is held for it rather than forgotten.
  OutboxSyncWorker.holdRecordsUntilInitialized();
  runApp(
    ProviderScope(
      overrides: [
        accountAdmissionProvider.overrideWith(
          (ref) =>
              (uid, isCurrent) => admitAccount(
                ref,
                uid,
                isCurrent,
                confirmDiscard: (unsynced) =>
                    confirmDiscardUnsynced(ref, unsynced),
              ),
        ),
        signedInProvider.overrideWith(
          (ref) => ref.watch(
            authNotifierProvider.select((auth) => auth.isAuthenticated),
          ),
        ),
      ],
      child: const VoyagerBootstrap(),
    ),
  );
}

/// Shown in place of the app while [appDataDirectory] moves data. No
/// MaterialApp: its navigator would still hold focus in this tree as the
/// app's tree replaces it, and the app looks up the focused widget as it
/// starts.
class _MovingDataApp extends StatelessWidget {
  const _MovingDataApp();

  @override
  Widget build(BuildContext context) {
    final theme = ThemeData(
      brightness: MediaQuery.platformBrightnessOf(context),
    );
    return Theme(
      data: theme,
      child: ColoredBox(
        color: theme.colorScheme.surface,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircularProgressIndicator(),
                const SizedBox(height: 16),
                Text('Moving your data…', style: theme.textTheme.bodyMedium),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class VoyagerBootstrap extends ConsumerStatefulWidget {
  const VoyagerBootstrap({super.key});

  @override
  ConsumerState<VoyagerBootstrap> createState() => _VoyagerBootstrapState();
}

class _VoyagerBootstrapState extends ConsumerState<VoyagerBootstrap>
    with WidgetsBindingObserver, WindowListener {
  late final HotkeyService _hotkeys;
  Timer? _postAuthWarmupTimer;
  Timer? _weatherRefreshTimer;
  Timer? _minuteTickTimer;
  var _postAuthWarmupStarted = false;

  /// Whether [_bootstrap] has read the dev flags from settings. A sign-in
  /// reported before then would schedule the warmup with
  /// [DevFlags.disableCache] still at its default (BUG-222); [_bootstrap]
  /// schedules it itself once the flags are in.
  var _devFlagsLoaded = false;

  /// Last connectivity state seen, so the offline→online *edge* can be told
  /// apart from a notification that merely repeats it.
  bool? _wasOnline;
  var _resumingSync = false;

  /// The startup sync, for a reconnect that lands while it still runs.
  Future<void>? _startupSync;

  /// The next try at a pull Firestore couldn't answer — see
  /// [_retryPullLater].
  Timer? _pullRetry;
  static const _firstPullRetry = Duration(seconds: 5);
  static const _maxPullRetry = Duration(minutes: 1);

  /// Whether the startup pull has run, and with it the merge that makes this
  /// device's registration safe to write — see [registerThisDevice].
  var _startupPullDone = false;

  /// Counts sign-outs, so a warmup begun under one sign-in can tell it has
  /// outlived it and must not finish as if for the next.
  var _authSession = 0;

  /// Starts each live sync controller once the pull ahead of it is done.
  /// Dropped on sign-out, so the next account's pull runs first too.
  ProviderSubscription<LiveSyncController>? _liveSync;

  @override
  void initState() {
    super.initState();
    _hotkeys = createHotkeyService();
    WidgetsBinding.instance.addObserver(this);
    if (isAndroid) SyncForegroundService.instance.attach();
    if (desktopWindowChromeActive) windowManager.addListener(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrap());
    _minuteTickTimer = Timer.periodic(
      const Duration(minutes: 1),
      (_) => ref.read(minuteTickProvider.notifier).state++,
    );
  }

  /// Coming back to the window is a cheap moment to empty the outbox.
  ///
  /// A desktop session this app is built around — global hotkeys, tray-style
  /// usage — can run for days, and the drain otherwise only ever ran at
  /// startup and sign-in. An empty queue costs one indexed query.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    if (!mounted) return;
    if (!ref.read(authNotifierProvider).isAuthenticated) return;
    if (OutboxSyncWorker.isInitialized) {
      unawaited(OutboxSyncWorker.instance.startDraining());
    }
    if (_startupPullDone) unawaited(_registerThisDevice());
  }

  /// Registers this device for scheduled reminders, or refreshes when it was
  /// last seen.
  Future<void> _registerThisDevice() async {
    try {
      await registerThisDevice(
        ref.read(reminderRepositoryProvider),
        ref.read(deviceIdProvider),
      );
      if (!mounted) return;
      ref.invalidate(deviceRegistrationsProvider);
      ref.invalidate(thisDeviceRegistrationProvider);
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'VoyagerBootstrap',
          context: ErrorDescription('while registering this device'),
        ),
      );
    }
  }

  /// Restarts sync on the offline→online edge.
  ///
  /// [ConnectivityStatusController] was already detecting this transition, but
  /// its only consumer was the shell's offline badge: the badge cleared while
  /// the queued uploads sat in `pending_uploads` and the local database stayed
  /// out of step with remote until the app was restarted.
  void _onConnectivityChanged(bool isOnline) {
    final wasOnline = _wasOnline;
    _wasOnline = isOnline;
    if (!isOnline || wasOnline != false) return;
    unawaited(_resumeSyncAfterReconnect());
  }

  Future<void> _resumeSyncAfterReconnect({
    Duration retryDelay = _firstPullRetry,
  }) async {
    if (_resumingSync || !mounted) return;
    if (!ref.read(authNotifierProvider).isAuthenticated) return;
    _pullRetry?.cancel();
    _resumingSync = true;
    final session = _authSession;
    try {
      if (OutboxSyncWorker.isInitialized) {
        // Idempotent — a drain already running simply keeps going.
        unawaited(OutboxSyncWorker.instance.startDraining());
      }
      // Images too: a transfer that failed while offline is left queued or
      // parked, and nothing else retries it (BUG-223). Not before the startup
      // pull is done: its own requeue sends all of them then.
      if (_startupPullDone) unawaited(_resumeMediaAfterReconnect());
      // The warmup is yet to start the startup sync, or before the dev flags
      // load, to be scheduled at all: it will, now online, and pulls from
      // there itself.
      if (!_devFlagsLoaded) return;
      if (_postAuthWarmupStarted && _startupSync == null) return;
      await _startupSync?.catchError((Object _) {});
      if (!mounted || session != _authSession) return;
      // Weather isn't part of it: it runs on its own minute timer.
      if (!_startupPullDone && !DevFlags.disableCache) {
        // The startup pull failed, and with it all that follows one: live
        // sync, and the pages reading what was pulled.
        ref.read(startupPullPendingProvider.notifier).state = true;
        await _syncOnStartup(session);
        if (!mounted || session != _authSession) return;
      }
      await ref.read(remoteSyncServiceProvider).pullAllFromServer();
      // It may have completed a first restore the startup pull didn't.
      if (mounted) ref.read(autoBackupServiceProvider).pullEnded();
    } catch (error, stackTrace) {
      if (_isUnavailable(error)) {
        debugPrint('[sync] pull after reconnecting: Firestore unavailable');
        _retryPullLater(session, retryDelay);
        return;
      }
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'VoyagerBootstrap',
          context: ErrorDescription('while resuming sync after reconnecting'),
        ),
      );
    } finally {
      _resumingSync = false;
    }
  }

  static bool _isUnavailable(Object error) =>
      error is FirebaseException && error.code == 'unavailable';

  /// Tries a pull again after [delay], then at doubling intervals.
  ///
  /// The connectivity probe doesn't go through Firestore, which can still be
  /// backing off from the outage, for up to a minute or so, when the probe
  /// says online: the one pull made then failed, and a first restore stayed
  /// empty until a restart (BUG-793). While offline, the next reconnect pulls.
  void _retryPullLater(int session, Duration delay) {
    if (!mounted || session != _authSession || _wasOnline == false) return;
    final next = delay * 2;
    _pullRetry?.cancel();
    _pullRetry = Timer(
      delay,
      () => unawaited(
        _resumeSyncAfterReconnect(
          retryDelay: next > _maxPullRetry ? _maxPullRetry : next,
        ),
      ),
    );
  }

  Future<void> _resumeMediaAfterReconnect() async {
    try {
      // Side by side: one failing doesn't hold back the others.
      await Future.wait([
        ref.read(mediaTransferWorkerProvider).resumeAfterReconnect(),
        ref
            .read(mediaServiceProvider)
            .drainRemoteDeletes(ref.read(mediaStorageProvider)),
        ref.read(vaultMediaServiceProvider).drain(),
      ]);
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'VoyagerBootstrap',
          context: ErrorDescription('while resuming image transfers'),
        ),
      );
    }
  }

  Future<void> _bootstrap() async {
    if (!mounted) return;
    // Ahead of everything that awaits: creating this notifier is what starts
    // its read of the device-local finance chrome file, and the only other
    // thing that creates it is the first build of the Finance page — which
    // then paints the default tab for as long as the read takes.
    ref.read(financeUiPrefsProvider);
    final db = ref.read(databaseProvider);
    OutboxSyncWorker.initialize(
      db,
      FirebaseFirestore.instanceFor(app: voyagerFirebaseApp),
      () => ref.read(authNotifierProvider).userId,
      // The same gate the sync repository writes through: the bound is on the
      // one Firestore write stream, not on either caller.
      writeGate: ref.read(firestoreWriteGateProvider),
      // Read lazily: the drain only reaches for this once it has a queued row
      // in a collection that keeps a character-operation log.
      pushDocument: (collection, documentId, {forceCrdtOverwrite = false}) =>
          ref
              .read(remoteSyncServiceProvider)
              .pushOutboxDocument(
                collection,
                documentId,
                forceCrdtOverwrite: forceCrdtOverwrite,
              ),
      withOperationLogs: (collection, documentIds, push) => ref
          .read(remoteSyncServiceProvider)
          .withOperationLogs(collection, documentIds, push),
      beforeDrain: () => ref.read(remoteSyncServiceProvider).catchUpIfAway(),
    );

    final settingsRepo = ref.read(settingsRepositoryProvider);
    final AppSettings settings;
    try {
      final deviceId = await ensureDeviceId(settingsRepo);
      if (!mounted) return;
      ref.read(deviceIdProvider.notifier).state = deviceId;
      settings = await settingsRepo.getSettings();
    } catch (_) {
      // The flags stay at their defaults, but the warmup that waits for them
      // must still run: before it waited, a failed read here didn't stop it.
      _devFlagsLoaded = true;
      if (mounted && ref.read(authNotifierProvider).isAuthenticated) {
        _onAuthStateChanged(true);
      }
      rethrow;
    }
    if (!mounted) return;
    DevFlags.disableCache = settings.devDisableCache;
    _devFlagsLoaded = true;
    try {
      final floaters = ref.read(floaterControllerProvider);
      // The hotkeys belong to the normal instance: a dev profile registers
      // none, and Settings shows them all as unavailable.
      final taken = devProfile != null
          ? {...QuickCaptureKind.values}
          : await _hotkeys.register(
              journalHotkey: settings.journalHotkey,
              todoHotkey: settings.todoHotkey,
              financeHotkey: settings.financeHotkey,
              reminderHotkey: settings.reminderHotkey,
              calendarHotkey: settings.calendarHotkey,
              noteHotkey: settings.noteHotkey,
              onHotkey: floaters.onHotkey,
            );
      if (mounted) ref.read(unavailableHotkeysProvider.notifier).state = taken;
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'VoyagerBootstrap',
          context: ErrorDescription('while registering global hotkeys'),
        ),
      );
    }

    // Unawaited: nothing on screen is waiting for it, and a tag drawn in its
    // old color for one frame is not worth delaying the first paint over.
    unawaited(_reconcileTagPalette(settingsRepo));

    if (ref.read(authNotifierProvider).isAuthenticated) {
      _onAuthStateChanged(true);
    }
  }

  /// Pulls stored tag colors onto the curated palette. See
  /// [reconcileTagPalette] for why this runs every launch rather than once.
  Future<void> _reconcileTagPalette(SettingsRepository settingsRepo) async {
    try {
      final rewritten = await reconcileTagPalette(settingsRepo);
      if (rewritten == 0 || !mounted) return;
      ref.invalidate(tagColorsProvider);
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'VoyagerBootstrap',
          context: ErrorDescription('while reconciling tag colors'),
        ),
      );
    }
  }

  void _schedulePostAuthWarmup() {
    if (_postAuthWarmupStarted || !_devFlagsLoaded) return;
    if (DevFlags.disableCache) return;
    _postAuthWarmupStarted = true;
    ref.read(startupPullPendingProvider.notifier).state = true;
    _postAuthWarmupTimer?.cancel();
    _postAuthWarmupTimer = Timer(const Duration(milliseconds: 900), () {
      if (!mounted) return;
      // The backstop for the warmup's early returns; a pull that runs ends
      // the pending state as soon as it is done, not after the weather.
      unawaited(_warmUpAfterFirstShellFrame().whenComplete(_endStartupPull));
    });
  }

  void _endStartupPull() {
    if (mounted) ref.read(startupPullPendingProvider.notifier).state = false;
  }

  Future<void> _warmUpAfterFirstShellFrame() async {
    if (!mounted) return;
    if (DevFlags.disableCache) return;
    final session = _authSession;

    final quotesFuture = ref.read(quotesLoadedProvider.future);
    final shellWarmupFuture = ref.read(shellDataWarmupProvider.future);

    await quotesFuture;
    if (!mounted || session != _authSession) return;

    // Alongside the sync rather than after it: the weather location is the
    // only thing it needs from the pull, and it syncs that for itself.
    final weatherWarmup = _warmUpWeather();

    try {
      await (_startupSync = _syncOnStartup(session));
    } catch (error) {
      // A reconnect waiting on this sync pulls next itself.
      if (_isUnavailable(error) && !_resumingSync) {
        _retryPullLater(session, _firstPullRetry);
      }
      rethrow;
    }
    if (!mounted) return;
    await weatherWarmup;
    if (!mounted) return;
    await shellWarmupFuture;
  }

  /// The startup pull and everything that waits for it.
  Future<void> _syncOnStartup(int session) async {
    final sync = ref.read(syncEngineProvider);
    final lazy = ref.read(lazyLoadProvider);
    final backgroundSync = ref.read(backgroundSyncOrchestratorProvider);
    final router = ref.read(routerProvider);
    final warmupTracker = ref.read(warmupTrackerProvider);
    warmupTracker.begin('Startup sync');
    final syncStopwatch = Stopwatch()..start();
    try {
      await sync.pullOnStartup(
        purgeExpiredDeleted: backgroundSync.purgeExpiredDeleted,
        pullFromRemote: () async {
          // The root navigator's own overlay — the one toasts raised from a
          // page reach with `rootOverlay: true`. Looking it up from the
          // navigator's context would search above it and find nothing.
          // Read here rather than up front: a sign-in change while the
          // quotes loaded has already replaced the service.
          final remoteSync = ref.read(remoteSyncServiceProvider);
          final progressToast = PullProgressToast(
            () => router.routerDelegate.navigatorKey.currentState?.overlay,
            restoring: !await remoteSync.hasPulledBefore(),
          );
          final backgroundJob = SyncForegroundService.instance.begin();
          try {
            await remoteSync.pullAll(
              onProgress: (done, total) {
                progressToast.report(done, total);
                backgroundJob.report(done, total);
              },
            );
          } catch (_) {
            progressToast.cancel();
            rethrow;
          } finally {
            backgroundJob.end();
          }
          // Signed out during the pull: the sign-out reset stands, and the
          // next sign-in runs a warmup of its own.
          if (!mounted || session != _authSession) {
            progressToast.cancel();
            return;
          }
          progressToast.complete();
          _startupPullDone = true;
          if (isWindows) GaiaHost.instance.startupPulled();
          // Loaded before the pull, so it has only this device's draws.
          ref.invalidate(quoteHistoryProvider);
          unawaited(_registerThisDevice());
          // The controller is rebuilt with the sync service — signing out and
          // back in swaps both — and a rebuilt one starts stopped. Start each
          // replacement too, or live sync stays off for the rest of the
          // session after the first sign-in change. Read now, not before the
          // pull: a sign-in change during it has already replaced the one
          // there was then.
          _liveSync ??= ref.listenManual(
            liveSyncProvider,
            (_, controller) => controller.start(),
            fireImmediately: true,
          );
          // Uploads parked by a permanent refusal get one more shot per
          // launch — otherwise a Storage rule that has since been fixed
          // leaves every image attached before the fix stranded for good.
          // Ahead of the prefetch for the reason `drain` puts uploads first:
          // this device may be the only one holding those bytes.
          unawaited(
            ref.read(mediaTransferWorkerProvider).requeueFailedUploads(),
          );
          // And images kept local while uploads were off, if they were turned
          // on since on another device (BUG-262). Checked inside.
          unawaited(ref.read(mediaServiceProvider).queueLocalOnlyUploads());
          // The pull is where this device learns which images exist
          // elsewhere, so it is also where the ones it has no bytes for
          // become fetchable. Unawaited: nothing on screen is waiting for a
          // blob, and the startup sync should not be held open by a download
          // queue. Both settings are checked inside.
          unawaited(ref.read(mediaTransferWorkerProvider).prefetchMissing());
          // Parked downloads get the same one retry per launch — see
          // `requeueFailedDownloads`.
          unawaited(
            ref.read(mediaTransferWorkerProvider).requeueFailedDownloads(),
          );
          // Photo Series' images: parked transfers get the same retry, and
          // thumbnails learned of in the pull are fetched. Settings inside.
          unawaited(ref.read(vaultMediaServiceProvider).requeueFailed());
          // And photos kept local while uploads were off (BUG-300).
          unawaited(
            ref.read(vaultMediaServiceProvider).queueLocalOnlyUploads(),
          );
          // After the pull, so the references it brought in count.
          unawaited(ref.read(mediaServiceProvider).reconcileRefcounts());
          // Contribution rows written the old way round, here or on another
          // device, before the providers below re-read them (BUG-128). A
          // failure is reported, not thrown: the refresh below must still run.
          try {
            await retypeRoomLedgerRows(ref.read(financeRepositoryProvider));
          } catch (error, stackTrace) {
            FlutterError.reportError(
              FlutterErrorDetails(
                exception: error,
                stack: stackTrace,
                library: 'VoyagerBootstrap',
                context: ErrorDescription('while re-typing contribution rows'),
              ),
            );
          }
          if (!mounted || session != _authSession) return;
          // Every page, not a hand-picked few: each read its data once, before
          // the pull, and on an empty device kept an empty answer until the
          // app restarted (BUG-010, BUG-043).
          invalidateAllDataProvidersFrom(ref);
          // What live sync tells an open panel of the subtasks and images it
          // brings in (BUG-251, BUG-260), for those the pull just did.
          ref.read(remoteTodoTasksEpochProvider.notifier).state++;
          ref.read(mediaServiceProvider).notifyChanged();
          // The redirect chose the startup page from the settings before the
          // pull: on an empty device, the defaults (BUG-011). Moved only while
          // the user is still on the page it opened.
          final opened = startupRedirectPath;
          final startupPath = startupPathOf(
            await ref.read(settingsRepositoryProvider).getSettings(),
          );
          if (!mounted || session != _authSession) return;
          if (opened != null &&
              startupPath != opened &&
              router.routerDelegate.currentConfiguration.uri.path == opened) {
            router.go(startupPath);
          }
        },
        localRefresh: () async {
          await lazy.loadRecentEntries();
        },
      );
      warmupTracker.complete('Startup sync');
      debugPrint(
        '[sync] startup sync took ${syncStopwatch.elapsedMilliseconds}ms',
      );
    } catch (_) {
      warmupTracker.fail('Startup sync');
      rethrow;
    } finally {
      _endStartupPull();
    }
  }

  Future<void> _warmUpWeather() async {
    final weatherService = ref.read(weatherServiceProvider);
    final warmupTracker = ref.read(warmupTrackerProvider);
    warmupTracker.begin('Weather warmup');
    final stopwatch = Stopwatch()..start();
    try {
      try {
        await weatherService.syncLocationFromRemote();
      } on FirebaseException catch (error) {
        // Offline: the location stays this device's own until the settings
        // pull brings a newer one. Not an error, and no reason to skip the
        // rest (BUG-259).
        if (error.code != 'unavailable') rethrow;
        debugPrint('[weather] remote location not read: offline');
      }
      if (!mounted) return;
      await weatherService.refreshIfNeeded();
      if (!mounted) return;
      await weatherService.fetchForecastIfNeeded();
      if (!mounted) return;
      ref.invalidate(currentWeatherProvider);
      ref.invalidate(weatherForecastProvider);
      warmupTracker.complete('Weather warmup');
      debugPrint('[weather] warmup took ${stopwatch.elapsedMilliseconds}ms');
    } catch (error, stackTrace) {
      warmupTracker.fail('Weather warmup');
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'VoyagerBootstrap',
          context: ErrorDescription('while warming up weather data'),
        ),
      );
    }
  }

  void _startWeatherRefreshTimer() {
    _weatherRefreshTimer?.cancel();
    _weatherRefreshTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      unawaited(_refreshWeatherIfStale());
    });
  }

  void _stopWeatherRefreshTimer() {
    _weatherRefreshTimer?.cancel();
    _weatherRefreshTimer = null;
  }

  Future<void> _refreshWeatherIfStale() async {
    try {
      if (!mounted) return;
      if (!ref.read(authNotifierProvider).isAuthenticated) return;

      final weather = ref.read(weatherServiceProvider);

      // Drop forecast days that rolled past at local midnight, even when the
      // 15-minute API cache is still fresh.
      if (await weather.pruneCachedForecastIfNeeded()) {
        if (!mounted) return;
        ref.invalidate(weatherForecastProvider);
      }

      final weatherStale = await weather.isCacheStale();
      final forecastStale = await weather.isForecastCacheStale();
      if (!weatherStale && !forecastStale) return;

      if (weatherStale) {
        await weather.refreshIfNeeded();
        if (!mounted) return;
        ref.invalidate(currentWeatherProvider);
      }
      if (forecastStale) {
        await weather.fetchForecastIfNeeded();
        if (!mounted) return;
        ref.invalidate(weatherForecastProvider);
      }
    } catch (error) {
      // A dropped connection or offline tick: the next tick retries.
      debugPrint('[weather] background refresh failed: $error');
    }
  }

  void _onAuthStateChanged(bool isAuthenticated) {
    if (isAuthenticated) {
      _schedulePostAuthWarmup();
      _startWeatherRefreshTimer();
      if (OutboxSyncWorker.isInitialized) {
        OutboxSyncWorker.instance.startDraining();
      }
    } else {
      _stopWeatherRefreshTimer();
      // So signing in to another account pulls it the way a launch does,
      // progress toast and all, instead of trickling in through live sync.
      _postAuthWarmupTimer?.cancel();
      _pullRetry?.cancel();
      _endStartupPull();
      _authSession++;
      _postAuthWarmupStarted = false;
      _startupSync = null;
      _startupPullDone = false;
      if (isWindows) GaiaHost.instance.signedOut();
      _liveSync?.close();
      _liveSync = null;
    }
  }

  /// A hotkey another app held is tried again each time the window comes
  /// back, so closing that app and returning to Voyager frees it (BUG-034).
  /// The window's own focus, not [didChangeAppLifecycleState]: on Windows
  /// that never reports `resumed` here.
  @override
  void onWindowFocus() => unawaited(_retryTakenHotkeys());

  Future<void> _retryTakenHotkeys() async {
    if (!mounted || devProfile != null) return;
    final unavailable = ref.read(unavailableHotkeysProvider.notifier);
    if (unavailable.state.isEmpty) return;
    final taken = await _hotkeys.retryTaken();
    if (mounted) unavailable.state = taken;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (desktopWindowChromeActive) windowManager.removeListener(this);
    _postAuthWarmupTimer?.cancel();
    _pullRetry?.cancel();
    _weatherRefreshTimer?.cancel();
    _minuteTickTimer?.cancel();
    _hotkeys.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(authNotifierProvider, (previous, next) {
      _onAuthStateChanged(next.isAuthenticated);
    });
    // The controller is the same object on both sides of the callback, so the
    // previous value is no help — [_onConnectivityChanged] tracks it.
    ref.listen(connectivityStatusProvider, (_, controller) {
      _onConnectivityChanged(controller.isOnline);
    });
    return const VoyagerApp();
  }
}
