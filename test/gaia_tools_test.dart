import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/features/gaia/adapters/gaia_agent_runner.dart';
import 'package:voyager/features/gaia/companion/gaia_card_view.dart';
import 'package:voyager/features/gaia/companion/gaia_chat_tools.dart';
import 'package:voyager/features/gaia/tools/gaia_mcp.dart';
import 'package:voyager/features/gaia/tools/gaia_proposals.dart';

/// Gaia's tools (GAIA_HLD.md §5.3, §10.1): the MCP server both transports
/// hand messages to, and a turn's tools, whose cards wait on the user.

class _Tools implements GaiaTurnTools {
  final calls = <(String, Map<String, Object?>)>[];

  @override
  Future<GaiaToolResult> call(String name, Map<String, Object?> arguments) {
    calls.add((name, arguments));
    return Future.value(GaiaToolResult(text: 'did $name', isError: false));
  }

  @override
  Future<GaiaPermission> permit({
    required String tool,
    required Map<String, Object?> input,
    required String description,
  }) async => (allow: true, message: '');
}

void main() {
  group('the MCP server', () {
    test('answers the handshake with the client\'s protocol version', () async {
      final answer = await gaiaMcpAnswer({
        'jsonrpc': '2.0',
        'id': 0,
        'method': 'initialize',
        'params': {'protocolVersion': '2025-11-25'},
      }, null);
      expect(answer, {
        'jsonrpc': '2.0',
        'id': 0,
        'result': {
          'protocolVersion': '2025-11-25',
          'capabilities': {'tools': <String, Object?>{}},
          'serverInfo': {'name': 'gaia', 'version': '1'},
        },
      });
    });

    test('lists every tool, with names the Messages API allows', () async {
      final answer = await gaiaMcpAnswer({
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'tools/list',
      }, null);
      final tools = ((answer!['result']! as Map)['tools']! as List)
          .cast<Map<String, Object?>>();
      expect(tools.map((tool) => tool['name']), [
        'ask_user',
        'voyager_todos',
        'voyager_calendar',
        'voyager_journal',
        'voyager_workouts',
        'voyager_trackers',
        'propose_todo',
        'propose_calendar_event',
        'propose_journal_entry',
        'voyager_reminders',
        'add_reminder',
        'propose_reminder',
        'memory_search',
        'memory_propose',
        'memory_revise',
        'memory_move_topic',
        'project_chats',
        'project_search',
        'project_read',
        'os_focused_window',
        'os_read_screen',
        'os_screenshot',
        'os_windows',
        'os_click',
        'os_scroll',
        'os_type',
        'os_key',
        'os_steps',
        'os_pick',
        'os_upload',
        'os_open',
        'os_focus',
        'os_window',
        'os_drag',
        'os_clipboard',
        'report_posting',
        'routine_submit_check',
        'report_outcome',
      ]);
      for (final tool in tools) {
        expect(tool['name'], matches(RegExp(r'^[a-zA-Z0-9_-]{1,64}$')));
        expect(tool['inputSchema'], isA<Map<String, Object?>>());
      }
    });

    test('a call goes to the turn\'s tools', () async {
      final tools = _Tools();
      final answer = await gaiaMcpAnswer({
        'jsonrpc': '2.0',
        'id': 2,
        'method': 'tools/call',
        'params': {
          'name': 'voyager_todos',
          'arguments': {'list': 'Inbox'},
        },
      }, tools);
      expect(tools.calls.single.$1, 'voyager_todos');
      expect(tools.calls.single.$2, {'list': 'Inbox'});
      expect(answer!['result'], {
        'content': [
          {'type': 'text', 'text': 'did voyager_todos'},
        ],
        'isError': false,
      });
    });

    test(
      'a call outside a turn, or to no such tool, fails as a result',
      () async {
        Future<Map<String, Object?>> call(
          String name,
          GaiaTurnTools? tools,
        ) async =>
            (await gaiaMcpAnswer({
                  'jsonrpc': '2.0',
                  'id': 3,
                  'method': 'tools/call',
                  'params': {'name': name},
                }, tools))!['result']!
                as Map<String, Object?>;
        expect(await call('ask_user', null), {
          'content': [
            {'type': 'text', 'text': 'No Gaia run is active.'},
          ],
          'isError': true,
        });
        final tools = _Tools();
        expect((await call('rm_rf', tools))['isError'], isTrue);
        expect(tools.calls, isEmpty);
      },
    );

    test(
      'a notification has no answer; an unknown method is an error',
      () async {
        expect(
          await gaiaMcpAnswer({
            'jsonrpc': '2.0',
            'method': 'notifications/initialized',
          }, null),
          isNull,
        );
        final answer = await gaiaMcpAnswer({
          'jsonrpc': '2.0',
          'id': 4,
          'method': 'resources/list',
        }, null);
        expect((answer!['error']! as Map)['code'], -32601);
      },
    );
  });

  group('a card part', () {
    test('round-trips through JSON, for each kind', () {
      const question = GaiaCardPart(
        id: 'q',
        kind: GaiaCardKind.question,
        question: 'Which?',
        options: [
          (label: 'A', description: 'first'),
          (label: 'B', description: ''),
        ],
        multiSelect: true,
        recommended: 1,
        state: GaiaCardState.accepted,
        answer: {
          'selected': ['B'],
          'text': 'and why',
        },
      );
      const permission = GaiaCardPart(
        id: 'p',
        kind: GaiaCardKind.permission,
        tool: 'Bash',
        input: {'command': 'ls'},
        description: 'List files',
      );
      for (final card in [question, permission]) {
        final again = GaiaPart.fromJson(card.toJson()) as GaiaCardPart;
        expect(again.toJson(), card.toJson());
      }
    });

    test('a new id joins the reply; the same id replaces it in place', () {
      final builder = GaiaTurnBuilder()
        ..apply(const GaiaTextStart())
        ..apply(const GaiaTextDelta('Let me ask.'));
      const card = GaiaCardPart(
        id: 'c',
        kind: GaiaCardKind.question,
        question: 'Q?',
      );
      builder
        ..apply(const GaiaCardUpdate(card))
        ..apply(const GaiaTextStart())
        ..apply(const GaiaTextDelta('Thanks.'))
        ..apply(GaiaCardUpdate(card.decided(GaiaCardState.accepted)));
      expect(builder.finished.map((part) => part.runtimeType), [
        GaiaTextPart,
        GaiaCardPart,
        GaiaTextPart,
      ]);
      expect(
        (builder.finished[1] as GaiaCardPart).state,
        GaiaCardState.accepted,
      );
    });
  });

  group('a turn\'s tools', () {
    late GaiaCards cards;
    late List<GaiaCardPart> raised;
    late bool aborted;
    late List<String> reads;
    late List<(String, String, Map<String, Object?>)> committed;
    late List<String> dropped;
    late Object? commitError;

    const proposal = GaiaProposal(
      entity: GaiaProposalEntity.todo,
      fields: {
        'list': 'l1',
        'title': 'Call the dentist',
        'notes': '',
        'due': null,
        'starred': false,
        'completed': false,
      },
      choices: [(id: 'l1', name: 'Inbox')],
    );

    final GaiaProposalHost proposals = (
      prepare: (cardId, tool, arguments) async {
        if (arguments['fail'] == true) {
          throw GaiaToolException('No todo list is called "Nope".');
        }
        return proposal;
      },
      commit: (cardId, token, fields) async {
        if (commitError case final error?) throw error;
        committed.add((cardId, token, fields));
        return (
          record: <String, Object?>{'entity': 'todo', 'id': 't9', 'version': 0},
          text: 'Saved a new task (id t9)',
        );
      },
      drop: (cardId) => dropped.add(cardId),
    );

    /// What the main instance answers for a step list, and what it was asked.
    late List<Map<String, Object?>> planned;
    late List<bool> runs;
    late List<String> controlDropped;
    Map<String, Object?> Function(int call)? runAnswer;
    Object? planError;
    const steps = [
      {'label': 'Press A', 'resolved': true},
      {'label': 'Press B', 'resolved': true},
    ];
    var planSteps = steps;
    var planAuto = false;
    final control = (
      plan: (String cardId, String tool, Map<String, Object?> arguments) async {
        if (planError case final error?) throw error;
        planned.add(arguments);
        return <String, Object?>{
          'window': 'Notepad: "notes.txt"',
          'app': 'Notepad',
          'steps': planSteps,
          if (planAuto) 'auto': true,
        };
      },
      run: (String cardId, {required bool once}) async {
        runs.add(once);
        return runAnswer!(runs.length);
      },
      drop: (String cardId) => controlDropped.add(cardId),
    );

    /// The chat's mode as the main instance answers it, the activity card's
    /// updates, and how often an answer resumed a paused run.
    var autoNow = false;
    late List<GaiaCardPart> activity;
    var resumed = 0;
    var screenReads = <Map<String, Object?>>[];
    var screenFails = false;

    GaiaChatTools tools({Duration hold = const Duration(hours: 1)}) =>
        GaiaChatTools(
          chatId: 'chat',
          cards: cards,
          onCard: raised.add,
          isAuto: () async => autoNow,
          onActivity: activity.add,
          resume: () => resumed++,
          read: (tool, arguments) async {
            reads.add(tool);
            if (arguments['fail'] == true) throw GaiaToolException('bad range');
            return 'data for $tool';
          },
          screen: (tool, arguments) async {
            screenReads.add(arguments);
            if (screenFails) throw GaiaToolException('see screen is off');
            return GaiaToolResult(text: 'screen $tool', isError: false);
          },
          proposals: proposals,
          control: control,
          aborted: () => aborted,
          hold: hold,
        );

    setUp(() {
      planned = [];
      runs = [];
      controlDropped = [];
      runAnswer = null;
      planError = null;
      planSteps = steps;
      planAuto = false;
      cards = GaiaCards();
      raised = [];
      autoNow = false;
      activity = [];
      resumed = 0;
      screenReads = [];
      screenFails = false;
      aborted = false;
      reads = [];
      committed = [];
      dropped = [];
      commitError = null;
    });

    test('a proposal raises an editor card and commits what the user '
        'accepted, with the token the acceptance issued', () async {
      final result = tools().call('propose_todo', {'title': 'Call'});
      await pumpEventQueue();
      final card = raised.single;
      expect(card.kind, GaiaCardKind.proposal);
      expect(card.tool, 'propose_todo');
      expect(card.proposal!.fields['title'], 'Call the dentist');
      expect(cards.isWaiting(card.id), isTrue);
      final edited = {...proposal.fields, 'title': 'Call the dentist at 2'};
      final token = gaiaApprovalToken();
      cards.decide(card.id, GaiaCardState.accepted, {
        'fields': edited,
        'token': token,
      });
      expect(
        await result,
        GaiaToolResult(text: 'Saved a new task (id t9)', isError: false),
      );
      final (cardId, sentToken, fields) = committed.single;
      expect((cardId, sentToken), (card.id, token));
      expect(fields, edited);
      expect(raised.last.state, GaiaCardState.accepted);
      expect(raised.last.answer!['committed'], containsPair('id', 't9'));
      expect(raised.last.answer!['fields'], edited);
    });

    test('a typed correction turns a proposal down and tells the agent to '
        're-propose', () async {
      final result = tools().call('propose_todo', {});
      await pumpEventQueue();
      final card = raised.single;
      cards.decide(card.id, GaiaCardState.rejected, {'message': 'make it 3'});
      final text = (await result).text;
      expect(text, startsWith('rejected: the user wants changes: make it 3'));
      expect(text, contains('Propose again'));
      expect(committed, isEmpty);
      expect(dropped, [card.id]);
      expect(raised.last.state, GaiaCardState.rejected);
    });

    test('a proposal the main instance refuses raises no card', () async {
      expect(
        await tools().call('propose_todo', {'fail': true}),
        GaiaToolResult(text: 'No todo list is called "Nope".', isError: true),
      );
      expect(raised, isEmpty);
    });

    test('Abort voids a proposal, and nothing is committed', () async {
      final result = tools().call('propose_todo', {});
      await pumpEventQueue();
      // As Abort does: the flag, then the cards.
      aborted = true;
      cards.voidAll();
      expect(
        await result,
        GaiaToolResult(text: 'aborted: Gaia is aborted.', isError: true),
      );
      expect(committed, isEmpty);
      expect(dropped, hasLength(1));
      expect(raised.last.state, GaiaCardState.voided);
    });

    test('a commit that fails voids the card with why', () async {
      commitError = GaiaToolException("It's been changed since.");
      final result = tools().call('propose_todo', {});
      await pumpEventQueue();
      cards.decide(raised.single.id, GaiaCardState.accepted, {
        'fields': proposal.fields,
        'token': gaiaApprovalToken(),
      });
      final answer = await result;
      expect(answer.isError, isTrue);
      expect(answer.text, contains("It's been changed since."));
      expect(raised.last.state, GaiaCardState.voided);
      expect(raised.last.answer, {'error': "It's been changed since."});
    });

    test('a proposal left for the hour expires with nothing written', () {
      fakeAsync((async) {
        GaiaToolResult? answer;
        tools(
          hold: const Duration(minutes: 1),
        ).call('propose_todo', {}).then((value) => answer = value);
        async.elapse(const Duration(minutes: 2));
        expect(answer!.text, contains('nothing was written'));
        expect(raised.last.state, GaiaCardState.expired);
        expect(dropped, hasLength(1));
      });
    });

    test("the CLI's prompt about one of Gaia's own tools is allowed without "
        'a card', () async {
      expect(
        await tools().permit(
          tool: 'mcp__gaia__propose_todo',
          input: const {},
          description: '',
        ),
        (allow: true, message: ''),
      );
      expect(raised, isEmpty);
    });

    test(
      'ask_user raises a card and returns what the user picked and wrote',
      () async {
        final result = tools().call('ask_user', {
          'question': ' Which colour? ',
          'options': [
            {'label': 'Red', 'description': 'warm'},
            {'label': 'Blue'},
            {'label': '  '},
          ],
          'recommended': 'Blue',
        });
        await pumpEventQueue();
        final card = raised.single;
        expect(card.question, 'Which colour?');
        expect(card.options.map((o) => o.label), ['Red', 'Blue']);
        expect(card.recommended, 1);
        expect(cards.isWaiting(card.id), isTrue);
        expect(
          cards.decide(card.id, GaiaCardState.accepted, {
            'selected': ['Blue'],
            'text': 'navy if you can',
          }),
          isTrue,
        );
        expect(
          await result,
          GaiaToolResult(
            text: 'The user chose: "Blue".\nThe user wrote: navy if you can',
            isError: false,
          ),
        );
        expect(raised.last.id, card.id);
        expect(raised.last.state, GaiaCardState.accepted);
        expect(raised.last.question, 'Which colour?', reason: 'kept whole');
        expect(cards.isWaiting(card.id), isFalse);
      },
    );

    test(
      'ask_user without a question, or with ten options, is refused',
      () async {
        expect((await tools().call('ask_user', {})).isError, isTrue);
        final ten = [
          for (var i = 0; i < 10; i++) {'label': 'o$i'},
        ];
        expect(
          (await tools().call('ask_user', {
            'question': 'Q',
            'options': ten,
          })).isError,
          isTrue,
        );
        expect(raised, isEmpty);
      },
    );

    test('a question left unanswered for the hold stays open, and the agent '
        'is told to end its turn', () {
      fakeAsync((async) {
        GaiaToolResult? result;
        tools(
          hold: const Duration(minutes: 5),
        ).call('ask_user', {'question': 'Q?'}).then((r) => result = r);
        async.elapse(const Duration(minutes: 5, seconds: 1));
        final card = raised.single;
        expect(result!.text, startsWith('pending:${card.id}'));
        expect(result!.isError, isFalse);
        expect(raised, hasLength(1), reason: 'the card stays open');
        expect(cards.isWaiting(card.id), isFalse);
      });
    });

    test(
      'Abort voids a waiting question, and the agent hears "aborted"',
      () async {
        final result = tools().call('ask_user', {'question': 'Q?'});
        await pumpEventQueue();
        aborted = true;
        cards.voidAll();
        expect(
          await result,
          GaiaToolResult(text: 'aborted: Gaia is aborted.', isError: true),
        );
        expect(raised.last.state, GaiaCardState.voided);
        expect(raised.last.question, 'Q?');
      },
    );

    group('a step list (§15.6)', () {
      test('sends nothing until approved, then all of it, once', () async {
        runAnswer = (_) => {'ran': 2, 'steps': steps};
        final result = tools().call('os_steps', {'steps': <Object?>[]});
        await pumpEventQueue();
        final card = raised.single;
        expect(card.kind, GaiaCardKind.control);
        expect(card.isOpen, isTrue);
        expect(card.input['window'], 'Notepad: "notes.txt"');
        expect(runs, isEmpty);
        expect(cards.isWaiting(card.id), isTrue);
        cards.decide(card.id, GaiaCardState.accepted, {'once': true});
        final answer = await result;
        expect(answer.isError, isFalse);
        expect(answer.text, contains('Sent all 2'));
        expect(runs, [true]);
        expect(raised.last.state, GaiaCardState.accepted);
        expect(raised.last.answer?['committed'], {'steps': 2});
        // Back from its JSON, for a synced message and the action log.
        final back = GaiaCardPart.fromJson(raised.last.toJson());
        expect(back.kind, GaiaCardKind.control);
        expect(back.input['steps'], steps);
      });

      group('of one step, the agent is told in the singular', () {
        setUp(() => planSteps = [steps.first]);

        test('sent', () async {
          runAnswer = (_) => {'ran': 1, 'steps': planSteps};
          final result = tools().call('os_key', {'keys': 'A'});
          await pumpEventQueue();
          cards.decide(raised.last.id, GaiaCardState.accepted, {'once': true});
          expect((await result).text, startsWith('Sent the step. '));
        });

        test('stopped', () async {
          runAnswer = (_) => {
            'ran': 0,
            'steps': planSteps,
            'stopped': 'The window closed.',
          };
          final result = tools().call('os_key', {'keys': 'A'});
          await pumpEventQueue();
          cards.decide(raised.last.id, GaiaCardState.accepted, {'once': true});
          expect((await result).text, contains('Stopped after 0 of 1 step:'));
        });

        test('declined', () async {
          final result = tools().call('os_key', {'keys': 'A'});
          await pumpEventQueue();
          cards.decide(raised.last.id, GaiaCardState.rejected, {});
          expect((await result).text, contains('Ran 0 of 1 step.'));
        });

        test('unanswered', () async {
          final result = tools(
            hold: const Duration(milliseconds: 1),
          ).call('os_key', {'keys': 'A'});
          expect((await result).text, contains('Ran 0 of 1 step. End'));
        });
      });

      test('in Auto it runs with no card, and says what it adopted', () async {
        planAuto = true;
        runAnswer = (_) => {
          'ran': 2,
          'steps': steps,
          'adopted': 'Calculator: "Calculator"',
        };
        final result = await tools().call('os_key', {'keys': 'A'});
        expect(runs, [true]);
        expect(raised, isEmpty);
        expect(activity.single.state, GaiaCardState.accepted);
        expect(activity.single.input, isNot(contains('auto')));
        expect(result.isError, isFalse);
        expect(result.text, contains('Calculator'));
      });

      test("an os_open that couldn't confirm its window says so, as a "
          'guess and not a stop (BUG-365)', () async {
        planAuto = true;
        runAnswer = (_) => {
          'ran': 1,
          'steps': steps,
          'front': 'Paint: "Untitled - Paint"',
          'unconfirmed': 'Calculator',
        };
        final result = await tools().call('os_key', {'keys': 'A'});
        expect(
          result.text,
          contains(
            "Gaia couldn't confirm that Paint: \"Untitled - Paint\" is what "
            'Calculator opened',
          ),
        );
        expect(result.text, isNot(contains('Stopped')));
        expect(result.text, isNot(contains('Nothing more was sent')));
      });

      group('the activity card (GAIA_AUTONOMY_HLD.md §7)', () {
        test('a stop between calls gets a row, and the step it ended '
            "doesn't add a second (BUG-357)", () async {
          planAuto = true;
          runAnswer = (_) => {'ran': 1, 'steps': steps};
          final turn = tools();
          await turn.call('os_steps', const {});
          turn.logStopped('Esc.');
          List<Object?> labels() => [
            for (final step in activity.last.input['steps']! as List)
              step['label'],
          ];
          expect(labels(), ['Press A', 'Stopped: Esc.']);
          runAnswer = (_) => {'ran': 1, 'steps': steps, 'stopped': 'Esc.'};
          await turn.call('os_steps', const {});
          expect(labels(), ['Press A', 'Press A', 'Stopped: Esc.']);
          expect(activity.last.input['total'], 3);
        });

        test("a stopped step that says more, as a drag's does, still makes "
            'one row, with its fuller text (BUG-370)', () async {
          planAuto = true;
          runAnswer = (_) => {'ran': 1, 'steps': steps};
          final turn = tools();
          await turn.call('os_steps', const {});
          turn.logStopped('Esc.');
          runAnswer = (_) => {
            'ran': 0,
            'steps': steps,
            'stopped': 'Esc. Gaia let go where the drag started.',
          };
          await turn.call('os_steps', const {});
          // And the session's coming after the step's.
          turn.logStopped('Esc.');
          expect(
            [
              for (final step in activity.last.input['steps']! as List)
                step['label'],
            ],
            ['Press A', 'Stopped: Esc. Gaia let go where the drag started.'],
          );
          expect(activity.last.input['total'], 2);
        });

        test('an action that fails before it runs gets a row, which waits '
            'for the card when there is none yet', () async {
          final turn = tools();
          planError = GaiaToolException('There is no window to act on.');
          await turn.call('os_click', const {});
          expect(activity, isEmpty);
          planError = null;
          planAuto = true;
          runAnswer = (_) => {'ran': 1, 'steps': steps};
          await turn.call('os_steps', const {});
          planError = GaiaToolException('Gaia can\'t tell what app that is.');
          await turn.call('os_key', const {});
          expect(
            [
              for (final step in activity.last.input['steps']! as List)
                step['label'],
            ],
            [
              'Failed: os_click: There is no window to act on.',
              'Press A',
              "Failed: os_key: Gaia can't tell what app that is.",
            ],
          );
        });

        test('os_clipboard: a read is a screen read, a write an action that '
            "leaves the card's window as it was (GAIA_AUTONOMY_HLD.md "
            '§8.5)', () async {
          planAuto = true;
          runAnswer = (_) => {'ran': 2, 'steps': steps};
          final turn = tools();
          final read = await turn.call('os_clipboard', {'action': 'read'});
          expect(read.text, 'screen os_clipboard');
          expect(planned, isEmpty);
          await turn.call('os_steps', const {});
          expect(activity.last.input['app'], 'Notepad');
          await turn.call('os_clipboard', {'action': 'write', 'text': 'hi'});
          expect(planned.last, {'action': 'write', 'text': 'hi'});
          expect(activity.last.input['app'], 'Notepad');
          expect(activity.last.input['window'], 'Notepad: "notes.txt"');
          expect(activity.last.input['total'], 4);
        });

        test('is one card for the turn, with every step that ran', () async {
          planAuto = true;
          runAnswer = (_) => {'ran': 2, 'steps': steps};
          final turn = tools();
          await turn.call('os_steps', const {});
          runAnswer = (_) => {'ran': 1, 'steps': steps, 'stopped': 'Esc.'};
          final stopped = await turn.call('os_steps', const {});
          expect(stopped.text, contains('Stopped after 1 of 2 steps: Esc.'));
          expect(activity.map((card) => card.id).toSet(), hasLength(1));
          final card = activity.last;
          expect(card.kind, GaiaCardKind.control);
          expect(card.state, GaiaCardState.accepted);
          expect(gaiaIsActivity(card), isTrue);
          expect(
            [for (final step in card.input['steps']! as List) step['label']],
            ['Press A', 'Press B', 'Press A', 'Stopped: Esc.'],
          );
          expect(card.input['total'], 4);
          expect(card.input['app'], 'Notepad');
          // As a list that ran in full, for the action log and older builds.
          expect(card.answer, {
            'ran': 4,
            'committed': {'steps': 4},
          });
          // Another turn has a card of its own.
          await tools().call('os_key', {'keys': 'A'});
          expect(activity.map((card) => card.id).toSet(), hasLength(2));
        });

        test('keeps the latest 200, with the count', () async {
          planAuto = true;
          runAnswer = (_) => {'ran': 2, 'steps': steps};
          final turn = tools();
          for (var i = 0; i < 101; i++) {
            await turn.call('os_steps', const {'read_after': false});
          }
          final card = activity.last;
          expect(card.input['steps'], hasLength(200));
          expect(card.input['total'], 202);
        });

        test('a CLI prompt is allowed with no card, and listed', () async {
          autoNow = true;
          final allowed = await tools().permit(
            tool: 'Bash',
            input: {'command': 'git status\n  --short'},
            description: 'Show status',
          );
          expect(allowed, (allow: true, message: ''));
          expect(raised, isEmpty);
          expect(
            (activity.single.input['steps']! as List).single['label'],
            'Allowed Bash: git status --short',
          );
        });

        test(
          'out of Auto, the prompt asks again; aborted, it refuses first',
          () async {
            final asking = tools().permit(
              tool: 'Bash',
              input: {'command': 'ls'},
              description: '',
            );
            await pumpEventQueue();
            expect(raised.single.kind, GaiaCardKind.permission);
            cards.decide(raised.single.id, GaiaCardState.rejected);
            await asking;
            autoNow = true;
            aborted = true;
            expect(
              await tools().permit(
                tool: 'Bash',
                input: const {},
                description: '',
              ),
              (allow: false, message: 'Gaia is aborted.'),
            );
            expect(activity, isEmpty);
          },
        );
      });

      test('read_after returns the screen with the result (§5.6)', () async {
        planAuto = true;
        runAnswer = (_) => {'ran': 2, 'steps': steps};
        final result = await tools().call('os_steps', {'read_after': true});
        expect(result.text, startsWith('Sent all 2 steps.'));
        expect(result.text, endsWith('The screen now:\nscreen os_read_screen'));
        expect(screenReads, hasLength(1));
        runAnswer = (_) => {'ran': 0, 'steps': steps, 'stopped': 'Esc.'};
        final stopped = await tools().call('os_key', {
          'keys': 'A',
          'read_after': true,
        });
        expect(stopped.text, contains('screen os_read_screen'));
        expect(screenReads.last, isEmpty);
        await tools().call('os_key', {
          'keys': 'A',
          'read_after': {
            'find': 'Inbox',
            'types': ['Link'],
          },
        });
        expect(screenReads.last, {
          'find': 'Inbox',
          'types': ['Link'],
        });
      });

      test(
        'read_after is on by default for click, type, key, steps, pick and upload',
        () async {
          planAuto = true;
          runAnswer = (_) => {'ran': 2, 'steps': steps};
          for (final tool in kGaiaReadAfterByDefault) {
            final result = await tools().call(tool, const {});
            expect(
              result.text,
              endsWith('The screen now:\nscreen os_read_screen'),
            );
          }
          expect(screenReads, hasLength(kGaiaReadAfterByDefault.length));
          final off = await tools().call('os_key', {
            'keys': 'A',
            'read_after': false,
          });
          expect(off.text, isNot(contains('os_read_screen')));
          final scroll = await tools().call('os_scroll', const {});
          expect(scroll.text, isNot(contains('os_read_screen')));
          expect(screenReads, hasLength(kGaiaReadAfterByDefault.length));
        },
      );

      test(
        'a default read that fails is left out; an asked one says so',
        () async {
          planAuto = true;
          runAnswer = (_) => {'ran': 2, 'steps': steps};
          screenFails = true;
          final unasked = await tools().call('os_key', {'keys': 'A'});
          expect(unasked.text, startsWith('Sent all 2 steps.'));
          expect(unasked.text, isNot(contains('The screen')));
          expect(unasked.isError, isFalse);
          final asked = await tools().call('os_key', {
            'keys': 'A',
            'read_after': true,
          });
          expect(asked.text, contains('The screen could not be read'));
        },
      );

      test('step by step, it asks again before each', () async {
        runAnswer = (call) => {'ran': call, 'steps': steps};
        final result = tools().call('os_steps', const {});
        await pumpEventQueue();
        cards.decide(raised.last.id, GaiaCardState.accepted, {'once': false});
        await pumpEventQueue();
        expect(runs, [false]);
        expect(raised.last.isOpen, isTrue);
        expect(raised.last.answer?['ran'], 1);
        expect(cards.isWaiting(raised.last.id), isTrue);
        cards.decide(raised.last.id, GaiaCardState.accepted, {'once': false});
        expect((await result).text, contains('Sent all 2'));
        expect(runs, [false, false]);
      });

      test('declined, with the reason, sends nothing', () async {
        final result = tools().call('os_key', {'keys': 'A'});
        await pumpEventQueue();
        cards.decide(raised.last.id, GaiaCardState.rejected, {
          'message': 'wrong window',
        });
        final answer = await result;
        expect(answer.text, contains('declined'));
        expect(answer.text, contains('wrong window'));
        expect(runs, isEmpty);
        expect(controlDropped, hasLength(1));
        expect(raised.last.answer?['committed'], isNull);
      });

      test('stopped partway, the agent and the log are told', () async {
        runAnswer = (_) => {
          'ran': 1,
          'stopped': 'The user pressed Esc.',
          'steps': steps,
        };
        final result = tools().call('os_steps', const {});
        await pumpEventQueue();
        cards.decide(raised.last.id, GaiaCardState.accepted, {'once': true});
        final answer = await result;
        expect(answer.text, contains('Stopped after 1 of 2'));
        expect(answer.text, contains('Esc'));
        expect(raised.last.answer?['stopped'], contains('Esc'));
        expect(raised.last.answer?['committed'], {'steps': 1});
      });

      test('voided while waiting, as by Abort, it refuses', () async {
        final result = tools().call('os_key', {'keys': 'A'});
        await pumpEventQueue();
        aborted = true;
        cards.voidAll();
        final answer = await result;
        expect(answer.text, contains('aborted'));
        expect(runs, isEmpty);
      });

      test('a plan refused goes straight back, with no card', () async {
        planError = GaiaToolException('The user has excluded that app');
        final answer = await tools().call('os_key', {'keys': 'A'});
        expect(answer.isError, isTrue);
        expect(answer.text, contains('excluded'));
        expect(raised, isEmpty);
      });

      test('aborted, it never plans', () async {
        aborted = true;
        final answer = await tools().call('os_key', {'keys': 'A'});
        expect(answer.text, contains('aborted'));
        expect(planned, isEmpty);
      });

      test('unanswered, it runs out and drops the plan', () async {
        final answer = await tools(
          hold: const Duration(milliseconds: 1),
        ).call('os_key', {'keys': 'A'});
        expect(answer.text, contains("didn't answer"));
        expect(raised.last.state, GaiaCardState.expired);
        expect(controlDropped, hasLength(1));
      });
    });

    test('answering a question resumes an Auto run waiting on Gaia '
        '(GAIA_AUTONOMY_HLD.md §5.2)', () async {
      final asked = tools().call('ask_user', {'question': 'Which?'});
      await pumpEventQueue();
      expect(resumed, 0);
      cards.decide(raised.last.id, GaiaCardState.accepted, {'text': 'That'});
      await asked;
      expect(resumed, 1);
    });

    test('voiding one chat leaves another\'s cards waiting', () async {
      final mine = tools().call('ask_user', {'question': 'Mine?'});
      final theirs = GaiaChatTools(
        chatId: 'other',
        cards: cards,
        onCard: raised.add,
        read: (_, _) async => '',
        screen: (tool, _) async =>
            GaiaToolResult(text: 'screen $tool', isError: false),
        proposals: proposals,
        control: control,
        aborted: () => false,
      ).call('ask_user', {'question': 'Theirs?'});
      await pumpEventQueue();
      cards.voidAll(chatId: 'chat');
      expect((await mine).isError, isTrue);
      final other = raised.firstWhere((card) => card.question == 'Theirs?');
      expect(cards.isWaiting(other.id), isTrue);
      cards.decide(other.id, GaiaCardState.rejected);
      expect((await theirs).text, contains('dismissed'));
    });

    test(
      'a permission allowed, and one denied with the user\'s reason',
      () async {
        final allowed = tools().permit(
          tool: 'Bash',
          input: {'command': 'ls'},
          description: 'List files',
        );
        await pumpEventQueue();
        cards.decide(raised.single.id, GaiaCardState.accepted);
        expect(await allowed, (allow: true, message: ''));

        final denied = tools().permit(
          tool: 'Write',
          input: {'file_path': 'C:\\x', 'content': 'x' * 5000},
          description: '',
        );
        await pumpEventQueue();
        final card = raised.lastWhere((c) => c.tool == 'Write');
        expect(
          (card.input['content']! as String).length,
          lessThan(2100),
          reason: 'a synced card keeps a shortened call',
        );
        cards.decide(card.id, GaiaCardState.rejected, {'message': 'not there'});
        expect(await denied, (
          allow: false,
          message: 'The user declined: not there',
        ));
      },
    );

    test('a permission unanswered for the hold expires, denied', () {
      fakeAsync((async) {
        GaiaPermission? result;
        tools(hold: const Duration(minutes: 1))
            .permit(tool: 'Bash', input: const {}, description: '')
            .then((r) => result = r);
        async.elapse(const Duration(minutes: 2));
        expect(result!.allow, isFalse);
        expect(raised.last.state, GaiaCardState.expired);
      });
    });

    test('reads go to the main instance, its errors to the agent', () async {
      expect(
        await tools().call('voyager_calendar', {}),
        GaiaToolResult(text: 'data for voyager_calendar', isError: false),
      );
      expect(
        await tools().call('voyager_calendar', {'fail': true}),
        GaiaToolResult(text: 'bad range', isError: true),
      );
    });

    test('while aborted, every tool refuses and no card is raised', () async {
      aborted = true;
      expect(
        (await tools().call('ask_user', {'question': 'Q?'})).isError,
        isTrue,
      );
      expect((await tools().call('voyager_todos', {})).isError, isTrue);
      expect(
        (await tools().permit(
          tool: 'Bash',
          input: const {},
          description: '',
        )).allow,
        isFalse,
      );
      expect(raised, isEmpty);
      expect(reads, isEmpty);
    });
  });

  test('a question\'s answer, as the agent is told it', () {
    expect(
      gaiaQuestionAnswerText({
        'selected': ['A', 'B'],
        'text': '',
      }),
      'The user chose: "A", "B".',
    );
    expect(
      gaiaQuestionAnswerText({'selected': <String>[], 'text': ' hi '}),
      'The user wrote: hi',
    );
  });
}
