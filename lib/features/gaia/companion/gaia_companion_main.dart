import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:hotkey_manager/hotkey_manager.dart';
import 'package:path/path.dart' as p;
import 'package:voyager/core/dev/error_logger.dart';
import 'package:voyager/core/dev/semantics_reparent_logger.dart';
import 'package:voyager/core/platform/app_data_directory.dart';
import 'package:voyager/core/platform/windows_keyboard_workaround.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/features/gaia/adapters/claude_code/claude_code_runner.dart';
import 'package:voyager/features/gaia/adapters/codex/codex_app_server.dart';
import 'package:voyager/features/gaia/adapters/codex/codex_runner.dart';
import 'package:voyager/features/gaia/companion/gaia_app.dart';
import 'package:voyager/features/gaia/companion/gaia_command_history.dart';
import 'package:voyager/features/gaia/companion/gaia_command_uses.dart';
import 'package:voyager/features/gaia/companion/gaia_controller.dart';
import 'package:voyager/features/gaia/usage/gaia_tokens.dart';
import 'package:voyager/features/gaia/usage/sources/claude_oauth_usage.dart';
import 'package:voyager/features/gaia/usage/sources/codex_rate_limits.dart';
import 'package:voyager/features/gaia/companion/gaia_debug.dart';
import 'package:voyager/features/gaia/companion/gaia_dev_pipe.dart';
import 'package:voyager/features/gaia/companion/gaia_no_ding.dart';
import 'package:voyager/features/gaia/companion/gaia_settings_panel.dart';
import 'package:voyager/features/gaia/companion/gaia_sidebar.dart';
import 'package:voyager/features/gaia/companion/gaia_tool_results.dart';
import 'package:voyager/features/gaia/companion/gaia_window.dart';
import 'package:voyager/features/gaia/companion/gaia_zoom.dart';
import 'package:voyager/features/gaia/gaia_pipe.dart';
import 'package:voyager/features/gaia/tools/gaia_tool_pipe.dart';
import 'package:voyager/features/gaia/utility/claude_utility_runner.dart';
import 'package:voyager/features/gaia/utility/gaia_utility.dart';
import 'package:window_manager/window_manager.dart';

/// `voyager.exe --companion`, launched by the main instance (GAIA_HLD.md
/// §3.2). It never opens Voyager's database or Firebase: everything it
/// keeps goes to the main instance over the pipe.
///
/// [dev] is `flutter run -d windows -a --gaia-dev` (debug builds only): the
/// companion alone, talking to a [GaiaDevPipe] instead of the main instance,
/// so hot reload reaches Gaia's UI. See [_registerDevHotkeys].
Future<void> gaiaCompanionMain({bool dev = false}) async {
  GaiaNoDingBinding();
  // Before the keyboard workaround, as in the main instance. In debug the
  // inspector takes Flutter's errors off the console, so this is the only
  // record of them.
  ErrorLogger.instance.install(process: 'gaia');
  installSemanticsReparentLogger('gaia');
  installWindowsKeyboardWorkaround();
  // The hotkeys that open it arrive with Ctrl and Alt still held.
  WindowsKeyboardReconciler.instance.install();
  final root = await appSupportRoot();
  // The companion's console isn't shown anywhere, so its debug output also
  // goes to a file, started afresh by each companion. The last three
  // companions' logs are kept as `.1` (newest) to `.3`: a crashed
  // companion is relaunched at once, and its log is the one that matters.
  final log = File(p.join(root.path, 'gaia', 'companion.log'));
  await log.parent.create(recursive: true);
  try {
    for (var i = 2; i >= 1; i--) {
      final older = File('${log.path}.$i');
      if (await older.exists()) await older.rename('${log.path}.${i + 1}');
    }
    if (await log.exists()) await log.rename('${log.path}.1');
  } on FileSystemException {
    // Still held, say by the companion this one replaces: started afresh
    // over it instead.
  }
  await log.writeAsString('');
  // Recall's lines are also kept across companions for
  // GAIA_MEMORY_TOPICS_HLD.md §11's week of chats. Past 1 MB at a start it
  // moves to `.1`, replacing the one there, so it can't grow forever.
  final recallLog = File(p.join(root.path, 'gaia', 'recall.log'));
  try {
    if (await recallLog.exists() && await recallLog.length() > 1 << 20) {
      await recallLog.rename('${recallLog.path}.1');
    }
  } on FileSystemException {
    // Still held: moved at a later start.
  }
  final console = debugPrint;
  debugPrint = (message, {wrapWidth}) {
    console(message, wrapWidth: wrapWidth);
    try {
      final line = '${DateTime.now().toIso8601String()} $message\n';
      log.writeAsStringSync(line, mode: FileMode.append);
      if (message != null &&
          (message.startsWith('[gaia] memory recall') ||
              message.startsWith('[gaia] utility usage, memory recall:'))) {
        recallLog.writeAsStringSync(line, mode: FileMode.append);
      }
    } on FileSystemException {
      // The console still has it.
    }
  };
  // The drafts' own copies of their images: the kept drafts fetch theirs
  // again from the media store (§9.3).
  final drafts = Directory(p.join(root.path, 'gaia', 'drafts'));
  if (await drafts.exists()) await drafts.delete(recursive: true);
  final pipe = dev ? GaiaDevPipe() : GaiaPipe();
  // Counted by the main instance, which has Firestore.
  gaiaTokensUsed = (tokensFor, byModel) => pipe.notify('tokensUsed', {
    'account': tokensFor.account,
    'source': tokensFor.source,
    'models': gaiaTokensToJson(byModel),
  });
  final debug = GaiaDebug(file: File(p.join(root.path, 'gaia', 'debug.json')));
  await debug.load();
  final sidebar = GaiaSidebar(
    file: File(p.join(root.path, 'gaia', 'sidebar.json')),
  );
  await sidebar.load();
  final panel = GaiaSettingsPanel(
    file: File(p.join(root.path, 'gaia', 'settings_panel.json')),
  );
  await panel.load();
  final zoom = GaiaZoomLevel(
    file: File(p.join(root.path, 'gaia', 'zoom.json')),
  );
  await zoom.load();
  final commandUses = GaiaCommandUses(
    file: File(p.join(root.path, 'gaia', 'commands.json')),
  );
  await commandUses.load();
  final history = GaiaCommandHistory(
    file: File(p.join(root.path, 'gaia', 'history.json')),
  );
  await history.load();
  final window = GaiaWindow();
  final codex = CodexAccountRunners(
    workingDirectory: p.join(root.path, 'gaia', 'ws'),
    homesRoot: await gaiaCodexHomesRoot(),
    toolPipe: GaiaToolPipe(),
  );
  final controller = GaiaController(
    debug: debug,
    sidebar: sidebar,
    panel: panel,
    zoom: zoom,
    commandUses: commandUses,
    history: history,
    pipe: pipe,
    window: window,
    draftDirectory: drafts.path,
    toolResults: GaiaToolResultStore(
      Directory(p.join(root.path, 'gaia', 'results')),
    ),
    reach: (host) async => (await Socket.connect(
      host,
      443,
      timeout: const Duration(seconds: 8),
    )).destroy(),
    // Gaia's own working directory, so the CLI never picks up an unrelated
    // project's instruction files (§5.1).
    runners: {
      kGaiaClaudeCodeAdapter: ClaudeCodeRunner(
        workingDirectory: p.join(root.path, 'gaia', 'ws'),
        instructionsFile: p.join(root.path, 'gaia', 'GAIA.md'),
      ),
      kGaiaCodexAdapter: codex,
    },
    usageSources: {
      kGaiaClaudeCodeAdapter: ClaudeOAuthUsageSource(),
      kGaiaCodexAdapter: CodexRateLimitsSource(codex.readRateLimits),
    },
    utility: GaiaUtility(
      ClaudeUtilityRunner(
        workingDirectory: p.join(root.path, 'gaia', 'utility'),
      ),
    ),
  );
  // A routine's item turns count against its token cap
  // (GAIA_ROUTINES_HLD.md §8.8.1).
  final countTokens = gaiaTokensUsed;
  gaiaTokensUsed = (tokensFor, byModel) {
    countTokens?.call(tokensFor, byModel);
    controller.routineRunner.tokens(tokensFor.chatId, byModel);
  };
  // Diagnostic for the to-bottom button stuck on screen: its animations
  // stop while this is off.
  controller.onScreen.addListener(
    () => debugPrint(
      '[gaia] animations ${controller.onScreen.value ? 'on' : 'off'}',
    ),
  );
  runApp(GaiaApp(controller: controller));
  // Before start, which can already show the window.
  windowManager.addListener(_DismissOnClose(controller));
  windowManager.addListener(_TrackFocus(controller, window));
  windowManager.addListener(_ResumeAfterDrag(controller));
  _escapeCancelsCrop(controller);
  await controller.start();
  if (pipe is GaiaDevPipe) {
    await _registerDevHotkeys(pipe);
    pipe.hotkey('window');
  }
}

/// Global, so they reach Gaia while it's hidden: Ctrl+Alt+1 small floater,
/// 2 large floater, 3 Gaia window, 4 Abort, 5 region screenshot, 6 screen
/// screenshot. Only in `--gaia-dev`, where no main instance owns Gaia's
/// real hotkeys.
Future<void> _registerDevHotkeys(GaiaDevPipe pipe) async {
  final actions = {
    PhysicalKeyboardKey.digit1: () => pipe.hotkey('small'),
    PhysicalKeyboardKey.digit2: () => pipe.hotkey('large'),
    PhysicalKeyboardKey.digit3: () => pipe.hotkey('window'),
    PhysicalKeyboardKey.digit4: pipe.abort,
    PhysicalKeyboardKey.digit5: () => pipe.capture('region'),
    PhysicalKeyboardKey.digit6: () => pipe.capture('screen'),
  };
  for (final MapEntry(key: key, value: action) in actions.entries) {
    await hotKeyManager.register(
      HotKey(
        key: key,
        modifiers: [HotKeyModifier.control, HotKeyModifier.alt],
        scope: HotKeyScope.system,
      ),
      keyDownHandler: (_) => action(),
    );
  }
  debugPrint(
    '[gaia] dev mode: Ctrl+Alt+1 small, 2 large, 3 window, 4 abort, '
    '5 region, 6 screen',
  );
}

/// Esc is system-wide while the crop overlay is up, so it cancels the crop
/// even when the overlay's own Esc can't: the overlay never got the focus,
/// or the keyboard state holds a modifier whose release went elsewhere, as
/// spamming the capture hotkey leaves it.
void _escapeCancelsCrop(GaiaController controller) {
  final escape = HotKey(
    key: PhysicalKeyboardKey.escape,
    // Never null: the Windows plugin reads the list unchecked and aborts.
    modifiers: [],
    scope: HotKeyScope.system,
  );
  var registered = false;
  controller.addListener(() async {
    final cropping = controller.cropping != null;
    if (cropping == registered) return;
    registered = cropping;
    try {
      if (cropping) {
        await hotKeyManager.register(
          escape,
          keyDownHandler: (_) => unawaited(controller.finishCrop(null)),
        );
      } else {
        await hotKeyManager.unregister(escape);
      }
    } catch (error) {
      debugPrint(
        '[gaia] crop Esc not ${cropping ? '' : 'un'}registered: $error',
      );
    }
  });
}

class _DismissOnClose with WindowListener {
  _DismissOnClose(this.controller);

  final GaiaController controller;

  @override
  void onWindowClose() => controller.dismiss(toPanel: true);
}

/// window_manager reports moved and resized on `WM_EXITSIZEMOVE` after a move
/// or a resize, so only once a drag of the window or its edge ends, not for
/// one made in code.
class _ResumeAfterDrag with WindowListener {
  _ResumeAfterDrag(this.controller);

  final GaiaController controller;

  @override
  void onWindowMoved() => controller.moved();

  @override
  void onWindowResized() => controller.moved();
}

/// Hiding and minimising blur too: window_manager reports focus from
/// `WM_NCACTIVATE`.
class _TrackFocus with WindowListener {
  _TrackFocus(this.controller, this.window);

  final GaiaController controller;
  final GaiaWindow window;

  @override
  void onWindowFocus() => controller.focused.value = true;

  @override
  void onWindowBlur() {
    controller.focused.value = false;
    window.blurred();
  }

  // Minimised in window mode is still shown as far as the controller knows,
  // so muting the tickers is up to this.
  @override
  void onWindowMinimize() => controller.onScreen.value = false;

  @override
  void onWindowRestore() => controller.onScreen.value = true;

  @override
  void onWindowMaximize() => controller.onScreen.value = true;
}
