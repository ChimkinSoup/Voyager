// FRAGILE(cli): Claude Code's `--output-format stream-json` event shapes are
// not a stable API and change between CLI releases (GAIA_HLD.md §5.1). Every
// shape read here has a recorded fixture under
// test/fixtures/gaia/claude_code/, and claude_code_events_test.dart parses
// them all. Re-record them, and move [kClaudeCodeTestedVersions], when a new
// CLI version is tested.
//
// Strict: a known event missing a field read here is a parse failure, which
// fails the run and logs the raw line. Event types not read here are ignored.

import 'dart:convert';

import 'package:voyager/features/gaia/adapters/gaia_agent_runner.dart';
import 'package:voyager/features/gaia/usage/gaia_tokens.dart';
import 'package:voyager/features/gaia/usage/gaia_usage.dart';
import 'package:voyager/features/gaia/tools/gaia_mcp.dart';

/// The Claude Code versions the adapter is tested against: at least the
/// first, and below the second. Outside it, chats still run, with an
/// "untested CLI version" chip.
const kClaudeCodeTestedVersions = ((2, 1, 300), (2, 2, 0));

sealed class ClaudeEvent {
  const ClaudeEvent();
}

/// `system`/`init`: the session has started, or resumed.
class ClaudeInit extends ClaudeEvent {
  const ClaudeInit({required this.sessionId, required this.model});

  final String sessionId;
  final String model;
}

/// A text block of the agent's own reply has started, [block] in its
/// message.
class ClaudeTextStart extends ClaudeEvent {
  const ClaudeTextStart({this.block});

  final int? block;
}

/// A message of the agent's own has started streaming.
class ClaudeMessageStart extends ClaudeEvent {
  const ClaudeMessageStart({this.contextTokens});

  /// The context its model call was sent, from `message.usage`, read as
  /// [claudeContextTokens]; null when it isn't there.
  final int? contextTokens;
}

/// `system`/`api_retry`: a model call failed, and the CLI tries again
/// (observed on 2.1.319).
class ClaudeRetry extends ClaudeEvent {
  const ClaudeRetry({
    required this.attempt,
    required this.maxRetries,
    this.status,
    this.delay,
  });

  final int attempt;
  final int maxRetries;
  final int? status;

  /// How long the CLI waits before the attempt.
  final Duration? delay;
}

/// The message streaming was cut off, say by a dropped connection: the CLI
/// throws away its blocks from [from] on and asks again (observed on
/// 2.1.319, as `message_stop`'s `abandoned_blocks`).
class ClaudeAbandoned extends ClaudeEvent {
  const ClaudeAbandoned(this.from);

  final int from;
}

class ClaudeTextDelta extends ClaudeEvent {
  const ClaudeTextDelta(this.text);

  final String text;
}

/// The agent called a tool. Its input streams in after this, and comes whole
/// in a [ClaudeToolInputs] naming [id].
class ClaudeToolUse extends ClaudeEvent {
  const ClaudeToolUse(this.name, {this.id, this.block});

  final String name;
  final String? id;
  final int? block;
}

/// An `assistant` message's tool calls, by their ids: the whole-message echo
/// of a streamed block, input and all.
class ClaudeToolInputs extends ClaudeEvent {
  const ClaudeToolInputs(this.inputs);

  final Map<String, ({String name, Object? input})> inputs;
}

/// A `user` message's tool results that were errors, by their calls' ids,
/// with why in brief: a failing command's is "Exit code 1". [finished] are
/// the ids of all its results, errors or not.
class ClaudeToolErrors extends ClaudeEvent {
  const ClaudeToolErrors(this.errors, {this.finished = const {}});

  final Map<String, String> errors;
  final Set<String> finished;
}

/// A subagent's `assistant` message called [name] with [input]: its
/// latest call, as the `Agent` call [parent] started it.
class ClaudeSubagentStep extends ClaudeEvent {
  const ClaudeSubagentStep(this.parent, this.name, this.input);

  final String parent;
  final String name;
  final Object? input;
}

/// The end of a turn. [isError] covers failures the CLI reports as a reply,
/// such as an unknown model, with [text] saying what went wrong.
class ClaudeResult extends ClaudeEvent {
  const ClaudeResult({
    required this.sessionId,
    required this.isError,
    required this.text,
    this.contextTokens,
    this.modelUsage,
    this.tokens = const {},
    this.promptIds,
    this.cliStarted = false,
  });

  final String sessionId;
  final bool isError;
  final String text;

  /// The uuids of the prompts the turn answered (`user_message_uuids`); null
  /// when it names none, as errors and older CLIs' results don't.
  final List<String>? promptIds;

  /// The CLI began the turn itself, on no prompt of Gaia's (`origin`): say
  /// on a resume, an empty turn for a background task the last process left
  /// running (`origin.kind: task-notification`, checked on 2.1.327).
  final bool cliStarted;

  /// The context at the turn's last model call: its input, cache read and
  /// cache write tokens. Read leniently, since it's only shown: null when
  /// `usage` isn't the shape below.
  final int? contextTokens;

  /// `modelUsage` as the CLI sent it, for [contextWindowOf].
  final Object? modelUsage;

  /// Each model's tokens since the process's last result: see [claudeTokens].
  final Map<String, GaiaTokenCount> tokens;

  /// The context window of [model], the session's (its `init`'s), in tokens.
  int? contextWindowOf(String? model) =>
      claudeContextWindow(modelUsage, model: model);
}

/// `rate_limit_event`: the account's usage windows, mid-turn. Not every turn
/// has one.
class ClaudeRateLimit extends ClaudeEvent {
  const ClaudeRateLimit(this.usage);

  final GaiaUsage usage;
}

/// `control_request`: the CLI asks its host, Gaia, mid-session (GAIA_HLD.md
/// §5.3): `mcp_message` carries a JSON-RPC message for Gaia's tools, and
/// `can_use_tool` asks whether a tool may run (§10.1). Answered with a
/// `control_response` on stdin carrying the same [requestId].
class ClaudeControlRequest extends ClaudeEvent {
  const ClaudeControlRequest({
    required this.requestId,
    required this.subtype,
    required this.request,
  });

  final String requestId;
  final String subtype;

  /// The whole `request`, [subtype] included.
  final Map<String, Object?> request;
}

/// `control_response`: the CLI's answer to a request of Gaia's, the
/// `initialize` that registers its tools. [error] when it failed.
class ClaudeControlResponse extends ClaudeEvent {
  const ClaudeControlResponse({
    required this.requestId,
    this.error,
    this.commands,
  });

  final String requestId;
  final String? error;

  /// The `/` commands an `initialize` response lists (GAIA_NATIVE_COMMANDS.md
  /// §3, observed on 2.1.319); null on any other response.
  final List<GaiaNativeCommand>? commands;
}

/// `system`/`status`: the session started compacting ([active]), or
/// finished, with a `compact_result` (observed on 2.1.319).
class ClaudeCompacting extends ClaudeEvent {
  const ClaudeCompacting({required this.active});

  final bool active;
}

/// `system`/`compact_boundary`: the session was compacted, from [preTokens]
/// to [postTokens] (observed on 2.1.319). Null when it doesn't say.
class ClaudeCompacted extends ClaudeEvent {
  const ClaudeCompacted({this.preTokens, this.postTokens});

  final int? preTokens;
  final int? postTokens;
}

/// `background_tasks_changed`: how many of the session's background tasks,
/// such as a `Monitor`'s watch, are running now (checked on 2.1.353). Each
/// event the CLI gets from one starts a turn of its own.
class ClaudeBackgroundTasks extends ClaudeEvent {
  const ClaudeBackgroundTasks(this.running);

  final int running;
}

/// Anything the adapter doesn't read: hooks, status, subagent output,
/// whole-message echoes of what streamed, tool results.
class ClaudeIgnored extends ClaudeEvent {
  const ClaudeIgnored();
}

class ClaudeParseException implements Exception {
  ClaudeParseException(this.reason, this.line);

  final String reason;
  final String line;

  @override
  String toString() => 'ClaudeParseException: $reason in: $line';
}

ClaudeEvent parseClaudeLine(String line) {
  final Object? decoded;
  try {
    decoded = jsonDecode(line);
  } on FormatException {
    throw ClaudeParseException('not JSON', line);
  }
  if (decoded is! Map<String, Object?>) {
    throw ClaudeParseException('not an object', line);
  }
  T field<T>(Map<String, Object?> map, String key) {
    final value = map[key];
    if (value is! T) throw ClaudeParseException('bad "$key"', line);
    return value;
  }

  switch (field<String>(decoded, 'type')) {
    case 'system':
      final subtype = field<String>(decoded, 'subtype');
      // Read leniently, since it's only shown.
      if (subtype == 'api_retry') {
        if (decoded case {
          'attempt': final int attempt,
          'max_retries': final int maxRetries,
        }) {
          return ClaudeRetry(
            attempt: attempt,
            maxRetries: maxRetries,
            status: switch (decoded['error_status']) {
              final int s => s,
              _ => null,
            },
            delay: switch (decoded['retry_delay_ms']) {
              final num ms => Duration(milliseconds: ms.round()),
              _ => null,
            },
          );
        }
        return const ClaudeIgnored();
      }
      if (subtype == 'status') {
        if (decoded['status'] == 'compacting') {
          return const ClaudeCompacting(active: true);
        }
        if (decoded.containsKey('compact_result')) {
          return const ClaudeCompacting(active: false);
        }
        return const ClaudeIgnored();
      }
      // Read leniently, since it's only shown.
      if (subtype == 'compact_boundary') {
        final metadata = decoded['compact_metadata'];
        int? tokens(String key) =>
            switch (metadata is Map ? metadata[key] : null) {
              final num n => n.toInt(),
              _ => null,
            };
        return ClaudeCompacted(
          preTokens: tokens('pre_tokens'),
          postTokens: tokens('post_tokens'),
        );
      }
      if (subtype == 'background_tasks_changed') {
        return ClaudeBackgroundTasks(
          switch (decoded['tasks']) {
            final List tasks => tasks.length,
            _ => 0,
          },
        );
      }
      if (subtype != 'init') return const ClaudeIgnored();
      return ClaudeInit(
        sessionId: field<String>(decoded, 'session_id'),
        model: field<String>(decoded, 'model'),
      );
    case 'stream_event':
      // A subagent's stream: its text isn't the reply.
      if (decoded['parent_tool_use_id'] != null) return const ClaudeIgnored();
      final event = field<Map<String, Object?>>(decoded, 'event');
      switch (field<String>(event, 'type')) {
        case 'message_start':
          return ClaudeMessageStart(
            contextTokens: switch (event['message']) {
              final Map message => claudeContextTokens(message['usage']),
              _ => null,
            },
          );
        case 'message_stop':
          if (decoded['abandoned_blocks'] case {
            'from_block_index': final int from,
          }) {
            return ClaudeAbandoned(from);
          }
          return const ClaudeIgnored();
        case 'content_block_start':
          final block = field<Map<String, Object?>>(event, 'content_block');
          final index = switch (event['index']) {
            final int i => i,
            _ => null,
          };
          return switch (field<String>(block, 'type')) {
            'text' => ClaudeTextStart(block: index),
            'tool_use' => ClaudeToolUse(
              field<String>(block, 'name'),
              id: block['id'] as String?,
              block: index,
            ),
            _ => const ClaudeIgnored(),
          };
        case 'content_block_delta':
          final delta = field<Map<String, Object?>>(event, 'delta');
          if (field<String>(delta, 'type') != 'text_delta') {
            return const ClaudeIgnored();
          }
          return ClaudeTextDelta(field<String>(delta, 'text'));
        default:
          return const ClaudeIgnored();
      }
    case 'assistant':
      // Read leniently, since its tool inputs are only shown. A subagent's
      // calls aren't the reply's: only its latest shows, live, on its chip.
      if (decoded['parent_tool_use_id'] case final String parent) {
        final calls = [
          if (decoded['message'] case {'content': final List content})
            for (final block in content)
              // Its report going back, not a step of its work (2.1.337).
              if (block case {
                'type': 'tool_use',
                'name': final String name,
              } when name != 'SubagentHandback')
                (name, block['input']),
        ];
        if (calls.lastOrNull case (final name, final input)) {
          return ClaudeSubagentStep(parent, name, input);
        }
        return const ClaudeIgnored();
      }
      if (decoded['parent_tool_use_id'] != null) return const ClaudeIgnored();
      final inputs = <String, ({String name, Object? input})>{
        if (decoded['message'] case {'content': final List content})
          for (final block in content)
            if (block case {
              'type': 'tool_use',
              'id': final String id,
              'name': final String name,
            })
              id: (name: name, input: block['input']),
      };
      return inputs.isEmpty ? const ClaudeIgnored() : ClaudeToolInputs(inputs);
    case 'user':
      // Read leniently, since it's only shown. A subagent's results aren't
      // the reply's.
      if (decoded['parent_tool_use_id'] != null) return const ClaudeIgnored();
      final errors = <String, String>{
        if (decoded['message'] case {'content': final List content})
          for (final block in content)
            if (block case {
              'type': 'tool_result',
              'tool_use_id': final String id,
              'is_error': true,
            })
              id: gaiaToolFailure(
                switch (block['content']) {
                  // Text blocks, as some results come.
                  final List parts => [
                    for (final part in parts)
                      if (part case {'text': final String text}) text,
                  ].join('\n'),
                  final String text => text,
                  _ => '',
                }.replaceAll(_toolUseErrorTag, ''),
              ),
      };
      final finished = {
        if (decoded['message'] case {'content': final List content})
          for (final block in content)
            if (block case {
              'type': 'tool_result',
              'tool_use_id': final String id,
            })
              id,
      };
      return finished.isEmpty
          ? const ClaudeIgnored()
          : ClaudeToolErrors(errors, finished: finished);
    case 'result':
      return ClaudeResult(
        sessionId: field<String>(decoded, 'session_id'),
        isError: field<bool>(decoded, 'is_error'),
        // Absent on some error subtypes; the error is then in `subtype`.
        text: decoded['result'] as String? ?? field<String>(decoded, 'subtype'),
        contextTokens: claudeContextTokens(decoded['usage']),
        modelUsage: decoded['modelUsage'],
        tokens: claudeTokens(decoded['model_usage_since_last_result']),
        promptIds: switch (decoded['user_message_uuids']) {
          final List ids when ids.isNotEmpty => [
            for (final id in ids)
              if (id is String) id,
          ],
          _ => null,
        },
        cliStarted: decoded['origin'] != null,
      );
    case 'rate_limit_event':
      final usage = claudeUsage(decoded['rate_limit_info']);
      return usage == null ? const ClaudeIgnored() : ClaudeRateLimit(usage);
    case 'control_request':
      final request = field<Map<String, Object?>>(decoded, 'request');
      return ClaudeControlRequest(
        requestId: field<String>(decoded, 'request_id'),
        subtype: field<String>(request, 'subtype'),
        request: request,
      );
    case 'control_response':
      // Read leniently, since it's only logged: an error may lack its id.
      final response = field<Map<String, Object?>>(decoded, 'response');
      return ClaudeControlResponse(
        requestId: response['request_id'] as String? ?? '',
        error: response['subtype'] == 'success'
            ? null
            : response['error'] as String? ?? 'failed',
        commands: switch (response['response']) {
          {'commands': final List commands} => [
            for (final command in commands)
              if (command case {'name': final String name})
                (
                  name: name,
                  description: command['description'] as String? ?? '',
                  argumentHint: command['argumentHint'] as String? ?? '',
                ),
          ],
          _ => null,
        },
      );
    default:
      return const ClaudeIgnored();
  }
}

/// `rate_limit_info.unifiedWindows`' five-hour and weekly windows (observed
/// on 2.1.310). Read leniently, since it's only shown: null when neither is
/// the shape below.
GaiaUsage? claudeUsage(Object? info) {
  if (info is! Map || info['unifiedWindows'] is! Map) return null;
  final windows = info['unifiedWindows'] as Map;
  final now = DateTime.now();
  GaiaUsageWindow? window(String key, GaiaUsageKind kind) {
    final window = windows[key];
    if (window is! Map) return null;
    if (window['utilization'] case final num used) {
      if (window['resetsAt'] case final num resetsAt) {
        return GaiaUsageWindow(
          kind: kind,
          used: used.toDouble(),
          resetsAt: DateTime.fromMillisecondsSinceEpoch(
            resetsAt.toInt() * 1000,
          ),
          observedAt: now,
        );
      }
    }
    return null;
  }

  final fiveHour = window('five_hour', GaiaUsageKind.session);
  final weekly = window('seven_day', GaiaUsageKind.weekly);
  if (fiveHour == null && weekly == null) return null;
  return GaiaUsage([?fiveHour, ?weekly]);
}

/// `usage.iterations`' last entry (one per model call in the turn; observed
/// on 2.1.310), or `usage` itself when there are none. Null when the list is
/// empty: no model call, as in a command the CLI ran itself, whose usage is
/// all zeros (2.1.319).
int? claudeContextTokens(Object? usage) {
  if (usage is! Map) return null;
  final last = switch (usage['iterations']) {
    [..., final Map last] => last,
    [] => null,
    _ => usage,
  };
  if (last == null) return null;
  int count(String key) => (last[key] as num?)?.toInt() ?? 0;
  if (last['input_tokens'] is! num) return null;
  return count('input_tokens') +
      count('cache_read_input_tokens') +
      count('cache_creation_input_tokens');
}

/// A turn's context at its end: its result's, or, for one that made no model
/// call (a `/compact` the CLI ran itself), what its compaction left.
int? claudeTurnContext(ClaudeResult result, ClaudeCompacted? compacted) =>
    result.contextTokens ?? compacted?.postTokens;

/// `model_usage_since_last_result` (observed on 2.1.310): each model's tokens
/// since the process's last result, where `modelUsage` sums the whole
/// process, which runs several turns. Empty when it's missing.
Map<String, GaiaTokenCount> claudeTokens(Object? usage) {
  if (usage is! Map) return const {};
  return {
    for (final MapEntry(:key, :value) in usage.entries)
      if (value is Map)
        '$key': GaiaTokenCount(
          input: (value['inputTokens'] as num?)?.toInt() ?? 0,
          output: (value['outputTokens'] as num?)?.toInt() ?? 0,
          cacheRead: (value['cacheReadInputTokens'] as num?)?.toInt() ?? 0,
          cacheWrite: (value['cacheCreationInputTokens'] as num?)?.toInt() ?? 0,
        ),
  };
}

/// `modelUsage.<model>.contextWindow` (observed on 2.1.310) of [model], the
/// session's own rather than a side call's such as a subagent's. When it
/// isn't listed under that name, the model that read the most input.
int? claudeContextWindow(Object? modelUsage, {String? model}) {
  if (modelUsage is! Map) return null;
  int input(Map usage) => [
    'inputTokens',
    'cacheReadInputTokens',
    'cacheCreationInputTokens',
  ].fold(0, (sum, key) => sum + ((usage[key] as num?)?.toInt() ?? 0));
  final main = switch (modelUsage[model]) {
    final Map own => own,
    _ => modelUsage.values.whereType<Map>().fold<Map?>(
      null,
      (best, usage) =>
          best == null || input(usage) > input(best) ? usage : best,
    ),
  };
  return (main?['contextWindow'] as num?)?.toInt();
}

const _gaiaToolPrefix = 'mcp__${kGaiaMcpServer}__';

/// The tags the CLI wraps its own tool errors in, left out of a failure.
final _toolUseErrorTag = RegExp('</?tool_use_error>');

/// The input field that says what a call of each of Claude Code's own tools
/// did; any other tool shows its whole input.
const _detailKeys = {
  'Bash': ['command'],
  'PowerShell': ['command'],
  'WebSearch': ['query'],
  'WebFetch': ['url'],
  'Read': ['file_path'],
  'Write': ['file_path'],
  'Edit': ['file_path'],
  'MultiEdit': ['file_path'],
  'NotebookEdit': ['notebook_path'],
  'Grep': ['pattern'],
  'Glob': ['pattern'],
  'Task': ['description'],
  'Agent': ['description'],
  'Skill': ['skill'],
};

/// What Gaia reads of [event]; null for the session's own bookkeeping.
GaiaAgentEvent? gaiaEventOf(ClaudeEvent event) => switch (event) {
  ClaudeInit(:final sessionId) => GaiaSessionStarted(sessionId),
  ClaudeMessageStart() => const GaiaMessageStart(),
  ClaudeAbandoned(:final from) => GaiaBlocksAbandoned(from),
  ClaudeRetry(:final attempt, :final maxRetries, :final status, :final delay) =>
    GaiaRetrying(
      attempt: attempt,
      maxRetries: maxRetries,
      status: status,
      delay: delay,
    ),
  ClaudeCompacting(:final active) => GaiaCompacting(active: active),
  ClaudeCompacted(:final preTokens, :final postTokens) => GaiaCompacted(
    preTokens: preTokens,
    postTokens: postTokens,
  ),
  ClaudeTextStart(:final block) => GaiaTextStart(block: block),
  ClaudeTextDelta(:final text) => GaiaTextDelta(text),
  // Gaia's own tools by their own names: `ask_user`, not
  // `mcp__gaia__ask_user`.
  ClaudeToolUse(:final name, :final id, :final block) => GaiaToolUse(
    name.startsWith(_gaiaToolPrefix)
        ? name.substring(_gaiaToolPrefix.length)
        : name,
    id: id,
    block: block,
  ),
  ClaudeToolInputs(:final inputs) => GaiaToolDetails(
    {
      for (final MapEntry(key: id, value: (:name, :input)) in inputs.entries)
        id: ?gaiaToolDetail(input, _detailKeys[name] ?? const []),
    },
    actions: {
      for (final MapEntry(key: id, value: (:name, :input)) in inputs.entries)
        if (name.startsWith(_gaiaToolPrefix) &&
            input is Map &&
            isGaiaOsControl(
              name.substring(_gaiaToolPrefix.length),
              input.cast<String, Object?>(),
            ))
          id,
    },
  ),
  ClaudeToolErrors(:final errors, :final finished) => GaiaToolFailures(
    errors,
    finished: finished,
  ),
  ClaudeSubagentStep(:final parent, :final name, :final input) =>
    GaiaSubagentStep(
      parent,
      name.startsWith(_gaiaToolPrefix)
          ? name.substring(_gaiaToolPrefix.length)
          : name,
      detail: gaiaToolDetail(input, _detailKeys[name] ?? const []),
    ),
  ClaudeRateLimit(:final usage) => GaiaUsageUpdate(usage),
  ClaudeResult() ||
  ClaudeBackgroundTasks() ||
  ClaudeControlRequest() ||
  ClaudeControlResponse() ||
  ClaudeIgnored() => null,
};

/// Reads `claude --version` output ("2.1.310 (Claude Code)").
(int, int, int)? parseClaudeVersion(String output) {
  final match = RegExp(r'(\d+)\.(\d+)\.(\d+)').firstMatch(output);
  if (match == null) return null;
  return (
    int.parse(match.group(1)!),
    int.parse(match.group(2)!),
    int.parse(match.group(3)!),
  );
}

bool isTestedClaudeVersion((int, int, int) version) {
  int compare((int, int, int) a, (int, int, int) b) =>
      a.$1 != b.$1 ? a.$1 - b.$1 : (a.$2 != b.$2 ? a.$2 - b.$2 : a.$3 - b.$3);
  final (low, high) = kClaudeCodeTestedVersions;
  return compare(version, low) >= 0 && compare(version, high) < 0;
}
