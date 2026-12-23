import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io' show FileSystemEntity, FileSystemEntityType, Process, pid;
import 'dart:isolate';
import 'dart:math' show max, min;

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;
import 'package:voyager/features/gaia/host/gaia_clipboard.dart';
import 'package:voyager/features/gaia/host/gaia_selection.dart';
import 'package:voyager/features/gaia/host/gaia_voyager_reads.dart';
import 'package:voyager/features/gaia/host/gaia_window_context.dart';
import 'package:voyager/features/gaia/tools/gaia_mcp.dart';
import 'package:win32/win32.dart';

/// One synthetic input: a key, a typed UTF-16 unit, or a mouse event.
sealed class GaiaInputEvent {
  const GaiaInputEvent();
}

class GaiaKeyEvent extends GaiaInputEvent {
  const GaiaKeyEvent(this.vk, {required this.up});

  final int vk;
  final bool up;

  @override
  bool operator ==(Object other) =>
      other is GaiaKeyEvent && other.vk == vk && other.up == up;

  @override
  int get hashCode => Object.hash(vk, up);

  @override
  String toString() => 'key(0x${vk.toRadixString(16)}, ${up ? 'up' : 'down'})';
}

class GaiaUnicodeEvent extends GaiaInputEvent {
  const GaiaUnicodeEvent(this.unit, {required this.up});

  final int unit;
  final bool up;
}

class GaiaMouseEvent extends GaiaInputEvent {
  const GaiaMouseEvent(this.flags, {this.data = 0});

  final int flags;
  final int data;
}

/// The Win32 an action needs; tests pass their own.
abstract interface class GaiaInputBackend {
  GaiaForegroundWindow? target(int gaiaPid);
  GaiaForegroundWindow? describe(int hwnd);
  int foreground();
  bool inFrontOfTarget(int hwnd, int gaiaPid);

  /// Asks for [hwnd] to come to the front; false when Windows refuses. It
  /// isn't there yet on return: [foreground] says when it is.
  bool activate(int hwnd);

  /// The top-level window at a point; clicks go only if it's the target.
  int rootAt(int x, int y);

  /// Lets the mouse through Gaia's own windows on screen, the companion's
  /// ([gaiaPid]) and the notch, to what's under them; returns those it
  /// changed, for [solid]. Only a layered window can be let through, and only
  /// one over the box [at] spans: the user's own clicks elsewhere, as on the
  /// notch's button, still land on Gaia's.
  List<int> seeThrough(int gaiaPid, List<({int x, int y})> at);

  /// Undoes [seeThrough] for [hwnds].
  void solid(List<int> hwnds);

  /// [hwnd]'s window class, which tells the taskbar from Start, and finds the
  /// border's own windows.
  String windowClass(int hwnd);
  ({int left, int top, int width, int height}) frame(int hwnd);

  /// Null when the window didn't answer in time.
  Future<GaiaWindowScan?> find(
    int hwnd, {
    required bool browser,
    required ({String name, String? type}) control,
  });

  /// Calls [act] on [hwnd]'s control named [control] at [at] through UI
  /// Automation, sending no input (GAIA_AUTONOMY_HLD.md §13.3); a scroll with
  /// no [control] scrolls the window's largest scrollable control. Null when
  /// the app didn't answer in time, by which point the call may have landed.
  Future<GaiaDirectResult?> direct(
    int hwnd, {
    required bool browser,
    required ({String name, String? type})? control,
    required ({int x, int y}) at,
    required GaiaDirectAct act,
  });

  /// Whether [hwnd] is cloaked: on another virtual desktop.
  bool cloaked(int hwnd);

  /// The visible, titled top-level windows of process [pid] or owned by
  /// [owner] ([gaiaAppWindows]).
  List<int> appWindows(int pid, int owner);

  /// [hwnd]'s owner window; 0 for none.
  int owner(int hwnd);

  /// A browser's address; null when it can't be read.
  Future<String?> address(int hwnd);

  /// What has focus in [hwnd]: whether it can't be typed into, and whether
  /// it's a text box. Null when UI Automation didn't answer in time.
  Future<GaiaFocusState?> focus(int hwnd, {required bool browser});

  /// The names of [hwnd]'s list options on screen, as an open dropdown shows
  /// them (GAIA_ROUTINES_HLD.md §15.3), and whether the browser's own list is
  /// open over the page. Null when the window didn't answer in time.
  Future<GaiaListScan?> listItems(
    int hwnd, {
    required bool browser,
    bool offscreen = false,
  });

  /// [hwnd]'s open list scrolled down by its own scroller ([gaiaScrollList]):
  /// whether it was. Null when the window didn't answer in time.
  Future<bool?> scrollList(int hwnd, {required bool browser});

  /// [hwnd]'s controls as `os_read_screen` reads them, for what a dialog says
  /// (GAIA_ROUTINES_HLD.md §15.6). Null when the window didn't answer in time.
  Future<String?> readText(int hwnd);

  /// [window]'s control at a point, by position, not name ([gaiaReadControl]):
  /// a picked field renamed for its choice (BUG-500). Null when there's none,
  /// or it didn't answer in time.
  Future<GaiaPointedControl?> controlAt(
    GaiaForegroundWindow window,
    ({int x, int y}) at,
  );
  bool modifiersDown();
  bool escapeDown();

  /// Moves when the user presses a key or a mouse button. While [watchInput]
  /// is on, that's the runner's count, which leaves out injected input, the
  /// mouse moving and the wheel. Otherwise it's `GetLastInputInfo`'s tick,
  /// which Gaia's own input and any mouse move also move, and which ticks about
  /// every 16 ms, so input in the same tick as Gaia's can't be told from it.
  int lastInput();

  /// Turns on the runner's count for [lastInput], for an Auto session: whether
  /// it's on.
  bool watchInput(bool on);

  /// How long ago the user last switched windows from the keyboard (Alt+Tab,
  /// Win+1 and the like), while [watchInput] is on; else null.
  Duration? sinceUserSwitch();
  void moveCursor(int x, int y);

  /// Where the cursor is.
  ({int x, int y}) cursorAt();
  bool get buttonsSwapped;

  /// One atomic [SendInput]; how many of [events] went in.
  int send(List<GaiaInputEvent> events);

  /// Returns once [hwnd]'s thread has pumped its messages [times] times
  /// (`WM_NULL` round trips), so has handled input sent it before; or after
  /// [limit] if it hasn't.
  Future<void> pumped(int hwnd, {required int times, required Duration limit});

  /// The windows Alt+Tab would show, front first ([gaiaListWindows]).
  List<GaiaListedWindow> listWindows();

  /// The Start menu's apps: each one's name, and the id `shell:AppsFolder`
  /// opens it by.
  Future<List<({String name, String id})>> startApps();

  /// Opens [file] as Explorer would, except that an exe needing administrator
  /// is refused rather than raising a UAC prompt. Returns the
  /// process it started, with a pid of 0 when Windows didn't say, as when an
  /// app already running takes it. Throws a [GaiaReadException] if Windows
  /// couldn't open it.
  Future<({int pid, String? exe})> launch(String file);

  /// Whether process [pid] is still running.
  bool running(int pid);

  /// Every running process's parent, by pid.
  Map<int, int> processParents();

  /// [window]'s app IDs, lowercase: its own, as Store apps' frames carry, and
  /// its process's package's.
  Set<String> appIdsOf(GaiaForegroundWindow window);

  /// What opens a file extension (".pdf"), or with [protocol] a URL scheme:
  /// its exe's name and app ID, where Windows says ([gaiaHandlerOf]).
  ({String? exe, String? appId}) handler(
    String assoc, {
    required bool protocol,
  });

  /// Where a Start menu app [id] points, if it's a shortcut
  /// ([gaiaStartAppTarget]).
  String? startAppTarget(String id);

  /// Where the `.lnk` file at [path] points ([gaiaLinkTarget]).
  String? shortcutTarget(String path);
  bool minimized(int hwnd);

  /// Brings minimized [hwnd] back, without waiting on its app.
  void restore(int hwnd);

  /// Minimizes [hwnd]; Windows brings up the next window.
  void minimize(int hwnd);

  /// Maximizes [hwnd], which brings it in front.
  void maximize(int hwnd);

  /// Moves or resizes [hwnd]'s frame, as [frame] gives it, first restoring it
  /// if it's maximized or minimized, without bringing it in front. What's
  /// left out stays as it is. False, and left alone, when it didn't come out of
  /// maximized or minimized, as a window that doesn't respond won't.
  Future<bool> place(int hwnd, {int? left, int? top, int? width, int? height});

  /// Asks [hwnd] to close, as its close button does (`WM_CLOSE`).
  void close(int hwnd);

  /// Whether process [pid] runs as administrator while Voyager doesn't. Windows
  /// then drops what Gaia sends its windows with no error (UIPI), so a move or
  /// close would look sent and do nothing (BUG-364).
  bool elevatedAboveGaia(int pid);

  /// Replaces the clipboard with [text] ([gaiaWriteClipboard]); false when
  /// another app held the clipboard.
  Future<bool> writeClipboard(String text);

  /// Every format on the clipboard ([gaiaSaveClipboard]); null when another
  /// app held it.
  GaiaSavedClipboard? saveClipboard();

  /// Puts back what [saveClipboard] saved, unless something has been copied
  /// since Gaia's last [writeClipboard].
  void restoreClipboard(GaiaSavedClipboard saved);
}

/// The `os_*` action tools (GAIA_HLD.md §15.6), answered by the main instance:
/// [plan] resolves a call into the step list the user sees, and [run] sends it.
/// Whether the chat may act at all, and Abort, are the host's `check`, which
/// runs before every step. Each refusal throws a [GaiaReadException].
class GaiaOsControl {
  GaiaOsControl({
    required this.companionPid,
    required this.exclusions,
    required this.vaultUnlocked,
    this.flash,
    this.stopFlashes,
    int? voyagerPid,
    GaiaInputBackend? backend,
    this._settle = const Duration(milliseconds: 150),
    this._leadIn = const Duration(milliseconds: 120),
    this._pace = const Duration(milliseconds: 250),
    this._modifierWait = const Duration(seconds: 3),
    this._activateWait = const Duration(seconds: 2),
    this._adoptWithin = const Duration(milliseconds: 1500),
    this._handoverWait = const Duration(seconds: 1),
    this._pauseLimit = const Duration(minutes: 5),
    this._openWait = const Duration(seconds: 10),
    this._holdLimit = const Duration(seconds: 5),
    this._pauseBefore = const Duration(seconds: 2),
    this._frontWait = const Duration(seconds: 30),
    this._controlWait = const Duration(seconds: 10),
  }) : _voyagerPid = voyagerPid ?? pid,
       _backend = backend ?? _Win32InputBackend();

  final int Function() companionPid;
  final List<String> Function() exclusions;
  final bool Function() vaultUnlocked;

  /// Plays a flash on screen (GAIA_AUTONOMY_HLD.md §6), as `gaia_flash.dart`
  /// takes it. Null for none, and then no step waits for one.
  final void Function(Map<String, Object?> flash)? flash;

  /// Ends every flash playing: a drag stopped partway, whose trail would
  /// otherwise go on to an end it never reached.
  final void Function()? stopFlashes;

  /// A session started or ended, or paused or went on: what the notch says
  /// changed (GAIA_AUTONOMY_HLD.md §4).
  void Function()? onSession;
  final int _voyagerPid;
  final GaiaInputBackend _backend;
  final Duration _settle;

  /// How long a step's flash plays before its input (§6.2), and the least
  /// time from one Auto step's start to the next (§5.6).
  final Duration _leadIn;
  final Duration _pace;
  final Duration _modifierWait;
  final Duration _activateWait;
  final Duration _adoptWithin;

  /// How long a pinned window is given to hand over to another of its
  /// process's windows: a splash may show its main window before it closes,
  /// or close first and leave another app in front a moment (BUG-362).
  final Duration _handoverWait;
  final Duration _pauseLimit;

  /// How long `os_open` waits for a window (§8.1).
  final Duration _openWait;

  /// The longest a drag holds the button (§8.4).
  final Duration _holdLimit;

  /// How long the user must have pressed nothing for a step that needs the
  /// front to bring its window there, and how long such a step waits for
  /// that (§13.4).
  final Duration _pauseBefore;
  final Duration _frontWait;

  /// How long `os_pick` waits for its option, pressing Enter a fifth of the
  /// way in, and `os_upload` for its dialog to close (GAIA_ROUTINES_HLD.md
  /// §15.3, §15.6).
  final Duration _controlWait;

  final _plans = <String, _Plan>{};
  _Active? _active;
  _Session? _session;

  /// Whether [GaiaInputBackend.lastInput] is the runner's press count, which
  /// mouse moves and Gaia's own input don't move.
  var _inputCounted = false;

  static const _reask = Duration(milliseconds: 250);
  static const _maxSteps = 20;
  static const _maxText = 2000;
  static const _charPause = Duration(milliseconds: 20);

  /// Text this long or longer is pasted: typed, it goes at about 30
  /// characters a second.
  static const _pasteFrom = kGaiaPasteFrom;

  /// How long an app is given to read a paste, once its thread has handled
  /// the keys, before the user's clipboard is put back: a browser reads it in
  /// another process. Put back after a fixed time alone, an app busy longer
  /// than that pasted the user's clipboard.
  static const _pasteRead = Duration(milliseconds: 500);

  /// The round trips that see Ctrl+V's keys and the character it makes
  /// handled, as qa/harness/Bg.cs counts them; and the longest a hung app is
  /// waited for.
  static const _pastePumps = 5;
  static const _pasteHang = Duration(seconds: 10);

  /// A drag's moves from start to end, and the pause before each and before
  /// letting go, so the app sees a drag rather than a click (§8.4).
  static const _dragMoves = 10;
  static const _dragPause = Duration(milliseconds: 30);

  /// The longest a step's mouse input is waited on to reach its window
  /// through Gaia's ([_throughGaia]).
  static const _routeWait = Duration(milliseconds: 500);

  /// How long a drag cut short waits, moved back to its start, before letting
  /// go: an app that hasn't yet seen the move takes the release where the drag
  /// had reached (BUG-359; 40 ms was enough for a WinForms trackbar).
  static const _releaseSettle = Duration(milliseconds: 50);

  /// One notch of the wheel: `WHEEL_DELTA`, which the win32 package has no name
  /// for.
  static const _wheelDelta = 120;
  static const _stuck =
      "That window didn't answer in time, or an earlier read of it is still "
      'going. Try again shortly.';

  /// The chat whose Auto turn holds the screen (GAIA_AUTONOMY_HLD.md §5.1).
  String? get sessionChat => _session?.chatId;

  /// Why the session was stopped, once it has been (§5.3).
  String? get sessionStopped => _session?.latch;

  /// The session waits while Gaia is in front (§5.2).
  bool get sessionPaused => _session?.pausedAt != null;

  /// The app a step that needs the front is waiting to use, for the user to
  /// pause first (§13.4).
  String? get sessionWaiting => _session?.waiting;

  /// Chats whose turn waits on a card, an `ask_user` question or a control
  /// card, by how many: input in their pinned window meanwhile is the user
  /// answering on the page or looking, not taking it over (BUG-473).
  final _held = <String, int>{};

  /// [chatId]'s turn starts, or stops, waiting on a card.
  void hold(String chatId, bool on) {
    final count = (_held[chatId] ?? 0) + (on ? 1 : -1);
    count > 0 ? _held[chatId] = count : _held.remove(chatId);
  }

  /// The user answered Gaia mid-run, or dragged its window (§5.2): a session
  /// waiting for its window to come back in front goes on, and its next step
  /// brings it there. Any chat's without [chatId].
  void resume([String? chatId]) {
    final session = _session;
    if (session == null || (chatId != null && session.chatId != chatId)) {
      return;
    }
    // Gaia in front now is the answer's click, seen or not: the next look
    // mustn't take it for a new pause (BUG-560).
    final front = _backend.foreground();
    if (front != 0) session.lastFront = front;
    _paused(session, null);
  }

  /// What [chatId]'s `os_*` call works on: the session's pinned window, starting
  /// the session if [auto], or null for a chat with none, which goes by what's
  /// in front as ever. Refused while another chat holds the screen, or once this
  /// turn has been stopped. [onUserStop] runs if Esc or a switch of window stops
  /// the session. Without [needsWindow], as for `os_open`, `os_focus` and
  /// `os_windows`, which find their own, a session can start with nothing to
  /// pin, and a pin that closed is null rather than refused.
  GaiaForegroundWindow? session(
    String chatId, {
    required bool auto,
    required void Function() onUserStop,
    bool needsWindow = true,
  }) {
    var session = _session;
    if (session != null && session.chatId != chatId) {
      throw GaiaReadException('Another chat is controlling the screen.');
    }
    if (session == null) {
      if (!auto) return null;
      if (_active case final active? when active.chatId != chatId) {
        throw GaiaReadException('Another chat is controlling the screen.');
      }
      final window = _backend.target(companionPid());
      if (window == null && needsWindow) {
        throw GaiaReadException(
          'There is no window to act on: nothing is open behind Gaia, or the '
          'session is locked. os_open can open one.',
        );
      }
      _inputCounted = _backend.watchInput(true);
      final front = _backend.foreground();
      final started = session = _session = _Session(
        chatId,
        window,
        onUserStop,
        lastFront: front,
        engaged: front == window?.hwnd,
        inputMark: _backend.lastInput(),
      );
      started.watch = Timer.periodic(
        const Duration(milliseconds: 20),
        (_) => _look(started),
      );
      onSession?.call();
    }
    if (session.latch case final why?) {
      throw GaiaReadException(
        '$why Nothing more can be sent this turn. End your turn; the user can '
        'ask again.',
      );
    }
    final pin = session.pin;
    final now = pin == null ? null : _backend.describe(pin.hwnd);
    if (now == null || now.pid != pin!.pid) {
      if (!needsWindow) return null;
      throw GaiaReadException(
        pin == null
            ? 'There is no window to act on yet. os_open or os_focus one.'
            : 'The window Gaia was working in closed. os_open or os_focus '
                  'another.',
      );
    }
    return session.pin = now;
  }

  /// Ends the session, or only [chatId]'s if it's that chat's: its turn is over.
  void endTurn([String? chatId]) {
    // Every turn is over: a card wait's release lost with the companion
    // can't hold off takeover in later sessions.
    if (chatId == null) _held.clear();
    final session = _session;
    if (session == null || (chatId != null && session.chatId != chatId)) return;
    session.watch?.cancel();
    _giveBackWatch?.cancel();
    _backend.watchInput(false);
    session.latch ??= 'The turn ended.';
    if (_active?.chatId == session.chatId) _active!.stop(session.latch!);
    _session = null;
    onSession?.call();
  }

  /// One look for the user stepping in (§5.2, §5.3), every 20 ms for the whole
  /// session, whatever the agent is doing. The user may work in another window
  /// meanwhile (§13.5).
  void _look(_Session session) {
    if (session.latch != null) return;
    final now = DateTime.now();
    final mark = session.inputMark;
    _noteUserInput(session, now);
    final front = _backend.foreground();
    final pin = session.pin;
    // Only the runner's count leaves out Gaia's own input.
    if (_inputCounted &&
        session.inputMark != mark &&
        front != 0 &&
        _backend.describe(front)?.pid == session.watchApp?.pid) {
      session.lastUserInApp = now;
    }
    // A press in the pinned window, already in front, is the user taking it
    // over (§13.5). Not the click that brings it there, nor during a step
    // that needs the front, nor while the turn waits on a card (BUG-473).
    if (_inputCounted &&
        session.inputMark != mark &&
        pin != null &&
        front == pin.hwnd &&
        session.lastFront == pin.hwnd &&
        !session.frontStep &&
        !_held.containsKey(session.chatId)) {
      return _userStop(
        session,
        'The user pressed a key or clicked in ${pin.app}, taking it over.',
      );
    }
    // Esc in the user's own app, closing a menu there, isn't for Gaia.
    if (_backend.escapeDown() &&
        !now.isBefore(session.ownEscapeUntil) &&
        front != 0 &&
        (front == pin?.hwnd ||
            _backend.describe(front)?.pid == companionPid())) {
      return _userStop(session, 'The user pressed Esc.');
    }
    _adoptBehind(session, now);
    final pausedAt = session.pausedAt;
    if (pausedAt != null && now.difference(pausedAt) > _pauseLimit) {
      return _userStop(session, 'Gaia stayed in front for too long.');
    }
    // Mid-switch, nothing is in front.
    if (front == 0) return;
    if (front == session.lastFront) {
      // Given back between two looks, unseen.
      if (front == session.givingBack) session.givingBack = null;
      return;
    }
    session.lastFront = front;
    if (front == session.givingBack) {
      session.givingBack = null;
      return;
    }
    if (front == session.pin?.hwnd) {
      session
        ..engaged = true
        ..handover = null;
      _paused(session, null);
      return;
    }
    final window = _backend.describe(front);
    if (window?.pid == companionPid()) {
      // The turn's first action brings the target up from behind Gaia; after
      // that, Gaia in front is the user looking at it.
      if (session.engaged) _paused(session, session.pausedAt ?? now);
      return;
    }
    _paused(session, null);
    final lastStep = session.lastStep;
    final lastUser = session.lastUserInput;
    // Later, the pinned window's own process taking over from it once it
    // closed, with no input from the user since Gaia's last step began, is
    // still Gaia's doing: a splash handing over to its main window (BUG-362).
    // Not a further window while the pin stays open, as Outlook's reminder
    // beside its main window would be.
    final stepStarted = session.stepStarted;
    final untouched =
        stepStarted != null &&
        (lastUser == null || lastUser.isBefore(stepStarted));
    final pinsApp = window != null && pin != null && window.pid == pin.pid;
    final pinClosed = pin != null && _backend.describe(pin.hwnd) == null;
    final caused =
        lastStep != null &&
        (now.difference(lastStep) <= _adoptWithin ||
            session.directCall ||
            (untouched && pinsApp && pinClosed)) &&
        (lastUser == null || now.difference(lastUser) > _adoptWithin) &&
        !_userSwitchedWithin(_adoptWithin);
    if (!caused) {
      // A splash may show its main window a moment before it closes, or close
      // first, and Windows puts another window in front until the main one
      // shows: look again, for a while, for the hand-over to finish before
      // calling it the user's.
      final handingOver = pinsApp ? !pinClosed : pinClosed;
      if (untouched && lastStep != null && pin != null && handingOver) {
        final handover = session.handover;
        final since = handover?.hwnd == pin.hwnd ? handover!.since : now;
        if (now.difference(since) <= _handoverWait) {
          session
            ..handover = (hwnd: pin.hwnd, since: since)
            ..lastFront = 0;
          return;
        }
      }
      // The user's own switch: they work there while Gaia goes on (§13.5).
      session.handover = null;
      return;
    }
    session.handover = null;
    // The taskbar and the desktop aren't windows to act in; the next step
    // brings the pin back. Start and Search are, after the Windows key (§5.5).
    if (window == null ||
        _taskbarOrDesktop.contains(_backend.windowClass(front))) {
      return;
    }
    session.pin = window;
    session.adopted = '${window.app}: ${jsonEncode(window.title)}';
    session.engaged = true;
    flash?.call({
      'kind': 'window',
      ..._rectOf(_backend.frame(front)),
      'label': window.app,
    });
  }

  /// A new window of the pinned window's app, or one it owns, within
  /// [_adoptWithin] of a step: opened by that step, maybe behind, as Windows
  /// keeps a background app's dialog from taking the front (§13.5).
  void _adoptBehind(_Session session, DateTime now) {
    final watch = session.watchApp;
    final lastStep = session.lastStep;
    if (watch == null ||
        lastStep == null ||
        (now.difference(lastStep) > _adoptWithin && !session.directCall)) {
      return;
    }
    // A window the user may have opened in that app themselves (§13.5).
    final inApp = session.lastUserInApp;
    final started = session.stepStarted;
    if (inApp != null && started != null && !inApp.isBefore(started)) return;
    if (started != null && _userSwitchedWithin(now.difference(started))) return;
    // After the user pressed anything since the step began, another window of
    // the app may be theirs, opened from elsewhere (a document from Explorer):
    // only a window the pin owns, a dialog of the step's, is Gaia's.
    final lastUser = session.lastUserInput;
    final userSince =
        started != null && lastUser != null && !lastUser.isBefore(started);
    // Past [_adoptWithin], only a held call's modal dialog: look less often.
    if (now.difference(lastStep) > _adoptWithin) {
      final looked = session.heldLook;
      if (looked != null && now.difference(looked) < _heldLookEvery) return;
      session.heldLook = now;
    }
    for (final hwnd in _backend.appWindows(watch.pid, watch.hwnd)) {
      if (!watch.known.add(hwnd) || hwnd == session.pin?.hwnd) continue;
      if (userSince && _backend.owner(hwnd) != watch.hwnd) continue;
      final window = _backend.describe(hwnd);
      if (window == null || window.pid == companionPid()) continue;
      session
        ..pin = window
        ..adopted = '${window.app}: ${jsonEncode(window.title)}';
      // The rest opened with it, not as later windows to move the pin to.
      watch.known.addAll(_backend.appWindows(watch.pid, watch.hwnd));
      final frame = _backend.frame(hwnd);
      if (_visible(window, (
        x: frame.left + frame.width ~/ 2,
        y: frame.top + frame.height ~/ 2,
      ))) {
        flash?.call({'kind': 'window', ..._rectOf(frame), 'label': window.app});
      }
      return;
    }
  }

  /// How often [_adoptBehind] looks while a held direct call keeps it going.
  static const _heldLookEvery = Duration(milliseconds: 250);

  /// What a step's new windows are told apart from (§13.5).
  void _watchApp(_Session? session, GaiaForegroundWindow window) {
    if (session == null) return;
    session.watchApp = (
      pid: window.pid,
      hwnd: window.hwnd,
      known: _backend.appWindows(window.pid, window.hwnd).toSet(),
    );
  }

  /// Whether [at] in [window] is on screen for the user to see, so a flash
  /// there marks something (§13.6).
  bool _visible(GaiaForegroundWindow window, ({int x, int y}) at) =>
      !_backend.minimized(window.hwnd) &&
      !_backend.cloaked(window.hwnd) &&
      _rootAt(at.x, at.y) == window.hwnd;

  void _paused(_Session session, DateTime? at) {
    final changed = (session.pausedAt == null) != (at == null);
    session.pausedAt = at;
    if (changed) onSession?.call();
  }

  static const _taskbars = {'Shell_TrayWnd', 'Shell_SecondaryTrayWnd'};

  static const _taskbarOrDesktop = {
    'Shell_TrayWnd',
    'Shell_SecondaryTrayWnd',
    'Progman',
    'WorkerW',
  };

  /// The border's windows (gaia_control_border.cpp). The notch's Revoke button
  /// takes clicks, so it, not what's under it, is the window at its point.
  static const _borderClass = 'VoyagerGaiaControlBorder';

  /// The input tick moved since Gaia last sent anything, so that wasn't Gaia.
  void _noteUserInput(_Session session, DateTime now) {
    final tick = _backend.lastInput();
    if (tick == session.inputMark) return;
    session.inputMark = tick;
    session.lastUserInput = now;
  }

  void _userStop(_Session session, String why) {
    session.latch = why;
    if (_active?.chatId == session.chatId) _active!.stop(why);
    session.onUserStop();
  }

  /// Resolves tool call [tool] for the card [cardId] (§15.6), and returns the
  /// card's `{window, steps}`. Nothing is sent.
  Future<Map<String, Object?>> plan(
    String chatId,
    String cardId,
    String tool,
    Map<String, Object?> arguments,
  ) async {
    final session = _session?.chatId == chatId ? _session : null;
    if (gaiaWindowlessControls.contains(tool)) {
      final step = switch (tool) {
        'os_open' => await _openStep(arguments),
        'os_focus' => await _focusStep(arguments),
        'os_window' => await _windowStep(arguments),
        _ => _clipboardStep(arguments),
      };
      final plan = _Plan(chatId, step.window, [step], session, null);
      _plans[cardId] = plan;
      return {...plan.toCard(), if (session != null) 'auto': true};
    }
    final steps = _parse(tool, arguments, auto: session != null);
    final window =
        (session != null ? session.pin : _backend.target(companionPid())) ??
        (throw GaiaReadException(
          'There is no window to act on: nothing is open behind Gaia, or the '
          'session is locked.',
        ));
    if (window.exe.isEmpty) {
      throw GaiaReadException("Gaia can't tell what app that window is.");
    }
    _checkWindow(window);
    await _checkSite(window);
    final plan = _Plan(
      chatId,
      window,
      steps,
      session,
      _backend.frame(window.hwnd),
    );
    await _resolveAll(plan, from: 0);
    _plans[cardId] = plan;
    return {...plan.toCard(), if (session != null) 'auto': true};
  }

  /// Sends card [cardId]'s next step, or with [once], all that are left. Each
  /// step first passes [check], and the window checks. Returns `{ran, steps}`,
  /// and `stopped` for why it ended early, after which the plan is gone.
  Future<Map<String, Object?>> run(
    String cardId, {
    required bool once,
    required Future<void> Function() check,
  }) async {
    final plan =
        _plans[cardId] ??
        (throw GaiaReadException('That step list is no longer waiting.'));
    if (_active != null) {
      throw GaiaReadException('Another step list is running. Try again after.');
    }
    if (_session case final other? when other.chatId != plan.chatId) {
      throw GaiaReadException('Another chat is controlling the screen.');
    }
    final session = plan.session;
    // Approving once needs every step's target shown (§15.6). In Auto nothing
    // is shown, and each step looks for its control as it comes up.
    if (session == null &&
        once &&
        plan.steps.skip(plan.next).any((step) => !step.resolved)) {
      throw GaiaReadException(
        "Some of these steps' controls aren't on screen yet, so they need "
        'approving one at a time.',
      );
    }
    final active = _active = _Active(plan.chatId);
    if (session?.latch case final why?) active.stop(why);
    // A session is already looking.
    final escape = session != null
        ? null
        : Timer.periodic(const Duration(milliseconds: 20), (_) {
            if (_backend.escapeDown()) active.stop('The user pressed Esc.');
          });
    String? stopped;
    String? dragNote;
    final activateFirst = plan.next;
    try {
      do {
        try {
          await _step(
            plan,
            active,
            check,
            // In a run approved once, Gaia comes in front only if the user
            // clicked it, which is the window changing.
            mayActivate: !once || plan.next == activateFirst,
          );
        } finally {
          session?.frontStep = false;
        }
        plan.next++;
        if (once && plan.next < plan.steps.length) {
          await Future<void>.delayed(_settle);
        }
      } while (once && plan.next < plan.steps.length);
    } on _Stopped catch (stop) {
      stopped = stop.why;
    } on GaiaReadException catch (error) {
      stopped = error.message;
    } finally {
      escape?.cancel();
      dragNote = await _releaseHeld(active);
      _active = null;
    }
    if (stopped != null && dragNote != null) stopped = '$stopped $dragNote';
    if (stopped == null && plan.next < plan.steps.length) {
      // The next step's control may be on screen now, for its approval.
      await Future<void>.delayed(_settle);
      try {
        await _resolveAll(plan, from: plan.next);
      } on GaiaReadException catch (error) {
        stopped = error.message;
      }
    }
    if (stopped != null || plan.next >= plan.steps.length) {
      _plans.remove(cardId);
    }
    return {
      'ran': plan.next,
      'stopped': ?stopped,
      'front': ?active.front,
      'unconfirmed': ?active.unconfirmed,
      'adopted': ?session?.takeAdopted(),
      if (active.notes.isNotEmpty) 'how': active.notes,
      'steps': plan.toCard()['steps'],
    };
  }

  /// Forgets a plan that won't run.
  void drop(String cardId) => _plans.remove(cardId);

  /// Ends the run in progress, or [chatId]'s if it's that chat's: Abort, Stop,
  /// the grant taken back, the companion gone. With [latch], the session's turn
  /// can send nothing more, however slowly its agent stops.
  void stop(String why, {String? chatId, bool latch = false}) {
    final session = _session;
    if (latch && session != null && session.chatId == chatId) {
      session.latch ??= why;
    }
    final active = _active;
    if (active == null || (chatId != null && active.chatId != chatId)) return;
    active.stop(why);
  }

  /// An `os_open` call (§8.1): a URL, a full path, or an installed app by its
  /// Start menu name. What it names is checked against the exclusions here,
  /// before anything launches, and again when it runs.
  Future<_Step> _openStep(Map<String, Object?> arguments) async {
    final target = switch (arguments['target']) {
      final String target when target.trim().isNotEmpty => target.trim(),
      _ => throw GaiaReadException(
        'os_open needs a target: an app, a full path or a URL.',
      ),
    };
    final _Step step;
    if (_isUrl(target)) {
      step = _Step.window(
        _Action.open,
        target,
        file: target,
        url: target,
        opener: _openerOf(target),
      );
    } else if (p.windows.isAbsolute(target)) {
      if (FileSystemEntity.typeSync(target) == FileSystemEntityType.notFound) {
        throw GaiaReadException('There is no file or folder at $target.');
      }
      // A shortcut is checked by what it opens, not by its own name.
      final extension = p.windows.extension(target).toLowerCase();
      final where = extension == '.lnk'
          ? _backend.shortcutTarget(target) ?? target
          : target;
      step = _Step.window(
        _Action.open,
        p.windows.basename(target),
        shown: where == target ? target : '$target → $where',
        file: target,
        url: _isUrl(where) ? where : null,
        exe: extension == '.exe' || extension == '.lnk'
            ? p.windows.basenameWithoutExtension(
                where.toLowerCase().endsWith('.exe') ? where : target,
              )
            : null,
        opener: _openerOf(where),
      );
    } else {
      final apps = await _backend.startApps();
      final lower = target.toLowerCase();
      var found = [
        for (final app in apps)
          if (app.name.toLowerCase() == lower) app,
      ];
      if (found.isEmpty) {
        found = [
          for (final app in apps)
            if (app.name.toLowerCase().contains(lower)) app,
        ];
      }
      if (found.isEmpty) {
        throw GaiaReadException(
          'No installed app is named ${jsonEncode(target)}. os_open takes an '
          "app's name as the Start menu shows it, a full path, or a URL with "
          'its scheme.',
        );
      }
      if (found.length > 1) {
        throw GaiaReadException(
          '${found.length} apps match ${jsonEncode(target)}: '
          '${found.take(10).map((app) => jsonEncode(app.name)).join(', ')}'
          '${found.length > 10 ? ', …' : ''}. Pass the one you mean.',
        );
      }
      final app = found.single;
      // A shortcut's target, as an AutoGenerated id has; else the id itself
      // is often the exe's path.
      final where = _backend.startAppTarget(app.id) ?? app.id;
      final opener = _openerOf(where);
      step = _Step.window(
        _Action.open,
        app.name,
        file: 'shell:AppsFolder\\${app.id}',
        url: _isUrl(where) ? where : null,
        exe: app.id.toLowerCase().endsWith('.exe')
            ? p.windows.basenameWithoutExtension(app.id)
            : app.id,
        // Its windows, or its package's, carry the id.
        opener: (exes: opener.exes, appIds: {...opener.appIds, app.id}),
      );
    }
    _checkOpen(step);
    return step;
  }

  /// A scheme of one letter is a drive.
  static bool _isUrl(String target) =>
      RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]+:').hasMatch(target);

  /// What opens [where], a URL, a path or a shell location, by the exes and
  /// app IDs its windows can be told by (§8.1).
  ({Set<String> exes, Set<String> appIds}) _openerOf(String where) {
    final lower = where.toLowerCase();
    if (lower.startsWith('::{') ||
        lower.startsWith('shell:') ||
        FileSystemEntity.isDirectorySync(where)) {
      return (exes: {'explorer'}, appIds: const {});
    }
    if (lower.endsWith('.exe')) {
      return (
        exes: {p.windows.basenameWithoutExtension(lower)},
        appIds: const <String>{},
      );
    }
    final url = _isUrl(where);
    final assoc = url
        ? where.substring(0, where.indexOf(':'))
        : p.windows.extension(where);
    if (assoc.isEmpty) return (exes: const {}, appIds: const {});
    final handler = _backend.handler(assoc, protocol: url);
    return (exes: {?handler.exe?.toLowerCase()}, appIds: {?handler.appId});
  }

  void _checkOpen(_Step step) {
    // What would open it, too: a URL whose browser is excluded opens there.
    for (final exe in {step.exe ?? '', ...step.opener.exes}) {
      if (gaiaContextExcluded(
        exclusions(),
        exe: exe,
        app: step.target!,
        url: step.url,
      )) {
        throw GaiaReadException(
          "The user has excluded that app or site, so Gaia can't open it.",
        );
      }
    }
  }

  /// An `os_focus` call (§8.2): the window [_windowOf] finds.
  Future<_Step> _focusStep(Map<String, Object?> arguments) async {
    final window = await _windowOf('os_focus', arguments['window']);
    return _Step.window(
      _Action.focus,
      '${window.app}: ${jsonEncode(window.title)}',
      window: window,
    );
  }

  /// An `os_window` call (§8.3): minimize, maximize, restore, move or close a
  /// window found as `os_focus` finds it. Voyager's own can't be closed, as
  /// it runs the tools themselves.
  Future<_Step> _windowStep(Map<String, Object?> arguments) async {
    final how = arguments['action'];
    if (how is! String ||
        !const {
          'minimize',
          'maximize',
          'restore',
          'move',
          'close',
        }.contains(how)) {
      throw GaiaReadException(
        'os_window needs an action: minimize, maximize, restore, move or '
        'close.',
      );
    }
    int? number(String key) => (arguments[key] as num?)?.toInt();
    final place = (
      left: number('left'),
      top: number('top'),
      width: number('width'),
      height: number('height'),
    );
    if (how == 'move') {
      if ((place.left == null) != (place.top == null) ||
          (place.width == null) != (place.height == null)) {
        throw GaiaReadException(
          'Pass left and top together, and width and '
          'height together.',
        );
      }
      if (place.left == null && place.width == null) {
        throw GaiaReadException(
          'move needs left and top, width and height, or all four.',
        );
      }
      if ((place.width ?? 1) < 1 || (place.height ?? 1) < 1) {
        throw GaiaReadException('width and height must be above 0.');
      }
    }
    final window = await _windowOf('os_window', arguments['window']);
    if (how == 'close' && window.pid == _voyagerPid) {
      throw GaiaReadException(
        "Voyager's window can't be closed this way: Gaia's tools run in it.",
      );
    }
    if (_backend.elevatedAboveGaia(window.pid)) {
      throw GaiaReadException(
        '${window.app} runs as administrator, and Windows blocks Gaia from '
        'minimizing, moving or closing its windows. The user can do it '
        'themselves.',
      );
    }
    return _Step.window(
      _Action.window,
      '${window.app}: ${jsonEncode(window.title)}',
      window: window,
      how: how,
      place: how == 'move' ? place : null,
    );
  }

  /// An `os_clipboard` write (§8.5). A read is answered as the screen's reads
  /// are, by `GaiaOsReads`.
  _Step _clipboardStep(Map<String, Object?> arguments) {
    if (arguments['action'] != 'write') {
      throw GaiaReadException('os_clipboard writes here; action is "write".');
    }
    final text = arguments['text'];
    if (text is! String) {
      throw GaiaReadException('os_clipboard write needs text.');
    }
    if (text.length > gaiaClipboardLimit) {
      throw GaiaReadException(
        'os_clipboard writes at most $gaiaClipboardLimit characters.',
      );
    }
    return _Step.window(_Action.clipboard, 'the clipboard', text: text);
  }

  /// The window [argument] names for [tool]: an id from `os_windows`, else an
  /// exact title, else the one whose title has those words or whose app is
  /// them. An excluded window, or Voyager's while its vault is unlocked, is
  /// matched by its id alone, and then refused. So is a browser on an
  /// excluded site, or one whose address can't be read while a site is
  /// excluded.
  Future<GaiaForegroundWindow> _windowOf(String tool, Object? argument) async {
    final asked = switch (argument) {
      final num id => '${id.toInt()}',
      final String text => text.trim(),
      _ => '',
    };
    if (asked.isEmpty) {
      throw GaiaReadException(
        "$tool needs a window: an id from os_windows, or words from its "
        'title.',
      );
    }
    final listed = [
      for (final listed in _backend.listWindows())
        if (listed.window.pid != companionPid()) listed.window,
    ];
    final id = int.tryParse(asked);
    var found = [
      for (final window in listed)
        if (window.hwnd == id) window,
    ];
    if (found.isEmpty) {
      final readable = [
        for (final window in listed)
          if (!_hidden(window) && !await _siteHidden(window)) window,
      ];
      final lower = asked.toLowerCase();
      found = [
        for (final window in readable)
          if (window.title.toLowerCase() == lower) window,
      ];
      if (found.isEmpty) {
        found = [
          for (final window in readable)
            if (window.title.toLowerCase().contains(lower) ||
                window.app.toLowerCase() == lower)
              window,
        ];
      }
    }
    if (found.isEmpty) {
      throw GaiaReadException(
        'No open window matches ${jsonEncode(asked)}. os_windows lists them.',
      );
    }
    if (found.length > 1) {
      throw GaiaReadException(
        '${found.length} windows match ${jsonEncode(asked)}: '
        '${found.map((w) => '${w.hwnd}: ${w.app} ${jsonEncode(w.title)}').join('; ')}. '
        'Pass the id of the one you mean.',
      );
    }
    final window = found.single;
    if (window.exe.isEmpty) {
      throw GaiaReadException("Gaia can't tell what app that window is.");
    }
    _checkWindow(window);
    await _checkSite(window);
    return window;
  }

  /// A window whose title `os_windows` doesn't show.
  bool _hidden(GaiaForegroundWindow window) =>
      window.exe.isEmpty ||
      gaiaContextExcluded(exclusions(), exe: window.exe, app: window.app) ||
      (window.pid == _voyagerPid && vaultUnlocked());

  /// A browser window whose title `os_windows` doesn't show either.
  Future<bool> _siteHidden(GaiaForegroundWindow window) async {
    if (!gaiaIsBrowser(window.exe) ||
        !exclusions().any((e) => e.contains('.'))) {
      return false;
    }
    try {
      await _checkSite(window);
      return false;
    } on GaiaReadException {
      return true;
    }
  }

  Future<void> _resolveAll(_Plan plan, {required int from}) async {
    for (final step in plan.steps.skip(from)) {
      // A drag has two ends to find.
      for (final end in [step, ?step.to]) {
        if (!end.aimed) continue;
        if (end.name == null) {
          if (!end.anywhere) _checkPoint(plan.window!, end.x!, end.y!);
          // Afresh each pass: a drag's own may have been cleared by its end.
          end.resolved = true;
          continue;
        }
        // One out of view is scrolled to as it runs (GAIA_ROUTINES_HLD.md
        // §15.1).
        final all = _fieldsOf(end, await _matches(plan.window!, end));
        final match = _matchOf(
          end,
          _withTwins(end, all, [
            for (final match in all)
              if (!match.offscreen) match,
          ]),
        );
        end.resolved = match != null;
        end.match = match;
        if ((end.action == _Action.type || end.action == _Action.pick) &&
            (match?.sensitive ?? false)) {
          throw GaiaReadException(
            'That is a password, card or one-time code field, which Gaia '
            'never types into.',
          );
        }
      }
      if (step.to case final to?) step.resolved &= to.resolved;
    }
  }

  /// The on-screen controls [step] names, its site checked on the way.
  Future<List<GaiaControlMatch>> _matches(
    GaiaForegroundWindow window,
    _Step step,
  ) async {
    final browser = gaiaIsBrowser(window.exe);
    final scan = await _backend.find(
      window.hwnd,
      browser: browser,
      control: (name: step.name!, type: step.type),
    );
    if (scan == null) throw GaiaReadException(_stuck);
    _checkAddress(window, scan.url, browser: browser);
    return scan.matches;
  }

  /// A browser may have gone to an excluded site since the last step.
  Future<void> _checkSite(GaiaForegroundWindow window) async {
    if (!gaiaIsBrowser(window.exe)) return;
    _checkAddress(window, await _backend.address(window.hwnd), browser: true);
  }

  /// Whether spinner [part], as a date's Year, has another part of its date
  /// beside it, a Month or Day on its row. Not so for Workday's year-only
  /// "To (Actual or Expected)", whose label is the whole date's, though the
  /// "From" year sits on the same row (BUG-583).
  Future<bool> _otherDateParts(
    GaiaForegroundWindow window,
    GaiaControlMatch part,
  ) async {
    for (final name in ['Month', 'Day', 'Year']) {
      // Not another Year, the other date's, which sits further on.
      if (name.toLowerCase() == part.name?.toLowerCase()) continue;
      final step = _Step(
        action: _Action.click,
        name: name,
        type: 'Spinner',
        x: null,
        y: null,
        button: 'left',
        doubleClick: false,
        direction: null,
        amount: 0,
        text: null,
        keys: null,
      );
      for (final match in await _matches(window, step)) {
        if (match.type == 'Spinner' &&
            match.name?.toLowerCase() == name.toLowerCase() &&
            match.top < part.bottom &&
            match.bottom > part.top &&
            max(match.left - part.right, part.left - match.right) < 300) {
          return true;
        }
      }
    }
    return false;
  }

  /// Of [all], the controls [step] names, on screen or not, those a step that
  /// types or picks means: not a question's Text and Group when its field is
  /// among them. Workday's question's button just under the window's edge
  /// otherwise left its Text and Group on screen to choose from, as for
  /// "Are you currently or have you in the past been debarred…" (BUG-582).
  /// A click goes by the name itself (§15.4).
  List<GaiaControlMatch> _fieldsOf(_Step step, List<GaiaControlMatch> all) {
    if (step.action != _Action.type && step.action != _Action.pick) return all;
    final fields = [
      for (final match in all)
        if (match.type != 'Text' && match.type != 'Group') match,
    ];
    if (fields.isEmpty) return all;
    // The question's own, in its Group, not one outside it that a label
    // also names, as Workday's footer "Save and Continue" just under the
    // last question (BUG-580, live).
    final groups = [
      for (final match in all)
        if (match.type == 'Group') match,
    ];
    final inGroup = [
      for (final field in fields)
        if (groups.any(
          (group) =>
              field.left >= group.left &&
              field.right <= group.right &&
              field.top >= group.top &&
              field.bottom <= group.bottom,
        ))
          field,
    ];
    return inGroup.isNotEmpty && inGroup.length < fields.length
        ? inGroup
        : fields;
  }

  /// [shown], those of [all] in view, or with the one a click would take, a
  /// choice others out of view share the name and type of, as a quiz's
  /// "b) False" under several questions, all of those: the one in view needn't
  /// be the one meant. Not a button: one repeated, as "Apply" at the top and
  /// bottom of a form, does the same.
  List<GaiaControlMatch> _withTwins(
    _Step step,
    List<GaiaControlMatch> all,
    List<GaiaControlMatch> shown,
  ) {
    if (step.action != _Action.click || step.x != null) return shown;
    final preferred = gaiaPreferredMatches(shown, field: false);
    if (preferred.length != 1) return shown;
    final one = preferred.single;
    if (!one.exact ||
        !const {
          'CheckBox',
          'RadioButton',
          'Group',
          'Text',
        }.contains(one.type)) {
      return shown;
    }
    final twins = [
      for (final match in all)
        if (match.exact &&
            match.type == one.type &&
            match.browserUi == one.browserUi)
          match,
    ];
    return twins.length > 1 ? twins : shown;
  }

  /// The one control [step] means. Several with no point to choose by can't be
  /// resolved, and the agent is told where they are.
  GaiaControlMatch? _matchOf(_Step step, List<GaiaControlMatch> matches) {
    matches = gaiaPreferredMatches(
      matches,
      field: step.action == _Action.type || step.action == _Action.pick,
    );
    if (matches.isEmpty) return null;
    if (step.x case final x?) {
      for (final match in matches) {
        if (x >= match.left &&
            x < match.right &&
            step.y! >= match.top &&
            step.y! < match.bottom) {
          return match;
        }
      }
      return null;
    }
    if (matches.length == 1) return matches.single;
    // A label tells apart controls sharing a name (§15.4, BUG-441).
    // Not when they share it, as a question's Yes and No (BUG-502).
    final labels = {for (final m in matches) m.label};
    // Their type tells them apart only where it differs (BUG-568).
    final types = {for (final m in matches) m.type};
    // One found by its label says its own name, as a question's Yes and No,
    // or a date's Month and Year, share its text (BUG-502).
    bool named(GaiaControlMatch m) =>
        !m.exact &&
        (m.name ?? '').contains(RegExp(r'[\p{L}\p{N}]', unicode: true));
    // The label is a text on the page, which a click by it alone lands on, and
    // a group's type is its question's group's too, as a quiz's "a) True"
    // under several questions: those go by a point.
    final byLabel = !matches.any((m) => m.type == 'Text' || m.type == 'Group');
    // Each of its own type: the type alone tells them apart, where a label
    // can be shared with controls of other names, as Lyft's "Attach" and
    // "Dropbox" both labelled "Resume/CV" (BUG-594). A point always goes with
    // this name: one alone is typing into the focus, or a click that could be
    // Submit, which a routine refuses (BUG-595).
    final pass = types.length == matches.length
        ? 'Pass this name with its type, or with x and y inside the one you '
              'mean.'
        : !matches.any((m) => m.label != null)
        ? 'Pass this name with x and y inside the one you mean.'
        : labels.length == matches.length && byLabel
        ? 'Pass the label of the one you mean as its name, with its type, or '
              'this name with x and y inside it.'
        : labels.length < matches.length && matches.any(named)
        ? 'Pass the own name of the one you mean, with x and y inside it.'
        // None has one of its own, as Ashby's date boxes (BUG-540): what one
        // holds isn't its name.
        : 'Pass this name with x and y inside the one you mean.';
    String where(GaiaControlMatch m) =>
        '${m.type}'
        '${named(m) ? ' ${jsonEncode(m.name)}' : ''}'
        '${m.label == null ? '' : ' labelled by ${jsonEncode(m.label)}'}'
        ' at ${m.left},${m.top}';
    throw GaiaReadException(
      '${matches.length} controls are named ${jsonEncode(step.name)}: '
      '${matches.map(where).join('; ')}. '
      '$pass'
      '${matches.any((m) => m.offscreen) ? " One out of view is scrolled to, so don't scroll first." : ''}',
    );
  }

  /// The control [step] means among [among], some of [matches]. Once Gaia
  /// has scrolled it, a point given for it is where it was, and another of
  /// that name may be there now, as the next question's "Select One
  /// Required" (BUG-550). It's then the one at the same [place] among
  /// [matches], those of its name in the page's order, while their number
  /// holds.
  GaiaControlMatch? _samePlace(
    _Step step,
    List<GaiaControlMatch> matches,
    ({int index, int count})? place,
    List<GaiaControlMatch> among,
  ) {
    if (step.x == null || place == null || place.index < 0) {
      return _matchOf(step, among);
    }
    if (matches.length != place.count) return null;
    final match = matches[place.index];
    return among.contains(match) ? match : null;
  }

  void _checkWindow(GaiaForegroundWindow window) {
    if (gaiaContextExcluded(
      exclusions(),
      exe: window.exe,
      app: window.app,
      url: null,
    )) {
      throw GaiaReadException(
        "The user has excluded that app or site, so Gaia can't act on it.",
      );
    }
    if (window.pid == _voyagerPid && vaultUnlocked()) {
      throw GaiaReadException(
        "Voyager's secure vault is unlocked, so Gaia can't act on Voyager's "
        'window until it locks.',
      );
    }
  }

  void _checkAddress(
    GaiaForegroundWindow window,
    String? url, {
    required bool browser,
  }) {
    if (browser &&
        url == null &&
        !gaiaIsDialog(window.hwnd) &&
        exclusions().any((e) => e.contains('.'))) {
      throw GaiaReadException(
        "Gaia couldn't read this browser's address, so can't tell whether the "
        'user has excluded the site.',
      );
    }
    if (gaiaContextExcluded(
      exclusions(),
      exe: window.exe,
      app: window.app,
      url: url,
    )) {
      throw GaiaReadException(
        "The user has excluded that app or site, so Gaia can't act on it.",
      );
    }
  }

  void _checkPoint(GaiaForegroundWindow window, int x, int y) {
    final frame = _backend.frame(window.hwnd);
    if (x < frame.left ||
        y < frame.top ||
        x >= frame.left + frame.width ||
        y >= frame.top + frame.height) {
      throw GaiaReadException(
        '$x,$y is outside ${window.app}, which is at '
        '${frame.left},${frame.top}, ${frame.width}x${frame.height}.',
      );
    }
  }

  Future<void> _step(
    _Plan plan,
    _Active active,
    Future<void> Function() check, {
    required bool mayActivate,
  }) async {
    final step = plan.steps[plan.next];
    final session = plan.session;
    if (session != null) {
      // Time to see each flash, and to react (§5.6).
      if (session.stepStarted case final last?) {
        final wait = last.add(_pace).difference(DateTime.now());
        if (wait > Duration.zero) await Future<void>.delayed(wait);
        active.throwIfStopped();
      }
      session.stepStarted = DateTime.now();
    }
    await check();
    active.throwIfStopped();
    // A direct call sends no input, so a held key changes nothing (§13.3).
    final direct = step.direct;
    if (!direct) await _waitForModifiers(active);
    if (step.action == _Action.open || step.action == _Action.focus) {
      return _bringUp(step, session, active);
    }
    if (step.action == _Action.window) return _arrange(step, session, active);
    if (step.action == _Action.clipboard) {
      await _waitWhilePaused(session, active);
      if (!await _backend.writeClipboard(step.text!)) {
        throw _Stopped(
          "Gaia couldn't set the clipboard, and left it as it was: another "
          'app may be using it. Try again shortly.',
        );
      }
      return;
    }
    GaiaForegroundWindow window;
    if (session != null) {
      // A direct step needs no front, nor waits while Gaia is there (§13.5).
      window = direct
          ? _pinned(session, active)
          : await _sessionTarget(session, active, step);
    } else {
      window = plan.window!;
      if (mayActivate) {
        await _bringInFront(window, active);
      } else {
        _inFront(window);
      }
    }
    // A run stops if the window changes (§15.6), and an hwnd can be reused.
    final now = _backend.describe(window.hwnd);
    if (now == null || now.pid != window.pid) {
      throw _Stopped('The window closed.');
    }
    _checkWindow(now);
    if (step.action == _Action.upload) {
      return _upload(window, step, active, session);
    }
    GaiaControlMatch? match;
    if (step.name == null) {
      match = null;
      await _checkSite(window);
    } else {
      match = await _onScreen(window, step, active);
    }
    active.throwIfStopped();
    if ((step.action == _Action.type || step.action == _Action.pick) &&
        (match?.sensitive ?? false)) {
      throw _Stopped(
        'That is a password, card or one-time code field, which Gaia never '
        'types into.',
      );
    }
    if (step.picks && (match?.picks ?? false)) {
      throw _Stopped(
        '${jsonEncode(step.name)} takes a choice from its list, and typed '
        'text left in it is no choice: a form can refuse it, or take it '
        'empty. Use os_pick with the option.',
      );
    }
    _watchApp(session, window);
    var flashed = false;
    if (direct) {
      final at = step.aim(_backend.frame(window.hwnd), match);
      // Only where the user can see it (§13.6); a set value arrives at once,
      // as a paste does.
      if (_visible(window, at)) {
        flashed = await _flashStep(step, window, match, active, _pasteRead);
      }
      final pageOption = _pageOption(window, step, match);
      var selectList = pageOption && await _inSelectList(window, step, match!);
      // One hidden below where Chrome's list is scrolled to is selected
      // directly too (BUG-554).
      final hidden =
          pageOption && !selectList && await _hiddenOption(window, step, at);
      if (hidden) selectList = true;
      if ((!pageOption || selectList) &&
          await _callDirect(window, step, at, active, session)) {
        if (step.action == _Action.type && !step.append) {
          await _checkTyped(window, step, at);
        }
        // Chrome's list stays open, the select holding the option: Esc
        // closes it and keeps that (BUG-537).
        if (selectList) {
          await Future<void>.delayed(_settle);
          if (hidden || _rootAt(at.x, at.y) != window.hwnd) {
            await _waitForModifiers(active);
            _inFront(window);
            _send(GaiaKeyChord.parse('Esc').events, active);
          }
        }
        await _listOpened(window, step, match, active);
        return;
      }
      // Not one a pattern can do: as real input, in front (§13.4).
      if (session != null) {
        final before = window.hwnd;
        window = await _sessionTarget(session, active, step);
        // The control and its point were found in the window before.
        if (window.hwnd != before) {
          throw _Stopped(
            'Another window took over before this step could run as input, '
            'and later calls act on it. Read the screen again.',
          );
        }
        _checkWindow(window);
      }
      await _waitForModifiers(active);
    } else if (step.lines && step.breaks) {
      // Typed, with its Tab, a line break would be Enter (BUG-504).
      throw _Stopped(_oneLine(jsonEncode(step.name)));
    }
    // As input, at a point something else may be over (BUG-501).
    if (match != null && step.aimed) {
      match = await _uncovered(window, step, match, active);
    }
    final point = step.anywhere
        ? await _anywhereAt(window, step)
        : step.aimed || step.action == _Action.scroll
        ? _pointOf(window, step, match)
        : null;
    if (!flashed) {
      await _flashStep(step, window, match, active, _typingTime(step, window));
    }
    switch (step.action) {
      case _Action.click:
        await _click(window, step, point!);
      case _Action.scroll:
        await _scroll(window, step, point!);
      case _Action.type:
        // A spinner by a date's heading, as Workday's Month by "From", is one
        // part of the date, which would get all of it (BUG-528).
        final own = match?.name;
        if (match?.type == 'Spinner' &&
            own != null &&
            !own.toLowerCase().contains(step.name!.toLowerCase()) &&
            await _otherDateParts(window, match!)) {
          throw _Stopped(
            '${jsonEncode(step.name)} labels the spinner ${jsonEncode(own)}, '
            "one part of a date. Type each part into its own spinner, by its "
            'name or its x and y, as 09 into Month and 2025 into Year.',
          );
        }
        if (step.aimed) {
          await _click(window, step, point!, plain: true);
          await Future<void>.delayed(_settle);
        }
        // A field's text is replaced, named or at x and y: selected after the
        // click, in this same step, which a click would undo
        // (GAIA_ROUTINES_HLD.md §15.5).
        final replace = step.aimed && !step.append;
        // Into a named field, or one replaced, only once it holds the focus
        // (BUG-493).
        await _checkFocus(window, text: step.name != null || replace);
        active.throwIfStopped();
        if (replace) {
          await _waitForModifiers(active);
          _inFront(window);
          _send(GaiaKeyChord.parse('Ctrl+A').events, active);
        }
        if (step.text!.isEmpty) {
          // Cleared: what's selected deleted (BUG-523).
          _send(GaiaKeyChord.parse('Delete').events, active);
        } else {
          await _type(window, step.text!, active);
        }
        // Read back by its name; one at x and y has none to find it by.
        if (replace && step.name != null) {
          await _checkTyped(window, step, point!);
        }
      case _Action.pick:
        var at = point!;
        // Workday's skills box holds its chips, the first over its middle: a
        // click there takes the chip, so it goes at the box's free right end
        // (BUG-564).
        if (match!.type == 'Edit' && gaiaIsBrowser(window.exe)) {
          bool chip(GaiaPointedControl? there) =>
              there != null &&
              there.type == 'ListItem' &&
              there.name.toLowerCase().endsWith('press delete to clear value.');
          if (chip(await _controlAt(window, at))) {
            final free = (x: match.right - 12, y: at.y);
            if (!chip(await _controlAt(window, free))) at = free;
          }
        }
        await _pick(window, step, match, at, active, session);
      case _Action.key:
        if (step.keys!.typesText) await _checkFocus(window);
        active.throwIfStopped();
        _inFront(window);
        _send(step.keys!.events, active);
      case _Action.drag:
        final to = step.to!;
        final GaiaControlMatch? toMatch;
        if (to.name == null) {
          toMatch = null;
        } else {
          toMatch = await _onScreen(window, to, active);
        }
        active.throwIfStopped();
        await _drag(
          window,
          point!,
          _pointOf(window, to, toMatch),
          match == null ? null : step.name,
          active,
        );
      // Done above.
      case _Action.open || _Action.focus || _Action.window || _Action.upload:
      case _Action.clipboard:
        break;
    }
    active.throwIfStopped();
    await _listOpened(window, step, match, active);
  }

  /// After a click on a page's button or combo box, the options of the list
  /// it opened, all of them, those out of its view too, as Workday's
  /// "Preferred Location 1" has Toronto and Vancouver below its US cities:
  /// a screenshot of the list shows only its first ones, which the agent
  /// took for all it offers (BUG-579). Only when the clicked control says
  /// its list is open: a list already on the page, or on the next one after
  /// Save and Continue, isn't its.
  Future<void> _listOpened(
    GaiaForegroundWindow window,
    _Step step,
    GaiaControlMatch? match,
    _Active active,
  ) async {
    if (step.action != _Action.click ||
        step.name == null ||
        !gaiaIsBrowser(window.exe) ||
        (match?.type != 'Button' && match?.type != 'ComboBox')) {
      return;
    }
    await Future<void>.delayed(_settle);
    final found = await _backend.find(
      window.hwnd,
      browser: true,
      control: (name: step.name!, type: step.type),
    );
    if (!(found?.matches.any((match) => match.expanded) ?? false)) return;
    final options = [
      for (final item
          in (await _backend.listItems(
                window.hwnd,
                browser: true,
                offscreen: true,
              ))?.options ??
              const <String>[])
        if (!item.toLowerCase().endsWith('press delete to clear value.')) item,
    ];
    if (options.isEmpty) return;
    const most = 100;
    active.notes.add(
      'a list shows ${options.length} option${options.length == 1 ? '' : 's'}, '
      'those out of its view included: '
      '${options.take(most).map(jsonEncode).join(', ')}'
      '${options.length > most ? ', and ${options.length - most} more' : ''}',
    );
  }

  /// How long a control scrolled into view gets to show there, looked for
  /// every [_revealPoll], and how often `os_pick` looks for its option.
  static const _revealWait = Duration(seconds: 3);

  /// The bottom part of a browser's window a page's fixed bar may cover, as
  /// Workday's footer covers about a tenth of it (BUG-501).
  static const _lowBand = 0.15;

  /// How long the tree may trail a page that moved (BUG-580).
  static const _treeLag = Duration(seconds: 1);

  /// What a hit test gives as another field, not a bar or a list's catcher.
  static const _fieldTypes = {
    'Button',
    'Edit',
    'ComboBox',
    'Spinner',
    'CheckBox',
    'RadioButton',
  };
  static const _revealPoll = Duration(milliseconds: 100);
  static const _listPoll = Duration(milliseconds: 250);

  /// At most how many times a list opened by a click is scrolled for more
  /// options (BUG-487).
  static const _maxListScrolls = 30;

  /// The on-screen control [step] names. One out of view is scrolled into it
  /// through UI Automation first, and found again (GAIA_ROUTINES_HLD.md §15.1).
  /// With [page], the page's where the browser's own list has one of that
  /// name too, as Chrome's autofill suggestions (BUG-492). With [place], it
  /// was scrolled: see [_samePlace].
  Future<GaiaControlMatch> _onScreen(
    GaiaForegroundWindow window,
    _Step step,
    _Active active, {
    bool page = false,
    ({int index, int count})? place,
  }) async {
    Future<List<GaiaControlMatch>> found() async {
      final all = _fieldsOf(step, await _matches(window, step));
      return page && all.any((match) => !match.browserUi)
          ? [
              for (final match in all)
                if (!match.browserUi) match,
            ]
          : all;
    }

    var matches = await found();
    // None at all yet, as a question an earlier step's answer adds, which
    // Workday shows a moment after: it gets the time a reveal does.
    final appear = DateTime.now().add(_revealWait);
    while (matches.isEmpty && DateTime.now().isBefore(appear)) {
      await Future<void>.delayed(_revealPoll);
      active.throwIfStopped();
      matches = await found();
    }
    // Only partly in view, as one just past the bottom edge, its middle is
    // outside the window, where no step can aim (BUG-486).
    bool inView(GaiaControlMatch match) {
      if (match.offscreen) return false;
      final frame = _backend.frame(window.hwnd);
      final at = step.aim(frame, match);
      return at.x >= frame.left &&
          at.y >= frame.top &&
          at.x < frame.left + frame.width &&
          at.y < frame.top + frame.height;
    }

    List<GaiaControlMatch> shown() => [
      for (final match in matches)
        if (inView(match)) match,
    ];
    GaiaControlMatch? ofStep(List<GaiaControlMatch> among) =>
        _samePlace(step, matches, place, among);
    if (ofStep(_withTwins(step, matches, shown())) case final match?) {
      return match;
    }
    final what = jsonEncode(step.name);
    // Given a point that none is at now, as one an earlier step of the same
    // call moved, the ones there are say so (BUG-558).
    String notThere() {
      if (step.x == null || matches.isEmpty) {
        return 'The control $what is not on screen.';
      }
      final at = [
        for (final match in matches.take(5))
          '${(match.left + match.right) ~/ 2},${(match.top + match.bottom) ~/ 2}',
      ];
      return 'No control $what is at ${step.x},${step.y} now, though '
          '${matches.length} ${matches.length == 1 ? 'is' : 'are'} on the page, '
          'at ${at.join('; ')}: an earlier step may have moved it. Read the '
          'screen again.';
    }

    final hidden =
        ofStep([
          for (final match in matches)
            if (!inView(match)) match,
        ]) ??
        (throw _Stopped(notThere()));
    place ??= (index: matches.indexOf(hidden), count: matches.length);
    final result = await _backend.direct(
      window.hwnd,
      browser: gaiaIsBrowser(window.exe),
      control: (name: step.name!, type: step.type),
      at: step.aim(_backend.frame(window.hwnd), hidden),
      act: (
        kind: GaiaDirectKind.reveal,
        text: null,
        direction: null,
        amount: 0,
        replace: false,
      ),
    );
    if (result == null || result.miss == GaiaDirectMiss.busy) {
      throw _Stopped(_stuck);
    }
    if (result.miss != null) {
      throw _Stopped(
        "The control $what is out of view, and Gaia couldn't scroll to it. "
        'os_scroll toward it, then try again.',
      );
    }
    final until = DateTime.now().add(_revealWait);
    while (true) {
      await Future<void>.delayed(_revealPoll);
      active.throwIfStopped();
      matches = await found();
      if (ofStep(shown()) case final match?) {
        active.notes.add('scrolled $what into view');
        return match;
      }
      if (DateTime.now().isAfter(until)) {
        // UI Automation can go on calling a control offscreen once it's in
        // view: it's taken where what's at its point is it (BUG-521).
        final frame = _backend.frame(window.hwnd);
        for (final match in step.x == null ? matches : [?ofStep(matches)]) {
          final at = step.aim(frame, match);
          if (at.x < frame.left ||
              at.y < frame.top ||
              at.x >= frame.left + frame.width ||
              at.y >= frame.top + frame.height) {
            continue;
          }
          final there = await _controlAt(window, at);
          // Not a document around it: the page shows there, not the control.
          if (there != null &&
              there.type != 'Document' &&
              gaiaPartOfField(there, match, step: step.name)) {
            active.notes.add('scrolled $what into view');
            return match;
          }
        }
        throw _Stopped(
          'The control $what is still out of view after Gaia '
          'scrolled to it.',
        );
      }
    }
  }

  /// [match], in view, with nothing over the point [step] aims at, which is
  /// where input for it lands (BUG-501). A page's bar fixed over its edge, as
  /// Workday's footer with Save and Continue, can cover a field that UI
  /// Automation says is in view. One in the window's bottom band, or with
  /// something at that point that isn't the control or a part of it, is
  /// scrolled a third of the way down and found again. Still covered, the step
  /// stops rather than click the bar.
  Future<GaiaControlMatch> _uncovered(
    GaiaForegroundWindow window,
    _Step step,
    GaiaControlMatch match,
    _Active active, {
    bool again = false,
  }) async {
    if (!gaiaIsBrowser(window.exe)) return match;
    Future<GaiaPointedControl?> cover(GaiaControlMatch match) =>
        _coverAt(window, step, match);

    Future<bool> covered(GaiaControlMatch match) async =>
        await cover(match) != null;

    // Chrome's hit test goes by the page's tree, not by what's drawn on top,
    // and gave a field under a footer like Workday's as the field itself
    // (BUG-501's fixture, Chrome 2026-11-29): one in the window's
    // bottom band is scrolled up anyway, as far as the page lets it go.
    // So is one under the taskbar, auto-hidden but shown over the window's
    // bottom, as for a button flashing on it (BUG-555).
    bool low(GaiaControlMatch match) {
      final frame = _backend.frame(window.hwnd);
      final at = step.aim(frame, match);
      return at.y >= frame.top + frame.height * (1 - _lowBand) ||
          _taskbars.contains(_backend.windowClass(_rootAt(at.x, at.y)));
    }

    var first = await cover(match);
    // A page still moving, as a question the answer before showed above it or
    // a scroll still running, gave the control where it was: what's at its
    // point is then something else. Found again until it holds still, it's
    // judged where it stays (BUG-553).
    if (first != null) {
      match = await _still(window, step, match, active);
      first = await cover(match);
      // Another field at its point, as the visa type Workday adds above the
      // next question on an answer: the tree can trail what's drawn there,
      // and still give the field where the new one now is. Looked at again
      // for a moment, it moves on (BUG-580).
      final until = DateTime.now().add(_treeLag);
      while (first != null &&
          _fieldTypes.contains(first.type) &&
          DateTime.now().isBefore(until)) {
        await Future<void>.delayed(_revealPoll);
        active.throwIfStopped();
        match = await _onScreen(window, step, active);
        first = await cover(match);
      }
    }
    if (!low(match) && first == null) return match;
    final what = jsonEncode(step.name);
    // A list left open by the field before, as a typeahead's suggestions
    // under the City just typed, over the next field: Esc closes it, as a
    // person would (BUG-549). So does any page list open, as Workday's,
    // whose catcher over the page the hit test gives as the form's Group, or
    // only once the field's scrolled clear of the bottom band (BUG-581).
    if ((first != null && (first.type == 'ListItem' || first.type == 'List')) ||
        ((await _backend.listItems(window.hwnd, browser: true))?.options.any(
              (item) =>
                  !item.toLowerCase().endsWith('press delete to clear value.'),
            ) ??
            false)) {
      await _waitForModifiers(active);
      _inFront(window);
      _send(GaiaKeyChord.parse('Esc').events, active);
      await Future<void>.delayed(_settle);
      final now = await _onScreen(window, step, active);
      if (!low(now) && !await covered(now)) {
        active.notes.add('closed the list open over $what with Esc');
        return now;
      }
    }
    // Scrolled, it's found by its place, not by a point given (BUG-550),
    // among the matches _onScreen finds it in (BUG-582).
    final all = _fieldsOf(step, await _matches(window, step));
    final place = (
      index: all.indexWhere(
        (m) =>
            m.left == match.left &&
            m.top == match.top &&
            m.right == match.right &&
            m.bottom == match.bottom,
      ),
      count: all.length,
    );
    final result = await _backend.direct(
      window.hwnd,
      browser: true,
      control: (name: step.name!, type: step.type),
      at: step.aim(_backend.frame(window.hwnd), match),
      act: (
        kind: GaiaDirectKind.clear,
        text: null,
        direction: null,
        amount: 0,
        replace: false,
      ),
    );
    if (result == null || result.miss == GaiaDirectMiss.busy) {
      throw _Stopped(_stuck);
    }
    var now = match;
    if (result.miss == null) {
      final until = DateTime.now().add(_revealWait);
      while (DateTime.now().isBefore(until)) {
        await Future<void>.delayed(_revealPoll);
        active.throwIfStopped();
        now = await _onScreen(window, step, active, place: place);
        if (!low(now) && !await covered(now)) {
          active.notes.add(
            "scrolled $what up from the window's edge, clear of what a page "
            'can fix over it',
          );
          return now;
        }
      }
    }
    // Low only, at a page's end: nothing seen over it.
    var there = await cover(now);
    if (there == null) return now;
    // Not moved by the scroll, as for a pick just as Workday closed the list
    // of the one before, whose catcher holds the page still for a moment: the
    // whole check once more, after it (BUG-586).
    if (!again && now.top == match.top && now.left == match.left) {
      await Future<void>.delayed(_treeLag);
      active.throwIfStopped();
      return _uncovered(
        window,
        step,
        await _onScreen(window, step, active, place: place),
        active,
        again: true,
      );
    }
    // Another field there, as the one Workday adds above it on the answer
    // before: the tree trailed the page, which moved the field on. Found
    // again where it is now, it's judged there, once (BUG-580).
    if (!again && _fieldTypes.contains(there.type)) {
      final until = DateTime.now().add(_treeLag);
      while (DateTime.now().isBefore(until)) {
        await Future<void>.delayed(_revealPoll);
        active.throwIfStopped();
        final moved = await _onScreen(window, step, active);
        if (moved.top != now.top || moved.left != now.left) {
          return _uncovered(window, step, moved, active, again: true);
        }
      }
    }
    // What was there says why, should a stop come with nothing over it (x7),
    // and where both are, should it be the field moved since (BUG-553).
    throw _Stopped(
      'Something on the page covers $what where Gaia would click it '
      '(UI Automation gives ${there.type}'
      '${there.name.isEmpty ? '' : ' ${jsonEncode(there.name)}'} '
      '[${there.left},${there.top} ${there.width}x${there.height}] there, '
      'over it at [${now.left},${now.top} ${now.right - now.left}x'
      '${now.bottom - now.top}]), as '
      "a bar fixed over the window's edge, and Gaia couldn't scroll it clear. "
      'os_scroll so it sits clear of the bar, then try again.',
    );
  }

  /// What's at the point [step] aims at in [match] when it isn't the control
  /// ([gaiaPartOfField]); null when it is, or when unknown.
  Future<GaiaPointedControl?> _coverAt(
    GaiaForegroundWindow window,
    _Step step,
    GaiaControlMatch match,
  ) async {
    final at = step.aim(_backend.frame(window.hwnd), match);
    var there = await _controlAt(window, at);
    // Chrome may answer nothing at first, as for a field under Rivian's sticky
    // header on iCIMS: one more look before it's taken as clear (BUG-563).
    if (there == null) {
      await Future<void>.delayed(_revealPoll);
      there = await _controlAt(window, at);
    }
    return there == null || gaiaPartOfField(there, match, step: step.name)
        ? null
        : there;
  }

  /// [match] found again, by its place among [step]'s matches, until two looks
  /// [_revealPoll] apart agree, for up to [_revealWait] (BUG-553).
  Future<GaiaControlMatch> _still(
    GaiaForegroundWindow window,
    _Step step,
    GaiaControlMatch match,
    _Active active,
  ) async {
    final all = _fieldsOf(step, await _matches(window, step));
    final place = (index: all.indexOf(match), count: all.length);
    final until = DateTime.now().add(_revealWait);
    var last = match;
    while (DateTime.now().isBefore(until)) {
      await Future<void>.delayed(_revealPoll);
      active.throwIfStopped();
      final now = await _onScreen(window, step, active, place: place);
      if (now == last) return now;
      last = now;
    }
    return last;
  }

  /// A list's [item] at [match] scrolled into its list through UI
  /// Automation and found again, so a click lands on it: one cut off by the
  /// list's edge, as the last option a Workday list shows, takes no click
  /// (BUG-506). [match] when it can't be.
  Future<GaiaControlMatch> _intoList(
    GaiaForegroundWindow window,
    _Step item,
    GaiaControlMatch match,
    _Active active,
  ) async {
    final result = await _backend.direct(
      window.hwnd,
      browser: gaiaIsBrowser(window.exe),
      control: (name: item.name!, type: item.type),
      at: item.aim(_backend.frame(window.hwnd), match),
      act: (
        kind: GaiaDirectKind.reveal,
        text: null,
        direction: null,
        amount: 0,
        replace: false,
      ),
    );
    if (result == null || result.miss != null) return match;
    final until = DateTime.now().add(_revealWait);
    var now = match;
    while (DateTime.now().isBefore(until)) {
      await Future<void>.delayed(_revealPoll);
      active.throwIfStopped();
      now =
          _matchOf(item, [
            for (final match in await _matches(window, item))
              if (!match.offscreen && !match.browserUi) match,
          ]) ??
          now;
      if (await _coverAt(window, item, now) == null) break;
    }
    return now;
  }

  /// The wheel turned down over a list's [option] on screen, as a person
  /// scrolls a list whose scroller UI Automation doesn't reach (BUG-506).
  /// Whether it was.
  Future<bool> _wheelList(
    GaiaForegroundWindow window,
    String option,
    _Active active,
  ) async {
    final item = _Step(
      action: _Action.scroll,
      name: option,
      type: 'ListItem',
      x: null,
      y: null,
      button: 'left',
      doubleClick: false,
      direction: 'down',
      amount: 3,
      text: null,
      keys: null,
    );
    final match = _matchOf(item, [
      for (final match in await _matches(window, item))
        if (!match.offscreen && !match.browserUi) match,
    ]);
    if (match == null) return false;
    active.throwIfStopped();
    await _waitForModifiers(active);
    await _scroll(window, item, item.aim(_backend.frame(window.hwnd), match));
    return true;
  }

  /// A list a failed pick left open closed with Esc, as a person would, so
  /// the next step doesn't find it over its field (BUG-507).
  Future<void> _closeList(GaiaForegroundWindow window, _Active active) async {
    final open = await _backend.listItems(
      window.hwnd,
      browser: gaiaIsBrowser(window.exe),
    );
    if (open == null || open.options.isEmpty) return;
    await _waitForModifiers(active);
    _inFront(window);
    _send(GaiaKeyChord.parse('Esc').events, active);
    await Future<void>.delayed(_settle);
  }

  /// [step]'s control as it is now: the one at [at] where several match; null
  /// when it's gone. [atOnly] when none at [at] isn't it, whatever else
  /// matches, as for a picked field renamed for its choice (BUG-500). Only
  /// controls of [type], given one. Not a group around it, as a Workday
  /// question's, named as the question with its star.
  Future<GaiaControlMatch?> _fieldAt(
    GaiaForegroundWindow window,
    _Step step,
    ({int x, int y}) at, {
    bool atOnly = false,
    String? type,
  }) async {
    final shown = [
      for (final match in await _matches(window, step))
        if (!match.offscreen &&
            match.type != 'Group' &&
            (type == null || match.type == type))
          match,
    ];
    for (final match in shown) {
      if (at.x >= match.left &&
          at.x < match.right &&
          at.y >= match.top &&
          at.y < match.bottom) {
        return match;
      }
    }
    return !atOnly && shown.length == 1 ? shown.single : null;
  }

  /// What the field picked at [at] holds now (BUG-500): the control still
  /// going by [step]'s name there, else whatever is there. A Workday dropdown
  /// is renamed for its choice ("Yes Required"), and its old name then finds
  /// the next question's, or the question's text. Null when unknown. A box
  /// typed into, of type [typedBox], keeps its name, and is found where its
  /// choices pushed it, as Workday's skills box below its chips (BUG-529).
  Future<String?> _pickedAt(
    GaiaForegroundWindow window,
    _Step step,
    ({int x, int y}) at, {
    String? typedBox,
  }) async {
    if ((await _fieldAt(
          window,
          step,
          at,
          atOnly: typedBox == null,
          type: typedBox,
        ))?.text
        case final text?) {
      return text;
    }
    final there = await _controlAt(window, at);
    // Nor is a form's frame there the field, as Greenhouse's embedded in
    // Lucid's page, whose value is its address (BUG-532).
    if (there == null || there.sensitive || there.type == 'Document') {
      return null;
    }
    // A box's name isn't what it holds, nor is the name of a list of the
    // choices shown beside it, as Workday's "items selected" (BUG-513).
    return there.type == 'Edit' ||
            there.type == 'ComboBox' ||
            there.type == 'List'
        ? there.value ?? ''
        : there.value ?? there.name;
  }

  /// A named field's text, as typed to replace it, read back
  /// (GAIA_ROUTINES_HLD.md §15.5): what it holds if that's something else.
  Future<void> _checkTyped(
    GaiaForegroundWindow window,
    _Step step,
    ({int x, int y}) at,
  ) async {
    // Tab moves on to another field.
    if (step.text!.contains('\t')) return;
    await Future<void>.delayed(_settle);
    final held = (await _fieldAt(window, step, at))?.text;
    if (held == null || gaiaTypedMatches(step.text!, held)) return;
    throw _Stopped(
      '${jsonEncode(step.name)} holds ${jsonEncode(gaiaCut(held, 200))} after '
      'typing, not the text sent. Read it, then type it again.',
    );
  }

  /// An `os_pick` (GAIA_ROUTINES_HLD.md §15.3) of [step]'s option in [field],
  /// at [at]: typed into, or clicked to open its list, the best option clicked,
  /// and the field read back. Once more if it doesn't hold the option, then it
  /// stops with what it holds and the options seen.
  Future<void> _pick(
    GaiaForegroundWindow window,
    _Step step,
    GaiaControlMatch field,
    ({int x, int y}) at,
    _Active active,
    _Session? session,
  ) async {
    final option = step.text!;
    final what = jsonEncode(step.name);
    // A date's Month, Day and Year boxes on Workday: no list (BUG-509).
    if (field.type == 'Spinner') {
      throw _Stopped(
        '$what is a spinner, which has no list: type its number with os_type, '
        'as 09 for September.',
      );
    }
    // Already chosen, its chip in the box, as Workday's "Job Board, press
    // delete to clear value." kept from a saved draft: a search for it may not
    // list it again, and a click on it would take it off (BUG-548).
    if (field.type == 'Edit' && gaiaIsBrowser(window.exe)) {
      final chip = _Step(
        action: _Action.click,
        name: '$option, press delete to clear value.',
        type: 'ListItem',
        x: null,
        y: null,
        button: 'left',
        doubleClick: false,
        direction: null,
        amount: 0,
        text: null,
        keys: null,
      );
      if ((await _matches(window, chip)).any(
        (match) =>
            match.type == 'ListItem' &&
            match.left >= field.left &&
            match.right <= field.right &&
            match.top >= field.top &&
            match.bottom <= field.bottom,
      )) {
        active.notes.add('$what already holds ${jsonEncode(option)}');
        return;
      }
    }
    // A box lists what matches what's typed; anything else opens its list on a
    // click. So does a native select, which Chrome calls a ComboBox too, but
    // whose focus isn't a text box: typing there would change its choice by
    // its type-ahead (BUG-493).
    final box = field.type == 'Edit' || field.type == 'ComboBox';
    // Its list already open, as the agent's os_click leaves it, would close on
    // the click that should open it, and the option would be waited for in
    // vain: closed first (BUG-559). So is a page's list open from a button,
    // its own or another field's, as Workday's, whose options would be taken
    // for this one's and whose catcher over the page takes the click
    // (BUG-576).
    if ((field.type == 'ComboBox' && field.expanded) ||
        (!box &&
            gaiaIsBrowser(window.exe) &&
            ((await _backend.listItems(
                  window.hwnd,
                  browser: true,
                ))?.options.any(
                  (item) => !item.toLowerCase().endsWith(
                    'press delete to clear value.',
                  ),
                ) ??
                false))) {
      await _waitForModifiers(active);
      _inFront(window);
      _send(GaiaKeyChord.parse('Esc').events, active);
      await Future<void>.delayed(_settle);
    }
    bool? typed;
    final seen = <String>{};
    String options() => seen.isEmpty
        ? 'No options showed.'
        : 'Options seen: ${seen.take(20).map(jsonEncode).join(', ')}.';
    String? held;
    // The reopen below gets a round of its own, not the retry's.
    var rounds = 2;
    var moved = false;
    for (var round = 0; round < rounds; round++) {
      await _click(window, step, at, plain: true);
      await Future<void>.delayed(_settle);
      // Moved down from under the click, as Workday's next question when
      // the answer before adds a follow-up a moment later: the click opened
      // the follow-up's list. Closed, the field is clicked where it is now,
      // once (BUG-580).
      if (!moved && !box && gaiaIsBrowser(window.exe)) {
        if (await _movedFrom(window, step, at) case final now?) {
          moved = true;
          await _waitForModifiers(active);
          _inFront(window);
          _send(GaiaKeyChord.parse('Esc').events, active);
          await Future<void>.delayed(_settle);
          at = now;
          rounds++;
          continue;
        }
      }
      if (box && (typed ?? true)) {
        // An edit box is typed into or not at all; the kind of a combo box is
        // what its focus is, decided on the first click.
        typed ??= field.type == 'Edit' || (await _checkFocus(window)).editable;
        if (typed) {
          await _typeOption(window, step, at, active);
        }
      }
      typed ??= false;
      String? picked;
      try {
        picked = await _option(
          window,
          step,
          at,
          seen,
          active,
          session,
          enter: typed,
          // A click that didn't take may have missed an option at the list's
          // edge (BUG-506).
          reveal: round > 0,
          untypedBox: box && !typed,
          field: field,
        );
      } on _TypeInstead {
        // Its focus took text only after the first look (BUG-518).
        typed = true;
        await _typeOption(window, step, at, active);
        picked = await _option(
          window,
          step,
          at,
          seen,
          active,
          session,
          enter: true,
          field: field,
        );
      }
      // Scrolled by its list, as Greenhouse's React-Select scrolls the page to
      // show its menu: read where the field is now, and a retry clicks it
      // there, not the field that took its place (BUG-588); with no option
      // matching, what was typed is read there, and taken out (BUG-592).
      if (field.type == 'ComboBox') {
        if (await _movedFrom(window, step, at) case final now?) at = now;
      }
      // A list already open closes on the click: once more (BUG-487).
      if (picked == null && !typed && seen.isEmpty && round == 0) {
        rounds++;
        continue;
      }
      if (picked == null) {
        var now = (await _fieldAt(window, step, at))?.text;
        // A plain text box, as Workday's "School or University" on
        // Salesforce's form: no search placeholder, no list, and it holds
        // the option as typed (BUG-575).
        if (typed &&
            field.type == 'Edit' &&
            !field.picks &&
            seen.isEmpty &&
            now?.trim().toLowerCase() == option.trim().toLowerCase()) {
          active.notes.add(
            'typed ${jsonEncode(option)} into $what, which showed no list: '
            'it takes text as typed',
          );
          return;
        }
        // Typed, and nothing matched, as "Bachelor of Computer Science" in
        // Greenhouse's Degree, whose list then says only "No options": what
        // was typed is taken out again, key by key (Backspace in an empty
        // React-Select multi-select takes off its last choice), and the
        // options its list shows then are said, so the next pick can name
        // one of them (BUG-578). So too when what was typed is inside other
        // options, as "No" in "another employer" on SpaceX's Employment
        // History: those are only the ones it matched (BUG-593).
        var cleared = false;
        if (typed &&
            now != null &&
            now.isNotEmpty &&
            gaiaTypedMatches(option, now)) {
          await _waitForModifiers(active);
          _inFront(window);
          _send([
            ...GaiaKeyChord.parse('End').events,
            for (var i = 0; i < now.length; i++)
              ...GaiaKeyChord.parse('Backspace').events,
          ], active);
          await Future<void>.delayed(_settle);
          seen
            ..clear()
            ..addAll([
              for (final item
                  in (await _backend.listItems(
                        window.hwnd,
                        browser: gaiaIsBrowser(window.exe),
                      ))?.options ??
                      const <String>[])
                if (!item.toLowerCase().endsWith(
                  'press delete to clear value.',
                ))
                  item,
            ]);
          now = (await _fieldAt(window, step, at))?.text;
          cleared = now?.isEmpty ?? false;
        }
        await _closeList(window, active);
        throw _Stopped(
          [
            if (gaiaOptionsWith(option, seen.toList()).length > 1 &&
                gaiaBestOption(option, seen.toList()) == null)
              'Several options have ${jsonEncode(option)} in them, so none '
                  'was picked for $what.'
            else
              'No option with ${jsonEncode(option)} showed for $what within '
                  '${_controlWait.inSeconds} seconds.',
            if (cleared)
              'What was typed was taken out again: with nothing typed, its '
                  'list shows the options below. Pick one of them by its '
                  'name.'
            else if (now != null)
              'It holds ${jsonEncode(gaiaCut(now, 200))}.',
            options(),
          ].join(' '),
        );
      }
      // The box took it itself, which says so: nothing to read back (BUG-552).
      if (active.notes.lastOrNull ==
          '$what took ${jsonEncode(option)} itself') {
        return;
      }
      // A list searched loosely, as Workday's skills, may show only names
      // with the option inside, as "Symbian C++" for C++ (BUG-529).
      // Said without the state Workday's checkbox options carry in their
      // names, as "Computer Science not checked".
      final named = picked.replaceFirst(
        RegExp(r' (not )?checked$', caseSensitive: false),
        '',
      );
      if (!gaiaDecodeEntities(
        picked,
      ).trim().toLowerCase().startsWith(option.trim().toLowerCase())) {
        active.notes.add(
          'picked ${jsonEncode(named)} for ${jsonEncode(option)}, the nearest '
          "the list showed: if it isn't the one meant, remove it",
        );
      }
      await Future<void>.delayed(_settle);
      held = await _pickedAt(
        window,
        step,
        at,
        typedBox: typed ? field.type : null,
      );
      // Gone or emptied, it shows its choice elsewhere, as a chip beside the
      // box. Not a combo box, which shows its own (BUG-559).
      if (held == null || (held.isEmpty && field.type != 'ComboBox')) {
        active.notes.add(
          'picked ${jsonEncode(named)} for $what, which shows it outside the '
          'field, so read it to check',
        );
        return;
      }
      if (held.toLowerCase().contains(option.toLowerCase())) return;
      // Its input left empty, the choice drawn over it as a text, as
      // Greenhouse's on Lucid's page (BUG-569).
      if (held.isEmpty &&
          field.type == 'ComboBox' &&
          await _shownOver(window, picked, at)) {
        return;
      }
    }
    await _closeList(window, active);
    throw _Stopped(
      '$what holds ${jsonEncode(gaiaCut(held!, 200))} after picking '
      '${jsonEncode(option)} twice. ${options()}',
    );
  }

  /// Where [step]'s field is now, when it's no longer at [at] and is the only
  /// one of its name on screen; null when it's still there, or can't be told.
  Future<({int x, int y})?> _movedFrom(
    GaiaForegroundWindow window,
    _Step step,
    ({int x, int y}) at,
  ) async {
    final shown = [
      for (final match in _fieldsOf(step, await _matches(window, step)))
        if (!match.offscreen) match,
    ];
    if (shown.length != 1) return null;
    final field = shown.single;
    if (at.x >= field.left &&
        at.x < field.right &&
        at.y >= field.top &&
        at.y < field.bottom) {
      return null;
    }
    return step.aim(_backend.frame(window.hwnd), field);
  }

  /// Whether a text named [picked] is on the row of the field picked at [at],
  /// within 150 pixels: a combo box showing its choice over an empty input
  /// (BUG-569); a multi-select's chip, as Greenhouse's "Man" for "How would
  /// you describe your gender identity? (mark all that apply)", which takes
  /// the input's place and moves it on (BUG-573); or, a phone's country box,
  /// its option's dial code only, as "+" "1" for "Canada +1".
  Future<bool> _shownOver(
    GaiaForegroundWindow window,
    String picked,
    ({int x, int y}) at,
  ) async {
    Future<List<GaiaControlMatch>> texts(String name) async => [
      for (final match in await _matches(
        window,
        _Step(
          action: _Action.click,
          name: name,
          type: 'Text',
          x: null,
          y: null,
          button: 'left',
          doubleClick: false,
          direction: null,
          amount: 0,
          text: null,
          keys: null,
        ),
      ))
        if (match.type == 'Text' && match.top <= at.y && match.bottom >= at.y)
          match,
    ];
    bool near(GaiaControlMatch match) =>
        match.left - at.x < 150 && at.x - match.right < 150;
    if ((await texts(picked)).any(near)) return true;
    final code = RegExp(r'\+(\d+)$').firstMatch(picked.trim())?[1];
    if (code == null) return false;
    return (await texts(code)).any(near);
  }

  /// [step]'s option pasted into its box at [at] (typed where the clipboard
  /// can't be had), replacing what it holds,
  /// once the focus is in a text box (BUG-493), and read back: a box that
  /// re-renders on its first key keeps only some of it, and the rest goes
  /// elsewhere, so it's clicked and typed once more (BUG-495). What it holds
  /// then is said if no option shows.
  Future<void> _typeOption(
    GaiaForegroundWindow window,
    _Step step,
    ({int x, int y}) at,
    _Active active,
  ) async {
    final option = step.text!;
    for (var tries = 0; ; tries++) {
      // A click can leave the focus where the page last put it, as Workday's
      // skills box on a chip just after another was deleted: once more
      // (BUG-534).
      if (tries == 0 && !(await _checkFocus(window)).editable) {
        await _click(window, step, at, plain: true);
        await Future<void>.delayed(_settle);
      }
      await _checkFocus(window, text: true);
      active.throwIfStopped();
      await _waitForModifiers(active);
      // What it holds deleted key by key, not by Ctrl+A, on which Workday's
      // search boxes move the focus to their list, losing what's sent next
      // (BUG-529). Ctrl+A only when it can't be read.
      final had = (await _fieldAt(window, step, at))?.text;
      _inFront(window);
      if (had == null) {
        _send(GaiaKeyChord.parse('Ctrl+A').events, active);
      } else if (had.isNotEmpty) {
        _send([
          ...GaiaKeyChord.parse('End').events,
          for (var i = 0; i < had.length; i++)
            ...GaiaKeyChord.parse('Backspace').events,
        ], active);
      }
      // Pasted, as one input (BUG-517).
      if (window.console || !await _paste(window, option, active)) {
        await _type(window, option, active);
      }
      await Future<void>.delayed(_settle);
      final now = await _fieldAt(window, step, at);
      final held = now?.text;
      if (held == null || gaiaTypedMatches(option, held) || tries == 1) return;
      // A combo box that opened a search box of its own, as iCIMS's "— Type
      // to Search —", which took the text: the box still shows its choice,
      // and a click on it would close its list (BUG-556).
      if (now!.type == 'ComboBox' && held == had) return;
      active.throwIfStopped();
      await _click(window, step, at, plain: true);
      await Future<void>.delayed(_settle);
    }
  }

  /// Waits up to [_controlWait] for a list option with [step]'s option in its
  /// name, and clicks the best ([gaiaBestOption]); its name, or null when none
  /// showed. With [enter], a field still focused with none showing a fifth of
  /// the way in gets Enter, once, from Gaia: some search fields run only on
  /// it. An option under another window of the app's, as a browser's list for
  /// a native select, is selected through UI Automation; one that can't be
  /// gets that window, as Chrome's address popup, sent Esc, once
  /// (GAIA_ROUTINES_HLD.md §15.3). Each name is added to [seen].
  Future<String?> _option(
    GaiaForegroundWindow window,
    _Step step,
    ({int x, int y}) at,
    Set<String> seen,
    _Active active,
    _Session? session, {
    required bool enter,
    bool reveal = false,
    bool untypedBox = false,
    GaiaControlMatch? field,
  }) async {
    final browser = gaiaIsBrowser(window.exe);
    var hiddenLooked = false;
    var offscreenLooked = false;
    var started = DateTime.now();
    // Not in a combo box, whose list shows as it's typed into: React-Select
    // leaves an Enter with no option to the form, which sends it, as
    // Greenhouse's on Lucid's page did (BUG-577).
    var entered = !enter || field?.type == 'ComboBox';
    var escaped = false;
    // A long list shows only some of its options (BUG-487): one opened by a
    // click is scrolled on while it shows new ones.
    var scrolls = 0;
    var listEnded = enter;
    DateTime? scrolledAt;
    List<String>? beforeScroll;
    final chip = '${step.text!}, press delete to clear value.'.toLowerCase();
    int? chips;
    while (true) {
      final listed =
          await _backend.listItems(window.hwnd, browser: browser) ??
          (throw _Stopped(_stuck));
      // Chosen by the box itself, as Workday's "How Did You Hear About Us?"
      // takes its only match on Enter and lists its categories again: a new
      // chip with the option's name shows it (BUG-552).
      final shown = listed.options.where((item) => item.toLowerCase() == chip);
      chips ??= shown.length;
      if (shown.length > chips) {
        active.notes.add(
          '${jsonEncode(step.name)} took ${jsonEncode(step.text)} itself',
        );
        return step.text;
      }
      // A chosen value's chip, as Workday's "University of Waterloo, press
      // delete to clear value.", is another field's, not an option (BUG-520).
      final items = [
        for (final item in listed.options)
          if (!item.toLowerCase().endsWith('press delete to clear value.'))
            item,
      ];
      seen.addAll(items);
      // Several with it inside and none the one, among all it has shown: not
      // one of them, and no wait for another once the list has ended
      // (BUG-598). One scrolled to may show only one of those.
      final all = seen.toList();
      final several =
          gaiaOptionsWith(step.text!, all).length > 1 &&
          gaiaBestOption(step.text!, all) == null;
      if (several && listEnded) return null;
      if ((several ? null : gaiaBestOption(step.text!, items))
          case final best?) {
        // Already chosen, as Workday checks its first match on the Enter
        // below, an option says so: a click would take it off (BUG-543).
        final said = best.toLowerCase();
        if (said.endsWith(' checked') && !said.endsWith(' not checked')) {
          return best;
        }
        final item = _Step(
          action: _Action.click,
          name: best,
          type: 'ListItem',
          x: null,
          y: null,
          button: 'left',
          doubleClick: false,
          direction: null,
          amount: 0,
          text: null,
          keys: null,
        );
        var match = await _onScreen(window, item, active, page: true);
        // Cut off by the list's edge, its middle is something else (BUG-506).
        if (browser &&
            (reveal || await _coverAt(window, item, match) != null)) {
          match = await _intoList(window, item, match, active);
        }
        var point = item.aim(_backend.frame(window.hwnd), match);
        // Under the taskbar, it's scrolled up clear of it, as a clicked
        // option is (BUG-555).
        if (browser &&
            _taskbars.contains(
              _backend.windowClass(_rootAt(point.x, point.y)),
            )) {
          match = await _uncovered(window, item, match, active);
          point = item.aim(_backend.frame(window.hwnd), match);
        }
        final over = _rootAt(point.x, point.y);
        final hidden =
            browser &&
            over == window.hwnd &&
            await _hiddenOption(window, item, point);
        if (hidden ||
            (over != window.hwnd &&
                over != 0 &&
                _backend.describe(over)?.pid == window.pid)) {
          // A page's option under the browser's own list, as Chrome's
          // autofill suggestions, isn't picked through UI Automation: the
          // page may not take it. That list is closed first, and the option
          // clicked (BUG-482).
          if (listed.browserList && !escaped) {
            escaped = true;
            await _waitForModifiers(active);
            _inFront(window);
            _send(GaiaKeyChord.parse('Esc').events, active);
            await Future<void>.delayed(_settle);
            continue;
          }
          // A browser's list for a native select is a window of its own, over
          // the page, so its option is selected through UI Automation.
          if (await _callDirect(window, item, point, active, session)) {
            // Chrome's list for a select stays open, though the select has
            // taken the option: Esc closes it and keeps that. Not Enter, which
            // takes the option still highlighted there, the one before
            // (BUG-525, BUG-537).
            await Future<void>.delayed(_settle);
            if (hidden || _rootAt(point.x, point.y) == over) {
              await _waitForModifiers(active);
              _inFront(window);
              _send(GaiaKeyChord.parse('Esc').events, active);
              await Future<void>.delayed(_settle);
            }
            return best;
          }
          if (!escaped) {
            escaped = true;
            await _waitForModifiers(active);
            _inFront(window);
            _send(GaiaKeyChord.parse('Esc').events, active);
            await Future<void>.delayed(_settle);
            continue;
          }
        }
        await _click(window, item, _pointOf(window, item, match), plain: true);
        return best;
      }
      // A page's list opened by a click, as Workday's "Preferred Location 1",
      // has its options out of its view in the tree too, where its scroll
      // didn't reach "Singapore": one under the field is scrolled into view
      // and clicked, as os_click does (BUG-571).
      if (browser &&
          !enter &&
          !untypedBox &&
          field != null &&
          items.isNotEmpty &&
          !offscreenLooked) {
        offscreenLooked = true;
        final hidden = _Step(
          action: _Action.click,
          name: step.text,
          type: 'ListItem',
          x: null,
          y: null,
          button: 'left',
          doubleClick: false,
          direction: null,
          amount: 0,
          text: null,
          keys: null,
        );
        final under = [
          for (final match in await _matches(window, hidden))
            if (match.offscreen &&
                match.left < field.right &&
                match.right > field.left)
              match,
        ];
        if (under.length == 1) {
          final match = await _onScreen(window, hidden, active, page: true);
          await _click(
            window,
            hidden,
            _pointOf(window, hidden, match),
            plain: true,
          );
          return under.single.name ?? step.text!;
        }
      }
      // A native select's list has all its options in the tree, those out of
      // its view too, above or below it, where scrolling down from what it
      // shows can't reach: the one under the box is typed, once (BUG-536).
      if (browser && untypedBox && field != null && items.isNotEmpty) {
        if (!hiddenLooked) {
          hiddenLooked = true;
          final hidden = _Step(
            action: _Action.click,
            name: step.text,
            type: 'ListItem',
            x: null,
            y: null,
            button: 'left',
            doubleClick: false,
            direction: null,
            amount: 0,
            text: null,
            keys: null,
          );
          final match = _matchOf(hidden, [
            for (final match in await _matches(window, hidden))
              if (match.offscreen &&
                  match.left < field.right &&
                  match.right > field.left)
                match,
          ]);
          if (match != null) {
            // Chrome's list neither scrolls to it through UI Automation nor
            // keeps it selected there, Enter taking the option under the
            // pointer. Closed, the select keeps the focus and takes the
            // option typed, as a person picks there, firing its change.
            await _waitForModifiers(active);
            _inFront(window);
            _send(GaiaKeyChord.parse('Esc').events, active);
            await Future<void>.delayed(_settle);
            await _checkFocus(window);
            await _type(window, step.text!, active);
            return step.text!;
          }
        }
      }
      final now = DateTime.now();
      if (items.isNotEmpty && !listEnded) {
        if (scrolledAt != null &&
            items.join('\n') != beforeScroll?.join('\n')) {
          // New options: more time for the rest.
          scrolledAt = null;
          started = now;
        }
        if (scrolledAt == null &&
            scrolls < _maxListScrolls &&
            // Once it has shown the same ones for a tenth of the wait.
            now.difference(started) >= _controlWait ~/ 10) {
          // A type-to-search box whose focus takes text by now is typed
          // into, not scrolled through from A (BUG-518).
          if (untypedBox && (await _checkFocus(window)).editable) {
            throw const _TypeInstead();
          }
          if ((await _backend.scrollList(window.hwnd, browser: browser) ??
                  false) ||
              // A list whose scroller UI Automation can't reach, as
              // Workday's Province, takes the wheel over its last option
              // (BUG-506).
              await _wheelList(window, items.last, active)) {
            scrolls++;
            scrolledAt = now;
            beforeScroll = items;
          } else {
            listEnded = true;
          }
        } else if (scrolledAt case final at?
            when now.difference(at) >= _controlWait * 3 ~/ 10) {
          listEnded = true;
        }
      }
      final waited = now.difference(started);
      if (waited >= _controlWait) return null;
      if (!entered && waited >= _controlWait ~/ 5) {
        entered = true;
        // Only in the field: Enter elsewhere could send a form (§8.6).
        if ((await _fieldAt(window, step, at))?.focused ?? false) {
          await _waitForModifiers(active);
          _inFront(window);
          _send(GaiaKeyChord.parse('Enter').events, active);
        }
      }
      await Future<void>.delayed(_listPoll);
      active.throwIfStopped();
    }
  }

  /// An `os_upload` (GAIA_ROUTINES_HLD.md §15.6): [step]'s path set in the
  /// file dialog's File name box and its Open button pressed, both through UI
  /// Automation, then up to [_controlWait] for the dialog to close; if it
  /// doesn't, a stop with what it says.
  Future<void> _upload(
    GaiaForegroundWindow window,
    _Step step,
    _Active active,
    _Session? session,
  ) async {
    for (final (action, name, types) in const [
      (_Action.type, 'File name:', ['Edit']),
      // A split button since Windows 11, and a button before: the drop-down
      // buttons in the dialog's boxes are named "Open" too.
      (_Action.click, 'Open', ['SplitButton', 'Button']),
    ]) {
      late _Step part;
      GaiaControlMatch? match;
      for (final type in types) {
        part = _Step(
          action: action,
          name: name,
          type: type,
          x: null,
          y: null,
          button: 'left',
          doubleClick: false,
          direction: null,
          amount: 0,
          // The dialog takes only backslashes in a path.
          text: step.text?.replaceAll('/', r'\'),
          keys: null,
        );
        match = _matchOf(part, [
          for (final match in await _matches(window, part))
            if (!match.offscreen) match,
        ]);
        if (match != null) break;
      }
      if (match == null) {
        throw _Stopped(
          'There is no file dialog in front: ${window.app} has no '
          '${jsonEncode(name)} ${action == _Action.type ? 'box' : 'button'}. Open '
          'the dialog first.',
        );
      }
      final at = part.aim(_backend.frame(window.hwnd), match);
      if (!await _callDirect(window, part, at, active, session)) {
        throw _Stopped(
          "Gaia couldn't use the file dialog's ${jsonEncode(name)} "
          '${action == _Action.type ? 'box' : 'button'}.',
        );
      }
      active.throwIfStopped();
    }
    final until = DateTime.now().add(_controlWait);
    while (_backend.describe(window.hwnd)?.pid == window.pid) {
      if (DateTime.now().isAfter(until)) {
        // A message about the file comes up in front of the dialog.
        final front = _backend.foreground();
        final said = await _backend.readText(
          front != 0 && _backend.describe(front)?.pid == window.pid
              ? front
              : window.hwnd,
        );
        throw _Stopped(
          'The file dialog is still open after '
          '${_controlWait.inSeconds} seconds.'
          '${said == null || said.isEmpty ? '' : ' It shows:\n${gaiaCut(said, 1000)}'}',
        );
      }
      await Future<void>.delayed(_revealPoll);
      active.throwIfStopped();
    }
  }

  /// Plays [step]'s flash and waits its lead-in; whether there was one.
  Future<bool> _flashStep(
    _Step step,
    GaiaForegroundWindow window,
    GaiaControlMatch? match,
    _Active active,
    Duration typing,
  ) async {
    final play = flash;
    if (play == null) return false;
    final shown = step.flash(
      _backend.frame(window.hwnd),
      match,
      preview: false,
      typing: typing,
    );
    if (shown == null) return false;
    play(shown);
    // The flash leads, so the eye gets there first (§6.2).
    await Future<void>.delayed(_leadIn);
    active.throwIfStopped();
    return true;
  }

  /// Whether [step] clicks a page's option, which goes as a real click
  /// (BUG-533): UI Automation's select moves the focus to it first, and a
  /// list that closes as its box loses the focus, as React-Select's and
  /// Workday's, is gone before the click; on one already selected it does
  /// nothing. Not a chip, as Workday's "…, press delete to clear value.",
  /// which the select gives the focus for a Delete.
  bool _pageOption(
    GaiaForegroundWindow window,
    _Step step,
    GaiaControlMatch? match,
  ) =>
      step.action == _Action.click &&
      gaiaIsBrowser(window.exe) &&
      match != null &&
      match.type == 'ListItem' &&
      !match.browserUi &&
      !(match.name ?? '').toLowerCase().endsWith(
        'press delete to clear value.',
      );

  /// Whether the page's option [match] is under another window of the app's
  /// that isn't the browser's autofill list: Chrome's list for a native
  /// select, a window of its own, which no click can reach (BUG-554). It's
  /// selected through UI Automation, as `os_pick` does (BUG-429).
  Future<bool> _inSelectList(
    GaiaForegroundWindow window,
    _Step step,
    GaiaControlMatch match,
  ) async {
    final at = step.aim(_backend.frame(window.hwnd), match);
    final over = _rootAt(at.x, at.y);
    if (over == window.hwnd ||
        over == 0 ||
        _backend.describe(over)?.pid != window.pid) {
      return false;
    }
    final listed = await _backend.listItems(window.hwnd, browser: true);
    return listed != null && !listed.browserList;
  }

  /// Whether the option [step] names, at [at], is hidden below where Chrome's
  /// list for a native select is scrolled to, as "Software & IT Services" in
  /// iCIMS's "Current Industry" (BUG-554). It keeps bounds on the page under
  /// the list, so a click there lands on the page, as on the label of the
  /// upload field below, which opened the file dialog; UI Automation's scroll
  /// into view doesn't move that list. The hit test there gives the page:
  /// something named otherwise, not an option. Not a frame's Document, which
  /// the hit test gives on Greenhouse's form embedded in Lucid's page
  /// (BUG-569, as BUG-532).
  Future<bool> _hiddenOption(
    GaiaForegroundWindow window,
    _Step step,
    ({int x, int y}) at,
  ) async {
    final there = await _controlAt(window, at);
    if (there == null || there.type == 'ListItem' || there.type == 'Document') {
      return false;
    }
    String plain(String text) => text.trim().toLowerCase();
    final found = plain(there.name);
    final own = plain(step.name ?? '');
    // Not the option's own text, as Workday's "Python (Programming Language)"
    // in "Python (Programming Language) not checked", which is a click's.
    return found.isNotEmpty && !own.contains(found) && !found.contains(own);
  }

  /// [step] called on its control through UI Automation (§13.3). False when
  /// no pattern can do it, so it goes as real input; a refusal stops the run.
  Future<bool> _callDirect(
    GaiaForegroundWindow window,
    _Step step,
    ({int x, int y}) at,
    _Active active,
    _Session? session,
  ) async {
    // What it opens is Gaia's doing (§13.5).
    session?.lastStep = DateTime.now();
    session?.directCall = true;
    // Some apps take the front for a call anyway, from inside themselves, as
    // a WinForms list does for a select, where gaia_uia_quiet.cpp can't stop
    // it: the window the user was in goes back in front (BUG-372).
    final before = _backend.foreground();
    _giveBackWatch?.cancel();
    _giveBackMark = _backend.lastInput();
    _pressedAt = null;
    final watch = _giveBackWatch =
        before == 0 || _backend.describe(before)?.pid == window.pid
        ? null
        : Timer.periodic(
            const Duration(milliseconds: 10),
            (_) => _giveBack(before, window, active, session),
          );
    final GaiaDirectResult? result;
    try {
      result = await _backend.direct(
        window.hwnd,
        browser: gaiaIsBrowser(window.exe),
        control: step.name == null ? null : (name: step.name!, type: step.type),
        at: at,
        act: (
          kind: switch (step.action) {
            _Action.type => GaiaDirectKind.type,
            _Action.scroll => GaiaDirectKind.scroll,
            _ => GaiaDirectKind.click,
          },
          text: step.text,
          direction: step.direction,
          amount: step.amount,
          replace: !step.append,
        ),
      );
    } finally {
      session?.directCall = false;
      // A list took the front just as its call returned.
      if (watch != null) Timer(_giveBackAfter, watch.cancel);
    }
    session?.lastStep = DateTime.now();
    final what = step.name == null ? null : jsonEncode(step.name);
    if (result == null) {
      // A modal dialog it opened holds the call until it closes: what the
      // next read shows.
      active.notes.add(
        "${step.directNote(null)}, and ${window.app} hasn't answered yet",
      );
      return true;
    }
    switch (result.miss) {
      case null:
        active.notes.add('${step.directNote(result.ran)} directly');
        return true;
      case GaiaDirectMiss.notFound:
        throw _Stopped('The control $what is not on screen.');
      case GaiaDirectMiss.sensitive:
        throw _Stopped(
          'That is a password, card or one-time code field, which Gaia never '
          'types into.',
        );
      case GaiaDirectMiss.disabled:
        throw _Stopped('The control $what is disabled.');
      case GaiaDirectMiss.denied:
        throw _Stopped(
          '${window.app} runs as administrator, and Windows blocks Gaia from '
          'acting in it. The user can do it themselves.',
        );
      case GaiaDirectMiss.busy:
        throw _Stopped(_stuck);
      // Only a box of several lines passes the line check before its text.
      case GaiaDirectMiss.hasText:
        return false;
      case GaiaDirectMiss.noPattern ||
          GaiaDirectMiss.page ||
          GaiaDirectMiss.oneLine:
        if (step.lines && step.breaks) throw _Stopped(_oneLine(what));
        return false;
    }
  }

  /// Why a line break isn't typed into [what] in a routine (BUG-504).
  static String _oneLine(String? what) =>
      'A line break typed into $what would be Enter, which can send the form: '
      'Gaia puts one in only in a box of several lines. Type the text on one '
      'line.';

  /// How long after a direct call returns its app taking the front is still
  /// its doing.
  static const _giveBackAfter = Duration(milliseconds: 300);

  /// The watch [_giveBack] runs on; ended when Gaia brings a window to the
  /// front itself.
  Timer? _giveBackWatch;

  /// [GaiaInputBackend.lastInput] as [_giveBack] last saw it, and when it last
  /// moved: the user's press.
  int? _giveBackMark;
  DateTime? _pressedAt;

  /// How soon after the user's press a window coming in front is theirs.
  static const _switchAfterPress = Duration(milliseconds: 300);

  /// Whether the user switched windows from the keyboard within [within].
  bool _userSwitchedWithin(Duration within) {
    final since = _backend.sinceUserSwitch();
    return since != null && since <= within;
  }

  /// [before] back in front, if [window]'s app took it from there.
  void _giveBack(
    int before,
    GaiaForegroundWindow window,
    _Active active,
    _Session? session,
  ) {
    final now = DateTime.now();
    final mark = _backend.lastInput();
    if (mark != _giveBackMark) {
      _giveBackMark = mark;
      _pressedAt = now;
    }
    final front = _backend.foreground();
    if (front == 0 ||
        front == before ||
        _backend.describe(front)?.pid != window.pid) {
      return;
    }
    // The user clicking into it, or on the taskbar, just now: their own
    // switch, which they then work in (§13.5). Typing elsewhere isn't.
    // Alt+Tab, Win+1 and the like are theirs too, wherever the cursor is.
    if (_userSwitchedWithin(_switchAfterPress)) {
      _giveBackWatch?.cancel();
      return;
    }
    final pressedAt = _pressedAt;
    if (_inputCounted &&
        pressedAt != null &&
        now.difference(pressedAt) <= _switchAfterPress) {
      final cursor = _backend.cursorAt();
      final under = _backend.rootAt(cursor.x, cursor.y);
      if (under == front || _taskbars.contains(_backend.windowClass(under))) {
        _giveBackWatch?.cancel();
        return;
      }
    }
    // Not the user switching back to their app (§13.5).
    session?.givingBack = before;
    if (_backend.activate(before)) return;
    // The app in front holds the right to it; an unbound key gets it (§5.4).
    try {
      _send(const [
        GaiaKeyEvent(VK_F24, up: false),
        GaiaKeyEvent(VK_F24, up: true),
      ], active);
    } on _Stopped {
      return;
    }
    _backend.activate(before);
  }

  /// What has focus, refused if it's sensitive (§15.6), and with [text]
  /// unless it's a text box: Ctrl+A and typing go nowhere else (BUG-493).
  Future<GaiaFocusState> _checkFocus(
    GaiaForegroundWindow window, {
    bool text = false,
  }) async {
    final focus = await _backend.focus(
      window.hwnd,
      browser: gaiaIsBrowser(window.exe),
    );
    if (focus == null) throw _Stopped(_stuck);
    if (focus.sensitive) {
      throw _Stopped(
        'What has focus is a password, card or one-time code field, which '
        "Gaia never types into, or Gaia couldn't tell what has focus.",
      );
    }
    if (text && !focus.editable) throw _Stopped(_notTextBox);
    return focus;
  }

  static const _notTextBox =
      "What has focus after the click isn't a text box, so nothing was "
      'typed. Read the screen again.';

  /// Approving with Ctrl+Enter leaves Ctrl down for a moment, and a held Ctrl
  /// would turn a click or a typed letter into something else.
  Future<void> _waitForModifiers(_Active active) async {
    final until = DateTime.now().add(_modifierWait);
    while (_backend.modifiersDown()) {
      active.throwIfStopped();
      if (DateTime.now().isAfter(until)) {
        throw _Stopped('A modifier key stayed held down.');
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  void _inFront(GaiaForegroundWindow window) {
    if (_backend.foreground() == window.hwnd) return;
    throw _Stopped('The window in front changed.');
  }

  /// An `os_open` or `os_focus` step (§8.1, §8.2): finds its window, brings it
  /// up from wherever it is, and in a session pins it. The window it ends on
  /// goes in [_Active.front] for the agent.
  Future<void> _bringUp(_Step step, _Session? session, _Active active) async {
    await _waitWhilePaused(session, active);
    // Not up under the user's typing either (§13.4).
    if (session != null) {
      if (step.action == _Action.open) {
        await _waitForPause(session, active, step.target!);
      } else if (_backend.foreground() != step.window!.hwnd) {
        await _waitForPause(session, active, step.window!.app);
      }
    }
    final GaiaForegroundWindow window;
    if (step.action == _Action.open) {
      window = await _launch(step, session, active);
    } else {
      final asked = step.window!;
      final now = _backend.describe(asked.hwnd);
      if (now == null || now.pid != asked.pid) {
        throw _Stopped('The window closed.');
      }
      window = now;
    }
    try {
      if (window.exe.isEmpty) {
        throw GaiaReadException("Gaia can't tell what app that window is.");
      }
      _checkWindow(window);
      // Its title goes back as front: not for an excluded site. What os_open
      // opened was checked by its URL, and a new tab may have no address yet.
      if (step.action == _Action.focus) await _checkSite(window);
    } on GaiaReadException catch (error) {
      throw _Stopped(error.message);
    }
    // A window that came up on its own may already be adopted, and flashed.
    final adopted = session?.adopted != null && session?.pin == window;
    if (_backend.minimized(window.hwnd)) {
      // Restoring may bring it in front, which is Gaia's doing (§5.2): pinned
      // first, as a Store app can take longer than [_adoptWithin] to come
      // up (BUG-351).
      session?.lastStep = DateTime.now();
      final pinned = session?.pin;
      session?.pin = window;
      _backend.restore(window.hwnd);
      final until = DateTime.now().add(_activateWait);
      while (_backend.minimized(window.hwnd)) {
        if (DateTime.now().isAfter(until)) {
          // Never came up: not the pin.
          session?.pin = pinned;
          throw _Stopped("${window.app} wouldn't restore from minimized.");
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
        active.throwIfStopped();
      }
    }
    if (session != null) {
      session
        ..pin = window
        ..adopted = null;
    }
    await _bringInFront(window, active, unprompted: true, fromAnywhere: true);
    if (!adopted) {
      flash?.call({
        'kind': 'window',
        ..._rectOf(_backend.frame(window.hwnd)),
        'label': window.app,
      });
    }
    // A browser's title is the page it showed before, then "Untitled", until
    // the new page's comes in, seconds later: what it was asked to open names
    // it instead (BUG-597).
    active.front =
        step.action == _Action.open &&
            gaiaIsBrowser(window.exe) &&
            active.unconfirmed == null
        ? '${window.app}: ${jsonEncode(step.target)}'
        : '${window.app}: ${jsonEncode(window.title)}';
  }

  /// Gaia in front is the user looking: wait, as any step does (§5.2).
  Future<void> _waitWhilePaused(_Session? session, _Active active) async {
    if (session == null) return;
    _look(session);
    active.throwIfStopped();
    while (session.pausedAt != null) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      active.throwIfStopped();
    }
  }

  /// An `os_window` step (§8.3), flashed at where the window was. Nothing is
  /// typed or clicked, so it needn't be in front. In a session, what comes in
  /// front after is Gaia's doing (§5.2): a "save changes?" prompt after a
  /// close, or the next window after a minimize. Restoring or maximizing
  /// brings the window up, so it's pinned first, as [_bringUp] does; the pin
  /// minimized or closed leaves none, so Gaia in front isn't a pause.
  Future<void> _arrange(_Step step, _Session? session, _Active active) async {
    await _waitWhilePaused(session, active);
    final asked = step.window!;
    final window = _backend.describe(asked.hwnd);
    if (window == null || window.pid != asked.pid) {
      throw _Stopped('The window closed.');
    }
    try {
      _checkWindow(window);
      await _checkSite(window);
    } on GaiaReadException catch (error) {
      throw _Stopped(error.message);
    }
    final before = _backend.frame(window.hwnd);
    // A "save changes?" prompt after a close may open behind (§13.5).
    _watchApp(session, window);
    if (_visible(window, (
      x: before.left + before.width ~/ 2,
      y: before.top + before.height ~/ 2,
    ))) {
      flash?.call({'kind': 'window', ..._rectOf(before), 'label': window.app});
      await Future<void>.delayed(_leadIn);
      active.throwIfStopped();
    }
    final how = step.how!;
    if (session != null) {
      if (how == 'restore' || how == 'maximize') {
        session
          ..pin = window
          ..adopted = null
          ..engaged = true;
        active.front = '${window.app}: ${jsonEncode(window.title)}';
      } else if ((how == 'minimize' || how == 'close') &&
          session.pin?.hwnd == window.hwnd) {
        session
          ..pin = null
          ..engaged = false;
      }
      session.lastStep = DateTime.now();
    }
    switch (how) {
      case 'minimize':
        _backend.minimize(window.hwnd);
      case 'maximize':
        _backend.maximize(window.hwnd);
      case 'restore':
        _backend.restore(window.hwnd);
      case 'close':
        _backend.close(window.hwnd);
      case 'move':
        final place = step.place!;
        final placed = await _backend.place(
          window.hwnd,
          left: place.left,
          top: place.top,
          width: place.width,
          height: place.height,
        );
        if (!placed) {
          throw _Stopped(
            "${window.app} didn't come out of maximized or minimized, so Gaia "
            "couldn't move it. It may not be responding.",
          );
        }
    }
    session?.lastStep = DateTime.now();
  }

  /// A drag (§8.4): the button down at [from], moved to [to] in steps, and let
  /// go there if the target is still what's under it. The button is never
  /// held more than [_holdLimit], and a stop lets go where the drag started
  /// ([_releaseHeld]). Its flash, ahead of the press as a click's is, travels
  /// as long as the moves do; [fromName] labels it.
  Future<void> _drag(
    GaiaForegroundWindow window,
    ({int x, int y}) from,
    ({int x, int y}) to,
    String? fromName,
    _Active active,
  ) async {
    if (flash case final play?) {
      play({
        'kind': 'drag',
        'x': from.x,
        'y': from.y,
        'to_x': to.x,
        'to_y': to.y,
        'ms': (_dragPause * (_dragMoves + 1)).inMilliseconds,
        'label': ?fromName,
      });
    }
    try {
      if (flash != null) {
        await Future<void>.delayed(_leadIn);
        active.throwIfStopped();
      }
      _inFront(window);
    } catch (_) {
      // Stopped before the press: no drag to show.
      stopFlashes?.call();
      rethrow;
    }
    // A swapped mouse's left button is sent as its right.
    final (down, up) = _backend.buttonsSwapped
        ? (MOUSEEVENTF_RIGHTDOWN, MOUSEEVENTF_RIGHTUP)
        : (MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP);
    // Through Gaia's windows the whole way, as [_throughGaia].
    final changed = _backend.seeThrough(companionPid(), [from, to]);
    try {
      _backend.moveCursor(from.x, from.y);
      // Set first, so that a stop even mid-send lets go.
      active.drag = (window: window.hwnd, from: from, up: up, at: from);
      active.dragLostFront = false;
      _send([GaiaMouseEvent(down)], active);
      final until = DateTime.now().add(_holdLimit);
      void next() {
        if (_backend.foreground() != window.hwnd) active.dragLostFront = true;
        if (DateTime.now().isAfter(until)) {
          throw _Stopped('The drag held the button too long.');
        }
        active.throwIfStopped();
        _inFront(window);
      }

      for (var i = 1; i <= _dragMoves; i++) {
        await Future<void>.delayed(_dragPause);
        next();
        final at = (
          x: from.x + (to.x - from.x) * i ~/ _dragMoves,
          y: from.y + (to.y - from.y) * i ~/ _dragMoves,
        );
        _backend.moveCursor(at.x, at.y);
        active.drag = (window: window.hwnd, from: from, up: up, at: at);
        // An app sees the move as input, as a real mouse's.
        _send(const [GaiaMouseEvent(MOUSEEVENTF_MOVE)], active);
      }
      await Future<void>.delayed(_dragPause);
      next();
      if (_backend.rootAt(to.x, to.y) != window.hwnd) {
        throw _Stopped('Another window is covering ${to.x},${to.y}.');
      }
      _send([GaiaMouseEvent(up)], active);
      active.drag = null;
      if (changed.isNotEmpty) {
        await _backend.pumped(window.hwnd, times: 2, limit: _routeWait);
      }
    } finally {
      _backend.solid(changed);
    }
  }

  /// Opens [step]'s target and finds the window it opened. Only a window shown
  /// to be its own counts: from the process launched or one it started, from
  /// the exe that opens it, or carrying its app ID. Any other, opening by
  /// chance meanwhile, is passed over. A new one wins, the launched process's
  /// first; else, for a file, one whose title changed to name it; else one
  /// that came in front; else, once the launched process
  /// exits (a single-instance app handing over) or the wait is up, one it
  /// already had.
  Future<GaiaForegroundWindow> _launch(
    _Step step,
    _Session? session,
    _Active active,
  ) async {
    try {
      // The exclusions may have changed since the card.
      _checkOpen(step);
    } on GaiaReadException catch (error) {
      throw _Stopped(error.message);
    }
    List<GaiaListedWindow> listed() => [
      for (final listed in _backend.listWindows())
        if (listed.window.pid != companionPid()) listed,
    ];
    final before = {for (final l in listed()) l.window.hwnd: l.window.title};
    // A file may open as a tab in a window its app already had, which then
    // names it (BUG-353).
    final file = step.file!;
    // As a whole word: `a.txt` isn't named by "data.txt - Notepad".
    final fileName =
        p.windows.isAbsolute(file) && !file.toLowerCase().endsWith('.exe')
        ? RegExp(
            '(^|[^\\p{L}\\p{N}])'
            '${RegExp.escape(p.windows.basenameWithoutExtension(file))}'
            '(\$|[^\\p{L}\\p{N}])',
            caseSensitive: false,
            unicode: true,
          )
        : null;
    final front = _backend.foreground();
    // What it opens, coming up in front, is Gaia's doing (§5.2).
    session?.lastStep = DateTime.now();
    final ({int pid, String? exe}) launched;
    try {
      launched = await _backend.launch(step.file!);
    } on GaiaReadException catch (error) {
      throw _Stopped(error.message);
    }
    final exes = {...step.opener.exes, ?launched.exe?.toLowerCase()};
    final appIds = {for (final id in step.opener.appIds) id.toLowerCase()};
    final until = DateTime.now().add(_openWait);
    while (true) {
      active.throwIfStopped();
      session?.lastStep = DateTime.now();
      final family = _family(launched.pid);
      bool ours(GaiaForegroundWindow window) =>
          family.contains(window.pid) ||
          exes.contains(window.exe.toLowerCase()) ||
          _backend.appIdsOf(window).any(appIds.contains);
      final now = listed();
      final fresh = [
        for (final l in now)
          if (!before.containsKey(l.window.hwnd) &&
              !l.minimized &&
              ours(l.window))
            l.window,
      ];
      if (fresh.isNotEmpty) {
        return fresh.firstWhere(
          (window) => window.pid == launched.pid,
          orElse: () => fresh.first,
        );
      }
      if (fileName != null) {
        for (final l in now) {
          final was = before[l.window.hwnd];
          if (was != null &&
              l.window.title != was &&
              fileName.hasMatch(l.window.title) &&
              ours(l.window)) {
            return l.window;
          }
        }
      }
      final inFront = _backend.foreground();
      if (inFront != front) {
        for (final l in now) {
          if (l.window.hwnd == inFront && ours(l.window)) return l.window;
        }
      }
      final timedOut = DateTime.now().isAfter(until);
      if (timedOut || (launched.pid != 0 && !_backend.running(launched.pid))) {
        for (final l in now) {
          if (ours(l.window)) return l.window;
        }
      }
      if (timedOut) {
        // A window that came in front during the wait was adopted as Gaia's
        // doing (§8.1), and later calls act on it: offered as a guess, not
        // as a stop that says nothing more was sent (BUG-365).
        if (session?.adopted != null) {
          if (session?.pin case final guess?
              when _backend.describe(guess.hwnd) != null) {
            active.unconfirmed = step.target;
            return guess;
          }
        }
        throw _Stopped(
          "Gaia couldn't tell which window ${step.target} opened, if any. "
          'os_windows lists what is open, and os_focus brings one up.',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  /// Process [pid] and every process started under it; none for 0.
  Set<int> _family(int pid) {
    if (pid == 0) return const {};
    final children = <int, List<int>>{};
    for (final MapEntry(key: child, value: parent)
        in _backend.processParents().entries) {
      if (child != parent) (children[parent] ??= []).add(child);
    }
    final family = {pid};
    final queue = [pid];
    while (queue.isNotEmpty) {
      for (final child in children[queue.removeLast()] ?? const <int>[]) {
        if (family.add(child)) queue.add(child);
      }
    }
    return family;
  }

  /// [_inFront], first bringing the target up from behind Gaia or the shell,
  /// or with [fromAnywhere], from behind any window. Windows switches to
  /// another process's window a moment after agreeing to, so the foreground is
  /// watched until it has. With [unprompted], no click handed Gaia the right
  /// to, and Windows refuses a process that hasn't had the last input: tapping
  /// an unbound key makes this that process (§5.4).
  Future<void> _bringInFront(
    GaiaForegroundWindow window,
    _Active active, {
    bool unprompted = false,
    bool fromAnywhere = false,
  }) async {
    _giveBackWatch?.cancel();
    final front = _backend.foreground();
    if (front == window.hwnd) return;
    if (!fromAnywhere && !_backend.inFrontOfTarget(front, companionPid())) {
      throw _Stopped('The window in front changed.');
    }
    final refused = _Stopped(
      "Windows wouldn't bring ${window.app} to the front.",
    );
    void tap() => _send(const [
      GaiaKeyEvent(VK_F24, up: false),
      GaiaKeyEvent(VK_F24, up: true),
    ], active);
    if (!_backend.activate(window.hwnd)) {
      if (!unprompted) throw refused;
      tap();
      if (!_backend.activate(window.hwnd)) throw refused;
    }
    final until = DateTime.now().add(_activateWait);
    var askAgain = DateTime.now().add(_reask);
    while (true) {
      active.throwIfStopped();
      final now = _backend.foreground();
      if (now == window.hwnd) return;
      // Mid-switch, nothing is in front, or Gaia still is.
      if (!fromAnywhere &&
          now != 0 &&
          !_backend.inFrontOfTarget(now, companionPid())) {
        throw _Stopped('The window in front changed.');
      }
      if (DateTime.now().isAfter(until)) throw refused;
      // Windows can agree and then leave nothing in front. Tapping and asking
      // again gets it there.
      if (unprompted && DateTime.now().isAfter(askAgain)) {
        tap();
        _backend.activate(window.hwnd);
        askAgain = DateTime.now().add(_reask);
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  /// The pinned window, for a step that needs no front (§13.5).
  GaiaForegroundWindow _pinned(_Session session, _Active active) {
    _look(session);
    active.throwIfStopped();
    return session.pin ??
        (throw _Stopped(
          'There is no window to act on yet. os_open or os_focus one.',
        ));
  }

  /// The pinned window, in front, for [step], which needs it there: waiting
  /// while Gaia is (§5.2), then for the user to pause in their own work
  /// (§13.4), and bringing it up with no click behind it (§5.4).
  Future<GaiaForegroundWindow> _sessionTarget(
    _Session session,
    _Active active,
    _Step step,
  ) async {
    _look(session);
    active.throwIfStopped();
    while (session.pausedAt != null) {
      final pin = session.pin;
      if (pin == null || _backend.describe(pin.hwnd) == null) {
        throw _Stopped('The window closed.');
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
      active.throwIfStopped();
    }
    final window =
        session.pin ??
        (throw _Stopped(
          'There is no window to act on yet. os_open or os_focus one.',
        ));
    if (_backend.foreground() != window.hwnd) {
      await _waitForPause(session, active, window.app);
      session.frontStep = true;
      await _bringInFront(window, active, unprompted: true, fromAnywhere: true);
      active.notes.add('brought ${window.app} to the front for: ${step.label}');
    }
    session.frontStep = true;
    return window;
  }

  /// Waits for the user to have pressed nothing for [_pauseBefore], so the
  /// window doesn't come up under their typing (§13.4). The notch says so
  /// meanwhile. Refused after [_frontWait].
  Future<void> _waitForPause(
    _Session session,
    _Active active,
    String app,
  ) async {
    final until = DateTime.now().add(_frontWait);
    try {
      while (true) {
        _look(session);
        active.throwIfStopped();
        final now = DateTime.now();
        final last = session.lastUserInput;
        if (last == null || now.difference(last) >= _pauseBefore) return;
        if (now.isAfter(until)) {
          throw _Stopped(
            'This step needs $app in front, and the user kept working in '
            "another window, so Gaia didn't take it from them. Ask the user, "
            'or try again later.',
          );
        }
        if (session.waiting == null) {
          session.waiting = app;
          onSession?.call();
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    } finally {
      if (session.waiting != null) {
        session.waiting = null;
        onSession?.call();
      }
    }
  }

  ({int x, int y}) _pointOf(
    GaiaForegroundWindow window,
    _Step step,
    GaiaControlMatch? match,
  ) {
    final point = step.aim(_backend.frame(window.hwnd), match);
    try {
      _checkPoint(window, point.x, point.y);
    } on GaiaReadException catch (error) {
      throw _Stopped(error.message);
    }
    final root = _rootAt(point.x, point.y);
    if (root != window.hwnd) {
      // Auto-hidden, it comes up over the window's bottom for a button
      // flashing on it, and a page at its end can't scroll from under it
      // (BUG-555).
      if (_taskbars.contains(_backend.windowClass(root))) {
        throw _Stopped(
          'The Windows taskbar is covering ${point.x},${point.y}, and Gaia '
          "couldn't scroll it clear. Ask the user to hide the taskbar, or to "
          'open the window that is flashing on it.',
        );
      }
      // The Gaia window itself isn't let through, only floaters.
      final gaias = root != 0 && _backend.describe(root)?.pid == companionPid();
      throw _Stopped(
        '${gaias ? "Gaia's own window" : 'Another window'} is covering '
        '${point.x},${point.y}. Move it, or ask the user to.',
      );
    }
    return point;
  }

  /// [window]'s control at [at] under Gaia's own windows, as the routine panel
  /// docked over a page's edge, which input sent through [_throughGaia]
  /// reaches (BUG-539).
  Future<GaiaPointedControl?> _controlAt(
    GaiaForegroundWindow window,
    ({int x, int y}) at,
  ) async {
    final changed = _backend.seeThrough(companionPid(), [at]);
    try {
      return await _backend.controlAt(window, at);
    } finally {
      _backend.solid(changed);
    }
  }

  /// The top-level window at [x],[y] under Gaia's own, which input sent
  /// through [_throughGaia] reaches.
  int _rootAt(int x, int y) {
    final changed = _backend.seeThrough(companionPid(), [(x: x, y: y)]);
    try {
      return _backend.rootAt(x, y);
    } finally {
      _backend.solid(changed);
    }
  }

  /// Runs [act], a step's mouse input, with Gaia's own windows letting it
  /// through to [target] under them. Windows routes input to the window under
  /// the cursor as it takes it, after [SendInput] returns, so they stay so
  /// until [target] has had it.
  Future<void> _throughGaia(
    int target,
    ({int x, int y}) point,
    void Function() act,
  ) async {
    final changed = _backend.seeThrough(companionPid(), [point]);
    try {
      act();
      if (changed.isNotEmpty) {
        await _backend.pumped(target, times: 2, limit: _routeWait);
      }
    } finally {
      _backend.solid(changed);
    }
  }

  /// An `anywhere` click's point (§5.5): another window, the taskbar or the
  /// tray, what's there checked as a target would be. Gaia's own windows and
  /// the notch are never clicked.
  Future<({int x, int y})> _anywhereAt(
    GaiaForegroundWindow window,
    _Step step,
  ) async {
    final (x, y) = (step.x!, step.y!);
    final root = _rootAt(x, y);
    final under = root == 0 ? null : _backend.describe(root);
    if (under == null) throw _Stopped('Nothing is at $x,$y.');
    if (under.pid == companionPid() ||
        _backend.windowClass(root) == _borderClass) {
      throw _Stopped("$x,$y is on Gaia's own window, which Gaia never clicks.");
    }
    if (root != window.hwnd) {
      if (under.exe.isEmpty) {
        throw _Stopped("Gaia can't tell what app is at $x,$y.");
      }
      try {
        _checkWindow(under);
        // Another browser window may be on an excluded site.
        await _checkSite(under);
      } on GaiaReadException catch (error) {
        throw _Stopped(error.message);
      }
    }
    return (x: x, y: y);
  }

  Future<void> _click(
    GaiaForegroundWindow window,
    _Step step,
    ({int x, int y}) point, {
    bool plain = false,
  }) async {
    _inFront(window);
    final right = !plain && step.button == 'right';
    // A swapped mouse's left button is sent as its right.
    final (down, up) = right != _backend.buttonsSwapped
        ? (MOUSEEVENTF_RIGHTDOWN, MOUSEEVENTF_RIGHTUP)
        : (MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP);
    // An `anywhere` click goes to whatever window is there.
    final target = step.anywhere ? _rootAt(point.x, point.y) : window.hwnd;
    await _throughGaia(target, point, () {
      _backend.moveCursor(point.x, point.y);
      _send([
        for (var i = 0; i < (!plain && step.doubleClick ? 2 : 1); i++) ...[
          GaiaMouseEvent(down),
          GaiaMouseEvent(up),
        ],
      ], _active!);
    });
  }

  Future<void> _scroll(
    GaiaForegroundWindow window,
    _Step step,
    ({int x, int y}) point,
  ) async {
    _inFront(window);
    final horizontal = step.direction == 'left' || step.direction == 'right';
    // Positive is up, and right.
    final sign = step.direction == 'down' || step.direction == 'left' ? -1 : 1;
    await _throughGaia(window.hwnd, point, () {
      _backend.moveCursor(point.x, point.y);
      _send([
        GaiaMouseEvent(
          horizontal ? MOUSEEVENTF_HWHEEL : MOUSEEVENTF_WHEEL,
          data: sign * step.amount * _wheelDelta,
        ),
      ], _active!);
    });
  }

  /// A character at a time, looking up between them so that Abort, Esc or a
  /// change of window lands mid-text. Tab and Enter can move the focus, so
  /// what has it is checked again before the text goes on (§15.6).
  Future<void> _type(
    GaiaForegroundWindow window,
    String text,
    _Active active,
  ) async {
    if (_pastes(window, text) && await _paste(window, text, active)) return;
    final taps = gaiaTextTaps(text);
    for (final (i, tap) in taps.indexed) {
      await _waitForModifiers(active);
      active.throwIfStopped();
      _inFront(window);
      _send(tap, active);
      if (tap.first is GaiaKeyEvent && i < taps.length - 1) {
        await Future<void>.delayed(_settle);
        await _checkFocus(window);
      } else {
        // Each its own send, this far apart: Windows 11 Notepad takes a
        // packet's character as it reads it, so packets it hadn't yet read
        // came out as a later one, and closer than about 16 ms a character
        // was dropped (BUG-352). Also far enough apart that the user's input
        // between them shows in [GaiaInputBackend.lastInput].
        await Future<void>.delayed(_charPause);
      }
    }
  }

  /// Long text goes in as one Ctrl+V, except in a console, where Ctrl+V may
  /// not paste.
  bool _pastes(GaiaForegroundWindow window, String text) =>
      text.length >= _pasteFrom && !window.console;

  /// [text] put on the clipboard and pasted, then the user's clipboard put
  /// back as it was. False, with nothing sent, when the clipboard couldn't be
  /// had, so the text is typed instead.
  Future<bool> _paste(
    GaiaForegroundWindow window,
    String text,
    _Active active,
  ) async {
    final saved = _backend.saveClipboard();
    if (saved == null) return false;
    // Classic edit controls break lines only at CRLF.
    final lines = text.replaceAll('\r\n', '\n').replaceAll('\n', '\r\n');
    if (!await _backend.writeClipboard(lines)) {
      // It may have emptied the clipboard before failing.
      _backend.restoreClipboard(saved);
      return false;
    }
    try {
      await _waitForModifiers(active);
      active.throwIfStopped();
      _inFront(window);
      _send(GaiaKeyChord.parse('Ctrl+V').events, active);
      await _backend.pumped(window.hwnd, times: _pastePumps, limit: _pasteHang);
      await Future<void>.delayed(_pasteRead);
    } finally {
      _backend.restoreClipboard(saved);
    }
    return true;
  }

  /// Whatever [SendInput] took of [events], remembering keys left down: a key's
  /// press and release go in one call, so only a short count leaves any.
  void _send(List<GaiaInputEvent> events, _Active active) {
    final session = _session;
    // Before this send's own tick covers up anything the user did.
    if (session != null) _noteUserInput(session, DateTime.now());
    final sent = _backend.send(events);
    if (session != null) {
      final now = DateTime.now();
      session.lastStep = now;
      session.inputMark = _backend.lastInput();
      // The agent's own press isn't the user's.
      if (events.contains(const GaiaKeyEvent(VK_ESCAPE, up: false))) {
        session.ownEscapeUntil = now.add(const Duration(milliseconds: 100));
      }
    }
    for (final event in events.take(sent)) {
      if (event case GaiaKeyEvent(:final vk, :final up)) {
        up ? active.held.remove(vk) : active.held.add(vk);
      }
    }
    if (sent < events.length) {
      throw _Stopped('Windows refused the input.');
    }
  }

  /// About how long [step]'s typing takes, for its flash to last as long.
  Duration _typingTime(_Step step, GaiaForegroundWindow window) {
    final text = step.text;
    if (step.action != _Action.type || text == null) return Duration.zero;
    if (_pastes(window, text)) {
      return _pasteRead + (step.aimed ? _settle : Duration.zero);
    }
    // Enter and Tab each wait to settle.
    final breaks = RegExp('[\n\t]').allMatches(text).length;
    return _charPause * text.length + _settle * (breaks + (step.aimed ? 1 : 0));
  }

  /// Nothing Gaia pressed stays down (§15.7). A drag cut short lets go where
  /// it started, which most apps take as no drag (§8.4), unless the user has
  /// moved the mouse: then it lets go where they have it, and leaves the
  /// cursor in their hand.
  /// Returns what the agent should know of a drag cut short, if there was one.
  Future<String?> _releaseHeld(_Active active) async {
    final drag = active.drag;
    if (active.held.isEmpty && drag == null) return null;
    final session = _session;
    if (session != null) _noteUserInput(session, DateTime.now());
    var movedBack = false;
    var userHasMouse = false;
    // A window that loses the front ends its own drag where it had reached,
    // before anything Gaia sends after (BUG-361).
    final lostFront =
        drag != null &&
        (active.dragLostFront || _backend.foreground() != drag.window);
    // The drag's own window may be under Gaia's, as it went (see [_drag]).
    final changed = drag == null
        ? const <int>[]
        // Where the user may have the mouse too, as it lets go there.
        : _backend.seeThrough(companionPid(), [
            drag.from,
            drag.at,
            _backend.cursorAt(),
          ]);
    try {
      if (drag != null) {
        stopFlashes?.call();
        userHasMouse = _backend.cursorAt() != drag.at;
        // Not once the window lost the front: the move back, button down, and
        // the release would go to whatever is in front now.
        if (!userHasMouse && !lostFront) {
          _backend.moveCursor(drag.from.x, drag.from.y);
          // The app sees the move back as input, then has time to handle it
          // before the button comes up there (BUG-359).
          _backend.send(const [GaiaMouseEvent(MOUSEEVENTF_MOVE)]);
          if (session != null) session.inputMark = _backend.lastInput();
          await Future<void>.delayed(_releaseSettle);
          // The user may have taken the mouse meanwhile: that's theirs, and the
          // button comes up where they have it.
          if (session != null) _noteUserInput(session, DateTime.now());
          movedBack = _backend.cursorAt() == drag.from;
          userHasMouse = !movedBack;
        }
      }
      _backend.send([
        if (drag != null) GaiaMouseEvent(drag.up),
        for (final vk in active.held.toList().reversed)
          GaiaKeyEvent(vk, up: true),
      ]);
      // Gaia's own release isn't the user's input.
      if (session != null) session.inputMark = _backend.lastInput();
      if (changed.isNotEmpty) {
        await _backend.pumped(drag!.window, times: 2, limit: _routeWait);
      }
    } finally {
      _backend.solid(changed);
    }
    active.held.clear();
    active.drag = null;
    if (drag == null) return null;
    // The cursor being the user's matters most to the agent.
    if (userHasMouse) {
      return 'The drag had begun, and Gaia let go where the user has the '
          'mouse, so part of it may have taken effect.';
    }
    if (lostFront) {
      return 'The drag had begun, and its window lost the front, which ends '
          'a drag where it had reached in most apps, so part of it may have '
          'taken effect.';
    }
    return 'The drag had begun, so Gaia moved back and let go where it '
        'started, which most apps take as no drag.';
  }

  List<_Step> _parse(
    String tool,
    Map<String, Object?> arguments, {
    required bool auto,
  }) {
    if (tool == 'os_steps') {
      final steps = arguments['steps'];
      if (steps is! List || steps.isEmpty) {
        throw GaiaReadException('os_steps needs a list of steps.');
      }
      if (steps.length > _maxSteps) {
        throw GaiaReadException('os_steps takes at most $_maxSteps steps.');
      }
      return [
        for (final step in steps)
          if (step is Map)
            _parseStep(step['action'], step.cast<String, Object?>(), auto: auto)
          else
            throw GaiaReadException('Each step needs an action.'),
      ];
    }
    return [_parseStep(tool.replaceFirst('os_', ''), arguments, auto: auto)];
  }

  _Step _parseStep(
    Object? action,
    Map<String, Object?> args, {
    required bool auto,
  }) {
    final parsed = switch (action) {
      'click' => _Action.click,
      'scroll' => _Action.scroll,
      'type' => _Action.type,
      'key' => _Action.key,
      'drag' => _Action.drag,
      'pick' => _Action.pick,
      'upload' => _Action.upload,
      _ => throw GaiaReadException('Unknown action: $action'),
    };
    if (parsed == _Action.drag) {
      if (args['anywhere'] == true) {
        throw GaiaReadException('anywhere is for a click at x and y alone.');
      }
      final from = _dragEnd(args['from'], 'from');
      return from..to = _dragEnd(args['to'], 'to');
    }
    final name = switch (args['name']) {
      final String name when name.trim().isNotEmpty => name.trim(),
      _ => null,
    };
    final x = (args['x'] as num?)?.toInt();
    final y = (args['y'] as num?)?.toInt();
    if ((x == null) != (y == null)) {
      throw GaiaReadException('Pass x and y together.');
    }
    final step = _Step(
      action: parsed,
      name: name,
      type: args['type'] as String?,
      x: x,
      y: y,
      button: args['button'] as String? ?? 'left',
      doubleClick: args['double'] == true,
      direction: args['direction'] as String?,
      amount: (args['amount'] as num?)?.toInt() ?? 3,
      // An option to pick, or a path to upload (GAIA_ROUTINES_HLD.md §15.3,
      // §15.6).
      text:
          switch (parsed) {
                _Action.pick => args['option'],
                _Action.upload => args['path'],
                _ => args['text'],
              }
              as String?,
      // Adds unless told not to; a routine's item chats replace by default
      // (gaiaItemArguments).
      append: args['append'] != false,
      lines: parsed == _Action.type && args['lines'] == true,
      picks: parsed == _Action.type && args['picks'] == true,
      keys: switch (parsed) {
        _Action.key => GaiaKeyChord.parse(args['keys'], windows: auto),
        _ => null,
      },
      anywhere: args['anywhere'] == true,
    );
    if (step.anywhere) {
      if (!auto) {
        throw GaiaReadException(
          'anywhere is only for a chat in Auto. Click inside the window.',
        );
      }
      if (parsed != _Action.click || step.name != null || step.x == null) {
        throw GaiaReadException('anywhere is for a click at x and y alone.');
      }
    }
    switch (parsed) {
      case _Action.click:
        if (!step.aimed) {
          throw GaiaReadException('A click needs a name, or x and y.');
        }
      case _Action.scroll:
        if (!const {'up', 'down', 'left', 'right'}.contains(step.direction)) {
          throw GaiaReadException('direction is up, down, left or right.');
        }
        if (step.amount < 1 || step.amount > 50) {
          throw GaiaReadException('amount is 1 to 50 notches.');
        }
      case _Action.type:
        final text = step.text;
        // Empty clears a field, named or at x and y, whose text is replaced
        // (BUG-523).
        if (text == null || text.isEmpty && (!step.aimed || step.append)) {
          throw GaiaReadException(
            'os_type needs text, or a name or x and y to clear that field '
            'with empty text.',
          );
        }
        if (text.length > _maxText) {
          throw GaiaReadException(
            'os_type takes at most $_maxText characters.',
          );
        }
      case _Action.pick:
        if (step.name == null) {
          throw GaiaReadException(
            "os_pick needs the field's name, as os_read_screen shows it.",
          );
        }
        final option = step.text;
        if (option == null || option.trim().isEmpty) {
          throw GaiaReadException('os_pick needs an option.');
        }
        if (option.length > _maxText || option.contains(RegExp(r'[\r\n\t]'))) {
          throw GaiaReadException(
            'An option is one line, at most $_maxText characters.',
          );
        }
      case _Action.upload:
        final path = step.text;
        if (path == null || path.trim().isEmpty) {
          throw GaiaReadException('os_upload needs a path.');
        }
      case _Action.key ||
          _Action.open ||
          _Action.focus ||
          _Action.window ||
          _Action.drag ||
          _Action.clipboard:
        break;
    }
    return step;
  }

  /// One end of a drag (§8.4): a control's name, or x and y.
  _Step _dragEnd(Object? end, String which) {
    if (end is! Map) {
      throw GaiaReadException(
        'A drag needs $which: a control\'s name, or x and y.',
      );
    }
    final name = switch (end['name']) {
      final String name when name.trim().isNotEmpty => name.trim(),
      _ => null,
    };
    final x = (end['x'] as num?)?.toInt();
    final y = (end['y'] as num?)?.toInt();
    if ((x == null) != (y == null)) {
      throw GaiaReadException('Pass x and y together.');
    }
    if (name == null && x == null) {
      throw GaiaReadException(
        'A drag needs $which: a control\'s name, or x and y.',
      );
    }
    return _Step(
      action: _Action.drag,
      name: name,
      type: end['type'] as String?,
      x: x,
      y: y,
      button: 'left',
      doubleClick: false,
      direction: null,
      amount: 0,
      text: null,
      keys: null,
    );
  }
}

/// A stop the agent is told about, rather than an error in its call.
class _Stopped implements Exception {
  _Stopped(this.why);

  final String why;
}

/// A combo box's list about to be scrolled, with the focus now in a text box:
/// it's typed into instead (BUG-518).
class _TypeInstead implements Exception {
  const _TypeInstead();
}

/// One Auto turn's hold on the screen (GAIA_AUTONOMY_HLD.md §5.1).
class _Session {
  _Session(
    this.chatId,
    this.pin,
    this.onUserStop, {
    required this.lastFront,
    required this.engaged,
    required this.inputMark,
  });

  final String chatId;
  final void Function() onUserStop;
  Timer? watch;

  /// The window this turn acts on and reads (§5.2); none until `os_open` or
  /// `os_focus` finds one, if nothing was open.
  GaiaForegroundWindow? pin;

  /// Set once the turn is stopped: its calls are refused from then on.
  String? latch;

  /// The foreground at the last look.
  int lastFront;

  /// The pin has been in front this turn.
  bool engaged;

  /// When Gaia came in front; null unless paused (§5.2).
  DateTime? pausedAt;

  /// When Gaia last sent input, and [GaiaInputBackend.lastInput] as last seen.
  /// A later tick means the user did something, noted in [lastUserInput].
  DateTime? lastStep;
  int inputMark;
  DateTime? lastUserInput;

  /// When the user last pressed a key or clicked while a window of
  /// [watchApp]'s app was in front.
  DateTime? lastUserInApp;

  /// When [GaiaOsControl._adoptBehind] last looked for a held call's dialog.
  DateTime? heldLook;
  DateTime ownEscapeUntil = DateTime.fromMillisecondsSinceEpoch(0);

  /// When the last step started, for pacing (§5.6).
  DateTime? stepStarted;

  /// The pin whose hand-over to another window of its process Gaia is waiting
  /// on, and since when (BUG-362).
  ({int hwnd, DateTime since})? handover;

  /// The window adopted since the agent was last told.
  String? adopted;

  /// A step that needs the front is running: the user's presses in the
  /// target don't end the run (§13.5).
  bool frontStep = false;

  /// A direct call hasn't returned: a window that comes up meanwhile is its
  /// doing, however long past [GaiaOsControl._adoptWithin], as a modal dialog
  /// holds the call that opened it (BUG-374).
  bool directCall = false;

  /// The window Gaia is putting back in front, after a direct call's app took
  /// it: its coming back isn't a window to adopt (BUG-372).
  int? givingBack;

  /// The app a step that needs the front waits to use (§13.4).
  String? waiting;

  /// The app whose new windows a step may have opened behind, and the ones it
  /// already had (§13.5).
  ({int pid, int hwnd, Set<int> known})? watchApp;

  String? takeAdopted() {
    final told = adopted;
    adopted = null;
    return told;
  }
}

/// The run in progress.
class _Active {
  _Active(this.chatId);

  final String chatId;
  final held = <int>{};
  String? _stopped;

  /// The window `os_open` or `os_focus` brought up, for the agent.
  String? front;

  /// What `os_open` opened, when [front] is only the window that came in
  /// front while it waited, not one shown to be its own.
  String? unconfirmed;

  /// How each step ran, where the agent should know (§13.7).
  final notes = <String>[];

  /// A drag holding the button: its window, where it started, the button's
  /// release, and where Gaia last put the cursor.
  ({int window, ({int x, int y}) from, int up, ({int x, int y}) at})? drag;

  /// The drag's window was seen out of the front mid-drag, which ends the
  /// app's drag where it had reached, even if the window came back (BUG-361).
  bool dragLostFront = false;

  void stop(String why) => _stopped ??= why;

  void throwIfStopped() {
    if (_stopped case final why?) throw _Stopped(why);
  }
}

enum _Action {
  click,
  scroll,
  type,
  key,
  open,
  focus,
  window,
  drag,
  clipboard,
  pick,
  upload,
}

class _Step {
  _Step({
    required this.action,
    required this.name,
    required this.type,
    required this.x,
    required this.y,
    required this.button,
    required this.doubleClick,
    required this.direction,
    required this.amount,
    required this.text,
    required this.keys,
    this.anywhere = false,
    this.append = false,
    this.lines = false,
    this.picks = false,
  }) : resolved = name == null,
       target = null,
       shown = null,
       file = null,
       exe = null,
       url = null,
       window = null,
       how = null,
       place = null,
       opener = (exes: const {}, appIds: const {});

  /// An `os_open` of [target], shown by that name; an `os_focus` or
  /// `os_window` of [window], shown as [target]; or an `os_clipboard` write of
  /// [text].
  _Step.window(
    this.action,
    String this.target, {
    this.shown,
    this.file,
    this.exe,
    this.url,
    this.window,
    this.how,
    this.place,
    this.text,
    this.opener = (exes: const {}, appIds: const {}),
  }) : name = null,
       type = null,
       x = null,
       y = null,
       button = 'left',
       doubleClick = false,
       direction = null,
       amount = 0,
       keys = null,
       anywhere = false,
       append = false,
       lines = false,
       picks = false,
       resolved = true;

  final _Action action;
  final String? target;

  /// What the label of an `os_open` by path says it opens: the full path,
  /// and a shortcut's target, since a file's name alone doesn't tell one in
  /// Downloads from an installed one (GA-003).
  final String? shown;

  /// What `os_window` does, and for a move, where to.
  final String? how;
  final ({int? left, int? top, int? width, int? height})? place;

  /// A drag's other end (§8.4); this step is where it starts.
  _Step? to;

  /// What `os_open` hands Windows, and the exe and URL it's checked by.
  final String? file;
  final String? exe;
  final String? url;
  final GaiaForegroundWindow? window;

  /// What `os_open`'s window can be told by: exes, lowercase, and app IDs.
  final ({Set<String> exes, Set<String> appIds}) opener;
  final String? name;
  final String? type;
  final int? x;
  final int? y;
  final String button;
  final bool doubleClick;
  final String? direction;
  final int amount;
  final String? text;
  final GaiaKeyChord? keys;

  /// A click at a point outside the target (§5.5).
  final bool anywhere;

  /// Typing that adds to what a named field holds, rather than replacing it
  /// (GAIA_ROUTINES_HLD.md §15.5).
  final bool append;

  /// A line break in its text is a new line, never Enter: only into a box of
  /// several lines, else it stops. A routine's item chats (BUG-504).
  final bool lines;

  /// It stops on a box that takes a choice from a list, which typing doesn't
  /// make. A routine's item chats (BUG-503).
  final bool picks;

  /// Its text has a line break, which typed is Enter.
  bool get breaks => text?.contains(RegExp('[\r\n]')) ?? false;

  /// Its control was found as it stands now; always for one that names none.
  bool resolved;
  GaiaControlMatch? match;

  bool get aimed => name != null || x != null;

  /// Can go through UI Automation, with no input (§13.2): a named control's
  /// plain click or typing, or a scroll not at a point. A double or right
  /// click, or a point, is the pointer's; so is text with Tab, which a set
  /// value would keep as a character rather than press. A line break is set
  /// as one only in a box of several lines (BUG-504); elsewhere it's typed.
  bool get direct => switch (action) {
    _Action.click =>
      name != null && button == 'left' && !doubleClick && !anywhere,
    _Action.type => name != null && !text!.contains('\t'),
    _Action.scroll => name != null || x == null,
    // Only through UI Automation (GAIA_ROUTINES_HLD.md §15.6).
    _Action.upload => true,
    _ => false,
  };

  /// What a direct call did, for the agent (§13.7): [ran] null when the app
  /// hadn't answered.
  String directNote(GaiaDirectRan? ran) {
    final what = name == null ? null : jsonEncode(name);
    return switch ((action, ran)) {
      (_Action.type, _) => 'typed into $what',
      (_Action.scroll, _) =>
        'scrolled $direction ${what == null ? 'in the window' : 'over $what'}',
      (_, GaiaDirectRan.toggle) => 'toggled $what',
      (_, GaiaDirectRan.select) => 'selected $what',
      (_, GaiaDirectRan.expand) => 'expanded $what',
      (_, GaiaDirectRan.collapse) => 'collapsed $what',
      _ => 'pressed $what',
    };
  }

  /// Where it acts: [match]'s middle, its point, or the middle of [frame].
  /// The middle across of a match's part in [frame], when it sticks out past
  /// a side, where no scroll brings it, as iCIMS's file button stretched far
  /// off the left (BUG-546).
  ({int x, int y}) aim(
    ({int left, int top, int width, int height}) frame,
    GaiaControlMatch? match,
  ) {
    if (match != null) {
      final left = max(match.left, frame.left);
      final right = min(match.right, frame.left + frame.width);
      return (
        x: left < right ? (left + right) ~/ 2 : (match.left + match.right) ~/ 2,
        y: (match.top + match.bottom) ~/ 2,
      );
    }
    if (x case final x?) return (x: x, y: y!);
    return (x: frame.left + frame.width ~/ 2, y: frame.top + frame.height ~/ 2);
  }

  /// Its flash (GAIA_AUTONOMY_HLD.md §6.2) in [frame], its window, against
  /// [match]; with [preview], the marker the card shows (§6.4). Null for a
  /// control not on screen. The pill names the control, never typed text.
  Map<String, Object?>? flash(
    ({int left, int top, int width, int height}) frame,
    GaiaControlMatch? match, {
    required bool preview,
    Duration typing = Duration.zero,
  }) {
    if (name != null && match == null) return null;
    final point = aim(frame, match);
    final at = {'x': point.x, 'y': point.y};
    final rect = match == null
        ? null
        : {
            'left': match.left,
            'top': match.top,
            'right': match.right,
            'bottom': match.bottom,
          };
    final label = match == null ? null : name;
    return switch (action) {
      _Action.click => {
        'kind': preview
            ? 'mark'
            : doubleClick
            ? 'double'
            : button == 'right'
            ? 'right'
            : 'click',
        ...at,
        if (preview) ...?rect,
        'label': ?label,
      },
      _Action.scroll => {
        'kind': 'scroll',
        ...at,
        'direction': direction,
        'amount': amount,
        'label': ?label,
      },
      _Action.type when rect != null => {
        'kind': preview ? 'mark' : 'type',
        ...rect,
        'ms': typing.inMilliseconds,
        'label': ?label,
      },
      _Action.type when aimed => {'kind': preview ? 'mark' : 'click', ...at},
      _Action.pick => {
        'kind': preview ? 'mark' : 'click',
        ...at,
        if (preview) ...?rect,
        'label': ?label,
      },
      _Action.type => {'kind': 'key', ..._rectOf(frame), 'label': 'Typing'},
      _Action.key => {'kind': 'key', ..._rectOf(frame), 'label': keys!.label},
      // A card marks where it starts. Run, its trail plays from `_drag`, once
      // its end is found (§6.2).
      _Action.drag when preview => {
        'kind': 'mark',
        ...at,
        ...?rect,
        'label': ?label,
      },
      _Action.drag => null,
      // Its window's outline plays once it's up, or where it was.
      _Action.open || _Action.focus || _Action.window => null,
      _Action.clipboard || _Action.upload => null,
    };
  }

  /// A drag's end as its label says it.
  String get _end => name == null ? '$x, $y' : _target;

  String get _target {
    if (name case final name?) {
      final what = jsonEncode(name);
      final kind = match?.type ?? type;
      return [
        ?kind,
        what,
        if (match case final m?)
          '[${m.left},${m.top} ${m.right - m.left}x${m.bottom - m.top}]'
        else
          '(not on screen yet)',
      ].join(' ');
    }
    return 'at $x, $y';
  }

  String get label => switch (action) {
    _Action.click when doubleClick => 'Double-click $_target',
    _Action.click when button == 'right' => 'Right-click $_target',
    _Action.click => 'Click $_target',
    _Action.scroll =>
      'Scroll $direction $amount${aimed ? ' over $_target' : ''}',
    _Action.type =>
      'Type ${jsonEncode(text)} into ${aimed ? _target : 'what has focus'}',
    _Action.key => 'Press ${keys!.label}',
    _Action.pick => 'Pick ${jsonEncode(text)} in $_target',
    _Action.upload => 'Upload ${jsonEncode(text)} in the file dialog',
    _Action.open => 'Open ${shown ?? target}',
    _Action.focus => 'Bring $target to the front',
    _Action.drag => 'Drag from $_end to ${to!._end}',
    _Action.window => switch (how) {
      'minimize' => 'Minimize $target',
      'maximize' => 'Maximize $target',
      'restore' => 'Restore $target',
      'close' => 'Close $target',
      _ => [
        place!.left == null ? 'Resize $target to' : 'Move $target to',
        [
          if (place!.left != null) '${place!.left},${place!.top}',
          if (place!.width != null) '${place!.width}x${place!.height}',
        ].join(', '),
      ].join(' '),
    },
    // The card is synced: a long text is shown cut short.
    _Action.clipboard =>
      'Put ${jsonEncode(text!.length > 200 ? '${gaiaCut(text!, 200)}…' : text)} '
          'on the clipboard',
  };
}

class _Plan {
  _Plan(this.chatId, this.window, this.steps, this.session, this.frame);

  final String chatId;

  /// Null for `os_open`, which has none yet.
  final GaiaForegroundWindow? window;
  final List<_Step> steps;

  /// Where [window] was when planned, for the card's markers (§6.4); null for
  /// `os_open` and `os_focus`, which have none.
  final ({int left, int top, int width, int height})? frame;

  /// In Auto, which goes by its pin rather than [window].
  final _Session? session;
  var next = 0;

  Map<String, Object?> toCard() {
    final (window, frame) = (this.window, this.frame);
    return {
      'window': window == null
          ? steps.single.target
          : '${window.app}: ${jsonEncode(window.title)}',
      'app': window?.app ?? steps.single.target,
      'steps': [
        for (final step in steps)
          {
            'label': step.label,
            'resolved': step.resolved,
            if (frame != null)
              'flash': ?step.flash(frame, step.match, preview: true),
          },
      ],
    };
  }
}

/// [frame] as the flash channel takes a rect.
Map<String, Object?> _rectOf(
  ({int left, int top, int width, int height}) frame,
) => {
  'left': frame.left,
  'top': frame.top,
  'right': frame.left + frame.width,
  'bottom': frame.top + frame.height,
};

/// Of the controls a step's name matched, those it means (GAIA_ROUTINES_HLD.md
/// §15.4, §15.7): those matched by their own name over those matched by a label
/// or a cut-off name; and for a [field], typed into, not a Text or Group when
/// there's another, as a question's text or group and the box labelled by it.
List<GaiaControlMatch> gaiaPreferredMatches(
  List<GaiaControlMatch> matches, {
  required bool field,
}) {
  final fields = [
    for (final match in matches)
      if (match.type != 'Text' && match.type != 'Group') match,
  ];
  final pool = field && fields.isNotEmpty ? fields : matches;
  final exact = [
    for (final match in pool)
      if (match.exact) match,
  ];
  return exact.isEmpty ? pool : exact;
}

/// Whether [there], what UI Automation's hit test gives at the point a step
/// for [match] aims at, is that field or a part of it rather than something
/// over it (BUG-501): inside its bounds, as a button's text; a text or group
/// named as the field or its label, as Workday's label over its box and the
/// question's group around its button; or Workday's list of a multiselect's
/// choices, "items selected", drawn in its box (BUG-508); or a document around
/// it, the frame it's in (BUG-519). [step] is the name
/// the step went by.
bool gaiaPartOfField(
  GaiaPointedControl there,
  GaiaControlMatch match, {
  String? step,
}) {
  const slack = 2;
  if (there.left >= match.left - slack &&
      there.top >= match.top - slack &&
      there.left + there.width <= match.right + slack &&
      there.top + there.height <= match.bottom + slack) {
    return true;
  }
  // The frame the field is in: Chrome's hit test inside an embedded form, as
  // Greenhouse's on a company's page, gives the frame's document (BUG-519).
  if (there.type == 'Document' &&
      there.left <= match.left + slack &&
      there.top <= match.top + slack &&
      there.left + there.width >= match.right - slack &&
      there.top + there.height >= match.bottom - slack) {
    return true;
  }
  String plain(String text) =>
      text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
  final name = plain(there.name);
  if (name.isEmpty) return false;
  if (there.type == 'List' && name == 'items selected') return true;
  return (there.type == 'Text' || there.type == 'Group') &&
      {
        for (final own in [match.name, match.label, step])
          if (own != null && plain(own).isNotEmpty) plain(own),
      }.contains(name);
}

/// The one of a list's [items] to pick for [option] (GAIA_ROUTINES_HLD.md
/// §15.3), ignoring case and HTML entities a page left in its names, as
/// iCIMS's "Bachelor&#039;s Degree" (BUG-496): the same text, else one
/// starting with it, else the shortest with it in. Null when none has it.
/// After the same text, the same with a qualifier in brackets and Workday's
/// "checked" state, as "Python (Programming Language) not checked" for
/// Python, over "Python IDLE not checked" (BUG-529); then the same but for
/// brackets, or for [option]'s own qualifier (BUG-557), or one naming it in
/// its brackets (BUG-562). Only where a word starts:
/// "Woman" isn't one for Man, nor "Southeast Asian" for East Asian (BUG-532).
String? gaiaBestOption(String option, List<String> items) {
  String plain(String text) => gaiaDecodeEntities(text).trim().toLowerCase();
  final wanted = plain(option);
  final atWord = RegExp(
    '(^|[^\\p{L}\\p{N}])${RegExp.escape(wanted)}',
    unicode: true,
  );
  // Brackets aside, as Workday's "C++ Programming Language" for "C++
  // (Programming Language)"; or the option's own qualifier off, as
  // "JavaScript" for "JavaScript (Programming Language)" (BUG-557).
  String unbracketed(String text) => text
      .replaceAll(RegExp('[()]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final unqualified = wanted.replaceAll(RegExp(r'\s*\([^)]*\)'), '').trim();
  String? best;
  String? qualified;
  String? loose;
  for (final item in items) {
    final name = plain(item);
    if (name == wanted) return item;
    final unchecked = name
        .replaceFirst(RegExp(r'\s+(not )?checked$'), '')
        .trim();
    if (unchecked.replaceAll(RegExp(r'\s*\([^)]*\)'), '').trim() == wanted) {
      qualified ??= item;
    }
    // Or the option named in an item's brackets, as "Structured Query
    // Language (SQL)" for "SQL (Programming Language)" (BUG-562).
    final named = RegExp(
      r'\(([^)]*)\)',
    ).allMatches(unchecked).any((m) => m[1]!.trim() == unqualified);
    if (unbracketed(unchecked) == unbracketed(wanted) ||
        (unqualified != wanted && unchecked == unqualified) ||
        named) {
      loose ??= item;
    }
    if (!atWord.hasMatch(name)) continue;
    final than = best == null ? null : plain(best);
    if (than == null ||
        (name.startsWith(wanted) && !than.startsWith(wanted)) ||
        (name.startsWith(wanted) == than.startsWith(wanted) &&
            name.length < than.length)) {
      best = item;
    }
  }
  if (qualified ?? loose case final found?) return found;
  // Only inside several, as "Asian" in East, South and Southeast Asian: none
  // is the one meant more than another (BUG-598).
  if (best != null &&
      !plain(best).startsWith(wanted) &&
      gaiaOptionsWith(option, items).length > 1) {
    return null;
  }
  return best;
}

/// Those of [items] with [option] inside them where a word starts, as
/// [gaiaBestOption] finds them.
List<String> gaiaOptionsWith(String option, List<String> items) {
  String plain(String text) => gaiaDecodeEntities(text).trim().toLowerCase();
  final atWord = RegExp(
    '(^|[^\\p{L}\\p{N}])${RegExp.escape(plain(option))}',
    unicode: true,
  );
  return [
    for (final item in items)
      if (atWord.hasMatch(plain(item))) item,
  ];
}

/// [text] with its HTML character references decoded: named ones for the
/// characters an option's name is likely to hold, and any numbered one.
String gaiaDecodeEntities(String text) {
  if (!text.contains('&')) return text;
  const named = {
    'amp': '&',
    'lt': '<',
    'gt': '>',
    'quot': '"',
    'apos': "'",
    'nbsp': '\u{a0}',
  };
  return text.replaceAllMapped(
    RegExp(r'&(#[0-9]{1,7}|#[xX][0-9a-fA-F]{1,6}|[a-zA-Z]+);'),
    (match) {
      final ref = match[1]!;
      if (!ref.startsWith('#')) return named[ref.toLowerCase()] ?? match[0]!;
      final code = ref[1] == 'x' || ref[1] == 'X'
          ? int.parse(ref.substring(2), radix: 16)
          : int.parse(ref.substring(1));
      return code > 0 && code <= 0x10FFFF
          ? String.fromCharCode(code)
          : match[0]!;
    },
  );
}

/// Whether a field [held] what was typed into it, [typed] (GAIA_ROUTINES_HLD.md
/// §15.5), spaces and line breaks aside. A phone number, which a field may
/// reformat, by its digits; a one- or two-digit number, which a field may
/// show without its leading zero, as a Workday month box shows 05 as 5, by its
/// value (BUG-488). A longer one, a ZIP code or an ID, keeps its zeros.
bool gaiaTypedMatches(String typed, String held) {
  String spaced(String text) => text.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (spaced(typed) == spaced(held)) return true;
  final number = RegExp(r'^(?=\d{1,2}$)0*(\d+)$');
  if ((number.firstMatch(typed.trim()), number.firstMatch(held.trim())) case (
    final a?,
    final b?,
  ) when a[1] == b[1]) {
    return true;
  }
  String digits(String text) => text.replaceAll(RegExp('[^0-9]'), '');
  return RegExp(r'^[0-9+\-().\s]+$').hasMatch(typed) &&
      digits(typed).length >= 7 &&
      digits(typed) == digits(held);
}

/// [text] as one press and release per character: Enter and Tab as their keys,
/// which many apps want, the rest as UTF-16 units, which no keyboard layout or
/// Caps Lock can change. A character outside the BMP stays in one piece.
List<List<GaiaInputEvent>> gaiaTextTaps(String text) => [
  for (final rune in text.replaceAll('\r\n', '\n').runes)
    if (rune == 0x0A || rune == 0x0D)
      const [
        GaiaKeyEvent(VK_RETURN, up: false),
        GaiaKeyEvent(VK_RETURN, up: true),
      ]
    else if (rune == 0x09)
      const [GaiaKeyEvent(VK_TAB, up: false), GaiaKeyEvent(VK_TAB, up: true)]
    else
      [
        for (final unit in String.fromCharCode(rune).codeUnits) ...[
          GaiaUnicodeEvent(unit, up: false),
          GaiaUnicodeEvent(unit, up: true),
        ],
      ],
];

/// A key or chord an agent asked to press.
class GaiaKeyChord {
  GaiaKeyChord._(
    this.label,
    this.modifiers,
    this.key, {
    required this.typesText,
  });

  /// As shown on the card.
  final String label;
  final List<int> modifiers;
  final int key;

  /// The main key would put a character in, or Ctrl+V or Shift+Insert its like,
  /// so it's refused in a sensitive field. Enter, Tab or Esc there only leave it.
  final bool typesText;

  List<GaiaInputEvent> get events => [
    for (final modifier in modifiers) GaiaKeyEvent(modifier, up: false),
    GaiaKeyEvent(key, up: false),
    GaiaKeyEvent(key, up: true),
    for (final modifier in modifiers.reversed) GaiaKeyEvent(modifier, up: true),
  ];

  static const _modifiers = {
    'ctrl': VK_CONTROL,
    'control': VK_CONTROL,
    'alt': VK_MENU,
    'shift': VK_SHIFT,
  };

  static const _named = {
    'enter': VK_RETURN,
    'return': VK_RETURN,
    'esc': VK_ESCAPE,
    'escape': VK_ESCAPE,
    'tab': VK_TAB,
    'space': VK_SPACE,
    'backspace': VK_BACK,
    'delete': VK_DELETE,
    'del': VK_DELETE,
    'insert': VK_INSERT,
    'home': VK_HOME,
    'end': VK_END,
    'pageup': VK_PRIOR,
    'pagedown': VK_NEXT,
    'up': VK_UP,
    'down': VK_DOWN,
    'left': VK_LEFT,
    'right': VK_RIGHT,
  };

  /// With [windows], as in Auto (GAIA_AUTONOMY_HLD.md §5.5), the Windows key
  /// is allowed, alone or with a key: Start or Win+R opens as a window Gaia
  /// caused.
  static GaiaKeyChord parse(Object? keys, {bool windows = false}) {
    if (keys is! String || keys.trim().isEmpty) {
      throw GaiaReadException('os_key needs keys, as "Ctrl+S".');
    }
    final parts = keys.split('+').map((part) => part.trim()).toList();
    // "Ctrl++" is the plus key.
    if (parts.length > 2 && parts.last.isEmpty) {
      parts
        ..removeLast()
        ..last = '+';
    }
    const winNames = {'win', 'windows', 'meta', 'cmd', 'super'};
    const refused =
        "The Windows key isn't allowed outside Auto: it acts on Windows, not "
        'the window.';
    final modifiers = <int>[];
    for (final part in parts.take(parts.length - 1)) {
      final lower = part.toLowerCase();
      if (winNames.contains(lower)) {
        if (!windows) throw GaiaReadException(refused);
        if (!modifiers.contains(VK_LWIN)) modifiers.add(VK_LWIN);
        continue;
      }
      final modifier =
          _modifiers[lower] ?? (throw GaiaReadException('Unknown key: $part'));
      if (!modifiers.contains(modifier)) modifiers.add(modifier);
    }
    final main = parts.last;
    final lower = main.toLowerCase();
    if (winNames.contains(lower)) {
      if (!windows) throw GaiaReadException(refused);
      return GaiaKeyChord._(
        parts.join('+'),
        modifiers,
        VK_LWIN,
        typesText: false,
      );
    }
    final function = RegExp(r'^f(\d{1,2})$').firstMatch(lower);
    final number = function == null ? null : int.parse(function[1]!);
    final int? vk;
    if (number != null && number >= 1 && number <= 24) {
      vk = VK_F1 + number - 1;
    } else if (_named[lower] case final named?) {
      vk = named;
    } else if (main.length == 1) {
      // A letter or digit's virtual key is its capital; other characters
      // depend on the layout.
      final unit = main.toUpperCase().codeUnitAt(0);
      final isAlnum =
          (unit >= 0x30 && unit <= 0x39) || (unit >= 0x41 && unit <= 0x5A);
      vk = isAlnum ? unit : _scanned(main.codeUnitAt(0), modifiers);
    } else {
      vk = null;
    }
    if (vk == null) throw GaiaReadException('Unknown key: $main');
    // A character with Ctrl or Alt alone is a shortcut, as Ctrl+- zooming out
    // (BUG-547), but Ctrl+V pastes, and Ctrl+Alt is AltGr, which types.
    final ctrl = modifiers.contains(VK_CONTROL);
    final shortcut =
        ctrl != modifiers.contains(VK_MENU) && !(ctrl && lower == 'v');
    return GaiaKeyChord._(
      parts.join('+'),
      modifiers,
      vk,
      typesText:
          (main.length == 1 && !shortcut) ||
          vk == VK_SPACE ||
          (vk == VK_INSERT && modifiers.contains(VK_SHIFT)),
    );
  }

  /// A punctuation key on this layout; with the Shift it needs added to
  /// [modifiers]. Null when the layout has no such key.
  static int? _scanned(int unit, List<int> modifiers) {
    final scanned = VkKeyScan(unit);
    if (scanned == -1 || scanned & 0xFF == 0xFF) return null;
    // Ctrl and Alt, as AltGr: not a plain key press.
    if (scanned & 0x600 != 0) return null;
    if (scanned & 0x100 != 0 && !modifiers.contains(VK_SHIFT)) {
      modifiers.add(VK_SHIFT);
    }
    return scanned & 0xFF;
  }
}

/// Tells the runner's count of the user's presses (gaia_user_input.cpp) the
/// global hotkeys Gaia holds, each [GaiaCombo.win32]: Windows keeps them from
/// the app in front, so pressing one isn't the user taking it over.
void gaiaSetOwnHotkeys(List<int> hotkeys) {
  final set = _Win32InputBackend._setOwnHotkeys;
  if (set == null) return;
  final codes = calloc<Uint32>(hotkeys.length + 1);
  try {
    for (final (i, hotkey) in hotkeys.indexed) {
      codes[i] = hotkey;
    }
    set(codes, hotkeys.length);
  } finally {
    free(codes);
  }
}

class _Win32InputBackend implements GaiaInputBackend {
  @override
  GaiaForegroundWindow? target(int gaiaPid) => gaiaOsTarget(gaiaPid);

  @override
  GaiaForegroundWindow? describe(int hwnd) =>
      IsWindow(hwnd) == 0 ? null : gaiaDescribeWindow(hwnd);

  /// The top-level window in front. Windows can report a control's own child
  /// window there, as after a UI Automation call on it (BUG-373).
  @override
  int foreground() {
    final front = GetForegroundWindow();
    return front == 0 ? 0 : GetAncestor(front, GA_ROOT);
  }

  @override
  bool inFrontOfTarget(int hwnd, int gaiaPid) =>
      hwnd != 0 && gaiaInFrontOfTarget(hwnd, gaiaPid);

  @override
  bool activate(int hwnd) => SetForegroundWindow(hwnd) != 0;

  @override
  int rootAt(int x, int y) {
    final point = calloc<POINT>()
      ..ref.x = x
      ..ref.y = y;
    try {
      final under = WindowFromPoint(point.ref);
      return under == 0 ? 0 : GetAncestor(under, GA_ROOT);
    } finally {
      free(point);
    }
  }

  @override
  List<int> seeThrough(int gaiaPid, List<({int x, int y})> at) {
    final changed = <int>[];
    final owner = calloc<Uint32>();
    final rect = calloc<RECT>();
    final xs = at.map((point) => point.x);
    final ys = at.map((point) => point.y);
    final (left, right) = (xs.reduce(min), xs.reduce(max));
    final (top, bottom) = (ys.reduce(min), ys.reduce(max));
    try {
      for (
        var hwnd = GetTopWindow(NULL);
        hwnd != 0;
        hwnd = GetWindow(hwnd, GW_HWNDNEXT)
      ) {
        if (IsWindowVisible(hwnd) == 0) continue;
        final style = GetWindowLongPtr(hwnd, GWL_EXSTYLE);
        // Already let through, as the flashes are, it's left as it is.
        if (style & WS_EX_LAYERED == 0 || style & WS_EX_TRANSPARENT != 0) {
          continue;
        }
        GetWindowThreadProcessId(hwnd, owner);
        final gaias =
            owner.value == gaiaPid ||
            (owner.value == pid &&
                windowClass(hwnd) == GaiaOsControl._borderClass);
        if (!gaias) continue;
        if (GetWindowRect(hwnd, rect) == 0 ||
            rect.ref.left > right ||
            rect.ref.right <= left ||
            rect.ref.top > bottom ||
            rect.ref.bottom <= top) {
          continue;
        }
        SetWindowLongPtr(hwnd, GWL_EXSTYLE, style | WS_EX_TRANSPARENT);
        changed.add(hwnd);
      }
    } finally {
      free(owner);
      free(rect);
    }
    return changed;
  }

  @override
  void solid(List<int> hwnds) {
    for (final hwnd in hwnds) {
      SetWindowLongPtr(
        hwnd,
        GWL_EXSTYLE,
        GetWindowLongPtr(hwnd, GWL_EXSTYLE) & ~WS_EX_TRANSPARENT,
      );
    }
  }

  @override
  String windowClass(int hwnd) {
    final name = wsalloc(64);
    try {
      GetClassName(hwnd, name, 64);
      return name.toDartString();
    } finally {
      free(name);
    }
  }

  @override
  ({int left, int top, int width, int height}) frame(int hwnd) =>
      gaiaWindowFrame(hwnd);

  @override
  Future<GaiaWindowScan?> find(
    int hwnd, {
    required bool browser,
    required ({String name, String? type}) control,
  }) => gaiaScreenWork<GaiaWindowScan?>(
    hwnd,
    () => gaiaScanWindow(hwnd, browser: browser, text: false, find: control),
  );

  @override
  Future<GaiaDirectResult?> direct(
    int hwnd, {
    required bool browser,
    required ({String name, String? type})? control,
    required ({int x, int y}) at,
    required GaiaDirectAct act,
  }) async {
    // Nothing was called: an earlier call into the window is still stuck.
    if (gaiaScreenBusy(hwnd)) return (ran: null, miss: GaiaDirectMiss.busy);
    _keepUiaBehind?.call();
    return gaiaScreenWork<GaiaDirectResult>(
      hwnd,
      () => gaiaActOnControl(
        hwnd,
        browser: browser,
        find: control,
        at: at,
        act: act,
      ),
    );
  }

  @override
  Future<GaiaListScan?> listItems(
    int hwnd, {
    required bool browser,
    bool offscreen = false,
  }) => gaiaScreenWork<GaiaListScan?>(
    hwnd,
    () => gaiaListItems(hwnd, browser: browser, offscreen: offscreen),
  );

  @override
  Future<bool?> scrollList(int hwnd, {required bool browser}) =>
      gaiaScreenWork<bool?>(hwnd, () => gaiaScrollList(hwnd, browser: browser));

  @override
  Future<String?> readText(int hwnd) => gaiaScreenWork<String?>(
    hwnd,
    () => gaiaReadWindow(hwnd, browser: false)?.tree,
  );

  @override
  Future<GaiaPointedControl?> controlAt(
    GaiaForegroundWindow window,
    ({int x, int y}) at,
  ) => gaiaReadControl((x: at.x, y: at.y, window: window));

  @override
  bool cloaked(int hwnd) => gaiaWindowCloaked(hwnd);

  @override
  List<int> appWindows(int pid, int owner) => gaiaAppWindows(pid, owner);

  @override
  int owner(int hwnd) => GetWindow(hwnd, GW_OWNER);

  @override
  Future<String?> address(int hwnd) =>
      gaiaScreenWork<String?>(hwnd, () => gaiaReadAddress(hwnd));

  @override
  Future<GaiaFocusState?> focus(int hwnd, {required bool browser}) =>
      gaiaScreenWork<GaiaFocusState>(
        hwnd,
        () => gaiaFocusState(hwnd, browser: browser),
      );

  @override
  bool modifiersDown() => const [
    VK_CONTROL,
    VK_MENU,
    VK_SHIFT,
    VK_LWIN,
    VK_RWIN,
  ].any((key) => GetAsyncKeyState(key) & 0x8000 != 0);

  @override
  bool escapeDown() => GetAsyncKeyState(VK_ESCAPE) & 0x8000 != 0;

  /// The runner's count of the user's presses (gaia_user_input.cpp): absent
  /// under `flutter test`, and unused if its hooks didn't go in.
  static final _watch = _runnerExport(
    (runner) => runner.lookupFunction<Int32 Function(Int32), int Function(int)>(
      'GaiaWatchUserInput',
    ),
  );
  static final _count = _runnerExport(
    (runner) => runner.lookupFunction<Uint32 Function(), int Function()>(
      'GaiaUserInputCount',
    ),
  );
  static final _switchAge = _runnerExport(
    (runner) => runner.lookupFunction<Uint32 Function(), int Function()>(
      'GaiaUserSwitchAge',
    ),
  );
  static final _setOwnHotkeys = _runnerExport(
    (runner) =>
        runner.lookupFunction<
          Void Function(Pointer<Uint32>, Int32),
          void Function(Pointer<Uint32>, int)
        >('GaiaSetOwnHotkeys'),
  );
  var _counting = false;

  /// Stops UI Automation's own input from taking the target to the front
  /// during a direct call (gaia_uia_quiet.cpp, BUG-372).
  static final _keepUiaBehind = _runnerExport(
    (runner) => runner.lookupFunction<Int32 Function(), int Function()>(
      'GaiaKeepUiaBehind',
    ),
  );

  static F? _runnerExport<F>(F Function(DynamicLibrary runner) lookup) {
    try {
      return lookup(DynamicLibrary.executable());
    } on ArgumentError {
      return null;
    }
  }

  @override
  bool watchInput(bool on) {
    final watch = _watch;
    if (watch == null || _count == null) return false;
    return _counting = watch(on ? 1 : 0) != 0 && on;
  }

  @override
  Duration? sinceUserSwitch() {
    final age = _counting ? _switchAge?.call() : null;
    return age == null || age == 0xFFFFFFFF
        ? null
        : Duration(milliseconds: age);
  }

  @override
  int lastInput() {
    if (_counting) return _count!();
    final info = calloc<LASTINPUTINFO>()..ref.cbSize = sizeOf<LASTINPUTINFO>();
    try {
      GetLastInputInfo(info);
      return info.ref.dwTime;
    } finally {
      free(info);
    }
  }

  @override
  void moveCursor(int x, int y) => SetCursorPos(x, y);

  @override
  ({int x, int y}) cursorAt() {
    final point = calloc<POINT>();
    try {
      GetCursorPos(point);
      return (x: point.ref.x, y: point.ref.y);
    } finally {
      free(point);
    }
  }

  @override
  bool get buttonsSwapped => GetSystemMetrics(SM_SWAPBUTTON) != 0;

  @override
  int send(List<GaiaInputEvent> events) {
    if (events.isEmpty) return 0;
    final inputs = calloc<INPUT>(events.length);
    try {
      for (final (i, event) in events.indexed) {
        switch (event) {
          case GaiaKeyEvent(:final vk, :final up):
            inputs[i].type = INPUT_KEYBOARD;
            inputs[i].ki
              ..wVk = vk
              // Flutter names a key by its scan code (gaia_selection.dart).
              ..wScan = MapVirtualKey(vk, MAPVK_VK_TO_VSC)
              ..dwFlags =
                  (up ? KEYEVENTF_KEYUP : 0) |
                  (_extended.contains(vk) ? KEYEVENTF_EXTENDEDKEY : 0);
          case GaiaUnicodeEvent(:final unit, :final up):
            inputs[i].type = INPUT_KEYBOARD;
            inputs[i].ki
              ..wScan = unit
              ..dwFlags = KEYEVENTF_UNICODE | (up ? KEYEVENTF_KEYUP : 0);
          case GaiaMouseEvent(:final flags, :final data):
            inputs[i].type = INPUT_MOUSE;
            inputs[i].mi
              ..dwFlags = flags
              ..mouseData = data;
        }
      }
      return SendInput(events.length, inputs, sizeOf<INPUT>());
    } finally {
      free(inputs);
    }
  }

  @override
  List<GaiaListedWindow> listWindows() => gaiaListWindows();

  @override
  Future<List<({String name, String id})>> startApps() async {
    final result = await Process.run('powershell.exe', [
      '-NoProfile',
      '-NonInteractive',
      '-Command',
      '[Console]::OutputEncoding = [Text.Encoding]::UTF8; '
          'Get-StartApps | Select-Object Name, AppID | ConvertTo-Json -Compress',
    ], stdoutEncoding: utf8).timeout(const Duration(seconds: 15));
    final out = (result.stdout as String).trim();
    if (result.exitCode != 0 || out.isEmpty) {
      throw GaiaReadException("Gaia couldn't list the installed apps.");
    }
    final decoded = jsonDecode(out);
    return [
      for (final app in decoded is List ? decoded : [decoded])
        if (app case {'Name': final String name, 'AppID': final String id})
          (name: name, id: id),
    ];
  }

  @override
  Future<({int pid, String? exe})> launch(String file) async {
    // The shell asks to elevate an exe that needs administrator (UAC);
    // CreateProcess fails instead.
    final exe = file.toLowerCase().endsWith('.exe');
    final path = exe ? _startAppExe(file) : file;
    final launched = await Isolate.run(
      () => exe ? _createProcess(path) : _shellOpen(path),
    );
    // The error code doesn't survive the FFI call, so needing administrator
    // can't be told from other failures.
    if (exe && launched.error != 0) {
      throw GaiaReadException(
        "Windows wouldn't start $file. If it needs administrator rights, "
        'Gaia never opens anything as administrator; the user can open it '
        'themselves.',
      );
    }
    if (launched.error != 0) {
      throw GaiaReadException(
        "Windows couldn't open $file (error ${launched.error}).",
      );
    }
    return (pid: launched.pid, exe: launched.exe);
  }

  /// The exe's own path for a Start app whose ID is its path, as
  /// `shell:AppsFolder\{known folder}\charmap.exe`, which [_createProcess]
  /// can't open (BUG-356); [file] itself otherwise.
  static String _startAppExe(String file) {
    const prefix = r'shell:AppsFolder\';
    if (!file.toLowerCase().startsWith(prefix.toLowerCase())) return file;
    var path = file.substring(prefix.length);
    if (RegExp(r'^\{[0-9a-fA-F-]{36}\}\\').hasMatch(path)) {
      final folder = _knownFolder(path.substring(0, 38));
      if (folder == null) return file;
      path = p.windows.join(folder, path.substring(39));
    }
    return p.windows.isAbsolute(path) ? path : file;
  }

  /// The path of the known folder [id], such as `{1AC14E77-…}` for System32.
  static String? _knownFolder(String id) {
    final guid = GUIDFromString(id);
    final path = calloc<Pointer<Utf16>>();
    try {
      if (FAILED(SHGetKnownFolderPath(guid, 0, 0, path))) return null;
      try {
        return path.value.toDartString();
      } finally {
        CoTaskMemFree(path.value);
      }
    } finally {
      free(guid);
      free(path);
    }
  }

  /// Starts exe [file] in its own folder, as a double-click would, but never
  /// elevated: one that needs administrator fails. A failure's error is
  /// never 0, though GetLastError may read 0 after the FFI call.
  static ({int pid, String? exe, int error}) _createProcess(String file) {
    final startup = calloc<STARTUPINFO>();
    final process = calloc<PROCESS_INFORMATION>();
    final application = file.toNativeUtf16();
    // Writable, as CreateProcess needs, and quoted as its own argv[0].
    final command = '"$file"'.toNativeUtf16();
    final folder = p.windows.dirname(file).toNativeUtf16();
    try {
      startup.ref.cb = sizeOf<STARTUPINFO>();
      if (CreateProcess(
            application,
            command,
            nullptr,
            nullptr,
            FALSE,
            0,
            nullptr,
            folder,
            startup,
            process,
          ) ==
          0) {
        final error = GetLastError();
        return (pid: 0, exe: null, error: error == 0 ? -1 : error);
      }
      CloseHandle(process.ref.hThread);
      CloseHandle(process.ref.hProcess);
      return (
        pid: process.ref.dwProcessId,
        exe: p.windows.basenameWithoutExtension(file),
        error: 0,
      );
    } finally {
      free(startup);
      free(process);
      free(application);
      free(command);
      free(folder);
    }
  }

  /// `ShellExecuteEx` with no verb, on a thread of its own: a slow file
  /// association holds it. It asks to elevate what needs administrator, so an
  /// exe goes by [_createProcess].
  static ({int pid, String? exe, int error}) _shellOpen(String file) {
    // SEE_MASK_NOCLOSEPROCESS, SEE_MASK_NOASYNC (this thread ends soon after)
    // and SEE_MASK_FLAG_NO_UI, which the win32 package has no names for.
    const mask = 0x40 | 0x100 | 0x400;
    CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
    final info = calloc<SHELLEXECUTEINFO>();
    final path = file.toNativeUtf16();
    try {
      info.ref
        ..cbSize = sizeOf<SHELLEXECUTEINFO>()
        ..fMask = mask
        ..lpFile = path
        ..nShow = SW_SHOWNORMAL;
      if (ShellExecuteEx(info) == 0) {
        return (pid: 0, exe: null, error: GetLastError());
      }
      final process = info.ref.hProcess;
      if (process == 0) return (pid: 0, exe: null, error: 0);
      final size = calloc<Uint32>()..value = MAX_PATH;
      final name = wsalloc(MAX_PATH);
      try {
        final exe = QueryFullProcessImageName(process, 0, name, size) == 0
            ? null
            : p.windows.basenameWithoutExtension(name.toDartString());
        return (pid: GetProcessId(process), exe: exe, error: 0);
      } finally {
        CloseHandle(process);
        free(size);
        free(name);
      }
    } finally {
      free(info);
      free(path);
      CoUninitialize();
    }
  }

  @override
  bool running(int pid) {
    if (pid == 0) return false;
    final process = OpenProcess(SYNCHRONIZE, FALSE, pid);
    if (process == 0) return false;
    try {
      return WaitForSingleObject(process, 0) == WAIT_TIMEOUT;
    } finally {
      CloseHandle(process);
    }
  }

  @override
  Map<int, int> processParents() => gaiaProcessParents();

  @override
  Set<String> appIdsOf(GaiaForegroundWindow window) => {
    ?gaiaWindowAppId(window.hwnd)?.toLowerCase(),
    ?gaiaProcessAppId(window.pid)?.toLowerCase(),
  };

  @override
  ({String? exe, String? appId}) handler(
    String assoc, {
    required bool protocol,
  }) => gaiaHandlerOf(assoc, protocol: protocol);

  @override
  String? startAppTarget(String id) => gaiaStartAppTarget(id);

  @override
  String? shortcutTarget(String path) => gaiaLinkTarget(path);

  @override
  bool minimized(int hwnd) => IsIconic(hwnd) != 0;

  @override
  void restore(int hwnd) => ShowWindowAsync(hwnd, SW_RESTORE);

  @override
  void minimize(int hwnd) => ShowWindowAsync(hwnd, SW_MINIMIZE);

  @override
  void maximize(int hwnd) => ShowWindowAsync(hwnd, SW_MAXIMIZE);

  @override
  Future<bool> place(
    int hwnd, {
    int? left,
    int? top,
    int? width,
    int? height,
  }) async {
    bool placed() => IsZoomed(hwnd) == 0 && IsIconic(hwnd) == 0;
    if (!placed()) {
      ShowWindowAsync(hwnd, SW_SHOWNOACTIVATE);
      final until = DateTime.now().add(const Duration(seconds: 2));
      var again = true;
      while (!placed() && DateTime.now().isBefore(until)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        // One minimized from maximized comes back maximized: once more
        // restores it.
        if (again && IsIconic(hwnd) == 0 && IsZoomed(hwnd) != 0) {
          again = false;
          ShowWindowAsync(hwnd, SW_SHOWNOACTIVATE);
        }
      }
      // Its frame now is its maximized one, which a move would go by.
      if (!placed()) return false;
    }
    final frame = gaiaWindowFrame(hwnd);
    final rect = calloc<RECT>();
    try {
      GetWindowRect(hwnd, rect);
      // SetWindowPos counts the invisible resize borders the frame leaves out.
      final dl = frame.left - rect.ref.left;
      final dt = frame.top - rect.ref.top;
      final dr = rect.ref.right - (frame.left + frame.width);
      final db = rect.ref.bottom - (frame.top + frame.height);
      SetWindowPos(
        hwnd,
        NULL,
        (left ?? frame.left) - dl,
        (top ?? frame.top) - dt,
        (width ?? frame.width) + dl + dr,
        (height ?? frame.height) + dt + db,
        // SWP_ASYNCWINDOWPOS, which the win32 package has no name for: a
        // window that doesn't answer can't hold Gaia up.
        SWP_NOZORDER | SWP_NOACTIVATE | 0x4000,
      );
    } finally {
      free(rect);
    }
    return true;
  }

  @override
  void close(int hwnd) => PostMessage(hwnd, WM_CLOSE, 0, 0);

  late final _elevated = gaiaProcessElevated(GetCurrentProcessId());

  @override
  bool elevatedAboveGaia(int pid) => !_elevated && gaiaProcessElevated(pid);

  @override
  Future<bool> writeClipboard(String text) => gaiaWriteClipboard(text);

  @override
  Future<void> pumped(
    int hwnd, {
    required int times,
    required Duration limit,
  }) => Isolate.run(() {
    // Blocking, so off the UI thread.
    final until = DateTime.now().add(limit);
    final result = calloc<IntPtr>();
    try {
      for (var i = 0; i < times; i++) {
        final left = until.difference(DateTime.now()).inMilliseconds;
        if (left <= 0) return;
        if (SendMessageTimeout(
              hwnd,
              WM_NULL,
              0,
              0,
              SMTO_NORMAL,
              left,
              result,
            ) ==
            0) {
          return;
        }
      }
    } finally {
      free(result);
    }
  });

  @override
  GaiaSavedClipboard? saveClipboard() => gaiaSaveClipboard();

  @override
  void restoreClipboard(GaiaSavedClipboard saved) {
    if (gaiaClipboardIsOurs()) gaiaRestoreClipboard(saved);
  }

  static const _extended = {
    VK_LWIN,
    VK_DELETE,
    VK_INSERT,
    VK_HOME,
    VK_END,
    VK_PRIOR,
    VK_NEXT,
    VK_UP,
    VK_DOWN,
    VK_LEFT,
    VK_RIGHT,
  };
}
