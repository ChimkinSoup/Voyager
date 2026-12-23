import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/features/gaia/adapters/claude_code/claude_code_events.dart';
import 'package:voyager/features/gaia/adapters/claude_code/claude_code_runner.dart';
import 'package:voyager/features/gaia/adapters/gaia_agent_runner.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/features/gaia/tools/gaia_mcp.dart';

/// Contract tests for the Claude Code adapter (GAIA_HLD.md §5.1): every
/// fixture is real `stream-json` output recorded from the CLI version named
/// in its init event.
List<ClaudeEvent> _events(String fixture) => [
  for (final line in File(
    'test/fixtures/gaia/claude_code/$fixture',
  ).readAsLinesSync())
    if (line.trim().isNotEmpty) parseClaudeLine(line),
];

/// Splits a fixture's events into turns, each ending at its result.
List<List<ClaudeEvent>> _turns(List<ClaudeEvent> events) {
  final turns = <List<ClaudeEvent>>[[]];
  for (final event in events) {
    turns.last.add(event);
    if (event is ClaudeResult) turns.add([]);
  }
  return turns..removeLast();
}

List<GaiaPart> _build(List<ClaudeEvent> turn) {
  final builder = GaiaTurnBuilder();
  for (final event in turn) {
    if (gaiaEventOf(event) case final event?) builder.apply(event);
  }
  return builder.finished;
}

void main() {
  test('every fixture parses, and its version is in the tested range', () {
    for (final file in Directory('test/fixtures/gaia/claude_code').listSync()) {
      final lines = File(file.path).readAsLinesSync();
      for (final line in lines.where((line) => line.trim().isNotEmpty)) {
        expect(() => parseClaudeLine(line), returnsNormally, reason: file.path);
      }
      final init = lines.firstWhere((line) => line.contains('"init"'));
      final version = parseClaudeVersion(
        RegExp(r'"claude_code_version":"([^"]+)"').firstMatch(init)!.group(1)!,
      )!;
      expect(isTestedClaudeVersion(version), isTrue, reason: file.path);
    }
  });

  test("the control channel: Gaia's tools as an sdk MCP server, and a "
      'permission prompt', () {
    final events = _events('control.jsonl');
    final requests = events.whereType<ClaudeControlRequest>().toList();
    expect(requests.map((r) => r.subtype), [
      'mcp_message',
      'mcp_message',
      'mcp_message',
      'mcp_message',
      'can_use_tool',
    ]);
    expect(
      requests
          .where((r) => r.subtype == 'mcp_message')
          .map((r) => (r.request['message']! as Map)['method']),
      ['initialize', 'notifications/initialized', 'tools/list', 'tools/call'],
    );
    final call = requests[3].request['message']! as Map;
    expect((call['params']! as Map)['name'], 'ask_user');
    final permission = requests.last;
    expect(permission.request['tool_name'], 'Bash');
    expect(
      (permission.request['input']! as Map)['command'],
      'echo gaia-permission',
    );
    final response = events.whereType<ClaudeControlResponse>().single;
    expect(response.requestId, 'gaia_initialize');
    expect(response.error, isNull);
    for (final event in events) {
      if (event is ClaudeControlRequest || event is ClaudeControlResponse) {
        expect(gaiaEventOf(event), isNull);
      }
    }
  });

  test("Gaia's own tools are named without their MCP prefix", () {
    expect(
      (gaiaEventOf(const ClaudeToolUse('mcp__gaia__ask_user'))! as GaiaToolUse)
          .name,
      'ask_user',
    );
    expect(
      (gaiaEventOf(const ClaudeToolUse('Bash'))! as GaiaToolUse).name,
      'Bash',
    );
  });

  test('a single turn streams its text and ends in a result', () {
    final events = _events('single_turn.jsonl');
    final init = events.whereType<ClaudeInit>().single;
    expect(init.model, 'claude-haiku-5-5');
    final result = events.whereType<ClaudeResult>().single;
    expect(result.isError, isFalse);
    expect(result.sessionId, init.sessionId);
    expect(result.text, 'hello there');
    expect(_build(events).map((part) => part.toJson()), [
      {'type': 'text', 'text': 'hello there'},
    ]);
  });

  test('tool calls before a text block collapse into an activity part', () {
    final turns = _turns(_events('tool_call_two_turns.jsonl'));
    expect(turns, hasLength(2));
    // The recorded turn calls Bash straight away, then answers.
    final parts = _build(turns.first);
    expect(parts, hasLength(2));
    expect((parts.first as GaiaActivityPart).tools, ['Bash']);
    expect((parts.last as GaiaTextPart).text, contains('gaia-fixture'));
    expect(_build(turns.last).single, isA<GaiaTextPart>());
  });

  test("a tool call's command comes in once its input has streamed", () {
    final turn = _turns(_events('tool_call_two_turns.jsonl')).first;
    final builder = GaiaTurnBuilder();
    final seen = <List<String?>>[];
    for (final event in turn) {
      final gaia = gaiaEventOf(event);
      if (gaia != null && builder.apply(gaia)) {
        if (builder.parts.firstOrNull case GaiaActivityPart part) {
          seen.add([
            for (var i = 0; i < part.tools.length; i++) part.detailAt(i),
          ]);
        }
      }
    }
    // Shown as called at once, then with its command.
    expect(seen.first, [null]);
    expect(seen.last, ['echo gaia-fixture']);
    expect(_build(turn).first.toJson(), {
      'type': 'activity',
      'tools': ['Bash'],
      'details': ['echo gaia-fixture'],
    });
  });

  test("a failed tool result marks its call; a succeeded one doesn't", () {
    // The recorded Bash call succeeded.
    final turn = _turns(_events('tool_call_two_turns.jsonl')).first;
    expect(
      turn.whereType<ClaudeToolErrors>().expand((event) => event.errors.keys),
      isEmpty,
    );
    expect((_build(turn).first as GaiaActivityPart).failureAt(0), isNull);

    final builder = GaiaTurnBuilder()
      ..apply(const GaiaToolUse('Bash', id: 'a'))
      ..apply(const GaiaToolUse('Read', id: 'b'));
    final failed = parseClaudeLine(
      '{"type":"user","parent_tool_use_id":null,"message":{"content":['
      '{"type":"tool_result","tool_use_id":"a","is_error":true,'
      r'"content":"Exit code 1\nerror: no such file"},'
      '{"type":"tool_result","tool_use_id":"b","is_error":true,'
      '"content":[{"type":"text","text":"File does not exist."}]},'
      '{"type":"tool_result","tool_use_id":"c","is_error":true,'
      '"content":"<tool_use_error>File has not been read yet.'
      '</tool_use_error>"}]}}',
    );
    builder.apply(const GaiaToolUse('Edit', id: 'c'));
    expect(builder.apply(gaiaEventOf(failed)!), isTrue);
    expect((builder.parts.single as GaiaActivityPart).failures, [
      'Exit code 1',
      'File does not exist.',
      'File has not been read yet.',
    ]);
    // A subagent's is nothing.
    expect(
      parseClaudeLine(
        '{"type":"user","parent_tool_use_id":"p","message":{"content":['
        '{"type":"tool_result","tool_use_id":"a","is_error":true,'
        '"content":"x"}]}}',
      ),
      isA<ClaudeIgnored>(),
    );
    // A result that wasn't an error only finishes its call.
    final succeeded = parseClaudeLine(
      '{"type":"user","parent_tool_use_id":null,"message":{"content":['
      '{"type":"tool_result","tool_use_id":"a","is_error":false,'
      '"content":"ok"}]}}',
    );
    expect(succeeded, isA<ClaudeToolErrors>());
    expect((succeeded as ClaudeToolErrors).errors, isEmpty);
    expect(succeeded.finished, {'a'});
  });

  test("a recorded subagent's steps come between its Agent call and its "
      'result, and only the answer is the reply', () {
    // Recorded on 2.1.337 with CLAUDE_CODE_DISABLE_BACKGROUND_TASKS=1, so the
    // Agent call waits for its subagent, which reads two files.
    final events = [
      for (final event in _events('subagent.jsonl')) ?gaiaEventOf(event),
    ];
    final agent = events
        .whereType<GaiaToolUse>()
        .singleWhere((e) => e.name == 'Agent')
        .id!;
    final steps = events.whereType<GaiaSubagentStep>().toList();
    expect([for (final s in steps) (s.parent, s.tool, s.detail)], [
      (agent, 'Read', r'C:\gaia\ws\notes\a.txt'),
      (agent, 'Read', r'C:\gaia\ws\notes\b.txt'),
    ]);
    final finished = events.indexWhere(
      (e) => e is GaiaToolFailures && e.finished.contains(agent),
    );
    expect(finished, greaterThan(events.indexOf(steps.last)));
    final builder = GaiaTurnBuilder();
    for (final event in events) {
      builder.apply(event);
    }
    final [activity, text] = builder.finished;
    expect(activity.toJson(), {
      'type': 'activity',
      'tools': ['Agent'],
      'details': ['Read the two notes'],
    });
    expect((text as GaiaTextPart).text, contains('Bananas are yellow'));
  });

  test("a subagent's latest call is its step, and its result ends it", () {
    final step = gaiaEventOf(
      parseClaudeLine(
        '{"type":"assistant","parent_tool_use_id":"agent-1","message":'
        '{"content":[{"type":"text","text":"Looking."},'
        '{"type":"tool_use","id":"t1","name":"Grep","input":'
        '{"pattern":"TODO"}},'
        '{"type":"tool_use","id":"t2","name":"WebFetch","input":'
        '{"url":"https://example.com","prompt":"read it"}}]}}',
      ),
    );
    expect(step, isA<GaiaSubagentStep>());
    step as GaiaSubagentStep;
    expect(
      (step.parent, step.tool, step.detail),
      ('agent-1', 'WebFetch', 'https://example.com'),
    );
    // Text alone isn't a step.
    expect(
      parseClaudeLine(
        '{"type":"assistant","parent_tool_use_id":"agent-1","message":'
        '{"content":[{"type":"text","text":"Done."}]}}',
      ),
      isA<ClaudeIgnored>(),
    );
    final done = gaiaEventOf(
      parseClaudeLine(
        '{"type":"user","parent_tool_use_id":null,"message":{"content":['
        '{"type":"tool_result","tool_use_id":"agent-1",'
        '"content":[{"type":"text","text":"Found it."}]}]}}',
      ),
    );
    expect((done as GaiaToolFailures).finished, {'agent-1'});
    expect(done.failures, isEmpty);
    // Not part of the reply.
    expect(GaiaTurnBuilder().apply(step), isFalse);
  });

  test('a reply cut off mid-stream gives way to the one the CLI retries', () {
    // Recorded with the wifi off partway through the story's text, and back
    // on while the CLI retried (trimmed to five text deltas a block).
    final events = _events('dropped_retried.jsonl');
    expect(events.whereType<ClaudeAbandoned>().single.from, 1);
    expect(events.whereType<ClaudeResult>().single.isError, isFalse);
    final parts = _build(events);
    final text = (parts.single as GaiaTextPart).text;
    expect(text, startsWith('# The Character of the Light'));
    // The cut-off first go began "**The Character of the Light**".
    expect(text, isNot(contains('**')));
  });

  test('a reply cut off for good ends in an error result', () {
    // Recorded with the wifi off while it thought, until the CLI gave up.
    final events = _events('dropped_gave_up.jsonl');
    expect(events.whereType<ClaudeAbandoned>().single.from, 0);
    expect(_build(events), isEmpty);
    final result = events.whereType<ClaudeResult>().single;
    expect(result.isError, isTrue);
    expect(result.text, contains("Can't reach the API server"));
    // Each retry it made, shown as it came.
    final retries = [
      for (final event in events)
        if (gaiaEventOf(event) case GaiaRetrying(
          :final attempt,
          :final maxRetries,
          :final status,
          :final delay,
        ))
          (attempt, maxRetries, status, delay),
    ];
    expect(retries.first, (1, 10, null, const Duration(milliseconds: 583)));
    expect(retries.last, (9, 9, null, const Duration(milliseconds: 37432)));
    expect(retries, hasLength(10));
  });

  test("a retry's status or a block's index of another type is left out", () {
    final retry = parseClaudeLine(
      '{"type":"system","subtype":"api_retry","attempt":1,"max_retries":10,'
      '"error_status":"529","retry_delay_ms":500}',
    );
    expect(retry, isA<ClaudeRetry>().having((r) => r.status, 'status', null));
    final start = parseClaudeLine(
      '{"type":"stream_event","event":{"type":"content_block_start",'
      '"index":"0","content_block":{"type":"text","text":""}}}',
    );
    expect(start, isA<ClaudeTextStart>().having((s) => s.block, 'block', null));
  });

  test("abandoned blocks take back only their own message's parts", () {
    final builder = GaiaTurnBuilder()
      ..apply(const GaiaMessageStart())
      ..apply(const GaiaTextStart(block: 0))
      ..apply(const GaiaTextDelta('earlier message'))
      ..apply(const GaiaMessageStart())
      ..apply(const GaiaTextStart(block: 0))
      ..apply(const GaiaTextDelta('kept'))
      ..apply(const GaiaToolUse('Bash', id: 'a', block: 1))
      ..apply(const GaiaTextStart(block: 2))
      ..apply(const GaiaTextDelta('cut'));
    expect(builder.apply(const GaiaBlocksAbandoned(1)), isTrue);
    expect(builder.finished.map((part) => part.toJson()), [
      {'type': 'text', 'text': 'earlier message'},
      {'type': 'text', 'text': 'kept'},
    ]);
    // The abandoned call is gone with its part.
    expect(builder.apply(const GaiaToolDetails({'a': 'ls'})), isFalse);
    // A message that showed nothing before its cut takes nothing back.
    builder.apply(const GaiaMessageStart());
    expect(builder.apply(const GaiaBlocksAbandoned(0)), isFalse);
    expect(builder.finished, hasLength(2));
  });

  test("a subagent's tool inputs aren't the reply's, only its step", () {
    expect(
      parseClaudeLine(
        '{"type":"assistant","parent_tool_use_id":"toolu_p","message":'
        '{"content":[{"type":"tool_use","id":"t","name":"Bash",'
        '"input":{"command":"ls"}}]}}',
      ),
      isA<ClaudeSubagentStep>(),
    );
  });

  test("Gaia's os_* calls that their input makes actions are named", () {
    expect(
      (gaiaEventOf(
                ClaudeToolInputs({
                  'w': (
                    name: 'mcp__${kGaiaMcpServer}__os_clipboard',
                    input: {'action': 'write', 'text': 'x'},
                  ),
                  'r': (
                    name: 'mcp__${kGaiaMcpServer}__os_clipboard',
                    input: {'action': 'read'},
                  ),
                  'b': (name: 'Bash', input: {'command': 'ls'}),
                }),
              )!
              as GaiaToolDetails)
          .actions,
      {'w'},
    );
  });

  test('each tool shows the input that says what it did', () {
    String? detail(String name, Map<String, Object?> input) =>
        (gaiaEventOf(ClaudeToolInputs({'t': (name: name, input: input)}))!
                as GaiaToolDetails)
            .details['t'];
    expect(detail('WebSearch', {'query': 'dart 4'}), 'dart 4');
    expect(
      detail('Edit', {'file_path': 'a.dart', 'old_string': 'x'}),
      'a.dart',
    );
    // Any other tool: its whole input.
    expect(detail('ask_user', {'question': 'Q?'}), '{"question":"Q?"}');
    // Clipped, so a long one stays small enough to sync.
    final long = detail('Bash', {'command': 'x' * 5000})!;
    expect(long.length, kGaiaToolDetailMax + 1);
    expect(long, endsWith('…'));
  });

  test('a resumed session keeps its id', () {
    final events = _events('resume.jsonl');
    final sessionId = events.whereType<ClaudeInit>().single.sessionId;
    expect(events.whereType<ClaudeResult>().single.sessionId, sessionId);
  });

  test('an unknown model ends the turn in an error result', () {
    final result = _events(
      'unknown_model.jsonl',
    ).whereType<ClaudeResult>().single;
    expect(result.isError, isTrue);
    expect(result.text, contains('claude-nonexistent-9'));
  });

  test('a result says which prompts it answered, and whether the CLI began '
      'its turn itself', () {
    // As 2.1.327 sends them on a resume after a process that left a
    // background shell running: an empty result for the stale task
    // notification, then the prompt's own.
    final stale =
        parseClaudeLine(
              '{"type":"result","subtype":"success","is_error":false,'
              '"num_turns":0,"result":"","session_id":"s",'
              '"origin":{"kind":"task-notification"}}',
            )
            as ClaudeResult;
    expect(stale.cliStarted, isTrue);
    expect(stale.promptIds, isNull);
    final own =
        parseClaudeLine(
              '{"type":"result","subtype":"success","is_error":false,'
              '"num_turns":1,"result":"hello there","session_id":"s",'
              '"user_message_uuids":["u"]}',
            )
            as ClaudeResult;
    expect(own.cliStarted, isFalse);
    expect(own.promptIds, ['u']);
    // Older CLIs' and errors' results name no prompt.
    expect(
      _events('single_turn.jsonl').whereType<ClaudeResult>().single.promptIds,
      isNull,
    );
  });

  test("a Monitor's events are turns the CLI begins itself, each opened by "
      'its init, and the task count says when its watch is running', () {
    final turns = _turns(_events('monitor.jsonl'));
    expect(turns, hasLength(3));
    // Gaia's, which started the watch.
    final started = turns.first;
    expect((started.last as ClaudeResult).cliStarted, isFalse);
    expect(
      started.whereType<ClaudeBackgroundTasks>().map((e) => e.running),
      [1],
    );
    for (final turn in turns.skip(1)) {
      final init = turn.indexWhere((e) => e is ClaudeInit);
      expect(init, isNot(-1));
      expect(turn.indexWhere((e) => e is ClaudeTextDelta), greaterThan(init));
      expect((turn.last as ClaudeResult).cliStarted, isTrue);
    }
    expect(
      (_build(turns[1]).single as GaiaTextPart).text,
      contains('gaia-tick-1'),
    );
    // The watch ended between turns, before the last one's init.
    final last = turns[2];
    expect(last.whereType<ClaudeBackgroundTasks>().map((e) => e.running), [
      0,
    ]);
    expect(
      last.indexWhere((e) => e is ClaudeBackgroundTasks),
      lessThan(last.indexWhere((e) => e is ClaudeInit)),
    );
  });

  test('a known event missing a field it reads fails to parse', () {
    expect(
      () => parseClaudeLine('{"type":"result","is_error":false}'),
      throwsA(isA<ClaudeParseException>()),
    );
    expect(
      () => parseClaudeLine(
        '{"type":"stream_event","parent_tool_use_id":null,'
        '"event":{"type":"content_block_delta","delta":{"type":"text_delta"}}}',
      ),
      throwsA(isA<ClaudeParseException>()),
    );
    expect(
      () => parseClaudeLine('not json'),
      throwsA(isA<ClaudeParseException>()),
    );
  });

  test('unknown event types and subagent streams are ignored', () {
    expect(parseClaudeLine('{"type":"brand_new"}'), isA<ClaudeIgnored>());
    expect(
      parseClaudeLine(
        '{"type":"stream_event","parent_tool_use_id":"toolu_1",'
        '"event":{"type":"content_block_delta",'
        '"delta":{"type":"text_delta","text":"x"}}}',
      ),
      isA<ClaudeIgnored>(),
    );
  });

  test('a rate limit event reads its five-hour and weekly windows', () {
    final usage = _events(
      'single_turn.jsonl',
    ).whereType<ClaudeRateLimit>().single.usage;
    expect(usage.fiveHour!.used, 0.09);
    expect(usage.weekly!.used, 0.57);
    expect(
      usage.weekly!.resetsAt,
      DateTime.fromMillisecondsSinceEpoch(1793160000 * 1000),
    );
    // Leniently: an unknown shape is only not shown.
    expect(
      parseClaudeLine('{"type":"rate_limit_event","rate_limit_info":{}}'),
      isA<ClaudeIgnored>(),
    );
  });

  test('versions outside the tested range are flagged', () {
    expect(parseClaudeVersion('2.1.310 (Claude Code)'), (2, 1, 310));
    expect(isTestedClaudeVersion((2, 1, 299)), isFalse);
    expect(isTestedClaudeVersion((2, 2, 0)), isFalse);
    expect(isTestedClaudeVersion((2, 1, 300)), isTrue);
    expect(parseClaudeVersion('command not found'), isNull);
  });

  // GAIA_NATIVE_COMMANDS.md §3 and §5, recorded on 2.1.319 in safe mode.
  group('native commands', () {
    final events = _events('native_commands.jsonl');

    test("initialize lists the CLI's commands", () {
      final commands = events
          .whereType<ClaudeControlResponse>()
          .single
          .commands!;
      final compact = commands.firstWhere((c) => c.name == 'compact');
      expect(compact.description, contains('summarizing'));
      expect(compact.argumentHint, isNotEmpty);
      // Safe mode: the bundled ones only, no plugin skills.
      expect(commands.any((c) => c.name.contains(':')), isFalse);
    });

    test('a command the CLI runs itself streams nothing; its output is the '
        'result', () {
      final turn = _turns(events)[1];
      expect(turn.whereType<ClaudeTextDelta>(), isEmpty);
      final result = turn.whereType<ClaudeResult>().single;
      expect(
        claudeCommandOutput(result.text),
        startsWith('```\nReloaded skills:'),
      );
    });

    test('command output keeps its layout in a fence longer than its own', () {
      expect(
        claudeCommandOutput('\n  Plan   12%\n  Week    3%\n\n'),
        '```\n  Plan   12%\n  Week    3%\n```',
      );
      expect(claudeCommandOutput('a ```` b'), '`````\na ```` b\n`````');
    });

    test('/compact shows how far the session shrank as its part, with no '
        'output of its own', () {
      final turn = _turns(events)[2];
      expect(turn.whereType<ClaudeTextDelta>(), isEmpty);
      final compacted = turn.whereType<ClaudeCompacted>().single;
      final event = gaiaEventOf(compacted)! as GaiaCompacted;
      expect(event.preTokens, compacted.preTokens);
      expect(event.postTokens, compacted.postTokens);
      expect(event.preTokens, isNotNull);
      expect(event.postTokens, isNotNull);
      final result = turn.whereType<ClaudeResult>().single;
      expect(result.text, isEmpty);
      expect(claudeCommandOutput(result.text), isEmpty);
      // Saved with the reply, as it came.
      final part = _build(turn).whereType<GaiaCompactPart>().single;
      expect(part.preTokens, compacted.preTokens);
      expect(part.postTokens, compacted.postTokens);
      final back = GaiaPart.fromJson(part.toJson()) as GaiaCompactPart;
      expect(back.preTokens, part.preTokens);
      expect(back.postTokens, part.postTokens);
    });

    test("/compact's context is what it left, not its result's zero usage", () {
      final turn = _turns(events)[2];
      final result = turn.whereType<ClaudeResult>().single;
      // No model call: the CLI reports all zeros and no iterations.
      expect(result.contextTokens, isNull);
      final compacted = turn.whereType<ClaudeCompacted>().single;
      expect(claudeTurnContext(result, compacted), compacted.postTokens);
      expect(claudeTurnContext(result, null), isNull);
      // Another command the CLI runs itself leaves the last figure standing.
      expect(
        _turns(events)[1].whereType<ClaudeResult>().single.contextTokens,
        isNull,
      );
    });

    test('/compact reports when it starts and when it ends', () {
      final turn = _turns(events)[2];
      expect(turn.whereType<ClaudeCompacting>().map((e) => e.active), [
        true,
        false,
      ]);
      expect(
        gaiaEventOf(const ClaudeCompacting(active: true)),
        isA<GaiaCompacting>().having((e) => e.active, 'active', isTrue),
      );
    });

    test('blocked commands are caught by name or alias, at the start only', () {
      expect(claudeBlockedCommandIn('/clear'), 'clear');
      expect(claudeBlockedCommandIn('  /reset now'), 'reset');
      expect(claudeBlockedCommandIn('/model sonnet'), 'model');
      expect(claudeBlockedCommandIn('/compact'), isNull);
      expect(claudeBlockedCommandIn('/clearly not'), isNull);
      expect(claudeBlockedCommandIn('please /clear'), isNull);
    });
  });

  test("each model call's start says its context, the last as the result", () {
    for (final turn in _turns(_events('tool_call_two_turns.jsonl'))) {
      final starts = [
        for (final event in turn)
          if (event case ClaudeMessageStart(:final contextTokens?))
            contextTokens,
      ];
      expect(starts, isNotEmpty);
      expect(starts.last, turn.whereType<ClaudeResult>().single.contextTokens);
    }
  });
}
