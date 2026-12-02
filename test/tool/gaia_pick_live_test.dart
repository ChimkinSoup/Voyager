@Tags(['manual'])
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/features/gaia/host/gaia_os_control.dart';
import 'package:win32/win32.dart';

/// os_pick on fixtures 16-workday, 18-icims and 21-embed in a scratch Chrome,
/// with no model (BUG-506, 507, 509, 517, 519). Run it by path:
///   flutter test --run-skipped test/tool/gaia_pick_live_test.dart
void main() {
  setUpAll(() {
    expect(
      SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2),
      isNot(0),
    );
  });

  test('picks from a scrolling list in a real Chrome', () async {
    final profile = Directory.systemTemp.createTempSync('gaia_pick_chrome');
    final fixture = File(
      'qa/fixtures/routines/16-workday.html',
    ).absolute.uri.toString();
    final chrome = await Process.start(
      r'C:\Program Files\Google\Chrome\Application\chrome.exe',
      [
        '--user-data-dir=${profile.path}',
        '--remote-debugging-port=9333',
        '--no-first-run',
        '--no-default-browser-check',
        '--window-position=100,50',
        '--window-size=1000,900',
        '--new-window',
        fixture,
      ],
    );
    addTearDown(chrome.kill);

    WebSocket? socket;
    for (var i = 0; i < 50 && socket == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      try {
        final client = HttpClient();
        final request = await client.getUrl(
          Uri.parse('http://127.0.0.1:9333/json'),
        );
        final body = await (await request.close())
            .transform(utf8.decoder)
            .join();
        client.close();
        final page = (jsonDecode(body) as List).cast<Map>().firstWhere(
          (t) => t['type'] == 'page' && '${t['url']}'.contains('16-workday'),
        );
        socket = await WebSocket.connect('${page['webSocketDebuggerUrl']}');
      } catch (_) {}
    }
    expect(socket, isNotNull, reason: 'no DevTools page');
    final replies = socket!.asBroadcastStream();
    var id = 0;
    Future<Object?> js(String expression) async {
      final mine = ++id;
      socket!.add(
        jsonEncode({
          'id': mine,
          'method': 'Runtime.evaluate',
          'params': {'expression': expression, 'returnByValue': true},
        }),
      );
      final reply = await replies
          .map((m) => jsonDecode(m as String) as Map)
          .firstWhere((m) => m['id'] == mine);
      return ((reply['result'] as Map)['result'] as Map)['value'];
    }

    final control = GaiaOsControl(
      companionPid: () => -1,
      exclusions: () => const [],
      vaultUnlocked: () => false,
    );
    Future<void> check() async {}
    var n = 0;

    Future<int> front({
      String title = 'Workdayish — Software Developer Co-op',
    }) async {
      final hwnd = FindWindow(
        nullptr,
        '$title - Google Chrome'.toNativeUtf16(),
      );
      expect(hwnd, isNot(0));
      _toFront(hwnd);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(GetForegroundWindow(), hwnd);
      return hwnd;
    }

    Future<void> load(String query, String field) async {
      await js("location.href='$fixture$query'");
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      await js(
        "document.getElementById('$field').scrollIntoView({block:'center'})",
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await front();
    }

    Future<Map<String, Object?>> go(
      String tool,
      Map<String, Object?> args,
    ) async {
      var card = 'c${++n}';
      await control.plan('chat', card, tool, args);
      final result = await control.run(card, once: false, check: check);
      // Chrome builds its accessibility tree once first asked: one more look.
      if (!'${result['stopped']}'.contains('not on screen')) return result;
      await Future<void>.delayed(const Duration(seconds: 2));
      card = 'c${++n}';
      await control.plan('chat', card, tool, args);
      return control.run(card, once: false, check: check);
    }

    const province = 'Province or Territory Select One Required';
    final out = StringBuffer();

    // The list at its full height, a list with Ontario cut off at its edge,
    // and one with Ontario below it.
    for (final query in ['', '?provh=225', '?provh=150']) {
      await load(query, 'prov');
      final result = await go('os_pick', {
        'name': province,
        'option': 'Ontario',
      });
      final shown = await js("document.getElementById('prov').textContent");
      final open = await js("!!document.querySelector('.popup')");
      out.writeln('pick$query: $shown open=$open $result');
      expect(shown, 'Ontario', reason: 'pick$query: $result');
      expect(open, isFalse);
    }

    // No such option: the run stops, and the list it opened is closed.
    await load('?provh=150', 'prov');
    var result = await go('os_pick', {'name': province, 'option': 'Ontarioo'});
    var open = await js("!!document.querySelector('.popup')");
    out.writeln('no option: open=$open $result');
    expect(result['stopped'] ?? result['error'], isNotNull);
    expect(open, isFalse, reason: 'BUG-507');

    // The month spinner: typed into, never picked from.
    await load('', 'month');
    result = await go('os_pick', {'name': 'Month', 'option': '09'});
    out.writeln('spinner pick: $result');
    expect('$result', contains('spinner'));
    result = await go('os_type', {'name': 'Month', 'text': '09'});
    final month = await js("document.getElementById('month').value");
    out.writeln('spinner type: $month $result');
    expect(month, '9');

    // A skills box that keeps only its first input after a click, as
    // Workday's: the option is pasted, as one input (BUG-517).
    final icims = File(
      'qa/fixtures/routines/18-icims.html',
    ).absolute.uri.toString();
    await js("location.href='$icims'");
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    await js(
      "document.getElementById('skills').scrollIntoView({block:'center'})",
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await front(title: 'Talentish — QA Analyst Co-op');
    result = await go('os_pick', {
      'name': 'Type to Add Skills',
      'option': 'Python',
    });
    final chips = await js("document.getElementById('chips').textContent");
    final log = await js("qaLog.join(' | ')");
    out.writeln('skills: $chips $result\n  $log');
    expect(chips, 'Python', reason: '$result $log');
    expect('$log', isNot(contains('remounted with P |')));

    File(
      '${Directory.systemTemp.path}/gaia_pick_live.txt',
    ).writeAsStringSync(out.toString());
    socket.close();
  }, timeout: const Timeout(Duration(minutes: 3)));

  // Not BUG-519 itself: its hit test giving the frame's Document didn't
  // happen here, with or without the fix. Real Greenhouse embeds differ.
  test("picks in a form embedded from another site, which Chrome runs in a "
      'frame of its own (BUG-519)', () async {
    Future<void> serve(HttpRequest request) async {
      final file = File(
        'qa/fixtures/routines/${request.uri.pathSegments.lastOrNull ?? ''}',
      );
      if (file.existsSync()) {
        request.response.headers.contentType = ContentType.html;
        await request.response.addStream(file.openRead());
      } else {
        request.response.statusCode = 404;
      }
      await request.response.close();
    }

    // The fixtures on 127.0.0.1 for the page, and on localhost, another site,
    // for the form in it.
    for (final host in [
      InternetAddress.loopbackIPv4,
      InternetAddress.loopbackIPv6,
    ]) {
      final server = await HttpServer.bind(host, 8766, v6Only: true)
        // Not Dart's X-Frame-Options: SAMEORIGIN, which keeps the form out of
        // the page.
        ..defaultResponseHeaders.clear();
      addTearDown(server.close);
      server.listen(serve);
    }
    final profile = Directory.systemTemp.createTempSync('gaia_pick_chrome');
    final chrome = await Process.start(
      r'C:\Program Files\Google\Chrome\Application\chrome.exe',
      [
        '--user-data-dir=${profile.path}',
        '--no-first-run',
        '--no-default-browser-check',
        '--window-position=100,50',
        '--window-size=1000,900',
        '--new-window',
        'http://127.0.0.1:8766/21-embed.html?low=1500',
      ],
    );
    addTearDown(chrome.kill);
    await Future<void>.delayed(const Duration(seconds: 4));
    final hwnd = FindWindow(
      nullptr,
      'Carmaker Careers — Robotics Software Intern - Google Chrome'
          .toNativeUtf16(),
    );
    expect(hwnd, isNot(0));
    _toFront(hwnd);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(GetForegroundWindow(), hwnd);

    final control = GaiaOsControl(
      companionPid: () => -1,
      exclusions: () => const [],
      vaultUnlocked: () => false,
    );
    // Scrolled down to the form, as the agent did on Lucid's page: Chrome
    // shows no controls of a frame out of view.
    await control.plan('chat', 'scroll', 'os_scroll', {
      'direction': 'down',
      'amount': 15,
    });
    await control.run('scroll', once: false, check: () async {});
    await Future<void>.delayed(const Duration(seconds: 1));
    // Chrome builds its accessibility tree once first asked: one more look.
    Map<String, Object?> result = const {};
    for (var tries = 0; tries < 2; tries++) {
      await control.plan('chat', 'c$tries', 'os_pick', {
        'name': 'Country',
        'option': 'Canada',
      });
      result = await control.run('c$tries', once: false, check: () async {});
      if (!'${result['stopped']}'.contains('not on screen')) break;
      await Future<void>.delayed(const Duration(seconds: 2));
    }
    File(
      '${Directory.systemTemp.path}/gaia_pick_embed_live.txt',
    ).writeAsStringSync('$result');
    expect(result['stopped'], isNull, reason: '$result');
    expect('${result['how']}', contains('Canada +1'));
  }, timeout: const Timeout(Duration(minutes: 2)));
}

/// [hwnd] brought to the front, with an Alt press if Windows refused it, as
/// it can while another process's window has the focus. Not always: Chrome
/// takes a lone Alt to its menu button.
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
