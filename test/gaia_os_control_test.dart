import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:voyager/features/gaia/host/gaia_os_control.dart';
import 'package:voyager/features/gaia/host/gaia_selection.dart';
import 'package:voyager/features/gaia/host/gaia_voyager_reads.dart';
import 'package:voyager/features/gaia/host/gaia_window_context.dart';
import 'package:win32/win32.dart';

const _target = (
  hwnd: 7,
  pid: 70,
  exe: 'notepad',
  app: 'Notepad',
  title: 'notes.txt',
  console: false,
);

GaiaControlMatch _button({bool sensitive = false, int left = 10}) => (
  type: 'Button',
  sensitive: sensitive,
  left: left,
  top: 10,
  right: left + 20,
  bottom: 30,
  offscreen: false,
  exact: true,
  focused: false,
  text: null,
  label: null,
  name: null,
  picks: false,
  browserUi: false,
  expanded: false,
);

/// A field as [_Backend.find] gives it: [text] what it holds.
GaiaControlMatch _field({
  String type = 'Edit',
  String? text,
  bool offscreen = false,
  bool exact = true,
  bool focused = true,
  int top = 10,
  String? label,
  String? name,
  bool picks = false,
  bool browserUi = false,
  bool expanded = false,
}) => (
  type: type,
  sensitive: false,
  left: 10,
  top: top,
  right: 30,
  bottom: top + 20,
  offscreen: offscreen,
  exact: exact,
  focused: focused,
  text: text,
  label: label,
  name: name,
  picks: picks,
  browserUi: browserUi,
  expanded: expanded,
);

class _Backend implements GaiaInputBackend {
  GaiaForegroundWindow? window = _target;
  var front = 7;
  var gaiaInFront = false;
  var activates = true;
  var rootUnder = 7;
  var matches = <GaiaControlMatch>[_button()];
  String? url;
  bool? sensitiveFocus = false;

  /// Whether what has focus is a text box (BUG-493).
  bool editableFocus = true;
  var modifiers = false;
  var escape = false;
  var swapped = false;

  /// What [send] takes of each call; all when null.
  int? sendLimit;
  final sent = <GaiaInputEvent>[];
  final calls = <List<GaiaInputEvent>>[];
  final cursor = <(int, int)>[];
  var activated = 0;

  /// How many asks Windows refuses before it agrees: no right to the foreground.
  var refusals = 0;

  /// How many asks Windows agrees to and then does nothing about.
  var ignoredAsks = 0;

  /// [GaiaInputBackend.lastInput]: what's sent moves it, and tests move it as a
  /// user would.
  var inputTick = 0;

  /// Other windows, by hwnd.
  final windows = <int, GaiaForegroundWindow>{};

  /// How many looks at the foreground it takes Windows to switch; never when
  /// null. Windows agrees to a switch before it has made it.
  int? activateLag = 0;

  /// Runs at each look while a switch is pending.
  void Function()? duringSwitch;
  var _switching = false;

  /// Runs once per [send], after it, to change things mid-run.
  void Function()? onSend;

  /// Runs at each look at the foreground, before it's read.
  void Function()? onForeground;

  @override
  GaiaForegroundWindow? target(int gaiaPid) => window;

  /// Windows that have closed.
  final closed = <int>{};
  @override
  GaiaForegroundWindow? describe(int hwnd) =>
      closed.contains(hwnd) ? null : windows[hwnd] ?? window;
  @override
  int foreground() {
    onForeground?.call();
    if (_switching) {
      duringSwitch?.call();
      if (activateLag case final lag? when lag <= 0) {
        front = _switchTo;
        _switching = false;
      } else if (activateLag != null) {
        activateLag = activateLag! - 1;
      }
    }
    return front;
  }

  @override
  bool inFrontOfTarget(int hwnd, int gaiaPid) => gaiaInFront;
  @override
  bool activate(int hwnd) {
    activated++;
    if (refusals > 0) {
      refusals--;
      return false;
    }
    if (ignoredAsks > 0) {
      ignoredAsks--;
      return true;
    }
    _switching = activates;
    _switchTo = hwnd;
    return activates;
  }

  var _switchTo = _target.hwnd;

  /// What [listWindows] gives, front first.
  var listed = <GaiaListedWindow>[];

  /// The Start menu's apps.
  var apps = <({String name, String id})>[];
  final launched = <String>[];

  /// What [launch] answers; it throws for null.
  ({int pid, String? exe})? launchAnswer = (pid: 0, exe: null);

  /// Runs once per [launch], after it: an app opening its window.
  void Function()? onLaunch;
  final runningPids = <int>{};
  final minimizedWindows = <int>{};
  final restored = <int>[];

  /// How many looks a restore takes to show, and whether it comes in front,
  /// as SW_RESTORE activates.
  int restoreLag = 0;
  bool restoreActivates = false;
  void Function()? onRestore;

  @override
  List<GaiaListedWindow> listWindows() => listed;
  @override
  Future<List<({String name, String id})>> startApps() async => apps;
  @override
  Future<({int pid, String? exe})> launch(String file) async {
    launched.add(file);
    onLaunch?.call();
    return launchAnswer ?? (throw GaiaReadException("Windows couldn't open."));
  }

  @override
  bool running(int pid) => runningPids.contains(pid);

  /// Each process's parent, and each window's app IDs, by hwnd.
  final parents = <int, int>{};
  final appIds = <int, Set<String>>{};

  /// What opens each extension or scheme, and where each Start app points.
  final handlers = <String, ({String? exe, String? appId})>{};
  final startTargets = <String, String>{};
  final shortcutTargets = <String, String>{};

  @override
  Map<int, int> processParents() => parents;
  @override
  Set<String> appIdsOf(GaiaForegroundWindow window) => {
    for (final id in appIds[window.hwnd] ?? const <String>{}) id.toLowerCase(),
  };
  @override
  ({String? exe, String? appId}) handler(
    String assoc, {
    required bool protocol,
  }) => handlers[assoc] ?? (exe: null, appId: null);
  @override
  String? startAppTarget(String id) => startTargets[id];
  @override
  String? shortcutTarget(String path) => shortcutTargets[path];
  @override
  bool minimized(int hwnd) {
    if (restored.contains(hwnd) && restoreLag-- <= 0) {
      minimizedWindows.remove(hwnd);
    }
    return minimizedWindows.contains(hwnd);
  }

  @override
  void restore(int hwnd) {
    restored.add(hwnd);
    onRestore?.call();
    if (restoreActivates) front = hwnd;
    if (restoreLag <= 0) minimizedWindows.remove(hwnd);
  }

  /// What `os_window` did, as "minimize 99".
  final arranged = <String>[];

  /// Runs once per minimize: Windows bringing up the next window.
  void Function()? onMinimize;
  @override
  void minimize(int hwnd) {
    arranged.add('minimize $hwnd');
    onMinimize?.call();
  }

  @override
  void maximize(int hwnd) => arranged.add('maximize $hwnd');
  @override
  Future<bool> place(
    int hwnd, {
    int? left,
    int? top,
    int? width,
    int? height,
  }) async {
    if (stuck) return false;
    arranged.add('move $hwnd $left,$top ${width}x$height');
    return true;
  }

  /// A window that won't come out of maximized, so can't be placed.
  var stuck = false;
  @override
  void close(int hwnd) => arranged.add('close $hwnd');

  /// Pids that run as administrator while Voyager doesn't.
  final elevated = <int>{};
  @override
  bool elevatedAboveGaia(int pid) => elevated.contains(pid);

  /// What's been written to the clipboard; another app holds it while
  /// [clipboardBusy].
  final clipboard = <String>[];
  var clipboardBusy = false;
  @override
  Future<bool> writeClipboard(String text) async {
    if (clipboardBusy) return false;
    clipboard.add(text);
    return true;
  }

  /// What the user had copied, and each time it was put back, as how many
  /// sends had gone by then.
  final GaiaSavedClipboard userCopy = (
    formats: [(CF_UNICODETEXT, Uint8List(2))],
    private: false,
  );
  final restoredAfter = <int>[];
  @override
  GaiaSavedClipboard? saveClipboard() => clipboardBusy ? null : userCopy;
  @override
  void restoreClipboard(GaiaSavedClipboard saved) {
    expect(saved, same(userCopy));
    restoredAfter.add(calls.length);
  }

  /// Each wait for the target to handle its input, as the window and how
  /// many sends had gone by then.
  final pumps = <(int, int)>[];
  @override
  Future<void> pumped(
    int hwnd, {
    required int times,
    required Duration limit,
  }) async => pumps.add((hwnd, calls.length));

  @override
  int rootAt(int x, int y) => gaiaOver != null && !seeingThrough
      ? gaiaOver!
      : rootAtPoint?.call(x, y) ?? rootUnder;

  /// The top-level window at each point, where it isn't [rootUnder] for all,
  /// as the taskbar over the bottom (BUG-555).
  int Function(int x, int y)? rootAtPoint;

  /// A Gaia window over the target, which [seeThrough] lets the mouse
  /// through; and each send, as whether it went while it did.
  int? gaiaOver;
  var seeingThrough = false;
  final sentThrough = <bool>[];

  /// The points each [seeThrough] was for.
  final seenThroughAt = <List<({int x, int y})>>[];
  @override
  List<int> seeThrough(int gaiaPid, List<({int x, int y})> at) {
    seenThroughAt.add(at);
    if (gaiaOver == null) return const [];
    seeingThrough = true;
    return [gaiaOver!];
  }

  @override
  void solid(List<int> hwnds) {
    if (hwnds.isNotEmpty) seeingThrough = false;
  }

  /// Window classes, by hwnd; none for the rest.
  final classes = <int, String>{};
  @override
  String windowClass(int hwnd) => classes[hwnd] ?? '';
  @override
  ({int left, int top, int width, int height}) frame(int hwnd) =>
      (left: 0, top: 0, width: 800, height: 600);

  /// What [find] gives for a name, or for "name/type", where it isn't
  /// [matches].
  final named = <String, List<GaiaControlMatch>>{};
  @override
  Future<GaiaWindowScan?> find(
    int hwnd, {
    required bool browser,
    required ({String name, String? type}) control,
  }) async => (
    url: url,
    tree: '',
    cut: false,
    sensitive: const <({int left, int top, int right, int bottom})>[],
    unjudged: const <({int left, int top, int right, int bottom})>[],
    matches:
        named['${control.name}/${control.type}'] ??
        named[control.name] ??
        matches,
    controls: 0,
    hasDocument: false,
    sensitiveFocused: false,
    anyFocused: false,
    editableFocused: false,
  );
  @override
  Future<String?> address(int hwnd) async => url;

  /// What [listItems] gives (GAIA_ROUTINES_HLD.md §15.3).
  var items = <String>[];

  /// Whether the browser's own list, as Chrome's autofill, is open.
  var browserList = false;

  /// [items] with those out of the list's view, when set.
  List<String>? allItems;
  @override
  Future<GaiaListScan?> listItems(
    int hwnd, {
    required bool browser,
    bool offscreen = false,
  }) async => (
    options: offscreen ? allItems ?? items : items,
    browserList: browserList,
  );

  /// What each [scrollList] does to [items]; it answers whether it scrolled.
  bool Function()? onScrollList;
  var listScrolls = 0;
  @override
  Future<bool?> scrollList(int hwnd, {required bool browser}) async {
    listScrolls++;
    return onScrollList?.call() ?? false;
  }

  /// What [readText] gives, by hwnd.
  final texts = <int, String>{};
  @override
  Future<String?> readText(int hwnd) async => texts[hwnd];

  /// What [controlAt] gives, for any point (BUG-500); [gaiaPointed] when
  /// [gaiaOver] isn't let through (BUG-539).
  GaiaPointedControl? pointed;
  GaiaPointedControl? gaiaPointed;
  @override
  Future<GaiaPointedControl?> controlAt(
    GaiaForegroundWindow window,
    ({int x, int y}) at,
  ) async {
    final there = gaiaOver != null && !seeingThrough
        ? gaiaPointed
        : pointedAt?.call(at) ?? pointed;
    onControlAt?.call();
    return there;
  }

  /// What [controlAt] gives at a point, where it gives anything (BUG-564).
  GaiaPointedControl? Function(({int x, int y}) at)? pointedAt;

  /// Runs after each [controlAt]: a page that moves on (BUG-553).
  void Function()? onControlAt;

  /// What [direct] answers (GAIA_AUTONOMY_HLD.md §13.3); null for an app that
  /// didn't answer in time. No pattern by default, so a step goes as input.
  GaiaDirectResult? directAnswer = (ran: null, miss: GaiaDirectMiss.noPattern);

  /// Each direct call, as its kind, control and point.
  final directs = <(GaiaDirectKind, String?, ({int x, int y}))>[];

  /// The text each direct call typed.
  final typed = <String?>[];

  /// Runs once per [direct], before it answers: a dialog the call opened.
  void Function()? onDirect;

  /// How long [direct] takes to answer after [onDirect]: a modal dialog holds
  /// the call that opened it.
  var directHold = Duration.zero;
  @override
  Future<GaiaDirectResult?> direct(
    int hwnd, {
    required bool browser,
    required ({String name, String? type})? control,
    required ({int x, int y}) at,
    required GaiaDirectAct act,
  }) async {
    directs.add((act.kind, control?.name, at));
    typed.add(act.text);
    onDirect?.call();
    await Future<void>.delayed(directHold);
    return directAnswer;
  }

  final cloakedWindows = <int>{};
  @override
  bool cloaked(int hwnd) => cloakedWindows.contains(hwnd);

  /// The pinned app's windows, as [appWindows] lists them.
  var appWindowList = <int>[];
  @override
  List<int> appWindows(int pid, int owner) => appWindowList;

  /// Owner windows, by hwnd; none for the rest.
  final owners = <int, int>{};
  @override
  int owner(int hwnd) => owners[hwnd] ?? 0;
  @override
  Future<GaiaFocusState?> focus(int hwnd, {required bool browser}) async =>
      switch (sensitiveFocus) {
        final sensitive? => (sensitive: sensitive, editable: editableFocus),
        null => null,
      };
  @override
  bool modifiersDown() => modifiers;
  @override
  bool escapeDown() => escape;
  @override
  int lastInput() => inputTick;
  @override
  bool watchInput(bool on) => on;

  /// When the user last switched windows from the keyboard, if they have.
  DateTime? userSwitchAt;
  @override
  Duration? sinceUserSwitch() {
    final at = userSwitchAt;
    return at == null ? null : DateTime.now().difference(at);
  }

  @override
  void moveCursor(int x, int y) => cursor.add((x, y));

  /// Where the user moved the mouse to, if they did; else where Gaia put it.
  ({int x, int y})? userMoved;
  @override
  ({int x, int y}) cursorAt() =>
      userMoved ??
      (cursor.isEmpty ? (x: 0, y: 0) : (x: cursor.last.$1, y: cursor.last.$2));
  @override
  bool get buttonsSwapped => swapped;
  @override
  int send(List<GaiaInputEvent> events) {
    final took = sendLimit ?? events.length;
    calls.add(events);
    sentThrough.add(seeingThrough);
    sent.addAll(events.take(took));
    inputTick++;
    sendLimit = null;
    onSend?.call();
    return took;
  }
}

void main() {
  late _Backend backend;
  late List<String> excluded;
  late bool vault;
  late GaiaOsControl control;

  setUp(() {
    backend = _Backend();
    excluded = [];
    vault = false;
    control = GaiaOsControl(
      companionPid: () => 1,
      exclusions: () => excluded,
      vaultUnlocked: () => vault,
      voyagerPid: 70,
      backend: backend,
      settle: Duration.zero,
      modifierWait: const Duration(milliseconds: 40),
      activateWait: const Duration(milliseconds: 200),
    );
  });

  Future<Map<String, Object?>> plan(
    String tool,
    Map<String, Object?> arguments,
  ) => control.plan('chat', 'card', tool, arguments);

  Future<Map<String, Object?>> run({
    bool once = true,
    Future<void> Function()? check,
  }) => control.run('card', once: once, check: check ?? () async {});

  Matcher refused(String words) => throwsA(
    isA<GaiaReadException>().having(
      (e) => e.message,
      'message',
      contains(words),
    ),
  );

  List<Map<Object?, Object?>> stepsOf(Map<String, Object?> card) =>
      (card['steps']! as List).cast();

  group('plan', () {
    test(
      'shows the window and each resolved control; nothing is sent',
      () async {
        final card = await plan('os_click', {'name': 'Save', 'type': 'Button'});
        expect(card['window'], 'Notepad: "notes.txt"');
        expect(stepsOf(card).single, {
          'label': 'Click Button "Save" [10,10 20x20]',
          'resolved': true,
          // The marker hovering the step shows (GAIA_AUTONOMY_HLD.md §6.4).
          'flash': {
            'kind': 'mark',
            'x': 20,
            'y': 20,
            'left': 10,
            'top': 10,
            'right': 30,
            'bottom': 30,
            'label': 'Save',
          },
        });
        expect(backend.calls, isEmpty);
      },
    );

    test('a control not on screen yet is shown as such, unresolved', () async {
      backend.matches = [];
      final card = await plan('os_click', {'name': 'Save'});
      expect(stepsOf(card).single['resolved'], false);
      expect(stepsOf(card).single['label'], contains('not on screen yet'));
    });

    test('coordinates are a resolved target, inside the window only', () async {
      final card = await plan('os_click', {'x': 40, 'y': 50});
      expect(stepsOf(card).single['label'], 'Click at 40, 50');
      expect(stepsOf(card).single['resolved'], true);
      await expectLater(
        plan('os_click', {'x': 900, 'y': 50}),
        refused('outside'),
      );
    });

    test('several of a name need a point to choose by', () async {
      backend.matches = [_button(), _button(left: 100)];
      await expectLater(
        plan('os_click', {'name': 'Save'}),
        refused('2 controls'),
      );
      final card = await plan('os_click', {'name': 'Save', 'x': 105, 'y': 15});
      expect(stepsOf(card).single['label'], contains('[100,10'));
    });

    test('refuses excluded apps, sites and an unlocked vault', () async {
      excluded = ['notepad'];
      await expectLater(plan('os_key', {'keys': 'Enter'}), refused('excluded'));
      excluded = [];
      vault = true;
      await expectLater(plan('os_key', {'keys': 'Enter'}), refused('vault'));
      vault = false;
      backend.window = (
        hwnd: 7,
        pid: 71,
        exe: 'chrome',
        app: 'Chrome',
        title: 'Bank',
        console: false,
      );
      excluded = ['bank.example'];
      backend.url = 'https://bank.example/login';
      await expectLater(plan('os_key', {'keys': 'Enter'}), refused('excluded'));
      backend.url = null;
      await expectLater(plan('os_key', {'keys': 'Enter'}), refused('address'));
    });

    test('never types into a sensitive field by name', () async {
      backend.matches = [_button(sensitive: true)];
      await expectLater(
        plan('os_type', {'name': 'Password', 'text': 'x'}),
        refused('never types'),
      );
    });

    test('no window, or malformed calls, are refused', () async {
      await expectLater(plan('os_click', const {}), refused('needs a name'));
      await expectLater(plan('os_type', const {}), refused('needs text'));
      await expectLater(
        plan('os_type', {'text': 'x' * 2001}),
        refused('at most 2000'),
      );
      await expectLater(
        plan('os_key', {'keys': 'Win+R'}),
        refused('Windows key'),
      );
      await expectLater(
        plan('os_key', {'keys': 'Ctrl+Nope'}),
        refused('Unknown'),
      );
      await expectLater(
        plan('os_steps', {
          'steps': [
            for (var i = 0; i < 21; i++) {'action': 'key', 'keys': 'A'},
          ],
        }),
        refused('at most 20'),
      );
      backend.window = null;
      await expectLater(plan('os_key', {'keys': 'A'}), refused('no window'));
    });
  });

  group('run', () {
    test('clicks the middle of the control as it is now', () async {
      await plan('os_click', {'name': 'Save'});
      backend.matches = [_button(left: 100)];
      final result = await run();
      expect(result['ran'], 1);
      expect(result.containsKey('stopped'), isFalse);
      expect(backend.cursor.single, (110, 20));
      expect(backend.calls.single.map((e) => (e as GaiaMouseEvent).flags), [
        MOUSEEVENTF_LEFTDOWN,
        MOUSEEVENTF_LEFTUP,
      ]);
    });

    test('a double click, a right click, and a swapped mouse', () async {
      await plan('os_steps', {
        'steps': [
          {'action': 'click', 'x': 1, 'y': 1, 'double': true},
          {'action': 'click', 'x': 1, 'y': 1, 'button': 'right'},
        ],
      });
      backend.swapped = true;
      await run();
      expect(backend.calls[0].length, 4);
      expect(
        (backend.calls[0][0] as GaiaMouseEvent).flags,
        MOUSEEVENTF_RIGHTDOWN,
      );
      expect(
        (backend.calls[1][0] as GaiaMouseEvent).flags,
        MOUSEEVENTF_LEFTDOWN,
      );
    });

    test('scrolls by notches, down as negative', () async {
      await plan('os_scroll', {'direction': 'down', 'amount': 2});
      await run();
      expect(backend.cursor.single, (400, 300));
      final wheel = backend.calls.single.single as GaiaMouseEvent;
      expect(wheel.flags, MOUSEEVENTF_WHEEL);
      expect(wheel.data, -240);
    });

    test('a chord goes as one call, released in reverse', () async {
      await plan('os_key', {'keys': 'Ctrl+Shift+S'});
      await run();
      expect(backend.calls.single, const [
        GaiaKeyEvent(VK_CONTROL, up: false),
        GaiaKeyEvent(VK_SHIFT, up: false),
        GaiaKeyEvent(0x53, up: false),
        GaiaKeyEvent(0x53, up: true),
        GaiaKeyEvent(VK_SHIFT, up: true),
        GaiaKeyEvent(VK_CONTROL, up: true),
      ]);
    });

    test('types, Enter as its key, and an emoji in one piece', () async {
      await plan('os_type', {'text': 'a\n😀'});
      await run();
      expect(backend.sent.whereType<GaiaUnicodeEvent>().map((e) => e.unit), [
        0x61,
        0x61,
        0xD83D,
        0xD83D,
        0xDE00,
        0xDE00,
      ]);
      expect(backend.sent, contains(const GaiaKeyEvent(VK_RETURN, up: false)));
    });

    test('brings the window up from behind Gaia, for the first step', () async {
      backend
        ..front = 99
        ..gaiaInFront = true;
      await plan('os_key', {'keys': 'A'});
      await run();
      expect(backend.activated, 1);
      expect(backend.front, 7);
    });

    test('waits for Windows to finish bringing it up (BUG-337)', () async {
      backend
        ..front = 99
        ..gaiaInFront = true
        ..activateLag = 3;
      await plan('os_key', {'keys': 'A'});
      final result = await run();
      expect(result['stopped'], isNull);
      expect(result['ran'], 1);
      expect(backend.front, 7);
      expect(backend.sent, contains(const GaiaKeyEvent(0x41, up: false)));
    });

    test('stops, sending nothing, if it never comes up', () async {
      backend
        ..front = 99
        ..gaiaInFront = true
        ..activateLag = null;
      await plan('os_key', {'keys': 'A'});
      final result = await run();
      expect(result['stopped'], contains("wouldn't bring"));
      expect(result['ran'], 0);
      expect(backend.calls, isEmpty);
    });

    test('stops, sending nothing, if Windows refuses', () async {
      backend
        ..front = 99
        ..gaiaInFront = true
        ..activates = false;
      await plan('os_key', {'keys': 'A'});
      final result = await run();
      expect(result['stopped'], contains("wouldn't bring"));
      expect(backend.calls, isEmpty);
    });

    test('stops, sending nothing, if another app takes the front during the '
        'switch', () async {
      backend
        ..front = 99
        ..gaiaInFront = true
        ..activateLag = null
        ..duringSwitch = () => backend.gaiaInFront = false;
      await plan('os_key', {'keys': 'A'});
      final result = await run();
      expect(result['stopped'], contains('changed'));
      expect(backend.calls, isEmpty);
    });

    test('Esc during the switch stops it', () async {
      backend
        ..front = 99
        ..gaiaInFront = true
        ..activateLag = null
        ..duringSwitch = () => backend.escape = true;
      await plan('os_key', {'keys': 'A'});
      final result = await run();
      expect(result['stopped'], contains('Esc'));
      expect(backend.calls, isEmpty);
    });

    test('stops if the window in front is another app', () async {
      backend.front = 99;
      await plan('os_key', {'keys': 'A'});
      final result = await run();
      expect(result['stopped'], contains('changed'));
      expect(result['ran'], 0);
      expect(backend.calls, isEmpty);
    });

    test('stops when a step changes the window, sending no more', () async {
      await plan('os_steps', {
        'steps': [
          {'action': 'key', 'keys': 'A'},
          {'action': 'key', 'keys': 'B'},
        ],
      });
      backend.onSend = () => backend.front = 99;
      final result = await run();
      expect(result['ran'], 1);
      expect(result['stopped'], contains('changed'));
      expect(backend.calls.length, 1);
    });

    test(
      'Gaia in front partway through a run approved once stops it',
      () async {
        await plan('os_steps', {
          'steps': [
            {'action': 'key', 'keys': 'A'},
            {'action': 'key', 'keys': 'B'},
          ],
        });
        backend.gaiaInFront = true;
        backend.onSend = () => backend.front = 99;
        final result = await run();
        expect(result['ran'], 1);
        expect(backend.activated, 0);
      },
    );

    test('stops if something covers the point', () async {
      backend.rootUnder = 99;
      await plan('os_click', {'name': 'Save'});
      final result = await run();
      expect(result['stopped'], contains('covering'));
      expect(backend.calls, isEmpty);
    });

    test('clicks and scrolls through a Gaia window over the target', () async {
      backend.gaiaOver = 50;
      await plan('os_steps', {
        'steps': [
          {'action': 'click', 'name': 'Save'},
          {'action': 'scroll', 'direction': 'down', 'amount': 3},
        ],
      });
      final result = await run();
      expect(result['stopped'], isNull);
      expect(backend.calls.length, 2);
      expect(backend.sentThrough, [true, true]);
      // Only Gaia's windows over the point itself.
      expect(backend.seenThroughAt, everyElement(hasLength(1)));
      // Solid again once the target has had each.
      expect(backend.seeingThrough, isFalse);
      expect(backend.pumps.map((p) => p.$1), [_target.hwnd, _target.hwnd]);
    });

    test('stops if the control has gone', () async {
      await plan('os_click', {'name': 'Save'});
      backend.matches = [];
      final result = await run();
      expect(result['stopped'], contains('not on screen'));
    });

    test('stops if the browser moved to an excluded site', () async {
      backend.window = (
        hwnd: 7,
        pid: 71,
        exe: 'chrome',
        app: 'Chrome',
        title: 'Page',
        console: false,
      );
      excluded = ['bank.example'];
      backend.url = 'https://fine.example/';
      await plan('os_key', {'keys': 'Tab'});
      backend.url = 'https://bank.example/';
      final result = await run();
      expect(result['stopped'], contains('excluded'));
      expect(backend.calls, isEmpty);
    });

    test('stops if the vault was unlocked since the plan', () async {
      await plan('os_key', {'keys': 'A'});
      vault = true;
      expect((await run())['stopped'], contains('vault'));
    });

    test('the check runs before each step, and stops it', () async {
      await plan('os_steps', {
        'steps': [
          {'action': 'key', 'keys': 'A'},
          {'action': 'key', 'keys': 'B'},
        ],
      });
      var checks = 0;
      final result = await run(
        check: () async {
          if (++checks == 2) {
            throw GaiaReadException('aborted: Gaia is aborted.');
          }
        },
      );
      expect(result['ran'], 1);
      expect(result['stopped'], contains('aborted'));
    });

    test('refuses typing where focus is sensitive, or unknown', () async {
      backend.sensitiveFocus = true;
      await plan('os_type', {'text': 'hunter2'});
      expect((await run())['stopped'], contains('never types'));
      expect(backend.calls, isEmpty);
      backend.sensitiveFocus = null;
      await plan('os_type', {'text': 'hunter2'});
      expect((await run())['stopped'], isNotNull);
      expect(backend.calls, isEmpty);
    });

    for (final (name, moveBy) in [('Tab', '\t'), ('Enter', '\n')]) {
      test('$name into a sensitive field stops the text there', () async {
        backend.onSend = () {
          if (backend.sent.any((event) => event is GaiaKeyEvent)) {
            backend.sensitiveFocus = true;
          }
        };
        await plan('os_type', {'text': 'alice${moveBy}hunter2'});
        expect((await run())['stopped'], contains('never types'));
        final typed = String.fromCharCodes(
          backend.sent
              .whereType<GaiaUnicodeEvent>()
              .where((e) => !e.up)
              .map((e) => e.unit),
        );
        expect(typed, 'alice');
      });
    }

    test(
      'in a sensitive field, keys that type are refused and others go',
      () async {
        backend.sensitiveFocus = true;
        await plan('os_key', {'keys': 'Ctrl+V'});
        expect((await run())['stopped'], contains('never types'));
        expect(backend.calls, isEmpty);
        await plan('os_key', {'keys': 'Shift+Insert'});
        expect((await run())['stopped'], contains('never types'));
        expect(backend.calls, isEmpty);
        await plan('os_key', {'keys': 'Tab'});
        expect((await run())['stopped'], isNull);
        expect(backend.calls, isNotEmpty);
      },
    );

    test('a shortcut with a character, as Ctrl+- to zoom out, types nothing, '
        'so goes whatever has focus; Ctrl+Alt, AltGr, still types '
        '(BUG-547)', () async {
      backend.sensitiveFocus = null;
      await plan('os_key', {'keys': 'Ctrl+-'});
      expect((await run())['stopped'], isNull);
      expect(backend.calls, hasLength(1));
      for (final keys in ['Ctrl+Alt+e', 'Ctrl+V', 'a']) {
        await plan('os_key', {'keys': keys});
        expect((await run())['stopped'], isNotNull, reason: keys);
      }
      expect(backend.calls, hasLength(1));
    });

    test('waits for a held modifier, as approving with Ctrl+Enter', () async {
      backend.modifiers = true;
      await plan('os_key', {'keys': 'A'});
      final running = run();
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(backend.calls, isEmpty);
      backend.modifiers = false;
      expect((await running)['ran'], 1);
    });

    test('a modifier never let go stops it', () async {
      backend.modifiers = true;
      await plan('os_key', {'keys': 'A'});
      expect((await run())['stopped'], contains('modifier'));
      expect(backend.calls, isEmpty);
    });

    test('Esc stops mid-text', () async {
      await plan('os_type', {'text': 'x' * 150});
      backend.onSend = () => backend.escape = true;
      final result = await run();
      expect(result['stopped'], contains('Esc'));
      expect(result['ran'], 0);
      expect(backend.sent.length, lessThan(300));
    });

    test('stop() lands mid-text, as Abort does, and only its chat', () async {
      await plan('os_type', {'text': 'x' * 150});
      var sends = 0;
      backend.onSend = () {
        if (++sends == 2) {
          control.stop('Other chat.', chatId: 'other');
          control.stop('Gaia is aborted.');
        }
      };
      final result = await run();
      expect(result['stopped'], 'Gaia is aborted.');
      expect(sends, 2);
    });

    group('long text', () {
      final long = 'line one\n${'x' * 200}\r\nend\t.';
      List<GaiaInputEvent> ctrlV() => const [
        GaiaKeyEvent(VK_CONTROL, up: false),
        GaiaKeyEvent(0x56, up: false),
        GaiaKeyEvent(0x56, up: true),
        GaiaKeyEvent(VK_CONTROL, up: true),
      ];

      test('is pasted, and the clipboard put back after', () async {
        await plan('os_type', {'text': long});
        final result = await run();
        expect(result['stopped'], isNull);
        expect(backend.clipboard, ['line one\r\n${'x' * 200}\r\nend\t.']);
        expect(backend.calls, [ctrlV()]);
        // Put back only once the window has handled the keys.
        expect(backend.pumps, [(_target.hwnd, 1)]);
        expect(backend.restoredAfter, [1]);
      });

      test('just under the line is typed', () async {
        await plan('os_type', {'text': 'x' * 199});
        await run();
        expect(backend.clipboard, isEmpty);
        expect(backend.calls, hasLength(199));
      });

      test('is typed when another app holds the clipboard', () async {
        backend.clipboardBusy = true;
        await plan('os_type', {'text': 'x' * 200});
        expect((await run())['stopped'], isNull);
        expect(backend.calls, hasLength(200));
        expect(backend.restoredAfter, isEmpty);
      });

      test('is typed into a console', () async {
        backend.window = (
          hwnd: 7,
          pid: 70,
          exe: 'windowsterminal',
          app: 'Terminal',
          title: 'pwsh',
          console: true,
        );
        await plan('os_type', {'text': 'x' * 200});
        await run();
        expect(backend.clipboard, isEmpty);
        expect(backend.calls, hasLength(200));
      });

      test('never goes on the clipboard for a sensitive field', () async {
        backend.sensitiveFocus = true;
        await plan('os_type', {'text': long});
        expect((await run())['stopped'], contains('never types'));
        expect(backend.clipboard, isEmpty);
        expect(backend.calls, isEmpty);
      });

      test('stopped before the paste still puts the clipboard back', () async {
        await plan('os_type', {'text': long});
        // The user switches window once the text is on the clipboard.
        backend.onForeground = () {
          if (backend.clipboard.isNotEmpty) backend.front = 99;
        };
        final result = await run();
        expect(result['stopped'], contains('in front changed'));
        expect(backend.calls, isEmpty);
        expect(backend.restoredAfter, [0]);
      });
    });

    test('a key left down by a short send is let go (§15.7)', () async {
      await plan('os_key', {'keys': 'Ctrl+A'});
      // Ctrl and A went down; their releases didn't.
      backend.sendLimit = 2;
      final result = await run();
      expect(result['stopped'], contains('refused'));
      expect(backend.calls.last, const [
        GaiaKeyEvent(0x41, up: true),
        GaiaKeyEvent(VK_CONTROL, up: true),
      ]);
    });

    test('nothing is left held after a clean run', () async {
      await plan('os_key', {'keys': 'Ctrl+A'});
      await run();
      expect(backend.calls.length, 1);
    });

    test('approving once needs every target resolved (§15.6)', () async {
      backend.matches = [];
      await plan('os_steps', {
        'steps': [
          {'action': 'key', 'keys': 'A'},
          {'action': 'click', 'name': 'Save'},
        ],
      });
      await expectLater(run(), refused('one at a time'));
      expect(backend.calls, isEmpty);
    });

    test('step by step, each run sends one and resolves the next', () async {
      backend.matches = [];
      await plan('os_steps', {
        'steps': [
          {'action': 'key', 'keys': 'A'},
          {'action': 'click', 'name': 'Save'},
        ],
      });
      backend.gaiaInFront = true;
      backend.onSend = () => backend.matches = [_button()];
      final first = await run(once: false);
      expect(first['ran'], 1);
      expect(stepsOf(first)[1]['resolved'], true);
      expect(stepsOf(first)[1]['label'], contains('[10,10'));
      backend.front = 99;
      final second = await run(once: false);
      expect(second['ran'], 2);
      expect(backend.activated, 1);
      await expectLater(run(once: false), refused('no longer waiting'));
    });

    test('a control an earlier step adds a moment later, as a question '
        "Workday adds for an answer, is waited for", () async {
      backend.matches = [];
      await plan('os_steps', {
        'steps': [
          {'action': 'key', 'keys': 'A'},
          {'action': 'click', 'name': 'Save'},
        ],
      });
      backend.onSend = () => Timer(
        const Duration(milliseconds: 300),
        () => backend.matches = [_button()],
      );
      final first = await run(once: false);
      expect(stepsOf(first)[1]['resolved'], false);
      final second = await run(once: false);
      expect(second['stopped'], isNull);
      expect(second['ran'], 2);
    });

    test('one run at a time, and a dropped plan is gone', () async {
      await plan('os_key', {'keys': 'A'});
      backend.modifiers = true;
      final running = run();
      await control.plan('chat', 'other', 'os_key', {'keys': 'B'});
      await expectLater(
        control.run('other', once: true, check: () async {}),
        refused('Another'),
      );
      backend.modifiers = false;
      await running;
      control.drop('other');
      await expectLater(
        control.run('other', once: true, check: () async {}),
        refused('no longer waiting'),
      );
    });
  });

  group('Auto session (GAIA_AUTONOMY_HLD.md §5)', () {
    const gaia = (
      hwnd: 50,
      pid: 1,
      exe: 'voyager',
      app: 'Gaia',
      title: 'Gaia',
      console: false,
    );
    const other = (
      hwnd: 99,
      pid: 90,
      exe: 'calc',
      app: 'Calculator',
      title: 'Calculator',
      console: false,
    );
    late GaiaOsControl auto;
    late int stops;
    const look = Duration(milliseconds: 60);

    Future<Map<String, Object?>> act(
      String tool,
      Map<String, Object?> arguments, {
      String chat = 'chat',
    }) async {
      auto.session(chat, auto: true, onUserStop: () => stops++);
      await auto.plan(chat, 'card', tool, arguments);
      return auto.run('card', once: true, check: () async {});
    }

    setUp(() {
      stops = 0;
      backend.windows
        ..[gaia.hwnd] = gaia
        ..[other.hwnd] = other;
      auto = GaiaOsControl(
        companionPid: () => 1,
        exclusions: () => excluded,
        vaultUnlocked: () => vault,
        voyagerPid: 70,
        backend: backend,
        settle: Duration.zero,
        activateWait: const Duration(milliseconds: 200),
        adoptWithin: const Duration(milliseconds: 300),
        handoverWait: const Duration(milliseconds: 200),
        pauseLimit: const Duration(milliseconds: 300),
        pauseBefore: const Duration(milliseconds: 100),
        frontWait: const Duration(milliseconds: 400),
      );
    });
    tearDown(() => auto.endTurn());

    test('a chat with no session goes by what is in front, as in Ask', () {
      expect(
        auto.session('chat', auto: false, onUserStop: () => stops++),
        isNull,
      );
      expect(auto.sessionChat, isNull);
    });

    test('the plan says Auto, and needs no target shown yet', () async {
      auto.session('chat', auto: true, onUserStop: () => stops++);
      backend.matches = [];
      final card = await auto.plan('chat', 'card', 'os_click', {
        'name': 'Save',
      });
      expect(card['auto'], isTrue);
      backend.matches = [_button()];
      final result = await auto.run('card', once: true, check: () async {});
      expect(result['stopped'], isNull);
      expect(backend.cursor, hasLength(1));
    });

    test('later calls use the pin, not what is in front', () async {
      expect(
        auto.session('chat', auto: true, onUserStop: () {})?.hwnd,
        _target.hwnd,
      );
      backend.windows[_target.hwnd] = _target;
      backend.window = other;
      expect(
        auto.session('chat', auto: true, onUserStop: () {})?.hwnd,
        _target.hwnd,
      );
    });

    test('a pin that closed is refused', () {
      auto.session('chat', auto: true, onUserStop: () {});
      backend.window = null;
      expect(
        () => auto.session('chat', auto: true, onUserStop: () {}),
        refused('closed'),
      );
    });

    test('with no click behind it, an unbound key gets the right to the '
        'foreground, and the action lands (§5.4)', () async {
      backend.front = gaia.hwnd;
      backend.gaiaInFront = true;
      backend.refusals = 1;
      final result = await act('os_key', {'keys': 'A'});
      expect(result['stopped'], isNull);
      expect(backend.activated, 2);
      expect(backend.calls.first, const [
        GaiaKeyEvent(VK_F24, up: false),
        GaiaKeyEvent(VK_F24, up: true),
      ]);
      expect(backend.front, _target.hwnd);
      expect(backend.calls.last, contains(const GaiaKeyEvent(0x41, up: false)));
    });

    test(
      'an ask Windows agrees to and never carries out is made again',
      () async {
        backend.front = gaia.hwnd;
        backend.gaiaInFront = true;
        backend.ignoredAsks = 1;
        auto = GaiaOsControl(
          companionPid: () => 1,
          exclusions: () => excluded,
          vaultUnlocked: () => vault,
          voyagerPid: 70,
          backend: backend,
          settle: Duration.zero,
          activateWait: const Duration(seconds: 2),
        );
        final result = await act('os_key', {'keys': 'A'});
        expect(result['stopped'], isNull);
        expect(backend.activated, 2);
        expect(backend.front, _target.hwnd);
        expect(
          backend.calls.first,
          contains(const GaiaKeyEvent(VK_F24, up: false)),
        );
        expect(
          backend.calls.last,
          contains(const GaiaKeyEvent(0x41, up: false)),
        );
      },
    );

    test('Windows refusing even then sends nothing to the window', () async {
      backend.front = gaia.hwnd;
      backend.gaiaInFront = true;
      backend.refusals = 2;
      final result = await act('os_key', {'keys': 'A'});
      expect(result['stopped'], contains("wouldn't bring"));
      expect(backend.calls, hasLength(1), reason: 'only the unbound key');
    });

    test('no key is tapped when plain activation works', () async {
      backend.front = gaia.hwnd;
      backend.gaiaInFront = true;
      await act('os_key', {'keys': 'A'});
      expect(backend.calls, hasLength(1));
    });

    test('Esc between calls latches the turn and stops it (§5.3)', () async {
      await act('os_key', {'keys': 'A'});
      backend.escape = true;
      await Future<void>.delayed(look);
      backend.escape = false;
      expect(stops, 1);
      await Future<void>.delayed(look);
      expect(stops, 1, reason: 'once');
      final sent = backend.calls.length;
      await expectLater(act('os_key', {'keys': 'B'}), refused('Esc'));
      expect(backend.calls, hasLength(sent));
    });

    test('Esc mid-text stops it', () async {
      auto.session('chat', auto: true, onUserStop: () => stops++);
      await auto.plan('chat', 'card', 'os_type', {'text': 'x' * 150});
      final running = auto.run('card', once: true, check: () async {});
      await Future<void>.delayed(const Duration(milliseconds: 5));
      backend.escape = true;
      final result = await running;
      expect(result['stopped'], contains('Esc'));
      expect(stops, 1);
      expect(backend.sent.whereType<GaiaUnicodeEvent>().length, lessThan(300));
    });

    test("the agent's own Esc isn't the user's", () async {
      backend.onSend = () {
        if (backend.calls.last.contains(
          const GaiaKeyEvent(VK_ESCAPE, up: false),
        )) {
          backend.escape = true;
        }
      };
      await act('os_key', {'keys': 'Esc'});
      await Future<void>.delayed(look);
      expect(stops, 0);
      backend.escape = false;
    });

    test(
      'the user switching to their own window leaves the turn going; a '
      'step that needs the front waits for their pause (§13.4, §13.5)',
      () async {
        await act('os_key', {'keys': 'A'});
        backend.inputTick++;
        backend.front = other.hwnd;
        await Future<void>.delayed(look);
        expect(stops, 0);
        final started = DateTime.now();
        final next = await act('os_key', {'keys': 'B'});
        expect(next['stopped'], isNull);
        expect(
          DateTime.now().difference(started),
          greaterThanOrEqualTo(const Duration(milliseconds: 30)),
          reason: 'waited for the user to pause',
        );
        expect(backend.front, _target.hwnd);
        expect(
          backend.calls.last,
          contains(const GaiaKeyEvent(0x42, up: false)),
        );
        expect(
          (next['how']! as List).single,
          startsWith('brought Notepad to the front for: Press B'),
        );
      },
    );

    test('while the user keeps typing, a step that needs the front waits, '
        'the notch says so, and it is refused at last (§13.4)', () async {
      await act('os_key', {'keys': 'A'});
      backend.inputTick++;
      backend.front = other.hwnd;
      final typing = Timer.periodic(
        const Duration(milliseconds: 30),
        (_) => backend.inputTick++,
      );
      addTearDown(typing.cancel);
      await Future<void>.delayed(look);
      final sent = backend.calls.length;
      final going = act('os_key', {'keys': 'B'});
      // Past the pace between steps (§5.6).
      await Future<void>.delayed(const Duration(milliseconds: 330));
      expect(auto.sessionWaiting, 'Notepad');
      final result = await going;
      typing.cancel();
      expect(result['stopped'], contains('Ask the user'));
      expect(backend.calls, hasLength(sent));
      expect(backend.front, other.hwnd);
      expect(auto.sessionWaiting, isNull);
      expect(stops, 0);
    });

    test(
      'the user switching away mid-text stops that input, not the turn',
      () async {
        auto.session('chat', auto: true, onUserStop: () => stops++);
        await auto.plan('chat', 'card', 'os_type', {'text': 'x' * 40});
        var sends = 0;
        backend.onSend = () {
          if (++sends == 6) backend.front = other.hwnd;
        };
        final result = await auto.run('card', once: true, check: () async {});
        backend.onSend = null;
        expect(result['stopped'], contains('window in front changed'));
        expect(backend.sent.whereType<GaiaUnicodeEvent>().length, 12);
        await Future<void>.delayed(look);
        expect(stops, 0);
        expect(auto.session('chat', auto: true, onUserStop: () {}), isNotNull);
      },
    );

    test('a press in the pinned window, in front, is the user taking it '
        'over (§13.5)', () async {
      await act('os_key', {'keys': 'A'});
      await Future<void>.delayed(look);
      backend.inputTick++;
      await Future<void>.delayed(look);
      expect(stops, 1);
      expect(
        () => auto.session('chat', auto: true, onUserStop: () {}),
        refused('taking it over'),
      );
    });

    test('a press in the pinned window while the turn waits on a card is '
        'not taking it over (BUG-473)', () async {
      await act('os_key', {'keys': 'A'});
      await Future<void>.delayed(look);
      auto.hold('chat', true);
      backend.inputTick++;
      await Future<void>.delayed(look);
      backend.inputTick++;
      await Future<void>.delayed(look);
      expect(stops, 0);
      // Answered: the next press is taking it over again.
      auto.hold('chat', false);
      backend.inputTick++;
      await Future<void>.delayed(look);
      expect(stops, 1);
    });

    test('a hold whose release was lost ends with every turn', () async {
      auto.hold('chat', true);
      auto.endTurn();
      await act('os_key', {'keys': 'A'});
      await Future<void>.delayed(look);
      backend.inputTick++;
      await Future<void>.delayed(look);
      expect(stops, 1);
    });

    test(
      'the click that brings the pinned window up is not taking over',
      () async {
        await act('os_key', {'keys': 'A'});
        backend.front = other.hwnd;
        await Future<void>.delayed(look);
        backend.inputTick++;
        backend.front = _target.hwnd;
        await Future<void>.delayed(look);
        expect(stops, 0);
      },
    );

    test(
      "Esc in the user's own app isn't for Gaia; in Gaia it is (§13.5)",
      () async {
        await act('os_key', {'keys': 'A'});
        // The user's own switch, not a window the step opened.
        backend.inputTick++;
        backend.front = other.hwnd;
        await Future<void>.delayed(look);
        backend.escape = true;
        await Future<void>.delayed(look);
        expect(stops, 0);
        backend.front = gaia.hwnd;
        await Future<void>.delayed(look);
        backend.escape = false;
        expect(stops, 1);
      },
    );

    test('a switch long after any step leaves the turn going', () async {
      auto.session('chat', auto: true, onUserStop: () => stops++);
      await Future<void>.delayed(const Duration(milliseconds: 350));
      backend.front = other.hwnd;
      await Future<void>.delayed(look);
      expect(stops, 0);
      expect(
        auto.session('chat', auto: true, onUserStop: () {})?.hwnd,
        _target.hwnd,
      );
    });

    group("the pinned app's own window, later than adoptWithin (BUG-362)", () {
      const main = (
        hwnd: 71,
        pid: 70,
        exe: 'notepad',
        app: 'Notepad',
        title: 'main',
        console: false,
      );
      setUp(() => backend.windows[main.hwnd] = main);

      // The splash closing.
      void closePin() {
        backend.windows.remove(_target.hwnd);
        backend.window = null;
      }

      test('is adopted once the pin has closed, with no user input since '
          'the step, as a splash hands over', () async {
        await act('os_key', {'keys': 'A'});
        await Future<void>.delayed(const Duration(milliseconds: 350));
        closePin();
        backend.front = main.hwnd;
        await Future<void>.delayed(look);
        expect(stops, 0);
        final next = await act('os_key', {'keys': 'B'});
        expect(next['stopped'], isNull);
        expect(next['adopted'], contains('main'));
      });

      test('is adopted when the pin closes just after, as a splash that '
          'shows its main window first does', () async {
        await act('os_key', {'keys': 'A'});
        await Future<void>.delayed(const Duration(milliseconds: 350));
        backend.front = main.hwnd;
        await Future<void>.delayed(look);
        expect(stops, 0);
        closePin();
        await Future<void>.delayed(look);
        expect(stops, 0);
        final next = await act('os_key', {'keys': 'B'});
        expect(next['stopped'], isNull);
        expect(next['adopted'], contains('main'));
      });

      // Since §13.5, a window not shown to be Gaia's is the user's: left
      // alone, neither adopted nor a stop.
      Matcher pinIs(int hwnd) => isA<GaiaForegroundWindow>().having(
        (window) => window.hwnd,
        'hwnd',
        hwnd,
      );

      test('is left alone if the pin stays open past the wait, as a reminder '
          'beside the main window would be', () async {
        await act('os_key', {'keys': 'A'});
        await Future<void>.delayed(const Duration(milliseconds: 350));
        backend.front = main.hwnd;
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(stops, 0);
        expect(
          auto.session('chat', auto: true, onUserStop: () {}),
          pinIs(_target.hwnd),
        );
      });

      test('is left alone on user input while it waits for the pin to '
          'close', () async {
        await act('os_key', {'keys': 'A'});
        await Future<void>.delayed(const Duration(milliseconds: 350));
        backend.front = main.hwnd;
        await Future<void>.delayed(look);
        backend.inputTick++;
        await Future<void>.delayed(look);
        expect(stops, 0);
        expect(
          auto.session('chat', auto: true, onUserStop: () {}),
          pinIs(_target.hwnd),
        );
      });

      test('is not adopted after the user has touched the PC', () async {
        await act('os_key', {'keys': 'A'});
        await Future<void>.delayed(const Duration(milliseconds: 350));
        backend.front = other.hwnd;
        await Future<void>.delayed(look);
        backend.inputTick++;
        await Future<void>.delayed(look);
        closePin();
        backend.front = main.hwnd;
        await Future<void>.delayed(look);
        expect(stops, 0);
        expect(
          () => auto.session('chat', auto: true, onUserStop: () {}),
          refused('closed'),
        );
      });

      test('is not adopted after input during a step, though Gaia sent '
          'more after it', () async {
        auto.session('chat', auto: true, onUserStop: () => stops++);
        await auto.plan('chat', 'card', 'os_type', {'text': 'abcdef'});
        var sends = 0;
        backend.onSend = () {
          if (++sends == 2) Future.microtask(() => backend.inputTick++);
        };
        await auto.run('card', once: true, check: () async {});
        backend.onSend = null;
        await Future<void>.delayed(const Duration(milliseconds: 350));
        closePin();
        backend.front = main.hwnd;
        await Future<void>.delayed(look);
        expect(stops, 0);
        expect(
          () => auto.session('chat', auto: true, onUserStop: () {}),
          refused('closed'),
        );
      });

      test('is adopted when the pin closes first and another window is in '
          'front until it shows, as Windows does for a splash that closes '
          'first', () async {
        await act('os_key', {'keys': 'A'});
        await Future<void>.delayed(const Duration(milliseconds: 350));
        closePin();
        backend.front = other.hwnd;
        await Future<void>.delayed(look);
        expect(stops, 0);
        backend.front = main.hwnd;
        await Future<void>.delayed(look);
        expect(stops, 0);
        final next = await act('os_key', {'keys': 'B'});
        expect(next['stopped'], isNull);
        expect(next['adopted'], contains('main'));
      });

      test("another app's window, with none of the pinned app's after, is "
          'never adopted', () async {
        await act('os_key', {'keys': 'A'});
        await Future<void>.delayed(const Duration(milliseconds: 350));
        closePin();
        backend.front = other.hwnd;
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(stops, 0);
        expect(
          () => auto.session('chat', auto: true, onUserStop: () {}),
          refused('closed'),
        );
      });

      test(
        "another app's window while the pin is open is the user's",
        () async {
          await act('os_key', {'keys': 'A'});
          await Future<void>.delayed(const Duration(milliseconds: 350));
          backend.front = other.hwnd;
          await Future<void>.delayed(look);
          expect(stops, 0);
          expect(
            auto.session('chat', auto: true, onUserStop: () {}),
            pinIs(_target.hwnd),
          );
        },
      );
    });

    test('a window its step opened is adopted, and the agent told', () async {
      backend.onSend = () => backend.front = other.hwnd;
      final first = await act('os_key', {'keys': 'A'});
      backend.onSend = null;
      await Future<void>.delayed(look);
      expect(stops, 0);
      expect(first['adopted'] ?? '', isA<String>());
      final second = await act('os_key', {'keys': 'B'});
      expect(second['stopped'], isNull);
      expect(backend.activated, 0);
      final pin = auto.session('chat', auto: true, onUserStop: () {});
      expect(pin?.hwnd, other.hwnd);
      expect('${first['adopted']}${second['adopted']}', contains('Calculator'));
    });

    test('an adopted window on the exclusion list gets nothing', () async {
      excluded = ['calc'];
      backend.onSend = () => backend.front = other.hwnd;
      await act('os_key', {'keys': 'A'});
      backend.onSend = null;
      await Future<void>.delayed(look);
      final sent = backend.calls.length;
      await expectLater(act('os_key', {'keys': 'B'}), refused('excluded'));
      expect(backend.calls, hasLength(sent));
    });

    test(
      'Gaia in front pauses, then it resumes with the target back',
      () async {
        await act('os_key', {'keys': 'A'});
        final sent = backend.calls.length;
        backend.front = gaia.hwnd;
        backend.gaiaInFront = true;
        await Future<void>.delayed(look);
        final going = act('os_key', {'keys': 'B'});
        await Future<void>.delayed(look);
        expect(backend.calls, hasLength(sent), reason: 'paused');
        expect(backend.activated, 0);
        backend.front = _target.hwnd;
        expect((await going)['stopped'], isNull);
        expect(backend.calls, hasLength(sent + 1));
        expect(stops, 0);
      },
    );

    test('a clipboard write waits while paused too', () async {
      await act('os_key', {'keys': 'A'});
      // Past the pace between steps, so only the pause holds it.
      await Future<void>.delayed(const Duration(milliseconds: 300));
      backend.front = gaia.hwnd;
      backend.gaiaInFront = true;
      await Future<void>.delayed(look);
      final going = act('os_clipboard', {'action': 'write', 'text': 'hello'});
      await Future<void>.delayed(look);
      expect(backend.clipboard, isEmpty, reason: 'paused');
      backend.front = _target.hwnd;
      expect((await going)['stopped'], isNull);
      expect(backend.clipboard, ['hello']);
    });

    test('paused too long, the turn stops', () async {
      await act('os_key', {'keys': 'A'});
      backend.front = gaia.hwnd;
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(stops, 1);
    });

    test('another app coming in front while paused ends the pause, not the '
        'turn', () async {
      await act('os_key', {'keys': 'A'});
      backend.front = gaia.hwnd;
      await Future<void>.delayed(look);
      expect(auto.sessionPaused, isTrue);
      backend.inputTick++;
      backend.front = other.hwnd;
      await Future<void>.delayed(look);
      expect(stops, 0);
      expect(auto.sessionPaused, isFalse);
    });

    group('direct calls (GAIA_AUTONOMY_HLD.md §13)', () {
      setUp(() {
        backend.directAnswer = (ran: GaiaDirectRan.invoke, miss: null);
        // The user works in another app, which covers the pin.
        backend.front = other.hwnd;
        backend.rootUnder = other.hwnd;
      });

      test('a named click runs behind, with no input, no flash and the '
          'cursor left alone', () async {
        final flashes = <Map<String, Object?>>[];
        auto = GaiaOsControl(
          companionPid: () => 1,
          exclusions: () => excluded,
          vaultUnlocked: () => vault,
          voyagerPid: 70,
          backend: backend,
          settle: Duration.zero,
          flash: flashes.add,
        );
        final result = await act('os_click', {'name': 'Save'});
        expect(result['stopped'], isNull);
        expect(backend.directs.single.$1, GaiaDirectKind.click);
        expect(backend.directs.single.$2, 'Save');
        expect(backend.directs.single.$3, (x: 20, y: 20));
        expect(backend.calls, isEmpty);
        expect(backend.cursor, isEmpty);
        expect(backend.activated, 0);
        expect(backend.front, other.hwnd);
        expect(flashes, isEmpty);
        expect(result['how'], ['pressed "Save" directly']);
      });

      test('in view, the same click flashes (§13.6)', () async {
        final flashes = <Map<String, Object?>>[];
        backend.rootUnder = _target.hwnd;
        auto = GaiaOsControl(
          companionPid: () => 1,
          exclusions: () => excluded,
          vaultUnlocked: () => vault,
          voyagerPid: 70,
          backend: backend,
          settle: Duration.zero,
          flash: flashes.add,
        );
        await act('os_click', {'name': 'Save'});
        expect(flashes.single['kind'], 'click');
        expect(backend.calls, isEmpty);
      });

      test('a window on another desktop is not in view', () async {
        final flashes = <Map<String, Object?>>[];
        backend.rootUnder = _target.hwnd;
        backend.cloakedWindows.add(_target.hwnd);
        auto = GaiaOsControl(
          companionPid: () => 1,
          exclusions: () => excluded,
          vaultUnlocked: () => vault,
          voyagerPid: 70,
          backend: backend,
          settle: Duration.zero,
          flash: flashes.add,
        );
        await act('os_click', {'name': 'Save'});
        expect(flashes, isEmpty);
      });

      test('typing, a scroll and a selection say how they ran', () async {
        backend.matches = [_field(focused: false)];
        backend.directAnswer = (ran: GaiaDirectRan.setValue, miss: null);
        final typed = await act('os_type', {'name': 'Subject', 'text': 'Hi'});
        expect(typed['how'], ['typed into "Subject" directly']);
        await Future<void>.delayed(const Duration(milliseconds: 300));
        backend.directAnswer = (ran: GaiaDirectRan.scroll, miss: null);
        final scrolled = await act('os_scroll', {'direction': 'down'});
        expect(scrolled['how'], ['scrolled down in the window directly']);
        await Future<void>.delayed(const Duration(milliseconds: 300));
        backend.directAnswer = (ran: GaiaDirectRan.select, miss: null);
        final selected = await act('os_click', {'name': 'Subject'});
        expect(selected['how'], ['selected "Subject" directly']);
        expect(backend.calls, isEmpty);
        expect(backend.directs.map((d) => d.$1), [
          GaiaDirectKind.type,
          GaiaDirectKind.scroll,
          GaiaDirectKind.click,
        ]);
      });

      test('a double or right click, a point, a key or a drag never goes '
          'direct', () async {
        backend.front = _target.hwnd;
        backend.rootUnder = _target.hwnd;
        await act('os_click', {'name': 'Save', 'double': true});
        await Future<void>.delayed(const Duration(milliseconds: 300));
        await act('os_click', {'name': 'Save', 'button': 'right'});
        await Future<void>.delayed(const Duration(milliseconds: 300));
        await act('os_click', {'x': 20, 'y': 20});
        await Future<void>.delayed(const Duration(milliseconds: 300));
        await act('os_key', {'keys': 'A'});
        expect(backend.directs, isEmpty);
      });

      test('no pattern for it: as real input, once the user pauses, with the '
          'pin brought up', () async {
        backend.directAnswer = (ran: null, miss: GaiaDirectMiss.noPattern);
        backend.onDirect = () => backend.rootUnder = _target.hwnd;
        final result = await act('os_click', {'name': 'Save'});
        expect(result['stopped'], isNull);
        expect(backend.directs, hasLength(1));
        expect(backend.front, _target.hwnd);
        expect(backend.cursor, [(20, 20)]);
        expect((result['how']! as List).single, startsWith('brought Notepad'));
      });

      test("a page's option is clicked as real input, not selected through "
          'UI Automation, which takes the focus from its list first; a chip '
          'still is (BUG-533)', () async {
        backend.window = (
          hwnd: 7,
          pid: 70,
          exe: 'chrome',
          app: 'Chrome',
          title: 'Workday',
          console: false,
        );
        backend.directAnswer = (ran: GaiaDirectRan.select, miss: null);
        backend.matches = [
          _field(type: 'ListItem', name: 'SQL not checked', focused: false),
        ];
        backend.rootUnder = _target.hwnd;
        var result = await act('os_click', {'name': 'SQL not checked'});
        expect(result['stopped'], isNull);
        expect(backend.directs, isEmpty);
        expect(backend.cursor, [(20, 20)]);
        const chip = 'Java, press delete to clear value.';
        backend.matches = [
          _field(type: 'ListItem', name: chip, focused: false),
        ];
        result = await act('os_click', {'name': chip});
        expect(result['stopped'], isNull);
        expect(backend.directs, hasLength(1));
        expect(backend.cursor, hasLength(1));
      });

      test(
        'a field with text is typed into as real input (§13.10 q4)',
        () async {
          backend.matches = [_field(focused: false)];
          backend.directAnswer = (ran: null, miss: GaiaDirectMiss.hasText);
          backend.onDirect = () => backend.rootUnder = _target.hwnd;
          final result = await act('os_type', {
            'name': 'Subject',
            'text': 'ab',
          });
          expect(result['stopped'], isNull);
          expect(backend.sent.whereType<GaiaUnicodeEvent>(), hasLength(4));
        },
      );

      group('a line break (BUG-504)', () {
        setUp(() {
          backend.matches = [_field(focused: false)];
          backend.onDirect = () => backend.rootUnder = _target.hwnd;
        });

        test('is set as a new line in a box of several lines', () async {
          backend.directAnswer = (ran: GaiaDirectRan.setValue, miss: null);
          final result = await act('os_type', {
            'name': 'Subject',
            'text': 'one\ntwo',
            'lines': true,
          });
          expect(result['stopped'], isNull);
          expect(backend.directs.single.$1, GaiaDirectKind.type);
          expect(backend.calls, isEmpty);
        });

        test(
          'in a field of one line, is typed as Enter outside a routine',
          () async {
            backend.directAnswer = (ran: null, miss: GaiaDirectMiss.oneLine);
            final result = await act('os_type', {
              'name': 'Subject',
              'text': 'ab\n',
            });
            expect(result['stopped'], isNull);
            expect(
              backend.sent,
              contains(const GaiaKeyEvent(VK_RETURN, up: false)),
            );
          },
        );

        test('in a routine, stops for a field of one line, or with a Tab, '
            'with nothing sent', () async {
          backend.directAnswer = (ran: null, miss: GaiaDirectMiss.oneLine);
          final oneLine = await act('os_type', {
            'name': 'Subject',
            'text': 'ab\n',
            'lines': true,
          });
          expect(oneLine['stopped'], contains('one line'));
          await Future<void>.delayed(const Duration(milliseconds: 300));
          final tab = await act('os_type', {
            'name': 'Subject',
            'text': 'a\tb\nc',
            'lines': true,
          });
          expect(tab['stopped'], contains('one line'));
          expect(backend.directs, hasLength(1));
          expect(backend.sent, isEmpty);
        });

        test('in a routine, into a box of several lines that holds text, is '
            'typed', () async {
          backend.directAnswer = (ran: null, miss: GaiaDirectMiss.hasText);
          final result = await act('os_type', {
            'name': 'Subject',
            'text': 'a\nb',
            'lines': true,
          });
          expect(result['stopped'], isNull);
          expect(
            backend.sent,
            contains(const GaiaKeyEvent(VK_RETURN, up: false)),
          );
        });
      });

      test('in a routine, a box that takes a choice from its list is not '
          'typed into, and out of one it is (BUG-503)', () async {
        backend.matches = [_field(focused: false, picks: true)];
        backend.onDirect = () => backend.rootUnder = _target.hwnd;
        backend.directAnswer = (ran: GaiaDirectRan.setValue, miss: null);
        final routine = await act('os_type', {
          'name': 'School or University',
          'text': 'University of Toronto',
          'picks': true,
        });
        expect(routine['stopped'], contains('Use os_pick'));
        expect(backend.directs, isEmpty);
        expect(backend.sent, isEmpty);
        await Future<void>.delayed(const Duration(milliseconds: 300));
        final plain = await act('os_type', {
          'name': 'School or University',
          'text': 'University of Toronto',
        });
        expect(plain['stopped'], isNull);
        expect(backend.directs.single.$1, GaiaDirectKind.type);
      });

      test('refusals stop the run with nothing sent', () async {
        for (final (miss, words) in [
          (GaiaDirectMiss.sensitive, 'password'),
          (GaiaDirectMiss.disabled, 'disabled'),
          (GaiaDirectMiss.denied, 'administrator'),
          (GaiaDirectMiss.notFound, 'not on screen'),
          (GaiaDirectMiss.busy, "didn't answer"),
        ]) {
          backend.directAnswer = (ran: null, miss: miss);
          final result = await act('os_click', {'name': 'Save'});
          expect(result['stopped'], contains(words), reason: '$miss');
          await Future<void>.delayed(const Duration(milliseconds: 300));
        }
        expect(backend.calls, isEmpty);
        expect(stops, 0);
      });

      test(
        "an app that doesn't answer counts as sent, and the agent is told",
        () async {
          backend.directAnswer = null;
          final result = await act('os_click', {'name': 'Send'});
          expect(result['stopped'], isNull);
          expect(result['how'], [
            'pressed "Send", and Notepad hasn\'t answered yet',
          ]);
        },
      );

      test('direct steps carry on while Gaia is in front', () async {
        await act('os_click', {'name': 'Save'});
        backend.front = gaia.hwnd;
        backend.gaiaInFront = true;
        // The pin must have been in front once for Gaia in front to pause.
        await Future<void>.delayed(look);
        final result = await act('os_click', {'name': 'Save'});
        expect(result['stopped'], isNull);
        expect(backend.directs, hasLength(2));
      });

      test("a dialog the step opened behind is adopted: its app's or owned "
          'by the pin (§13.5)', () async {
        const dialog = (
          hwnd: 72,
          pid: 70,
          exe: 'notepad',
          app: 'Notepad',
          title: 'Save as',
          console: false,
        );
        backend.windows
          ..[_target.hwnd] = _target
          ..[dialog.hwnd] = dialog;
        backend.appWindowList = [_target.hwnd];
        backend.onDirect = () => backend.appWindowList = [_target.hwnd, 72];
        final first = await act('os_click', {'name': 'Save'});
        await Future<void>.delayed(look);
        expect(stops, 0);
        expect(backend.front, other.hwnd, reason: 'never brought up');
        final second = await act('os_click', {'name': 'Save'});
        expect('${first['adopted']}${second['adopted']}', contains('Save as'));
        expect(auto.session('chat', auto: true, onUserStop: () {})?.hwnd, 72);
      });

      test("the user's window goes back in front when the call's app takes "
          'it anyway, and is not adopted (BUG-372)', () async {
        backend.windows
          ..[_target.hwnd] = _target
          ..[other.hwnd] = other;
        // As a WinForms list does for a select, from inside the app.
        backend.onDirect = () => backend.front = _target.hwnd;
        backend.directHold = const Duration(milliseconds: 100);
        final result = await act('os_click', {'name': 'Save'});
        await Future<void>.delayed(look);
        expect(result['stopped'], isNull);
        expect(backend.front, other.hwnd);
        expect(result['adopted'], isNull);
        expect(
          auto.session('chat', auto: true, onUserStop: () {})?.hwnd,
          _target.hwnd,
        );
        expect(stops, 0);
      });

      test('a call made with the target in front leaves it there', () async {
        backend.windows[_target.hwnd] = _target;
        backend.front = _target.hwnd;
        backend.rootUnder = _target.hwnd;
        await act('os_click', {'name': 'Save'});
        await Future<void>.delayed(look);
        expect(backend.front, _target.hwnd);
        expect(backend.activated, 0);
      });

      test('a modal dialog that holds the call is adopted past adoptWithin, '
          'so reads go to it while the call is stuck (BUG-374)', () async {
        const dialog = (
          hwnd: 72,
          pid: 70,
          exe: 'notepad',
          app: 'Notepad',
          title: 'Restart now?',
          console: false,
        );
        backend.windows
          ..[_target.hwnd] = _target
          ..[dialog.hwnd] = dialog;
        backend.appWindowList = [_target.hwnd];
        backend.onDirect = () async {
          // The dialog shows once the app runs the click, later than
          // adoptWithin (300 ms here) after the call was made.
          await Future<void>.delayed(const Duration(milliseconds: 500));
          backend.appWindowList = [_target.hwnd, 72];
        };
        backend
          ..directHold = const Duration(milliseconds: 800)
          ..directAnswer = null;
        final result = await act('os_click', {'name': 'Save'});
        expect(result['how'], [
          'pressed "Save", and Notepad hasn\'t answered yet',
        ]);
        expect(result['adopted'], contains('Restart now?'));
        expect(auto.session('chat', auto: true, onUserStop: () {})?.hwnd, 72);
        expect(stops, 0);
      });

      test("a window of the pin's app that comes up after the user's own "
          'input in that app is theirs, not adopted', () async {
        const mine = (
          hwnd: 73,
          pid: 70,
          exe: 'notepad',
          app: 'Notepad',
          title: 'mine.txt',
          console: false,
        );
        const theirs = (
          hwnd: 72,
          pid: 70,
          exe: 'notepad',
          app: 'Notepad',
          title: 'Untitled',
          console: false,
        );
        backend.windows
          ..[_target.hwnd] = _target
          ..[mine.hwnd] = mine
          ..[theirs.hwnd] = theirs;
        backend.appWindowList = [_target.hwnd, mine.hwnd];
        // The user works in their own window of the same app, as with two
        // Explorer windows.
        backend.front = mine.hwnd;
        backend.onDirect = () async {
          // Past adoptWithin, while the call is held, they open another
          // window there.
          await Future<void>.delayed(const Duration(milliseconds: 400));
          backend.inputTick += 1;
          await Future<void>.delayed(look);
          backend.appWindowList = [_target.hwnd, mine.hwnd, theirs.hwnd];
        };
        backend
          ..directHold = const Duration(milliseconds: 900)
          ..directAnswer = null;
        final result = await act('os_click', {'name': 'Save'});
        expect(result['adopted'], isNull);
        expect(
          auto.session('chat', auto: true, onUserStop: () {})?.hwnd,
          _target.hwnd,
        );
      });

      test("the user clicking into the app's other window during a held call "
          "is their switch: it isn't given back, nor adopted", () async {
        const mine = (
          hwnd: 73,
          pid: 70,
          exe: 'notepad',
          app: 'Notepad',
          title: 'mine.txt',
          console: false,
        );
        backend.windows
          ..[_target.hwnd] = _target
          ..[other.hwnd] = other
          ..[mine.hwnd] = mine;
        backend.appWindowList = [_target.hwnd, mine.hwnd];
        backend.onDirect = () async {
          await Future<void>.delayed(const Duration(milliseconds: 400));
          backend
            ..rootUnder = mine.hwnd
            ..inputTick += 1
            ..front = mine.hwnd;
        };
        backend
          ..directHold = const Duration(milliseconds: 700)
          ..directAnswer = null;
        final result = await act('os_click', {'name': 'Save'});
        await Future<void>.delayed(look);
        expect(backend.front, mine.hwnd);
        expect(result['adopted'], isNull);
        expect(
          auto.session('chat', auto: true, onUserStop: () {})?.hwnd,
          _target.hwnd,
        );
        expect(stops, 0);
      });

      test("the user's keyboard switch to the app during a held call, with the "
          "cursor elsewhere, is theirs too, as is a window it opens", () async {
        const mine = (
          hwnd: 73,
          pid: 70,
          exe: 'notepad',
          app: 'Notepad',
          title: 'mine.txt',
          console: false,
        );
        const opened = (
          hwnd: 74,
          pid: 70,
          exe: 'notepad',
          app: 'Notepad',
          title: 'Untitled',
          console: false,
        );
        backend.windows
          ..[_target.hwnd] = _target
          ..[other.hwnd] = other
          ..[mine.hwnd] = mine
          ..[opened.hwnd] = opened;
        backend.appWindowList = [_target.hwnd, mine.hwnd];
        backend.rootUnder = other.hwnd;
        backend.onDirect = () async {
          await Future<void>.delayed(const Duration(milliseconds: 400));
          // Alt+Tab to their own window, then Win+E-style, a new one.
          backend
            ..userSwitchAt = DateTime.now()
            ..front = mine.hwnd;
          await Future<void>.delayed(look);
          backend
            ..userSwitchAt = DateTime.now()
            ..appWindowList = [_target.hwnd, mine.hwnd, opened.hwnd];
        };
        backend
          ..directHold = const Duration(milliseconds: 800)
          ..directAnswer = null;
        final result = await act('os_click', {'name': 'Save'});
        await Future<void>.delayed(look);
        expect(backend.front, mine.hwnd);
        expect(result['adopted'], isNull);
        expect(
          auto.session('chat', auto: true, onUserStop: () {})?.hwnd,
          _target.hwnd,
        );
        expect(stops, 0);
      });

      test('the app taking the front while the user types elsewhere is '
          'still given back (BUG-372)', () async {
        backend.windows
          ..[_target.hwnd] = _target
          ..[other.hwnd] = other;
        backend.rootUnder = other.hwnd;
        backend.onDirect = () {
          backend
            ..inputTick += 1
            ..front = _target.hwnd;
        };
        backend.directHold = const Duration(milliseconds: 100);
        final result = await act('os_click', {'name': 'Save'});
        await Future<void>.delayed(look);
        expect(result['stopped'], isNull);
        expect(backend.front, other.hwnd);
      });

      test("a give-back no look saw doesn't hide the user's later switch to "
          'that window', () async {
        backend.windows
          ..[_target.hwnd] = _target
          ..[other.hwnd] = other;
        backend.rootUnder = other.hwnd;
        auto.session('chat', auto: true, onUserStop: () => stops++);
        // Whether a look sees the target in front before it's given back
        // depends on the timers, so a few rounds.
        for (var round = 0; round < 6; round++) {
          // Past the last call's give-back watch.
          await Future<void>.delayed(const Duration(milliseconds: 350));
          // Engaged, so Gaia in front pauses. Each switch is the user's click.
          backend
            ..inputTick += 1
            ..front = _target.hwnd;
          await Future<void>.delayed(look);
          backend
            ..inputTick += 1
            ..front = other.hwnd;
          await Future<void>.delayed(look);
          backend.onDirect = () => backend.front = _target.hwnd;
          final result = await act('os_click', {'name': 'Save'});
          await Future<void>.delayed(look);
          expect(result['stopped'], isNull, reason: 'round $round');
          // Read as Windows is, finishing a switch it agreed to.
          expect(backend.foreground(), other.hwnd, reason: 'round $round');
          backend
            ..inputTick += 1
            ..front = gaia.hwnd
            ..gaiaInFront = true;
          await Future<void>.delayed(look);
          expect(auto.sessionPaused, isTrue, reason: 'round $round');
          backend
            ..inputTick += 1
            ..front = other.hwnd
            ..gaiaInFront = false;
          await Future<void>.delayed(look);
          expect(auto.sessionPaused, isFalse, reason: 'round $round');
          expect(
            auto.session('chat', auto: true, onUserStop: () {})?.hwnd,
            _target.hwnd,
            reason: 'round $round',
          );
        }
        expect(stops, 0);
      });

      test("after the user's input elsewhere, only a window the pin owns is "
          "adopted behind, not another of its app's (§13.5)", () async {
        const theirs = (
          hwnd: 73,
          pid: 70,
          exe: 'notepad',
          app: 'Notepad',
          title: 'report.txt',
          console: false,
        );
        const dialog = (
          hwnd: 72,
          pid: 70,
          exe: 'notepad',
          app: 'Notepad',
          title: 'Save as',
          console: false,
        );
        backend.windows
          ..[_target.hwnd] = _target
          ..[other.hwnd] = other
          ..[theirs.hwnd] = theirs
          ..[dialog.hwnd] = dialog;
        backend.owners[dialog.hwnd] = _target.hwnd;
        backend.appWindowList = [_target.hwnd];
        backend.onDirect = () async {
          // The user, in their own app, opens a document of the pin's app
          // from there, as from Explorer.
          await Future<void>.delayed(const Duration(milliseconds: 100));
          backend.inputTick += 1;
          await Future<void>.delayed(look);
          backend.appWindowList = [_target.hwnd, theirs.hwnd];
          await Future<void>.delayed(look);
          expect(
            auto.session('chat', auto: true, onUserStop: () {})?.hwnd,
            _target.hwnd,
          );
          // Then the step's own dialog.
          backend.appWindowList = [_target.hwnd, theirs.hwnd, dialog.hwnd];
        };
        backend
          ..directHold = const Duration(milliseconds: 600)
          ..directAnswer = null;
        final result = await act('os_click', {'name': 'Save'});
        expect(result['adopted'], contains('Save as'));
        expect(
          auto.session('chat', auto: true, onUserStop: () {})?.hwnd,
          dialog.hwnd,
        );
        expect(stops, 0);
      });

      test('windows a step opens together are adopted once, the top one, '
          'not one after another', () async {
        for (final (hwnd, title) in [(72, 'Main'), (73, 'Splash')]) {
          backend.windows[hwnd] = (
            hwnd: hwnd,
            pid: 70,
            exe: 'notepad',
            app: 'Notepad',
            title: title,
            console: false,
          );
        }
        backend.windows[_target.hwnd] = _target;
        backend.appWindowList = [_target.hwnd];
        backend.onDirect = () => backend.appWindowList = [_target.hwnd, 72, 73];
        await act('os_click', {'name': 'Save'});
        await Future<void>.delayed(look);
        expect(auto.session('chat', auto: true, onUserStop: () {})?.hwnd, 72);
      });

      test('a scroll at a point, and text with Tab, go as input', () async {
        await act('os_scroll', {'x': 120, 'y': 400, 'direction': 'down'});
        await act('os_type', {'name': 'Save', 'text': 'a\tb'});
        expect(backend.directs, isEmpty);
        await act('os_scroll', {'direction': 'down'});
        await act('os_type', {'name': 'Save', 'text': 'invoices'});
        expect(backend.directs.map((call) => call.$1), [
          GaiaDirectKind.scroll,
          GaiaDirectKind.type,
        ]);
      });

      test(
        "a window the user's own work opens elsewhere isn't adopted",
        () async {
          backend.appWindowList = [_target.hwnd];
          await act('os_click', {'name': 'Save'});
          // Not the pin's app, so appWindows never lists it.
          backend.front = other.hwnd;
          await Future<void>.delayed(look);
          expect(
            auto.session('chat', auto: true, onUserStop: () {})?.hwnd,
            _target.hwnd,
          );
        },
      );

      test('in Ask, a named click still goes direct, with the window in '
          'front as ever', () async {
        backend.front = _target.hwnd;
        await control.plan('chat', 'card', 'os_click', {'name': 'Save'});
        final result = await control.run(
          'card',
          once: true,
          check: () async {},
        );
        expect(result['stopped'], isNull);
        expect(backend.directs, hasLength(1));
        expect(backend.calls, isEmpty);
      });
    });

    test('one session at a time: another chat is refused', () async {
      auto.session('chat', auto: true, onUserStop: () {});
      expect(
        () => auto.session('theirs', auto: true, onUserStop: () {}),
        refused('Another chat'),
      );
      expect(
        () => auto.session('theirs', auto: false, onUserStop: () {}),
        refused('Another chat'),
      );
      auto.endTurn('theirs');
      expect(auto.sessionChat, 'chat');
      auto.endTurn('chat');
      expect(auto.sessionChat, isNull);
      expect(auto.session('theirs', auto: true, onUserStop: () {}), isNotNull);
    });

    test("an Ask run and another chat's session never overlap", () async {
      await auto.plan('chat', 'ask', 'os_key', {'keys': 'A'});
      await auto.plan('chat', 'later', 'os_key', {'keys': 'A'});
      final gate = Completer<void>();
      final going = auto.run('ask', once: true, check: () => gate.future);
      expect(
        () => auto.session('theirs', auto: true, onUserStop: () {}),
        refused('Another chat'),
      );
      gate.complete();
      expect((await going)['stopped'], isNull);
      auto.session('theirs', auto: true, onUserStop: () {});
      await expectLater(
        auto.run('later', once: true, check: () async {}),
        refused('Another chat'),
      );
    });

    test('Stop latches too; a new turn starts clean', () async {
      auto.session('chat', auto: true, onUserStop: () {});
      auto.stop('The user stopped the reply.', chatId: 'chat', latch: true);
      await expectLater(act('os_key', {'keys': 'A'}), refused('stopped'));
      auto.endTurn();
      expect((await act('os_key', {'keys': 'A'}))['stopped'], isNull);
    });

    test('nothing is looked at once the turn has ended', () async {
      auto.session('chat', auto: true, onUserStop: () => stops++);
      auto.endTurn();
      backend.escape = true;
      await Future<void>.delayed(look);
      expect(stops, 0);
    });

    test('an adopted window flashes its outline and name (§6.2)', () async {
      final flashes = <Map<String, Object?>>[];
      auto = GaiaOsControl(
        companionPid: () => 1,
        exclusions: () => excluded,
        vaultUnlocked: () => vault,
        flash: flashes.add,
        voyagerPid: 70,
        backend: backend,
        settle: Duration.zero,
        leadIn: Duration.zero,
        activateWait: const Duration(milliseconds: 200),
        adoptWithin: const Duration(milliseconds: 300),
      );
      backend.onSend = () => backend.front = other.hwnd;
      await act('os_key', {'keys': 'A'});
      backend.onSend = null;
      await Future<void>.delayed(look);
      expect(flashes.last, {
        'kind': 'window',
        'left': 0,
        'top': 0,
        'right': 800,
        'bottom': 600,
        'label': 'Calculator',
      });
    });

    group('rules that change in Auto (§5.5)', () {
      test('the Windows key is refused in Ask, and sent in Auto', () async {
        await expectLater(plan('os_key', {'keys': 'Win+R'}), refused('Auto'));
        await expectLater(plan('os_key', {'keys': 'Win'}), refused('Auto'));
        expect((await act('os_key', {'keys': 'Win+R'}))['stopped'], isNull);
        expect(backend.calls.last, const [
          GaiaKeyEvent(VK_LWIN, up: false),
          GaiaKeyEvent(0x52, up: false),
          GaiaKeyEvent(0x52, up: true),
          GaiaKeyEvent(VK_LWIN, up: true),
        ]);
        await act('os_key', {'keys': 'Win'});
        expect(backend.calls.last, const [
          GaiaKeyEvent(VK_LWIN, up: false),
          GaiaKeyEvent(VK_LWIN, up: true),
        ]);
      });

      test('Start, opened by a step, is adopted; the taskbar is not', () async {
        const start = (
          hwnd: 60,
          pid: 61,
          exe: 'StartMenuExperienceHost',
          app: 'Start',
          title: 'Start',
          console: false,
        );
        const taskbar = (
          hwnd: 62,
          pid: 63,
          exe: 'explorer',
          app: 'Windows Explorer',
          title: '',
          console: false,
        );
        backend.windows
          ..[start.hwnd] = start
          ..[taskbar.hwnd] = taskbar;
        backend.classes
          ..[start.hwnd] = 'Windows.UI.Core.CoreWindow'
          ..[taskbar.hwnd] = 'Shell_TrayWnd';
        // The taskbar is something the target can be brought up past.
        backend.gaiaInFront = true;
        backend.onSend = () => backend.front = taskbar.hwnd;
        await act('os_key', {'keys': 'A'});
        await Future<void>.delayed(look);
        expect(auto.session('chat', auto: true, onUserStop: () {})?.hwnd, 7);
        backend.onSend = () => backend.front = start.hwnd;
        await act('os_key', {'keys': 'Win'});
        backend.onSend = null;
        await Future<void>.delayed(look);
        expect(stops, 0);
        expect(
          auto.session('chat', auto: true, onUserStop: () {})?.hwnd,
          start.hwnd,
        );
      });

      test('anywhere is refused in Ask, and only for a point', () async {
        await expectLater(
          plan('os_click', {'x': 5, 'y': 5, 'anywhere': true}),
          refused('Auto'),
        );
        auto.session('chat', auto: true, onUserStop: () {});
        await expectLater(
          auto.plan('chat', 'card', 'os_click', {
            'name': 'Save',
            'anywhere': true,
          }),
          refused('x and y alone'),
        );
      });

      test(
        'an anywhere click lands outside the window, on another app',
        () async {
          backend.rootUnder = other.hwnd;
          backend.gaiaOver = 99;
          final result = await act('os_click', {
            'x': 900,
            'y': 700,
            'anywhere': true,
          });
          expect(result['stopped'], isNull);
          expect(backend.cursor.last, (900, 700));
          // Gaia lets it through until the app there has had it.
          expect(backend.pumps.single.$1, other.hwnd);
        },
      );

      test(
        'anywhere never clicks Gaia, the notch, or an excluded app',
        () async {
          const notch = (
            hwnd: 55,
            pid: 70,
            exe: 'voyager',
            app: 'Voyager',
            title: '',
            console: false,
          );
          backend.windows[notch.hwnd] = notch;
          backend.classes[notch.hwnd] = 'VoyagerGaiaControlBorder';
          Future<Object?> click() async => (await act('os_click', {
            'x': 900,
            'y': 700,
            'anywhere': true,
          }))['stopped'];
          backend.rootUnder = gaia.hwnd;
          expect(await click(), contains("Gaia's own"));
          backend.rootUnder = notch.hwnd;
          expect(await click(), contains("Gaia's own"));
          excluded = ['calc'];
          backend.rootUnder = other.hwnd;
          expect(await click(), contains('excluded'));
          expect(backend.cursor, isEmpty);
        },
      );
    });

    test('the notch hears a session start, pause, go on and end; answering '
        'Gaia resumes it (§5.2)', () async {
      var told = 0;
      auto.onSession = () => told++;
      await act('os_key', {'keys': 'A'});
      expect(told, 1);
      backend.front = gaia.hwnd;
      backend.gaiaInFront = true;
      await Future<void>.delayed(look);
      expect(auto.sessionPaused, isTrue);
      expect(told, 2);
      auto.resume('other chat');
      expect(auto.sessionPaused, isTrue);
      auto.resume('chat');
      expect(auto.sessionPaused, isFalse);
      expect(told, 3);
      // Gaia still in front isn't a new pause: the next step brings the
      // target up.
      await Future<void>.delayed(look);
      expect(auto.sessionPaused, isFalse);
      expect((await act('os_key', {'keys': 'B'}))['stopped'], isNull);
      expect(backend.activated, greaterThan(0));
      expect(stops, 0);
      auto.endTurn();
      expect(told, 4);
    });

    test('an answer that reaches Gaia before its look has seen Gaia come in '
        "front leaves no pause behind (BUG-560)", () async {
      await act('os_key', {'keys': 'A'});
      // The click on the card brings Gaia up, and its answer comes in before
      // the next look.
      backend.front = gaia.hwnd;
      backend.gaiaInFront = true;
      auto.resume('chat');
      await Future<void>.delayed(look);
      expect(auto.sessionPaused, isFalse);
      expect((await act('os_key', {'keys': 'B'}))['stopped'], isNull);
      expect(stops, 0);
    });

    test('dragging Gaia resumes the session, whichever chat holds it '
        '(§5.2)', () async {
      await act('os_key', {'keys': 'A'});
      backend.front = gaia.hwnd;
      backend.gaiaInFront = true;
      await Future<void>.delayed(look);
      expect(auto.sessionPaused, isTrue);
      auto.resume();
      expect(auto.sessionPaused, isFalse);
      expect((await act('os_key', {'keys': 'B'}))['stopped'], isNull);
      expect(stops, 0);
    });

    test('steps start at least the pace apart (§5.6)', () async {
      final sentAt = <DateTime>[];
      backend.onSend = () => sentAt.add(DateTime.now());
      auto = GaiaOsControl(
        companionPid: () => 1,
        exclusions: () => excluded,
        vaultUnlocked: () => vault,
        voyagerPid: 70,
        backend: backend,
        settle: Duration.zero,
        pace: const Duration(milliseconds: 150),
        activateWait: const Duration(milliseconds: 200),
      );
      await act('os_key', {'keys': 'A'});
      await act('os_key', {'keys': 'B'});
      final keys = sentAt.length;
      expect(keys, greaterThanOrEqualTo(2));
      expect(
        sentAt.last.difference(sentAt.first),
        greaterThanOrEqualTo(const Duration(milliseconds: 140)),
      );
    });
  });

  group('opening (GAIA_AUTONOMY_HLD.md §8.1, §8.2)', () {
    const calc = (
      hwnd: 99,
      pid: 90,
      exe: 'calc',
      app: 'Calculator',
      title: 'Calculator',
      console: false,
    );
    const gaia = (
      hwnd: 50,
      pid: 1,
      exe: 'voyager',
      app: 'Gaia',
      title: 'Gaia',
      console: false,
    );
    GaiaListedWindow listed(
      GaiaForegroundWindow window, {
      bool minimized = false,
    }) => (
      window: window,
      minimized: minimized,
      frame: (left: 0, top: 0, width: 800, height: 600),
    );
    late GaiaOsControl auto;
    late List<Map<String, Object?>> flashes;

    setUp(() {
      flashes = [];
      backend.windows
        ..[gaia.hwnd] = gaia
        ..[calc.hwnd] = calc;
      backend.apps = [
        (
          name: 'Calculator',
          id: 'Microsoft.WindowsCalculator_8wekyb3d8bbwe!App',
        ),
        (name: 'Notepad', id: r'C:\Windows\notepad.exe'),
        (name: 'Notepad++', id: r'C:\Program Files\Notepad++\notepad++.exe'),
      ];
      auto = GaiaOsControl(
        companionPid: () => 1,
        exclusions: () => excluded,
        vaultUnlocked: () => vault,
        voyagerPid: 70,
        backend: backend,
        flash: flashes.add,
        settle: Duration.zero,
        leadIn: Duration.zero,
        pace: Duration.zero,
        activateWait: const Duration(milliseconds: 200),
        openWait: const Duration(milliseconds: 200),
      );
    });
    tearDown(() => auto.endTurn());

    /// [tool] in an Auto turn, planned and run.
    Future<Map<String, Object?>> act(
      String tool,
      Map<String, Object?> arguments,
    ) async {
      auto.session(
        'chat',
        auto: true,
        onUserStop: () {},
        needsWindow: tool != 'os_open' && tool != 'os_focus',
      );
      await auto.plan('chat', 'card', tool, arguments);
      return auto.run('card', once: true, check: () async {});
    }

    test('an app resolves by its Start menu name: exactly, else the one '
        'it is part of; nothing launches until it runs', () async {
      var card = await auto.plan('chat', 'card', 'os_open', {
        'target': 'notepad',
      });
      expect(card['window'], 'Notepad');
      expect(stepsOf(card).single, {'label': 'Open Notepad', 'resolved': true});
      card = await auto.plan('chat', 'card', 'os_open', {'target': 'calc'});
      expect(stepsOf(card).single['label'], 'Open Calculator');
      await expectLater(
        auto.plan('chat', 'card', 'os_open', {'target': 'note'}),
        refused('2 apps match "note": "Notepad", "Notepad++"'),
      );
      await expectLater(
        auto.plan('chat', 'card', 'os_open', {'target': 'Paint'}),
        refused('No installed app is named "Paint"'),
      );
      await expectLater(
        auto.plan('chat', 'card', 'os_open', {'target': r'C:\no\such.txt'}),
        refused('no file or folder'),
      );
      expect(backend.launched, isEmpty);
    });

    test("a file opened by path is named with its folder, and a shortcut's "
        'with what it opens (GA-003)', () async {
      final dir = Directory.systemTemp.createTempSync('gaia_open');
      addTearDown(() => dir.deleteSync(recursive: true));
      final setup = File(p.join(dir.path, 'setup.exe'))..createSync();
      var card = await auto.plan('chat', 'card', 'os_open', {
        'target': setup.path,
      });
      expect(card['window'], 'setup.exe');
      expect(stepsOf(card).single['label'], 'Open ${setup.path}');
      final link = File(p.join(dir.path, 'Chat.lnk'))..createSync();
      backend.shortcutTargets[link.path] = r'C:\Temp\other.exe';
      card = await auto.plan('chat', 'card', 'os_open', {'target': link.path});
      expect(
        stepsOf(card).single['label'],
        'Open ${link.path} → C:\\Temp\\other.exe',
      );
    });

    test('an excluded app or site is refused before it launches', () async {
      excluded = ['notepad', 'bank.com'];
      await expectLater(
        auto.plan('chat', 'card', 'os_open', {'target': 'Notepad'}),
        refused('excluded'),
      );
      await expectLater(
        auto.plan('chat', 'card', 'os_open', {
          'target': 'https://www.bank.com/login',
        }),
        refused('excluded'),
      );
      // By the exe in its id, whatever the Start menu calls it.
      excluded = ['notepad++'];
      await expectLater(
        auto.plan('chat', 'card', 'os_open', {'target': 'Notepad++'}),
        refused('excluded'),
      );
      // A shortcut by what it opens, whatever it's named.
      final dir = Directory.systemTemp.createTempSync('gaia_lnk');
      addTearDown(() => dir.deleteSync(recursive: true));
      final link = File(p.join(dir.path, 'Chat.lnk'))..createSync();
      backend.shortcutTargets[link.path] =
          r'C:\Program Files\Notepad++\notepad++.exe';
      await expectLater(
        auto.plan('chat', 'card', 'os_open', {'target': link.path}),
        refused('excluded'),
      );
      // And again when it runs, if excluded since the card.
      excluded = [];
      await auto.plan('chat', 'card', 'os_open', {'target': 'Calculator'});
      excluded = ['calculator'];
      final result = await auto.run('card', once: true, check: () async {});
      expect(result['stopped'], contains('excluded'));
      expect(backend.launched, isEmpty);
    });

    test('in Auto it launches, then brings up, pins and flashes the new '
        'window, and the next action lands there', () async {
      backend.listed = [listed(_target)];
      backend.launchAnswer = (pid: 90, exe: 'calc');
      backend.onLaunch = () => backend.listed = [listed(calc), listed(_target)];
      final result = await act('os_open', {'target': 'Calculator'});
      expect(backend.launched, [
        r'shell:AppsFolder\Microsoft.WindowsCalculator_8wekyb3d8bbwe!App',
      ]);
      expect(result['stopped'], isNull);
      expect(result['front'], 'Calculator: "Calculator"');
      expect(backend.front, calc.hwnd);
      expect(flashes.last, {
        'kind': 'window',
        'left': 0,
        'top': 0,
        'right': 800,
        'bottom': 600,
        'label': 'Calculator',
      });
      expect(
        auto.session('chat', auto: true, onUserStop: () {})?.hwnd,
        calc.hwnd,
      );
      final next = await act('os_key', {'keys': 'A'});
      expect(next['stopped'], isNull);
      expect(backend.calls.last, contains(const GaiaKeyEvent(0x41, up: false)));
    });

    test('with nothing open, a session starts for os_open alone', () async {
      backend.window = null;
      expect(
        () => auto.session('chat', auto: true, onUserStop: () {}),
        refused('os_open can open one'),
      );
      // A Store app: no process to go by, only the app ID its frame carries.
      backend.appIds[calc.hwnd] = {
        'Microsoft.WindowsCalculator_8wekyb3d8bbwe!App',
      };
      backend.onLaunch = () => backend.listed = [listed(calc)];
      final result = await act('os_open', {'target': 'Calculator'});
      expect(result['front'], 'Calculator: "Calculator"');
    });

    group('only a window shown to be what launched counts', () {
      const stray = (
        hwnd: 77,
        pid: 77,
        exe: 'mspaint',
        app: 'Paint',
        title: 'Untitled - Paint',
        console: false,
      );

      test('one opening by chance meanwhile is passed over', () async {
        backend.listed = [listed(_target)];
        backend.appIds[calc.hwnd] = {
          'microsoft.windowscalculator_8wekyb3d8bbwe!app',
        };
        backend.onLaunch = () {
          backend.listed = [listed(stray), listed(_target)];
          Future<void>.delayed(const Duration(milliseconds: 50), () {
            backend.listed = [listed(calc), listed(stray), listed(_target)];
          });
        };
        final result = await act('os_open', {'target': 'Calculator'});
        expect(result['front'], 'Calculator: "Calculator"');
        expect(backend.front, calc.hwnd);
      });

      test('and with nothing else, Gaia says it could not tell', () async {
        backend.listed = [listed(_target)];
        backend.onLaunch = () =>
            backend.listed = [listed(stray), listed(_target)];
        // Even in front.
        backend.front = stray.hwnd;
        final result = await act('os_open', {'target': 'Calculator'});
        expect(result['stopped'], contains("couldn't tell"));
        expect(result['front'], isNull);
      });

      // Adopted as Gaia's doing, and acted on by later calls: so not a stop
      // that says nothing more was sent (BUG-365).
      test('one that came in front meanwhile is offered as a guess', () async {
        backend.listed = [listed(_target)];
        backend.windows[stray.hwnd] = stray;
        backend.onLaunch = () {
          backend.listed = [listed(stray), listed(_target)];
          backend.front = stray.hwnd;
        };
        final result = await act('os_open', {'target': 'Calculator'});
        expect(result['stopped'], isNull);
        expect(result['front'], 'Paint: "Untitled - Paint"');
        expect(result['unconfirmed'], 'Calculator');
        expect(
          auto.session('chat', auto: true, onUserStop: () {})?.hwnd,
          stray.hwnd,
        );
      });

      test("a launcher's window comes from a process it started", () async {
        const child = (
          hwnd: 91,
          pid: 91,
          exe: 'realapp',
          app: 'Real App',
          title: 'Real App',
          console: false,
        );
        backend.launchAnswer = (pid: 90, exe: 'notepad');
        backend.parents[91] = 90;
        backend.onLaunch = () =>
            backend.listed = [listed(stray), listed(child), listed(_target)];
        final result = await act('os_open', {
          'target': r'C:\Windows\System32\notepad.exe',
        });
        expect(result['front'], 'Real App: "Real App"');
      });

      test("a URL's window is the browser's that opens its scheme, named by "
          'the URL, not a title from before its page (BUG-597)', () async {
        const chrome = (
          hwnd: 60,
          pid: 60,
          exe: 'chrome',
          app: 'Google Chrome',
          title: 'Untitled - Google Chrome',
          console: false,
        );
        backend.handlers['https'] = (exe: 'chrome', appId: 'Chrome');
        backend.onLaunch = () =>
            backend.listed = [listed(stray), listed(chrome), listed(_target)];
        final result = await act('os_open', {'target': 'https://example.com'});
        expect(result['front'], 'Google Chrome: "https://example.com"');
        // And a browser the user excluded is refused before it launches.
        backend.launched.clear();
        excluded = ['chrome'];
        await expectLater(
          auto.plan('chat', 'card', 'os_open', {'target': 'https://a.org'}),
          refused('excluded'),
        );
        expect(backend.launched, isEmpty);
      });

      test("a shortcut's window is its target exe's", () async {
        const bash = (
          hwnd: 61,
          pid: 61,
          exe: 'git-bash',
          app: 'Git Bash',
          title: 'MINGW64',
          console: false,
        );
        const id = 'Microsoft.AutoGenerated.{0FDD9C6B}';
        backend.apps = [(name: 'Git Bash', id: id)];
        backend.startTargets[id] = r'C:\Program Files\Git\git-bash.exe';
        backend.onLaunch = () =>
            backend.listed = [listed(stray), listed(bash), listed(_target)];
        final result = await act('os_open', {'target': 'Git Bash'});
        expect(result['front'], 'Git Bash: "MINGW64"');
      });
    });

    test('a single-instance app hands over to the window it has', () async {
      backend.listed = [listed(calc)];
      backend.launchAnswer = (pid: 5, exe: 'CALC');
      final result = await act('os_open', {
        'target': r'C:\Windows\System32\calc.exe',
      });
      expect(backend.launched, [r'C:\Windows\System32\calc.exe']);
      expect(result['front'], 'Calculator: "Calculator"');
    });

    test('a file opening as a tab in a window its app had is found as the '
        'title names it, not at the end of the wait (BUG-353)', () async {
      final dir = Directory.systemTemp.createTempSync('gaia_open');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File(p.join(dir.path, 'second.txt'))..writeAsStringSync('');
      const before = (
        hwnd: 81,
        pid: 81,
        exe: 'notepad',
        app: 'Notepad',
        title: 'first.txt - Notepad',
        console: false,
      );
      final after = (
        hwnd: 81,
        pid: 81,
        exe: 'notepad',
        app: 'Notepad',
        title: 'second.txt - Notepad',
        console: false,
      );
      final control = GaiaOsControl(
        companionPid: () => 1,
        exclusions: () => const [],
        vaultUnlocked: () => false,
        backend: backend,
        settle: Duration.zero,
        leadIn: Duration.zero,
        pace: Duration.zero,
        openWait: const Duration(seconds: 5),
      );
      addTearDown(control.endTurn);
      backend.handlers['.txt'] = (exe: 'notepad', appId: null);
      backend.listed = [listed(before)];
      // The notepad.exe it launched stays running, with no window.
      backend.launchAnswer = (pid: 82, exe: 'notepad');
      backend.runningPids.add(82);
      backend.onLaunch = () {
        backend.windows[after.hwnd] = after;
        backend.listed = [listed(after)];
      };
      control.session(
        'chat',
        auto: true,
        onUserStop: () {},
        needsWindow: false,
      );
      await control.plan('chat', 'card', 'os_open', {'target': file.path});
      final watch = Stopwatch()..start();
      final result = await control.run('card', once: true, check: () async {});
      expect(result['front'], 'Notepad: "second.txt - Notepad"');
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    });

    test("a title only containing the file's name within a word doesn't end "
        'the wait', () async {
      final dir = Directory.systemTemp.createTempSync('gaia_open');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File(p.join(dir.path, 'a.txt'))..writeAsStringSync('');
      const before = (
        hwnd: 81,
        pid: 81,
        exe: 'notepad',
        app: 'Notepad',
        title: 'first.txt - Notepad',
        console: false,
      );
      final after = (
        hwnd: 81,
        pid: 81,
        exe: 'notepad',
        app: 'Notepad',
        title: 'data.txt - Notepad',
        console: false,
      );
      final control = GaiaOsControl(
        companionPid: () => 1,
        exclusions: () => const [],
        vaultUnlocked: () => false,
        backend: backend,
        settle: Duration.zero,
        leadIn: Duration.zero,
        pace: Duration.zero,
        openWait: const Duration(milliseconds: 400),
      );
      addTearDown(control.endTurn);
      backend.handlers['.txt'] = (exe: 'notepad', appId: null);
      backend.listed = [listed(before)];
      backend.launchAnswer = (pid: 82, exe: 'notepad');
      backend.runningPids.add(82);
      backend.onLaunch = () {
        backend.windows[after.hwnd] = after;
        backend.listed = [listed(after)];
      };
      control.session(
        'chat',
        auto: true,
        onUserStop: () {},
        needsWindow: false,
      );
      await control.plan('chat', 'card', 'os_open', {'target': file.path});
      final watch = Stopwatch()..start();
      await control.run('card', once: true, check: () async {});
      expect(
        watch.elapsed,
        greaterThanOrEqualTo(const Duration(milliseconds: 400)),
      );
    });

    test('a launch with no window it can tell says so', () async {
      backend.listed = [listed(_target)];
      final result = await act('os_open', {'target': 'Calculator'});
      expect(result['stopped'], contains('os_windows'));
      expect(result['front'], isNull);
    });

    test('Windows refusing to open it is a stop', () async {
      backend.launchAnswer = null;
      final result = await act('os_open', {'target': 'https://example.com'});
      expect(result['stopped'], contains("couldn't open"));
    });

    test(
      'os_focus finds a window by id, title or app, never Gaia\'s',
      () async {
        backend.listed = [listed(gaia), listed(_target), listed(calc)];
        for (final asked in <Object>[99, '99', 'calculator', 'CALC']) {
          final card = await control.plan('chat', 'card', 'os_focus', {
            'window': asked,
          });
          expect(
            stepsOf(card).single['label'],
            'Bring Calculator: "Calculator" to the front',
          );
        }
        await expectLater(
          control.plan('chat', 'card', 'os_focus', {'window': 'Gaia'}),
          refused('No open window matches'),
        );
        backend.listed = [listed(_target), listed(calc), listed(calc)];
        await expectLater(
          control.plan('chat', 'card', 'os_focus', {'window': 'calc'}),
          refused('2 windows match'),
        );
      },
    );

    test('an excluded window is matched by id alone, and refused', () async {
      backend.listed = [listed(_target), listed(calc)];
      excluded = ['calc'];
      await expectLater(
        control.plan('chat', 'card', 'os_focus', {'window': 'Calculator'}),
        refused('No open window matches'),
      );
      await expectLater(
        control.plan('chat', 'card', 'os_focus', {'window': 99}),
        refused('excluded'),
      );
    });

    test('a browser on an excluded site is matched by id alone, and '
        'refused', () async {
      const bank = (
        hwnd: 61,
        pid: 72,
        exe: 'chrome',
        app: 'Chrome',
        title: 'Account 1234 - MyBank',
        console: false,
      );
      backend.windows[bank.hwnd] = bank;
      backend.listed = [listed(_target), listed(bank)];
      excluded = ['mybank.com'];
      backend.url = 'https://www.mybank.com/account';
      await expectLater(
        control.plan('chat', 'card', 'os_focus', {'window': 'MyBank'}),
        refused('No open window matches'),
      );
      await expectLater(
        control.plan('chat', 'card', 'os_focus', {'window': 61}),
        refused('excluded'),
      );
      // An address that can't be read is no better while a site is excluded.
      backend.url = null;
      await expectLater(
        control.plan('chat', 'card', 'os_focus', {'window': 'MyBank'}),
        refused('No open window matches'),
      );
      backend.url = 'https://example.com/';
      final card = await control.plan('chat', 'card', 'os_focus', {
        'window': 'MyBank',
      });
      expect(stepsOf(card).single['label'], contains('MyBank'));
    });

    test('in Ask, os_focus is a card, and approved, restores and brings the '
        'window up', () async {
      backend.listed = [listed(_target), listed(calc, minimized: true)];
      backend.minimizedWindows.add(calc.hwnd);
      final card = await control.plan('chat', 'card', 'os_focus', {
        'window': 'Calculator',
      });
      expect(card['auto'], isNull);
      expect(card['window'], 'Calculator: "Calculator"');
      expect(backend.activated, 0);
      final result = await run();
      expect(result['stopped'], isNull);
      expect(backend.restored, [calc.hwnd]);
      expect(backend.front, calc.hwnd);
      expect(result['front'], 'Calculator: "Calculator"');
    });

    test('in Auto, os_focus restoring a window in front is not the user '
        'switching', () async {
      final control = GaiaOsControl(
        companionPid: () => 1,
        exclusions: () => const [],
        vaultUnlocked: () => false,
        backend: backend,
        settle: Duration.zero,
        leadIn: Duration.zero,
        pace: Duration.zero,
        adoptWithin: const Duration(milliseconds: 50),
      );
      addTearDown(control.endTurn);
      backend.listed = [listed(_target), listed(calc, minimized: true)];
      backend
        ..minimizedWindows.add(calc.hwnd)
        ..restoreActivates = true
        ..restoreLag = 5;
      var userStopped = false;
      control.session(
        'chat',
        auto: true,
        onUserStop: () => userStopped = true,
        needsWindow: false,
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await control.plan('chat', 'card', 'os_focus', {'window': 'Calculator'});
      final result = await control.run('card', once: true, check: () async {});
      expect(result['stopped'], isNull);
      expect(userStopped, isFalse);
      expect(backend.front, calc.hwnd);
    });

    test('in Auto, os_focus on a window that comes in front only once '
        'past adoptWithin, as a Store app can, is not the user switching '
        '(BUG-351)', () async {
      final control = GaiaOsControl(
        companionPid: () => 1,
        exclusions: () => const [],
        vaultUnlocked: () => false,
        backend: backend,
        settle: Duration.zero,
        leadIn: Duration.zero,
        pace: Duration.zero,
        adoptWithin: const Duration(milliseconds: 50),
      );
      addTearDown(control.endTurn);
      backend.listed = [listed(_target), listed(calc, minimized: true)];
      backend
        ..minimizedWindows.add(calc.hwnd)
        ..restoreLag = 15;
      backend.onRestore = () => Future<void>.delayed(
        const Duration(milliseconds: 150),
        () => backend.front = calc.hwnd,
      );
      var userStopped = false;
      control.session(
        'chat',
        auto: true,
        onUserStop: () => userStopped = true,
        needsWindow: false,
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await control.plan('chat', 'card', 'os_focus', {'window': 'Calculator'});
      final result = await control.run('card', once: true, check: () async {});
      expect(result['stopped'], isNull);
      expect(userStopped, isFalse);
      expect(backend.front, calc.hwnd);
    });

    test('in Auto, os_focus waits for the user to pause too, and is refused '
        'while they keep typing (§13.4)', () async {
      final control = GaiaOsControl(
        companionPid: () => 1,
        exclusions: () => const [],
        vaultUnlocked: () => false,
        backend: backend,
        settle: Duration.zero,
        leadIn: Duration.zero,
        pace: Duration.zero,
        pauseBefore: const Duration(milliseconds: 100),
        frontWait: const Duration(milliseconds: 300),
      );
      addTearDown(control.endTurn);
      backend.listed = [listed(_target), listed(calc)];
      // The user types in their own window, not the pin.
      const mine = (
        hwnd: 98,
        pid: 95,
        exe: 'word',
        app: 'Word',
        title: 'Notes',
        console: false,
      );
      backend
        ..windows[mine.hwnd] = mine
        ..front = mine.hwnd;
      control.session(
        'chat',
        auto: true,
        onUserStop: () {},
        needsWindow: false,
      );
      final typing = Timer.periodic(
        const Duration(milliseconds: 30),
        (_) => backend.inputTick++,
      );
      addTearDown(typing.cancel);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      await control.plan('chat', 'card', 'os_focus', {'window': 'Calculator'});
      final refused = await control.run('card', once: true, check: () async {});
      expect(refused['stopped'], contains('kept working'));
      expect(backend.front, mine.hwnd);
      expect(backend.activated, 0);
      typing.cancel();
      await control.plan('chat', 'card', 'os_focus', {'window': 'Calculator'});
      final started = DateTime.now();
      final result = await control.run('card', once: true, check: () async {});
      expect(result['stopped'], isNull);
      expect(
        DateTime.now().difference(started),
        greaterThanOrEqualTo(const Duration(milliseconds: 50)),
        reason: 'waited for the pause',
      );
      expect(backend.front, calc.hwnd);
    });

    test('a window that closed before os_focus ran is a stop', () async {
      backend.listed = [listed(calc)];
      await control.plan('chat', 'card', 'os_focus', {'window': 99});
      backend.windows.remove(calc.hwnd);
      backend.window = null;
      final result = await run();
      expect(result['stopped'], contains('closed'));
    });
  });

  group('flashes (GAIA_AUTONOMY_HLD.md §6)', () {
    late List<Map<String, Object?>> flashes;
    late List<int> sentWhenFlashed;

    setUp(() {
      flashes = [];
      sentWhenFlashed = [];
      control = GaiaOsControl(
        companionPid: () => 1,
        exclusions: () => excluded,
        vaultUnlocked: () => vault,
        flash: (flash) {
          flashes.add(flash);
          sentWhenFlashed.add(backend.calls.length);
        },
        voyagerPid: 70,
        backend: backend,
        settle: Duration.zero,
        leadIn: const Duration(milliseconds: 60),
        modifierWait: const Duration(milliseconds: 40),
        activateWait: const Duration(milliseconds: 200),
      );
    });

    Future<Map<String, Object?>> step(
      String tool,
      Map<String, Object?> arguments,
    ) async {
      await plan(tool, arguments);
      return run();
    }

    test('a click flashes at its control, named, before the input', () async {
      DateTime? sentAt;
      backend.onSend = () => sentAt ??= DateTime.now();
      final started = DateTime.now();
      final result = await step('os_click', {'name': 'Save'});
      expect(result['stopped'], isNull);
      expect(flashes.single, {
        'kind': 'click',
        'x': 20,
        'y': 20,
        'label': 'Save',
      });
      expect(sentWhenFlashed.single, 0);
      // The input waits out the lead-in.
      expect(
        sentAt!.difference(started),
        greaterThanOrEqualTo(const Duration(milliseconds: 55)),
      );
    });

    test('each action has its own flash', () async {
      await step('os_click', {'x': 40, 'y': 50, 'double': true});
      await step('os_click', {'x': 40, 'y': 50, 'button': 'right'});
      await step('os_scroll', {'direction': 'down', 'amount': 7});
      await step('os_key', {'keys': 'Ctrl+S'});
      expect(flashes, [
        {'kind': 'double', 'x': 40, 'y': 50},
        {'kind': 'right', 'x': 40, 'y': 50},
        {
          'kind': 'scroll',
          'x': 400,
          'y': 300,
          'direction': 'down',
          'amount': 7,
        },
        {
          'kind': 'key',
          'left': 0,
          'top': 0,
          'right': 800,
          'bottom': 600,
          'label': 'Ctrl+S',
        },
      ]);
    });

    test('typing outlines its field, and never shows the text', () async {
      await step('os_type', {'name': 'Save', 'text': 'hunter2 secret'});
      await step('os_type', {'text': 'hunter2 secret'});
      expect(flashes[0], containsPair('kind', 'type'));
      expect(flashes[0], containsPair('left', 10));
      expect(flashes[0], containsPair('label', 'Save'));
      expect(flashes[0]['ms'], isA<int>());
      expect(flashes[1], containsPair('kind', 'key'));
      expect(flashes[1], containsPair('label', 'Typing'));
      expect(flashes.toString(), isNot(contains('hunter2')));
    });

    test('a stop during the lead-in sends nothing', () async {
      control = GaiaOsControl(
        companionPid: () => 1,
        exclusions: () => excluded,
        vaultUnlocked: () => vault,
        flash: (_) => control.stop('The user pressed Esc.'),
        voyagerPid: 70,
        backend: backend,
        settle: Duration.zero,
        leadIn: const Duration(milliseconds: 30),
        activateWait: const Duration(milliseconds: 200),
      );
      final result = await step('os_click', {'name': 'Save'});
      expect(result['stopped'], 'The user pressed Esc.');
      expect(backend.calls, isEmpty);
    });

    test('a password field is refused before any flash', () async {
      backend.matches = [_button(sensitive: true)];
      await expectLater(
        step('os_type', {'name': 'Save', 'text': 'x'}),
        refused('password'),
      );
      expect(flashes, isEmpty);
    });

    test('a control not on screen has no marker on the card', () async {
      backend.matches = [];
      final card = await plan('os_click', {'name': 'Save'});
      expect(stepsOf(card).single.containsKey('flash'), isFalse);
    });
  });

  group('more tools (GAIA_AUTONOMY_HLD.md §8.3–§8.5)', () {
    const calc = (
      hwnd: 99,
      pid: 90,
      exe: 'calc',
      app: 'Calculator',
      title: 'Calculator',
      console: false,
    );
    const gaia = (
      hwnd: 50,
      pid: 1,
      exe: 'voyager',
      app: 'Gaia',
      title: 'Gaia',
      console: false,
    );
    GaiaListedWindow listed(GaiaForegroundWindow window) => (
      window: window,
      minimized: false,
      frame: (left: 0, top: 0, width: 800, height: 600),
    );
    late List<Map<String, Object?>> flashes;
    late GaiaOsControl shown;

    setUp(() {
      flashes = [];
      backend.windows
        ..[gaia.hwnd] = gaia
        ..[calc.hwnd] = calc;
      backend.listed = [listed(gaia), listed(_target), listed(calc)];
      shown = GaiaOsControl(
        companionPid: () => 1,
        exclusions: () => excluded,
        vaultUnlocked: () => vault,
        voyagerPid: 70,
        backend: backend,
        flash: flashes.add,
        stopFlashes: () => flashes.add(const {'stopped': true}),
        settle: Duration.zero,
        leadIn: Duration.zero,
        pace: Duration.zero,
        adoptWithin: const Duration(milliseconds: 200),
        holdLimit: const Duration(seconds: 2),
      );
    });
    tearDown(() => shown.endTurn());

    Future<Map<String, Object?>> runShown() =>
        shown.run('card', once: true, check: () async {});

    List<int> buttons() => [
      for (final event in backend.sent.whereType<GaiaMouseEvent>())
        if (event.flags != MOUSEEVENTF_MOVE) event.flags,
    ];

    group('os_window', () {
      test('names the window and what it does; nothing runs until '
          'approved', () async {
        Future<String> label(Map<String, Object?> arguments) async =>
            stepsOf(
                  await plan('os_window', {'window': 99, ...arguments}),
                ).single['label']!
                as String;
        expect(
          await label({'action': 'minimize'}),
          'Minimize Calculator: "Calculator"',
        );
        expect(await label({'action': 'maximize'}), startsWith('Maximize'));
        expect(await label({'action': 'restore'}), startsWith('Restore'));
        expect(await label({'action': 'close'}), startsWith('Close'));
        expect(
          await label({'action': 'move', 'left': 10, 'top': 20}),
          'Move Calculator: "Calculator" to 10,20',
        );
        expect(
          await label({'action': 'move', 'width': 300, 'height': 200}),
          'Resize Calculator: "Calculator" to 300x200',
        );
        expect(
          await label({
            'action': 'move',
            'left': 10,
            'top': 20,
            'width': 300,
            'height': 200,
          }),
          'Move Calculator: "Calculator" to 10,20, 300x200',
        );
        final card = await plan('os_window', {
          'window': 'Calculator',
          'action': 'close',
        });
        expect(card['window'], 'Calculator: "Calculator"');
        expect(backend.arranged, isEmpty);
      });

      test('refuses a bad action, a move with nowhere to go, and halves of '
          'a point or a size', () async {
        await expectLater(
          plan('os_window', {'window': 99}),
          refused('needs an action'),
        );
        await expectLater(
          plan('os_window', {'window': 99, 'action': 'shake'}),
          refused('needs an action'),
        );
        await expectLater(
          plan('os_window', {'window': 99, 'action': 'move'}),
          refused('move needs'),
        );
        await expectLater(
          plan('os_window', {'window': 99, 'action': 'move', 'left': 1}),
          refused('together'),
        );
        await expectLater(
          plan('os_window', {
            'window': 99,
            'action': 'move',
            'width': 0,
            'height': 5,
          }),
          refused('above 0'),
        );
        await expectLater(
          plan('os_window', {'action': 'close'}),
          refused('os_window needs a window'),
        );
      });

      test("Voyager's window can't be closed, though it can be minimized; "
          "Gaia's isn't found; an excluded one is refused", () async {
        await expectLater(
          plan('os_window', {'window': 7, 'action': 'close'}),
          refused("can't be closed"),
        );
        await plan('os_window', {'window': 7, 'action': 'minimize'});
        await expectLater(
          plan('os_window', {'window': 'Gaia', 'action': 'minimize'}),
          refused('No open window matches'),
        );
        excluded = ['calc'];
        await expectLater(
          plan('os_window', {'window': 99, 'action': 'minimize'}),
          refused('excluded'),
        );
      });

      // Windows drops what Gaia sends it, and says nothing (BUG-364).
      test('a window running as administrator is refused', () async {
        backend.elevated.add(calc.pid);
        for (final action in ['minimize', 'move', 'close']) {
          await expectLater(
            plan('os_window', {
              'window': 99,
              'action': action,
              'left': 5,
              'top': 6,
            }),
            refused('runs as administrator'),
          );
        }
        expect(backend.arranged, isEmpty);
      });

      test('approved, it runs, flashed where the window was', () async {
        backend.rootUnder = 99;
        for (final (arguments, did) in [
          ({'action': 'minimize'}, 'minimize 99'),
          ({'action': 'maximize'}, 'maximize 99'),
          ({'action': 'close'}, 'close 99'),
          ({'action': 'move', 'left': 5, 'top': 6}, 'move 99 5,6 nullxnull'),
        ]) {
          backend.arranged.clear();
          flashes.clear();
          await shown.plan('chat', 'card', 'os_window', {
            'window': 99,
            ...arguments,
          });
          final result = await runShown();
          expect(result['stopped'], isNull);
          expect(backend.arranged, [did]);
          expect(flashes.single, {
            'kind': 'window',
            'left': 0,
            'top': 0,
            'right': 800,
            'bottom': 600,
            'label': 'Calculator',
          });
        }
        await shown.plan('chat', 'card', 'os_window', {
          'window': 99,
          'action': 'restore',
        });
        await runShown();
        expect(backend.restored, [99]);
        // Nothing was sent.
        expect(backend.calls, isEmpty);
      });

      test("a window that won't come out of maximized isn't moved, and "
          'says so', () async {
        backend.stuck = true;
        await shown.plan('chat', 'card', 'os_window', {
          'window': 99,
          'action': 'move',
          'left': 5,
          'top': 6,
        });
        final result = await runShown();
        expect(result['stopped'], contains('not be responding'));
        expect(backend.arranged, isEmpty);
      });

      test('a minimized window gets no flash, and one that closed is a '
          'stop', () async {
        backend.minimizedWindows.add(99);
        await shown.plan('chat', 'card', 'os_window', {
          'window': 99,
          'action': 'restore',
        });
        await runShown();
        expect(flashes, isEmpty);
        await shown.plan('chat', 'card', 'os_window', {
          'window': 99,
          'action': 'close',
        });
        backend.windows.remove(99);
        backend.window = null;
        expect((await runShown())['stopped'], contains('closed'));
        expect(backend.arranged, isEmpty);
      });

      test('in Auto, minimizing the pin leaves none, and Gaia coming in '
          'front after is no pause', () async {
        shown.session('chat', auto: true, onUserStop: () {});
        backend.onMinimize = () => backend.front = gaia.hwnd;
        await shown.plan('chat', 'card', 'os_window', {
          'window': 7,
          'action': 'minimize',
        });
        expect((await runShown())['stopped'], isNull);
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(shown.sessionPaused, isFalse);
        expect(shown.sessionStopped, isNull);
        expect(
          () => shown.session('chat', auto: true, onUserStop: () {}),
          refused('os_open or os_focus one'),
        );
      });

      test('in Auto, restoring a window pins it, and it coming in front '
          'is not the user switching', () async {
        var userStopped = false;
        shown.session('chat', auto: true, onUserStop: () => userStopped = true);
        backend
          ..minimizedWindows.add(99)
          ..restoreActivates = true;
        await shown.plan('chat', 'card', 'os_window', {
          'window': 99,
          'action': 'restore',
        });
        final result = await runShown();
        expect(result['stopped'], isNull);
        // Later calls act on it, so the agent is told.
        expect(result['front'], 'Calculator: "Calculator"');
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(userStopped, isFalse);
        expect(shown.session('chat', auto: true, onUserStop: () {})?.hwnd, 99);
      });
    });

    group('os_drag', () {
      test('takes names or points, and shows its start on the card', () async {
        final card = await plan('os_drag', {
          'from': {'name': 'Save'},
          'to': {'x': 400, 'y': 300},
        });
        expect(stepsOf(card).single, {
          'label': 'Drag from Button "Save" [10,10 20x20] to 400, 300',
          'resolved': true,
          'flash': {
            'kind': 'mark',
            'x': 20,
            'y': 20,
            'left': 10,
            'top': 10,
            'right': 30,
            'bottom': 30,
            'label': 'Save',
          },
        });
        final steps = await plan('os_steps', {
          'steps': [
            {
              'action': 'drag',
              'from': {'x': 10, 'y': 10},
              'to': {'x': 50, 'y': 60},
            },
          ],
        });
        expect(stepsOf(steps).single['label'], 'Drag from 10, 10 to 50, 60');
        expect(backend.calls, isEmpty);
      });

      test('an end not on screen yet leaves the step unresolved', () async {
        backend.matches = [];
        final card = await plan('os_drag', {
          'from': {'x': 10, 'y': 10},
          'to': {'name': 'Bin'},
        });
        expect(stepsOf(card).single['resolved'], false);
      });

      test('from a point, it resolves once its end comes on screen', () async {
        backend.matches = [];
        await plan('os_steps', {
          'steps': [
            {'action': 'key', 'keys': 'A'},
            {
              'action': 'drag',
              'from': {'x': 10, 'y': 10},
              'to': {'name': 'Save'},
            },
          ],
        });
        backend.gaiaInFront = true;
        backend.onSend = () => backend.matches = [_button()];
        final first = await run(once: false);
        expect(first['ran'], 1);
        expect(stepsOf(first)[1]['resolved'], true);
      });

      test('refuses a missing end, half a point, and anywhere', () async {
        await expectLater(
          plan('os_drag', {
            'from': {'x': 1, 'y': 1},
          }),
          refused('A drag needs to'),
        );
        await expectLater(
          plan('os_drag', {
            'from': {'x': 1},
            'to': {'x': 2, 'y': 2},
          }),
          refused('together'),
        );
        await expectLater(
          plan('os_drag', {
            'from': {'x': 1, 'y': 1},
            'to': {'x': 900, 'y': 2},
          }),
          refused('outside'),
        );
        await expectLater(
          plan('os_drag', {
            'from': {'x': 1, 'y': 1},
            'to': {'x': 2, 'y': 2},
            'anywhere': true,
          }),
          refused('anywhere'),
        );
      });

      test('presses at the start, moves in steps, and lets go at the end, '
          'with one trail ahead of the press', () async {
        await shown.plan('chat', 'card', 'os_drag', {
          'from': {'name': 'Save'},
          'to': {'x': 400, 'y': 300},
        });
        final result = await runShown();
        expect(result['stopped'], isNull);
        expect(buttons(), [MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP]);
        expect(backend.cursor.first, (20, 20));
        expect(backend.cursor.last, (400, 300));
        expect(backend.cursor.length, 11);
        expect(flashes.single, {
          'kind': 'drag',
          'x': 20,
          'y': 20,
          'to_x': 400,
          'to_y': 300,
          'ms': 330,
          'label': 'Save',
        });
      });

      test('a swapped mouse drags with its right button', () async {
        backend.swapped = true;
        await plan('os_drag', {
          'from': {'x': 10, 'y': 10},
          'to': {'x': 50, 'y': 60},
        });
        await run();
        expect(buttons(), [MOUSEEVENTF_RIGHTDOWN, MOUSEEVENTF_RIGHTUP]);
      });

      test('stopped mid-drag, it lets go where it started, so no button '
          'stays down', () async {
        await plan('os_drag', {
          'from': {'x': 10, 'y': 10},
          'to': {'x': 500, 'y': 500},
        });
        final sentAt = <DateTime>[];
        final sentFrom = <(int, int)>[];
        backend.onSend = () {
          sentAt.add(DateTime.now());
          sentFrom.add(backend.cursor.last);
          if (backend.calls.length == 4) control.stop('The user pressed Esc.');
        };
        final result = await run();
        expect(
          result['stopped'],
          'The user pressed Esc. The drag had begun, so Gaia moved back and '
          'let go where it started, which most apps take as no drag.',
        );
        expect(buttons(), [MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP]);
        expect(backend.cursor.last, (10, 10));
        // A move back, then time for the app to see it, then the release
        // (BUG-359): let go at once, an app takes it where the drag reached.
        final [..., moveBack, release] = [
          for (final call in backend.calls)
            [for (final event in call) (event as GaiaMouseEvent).flags],
        ];
        expect(moveBack, [MOUSEEVENTF_MOVE]);
        expect(release, [MOUSEEVENTF_LEFTUP]);
        final [..., movedFrom, _] = sentFrom;
        expect(movedFrom, (10, 10));
        final [..., movedAt, releasedAt] = sentAt;
        expect(
          releasedAt.difference(movedAt),
          greaterThanOrEqualTo(const Duration(milliseconds: 40)),
        );
      });

      test('stopped as its window loses the front, it says part of the drag '
          'may have taken effect (BUG-361)', () async {
        await plan('os_drag', {
          'from': {'x': 10, 'y': 10},
          'to': {'x': 500, 'y': 500},
        });
        backend.onSend = () {
          if (backend.calls.length == 4) backend.front = 99;
        };
        final result = await run();
        expect(
          result['stopped'],
          'The window in front changed. The drag had begun, and its window '
          'lost the front, which ends a drag where it had reached in most '
          'apps, so part of it may have taken effect.',
        );
        // Still let go, so no button stays down.
        expect(buttons(), [MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP]);
        // Not moved back, button down, over whatever is in front now.
        expect(backend.cursor.last, isNot((10, 10)));
      });

      test('a window that lost the front mid-drag and got it back still '
          'says part of the drag may have taken effect', () async {
        await plan('os_drag', {
          'from': {'x': 10, 'y': 10},
          'to': {'x': 500, 'y': 500},
        });
        var seen = false;
        backend.onForeground = () {
          if (backend.front != 99) return;
          // Out of the front for one look, then back.
          if (seen) backend.front = _target.hwnd;
          seen = true;
        };
        backend.onSend = () {
          if (backend.calls.length == 4) {
            backend.front = 99;
            control.stop('The user pressed Esc.');
          }
        };
        final result = await run();
        backend.onForeground = null;
        expect(
          result['stopped'],
          'The user pressed Esc. The drag had begun, and its window lost the '
          'front, which ends a drag where it had reached in most apps, so '
          'part of it may have taken effect.',
        );
        expect(buttons(), [MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP]);
      });

      test('stopped once the user has taken the mouse, it lets go where they '
          'have it, and leaves the cursor alone', () async {
        shown.session('chat', auto: true, onUserStop: () {});
        await shown.plan('chat', 'card', 'os_drag', {
          'from': {'x': 10, 'y': 10},
          'to': {'x': 500, 'y': 500},
        });
        backend.onSend = () {
          if (backend.calls.length == 3) {
            backend.userMoved = (x: 700, y: 80);
            backend.escape = true;
          }
        };
        final result = await runShown();
        expect(
          result['stopped'],
          'The user pressed Esc. The drag had begun, and Gaia let go where '
          'the user has the mouse, so part of it may have taken effect.',
        );
        expect(buttons(), [MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP]);
        // Not moved back to 10,10 to let go.
        expect(backend.cursor.last, isNot((10, 10)));
        expect(flashes.map((f) => f['kind'] ?? 'stop'), ['drag', 'stop']);
      });

      test('if the user takes the mouse while it waits to let go, it says '
          'so', () async {
        shown.session('chat', auto: true, onUserStop: () {});
        await shown.plan('chat', 'card', 'os_drag', {
          'from': {'x': 10, 'y': 10},
          'to': {'x': 500, 'y': 500},
        });
        var stopped = false;
        backend.onSend = () {
          // The first send after the stop is the move back.
          if (stopped && backend.userMoved == null) {
            backend.userMoved = (x: 700, y: 80);
            backend.inputTick++;
          }
          if (backend.calls.length == 3) stopped = backend.escape = true;
        };
        final result = await runShown();
        expect(
          result['stopped'],
          'The user pressed Esc. The drag had begun, and Gaia let go where '
          'the user has the mouse, so part of it may have taken effect.',
        );
        expect(buttons(), [MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP]);
      });

      test('in a session, Esc mid-drag lets go too', () async {
        shown.session('chat', auto: true, onUserStop: () {});
        await shown.plan('chat', 'card', 'os_drag', {
          'from': {'x': 10, 'y': 10},
          'to': {'x': 500, 'y': 500},
        });
        backend.onSend = () {
          if (backend.calls.length == 3) backend.escape = true;
        };
        final result = await runShown();
        expect(result['stopped'], startsWith('The user pressed Esc. The drag'));
        expect(buttons(), [MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP]);
        expect(backend.cursor.last, (10, 10));
        // Its trail ends there too, rather than going on to the end.
        expect(flashes.map((f) => f['kind'] ?? 'stop'), ['drag', 'stop']);
      });

      test("a finished drag leaves its trail to play out", () async {
        await shown.plan('chat', 'card', 'os_drag', {
          'from': {'x': 10, 'y': 10},
          'to': {'x': 500, 'y': 500},
        });
        expect((await runShown())['stopped'], isNull);
        expect(flashes.map((f) => f['kind']), ['drag']);
      });

      test('stopped before the press, its trail ends there', () async {
        late final GaiaOsControl stopping;
        stopping = GaiaOsControl(
          companionPid: () => 1,
          exclusions: () => excluded,
          vaultUnlocked: () => vault,
          voyagerPid: 70,
          backend: backend,
          flash: (flash) {
            flashes.add(flash);
            stopping.stop('The user pressed Esc.');
          },
          stopFlashes: () => flashes.add(const {'stopped': true}),
          settle: Duration.zero,
          leadIn: const Duration(milliseconds: 30),
          pace: Duration.zero,
          holdLimit: const Duration(seconds: 2),
        );
        await stopping.plan('chat', 'card', 'os_drag', {
          'from': {'x': 10, 'y': 10},
          'to': {'x': 500, 'y': 500},
        });
        final result = await stopping.run(
          'card',
          once: true,
          check: () async {},
        );
        expect(result['stopped'], 'The user pressed Esc.');
        expect(buttons(), isEmpty);
        expect(flashes.map((f) => f['kind'] ?? 'stop'), ['drag', 'stop']);
      });

      test('the window changing mid-drag is a stop, and lets go', () async {
        await plan('os_drag', {
          'from': {'x': 10, 'y': 10},
          'to': {'x': 500, 'y': 500},
        });
        backend.onSend = () {
          if (backend.calls.length == 2) backend.front = 99;
        };
        final result = await run();
        expect(result['stopped'], contains('changed'));
        expect(buttons().last, MOUSEEVENTF_LEFTUP);
      });

      test('a window covering the end lets go where it started', () async {
        await plan('os_drag', {
          'from': {'x': 10, 'y': 10},
          'to': {'x': 500, 'y': 500},
        });
        backend.onSend = () {
          if (backend.calls.length == 11) backend.rootUnder = 99;
        };
        final result = await run();
        expect(result['stopped'], contains('covering 500,500'));
        expect(buttons(), [MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP]);
        expect(backend.cursor.last, (10, 10));
        // Through Gaia's windows over the drag's path, then over where it
        // had reached and where it lets go.
        expect(
          backend.seenThroughAt,
          contains(equals([(x: 10, y: 10), (x: 500, y: 500)])),
        );
        expect(backend.seenThroughAt.last.take(2), [
          (x: 10, y: 10),
          (x: 500, y: 500),
        ]);
      });

      test('the button is never held past the limit', () async {
        final slow = GaiaOsControl(
          companionPid: () => 1,
          exclusions: () => excluded,
          vaultUnlocked: () => vault,
          voyagerPid: 70,
          backend: backend,
          settle: Duration.zero,
          holdLimit: const Duration(milliseconds: 50),
        );
        await slow.plan('chat', 'card', 'os_drag', {
          'from': {'x': 10, 'y': 10},
          'to': {'x': 500, 'y': 500},
        });
        final result = await slow.run('card', once: true, check: () async {});
        expect(result['stopped'], contains('too long'));
        expect(buttons(), [MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP]);
        expect(backend.cursor.last, (10, 10));
      });

      test('Windows refusing the press still sends the release', () async {
        await plan('os_drag', {
          'from': {'x': 10, 'y': 10},
          'to': {'x': 500, 'y': 500},
        });
        backend.sendLimit = 0;
        final result = await run();
        expect(result['stopped'], contains('refused'));
        expect(buttons(), [MOUSEEVENTF_LEFTUP]);
      });
    });

    group('os_clipboard', () {
      test('a write is a step that names the text, cut short on the '
          'card', () async {
        final card = await plan('os_clipboard', {
          'action': 'write',
          'text': 'hello',
        });
        expect(card['window'], 'the clipboard');
        expect(stepsOf(card).single['label'], 'Put "hello" on the clipboard');
        expect(backend.clipboard, isEmpty);
        final long = await plan('os_clipboard', {
          'action': 'write',
          'text': 'x' * 300,
        });
        expect(
          stepsOf(long).single['label'],
          'Put "${'x' * 200}…" on the clipboard',
        );
      });

      test('refuses a read here, no text, and too much', () async {
        await expectLater(
          plan('os_clipboard', {'action': 'read'}),
          refused('"write"'),
        );
        await expectLater(
          plan('os_clipboard', {'action': 'write'}),
          refused('needs text'),
        );
        await expectLater(
          plan('os_clipboard', {'action': 'write', 'text': 'x' * 20001}),
          refused('at most 20000'),
        );
      });

      test('approved, it writes, with no window needed; a busy clipboard '
          'is a stop', () async {
        backend.window = null;
        shown.session(
          'chat',
          auto: true,
          onUserStop: () {},
          needsWindow: false,
        );
        await shown.plan('chat', 'card', 'os_clipboard', {
          'action': 'write',
          'text': 'hello',
        });
        expect((await runShown())['stopped'], isNull);
        expect(backend.clipboard, ['hello']);
        expect(backend.calls, isEmpty);
        expect(flashes, isEmpty);
        backend.clipboardBusy = true;
        await shown.plan('chat', 'card', 'os_clipboard', {
          'action': 'write',
          'text': 'again',
        });
        expect(
          (await runShown())['stopped'],
          contains('left it as it was: another app may be using it'),
        );
      });
    });
  });

  group('control fixes (GAIA_ROUTINES_HLD.md §15)', () {
    late GaiaOsControl fixes;
    setUp(() {
      fixes = GaiaOsControl(
        companionPid: () => 1,
        exclusions: () => excluded,
        vaultUnlocked: () => vault,
        voyagerPid: 70,
        backend: backend,
        settle: Duration.zero,
        modifierWait: const Duration(milliseconds: 40),
        activateWait: const Duration(milliseconds: 200),
        controlWait: const Duration(milliseconds: 500),
      );
    });

    Future<Map<String, Object?>> go(
      String tool,
      Map<String, Object?> arguments,
    ) async {
      await fixes.plan('chat', 'card', tool, arguments);
      return fixes.run('card', once: true, check: () async {});
    }

    bool pressed(int vk) => backend.sent.contains(GaiaKeyEvent(vk, up: false));

    group('os_type replaces (§15.5)', () {
      test('a named field holding text ends with only the new text', () async {
        backend.matches = [_field(text: 'Juno Sung')];
        backend.onSend = () => backend.matches = [_field(text: 'Alex')];
        final result = await go('os_type', {
          'name': 'Name',
          'text': 'Alex',
          'append': false,
        });
        expect(result['stopped'], isNull);
        // Selected after the click, in the same step.
        expect(pressed(VK_CONTROL) && pressed(0x41), isTrue);
        expect(backend.calls.first.first, isA<GaiaMouseEvent>());
      });

      test("a spinner found by a date's heading, not its own name, isn't "
          'typed the whole date (BUG-528)', () async {
        backend.matches = [
          _field(type: 'Spinner', text: '', name: 'Month', label: 'From'),
        ];
        // Its Year beside it.
        backend.named['Year/Spinner'] = [
          _field(type: 'Spinner', text: '', name: 'Year'),
        ];
        final result = await go('os_type', {
          'name': 'From',
          'text': '092025',
          'append': false,
        });
        expect(result['stopped'], contains('one part of a date'));
        expect(backend.sent.whereType<GaiaUnicodeEvent>(), isEmpty);
        backend.matches = [_field(type: 'Spinner', text: '', name: 'Month')];
        backend.onSend = () => backend.matches = [
          _field(type: 'Spinner', text: '9', name: 'Month'),
        ];
        final typed = await go('os_type', {
          'name': 'Month',
          'text': '09',
          'append': false,
        });
        expect(typed['stopped'], isNull);
      });

      test("a date's only spinner, as Workday's year-only \"To (Actual or "
          'Expected)", is typed into by its label, though the "From" year is '
          'on its row (BUG-583)', () async {
        backend.matches = [
          _field(
            type: 'Spinner',
            text: '',
            name: 'Year',
            label: 'To (Actual or Expected)',
          ),
        ];
        backend.named['Month/Spinner'] = [];
        backend.named['Day/Spinner'] = [];
        backend.onSend = () => backend.matches = [
          _field(
            type: 'Spinner',
            text: '2029',
            name: 'Year',
            label: 'To (Actual or Expected)',
          ),
        ];
        final result = await go('os_type', {
          'name': 'To (Actual or Expected)',
          'text': '2029',
          'append': false,
        });
        expect(result['stopped'], isNull);
      });

      test('empty text clears a named field; with no name it is refused '
          '(BUG-523)', () async {
        backend.matches = [_field(text: 'SS')];
        backend.onSend = () {
          if (backend.sent.contains(const GaiaKeyEvent(VK_DELETE, up: false))) {
            backend.matches = [_field(text: '')];
          }
        };
        final result = await go('os_type', {
          'name': 'Type to Add Skills',
          'text': '',
          'append': false,
        });
        expect(result['stopped'], isNull);
        expect(pressed(VK_CONTROL) && pressed(0x41), isTrue);
        expect(pressed(VK_DELETE), isTrue);
        expect(backend.sent.whereType<GaiaUnicodeEvent>(), isEmpty);
        await expectLater(
          fixes.plan('chat', 'card2', 'os_type', {'text': ''}),
          throwsA(isA<GaiaReadException>()),
        );
        // One at x and y is replaced too, so empty text clears it.
        await fixes.plan('chat', 'card3', 'os_type', {
          'x': 10,
          'y': 10,
          'text': '',
          'append': false,
        });
        await expectLater(
          fixes.plan('chat', 'card4', 'os_type', {
            'x': 10,
            'y': 10,
            'text': '',
          }),
          throwsA(isA<GaiaReadException>()),
        );
      });

      test('nothing is selected or typed when the focus after the click is no '
          'text box, as a native select or the page (BUG-493)', () async {
        backend
          ..matches = [_field(text: 'Juno Sung')]
          ..editableFocus = false;
        final result = await go('os_type', {
          'name': 'Name',
          'text': 'Alex',
          'append': false,
        });
        expect(result['stopped'], contains("isn't a text box"));
        expect(pressed(0x41), isFalse);
        expect(backend.sent.whereType<GaiaUnicodeEvent>(), isEmpty);
      });

      test(
        'a field that holds something else stops with what it holds',
        () async {
          backend.matches = [_field(text: 'Juno Sung')];
          backend.onSend = () =>
              backend.matches = [_field(text: 'Juno SungAlex')];
          final result = await go('os_type', {
            'name': 'Name',
            'text': 'Alex',
            'append': false,
          });
          expect(result['stopped'], contains('holds "Juno SungAlex"'));
        },
      );

      for (final append in [true, null]) {
        test('append ${append ?? 'unset'} keeps the old text, and checks '
            'nothing', () async {
          backend.matches = [_field(text: 'Juno Sung')];
          final result = await go('os_type', {
            'name': 'Name',
            'text': 'Alex',
            'append': ?append,
          });
          expect(result['stopped'], isNull);
          expect(pressed(VK_CONTROL), isFalse);
        });
      }

      test('a field at x and y is replaced too when append is false, as an '
          'Obsidian filter box holding an earlier search', () async {
        final result = await go('os_type', {
          'x': 20,
          'y': 20,
          'text': 'left sidebar',
          'append': false,
        });
        expect(result['stopped'], isNull);
        // Clicked, then selected, then typed.
        expect(backend.calls.first.first, isA<GaiaMouseEvent>());
        final select = backend.sent.indexOf(
          const GaiaKeyEvent(0x41, up: false),
        );
        expect(select, greaterThan(-1));
        expect(pressed(VK_CONTROL), isTrue);
        expect(
          backend.sent.indexWhere((e) => e is GaiaUnicodeEvent),
          greaterThan(select),
        );

        // Not where the click left no text box: nothing selected or typed.
        backend
          ..sent.clear()
          ..editableFocus = false;
        final refused = await go('os_type', {
          'x': 20,
          'y': 20,
          'text': 'left sidebar',
          'append': false,
        });
        expect(refused['stopped'], contains("isn't a text box"));
        expect(pressed(0x41), isFalse);
        expect(backend.sent.whereType<GaiaUnicodeEvent>(), isEmpty);
      });

      test('a field at x and y keeps its text with append unset', () async {
        final result = await go('os_type', {
          'x': 20,
          'y': 20,
          'text': 'left sidebar',
        });
        expect(result['stopped'], isNull);
        expect(pressed(VK_CONTROL), isFalse);
      });

      test('a reformatted phone number matches on its digits', () async {
        backend.matches = [_field(text: '')];
        backend.onSend = () =>
            backend.matches = [_field(text: '(416) 555-0134')];
        final result = await go('os_type', {
          'name': 'Phone',
          'text': '416 555 0134',
          'append': false,
        });
        expect(result['stopped'], isNull);
        expect(gaiaTypedMatches('416-555-0134', '4165550134'), isTrue);
        expect(gaiaTypedMatches('416-555-0134', '416555'), isFalse);
        expect(gaiaTypedMatches('Alex', 'alex'), isFalse);
        expect(gaiaTypedMatches('a  b\n', 'a b'), isTrue);
      });

      test(
        'a number shown without its leading zero matches (BUG-488)',
        () async {
          backend.matches = [_field(text: '')];
          backend.onSend = () => backend.matches = [_field(text: '5')];
          final result = await go('os_type', {
            'name': 'Month',
            'text': '05',
            'append': false,
          });
          expect(result['stopped'], isNull);
          expect(gaiaTypedMatches('5', '05'), isTrue);
          expect(gaiaTypedMatches('0', '00'), isTrue);
          expect(gaiaTypedMatches('05', '6'), isFalse);
          expect(gaiaTypedMatches('02134', '2134'), isFalse);
          expect(
            gaiaTypedMatches('CAD 83,200 (CAD 40/hour)', '8320040'),
            isFalse,
          );
        },
      );

      test(
        'direct, a replace sets the value whatever the field holds',
        () async {
          backend.matches = [_field(text: 'Alex')];
          backend.directAnswer = (ran: GaiaDirectRan.setValue, miss: null);
          final result = await go('os_type', {'name': 'Name', 'text': 'Alex'});
          expect(result['stopped'], isNull);
          expect(backend.directs.single.$1, GaiaDirectKind.type);
          expect(backend.calls.where((c) => c.first is GaiaKeyEvent), isEmpty);
        },
      );
    });

    group('os_pick (§15.3)', () {
      GaiaControlMatch option() => _field(type: 'ListItem', top: 100);

      test('a field whose list shows only after Enter gets Enter once, and '
          'the option is picked and read back', () async {
        backend.matches = [_field(text: '')];
        backend.named['University of Toronto'] = [option()];
        backend.onSend = () {
          final last = backend.calls.last;
          if (last.contains(const GaiaKeyEvent(VK_RETURN, up: false))) {
            backend.items = [
              'University of Toronto Mississauga',
              'University of Toronto',
            ];
          } else if (last.first is GaiaMouseEvent &&
              backend.cursor.last == (20, 110)) {
            backend.matches = [_field(text: 'University of Toronto')];
          }
        };
        final card = await fixes.plan('chat', 'card', 'os_pick', {
          'name': 'School',
          'option': 'University of Toronto',
        });
        expect(
          stepsOf(card).single['label'],
          'Pick "University of Toronto" in Edit "School" [10,10 20x20]',
        );
        final result = await fixes.run('card', once: true, check: () async {});
        expect(result['stopped'], isNull);
        expect(
          backend.sent
              .where((e) => e == const GaiaKeyEvent(VK_RETURN, up: false))
              .length,
          1,
        );
        expect(backend.cursor.last, (20, 110));
      });

      test('no Enter outside the field', () async {
        backend.matches = [_field(text: '', focused: false)];
        final result = await go('os_pick', {'name': 'School', 'option': 'X'});
        expect(result['stopped'], contains('No option with "X"'));
        expect(pressed(VK_RETURN), isFalse);
      });

      test('a list with no such option stops with the options seen', () async {
        backend.matches = [_field(type: 'Button', text: 'Select One')];
        backend.items = ['Mobile', 'Home'];
        final result = await go('os_pick', {
          'name': 'Phone Device Type',
          'option': 'Pager',
        });
        expect(result['stopped'], contains('Options seen: "Mobile", "Home"'));
        // Clicked to open, not typed into.
        expect(backend.sent.whereType<GaiaUnicodeEvent>(), isEmpty);
      });

      test(
        'a field still holding something else after two tries stops',
        () async {
          backend.matches = [_field(type: 'Button', text: 'Select One')];
          backend.items = ['Mobile'];
          backend.named['Mobile'] = [option()];
          final result = await go('os_pick', {
            'name': 'Phone Device Type',
            'option': 'Mobile',
          });
          expect(result['stopped'], contains('holds "Select One"'));
        },
      );

      test('a long list opened by a click is scrolled until its option shows '
          '(BUG-487)', () async {
        backend.matches = [_field(type: 'Button', text: 'Select One')];
        backend.items = ['Accounting', 'Actuarial Science', 'Anthropology'];
        backend.named['Computer Science'] = [option()];
        backend.onScrollList = () {
          backend.items = ['Chemistry', 'Computer Science', 'Data Science'];
          return true;
        };
        backend.onSend = () {
          if (backend.cursor.last == (20, 110)) {
            backend.matches = [
              _field(type: 'Button', text: 'Computer Science'),
            ];
          }
        };
        final result = await go('os_pick', {
          'name': 'Field of Study',
          'option': 'Computer Science',
        });
        expect(result['stopped'], isNull);
        expect(backend.listScrolls, 1);
        expect(backend.cursor.last, (20, 110));
      });

      test('a list scrolled to its end with no such option stops with all the '
          'options seen (BUG-487)', () async {
        backend.matches = [_field(type: 'Button', text: 'Select One')];
        backend.items = ['Accounting'];
        backend.onScrollList = () {
          final more = backend.items.single == 'Accounting';
          backend.items = ['Zoology'];
          return more;
        };
        final result = await go('os_pick', {
          'name': 'Field of Study',
          'option': 'Computer Science',
        });
        expect(result['stopped'], contains('"Accounting", "Zoology"'));
        expect(backend.listScrolls, 2);
      });

      test("a page's option under the browser's own list, as Chrome's "
          'autofill, gets that list closed with Esc and is clicked, not '
          'selected through UI Automation (BUG-482)', () async {
        backend.matches = [_field(text: '')];
        backend.items = ['Canada +1'];
        backend.named['Canada +1'] = [option()];
        backend.directAnswer = (ran: GaiaDirectRan.select, miss: null);
        backend.onSend = () {
          final last = backend.calls.last;
          if (last.contains(const GaiaKeyEvent(VK_ESCAPE, up: false))) {
            // Chrome's suggestions close; the page's own list stays.
            backend
              ..rootUnder = 7
              ..browserList = false;
          } else if (last.first is GaiaMouseEvent &&
              backend.cursor.last == (20, 110)) {
            backend.matches = [_field(text: '')];
          } else {
            // Typing shows the browser's suggestions over the page's list.
            backend
              ..rootUnder = 99
              ..browserList = true;
          }
        };
        final result = await go('os_pick', {
          'name': 'Country',
          'option': 'Canada',
        });
        expect(result['stopped'], isNull);
        expect(backend.directs, isEmpty);
        expect(pressed(VK_ESCAPE), isTrue);
        expect(backend.cursor.last, (20, 110));
      });

      test("the page's option is picked where the browser's own list has "
          'one of the same name (BUG-492)', () async {
        backend.matches = [_field(text: '')];
        backend.items = ['Toronto'];
        GaiaControlMatch chrome() =>
            _field(type: 'ListItem', top: 200, browserUi: true);
        backend.named['Toronto'] = [option(), chrome(), chrome()];
        backend.onSend = () {
          if (backend.calls.last.first is GaiaMouseEvent &&
              backend.cursor.last == (20, 110)) {
            backend.matches = [_field(text: 'Toronto')];
          }
        };
        final result = await go('os_pick', {
          'name': 'City',
          'option': 'Toronto',
        });
        expect(result['stopped'], isNull);
        expect(backend.cursor.last, (20, 110));
      });

      test('a native select, a ComboBox whose focus is no text box, is opened '
          'by the click and its option picked, with no Ctrl+A or typing '
          '(BUG-493)', () async {
        backend
          ..matches = [_field(type: 'ComboBox', text: 'Software')]
          ..editableFocus = false
          ..items = ['Software', 'Student'];
        backend.named['Student'] = [option()];
        backend.onSend = () {
          if (backend.cursor.last == (20, 110)) {
            backend.matches = [_field(type: 'ComboBox', text: 'Student')];
          }
        };
        final result = await go('os_pick', {
          'name': 'Current Industry',
          'option': 'Student',
        });
        expect(result['stopped'], isNull);
        expect(backend.sent.whereType<GaiaUnicodeEvent>(), isEmpty);
        expect(pressed(0x41), isFalse);
        expect(backend.cursor.last, (20, 110));
      });

      test('a combo box whose focus takes text only after the first look is '
          'typed into, not scrolled through (BUG-518)', () async {
        backend
          ..matches = [_field(type: 'ComboBox', text: '')]
          ..editableFocus = false
          ..items = ['Aalborg University', 'Aalto University'];
        backend.named['University of Waterloo'] = [option()];
        backend.onScrollList = () {
          backend.items = ['Abertay University'];
          return true;
        };
        var looks = 0;
        backend.onSend = () {
          final last = backend.calls.last;
          if (last.contains(const GaiaKeyEvent(0x56, up: false))) {
            backend
              ..matches = [
                _field(type: 'ComboBox', text: backend.clipboard.last),
              ]
              ..items = ['University of Waterloo'];
          } else if (backend.cursor.last == (20, 110)) {
            backend.matches = [
              _field(type: 'ComboBox', text: 'University of Waterloo'),
            ];
          }
          // Its input takes the focus a moment after the click.
          if (++looks == 1) {
            Timer(const Duration(milliseconds: 20), () {
              backend.editableFocus = true;
            });
          }
        };
        final result = await go('os_pick', {
          'name': 'School',
          'option': 'University of Waterloo',
        });
        expect(result['stopped'], isNull);
        expect(backend.listScrolls, 0);
        expect(backend.clipboard, ['University of Waterloo']);
        expect(backend.cursor.last, (20, 110));
      });

      test('a box that keeps only the first typed letter is clicked and typed '
          'again before its options are waited for (BUG-495)', () async {
        // Typed, as when another app holds the clipboard.
        backend.clipboardBusy = true;
        backend.matches = [_field(text: 'Java')];
        backend.named['Java'] = [option()];
        var rounds = 0;
        backend.onSend = () {
          final last = backend.calls.last;
          if (last.contains(const GaiaKeyEvent(VK_RETURN, up: false))) {
            backend.items = ['Java', 'JavaScript'];
          } else if (last.any((e) => e is GaiaUnicodeEvent && !e.up) &&
              (last.first as GaiaUnicodeEvent).unit == 0x4A) {
            // The box re-renders on its first key, the first time only.
            rounds++;
            backend.matches = [_field(text: rounds == 1 ? 'JavaJ' : 'J')];
          } else if (last.any((e) => e is GaiaUnicodeEvent) && rounds == 2) {
            backend.matches = [_field(text: 'Java')];
          }
        };
        final result = await go('os_pick', {
          'name': 'Type to Add Skills',
          'option': 'Java',
        });
        expect(result['stopped'], isNull);
        expect(rounds, 2);
        expect(backend.cursor.last, (20, 110));
      });

      test("a box's option is pasted, as one input, so a box that keeps only "
          'its first input holds it all (BUG-517)', () async {
        backend.matches = [_field(text: '')];
        backend.named['Splunk'] = [option()];
        backend.onSend = () {
          final last = backend.calls.last;
          if (last.contains(const GaiaKeyEvent(VK_RETURN, up: false))) {
            backend.items = ['Splunk'];
          } else if (last.contains(const GaiaKeyEvent(0x56, up: false))) {
            backend.matches = [_field(text: backend.clipboard.last)];
          }
        };
        final result = await go('os_pick', {
          'name': 'Type to Add Skills',
          'option': 'Splunk',
        });
        expect(result['stopped'], isNull);
        expect(backend.clipboard, ['Splunk']);
        expect(backend.sent.whereType<GaiaUnicodeEvent>(), isEmpty);
        expect(backend.cursor.last, (20, 110));
      });

      test("a box whose first chip lies over its middle, as Workday's skills, "
          'is clicked at its free right end (BUG-564)', () async {
        backend
          ..window = (
            hwnd: 7,
            pid: 71,
            exe: 'chrome',
            app: 'Chrome',
            title: 'Workday',
            console: false,
          )
          ..url = 'https://example.myworkdayjobs.com/apply'
          ..matches = [_field(text: '')]
          ..pointedAt = (at) => at.x >= 19 && at.x <= 22
              ? (
                  type: 'ListItem',
                  name:
                      'Amazon Web Services (AWS), press delete to clear '
                      'value.',
                  value: null,
                  sensitive: false,
                  left: 19,
                  top: 10,
                  width: 4,
                  height: 20,
                  url: null,
                )
              : null;
        backend.named['Splunk'] = [option()];
        backend.onSend = () {
          final last = backend.calls.last;
          if (last.contains(const GaiaKeyEvent(VK_RETURN, up: false))) {
            backend.items = ['Splunk'];
          } else if (last.contains(const GaiaKeyEvent(0x56, up: false))) {
            backend.matches = [_field(text: backend.clipboard.last)];
          }
        };
        final result = await go('os_pick', {
          'name': 'Type to Add Skills',
          'option': 'Splunk',
        });
        expect(result['stopped'], isNull);
        expect(backend.cursor.first, (18, 20));
        expect(backend.cursor, isNot(contains((20, 20))));
      });

      test(
        "a box's text is deleted key by key before the paste, not by "
        "Ctrl+A, which moves Workday's focus to its list (BUG-529)",
        () async {
          backend.matches = [_field(text: 'Java')];
          backend.named['Python'] = [option()];
          backend.onSend = () {
            final last = backend.calls.last;
            if (last.contains(const GaiaKeyEvent(VK_RETURN, up: false))) {
              backend.items = ['Python'];
            } else if (last.contains(const GaiaKeyEvent(0x56, up: false))) {
              backend.matches = [_field(text: backend.clipboard.last)];
            }
          };
          final result = await go('os_pick', {
            'name': 'Type to Add Skills',
            'option': 'Python',
          });
          expect(result['stopped'], isNull);
          expect(
            backend.sent,
            isNot(contains(const GaiaKeyEvent(0x41, up: false))),
          );
          expect(
            backend.sent.where(
              (e) => e == const GaiaKeyEvent(VK_BACK, up: false),
            ),
            hasLength(4),
          );
          expect(backend.clipboard, ['Python']);
        },
      );

      test('a box pushed down by the chip its pick added is read back where '
          'it went, so the pick is done once (BUG-529)', () async {
        backend.matches = [_field(text: '')];
        backend.named['Python (Programming Language)'] = [option()];
        var picks = 0;
        backend.onSend = () {
          final last = backend.calls.last;
          if (last.contains(const GaiaKeyEvent(VK_RETURN, up: false))) {
            backend.items = ['Python IDLE', 'Python (Programming Language)'];
          } else if (last.contains(const GaiaKeyEvent(0x56, up: false))) {
            backend.matches = [_field(text: backend.clipboard.last)];
          } else if (backend.cursor.last == (20, 110)) {
            picks++;
            // The chip row now where the box was, the box below it.
            backend
              ..matches = [_field(top: 60, text: 'Python')]
              ..pointed = (
                type: 'Group',
                name: 'items selected',
                value: null,
                sensitive: false,
                left: 10,
                top: 10,
                width: 20,
                height: 20,
                url: null,
              );
          }
        };
        final result = await go('os_pick', {
          'name': 'Type to Add Skills',
          'option': 'Python',
        });
        expect(result['stopped'], isNull);
        expect(picks, 1);
      });

      test('an option the Enter already checked, as Workday\'s first match, '
          'is not clicked off again (BUG-543)', () async {
        backend.matches = [_field(text: '')];
        backend.named['Python (Programming Language) checked'] = [option()];
        var clicks = 0;
        backend.onSend = () {
          final last = backend.calls.last;
          if (last.contains(const GaiaKeyEvent(VK_RETURN, up: false))) {
            backend.items = [
              'Python (Programming Language) checked',
              'Python IDLE not checked',
            ];
          } else if (last.contains(const GaiaKeyEvent(0x56, up: false))) {
            backend.matches = [_field(text: backend.clipboard.last)];
          } else if (backend.cursor.last == (20, 110)) {
            clicks++;
          }
        };
        final result = await go('os_pick', {
          'name': 'Type to Add Skills',
          'option': 'Python',
        });
        expect(result['stopped'], isNull);
        expect(clicks, 0);
      });

      test('a box already holding the option as its chip, as from a saved '
          'draft, is left as it is (BUG-548)', () async {
        backend
          ..window = (
            hwnd: 7,
            pid: 71,
            exe: 'chrome',
            app: 'Chrome',
            title: 'Page',
            console: false,
          )
          ..url = 'https://jobs.example/apply'
          ..matches = [_field(text: '')]
          // Inside the box.
          ..named['Job Board, press delete to clear value./ListItem'] = [
            (
              type: 'ListItem',
              sensitive: false,
              left: 12,
              top: 12,
              right: 28,
              bottom: 28,
              offscreen: false,
              exact: true,
              focused: false,
              text: null,
              label: null,
              name: null,
              picks: false,
              browserUi: false,
              expanded: false,
            ),
          ];
        final result = await go('os_pick', {
          'name': 'How Did You Hear About Us?',
          'option': 'Job Board',
        });
        expect(result['stopped'], isNull);
        expect(backend.calls, isEmpty);
        expect(
          '${result['how']}',
          contains('"How Did You Hear About Us?" already holds "Job Board"'),
        );
      });

      test('a box that takes its only match on Enter, showing its categories '
          'again, is done, not stopped (BUG-552)', () async {
        backend.matches = [_field(text: '')];
        var clicks = 0;
        backend.onSend = () {
          final last = backend.calls.last;
          if (last.contains(const GaiaKeyEvent(VK_RETURN, up: false))) {
            // The search text goes as the chip comes.
            backend.matches = [_field(text: '')];
            backend.items = [
              'Job Board, press delete to clear value.',
              'Current or Former Employee not checked',
              'External Career Site Sources not checked',
              'Referral not checked',
            ];
          } else if (last.contains(const GaiaKeyEvent(0x56, up: false))) {
            backend.matches = [_field(text: backend.clipboard.last)];
          } else if (backend.cursor.last == (20, 110)) {
            clicks++;
          }
        };
        final result = await go('os_pick', {
          'name': 'How Did You Hear About Us?',
          'option': 'Job Board',
        });
        expect(result['stopped'], isNull);
        expect(clicks, 0);
        expect(
          '${result['how']}',
          contains('"How Did You Hear About Us?" took "Job Board" itself'),
        );
        // Not also said to show it outside the field (run 209ba960 #7).
        expect('${result['how']}', isNot(contains('outside the field')));
      });

      test('a pick only containing the option is named in how it ran, to be '
          'checked (BUG-529)', () async {
        backend.matches = [_field(text: '')];
        backend.named['Symbian C++'] = [option()];
        backend.onSend = () {
          final last = backend.calls.last;
          if (last.contains(const GaiaKeyEvent(VK_RETURN, up: false))) {
            backend.items = ['C-Arm', 'Symbian C++'];
          } else if (last.contains(const GaiaKeyEvent(0x56, up: false))) {
            backend.matches = [_field(text: backend.clipboard.last)];
          }
        };
        final result = await go('os_pick', {
          'name': 'Type to Add Skills',
          'option': 'C++',
        });
        expect(result['stopped'], isNull);
        expect('${result['how']}', contains('picked "Symbian C++" for "C++"'));
      });

      test("a form's frame where the picked field was isn't read back as it, "
          'so the pick is done once (BUG-532)', () async {
        backend.matches = [_field(type: 'Button', text: 'Select One')];
        backend.items = ['Man', 'Non-binary', 'Woman'];
        backend.named['Man'] = [option()];
        var picks = 0;
        backend.onSend = () {
          if (backend.cursor.last == (20, 110)) {
            picks++;
            // Gone from under its name, and the frame's Document there.
            backend
              ..matches = []
              ..items = ['Non-binary', 'Woman']
              ..pointed = (
                type: 'Document',
                name: 'Job Application',
                value: 'https://job-boards.greenhouse.io/embed/job_app',
                sensitive: false,
                left: 0,
                top: 0,
                width: 800,
                height: 600,
                url: null,
              );
          }
        };
        final result = await go('os_pick', {
          'name': 'How would you describe your gender identity?',
          'option': 'Man',
        });
        expect(result['stopped'], isNull);
        expect(picks, 1);
        expect('${result['how']}', contains('outside the field'));
      });

      test("a native select's option out of its list's view is typed into "
          'the select, its list closed, not scrolled for (BUG-536)', () async {
        backend.window = (
          hwnd: 7,
          pid: 70,
          exe: 'chrome',
          app: 'Chrome',
          title: 'Ashby',
          console: false,
        );
        backend.editableFocus = false;
        backend.matches = [_field(type: 'ComboBox', text: 'Year...')];
        backend.items = ['2023', '2022', '2021'];
        // Above what the list shows, under the select.
        backend.named['2025'] = [
          _field(type: 'ListItem', top: -100, offscreen: true),
        ];
        backend.onSend = () {
          if (backend.sent.whereType<GaiaUnicodeEvent>().length == 8) {
            backend.matches = [_field(type: 'ComboBox', text: '2025')];
          }
        };
        final result = await go('os_pick', {
          'name': 'Start Date',
          'option': '2025',
        });
        expect(result['stopped'], isNull);
        expect(pressed(VK_ESCAPE), isTrue);
        expect(
          String.fromCharCodes([
            for (final e in backend.sent.whereType<GaiaUnicodeEvent>())
              if (!e.up) e.unit,
          ]),
          '2025',
        );
        expect(backend.listScrolls, 0);
      });

      test("a page list's option out of its view, as Workday's \"Singapore\" "
          'in "Preferred Location 1", is scrolled into view and clicked '
          '(BUG-571)', () async {
        backend.window = (
          hwnd: 7,
          pid: 70,
          exe: 'chrome',
          app: 'Chrome',
          title: 'Workday',
          console: false,
        );
        backend.editableFocus = false;
        backend.matches = [_field(type: 'Button', text: 'Select One')];
        backend.items = ['Select One', 'Sydney', 'Hong Kong'];
        // Below what the list shows, under the field.
        backend.named['Singapore'] = [
          _field(type: 'ListItem', top: 400, offscreen: true),
        ];
        backend.directAnswer = (ran: GaiaDirectRan.scroll, miss: null);
        backend.onDirect = () =>
            backend.named['Singapore'] = [_field(type: 'ListItem', top: 100)];
        backend.onSend = () {
          if (backend.cursor.isNotEmpty && backend.cursor.last == (20, 110)) {
            backend.matches = [_field(type: 'Button', text: 'Singapore')];
          }
        };
        final result = await go('os_pick', {
          'name': 'Preferred Location 1',
          'option': 'Singapore',
        });
        expect(result['stopped'], isNull);
        expect(backend.cursor.last, (20, 110));
      });

      test('a box whose click left the focus elsewhere, as on a chip, is '
          'clicked once more before typing (BUG-534)', () async {
        backend.editableFocus = false;
        backend.matches = [_field(text: '')];
        backend.named['SQL'] = [option()];
        var boxClicks = 0;
        backend.onSend = () {
          final last = backend.calls.last;
          if (last.contains(const GaiaKeyEvent(VK_RETURN, up: false))) {
            backend.items = ['SQL'];
          } else if (last.contains(const GaiaKeyEvent(0x56, up: false))) {
            backend.matches = [_field(text: backend.clipboard.last)];
          } else if (last.first is GaiaMouseEvent &&
              backend.cursor.last == (20, 20) &&
              ++boxClicks == 2) {
            backend.editableFocus = true;
          }
        };
        final result = await go('os_pick', {
          'name': 'Type to Add Skills',
          'option': 'SQL',
        });
        expect(result['stopped'], isNull);
        expect(boxClicks, 2);
        expect(backend.clipboard, ['SQL']);
      });

      test('a Workday dropdown renamed for its choice is read back where it '
          "was picked, not by its old name, which is the next question's "
          '(BUG-500)', () async {
        GaiaControlMatch dropdown(int top) =>
            _field(type: 'Button', top: top, text: 'Select One Required');
        backend.matches = [dropdown(10), dropdown(50)];
        backend.items = ['Select One', 'Yes', 'No'];
        backend.named['Yes'] = [option()];
        var picks = 0;
        backend.onSend = () {
          if (backend.cursor.last == (20, 110)) {
            picks++;
            // Only the next question's still goes by the old name.
            backend
              ..matches = [dropdown(50)]
              ..pointed = (
                type: 'Button',
                name: 'Yes Required',
                value: null,
                sensitive: false,
                left: 10,
                top: 10,
                width: 20,
                height: 20,
                url: null,
              );
          }
        };
        final result = await go('os_pick', {
          'name': 'Select One Required',
          'option': 'Yes',
          'x': 20,
          'y': 20,
        });
        expect(result['stopped'], isNull);
        expect(picks, 1);
      });

      test(
        "a Workday dropdown is read back as itself, not the question's group "
        'around it, named as the question with its star',
        () async {
          const question = 'Do you intend to enroll in a postgraduate degree?';
          const group = (
            type: 'Group',
            sensitive: false,
            left: 0,
            top: 0,
            right: 700,
            bottom: 60,
            offscreen: false,
            exact: true,
            focused: false,
            text: '$question*',
            label: null,
            name: '$question*',
            picks: false,
            browserUi: false,
            expanded: false,
          );
          GaiaControlMatch dropdown(String text) => _field(
            type: 'Button',
            exact: false,
            text: text,
            label: question,
            name: text,
          );
          backend.matches = [group, dropdown('Select One Required')];
          backend.items = ['Select One', 'Yes', 'No'];
          backend.named['No'] = [option()];
          backend.onSend = () {
            if (backend.cursor.last == (20, 110)) {
              backend.matches = [group, dropdown('No Required')];
            }
          };
          final result = await go('os_pick', {
            'name': question,
            'option': 'No',
          });
          expect(result['stopped'], isNull);
        },
      );

      test("a spinner, as Workday's date Month, isn't picked from: it takes "
          'its number typed (BUG-509)', () async {
        backend.matches = [_field(type: 'Spinner', text: '')];
        final result = await go('os_pick', {
          'name': 'Month',
          'option': 'September',
        });
        expect(result['stopped'], contains('spinner'));
        expect(backend.calls, isEmpty);
      });

      test(
        'a pick that fails closes the list it opened with Esc (BUG-507)',
        () async {
          backend.matches = [_field(type: 'Button', text: 'Select One')];
          backend.items = ['Select One', '1. Woman', '2. Man'];
          final result = await go('os_pick', {
            'name': 'Gender',
            'option': 'Male',
          });
          expect(result['stopped'], contains('No option'));
          expect(pressed(VK_ESCAPE), isTrue);
        },
      );

      test("a multiselect's choice shown in its pill list, read back as the "
          'list "items selected", counts as picked (BUG-513)', () async {
        backend.matches = [
          _field(type: 'Button', text: 'How Did You Hear About Us?'),
        ];
        backend.items = ['Referral', 'Job Board'];
        backend.named['Job Board'] = [option()];
        var picks = 0;
        backend.onSend = () {
          if (backend.cursor.last == (20, 110)) {
            picks++;
            backend
              ..matches = []
              ..pointed = (
                type: 'List',
                name: 'items selected',
                value: null,
                sensitive: false,
                left: 10,
                top: 10,
                width: 20,
                height: 20,
                url: null,
              );
          }
        };
        final result = await go('os_pick', {
          'name': 'How Did You Hear About Us?',
          'option': 'Job Board',
          'x': 20,
          'y': 20,
        });
        expect(result['stopped'], isNull);
        expect(picks, 1);
      });

      test('a list whose scroller UI Automation can\'t reach gets the wheel '
          'over its last option, and shows the rest (BUG-506)', () async {
        backend.matches = [_field(type: 'Button', text: 'Select One')];
        backend.items = ['Alberta', 'Nova Scotia'];
        backend.named['Nova Scotia'] = [_field(type: 'ListItem', top: 60)];
        backend.named['Ontario'] = [option()];
        backend.onScrollList = () => false;
        var wheels = 0;
        backend.onSend = () {
          final first = backend.calls.last.first;
          if (first is GaiaMouseEvent && first.flags == MOUSEEVENTF_WHEEL) {
            wheels++;
            backend.items = ['Nova Scotia', 'Ontario'];
          } else if (backend.cursor.last == (20, 110)) {
            backend.matches = [_field(type: 'Button', text: 'Ontario')];
          }
        };
        final result = await go('os_pick', {
          'name': 'Province or Territory',
          'option': 'Ontario',
        });
        expect(result['stopped'], isNull);
        expect(wheels, 1);
      });

      test('on a page, an option cut off by its list\'s edge is scrolled into '
          'the list before the click (BUG-506)', () async {
        backend.window = (
          hwnd: 7,
          pid: 70,
          exe: 'chrome',
          app: 'Chrome',
          title: 'Workday',
          console: false,
        );
        backend.matches = [_field(type: 'Button', text: 'Select One')];
        backend.items = ['Nova Scotia', 'Ontario'];
        backend.named['Ontario'] = [option()];
        backend.directAnswer = (ran: GaiaDirectRan.scroll, miss: null);
        backend.onDirect = () => backend.pointed = null;
        var opened = false;
        backend.onSend = () {
          // The Esc that closes the list, set open here before the click.
          if (backend.calls.last.first is! GaiaMouseEvent) return;
          if (backend.cursor.last == (20, 110)) {
            backend.matches = [_field(type: 'Button', text: 'Ontario')];
          } else if (!opened) {
            opened = true;
            // Where the click on Ontario would aim is the list's border.
            backend.pointed = (
              type: 'List',
              name: 'Province',
              value: null,
              sensitive: false,
              left: 0,
              top: 0,
              width: 300,
              height: 105,
              url: null,
            );
          }
        };
        final result = await go('os_pick', {
          'name': 'Province or Territory',
          'option': 'Ontario',
        });
        expect(result['stopped'], isNull);
        expect(
          backend.directs.where((d) => d.$1 == GaiaDirectKind.reveal),
          hasLength(1),
        );
      });

      test('a list already open, which the click closes, is clicked open '
          'again (BUG-487)', () async {
        backend.matches = [_field(type: 'Button', text: 'Select One')];
        backend.named['Computer Engineering'] = [option()];
        var clicks = 0;
        backend.onSend = () {
          if (backend.cursor.last == (20, 110)) {
            backend.matches = [
              _field(type: 'Button', text: 'Computer Engineering'),
            ];
          } else if (++clicks == 2) {
            backend.items = ['Computer Engineering'];
          }
        };
        final result = await go('os_pick', {
          'name': 'Field of Study',
          'option': 'Computer Engineering',
        });
        expect(result['stopped'], isNull);
        expect(clicks, 2);
      });

      test("another field's chip isn't an option: a list that didn't open "
          'with one showing is still clicked open again (BUG-520)', () async {
        backend.matches = [
          _field(type: 'Button', text: 'Degree Select One Required'),
        ];
        backend.items = [
          'University of Waterloo, press delete to clear value.',
        ];
        backend.named['Bachelor'] = [option()];
        var clicks = 0;
        backend.onSend = () {
          if (backend.cursor.last == (20, 110)) {
            backend.matches = [_field(type: 'Button', text: 'Bachelor')];
          } else if (++clicks == 2) {
            backend.items = ['Bachelor', 'Master'];
          }
        };
        final result = await go('os_pick', {
          'name': 'Degree Select One Required',
          'option': 'Bachelor',
        });
        expect(result['stopped'], isNull);
        expect(clicks, 2);
      });

      test('the reopen of a list already open leaves the retry its own '
          'round (BUG-487)', () async {
        backend.matches = [_field(type: 'Button', text: 'Select One')];
        backend.named['Computer Engineering'] = [option()];
        var clicks = 0;
        var picks = 0;
        backend.onSend = () {
          // The Esc that closes the list after (BUG-507) isn't a pick.
          if (backend.calls.last.first is! GaiaMouseEvent) return;
          if (backend.cursor.last == (20, 110)) {
            picks++;
          } else if (++clicks == 2) {
            backend.items = ['Computer Engineering'];
          }
        };
        final result = await go('os_pick', {
          'name': 'Field of Study',
          'option': 'Computer Engineering',
        });
        expect(result['stopped'], contains('twice'));
        expect(picks, 2);
      });

      test('a select whose list the agent left open has it closed before the '
          'click that opens it (BUG-559)', () async {
        backend.matches = [
          _field(type: 'ComboBox', text: 'Select One', expanded: true),
        ];
        backend.items = ['Select One', 'Yes', 'No'];
        backend.named['Yes'] = [option()];
        backend.onSend = () {
          if (backend.cursor.isNotEmpty && backend.cursor.last == (20, 110)) {
            backend.matches = [_field(type: 'ComboBox', text: 'Yes')];
          }
        };
        final result = await go('os_pick', {
          'name': 'Authorized to work?',
          'option': 'Yes',
        });
        expect(result['stopped'], isNull);
        expect(
          backend.calls.first,
          contains(const GaiaKeyEvent(VK_ESCAPE, up: false)),
        );
        expect(backend.calls[1].first, isA<GaiaMouseEvent>());
      });

      test('a select still empty after its option was clicked has no choice '
          'shown elsewhere: no "picked" (BUG-559)', () async {
        backend.matches = [_field(type: 'ComboBox', text: 'Select One')];
        backend.items = ['Select One', 'Yes', 'No'];
        backend.named['Yes'] = [option()];
        backend.onSend = () {
          if (backend.cursor.isNotEmpty && backend.cursor.last == (20, 110)) {
            backend.matches = [_field(type: 'ComboBox', text: '')];
          }
        };
        final result = await go('os_pick', {
          'name': 'Authorized to work?',
          'option': 'Yes',
        });
        expect(result['stopped'], contains('holds ""'));
        expect('$result', isNot(contains('outside the field')));
      });

      test('a combo box whose input stays empty, its choice a text over it, '
          "as Greenhouse's on Lucid's page, took it (BUG-569)", () async {
        backend.matches = [_field(type: 'ComboBox', text: '')];
        backend.items = [
          'Wilfrid Laurier University',
          'University of Waterloo',
        ];
        backend.named['University of Waterloo'] = [option()];
        backend.onSend = () {
          if (backend.cursor.isNotEmpty && backend.cursor.last == (20, 110)) {
            backend.named['University of Waterloo/Text'] = [
              _field(type: 'Text'),
            ];
          }
        };
        final result = await go('os_pick', {
          'name': 'School',
          'option': 'University of Waterloo',
        });
        expect(result['stopped'], isNull);
        expect(backend.cursor.where((at) => at == (20, 110)), hasLength(1));
      });

      test('a combo box the page scrolled as its list opened, as Greenhouse\'s '
          'on SpaceX\'s page, is read where it is now, not where the next '
          'field took its place, and not picked again (BUG-588)', () async {
        backend.matches = [_field(type: 'ComboBox', text: '')];
        backend.items = ['Other/Not Applicable', '3.7 out of 4.0'];
        backend.named['Other/Not Applicable'] = [option()];
        backend.onSend = () {
          if (backend.cursor.isNotEmpty && backend.cursor.last == (20, 110)) {
            backend
              ..matches = [_field(type: 'ComboBox', text: '', top: 300)]
              ..named['Other/Not Applicable/Text'] = [
                _field(type: 'Text', top: 300),
              ];
          }
        };
        final result = await go('os_pick', {
          'name': 'GPA (Graduate)',
          'option': 'Other/Not Applicable',
        });
        expect(result['stopped'], isNull);
        expect(backend.cursor.where((at) => at == (20, 20)), hasLength(1));
      });

      test('a combo box the page scrolled as its list opened, typed into with '
          "nothing matching, as Greenhouse's GPA (Graduate) on SpaceX's page, "
          'has the text taken out again where it is now, and its list said '
          '(BUG-592)', () async {
        backend.matches = [_field(type: 'ComboBox', text: '')];
        backend.items = [];
        var typed = '';
        backend.onSend = () {
          final last = backend.calls.last;
          if (last.contains(const GaiaKeyEvent(0x56, up: false))) {
            typed = backend.clipboard.last;
          }
          final backs = last
              .where((e) => e == const GaiaKeyEvent(VK_BACK, up: false))
              .length;
          if (backs > 0) typed = typed.substring(0, typed.length - backs);
          // Scrolled up as its list opened: its label above it, by its name.
          backend.matches = [
            _field(type: 'Text', text: 'GPA (Graduate)', top: 250),
            _field(type: 'ComboBox', text: typed, top: 300),
          ];
          backend.items = typed.isEmpty
              ? ['Other/Not Applicable', '3.7 out of 4.0']
              : [];
        };
        final result = await go('os_pick', {
          'name': 'GPA (Graduate)',
          'option': 'Not applicable/Do not recall',
        });
        expect(result['stopped'], contains('taken out again'));
        expect(result['stopped'], contains('"Other/Not Applicable"'));
        expect(typed, isEmpty);
      });

      test("another field's list left open on a page, as Workday's, is closed "
          'before the click that opens this one: its options and the catcher '
          'over the page would be taken for this one (BUG-576)', () async {
        backend
          ..window = (
            hwnd: 7,
            pid: 71,
            exe: 'chrome',
            app: 'Chrome',
            title: 'Page',
            console: false,
          )
          ..url = 'https://jobs.example/apply'
          ..editableFocus = false
          ..matches = [_field(type: 'Button', text: 'Select One')]
          // The question above's list, still open.
          ..items = ['Select One', 'Yes', 'No']
          ..named['Yes'] = [_field(type: 'ListItem', top: 60)];
        backend.onSend = () {
          final last = backend.calls.last;
          if (last.contains(const GaiaKeyEvent(VK_ESCAPE, up: false))) {
            backend
              ..items = []
              ..named['Yes'] = [];
          } else if (backend.cursor.last == (20, 20)) {
            // This one's list opens, beside any still open.
            backend
              ..items = ['Select One', 'Yes', 'No']
              ..named['Yes'] = [...?backend.named['Yes'], option()];
          } else if (backend.cursor.last == (20, 110)) {
            backend.matches = [_field(type: 'Button', text: 'Yes')];
          }
        };
        final result = await go('os_pick', {
          'name': 'Will you require sponsorship?',
          'option': 'Yes',
        });
        expect(result['stopped'], isNull);
        expect(pressed(VK_ESCAPE), isTrue);
        expect(backend.cursor.last, (20, 110));
      });

      test(
        'a field moved down from under the click, as Workday\'s next '
        'question when the answer before adds a follow-up, has the list '
        'the click opened closed, and is clicked where it is now (BUG-580)',
        () async {
          backend
            ..window = (
              hwnd: 7,
              pid: 71,
              exe: 'chrome',
              app: 'Chrome',
              title: 'Page',
              console: false,
            )
            ..url = 'https://jobs.example/apply'
            ..editableFocus = false
            ..matches = [_field(type: 'Button', text: 'Select One')]
            ..items = [];
          backend.onSend = () {
            final last = backend.calls.last;
            if (last.contains(const GaiaKeyEvent(VK_ESCAPE, up: false))) {
              backend.items = [];
            } else if (backend.cursor.last == (20, 20)) {
              // The visa type's list, where the field was.
              backend
                ..matches = [
                  _field(type: 'Button', text: 'Select One', top: 50),
                ]
                ..items = ['Select One', 'J-1', 'J-2'];
            } else if (backend.cursor.last == (20, 60)) {
              backend
                ..items = ['Select One', 'Yes', 'No']
                ..named['No'] = [option()];
            } else if (backend.cursor.last == (20, 110)) {
              backend.matches = [_field(type: 'Button', text: 'No', top: 50)];
            }
          };
          final result = await go('os_pick', {
            'name': 'Do you intend to enroll in a postgraduate degree?',
            'option': 'No',
          });
          expect(result['stopped'], isNull);
          expect(pressed(VK_ESCAPE), isTrue);
          expect(backend.cursor, contains((20, 60)));
        },
      );

      test('a field the tree still gives where another now is, as the visa '
          'type Workday adds above the next question, is looked for again '
          'until it moves on (BUG-580, live)', () async {
        backend
          ..window = (
            hwnd: 7,
            pid: 71,
            exe: 'chrome',
            app: 'Chrome',
            title: 'Page',
            console: false,
          )
          ..url = 'https://jobs.example/apply'
          ..editableFocus = false
          ..matches = [_field(type: 'Button', text: 'Select One', top: 200)]
          ..items = []
          // The new question's button, drawn where the tree has this one.
          ..pointedAt = (at) => at == (x: 20, y: 210)
              ? (
                  type: 'Button',
                  name: 'Select One Required',
                  value: '',
                  sensitive: false,
                  left: 10,
                  top: 205,
                  width: 20,
                  height: 20,
                  url: null,
                )
              : null;
        // The tree catches up a moment later.
        Timer(const Duration(milliseconds: 300), () {
          backend.matches = [
            _field(type: 'Button', text: 'Select One', top: 300),
          ];
        });
        backend.onSend = () {
          if (backend.cursor.last == (20, 310)) {
            backend
              ..items = ['Select One', 'Yes', 'No']
              ..named['No'] = [option()];
          } else if (backend.cursor.last == (20, 110)) {
            backend.matches = [_field(type: 'Button', text: 'No', top: 300)];
          }
        };
        final result = await go('os_pick', {
          'name': 'Do you intend to enroll in a postgraduate degree?',
          'option': 'No',
        });
        expect(result['stopped'], isNull);
        expect(backend.cursor, isNot(contains((20, 210))));
      });

      test("a list still open from the call before, its catcher over the page "
          "given as the form's Group, is closed before the pick, not taken "
          'for a bar over the field (BUG-581)', () async {
        backend
          ..window = (
            hwnd: 7,
            pid: 71,
            exe: 'chrome',
            app: 'Chrome',
            title: 'Page',
            console: false,
          )
          ..url = 'https://jobs.example/apply'
          ..editableFocus = false
          ..matches = [_field(type: 'Button', text: 'Select One')]
          ..items = ['Select One', 'Yes', 'No']
          ..pointed = (
            type: 'Group',
            name: 'Application Questions',
            value: '',
            sensitive: false,
            left: 0,
            top: -500,
            width: 800,
            height: 3000,
            url: null,
          );
        backend.onSend = () {
          final last = backend.calls.last;
          if (last.contains(const GaiaKeyEvent(VK_ESCAPE, up: false))) {
            backend
              ..items = []
              ..pointed = null;
          } else if (backend.cursor.last == (20, 20)) {
            backend
              ..items = ['Select One', 'Yes', 'No']
              ..named['Yes'] = [option()];
          } else if (backend.cursor.last == (20, 110)) {
            backend.matches = [_field(type: 'Button', text: 'Yes')];
          }
        };
        final result = await go('os_pick', {
          'name': 'Government Responsibilities',
          'option': 'Yes',
        });
        expect(result['stopped'], isNull);
        expect(pressed(VK_ESCAPE), isTrue);
      });

      test("a list still open, with the field in the window's bottom band, "
          'where the hit test gives the field itself, is closed before the '
          'field is scrolled clear (BUG-581, live)', () async {
        backend
          ..window = (
            hwnd: 7,
            pid: 71,
            exe: 'chrome',
            app: 'Chrome',
            title: 'Page',
            console: false,
          )
          ..url = 'https://jobs.example/apply'
          ..editableFocus = false
          ..matches = [_field(type: 'Button', text: 'Select One', top: 520)]
          ..items = ['Select One', 'Yes', 'No']
          ..directAnswer = (ran: GaiaDirectRan.scroll, miss: null);
        bool? closedFirst;
        backend.onDirect = () {
          if (backend.directs.last.$1 == GaiaDirectKind.clear) {
            closedFirst ??= pressed(VK_ESCAPE);
            backend.matches = [
              _field(type: 'Button', text: 'Select One', top: 200),
            ];
          }
        };
        backend.onSend = () {
          final last = backend.calls.last;
          if (last.contains(const GaiaKeyEvent(VK_ESCAPE, up: false))) {
            backend.items = [];
          } else if (backend.cursor.last == (20, 210)) {
            backend
              ..items = ['Select One', 'Yes', 'No']
              ..named['Yes'] = [option()];
          } else if (backend.cursor.last == (20, 110)) {
            backend.matches = [_field(type: 'Button', text: 'Yes', top: 200)];
          }
        };
        final result = await go('os_pick', {
          'name': 'I attest/confirm?',
          'option': 'Yes',
        });
        expect(result['stopped'], isNull);
        expect(closedFirst, isTrue);
      });

      test("a plain text box, as Workday's \"School or University\" on "
          "Salesforce's form, that shows no list and holds the option as "
          'typed, took it (BUG-575)', () async {
        backend.matches = [_field(text: '')];
        backend.items = [];
        backend.onSend = () {
          if (backend.calls.last.contains(
            const GaiaKeyEvent(0x56, up: false),
          )) {
            backend.matches = [_field(text: backend.clipboard.last)];
          }
        };
        var result = await go('os_pick', {
          'name': 'School or University',
          'option': 'University of Waterloo',
        });
        expect(result['stopped'], isNull);
        expect('${result['how']}', contains('showed no list'));

        // A search box, as Workday's "Search" one for a school, still stops.
        backend.matches = [_field(text: '', picks: true)];
        await fixes.plan('chat', 'card2', 'os_pick', {
          'name': 'Field of Study',
          'option': 'Computer Science',
        });
        result = await fixes.run('card2', once: true, check: () async {});
        expect(result['stopped'], contains('No option'));
      });

      test('a combo box typed into gets no Enter when no option shows: '
          "React-Select leaves it to the form, which sends it, as Greenhouse's "
          "on Lucid's page did (BUG-577)", () async {
        backend.matches = [_field(type: 'ComboBox', text: '')];
        backend.items = [];
        final result = await go('os_pick', {
          'name': 'How would you describe your sexual orientation?',
          'option': 'Prefer not to say',
        });
        expect(result['stopped'], contains('No option'));
        expect(pressed(VK_RETURN), isFalse);
      });

      test("a click that opens a page's list says all its options, those out "
          "of its view too, as Workday's Toronto below its US cities "
          '(BUG-579)', () async {
        backend
          ..window = (
            hwnd: 7,
            pid: 71,
            exe: 'chrome',
            app: 'Chrome',
            title: 'Page',
            console: false,
          )
          ..url = 'https://jobs.example/apply'
          ..matches = [_field(type: 'Button', text: 'Select One')]
          ..items = [];
        backend.onSend = () {
          backend
            ..matches = [
              _field(type: 'Button', text: 'Select One', expanded: true),
            ]
            ..items = ['Atlanta, Georgia', 'Austin, Texas']
            ..allItems = [
              'Atlanta, Georgia',
              'Austin, Texas',
              'Toronto, Canada',
              'Vancouver, Canada',
            ];
        };
        var result = await go('os_click', {
          'name': 'Preferred Location 1:',
          'x': 20,
          'y': 20,
        });
        expect(result['stopped'], isNull);
        expect('${result['how']}', contains('4 options'));
        expect('${result['how']}', contains('"Vancouver, Canada"'));

        // A click that opens no list says nothing of one, though a list shows
        // on the page, as the next page's after Save and Continue.
        backend
          ..onSend = null
          ..matches = [_field(type: 'Button', text: 'Save and Continue')];
        await fixes.plan('chat', 'card2', 'os_click', {
          'name': 'Save and Continue',
          'x': 20,
          'y': 20,
        });
        result = await fixes.run('card2', once: true, check: () async {});
        expect('${result['how']}', isNot(contains('option')));
      });

      test("an option said with its state, as Workday's \"Computer Science not "
          'checked", is named without it in the note', () async {
        backend.matches = [_field(text: '', picks: true)];
        backend.items = ['Computer Science not checked'];
        backend.named['Computer Science not checked'] = [option()];
        backend.onSend = () {
          if (backend.cursor.isNotEmpty && backend.cursor.last == (20, 110)) {
            backend.matches = [];
          }
        };
        final result = await go('os_pick', {
          'name': 'Field of Study',
          'option': 'Computer Science',
        });
        expect(result['stopped'], isNull);
        expect('${result['how']}', contains('picked "Computer Science" for'));
        expect('${result['how']}', isNot(contains('not checked')));
      });

      test('a combo box typed into that matches nothing, as Greenhouse\'s '
          'Degree on Lucid\'s page, has the text taken out again, and its whole '
          'list said (BUG-578)', () async {
        backend.matches = [_field(type: 'ComboBox', text: '')];
        backend.items = [];
        var typed = '';
        backend.onSend = () {
          final last = backend.calls.last;
          if (last.contains(const GaiaKeyEvent(0x56, up: false))) {
            typed = backend.clipboard.last;
          }
          final backs = last
              .where((e) => e == const GaiaKeyEvent(VK_BACK, up: false))
              .length;
          if (backs > 0) typed = typed.substring(0, typed.length - backs);
          backend.matches = [_field(type: 'ComboBox', text: typed)];
          // With nothing typed, the whole list shows.
          backend.items = typed.isEmpty
              ? ['BA', 'BS', "Bachelor's Degree"]
              : [];
        };
        final result = await go('os_pick', {
          'name': 'Degree',
          'option': 'Bachelor of Computer Science',
        });
        expect(result['stopped'], contains('taken out again'));
        expect(result['stopped'], contains('"Bachelor\'s Degree"'));
        expect(typed, isEmpty);
      });

      test('a combo box typed into whose list then shows only options with '
          'the text inside, as "No" in "another employer" on SpaceX\'s '
          'Employment History, has the text taken out again, and its whole '
          'list said (BUG-593)', () async {
        const other =
            'I am currently working or have worked at a SpaceX facility for '
            'another employer';
        backend.matches = [_field(type: 'ComboBox', text: '')];
        backend.items = [];
        var typed = '';
        backend.onSend = () {
          final last = backend.calls.last;
          if (last.contains(const GaiaKeyEvent(0x56, up: false))) {
            typed = backend.clipboard.last;
          }
          final backs = last
              .where((e) => e == const GaiaKeyEvent(VK_BACK, up: false))
              .length;
          if (backs > 0) typed = typed.substring(0, typed.length - backs);
          backend.matches = [_field(type: 'ComboBox', text: typed)];
          backend.items = typed.isEmpty
              ? [other, 'I have never worked at a SpaceX facility']
              : [other];
        };
        final result = await go('os_pick', {
          'name': 'SpaceX Employment History',
          'option': 'No',
        });
        expect(result['stopped'], contains('taken out again'));
        expect(result['stopped'], contains('"I have never worked'));
        expect(typed, isEmpty);
      });

      test('a typed pick that several options have inside, as "Asian" in '
          'East, South and Southeast Asian, picks none of them, says so, and '
          'takes the text out (BUG-598)', () async {
        const races = ['East Asian', 'South Asian', 'Southeast Asian', 'White'];
        backend.matches = [_field(type: 'ComboBox', text: '')];
        backend.items = [];
        var typed = '';
        backend.onSend = () {
          final last = backend.calls.last;
          if (last.contains(const GaiaKeyEvent(0x56, up: false))) {
            typed = backend.clipboard.last;
          }
          final backs = last
              .where((e) => e == const GaiaKeyEvent(VK_BACK, up: false))
              .length;
          if (backs > 0) typed = typed.substring(0, typed.length - backs);
          backend.matches = [_field(type: 'ComboBox', text: typed)];
          backend.items = typed.isEmpty
              ? races
              : [
                  for (final race in races)
                    if (race.contains(typed)) race,
                ];
        };
        final started = DateTime.now();
        final result = await go('os_pick', {
          'name': 'What is your race or ethnicity?',
          'option': 'Asian',
        });
        expect(
          result['stopped'],
          contains('Several options have "Asian" in them, so none was picked'),
        );
        expect(result['stopped'], contains('"Southeast Asian"'));
        expect(result['how'], isNull);
        expect(typed, isEmpty);
        // Not the wait for an option that might still show.
        expect(DateTime.now().difference(started).inSeconds, lessThan(5));
      });

      test('a multi-select whose choice shows as a chip before its input, as '
          "Greenhouse's on Lucid's page, took it (BUG-573)", () async {
        GaiaControlMatch chip(int left, int right) => (
          type: 'Text',
          sensitive: false,
          left: left,
          top: 10,
          right: right,
          bottom: 30,
          offscreen: false,
          exact: true,
          focused: false,
          text: null,
          label: null,
          name: null,
          picks: false,
          browserUi: false,
          expanded: false,
        );
        backend.matches = [_field(type: 'ComboBox', text: '')];
        backend.items = ['Man', 'Woman'];
        backend.named['Man'] = [option()];
        backend.onSend = () {
          if (backend.cursor.isNotEmpty && backend.cursor.last == (20, 110)) {
            // Then the list no longer has it.
            backend.items = ['Woman'];
            // Where the input was, which moves on past it.
            backend.named['Man/Text'] = [chip(25, 70)];
          }
        };
        var result = await go('os_pick', {
          'name':
              'How would you describe your gender identity? (mark all '
              'that apply)',
          'option': 'Man',
        });
        expect(result['stopped'], isNull);
        expect(backend.cursor.where((at) => at == (20, 110)), hasLength(1));

        // A phone's country box shows only the option's dial code after it.
        backend.cursor.clear();
        backend.items = ['Canada +1', 'United States +1'];
        backend.named['Canada +1'] = [option()];
        backend.onSend = () {
          if (backend.cursor.isNotEmpty && backend.cursor.last == (20, 110)) {
            backend.named['+/Text'] = [chip(40, 50)];
            backend.named['1/Text'] = [chip(50, 60)];
          }
        };
        await fixes.plan('chat', 'card2', 'os_pick', {
          'name': 'Country',
          'option': 'Canada',
        });
        result = await fixes.run('card2', once: true, check: () async {});
        expect(result['stopped'], isNull);
        expect(backend.cursor.where((at) => at == (20, 110)), hasLength(1));
      });

      test("an option in the app's own list window, as a browser's for a "
          'native select, is selected directly, with no Esc', () async {
        backend.matches = [_field(type: 'ComboBox', text: 'Select One')];
        backend.items = ['Select One', 'Yes', 'No'];
        backend.named['Yes'] = [option()];
        // The click opens the list, a window of the app's over the page.
        backend.onSend = () => backend.rootUnder = 99;
        backend.directAnswer = (ran: GaiaDirectRan.select, miss: null);
        backend.onDirect = () {
          backend
            ..matches = [_field(type: 'ComboBox', text: 'Yes')]
            ..rootUnder = _target.hwnd;
        };
        final result = await go('os_pick', {
          'name': 'Authorized to work?',
          'option': 'Yes',
        });
        expect(result['stopped'], isNull);
        expect(backend.directs.map((d) => (d.$1, d.$2)), [
          (GaiaDirectKind.click, 'Yes'),
        ]);
        expect(pressed(VK_ESCAPE), isFalse);
        expect(pressed(VK_RETURN), isFalse);
      });

      test('a native select whose list stays open after the option is '
          'selected directly gets Esc, which keeps it, not Enter, which takes '
          'the option still highlighted (BUG-525, BUG-537)', () async {
        backend.matches = [_field(type: 'ComboBox', text: 'Select One')];
        backend.items = ['Select One', 'Yes', 'No'];
        backend.named['No'] = [option()];
        backend.onSend = () {
          if (backend.sent.contains(const GaiaKeyEvent(VK_ESCAPE, up: false))) {
            backend
              ..rootUnder = _target.hwnd
              ..matches = [_field(type: 'ComboBox', text: 'No')];
          } else {
            backend.rootUnder = 99;
          }
        };
        backend.directAnswer = (ran: GaiaDirectRan.select, miss: null);
        final result = await go('os_pick', {
          'name': 'Are you pursuing post-graduate education?*',
          'option': 'No',
        });
        expect(result['stopped'], isNull);
        expect(pressed(VK_ESCAPE), isTrue);
        expect(pressed(VK_RETURN), isFalse);
        expect(backend.rootUnder, _target.hwnd);
      });

      test("os_click on an option in Chrome's list for a native select, a "
          'window of its own, selects it directly and closes the list with '
          'Esc; under the autofill list it still stops (BUG-554)', () async {
        backend
          ..window = (
            hwnd: 7,
            pid: 71,
            exe: 'chrome',
            app: 'Chrome',
            title: 'Page',
            console: false,
          )
          ..url = 'https://jobs.example/apply'
          ..named['Spring and Summer'] = [option()]
          // The select's list, open over the page.
          ..rootUnder = 99
          ..directAnswer = (ran: GaiaDirectRan.select, miss: null);
        backend.onSend = () {
          if (pressed(VK_ESCAPE)) backend.rootUnder = 7;
        };
        var result = await go('os_click', {
          'name': 'Spring and Summer',
          'type': 'ListItem',
        });
        expect(result['stopped'], isNull);
        expect(backend.directs.map((d) => (d.$1, d.$2)), [
          (GaiaDirectKind.click, 'Spring and Summer'),
        ]);
        expect(pressed(VK_ESCAPE), isTrue);
        expect(backend.cursor, isEmpty);

        backend
          ..rootUnder = 99
          ..browserList = true;
        await fixes.plan('chat', 'card2', 'os_click', {
          'name': 'Spring and Summer',
          'type': 'ListItem',
        });
        result = await fixes.run('card2', once: true, check: () async {});
        expect(result['stopped'], contains('Another window is covering'));
      });

      group('an option hidden below where Chrome\'s list is scrolled to, its '
          'point on the page under the list (BUG-554)', () {
        GaiaPointedControl label(String name) => (
          type: 'Text',
          name: name,
          value: null,
          sensitive: false,
          left: 10,
          top: 102,
          width: 18,
          height: 14,
          url: null,
        );

        setUp(() {
          backend
            ..window = (
              hwnd: 7,
              pid: 71,
              exe: 'chrome',
              app: 'Chrome',
              title: 'Page',
              console: false,
            )
            ..url = 'https://careers.example/candidate'
            ..named['Software & IT Services'] = [option()]
            // As on iCIMS: the upload field's label under the list, which a
            // click would open the file dialog with, at the option's point.
            ..pointedAt = ((at) => at == (x: 20, y: 110)
                ? label('Portfolio (if applicable)')
                : null)
            ..directAnswer = (ran: GaiaDirectRan.select, miss: null);
        });

        test(
          'os_click selects it directly, with no click on the page',
          () async {
            final result = await go('os_click', {
              'name': 'Software & IT Services',
              'type': 'ListItem',
            });
            expect(result['stopped'], isNull);
            expect(backend.directs.map((d) => (d.$1, d.$2)), [
              (GaiaDirectKind.click, 'Software & IT Services'),
            ]);
            expect(backend.cursor, isEmpty);
            expect(pressed(VK_ESCAPE), isTrue);
          },
        );

        test(
          "os_pick selects it directly, with no click on the page",
          () async {
            backend
              ..matches = [_field(type: 'ComboBox', text: '')]
              ..items = ['Agriculture', 'Software & IT Services'];
            backend.onDirect = () => backend.matches = [
              _field(type: 'ComboBox', text: 'Software & IT Services'),
            ];
            final result = await go('os_pick', {
              'name': 'Current Industry',
              'option': 'Software & IT Services',
            });
            expect(result['stopped'], isNull);
            expect(backend.directs.map((d) => (d.$1, d.$2)), [
              (GaiaDirectKind.click, 'Software & IT Services'),
            ]);
            // Only the click on the select, which opens its list.
            expect(backend.cursor, [(20, 20)]);
          },
        );

        test("an option's own text there is no sign of it hidden: clicked, as "
            "Workday's are (BUG-533)", () async {
          backend
            ..named['Python (Programming Language) not checked'] = [option()]
            ..pointedAt = (at) => at == (x: 20, y: 110)
                ? label('Python (Programming Language)')
                : null;
          final result = await go('os_click', {
            'name': 'Python (Programming Language) not checked',
            'type': 'ListItem',
          });
          expect(result['stopped'], isNull);
          expect(backend.directs, isEmpty);
          expect(backend.cursor, [(20, 110)]);
        });

        test("a frame's Document there, as Greenhouse's embedded in Lucid's "
            'page, is no sign of it hidden: clicked (BUG-569)', () async {
          backend
            ..named['University of Waterloo'] = [option()]
            ..pointedAt = (at) => at == (x: 20, y: 110)
                ? (
                    type: 'Document',
                    name: 'Job Application for Salesforce Engineer Intern',
                    value: 'https://job-boards.greenhouse.io/embed/job_app',
                    sensitive: false,
                    left: 0,
                    top: 0,
                    width: 1000,
                    height: 1000,
                    url: null,
                  )
                : null;
          final result = await go('os_click', {
            'name': 'University of Waterloo',
            'type': 'ListItem',
          });
          expect(result['stopped'], isNull);
          expect(backend.directs, isEmpty);
          expect(backend.cursor, [(20, 110)]);
        });
      });

      test('an option under the taskbar, auto-hidden but shown, is scrolled up '
          'clear of it and clicked, not stopped at as another window '
          '(BUG-555)', () async {
        backend
          ..window = (
            hwnd: 7,
            pid: 71,
            exe: 'chrome',
            app: 'Chrome',
            title: 'Page',
            console: false,
          )
          ..url = 'https://jobs.example/apply'
          ..classes[50] = 'Shell_TrayWnd'
          ..rootAtPoint = ((x, y) => y >= 100 ? 50 : 7)
          ..editableFocus = false
          ..matches = [_field(type: 'Button', text: 'Select One')]
          ..items = ['Select One', 'Male']
          ..named['Male'] = [option()]
          ..directAnswer = (ran: GaiaDirectRan.scroll, miss: null);
        backend.onDirect = () {
          if (backend.directs.last.$1 == GaiaDirectKind.clear) {
            backend.named['Male'] = [_field(type: 'ListItem', top: 60)];
          }
        };
        backend.onSend = () {
          // The Esc that closes the list, set open here before the click.
          if (backend.calls.last.first is! GaiaMouseEvent) return;
          if (backend.cursor.last == (20, 70)) {
            backend.matches = [_field(type: 'Button', text: 'Male')];
          }
        };
        final result = await go('os_pick', {
          'name': 'Gender Select One Required',
          'option': 'Male',
        });
        expect(result['stopped'], isNull);
        expect(backend.directs.map((d) => (d.$1, d.$2)), [
          (GaiaDirectKind.clear, 'Male'),
        ]);
        expect(backend.cursor.last, (20, 70));
      });

      test("a combo box that opens a search box of its own, as iCIMS's, gets "
          'the option typed there and isn\'t clicked again, which would close '
          'its list (BUG-556)', () async {
        backend
          ..matches = [_field(type: 'ComboBox', text: '— Make a Selection —')]
          ..named['Bachelor&#039;s Degree'] = [option()];
        var fieldClicks = 0;
        backend.onSend = () {
          final last = backend.calls.last;
          if (last.contains(const GaiaKeyEvent(0x56, up: false))) {
            // The search box took it; the combo box shows its choice still.
            backend.items = [
              '— Make a Selection —',
              'Bachelor&#039;s Degree',
              'Bachelor of Science (BS)',
            ];
          } else if (last.first is GaiaMouseEvent) {
            if (backend.cursor.last == (20, 110)) {
              backend.matches = [
                _field(type: 'ComboBox', text: 'Bachelor&#039;s Degree'),
              ];
            } else if (++fieldClicks > 1) {
              // Clicked again, it closes its list, the focus on itself.
              backend
                ..items = []
                ..editableFocus = false;
            }
          }
        };
        final result = await go('os_pick', {
          'name': 'Degree',
          'option': 'Bachelor',
        });
        expect(result['stopped'], isNull);
        expect(fieldClicks, 1);
        expect(backend.clipboard, ['Bachelor']);
        expect(backend.cursor.last, (20, 110));
      });

      test('needs a name and a one-line option', () async {
        await expectLater(
          fixes.plan('chat', 'card', 'os_pick', {'option': 'X'}),
          refused("field's name"),
        );
        await expectLater(
          fixes.plan('chat', 'card', 'os_pick', {
            'name': 'A',
            'option': 'a\nb',
          }),
          refused('one line'),
        );
      });
    });

    group('os_upload (§15.6)', () {
      setUp(() {
        backend.named['File name:'] = [_field()];
        backend.named['Open'] = [_button()];
        backend.directAnswer = (ran: GaiaDirectRan.invoke, miss: null);
      });

      test(
        'sets the path, presses Open, and waits for the dialog to close',
        () async {
          backend.onDirect = () {
            if (backend.directs.length == 2) backend.closed.add(_target.hwnd);
          };
          final result = await go('os_upload', {'path': r'C:\cv.pdf'});
          expect(result['stopped'], isNull);
          expect(backend.directs.map((d) => (d.$1, d.$2)), [
            (GaiaDirectKind.type, 'File name:'),
            (GaiaDirectKind.click, 'Open'),
          ]);
          expect(backend.calls, isEmpty);
        },
      );

      test("presses the split button Open, not the boxes' drop-down "
          'buttons of that name', () async {
        backend.named['Open'] = [_button(left: 100), _button(left: 300)];
        backend.named['Open/SplitButton'] = [_button(left: 500)];
        backend.onDirect = () {
          if (backend.directs.length == 2) backend.closed.add(_target.hwnd);
        };
        final result = await go('os_upload', {'path': r'C:\cv.pdf'});
        expect(result['stopped'], isNull);
        expect(backend.directs.last.$3.x, 510);
      });

      test('types a path with forward slashes with backslashes', () async {
        backend.onDirect = () {
          if (backend.directs.length == 2) backend.closed.add(_target.hwnd);
        };
        final result = await go('os_upload', {'path': 'C:/files/cv.pdf'});
        expect(result['stopped'], isNull);
        expect(backend.typed.first, r'C:\files\cv.pdf');
      });

      test('a dialog still open stops with what it says', () async {
        backend.texts[_target.hwnd] = 'Text "File not found."';
        final result = await go('os_upload', {'path': r'C:\missing.pdf'});
        expect(result['stopped'], contains('still open'));
        expect(result['stopped'], contains('File not found.'));
      });

      test('with no file dialog in front, it says so', () async {
        backend.named['File name:'] = [];
        final result = await go('os_upload', {'path': r'C:\cv.pdf'});
        expect(result['stopped'], contains('no file dialog'));
      });
    });

    test('a named control out of view is scrolled into it, then acted on '
        '(§15.1)', () async {
      backend.matches = [_field(type: 'Button', offscreen: true, top: 900)];
      backend.directAnswer = (ran: GaiaDirectRan.invoke, miss: null);
      backend.onDirect = () {
        if (backend.directs.last.$1 == GaiaDirectKind.reveal) {
          backend.matches = [_button()];
        }
      };
      final card = await fixes.plan('chat', 'card', 'os_click', {
        'name': 'Submit',
      });
      expect(stepsOf(card).single['resolved'], isFalse);
      final result = await fixes.run('card', once: false, check: () async {});
      expect(result['stopped'], isNull);
      expect(backend.directs.map((d) => d.$1), [
        GaiaDirectKind.reveal,
        GaiaDirectKind.click,
      ]);
      expect(backend.directs.first.$3, (x: 20, y: 910));
      expect(result['how'], contains('scrolled "Submit" into view'));
    });

    test('a choice in view that others out of view share the name of needs a '
        'point; a button is the one in view', () async {
      backend.matches = [
        _field(type: 'Group', label: 'Is the sky blue?'),
        _field(
          type: 'Group',
          top: 900,
          offscreen: true,
          label: 'Is grass red?',
        ),
      ];
      await expectLater(
        plan('os_click', {'name': 'b) False'}),
        refused(
          'Pass this name with x and y inside the one you mean. One out of '
          "view is scrolled to, so don't scroll first.",
        ),
      );
      final card = await plan('os_click', {
        'name': 'b) False',
        'x': 15,
        'y': 15,
      });
      expect(stepsOf(card).single['resolved'], isTrue);
      backend.matches = [
        _field(type: 'Button'),
        _field(type: 'Button', top: 900, offscreen: true),
      ];
      final button = await plan('os_click', {'name': 'Yes'});
      expect(stepsOf(button).single['resolved'], isTrue);
    });

    test("a question's field just out of view, its Text and Group in it, as "
        "Workday's \"debarred\" question's button, is the one meant, and "
        'scrolled into view (BUG-582)', () async {
      backend.matches = [
        _field(type: 'Group', top: 10, exact: false),
        _field(type: 'Text', top: 12),
        _field(offscreen: true, top: 900, exact: false),
      ];
      backend.directAnswer = (ran: GaiaDirectRan.invoke, miss: null);
      backend.onDirect = () {
        if (backend.directs.last.$1 == GaiaDirectKind.reveal) {
          backend.matches = [
            _field(type: 'Group', top: 10, exact: false),
            _field(type: 'Text', top: 12),
            _field(top: 300, exact: false),
          ];
        }
      };
      final card = await fixes.plan('chat', 'card', 'os_type', {
        'name': 'Are you currently debarred?',
        'text': 'No',
      });
      expect(stepsOf(card).single['resolved'], isFalse);
      final result = await fixes.run('card', once: false, check: () async {});
      expect(result['stopped'], isNull);
      expect(backend.directs.first.$1, GaiaDirectKind.reveal);
      expect('${result['how']}', contains('into view'));
    });

    test("a question's field is the one in its Group, not a footer's button "
        'a label also names, as Workday\'s "Save and Continue" under the last '
        'question (BUG-580, live)', () async {
      backend.matches = [
        _field(type: 'Group', top: 0, exact: false),
        _field(type: 'Text', top: 2),
        _field(top: 0, exact: false),
        _field(type: 'Button', top: 500, exact: false),
      ];
      final card = await fixes.plan('chat', 'card', 'os_type', {
        'name': 'Current School Location',
        'text': 'Waterloo, ON',
      });
      expect(stepsOf(card).single['label'], contains('Edit'));
      expect(stepsOf(card).single['label'], contains('[10,0 '));
    });

    test('a control only partly in view, its middle past the window, is '
        'scrolled into it first (BUG-486)', () async {
      backend.matches = [_field(type: 'Button', top: 590)];
      backend.directAnswer = (ran: GaiaDirectRan.invoke, miss: null);
      backend.onDirect = () {
        if (backend.directs.last.$1 == GaiaDirectKind.reveal) {
          backend.matches = [_button()];
        }
      };
      await fixes.plan('chat', 'card', 'os_click', {'name': 'Submit'});
      final result = await fixes.run('card', once: false, check: () async {});
      expect(result['stopped'], isNull);
      expect(backend.directs.map((d) => d.$1), [
        GaiaDirectKind.reveal,
        GaiaDirectKind.click,
      ]);
      expect(backend.directs.first.$3, (x: 20, y: 600));
    });

    test('one of several by its point, scrolled into view, is found by its '
        'place among them, not at the point it was (BUG-550)', () async {
      backend.matches = [
        _field(type: 'Button', top: 100),
        _field(type: 'Button', offscreen: true, top: 900),
      ];
      backend.directAnswer = (ran: GaiaDirectRan.invoke, miss: null);
      backend.onDirect = () {
        if (backend.directs.last.$1 == GaiaDirectKind.reveal) {
          backend.matches = [
            _field(type: 'Button', offscreen: true, top: -500),
            _field(type: 'Button', top: 300),
          ];
        }
      };
      await fixes.plan('chat', 'card', 'os_click', {
        'name': 'Role Description',
        'x': 20,
        'y': 910,
      });
      final result = await fixes.run('card', once: false, check: () async {});
      expect(result['stopped'], isNull);
      expect(backend.directs.map((d) => d.$1), [
        GaiaDirectKind.reveal,
        GaiaDirectKind.click,
      ]);
      expect(backend.directs.last.$3, (x: 20, y: 310));
    });

    test('a control UI Automation still calls offscreen after the scroll is '
        "acted on where it's what is at its point; not where something else "
        'is (BUG-521)', () async {
      GaiaPointedControl at(String type, int top) => (
        type: type,
        name: 'Education',
        value: null,
        sensitive: false,
        left: 10,
        top: top,
        width: 20,
        height: 20,
        url: null,
      );
      backend.matches = [_field(type: 'Button', offscreen: true, top: 300)];
      backend.directAnswer = (ran: GaiaDirectRan.invoke, miss: null);
      backend.pointed = at('Button', 300);
      await fixes.plan('chat', 'card', 'os_click', {'name': 'Education'});
      var result = await fixes.run('card', once: false, check: () async {});
      expect(result['stopped'], isNull);
      expect(backend.directs.map((d) => d.$1), [
        GaiaDirectKind.reveal,
        GaiaDirectKind.click,
      ]);

      backend.pointed = at('Document', 0);
      await fixes.plan('chat', 'card2', 'os_click', {'name': 'Education'});
      result = await fixes.run('card2', once: false, check: () async {});
      expect(result['stopped'], contains('still out of view'));
    });

    test('given a point none is at now, as one an earlier step moved, the stop '
        'says where they are, not that none is on screen (BUG-558)', () async {
      backend.matches = [_field(type: 'Spinner', text: '', top: 300)];
      await fixes.plan('chat', 'card', 'os_type', {
        'name': 'Month',
        'type': 'Spinner',
        'x': 20,
        'y': 20,
        'text': '09',
      });
      final result = await fixes.run('card', once: false, check: () async {});
      expect(
        result['stopped'],
        contains(
          'No control "Month" is at 20,20 now, though 1 is on the page, at '
          '20,310: an earlier step may have moved it.',
        ),
      );
      expect(backend.calls, isEmpty);
    });

    group("a field under a page's fixed bar (BUG-501)", () {
      GaiaPointedControl at(int left, int top, int width, int height) => (
        type: 'Group',
        name: '',
        value: null,
        sensitive: false,
        left: left,
        top: top,
        width: width,
        height: height,
        url: null,
      );

      setUp(() {
        backend.window = (
          hwnd: 7,
          pid: 71,
          exe: 'chrome',
          app: 'Chrome',
          title: 'Page',
          console: false,
        );
        backend.url = 'https://jobs.example/apply';
        backend.matches = [_field(text: '')];
        // Workday's footer, across the bottom, over the box.
        backend.pointed = at(0, 5, 400, 81);
      });

      Future<Map<String, Object?>> typeLines() async {
        // As input, as into a box that holds text already (§13.10 q4).
        final then = backend.onDirect;
        final answer = backend.directAnswer;
        backend.onDirect = () {
          backend.directAnswer = backend.directs.last.$1 == GaiaDirectKind.type
              ? (ran: null, miss: GaiaDirectMiss.hasText)
              : answer;
          then?.call();
        };
        await fixes.plan('chat', 'card', 'os_type', {
          'name': 'Role Description',
          'text': '- Wrote tests\n- Filed bugs',
          'append': true,
        });
        return fixes.run('card', once: false, check: () async {});
      }

      test('one Chrome first answers nothing for, as under Rivian\'s sticky '
          'header on iCIMS, is looked at again and scrolled clear '
          '(BUG-563)', () async {
        var looks = 0;
        backend
          ..pointed = null
          ..pointedAt = (_) => ++looks == 1 ? null : at(0, 5, 400, 81);
        backend.directAnswer = (ran: GaiaDirectRan.scroll, miss: null);
        backend.onDirect = () {
          if (backend.directs.last.$1 == GaiaDirectKind.clear) {
            backend
              ..matches = [_field(text: '', top: 100)]
              ..pointedAt = (_) => at(10, 100, 20, 20);
          }
        };
        final result = await typeLines();
        expect(result['stopped'], isNull);
        expect(backend.directs.map((d) => d.$1), [
          GaiaDirectKind.type,
          GaiaDirectKind.clear,
        ]);
        expect(backend.cursor.first, (20, 110));
      });

      test('is scrolled clear of it, then clicked', () async {
        backend.directAnswer = (ran: GaiaDirectRan.scroll, miss: null);
        backend.onDirect = () {
          if (backend.directs.last.$1 == GaiaDirectKind.clear) {
            backend
              ..matches = [_field(text: '', top: 100)]
              ..pointed = at(10, 100, 20, 20);
          }
        };
        final result = await typeLines();
        expect(result['stopped'], isNull);
        expect(backend.directs.map((d) => d.$1), [
          GaiaDirectKind.type,
          GaiaDirectKind.clear,
        ]);
        expect(backend.cursor.first, (20, 110));
        expect(
          result['how'],
          contains(
            'scrolled "Role Description" up from the window\'s edge, clear of '
            'what a page can fix over it',
          ),
        );
      });

      test("a scroll that didn't move it, as Workday's page held still a "
          'moment by the catcher of a list just closed, is tried once more '
          '(BUG-586)', () async {
        backend.directAnswer = (ran: GaiaDirectRan.scroll, miss: null);
        var clears = 0;
        backend.onDirect = () {
          if (backend.directs.last.$1 == GaiaDirectKind.clear &&
              ++clears == 2) {
            backend
              ..matches = [_field(text: '', top: 100)]
              ..pointed = at(10, 100, 20, 20);
          }
        };
        final result = await typeLines();
        expect(result['stopped'], isNull);
        expect(backend.directs.map((d) => d.$1), [
          GaiaDirectKind.type,
          GaiaDirectKind.clear,
          GaiaDirectKind.clear,
        ]);
        expect(backend.cursor.first, (20, 110));
      });

      test('in the bottom band, though the hit test gives the field itself, '
          'is scrolled up first, as Chrome misses a fixed bar', () async {
        backend
          ..matches = [_field(text: '', top: 560)]
          ..pointed = at(10, 560, 20, 20)
          ..directAnswer = (ran: GaiaDirectRan.scroll, miss: null)
          ..onDirect = () {
            if (backend.directs.last.$1 == GaiaDirectKind.clear) {
              backend
                ..matches = [_field(text: '', top: 200)]
                ..pointed = at(10, 200, 20, 20);
            }
          };
        final result = await typeLines();
        expect(result['stopped'], isNull);
        expect(backend.directs.map((d) => d.$1), [
          GaiaDirectKind.type,
          GaiaDirectKind.clear,
        ]);
        expect(backend.cursor.first, (20, 210));
      });

      test('one of several by its point, scrolled clear, is found by its '
          'place, not by the point where another now is (BUG-550)', () async {
        backend
          ..matches = [
            _field(text: '', top: 300),
            _field(text: '', top: 560),
            _field(text: '', top: 920, offscreen: true),
          ]
          ..pointed = at(10, 560, 20, 20)
          ..onDirect = () {
            // A click as input, as on a Workday dropdown.
            backend.directAnswer =
                backend.directs.last.$1 == GaiaDirectKind.click
                ? (ran: null, miss: GaiaDirectMiss.noPattern)
                : (ran: GaiaDirectRan.scroll, miss: null);
            if (backend.directs.last.$1 == GaiaDirectKind.clear) {
              backend
                ..matches = [
                  _field(text: '', top: -60, offscreen: true),
                  _field(text: '', top: 200),
                  _field(text: '', top: 560),
                ]
                ..pointed = at(10, 200, 20, 20);
            }
          };
        await fixes.plan('chat', 'card', 'os_click', {
          'name': 'Select One Required',
          'x': 20,
          'y': 570,
        });
        final result = await fixes.run('card', once: false, check: () async {});
        expect(result['stopped'], isNull);
        expect(backend.cursor.first, (20, 210));
      });

      test("in the bottom band at a page's end, where it can't go up, is "
          'clicked where it is', () async {
        backend
          ..matches = [_field(text: '', top: 560)]
          ..pointed = at(10, 560, 20, 20)
          ..directAnswer = (ran: GaiaDirectRan.scroll, miss: null);
        final result = await typeLines();
        expect(result['stopped'], isNull);
        expect(backend.cursor.first, (20, 570));
      });

      test('still covered, stops before any click', () async {
        backend.directAnswer = (ran: GaiaDirectRan.scroll, miss: null);
        final result = await typeLines();
        expect(result['stopped'], contains('Something on the page covers'));
        expect(
          result['stopped'],
          contains(
            '(UI Automation gives Group [0,5 400x81] there, over it at '
            '[10,10 20x20])',
          ),
        );
        expect(backend.calls, isEmpty);
      });

      test('one the page is still moving, as when a question shows above it, '
          'is found again where it stays, not judged where it was '
          '(BUG-553)', () async {
        backend
          ..matches = [_field(text: '', top: 100)]
          // The page itself where it was.
          ..pointed = at(0, 0, 800, 600);
        var moved = false;
        backend.onControlAt = () {
          if (moved) return;
          moved = true;
          backend
            ..matches = [_field(text: '', top: 140)]
            ..pointed = at(12, 144, 10, 12);
        };
        final result = await typeLines();
        expect(result['stopped'], isNull);
        expect(backend.directs.map((d) => d.$1), [GaiaDirectKind.type]);
        expect(backend.cursor.first, (20, 150));
      });

      group('under the taskbar, auto-hidden but shown (BUG-555)', () {
        const taskbar = 50;
        setUp(() {
          backend
            ..classes[taskbar] = 'Shell_TrayWnd'
            ..matches = [_field(text: '', top: 300)]
            ..pointed = at(12, 304, 10, 12)
            ..directAnswer = (ran: GaiaDirectRan.scroll, miss: null)
            ..rootAtPoint = (x, y) => y >= 300 ? taskbar : 7;
        });

        test('is scrolled up clear of it, then clicked', () async {
          backend.onDirect = () {
            if (backend.directs.last.$1 == GaiaDirectKind.clear) {
              backend
                ..matches = [_field(text: '', top: 100)]
                ..pointed = at(12, 104, 10, 12);
            }
          };
          final result = await typeLines();
          expect(result['stopped'], isNull);
          expect(backend.directs.map((d) => d.$1), [
            GaiaDirectKind.type,
            GaiaDirectKind.clear,
          ]);
          expect(backend.cursor.first, (20, 110));
        });

        test("at a page's end, where it can't go up, stops naming the "
            'taskbar', () async {
          final result = await typeLines();
          expect(
            result['stopped'],
            contains('The Windows taskbar is covering 20,310'),
          );
          expect(backend.calls, isEmpty);
        });
      });

      test('a part of it at the point, as its text, is no cover', () async {
        backend.pointed = at(12, 14, 10, 12);
        final result = await typeLines();
        expect(result['stopped'], isNull);
        expect(backend.directs.map((d) => d.$1), [GaiaDirectKind.type]);
      });

      test("Gaia's routine panel docked over it is no cover: the point is "
          'read through it, as the click goes (BUG-539)', () async {
        backend
          ..pointed = at(12, 14, 10, 12)
          ..gaiaOver = 99
          ..gaiaPointed = (
            type: 'Pane',
            name: 'FLUTTERVIEW',
            value: null,
            sensitive: false,
            left: 0,
            top: 0,
            width: 340,
            height: 600,
            url: null,
          );
        final result = await typeLines();
        expect(result['stopped'], isNull);
        expect(backend.directs.map((d) => d.$1), [GaiaDirectKind.type]);
        // The click, through it; the typing goes to the focus.
        expect(backend.sentThrough.first, isTrue);
      });

      test(
        'a list left open over it by the field before, as a typeahead\'s '
        'suggestions, is closed with Esc, not scrolled from (BUG-549)',
        () async {
          backend.pointed = (
            type: 'ListItem',
            name: 'Toronto Island',
            value: null,
            sensitive: false,
            left: 0,
            top: 5,
            width: 400,
            height: 30,
            url: null,
          );
          backend.onSend = () {
            if (backend.calls.last.contains(
              const GaiaKeyEvent(VK_ESCAPE, up: false),
            )) {
              backend.pointed = at(12, 14, 10, 12);
            }
          };
          final result = await typeLines();
          expect(result['stopped'], isNull);
          expect(
            backend.calls.first,
            contains(const GaiaKeyEvent(VK_ESCAPE, up: false)),
          );
          expect(backend.directs.map((d) => d.$1), [GaiaDirectKind.type]);
          expect('${result['how']}', contains('closed the list open over'));
        },
      );
    });

    test('one stretched far past the window\'s side, as iCIMS\'s file button, '
        'is clicked in its part in view (BUG-546)', () async {
      backend
        ..window = (
          hwnd: 7,
          pid: 71,
          exe: 'chrome',
          app: 'Chrome',
          title: 'Page',
          console: false,
        )
        ..url = 'https://jobs.example/apply'
        ..matches = [
          (
            type: 'Button',
            sensitive: false,
            left: -5000,
            top: 10,
            right: 300,
            bottom: 30,
            offscreen: false,
            exact: true,
            focused: false,
            text: null,
            label: null,
            name: null,
            picks: false,
            browserUi: false,
            expanded: false,
          ),
        ];
      await fixes.plan('chat', 'card', 'os_click', {'name': 'My Computer'});
      final result = await fixes.run('card', once: false, check: () async {});
      expect(result['stopped'], isNull);
      expect(backend.cursor.first, (150, 20));
    });

    test('one that can not be scrolled to says so', () async {
      backend.matches = [_field(type: 'Button', offscreen: true, top: 900)];
      backend.directAnswer = (ran: null, miss: GaiaDirectMiss.noPattern);
      await fixes.plan('chat', 'card', 'os_click', {'name': 'Submit'});
      final result = await fixes.run('card', once: false, check: () async {});
      expect(result['stopped'], contains("couldn't scroll to it"));
    });

    test('a field is typed into by its label, not the text naming it '
        '(§15.4)', () async {
      backend.matches = [
        (
          type: 'Text',
          sensitive: false,
          left: 10,
          top: 0,
          right: 300,
          bottom: 8,
          offscreen: false,
          exact: true,
          focused: false,
          text: '9a) Countries of citizenship',
          label: null,
          name: '9a) Countries of citizenship',
          picks: false,
          browserUi: false,
          expanded: false,
        ),
        _field(exact: false),
      ];
      final card = await plan('os_type', {
        'name': '9a) Countries of citizenship',
        'text': 'Canada',
      });
      expect(stepsOf(card).single['label'], contains('into Edit'));
      // A click goes by the name itself.
      final click = await plan('os_click', {
        'name': '9a) Countries of citizenship',
      });
      expect(stepsOf(click).single['label'], contains('Text'));
    });

    test("a question's own group, named as it with its star, isn't picked "
        'over the button it labels', () async {
      const question = 'Do you intend to enroll in a postgraduate degree?';
      backend.matches = [
        (
          type: 'Group',
          sensitive: false,
          left: 10,
          top: 0,
          right: 700,
          bottom: 130,
          offscreen: false,
          exact: true,
          focused: false,
          text: '$question*',
          label: null,
          name: '$question*',
          picks: false,
          browserUi: false,
          expanded: false,
        ),
        _field(type: 'Button', exact: false, label: question),
      ];
      final card = await plan('os_pick', {'name': question, 'option': 'No'});
      expect(stepsOf(card).single['label'], contains('in Button'));
    });

    test('several cut-off or labelled matches with none exact need a '
        'choice (§15.7)', () async {
      backend.matches = [_field(exact: false), _field(exact: false, top: 50)];
      await expectLater(
        plan('os_click', {'name': 'Are you legally authorized…'}),
        refused('2 controls'),
      );
      expect(
        gaiaPreferredMatches([
          _field(exact: false),
          _button(),
        ], field: false).single.type,
        'Button',
      );
    });

    test('controls sharing a name are told apart by their labels '
        '(§15.4, BUG-441)', () async {
      backend.matches = [
        _field(type: 'CheckBox', label: 'Are you a Canadian citizen? *'),
        _field(type: 'CheckBox', top: 50, label: 'Do you need sponsorship? *'),
      ];
      await expectLater(
        plan('os_click', {'name': 'Yes', 'type': 'CheckBox'}),
        refused(
          'CheckBox labelled by "Are you a Canadian citizen? *" at 10,10; '
          'CheckBox labelled by "Do you need sponsorship? *" at 10,50. '
          'Pass the label of the one you mean as its name, with its type, or '
          'this name with x and y inside it.',
        ),
      );
      // Not a group's, as a quiz's "a) True" under several questions: a click
      // by the label would land on the question's text.
      backend.matches = [
        _field(type: 'Group', label: 'Is the sky blue?'),
        _field(type: 'Group', top: 50, label: 'Is grass red?'),
      ];
      await expectLater(
        plan('os_click', {'name': 'a) True'}),
        refused(
          'Group labelled by "Is grass red?" at 10,50. '
          'Pass this name with x and y inside the one you mean.',
        ),
      );
      // With no labels, x and y with the name, which a point alone is
      // refused without in a routine (BUG-595); a type only where theirs
      // differ (BUG-568).
      backend.matches = [_button(), _button(left: 50)];
      await expectLater(
        plan('os_click', {'name': 'Back', 'type': 'Button'}),
        refused('Pass this name with x and y inside the one you mean.'),
      );
      backend.matches = [_button(), _field(type: 'Text', top: 50)];
      await expectLater(
        plan('os_click', {'name': 'Yes'}),
        refused(
          'Pass this name with its type, or with x and y inside the one you '
          'mean.',
        ),
      );
      // Of types all their own, by type, not by a label other controls may
      // share, as Lyft's "Attach" and "Dropbox" both labelled "Resume/CV"
      // (BUG-594).
      backend.matches = [
        _field(type: 'Button', label: 'Resume/CV'),
        _field(type: 'Text', top: 50),
      ];
      await expectLater(
        plan('os_click', {'name': 'Yes'}),
        refused('Pass this name with its type'),
      );
    });

    test("a question's Yes and No, both labelled by it, say their own names "
        '(BUG-502)', () async {
      const question = 'Are you willing to relocate?';
      backend.matches = [
        _field(
          type: 'Button',
          exact: false,
          text: 'Yes',
          label: question,
          name: 'Yes',
        ),
        _field(
          type: 'Button',
          exact: false,
          top: 50,
          text: 'No',
          label: question,
          name: 'No',
        ),
      ];
      await expectLater(
        plan('os_click', {'name': question}),
        refused(
          '2 controls are named "$question": '
          'Button "Yes" labelled by "$question" at 10,10; '
          'Button "No" labelled by "$question" at 10,50. '
          'Pass the own name of the one you mean, with x and y inside it.',
        ),
      );
      // A date's boxes too, whose text is what they hold, and not a name
      // with no letter in it.
      const date = 'Please input your anticipated graduation date';
      backend.matches = [
        _field(
          type: 'Spinner',
          exact: false,
          text: '',
          label: date,
          name: 'Month',
        ),
        _field(
          type: 'Spinner',
          exact: false,
          top: 50,
          text: '',
          label: date,
          name: 'Year',
        ),
        _field(exact: false, top: 90, text: '', label: date, name: '*'),
      ];
      await expectLater(
        plan('os_type', {'name': date, 'text': '2027'}),
        refused(
          'Spinner "Month" labelled by "$date" at 10,10; '
          'Spinner "Year" labelled by "$date" at 10,50; '
          'Edit labelled by "$date" at 10,90.',
        ),
      );
    });

    test('boxes sharing a label with no names of their own, as Ashby\'s End '
        'Date month and year, are told apart by x and y, not by a name '
        '(BUG-540)', () async {
      backend.matches = [
        _field(
          type: 'ComboBox',
          exact: false,
          text: 'April',
          label: 'End Date',
          name: '',
        ),
        _field(
          type: 'ComboBox',
          exact: false,
          top: 50,
          text: '2027',
          label: 'End Date',
          name: '',
        ),
      ];
      await expectLater(
        plan('os_pick', {'name': 'End Date', 'option': '2029'}),
        refused(
          '2 controls are named "End Date": '
          'ComboBox labelled by "End Date" at 10,10; '
          'ComboBox labelled by "End Date" at 10,50. '
          'Pass this name with x and y inside the one you mean.',
        ),
      );
    });
  });

  test('cut-off names match by their start, either way (§15.7)', () {
    bool cut(String wanted, String name) => gaiaControlMatchesCut(
      (name: wanted, type: null),
      name: name,
      type: 'RadioButton',
    );
    expect(
      cut('Are you legally authorized to work here?', 'Are you legally…'),
      isTrue,
    );
    expect(
      cut('Are you legally…', 'Are you legally authorized to work here?'),
      isTrue,
    );
    expect(cut('Are you legal...', 'Are you legally authorized'), isTrue);
    expect(cut('Something else', 'Are you legally…'), isFalse);
    expect(cut('Anything', '…'), isFalse);
    expect(cut('x' * 300, 'x' * 300), isTrue);
    expect(cut('Are you', 'Are you legally'), isFalse);
    // A question given without the note after it (BUG-587), at a word's end.
    const question =
        "Do you have the unrestricted right to work in the country to which "
        "you're applying? (You must answer “No” if you are on any visa…";
    expect(
      cut(
        "Do you have the unrestricted right to work in the country to which "
        "you're applying?",
        question,
      ),
      isTrue,
    );
    expect(
      cut(
        'Will you now or could you in the future require sponsorship',
        'Will you now or could you in the future require sponsorship to '
            'obtain work authorization',
      ),
      isTrue,
    );
    expect(cut('Do you have the unrestricted right to wo', question), isFalse);
    expect(cut('Do you have a right to work here', question), isFalse);
  });

  test("a page's combo box reading only its object mark holds the text drawn "
      'over it, or nothing (BUG-589)', () {
    ({int left, int top, int right, int bottom}) box(
      int left,
      int top,
      int right,
      int bottom,
    ) => (left: left, top: top, right: right, bottom: bottom);
    // SpaceX's Greenhouse form: Location (City) chosen, the phone's Country
    // not, its label just above it.
    final texts = [
      (text: 'Country', bounds: box(661, 965, 758, 995)),
      (text: 'Phone', bounds: box(963, 965, 1042, 995)),
      (text: 'Location (City)', bounds: box(661, 1117, 841, 1147)),
      (text: 'Waterloo, Ontario, Canada', bounds: box(665, 1159, 1040, 1197)),
      // What React-Select announces for a moment after a pick or a clear.
      (
        text: 'option Waterloo, Ontario, Canada, selected.',
        bounds: box(629, 1150, 1061, 1188),
      ),
      (
        text: 'All selected options have been cleared.',
        bounds: box(629, 1150, 1061, 1188),
      ),
    ];
    expect(
      gaiaComboShown(box(661, 1159, 669, 1197), texts),
      'Waterloo, Ontario, Canada',
    );
    expect(gaiaComboShown(box(661, 1007, 669, 1045), texts), '');
    // A multi-select's chips, before its input.
    expect(
      gaiaComboShown(box(1100, 300, 1108, 338), [
        (text: 'Secret', bounds: box(800, 302, 960, 336)),
        (text: 'Never held a clearance', bounds: box(970, 302, 1090, 336)),
      ]),
      'Secret, Never held a clearance',
    );
  });

  test('an unnamed field is labelled by the nearest text above or left of '
      'it (§15.4)', () {
    ({int left, int top, int right, int bottom}) box(
      int left,
      int top,
      int right,
      int bottom,
    ) => (left: left, top: top, right: right, bottom: bottom);
    final field = box(100, 200, 400, 230);
    expect(
      gaiaInferLabel(field, [
        (text: 'Personal details', bounds: box(100, 20, 300, 40)),
        (text: '9a) Countries of citizenship', bounds: box(100, 170, 400, 190)),
        (text: 'Beside', bounds: box(500, 200, 600, 230)),
      ]),
      '9a) Countries of citizenship',
    );
    expect(
      gaiaInferLabel(field, [(text: 'City', bounds: box(20, 205, 90, 225))]),
      'City',
    );
    // Too far, or its own name.
    expect(
      gaiaInferLabel(field, [(text: 'Far', bounds: box(100, 0, 300, -1))]),
      isNull,
    );
    expect(
      gaiaInferLabel(field, [
        (
          text: 'I acknowledge the Data Privacy Notice',
          bounds: box(100, 150, 400, 170),
        ),
        (text: 'Yes', bounds: box(100, 180, 140, 195)),
      ], own: 'Yes'),
      'I acknowledge the Data Privacy Notice',
    );
  });

  test('an unnamed field with no text near it takes the label of the '
      "labelled field just before it in its row, as Ashby's year after its "
      'month (BUG-535)', () {
    ({int left, int top, int right, int bottom}) box(
      int left,
      int top,
      int right,
      int bottom,
    ) => (left: left, top: top, right: right, bottom: bottom);
    final month = box(1057, 1104, 1377, 1214);
    final year = box(1393, 1104, 1713, 1214);
    final labelled = [
      (text: 'Degree', bounds: box(1057, 909, 1713, 1019)),
      (text: 'Start Date', bounds: month),
    ];
    expect(gaiaBesideLabel(year, labelled), 'Start Date');
    // Not one below it, nor one too far before it.
    expect(gaiaBesideLabel(box(1393, 1300, 1713, 1410), labelled), isNull);
    expect(gaiaBesideLabel(box(1600, 1104, 1900, 1214), labelled), isNull);
  });

  test('a required star or a date\'s "/" is never a label, and a field named '
      'only by one has no name (BUG-502)', () {
    ({int left, int top, int right, int bottom}) box(
      int left,
      int top,
      int right,
      int bottom,
    ) => (left: left, top: top, right: right, bottom: bottom);
    // Ashby: the star on a line of its own between the question and Yes.
    final question = (
      text: 'Are you willing to relocate?',
      bounds: box(100, 140, 600, 160),
    );
    final star = (text: '*', bounds: box(100, 165, 108, 180));
    expect(
      gaiaInferLabel(box(100, 190, 190, 230), [question, star], own: 'Yes'),
      question.text,
    );
    expect(
      gaiaInferLabel(box(194, 190, 284, 230), [question, star], own: 'No'),
      question.text,
    );
    // Workday: the year box after the month's "/".
    expect(
      gaiaInferLabel(box(160, 200, 240, 230), [
        (text: 'Anticipated Graduation', bounds: box(100, 170, 300, 190)),
        (text: '/', bounds: box(145, 205, 152, 225)),
      ], own: 'Year'),
      'Anticipated Graduation',
    );
    expect(gaiaFieldUnjudged('Edit', '*'), isTrue);
    expect(gaiaFieldUnjudged('Edit', ' / '), isTrue);
    expect(gaiaFieldUnjudged('Edit', 'City *'), isFalse);
    expect(gaiaFieldUnjudged('Edit', '1'), isFalse);
    expect(gaiaFieldUnjudged('Button', '*'), isFalse);
  });

  test('a combo box, or a box whose placeholder says it searches, takes a '
      'choice from a list (BUG-503)', () {
    expect(gaiaTakesPick('ComboBox', placeholder: ''), isTrue);
    expect(gaiaTakesPick('Edit', placeholder: 'Search'), isTrue);
    expect(gaiaTakesPick('Edit', placeholder: 'Type to search'), isTrue);
    expect(gaiaTakesPick('Edit', placeholder: 'Search schools...'), isTrue);
    expect(gaiaTakesPick('Edit', placeholder: ''), isFalse);
    expect(gaiaTakesPick('Edit', placeholder: 'Searchlight Ltd.'), isFalse);
    expect(
      gaiaTakesPick('Edit', placeholder: 'e.g. Research assistant'),
      isFalse,
    );
    expect(gaiaTakesPick('Spinner', placeholder: 'Search'), isFalse);
  });

  test("a page's fixed footer button isn't labelled by the question just "
      'above it, which overlaps it by a few pixels (BUG-505)', () {
    ({int left, int top, int right, int bottom}) box(
      int left,
      int top,
      int right,
      int bottom,
    ) => (left: left, top: top, right: right, bottom: bottom);
    // As read in run x6: the question's text, its own button, and the
    // footer's Save and Continue, whose right edge reaches 5 px under it.
    final question = (
      text: 'Are you legally authorized to work in Canada?',
      bounds: box(336, 1603, 956, 1640),
    );
    expect(
      gaiaInferLabel(box(82, 1648, 341, 1691), [
        question,
      ], own: 'Save and Continue'),
      isNull,
    );
    expect(
      gaiaInferLabel(box(336, 1660, 1776, 1720), [
        question,
      ], own: 'Select One Required'),
      question.text,
    );
    // Beside it, a label must share half the height of the narrower too.
    expect(
      gaiaInferLabel(box(400, 100, 600, 140), [
        (text: 'Above-left', bounds: box(100, 60, 380, 104)),
      ]),
      isNull,
    );
  });

  test("a fixed footer's Back, read after questions that lie below it, isn't "
      'labelled by the question just above it (BUG-551)', () {
    ({int left, int top, int right, int bottom}) box(
      int left,
      int top,
      int right,
      int bottom,
    ) => (left: left, top: top, right: right, bottom: bottom);
    // As read on Salesforce's Workday (run cca520b4 #32): the question's text
    // reaches across over Back, and the next question is under the footer.
    final question = (
      text: 'Do you have the unrestricted right to work in the country?',
      bounds: box(721, 1530, 2129, 1564),
    );
    final next = (
      text: 'Government Employment: In the last 5 years…',
      bounds: box(721, 1780, 2129, 1814),
    );
    final back = box(1870, 1670, 2063, 1750);
    expect(gaiaInferLabel(back, [question, next], own: 'Back'), isNull);
    // At the page's end, with no question under the footer, the text starts
    // far to the left of Back and Save and Continue (run 209ba960 #39, #40).
    expect(gaiaInferLabel(back, [question], own: 'Back'), isNull);
    expect(
      gaiaInferLabel(box(2094, 1670, 2401, 1750), [
        question,
      ], own: 'Save and Continue'),
      isNull,
    );
    // In the page's flow, the question's own button still has it.
    expect(
      gaiaInferLabel(box(721, 1574, 1409, 1654), [question]),
      question.text,
    );
  });

  test("a field whose own label is the text nearest above it isn't labelled "
      'by a text further up (BUG-510)', () {
    ({int left, int top, int right, int bottom}) box(
      int left,
      int top,
      int right,
      int bottom,
    ) => (left: left, top: top, right: right, bottom: bottom);
    // As read on Cisco's Workday Work Experience (run 300eb65c): the dates'
    // "From" heading, then the box's own "Role Description" over it.
    final from = (text: 'From', bounds: box(721, 600, 790, 630));
    final own = (text: 'Role Description', bounds: box(721, 715, 900, 745));
    final description = box(721, 760, 1409, 900);
    expect(
      gaiaInferLabel(description, [from, own], own: 'Role Description'),
      isNull,
    );
    // A box with no name of its own still takes the nearest text above.
    expect(gaiaInferLabel(description, [from, own]), 'Role Description');
    // Its own name to its left doesn't stop a question above labelling it.
    expect(
      gaiaInferLabel(box(200, 760, 240, 790), [
        (text: 'Are you willing to relocate?', bounds: box(100, 700, 600, 730)),
        (text: 'Yes', bounds: box(100, 760, 190, 790)),
      ], own: 'Yes'),
      'Are you willing to relocate?',
    );
  });

  test(
    'the best option is the same text, else one starting with it (§15.3)',
    () {
      expect(gaiaBestOption('canada', ['Canada (+1)', 'Canada']), 'Canada');
      expect(
        gaiaBestOption('Toronto', ['North Toronto', 'Toronto, ON, Canada']),
        'Toronto, ON, Canada',
      );
      expect(gaiaBestOption('Toronto', ['Ottawa']), isNull);
    },
  );

  test('the same text with a qualifier in brackets, and Workday\'s "checked" '
      'state, beats a shorter name starting with it (BUG-529)', () {
    expect(
      gaiaBestOption('Python', [
        'Python IDLE not checked',
        'Python (Programming Language) not checked',
      ]),
      'Python (Programming Language) not checked',
    );
  });

  test('an option is found only where a word starts: "Woman" is no "Man" '
      '(BUG-532)', () {
    expect(gaiaBestOption('Man', ['Woman', 'Non-binary']), isNull);
    expect(gaiaBestOption('East Asian', ['Southeast Asian']), isNull);
    expect(
      gaiaBestOption('SQL', ['PL/SQL (Programming Language) not checked']),
      'PL/SQL (Programming Language) not checked',
    );
    expect(gaiaBestOption('C++', ['Symbian C++']), 'Symbian C++');
  });

  test('an option only inside several is none of them (BUG-598)', () {
    const races = ['East Asian', 'South Asian', 'Southeast Asian', 'White'];
    expect(gaiaBestOption('Asian', races), isNull);
    expect(gaiaOptionsWith('Asian', races), [
      'East Asian',
      'South Asian',
      'Southeast Asian',
    ]);
    // The one it starts, or the same text, still is.
    expect(gaiaBestOption('East Asian', races), 'East Asian');
    expect(
      gaiaBestOption('Toronto', ['North Toronto', 'Toronto, ON, Canada']),
      'Toronto, ON, Canada',
    );
    expect(gaiaBestOption('Asian', ['East Asian', 'White']), 'East Asian');
  });

  test('the same but for brackets, or for the option\'s own qualifier, beats '
      'a name with it inside (BUG-557)', () {
    expect(
      gaiaBestOption('C++ (Programming Language)', [
        'C (Programming Language) not checked',
        'C++ Programming Language not checked',
      ]),
      'C++ Programming Language not checked',
    );
    expect(
      gaiaBestOption('JavaScript (Programming Language)', [
        'TypeScript checked',
        'JavaScript Programming not checked',
        'JavaScript not checked',
      ]),
      'JavaScript not checked',
    );
    expect(
      gaiaBestOption('SQL (Programming Language)', [
        'PL/SQL (Programming Language) not checked',
        'SQL not checked',
      ]),
      'SQL not checked',
    );
    // With none of those, still the nearest with it in.
    expect(
      gaiaBestOption('SQL (Programming Language)', [
        'PL/SQL (Programming Language) not checked',
      ]),
      'PL/SQL (Programming Language) not checked',
    );
  });

  test('one naming the option in its brackets beats a name with it inside '
      '(BUG-562)', () {
    for (final option in ['SQL (Programming Language)', 'SQL']) {
      expect(
        gaiaBestOption(option, [
          'PL/SQL (Programming Language) not checked',
          'SQL Server not checked',
          'Structured Query Language (SQL) not checked',
        ]),
        'Structured Query Language (SQL) not checked',
        reason: option,
      );
    }
  });

  test("a field's own label, its question's group and Workday's pill list "
      "aren't covers; a footer's button is (BUG-508)", () {
    GaiaPointedControl at(String type, String name, {int top = 200}) => (
      type: type,
      name: name,
      value: null,
      sensitive: false,
      left: 0,
      top: top,
      width: 800,
      height: 60,
      url: null,
    );
    final box = _field(
      type: 'Edit',
      top: 200,
      name: 'Role Description',
      label: 'What post-secondary education opportunity are you pursuing?',
    );
    expect(
      gaiaPartOfField(
        at('Text', 'Role Description'),
        box,
        step:
            'Role '
            'Description',
      ),
      isTrue,
    );
    expect(
      gaiaPartOfField(
        at(
          'Group',
          'What post-secondary education opportunity are you '
              'pursuing?*',
        ),
        box,
      ),
      isTrue,
    );
    expect(gaiaPartOfField(at('List', 'items selected'), box), isTrue);
    expect(gaiaPartOfField(at('Button', 'Save and Continue'), box), isFalse);
    expect(gaiaPartOfField(at('Text', 'Something else'), box), isFalse);
  });

  test("the document of a frame the field is in isn't a cover; a document "
      "beside it is (BUG-519)", () {
    GaiaPointedControl document(int top) => (
      type: 'Document',
      name: 'Job Application for Salesforce Engineer Intern at Lucid Motors',
      value: null,
      sensitive: false,
      left: 0,
      top: top,
      width: 1000,
      height: 900,
      url: null,
    );
    final box = _field(type: 'ComboBox', top: 400, name: 'School');
    expect(gaiaPartOfField(document(100), box), isTrue);
    expect(gaiaPartOfField(document(1000), box), isFalse);
  });

  test("an option's name with HTML entities left in it matches its text, "
      'and is picked by its own name (BUG-496)', () {
    expect(
      gaiaBestOption("Bachelor's Degree", [
        '— Make a Selection —',
        'Bachelor&#039;s Degree',
      ]),
      'Bachelor&#039;s Degree',
    );
    expect(
      gaiaBestOption('Software & IT Services', ['Software &amp; IT Services']),
      'Software &amp; IT Services',
    );
    expect(
      gaiaDecodeEntities('&quot;A&quot; &#x27;B&#39; &bogus;'),
      '"A" \'B\' &bogus;',
    );
  });

  test('scrolling toward a control brings it a third of the way down '
      '(§15.1)', () {
    final to = gaiaScrollPercentToward(
      at: 0,
      shown: 25,
      view: (left: 0, top: 0, right: 100, bottom: 300),
      target: (left: 0, top: 900, right: 100, bottom: 930),
    );
    // 900 pixels down, less a third of the view, of 900 hidden.
    expect(to, closeTo(100 * 800 / 900, 0.01));
    expect(
      gaiaScrollPercentToward(
        at: 0,
        shown: 100,
        view: (left: 0, top: 0, right: 100, bottom: 300),
        target: (left: 0, top: 900, right: 100, bottom: 930),
      ),
      isNull,
    );
  });

  test('gaiaControlMatches goes by the name as os_read_screen shows it', () {
    bool matches(String wanted, {String? type}) => gaiaControlMatches(
      (name: wanted, type: type),
      name: 'Save',
      type: 'Button',
    );
    expect(matches('save'), isTrue);
    expect(matches('Save', type: 'button'), isTrue);
    expect(matches('Save', type: 'Edit'), isFalse);
    expect(matches('Sav'), isFalse);
    final long = 'x' * 300;
    expect(
      gaiaControlMatches(
        (name: '${'x' * 200}…', type: null),
        name: long,
        type: 'Text',
      ),
      isTrue,
    );
  });

  test("gaiaControlMatches takes a required field's name without its star "
      '(BUG-544)', () {
    bool matches(String wanted, String name) => gaiaControlMatches(
      (name: wanted, type: null),
      name: name,
      type: 'CheckBox',
    );
    expect(
      matches('I consent to the above.', 'I consent to the above.*'),
      isTrue,
    );
    expect(
      matches('I consent to the above.*', 'I consent to the above.'),
      isTrue,
    );
    expect(matches('Email', 'Email *'), isTrue);
    expect(matches('*', '*'), isFalse);
    expect(matches('Emai', 'Email*'), isFalse);
  });
}
