import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:hotkey_manager/hotkey_manager.dart';
import 'package:path/path.dart' as p;
import 'package:voyager/core/notifications/notification_history.dart';
import 'package:voyager/core/platform/app_data_directory.dart';
import 'package:voyager/core/utils/ids.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/domain/repositories/repositories.dart';
import 'package:voyager/features/gaia/companion/gaia_routines.dart'
    show gaiaRunMessageId, gaiaRunSummary, kGaiaHandoffColor;
import 'package:voyager/features/gaia/gaia_keybinds.dart';
import 'package:voyager/features/gaia/gaia_pipe.dart';
import 'package:voyager/features/gaia/gaia_text_settings.dart';
import 'package:voyager/features/gaia/host/gaia_capture.dart';
import 'package:voyager/features/gaia/host/gaia_chat_store.dart';
import 'package:voyager/features/gaia/host/gaia_executor.dart';
import 'package:voyager/features/gaia/host/gaia_flash.dart';
import 'package:voyager/features/gaia/host/gaia_media.dart';
import 'package:voyager/features/gaia/host/gaia_memories.dart';
import 'package:voyager/features/gaia/host/gaia_project_reads.dart';
import 'package:voyager/features/gaia/host/gaia_os_control.dart';
import 'package:voyager/features/gaia/host/gaia_os_reads.dart';
import 'package:voyager/features/gaia/host/gaia_selection.dart';
import 'package:voyager/features/gaia/host/gaia_voyager_reads.dart';
import 'package:voyager/features/gaia/host/gaia_window_context.dart';
import 'package:voyager/features/gaia/remote/gaia_beacon_service.dart';
import 'package:voyager/features/gaia/remote/gaia_device_keys.dart';
import 'package:voyager/features/gaia/remote/gaia_power.dart';
import 'package:voyager/features/gaia/remote/gaia_remote.dart';
import 'package:voyager/features/gaia/remote/gaia_stats_counter.dart';
import 'package:voyager/features/gaia/remote/gaia_token_counter.dart';
import 'package:voyager/features/gaia/tools/gaia_mcp.dart';
import 'package:voyager/features/gaia/usage/gaia_tokens.dart';
import 'package:voyager/features/gaia/usage/gaia_usage.dart';
import 'package:voyager/features/hotkeys/floaters/floater_window.dart';
import 'package:voyager/features/hotkeys/hotkey_repeat.dart';
import 'package:win32/win32.dart';

/// Gaia's hotkeys (GAIA_HLD.md §15.1, §15.7), rebindable on the Gaia page:
/// each is the [GaiaKeybind] of the same name.
enum GaiaHotkey {
  small,
  large,
  window,
  fullScreen,
  split,
  region,
  screen,
  selection,
  pickUp,
  abort,
}

/// A chat with a run in progress, as the companion reports it (§14).
typedef GaiaRun = ({String chatId, String title});

/// Leads a Gaia notification's source key; the chat id follows.
const kGaiaNotificationKeyPrefix = 'gaia:';

/// After the chat's id in a side question's notification key: the btw's.
const kGaiaNotificationBtwSeparator = '|btw:';

/// The main instance's half of Gaia (GAIA_HLD.md §3.2): launches the resident
/// companion and relaunches it if it dies, owns Gaia's hotkeys and the Abort
/// flag, and serves the companion's chats from the drift-backed
/// [GaiaRepository] the app [attach]es.
///
/// The pipe protocol, companion to main: `hello` (returns `{aborted, accent,
/// deviceId, settings, inbox}`), `putSettings {changes}` (the settings
/// panel's save), `voyagerHotkeys` (Voyager's own hotkeys by name), `chats`, `putChat {chat}` (a new chat), `setSession
/// {chatId, adapter, account, sessionId, lastSeq, project}`, `setTier {chatId, tier}`,
/// `setLastTier {tier}`, `setTitle {chatId, title, from}`, `setPinned {chatId,
/// pinned}`, `setArchived {chatId, archived}`, `setTemporary {chatId, temporary,
/// restore?}` (returns `{thrown}`, GAIA_TEMP_HLD.md §3.1), `projects`, `putProject {project}`, `renameProject {projectId,
/// name}`, `setProject {chatId, projectId}`, `setProjectFolder {projectId,
/// path}` (this device's, null to remove it), `deleteProject {projectId,
/// withChats}`, `deleteChat {chatId}` (returns `{mediaDeletedAt}`),
/// `deleteChats {chatIds}` (returns each deleted chat's id to its
/// `mediaDeletedAt`), `restoreChat
/// {chatId, mediaDeletedAt}`, `messages {chatId}`, `searchMessages {query}`
/// (`[GaiaSearchHit]`), `putMessage {message}`,
/// `attachImage {chatId, path}` (returns `{mediaId, path, mimeType, width,
/// height}`), `mediaFile {mediaId}` (a path, or null), `voyagerRead {tool,
/// arguments}` (a `voyager_*` tool's text), `voyagerWrite {tool, arguments}`
/// (`add_reminder`, the one write without a card), `curatorContext {text}`
/// (`{kept, ids, topics}`: the memories nearest a chat's turns, the kept
/// ones' ids by their numbers, and every topic, for the curator,
/// GAIA_MEMORY_TOPICS_HLD.md §5, §27.3), `memoryNear {text, byUser}` (the
/// `{id, text}` of the memories the save check compares a new one with,
/// §27.3), `updateMemory {memoryId}` ("Update this?" accepted: the
/// memory and the proposal as they were, for Undo), `memoryTopics` (every
/// topic's `{id, path}`), `memoryFiling {memoryId}` and `placedMemory
/// {memoryId, placement}` (a memory's `{topics, suggested}` for its card,
/// after the utility model's placement for the latter, §3.2, §5),
/// `memoryPrompt` (a new session's pins and
/// topic list as `{text, pinned}`, GAIA_MEMORY_TOPICS_HLD.md §4.1),
/// `memoryRecall {chatId, text, message, recalled, pinned, projectId}` (stage 1's `{picks, candidates, strong}` for a
/// message, §4.2-§4.4), `recalled {chatId, memoryIds}` (the recall
/// history, §3.3),
/// `memoryTool {chatId, tool, arguments}` (a `memory_*` tool's text),
/// `offerRevision {chatId, arguments}` (a `memory_revise` call's `{memoryId,
/// was, text, why, topics, had}`), `reviseMemory {chatId, cardId, memoryId,
/// text, topics, accept}` (`{made, skipped}`), `reopenRevision {chatId,
/// cardId, text, topics}`, `offerTopicMove {chatId, arguments}` (a
/// `memory_move_topic` call's `{topicId, from, parentId, to}`),
/// `moveTopicCard {chatId, cardId, topicId, parentId, from, accept}`,
/// `projectTool {chatId, tool, arguments}` (a `project_*` tool's text),
/// `routines` and `runs` (each one's JSON), `putRoutine {routine}` and `putRun
/// {run}` (GAIA_ROUTINES_HLD.md §5), `jobTracker` (`{stages, seasons, urls}`,
/// §7.3, §13.2), `routineJob {fields}` (a Jobs tracker entry's commit
/// record, §13.1),
/// `setSummary {chatId, summary, seq}`,
/// `remember {chatId, projectId?, text, global?, pin?, same?, replaces?}`
/// (returns `{saved, memoryId?, project, pinned?, same?, updated?}`), `curated {chatId, seq, memories}`, `setSeeScreen
/// {chatId, on}`, `osRead {chatId, tool, arguments}` (an `os_*` tool's `{text,
/// image, mimeType}`), `setCanControl {chatId, on}`, `osPlan {chatId, cardId,
/// tool, arguments}`, `osRun {chatId, cardId, once}`, `osDrop {cardId}`,
/// `osStop {chatId}`, `osResume {chatId?}`, `osHold {chatId, on}`,
/// `autoConsented` (a bool), `setAuto {chatId, on, consented}`, `isAuto {chatId}` (a bool), `rearm`,
/// and the `runs {runs}`, `tokensUsed {account, source, models}`, `statsSeen
/// {kind, id?, n?, day?}` (GAIA_STATS_HLD.md §4.1), `runDone {chatId, title,
/// body, btwId?}`, `toasted {title, body}` and `drained` events. Main to companion: the `abort`, `stop
/// {chatId}` and `drain` requests, and the `hotkey {key}`, `openChat
/// {chatId, btwId?}`, `split {left, top, width, height}`, `accent {argb}`, `settings
/// {..}`, `tokens {rows}`, `stats {stats}`, `inbox {count}` and `changed`
/// events.
class GaiaHost {
  /// The app uses [instance]. Tests pass a fake [pipe], their own
  /// [abortFlag] file, and a [killCompanion] that kills nothing real.
  @visibleForTesting
  GaiaHost({
    GaiaPipe? pipe,
    Future<File> Function()? abortFlag,
    Future<File> Function()? autoConsent,
    Future<void> Function(int pid)? killCompanion,
    Future<Directory> Function()? captureDirectory,
    Future<GaiaScreenCapture?> Function(String path)? captureScreen,
    GaiaForegroundWindow? Function()? foregroundWindow,
    Future<GaiaWindowUia> Function(
      GaiaForegroundWindow window, {
      required bool selection,
    })?
    readUia,
    Future<String?> Function(GaiaForegroundWindow window)? copySelection,
    ({int left, int top, int width, int height}) Function(
      int hwnd, {
      required bool below,
      required bool gaiaRight,
    })?
    splitWindows,
    GaiaCursorTarget? Function()? cursorTarget,
    Future<GaiaPointedControl?> Function(GaiaCursorTarget target)? readControl,
    Future<String?> Function(
      String path,
      GaiaCursorTarget target,
      GaiaScreenRect control,
    )?
    captureControl,
    GaiaOsReads? osReads,
    GaiaOsControl? osControl,
    Future<void> Function(String? label, int accent, bool done)? showBorder,
  }) : _pipe = pipe ?? GaiaPipe(),
       _osReadsOverride = osReads,
       _osControlOverride = osControl,
       _showBorder = showBorder ?? _showBorderWindows,
       _cursorTarget = cursorTarget ?? gaiaCursorTarget,
       _readControl = readControl ?? gaiaReadControl,
       _captureControl = captureControl ?? gaiaCaptureElement,
       _splitWindows = splitWindows ?? gaiaSplitWindows,
       _copySelection = copySelection ?? gaiaCopySelection,
       _abortFlag = abortFlag ?? _defaultAbortFlag,
       _autoConsent = autoConsent ?? _defaultAutoConsent,
       _killCompanion = killCompanion ?? _killTree,
       _captureDirectory = captureDirectory ?? _defaultCaptureDirectory,
       _captureScreenTo = captureScreen ?? gaiaCaptureScreen,
       _foregroundWindow = foregroundWindow ?? gaiaForegroundWindow,
       _readUia = readUia ?? gaiaReadUia;

  static final instance = GaiaHost();

  final GaiaPipe _pipe;
  final GaiaOsReads? _osReadsOverride;

  /// The `os_*` read tools (§15.6).
  late final _osReads =
      _osReadsOverride ??
      GaiaOsReads(
        companionPid: () => _companionPid,
        exclusions: () => _settings.contextExclusions,
        vaultUnlocked: () => _vaultUnlocked(),
      );

  final GaiaOsControl? _osControlOverride;

  /// The `os_*` action tools (§15.6).
  late final _osControl =
      _osControlOverride ??
      GaiaOsControl(
        companionPid: () => _companionPid,
        exclusions: () => _settings.contextExclusions,
        vaultUnlocked: () => _vaultUnlocked(),
        flash: (flash) => gaiaFlash(flash, _accent),
        stopFlashes: gaiaStopFlashes,
      );

  /// The "Gaia is in control" border (§15.6), with its label, in Gaia's accent;
  /// off for null. [done] shows the label a moment, then fades it all out.
  final Future<void> Function(String? label, int accent, bool done) _showBorder;

  static const _borderChannel = MethodChannel('voyager/gaia_border');

  static Future<void> _showBorderWindows(
    String? label,
    int accent,
    bool done,
  ) => _borderChannel.invokeMethod<void>(
    'show',
    label == null
        ? null
        : {'label': label, 'accent': accent & 0xFFFFFF, if (done) 'done': true},
  );

  /// Whether the Secure Notes vault is unlocked. The `os_*` reads wait for
  /// [attach], so this is always the app's by then.
  bool Function() _vaultUnlocked = () => true;
  final Future<File> Function() _abortFlag;

  /// There once the user has confirmed Auto's notice on this device
  /// (GAIA_AUTONOMY_HLD.md §4).
  final Future<File> Function() _autoConsent;
  final Future<void> Function(int pid) _killCompanion;
  final Future<Directory> Function() _captureDirectory;
  final Future<GaiaScreenCapture?> Function(String path) _captureScreenTo;
  final GaiaForegroundWindow? Function() _foregroundWindow;
  final GaiaCursorTarget? Function() _cursorTarget;
  final Future<GaiaPointedControl?> Function(GaiaCursorTarget target)
  _readControl;
  final Future<String?> Function(
    String path,
    GaiaCursorTarget target,
    GaiaScreenRect control,
  )
  _captureControl;
  final Future<String?> Function(GaiaForegroundWindow window) _copySelection;
  final Future<GaiaWindowUia> Function(
    GaiaForegroundWindow window, {
    required bool selection,
  })
  _readUia;
  final ({int left, int top, int width, int height}) Function(
    int hwnd, {
    required bool below,
    required bool gaiaRight,
  })
  _splitWindows;

  /// Chats in progress, for the tray and the Gaia page.
  final runs = ValueNotifier<List<GaiaRun>>(const []);

  /// Each adapter's usage (§6.4), as the companion reports it.
  final usage = ValueNotifier<Map<String, GaiaAccountUsage>>(const {});

  final _attached = Completer<GaiaChatStore>();
  void Function(String chatId, String title, String body, {String? btwId})?
  _toast;

  /// Where attached images go; null for none, where attaching fails.
  GaiaMedia? _media;

  /// The `voyager_*` read tools (§5.3); null for none, where they fail.
  GaiaVoyagerReads? _reads;

  /// Commits accepted proposals (§10); null for none, where they fail.
  GaiaExecutor? _executor;

  /// Gaia's memories (§11); null for none, where their tools fail.
  GaiaMemories? _memories;

  /// The `project_*` reads (GAIA_PROJECTS_HLD.md §5); null until [attach].
  GaiaProjectReads? _projectReads;

  /// Remote use (§12.2): the heartbeat, commands, live text and leases;
  /// null for none, where every run is local.
  GaiaBeaconService? _beacon;
  GaiaBeaconService? get beacon => _beacon;

  /// The lifetime token count; null for none, where tokens go uncounted.
  GaiaTokenCounter? _tokens;

  /// The lifetime stats (GAIA_STATS_HLD.md §4); null for none, where nothing
  /// is counted.
  GaiaStatsCounter? _stats;
  Future<void> Function(String word)? _addWord;

  /// Memories, topics or this device's suggestion hints changed: the settings
  /// panel's Memories tab asks again (GAIA_SETTINGS_HLD.md §3.1).
  StreamSubscription<void>? _memoryTopicChanges;
  StreamSubscription<void>? _memoryHintChanges;
  // Recalls move the pin suggestions it shows.
  StreamSubscription<void>? _recallChanges;
  // A project made or deleted changes which topics are protected.
  StreamSubscription<void>? _projectChanges;
  Timer? _memoriesSoon;
  StreamSubscription<void>? _changes;
  StreamSubscription<GaiaSettings>? _settingsChanges;
  StreamSubscription<void>? _draftChanges;
  StreamSubscription<void>? _queueChanges;
  StreamSubscription<void>? _btwChanges;
  StreamSubscription<void>? _chapterChanges;
  StreamSubscription<List<GaiaMemory>>? _memoryChanges;

  /// Proposed memories in the inbox, as last counted; null before the first
  /// count (GAIA_SETTINGS_HLD.md §5.5).
  int? _inbox;

  /// Voyager's own hotkeys by name, which Gaia's can't take.
  Map<String, String> Function()? _voyagerHotkeys;
  Timer? _changedSoon;
  var _settings = GaiaSettings.initial();

  var _started = false;
  var _ownsHotkeys = false;

  /// Each hotkey's registered combo, as stored.
  final _registered = <GaiaHotkey, String>{};
  var _quitting = false;
  var _companionPid = 0;
  var _aborted = false;

  /// The companion's crop overlay is up.
  var _cropping = false;
  var _accent = 0xFF7C9EFF;
  var _text = GaiaTextSettings.off;

  /// What a streaming message becomes when its companion goes away: aborted
  /// when Abort killed it, interrupted otherwise.
  var _lostRunStatus = GaiaMessageStatus.interrupted;

  /// Events a hotkey or a notification click sent while the companion
  /// wasn't connected, for when it is.
  final _pendingEvents = <(String, Map<String, Object?>)>[];
  Timer? _relaunch;
  var _backoff = _minBackoff;

  /// Set while [drain] waits for the companion's runs.
  Completer<void>? _drained;

  static const _launchDelay = Duration(seconds: 5);
  static const _minBackoff = Duration(seconds: 2);
  static const _maxBackoff = Duration(minutes: 1);

  /// How quickly writes are passed on to the companion: a streaming reply
  /// writes every second, and one notice covers a burst.
  static const _changedDelay = Duration(milliseconds: 250);

  /// [registerHotkeys] is false in a dev profile, which owns no hotkeys.
  /// [show] opens the Gaia window once the companion connects: a
  /// `--companion` launch that had to start Voyager first (main.cpp).
  Future<void> start({
    required bool registerHotkeys,
    required bool show,
  }) async {
    if (_started) return;
    _started = true;
    if (show) _pendingEvents.add(('hotkey', {'key': GaiaHotkey.window.name}));
    _aborted = await (await _abortFlag()).exists();
    // A crash between the flag and the revoke: Re-arm must find them off (§15.7).
    if (_aborted) unawaited(_revokeGrants());
    _pipe
      ..onRequest = _onRequest
      ..onEvent = _onEvent
      ..onConnected = _onConnected
      ..onDisconnected = _onDisconnected;
    _ownsHotkeys = registerHotkeys;
    await _applyHotkeys(_settings.keybinds);
    // Resident, but not on the startup path: a hotkey before then launches
    // it straight away.
    if (show) {
      await _launch();
    } else {
      _relaunch = Timer(_launchDelay, () => unawaited(_launch()));
    }
  }

  /// Gives the host the app's store once the providers exist. Until then
  /// the companion's requests wait. [toast] raises a Windows notification.
  void attach({
    required GaiaRepository repository,
    required String deviceId,
    required void Function(
      String chatId,
      String title,
      String body, {
      String? btwId,
    })
    toast,
    GaiaMedia? media,
    GaiaVoyagerReads? reads,
    GaiaExecutor? executor,
    GaiaMemories? memories,
    Future<void> Function(String word)? addWord,
    GaiaBeaconService? beacon,
    Future<GaiaDeviceKey> Function()? deviceKey,
    Future<GaiaReplacedLog> Function()? replaced,
    GaiaPower? power,
    bool Function()? vaultUnlocked,
    GaiaTokenCounter? tokens,
    GaiaStatsCounter? stats,
    Map<String, String> Function()? voyagerHotkeys,
  }) {
    if (_attached.isCompleted) return;
    _voyagerHotkeys = voyagerHotkeys;
    _tokens = tokens
      ?..totals.addListener(() {
        if (_pipe.connected) _pipe.notify('tokens', {'rows': _tokenTotals});
      });
    _stats = stats
      ?..stats.addListener(() {
        if (_pipe.connected) _pipe.notify('stats', {'stats': _statsJson});
      });
    if (vaultUnlocked != null) _vaultUnlocked = vaultUnlocked;
    _addWord = addWord;
    _beacon = beacon
      ?..onCommand = _runCommand
      // Which queued prompts drain may send goes by the paired devices (§13),
      // whichever screen or desktop changed them.
      ..devices.addListener(() {
        if (_pipe.connected) _pipe.notify('queue');
      })
      ..setAborted(_aborted)
      ..onBatteryNow = power == null ? null : () => power.onBattery;
    _power = power
      ?..countdown.addListener(_onPowerCountdown)
      ..beaconMode.addListener(_onBeaconMode);
    if (power != null) unawaited(power.restore());
    _toast = toast;
    _media = media;
    _reads = reads;
    _executor = executor;
    _memories = memories;
    _projectReads = GaiaProjectReads(repository);
    final store = GaiaChatStore(
      repository,
      deviceId: deviceId,
      deviceKey: deviceKey,
      replaced: replaced,
      trust: beacon?.trust,
    );
    _attached.complete(store);
    // The notch says when a turn is acting, and when it waits
    // (GAIA_AUTONOMY_HLD.md §4).
    _osControl.onSession = () => unawaited(_syncBorder(store));
    _borderChannel.setMethodCallHandler((call) async {
      if (call.method == 'revoke') await _revokeFromBorder();
    });
    // A grant left on before a restart still counts.
    unawaited(_syncBorder(store));
    _changes = repository.watchChanges().listen((_) {
      _changedSoon ??= Timer(_changedDelay, () {
        _changedSoon = null;
        if (_pipe.connected) _pipe.notify('changed');
        // A grant or title can change by sync or restore too.
        unawaited(_syncBorder(store));
      });
    });
    // Each save of the companion's comes back too, which it knows as its own.
    _draftChanges = repository.watchDrafts().listen((_) {
      if (_pipe.connected) _pipe.notify('drafts');
    });
    // The queue changes here, on the Gaia page and from other devices (§13).
    _queueChanges = repository.watchQueue().listen((_) {
      if (_pipe.connected) _pipe.notify('queue');
    });
    // Side questions change here and from other devices (GAIA_BTW_HLD.md
    // §2); a streaming one's saves aren't heard.
    _btwChanges = repository.watchBtws().listen((_) {
      if (_pipe.connected) _pipe.notify('btws');
    });
    // Each chapter changed, by message id, null for unpinned: by sync too,
    // under a running chat the companion doesn't reload
    // (GAIA_CHAPTERS_HLD.md §3.1).
    Map<String, String>? chapters;
    _chapterChanges = repository.watchChapters().listen((now) {
      final was = chapters;
      chapters = now;
      if (was == null || !_pipe.connected) return;
      final changed = <String, Object?>{
        for (final MapEntry(:key, :value) in now.entries)
          if (was[key] != value) key: value,
        for (final id in was.keys)
          if (!now.containsKey(id)) id: null,
      };
      if (changed.isNotEmpty) _pipe.notify('chapters', changed);
    });
    // The header's inbox chip, whether or not the panel is open.
    _memoryChanges = repository.watchMemories().listen((memories) {
      final count = gaiaInboxCount(memories);
      _memoriesChanged();
      if (count == _inbox) return;
      _inbox = count;
      if (_pipe.connected) _pipe.notify('inbox', {'count': count});
    });
    _memoryTopicChanges = repository.watchMemoryTopics().listen(
      (_) => _memoriesChanged(),
    );
    _memoryHintChanges = repository.watchMemoryHints().listen(
      (_) => _memoriesChanged(),
    );
    _recallChanges = repository.watchRecallHistory().listen(
      (_) => _memoriesChanged(),
    );
    _projectChanges = repository.watchProjects().listen(
      (_) => _memoriesChanged(),
    );
    _settingsChanges = repository.watchSettings().listen((settings) {
      _settings = settings;
      unawaited(_applyHotkeys(settings.keybinds));
      if (_pipe.connected) _pipe.notify('settings', settings.toJson());
    });
  }

  /// The startup pull is done: from now on every project keeps a memory
  /// topic (GAIA_MEMORY_TOPICS_HLD.md §7, §8), once the store is attached,
  /// and Tidy memories weekly, on by default, gets a desktop (§27.7).
  void startupPulled() => unawaited(
    _attached.future
        .then((store) {
          _memories?.keepProjectTopics();
          return store.claimTidyMemories();
        })
        .catchError(
          (Object error) => debugPrint('[gaia] tidy not claimed: $error'),
        ),
  );

  /// Signed out: project topics wait for the next account's startup pull.
  void signedOut() => _memories?.stopProjectTopics();

  /// Registers each hotkey's combo under [keybinds], replacing one that
  /// changed. A combo with no Ctrl, Alt or Win would take over plain typing
  /// everywhere, so it's left unregistered, as is one Windows refuses.
  Future<void> _applyHotkeys(Map<String, String> keybinds) async {
    if (!_ownsHotkeys) return;
    for (final hotkey in GaiaHotkey.values) {
      final combo = gaiaComboFor(
        GaiaKeybind.values.byName(hotkey.name),
        keybinds,
      );
      final registered = _registered[hotkey];
      if (combo == registered) continue;
      if (registered != null) {
        _registered.remove(hotkey);
        if (parseGaiaCombo(registered) case final old?) {
          await hotKeyManager.unregister(old.hotKey);
        }
      }
      final parsed = parseGaiaCombo(combo);
      if (parsed == null || !parsed.hasModifier) continue;
      try {
        await hotKeyManager.register(
          parsed.hotKey,
          keyDownHandler: onPressOnly((_) => onHotkey(hotkey, pressed: true)),
        );
        _registered[hotkey] = combo;
      } catch (error) {
        debugPrint('[gaia] hotkey $combo not registered: $error');
      }
    }
    gaiaSetOwnHotkeys([
      for (final combo in _registered.values) parseGaiaCombo(combo)!.win32,
    ]);
  }

  /// Lets the companion go: it exits once the pipe closes.
  Future<void> shutdown() async {
    _quitting = true;
    _relaunch?.cancel();
    _changedSoon?.cancel();
    unawaited(_changes?.cancel());
    unawaited(_settingsChanges?.cancel());
    unawaited(_memoryChanges?.cancel());
    unawaited(_memoryTopicChanges?.cancel());
    unawaited(_memoryHintChanges?.cancel());
    unawaited(_recallChanges?.cancel());
    unawaited(_projectChanges?.cancel());
    _memoriesSoon?.cancel();
    unawaited(_draftChanges?.cancel());
    unawaited(_queueChanges?.cancel());
    unawaited(_btwChanges?.cancel());
    unawaited(_chapterChanges?.cancel());
    await _power?.shutdown();
    await _beacon?.dispose();
    if (_started) await _pipe.close();
  }

  /// Before an update or a quit (§3.2): waits until the companion has no
  /// runs left. With runs going, the companion asks the user to wait for
  /// them or cancel them. A companion that doesn't answer is killed.
  Future<void> drain() async {
    _quitting = true;
    _relaunch?.cancel();
    if (!_pipe.connected) return;
    final drained = _drained = Completer<void>();
    // The quit came from the tray or a broadcast; the companion needs the
    // foreground to ask.
    AllowSetForegroundWindow(_companionPid);
    try {
      final reply = await _pipe
          .request('drain')
          .timeout(const Duration(seconds: 2));
      if ((reply! as Map)['running'] == 0) {
        _drained = null;
        return;
      }
    } catch (error) {
      _drained = null;
      debugPrint('[gaia] companion did not answer drain ($error), killing it');
      await _killCompanion(_companionPid);
      return;
    }
    // The companion says `drained` once its runs have finished or been
    // cancelled; a disconnect ends the wait too.
    await drained.future;
  }

  /// Voyager's accent, which Gaia's theme follows. Set on every app build;
  /// a change goes on to a connected companion.
  set accent(int argb) {
    if (argb == _accent) return;
    _accent = argb;
    if (_pipe.connected) _pipe.notify('accent', {'argb': argb});
    if (_attached.isCompleted) unawaited(_attached.future.then(_syncBorder));
  }

  /// The composer's share of Voyager's settings (§9.5). Set whenever they
  /// change; a change goes on to a connected companion.
  set text(GaiaTextSettings settings) {
    if (settings.sameAs(_text)) return;
    _text = settings;
    if (_pipe.connected) _pipe.notify('text', settings.toJson());
  }

  /// Also the tray's and a second launch's way in. [pressed] is the hotkey
  /// itself, which closes a Gaia window already in front; those only open.
  void onHotkey(GaiaHotkey hotkey, {bool pressed = false}) {
    if (hotkey == GaiaHotkey.abort) {
      unawaited(_abort());
      return;
    }
    // Any other summon ends pick-up mode; the companion drops its pill
    // when the summon arrives.
    if (_pickingUp && hotkey != GaiaHotkey.pickUp) {
      unawaited(_armPickUp(false, tell: false));
    }
    // Now, while the app the user summoned Gaia from is still in front.
    final window = _foregroundWindow();
    if (window != null && window.pid != _companionPid) {
      final summon = {'returnTo': _returnTo(window)};
      // Ahead of the hotkey's own event, which launches a companion that
      // isn't up.
      if (_pipe.connected) {
        _send('summon', summon);
      } else {
        _pendingEvents.add(('summon', summon));
      }
      if (!_aborted) unawaited(_sendPointedControl());
    }
    switch (hotkey) {
      case GaiaHotkey.region || GaiaHotkey.screen:
        unawaited(_captureScreen(hotkey));
      case GaiaHotkey.selection || GaiaHotkey.pickUp:
        // Which reads the window itself.
        unawaited(_captureSelection(hotkey, window));
        return;
      case GaiaHotkey.split:
        // Like the capture hotkeys (§15.7): it would move another app's window.
        if (_aborted) {
          _sendOrLaunch('refused', {'reason': 'aborted'});
          break;
        }
        // Only cancels the crop, as any hotkey does, so nothing is to move.
        if (_cropping) {
          _sendOrLaunch('hotkey', {'key': hotkey.name});
          break;
        }
        // Here, while the window to move is still the one in front. In Gaia,
        // it's the one under Gaia.
        final half = _splitWindows(
          window == null
              ? 0
              : window.pid == _companionPid
              ? window.hwnd
              : _returnTo(window),
          below: window != null && window.pid == _companionPid,
          gaiaRight: _settings.splitGaiaRight,
        );
        _sendOrLaunch('split', {
          'left': half.left,
          'top': half.top,
          'width': half.width,
          'height': half.height,
        });
      case GaiaHotkey.small ||
          GaiaHotkey.large ||
          GaiaHotkey.window ||
          GaiaHotkey.fullScreen:
        _sendOrLaunch('hotkey', {
          'key': hotkey.name,
          'pressed': pressed,
          if (_osControl.sessionChat != null &&
              _osControl.sessionStopped == null)
            'controlling': true,
        });
      case GaiaHotkey.abort:
        break;
    }
    unawaited(_sendContext(window));
  }

  /// Where Gaia gives the foreground back to when it hides, for a summon
  /// from [window]. A floater closes as Gaia takes the focus, so for one,
  /// that's the app it was opened over.
  static int _returnTo(GaiaForegroundWindow window) =>
      window.pid == pid && FloaterWindow.instance.isBorrowed
      ? FloaterWindow.instance.previousForeground
      : window.hwnd;

  /// The summon's context (§15.4), after the summon itself, which never
  /// waits on UI Automation: the window, unless that's off or excluded,
  /// and its selection, for `$SELECTION` (§9.2). A summon from Gaia's own
  /// window keeps what the companion has. [uia] is a read already made.
  Future<void> _sendContext(
    GaiaForegroundWindow? window, {
    GaiaWindowUia? uia,
  }) async {
    // No window in front, as on a locked session, says nothing either.
    if (window == null || window.pid == _companionPid) return;
    bool excluded(GaiaForegroundWindow window, String? url) =>
        gaiaContextExcluded(
          _settings.contextExclusions,
          exe: window.exe,
          app: window.app,
          url: url,
        );
    if (excluded(window, null)) {
      return _sendOrLaunch('context', {'window': null, 'selection': null});
    }
    uia ??= await _readUia(window, selection: true);
    if (excluded(window, uia.url)) {
      return _sendOrLaunch('context', {'window': null, 'selection': null});
    }
    // Sent even with the setting off, for `/window` to attach by hand.
    _sendOrLaunch('context', {
      'window': GaiaContextPart(
        app: window.app,
        title: window.title,
        url: uia.url,
      ).toJson(),
      'attach': _settings.windowContext,
      'selection': uia.selection,
    });
  }

  /// Which [_sendPointedControl] is the latest: an older one still reading
  /// says nothing once a newer summon has come.
  var _pointedRead = 0;

  /// What `/this` would attach (§15.5), read on every summon and thrown away
  /// unless it's used: the control under the cursor, or why there isn't one.
  /// Goes by the window under the cursor, which may not be the one in front,
  /// so the exclusion list (§15.4) covers what's actually read. The summon
  /// never waits on it.
  Future<void> _sendPointedControl() async {
    final read = ++_pointedRead;
    void tell(Map<String, Object?> params) {
      if (read != _pointedRead || _aborted) {
        if (params['crop'] case final String crop) {
          File(crop).delete().ignore();
        }
        return;
      }
      if (_pipe.connected) {
        _pipe.notify('pointed', params);
      } else {
        _pendingEvents.add(('pointed', params));
      }
    }

    final target = _cursorTarget();
    if (target == null || target.window.pid == _companionPid) return tell({});
    final window = target.window;
    bool excluded(String? url) => gaiaContextExcluded(
      _settings.contextExclusions,
      exe: window.exe,
      app: window.app,
      url: url,
    );
    // Refused as the os_* tools refuse them (§15.6): Voyager's window with the
    // vault unlocked, and what can't be checked against the list.
    bool vaultOpen() => window.pid == pid && _vaultUnlocked();
    if (excluded(null)) return tell({'refused': 'excluded'});
    if (window.exe.isEmpty) return tell({'refused': 'unknown'});
    if (vaultOpen()) return tell({'refused': 'vault'});
    // Waking a page's tree and then the crop, which scans the whole window, can
    // each take a while: `/this` waits.
    tell({'reading': true});
    final control = await _readControl(target);
    if (control == null) return tell({});
    if (excluded(control.url)) return tell({'refused': 'excluded'});
    if (gaiaIsBrowser(window.exe) &&
        control.url == null &&
        _settings.contextExclusions.any((e) => e.contains('.'))) {
      return tell({'refused': 'unknown'});
    }
    if (control.sensitive) return tell({'refused': 'sensitive'});
    // Again: it may have been unlocked during the read.
    if (vaultOpen()) return tell({'refused': 'vault'});
    final dir = await _captureDirectory();
    final crop = await _captureControl(
      p.join(dir.path, 'control-${DateTime.now().microsecondsSinceEpoch}.bmp'),
      target,
      (
        left: control.left,
        top: control.top,
        width: control.width,
        height: control.height,
      ),
    );
    tell({
      'control': GaiaElementPart(
        controlType: control.type,
        name: control.name,
        value: control.value,
        app: window.app,
        left: control.left,
        top: control.top,
        width: control.width,
        height: control.height,
      ).toJson(),
      'crop': ?crop,
    });
    unawaited(_sweepCaptures(dir));
  }

  /// C and D (§15.1): the monitor under the cursor, captured here and now,
  /// while whatever the user wanted in the shot is still on screen; the
  /// companion crops (C) or attaches (D) it. Aborted, nothing is captured
  /// (§15.7). The vault needs no check: while it's unlocked, Voyager's window
  /// keeps itself out of captures (secure_window.dart, §15.6).
  Future<void> _captureScreen(GaiaHotkey hotkey) async {
    if (_aborted) return _sendOrLaunch('refused', {'reason': 'aborted'});
    final dir = await _captureDirectory();
    final capture = await _captureScreenTo(
      p.join(dir.path, 'capture-${DateTime.now().microsecondsSinceEpoch}.bmp'),
    );
    if (capture == null) {
      debugPrint('[gaia] the screen could not be captured');
      return;
    }
    _sendOrLaunch('capture', {
      'kind': hotkey.name,
      'path': capture.path,
      'left': capture.left,
      'top': capture.top,
      'width': capture.width,
      'height': capture.height,
    });
    unawaited(_sweepCaptures(dir));
  }

  /// Pick-up mode is armed (§15.3): the next F takes the selection, and
  /// Esc cancels.
  var _pickingUp = false;
  static final _escape = HotKey(
    key: PhysicalKeyboardKey.escape,
    // Never null: the Windows plugin reads the list unchecked and aborts.
    modifiers: [],
    scope: HotKeyScope.system,
  );

  /// E (§15.2): the selection in the app the user is in, read through UI
  /// Automation, or else copied, for the companion to quote. F (§15.3)
  /// arms that for later, so the user can go and select something first.
  Future<void> _captureSelection(
    GaiaHotkey hotkey,
    GaiaForegroundWindow? window,
  ) async {
    if (_aborted) return _sendOrLaunch('refused', {'reason': 'aborted'});
    if (hotkey == GaiaHotkey.selection) {
      // Over Gaia, what's selected in its chat is the companion's to attach.
      if (window != null && window.pid == _companionPid) {
        return _send('quote', {});
      }
      // Pressed again while the last press is still reading the selection.
      if (_selecting) return;
      _selecting = true;
      try {
        return await _readSelection(window);
      } finally {
        _selecting = false;
      }
    }
    if (hotkey == GaiaHotkey.pickUp) {
      final arming = !_pickingUp;
      // Disarmed, the selection that follows takes the pill down.
      await _armPickUp(arming, tell: arming);
      if (arming) return;
    }
    await _readSelection(window);
  }

  /// E's read is in progress.
  var _selecting = false;

  Future<void> _readSelection(GaiaForegroundWindow? window) async {
    // Nothing to read in Gaia itself, or in an app on the exclusion list
    // (§15.4), which the user said is never read.
    bool excluded(String? url) => gaiaContextExcluded(
      _settings.contextExclusions,
      exe: window!.exe,
      app: window.app,
      url: url,
    );
    final ours =
        window == null || window.pid == _companionPid || excluded(null);
    final uia = ours
        ? (url: null, selection: null)
        : await _readUia(window, selection: true);
    final text = ours || excluded(uia.url)
        ? null
        : uia.selection ?? await _copySelection(window);
    _sendOrLaunch('selection', {
      'text': text,
      'source': ours ? null : gaiaSelectionSource(window),
    });
    // Which says nothing for Gaia itself, and clears it for an excluded app.
    await _sendContext(window, uia: uia);
  }

  /// Arms or disarms pick-up mode: the companion shows or drops its
  /// "selecting" indicator, unless [tell] is off, and Esc is Gaia's while
  /// it's armed.
  Future<void> _armPickUp(bool armed, {bool tell = true}) async {
    if (armed == _pickingUp) return;
    _pickingUp = armed;
    if (_ownsHotkeys) {
      try {
        if (armed) {
          await hotKeyManager.register(
            _escape,
            keyDownHandler: (_) => unawaited(_armPickUp(false)),
          );
        } else {
          await hotKeyManager.unregister(_escape);
        }
      } catch (error) {
        debugPrint(
          '[gaia] pick-up Esc not ${armed ? '' : 'un'}registered: '
          '$error',
        );
      }
    }
    if (tell) _sendOrLaunch('pickUp', {'armed': armed});
  }

  /// Captures the companion never took: one whose launch failed, or that
  /// it was killed before reading. A crop or attach reads its capture
  /// within seconds.
  static Future<void> _sweepCaptures(Directory dir) async {
    final cutoff = DateTime.now().subtract(const Duration(hours: 1));
    await for (final entity in dir.list()) {
      try {
        if (entity is File && (await entity.lastModified()).isBefore(cutoff)) {
          await entity.delete();
        }
      } on FileSystemException {
        // Being read, or gone already.
      }
    }
  }

  /// A task ticked or unticked on the Gaia page: through the store, one
  /// write at a time with the companion's, where it's attached. The
  /// companion takes it up with its next write, as a reply streams, or as it
  /// loads the chat.
  Future<void> toggleCheck(
    GaiaRepository repository,
    String messageId,
    int part,
    int task,
    bool flipped,
  ) async => _attached.isCompleted
      ? await (await _attached.future).toggleCheck(
          messageId,
          part,
          task,
          flipped,
        )
      : await gaiaToggleCheck(repository, messageId, part, task, flipped);

  /// A memory decided in the memory inbox on the Gaia page, or its
  /// dismissal undone: its cards in [chatId] say so ([gaiaSetMemoryCards]),
  /// through the store where it's attached, as [toggleCheck] goes.
  Future<void> setMemoryCards(
    GaiaRepository repository,
    String chatId,
    String memoryId,
    GaiaCardState state,
    String text, {
    bool updated = false,
  }) async => _attached.isCompleted
      ? await (await _attached.future).setMemoryCards(
          chatId,
          memoryId,
          state,
          text,
          updated: updated,
        )
      : await gaiaSetMemoryCards(
          repository,
          chatId,
          memoryId,
          state,
          text,
          updated: updated,
        );

  /// Opens [chatId] in the Gaia window: a notification clicked, or a chat
  /// picked on the Gaia page.
  /// With [btwId], at that side question.
  void openChat(String chatId, {String? btwId}) =>
      _sendOrLaunch('openChat', {'chatId': chatId, 'btwId': ?btwId});

  /// Opens the Gaia window's settings panel at [tab] (a `GaiaPanelTab`'s
  /// name): the desktop Gaia page's buttons (GAIA_SETTINGS_HLD.md §9).
  void openPanel(String tab) => _sendOrLaunch('openPanel', {'tab': tab});

  /// Has the companion read [key]'s usage again (§6.4), if it's up: with none,
  /// there's no usage to correct.
  void recheckUsage(String key) {
    if (_pipe.connected) _pipe.notify('recheckUsage', {'key': key});
  }

  /// Stops [chatId]'s run: the tray's or the Gaia page's Stop, or a session's
  /// own stop, which says [why] on the activity card (BUG-357).
  Future<void> stop(String chatId, {String? why}) async {
    if (!_pipe.connected) return;
    // Its callers (the tray, Gaia's run list) don't wait on it: a companion
    // that exits mid-request, or never answers, ends here.
    try {
      await _pipe
          .request('stop', {'chatId': chatId, 'why': ?why})
          .timeout(const Duration(seconds: 2));
    } catch (error) {
      debugPrint('[gaia] companion did not confirm stop ($error)');
    }
  }

  void _sendOrLaunch(String event, Map<String, Object?> params) {
    if (!_pipe.connected) {
      _pendingEvents.add((event, params));
      _relaunch?.cancel();
      _backoff = _minBackoff;
      unawaited(_launch());
      return;
    }
    _send(event, params);
  }

  void _send(String event, Map<String, Object?> params) {
    // The hotkey or click gave this process the right to set the foreground;
    // the companion needs it to bring its window up.
    AllowSetForegroundWindow(_companionPid);
    _pipe.notify(event, params);
  }

  Future<void> _launch() async {
    if (_quitting) return;
    _companionPid = await _pipe.startCompanion();
    if (_companionPid == 0) {
      debugPrint('[gaia] companion failed to launch');
      _scheduleRelaunch();
    }
  }

  void _scheduleRelaunch() {
    if (_quitting) return;
    _relaunch?.cancel();
    _relaunch = Timer(_backoff, () => unawaited(_launch()));
    _backoff = _backoff * 2 > _maxBackoff ? _maxBackoff : _backoff * 2;
  }

  void _onConnected() {
    _backoff = _minBackoff;
    _relaunch?.cancel();
  }

  /// Also a companion that exited before it connected.
  void _onDisconnected() {
    _osControl.stop('Gaia went away.');
    _osControl.endTurn();
    _cropping = false;
    _watchStatus(false);
    runs.value = const [];
    usage.value = const {};
    // Its runs died with it: the phone stops showing them and their leases
    // go. Quitting, the beacon has already said it's offline.
    if (!_quitting) _beacon?.setRuns(const []);
    _drained?.complete();
    _drained = null;
    unawaited(_endStreaming());
    _scheduleRelaunch();
  }

  /// Messages the gone companion was streaming, marked as how it went.
  Future<void> _endStreaming() async {
    final status = _lostRunStatus;
    _lostRunStatus = GaiaMessageStatus.interrupted;
    final store = await _attached.future;
    await store.endStreaming(status);
    _beacon?.endAllLive();
  }

  /// The kill switch (§15.7), for runs. Persisted first, so a restart comes
  /// back aborted. A companion that doesn't confirm within a second is
  /// killed with its whole tree and relaunched aborted.
  Future<void> _abort() async {
    _aborted = true;
    // Synthetic input first: mid-sequence, with key-ups for anything held.
    _osControl.stop('Gaia is aborted.');
    _osControl.endTurn();
    _beacon?.setAborted(true);
    // And drain mode, everywhere (§13).
    if (_attached.isCompleted) {
      unawaited(_attached.future.then((store) => store.stopDraining()));
    }
    // And screen access, once there's a store if there isn't yet: Re-arm leaves
    // it off (§15.7).
    unawaited(_revokeGrants());
    // Capture stops too (§15.7).
    unawaited(_armPickUp(false));
    try {
      await (await _abortFlag()).writeAsString(
        DateTime.now().toIso8601String(),
      );
    } catch (error) {
      debugPrint('[gaia] abort flag not saved: $error');
    }
    if (!_pipe.connected) return;
    try {
      await _pipe.request('abort').timeout(const Duration(seconds: 1));
    } catch (error) {
      debugPrint('[gaia] companion did not confirm abort ($error), killing it');
      _lostRunStatus = GaiaMessageStatus.aborted;
      await _killCompanion(_companionPid);
    }
  }

  Future<void> _revokeGrants() async {
    final store = await _attached.future;
    _revokingGrants++;
    try {
      await store.revokeGrants();
    } finally {
      // The last revoke to end catches the border up, even one that failed.
      if (--_revokingGrants == 0) await _syncBorder(store);
    }
  }

  /// One chat's grants are saved at a time: the border waits for the last,
  /// rather than rebuilding for each count on the way down. A count, as Abort
  /// and the border's button may revoke at once.
  var _revokingGrants = 0;

  /// The border's button (§15.6): both grants off on every chat here, as Abort
  /// takes them, but agents keep running and Gaia isn't aborted.
  Future<void> _revokeFromBorder() async {
    _revoking = true;
    _osControl.stop('The user revoked screen access.');
    _osControl.endTurn();
    try {
      await _revokeGrants();
    } finally {
      _revoking = false;
    }
  }

  /// The border's button was pressed and the grants aren't all off yet: the
  /// writes queue, and nothing gets through meanwhile.
  var _revoking = false;

  var _borderSynced = false;
  String? _borderLabel;
  int? _borderAccent;

  /// Chats whose running turn has planned an `os_*` action: the border
  /// shows for them, and for an Auto session, until the turn ends.
  final _screenTurns = <String>{};

  /// The chats the border last showed for, and those of them the user
  /// stopped with Esc or a switch of window, for what its last word says.
  var _borderChats = <String>{};
  final _stoppedTurns = <String>{};

  /// Shares [messages]' images with [chatId]; on failure they just stay
  /// where they were.
  Future<void> _shareImages(String chatId, List<GaiaMessage> messages) async {
    try {
      await _media?.share(chatId, {
        for (final message in messages)
          for (final image in message.parts.whereType<GaiaImagePart>())
            image.mediaId,
      });
    } catch (error) {
      debugPrint('[gaia] images of $chatId not shared: $error');
    }
  }

  /// The border shows while a chat here with *can control* on (§15.6) is
  /// using the screen: its turn has planned an action, or holds an Auto
  /// session. Nothing at rest. It names the chat, and a chat in Auto with its
  /// mode, and while a turn acts, how to stop it (GAIA_AUTONOMY_HLD.md §4).
  /// When the turn ends with the grant still on, it says so before it goes.
  Future<void> _syncBorder(GaiaChatStore store) async {
    final controlled = await store.controlledChats();
    if (_revokingGrants > 0) return;
    final session = _osControl.sessionChat;
    final chats = [
      for (final chat in controlled)
        if (chat.id == session || _screenTurns.contains(chat.id)) chat,
    ];
    final auto = chats.any((chat) => chat.auto);
    final named = switch (chats) {
      [] => null,
      [(:final title, auto: _, id: _)] when title.isNotEmpty => title,
      [_] => '',
      _ => '${chats.length} chats',
    };
    final acting = switch (_osControl.sessionChat) {
      null => '',
      _ when _osControl.sessionWaiting != null =>
        ' · Gaia is waiting to use ${_osControl.sessionWaiting}',
      _ when _osControl.sessionPaused => ' · Paused',
      _ => ' · Esc to stop',
    };
    // A routine run waiting on the user lights it in its own colour
    // (GAIA_ROUTINES_HLD.md §9.3).
    final edge = _routineEdge;
    final accent = edge == null ? _accent : kGaiaHandoffColor;
    var label =
        edge ??
        switch (named) {
          null => null,
          _ when auto =>
            ['Gaia · Auto', if (named.isNotEmpty) named].join(' · ') + acting,
          '' => 'Gaia is in control',
          _ => 'Gaia is in control: $named',
        };
    // Done with the screen, the grant still on: a last word, then it fades.
    // A grant taken away just takes the border.
    final ended = [
      for (final chat in controlled)
        if (label == null && _borderChats.contains(chat.id)) chat,
    ];
    final stopped =
        ended.isNotEmpty && ended.every((c) => _stoppedTurns.contains(c.id));
    _borderChats = {for (final chat in chats) chat.id};
    _stoppedTurns.retainAll(_borderChats);
    if (ended.isNotEmpty) {
      label = [
        stopped ? 'Stopped' : "Gaia's done",
        ...switch (ended) {
          [(:final title, auto: _, id: _)] when title.isNotEmpty => [title],
          [_] => const <String>[],
          _ => ['${ended.length} chats'],
        },
      ].join(' · ');
      _borderSynced = true;
      _borderLabel = null;
      _borderAccent = accent;
      unawaited(
        Future.sync(() => _showBorder(label, accent, true)).catchError((
          Object error,
        ) {
          debugPrint('[gaia] border not shown: $error');
        }),
      );
      return;
    }
    // Showing repaints the notch (and rebuilds every window for a new accent),
    // and most changes don't touch it.
    if (_borderSynced &&
        label == _borderLabel &&
        (label == null || accent == _borderAccent)) {
      return;
    }
    _borderSynced = true;
    _borderLabel = label;
    _borderAccent = accent;
    // Not waited for: a chat's save doesn't hang on a window.
    unawaited(
      Future.sync(() => _showBorder(label, accent, false)).catchError((
        Object error,
      ) {
        debugPrint('[gaia] border not shown: $error');
      }),
    );
  }

  /// The border's label while a routine run waits on the user
  /// (GAIA_ROUTINES_HLD.md §9.3); null otherwise.
  String? _routineEdge;

  /// The Resume hotkey's combo while a routine run holds it: only while a
  /// run is paused or waiting on the user (GAIA_ROUTINES_HLD.md §11.2).
  String? _resumeHeld;

  Future<void> _holdResumeHotkey(bool hold) async {
    if (!_ownsHotkeys) return;
    final combo = hold
        ? gaiaComboFor(GaiaKeybind.resume, _settings.keybinds)
        : null;
    if (combo == _resumeHeld) return;
    if (_resumeHeld case final held?) {
      _resumeHeld = null;
      if (parseGaiaCombo(held) case final old?) {
        await hotKeyManager.unregister(old.hotKey);
      }
    }
    final parsed = combo == null ? null : parseGaiaCombo(combo);
    if (parsed == null || !parsed.hasModifier) return;
    try {
      await hotKeyManager.register(
        parsed.hotKey,
        keyDownHandler: onPressOnly((_) => _send('routineResume', {})),
      );
      _resumeHeld = combo;
    } catch (error) {
      debugPrint('[gaia] resume hotkey $combo not registered: $error');
    }
  }

  /// Each browser window's tabs, for a routine's launch card
  /// (GAIA_ROUTINES_HLD.md §7.2), leaving out excluded apps and sites.
  Future<List<Map<String, String>>> _browserTabs() async {
    final exclusions = _settings.contextExclusions;
    return [
      for (final listed in gaiaListWindows())
        if (gaiaIsBrowser(listed.window.exe) &&
            !gaiaContextExcluded(
              exclusions,
              exe: listed.window.exe,
              app: listed.window.app,
            ))
          for (final tab in await gaiaReadBrowserTabs(listed.window.hwnd))
            if (!gaiaContextExcluded(
              exclusions,
              exe: listed.window.exe,
              app: listed.window.app,
              url: tab.url,
            ))
              {'title': tab.title, 'url': tab.url},
    ];
  }

  /// The settings panel's Memories tab asks again on the `memories` event,
  /// sent once for a burst of writes, as `changed` is.
  void _memoriesChanged() {
    _memoriesSoon ??= Timer(_changedDelay, () {
      _memoriesSoon = null;
      if (_pipe.connected) _pipe.notify('memories');
    });
  }

  /// The lifetime token count, for the companion; null until read.
  List<Object?>? get _tokenTotals => switch (_tokens?.totals.value) {
    final rows? => [for (final row in rows) row.toJson()],
    null => null,
  };

  /// The lifetime stats, for the companion; null until read.
  Map<String, Object?>? get _statsJson => _stats?.stats.value?.toJson();

  void _onEvent(String event, Map<String, Object?> params) {
    switch (event) {
      case 'runs':
        runs.value = [
          for (final run in params['runs']! as List)
            if (run case {
              'chatId': final String chatId,
              'title': final String title,
            })
              (chatId: chatId, title: title),
        ];
        _beacon?.setRuns(runs.value);
        // A turn done with the screen takes the border with it.
        final ended = _screenTurns.where((id) => !_running(id)).toList();
        _screenTurns.removeAll(ended);
        if (ended.isNotEmpty) unawaited(_attached.future.then(_syncBorder));
        // A session lasts as long as its turn (GAIA_AUTONOMY_HLD.md §5.1).
        if (_osControl.sessionChat case final chatId? when !_running(chatId)) {
          _osControl.endTurn(chatId);
        }
      case 'usage':
        usage.value = {
          for (final MapEntry(:key, :value) in params.entries)
            key: GaiaAccountUsage.fromJson((value! as Map).cast()),
        };
      case 'tokensUsed':
        unawaited(
          _tokens?.add((
            account: params['account']! as String,
            source: params['source']! as String,
            chatId: null,
          ), gaiaTokensFromJson(params['models'])),
        );
      case 'statsSeen':
        unawaited(_stats?.add(params));
      case 'localRun':
        _beacon?.onLocalRun(params['chatId']! as String);
      case 'runDone':
        _toast?.call(
          params['chatId']! as String,
          params['title']! as String,
          params['body']! as String,
          btwId: params['btwId'] as String?,
        );
      case 'toasted':
        final body = params['body']! as String;
        NotificationHistory.instance.record(
          params['title']! as String,
          origin: 'Gaia',
          detail: body.isEmpty ? null : body,
        );
      case 'drained':
        _drained?.complete();
        _drained = null;
      case 'pickUpCancelled':
        unawaited(_armPickUp(false, tell: false));
      case 'cropping':
        _cropping = params['active'] == true;
    }
  }

  /// [chatId]'s draft and images taken off with it, once it's deleted.
  /// Gives back when its images were, for a restore; null if they weren't.
  Future<DateTime?> _chatDeleted(GaiaChatStore store, String chatId) async {
    await store.deleteDraft(chatId);
    // Deleted either way: its images just don't follow it if this fails.
    try {
      await _media?.keepDraft(chatId, const {});
      return await _media?.removeChat(chatId);
    } catch (error) {
      debugPrint('[gaia] images of $chatId not taken off: $error');
      return null;
    }
  }

  Future<Object?> _onRequest(String method, Map<String, Object?> params) async {
    final store = await _attached.future;
    switch (method) {
      case 'hello':
        // A companion that crashed or was killed mid-run left these behind.
        await _endStreaming();
        final pending = [..._pendingEvents];
        _pendingEvents.clear();
        if (pending.isNotEmpty) {
          // After the reply goes out.
          Timer.run(() {
            for (final (event, params) in pending) {
              _send(event, params);
            }
          });
        }
        return {
          'aborted': _aborted,
          'accent': _accent,
          'deviceId': store.deviceId,
          'settings': _settings.toJson(),
          'inbox': _inbox ??= await store.inboxCount(),
          'text': _text.toJson(),
          'tokens': _tokenTotals,
          'stats': _statsJson,
        };
      case 'chats':
        return [for (final chat in await store.chats()) chat.toJson()];
      case 'restorableChats':
        return await store.restorableChatIds();
      case 'putChat':
        await store.createChat(GaiaChat.fromJson(_map(params['chat'])));
        await _syncBorder(store);
        return null;
      case 'forkChat':
        final chat = GaiaChat.fromJson(_map(params['chat']));
        final messages = [
          for (final message in params['messages']! as List)
            GaiaMessage.fromJson(_map(message)),
        ];
        await store.forkChat(chat, messages);
        await _syncBorder(store);
        // Forked either way: its images just stay the source chat's if this
        // fails.
        await _shareImages(chat.id, messages);
        return null;
      case 'rewindChat':
        final fork = GaiaChat.fromJson(_map(params['fork']));
        final copies = [
          for (final message in params['copies']! as List)
            GaiaMessage.fromJson(_map(message)),
        ];
        await store.rewindChat(
          params['chatId']! as String,
          fork: fork,
          copies: copies,
          dropped: [
            for (final message in params['dropped']! as List)
              GaiaMessage.fromJson(_map(message)),
          ],
          record: GaiaForkRecord.fromJson(params['record']),
          rewind: gaiaRewindsFromJson([params['rewind']]).single,
        );
        await _syncBorder(store);
        // Rewound either way: its images just stay the chat's if this fails.
        await _shareImages(fork.id, copies);
        return null;
      case 'moveLate':
        final copy = GaiaMessage.fromJson(_map(params['copy']));
        await store.moveLate(GaiaMessage.fromJson(_map(params['late'])), copy);
        await _shareImages(copy.chatId, [copy]);
        return null;
      case 'dropFork':
        await store.dropFork(params['chatId']! as String);
        return null;
      case 'setSession':
        await store.setSession(
          params['chatId']! as String,
          params['sessionId'] as String?,
          params['lastSeq']! as int,
          adapter: params['adapter'] as String? ?? kGaiaClaudeCodeAdapter,
          account: params['account'] as String? ?? kGaiaDefaultAccountId,
          project: params['project'] as String?,
          folder: params['folder'] as String?,
          recalled: [...?(params['recalled'] as List?)?.cast<String>()],
          pinned: (params['pinned'] as List?)?.cast<String>(),
        );
        return null;
      case 'setSummary':
        await store.setSummary(
          params['chatId']! as String,
          params['summary']! as String,
          params['seq']! as int,
        );
        return null;
      case 'setCurrentAccount':
        await store.setCurrentAccount(
          params['adapter']! as String,
          params['account']! as String,
        );
        return null;
      case 'setTier':
        if (gaiaTierFromName(params['tier']) case final tier?) {
          await store.setTier(params['chatId']! as String, tier);
        }
        return null;
      case 'setTitle':
        await store.setTitle(
          params['chatId']! as String,
          params['title']! as String,
          params['from']! as String,
        );
        return null;
      case 'setPinned':
        await store.setPinned(
          params['chatId']! as String,
          params['pinned']! as bool,
          order: (params['order'] as num?)?.toDouble(),
        );
        return null;
      case 'setArchived':
        await store.setArchived(
          params['chatId']! as String,
          params['archived']! as bool,
        );
        return null;
      case 'setTemporary':
        final chatId = params['chatId']! as String;
        final temporary = params['temporary']! as bool;
        await store.setTemporary(chatId, temporary);
        // Its suggestions waiting in the inbox are thrown out with it, and
        // its toast's Undo brings them back (GAIA_TEMP_HLD.md §3.1, §6).
        final memories = _memories;
        if (memories != null && temporary) {
          return {'thrown': await memories.throwOut(chatId)};
        }
        for (final id
            in (params['restore'] as List? ?? const []).cast<String>()) {
          await memories?.restore(id);
        }
        return {'thrown': const <String>[]};
      case 'reorderChat':
        await store.reorderChat(
          params['chatId']! as String,
          (params['order']! as num).toDouble(),
        );
        return null;
      case 'reorderProject':
        await store.reorderProject(
          params['projectId']! as String,
          (params['order']! as num).toDouble(),
        );
        return null;
      case 'projects':
        return [for (final project in await store.projects()) project.toJson()];
      case 'putProject':
        await store.createProject(
          GaiaProject.fromJson(_map(params['project'])),
        );
        return null;
      case 'routines':
        return [for (final routine in await store.routines()) routine.toJson()];
      case 'putRoutine':
        await store.putRoutine(GaiaRoutine.fromJson(_map(params['routine'])));
        return null;
      case 'runs':
        return [for (final run in await store.runs()) run.toJson()];
      case 'putRun':
        await store.putRun(GaiaRoutineRun.fromJson(_map(params['run'])));
        return null;
      case 'jobTracker':
        // What a routine files under and checks duplicates against
        // (GAIA_ROUTINES_HLD.md §7.3, §13.2).
        final jobs = _executorOrThrow().jobs;
        final (stages, seasons, applications) = await (
          jobs.listStages(),
          jobs.listSeasons(),
          jobs.listApplications(),
        ).wait;
        return {
          'stages': [
            for (final stage in [
              ...stages,
            ]..sort((a, b) => a.sortOrder.compareTo(b.sortOrder)))
              stage.name,
          ],
          'seasons': [
            for (final season in [
              ...seasons,
            ]..sort((a, b) => a.sortOrder.compareTo(b.sortOrder)))
              if (!season.isArchived) {'id': season.id, 'name': season.name},
          ],
          'urls': [
            for (final application in applications)
              if (application.applicationUrl case final url?
                  when url.trim().isNotEmpty)
                url,
          ],
        };
      case 'runMessage':
        // A routine run's message in its launch chat: a tracker entry's
        // card added, or its summary (GAIA_ROUTINES_HLD.md §12, §13.1).
        final run = GaiaRoutineRun.fromJson(_map(params['run']));
        final summary = params['summary'] as Map?;
        final written = await store.putRunMessage(
          chatId: run.chatId!,
          id: gaiaRunMessageId(run.id),
          fallback: params['fallback']! as String,
          card: params['card'] == null
              ? null
              : GaiaCardPart.fromJson(_map(params['card'])),
          text: summary == null
              ? null
              : (added) => gaiaRunSummary(
                  routine: GaiaRoutine.fromJson(_map(summary['routine'])),
                  run: run,
                  questions: (summary['questions']! as List).cast<String>(),
                  added: added,
                  narrative: summary['narrative'] as String?,
                ),
        );
        if (written != null) _beacon?.onMessage(written);
        return written?.toJson();
      case 'routineJob':
        // A routine's submitted application, written with no card
        // (GAIA_ROUTINES_HLD.md §13.1). Checked here whatever the companion
        // did about Abort.
        if (_aborted) throw GaiaPipeException('Gaia is aborted.');
        try {
          return await _executorOrThrow().addJob(_map(params['fields']));
        } on GaiaReadException catch (error) {
          throw GaiaPipeException(error.message);
        }
      case 'renameProject':
        await store.renameProject(
          params['projectId']! as String,
          params['name']! as String,
        );
        return null;
      case 'setProject':
        await store.setProject(
          params['chatId']! as String,
          params['projectId'] as String?,
          order: (params['order'] as num?)?.toDouble(),
        );
        return null;
      case 'setProjectFolder':
        await store.setProjectFolder(
          params['projectId']! as String,
          params['path'] as String?,
        );
        return null;
      case 'deleteProject':
        final deleted = await store.deleteProject(
          params['projectId']! as String,
          withChats: params['withChats'] == true,
        );
        for (final chat in deleted) {
          _osControl.stop('The chat was deleted.', chatId: chat.id);
          _osControl.endTurn(chat.id);
        }
        if (deleted.isNotEmpty) await _syncBorder(store);
        for (final chat in deleted) {
          await _chatDeleted(store, chat.id);
        }
        return null;
      case 'deleteChat':
        final chatId = params['chatId']! as String;
        _osControl.stop('The chat was deleted.', chatId: chatId);
        _osControl.endTurn(chatId);
        await store.deleteChat(chatId);
        await _syncBorder(store);
        final at = await _chatDeleted(store, chatId);
        return {'mediaDeletedAt': at?.toIso8601String()};
      case 'deleteChats':
        final chatIds = (params['chatIds']! as List).cast<String>();
        for (final chatId in chatIds) {
          _osControl.stop('The chat was deleted.', chatId: chatId);
          _osControl.endTurn(chatId);
        }
        final deleted = await store.deleteChats(chatIds);
        if (deleted.isNotEmpty) await _syncBorder(store);
        return {
          for (final chatId in deleted)
            chatId: (await _chatDeleted(store, chatId))?.toIso8601String(),
        };
      case 'takeBack':
        final chat = params['chat'] == true;
        final messages = [
          for (final message in params['messages']! as List)
            GaiaMessage.fromJson(_map(message)),
        ];
        await store.takeBack(messages, chat: chat);
        if (chat) {
          final chatId = messages.first.chatId;
          await _syncBorder(store);
          await store.deleteDraft(chatId);
        }
        return null;
      case 'restoreChat':
        final chatId = params['chatId']! as String;
        await store.restoreChat(chatId);
        await _syncBorder(store);
        if (params['mediaDeletedAt'] case final String at) {
          await _media?.restoreChat(chatId, DateTime.parse(at));
        }
        if (await store.restoreDraft(chatId) case final draft?) {
          await _media?.keepDraft(chatId, {
            for (final image in draft.images) image.mediaId,
          });
        }
        return null;
      case 'putSettings':
        await store.putSettings(_map(params['changes']));
        return null;
      case 'voyagerHotkeys':
        return _voyagerHotkeys?.call() ?? const <String, String>{};
      case 'setLastTier':
        if (gaiaTierFromName(params['tier']) case final tier?) {
          await store.setLastTier(tier);
        }
        return null;
      case 'messages':
        return [
          for (final message in await store.messages(
            params['chatId']! as String,
          ))
            message.toJson(),
        ];
      case 'searchMessages':
        return [
          for (final hit in await store.searchMessages(
            params['query']! as String,
          ))
            hit.toJson(),
        ];
      case 'putMessage':
        final written = await store.putMessage(
          GaiaMessage.fromJson(_map(params['message'])),
        );
        // A reply another device watches streams to it (§8.1).
        if (written != null) _beacon?.onMessage(written);
        // The ticks as stored, which may be the Gaia page's.
        return written == null
            ? null
            : gaiaChecksToJson(gaiaChecksOf(written.parts));
      case 'toggleCheck':
        final written = await store.toggleCheck(
          params['messageId']! as String,
          params['part']! as int,
          params['task']! as int,
          params['flipped']! as bool,
        );
        return written == null
            ? null
            : gaiaChecksToJson(gaiaChecksOf(written.parts));
      case 'setChapter':
        await store.setChapter(
          params['messageId']! as String,
          params['chapter'] as String?,
          from: params['from'] as String?,
        );
        return null;
      case 'attachImage':
        final media = _media;
        if (media == null) throw GaiaPipeException('no media store');
        final image = await media.attach(
          params['chatId']! as String,
          params['path']! as String,
          mediaId: params['mediaId'] as String?,
        );
        return {
          'mediaId': image.mediaId,
          'referenceId': image.referenceId,
          'path': image.path,
          'mimeType': image.mimeType,
          'width': image.width,
          'height': image.height,
        };
      case 'drafts':
        return [for (final draft in await store.drafts()) draft.toJson()];
      case 'putDraft':
        final draft = GaiaDraft.fromJson(_map(params['draft']));
        await store.putDraft(draft);
        await _media?.keepDraft(draft.id, {
          for (final image in draft.images) image.mediaId,
        });
        return null;
      case 'ingestImage':
        final media = _media;
        if (media == null) throw GaiaPipeException('no media store');
        return media.ingest(params['path']! as String);
      case 'detachImage':
        await _media?.detach(params['referenceId']! as String);
        return null;
      case 'mediaFile':
        return _media?.file(params['mediaId']! as String);
      case 'draftImageFile':
        return _media?.fileWhenHere(params['mediaId']! as String);
      case 'voyagerRead':
        final reads = _reads;
        if (reads == null) throw GaiaPipeException('Voyager data is not ready');
        try {
          return await reads.read(
            params['tool']! as String,
            _map(params['arguments']),
          );
        } on GaiaReadException catch (error) {
          // The pipe would carry it as `GaiaReadException: …`.
          throw GaiaPipeException(error.message);
        }
      case 'voyagerWrite':
        // Checked here as a commit is, whatever the companion did about
        // Abort (§15.7).
        if (_aborted) throw GaiaPipeException('Gaia is aborted.');
        try {
          return await _executorOrThrow().addReminder(
            _map(params['arguments']),
          );
        } on GaiaReadException catch (error) {
          throw GaiaPipeException(error.message);
        }
      case 'setSeeScreen':
        final on = params['on']! as bool;
        if (on && _aborted) throw GaiaPipeException('Gaia is aborted.');
        final chatId = params['chatId']! as String;
        // Off drops Auto, so its running session ends as setAuto's does.
        if (!on && _osControl.sessionChat == chatId) {
          _osControl.stop(
            'The user turned off "can see screen".',
            chatId: chatId,
          );
          _osControl.endTurn(chatId);
        }
        await store.setSeeScreen(chatId, on);
        // Off takes Auto with it, which the notch names.
        await _syncBorder(store);
        return null;
      case 'osRead':
        return _osRead(
          store,
          params['chatId']! as String,
          params['tool']! as String,
          _map(params['arguments']),
        );
      case 'setCanControl':
        final chatId = params['chatId']! as String;
        final on = params['on']! as bool;
        if (on && _aborted) throw GaiaPipeException('Gaia is aborted.');
        if (!on) {
          _osControl.stop('The user turned off "can control".', chatId: chatId);
          _osControl.endTurn(chatId);
        }
        await store.setCanControl(chatId, on);
        await _syncBorder(store);
        return null;
      case 'autoConsented':
        return (await _autoConsent()).exists();
      case 'setAuto':
        final chatId = params['chatId']! as String;
        final on = params['on']! as bool;
        if (on) {
          if (_aborted) throw GaiaPipeException('Gaia is aborted.');
          final consent = await _autoConsent();
          if (params['consented'] == true) {
            await consent.writeAsString(DateTime.now().toIso8601String());
          } else if (!await consent.exists()) {
            throw GaiaPipeException('Auto needs its notice confirmed first.');
          }
        } else {
          // Back to Ask, the turn's next action waits on a card.
          _osControl.stop(
            'The user switched this chat to Ask.',
            chatId: chatId,
          );
          _osControl.endTurn(chatId);
        }
        await store.setAuto(chatId, on);
        await _syncBorder(store);
        return null;
      case 'isAuto':
        // Read at each CLI prompt (GAIA_AUTONOMY_HLD.md §5.7), so taking it
        // back mid-turn applies to the next one.
        return !_aborted &&
            !_revoking &&
            await store.isAuto(params['chatId']! as String);
      case 'osPlan':
        final chatId = params['chatId']! as String;
        await _checkControl(store, chatId);
        final auto = await _auto(store, chatId);
        final tool = params['tool']! as String;
        if (_running(chatId) && _screenTurns.add(chatId)) {
          unawaited(_syncBorder(store));
        }
        try {
          _osControl.session(
            chatId,
            auto: auto,
            onUserStop: () => _userStopped(store, chatId),
            // These find their own window, or need none (GAIA_AUTONOMY_HLD.md
            // §8).
            needsWindow: !gaiaWindowlessControls.contains(tool),
          );
          return await _osControl.plan(
            chatId,
            params['cardId']! as String,
            tool,
            _map(params['arguments']),
          );
        } on GaiaReadException catch (error) {
          throw GaiaPipeException(error.message);
        }
      case 'osRun':
        final chatId = params['chatId']! as String;
        try {
          return await _osControl.run(
            params['cardId']! as String,
            once: params['once'] == true,
            check: () => _checkControl(store, chatId).catchError(
              (Object error) =>
                  throw GaiaReadException((error as GaiaPipeException).message),
              test: (error) => error is GaiaPipeException,
            ),
          );
        } on GaiaReadException catch (error) {
          throw GaiaPipeException(error.message);
        }
      case 'osDrop':
        _osControl.drop(params['cardId']! as String);
        return null;
      case 'osResume':
        _osControl.resume(params['chatId'] as String?);
        return null;
      case 'osHold':
        _osControl.hold(params['chatId']! as String, params['on'] == true);
        return null;
      case 'routineSignals':
        // An attended routine run waiting on the user, and the Resume
        // hotkey's hold (GAIA_ROUTINES_HLD.md §9.3, §11.2).
        _routineEdge = params['edge'] as String?;
        if (_attached.isCompleted) {
          unawaited(_attached.future.then(_syncBorder));
        }
        await _holdResumeHotkey(params['hotkey'] == true);
        return null;
      case 'browserTabs':
        return await _browserTabs();
      case 'osStop':
        _osControl.stop(
          'The user stopped the reply.',
          chatId: params['chatId']! as String,
          latch: true,
        );
        return null;
      case 'curatorContext':
        final context = await _memoriesOrThrow().curatorContext(
          params['text']! as String,
        );
        return {
          'kept': context.kept,
          'ids': context.ids,
          'topics': gaiaTopicLinesToJson(context.topics),
        };
      case 'memoryNear':
        // What the save check compares a new memory with (§27.3).
        return [
          for (final memory in await _memoriesOrThrow().near(
            params['text']! as String,
            byUser: params['byUser'] == true,
          ))
            {'id': memory.id, 'text': memory.text},
        ];
      case 'memoryTopics':
        return gaiaTopicLinesToJson(await _memoriesOrThrow().topicLines());
      case 'pendingTopics':
        return [
          for (final offer in await _memoriesOrThrow().pendingTopics([
            for (final offer in params['also'] as List? ?? const [])
              ?gaiaSuggestedTopicFromJson(offer),
          ]))
            gaiaSuggestedTopicToJson(offer),
        ];
      case 'memoryFiling':
        final filing = await _memoriesOrThrow().filing(
          params['memoryId']! as String,
        );
        return filing == null ? null : gaiaMemoryFilingToJson(filing);
      case 'placedMemory':
        // Filed by the utility model (GAIA_MEMORY_TOPICS_HLD.md §5).
        final filing = await _memoriesOrThrow().place(
          params['memoryId']! as String,
          gaiaPlacementFromJson(params['placement']),
          proposal: params['proposal'] == true,
        );
        return filing == null ? null : gaiaMemoryFilingToJson(filing);
      case 'memoryPrompt':
        final prompt = await _memories?.sessionPrompt();
        return {'text': prompt?.text ?? '', 'pinned': prompt?.pinned ?? []};
      case 'memoryRecall':
        return gaiaRecallToJson(
          await _memoriesOrThrow().recall(
            params['chatId']! as String,
            params['text']! as String,
            message: params['message'] as String? ?? '',
            recalled: [...?(params['recalled'] as List?)?.cast<String>()],
            pinned: (params['pinned'] as List?)?.cast<String>(),
            projectId: params['projectId'] as String?,
          ),
        );
      case 'memoryTool':
        try {
          return await _memoriesOrThrow().tool(
            params['chatId']! as String,
            params['tool']! as String,
            _map(params['arguments']),
          );
        } on GaiaReadException catch (error) {
          throw GaiaPipeException(error.message);
        }
      case 'proposeMemory':
        try {
          final proposed = await _memoriesOrThrow().propose(
            params['chatId']! as String,
            _map(params['arguments']),
            sameId: params['same'] as String?,
            replacesId: params['replaces'] as String?,
          );
          return {
            'text': proposed.text,
            if (proposed.memory case final memory?) ...{
              'memoryId': memory.id,
              'memoryText': memory.text,
              'project': proposed.project,
              if (proposed.place) 'place': true,
              'was': ?proposed.was,
            },
          };
        } on GaiaReadException catch (error) {
          throw GaiaPipeException(error.message);
        }
      case 'decideMemory':
        // Remembered, it steers every chat after it: refused while aborted,
        // as `remember` is (§15.7).
        final accept = params['accept'] == true;
        if (accept && _aborted) {
          throw GaiaPipeException('Gaia is aborted. Rearm to save memories.');
        }
        try {
          final memoryId = params['memoryId']! as String;
          final memories = _memoriesOrThrow();
          // From the settings panel's inbox, with no card to say it's from:
          // the chat it came from, if any.
          final chatId =
              params['chatId'] as String? ??
              await memories.sourceChatOf(memoryId);
          final decided = await memories.decide(
            memoryId,
            accept: accept,
            text: params['text'] as String? ?? '',
            topicIds: (params['topicIds'] as List?)?.cast<String>(),
            newTopic: params['newTopic'] as bool?,
          );
          // Pinned from its card (GAIA_MEMORY_TOPICS_HLD.md §3.3): refused
          // past the budget, the memory still remembered. Merged into an
          // active one, that one is pinned.
          String? pinFailed;
          if (params['pin'] == true &&
              decided.state == GaiaCardState.accepted) {
            try {
              await memories.pin(decided.id, pinned: true);
            } on GaiaReadException catch (error) {
              pinFailed = error.message;
            }
          }
          if (chatId != null) {
            await store.setMemoryCards(
              chatId,
              memoryId,
              decided.state,
              decided.text,
            );
          }
          return {
            'id': decided.id,
            'state': decided.state.name,
            'text': decided.text,
            'pinFailed': ?pinFailed,
          };
        } on GaiaReadException catch (error) {
          throw GaiaPipeException(error.message);
        }
      case 'updateMemory':
        // "Update this?" accepted (GAIA_MEMORY_TOPICS_HLD.md §27.3). A
        // changed memory steers every chat after it, as one remembered does.
        if (_aborted) {
          throw GaiaPipeException('Gaia is aborted. Rearm to save memories.');
        }
        final updated = await _readOrThrow(
          () => _memoriesOrThrow().update(params['memoryId']! as String),
        );
        // Its card in its chat, if it has one, shows it taken.
        if (updated.proposal.sourceChatId case final chatId?) {
          await store.setMemoryCards(
            chatId,
            updated.proposal.id,
            GaiaCardState.accepted,
            updated.proposal.text,
            updated: true,
          );
        }
        // Both as they were, for Undo through revertMemories.
        return [
          gaiaMemoryToJson(updated.old),
          gaiaMemoryToJson(updated.proposal),
        ];
      case 'restoreMemory':
        // A dismissal from the card, undone: open again, card and inbox.
        final memoryId = params['memoryId']! as String;
        final text = await _memoriesOrThrow().restore(memoryId);
        if (text == null) return null;
        await store.setMemoryCards(
          params['chatId']! as String,
          memoryId,
          GaiaCardState.open,
          text,
        );
        return {'text': text};
      // The settings panel's Memories tab (GAIA_SETTINGS_HLD.md §3.2),
      // through the same GaiaMemories calls as the Gaia page.
      case 'memories':
        return gaiaMemoryListToJson(await _memoriesOrThrow().list());
      case 'editMemory':
        await _editMemory(
          store,
          params['memoryId']! as String,
          params['text']! as String,
          tags: (params['tags'] as List?)?.cast<String>(),
        );
        return null;
      // Ask Gaia's rewrites (GAIA_SETTINGS_HLD.md §7.4): offered by
      // `memory_revise`, then applied or dismissed from the card.
      case 'offerRevision':
        try {
          final offer = await _memoriesOrThrow().reviseOffer(
            params['chatId'] as String? ?? '',
            _map(params['arguments']),
          );
          return {
            'memoryId': offer.memory.id,
            'was': offer.memory.text,
            'text': offer.text,
            'why': ?offer.why,
            if (offer.topics.isNotEmpty) ...{
              'topics': [for (final change in offer.topics) change.toJson()],
              'had': offer.had,
            },
          };
        } on GaiaReadException catch (error) {
          throw GaiaPipeException(error.message);
        }
      case 'reviseMemory':
        final accept = params['accept'] == true;
        // A memory changed steers every chat after it, as one remembered does.
        if (accept && _aborted) {
          throw GaiaPipeException('Gaia is aborted. Rearm to save memories.');
        }
        final text = (params['text']! as String).trim();
        final memoryId = params['memoryId']! as String;
        // The changes kept on the card (§7.5); a dismissed card keeps all.
        var topics = _topicChanges(params['topics']);
        var applied = (made: const <String>[], skipped: const <String>[]);
        // As it was, put back if applying fails partway: the card stays
        // open and says "Not applied", so the memory mustn't be half-changed.
        final before = accept
            ? await _memoriesOrThrow().stored(memoryId)
            : null;
        try {
          if (accept) {
            await _editMemory(store, memoryId, text);
            applied = await _memoriesOrThrow().reviseTopics(memoryId, topics);
            topics = [
              for (final change in topics)
                if (!applied.skipped.contains(change.path)) change,
            ];
          }
          await store.setRevisionCard(
            params['chatId']! as String,
            params['cardId']! as String,
            accept ? GaiaCardState.accepted : GaiaCardState.rejected,
            text,
            topics: accept ? topics : null,
          );
        } catch (_) {
          if (before != null) {
            await _memoriesOrThrow().revert(memories: [before]);
          }
          rethrow;
        }
        return {'made': applied.made, 'skipped': applied.skipped};
      // Ctrl+Z after R on the deck (§7.5): the card open again as offered.
      case 'reopenRevision':
        await store.setRevisionCard(
          params['chatId']! as String,
          params['cardId']! as String,
          GaiaCardState.open,
          params['text']! as String,
          topics: _topicChanges(params['topics']),
        );
        return null;
      // `memory_move_topic`'s card: offered, then applied or dismissed.
      case 'offerTopicMove':
        try {
          final offer = await _memoriesOrThrow().topicMoveOffer(
            params['chatId'] as String? ?? '',
            _map(params['arguments']),
          );
          return {
            'topicId': offer.topicId,
            'from': offer.from,
            'parentId': ?offer.parentId,
            'to': offer.to,
          };
        } on GaiaReadException catch (error) {
          throw GaiaPipeException(error.message);
        }
      case 'moveTopicCard':
        final accept = params['accept'] == true;
        if (accept) {
          await _readOrThrow(
            () => _memoriesOrThrow().applyTopicMove(
              params['topicId']! as String,
              params['parentId'] as String?,
              params['from']! as String,
            ),
          );
        }
        await store.setTopicMoveCard(
          params['chatId']! as String,
          params['cardId']! as String,
          accept ? GaiaCardState.accepted : GaiaCardState.rejected,
        );
        return null;
      case 'archiveMemory':
        await _memoriesOrThrow().archive(params['memoryId']! as String);
        return null;
      case 'unarchiveMemory':
        await _readOrThrow(
          () => _memoriesOrThrow().unarchive(params['memoryId']! as String),
        );
        return null;
      case 'deleteMemory':
        // A proposal's card says it was dismissed, until that's undone.
        final was = await _memoriesOrThrow().delete(
          params['memoryId']! as String,
        );
        if (was != null &&
            was.status == GaiaMemoryStatus.proposed &&
            was.sourceChatId != null) {
          await store.setMemoryCards(
            was.sourceChatId!,
            was.id,
            GaiaCardState.rejected,
            was.text,
          );
        }
        return null;
      case 'undeleteMemory':
        final restored = await _memoriesOrThrow().undelete(
          params['memoryId']! as String,
        );
        if (restored != null &&
            restored.status == GaiaMemoryStatus.proposed &&
            restored.sourceChatId != null) {
          await store.setMemoryCards(
            restored.sourceChatId!,
            restored.id,
            GaiaCardState.open,
            restored.text,
          );
        }
        return null;
      case 'pinMemory':
        await _readOrThrow(
          () => _memoriesOrThrow().pin(
            params['memoryId']! as String,
            pinned: params['pinned'] == true,
          ),
        );
        return null;
      case 'newTopic':
        final name = (params['name']! as String).trim();
        if (gaiaTopicNameError(name) case final error?) {
          throw GaiaPipeException(error);
        }
        return (await _memoriesOrThrow().newTopic(
          name,
          parentId: params['parentId'] as String?,
        )).id;
      case 'renameTopic':
        if (gaiaTopicNameError(params['name']! as String) case final error?) {
          throw GaiaPipeException(error);
        }
        await _memoriesOrThrow().renameTopic(
          params['topicId']! as String,
          params['name']! as String,
        );
        return null;
      case 'moveTopic':
        await _readOrThrow(
          () => _memoriesOrThrow().moveTopic(
            params['topicId']! as String,
            params['parentId'] as String?,
          ),
        );
        return null;
      case 'mergeTopic':
        await _readOrThrow(
          () => _memoriesOrThrow().mergeTopic(
            params['topicId']! as String,
            params['intoId']! as String,
          ),
        );
        return null;
      case 'deleteTopic':
        await _readOrThrow(
          () => _memoriesOrThrow().deleteTopic(params['topicId']! as String),
        );
        return null;
      case 'moveMemory':
        await _memoriesOrThrow().moveMemory(
          params['memoryId']! as String,
          params['topicId']! as String,
          within: switch (params['within']) {
            final List within => {...within.cast<String>()},
            _ => null,
          },
        );
        return null;
      case 'addMemoryTopic':
        await _memoriesOrThrow().addMemoryTopic(
          params['memoryId']! as String,
          params['topicId']! as String,
        );
        return null;
      case 'removeMemoryTopic':
        await _memoriesOrThrow().removeMemoryTopic(
          params['memoryId']! as String,
          params['topicId']! as String,
        );
        return null;
      case 'acceptSuggestedTopic':
        await _memoriesOrThrow().acceptSuggestedTopic(
          params['memoryId']! as String,
        );
        return null;
      case 'dropSuggestedTopic':
        await _memoriesOrThrow().dropSuggestedTopic(
          params['memoryId']! as String,
        );
        return null;
      case 'pinLater':
        await _memoriesOrThrow().pinLater(params['memoryId']! as String);
        return null;
      case 'keepApart':
        await _memoriesOrThrow().keepApart(
          params['topicId']! as String,
          params['intoId']! as String,
        );
        return null;
      // The review's Ctrl+Z (GAIA_SETTINGS_HLD.md §6.2).
      case 'undoPinLater':
        await _memoriesOrThrow().undoPinLater(params['memoryId']! as String);
        return null;
      case 'undoKeepApart':
        await _memoriesOrThrow().undoKeepApart(
          params['topicId']! as String,
          params['intoId']! as String,
        );
        return null;
      // Leave unsorted, remembered (GAIA_MEMORY_TOPICS_HLD.md §27.5).
      case 'leaveUnsorted':
        await _memoriesOrThrow().leaveUnsorted(params['memoryId']! as String);
        return null;
      case 'undoLeaveUnsorted':
        await _memoriesOrThrow().undoLeaveUnsorted(
          params['memoryId']! as String,
        );
        return null;
      // The weekly sweep (§27.4): the companion asks the utility model.
      case 'sweepPlan':
        final plan = await _memoriesOrThrow().sweepPlan(
          utcNow(),
          force: params['force'] == true,
        );
        return plan == null ? null : gaiaSweepPlanToJson(plan);
      case 'sweepFound':
        return _memoriesOrThrow().addSuggestions([
          for (final found in params['suggestions']! as List)
            ?gaiaMemorySuggestionFromJson({
              ...found! as Map,
              'id': '',
              'madeAt': params['at'],
            }),
        ], DateTime.parse(params['at']! as String));
      case 'sweepUnsorted':
        return [
          for (final memory in await _memoriesOrThrow().sweepUnsorted({
            ...(params['except'] as List? ?? const []).cast<String>(),
          }, DateTime.parse(params['at']! as String)))
            {'id': memory.id, 'text': memory.text},
        ];
      case 'sweepPlaced':
        return _memoriesOrThrow().addSuggestions([
          for (final MapEntry(:key, :value)
              in (params['placements']! as Map).entries)
            (
              id: '',
              kind: GaiaSuggestionKind.place,
              memoryIds: [key! as String],
              topicIds: const [],
              text: null,
              why: null,
              placement: gaiaPlacementFromJson(value),
              madeAt: DateTime.parse(params['at']! as String),
            ),
        ], DateTime.parse(params['at']! as String));
      case 'sweepDone':
        await _memoriesOrThrow().swept(DateTime.parse(params['at']! as String));
        return null;
      case 'decideSuggestion':
        final decided = await _readOrThrow(
          () => _memoriesOrThrow().decideSuggestion(
            params['id']! as String,
            accept: params['accept'] == true,
            keep: params['keep'] as String?,
            text: params['text'] as String?,
          ),
        );
        // As they were, for Undo through revertMemories and
        // restoreSuggestion.
        return {
          'memories': [for (final m in decided.memories) gaiaMemoryToJson(m)],
          'topics': [for (final t in decided.topics) gaiaMemoryTopicToJson(t)],
          'trashed': [...decided.trashed],
          'suggestion': gaiaMemorySuggestionToJson(decided.suggestion),
        };
      case 'restoreSuggestion':
        if (gaiaMemorySuggestionFromJson(params['suggestion'])
            case final suggestion?) {
          await _memoriesOrThrow().restoreSuggestion(suggestion);
        }
        return null;
      case 'revertMemories':
        final reverted = await _memoriesOrThrow().revert(
          memories: [
            for (final memory in params['memories'] as List? ?? const [])
              gaiaMemoryFromJson(memory! as Map),
          ],
          topics: [
            for (final topic in params['topics'] as List? ?? const [])
              gaiaMemoryTopicFromJson(topic! as Map),
          ],
          trashed: switch (params['trashed']) {
            final List trashed => {...trashed.cast<String>()},
            _ => null,
          },
        );
        // A proposal back in the inbox: its card in its chat is open again.
        for (final memory in reverted) {
          if (memory.status == GaiaMemoryStatus.proposed &&
              memory.sourceChatId != null) {
            await store.setMemoryCards(
              memory.sourceChatId!,
              memory.id,
              GaiaCardState.open,
              memory.text,
            );
          }
        }
        return null;
      case 'projectTool':
        final reads = _projectReads;
        if (reads == null) throw GaiaPipeException('Voyager data is not ready');
        try {
          return await reads.tool(
            params['chatId']! as String,
            params['tool']! as String,
            _map(params['arguments']),
          );
        } on GaiaReadException catch (error) {
          throw GaiaPipeException(error.message);
        }
      case 'remember':
        // The user's own words, saved as they asked (§11). An active
        // memory steers every chat after it, so it's refused here while
        // aborted, whatever the companion did about Abort (§15.7).
        if (_aborted) {
          throw GaiaPipeException('Gaia is aborted. Rearm to save memories.');
        }
        try {
          final memories = _memoriesOrThrow();
          // The chat's project, or a new chat's picked one, unless
          // `--global` (GAIA_PROJECTS_HLD.md §6).
          final project = params['global'] == true
              ? null
              : await memories.projectOf(
                  params['chatId'] as String?,
                  newChat: params['projectId'] as String?,
                );
          // The save check's answer (GAIA_MEMORY_TOPICS_HLD.md §27.3): an
          // active memory saying it already, so nothing is saved, or one it
          // corrects, given its text at once, since the user asked by name.
          final same = params['same'] is String
              ? await memories.activeMemory(params['same']! as String)
              : null;
          final replaces = same == null && params['replaces'] is String
              ? await memories.activeMemory(params['replaces']! as String)
              : null;
          final updated = replaces == null
              ? null
              : await memories.rewrite(replaces.id, params['text']! as String);
          final saved = same != null || updated != null
              ? null
              : await memories.save(
                  params['text']! as String,
                  chatId: params['chatId'] as String?,
                  status: GaiaMemoryStatus.active,
                  byUser: true,
                  projectId: project,
                );
          // `--pin` (GAIA_MEMORY_TOPICS_HLD.md §3.3): the one saved or
          // updated, or the one already saying it. One only proposed can't
          // be pinned yet.
          String? pinFailed;
          if (params['pin'] == true) {
            final pin =
                saved ??
                same ??
                updated ??
                await memories.sameActive(params['text']! as String);
            try {
              if (pin == null) {
                pinFailed =
                    'It is waiting in the memory inbox. Accept it there, '
                    'then pin it.';
              } else {
                await memories.pin(pin.id, pinned: true);
              }
            } on GaiaReadException catch (error) {
              pinFailed = error.message;
            }
          }
          return {
            'saved': saved != null,
            'memoryId': ?saved?.id,
            'project': project != null,
            'pinFailed': ?pinFailed,
            'same': ?same?.text,
            if (updated != null) 'updated': gaiaMemoryToJson(updated),
            // The memory it corrected lives outside the scope asked for
            // (a global one from a project chat, say): the toast says so.
            if (updated != null && updated.projectId != project)
              'elsewhere': updated.projectId == null ? 'global' : 'project',
          };
        } on GaiaReadException catch (error) {
          throw GaiaPipeException(error.message);
        }
      case 'curated':
        if (_aborted) throw GaiaPipeException('Gaia is aborted.');
        await _memoriesOrThrow()
            .curated(params['chatId']! as String, params['seq']! as int, [
              for (final memory in params['memories']! as List)
                if (memory case {'text': final String text})
                  (
                    text: text,
                    tags: gaiaMemoryTags(memory['tags']),
                    topicIds: gaiaTopicIdsFromJson(memory['topicIds']),
                    suggested: gaiaSuggestedTopicFromJson(memory['suggested']),
                    pin: memory['pin'] == true,
                    replacesId: memory['replacesId'] as String?,
                  ),
            ]);
        return null;
      case 'recalled':
        // Given to an agent in this chat: what pin suggestions count
        // (GAIA_MEMORY_TOPICS_HLD.md §3.3).
        await _memoriesOrThrow().recalled(params['chatId']! as String, [
          ...(params['memoryIds']! as List).cast<String>(),
        ]);
        return null;
      case 'prepareProposal':
        try {
          return (await _executorOrThrow().prepare(
            params['cardId']! as String,
            params['tool']! as String,
            _map(params['arguments']),
          )).toJson();
        } on GaiaReadException catch (error) {
          throw GaiaPipeException(error.message);
        }
      case 'dropProposal':
        _executor?.drop(params['cardId']! as String);
        return null;
      case 'commitProposal':
        // Checked here, in the main instance, whatever the companion did
        // about Abort (§15.7).
        if (_aborted) throw GaiaPipeException('Gaia is aborted.');
        try {
          final committed = await _executorOrThrow().commit(
            params['cardId']! as String,
            params['token']! as String,
            _map(params['fields']),
          );
          return {'record': committed.record, 'text': committed.text};
        } on GaiaReadException catch (error) {
          throw GaiaPipeException(error.message);
        }
      case 'addWord':
        // The dictionary is Voyager's: added here, it syncs, and comes back
        // to the companion as `text`.
        await (_addWord ??
            (throw GaiaPipeException('Voyager data is not ready')))(
          params['word']! as String,
        );
        return null;
      case 'rearm':
        await _rearm();
        return null;
      case 'watchStatus':
        final on = params['on'] == true;
        _watchStatus(on);
        return on ? _statusJson() : null;
      case 'pairDevice':
        final device = _device(params);
        if (_beacon!.refuses(device)) {
          throw GaiaPipeException(
            "This desktop turned down that device's key. Remove the request, "
            'and pair again from the device.',
          );
        }
        await _beacon!.trustDevice(device);
        return null;
      case 'revokeDevice':
        await _beacon?.revokeDevice(_device(params));
        return null;
      case 'forgetDevice':
        await _beacon?.forgetDevice(_device(params));
        return null;
      case 'setBeaconMode':
        await (_power ??
                (throw GaiaPipeException('This desktop has no beacon mode.')))
            .setBeaconMode(params['on'] == true);
        return null;
      case 'takeLease':
        return {
          'heldBy': await _beacon?.takeLease(params['chatId']! as String),
        };
      case 'releaseLease':
        await _beacon?.releaseLease(params['chatId']! as String);
        return null;
      case 'queue':
        return [
          for (final item
              in params['all'] == true
                  ? await store.allQueued()
                  : await store.queue(params['chatId'] as String?))
            {...item.toJson(), 'trusted': await store.trustsQueued(item)},
        ];
      case 'enqueue':
        return (await store.enqueue(
          params['chatId'] as String?,
          params['text']! as String,
          front: params['front'] == true,
        )).toJson();
      case 'queuePop':
        return (await store.queuePop(
          params['chatId'] as String?,
          draining: params['draining'] == true,
        ))?.toJson();
      case 'queueEdit':
        await store.changeQueued(
          params['id']! as String,
          text: params['text']! as String,
        );
        return null;
      case 'queueDelete':
        await store.changeQueued(params['id']! as String, delete: true);
        return null;
      case 'queueReorder':
        await store.changeQueued(
          params['id']! as String,
          order: (params['order']! as num).toDouble(),
        );
        return null;
      case 'actions':
        return [
          for (final (:chat, :message, :card) in await store.actions())
            {
              'chat': chat.toJson(),
              'message': message.toJson(),
              'cardId': card.id,
            },
        ];
      case 'undoAction':
        final message =
            await store.message(params['messageId']! as String) ??
            (throw GaiaPipeException('That message is gone.'));
        try {
          await undoProposal(message, params['cardId']! as String);
        } on GaiaReadException catch (error) {
          throw GaiaPipeException(error.message);
        }
        return null;
      case 'setDrain':
        await store.setDrain(
          params['chatId']! as String,
          params['drain']! as bool,
        );
        return null;
      case 'btws':
        return [
          for (final btw in await store.btws(params['chatId']! as String))
            btw.toJson(),
        ];
      case 'putBtw':
        final btw = GaiaBtw.fromJson(_map(params['btw']));
        // Named as the other devices show it (GAIA_BTW_HLD.md §8.1).
        return (await store.putBtw(
          btw.copyWith(device: _beacon?.name ?? Platform.localHostname),
        ))?.toJson();
      case 'clearBtws':
        return await store.clearBtws(params['chatId']! as String);
      case 'restoreBtws':
        await store.restoreBtws([
          for (final id in params['ids']! as List) id as String,
        ]);
        return null;
      default:
        throw GaiaPipeException('unknown method $method');
    }
  }

  /// An `os_*` read (§15.6), checked here whatever the companion did: Abort and
  /// this device's grant, again once it's read, so taking the grant back or
  /// pressing Abort mid-read keeps what it got from the agent.
  Future<Map<String, Object?>> _osRead(
    GaiaChatStore store,
    String chatId,
    String tool,
    Map<String, Object?> arguments,
  ) async {
    Future<void> check() async {
      if (_aborted) throw GaiaPipeException('aborted: Gaia is aborted.');
      if (!await store.canSeeScreen(chatId) || _revoking) {
        throw GaiaPipeException(
          'The user hasn\'t turned on "can see screen" for this chat. They can, '
          'with the eye button under the composer.',
        );
      }
    }

    await check();
    final auto = await _auto(store, chatId);
    final GaiaOsAnswer answer;
    try {
      answer = await _osReads.read(
        tool,
        arguments,
        pinned: _osControl.session(
          chatId,
          auto: auto,
          onUserStop: () => _userStopped(store, chatId),
          needsWindow: tool != 'os_windows' && tool != 'os_clipboard',
        ),
        // Read after session(), which may have started one.
        session: _osControl.sessionChat == chatId,
        // A read that waits on the screen stops at Abort or the grant's end.
        check: check,
      );
    } on GaiaReadException catch (error) {
      throw GaiaPipeException(error.message);
    }
    await check();
    return {
      'text': answer.text,
      'image': answer.image,
      'mimeType': answer.mimeType,
    };
  }

  bool _running(String chatId) => runs.value.any((r) => r.chatId == chatId);

  /// Whether [chatId]'s `os_*` calls run in an Auto session. Only for a turn
  /// that's running: a call that outlives its turn must not start a session
  /// nothing would end. The caller goes straight on, with no await before it
  /// starts one, or the turn could end in between.
  Future<bool> _auto(GaiaChatStore store, String chatId) async =>
      await store.isAuto(chatId) && _running(chatId);

  /// Esc or a switch of window stopped [chatId]'s session (§5.3): its reply
  /// stops, and its queue doesn't carry on without the user.
  void _userStopped(GaiaChatStore store, String chatId) {
    _stoppedTurns.add(chatId);
    unawaited(store.setDrain(chatId, false));
    unawaited(stop(chatId, why: _osControl.sessionStopped));
  }

  /// Whether [chatId] may send input now (§15.6), asked here before every step,
  /// whatever the companion did.
  Future<void> _checkControl(GaiaChatStore store, String chatId) async {
    if (_aborted) throw GaiaPipeException('aborted: Gaia is aborted.');
    if (!await store.canControl(chatId) || _revoking) {
      throw GaiaPipeException(
        'The user hasn\'t turned on "can control" for this chat. They can, with '
        'the hand button under the composer.',
      );
    }
  }

  Future<void> _rearm() async {
    _aborted = false;
    _beacon?.setAborted(false);
    final flag = await _abortFlag();
    if (await flag.exists()) await flag.delete();
  }

  /// A command from a paired device (§12.2), its signature checked and the
  /// command claimed by [_beacon]. Abort and Rearm are the main instance's
  /// own; the rest run in the companion, launched first if it's down.
  Future<Map<String, Object?>?> _runCommand(GaiaRemoteCommand command) async {
    switch (command.type) {
      case GaiaRemoteCommandType.abort:
        await _abort();
        return null;
      case GaiaRemoteCommandType.rearm:
        await _rearm();
        if (_pipe.connected) _pipe.notify('rearmed');
        return null;
      case GaiaRemoteCommandType.prompt ||
          GaiaRemoteCommandType.answer ||
          GaiaRemoteCommandType.cancel ||
          GaiaRemoteCommandType.queuePop:
        if (_aborted && command.type != GaiaRemoteCommandType.cancel) {
          throw GaiaRemoteException('Gaia is aborted. Rearm it first.');
        }
        await _companionUp();
        try {
          final result = await _pipe.request('remote', {
            'type': command.type.name,
            'chatId': command.chatId,
            'payload': command.payload,
            'fromDevice': command.fromDevice,
          });
          return (result as Map?)?.cast<String, Object?>();
        } on GaiaPipeException catch (error) {
          throw GaiaRemoteException(error.message);
        }
      case GaiaRemoteCommandType.sleep || GaiaRemoteCommandType.shutdown:
        final power =
            _power ?? (throw GaiaRemoteException('This desktop cannot.'));
        final kind = command.type.name;
        power.startCountdown(kind);
        _toast?.call(
          '',
          kind == 'sleep' ? 'Going to sleep in 30 s' : 'Shutting down in 30 s',
          'Asked from your phone. Cancel it from the tray icon.',
        );
        return {'at': power.countdown.value!.at.millisecondsSinceEpoch};
      case GaiaRemoteCommandType.cancelPower:
        if (!(_power?.cancelCountdown() ?? false)) {
          throw GaiaRemoteException('Nothing was counting down.');
        }
        return null;
    }
  }

  /// Remote power and beacon mode (§12.1, §12.2); null for none.
  GaiaPower? _power;
  GaiaPower? get power => _power;

  void _onPowerCountdown() {
    final countdown = _power?.countdown.value;
    _beacon?.setPower(
      countdown == null
          ? null
          : (kind: countdown.kind, at: countdown.at.millisecondsSinceEpoch),
    );
  }

  void _onBeaconMode() => _beacon?.setBeaconMode(
    on: _power?.beaconMode.value ?? false,
    onBattery: _power?.onBattery ?? false,
  );

  /// Whether the companion's Status tab shows (GAIA_SETTINGS_HLD.md §3.3).
  /// While it does, each change to the beacon service's beacons and devices,
  /// and to this desktop's beacon mode, goes to it as `status`. The service
  /// listens to Firestore for itself, for trust and revokes, so watching
  /// opens no listener of its own: it only follows the service's.
  @visibleForTesting
  bool get statusWatched => _statusWatched;
  var _statusWatched = false;

  void _watchStatus(bool on) {
    if (on == _statusWatched) return;
    _statusWatched = on;
    for (final listenable in <Listenable>[
      ?_beacon?.beacons,
      ?_beacon?.devices,
      ?_power?.beaconMode,
    ]) {
      on
          ? listenable.addListener(_sendStatus)
          : listenable.removeListener(_sendStatus);
    }
  }

  void _sendStatus() {
    if (_pipe.connected) _pipe.notify('status', _statusJson());
  }

  /// The Status tab's content (`GaiaStatus`).
  Map<String, Object?> _statusJson() {
    final beacon = _beacon;
    return GaiaStatus(
      signedIn: beacon?.signedIn ?? false,
      thisDevice: beacon?.deviceId,
      beacons: beacon?.beacons.value ?? const [],
      devices: [
        for (final device in beacon?.devices.value ?? const <GaiaDevice>[])
          (
            device: device,
            trusted: beacon!.trusts(device),
            refused: beacon.refuses(device),
          ),
      ],
      beaconMode: _power?.beaconMode.value,
    ).toJson();
  }

  /// The device the Status tab acted on, as the service has it now. With
  /// [publicKey], only while it still asks with that key: a pairing code the
  /// user checked is for that key, not one a new request brought meanwhile.
  GaiaDevice _device(Map<String, Object?> params) {
    final beacon =
        _beacon ?? (throw GaiaPipeException('Sign in to Voyager first.'));
    final device =
        beacon.devices.value
            .where((d) => d.deviceId == params['deviceId'])
            .firstOrNull ??
        (throw GaiaPipeException('That device is gone.'));
    if (params['publicKey'] case final String key
        when key != device.publicKey) {
      throw GaiaPipeException(
        'That device asked again with a new code. Check it again.',
      );
    }
    return device;
  }

  /// Launches the companion if it's down, and waits until it's connected.
  Future<void> _companionUp() async {
    if (_pipe.connected) return;
    _relaunch?.cancel();
    _backoff = _minBackoff;
    unawaited(_launch());
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    while (!_pipe.connected) {
      if (DateTime.now().isAfter(deadline)) {
        throw GaiaRemoteException('Gaia did not start on this desktop.');
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    // Its `hello` comes first.
    await Future<void>.delayed(const Duration(seconds: 1));
  }

  GaiaExecutor _executorOrThrow() =>
      _executor ?? (throw GaiaPipeException('Voyager data is not ready'));

  /// [read], with a refusal said to the companion.
  Future<T> _readOrThrow<T>(Future<T> Function() read) async {
    try {
      return await read();
    } on GaiaReadException catch (error) {
      throw GaiaPipeException(error.message);
    }
  }

  static List<GaiaTopicChange> _topicChanges(Object? json) => [
    for (final change in json as List? ?? const [])
      GaiaTopicChange.fromJson((change! as Map).cast()),
  ];

  GaiaMemories _memoriesOrThrow() =>
      _memories ?? (throw GaiaPipeException('Voyager data is not ready'));

  /// Memory [memoryId] edited to say [text], with [tags] if given; an open
  /// card in its chat offers it as it now says.
  Future<void> _editMemory(
    GaiaChatStore store,
    String memoryId,
    String text, {
    List<String>? tags,
  }) async {
    final was = await _readOrThrow(
      () => _memoriesOrThrow().edit(memoryId, text: text, tags: tags),
    );
    if (was != null &&
        was.status == GaiaMemoryStatus.proposed &&
        was.sourceChatId != null &&
        was.text != text.trim()) {
      await store.setMemoryCards(
        was.sourceChatId!,
        memoryId,
        GaiaCardState.open,
        text.trim(),
      );
    }
  }

  /// Takes back what accepted proposal card [cardId] of [message] committed,
  /// for the action log (§17) on the Gaia page or the settings panel, and
  /// marks the card undone.
  /// Throws a [GaiaReadException] saying why it can't.
  Future<void> undoProposal(GaiaMessage message, String cardId) async {
    if (_aborted) throw GaiaReadException('Gaia is aborted.');
    final executor =
        _executor ?? (throw GaiaReadException('Voyager data is not ready.'));
    final card = message.parts
        .whereType<GaiaCardPart>()
        .where((card) => card.id == cardId)
        .firstOrNull;
    final committed = (card?.answer?['committed'] as Map?)
        ?.cast<String, Object?>();
    if (card == null ||
        card.state != GaiaCardState.accepted ||
        committed == null) {
      throw GaiaReadException('Nothing was saved to undo.');
    }
    if (card.answer!['undoneAt'] != null) {
      throw GaiaReadException('Undone already.');
    }
    await executor.undo(committed);
    final at = DateTime.now().toUtc().toIso8601String();
    // As stored now, one write at a time with a routine run's entries and
    // summary on it, so neither undoes the other.
    await (await _attached.future).editMessage(
      message.id,
      (stored) => stored.copyWith(
        parts: [
          for (final part in stored.parts)
            part is GaiaCardPart && part.id == cardId
                ? part.decided(part.state, {...?part.answer, 'undoneAt': at})
                : part,
        ],
      ),
    );
  }

  static Map<String, Object?> _map(Object? value) =>
      (value! as Map).cast<String, Object?>();

  static Future<void> _killTree(int pid) =>
      Process.run('taskkill', ['/t', '/f', '/pid', '$pid']);

  static Future<File> _defaultAbortFlag() async =>
      File(p.join((await appDataDirectory()).path, 'gaia_aborted'));

  static Future<File> _defaultAutoConsent() async =>
      File(p.join((await appDataDirectory()).path, 'gaia_auto_consent'));

  static Future<Directory> _defaultCaptureDirectory() async => Directory(
    p.join((await appSupportRoot()).path, 'gaia', 'captures'),
  ).create(recursive: true);
}
