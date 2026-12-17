import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/features/gaia/companion/gaia_markdown.dart';
import 'package:voyager/features/gaia/companion/gaia_notch.dart';

void main() {
  group('gaiaMarkdownBlocks', () {
    test('cuts at a blank line before an unindented line', () {
      expect(gaiaMarkdownBlocks('One\ntwo\n\nThree\n\n# Four'), [
        'One\ntwo',
        'Three',
        '# Four',
      ]);
    });

    test('keeps a fence whole, blank lines and all, even unclosed', () {
      const fenced = '```dart\nfinal a = 1;\n\nfinal b = 2;\n```';
      expect(gaiaMarkdownBlocks('Intro\n\n$fenced\n\nAfter'), [
        'Intro',
        fenced,
        'After',
      ]);
      expect(gaiaMarkdownBlocks('Intro\n\n```\nopen\n\nstill code'), [
        'Intro',
        '```\nopen\n\nstill code',
      ]);
    });

    test('keeps a loose list together, and an indented continuation', () {
      expect(gaiaMarkdownBlocks('1. a\n\n2. b\n\n   more of b\n\nAfter'), [
        '1. a\n\n2. b\n\n   more of b',
        'After',
      ]);
    });

    test('cuts before an unindented heading, blank line or not', () {
      expect(
        gaiaMarkdownBlocks('# One\n- a\n- b\n## Two\nText\n  # in a\n#tag'),
        ['# One\n- a\n- b', '## Two\nText\n  # in a\n#tag'],
      );
    });

    test('the finished blocks keep their text as more streams in', () {
      final early = gaiaMarkdownBlocks('Para one.\n\nPara tw');
      final later = gaiaMarkdownBlocks('Para one.\n\nPara two.\n\n- a');
      expect(later.first, early.first);
    });
  });

  group('gaiaLinkTarget', () {
    test('follows only http and https', () {
      expect(gaiaLinkTarget('https://example.com/a'), isNotNull);
      expect(gaiaLinkTarget('http://example.com'), isNotNull);
      expect(gaiaLinkTarget('javascript:alert(1)'), isNull);
      expect(gaiaLinkTarget('file:///C:/Windows'), isNull);
      expect(gaiaLinkTarget('mailto:a@b.c'), isNull);
    });

    test('a path only when it exists here, a cited line aside', () {
      final dir = Directory.systemTemp.createTempSync('gaia_md');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}${Platform.pathSeparator}notes.txt')
        ..writeAsStringSync('x');
      expect(gaiaLinkTarget(file.path), Uri.file(file.path, windows: true));
      expect(gaiaLinkTarget('${file.path}:12'), isNotNull);
      expect(gaiaLinkTarget(dir.path), isNotNull);
      expect(gaiaLinkTarget(r'C:\no\such\place_gaia.txt'), isNull);
    }, testOn: 'windows');

    test('a path written before it exists links once it does', () async {
      final dir = Directory.systemTemp.createTempSync('gaia_md');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}${Platform.pathSeparator}later.txt';
      expect(gaiaLinkTarget(path), isNull);
      File(path).writeAsStringSync('x');
      await Future<void>.delayed(const Duration(seconds: 6));
      expect(gaiaLinkTarget(path), isNotNull);
    }, testOn: 'windows');
  });

  group('gaiaOpensDirectly', () {
    bool opens(String path) => gaiaOpensDirectly(Uri.file(path, windows: true));

    test('a URL, and a file of a type that runs nothing', () {
      expect(gaiaOpensDirectly(Uri.parse('https://a.com/b.exe')), isTrue);
      expect(opens(r'C:\a b\notes.txt'), isTrue);
      expect(opens(r'C:\a\REPORT.PDF'), isTrue);
    });

    test('not a program, a script or a type it does not know', () {
      for (final path in [
        r'C:\a\payload.exe',
        r'C:\a\payload.BAT',
        r'C:\a\payload.lnk',
        r'C:\a\payload.ps1',
        r'C:\a\payload.py',
        r'C:\a\payload.js',
        r'C:\a\page.html',
        r'C:\a\book.xlsm',
        r'C:\a\notes.txt.exe',
        r'C:\a\no_extension',
        r'C:\a\payload.exe.',
      ]) {
        expect(opens(path), isFalse, reason: path);
      }
    });

    test('a folder, whatever its name', () {
      final dir = Directory.systemTemp.createTempSync('gaia_md');
      addTearDown(() => dir.deleteSync(recursive: true));
      final folder = Directory('${dir.path}${Platform.pathSeparator}odd.exe')
        ..createSync();
      expect(opens(folder.path), isTrue);
    }, testOn: 'windows');
  });

  group('gaiaHrefTarget', () {
    test("leaves a URL's escapes as they are", () {
      expect(
        '${gaiaHrefTarget('https://a.com/?q=a%26b')}',
        'https://a.com/?q=a%26b',
      );
      expect(
        '${gaiaHrefTarget('https://a.com/caf%E9')}',
        'https://a.com/caf%E9',
      );
    });

    test('unescapes a path, as the parser escapes its backslashes', () {
      final dir = Directory.systemTemp.createTempSync('gaia md');
      addTearDown(() => dir.deleteSync(recursive: true));
      expect(gaiaHrefTarget(Uri.encodeFull(dir.path)), isNotNull);
    }, testOn: 'windows');

    test("a path that doesn't decode stays text", () {
      expect(gaiaHrefTarget('C:/caf%E9'), isNull);
    });
  });

  Future<void> pump(WidgetTester tester, String text, {double width = 600}) =>
      tester.pumpWidget(
        MaterialApp(
          theme: VoyagerTheme.dark(),
          home: Scaffold(
            body: SizedBox(
              width: width,
              child: GaiaMarkdown(text: text),
            ),
          ),
        ),
      );

  String plain(WidgetTester tester) => [
    for (final element in find.byType(RichText).evaluate())
      (element.widget as RichText).text.toPlainText(),
  ].join('|');

  testWidgets('renders blocks without their syntax', (tester) async {
    await pump(
      tester,
      '# Title\n\nSome **bold** and `code`.\n\n- one\n- two\n\n'
      '> quoted\n\n| a | b |\n|---|---|\n| 1 | 2 |',
    );
    final text = plain(tester);
    expect(text, contains('Title'));
    expect(text, contains('Some bold and code.'));
    expect(text, isNot(contains('**')));
    expect(text, contains('•'));
    expect(text, contains('one'));
    expect(text, contains('quoted'));
    expect(find.byType(Table), findsOneWidget);
  });

  testWidgets('a table sizes its columns to the math in its cells', (
    tester,
  ) async {
    // From a reply that left its chat blank: `\binom` and `\sqrt` typeset
    // with a LayoutBuilder, which throws when the table asks its width.
    await pump(
      tester,
      r'| $x$ | $\binom{8}{x}\binom{6}{3-x}$ | $\sqrt{x}$ |'
      '\n|---|---|---|\n'
      r'| 0 | $\frac{20}{364}$ | $-3$ |'
      // `\overline` does too, and a dry layout reached it through the row
      // that sets inline math on the baseline.
      '\n'
      r'| 1 | $x + \overline{x} = 1$, $x \cdot \overline{x} = 0$ | $0$ |',
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    // Each shown whole, not scrolled within a column too narrow for it.
    for (final math in find.byType(Math).evaluate()) {
      final scroll = find.ancestor(
        of: find.byWidget(math.widget),
        matching: find.byType(SingleChildScrollView),
      );
      expect(
        tester.getSize(scroll.first).width,
        moreOrLessEquals(tester.getSize(find.byWidget(math.widget)).width),
      );
    }
  });

  testWidgets('math grows with the text scaler, nonlinear too (BUG-759)', (
    tester,
  ) async {
    Future<List<Size>> sizes(TextScaler scaler) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        MaterialApp(
          theme: VoyagerTheme.dark(),
          home: MediaQuery(
            data: MediaQueryData(textScaler: scaler),
            child: Scaffold(
              body: SizedBox(
                width: 600,
                child: GaiaMarkdown(
                  text:
                      r'Inline $x^2 + y$ here.'
                      '\n\n'
                      r'$$x^2 + y$$',
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      // As drawn: an inline span scales its math by a transform.
      return [
        for (final math in find.byType(Math).evaluate())
          tester.getRect(find.byWidget(math.widget)).size,
      ];
    }

    final plain = await sizes(TextScaler.noScaling);
    expect(plain, isNotEmpty);
    // Android's scaler leaves the deprecated textScaleFactor at 1; a linear
    // one doesn't, and inline math once grew twice under it.
    for (final scaler in [
      const _ScaleOnly(1.3),
      const TextScaler.linear(1.3),
    ]) {
      final scaled = await sizes(scaler);
      for (final (i, size) in scaled.indexed) {
        expect(size.width, moreOrLessEquals(plain[i].width * 1.3, epsilon: 1));
      }
    }
  });

  testWidgets('shown math takes a new text scale without being built anew '
      '(BUG-759)', (tester) async {
    Future<double> width(TextScaler scaler) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: VoyagerTheme.dark(),
          home: MediaQuery(
            data: MediaQueryData(textScaler: scaler),
            child: Scaffold(
              body: SizedBox(
                width: 600,
                child: GaiaMarkdown(text: r'$$x^2 + y$$'),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return tester.getSize(find.byType(Math)).width;
    }

    final plain = await width(TextScaler.noScaling);
    // As when the phone's font size changes with a chat open.
    expect(
      await width(const TextScaler.linear(1.3)),
      moreOrLessEquals(plain * 1.3, epsilon: 1),
    );
  });

  group('a table with a column wider than 320', () {
    double tableWidth(WidgetTester tester) =>
        tester.getSize(find.byType(Table)).width;
    List<double> columnWidths(WidgetTester tester) {
      final table = tester.renderObject<RenderTable>(find.byType(Table));
      return [for (final cell in table.row(0)) cell.size.width];
    }

    void widen(WidgetTester tester) {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    final words = List.filled(60, 'word').join(' ');

    testWidgets('shows its math whole where there is room', (tester) async {
      widen(tester);
      // From a reply whose formula was cut off in a half-empty chat.
      await pump(
        tester,
        '| Code / Condition | Justification |\n|---|---|\n'
        r'| $\quad\lparen\!\lvert\ (k+1)^2 + (r - d) = n \land '
        r'd + 2 = 2(k+1) + 1\ \rvert\!\rparen$ | implied (b) |',
        width: 860,
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      // Its pieces, cut after each operator, on one line, none scrolled.
      final maths = find.byType(Math).evaluate().toList();
      expect(maths.length, greaterThan(1));
      final pieces = [
        for (final math in maths) tester.getRect(find.byWidget(math.widget)),
      ];
      for (final (i, math) in maths.indexed) {
        expect(pieces[i].top, lessThan(pieces[0].bottom));
        expect(pieces[i].bottom, greaterThan(pieces[0].top));
        final scroll = find.ancestor(
          of: find.byWidget(math.widget),
          matching: find.byType(SingleChildScrollView),
        );
        expect(
          tester.getSize(scroll.first).width,
          moreOrLessEquals(pieces[i].width, epsilon: 0.01),
        );
      }
      expect(pieces.last.right - pieces.first.left, greaterThan(320));
      expect(tableWidth(tester), lessThanOrEqualTo(860));
    });

    testWidgets('fills the room, its short column left whole', (tester) async {
      widen(tester);
      await pump(
        tester,
        '| a | b |\n|---|---|\n| $words | short |',
        width: 860,
      );
      expect(tableWidth(tester), moreOrLessEquals(860));
      // As wide as alone, for its 5 letters and the padding.
      final short = columnWidths(tester)[1];
      await pump(tester, '| b |\n|---|\n| short |', width: 860);
      expect(short, moreOrLessEquals(tableWidth(tester)));
    });

    testWidgets('keeps it at 320 and scrolls without room', (tester) async {
      await pump(
        tester,
        '| a | b |\n|---|---|\n| $words | $words |',
        width: 400,
      );
      expect(columnWidths(tester), [320, 320]);
      expect(tableWidth(tester), 640);
    });

    testWidgets('follows the room as it changes', (tester) async {
      widen(tester);
      final text = '| a | b |\n|---|---|\n| $words | $words |';
      for (final (width, table) in [
        (400.0, 640.0),
        (900.0, 900.0),
        (700.0, 700.0),
      ]) {
        await pump(tester, text, width: width);
        expect(tableWidth(tester), moreOrLessEquals(table), reason: '$width');
      }
    });
  });

  testWidgets('inline math sits on the line of text it is in', (tester) async {
    // A centred `$n$`, with nothing below its baseline, rode above the line.
    await pump(tester, r'so $n$ flags and $np(1-p)$ ok');
    // Asked outside a layout, as only a check of intrinsics may.
    double baselineOf(RenderBox box) {
      RenderObject.debugCheckingIntrinsics = true;
      try {
        final baseline = box.getDistanceToBaseline(TextBaseline.alphabetic)!;
        return box.localToGlobal(Offset(0, baseline)).dy;
      } finally {
        RenderObject.debugCheckingIntrinsics = false;
      }
    }

    final line = baselineOf(
      tester.renderObject<RenderParagraph>(find.byType(RichText).first),
    );
    final maths = find.byType(Math);
    // `$np(1-$` and `$p)$`, cut after the minus.
    expect(maths, findsNWidgets(3));
    for (final (i, math) in maths.evaluate().indexed) {
      expect(
        baselineOf(math.renderObject! as RenderBox),
        moreOrLessEquals(line, epsilon: 0.5),
        reason: 'math $i',
      );
    }
  });

  testWidgets('math in a bold header or bold text keeps its weight', (
    tester,
  ) async {
    // Math.tex turns a weight into upright bold glyphs that spill out of
    // their box, so a header's fraction was cut off at the bottom.
    await pump(
      tester,
      '| \$\\frac{a}{364}\$ |\n|---|\n| 1 |\n\n**Bold \$x\$**',
    );
    final maths = tester.widgetList<Math>(find.byType(Math));
    expect(maths, hasLength(2));
    for (final math in maths) {
      expect(math.textStyle?.fontWeight, FontWeight.normal);
    }
  });

  /// Every span that's a link.
  List<TextSpan> links(WidgetTester tester) {
    final found = <TextSpan>[];
    for (final element in find.byType(RichText).evaluate()) {
      (element.widget as RichText).text.visitChildren((span) {
        if (span is TextSpan && span.recognizer is TapGestureRecognizer) {
          found.add(span);
        }
        return true;
      });
    }
    return found;
  }

  String linkText(WidgetTester tester) =>
      links(tester).map((span) => span.text).join();

  testWidgets("with no menu given, right-click shows Gaia's", (tester) async {
    await pump(tester, 'Some words to select.');
    final word = tester.getCenter(find.byType(RichText));
    // A double click selects the word under it.
    await tester.tapAt(word, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(word, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tapAt(
      word,
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byType(GaiaMenu), findsOneWidget);
    expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
    expect(find.text('Copy'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  group('right-clicking', () {
    late List<String> copied;

    Future<void> show(WidgetTester tester, String text) async {
      copied = [];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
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
      await pump(tester, text);
      // The texts join the selection in the frames after they're built.
      await tester.pumpAndSettle();
    }

    Future<void> rightClick(WidgetTester tester, String text) async {
      await tester.tapAt(
        // Its start, as a long path wraps.
        tester.getTopLeft(
              find.byWidgetPredicate(
                (widget) =>
                    widget is RichText && widget.text.toPlainText() == text,
              ),
            ) +
            const Offset(5, 5),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      // Gaia's menu takes clicks once its rows are in.
      await tester.pump(const Duration(seconds: 1));
    }

    Future<String> copy(WidgetTester tester, String on, String item) async {
      await rightClick(tester, on);
      await tester.tap(find.text(item));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      return copied.removeLast();
    }

    final windows = TargetPlatformVariant.only(TargetPlatform.windows);

    testWidgets('a link copies its URL, and other text offers none', (
      tester,
    ) async {
      await show(
        tester,
        '[the **docs**](https://example.com/a?q=a%26b)\n\nOther words.',
      );
      expect(
        await copy(tester, 'the docs', 'Copy link'),
        'https://example.com/a?q=a%26b',
      );
      expect(find.text('Copy link'), findsNothing);
      await rightClick(tester, 'Other words.');
      expect(find.text('Select all'), findsOneWidget);
      expect(find.text('Copy link'), findsNothing);
    }, variant: windows);

    testWidgets('a heading copies its section as written', (tester) async {
      await show(
        tester,
        'Intro\n\n# One\nText **bold**\n## Sub\n\n- a\n- b\n\n'
        '```\n# not a heading\n```\n\nTwo\n===\nEnd\n\n> # Quoted',
      );
      const sub = '## Sub\n\n- a\n- b\n\n```\n# not a heading\n```';
      expect(
        await copy(tester, 'One', 'Copy section'),
        '# One\nText **bold**\n$sub',
      );
      expect(await copy(tester, 'Sub', 'Copy section'), sub);
      expect(
        await copy(tester, 'Two', 'Copy section'),
        'Two\n===\nEnd\n\n> # Quoted',
      );
      for (final other in ['Intro', 'Quoted']) {
        await rightClick(tester, other);
        expect(find.text('Select all'), findsOneWidget);
        expect(find.text('Copy section'), findsNothing);
      }
    }, variant: windows);

    testWidgets('one of two blocks the same copies its own section', (
      tester,
    ) async {
      await show(tester, '## Same\n\nfirst\n\n## Same\n\nsecond');
      final headings = find.byWidgetPredicate(
        (widget) => widget is RichText && widget.text.toPlainText() == 'Same',
      );
      for (final (i, body) in ['first', 'second'].indexed) {
        await tester.tapAt(
          tester.getCenter(headings.at(i)),
          buttons: kSecondaryButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.tap(find.text('Copy section'));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(copied.last, '## Same\n\n$body');
      }
    }, variant: windows);

    testWidgets('a table copies as a spreadsheet pastes it', (tester) async {
      await show(
        tester,
        '| Name | Note |\n|---|---|\n| **a** | "quoted" one |\n| b | |\n\nAfter',
      );
      expect(
        await copy(tester, 'Name', 'Copy table'),
        'Name\tNote\na\t"""quoted"" one"\nb\t',
      );
      await rightClick(tester, 'After');
      expect(find.text('Copy table'), findsNothing);
    }, variant: windows);

    testWidgets('blank space offers nothing the last right-click did', (
      tester,
    ) async {
      await show(tester, '# Title\n\nBody');
      await rightClick(tester, 'Title');
      expect(find.text('Copy section'), findsOneWidget);
      await tester.tapAt(
        const Offset(590, 50),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      expect(find.text('Select all'), findsOneWidget);
      expect(find.text('Copy section'), findsNothing);
    }, variant: windows);

    testWidgets('an equation opens the menu, and is not selected by it', (
      tester,
    ) async {
      await show(
        tester,
        r'| A |'
        '\n|---|\n'
        r'| $x^2$ |',
      );
      await tester.tapAt(
        tester.getCenter(find.byType(Math)),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Select all'), findsOneWidget);
      expect(find.text('Copy'), findsNothing);
      await tester.tap(find.text('Copy table'));
      expect(
        copied.single,
        'A\n'
        r'$x^2$',
      );
    }, variant: windows);

    group('a selection in a table copies', () {
      const table =
          'Before\n\n| A | B | C |\n|---|---|---|\n| one | | "x" |\n'
          r'| two | $y^2$ | three |'
          '\n\nAfter';

      Offset end(WidgetTester tester, String text, {required bool start}) {
        final rect = tester.getRect(
          find.byWidgetPredicate(
            (widget) => widget is RichText && widget.text.toPlainText() == text,
          ),
        );
        return start
            ? rect.centerLeft + const Offset(1, 0)
            : rect.centerRight - const Offset(1, 0);
      }

      Future<String> drag(WidgetTester tester, String from, String to) async {
        await show(tester, table);
        final gesture = await tester.startGesture(
          end(tester, from, start: true),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        await gesture.moveTo(end(tester, to, start: false));
        await tester.pump();
        await gesture.up();
        await tester.pump();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
        return copied.single;
      }

      testWidgets('its cells tabbed, a line a row, between the text', (
        tester,
      ) async {
        expect(
          await drag(tester, 'Before', 'After'),
          'Before\nA\tB\tC\none\t\t"x"\n'
          r'two'
          '\t'
          r'$y^2$'
          '\tthree\nAfter',
        );
      }, variant: windows);

      testWidgets('lined up, from the middle of a row', (tester) async {
        expect(await drag(tester, 'C', 'two'), '\t\tC\none\t\t"x"\ntwo\t\t');
      }, variant: windows);

      testWidgets('one cell alone as it is', (tester) async {
        expect(await drag(tester, 'three', 'three'), 'three');
      }, variant: windows);
    });

    testWidgets('a code block copies that one', (tester) async {
      await show(tester, '```\nfirst\n```\n\n```\nsecond\n```');
      expect(await copy(tester, 'second', 'Copy code'), 'second');
    }, variant: windows);

    testWidgets(
      'a file link offers its folder, a folder link only its path',
      (tester) async {
        final dir = Directory.systemTemp.createTempSync('gaia_md');
        addTearDown(() => dir.deleteSync(recursive: true));
        final file = File('${dir.path}\\notes.txt')..writeAsStringSync('x');
        await show(tester, '`${file.path}`\n\n`${dir.path}`');
        await rightClick(tester, file.path);
        expect(find.text('Show in folder'), findsOneWidget);
        expect(await copy(tester, dir.path, 'Copy path'), dir.path);
        await rightClick(tester, dir.path);
        expect(find.text('Show in folder'), findsNothing);
      },
      variant: windows,
      skip: !Platform.isWindows,
    );
  });

  group('references', () {
    test('a text with a definition stays one block', () {
      const text = 'See [docs][ref].\n\nMore.\n\n[ref]: https://example.com';
      expect(gaiaMarkdownBlocks(text), [text]);
    });

    testWidgets('a link finds its definition in a later block', (tester) async {
      await pump(tester, 'See [docs][ref].\n\n[ref]: https://example.com');
      expect(plain(tester), isNot(contains('[ref]')));
      expect(linkText(tester), 'docs');
    });

    testWidgets('a footnote finds its note in a later block', (tester) async {
      await pump(tester, 'A claim.[^1]\n\n[^1]: The note.');
      expect(plain(tester), isNot(contains('[^1]')));
      expect(plain(tester), contains('The note.'));
    });
  });

  group('link text', () {
    testWidgets('keeps its formatting, every part of it the link', (
      tester,
    ) async {
      await pump(tester, '[**bold** and `code` link](https://example.com)');
      expect(linkText(tester), 'bold and code link');
      expect(links(tester).first.style!.fontWeight, FontWeight.w700);
    });

    testWidgets('of an image is its alt text', (tester) async {
      await pump(tester, '[![build](https://x.com/b.png)](https://x.com)');
      expect(linkText(tester), 'build');
    });
  });

  testWidgets('a task item counts in its list', (tester) async {
    await pump(tester, '1. [x] done\n2. plain\n3. last');
    final text = plain(tester);
    expect(text, contains('2.'));
    expect(text, contains('3.'));
    expect(text, isNot(contains('1.')));
  });

  group('task checkboxes', () {
    final circles = find.byWidgetPredicate(
      (widget) =>
          widget is Container &&
          (widget.decoration as BoxDecoration?)?.shape == BoxShape.circle,
    );

    testWidgets('nest their items under their text', (tester) async {
      await pump(tester, '- [ ] Parent:\n  - [x] Child\n  - Bullet');
      final parent = tester.getTopLeft(circles.first).dx;
      expect(tester.getTopLeft(circles.last).dx, greaterThan(parent));
      expect(
        tester.getTopLeft(find.text('◦')).dx,
        closeTo(tester.getTopLeft(circles.last).dx, 0.5),
      );
    });

    testWidgets('are centred where a bullet is', (tester) async {
      await pump(tester, '- Bullet\n- [ ] Task');
      expect(
        tester.getCenter(find.text('•')).dx,
        closeTo(tester.getCenter(circles.first).dx, 0.5),
      );
      // The task's text follows its checkbox's placeholder in one paragraph.
      final task = tester.renderObject<RenderParagraph>(
        find.byWidgetPredicate(
          (widget) =>
              widget is RichText && widget.text.toPlainText().contains('Task'),
        ),
      );
      final taskText = task.localToGlobal(
        task.getOffsetForCaret(const TextPosition(offset: 1), Rect.zero),
      );
      expect(
        tester.getTopLeft(find.text('Bullet')).dx,
        closeTo(taskText.dx, 0.5),
      );
    });
    const text = '- [x] one\n- [ ] two\n\nBetween.\n\n- [ ] three';

    Future<void> pumpTasks(
      WidgetTester tester,
      Set<int> checks,
      ValueChanged<int>? onCheck,
    ) => tester.pumpWidget(
      MaterialApp(
        theme: VoyagerTheme.dark(),
        home: Scaffold(
          body: GaiaMarkdown(text: text, checks: checks, onCheck: onCheck),
        ),
      ),
    );

    testWidgets('are circles, ticked as written', (tester) async {
      await pumpTasks(tester, const {}, null);
      expect(circles, findsNWidgets(3));
      expect(find.byIcon(Icons.check), findsOneWidget);
      expect(plain(tester), isNot(contains('☑')));
    });

    testWidgets('tap with their index through every block', (tester) async {
      final tapped = <int>[];
      await pumpTasks(tester, const {}, tapped.add);
      for (var i = 0; i < 3; i++) {
        await tester.tap(circles.at(i));
      }
      expect(tapped, [0, 1, 2]);
    });

    testWidgets('show the other way for each index checked', (tester) async {
      await pumpTasks(tester, const {}, (_) {});
      await pumpTasks(tester, const {0, 2}, (_) {});
      // One untick, two left as written, three ticked.
      expect(find.byIcon(Icons.check), findsOneWidget);
      final ticked = tester.widget<Container>(circles.at(2));
      expect((ticked.decoration! as BoxDecoration).color, isNotNull);
    });

    testWidgets('ticked in a later block leave earlier ones unbuilt', (
      tester,
    ) async {
      RichText between() => tester.widget<RichText>(
        find.byWidgetPredicate(
          (widget) =>
              widget is RichText &&
              widget.text.toPlainText().contains('Between'),
        ),
      );
      await pumpTasks(tester, const {}, (_) {});
      final before = between();
      await pumpTasks(tester, const {2}, (_) {});
      expect(between(), same(before));
    });

    testWidgets('copy as the box for how each is shown', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      await pumpTasks(tester, const {0, 2}, (_) {});
      await tester.tapAt(
        tester.getCenter(find.textContaining('Between')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      tester
          .state<SelectableRegionState>(find.byType(SelectableRegion))
          .contextMenuButtonItems
          .firstWhere((button) => button.type == ContextMenuButtonType.copy)
          .onPressed!();
      await tester.pump();
      expect(copied, '☐ one\n☐ two\nBetween.\n☑ three');
    });
  });

  test('a text part keeps its checks through JSON', () {
    final part = const GaiaTextPart(
      '- [ ] a',
    ).withCheck(0, true).withCheck(3, true);
    final back = GaiaPart.fromJson(part.toJson()) as GaiaTextPart;
    expect(back.checks, {0, 3});
    expect(back.withCheck(0, false).checks, {3});
    expect(back.withCheck(3, true).checks, {0, 3});
    expect(const GaiaTextPart('x').toJson().containsKey('checks'), isFalse);
  });

  testWidgets('a code block copies its code', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await pump(tester, 'Run:\n\n```dart\nvoid main() {\n  print(1);\n}\n```');
    expect(find.text('dart'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.content_copy));
    await tester.pump();
    expect(copied, 'void main() {\n  print(1);\n}');
    expect(find.byIcon(Icons.check), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.byIcon(Icons.content_copy), findsOneWidget);
  });

  testWidgets('a streaming reply rebuilds only its last block', (tester) async {
    await pump(tester, 'First paragraph.\n\nSecond');
    final first = tester.renderObject<RenderParagraph>(
      find.byType(RichText).first,
    );
    await pump(tester, 'First paragraph.\n\nSecond, longer now');
    expect(
      tester.renderObject<RenderParagraph>(find.byType(RichText).first),
      same(first),
    );
    expect(plain(tester), contains('Second, longer now'));
  });

  testWidgets('an unclosed fence shows as code while it streams', (
    tester,
  ) async {
    await pump(tester, 'Here:\n\n```python\nx = 1\n');
    expect(find.byType(GaiaCodeBlock), findsOneWidget);
    expect(plain(tester), contains('x = 1'));
  });

  group('math', () {
    /// Each equation's style, failing on one that didn't parse.
    Iterable<MathStyle> typeset(WidgetTester tester) => tester
        .widgetList<Math>(find.byType(Math))
        .map(
          (math) => math.parseError == null ? math.mathStyle : fail('$math'),
        );

    testWidgets('typesets inline and display LaTeX without its delimiters', (
      tester,
    ) async {
      await pump(
        tester,
        r'Euler: $e^{i\pi} + 1 = 0$ and \(a_1 * b_2\).'
        '\n\n'
        r'$$\int_0^1 x\,dx = \frac{1}{2}$$'
        '\n\n'
        r'\[x^2\]',
      );
      // The inline ones cut after each operator.
      expect(typeset(tester), [
        MathStyle.text,
        MathStyle.text,
        MathStyle.text,
        MathStyle.text,
        MathStyle.text,
        MathStyle.display,
        MathStyle.display,
      ]);
      expect(plain(tester), isNot(contains(r'$')));
      expect(plain(tester), isNot(contains(r'\')));
    });

    testWidgets(r'typesets \not\models as \nvDash', (tester) async {
      // \models is a variant form of \vDash, which \not refused: the line
      // showed as written.
      await pump(
        tester,
        r'Assume the contrary, that '
        r'$\{ A \implies B, B \implies C \} \not\models (A \implies C)$.'
        '\n\n'
        r'$A \not\models B$ and $A \nvDash B$',
      );
      // Each cut after its operators: 5 pieces, then 2 and 2.
      expect(typeset(tester), hasLength(9));
      final pieces = find.byType(Math).evaluate().toList();
      final (negated, nvDash) = (pieces[5], pieces[7]);
      expect(
        tester.getSize(find.byWidget(negated.widget)),
        tester.getSize(find.byWidget(nvDash.widget)),
      );
    });

    testWidgets('leaves prices, escaped dollars and code alone', (
      tester,
    ) async {
      await pump(
        tester,
        r'It costs $5 to $10, or \$3 each.'
        '\n\n'
        r'Run `echo $HOME $PATH`.',
      );
      expect(find.byType(Math), findsNothing);
      expect(plain(tester), contains(r'It costs $5 to $10, or $3 each.'));
      expect(plain(tester), contains(r'echo $HOME $PATH'));
    });

    testWidgets('leaves an escaped link alone', (tester) async {
      await pump(tester, r'An \[escaped link\](x) and \[y^2\] after.');
      expect(typeset(tester), [MathStyle.display]);
      expect(plain(tester), contains('An [escaped link](x) and'));
    });

    testWidgets('leaves shell variables alone', (tester) async {
      await pump(
        tester,
        r'Set $HOME/$PATH, $FOO,$BAR and ${A}/${B}, or $(a)/$(b).',
      );
      expect(find.byType(Math), findsNothing);
      expect(plain(tester), contains(r'$HOME/$PATH, $FOO,$BAR'));
    });

    testWidgets('math opening with a command may touch what follows', (
      tester,
    ) async {
      await pump(
        tester,
        r'Negate the conclusion. Work with the premises and '
        r'$\neg$(conclusion), or $\neg$P.',
      );
      expect(typeset(tester), [MathStyle.text, MathStyle.text]);
      expect(plain(tester), contains('(conclusion), or '));
      expect(plain(tester), isNot(contains(r'$')));
    });

    testWidgets('an equation is typeset once it closes, mid-stream', (
      tester,
    ) async {
      await pump(tester, r'So $$\frac{a}{b');
      expect(find.byType(Math), findsNothing);
      await pump(tester, r'So $$\frac{a}{b}$$ and $x');
      expect(typeset(tester), [MathStyle.display]);
      expect(plain(tester), contains(r'and $x'));
      await pump(tester, r'So $$\frac{a}{b}$$ and $x$');
      expect(typeset(tester), [MathStyle.display, MathStyle.text]);
    });

    testWidgets('display math on lines of its own stays TeX, line by line', (
      tester,
    ) async {
      await pump(tester, 'So\n\$\$\na\n- b\n=\nc\n\$\$\nafter');
      expect(typeset(tester), [MathStyle.display]);
      expect(find.text('•'), findsNothing);
      expect(plain(tester), startsWith('So|'));
      expect(plain(tester), contains('after'));
    });

    testWidgets('display math with text after it stays in its paragraph', (
      tester,
    ) async {
      await pump(tester, r'$$x^2$$ is the area.');
      expect(typeset(tester), [MathStyle.display]);
      expect(plain(tester), contains('is the area.'));
    });

    testWidgets('unclosed display math streams as text, not a list', (
      tester,
    ) async {
      await pump(tester, '\$\$\na\n- b');
      expect(find.byType(Math), findsNothing);
      expect(find.text('•'), findsNothing);
      expect(plain(tester), '\$\$\na\n- b');
      await pump(tester, '\$\$\na\n- b\n\$\$');
      expect(typeset(tester), [MathStyle.display]);
    });

    testWidgets('LaTeX that does not parse shows as written', (tester) async {
      await pump(tester, r'Bad: $\frac{a$');
      expect(find.text(r'$\frac{a$'), findsOneWidget);
    });
  });

  testWidgets('a selection across blocks copies them a line apart', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await pump(tester, 'One para.\n\n- item\n\n```\ncode\n```');
    final region = tester.state<SelectableRegionState>(
      find.byType(SelectableRegion),
    );
    // Dragged with the mouse, from the first word to past the code.
    final gesture = await tester.startGesture(
      tester.getTopLeft(find.textContaining('One para.')),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await gesture.moveTo(tester.getBottomRight(find.byType(GaiaCodeBlock)));
    await tester.pump();
    await gesture.up();
    await tester.pump();
    region.contextMenuButtonItems
        .firstWhere((button) => button.type == ContextMenuButtonType.copy)
        .onPressed!();
    await tester.pump();
    expect(copied, 'One para.\nitem\ncode');
  });

  testWidgets('a drag the chat scrolls under copies every line', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    final second = List.filled(12, 'second').join(' ');
    final text = 'First.\n\n$second\n\nThird.';
    await tester.pumpWidget(
      MaterialApp(
        theme: VoyagerTheme.dark(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 150,
              height: 300,
              child: ListView(
                children: [
                  GaiaMarkdown(text: text),
                  const SizedBox(height: 600),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final from = tester.getTopLeft(find.text('First.')) + const Offset(1, 2);
    final gesture = await tester.startGesture(
      from,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await gesture.moveTo(from + const Offset(10, 0));
    await tester.pump();
    // Scrolled by the wheel, mid-drag, until where the drag began is on the
    // second paragraph's second line.
    final wheel = TestPointer(2, PointerDeviceKind.mouse)..hover(from);
    final secondTop = tester.getTopLeft(find.textContaining('second')).dy;
    await tester.sendEventToBinding(
      wheel.scroll(Offset(0, secondTop - from.dy + 20)),
    );
    await tester.pump();
    await gesture.moveTo(tester.getBottomRight(find.text('Third.')));
    await tester.pump();
    await gesture.up();
    await tester.pump();
    tester
        .state<SelectableRegionState>(find.byType(SelectableRegion))
        .contextMenuButtonItems
        .firstWhere((button) => button.type == ContextMenuButtonType.copy)
        .onPressed!();
    await tester.pump();
    expect(copied, 'First.\n$second\nThird.');
  });

  group('a selection copies the TeX it crosses as written', () {
    late String? copied;
    setUp(() => copied = null);

    Future<void> copy(WidgetTester tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      tester
          .state<SelectableRegionState>(find.byType(SelectableRegion))
          .contextMenuButtonItems
          .firstWhere((button) => button.type == ContextMenuButtonType.copy)
          .onPressed!();
      await tester.pump();
    }

    const text = 'Area \$x^2\$ and\n\n\$\$y_1\$\$\n\n- a \\(z\\)\n\nend';
    const written = 'Area \$x^2\$ and\n\$\$y_1\$\$\na \\(z\\)\nend';

    testWidgets('dragged across', (tester) async {
      await pump(tester, text);
      final gesture = await tester.startGesture(
        tester.getTopLeft(find.textContaining('Area')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await gesture.moveTo(tester.getBottomRight(find.textContaining('end')));
      await tester.pump();
      await gesture.up();
      await tester.pump();
      await copy(tester);
      expect(copied, written);
    });

    group('clicking an equation', () {
      Future<void> click(
        WidgetTester tester,
        Offset at,
        int times, {
        Offset? dragTo,
      }) async {
        // Past the last click's, so as not to add to them.
        await tester.pump(const Duration(seconds: 1));
        for (var i = 1; i <= times; i++) {
          final gesture = await tester.startGesture(
            at,
            kind: PointerDeviceKind.mouse,
          );
          await tester.pump(const Duration(milliseconds: 50));
          if (i == times && dragTo != null) {
            await gesture.moveTo(dragTo);
            await tester.pump();
          }
          await gesture.up();
          await tester.pump(const Duration(milliseconds: 50));
        }
        await copy(tester);
      }

      for (final (name, text, line) in [
        ('mid-line', r'Area $x^2$ and', null),
        ('starting the line', r'$x^2$ is the area', null),
        ('ending the line', r'The area is $x^2$', null),
        ('cut to wrap', r'So $a = b + c$ holds', null),
        ('alone, cut to wrap', r'$a = b + c$', null),
        ('in a list', '- one\n- so \$x\$ is\n- two', r'so $x$ is'),
        ('in bold', r'So **bold $x$ here** is', r'So bold $x$ here is'),
        ('on the first line', 'One \$x\$ a\ntwo\nthree', r'One $x$ a'),
        ('on a middle line', 'One\ntwo \$x\$ a\nthree', r'two $x$ a'),
        ('on the last line', 'One\ntwo \$x\$ a', r'two $x$ a'),
        ('starting a middle line', 'One\n\$x\$ a\nthree', r'$x$ a'),
        ('starting the last line', 'One\n\$x\$ a', r'$x$ a'),
        ('ending a middle line', 'One\na \$x\$\nthree', r'a $x$'),
        ('alone on a line', 'One\n\$a = b\$\nthree', r'$a = b$'),
        (
          'in a table',
          '| A | B |\n|---|---|\n| so \$x\$ is | b |',
          r'so $x$ is',
        ),
        ('displayed', 'One\n\n\$\$x^2\$\$\n\ntwo', r'$$x^2$$'),
      ]) {
        testWidgets('three times takes its line, $name', (tester) async {
          await pump(tester, text);
          await tester.pumpAndSettle();
          for (final math in find.byType(Math).evaluate().toList()) {
            final rect = tester.getRect(find.byWidget(math.widget));
            copied = null;
            await click(tester, rect.center, 3);
            expect(copied, line ?? text);
            copied = null;
            await click(
              tester,
              rect.center,
              3,
              dragTo: rect.center + const Offset(3, 0),
            );
            expect(copied, line ?? text, reason: 'moved as it clicked');
          }
        }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
      }

      testWidgets('three times, then dragged, goes on by the line', (
        tester,
      ) async {
        const lines = 'So \$x\$\n\nmid\n\n\$y\$ is';
        await pump(tester, lines);
        await tester.pumpAndSettle();
        final top = tester.getCenter(find.byType(Math).first);
        final bottom = tester.getCenter(find.byType(Math).last);
        final mid = tester.getCenter(find.text('mid'));
        await click(tester, top, 3, dragTo: bottom);
        expect(copied, 'So \$x\$\nmid\n\$y\$ is');
        await click(tester, mid, 3, dragTo: bottom);
        expect(copied, 'mid\n\$y\$ is');
        await click(tester, mid, 3, dragTo: top);
        expect(copied, 'So \$x\$\nmid');
      }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

      testWidgets('twice takes only it', (tester) async {
        await pump(tester, r'Area $x^2$ and');
        await tester.pumpAndSettle();
        await click(tester, tester.getCenter(find.byType(Math)), 2);
        expect(copied, r'$x^2$');
      }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
    });

    testWidgets('a long inline list wraps at its commas, copied whole', (
      tester,
    ) async {
      const long =
          r'$S_1 = \{P, \neg Q, \neg R, S, \neg T\}, \{\neg Q\}, '
          r'\{P, \neg R, \neg S\}, \{Q, R, \neg S\}, \{P, \neg Q, R, S, \neg T\}, '
          r'\{\neg P, \neg Q, \neg S, \neg T\}, \{P, \neg Q, R, \neg T\}, '
          r'\{Q, \neg R, S, T\}, \{P, \neg Q, R, S\}, \{\neg P, S\}, '
          r'\{P, \neg Q, T\}$';
      await pump(tester, long);
      expect(tester.takeException(), isNull);
      expect(find.byType(Math), findsNWidgets(12));
      final tops = {
        for (final math in find.byType(Math).evaluate())
          tester.getTopLeft(find.byWidget(math.widget)).dy.round(),
      };
      expect(tops.length, greaterThan(1));
      await tester.tapAt(
        tester.getCenter(find.byType(Math).first),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.pump();
      await copy(tester);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(copied, long);
    });

    testWidgets("a list's pieces meet as one box, copied whole", (
      tester,
    ) async {
      // The tint behind `$A_{1}, \dots, A_{n}$` broke at each space it was
      // cut at, the space drawn as plain text between two boxes.
      const list = r'Indexed $A_{1}, \dots, A_{n}$ end';
      await pump(tester, list);
      final boxes = [
        for (final math in find.byType(Math).evaluate())
          tester.getRect(
            find
                .ancestor(
                  of: find.byWidget(math.widget),
                  matching: find.byType(DecoratedBox),
                )
                .first,
          ),
      ];
      expect(boxes, hasLength(3));
      for (var i = 1; i < boxes.length; i++) {
        final (a, b) = (boxes[i - 1], boxes[i]);
        expect(b.left, moreOrLessEquals(a.right, epsilon: 0.01), reason: '$i');
        expect(b.top, moreOrLessEquals(a.top, epsilon: 0.01), reason: '$i');
        expect(b.bottom, moreOrLessEquals(a.bottom, epsilon: 0.01));
      }
      await tester.tapAt(
        tester.getCenter(find.byType(Math).first),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.pump();
      await copy(tester);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(copied, list);
    });

    testWidgets('a drag along the line takes a list on past its dots', (
      tester,
    ) async {
      // `\dots,` sits on the baseline, below a drag through the line's
      // middle, which it took as ending before it: only `$A_{1}, ` copied.
      const list = r'Let $A_{1}, \dots, A_{n}$ be sets.';
      final line = find.byType(RichText).first;
      for (final rightToLeft in [false, true]) {
        await pump(tester, list);
        final y = tester.getCenter(line).dy;
        final (from, to) = (
          Offset(tester.getTopLeft(line).dx + 1, y),
          Offset(tester.getTopRight(line).dx - 1, y),
        );
        final gesture = await tester.startGesture(
          rightToLeft ? to : from,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        for (var i = 1; i <= 10; i++) {
          await gesture.moveTo(
            rightToLeft
                ? Offset.lerp(to, from, i / 10)!
                : Offset.lerp(from, to, i / 10)!,
          );
          await tester.pump();
        }
        await gesture.up();
        await tester.pump();
        await copy(tester);
        expect(copied, list, reason: rightToLeft ? 'right to left' : '');
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('long inline math wraps after its operators, copied whole', (
      tester,
    ) async {
      const long =
          r'$(a \vee b \vee \neg a) \wedge (a \vee b \vee c \vee d) \wedge '
          r'(a \vee b \vee \neg b \vee \neg c \vee \neg d) \wedge '
          r'(c \vee \neg a \vee d \vee \neg a) \wedge '
          r'(c \vee \neg a \vee d \vee c \vee d) \wedge '
          r'(c \vee \neg a \vee d \vee \neg b \vee \neg c \vee \neg d)$';
      await pump(tester, long, width: 300);
      expect(tester.takeException(), isNull);
      expect(find.byType(Math), findsNWidgets(27));
      final boxes = [
        for (final math in find.byType(Math).evaluate())
          tester.getRect(
            find
                .ancestor(
                  of: find.byWidget(math.widget),
                  matching: find.byType(DecoratedBox),
                )
                .first,
          ),
      ];
      expect({for (final box in boxes) box.top.round()}.length, greaterThan(1));
      for (final box in boxes) {
        expect(box.right, lessThanOrEqualTo(300), reason: '$box');
      }
      // On a line, its pieces meet as one box.
      for (var i = 1; i < boxes.length; i++) {
        final (a, b) = (boxes[i - 1], boxes[i]);
        if ((b.top - a.top).abs() > 0.01) continue;
        expect(b.left, moreOrLessEquals(a.right, epsilon: 0.01), reason: '$i');
      }
      await tester.tapAt(
        tester.getCenter(find.byType(Math).first),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.pump();
      await copy(tester);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(copied, long);
    });

    testWidgets('signs that are no operators are not cut after', (
      tester,
    ) async {
      // A leading sign, a script's sign, a sign in braces, the first of two
      // relations and a sign after a relation: cut only after \cdot, := and
      // the binary +.
      await pump(tester, r'$-a^-b \cdot {c + d} := -e + f$');
      expect(find.byType(Math), findsNWidgets(4));
    });

    testWidgets('no cut leaves a negative space leading a piece', (
      tester,
    ) async {
      // Leading the next piece, it would hang off the line's start where the
      // line wraps. A positive space may.
      for (final (tex, count) in [
        (r'$a = \!\! b + c$', 2),
        (r'$a + \negthinspace b$', 1),
        (r'$a + \mkern-8mu b$', 1),
        (r'$a + \hspace{-0.3em} b$', 1),
        (r'$a = {\! b}$', 1),
        (r'$a, \! b$', 1),
        (r'$\vert\mkern-8mu=\mkern-8mu\vert$', 1),
        (r'$a = \, b$', 2),
      ]) {
        await pump(tester, tex);
        expect(find.byType(Math), findsNWidgets(count), reason: tex);
      }
    });

    testWidgets('display math stays whole, scrolling', (tester) async {
      await pump(tester, r'$$a \vee b \vee c \wedge d = e$$', width: 120);
      expect(find.byType(Math), findsOneWidget);
    });

    testWidgets('inline math with a group-wide command stays whole', (
      tester,
    ) async {
      for (final tex in [r'$a, b \over c$', r'$\color{red} x, y$']) {
        await pump(tester, tex);
        expect(find.byType(Math), findsOneWidget, reason: tex);
      }
    });

    testWidgets('all selected', (tester) async {
      await pump(tester, text);
      await tester.tapAt(
        tester.getCenter(find.textContaining('end')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.pump();
      await copy(tester);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(copied, written);
    });
  });
}

/// Scales as Android's nonlinear scaler does: by [scale] alone, with the
/// deprecated textScaleFactor left at 1.
class _ScaleOnly extends TextScaler {
  const _ScaleOnly(this.factor);

  final double factor;

  @override
  double scale(double fontSize) => fontSize * factor;

  @override
  double get textScaleFactor => 1;

  @override
  bool operator ==(Object other) =>
      other is _ScaleOnly && other.factor == factor;

  @override
  int get hashCode => factor.hashCode;
}
