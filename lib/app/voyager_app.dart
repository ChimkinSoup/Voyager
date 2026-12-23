import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hotkey_manager/hotkey_manager.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/layout/compact_text_scaler.dart';
import 'package:voyager/core/platform/app_tray.dart';
import 'package:voyager/core/caps_lock/caps_lock_indicator_scope.dart';
import 'package:voyager/core/dev/perf_stall_logger.dart';
import 'package:voyager/core/motion/modal_scrim_observer.dart';
import 'package:voyager/core/notifications/notification_history.dart';
import 'package:voyager/core/notifications/recording_scaffold_messenger.dart';
import 'package:voyager/core/platform/desktop_window.dart';
import 'package:voyager/core/platform/dev_profile.dart';
import 'package:voyager/core/platform/platform_info.dart';
import 'package:voyager/core/reminders/reminder_engine.dart';
import 'package:voyager/core/reminders/reminder_os_notifier.dart';
import 'package:voyager/core/platform/windows_keyboard_workaround.dart';
import 'package:voyager/core/snippets/snippet_enabled_scope.dart';
import 'package:voyager/core/spellcheck/autocorrect_enabled_scope.dart';
import 'package:voyager/core/snippets/snippet_settings_launcher.dart';
import 'package:voyager/core/sync/pending_flush_registry.dart';
import 'package:voyager/core/sync/remote_sync_service.dart';
import 'package:voyager/core/text/preserve_selection_on_app_resume.dart';
import 'package:voyager/core/theme/app_fonts.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/vim/vim_enabled_scope.dart';
import 'package:voyager/core/widgets/geometric_texture.dart';
import 'package:voyager/core/widgets/paper_texture.dart';
import 'package:voyager/core/widgets/petal_field.dart';
import 'package:voyager/core/widgets/silent_tooltips.dart';
import 'package:voyager/core/widgets/single_line_vertical_caret.dart';
import 'package:voyager/domain/models/enums.dart';
import 'package:voyager/domain/models/media_models.dart';
import 'package:voyager/domain/models/reminder_models.dart';
import 'package:voyager/features/finance/finance_sheet_warm_up.dart';
import 'package:voyager/core/spellcheck/word_token.dart';
import 'package:voyager/features/gaia/gaia_text_settings.dart';
import 'package:voyager/features/gaia/host/gaia_app_writes.dart';
import 'package:voyager/features/gaia/host/gaia_executor.dart';
import 'package:voyager/features/gaia/host/gaia_host.dart';
import 'package:voyager/features/gaia/host/gaia_media.dart';
import 'package:voyager/features/gaia/host/gaia_memories.dart';
import 'package:voyager/features/gaia/host/gaia_voyager_reads.dart';
import 'package:voyager/features/gaia/adapters/gaia_clis.dart';
import 'package:voyager/features/gaia/remote/gaia_beacon_service.dart';
import 'package:voyager/features/gaia/remote/gaia_device_keys.dart';
import 'package:voyager/features/gaia/remote/gaia_power.dart';
import 'package:voyager/features/gaia/remote/gaia_push.dart';
import 'package:voyager/features/gaia/remote/gaia_stats_counter.dart';
import 'package:voyager/features/gaia/remote/gaia_token_counter.dart';
import 'package:voyager/features/gaia/page/gaia_providers.dart';
import 'package:voyager/features/gaia/page/gaia_remote_chat.dart';
import 'package:voyager/features/hotkeys/floaters/floater_controller.dart';
import 'package:voyager/features/hotkeys/floaters/floater_host.dart';
import 'package:voyager/features/hotkeys/floaters/main_window_cover.dart';
import 'package:voyager/features/shell/shell_destinations.dart';
import 'package:voyager/features/notifications/reminder_sticky_stack.dart';
import 'package:voyager/features/rankings/rankings_actions.dart';
import 'package:voyager/features/settings/services/folder_backup_service.dart';
import 'package:voyager/features/settings/services/heat_watch_monitor.dart';
import 'package:voyager/features/settings/snippets_dialog.dart';
import 'package:voyager/features/notifications/secure_vault_session.dart';
import 'package:voyager/features/photo_series/photo_capture_screen.dart';
import 'package:voyager/features/photo_series/photo_check_in_dialog.dart';
import 'package:voyager/features/photo_series/photo_series_providers.dart';
import 'package:voyager/features/shell/reveal_request.dart';
import 'package:voyager/routing/app_router.dart';
import 'package:window_manager/window_manager.dart';

class VoyagerApp extends ConsumerStatefulWidget {
  const VoyagerApp({super.key});

  @override
  ConsumerState<VoyagerApp> createState() => _VoyagerAppState();
}

// How long either half of a termination flush may wait on the network before
// the app stops caring. Matches the journal editor's own remote-flush deadline;
// the local writes it fronts complete in milliseconds.
const Duration _flushDeadline = Duration(seconds: 2);

const _instanceChannel = MethodChannel('voyager/instance');

class _VoyagerAppState extends ConsumerState<VoyagerApp>
    with WidgetsBindingObserver, WindowListener {
  RemoteSyncService? _remoteSync;
  final _selectionOnResume = PreserveSelectionOnAppResume();

  AppTray? _tray;

  /// Gaia's remote power and beacon mode (GAIA_HLD.md §12); desktop only.
  final _gaiaPower = isWindows ? GaiaPower() : null;
  StreamSubscription<String>? _reminderTaps;
  StreamSubscription<MediaReference>? _rankingImages;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Gaia's theme follows the accent. On the change itself, not in build:
    // in the tray this window draws no frames, and the companion shouldn't
    // wait for it to be shown.
    ref.listenManual(
      settingsProvider.select((s) => s.value?.accentColor ?? 0xFF7C9EFF),
      (_, argb) => GaiaHost.instance.accent = argb,
      fireImmediately: true,
    );
    // And so does its composer's text: the Vim and autocorrect toggles,
    // snippets and dictionary (§9.5).
    ref.listenManual(_gaiaTextProvider, (_, text) {
      if (text != null) GaiaHost.instance.text = text;
    }, fireImmediately: true);
    // A reminder notification brings its sticky forward — tapped while the
    // app runs, or the tap that launched it.
    final reminderOs = ref.read(reminderOsNotifierProvider);
    _reminderTaps = reminderOs.taps.listen(_focusReminder);
    unawaited(
      reminderOs.launchSourceKey().then((key) {
        if (key != null && mounted) _focusReminder(key);
      }),
    );
    if (isWindows) unawaited(_attachGaia(reminderOs));
    // Gaia's pushes (§14), once this phone has asked to pair: a user who
    // never does isn't asked for the notification permission.
    if (isAndroid) {
      void startPush() {
        final client = ref.read(gaiaRemoteClientProvider).valueOrNull;
        if (client == null) return;
        final me = ref
            .read(gaiaDevicesProvider)
            .valueOrNull
            ?.where((d) => d.deviceId == client.deviceId && !d.revoked)
            .firstOrNull;
        if (me == null) return;
        unawaited(GaiaPush.start(client, open: _openGaiaChat));
      }

      ref
        ..listenManual(
          gaiaDevicesProvider,
          (_, _) => startPush(),
          fireImmediately: true,
        )
        ..listenManual(gaiaRemoteClientProvider, (_, _) => startPush());
    }
    // For as long as the app runs: an image attach can outlive the editor it
    // was started from.
    final rankings = RankingsActions.detached(
      ProviderScope.containerOf(context, listen: false),
    );
    _rankingImages = ref
        .read(mediaServiceProvider)
        .referenceAdds
        .listen((image) => unawaited(rankings.markInProgressForImage(image)));
    ref.read(autoBackupServiceProvider).start();
    // Not in a dev profile: it would archive another store into the folder the
    // normal instance backs up to.
    if (isWindows && devProfile == null) {
      ref.read(folderBackupServiceProvider).start();
      ref.read(heatWatchMonitorProvider).start();
    }
    _selectionOnResume.install();
    WindowsKeyboardReconciler.instance.install();
    if (desktopWindowChromeActive) {
      windowManager.addListener(this);
      MainWindowCoverWatch.install();
      final tray = AppTray(
        onOpen: () => ref.read(floaterControllerProvider).showMainWindow(),
        onQuit: _quit,
        onOpenGaia: isWindows
            ? () async => GaiaHost.instance.onHotkey(GaiaHotkey.window)
            : null,
        gaiaRuns: isWindows ? GaiaHost.instance.runs : null,
        onStopGaiaRun: GaiaHost.instance.stop,
        gaiaPower: _gaiaPower?.countdown,
        onCancelGaiaPower: () => _gaiaPower?.cancelCountdown(),
      );
      _tray = tray;
      quitApp = _quit;
      unawaited(tray.install());
      // A second launch, which exits after asking for this (see main.cpp),
      // or the release script closing this copy to replace it.
      _instanceChannel.setMethodCallHandler((call) async {
        if (call.method == 'showMainWindow') {
          await ref.read(floaterControllerProvider).showMainWindow();
        } else if (call.method == 'quit') {
          await _quit();
        } else if (call.method == 'showGaia') {
          GaiaHost.instance.onHotkey(GaiaHotkey.window);
        }
      });
      unawaited(_warmUpFinanceSheet());
    }
  }

  /// Once startup has settled, so the snapshot's raster work doesn't land on
  /// the first frames. See [warmUpFinanceSheet].
  Future<void> _warmUpFinanceSheet() async {
    await Future<void>.delayed(const Duration(seconds: 3));
    if (!mounted || !ref.read(authNotifierProvider).isAuthenticated) return;
    final context = ref
        .read(routerProvider)
        .routerDelegate
        .navigatorKey
        .currentContext;
    if (context == null || !context.mounted) return;
    try {
      await warmUpFinanceSheet(context);
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'VoyagerApp',
          context: ErrorDescription('while warming up the transaction sheet'),
        ),
      );
    }
  }

  /// "Add to dictionary" from Gaia's composer, as a field's own menu does
  /// it: a flag on the word goes, and a word the bundled list already has
  /// gains no custom row.
  Future<void> _addWordFromGaia(String raw) async {
    final word = normalizeCustomWord(raw);
    final repo = ref.read(settingsRepositoryProvider);
    final flagged = ref.read(voyagerSpellCheckServiceProvider).isFlagged(word);
    if (flagged) await repo.unflagWord(word);
    if (!(await ref.read(dictionaryProvider.future)).contains(word)) {
      await repo.addCustomWord(word);
    }
    ref.invalidate(customWordsProvider);
    if (flagged) ref.invalidate(flaggedWordsProvider);
  }

  /// Gaia's chats live in this instance's database (GAIA_HLD.md §3.2), and
  /// its notifications go through the reminders' notifier.
  Future<void> _attachGaia(ReminderOsNotifier os) async {
    final deviceId = await ensureDeviceId(ref.read(settingsRepositoryProvider));
    final trust = await GaiaTrustStore.load();
    final commandLog = await GaiaCommandLog.load();
    if (!mounted) return;
    // Remote use (§12.2), under whichever account is signed in.
    final beacon = GaiaBeaconService(
      firestore: ref.read(firestoreProvider),
      deviceId: deviceId,
      name: Platform.localHostname,
      adapters: kGaiaClis.keys.toList(),
      trust: trust,
      commandLog: commandLog,
    );
    ref.listenManual(
      authNotifierProvider.select((auth) => auth.userId),
      (_, uid) => unawaited(beacon.setUser(uid)),
      fireImmediately: true,
    );
    final tokens = GaiaTokenCounter(ref.read(firestoreProvider));
    ref.listenManual(
      authNotifierProvider.select((auth) => auth.userId),
      (_, uid) => tokens.setUser(uid),
      fireImmediately: true,
    );
    final stats = GaiaStatsCounter(ref.read(firestoreProvider));
    ref.listenManual(
      authNotifierProvider.select((auth) => auth.userId),
      (_, uid) => stats.setUser(uid),
      fireImmediately: true,
    );
    GaiaHost.instance.attach(
      tokens: tokens,
      stats: stats,
      voyagerHotkeys: () => switch (ref.read(settingsProvider).valueOrNull) {
        final voyager? => {
          'Quick journal entry': voyager.journalHotkey,
          'Quick to-do': voyager.todoHotkey,
          'Quick transaction': voyager.financeHotkey,
          'Scheduled reminder': voyager.reminderHotkey,
          'Quick note': voyager.noteHotkey,
          'Quick event': voyager.calendarHotkey,
        },
        null => const {},
      },
      vaultUnlocked: () => ref.read(secureVaultSessionProvider) != null,
      beacon: beacon,
      deviceKey: () => ref.read(gaiaDeviceKeyProvider.future),
      replaced: () => ref.read(gaiaReplacedLogProvider.future),
      power: _gaiaPower,
      repository: ref.read(gaiaRepositoryProvider),
      deviceId: deviceId,
      media: GaiaMedia(ref.read(mediaServiceProvider)),
      reads: GaiaVoyagerReads(
        todos: ref.read(todoRepositoryProvider),
        calendar: ref.read(calendarRepositoryProvider),
        journal: ref.read(journalRepositoryProvider),
        workouts: ref.read(workoutRepositoryProvider),
        trackers: ref.read(trackerRepositoryProvider),
        notifications: ref.read(notificationRepositoryProvider),
      ),
      executor: GaiaExecutor(
        todos: ref.read(todoRepositoryProvider),
        calendar: ref.read(calendarRepositoryProvider),
        journal: ref.read(journalRepositoryProvider),
        notifications: ref.read(notificationRepositoryProvider),
        settings: ref.read(settingsRepositoryProvider),
        jobs: ref.read(jobRepositoryProvider),
        writes: GaiaAppWrites(ProviderScope.containerOf(context)),
      ),
      memories: GaiaMemories(ref.read(gaiaRepositoryProvider)),
      addWord: _addWordFromGaia,
      toast: (chatId, title, body, {btwId}) => unawaited(
        os
            .showNow(
              PlannedReminderAlert(
                sourceKey: btwId == null
                    ? '$kGaiaNotificationKeyPrefix$chatId'
                    : '$kGaiaNotificationKeyPrefix$chatId'
                          '$kGaiaNotificationBtwSeparator$btwId',
                title: title,
                body: body,
                fireAt: DateTime.now(),
              ),
            )
            .then((shown) {
              if (!shown) return;
              NotificationHistory.instance.record(
                title,
                origin: 'Gaia',
                detail: body,
              );
            }),
      ),
    );
  }

  /// A Gaia push tapped on the phone: its chat, on the Gaia page.
  void _openGaiaChat(String chatId) {
    final router = ref.read(routerProvider);
    router.go('/gaia');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      router.routerDelegate.navigatorKey.currentState?.push(
        MaterialPageRoute<void>(
          builder: (_) => GaiaRemoteChatPage(chatId: chatId),
        ),
      );
    });
  }

  void _focusReminder(String sourceKey) {
    // A Gaia notification opens its chat in Gaia, not Voyager (§14).
    if (sourceKey.startsWith(kGaiaNotificationKeyPrefix)) {
      final target = sourceKey
          .substring(kGaiaNotificationKeyPrefix.length)
          .split(kGaiaNotificationBtwSeparator);
      GaiaHost.instance.openChat(
        target.first,
        btwId: target.length > 1 ? target[1] : null,
      );
      return;
    }
    if (desktopWindowChromeActive) {
      unawaited(ref.read(floaterControllerProvider).showMainWindow());
    }
    // A folder backup's size-drop alert shares the notifier; its click opens
    // the folder-backup section instead (FOLDER_BACKUP_HLD.md §10.2).
    if (sourceKey.startsWith(FolderBackupService.notificationKeyPrefix)) {
      ref.read(revealFolderBackupsRequestProvider.notifier).state = true;
      ref.read(routerProvider).go('/settings');
      return;
    }
    if (sourceKey.startsWith(HeatWatchMonitor.notificationKeyPrefix)) {
      ref.read(revealHeatWatchRequestProvider.notifier).state = true;
      ref.read(routerProvider).go('/settings');
      return;
    }
    // A series' alert opens the series (PHOTO_SERIES_HLD.md §13.1) — on
    // Android, at the camera when the vault is open; its sticky is still
    // brought forward behind it.
    final photoPrefix = reminderSourceKey(ReminderSourceKind.photoSeries, '');
    if (sourceKey.startsWith(photoPrefix)) {
      unawaited(_revealPhotoSeries(sourceKey.substring(photoPrefix.length)));
    }
    ref.read(reminderEngineProvider).focus(sourceKey);
  }

  Future<void> _revealPhotoSeries(String seriesId) async {
    // A check-in of another series still open would end up under this one's.
    final context = ref
        .read(routerProvider)
        .routerDelegate
        .navigatorKey
        .currentContext;
    if (photoCaptureSupported &&
        context != null &&
        !await closeOtherPhotoCheckIn(context, seriesId)) {
      return;
    }
    if (!mounted) return;
    ref.read(revealPhotoSeriesRequestProvider.notifier).state = seriesId;
    // Only with the vault open: the detail would drop it anyway, and one
    // left unanswered could start a check-in nobody asked for later.
    if (photoCaptureSupported && ref.read(secureVaultSessionProvider) != null) {
      ref.read(photoSeriesCheckInRequestProvider.notifier).state = seriesId;
    }
    ref.read(routerProvider).go(kPhotoSeriesPath);
  }

  @override
  void dispose() {
    unawaited(_reminderTaps?.cancel());
    unawaited(_rankingImages?.cancel());
    if (desktopWindowChromeActive) {
      windowManager.removeListener(this);
      _instanceChannel.setMethodCallHandler(null);
      quitApp = null;
    }
    unawaited(_tray?.dispose());
    WindowsKeyboardReconciler.instance.uninstall();
    _selectionOnResume.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void onWindowRestore() {
    unawaited(windowManager.focus());
  }

  /// Closing the window hides it to the tray: the process stays up so the
  /// global hotkeys keep working. [_quit] is the way out. While a floater has
  /// the window, closing it closes just the floater.
  @override
  void onWindowClose() async {
    final floaters = ref.read(floaterControllerProvider);
    if (floaters.active != null) {
      await floaters.dismiss();
      return;
    }
    mainContentOnScreen.value = false;
    await windowManager.hide();
    try {
      await _flushAllPendingEdits();
    } catch (_) {}
  }

  Future<void> _quit() async {
    // Gaia's runs first (GAIA_HLD.md §3.2): with any going, the companion
    // asks whether to wait for them or cancel them.
    try {
      await GaiaHost.instance.drain();
    } catch (_) {}
    // Never let the flush decide whether the app quits. Each stage of it
    // ends in a Firestore write that, with an unreachable server, either hangs
    // until the device is back online or throws once SyncRetryPolicy gives up —
    // and both used to reach straight past `destroy()`, leaving a window that
    // would not close. The flush is bounded per stage below; anything still
    // unsent has already been written locally and goes out on the next launch.
    try {
      await _flushAllPendingEdits();
    } catch (_) {}
    try {
      await hotKeyManager.unregisterAll();
      await _tray?.dispose();
      await GaiaHost.instance.shutdown();
    } catch (_) {}
    await windowManager.destroy();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(resyncWindowsKeyboardState());
      // Timers do not run while a phone app is suspended.
      ref.read(reminderEngineProvider).refresh();
      if (isAndroid) ref.read(autoBackupServiceProvider).resume();
    }
    // Android backs up only in the foreground (AUTO_BACKUP_HLD.md §6.1).
    if (isAndroid && state == AppLifecycleState.paused) {
      ref.read(autoBackupServiceProvider).pause();
    }
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(_flushAllPendingEdits());
    }
  }

  Future<void> _flushAllPendingEdits() async {
    await PendingFlushRegistry.instance.flushAll(
      perCallbackDeadline: _flushDeadline,
    );
    // Re-read while mounted: the cached instance is whichever service the
    // last build saw, and a rebuilt provider leaves it disposed — with its
    // pending uploads handed on to a successor this flush would never reach.
    final remoteSync = mounted
        ? ref.read(remoteSyncServiceProvider)
        : _remoteSync;
    if (remoteSync != null) {
      await remoteSync.flushAllPending().timeout(
        _flushDeadline,
        onTimeout: () {},
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    _remoteSync = ref.read(remoteSyncServiceProvider);
    final accent = Color(
      ref.watch(
        settingsProvider.select((s) => s.value?.accentColor ?? 0xFF7C9EFF),
      ),
    );
    final router = ref.watch(routerProvider);
    PerfStallLogger.instance.currentLocation = () =>
        router.routerDelegate.currentConfiguration.uri.toString();
    NotificationHistory.instance.currentOrigin = () {
      final path = router.routerDelegate.currentConfiguration.uri.path;
      for (final dest in shellDestinations) {
        if (path == dest.path || path.startsWith('${dest.path}/')) {
          return dest.label;
        }
      }
      return null;
    };
    final themeMode = ref.watch(themeModeProvider);
    final theme = VoyagerTheme.forMode(themeMode, accent: accent);
    final vimEnabled = ref.watch(
      settingsProvider.select((s) => s.value?.vimModeEnabled ?? false),
    );
    final snippetScope = ref.watch(snippetScopeProvider);
    final autocorrectScope = ref.watch(autocorrectScopeProvider);
    final capsLockIndicator = ref.watch(
      settingsProvider.select((s) => s.value?.capsLockIndicatorEnabled ?? true),
    );

    return MaterialApp.router(
      title: 'Voyager',
      theme: theme,
      scrollBehavior: const _NoScrollbarScrollBehavior(),
      // Replaces the defaults rather than adding to them, so they're spread
      // back in. Every centred single-line field otherwise trips a Flutter
      // assertion on Arrow Up/Down — see [SingleLineVerticalCaretAction].
      actions: {
        ...WidgetsApp.defaultActions,
        ExtendSelectionVerticallyToAdjacentLineIntent:
            SingleLineVerticalCaretAction(),
        ExtendSelectionVerticallyToAdjacentPageIntent:
            SingleLineVerticalCaretAction(),
      },
      builder: (context, child) {
        // Above the Navigator, so every route's snackbars go through it and
        // into the notification history.
        return CompactTextScale(
          child: RecordingScaffoldMessenger(
            child: TooltipVisibility(
              visible: false,
              // Wraps the Navigator, so dialogs and popovers — which mount into
              // its overlay — see the same Vim setting as the page behind them.
              child: VimEnabledScope(
                enabled: vimEnabled,
                child: CapsLockIndicatorScope(
                  enabled: capsLockIndicator,
                  child: AutocorrectEnabledScope(
                    data: autocorrectScope,
                    child: SnippetEnabledScope(
                      data: snippetScope,
                      // Lets a field's right-click quick-add reach the full
                      // settings dialog without core importing features — see
                      // [SnippetSettingsLauncher].
                      child: SnippetSettingsLauncher(
                        open: showSnippetsDialog,
                        child: DefaultTextStyle(
                          style: AppFonts.style(
                            color: theme.colorScheme.onSurface,
                          ),
                          child: FloaterHost(
                            child: Stack(
                              children: [
                                const _AppBackground(),
                                RepaintBoundary(
                                  // Pages keep their tooltips as labels for a
                                  // screen reader; the layers outside the
                                  // Navigator have no Overlay for one.
                                  child: SilentTooltips(
                                    child: child ?? const SizedBox.shrink(),
                                  ),
                                ),
                                // Inside the floater host, so a floater that has
                                // the window never shows the main app's stickies.
                                const ReminderStickyStack(),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
      routerConfig: router,
    );
  }
}

/// Selects and renders the theme's background pipeline. Watches shader/params
/// providers independently so texture updates do not rebuild
/// [MaterialApp.router] or the navigation shell.
///
/// Dark = the triangle grid shader with its wave animation. Light = a static
/// paper-grain shader with a falling petal field drawn over it.
///
/// Both animations pause while a sheet or dialog is open — see
/// [modalScrimOpen] for why that is a GPU cost and not a style choice.
class _AppBackground extends ConsumerWidget {
  const _AppBackground();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeModeProvider);
    return ValueListenableBuilder<bool>(
      valueListenable: modalScrimOpen,
      builder: (context, covered, child) =>
          TickerMode(enabled: !covered, child: child!),
      child: themeMode == AppThemeMode.light
          ? const _PaperBackground()
          : const _GeometricBackground(),
    );
  }
}

class _GeometricBackground extends ConsumerWidget {
  const _GeometricBackground();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accent = Color(
      ref.watch(
        settingsProvider.select((s) => s.value?.accentColor ?? 0xFF7C9EFF),
      ),
    );
    final program = ref.watch(geometricShaderProvider.settled).valueOrNull;
    final params = ref.watch(geometricTextureParamsProvider);
    final waveParams = ref.watch(geometricWaveParamsProvider);
    final debugRowFade = ref.watch(geometricDebugRowFadeProvider);
    final baseColor = Theme.of(context).scaffoldBackgroundColor;

    return Positioned.fill(
      child: GeometricTexture(
        program: program,
        baseColor: baseColor,
        accentColor: accent,
        params: params,
        waveParams: waveParams,
        debugRowFade: debugRowFade,
      ),
    );
  }
}

/// Light-theme background: cream paper grain with rose petals fluttering over
/// it. The petal field owns its own animation timer; the paper below is static.
class _PaperBackground extends ConsumerWidget {
  const _PaperBackground();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final program = ref.watch(paperShaderProvider.settled).valueOrNull;
    final petalParams = ref.watch(petalFieldParamsProvider);
    final baseColor = Theme.of(context).scaffoldBackgroundColor;
    // A warm gray a few shades down from the ground: dark enough for the specks
    // to register, light enough that the surface still reads as clean paper.
    final speckColor = Color.lerp(baseColor, const Color(0xFF8C8578), 0.5)!;

    return Positioned.fill(
      child: Stack(
        children: [
          Positioned.fill(
            child: PaperTexture(
              program: program,
              baseColor: baseColor,
              speckColor: speckColor,
            ),
          ),
          Positioned.fill(child: PetalField(params: petalParams)),
        ],
      ),
    );
  }
}

class _NoScrollbarScrollBehavior extends MaterialScrollBehavior {
  const _NoScrollbarScrollBehavior();

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    return child;
  }

  /// Rubber-band overscroll on every platform, not just the Apple ones.
  ///
  /// Material hands Windows and Android a [ClampingScrollPhysics], which stops
  /// dead at the edge — a hard stop reads as "this list is frozen", where
  /// progressive resistance reads as "responsive, but there is nothing more
  /// here". [RangeMaintainingScrollPhysics] stays as the parent exactly as the
  /// framework's own branches have it, so a list that grows while it is being
  /// read still doesn't jump under the reader.
  ///
  /// The deceleration rate still splits by input: a thrown finger carries
  /// further than a trackpad or wheel, which is why the framework gives iOS
  /// the normal rate and desktop the fast one.
  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    switch (getPlatform(context)) {
      case TargetPlatform.iOS:
      case TargetPlatform.android:
      case TargetPlatform.fuchsia:
        return const BouncingScrollPhysics(
          parent: RangeMaintainingScrollPhysics(),
        );
      case TargetPlatform.macOS:
      case TargetPlatform.linux:
      case TargetPlatform.windows:
        return const BouncingScrollPhysics(
          decelerationRate: ScrollDecelerationRate.fast,
          parent: RangeMaintainingScrollPhysics(),
        );
    }
  }

  /// With the edges now rubber-banding, Android's stretch would be a second
  /// overscroll effect layered on the first. Bouncing platforms ship no
  /// indicator for exactly this reason — the resistance *is* the feedback.
  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    return child;
  }
}

/// What Gaia's composer needs of the settings (§9.5); null until they and
/// the user's words have loaded.
final _gaiaTextProvider = Provider<GaiaTextSettings?>((ref) {
  final settings = ref.watch(
    settingsProvider.select((async) {
      final s = async.valueOrNull;
      return s == null
          ? null
          : (
              vim: s.vimModeEnabled,
              autocorrect: s.autocorrectEnabled,
              snippetsEnabled: s.snippetsEnabled,
              expandKey: s.snippetExpandKey,
              snippets: s.snippets,
            );
    }),
  );
  final custom = ref.watch(customWordsProvider).valueOrNull;
  final flagged = ref.watch(flaggedWordsProvider).valueOrNull;
  if (settings == null || custom == null || flagged == null) return null;
  return GaiaTextSettings(
    vim: settings.vim,
    autocorrect: settings.autocorrect,
    snippetsEnabled: settings.snippetsEnabled,
    expandKey: settings.expandKey,
    snippets: settings.snippets,
    customWords: custom,
    flaggedWords: flagged,
  );
});
