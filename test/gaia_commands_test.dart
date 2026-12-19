import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/features/gaia/adapters/gaia_agent_runner.dart';
import 'package:voyager/features/gaia/companion/gaia_command_uses.dart';
import 'package:voyager/features/gaia/companion/gaia_commands.dart';
import 'package:voyager/features/gaia/companion/gaia_tier_commands.dart';

/// Slash commands (GAIA_HLD.md §9.2): templates, built-ins and the palette.
void main() {
  const commands = [
    GaiaCommand(
      name: 'explain',
      template: r'Explain simply: $ARGUMENTS',
      description: 'Plain words',
    ),
    GaiaCommand(name: 'swap', template: r'$2 then $1, not $3'),
    GaiaCommand(
      name: 'tidy',
      template: 'Tidy this (\$DATE):\n\$CLIPBOARD',
      standalone: true,
    ),
  ];
  final now = DateTime(2026, 10, 25, 9);

  String? expand(String draft) =>
      expandGaiaCommand(draft, commands, clipboard: 'copied', now: now);

  test(r'$SELECTION is the text selected where Gaia was summoned', () {
    expect(
      expandGaiaCommand(
        '/fix',
        const [GaiaCommand(name: 'fix', template: r'Fix: $SELECTION')],
        clipboard: '',
        now: now,
        selection: 'teh cat',
      ),
      'Fix: teh cat',
    );
  });

  test('a command expands with its arguments', () {
    expect(expand('/explain how tides work'), 'Explain simply: how tides work');
    expect(expand('/explain'), 'Explain simply: ');
    expect(expand('/swap a b'), 'b then a, not ');
    expect(expand('/tidy'), 'Tidy this (2026-10-25):\ncopied');
    expect(
      expand('/explain line one\nline two'),
      'Explain simply: line one\nline two',
    );
  });

  test(r'$REST starts after the highest $N the template uses', () {
    String? run(String template, String draft) => expandGaiaCommand(
      draft,
      [GaiaCommand(name: 'c', template: template)],
      clipboard: '',
      now: now,
    );
    expect(
      run(r'$1 $2 $3 | $REST', '/c a b c the rest here'),
      'a b c | the rest here',
    );
    expect(run(r'$3 | $REST', '/c a b c d'), 'c | d');
    expect(run(r'$1 $2 $3 | $REST', '/c a b'), 'a b  | ');
    expect(run(r'All: $REST', '/c a b'), 'All: a b');
  });

  test(r'$REST is everything after the first word with only $1', () {
    const deck = [
      GaiaCommand(name: 'deck', template: r'Make $1 slides about $REST'),
    ];
    String? run(String draft) =>
        expandGaiaCommand(draft, deck, clipboard: '', now: now);
    expect(
      run('/deck 5 the history of jazz'),
      'Make 5 slides about the history of jazz',
    );
    expect(
      run('/deck 5 jazz\nand blues'),
      'Make 5 slides about jazz\nand blues',
    );
    expect(run('/deck 5'), 'Make 5 slides about ');
    expect(run('/deck'), 'Make  slides about ');
  });

  test('named arguments take the parts between |, trimmed', () {
    String? run(String template, String draft) => expandGaiaCommand(
      draft,
      [GaiaCommand(name: 'c', template: template)],
      clipboard: r'${unit}',
      now: now,
    );
    expect(
      run(
        r'Notes on ${unit} in ${note name}',
        '/c Propositional logic | Assessment Notes',
      ),
      'Notes on Propositional logic in Assessment Notes',
    );
    // In the order they first appear, each as often as it's used.
    expect(run(r'${b} ${a} ${b}', '/c x | y'), 'x y x');
    expect(run(r'[${a}] [${b}]', '/c only one'), '[only one] []');
    expect(run(r'${a} then $REST', '/c a b | c | d e'), 'a b then c | d e');
    expect(run(r'All: $ARGUMENTS', '/c a | b'), 'All: a | b');
    // Numbered ones are left as typed beside named ones.
    expect(run(r'${a} $1 $2', '/c x y | z'), r'x y $1 $2');
    // A value isn't filled in again, and plain braces stay.
    expect(run(r'${a} $CLIPBOARD', '/c x'), r'x ${unit}');
    expect(
      run(r'{"k": 1} ${ a } {a} {0} ${a}', '/c v'),
      r'{"k": 1} ${ a } {a} {0} v',
    );
    // Plain braces alone don't make the arguments named.
    expect(run(r'{name}: $1', '/c x'), '{name}: x');
    // Without named ones, | is just text and $N take words.
    expect(run(r'[$1] [$2]', '/c a | b'), '[a] [|]');
  });

  test('the editor warns of numbered arguments beside named ones', () {
    expect(gaiaCommandTemplateWarning(r'${a} $1'), isNotNull);
    expect(gaiaCommandTemplateWarning(r'${a} ${b}'), isNull);
    expect(gaiaCommandTemplateWarning(r'{a} $1'), isNull);
    expect(gaiaCommandTemplateWarning(r'$1 $2'), isNull);
  });

  group('argument hint', () {
    const notes = [
      GaiaCommand(name: 'notes', template: r'Notes on ${unit} in ${note name}'),
      GaiaCommand(name: 'swap', template: r'$2 then $1'),
      GaiaCommand(name: 'deck', template: r'${count} slides on $REST'),
      GaiaCommand(name: 'explain', template: r'Explain: $ARGUMENTS'),
      GaiaCommand(name: 'tidy', template: r'Tidy: $CLIPBOARD'),
    ];
    String? hint(String text) =>
        gaiaCommandHint(TextEditingValue(text: text), notes);

    test('shows the named arguments still to fill', () {
      expect(hint('/notes '), 'unit | note name');
      expect(hint('/notes Propositional'), ' | note name');
      expect(hint('/notes Propositional logic'), ' | note name');
      expect(hint('/notes Propositional logic |'), 'note name');
      expect(hint('/notes Propositional logic | '), 'note name');
      expect(hint('/notes Propositional logic | Assessment'), isNull);
      expect(hint('/deck 5'), r' | $REST');
    });

    test(r'shows $N and $ARGUMENTS a word apart', () {
      expect(hint('/swap '), r'$1 $2');
      expect(hint('/swap a'), r' $2');
      expect(hint('/swap a '), r'$2');
      expect(hint('/swap a b'), isNull);
      expect(hint('/explain '), r'$ARGUMENTS');
      expect(hint('/explain tides'), isNull);
    });

    test('only for a command with arguments, caret at the end', () {
      expect(hint('/notes'), isNull);
      expect(hint('/tidy '), isNull);
      expect(hint('/unknown '), isNull);
      expect(hint('hi /notes '), isNull);
      expect(
        gaiaCommandHint(
          const TextEditingValue(
            text: '/notes a',
            selection: TextSelection.collapsed(offset: 3),
          ),
          notes,
        ),
        isNull,
      );
    });

    test('Tab puts in the break and moves on, for named ones', () {
      String? next(String text) =>
          gaiaNextArgument(TextEditingValue(text: text), notes)?.text;
      expect(
        next('/notes Propositional logic'),
        '/notes Propositional logic | ',
      );
      expect(
        next('/notes Propositional logic  '),
        '/notes Propositional logic | ',
      );
      expect(next('/notes a | b'), isNull);
      expect(next('/deck 5'), '/deck 5 | ');
      expect(next('/deck 5 | jazz'), isNull);
      expect(next('/swap a'), isNull);
      expect(next('/explain tides'), isNull);
      expect(next('/notes'), isNull);
    });
  });

  test('anything else is left alone', () {
    expect(expand('/unknown x'), isNull);
    expect(expand('explain /explain'), isNull);
    expect(expand('/explainer'), isNull);
  });

  test('built-ins, alone', () {
    expect(gaiaBuiltinIn('/new'), GaiaBuiltin.newChat);
    expect(gaiaBuiltinIn('/this'), GaiaBuiltin.thisControl);
    expect(gaiaThisRest('/this what does it do?'), 'what does it do?');
    expect(gaiaThisRest('/this'), isNull);
    expect(gaiaThisRest('about /this one'), isNull);
    expect(gaiaBuiltinIn(' /stop '), GaiaBuiltin.stop);
    expect(gaiaBuiltinIn('/stop now'), isNull);
  });

  test('/clear and /reset are /new', () {
    expect(gaiaBuiltinIn('/clear'), GaiaBuiltin.newChat);
    expect(gaiaBuiltinIn('/reset'), GaiaBuiltin.newChat);
    final items = gaiaPaletteItems(const []);
    expect(
      filterGaiaPalette(items, 'clear').first.builtin,
      GaiaBuiltin.newChat,
    );
    expect(gaiaUnknownCommand('/clear', items), isNull);
  });

  test('/remember takes the rest of the draft', () {
    expect(gaiaRememberText('/remember  I like tea \n'), 'I like tea');
    expect(
      gaiaRememberText('/remember line one\nline two'),
      'line one\nline two',
    );
    expect(gaiaRememberText('/remember'), isNull);
    expect(gaiaRememberText('/remembered that'), isNull);
    expect(gaiaRememberText('please /remember this'), isNull);
    // `--global` saves outside the project, `--pin` pins it, in either
    // order (GAIA_MEMORY_TOPICS_HLD.md §3.3, §5).
    expect(gaiaRememberOptions('--global I like tea'), (
      text: 'I like tea',
      global: true,
      pin: false,
    ));
    expect(gaiaRememberOptions('--global'), (
      text: '',
      global: true,
      pin: false,
    ));
    expect(gaiaRememberOptions('--pin --global  I like tea'), (
      text: 'I like tea',
      global: true,
      pin: true,
    ));
    expect(gaiaRememberOptions('--pin I like tea'), (
      text: 'I like tea',
      global: false,
      pin: true,
    ));
    expect(gaiaRememberOptions('I like tea --pin'), (
      text: 'I like tea --pin',
      global: false,
      pin: false,
    ));
    expect(gaiaRememberOptions('--globally fine'), (
      text: '--globally fine',
      global: false,
      pin: false,
    ));
    expect(gaiaBuiltinIn('/remember'), GaiaBuiltin.remember);
  });

  test('the palette shows for a slash word at the caret', () {
    GaiaPaletteToken? at(String text, [int? caret]) => gaiaPaletteToken(
      TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: caret ?? text.length),
      ),
    );
    expect(at('/'), (query: '', start: 0, end: 1, whole: true));
    expect(at('/ex'), (query: 'ex', start: 0, end: 3, whole: true));
    expect(at('/explain '), isNull);
    expect(at('hi /ne'), (query: 'ne', start: 3, end: 6, whole: false));
    expect(at('/ne hi', 3), (query: 'ne', start: 0, end: 3, whole: false));
    expect(at('/new', 2), isNull);
    expect(at('a/b'), isNull);
    expect(at('`hi /ne'), isNull);
  });

  group('account aliases', () {
    const aliased = GaiaAccount(
      id: 'b',
      label: 'Beta',
      adapter: kGaiaClaudeCodeAdapter,
      dir: '',
      alias: 'q',
    );
    const plain = GaiaAccount(
      id: 'c',
      label: 'Gamma',
      adapter: kGaiaCodexAdapter,
      dir: '',
    );

    test('only an account with one gets a row, switching to it', () {
      final items = gaiaPaletteItems(commands, accounts: [aliased, plain]);
      final rows = items.where((i) => i.account != null);
      expect(rows.single.account, aliased);
      expect(rows.single.description, 'Switch to Beta (Claude Code)');
    });

    test('typed in full, it beats a longer name it starts', () {
      final items = gaiaPaletteItems(commands, accounts: [aliased]);
      expect(filterGaiaPalette(items, 'q').first.account, aliased);
    });

    test('survives a round trip, and is left out when empty', () {
      expect(GaiaAccount.fromJson(aliased.toJson()), aliased);
      expect(plain.toJson().containsKey('alias'), isFalse);
      expect(GaiaAccount.fromJson(plain.toJson()).alias, isEmpty);
    });
  });

  test('palette matches: prefix, then substring, then letters in order', () {
    final items = gaiaPaletteItems(commands);
    expect(items.map((i) => i.name), [
      'new',
      'stop',
      'remember',
      'queue',
      'queue-pop',
      'queue-pop!',
      'drain',
      'stash',
      'stash-pop',
      'this',
      'btw',
      'project',
      'temp',
      'usage',
      'stats',
      'control-off',
      'control-ask',
      'control-auto',
      'screen',
      'window',
      'routine',
      'quick',
      'standard',
      'deep',
      'explain',
      'swap',
      'tidy',
    ]);
    expect(filterGaiaPalette(items, 's').map((i) => i.name), [
      'stop',
      'stash',
      'stash-pop',
      'stats',
      'screen',
      'standard',
      'swap',
      'this',
      'usage',
      'control-ask',
    ]);
    expect(filterGaiaPalette(items, 'ee').map((i) => i.name), [
      'screen',
      'deep',
      'remember',
      'queue',
      'queue-pop',
      'queue-pop!',
    ]);
    expect(filterGaiaPalette(items, 'std').first.name, 'standard');
    expect(filterGaiaPalette(items, 'xpl').single.name, 'explain');
    expect(filterGaiaPalette(items, 'tdy').single.name, 'tidy');
    expect(filterGaiaPalette(items, 'zzz'), isEmpty);
    expect(
      filterGaiaPalette(items, 'explain').single.description,
      'Plain words',
    );
  });

  // GAIA_NATIVE_COMMANDS.md.
  group('native commands', () {
    const natives = <GaiaNativeCommand>[
      (
        name: 'compact',
        description: 'Free up context',
        argumentHint: '[focus]',
      ),
      (name: 'usage', description: 'Show usage', argumentHint: ''),
      // Clashes with Gaia's own /new: Gaia's wins.
      (name: 'new', description: 'Clear the session', argumentHint: ''),
    ];

    test("the palette lists them after Gaia's, which win a clash", () {
      final items = gaiaPaletteItems(commands, natives: natives);
      expect(
        items.where((i) => i.name == 'new').single.builtin,
        GaiaBuiltin.newChat,
      );
      final compact = items.singleWhere((i) => i.name == 'compact');
      expect(compact.native, natives.first);
      expect(compact.description, 'Free up context ([focus])');
    });

    test('a draft starting with one, then a space or the end, is one', () {
      expect(gaiaNativeIn('/compact', natives), natives[0]);
      expect(gaiaNativeIn(' /compact keep the API notes', natives), natives[0]);
      expect(gaiaNativeIn('/compacted', natives), isNull);
      expect(gaiaNativeIn('please /usage', natives), isNull);
    });

    group('an unknown /word', () {
      final items = gaiaPaletteItems(commands, natives: natives);

      test('is caught with the closest command', () {
        expect(gaiaUnknownCommand('/quee fix the tests', items), (
          word: 'quee',
          suggestion: 'queue',
        ));
        // Not a prefix or letters in order: the fewest edits.
        expect(gaiaUnknownCommand('/usgae', items)?.suggestion, 'usage');
      });

      test('says only that when nothing is close', () {
        expect(gaiaUnknownCommand('/zzzzzz', items), (
          word: 'zzzzzz',
          suggestion: null,
        ));
      });

      test("isn't a known command, a path, or a slash later on", () {
        expect(gaiaUnknownCommand('/usage', items), isNull);
        expect(gaiaUnknownCommand('/explain this', items), isNull);
        expect(gaiaUnknownCommand('/usr/bin is missing', items), isNull);
        expect(gaiaUnknownCommand('/etc/hosts', items), isNull);
        expect(gaiaUnknownCommand('look in /etc', items), isNull);
        expect(gaiaUnknownCommand('', items), isNull);
      });
    });
  });

  test('/con offers control-off first, then ask, then auto', () {
    final items = gaiaPaletteItems(const []);
    expect(
      [for (final item in filterGaiaPalette(items, 'con').take(3)) item.name],
      ['control-off', 'control-ask', 'control-auto'],
    );
    // A typo still finds them.
    expect(filterGaiaPalette(items, 'contrlauto').first.name, 'control-auto');
  });

  test('a control command fires inline once completed', () {
    final found = findGaiaInlineBuiltin(
      const TextEditingValue(text: 'open spotify /control-auto and play'),
    )!;
    expect(found.builtin, GaiaBuiltin.controlAuto);
    expect(found.value.text, 'open spotify and play');
    // Joined, as typed quickly.
    expect(
      findGaiaInlineBuiltin(
        const TextEditingValue(text: '/controloff hi'),
      )?.builtin,
      GaiaBuiltin.controlOff,
    );
    expect(
      findGaiaInlineBuiltin(
        const TextEditingValue(text: 'go /control-ask'),
        atEnd: true,
      )?.builtin,
      GaiaBuiltin.controlAsk,
    );
    // Not before it's completed, inside a path, or in code.
    expect(
      findGaiaInlineBuiltin(const TextEditingValue(text: 'a /control-ask')),
      isNull,
    );
    expect(
      findGaiaInlineBuiltin(
        const TextEditingValue(text: 'see /control-off/x now'),
      ),
      isNull,
    );
    expect(
      findGaiaInlineBuiltin(
        const TextEditingValue(text: 'run `/control-off ` ok'),
      ),
      isNull,
    );
    // The toggles never inline, as pasted text would flip them; alone
    // they run.
    for (final text in ['look /screen now', 'see /window ok']) {
      expect(findGaiaInlineBuiltin(TextEditingValue(text: text)), isNull);
    }
    expect(gaiaBuiltinIn('/window'), GaiaBuiltin.window);
    expect(gaiaBuiltinIn('/screen'), GaiaBuiltin.screen);
  });

  test('the most recently used comes first among equal matches', () {
    final items = gaiaPaletteItems(commands);
    final uses = GaiaCommandUses()
      ..use('control-auto')
      ..use('swap')
      ..use('control-auto');
    expect(uses.recent, ['control-auto', 'swap']);
    expect(
      filterGaiaPalette(
        items,
        'con',
        recent: uses.recent,
      ).take(3).map((i) => i.name),
      ['control-auto', 'control-off', 'control-ask'],
    );
    // A recent loose match never beats a prefix.
    expect(
      filterGaiaPalette(items, 's', recent: uses.recent).first.name,
      'swap',
    );
    expect(
      filterGaiaPalette(items, 'ctrl', recent: ['usage']).first.name,
      'control-off',
    );
  });

  test('/stash stays above /stash-pop, and no other row moves', () {
    final items = gaiaPaletteItems(commands);
    List<String> names(String query, List<String> recent) => [
      for (final item in filterGaiaPalette(items, query, recent: recent))
        item.name,
    ];
    expect(names('stas', ['stash-pop', 'stash']).take(2), [
      'stash',
      'stash-pop',
    ]);
    expect(names('stas', ['stash-pop']).take(2), ['stash', 'stash-pop']);
    expect(names('st', ['stash-pop', 'stop', 'stash']).take(3), [
      'stash',
      'stop',
      'stash-pop',
    ]);
    // Already in order, or only the pop matching: as they were.
    expect(names('st', ['stash', 'stop', 'stash-pop']).take(3), [
      'stash',
      'stop',
      'stash-pop',
    ]);
    expect(names('stash-', ['stash-pop']), ['stash-pop']);
    // Other commands still go by recency alone.
    expect(names('queu', ['queue-pop', 'queue']).first, 'queue-pop');
  });

  test('rows of one recent name keep their order in a long palette', () {
    // Over 32 rows, where the sort isn't stable.
    final items = gaiaPaletteItems([
      const GaiaCommand(name: 'screen', template: 'mine'),
      for (var i = 0; i < 40; i++)
        GaiaCommand(name: 'screen-$i', template: 'x'),
    ]);
    final rows = filterGaiaPalette(items, 'screen', recent: ['screen']);
    expect(rows[0].builtin, GaiaBuiltin.screen);
    expect(rows[1].command?.template, 'mine');
  });

  group('gaiaDraftCommand', () {
    const account = GaiaAccount(
      id: 'a',
      label: 'Work',
      adapter: 'claude_code',
      dir: '',
      alias: 'work',
    );
    var nativesAsked = 0;
    TextRange? find(String draft) => gaiaDraftCommand(
      draft,
      commands: commands,
      accounts: const [account],
      natives: () {
        nativesAsked++;
        return const [(name: 'compact', description: '', argumentHint: '')];
      },
    );

    test('finds a command that stays in the draft', () {
      expect(find('/btw why?'), const TextRange(start: 0, end: 4));
      expect(find('/btw'), const TextRange(start: 0, end: 4));
      expect(find('  /queue later'), const TextRange(start: 2, end: 8));
      expect(find('/clear'), const TextRange(start: 0, end: 6));
      expect(find('/explain this'), const TextRange(start: 0, end: 8));
      expect(find('/compact now'), const TextRange(start: 0, end: 8));
    });

    test('not a word Gaia lacks, half-typed, or mid-draft', () {
      expect(find('/bt'), isNull);
      expect(find('/btwx'), isNull);
      expect(find('/usr/bin'), isNull);
      expect(find('hi /btw'), isNull);
      expect(find('/nope'), isNull);
    });

    test('not one that fires inline', () {
      expect(find('/control-ask'), isNull);
      expect(find('${GaiaTier.values.first.command} hi'), isNull);
      expect(find('/work hi'), isNull);
    });

    test("asks for the CLI's own only when Gaia's don't name it", () {
      nativesAsked = 0;
      find('/btw why?');
      expect(nativesAsked, 0);
      find('/compact');
      expect(nativesAsked, 1);
    });
  });

  testWidgets('the draft draws its command in the accent', (tester) async {
    const accent = Color(0xFF00AAFF);
    final draft = GaiaDraftController(
      (text) =>
          text.startsWith('/btw') ? const TextRange(start: 0, end: 4) : null,
    )..text = '/btw why?';
    late TextSpan span;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(colorScheme: const ColorScheme.dark(primary: accent)),
        home: Builder(
          builder: (context) {
            span = draft.buildTextSpan(context: context, withComposing: false);
            return const SizedBox();
          },
        ),
      ),
    );
    final children = span.children!.cast<TextSpan>();
    expect([for (final c in children) c.text], ['/btw', ' why?']);
    expect(children[0].style?.color, accent);
    expect(children[1].style?.color, isNull);
  });
}
