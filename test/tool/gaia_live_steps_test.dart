@Tags(['manual'])
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/features/gaia/host/gaia_os_control.dart';
import 'package:voyager/features/gaia/host/gaia_os_reads.dart';
import 'package:win32/win32.dart';

/// Runs `os_*` calls with no model on a window already open, as a live check
/// of a fix on a real site. GAIA_LIVE_HWND is the window, brought in front
/// first; GAIA_LIVE_STEPS a JSON file of `[{"tool": …, "args": {…}}]`; the
/// results go to GAIA_LIVE_OUT. Run it by path:
///   flutter test --run-skipped test/tool/gaia_live_steps_test.dart
void main() {
  test('runs the given os_* calls on the given window', () async {
    expect(
      SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2),
      isNot(0),
    );
    final env = Platform.environment;
    final hwnd = int.parse(env['GAIA_LIVE_HWND']!);
    final calls =
        (jsonDecode(File(env['GAIA_LIVE_STEPS']!).readAsStringSync()) as List)
            .cast<Map<String, Object?>>();
    final out = File(env['GAIA_LIVE_OUT']!)..writeAsStringSync('');
    final control = GaiaOsControl(
      companionPid: () => -1,
      exclusions: () => const [],
      vaultUnlocked: () => false,
    );
    final reads = GaiaOsReads(
      companionPid: () => -1,
      exclusions: () => const [],
      vaultUnlocked: () => false,
    );
    // Another window of the same Chrome, as another profile's, in front.
    if (GetForegroundWindow() != hwnd) {
      _toFront(hwnd);
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
    var n = 0;
    for (final call in calls) {
      // A window of its own process in front, as Chrome's list for a native
      // select, is left there: the Alt that brings it up would close it.
      if (_pidOf(GetForegroundWindow()) != _pidOf(hwnd)) {
        _toFront(hwnd);
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
      final wait = call['wait'];
      if (wait is int) await Future<void>.delayed(Duration(milliseconds: wait));
      final card = 'c${++n}';
      final started = DateTime.now();
      Object? result;
      try {
        if (call['tool'] == 'os_read_screen') {
          result = (await reads.read(
            'os_read_screen',
            (call['args']! as Map).cast<String, Object?>(),
          )).text;
        } else {
          await control.plan(
            'chat',
            card,
            call['tool']! as String,
            (call['args']! as Map).cast<String, Object?>(),
          );
          // Each run sends one step: go on to the card's last, or a stop.
          final steps = (call['args']! as Map)['steps'];
          final count = steps is List ? steps.length : 1;
          do {
            result = await control.run(card, once: false, check: () async {});
          } while (result is Map &&
              result['stopped'] == null &&
              (result['ran'] as int) < count);
        }
      } catch (error) {
        result = 'THREW $error';
      }
      final took = DateTime.now().difference(started).inMilliseconds;
      out.writeAsStringSync(
        '#$n ${call['tool']} ${jsonEncode(call['args'])} (${took}ms)\n'
        '  $result\n',
        mode: FileMode.append,
      );
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}

/// An Alt press lets a background process take the front.
void _toFront(int hwnd) {
  SetForegroundWindow(hwnd);
  if (GetForegroundWindow() == hwnd) return;
  final alt = calloc<INPUT>(2);
  for (var i = 0; i < 2; i++) {
    alt[i].type = INPUT_KEYBOARD;
    alt[i].ki.wVk = VK_MENU;
  }
  alt[1].ki.dwFlags = KEYEVENTF_KEYUP;
  SendInput(2, alt, sizeOf<INPUT>());
  calloc.free(alt);
  SetForegroundWindow(hwnd);
}

int _pidOf(int hwnd) {
  final pid = calloc<Uint32>();
  try {
    GetWindowThreadProcessId(hwnd, pid);
    return pid.value;
  } finally {
    calloc.free(pid);
  }
}
