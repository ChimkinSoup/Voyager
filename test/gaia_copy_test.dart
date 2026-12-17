import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/features/gaia/companion/gaia_copy.dart';
import 'package:voyager/features/gaia/companion/gaia_markdown.dart';

/// What copying from a message puts on the clipboard: its text, and as
/// Markdown for an app such as Obsidian that asks for it.
void main() {
  final windows = TargetPlatformVariant.only(TargetPlatform.windows);
  late String? plain;
  late String? markdown;

  setUp(() {
    plain = markdown = null;
    gaiaMarkdownClipboard = (text, written) {
      plain = text;
      markdown = written;
      return true;
    };
  });
  tearDown(() => gaiaMarkdownClipboard = null);

  Future<void> show(WidgetTester tester, String text) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          plain = markdown = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: VoyagerTheme.dark(),
        home: Scaffold(body: GaiaMarkdown(text: text)),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
  }

  /// Everything, by the keys.
  Future<void> copyAll(WidgetTester tester) async {
    await tester.tapAt(
      tester.getTopLeft(find.byType(RichText).first) + const Offset(2, 4),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump(const Duration(seconds: 1));
    await press(tester, LogicalKeyboardKey.keyA);
    await press(tester, LogicalKeyboardKey.keyC);
  }

  Future<void> drag(WidgetTester tester, Offset from, Offset to) async {
    final gesture = await tester.startGesture(
      from,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await gesture.moveTo(to);
    await tester.pump();
    await gesture.up();
    await tester.pump();
  }

  Finder text(String text) => find.textContaining(text);

  // Copied whole: the Markdown it was written as, and the text as given.
  for (final (name, source, shown) in [
    ('bold', 'Some **bold** text', 'Some bold text'),
    (
      'other marks',
      r'An *italic*, ~~struck~~, `code` and [a link](https://a.b/c)',
      'An italic, struck, code and a link',
    ),
    (
      'a link ending in its text',
      'See [docs](https://a.b/docs) here',
      'See docs here',
    ),
    (
      'bold with LaTeX',
      r'So **this $x_1 = \frac{a}{b}$ is** it',
      r'So this $x_1 = \frac{a}{b}$ is it',
    ),
    (
      'a numbered list',
      '1. **Open** it\n2. Close it\n   - nested\n   - more\n3. Done',
      '1. Open it\n2. Close it\n   - nested\n   - more\n3. Done',
    ),
    ('a list from 4', '4. four\n5. five', '4. four\n5. five'),
    ('a task list', '- [x] one\n- [ ] two **b**', '☑ one\n☐ two b'),
    (
      'blocks',
      '## Title\n\nPara **b**\n\n- only\n\n```dart\nfinal a = 1;\n```\n\n> quoted\n>\n> again\n\n'
          r'$$y_1$$',
      'Title\nPara b\nonly\nfinal a = 1;\nquoted\nagain\n'
          r'$$y_1$$',
    ),
    ('a table', '| A | B |\n| --- | --- |\n| **x** | y |', 'A\tB\nx\ty'),
  ]) {
    testWidgets('copies $name', (tester) async {
      await show(tester, source);
      await copyAll(tester);
      expect(markdown, source);
      expect(plain, shown);
    }, variant: windows);
  }

  testWidgets('part of some bold is bold, its marks off the spaces', (
    tester,
  ) async {
    await show(tester, 'one **two three** four');
    final line = tester.getRect(find.byType(RichText));
    // Each character is as wide as the test font's size.
    final size = line.width / 'one two three four'.length;
    Offset at(int i) => Offset(line.left + size * i, line.center.dy);
    await drag(tester, at(0), at(8));
    await press(tester, LogicalKeyboardKey.keyC);
    expect(plain, 'one two ');
    expect(markdown, 'one **two** ');
  }, variant: windows);

  testWidgets("a line of a list is only itself, two are marked, and one's "
      'parent only if it is selected', (tester) async {
    await show(tester, '1. one\n2. two\n   - in\n   - up');
    Offset start(String word) =>
        tester.getTopLeft(text(word)) + const Offset(0, 4);
    Offset end(String word) =>
        tester.getBottomRight(text(word)) - const Offset(0, 4);
    await drag(tester, start('two'), end('two'));
    await press(tester, LogicalKeyboardKey.keyC);
    expect((plain, markdown), ('two', 'two'));
    await tester.pump(const Duration(seconds: 1));
    await drag(tester, start('one'), end('two'));
    await press(tester, LogicalKeyboardKey.keyC);
    expect(plain, '1. one\n2. two');
    await tester.pump(const Duration(seconds: 1));
    await drag(tester, start('in'), end('up'));
    await press(tester, LogicalKeyboardKey.keyC);
    expect(plain, '- in\n- up');
  }, variant: windows);

  testWidgets("the menu's Copy has the Markdown too", (tester) async {
    await show(tester, 'Some **bold** text');
    final at = tester.getCenter(find.byType(RichText).first);
    for (var i = 0; i < 3; i++) {
      await tester.tapAt(at, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pump(const Duration(seconds: 1));
    await tester.tapAt(
      at,
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Copy'));
    await tester.pump(const Duration(seconds: 1));
    expect((plain, markdown), ('Some bold text', 'Some **bold** text'));
    expect(find.text('Copy'), findsNothing);
  }, variant: windows);

  for (final source in [r'So $a = b + c$ holds', r'$$a = b + c$$']) {
    testWidgets('Copy LaTeX, on $source', (tester) async {
      await show(tester, source);
      await tester.tapAt(
        tester.getCenter(find.byType(Math).last),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Copy LaTeX'));
      await tester.pump(const Duration(seconds: 1));
      expect(plain, 'a = b + c');
    }, variant: windows);
  }

  testWidgets('two clicks on a cut equation take it whole', (tester) async {
    await show(tester, r'So $a = b + c$ holds');
    for (var piece = 0; piece < 3; piece++) {
      for (final move in [0.0, 3.0]) {
        await tester.pump(const Duration(seconds: 1));
        final at = tester.getCenter(find.byType(Math).at(piece));
        await tester.tapAt(at, kind: PointerDeviceKind.mouse);
        await tester.pump(const Duration(milliseconds: 50));
        await drag(tester, at, at + Offset(move, 0));
        plain = null;
        await press(tester, LogicalKeyboardKey.keyC);
        expect(plain, r'$a = b + c$', reason: 'piece $piece, moved $move');
      }
    }
  }, variant: windows);

  test("web custom data is Chromium's pickle", () {
    final data = gaiaWebCustomData({'abc': 'de'});
    final words = ByteData.sublistView(data);
    expect(words.getUint32(0, Endian.little), data.length - 4);
    expect(words.getUint32(4, Endian.little), 1);
    expect(words.getUint32(8, Endian.little), 3);
    expect(utf8.decode(data.sublist(12, 20)), 'a\x00b\x00c\x00\x00\x00');
    expect(words.getUint32(20, Endian.little), 2);
    expect(utf8.decode(data.sublist(24)), 'd\x00e\x00');
  });
}
