import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File, pid;

import 'package:cloud_firestore/cloud_firestore.dart' show DocumentReference;
import 'package:fake_async/fake_async.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:file/memory.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:voyager/core/notifications/notification_history.dart';
import 'package:voyager/data/database/app_database.dart';
import 'package:voyager/data/repositories/drift_repositories.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/domain/models/todo_models.dart';
import 'package:voyager/features/gaia/gaia_pipe.dart';
import 'package:voyager/features/gaia/gaia_text_settings.dart';
import 'package:voyager/features/gaia/host/gaia_capture.dart';
import 'package:voyager/features/gaia/host/gaia_executor.dart';
import 'package:voyager/features/gaia/host/gaia_host.dart';
import 'package:voyager/features/gaia/host/gaia_media.dart';
import 'package:voyager/features/gaia/host/gaia_memories.dart';
import 'package:voyager/features/gaia/host/gaia_os_control.dart';
import 'package:voyager/features/gaia/host/gaia_os_reads.dart';
import 'package:voyager/features/gaia/host/gaia_selection.dart';
import 'package:voyager/features/gaia/host/gaia_voyager_reads.dart';
import 'package:voyager/features/gaia/remote/gaia_beacon_service.dart';
import 'package:voyager/features/gaia/remote/gaia_device_keys.dart';
import 'package:voyager/features/gaia/remote/gaia_power.dart';
import 'package:voyager/features/gaia/remote/gaia_remote.dart';
import 'package:voyager/features/gaia/tools/gaia_proposals.dart';
import 'package:voyager/features/gaia/host/gaia_window_context.dart';

import 'fakes/gaia_fakes.dart';

/// The main instance's half of Gaia (GAIA_HLD.md §3.2, §15.7): launching
/// and relaunching the companion, hotkeys, the Abort flag, and the requests
/// it serves. Each test runs in fake time against a scripted companion.

/// A launched companion, as the main instance sees it over the pipe.
/// Notepad in front, and nothing in the way: the host's checks are what's
/// tested.
class _ControlBackend implements GaiaInputBackend {
  final sent = <GaiaInputEvent>[];
  var escape = false;

  static const _window = (
    hwnd: 7,
    pid: 70,
    exe: 'notepad',
    app: 'Notepad',
    title: 'notes.txt',
    console: false,
  );

  @override
  GaiaForegroundWindow? target(int gaiaPid) => _window;
  @override
  GaiaForegroundWindow? describe(int hwnd) => _window;
  @override
  int foreground() => 7;
  @override
  bool inFrontOfTarget(int hwnd, int gaiaPid) => false;
  @override
  bool activate(int hwnd) => true;
  @override
  int rootAt(int x, int y) => 7;
  @override
  List<int> seeThrough(int gaiaPid, List<({int x, int y})> at) => const [];
  @override
  void solid(List<int> hwnds) {}
  @override
  String windowClass(int hwnd) => '';
  @override
  ({int left, int top, int width, int height}) frame(int hwnd) =>
      (left: 0, top: 0, width: 800, height: 600);
  @override
  Future<GaiaWindowScan?> find(
    int hwnd, {
    required bool browser,
    required ({String name, String? type}) control,
  }) async => null;
  @override
  Future<String?> address(int hwnd) async => null;
  @override
  Future<GaiaDirectResult?> direct(
    int hwnd, {
    required bool browser,
    required ({String name, String? type})? control,
    required ({int x, int y}) at,
    required GaiaDirectAct act,
  }) async => (ran: null, miss: GaiaDirectMiss.noPattern);
  @override
  bool cloaked(int hwnd) => false;
  @override
  List<int> appWindows(int pid, int owner) => const [];
  @override
  int owner(int hwnd) => 0;
  @override
  Future<GaiaFocusState?> focus(int hwnd, {required bool browser}) async =>
      (sensitive: false, editable: true);
  @override
  Future<GaiaListScan?> listItems(
    int hwnd, {
    required bool browser,
    bool offscreen = false,
  }) async => (options: const <String>[], browserList: false);
  @override
  Future<bool?> scrollList(int hwnd, {required bool browser}) async => false;
  @override
  Future<String?> readText(int hwnd) async => null;
  @override
  Future<GaiaPointedControl?> controlAt(
    GaiaForegroundWindow window,
    ({int x, int y}) at,
  ) async => null;
  @override
  bool modifiersDown() => false;
  @override
  bool escapeDown() => escape;
  @override
  int lastInput() => 0;
  @override
  bool watchInput(bool on) => on;
  @override
  Duration? sinceUserSwitch() => null;
  @override
  void moveCursor(int x, int y) {}
  @override
  ({int x, int y}) cursorAt() => (x: 0, y: 0);
  @override
  bool get buttonsSwapped => false;
  @override
  int send(List<GaiaInputEvent> events) {
    sent.addAll(events);
    return events.length;
  }

  @override
  List<GaiaListedWindow> listWindows() => [
    (
      window: _window,
      minimized: false,
      frame: (left: 0, top: 0, width: 800, height: 600),
    ),
  ];
  @override
  Future<List<({String name, String id})>> startApps() async => [
    (name: 'Notepad', id: r'C:\Windows\notepad.exe'),
  ];
  @override
  Future<({int pid, String? exe})> launch(String file) async =>
      (pid: 0, exe: null);
  @override
  bool running(int pid) => false;
  @override
  Map<int, int> processParents() => const {};
  @override
  Set<String> appIdsOf(GaiaForegroundWindow window) => const {};
  @override
  ({String? exe, String? appId}) handler(
    String assoc, {
    required bool protocol,
  }) => (exe: null, appId: null);
  @override
  String? startAppTarget(String id) => null;
  @override
  String? shortcutTarget(String path) => null;
  @override
  bool minimized(int hwnd) => false;
  @override
  void restore(int hwnd) {}
  @override
  void minimize(int hwnd) {}
  @override
  void maximize(int hwnd) {}
  @override
  Future<bool> place(
    int hwnd, {
    int? left,
    int? top,
    int? width,
    int? height,
  }) async => true;
  @override
  void close(int hwnd) {}
  @override
  bool elevatedAboveGaia(int pid) => false;
  @override
  Future<bool> writeClipboard(String text) async => true;
  @override
  GaiaSavedClipboard? saveClipboard() => (formats: [], private: false);
  @override
  void restoreClipboard(GaiaSavedClipboard saved) {}
  @override
  Future<void> pumped(
    int hwnd, {
    required int times,
    required Duration limit,
  }) async {}
}

class _Companion {
  _Companion(this.pipe, this.pid) {
    pipe
      ..onEvent = (event, params) {
        events.add('$event ${params.values.join(' ')}');
      }
      ..onRequest = (method, params) async {
        requests.add(method);
        if (method == 'stop') stopWhy = params['why'] as String?;
        return replies[method];
      };
  }

  final FakeGaiaPipe pipe;
  final int pid;

  /// What each request is answered with; null when absent.
  final replies = <String, Object?>{};
  final events = <String>[];
  final requests = <String>[];
  String? stopWhy;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MemoryFileSystem fs;
  late FakeGaiaPipe pipe;
  late List<_Companion> companions;
  late List<int> killed;
  late AppDatabase db;
  late List<String> toasts;

  tearDown(() => db.close());

  setUp(() {
    fs = MemoryFileSystem();
    pipe = FakeGaiaPipe.main();
    companions = [];
    killed = [];
    db = AppDatabase.inMemory();
    toasts = [];
    pipe.onLaunch = (end, pid) => companions.add(_Companion(end, pid));
  });

  /// Every screen capture the host took, by path.
  late List<String> captured;
  setUp(() => captured = []);

  /// The window in front when a hotkey comes, and what UI Automation reads
  /// of it.
  GaiaForegroundWindow? foreground;
  GaiaWindowUia uia = (url: null, selection: null);
  setUp(() {
    foreground = null;
    uia = (url: null, selection: null);
  });

  /// Each time the split hotkey moved a window.
  late List<({int hwnd, bool below, bool gaiaRight})> splits;
  setUp(() => splits = []);

  /// Each Ctrl+C fallback, by the exe it was sent to, and what it got.
  late List<String> copies;
  String? copied;

  /// Holds each copy until completed, when set.
  Completer<void>? copyGate;
  setUp(() {
    copies = [];
    copied = null;
    copyGate = null;
  });

  /// The window under the cursor, what's read of its control, and each
  /// control a crop was taken of.
  GaiaCursorTarget? underCursor;
  GaiaPointedControl? pointedControl;
  late List<GaiaScreenRect> controlCrops;
  setUp(() {
    underCursor = null;
    pointedControl = null;
    controlCrops = [];
  });

  /// Holds an `os_*` read until completed, when set.
  Completer<void>? osGate;
  setUp(() => osGate = null);

  /// What the `os_*` actions send, and each label the border was given.
  late _ControlBackend controlBackend;
  late List<String?> borders;
  late List<int> borderAccents;
  setUp(() {
    controlBackend = _ControlBackend();
    borders = [];
    borderAccents = [];
  });

  GaiaHost newHost() => GaiaHost(
    osReads: GaiaOsReads(
      companionPid: () => 1,
      exclusions: () => const [],
      vaultUnlocked: () => false,
      target: (_) => (
        hwnd: 7,
        pid: 70,
        exe: 'notepad',
        app: 'Notepad',
        title: 'notes.txt',
        console: false,
      ),
      scan:
          (
            window, {
            required browser,
            region,
            matching,
            types,
            offscreen = false,
            pageOnly = false,
          }) async {
            await osGate?.future;
            return (
              url: null,
              tree: matching == 'Inbox' ? '' : 'Button "Save"',
              cut: false,
              sensitive: const <({int left, int top, int right, int bottom})>[],
              unjudged: const <({int left, int top, int right, int bottom})>[],
              matches: const <GaiaControlMatch>[],
              controls: 1,
              hasDocument: false,
              sensitiveFocused: false,
              anyFocused: false,
              editableFocused: false,
            );
          },
    ),
    osControl: GaiaOsControl(
      companionPid: () => 1,
      exclusions: () => const [],
      vaultUnlocked: () => false,
      backend: controlBackend,
      settle: Duration.zero,
    ),
    showBorder: (label, accent, done) async {
      // A turn's last word, before the border fades.
      borders.add(done ? 'done: $label' : label);
      borderAccents.add(accent);
    },
    cursorTarget: () => underCursor,
    readControl: (target) async => pointedControl,
    captureControl: (path, target, control) async {
      controlCrops.add(control);
      return path;
    },
    pipe: pipe,
    abortFlag: () async => fs.file('gaia_aborted'),
    autoConsent: () async => fs.file('gaia_auto_consent'),
    killCompanion: (pid) async => killed.add(pid),
    captureDirectory: () => fs.directory('captures').create(),
    captureScreen: (path) async {
      captured.add(path);
      return (path: path, left: -1920, top: 0, width: 1920, height: 1080);
    },
    foregroundWindow: () => foreground,
    readUia: (window, {required selection}) async => uia,
    splitWindows: (hwnd, {required below, required gaiaRight}) {
      splits.add((hwnd: hwnd, below: below, gaiaRight: gaiaRight));
      return (left: 0, top: 0, width: 960, height: 1040);
    },
    copySelection: (window) async {
      copies.add(window.exe);
      await copyGate?.future;
      return copied;
    },
  );

  /// Starts a host and runs [body] in fake time.
  void run(
    void Function(FakeAsync async, GaiaHost host) body, {
    bool show = false,
    GaiaMedia? media,
    GaiaExecutor? executor,
    GaiaMemories? memories,
    Future<void> Function(String word)? addWord,
    GaiaBeaconService? beacon,
    GaiaPower? power,
    bool vaultUnlocked = false,
    Map<String, String> Function()? voyagerHotkeys,
  }) {
    fakeAsync((async) {
      final host = newHost();
      host.start(registerHotkeys: false, show: show);
      host.attach(
        vaultUnlocked: () => vaultUnlocked,
        voyagerHotkeys: voyagerHotkeys,
        repository: DriftGaiaRepository(db),
        deviceId: 'laptop',
        toast: (chatId, title, body, {btwId}) =>
            toasts.add('$chatId $title $body'),
        media: media,
        executor: executor,
        memories: memories,
        addWord: addWord,
        beacon: beacon,
        power: power,
      );
      async.flushMicrotasks();
      body(async, host);
    });
  }

  /// The latest companion connects and says hello; returns hello's reply.
  Map<String, Object?> connect(FakeAsync async) {
    final companion = companions.last;
    companion.pipe.connect();
    async.flushMicrotasks();
    Object? reply;
    companion.pipe.request('hello').then((value) => reply = value);
    // A pending hotkey follows the reply on a zero timer.
    async.elapse(Duration.zero);
    return (reply! as Map).cast<String, Object?>();
  }

  Object? request(
    FakeAsync async,
    String method, [
    Map<String, Object?>? params,
  ]) {
    Object? result;
    Object? error;
    companions.last.pipe
        .request(method, params)
        .then((value) => result = value, onError: (Object e) => error = e);
    async.flushMicrotasks();
    if (error != null) throw error!;
    return result;
  }

  group('launching', () {
    test('the companion launches 5 s after start, not on the startup path', () {
      run((async, _) {
        async.elapse(const Duration(milliseconds: 4900));
        expect(pipe.launches, isEmpty);
        async.elapse(const Duration(milliseconds: 200));
        expect(pipe.launches, hasLength(1));
      });
    });

    test('show launches at once, and opens the Gaia window after hello', () {
      run(show: true, (async, _) {
        expect(pipe.launches, hasLength(1));
        connect(async);
        expect(companions.single.events, ['hotkey window']);
      });
    });

    test(
      'a hotkey with no companion launches one, and arrives after hello',
      () {
        run((async, host) {
          host.onHotkey(GaiaHotkey.small);
          async.flushMicrotasks();
          expect(pipe.launches, hasLength(1));
          connect(async);
          expect(companions.single.events, ['hotkey small false']);
        });
      },
    );

    test('full screen goes to the companion as a hotkey', () {
      run(show: true, (async, host) {
        connect(async);
        host.onHotkey(GaiaHotkey.fullScreen, pressed: true);
        async.flushMicrotasks();
        expect(companions.single.events.last, 'hotkey fullScreen true');
      });
    });

    GaiaForegroundWindow windowOf(int hwnd, int pid) => (
      hwnd: hwnd,
      pid: pid,
      exe: 'app',
      app: 'App',
      title: '',
      console: false,
    );

    test('split moves the window in front, then sends Gaia its half', () {
      run(show: true, (async, host) {
        connect(async);
        foreground = windowOf(5, 77);
        host.onHotkey(GaiaHotkey.split);
        async.flushMicrotasks();
        expect(splits, [(hwnd: 5, below: false, gaiaRight: false)]);
        expect(companions.single.events, contains('split 0 0 960 1040'));
      });
    });

    test('aborted, split moves nothing and the companion says why', () {
      run(show: true, (async, host) {
        connect(async);
        host.onHotkey(GaiaHotkey.abort);
        async.flushMicrotasks();
        foreground = windowOf(5, 77);
        host.onHotkey(GaiaHotkey.split);
        async.flushMicrotasks();
        expect(splits, isEmpty);
        expect(companions.single.events, contains('refused aborted'));
      });
    });

    test('mid-crop, split moves nothing and goes on to cancel the crop', () {
      run(show: true, (async, host) {
        connect(async);
        companions.single.pipe.notify('cropping', {'active': true});
        async.flushMicrotasks();
        foreground = windowOf(9, companions.single.pid);
        host.onHotkey(GaiaHotkey.split);
        async.flushMicrotasks();
        expect(splits, isEmpty);
        expect(companions.single.events, contains('hotkey split'));
        companions.single.pipe.notify('cropping', {'active': false});
        async.flushMicrotasks();
        host.onHotkey(GaiaHotkey.split);
        async.flushMicrotasks();
        expect(splits, [(hwnd: 9, below: true, gaiaRight: false)]);
      });
    });

    test('split over Gaia moves the window under it', () {
      run(show: true, (async, host) {
        connect(async);
        foreground = windowOf(9, companions.single.pid);
        host.onHotkey(GaiaHotkey.split);
        async.flushMicrotasks();
        expect(splits, [(hwnd: 9, below: true, gaiaRight: false)]);
      });
    });

    test('split follows the side setting', () {
      run(show: true, (async, host) {
        connect(async);
        DriftGaiaRepository(
          db,
        ).upsertSettings(GaiaSettings.initial().copyWith(splitGaiaRight: true));
        async.flushMicrotasks();
        foreground = windowOf(5, 77);
        host.onHotkey(GaiaHotkey.split);
        async.flushMicrotasks();
        expect(splits.single.gaiaRight, isTrue);
      });
    });

    test('a hotkey goes straight to a connected companion', () {
      run(show: true, (async, host) {
        connect(async);
        host.onHotkey(GaiaHotkey.large);
        async.flushMicrotasks();
        expect(companions.single.events, [
          'hotkey window',
          'hotkey large false',
        ]);
      });
    });

    test('failed launches retry after 2 s, doubling up to a minute', () {
      pipe.failLaunch = true;
      run(show: true, (async, _) {
        final gaps = <int>[];
        var last = async.elapsed;
        while (gaps.length < 7) {
          final attempts = pipe.startAttempts;
          while (pipe.startAttempts == attempts) {
            async.elapse(const Duration(seconds: 1));
          }
          gaps.add((async.elapsed - last).inSeconds);
          last = async.elapsed;
        }
        expect(gaps, [2, 4, 8, 16, 32, 60, 60]);
      });
    });

    test('a companion that exits before connecting is relaunched', () {
      run(show: true, (async, _) {
        pipe.disconnect();
        async.elapse(const Duration(seconds: 2));
        expect(pipe.launches, hasLength(2));
      });
    });

    test('the backoff starts over once a companion connects', () {
      pipe.failLaunch = true;
      run(show: true, (async, _) {
        async.elapse(const Duration(seconds: 2 + 4 + 8));
        expect(pipe.startAttempts, 4);
        pipe.failLaunch = false;
        async.elapse(const Duration(seconds: 16));
        connect(async);

        companions.single.pipe.disconnect();
        async.elapse(const Duration(seconds: 2));
        expect(pipe.launches, hasLength(2));
      });
    });

    test('after shutdown a lost companion is not relaunched', () {
      run(show: true, (async, host) {
        connect(async);
        host.shutdown();
        async.elapse(const Duration(minutes: 2));
        expect(pipe.launches, hasLength(1));
      });
    });
  });

  group('a lost companion and the beacon', () {
    late FakeFirebaseFirestore firestore;
    late GaiaBeaconService beacon;

    setUp(() async {
      final dir = await Directory.systemTemp.createTemp('gaia_host');
      addTearDown(() => dir.delete(recursive: true));
      firestore = FakeFirebaseFirestore();
      beacon = GaiaBeaconService(
        firestore: firestore,
        deviceId: 'laptop',
        name: 'LAPTOP',
        adapters: const [],
        trust: GaiaTrustStore(File(p.join(dir.path, 'trusted.json'))),
        commandLog: await GaiaCommandLog.load(
          file: File(p.join(dir.path, 'commands.log')),
        ),
      );
    });

    Map<String, dynamic>? read(FakeAsync async, String path) {
      Map<String, dynamic>? data;
      firestore.doc('users/u/$path').get().then((doc) => data = doc.data());
      async.flushMicrotasks();
      return data;
    }

    void running(FakeAsync async) {
      unawaited(beacon.setUser('u'));
      async.flushMicrotasks();
      connect(async);
      companions.last.pipe.notify('runs', {
        'runs': [
          {'chatId': 'c1', 'title': 'Hi'},
        ],
      });
      async.flushMicrotasks();
      beacon.takeLease('c1');
      async.flushMicrotasks();
      expect(read(async, 'gaia_beacons/laptop')!['runs'], hasLength(1));
      expect(read(async, 'gaia_leases/c1'), isNotNull);
    }

    test('its runs stop being advertised, and their leases go', () {
      run(show: true, beacon: beacon, (async, host) {
        running(async);
        companions.last.pipe.disconnect();
        async.flushMicrotasks();
        expect(read(async, 'gaia_beacons/laptop')!['runs'], isEmpty);
        expect(read(async, 'gaia_leases/c1'), isNull);
        host.shutdown();
        async.elapse(const Duration(seconds: 3));
      });
    });

    test('quitting leaves the beacon offline', () {
      run(show: true, beacon: beacon, (async, host) {
        running(async);
        host.shutdown();
        async.elapse(const Duration(seconds: 3));
        expect(read(async, 'gaia_beacons/laptop')!['heartbeatAt'], 0);
      });
    });
  });

  group('the Status tab (GAIA_SETTINGS_HLD.md §3.3)', () {
    late FakeFirebaseFirestore firestore;
    late GaiaBeaconService beacon;
    late GaiaPower power;
    final phoneKey = base64Encode(List.filled(32, 7));

    setUp(() async {
      final dir = await Directory.systemTemp.createTemp('gaia_host');
      addTearDown(() => dir.delete(recursive: true));
      firestore = FakeFirebaseFirestore();
      beacon = GaiaBeaconService(
        firestore: firestore,
        deviceId: 'laptop',
        name: 'LAPTOP',
        adapters: const [],
        trust: GaiaTrustStore(fs.file('trusted.json')),
        commandLog: await GaiaCommandLog.load(
          file: File(p.join(dir.path, 'commands.log')),
        ),
      );
      power = GaiaPower(
        stateFile: () async => fs.file('mode.json'),
        readLidAc: () async => 1,
        writeLidAc: (_) async {},
        onBattery: () => false,
        dryRun: true,
      );
    });

    DocumentReference<Map<String, dynamic>> deviceDoc() =>
        firestore.doc('users/u/gaia_devices/phone');

    Map<String, dynamic>? read(FakeAsync async) {
      Map<String, dynamic>? data;
      deviceDoc().get().then((doc) => data = doc.data());
      async.flushMicrotasks();
      return data;
    }

    void signIn(FakeAsync async) {
      unawaited(beacon.setUser('u'));
      async.flushMicrotasks();
      deviceDoc().set({
        'name': 'Pixel',
        'publicKey': phoneKey,
        'platform': 'android',
        'requestedAt': 1,
      });
      async.flushMicrotasks();
    }

    int statusEvents() =>
        companions.last.events.where((e) => e.startsWith('status')).length;

    test('watching answers with the beacons, devices and beacon mode, then '
        'sends each change, until it stops', () {
      run(show: true, beacon: beacon, power: power, (async, host) {
        signIn(async);
        connect(async);
        // Nothing is sent before the tab shows.
        deviceDoc().update({'name': 'Pixel 9'});
        async.flushMicrotasks();
        expect(statusEvents(), 0);

        final status = GaiaStatus.fromJson(
          request(async, 'watchStatus', {'on': true})! as Map,
        );
        expect(host.statusWatched, isTrue);
        expect(status.signedIn, isTrue);
        expect(status.thisDevice, 'laptop');
        expect(status.beacons.single.name, 'LAPTOP');
        expect(status.devices.single.device.name, 'Pixel 9');
        expect(status.devices.single.trusted, isFalse);
        expect(status.beaconMode, isFalse);

        deviceDoc().update({'name': 'Pixel 10'});
        async.flushMicrotasks();
        expect(statusEvents(), 1);
        request(async, 'setBeaconMode', {'on': true});
        async.flushMicrotasks();
        expect(power.beaconMode.value, isTrue);
        expect(statusEvents(), greaterThan(1));
        final sent = statusEvents();

        expect(request(async, 'watchStatus', {'on': false}), isNull);
        expect(host.statusWatched, isFalse);
        deviceDoc().update({'name': 'Pixel 11'});
        request(async, 'setBeaconMode', {'on': false});
        async.flushMicrotasks();
        expect(statusEvents(), sent);
        host.shutdown();
        async.elapse(const Duration(seconds: 3));
      });
    });

    test('a companion that goes stops the watch', () {
      run(show: true, beacon: beacon, (async, host) {
        signIn(async);
        connect(async);
        request(async, 'watchStatus', {'on': true});
        companions.last.pipe.disconnect();
        async.flushMicrotasks();
        expect(host.statusWatched, isFalse);
        host.shutdown();
        async.elapse(const Duration(seconds: 3));
      });
    });

    test('signed out, it says so; with no power, no beacon mode', () {
      run(show: true, beacon: beacon, (async, host) {
        connect(async);
        final status = GaiaStatus.fromJson(
          request(async, 'watchStatus', {'on': true})! as Map,
        );
        expect(status.signedIn, isFalse);
        expect(status.beacons, isEmpty);
        expect(status.beaconMode, isNull);
        expect(
          () => request(async, 'setBeaconMode', {'on': true}),
          throwsA(isA<GaiaPipeException>()),
        );
        host.shutdown();
        async.elapse(const Duration(seconds: 3));
      });
    });

    test('pairing or revoking on the Gaia page has the companion read the '
        'queue again', () {
      run(show: true, beacon: beacon, (async, host) {
        signIn(async);
        connect(async);
        int notices() =>
            companions.last.events.where((e) => e.startsWith('queue')).length;
        final before = notices();
        unawaited(beacon.trustDevice(beacon.devices.value.single));
        async.flushMicrotasks();
        final paired = notices();
        expect(paired, greaterThan(before));
        unawaited(beacon.revokeDevice(beacon.devices.value.single));
        async.flushMicrotasks();
        expect(notices(), greaterThan(paired));
        host.shutdown();
        async.elapse(const Duration(seconds: 3));
      });
    });

    test('pair, only with the key whose code was checked; revoke; remove', () {
      run(show: true, beacon: beacon, (async, host) {
        signIn(async);
        connect(async);
        request(async, 'watchStatus', {'on': true});
        // The device asked again meanwhile, with another key.
        expect(
          () => request(async, 'pairDevice', {
            'deviceId': 'phone',
            'publicKey': base64Encode(List.filled(32, 8)),
          }),
          throwsA(
            isA<GaiaPipeException>().having(
              (e) => e.message,
              'message',
              contains('new code'),
            ),
          ),
        );
        expect(read(async)!['trustedBy'], isNull);

        request(async, 'pairDevice', {
          'deviceId': 'phone',
          'publicKey': phoneKey,
        });
        async.flushMicrotasks();
        expect((read(async)!['trustedBy'] as Map).keys, ['laptop']);
        expect(beacon.trusts(beacon.devices.value.single), isTrue);
        expect(statusEvents(), greaterThan(0));

        request(async, 'revokeDevice', {'deviceId': 'phone'});
        async.flushMicrotasks();
        expect(read(async)!['revokedAt'], isNotNull);
        // Revoked for good: pairing it again is refused.
        expect(
          () => request(async, 'pairDevice', {
            'deviceId': 'phone',
            'publicKey': phoneKey,
          }),
          throwsA(isA<GaiaPipeException>()),
        );

        request(async, 'forgetDevice', {'deviceId': 'phone'});
        async.flushMicrotasks();
        expect(read(async), isNull);
        expect(
          () => request(async, 'revokeDevice', {'deviceId': 'phone'}),
          throwsA(
            isA<GaiaPipeException>().having(
              (e) => e.message,
              'message',
              'That device is gone.',
            ),
          ),
        );
        host.shutdown();
        async.elapse(const Duration(seconds: 3));
      });
    });
  });

  group('chats', () {
    final chat = GaiaChat(
      id: 'c1',
      title: 'Hi',
      createdAt: DateTime.utc(2026, 10, 24),
      updatedAt: DateTime.utc(2026, 10, 24),
      lastMessageAt: DateTime.utc(2026, 10, 24),
    );
    GaiaMessage streaming() => GaiaMessage(
      id: 'm1',
      chatId: 'c1',
      seq: 1,
      role: GaiaMessageRole.assistant,
      parts: const [GaiaTextPart('so far')],
      status: GaiaMessageStatus.streaming,
      createdAt: DateTime.utc(2026, 10, 24, 1),
      updatedAt: DateTime.utc(2026, 10, 24, 1),
    );
    String status(FakeAsync async) {
      final list = request(async, 'messages', {'chatId': 'c1'})! as List;
      return (list.single as Map)['status']! as String;
    }

    test('are kept across companions', () {
      run(show: true, (async, _) {
        connect(async);
        request(async, 'putChat', {'chat': chat.toJson()});
        request(async, 'putMessage', {
          'message': streaming()
              .copyWith(status: GaiaMessageStatus.complete)
              .toJson(),
        });
        companions.last.pipe.disconnect();
        async.elapse(const Duration(seconds: 2));
        connect(async);

        final chats = request(async, 'chats')! as List;
        expect((chats.single as Map)['id'], 'c1');
        expect(status(async), 'complete');
      });
    });

    test("a lost companion's streaming replies end interrupted", () {
      run(show: true, (async, _) {
        connect(async);
        request(async, 'putChat', {'chat': chat.toJson()});
        request(async, 'putMessage', {'message': streaming().toJson()});
        companions.last.pipe.disconnect();
        async.elapse(const Duration(seconds: 2));
        connect(async);
        expect(status(async), 'interrupted');
      });
    });

    test(
      'deleteChat takes a chat off the list; restoreChat brings it back',
      () {
        run(show: true, (async, _) {
          connect(async);
          request(async, 'putChat', {'chat': chat.toJson()});
          final deleted =
              request(async, 'deleteChat', {'chatId': 'c1'})! as Map;
          expect(request(async, 'chats'), isEmpty);
          request(async, 'restoreChat', {
            'chatId': 'c1',
            'mediaDeletedAt': deleted['mediaDeletedAt'],
          });
          final chats = request(async, 'chats')! as List;
          expect((chats.single as Map)['id'], 'c1');
        });
      },
    );

    test('setPinned pins and unpins a chat', () {
      run(show: true, (async, _) {
        connect(async);
        request(async, 'putChat', {'chat': chat.toJson()});
        bool pinned() =>
            ((request(async, 'chats')! as List).single as Map)['pinned'] ==
            true;

        request(async, 'setPinned', {'chatId': 'c1', 'pinned': true});
        expect(pinned(), isTrue);
        request(async, 'setPinned', {'chatId': 'c1', 'pinned': false});
        expect(pinned(), isFalse);
      });
    });

    test('deleteChat deletes a chat whose images could not be taken off', () {
      run(show: true, media: _FailingMedia(), (async, _) {
        connect(async);
        request(async, 'putChat', {'chat': chat.toJson()});
        final deleted = request(async, 'deleteChat', {'chatId': 'c1'})! as Map;
        expect(deleted['mediaDeletedAt'], isNull);
        expect(request(async, 'chats'), isEmpty);
      });
    });

    test('an unknown request is refused', () {
      run(show: true, (async, _) {
        connect(async);
        expect(() => request(async, 'nope'), throwsA(isA<GaiaPipeException>()));
      });
    });
  });

  group('memories (§11)', () {
    test('remember and the curator are refused while aborted, whatever the '
        'companion sends, in words the user can read', () {
      fs.file('gaia_aborted').writeAsStringSync('2026-10-30');
      final repository = DriftGaiaRepository(db);
      run(show: true, memories: GaiaMemories(repository), (async, host) {
        connect(async);
        Object? error;
        try {
          request(async, 'remember', {'chatId': null, 'text': 'I like tea'});
        } catch (caught) {
          error = caught;
        }
        expect(
          (error! as GaiaPipeException).message,
          'Gaia is aborted. Rearm to save memories.',
        );
        expect(
          () => request(async, 'curated', {
            'chatId': 'c1',
            'seq': 3,
            'memories': [
              {'text': 'I like coffee', 'tags': <String>[]},
            ],
          }),
          throwsA(isA<GaiaPipeException>()),
        );
        repository.listMemories().then((list) => expect(list, isEmpty));
        async.flushMicrotasks();

        request(async, 'rearm');
        final saved =
            request(async, 'remember', {'chatId': null, 'text': 'I like tea'})!
                as Map;
        expect((saved['saved'], saved['project']), (true, false));
        expect(saved['memoryId'], isA<String>());
      });
    });

    test('/remember --pin of one only proposed says it is not pinned', () {
      final repository = DriftGaiaRepository(db);
      final memories = GaiaMemories(repository);
      run(show: true, memories: memories, (async, host) {
        connect(async);
        memories.propose('c1', {'text': 'I like tea'});
        async.flushMicrotasks();
        final reply =
            request(async, 'remember', {
                  'chatId': null,
                  'text': 'I like tea',
                  'pin': true,
                })!
                as Map;
        expect(reply['saved'], isFalse);
        expect(reply['pinFailed'], contains('memory inbox'));
      });
    });

    test('a card pinned and merged into an active memory pins that one', () {
      final repository = DriftGaiaRepository(db);
      final memories = GaiaMemories(repository);
      run(show: true, memories: memories, (async, host) {
        connect(async);
        request(async, 'remember', {'chatId': null, 'text': 'I like tea'});
        late GaiaMemory proposed;
        memories
            .propose('c1', {'text': 'I like coffee'})
            .then((p) => proposed = p.memory!);
        async.flushMicrotasks();
        final reply =
            request(async, 'decideMemory', {
                  'memoryId': proposed.id,
                  'chatId': 'c1',
                  'accept': true,
                  'text': 'i like TEA',
                  'pin': true,
                })!
                as Map;
        expect(reply['pinFailed'], isNull);
        late List<GaiaMemory> list;
        repository.listMemories().then((all) => list = all);
        async.flushMicrotasks();
        expect(
          [
            for (final memory in list)
              if (memory.pinned) memory.text,
          ],
          ['I like tea'],
        );
      });
    });
  });

  group('can see screen (§15.6)', () {
    final now = DateTime.utc(2026, 11, 1);
    Map<String, Object?> chat({Map<String, GaiaGrant> grants = const {}}) =>
        GaiaChat(
          id: 'c1',
          title: 'A chat',
          createdAt: now,
          updatedAt: now,
          lastMessageAt: now,
          grants: grants,
        ).toJson();
    Map<String, Object?> osRead = const {};
    setUp(() {
      osRead = const {
        'chatId': 'c1',
        'tool': 'os_read_screen',
        'arguments': <String, Object?>{},
      };
    });
    Matcher refused(String words) => throwsA(
      isA<GaiaPipeException>().having(
        (error) => error.message,
        'message',
        contains(words),
      ),
    );

    test('off by default, and the read refuses', () {
      run(show: true, (async, host) {
        connect(async);
        request(async, 'putChat', {'chat': chat()});
        expect(
          () => request(async, 'osRead', osRead),
          refused('can see screen'),
        );
      });
    });

    test('on, the chat reads; off again, it refuses', () {
      run(show: true, (async, host) {
        connect(async);
        request(async, 'putChat', {'chat': chat()});
        request(async, 'setSeeScreen', {'chatId': 'c1', 'on': true});
        final read = request(async, 'osRead', osRead)! as Map;
        expect(read['text'], contains('Button "Save"'));
        request(async, 'setSeeScreen', {'chatId': 'c1', 'on': false});
        expect(
          () => request(async, 'osRead', osRead),
          refused('can see screen'),
        );
      });
    });

    test("another device's grant does nothing here", () {
      run(show: true, (async, host) {
        connect(async);
        request(async, 'putChat', {
          'chat': chat(grants: {'phone': GaiaGrant(seeScreen: true, at: now)}),
        });
        expect(
          () => request(async, 'osRead', osRead),
          refused('can see screen'),
        );
      });
    });

    test('Abort revokes it, and Re-arm leaves it off', () {
      run(show: true, (async, host) {
        connect(async);
        request(async, 'putChat', {'chat': chat()});
        request(async, 'setSeeScreen', {'chatId': 'c1', 'on': true});
        host.onHotkey(GaiaHotkey.abort);
        async.flushMicrotasks();
        expect(() => request(async, 'osRead', osRead), refused('aborted'));
        expect(
          () => request(async, 'setSeeScreen', {'chatId': 'c1', 'on': true}),
          refused('aborted'),
        );
        request(async, 'rearm');
        expect(
          () => request(async, 'osRead', osRead),
          refused('can see screen'),
        );
        // It can be turned back on, per chat.
        request(async, 'setSeeScreen', {'chatId': 'c1', 'on': true});
        expect(request(async, 'osRead', osRead), isA<Map>());
      });
    });

    test('Abort during a read keeps what it got from the agent', () {
      run(show: true, (async, host) {
        connect(async);
        request(async, 'putChat', {'chat': chat()});
        request(async, 'setSeeScreen', {'chatId': 'c1', 'on': true});
        final gate = osGate = Completer<void>();
        Object? answer;
        Object? failure;
        companions.single.pipe
            .request('osRead', osRead)
            .then((value) => answer = value, onError: (e) => failure = e);
        async.flushMicrotasks();
        host.onHotkey(GaiaHotkey.abort);
        async.flushMicrotasks();
        gate.complete();
        async.flushMicrotasks();
        expect(answer, isNull);
        expect((failure! as GaiaPipeException).message, contains('aborted'));
      });
    });

    group('a read waiting on the screen', () {
      const waiting = {
        'chatId': 'c1',
        'tool': 'os_read_screen',
        'arguments': {'until': 'Inbox', 'timeout': 30},
      };

      test('stops at Abort', () {
        run(show: true, (async, host) {
          connect(async);
          request(async, 'putChat', {'chat': chat()});
          request(async, 'setSeeScreen', {'chatId': 'c1', 'on': true});
          Object? failure;
          companions.single.pipe
              .request('osRead', waiting)
              .catchError((Object e) => failure = e);
          async.elapse(const Duration(seconds: 2));
          expect(failure, isNull);
          host.onHotkey(GaiaHotkey.abort);
          async.elapse(const Duration(seconds: 1));
          expect((failure! as GaiaPipeException).message, contains('aborted'));
        });
      });

      test('stops when can see screen goes off', () {
        run(show: true, (async, host) {
          connect(async);
          request(async, 'putChat', {'chat': chat()});
          request(async, 'setSeeScreen', {'chatId': 'c1', 'on': true});
          Object? failure;
          companions.single.pipe
              .request('osRead', waiting)
              .catchError((Object e) => failure = e);
          async.elapse(const Duration(seconds: 2));
          request(async, 'setSeeScreen', {'chatId': 'c1', 'on': false});
          async.elapse(const Duration(seconds: 1));
          expect(
            (failure! as GaiaPipeException).message,
            contains('can see screen'),
          );
        });
      });
    });

    test('turning it off during a read does too', () {
      run(show: true, (async, host) {
        connect(async);
        request(async, 'putChat', {'chat': chat()});
        request(async, 'setSeeScreen', {'chatId': 'c1', 'on': true});
        final gate = osGate = Completer<void>();
        Object? failure;
        companions.single.pipe
            .request('osRead', osRead)
            .catchError((Object e) => failure = e);
        async.flushMicrotasks();
        request(async, 'setSeeScreen', {'chatId': 'c1', 'on': false});
        gate.complete();
        async.flushMicrotasks();
        expect(
          (failure! as GaiaPipeException).message,
          contains('can see screen'),
        );
      });
    });

    group('can control (§15.6)', () {
      const plan = {
        'chatId': 'c1',
        'cardId': 'card',
        'tool': 'os_key',
        'arguments': {'keys': 'A'},
      };
      const go = {'chatId': 'c1', 'cardId': 'card', 'once': true};

      /// The companion says which chats' turns are running.
      void turns(FakeAsync async, List<String> chats) {
        companions.single.pipe.notify('runs', {
          'runs': [
            for (final chatId in chats) {'chatId': chatId, 'title': ''},
          ],
        });
        async.flushMicrotasks();
      }

      test('off by default, and a plan refuses', () {
        run(show: true, (async, host) {
          connect(async);
          request(async, 'putChat', {'chat': chat()});
          expect(() => request(async, 'osPlan', plan), refused('can control'));
          expect(controlBackend.sent, isEmpty);
        });
      });

      test('on, a plan runs; the border shows while its turn uses the '
          'screen, and says when it is done', () {
        run(show: true, (async, host) {
          connect(async);
          request(async, 'putChat', {'chat': chat()});
          expect(borders.last, isNull);
          request(async, 'setCanControl', {'chatId': 'c1', 'on': true});
          // Nothing at rest.
          expect(borders.last, isNull);
          turns(async, ['c1']);
          expect(borders.last, isNull);
          final card = request(async, 'osPlan', plan)! as Map;
          async.flushMicrotasks();
          expect(borders.last, 'Gaia is in control: A chat');
          expect(card['app'], 'Notepad');
          expect(controlBackend.sent, isEmpty);
          final result = request(async, 'osRun', go)! as Map;
          expect(result['ran'], 1);
          expect(controlBackend.sent, hasLength(2));
          turns(async, []);
          expect(borders.last, "done: Gaia's done · A chat");
          final shown = borders.length;
          // Gone already: nothing more to say.
          request(async, 'setCanControl', {'chatId': 'c1', 'on': false});
          expect(borders, hasLength(shown));
        });
      });

      test('the grant turned off mid-turn takes the border, with no last '
          'word', () {
        run(show: true, (async, host) {
          connect(async);
          request(async, 'putChat', {'chat': chat()});
          request(async, 'setCanControl', {'chatId': 'c1', 'on': true});
          turns(async, ['c1']);
          request(async, 'osPlan', plan);
          async.flushMicrotasks();
          expect(borders.last, 'Gaia is in control: A chat');
          request(async, 'setCanControl', {'chatId': 'c1', 'on': false});
          expect(borders.last, isNull);
          turns(async, []);
          expect(borders.last, isNull);
        });
      });

      test('the grants are separate', () {
        run(show: true, (async, host) {
          connect(async);
          request(async, 'putChat', {'chat': chat()});
          request(async, 'setCanControl', {'chatId': 'c1', 'on': true});
          expect(() => request(async, 'osRead', osRead), refused('can see'));
          request(async, 'setSeeScreen', {'chatId': 'c1', 'on': true});
          expect(request(async, 'osRead', osRead), isA<Map>());
          // Setting one kept the other.
          expect(request(async, 'osPlan', plan), isA<Map>());
        });
      });

      test("another device's grant does nothing here", () {
        run(show: true, (async, host) {
          connect(async);
          request(async, 'putChat', {
            'chat': chat(
              grants: {
                'phone': GaiaGrant(seeScreen: true, canControl: true, at: now),
              },
            ),
          });
          expect(() => request(async, 'osPlan', plan), refused('can control'));
          expect(borders.last, isNull);
        });
      });

      test('the border follows a change that came by sync, not the pipe', () {
        run(show: true, (async, host) {
          connect(async);
          request(async, 'putChat', {'chat': chat()});
          final repository = DriftGaiaRepository(db);
          void write(GaiaChat written) {
            repository.upsertChat(written);
            async.flushMicrotasks();
            async.elapse(const Duration(milliseconds: 300));
            async.flushMicrotasks();
          }

          final on = GaiaChat.fromJson(
            chat(
              grants: {
                'laptop': GaiaGrant(
                  seeScreen: false,
                  canControl: true,
                  at: now,
                ),
              },
            ),
          );
          write(on);
          expect(borders.last, isNull);
          turns(async, ['c1']);
          request(async, 'osPlan', plan);
          async.flushMicrotasks();
          expect(borders.last, 'Gaia is in control: A chat');
          final shown = borders.length;
          // Nothing the border says changed: its windows are left alone.
          write(on.copyWith(pinned: true));
          expect(borders, hasLength(shown));
          write(on.copyWith(title: 'Renamed'));
          expect(borders.last, 'Gaia is in control: Renamed');
          write(on.copyWith(deletedAt: now));
          expect(borders.last, isNull);
        });
      });

      test(
        'Abort revokes it and takes the border, and Re-arm leaves it off',
        () {
          run(show: true, (async, host) {
            connect(async);
            request(async, 'putChat', {'chat': chat()});
            request(async, 'setCanControl', {'chatId': 'c1', 'on': true});
            host.onHotkey(GaiaHotkey.abort);
            async.flushMicrotasks();
            expect(borders.last, isNull);
            expect(() => request(async, 'osPlan', plan), refused('aborted'));
            expect(
              () =>
                  request(async, 'setCanControl', {'chatId': 'c1', 'on': true}),
              refused('aborted'),
            );
            request(async, 'rearm');
            expect(
              () => request(async, 'osPlan', plan),
              refused('can control'),
            );
          });
        },
      );

      void sendRevoke() {
        unawaited(
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .handlePlatformMessage(
                'voyager/gaia_border',
                const StandardMethodCodec().encodeMethodCall(
                  const MethodCall('revoke'),
                ),
                null,
              ),
        );
      }

      void pressRevoke(FakeAsync async) {
        sendRevoke();
        async.flushMicrotasks();
      }

      test("nothing gets through while the border's button's writes queue", () {
        run(show: true, (async, host) {
          connect(async);
          request(async, 'putChat', {'chat': chat()});
          request(async, 'setSeeScreen', {'chatId': 'c1', 'on': true});
          request(async, 'setCanControl', {'chatId': 'c1', 'on': true});
          sendRevoke();
          expect(() => request(async, 'osPlan', plan), refused('can control'));
        });
      });

      test("the border's button stops a run mid-text", () {
        run(show: true, (async, host) {
          connect(async);
          request(async, 'putChat', {'chat': chat()});
          request(async, 'setCanControl', {'chatId': 'c1', 'on': true});
          request(async, 'osPlan', {
            ...plan,
            'tool': 'os_type',
            'arguments': {'text': 'x' * 400},
          });
          Map? result;
          companions.single.pipe
              .request('osRun', go)
              .then((value) => result = value! as Map);
          async.elapse(const Duration(milliseconds: 5));
          final soFar = controlBackend.sent.length;
          expect(soFar, greaterThan(0));
          pressRevoke(async);
          async.elapse(const Duration(seconds: 2));
          expect(result!['stopped'], contains('revoked'));
          expect(controlBackend.sent.length, soFar);
        });
      });

      test(
        "the border's button takes both grants on every chat, not aborting",
        () {
          run(show: true, (async, host) {
            connect(async);
            request(async, 'putChat', {'chat': chat()});
            request(async, 'putChat', {
              'chat': {...chat(), 'id': 'c2'},
            });
            request(async, 'setSeeScreen', {'chatId': 'c1', 'on': true});
            request(async, 'setCanControl', {'chatId': 'c1', 'on': true});
            request(async, 'setCanControl', {'chatId': 'c2', 'on': true});
            turns(async, ['c1', 'c2']);
            request(async, 'osPlan', plan);
            request(async, 'osPlan', {...plan, 'chatId': 'c2'});
            async.flushMicrotasks();
            expect(borders.last, 'Gaia is in control: 2 chats');

            pressRevoke(async);

            expect(borders.last, isNull);
            expect(
              () => request(async, 'osPlan', plan),
              refused('can control'),
            );
            expect(() => request(async, 'osRead', osRead), refused('can see'));
            // Not an abort: the grant can go straight back on, and the turn
            // still running is shown again.
            request(async, 'setCanControl', {'chatId': 'c1', 'on': true});
            expect(borders.last, 'Gaia is in control: A chat');
          });
        },
      );

      test('the border takes up a new accent only while it shows', () {
        run(show: true, (async, host) {
          connect(async);
          request(async, 'putChat', {'chat': chat()});
          final hidden = borders.length;
          host.accent = 0xFF112233;
          async.flushMicrotasks();
          expect(borders, hasLength(hidden));
          request(async, 'setCanControl', {'chatId': 'c1', 'on': true});
          turns(async, ['c1']);
          request(async, 'osPlan', plan);
          async.flushMicrotasks();
          expect(borderAccents.last, 0xFF112233);
          host.accent = 0xFF445566;
          async.flushMicrotasks();
          expect(borderAccents.last, 0xFF445566);
          expect(borders.last, 'Gaia is in control: A chat');
        });
      });

      test('Abort stops a run mid-text, sending no more', () {
        run(show: true, (async, host) {
          connect(async);
          request(async, 'putChat', {'chat': chat()});
          request(async, 'setCanControl', {'chatId': 'c1', 'on': true});
          request(async, 'osPlan', {
            ...plan,
            'tool': 'os_type',
            'arguments': {'text': 'x' * 400},
          });
          Map? result;
          companions.single.pipe
              .request('osRun', go)
              .then((value) => result = value! as Map);
          async.elapse(const Duration(milliseconds: 5));
          final soFar = controlBackend.sent.length;
          expect(soFar, greaterThan(0));
          host.onHotkey(GaiaHotkey.abort);
          async.elapse(const Duration(seconds: 2));
          expect(result!['stopped'], contains('aborted'));
          expect(controlBackend.sent.length, soFar);
        });
      });

      test('turning it off stops a run; so does osStop', () {
        run(show: true, (async, host) {
          connect(async);
          request(async, 'putChat', {'chat': chat()});
          request(async, 'setCanControl', {'chatId': 'c1', 'on': true});
          final typed = {
            ...plan,
            'tool': 'os_type',
            'arguments': {'text': 'x' * 400},
          };
          request(async, 'osPlan', typed);
          Map? result;
          companions.single.pipe
              .request('osRun', go)
              .then((value) => result = value! as Map);
          async.elapse(const Duration(milliseconds: 5));
          request(async, 'osStop', {'chatId': 'c1'});
          async.elapse(const Duration(seconds: 2));
          expect(result!['stopped'], contains('stopped'));

          request(async, 'osPlan', typed);
          result = null;
          companions.single.pipe
              .request('osRun', go)
              .then((value) => result = value! as Map);
          async.elapse(const Duration(milliseconds: 5));
          companions.single.pipe.request('setCanControl', {
            'chatId': 'c1',
            'on': false,
          });
          async.elapse(const Duration(seconds: 2));
          expect(result!['stopped'], contains('can control'));
        });
      });

      group('Auto (GAIA_AUTONOMY_HLD.md §4, §5)', () {
        void running(List<String> chats) {
          companions.single.pipe.notify('runs', {
            'runs': [
              for (final chatId in chats) {'chatId': chatId, 'title': ''},
            ],
          });
        }

        void start(FakeAsync async, GaiaHost host) {
          connect(async);
          request(async, 'putChat', {'chat': chat()});
          request(async, 'setAuto', {
            'chatId': 'c1',
            'on': true,
            'consented': true,
          });
        }

        test('needs its notice once per device, and turns on both grants', () {
          run(show: true, (async, host) {
            connect(async);
            request(async, 'putChat', {'chat': chat()});
            expect(request(async, 'autoConsented'), isFalse);
            expect(
              () => request(async, 'setAuto', {'chatId': 'c1', 'on': true}),
              refused('notice'),
            );
            request(async, 'setAuto', {
              'chatId': 'c1',
              'on': true,
              'consented': true,
            });
            expect(request(async, 'autoConsented'), isTrue);
            expect(request(async, 'isAuto', {'chatId': 'c1'}), isTrue);
            final grant =
                ((request(async, 'chats')! as List).single as Map)['grants']
                    as Map;
            expect(grant['laptop'], containsPair('seeScreen', true));
            expect(grant['laptop'], containsPair('canControl', true));
            expect(grant['laptop'], containsPair('auto', true));
            // Nothing at rest, Auto or not.
            expect(borders.last, isNull);
          });
        });

        test('see screen off drops it to Ask; can control off to Off', () {
          run(show: true, (async, host) {
            start(async, host);
            request(async, 'setSeeScreen', {'chatId': 'c1', 'on': false});
            expect(request(async, 'isAuto', {'chatId': 'c1'}), isFalse);
            // Seeing again doesn't bring Auto back: it's chosen each time.
            request(async, 'setSeeScreen', {'chatId': 'c1', 'on': true});
            expect(request(async, 'isAuto', {'chatId': 'c1'}), isFalse);
            request(async, 'setAuto', {'chatId': 'c1', 'on': true});
            request(async, 'setCanControl', {'chatId': 'c1', 'on': false});
            expect(request(async, 'isAuto', {'chatId': 'c1'}), isFalse);
            expect(borders.last, isNull);
          });
        });

        test('Revoke and Abort turn it off, and Re-arm leaves it off', () {
          run(show: true, (async, host) {
            start(async, host);
            host.onHotkey(GaiaHotkey.abort);
            async.flushMicrotasks();
            expect(request(async, 'isAuto', {'chatId': 'c1'}), isFalse);
            request(async, 'rearm');
            expect(request(async, 'isAuto', {'chatId': 'c1'}), isFalse);
          });
        });

        test('the notch says when a turn is acting', () {
          run(show: true, (async, host) {
            start(async, host);
            running(['c1']);
            async.flushMicrotasks();
            request(async, 'osPlan', plan);
            async.flushMicrotasks();
            expect(borders.last, 'Gaia · Auto · A chat · Esc to stop');
            running([]);
            async.flushMicrotasks();
            expect(borders.last, "done: Gaia's done · A chat");
          });
        });

        test("the border's last word says the user stopped it", () {
          run(show: true, (async, host) {
            start(async, host);
            running(['c1']);
            async.flushMicrotasks();
            request(async, 'osPlan', plan);
            controlBackend.escape = true;
            async.elapse(const Duration(milliseconds: 40));
            controlBackend.escape = false;
            async.flushMicrotasks();
            running([]);
            async.flushMicrotasks();
            expect(borders.last, 'done: Stopped · A chat');
          });
        });

        test('back to Ask mid-turn, the next action plans a card', () {
          run(show: true, (async, host) {
            start(async, host);
            running(['c1']);
            async.flushMicrotasks();
            expect((request(async, 'osPlan', plan)! as Map)['auto'], isTrue);
            request(async, 'setAuto', {'chatId': 'c1', 'on': false});
            expect((request(async, 'osPlan', plan)! as Map)['auto'], isNull);
            expect(request(async, 'isAuto', {'chatId': 'c1'}), isFalse);
          });
        });

        test('see screen off mid-turn ends the session too', () {
          run(show: true, (async, host) {
            start(async, host);
            running(['c1']);
            async.flushMicrotasks();
            expect((request(async, 'osPlan', plan)! as Map)['auto'], isTrue);
            request(async, 'setSeeScreen', {'chatId': 'c1', 'on': false});
            expect((request(async, 'osPlan', plan)! as Map)['auto'], isNull);
          });
        });

        test('in Ask, it plans as ever', () {
          run(show: true, (async, host) {
            connect(async);
            request(async, 'putChat', {'chat': chat()});
            request(async, 'setCanControl', {'chatId': 'c1', 'on': true});
            running(['c1']);
            async.flushMicrotasks();
            expect((request(async, 'osPlan', plan)! as Map)['auto'], isNull);
          });
        });

        test('a running turn plans as Auto; one that ended has no session', () {
          run(show: true, (async, host) {
            start(async, host);
            expect((request(async, 'osPlan', plan)! as Map)['auto'], isNull);
            running(['c1']);
            async.flushMicrotasks();
            expect((request(async, 'osPlan', plan)! as Map)['auto'], isTrue);
            running([]);
            async.flushMicrotasks();
            expect((request(async, 'osPlan', plan)! as Map)['auto'], isNull);
          });
        });

        test('Esc between calls stops the reply and drain, and refuses the '
            "turn's later calls", () {
          run(show: true, (async, host) {
            start(async, host);
            request(async, 'setDrain', {'chatId': 'c1', 'drain': true});
            running(['c1']);
            async.flushMicrotasks();
            request(async, 'osPlan', plan);
            controlBackend.escape = true;
            async.elapse(const Duration(milliseconds: 40));
            controlBackend.escape = false;
            async.flushMicrotasks();
            expect(companions.single.requests, contains('stop'));
            expect(companions.single.stopWhy, 'The user pressed Esc.');
            final chats = request(async, 'chats')! as List;
            expect((chats.single as Map)['drain'], isFalse);
            expect(() => request(async, 'osPlan', plan), refused('Esc'));
            // The next turn starts clean.
            running([]);
            async.flushMicrotasks();
            running(['c1']);
            async.flushMicrotasks();
            expect((request(async, 'osPlan', plan)! as Map)['auto'], isTrue);
          });
        });

        test('the companion going away ends the session', () {
          run(show: true, (async, host) {
            start(async, host);
            running(['c1']);
            async.flushMicrotasks();
            request(async, 'osPlan', plan);
            companions.single.pipe.disconnect();
            async.flushMicrotasks();
            controlBackend.escape = true;
            async.elapse(const Duration(milliseconds: 40));
            controlBackend.escape = false;
            expect(companions.single.requests, isNot(contains('stop')));
          });
        });
      });

      test('a chat that comes with the grant shows nothing at rest', () {
        run(show: true, (async, host) {
          connect(async);
          request(async, 'putChat', {
            'chat': chat(
              grants: {
                'laptop': GaiaGrant(
                  seeScreen: false,
                  canControl: true,
                  at: now,
                ),
              },
            ),
          });
          expect(borders.last, isNull);
        });
      });
    });

    test('started aborted, the store revokes what a crash left on', () async {
      await DriftGaiaRepository(db).upsertChat(
        GaiaChat.fromJson(
          chat(grants: {'laptop': GaiaGrant(seeScreen: true, at: now)}),
        ),
      );
      fs.file('gaia_aborted').writeAsStringSync('2026-11-01');
      run(show: true, (async, host) {
        connect(async);
        request(async, 'rearm');
        expect(
          () => request(async, 'osRead', osRead),
          refused('can see screen'),
        );
      });
    });
  });

  group('Abort (§15.7)', () {
    test('saves the flag and asks the companion, which confirms', () {
      run(show: true, (async, host) {
        connect(async);
        host.onHotkey(GaiaHotkey.abort);
        async.flushMicrotasks();
        expect(fs.file('gaia_aborted').existsSync(), isTrue);
        expect(companions.single.requests, ['abort']);
        async.elapse(const Duration(seconds: 2));
        expect(killed, isEmpty);
      });
    });

    test('kills a companion that does not confirm within a second', () {
      run(show: true, (async, host) {
        connect(async);
        request(async, 'putChat', {
          'chat': GaiaChat(
            id: 'c1',
            title: 'Hi',
            createdAt: DateTime.utc(2026),
            updatedAt: DateTime.utc(2026),
            lastMessageAt: DateTime.utc(2026),
          ).toJson(),
        });
        request(async, 'putMessage', {
          'message': GaiaMessage(
            id: 'm1',
            chatId: 'c1',
            seq: 0,
            role: GaiaMessageRole.assistant,
            parts: const [],
            status: GaiaMessageStatus.streaming,
            createdAt: DateTime.utc(2026),
            updatedAt: DateTime.utc(2026),
          ).toJson(),
        });
        companions.single.pipe.frozen = true;
        host.onHotkey(GaiaHotkey.abort);
        async.elapse(const Duration(milliseconds: 900));
        expect(killed, isEmpty);
        async.elapse(const Duration(milliseconds: 200));
        expect(killed, [companions.single.pid]);

        // The kill breaks the pipe; the next companion starts aborted, and
        // the reply the killed one was writing is saved as aborted.
        companions.single.pipe.disconnect();
        async.elapse(const Duration(seconds: 2));
        expect(connect(async)['aborted'], isTrue);
        final list = request(async, 'messages', {'chatId': 'c1'})! as List;
        expect((list.single as Map)['status'], 'aborted');
      });
    });

    test('with no companion running, still saves the flag', () {
      run((async, host) {
        host.onHotkey(GaiaHotkey.abort);
        async.flushMicrotasks();
        expect(fs.file('gaia_aborted').existsSync(), isTrue);
        expect(pipe.launches, isEmpty);
      });
    });

    test('holds across a restart, until Re-arm', () {
      fs.file('gaia_aborted').writeAsStringSync('2026-10-24');
      run(show: true, (async, _) {
        expect(connect(async)['aborted'], isTrue);
        request(async, 'rearm');
        expect(fs.file('gaia_aborted').existsSync(), isFalse);
        expect((request(async, 'hello')! as Map)['aborted'], isFalse);
      });
    });
  });

  group('proposals (§10)', () {
    late DriftTodoRepository todos;

    GaiaExecutor executor() {
      todos = DriftTodoRepository(db);
      return GaiaExecutor(
        todos: todos,
        calendar: DriftCalendarRepository(db),
        journal: DriftJournalRepository(db),
        notifications: DriftNotificationRepository(db),
        settings: DriftSettingsRepository(db),
        jobs: DriftJobRepository(db),
        writes: DirectGaiaWrites(
          todos,
          DriftCalendarRepository(db),
          DriftJournalRepository(db),
          DriftNotificationRepository(db),
        ),
      );
    }

    void inbox(FakeAsync async) {
      final at = DateTime.utc(2026);
      todos.upsertList(
        TodoListModel(id: 'l1', createdAt: at, updatedAt: at, name: 'Inbox'),
      );
      async.flushMicrotasks();
    }

    Map<String, Object?> prepare(FakeAsync async) =>
        (request(async, 'prepareProposal', {
                  'cardId': 'card',
                  'tool': 'propose_todo',
                  'arguments': {'title': 'Call'},
                })!
                as Map)
            .cast<String, Object?>();

    test('the main instance refuses to commit while aborted, whatever the '
        'companion sends', () {
      fs.file('gaia_aborted').writeAsStringSync('2026-10-28');
      run(show: true, executor: executor(), (async, host) {
        inbox(async);
        connect(async);
        final proposal = prepare(async);
        expect(
          () => request(async, 'commitProposal', {
            'cardId': 'card',
            'token': gaiaApprovalToken(),
            'fields': proposal['fields'],
          }),
          throwsA(isA<GaiaPipeException>()),
        );
        todos.listTasks('l1').then((tasks) => expect(tasks, isEmpty));
        async.flushMicrotasks();
      });
    });

    test('undo from the action log takes the row back and marks the card', () {
      run(show: true, executor: executor(), (async, host) {
        inbox(async);
        connect(async);
        final proposal = prepare(async);
        final committed =
            (request(async, 'commitProposal', {
                      'cardId': 'card',
                      'token': gaiaApprovalToken(),
                      'fields': proposal['fields'],
                    })!
                    as Map)
                .cast<String, Object?>();
        final at = DateTime.utc(2026);
        request(async, 'putChat', {
          'chat': GaiaChat(
            id: 'c1',
            title: 'Hi',
            createdAt: at,
            updatedAt: at,
            lastMessageAt: at,
          ).toJson(),
        });
        final message = GaiaMessage(
          id: 'm1',
          chatId: 'c1',
          seq: 0,
          role: GaiaMessageRole.assistant,
          parts: [
            GaiaCardPart(
              id: 'card',
              kind: GaiaCardKind.proposal,
              tool: 'propose_todo',
              proposal: GaiaProposal.fromJson(proposal),
            ).decided(GaiaCardState.accepted, {
              'fields': proposal['fields'],
              'committed': committed['record'],
            }),
          ],
          status: GaiaMessageStatus.complete,
          createdAt: at,
          updatedAt: at,
        );
        request(async, 'putMessage', {'message': message.toJson()});

        host.undoProposal(message, 'card');
        async.flushMicrotasks();
        final id = (committed['record']! as Map)['id']! as String;
        todos.getTask(id).then((task) => expect(task!.deletedAt, isNotNull));
        final stored = GaiaMessage.fromJson(
          ((request(async, 'messages', {'chatId': 'c1'})! as List).single
                  as Map)
              .cast<String, Object?>(),
        );
        final card = stored.parts.whereType<GaiaCardPart>().single;
        expect(card.answer!['undoneAt'], isNotNull);

        // Twice is refused.
        Object? error;
        host.undoProposal(stored, 'card').catchError((Object e) => error = e);
        async.flushMicrotasks();
        expect(error, isA<GaiaReadException>());
      });
    });

    test("a routine run's entries, summary and an Undo on its message don't "
        'undo each other (GAIA_ROUTINES_HLD.md §12, §13.1)', () {
      run(show: true, executor: executor(), (async, host) {
        inbox(async);
        connect(async);
        final proposal = prepare(async);
        final committed =
            (request(async, 'commitProposal', {
                      'cardId': 'card',
                      'token': gaiaApprovalToken(),
                      'fields': proposal['fields'],
                    })!
                    as Map)
                .cast<String, Object?>();
        final at = DateTime.utc(2026);
        request(async, 'putChat', {
          'chat': GaiaChat(
            id: 'c1',
            title: 'Hi',
            createdAt: at,
            updatedAt: at,
            lastMessageAt: at,
          ).toJson(),
        });
        final routineRun = GaiaRoutineRun(
          id: 'run',
          createdAt: at,
          updatedAt: at,
          routineId: 'r1',
          deviceId: 'd',
          chatId: 'c1',
          state: GaiaRunState.done,
          startedAt: at,
        );
        GaiaCardPart entry(String id) =>
            GaiaCardPart(
              id: id,
              kind: GaiaCardKind.proposal,
              tool: 'routine',
              proposal: GaiaProposal.fromJson(proposal),
            ).decided(GaiaCardState.accepted, {
              'fields': proposal['fields'],
              'committed': committed['record'],
            });
        void write({GaiaCardPart? card, Map<String, Object?>? summary}) =>
            request(async, 'runMessage', {
              'run': routineRun.toJson(),
              'fallback': 'Entries.',
              'card': ?card?.toJson(),
              'summary': ?summary,
            });
        GaiaMessage stored() => GaiaMessage.fromJson(
          ((request(async, 'messages', {'chatId': 'c1'})! as List).single
                  as Map)
              .cast<String, Object?>(),
        );

        write(card: entry('a'));
        final before = stored();
        expect((before.parts.first as GaiaTextPart).text, 'Entries.');

        // An entry added after the Undo read the message.
        write(card: entry('b'));
        host.undoProposal(before, 'a');
        async.flushMicrotasks();
        expect(
          [
            for (final card in stored().parts.whereType<GaiaCardPart>())
              (card.id, card.answer!['undoneAt'] != null),
          ],
          [('a', true), ('b', false)],
        );

        // The summary counts the entries not undone.
        write(
          summary: {
            'routine': GaiaRoutine(
              id: 'r1',
              createdAt: at,
              updatedAt: at,
              name: 'Job applier',
              instructions: 'Apply.',
              projectId: 'p1',
              skipRules: '',
            ).toJson(),
            'questions': <String>[],
          },
        );
        expect(
          (stored().parts.first as GaiaTextPart).text,
          contains('Added to the Jobs tracker: 1,'),
        );
        expect(stored().parts.whereType<GaiaCardPart>(), hasLength(2));
      });
    });

    test("the settings panel's action log and Undo go through the pipe "
        '(GAIA_SETTINGS_HLD.md §3.2)', () {
      run(show: true, executor: executor(), (async, host) {
        inbox(async);
        connect(async);
        final proposal = prepare(async);
        final committed =
            (request(async, 'commitProposal', {
                      'cardId': 'card',
                      'token': gaiaApprovalToken(),
                      'fields': proposal['fields'],
                    })!
                    as Map)
                .cast<String, Object?>();
        final at = DateTime.utc(2026);
        request(async, 'putChat', {
          'chat': GaiaChat(
            id: 'c1',
            title: 'Hi',
            createdAt: at,
            updatedAt: at,
            lastMessageAt: at,
          ).toJson(),
        });
        request(async, 'putMessage', {
          'message': GaiaMessage(
            id: 'm1',
            chatId: 'c1',
            seq: 0,
            role: GaiaMessageRole.assistant,
            parts: [
              GaiaCardPart(
                id: 'card',
                kind: GaiaCardKind.proposal,
                tool: 'propose_todo',
                proposal: GaiaProposal.fromJson(proposal),
              ).decided(GaiaCardState.accepted, {
                'fields': proposal['fields'],
                'committed': committed['record'],
              }),
            ],
            status: GaiaMessageStatus.complete,
            createdAt: at,
            updatedAt: at,
          ).toJson(),
        });

        final rows = request(async, 'actions')! as List;
        final row = (rows.single as Map).cast<String, Object?>();
        expect((row['chat']! as Map)['title'], 'Hi');
        expect((row['message']! as Map)['id'], 'm1');
        expect(row['cardId'], 'card');

        request(async, 'undoAction', {'messageId': 'm1', 'cardId': 'card'});
        final id = (committed['record']! as Map)['id']! as String;
        todos.getTask(id).then((task) => expect(task!.deletedAt, isNotNull));
        async.flushMicrotasks();
        // Twice is refused, with why.
        expect(
          () => request(async, 'undoAction', {
            'messageId': 'm1',
            'cardId': 'card',
          }),
          throwsA(
            isA<GaiaPipeException>().having(
              (e) => e.message,
              'message',
              'Undone already.',
            ),
          ),
        );
      });
    });
  });

  group('Phase 1 protocol', () {
    test('hello carries the device and the settings', () {
      run(show: true, (async, _) {
        final hello = connect(async);
        expect(hello['deviceId'], 'laptop');
        expect(hello['settings'], GaiaSettings.initial().toJson());
      });
    });

    test("the composer's text settings: in hello, then as they change", () {
      run(show: true, (async, host) {
        host.text = const GaiaTextSettings(vim: true);
        final hello = connect(async);
        expect(hello['text'], const GaiaTextSettings(vim: true).toJson());
        // The same again sends nothing.
        host.text = const GaiaTextSettings(vim: true);
        host.text = const GaiaTextSettings(vim: true, customWords: {'gaia'});
        async.flushMicrotasks();
        expect(
          companions.single.events.where((e) => e.startsWith('text')),
          hasLength(1),
        );
      });
    });

    test('addWord goes to the app', () {
      final added = <String>[];
      run(show: true, addWord: (word) async => added.add(word), (async, _) {
        connect(async);
        request(async, 'addWord', {'word': 'Codex'});
        expect(added, ['Codex']);
      });
    });

    test('a settings change goes to the companion', () {
      run(show: true, (async, _) {
        connect(async);
        DriftGaiaRepository(
          db,
        ).upsertSettings(GaiaSettings.initial().copyWith(gaiaMd: 'Be brief.'));
        async.elapse(const Duration(seconds: 1));
        expect(
          companions.single.events,
          contains(startsWith('settings Be brief. true')),
        );
      });
    });

    test('writes reach the companion as one changed notice', () {
      run(show: true, (async, _) {
        connect(async);
        final now = DateTime.utc(2026, 10, 24);
        for (final id in ['a', 'b', 'c']) {
          DriftGaiaRepository(db).upsertChat(
            GaiaChat(
              id: id,
              title: id,
              createdAt: now,
              updatedAt: now,
              lastMessageAt: now,
            ),
          );
        }
        async.elapse(const Duration(seconds: 1));
        expect(
          companions.single.events.where((e) => e.startsWith('changed')),
          hasLength(1),
        );
      });
    });

    test('setCurrentAccount and an account\'s setSession are kept', () {
      run(show: true, (async, _) {
        connect(async);
        final now = DateTime.utc(2026, 11, 1);
        request(async, 'putChat', {
          'chat': GaiaChat(
            id: 'c1',
            title: 'Hi',
            createdAt: now,
            updatedAt: now,
            lastMessageAt: now,
          ).toJson(),
        });
        request(async, 'setSession', {
          'chatId': 'c1',
          'adapter': kGaiaClaudeCodeAdapter,
          'account': 'b',
          'sessionId': 's1',
          'lastSeq': 3,
        });
        final chat = GaiaChat.fromJson(
          ((request(async, 'chats')! as List).single as Map)
              .cast<String, Object?>(),
        );
        expect(chat.sessionOn('laptop', account: 'b'), 's1');
        expect(chat.sessionOn('laptop'), isNull);

        request(async, 'setCurrentAccount', {
          'adapter': kGaiaClaudeCodeAdapter,
          'account': 'b',
        });
        final settings = (request(async, 'hello')! as Map)['settings'] as Map;
        expect(settings['currentAccounts'], {kGaiaClaudeCodeAdapter: 'b'});
      });
    });

    test('setSession records the session for this device', () {
      run(show: true, (async, _) {
        connect(async);
        final now = DateTime.utc(2026, 10, 24);
        request(async, 'putChat', {
          'chat': GaiaChat(
            id: 'c1',
            title: 'Hi',
            createdAt: now,
            updatedAt: now,
            lastMessageAt: now,
          ).toJson(),
        });
        request(async, 'setSession', {
          'chatId': 'c1',
          'sessionId': 's1',
          'lastSeq': 3,
        });
        final chat = GaiaChat.fromJson(
          ((request(async, 'chats')! as List).single as Map)
              .cast<String, Object?>(),
        );
        expect(chat.sessionOn('laptop'), 's1');
        expect(chat.version, 2);
      });
    });

    test('runs and a finished run reach the tray and a toast', () {
      run(show: true, (async, host) {
        connect(async);
        companions.single.pipe.notify('runs', {
          'runs': [
            {'chatId': 'c1', 'title': 'Hi'},
          ],
        });
        async.flushMicrotasks();
        expect(host.runs.value, [(chatId: 'c1', title: 'Hi')]);
        companions.single.pipe.notify('runDone', {
          'chatId': 'c1',
          'title': 'Gaia is done',
          'body': 'Hi: hello',
        });
        async.flushMicrotasks();
        expect(toasts, ['c1 Gaia is done Hi: hello']);

        companions.single.pipe.disconnect();
        async.flushMicrotasks();
        expect(host.runs.value, isEmpty);
      });
    });

    test("Gaia's own toasts go into the notification history", () {
      run(show: true, (async, host) {
        connect(async);
        NotificationHistory.instance.clear();
        companions.single.pipe
          ..notify('toasted', {'title': 'Deleted Hi', 'body': 'Click to undo'})
          ..notify('toasted', {'title': 'Saved', 'body': ''});
        async.flushMicrotasks();
        final records = NotificationHistory.instance.records;
        expect(
          [for (final r in records) (r.message, r.origin, r.detail)],
          [('Saved', 'Gaia', null), ('Deleted Hi', 'Gaia', 'Click to undo')],
        );
      });
    });

    test('openChat with no companion launches one and arrives after hello', () {
      run((async, host) {
        host.openChat('c1');
        async.flushMicrotasks();
        expect(pipe.launches, hasLength(1));
        connect(async);
        expect(companions.single.events, ['openChat c1']);
      });
    });

    test('openPanel with no companion launches one and arrives after hello', () {
      run((async, host) {
        host.openPanel('memories');
        async.flushMicrotasks();
        expect(pipe.launches, hasLength(1));
        connect(async);
        expect(companions.single.events, ['openPanel memories']);
      });
    });
  });

  group("the settings panel's queue (GAIA_SETTINGS_HLD.md §3.2)", () {
    List<Map<String, Object?>> queued(FakeAsync async) => [
      for (final item in request(async, 'queue', {'all': true})! as List)
        (item as Map).cast<String, Object?>(),
    ];

    test('edits, reorders and deletes a waiting prompt', () {
      run(show: true, (async, _) {
        connect(async);
        final first =
            (request(async, 'enqueue', {'chatId': null, 'text': 'one'})!
                    as Map)['id']!
                as String;
        request(async, 'enqueue', {'chatId': null, 'text': 'two'});

        request(async, 'queueEdit', {'id': first, 'text': 'one, edited'});
        expect(
          [for (final item in queued(async)) item['text']],
          ['one, edited', 'two'],
        );

        request(async, 'queueReorder', {'id': first, 'order': 5});
        expect(
          [for (final item in queued(async)) item['text']],
          ['two', 'one, edited'],
        );

        request(async, 'queueDelete', {'id': first});
        expect([for (final item in queued(async)) item['text']], ['two']);
      });
    });

    test('a prompt sent meanwhile is left as it was', () {
      run(show: true, (async, _) {
        connect(async);
        final id =
            (request(async, 'enqueue', {'chatId': null, 'text': 'one'})!
                    as Map)['id']!
                as String;
        request(async, 'queuePop', {'chatId': null});
        request(async, 'queueEdit', {'id': id, 'text': 'too late'});
        request(async, 'queueDelete', {'id': id});
        expect(queued(async), isEmpty);
      });
    });
  });

  group("the settings panel's settings (GAIA_SETTINGS_HLD.md §3.4, §5.5)", () {
    test('putSettings changes only the fields it sends, and they come back '
        'as the settings event', () {
      run(show: true, (async, _) {
        connect(async);
        final repository = DriftGaiaRepository(db);
        repository.getSettings().then(
          (settings) => repository.upsertSettings(
            settings.copyWith(lastTier: GaiaTier.deep, gaiaMd: 'Be brief.'),
          ),
        );
        async.flushMicrotasks();

        request(async, 'putSettings', {
          'changes': {
            'notifyOnDone': false,
            'userName': 'Juno',
            'defaultTier': 'quick',
            'memoryAlertAt': 0,
            'keybinds': {'settings': 'Ctrl+Shift+O'},
          },
        });
        async.elapse(const Duration(seconds: 1));
        late GaiaSettings saved;
        repository.getSettings().then((settings) => saved = settings);
        async.flushMicrotasks();
        expect(saved.notifyOnDone, isFalse);
        expect(saved.userName, 'Juno');
        expect(saved.defaultTier, GaiaTier.quick);
        // At least 1: there's no off.
        expect(saved.memoryAlertAt, 1);
        expect(saved.keybinds, {'settings': 'Ctrl+Shift+O'});
        // Not sent, so as they were.
        expect(saved.lastTier, GaiaTier.deep);
        expect(saved.gaiaMd, 'Be brief.');
        expect(
          companions.single.events.where((e) => e.startsWith('settings')),
          isNotEmpty,
        );

        request(async, 'putSettings', {
          'changes': {'defaultTier': null},
        });
        repository.getSettings().then((settings) => saved = settings);
        async.flushMicrotasks();
        expect(saved.defaultTier, isNull);
        expect(saved.userName, 'Juno');
      });
    });

    test("voyagerHotkeys answers with Voyager's own hotkeys", () {
      run(show: true, voyagerHotkeys: () => {'Quick note': 'Ctrl+Alt+N'}, (
        async,
        _,
      ) {
        connect(async);
        expect(request(async, 'voyagerHotkeys'), {'Quick note': 'Ctrl+Alt+N'});
      });
    });

    test('the inbox count comes with hello and as an event when it changes, '
        'not on other changes', () {
      final repository = DriftGaiaRepository(db);
      final now = DateTime.utc(2026, 11, 22);
      GaiaMemory memory(String id, GaiaMemoryStatus status) => GaiaMemory(
        id: id,
        createdAt: now,
        updatedAt: now,
        text: 'Memory $id',
        status: status,
      );
      run(show: true, (async, _) {
        repository.upsertMemory(memory('m1', GaiaMemoryStatus.proposed));
        async.elapse(const Duration(seconds: 1));
        expect(connect(async)['inbox'], 1);
        List<String> inbox() => [
          ...companions.single.events.where((e) => e.startsWith('inbox')),
        ];

        repository.upsertMemory(memory('m2', GaiaMemoryStatus.proposed));
        async.elapse(const Duration(seconds: 1));
        expect(inbox(), ['inbox 2']);

        // Remembered, not proposed: the count is the same.
        repository.upsertMemory(memory('m3', GaiaMemoryStatus.active));
        async.elapse(const Duration(seconds: 1));
        expect(inbox(), ['inbox 2']);

        repository.upsertMemory(memory('m1', GaiaMemoryStatus.active));
        async.elapse(const Duration(seconds: 1));
        expect(inbox(), ['inbox 2', 'inbox 1']);
      });
    });
  });

  group("the settings panel's Memories tab (GAIA_SETTINGS_HLD.md §3.2)", () {
    final now = DateTime.utc(2026, 11, 23);
    GaiaMemory memory(
      String id,
      String text, {
      GaiaMemoryStatus status = GaiaMemoryStatus.active,
      List<String> topicIds = const [],
      GaiaSuggestedTopic? suggestedTopic,
    }) => GaiaMemory(
      id: id,
      createdAt: now,
      updatedAt: now,
      text: text,
      status: status,
      topicIds: topicIds,
      suggestedTopic: suggestedTopic,
    );
    GaiaMemoryTopic topic(
      String id,
      String name, {
      String? parentId,
      String? projectId,
    }) => GaiaMemoryTopic(
      id: id,
      name: name,
      parentId: parentId,
      projectId: projectId,
      createdAt: now,
      updatedAt: now,
    );

    String refusal(void Function() call) {
      try {
        call();
      } on GaiaPipeException catch (error) {
        return error.message;
      }
      fail('not refused');
    }

    test('memories lists every live memory and topic, the projects, and the '
        'suggestions; a write sends the memories event', () {
      final repository = DriftGaiaRepository(db);
      run(show: true, memories: GaiaMemories(repository), (async, _) {
        repository.upsertMemoryTopics(
          [topic('t1', 'Cooking'), topic('t2', 'cooking.')],
          [
            memory('m1', 'I like tea', topicIds: ['t1']),
            memory('m2', 'I like naps', status: GaiaMemoryStatus.proposed),
          ],
        );
        repository.upsertProject(
          GaiaProject(id: 'p1', name: 'Trip', createdAt: now, updatedAt: now),
        );
        async.elapse(const Duration(seconds: 1));
        connect(async);
        final list = gaiaMemoryListFromJson(request(async, 'memories')! as Map);
        expect(
          {for (final m in list.memories) m.id: (m.text, m.status)},
          {
            'm1': ('I like tea', GaiaMemoryStatus.active),
            'm2': ('I like naps', GaiaMemoryStatus.proposed),
          },
        );
        expect(list.memories.singleWhere((m) => m.id == 'm1').topicIds, ['t1']);
        expect({for (final t in list.topics) t.name}, contains('Cooking'));
        expect(list.projects, {'p1'});
        // Two topics named alike: the page's merge suggestion.
        expect(
          [
            for (final merge in list.merges) {merge.from.id, merge.into.id},
          ],
          [
            {'t1', 't2'},
          ],
        );

        companions.single.events.clear();
        request(async, 'newTopic', {'name': ' Travel ', 'parentId': 't1'});
        async.elapse(const Duration(seconds: 1));
        expect(
          companions.single.events.where((e) => e.startsWith('memories')),
          hasLength(1),
        );
        final again = gaiaMemoryListFromJson(
          request(async, 'memories')! as Map,
        );
        final travel = again.topics.singleWhere((t) => t.name == 'Travel');
        expect(travel.parentId, 't1');
        expect(
          refusal(() => request(async, 'newTopic', {'name': ' '})),
          'Give it a name.',
        );

        // A project made changes which topics are protected.
        companions.single.events.clear();
        repository.upsertProject(
          GaiaProject(id: 'p2', name: 'Move', createdAt: now, updatedAt: now),
        );
        async.elapse(const Duration(seconds: 1));
        expect(
          companions.single.events.where((e) => e.startsWith('memories')),
          hasLength(1),
        );
      });
    });

    test(
      'editMemory saves text and tags, and refuses what the page refuses',
      () {
        final repository = DriftGaiaRepository(db);
        run(show: true, memories: GaiaMemories(repository), (async, _) {
          repository.upsertMemory(memory('m1', 'I like tea'));
          repository.upsertMemory(memory('m2', 'I like naps'));
          async.flushMicrotasks();
          connect(async);
          request(async, 'editMemory', {
            'memoryId': 'm2',
            'text': ' I like long naps ',
            'tags': ['Sleep', '#rest '],
          });
          GaiaMemory? edited;
          repository.getMemory('m2').then((m) => edited = m);
          async.flushMicrotasks();
          expect(edited!.text, 'I like long naps');
          expect(edited!.tags, ['sleep', 'rest']);
          // An active one edited to say what another does.
          expect(
            refusal(
              () => request(async, 'editMemory', {
                'memoryId': 'm2',
                'text': 'i like TEA',
              }),
            ),
            'Already remembered: I like tea',
          );
          expect(
            refusal(
              () =>
                  request(async, 'editMemory', {'memoryId': 'm2', 'text': ''}),
            ),
            'A memory needs text.',
          );
          expect(
            refusal(
              () => request(async, 'editMemory', {
                'memoryId': 'm2',
                'text': 'x' * 501,
              }),
            ),
            contains('at most 500'),
          );
        });
      },
    );

    test('offerRevision checks the memory and the text and writes nothing; '
        'reviseMemory applies or dismisses the card, Apply refused while '
        'aborted (GAIA_SETTINGS_HLD.md §7.4)', () {
      fs.file('gaia_aborted').writeAsStringSync('2026-11-23');
      final repository = DriftGaiaRepository(db);
      run(show: true, memories: GaiaMemories(repository), (async, _) {
        repository.upsertMemory(memory('m1', 'I prefer metric units'));
        async.flushMicrotasks();
        connect(async);
        expect(
          request(async, 'offerRevision', {
            'arguments': {
              'id': 'm1',
              'text': ' Metric, always ',
              'why': 'Shorter',
            },
          }),
          {
            'memoryId': 'm1',
            'was': 'I prefer metric units',
            'text': 'Metric, always',
            'why': 'Shorter',
          },
        );
        expect(
          refusal(
            () => request(async, 'offerRevision', {
              'arguments': {'id': 'nope', 'text': 'Metric'},
            }),
          ),
          contains('No memory has the id "nope"'),
        );
        expect(
          refusal(
            () => request(async, 'offerRevision', {
              'arguments': {'id': 'm1', 'text': 'I prefer metric units'},
            }),
          ),
          'The memory already says exactly that.',
        );
        GaiaMemory? read() {
          GaiaMemory? found;
          repository.getMemory('m1').then((m) => found = m);
          async.flushMicrotasks();
          return found;
        }

        expect(read()!.text, 'I prefer metric units', reason: 'offered only');

        final at = DateTime.utc(2026, 11, 23);
        request(async, 'putChat', {
          'chat': GaiaChat(
            id: 'c1',
            title: 'About',
            createdAt: at,
            updatedAt: at,
            lastMessageAt: at,
          ).toJson(),
        });
        GaiaRevisionPart card(String id) => GaiaRevisionPart(
          id: id,
          memoryId: 'm1',
          was: 'I prefer metric units',
          text: 'Metric, always',
        );
        request(async, 'putMessage', {
          'message': GaiaMessage(
            id: 'r1',
            chatId: 'c1',
            seq: 0,
            role: GaiaMessageRole.assistant,
            parts: [card('a'), card('b')],
            status: GaiaMessageStatus.complete,
            createdAt: at,
            updatedAt: at,
          ).toJson(),
        });
        List<GaiaRevisionPart> cards() => GaiaMessage.fromJson(
          ((request(async, 'messages', {'chatId': 'c1'})! as List).single
                  as Map)
              .cast(),
        ).parts.whereType<GaiaRevisionPart>().toList();
        Map<String, Object?> decide(String cardId, bool accept) => {
          'chatId': 'c1',
          'cardId': cardId,
          'memoryId': 'm1',
          'text': 'I always use metric units',
          'accept': accept,
        };

        expect(
          refusal(() => request(async, 'reviseMemory', decide('a', true))),
          'Gaia is aborted. Rearm to save memories.',
        );
        expect(read()!.text, 'I prefer metric units');
        request(async, 'reviseMemory', decide('b', false));
        expect(read()!.text, 'I prefer metric units', reason: 'dismissed');
        request(async, 'rearm');
        request(async, 'reviseMemory', decide('a', true));
        expect(read()!.text, 'I always use metric units');
        expect(
          [for (final card in cards()) (card.state, card.text)],
          [
            (GaiaCardState.accepted, 'I always use metric units'),
            (GaiaCardState.rejected, 'I always use metric units'),
          ],
        );
      });
    });

    test('offerRevision reads topic names as memory_propose does; '
        'reviseMemory applies the changes kept, makes new topics, skips one '
        'gone since, and a dismissed card writes nothing '
        '(GAIA_SETTINGS_HLD.md §7.5)', () {
      final repository = DriftGaiaRepository(db);
      run(show: true, memories: GaiaMemories(repository), (async, _) {
        repository.upsertProject(
          GaiaProject(id: 'p1', name: 'Trip', createdAt: now, updatedAt: now),
        );
        repository.upsertMemoryTopics(
          [
            topic(gaiaProjectTopicId('p1'), 'Trip', projectId: 'p1'),
            topic('tn', 'Notes', parentId: gaiaProjectTopicId('p1')),
            topic('n', 'Notes'),
            topic('a', 'School'),
            topic('b', 'CS246', parentId: 'a'),
            topic('f', 'Food'),
          ],
          [
            memory('m1', 'Assignment 3 is due Friday', topicIds: ['f']),
          ],
        );
        for (final (id, project) in [('c0', null), ('c1', 'p1')]) {
          repository.upsertChat(
            GaiaChat(
              id: id,
              title: 'About',
              projectId: project,
              createdAt: now,
              updatedAt: now,
              lastMessageAt: now,
            ),
          );
        }
        async.flushMicrotasks();
        connect(async);
        Map<Object?, Object?> offer(
          String chatId,
          Map<String, Object?> arguments,
        ) =>
            request(async, 'offerRevision', {
                  'chatId': chatId,
                  'arguments': {'id': 'm1', ...arguments},
                })!
                as Map;
        List<GaiaTopicChange> changes(Map<Object?, Object?> offered) => [
          for (final json in offered['topics'] as List? ?? const [])
            GaiaTopicChange.fromJson((json! as Map).cast()),
        ];
        List<(bool, String?, String?, String?, String)> read(
          Map<Object?, Object?> offered,
        ) => [
          for (final change in changes(offered))
            (
              change.add,
              change.topicId,
              change.name,
              change.parentId,
              change.path,
            ),
        ];

        // A name, a path to a new topic under the deepest part of it that's
        // there, a second new one at the root, and one it's in already,
        // dropped.
        final adds = offer('c0', {
          'addTopics': ['CS246', 'School › CS246 › Exams', 'Clubs', 'Food'],
        });
        expect(read(adds), [
          (true, 'b', null, null, 'School › CS246'),
          (true, null, 'Exams', 'b', 'School › CS246 › Exams'),
          (true, null, 'Clubs', null, 'Clubs'),
        ]);
        expect(
          (adds['text'], adds['was'], adds['had']),
          ('Assignment 3 is due Friday', 'Assignment 3 is due Friday', 1),
          reason: 'topics only: the text as it is',
        );
        // One name, two topics: the chat's project's wins.
        expect(read(offer('c0', {'addTopics': ['Notes']})).single.$2, 'n');
        expect(read(offer('c1', {'addTopics': ['Notes']})).single.$2, 'tn');
        expect(read(offer('c0', {'removeTopics': ['Food']})), [
          (false, 'f', null, null, 'Food'),
        ]);
        expect(
          refusal(() => offer('c0', {'removeTopics': ['School']})),
          contains('Its topics: Food.'),
        );
        expect(
          refusal(() => offer('c0', {'addTopics': ['Food']})),
          contains('changes nothing'),
        );
        expect(refusal(() => offer('c0', {})), contains('addTopics'));

        GaiaMemory stored() {
          GaiaMemory? found;
          repository.getMemory('m1').then((m) => found = m);
          async.flushMicrotasks();
          return found!;
        }

        List<GaiaMemoryTopic> topics() =>
            gaiaMemoryListFromJson(request(async, 'memories')! as Map).topics;
        GaiaRevisionPart card(String id) => GaiaRevisionPart(
          id: id,
          memoryId: 'm1',
          was: 'Assignment 3 is due Friday',
          text: 'Assignment 3 is due Friday',
        );
        request(async, 'putMessage', {
          'message': GaiaMessage(
            id: 'r1',
            chatId: 'c0',
            seq: 0,
            role: GaiaMessageRole.assistant,
            parts: [for (final id in ['v', 'w', 'x', 'y', 'z']) card(id)],
            status: GaiaMessageStatus.complete,
            createdAt: now,
            updatedAt: now,
          ).toJson(),
        });
        Map<Object?, Object?> decide(
          String cardId,
          List<GaiaTopicChange> topics, {
          String? text,
          bool accept = true,
        }) =>
            request(async, 'reviseMemory', {
                  'chatId': 'c0',
                  'cardId': cardId,
                  'memoryId': 'm1',
                  'text': text ?? stored().text,
                  'topics': [for (final change in topics) change.toJson()],
                  'accept': accept,
                })!
                as Map;
        Map<String, GaiaRevisionPart> cards() => {
          for (final part
              in GaiaMessage.fromJson(
                ((request(async, 'messages', {'chatId': 'c0'})! as List).single
                        as Map)
                    .cast(),
              ).parts.whereType<GaiaRevisionPart>())
            part.id: part,
        };

        decide('v', changes(adds), accept: false);
        expect(stored().topicIds, ['f'], reason: 'dismissed');
        expect(topics(), hasLength(6));
        expect(cards()['v']!.state, GaiaCardState.rejected);

        // Topics only, two of them new: made and filed.
        final made = (decide('w', changes(adds))['made']! as List)
            .cast<String>();
        expect(made, hasLength(2));
        expect(
          {for (final topic in topics()) topic.id: (topic.name, topic.parentId)},
          containsPair(made[0], ('Exams', 'b')),
        );
        expect(
          {for (final topic in topics()) topic.id: (topic.name, topic.parentId)},
          containsPair(made[1], ('Clubs', null)),
        );
        expect(stored().topicIds, unorderedEquals(['f', 'b', ...made]));
        expect(
          (cards()['w']!.state, cards()['w']!.topics.length),
          (GaiaCardState.accepted, 3),
        );

        // The text and a topic together.
        decide('x', [
          const GaiaTopicChange(add: false, topicId: 'f', path: 'Food'),
        ], text: 'A3 is due Friday');
        expect(stored().text, 'A3 is due Friday');
        expect(stored().topicIds, unorderedEquals(['b', ...made]));

        // A topic gone since the offer is skipped; the rest goes on.
        request(async, 'deleteTopic', {'topicId': 'n'});
        final partly = decide('y', [
          const GaiaTopicChange(add: true, topicId: 'n', path: 'Notes'),
          const GaiaTopicChange(add: true, topicId: 'a', path: 'School'),
        ]);
        expect(partly['skipped'], ['Notes']);
        expect(stored().topicIds, contains('a'));
        expect([for (final c in cards()['y']!.topics) c.path], ['School']);

        // The last topic removed: Unsorted.
        decide('z', [
          for (final id in stored().topicIds)
            GaiaTopicChange(add: false, topicId: id, path: id),
        ]);
        expect(stored().topicIds, isEmpty);
      });
    });

    test('archive, remember again, delete and undelete, pin; a proposal '
        'remembered with no chat id, and one an active one says merged', () {
      final repository = DriftGaiaRepository(db);
      run(show: true, memories: GaiaMemories(repository), (async, _) {
        repository.upsertMemory(memory('m1', 'I like tea'));
        repository.upsertMemory(
          memory('m2', 'I like naps', status: GaiaMemoryStatus.proposed),
        );
        repository.upsertMemory(
          memory('m3', 'I LIKE TEA', status: GaiaMemoryStatus.proposed),
        );
        async.flushMicrotasks();
        connect(async);
        GaiaMemory? read(String id) {
          GaiaMemory? found;
          repository.getMemory(id).then((m) => found = m);
          async.flushMicrotasks();
          return found;
        }

        request(async, 'archiveMemory', {'memoryId': 'm1'});
        expect(read('m1')!.status, GaiaMemoryStatus.archived);
        request(async, 'unarchiveMemory', {'memoryId': 'm1'});
        expect(read('m1')!.status, GaiaMemoryStatus.active);

        final remembered =
            request(async, 'decideMemory', {
                  'memoryId': 'm2',
                  'accept': true,
                  'text': 'I like naps',
                })!
                as Map;
        expect((remembered['id'], remembered['state']), ('m2', 'accepted'));
        expect(read('m2')!.status, GaiaMemoryStatus.active);
        final merged =
            request(async, 'decideMemory', {
                  'memoryId': 'm3',
                  'accept': true,
                  'text': 'I LIKE TEA',
                })!
                as Map;
        expect((merged['id'], merged['text']), ('m1', 'I like tea'));
        expect(read('m3')!.isDeleted, isTrue);

        request(async, 'archiveMemory', {'memoryId': 'm2'});
        repository.upsertMemory(memory('m4', 'I like naps'));
        async.flushMicrotasks();
        expect(
          refusal(() => request(async, 'unarchiveMemory', {'memoryId': 'm2'})),
          'Already remembered: I like naps',
        );

        request(async, 'deleteMemory', {'memoryId': 'm4'});
        expect(read('m4')!.isDeleted, isTrue);
        request(async, 'undeleteMemory', {'memoryId': 'm4'});
        expect(read('m4')!.isDeleted, isFalse);

        request(async, 'pinMemory', {'memoryId': 'm1', 'pinned': true});
        expect(read('m1')!.pinned, isTrue);
        repository.upsertMemory(memory('m5', 'x' * 1995));
        async.flushMicrotasks();
        expect(
          refusal(
            () =>
                request(async, 'pinMemory', {'memoryId': 'm5', 'pinned': true}),
          ),
          isNotEmpty,
        );
        expect(read('m5')!.pinned, isFalse);
      });
    });

    test('topic and filing requests go through GaiaMemories, with its '
        'refusals', () {
      final repository = DriftGaiaRepository(db);
      run(show: true, memories: GaiaMemories(repository), (async, _) {
        repository.upsertMemoryTopics(
          [
            topic('a', 'School'),
            topic('b', 'CS246', parentId: 'a'),
            topic('c', 'Food'),
          ],
          [
            memory('m1', 'Assignment 3 is due Friday', topicIds: ['a', 'c']),
          ],
        );
        async.flushMicrotasks();
        connect(async);
        GaiaMemoryList list() =>
            gaiaMemoryListFromJson(request(async, 'memories')! as Map);
        List<String> topicsOf(String id) =>
            list().memories.singleWhere((m) => m.id == id).topicIds;

        // Moved within School's subtree: Food stays.
        request(async, 'moveMemory', {
          'memoryId': 'm1',
          'topicId': 'b',
          'within': ['a', 'b'],
        });
        expect(topicsOf('m1'), unorderedEquals(['c', 'b']));
        request(async, 'removeMemoryTopic', {'memoryId': 'm1', 'topicId': 'c'});
        request(async, 'addMemoryTopic', {'memoryId': 'm1', 'topicId': 'a'});
        expect(topicsOf('m1'), unorderedEquals(['b', 'a']));

        request(async, 'renameTopic', {'topicId': 'c', 'name': 'Cooking'});
        expect(list().topics.singleWhere((t) => t.id == 'c').name, 'Cooking');
        expect(
          refusal(
            () =>
                request(async, 'moveTopic', {'topicId': 'a', 'parentId': 'b'}),
          ),
          contains('under itself'),
        );
        request(async, 'moveTopic', {'topicId': 'b', 'parentId': null});
        expect(list().topics.singleWhere((t) => t.id == 'b').parentId, isNull);
        request(async, 'mergeTopic', {'topicId': 'b', 'intoId': 'a'});
        expect(topicsOf('m1'), ['a']);
        request(async, 'deleteTopic', {'topicId': 'c'});
        expect([for (final t in list().topics) t.id], ['a']);
      });
    });

    test("a project's topic can't be merged away or deleted, and a pair kept "
        'apart drops out of the suggestions', () {
      final repository = DriftGaiaRepository(db);
      run(show: true, memories: GaiaMemories(repository), (async, _) {
        repository.upsertProject(
          GaiaProject(id: 'p1', name: 'Trip', createdAt: now, updatedAt: now),
        );
        repository.upsertMemoryTopics([
          topic(gaiaProjectTopicId('p1'), 'Trip', projectId: 'p1'),
          topic('t1', 'Cooking'),
          topic('t2', 'Cookings'),
        ], const []);
        async.flushMicrotasks();
        connect(async);
        expect(
          refusal(
            () => request(async, 'deleteTopic', {
              'topicId': gaiaProjectTopicId('p1'),
            }),
          ),
          contains("project's topic"),
        );
        expect(
          refusal(
            () => request(async, 'mergeTopic', {
              'topicId': gaiaProjectTopicId('p1'),
              'intoId': 't1',
            }),
          ),
          contains('merged into, not merged away'),
        );
        GaiaMemoryList list() =>
            gaiaMemoryListFromJson(request(async, 'memories')! as Map);
        expect(list().merges, hasLength(1));
        request(async, 'keepApart', {'topicId': 't1', 'intoId': 't2'});
        expect(list().merges, isEmpty);
      });
    });

    test('a suggested topic accepted makes it and files the memory there; '
        'dropped, it goes', () {
      final repository = DriftGaiaRepository(db);
      run(show: true, memories: GaiaMemories(repository), (async, _) {
        repository.upsertMemory(
          memory(
            'm1',
            'Exam on Monday',
            suggestedTopic: (name: 'Exams', parentId: null),
          ),
        );
        repository.upsertMemory(
          memory(
            'm2',
            'Quiz on Tuesday',
            suggestedTopic: (name: 'Quizzes', parentId: null),
          ),
        );
        async.flushMicrotasks();
        connect(async);
        request(async, 'acceptSuggestedTopic', {'memoryId': 'm1'});
        request(async, 'dropSuggestedTopic', {'memoryId': 'm2'});
        final list = gaiaMemoryListFromJson(request(async, 'memories')! as Map);
        final exams = list.topics.singleWhere((t) => t.name == 'Exams');
        final m1 = list.memories.singleWhere((m) => m.id == 'm1');
        final m2 = list.memories.singleWhere((m) => m.id == 'm2');
        expect(m1.topicIds, [exams.id]);
        expect(m1.suggestedTopic, isNull);
        expect(m2.topicIds, isEmpty);
        expect(m2.suggestedTopic, isNull);
      });
    });

    test("the review's undo puts a remembered proposal, a merge, a pin put "
        'off and a pair kept apart back', () {
      final repository = DriftGaiaRepository(db);
      run(show: true, memories: GaiaMemories(repository), (async, _) {
        repository.upsertMemoryTopics(
          [topic('a', 'Cooking'), topic('b', 'Cookings')],
          [
            memory('m1', 'Exam on Monday', status: GaiaMemoryStatus.proposed),
            memory('m2', 'I like soup', topicIds: ['b']),
          ],
        );
        repository.putMemoryHint((
          kind: GaiaMemoryHintKind.pinCandidate,
          subject: 'm2',
          until: null,
        ));
        async.flushMicrotasks();
        connect(async);
        GaiaMemoryList list() =>
            gaiaMemoryListFromJson(request(async, 'memories')! as Map);
        final before = list();
        GaiaMemory was(String id) =>
            before.memories.singleWhere((m) => m.id == id);
        Map<String, Object?> json(GaiaMemory memory) =>
            gaiaMemoryToJson(memory);

        // Remembered and pinned, then undone: proposed, unpinned.
        request(async, 'decideMemory', {
          'memoryId': 'm1',
          'accept': true,
          'text': 'Exam on Monday',
          'pin': true,
        });
        request(async, 'revertMemories', {
          'memories': [json(was('m1'))],
        });
        final m1 = list().memories.singleWhere((m) => m.id == 'm1');
        expect(m1.status, GaiaMemoryStatus.proposed);
        expect(m1.pinned, isFalse);

        // Declined (to the trash), then undone.
        request(async, 'decideMemory', {'memoryId': 'm1', 'accept': false});
        expect(list().memories.map((m) => m.id), isNot(contains('m1')));
        request(async, 'revertMemories', {
          'memories': [json(was('m1'))],
        });
        expect(list().memories.map((m) => m.id), contains('m1'));

        // Merged, then undone: the topic and its memory's filing are back.
        request(async, 'mergeTopic', {'topicId': 'b', 'intoId': 'a'});
        expect(list().topics.map((t) => t.id), ['a']);
        request(async, 'revertMemories', {
          'memories': [json(was('m2'))],
          'topics': [
            for (final topic in before.topics) gaiaMemoryTopicToJson(topic),
          ],
        });
        expect(list().topics.map((t) => t.id), unorderedEquals(['a', 'b']));
        expect(list().memories.singleWhere((m) => m.id == 'm2').topicIds, [
          'b',
        ]);

        // Not now, and kept apart, each undone: suggested again.
        expect(list().pins.map((p) => p.memory.id), ['m2']);
        request(async, 'pinLater', {'memoryId': 'm2'});
        expect(list().pins, isEmpty);
        request(async, 'undoPinLater', {'memoryId': 'm2'});
        expect(list().pins.map((p) => p.memory.id), ['m2']);
        expect(list().merges, hasLength(1));
        request(async, 'keepApart', {'topicId': 'b', 'intoId': 'a'});
        expect(list().merges, isEmpty);
        request(async, 'undoKeepApart', {'topicId': 'b', 'intoId': 'a'});
        expect(list().merges, hasLength(1));
      });
    });
  });

  group('drain (§3.2)', () {
    test('with no runs, finishes at once and launches nothing after', () {
      run(show: true, (async, host) {
        connect(async);
        companions.single.replies['drain'] = {'running': 0};
        var done = false;
        host.drain().then((_) => done = true);
        async.flushMicrotasks();
        expect(done, isTrue);
        companions.single.pipe.disconnect();
        async.elapse(const Duration(minutes: 2));
        expect(pipe.launches, hasLength(1));
      });
    });

    test('with runs, waits for the companion to say drained', () {
      run(show: true, (async, host) {
        connect(async);
        companions.single.replies['drain'] = {'running': 2};
        var done = false;
        host.drain().then((_) => done = true);
        async.elapse(const Duration(minutes: 5));
        expect(done, isFalse);
        companions.single.pipe.notify('drained');
        async.flushMicrotasks();
        expect(done, isTrue);
        expect(killed, isEmpty);
      });
    });

    test('a companion that does not answer is killed', () {
      run(show: true, (async, host) {
        connect(async);
        companions.single.pipe.frozen = true;
        var done = false;
        host.drain().then((_) => done = true);
        async.elapse(const Duration(seconds: 3));
        expect(done, isTrue);
        expect(killed, [companions.single.pid]);
      });
    });
  });

  group('screenshots (§15.1)', () {
    test('C and D capture the screen, then hand the companion the capture', () {
      run(show: true, (async, host) {
        connect(async);
        host
          ..onHotkey(GaiaHotkey.region)
          ..onHotkey(GaiaHotkey.screen);
        async.flushMicrotasks();
        expect(captured, hasLength(2));
        expect(companions.single.events.skip(1), [
          'capture region ${captured[0]} -1920 0 1920 1080',
          'capture screen ${captured[1]} -1920 0 1920 1080',
        ]);
      });
    });

    test('a capture launches a companion that is not running, which gets '
        'it on connecting', () {
      run((async, host) {
        host.onHotkey(GaiaHotkey.screen);
        async.flushMicrotasks();
        expect(pipe.launches, hasLength(1));
        connect(async);
        expect(companions.single.events, [
          'capture screen ${captured.single} -1920 0 1920 1080',
        ]);
      });
    });

    test('aborted, nothing is captured and the companion says why', () {
      run(show: true, (async, host) {
        connect(async);
        host.onHotkey(GaiaHotkey.abort);
        async.flushMicrotasks();
        host.onHotkey(GaiaHotkey.region);
        async.flushMicrotasks();
        expect(captured, isEmpty);
        expect(companions.single.events.last, 'refused aborted');
      });
    });

    test('with the vault unlocked, C and D still capture: Voyager keeps '
        'itself out of the picture', () {
      run(show: true, vaultUnlocked: true, (async, host) {
        connect(async);
        for (final hotkey in [GaiaHotkey.region, GaiaHotkey.screen]) {
          host.onHotkey(hotkey);
          async.flushMicrotasks();
        }
        expect(captured, hasLength(2));
        expect(
          companions.single.events.where((e) => e.startsWith('refused')),
          isEmpty,
        );
      });
    });

    test('captures older than an hour are swept', () {
      run(show: true, (async, host) {
        connect(async);
        final old = fs.file('captures/old.bmp')
          ..createSync(recursive: true)
          ..setLastModifiedSync(
            DateTime.now().subtract(const Duration(hours: 2)),
          );
        host.onHotkey(GaiaHotkey.region);
        async.flushMicrotasks();
        expect(old.existsSync(), isFalse);
      });
    });
  });

  group('window context (§15.4)', () {
    const chrome = (
      hwnd: 1,
      pid: 77,
      exe: 'chrome',
      app: 'Google Chrome',
      title: 'Pull requests',
      console: false,
    );

    /// The companion's last `context` event's params.
    Map<String, Object?>? lastContext;

    void listen() {
      final pipeEnd = companions.single.pipe;
      final onEvent = pipeEnd.onEvent!;
      pipeEnd.onEvent = (event, params) {
        if (event == 'context') lastContext = params;
        onEvent(event, params);
      };
    }

    setUp(() => lastContext = null);

    test('follows the summon with the window and its selection', () {
      run(show: true, (async, host) {
        connect(async);
        listen();
        foreground = chrome;
        uia = (url: 'github.com/pulls', selection: 'some code');
        host.onHotkey(GaiaHotkey.small);
        async.flushMicrotasks();
        expect(companions.single.events, contains('hotkey small false'));
        expect(lastContext, {
          'window': {
            'type': 'context',
            'app': 'Google Chrome',
            'title': 'Pull requests',
            'url': 'github.com/pulls',
          },
          'attach': true,
          'selection': 'some code',
        });
      });
    });

    group('the control under the cursor (§15.5)', () {
      Map<String, Object?>? lastPointed;
      void listenPointed() {
        lastPointed = null;
        final pipeEnd = companions.single.pipe;
        final onEvent = pipeEnd.onEvent!;
        pipeEnd.onEvent = (event, params) {
          if (event == 'pointed') lastPointed = params;
          onEvent(event, params);
        };
      }

      GaiaPointedControl control({
        String name = 'Submit',
        String? url,
        bool sensitive = false,
      }) => (
        type: 'Button',
        name: name,
        value: null,
        sensitive: sensitive,
        left: 10,
        top: 20,
        width: 30,
        height: 40,
        url: url,
      );

      test('comes with its crop, by the window under the cursor', () {
        run(show: true, (async, host) {
          connect(async);
          listenPointed();
          foreground = chrome;
          underCursor = (
            x: 15,
            y: 25,
            window: (
              hwnd: 2,
              pid: 90,
              exe: 'Code',
              app: 'Visual Studio Code',
              title: '',
              console: false,
            ),
          );
          pointedControl = control();
          host.onHotkey(GaiaHotkey.small);
          async.flushMicrotasks();
          final part =
              GaiaPart.fromJson((lastPointed!['control']! as Map).cast())
                  as GaiaElementPart;
          expect(part.label, 'Button · Submit · in Visual Studio Code');
          expect(lastPointed!['crop'], isA<String>());
          expect(controlCrops.single, (
            left: 10,
            top: 20,
            width: 30,
            height: 40,
          ));
        });
      });

      test('a sensitive field: refused, with nothing of it sent', () {
        run(show: true, (async, host) {
          connect(async);
          listenPointed();
          foreground = chrome;
          underCursor = (x: 15, y: 25, window: chrome);
          pointedControl = control(name: '', sensitive: true);
          host.onHotkey(GaiaHotkey.small);
          async.flushMicrotasks();
          expect(lastPointed, {'refused': 'sensitive'});
          expect(controlCrops, isEmpty);
        });
      });

      test('an excluded site under the cursor, though another app is in '
          'front: refused', () {
        run(show: true, (async, host) {
          connect(async);
          listenPointed();
          DriftGaiaRepository(db).upsertSettings(
            GaiaSettings.initial().copyWith(contextExclusions: ['rbc.com']),
          );
          async.flushMicrotasks();
          foreground = (
            hwnd: 2,
            pid: 90,
            exe: 'Code',
            app: 'Visual Studio Code',
            title: '',
            console: false,
          );
          underCursor = (x: 15, y: 25, window: chrome);
          pointedControl = control(url: 'https://www.rbc.com/login');
          host.onHotkey(GaiaHotkey.small);
          async.flushMicrotasks();
          expect(lastPointed, {'refused': 'excluded'});
          expect(controlCrops, isEmpty);
        });
      });

      test("a browser whose address can't be read, with a site on the list: "
          'refused', () {
        run(show: true, (async, host) {
          connect(async);
          listenPointed();
          DriftGaiaRepository(db).upsertSettings(
            GaiaSettings.initial().copyWith(contextExclusions: ['rbc.com']),
          );
          async.flushMicrotasks();
          foreground = chrome;
          underCursor = (x: 15, y: 25, window: chrome);
          pointedControl = control();
          host.onHotkey(GaiaHotkey.small);
          async.flushMicrotasks();
          expect(lastPointed, {'refused': 'unknown'});
          expect(controlCrops, isEmpty);
        });
      });

      test("an app that can't be named: refused, nothing read", () {
        run(show: true, (async, host) {
          connect(async);
          listenPointed();
          foreground = chrome;
          underCursor = (
            x: 15,
            y: 25,
            window: (
              hwnd: 2,
              pid: 90,
              exe: '',
              app: '',
              title: '',
              console: false,
            ),
          );
          pointedControl = control();
          host.onHotkey(GaiaHotkey.small);
          async.flushMicrotasks();
          expect(lastPointed, {'refused': 'unknown'});
          expect(controlCrops, isEmpty);
        });
      });

      test('Voyager with its vault unlocked: refused, nothing read', () {
        run(show: true, vaultUnlocked: true, (async, host) {
          connect(async);
          listenPointed();
          foreground = chrome;
          underCursor = (
            x: 15,
            y: 25,
            window: (
              hwnd: 2,
              pid: pid,
              exe: 'voyager',
              app: 'Voyager',
              title: '',
              console: false,
            ),
          );
          pointedControl = control();
          host.onHotkey(GaiaHotkey.small);
          async.flushMicrotasks();
          expect(lastPointed, {'refused': 'vault'});
          expect(controlCrops, isEmpty);
        });
      });

      test('aborted, nothing is read', () {
        run(show: true, (async, host) {
          connect(async);
          host.onHotkey(GaiaHotkey.abort);
          async.flushMicrotasks();
          foreground = chrome;
          underCursor = (x: 15, y: 25, window: chrome);
          pointedControl = control();
          host.onHotkey(GaiaHotkey.small);
          async.flushMicrotasks();
          expect(controlCrops, isEmpty);
        });
      });

      test('a summon from Gaia itself keeps what the companion has', () {
        run(show: true, (async, host) {
          connect(async);
          listenPointed();
          foreground = (
            hwnd: 3,
            pid: companions.single.pid,
            exe: 'voyager',
            app: 'Voyager',
            title: 'Gaia',
            console: false,
          );
          underCursor = (x: 15, y: 25, window: chrome);
          pointedControl = control();
          host.onHotkey(GaiaHotkey.small);
          async.flushMicrotasks();
          expect(lastPointed, isNull);
        });
      });
    });

    test('an excluded app or site sends nothing of it', () {
      run(show: true, (async, host) {
        connect(async);
        listen();
        foreground = chrome;
        uia = (url: 'https://www.rbc.com/login', selection: 'account');
        host.onHotkey(GaiaHotkey.small);
        async.flushMicrotasks();
        expect(lastContext!['window'], isNotNull);

        DriftGaiaRepository(db).upsertSettings(
          GaiaSettings.initial().copyWith(contextExclusions: ['rbc.com']),
        );
        async.flushMicrotasks();
        host.onHotkey(GaiaHotkey.large);
        async.flushMicrotasks();
        expect(lastContext, {'window': null, 'selection': null});

        foreground = (
          hwnd: 2,
          pid: 78,
          exe: '1Password',
          app: '1Password',
          title: 'Vault',
          console: false,
        );
        uia = (url: null, selection: 'hunter2');
        DriftGaiaRepository(db).upsertSettings(GaiaSettings.initial());
        async.flushMicrotasks();
        host.onHotkey(GaiaHotkey.large);
        async.flushMicrotasks();
        expect(lastContext, {'window': null, 'selection': null});
      });
    });

    test('turned off, the window still comes but not to attach', () {
      run(show: true, (async, host) {
        connect(async);
        listen();
        DriftGaiaRepository(
          db,
        ).upsertSettings(GaiaSettings.initial().copyWith(windowContext: false));
        async.flushMicrotasks();
        foreground = chrome;
        uia = (url: 'github.com', selection: 'x');
        host.onHotkey(GaiaHotkey.small);
        async.flushMicrotasks();
        expect(lastContext, {
          'window': {
            'type': 'context',
            'app': 'Google Chrome',
            'title': 'Pull requests',
            'url': 'github.com',
          },
          'attach': false,
          'selection': 'x',
        });
      });
    });

    test('a summon says where to give the foreground back to', () {
      run(show: true, (async, host) {
        connect(async);
        foreground = (
          hwnd: 42,
          pid: 90,
          exe: 'Code',
          app: 'Visual Studio Code',
          title: 'main.dart',
          console: false,
        );
        host.onHotkey(GaiaHotkey.small);
        async.flushMicrotasks();
        expect(
          companions.single.events,
          containsAllInOrder(['summon 42', 'hotkey small false']),
        );
      });
    });

    test("a summon from Gaia's own window leaves its context be", () {
      run(show: true, (async, host) {
        connect(async);
        listen();
        foreground = (
          hwnd: 3,
          pid: companions.single.pid,
          exe: 'voyager',
          app: 'Voyager',
          title: 'Gaia',
          console: false,
        );
        host.onHotkey(GaiaHotkey.small);
        async.flushMicrotasks();
        expect(lastContext, isNull);
      });
    });
  });

  group('selection (§15.2, §15.3)', () {
    const editor = (
      hwnd: 5,
      pid: 90,
      exe: 'Code',
      app: 'Visual Studio Code',
      title: 'main.dart - Voyager - Visual Studio Code',
      console: false,
    );

    test('E sends what UI Automation found, with its source', () {
      run(show: true, (async, host) {
        connect(async);
        foreground = editor;
        uia = (url: null, selection: 'final x = 1;');
        host.onHotkey(GaiaHotkey.selection);
        async.flushMicrotasks();
        expect(copies, isEmpty);
        expect(
          companions.single.events,
          contains(
            'selection final x = 1; Visual Studio Code — main.dart - Voyager',
          ),
        );
      });
    });

    test('E falls back to a copy when UI Automation finds nothing', () {
      run(show: true, (async, host) {
        connect(async);
        foreground = editor;
        copied = 'copied text';
        host.onHotkey(GaiaHotkey.selection);
        async.flushMicrotasks();
        expect(copies, ['Code']);
        expect(
          companions.single.events.where((e) => e.startsWith('selection')),
          ['selection copied text Visual Studio Code — main.dart - Voyager'],
        );
      });
    });

    test(
      'E over Gaia has it quote its own; E while the last still reads does '
      'nothing',
      () {
        run(show: true, (async, host) {
          connect(async);
          foreground = (
            hwnd: 3,
            pid: companions.single.pid,
            exe: 'voyager',
            app: 'Voyager',
            title: 'Gaia',
            console: false,
          );
          host.onHotkey(GaiaHotkey.selection);
          async.flushMicrotasks();
          expect(
            companions.single.events.where((e) => e.startsWith('selection')),
            isEmpty,
          );
          expect(
            companions.single.events.where((e) => e.startsWith('quote')),
            hasLength(1),
          );

          foreground = editor;
          copied = 'copied text';
          copyGate = Completer<void>();
          host.onHotkey(GaiaHotkey.selection);
          host.onHotkey(GaiaHotkey.selection);
          async.flushMicrotasks();
          copyGate!.complete();
          async.flushMicrotasks();
          expect(copies, ['Code']);
          expect(
            companions.single.events.where((e) => e.startsWith('selection')),
            ['selection copied text Visual Studio Code — main.dart - Voyager'],
          );
        });
      },
    );

    test('F arms pick-up; F again takes the selection without another '
        'pick-up event', () {
      run(show: true, (async, host) {
        connect(async);
        foreground = editor;
        uia = (url: null, selection: 'picked');
        host.onHotkey(GaiaHotkey.pickUp);
        async.flushMicrotasks();
        expect(companions.single.events.last, 'pickUp true');
        host.onHotkey(GaiaHotkey.pickUp);
        async.flushMicrotasks();
        final events = companions.single.events;
        expect(events.where((e) => e.startsWith('pickUp')), ['pickUp true']);
        expect(events, contains(startsWith('selection picked')));
      });
    });

    test('a cancel from the pill disarms it', () {
      run(show: true, (async, host) {
        connect(async);
        host.onHotkey(GaiaHotkey.pickUp);
        async.flushMicrotasks();
        companions.single.pipe.notify('pickUpCancelled');
        async.flushMicrotasks();
        host.onHotkey(GaiaHotkey.pickUp);
        async.flushMicrotasks();
        expect(companions.single.events.where((e) => e.startsWith('pickUp')), [
          'pickUp true',
          'pickUp true',
        ]);
      });
    });

    test('E reads nothing from an excluded app', () {
      run(show: true, (async, host) {
        connect(async);
        foreground = (
          hwnd: 6,
          pid: 91,
          exe: 'KeePassXC',
          app: 'KeePassXC',
          title: 'Passwords',
          console: false,
        );
        uia = (url: null, selection: 'hunter2');
        copied = 'hunter2';
        host.onHotkey(GaiaHotkey.selection);
        async.flushMicrotasks();
        expect(copies, isEmpty);
        expect(
          companions.single.events.where((e) => e.startsWith('selection')),
          ['selection null null'],
        );
        // An earlier summon's window doesn't stay in the draft.
        expect(companions.single.events.last, 'context null null');
      });
    });

    test('aborted, E reads nothing', () {
      run(show: true, (async, host) {
        connect(async);
        host.onHotkey(GaiaHotkey.abort);
        async.flushMicrotasks();
        foreground = editor;
        copied = 'x';
        host.onHotkey(GaiaHotkey.selection);
        async.flushMicrotasks();
        expect(copies, isEmpty);
        expect(companions.single.events.last, 'refused aborted');
      });
    });
  });

  group('accent', () {
    test('goes out in hello, and as an event when it changes', () {
      run(show: true, (async, host) {
        host.accent = 0xFF4CC38A;
        expect(connect(async)['accent'], 0xFF4CC38A);
        host
          ..accent = 0xFFFF7AB6
          ..accent = 0xFFFF7AB6;
        async.flushMicrotasks();
        expect(companions.single.events, [
          'hotkey window',
          'accent ${0xFFFF7AB6}',
        ]);
      });
    });
  });
}

/// Media whose images can't be taken off a chat.
class _FailingMedia implements GaiaMedia {
  @override
  Future<DateTime?> removeChat(String chatId) =>
      Future.error(StateError('media store unavailable'));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
