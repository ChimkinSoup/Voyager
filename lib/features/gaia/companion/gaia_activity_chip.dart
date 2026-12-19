import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:voyager/core/theme/app_fonts.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/features/gaia/adapters/gaia_agent_runner.dart';
import 'package:voyager/features/gaia/companion/gaia_button.dart';
import 'package:voyager/features/gaia/companion/gaia_markdown.dart';
import 'package:voyager/features/gaia/companion/gaia_orb_materials.dart';
import 'package:voyager/features/gaia/companion/gaia_steady_list.dart';
import 'package:voyager/features/gaia/companion/gaia_style.dart';
import 'package:voyager/features/gaia/tools/gaia_mcp.dart';

/// The tools a reply used between its text blocks, in muted ink behind an
/// icon in the orb's gold, so it doesn't read as part of what Gaia said nor
/// outshine it. Where [part] knows what its calls
/// were called with or why they failed, clicking it shows each call's
/// command, query or path beneath, with a failed one's reason in red, and
/// clicking again hides them. Failed calls are counted beside the label.
/// Open, the calls sit in a framed panel in neutral colours with their
/// inputs as code, so they don't read as Gaia's reply or as the chip.
///
/// A call whose result this device kept ([hasResult]) shows what the tool
/// answered beneath it, as [result] reads it.
///
/// While [subagents] are running from its `Agent` calls, each has a line
/// under the label: what it was asked to do, then its latest tool call.
class GaiaActivityChip extends StatefulWidget {
  const GaiaActivityChip({
    super.key,
    required this.label,
    required this.part,
    this.subagents = const [],
    this.hasResult,
    this.result,
    this.openId,
  });

  final String label;
  final GaiaActivityPart part;

  /// What it's kept open as, so it's still open when built afresh (see
  /// [gaiaReadOpen]); null: always built closed.
  final String? openId;
  final List<GaiaSubagentStatus> subagents;
  final bool Function(String callId)? hasResult;
  final Future<GaiaToolResult?> Function(String callId)? result;

  @override
  State<GaiaActivityChip> createState() => _GaiaActivityChipState();
}

class _GaiaActivityChipState extends State<GaiaActivityChip> {
  late var _open = gaiaReadOpen(context, widget.openId);

  /// Each kept result read so far, by its call's id.
  final _results = <String, Future<GaiaToolResult?>>{};

  /// Call [index]'s id when its result is kept here.
  String? _kept(int index) {
    final id = widget.part.idAt(index);
    return id != null && (widget.hasResult?.call(id) ?? false) ? id : null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final gold = gaiaAstralGoldFor(theme.brightness);
    final muted = theme.colorScheme.onSurfaceVariant;
    final style = theme.textTheme.labelSmall?.copyWith(color: muted);
    final part = widget.part;
    final failed = part.failures.where((failure) => failure != null).length;
    final expandable =
        failed > 0 ||
        part.details.any((detail) => detail != null) ||
        List.generate(part.tools.length, _kept).any((id) => id != null);
    final error = theme.colorScheme.error;
    final failedStyle = theme.textTheme.labelSmall?.copyWith(color: error);
    final row = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.build_outlined, size: 12, color: gold),
        const SizedBox(width: 6),
        Flexible(child: Text(widget.label, style: style)),
        if (failed > 0) ...[
          const SizedBox(width: 6),
          Icon(Icons.close, size: 12, color: error),
          const SizedBox(width: 2),
          Text('$failed failed', style: failedStyle),
        ],
        if (expandable)
          Icon(
            _open ? Icons.expand_less : Icons.expand_more,
            size: 14,
            color: muted,
          ),
      ],
    );
    final live = [
      for (final subagent in widget.subagents)
        _SubagentLine(subagent: subagent, style: style),
    ];
    if (!expandable) {
      if (live.isEmpty) return row;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [row, ...live],
      );
    }
    final scheme = theme.colorScheme;
    final nameStyle = theme.textTheme.labelSmall?.copyWith(
      color: muted,
      fontWeight: FontWeight.w600,
    );
    final codeStyle = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurface.withValues(alpha: 0.85),
      fontFamily: AppFonts.monoFamily,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              GaiaHoldInPlace(context).dispatch(context);
              setState(() => _open = !_open);
              gaiaWriteOpen(context, widget.openId, _open);
            },
            child: Semantics(button: true, expanded: _open, child: row),
          ),
        ),
        ...live,
        // A framed panel in neutral colours, not the reply's prose: the
        // calls as a log, each with its kind's icon and its input as code.
        // Opens down from the chip, the chat holding it in place.
        GaiaExpand(
          open: _open,
          hold: true,
          child: Container(
            width: double.infinity,
            margin: const EdgeInsets.only(top: 6),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: scheme.onSurface.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(GaiaRadius.row),
              border: Border.all(
                color: scheme.onSurface.withValues(alpha: 0.12),
              ),
            ),
            // One selection across the calls, not one per input or result.
            child: GaiaSelectableLines(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (i, tool) in part.tools.indexed) ...[
                    if (i > 0)
                      Divider(
                        height: 13,
                        thickness: 1,
                        color: scheme.onSurface.withValues(alpha: 0.08),
                      ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(_iconOf(tool), size: 13, color: muted),
                        const SizedBox(width: 6),
                        Text(tool, style: nameStyle),
                        if (part.failureAt(i) case final failure?) ...[
                          const SizedBox(width: 8),
                          Icon(Icons.close, size: 12, color: error),
                          const SizedBox(width: 2),
                          Flexible(child: Text(failure, style: failedStyle)),
                        ],
                      ],
                    ),
                    if (part.detailAt(i) case final detail?)
                      Padding(
                        padding: const EdgeInsets.only(left: 19, top: 3),
                        child: Text(detail, style: codeStyle),
                      ),
                    if (_kept(i) case final id?)
                      Padding(
                        padding: const EdgeInsets.only(left: 19, top: 3),
                        child: _KeptResult(
                          result: _results[id] ??= widget.result!(id),
                          style: codeStyle,
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The memories recall gave the agent with the message a reply answers
/// (GAIA_MEMORY_TOPICS_HLD.md §4.5), styled like [GaiaActivityChip]: "Recalled
/// 3 memories", which opens to list each with its topic path. Clicking one
/// calls [onOpen] with its id, where it can be shown; null where it can't.
class GaiaRecallChip extends StatefulWidget {
  const GaiaRecallChip({
    super.key,
    required this.part,
    this.onOpen,
    this.openId,
  });

  final GaiaRecallPart part;
  final ValueChanged<String>? onOpen;

  /// What it's kept open as, so it's still open when built afresh (see
  /// [gaiaReadOpen]); null: always built closed.
  final String? openId;

  @override
  State<GaiaRecallChip> createState() => _GaiaRecallChipState();
}

class _GaiaRecallChipState extends State<GaiaRecallChip> {
  late var _open = gaiaReadOpen(context, widget.openId);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = scheme.onSurfaceVariant;
    final style = theme.textTheme.labelSmall?.copyWith(color: muted);
    final memories = widget.part.memories;
    final row = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.psychology_outlined,
          size: 12,
          color: gaiaAstralGoldFor(theme.brightness),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            'Recalled ${memories.length} '
            'memor${memories.length == 1 ? 'y' : 'ies'}',
            style: style,
          ),
        ),
        Icon(
          _open ? Icons.expand_less : Icons.expand_more,
          size: 14,
          color: muted,
        ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              GaiaHoldInPlace(context).dispatch(context);
              setState(() => _open = !_open);
              gaiaWriteOpen(context, widget.openId, _open);
            },
            child: Semantics(button: true, expanded: _open, child: row),
          ),
        ),
        // Opens down from the chip, the chat holding it in place.
        GaiaExpand(
          open: _open,
          hold: true,
          child: Container(
            width: double.infinity,
            margin: const EdgeInsets.only(top: 6),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: scheme.onSurface.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(GaiaRadius.row),
              border: Border.all(
                color: scheme.onSurface.withValues(alpha: 0.12),
              ),
            ),
            // The note is only an icon in the corner, shown on hover, so it
            // reads as neither a memory nor the reply.
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final (i, memory) in memories.indexed) ...[
                        if (i > 0)
                          Divider(
                            height: 13,
                            thickness: 1,
                            color: scheme.onSurface.withValues(alpha: 0.08),
                          ),
                        MouseRegion(
                          cursor: widget.onOpen == null
                              ? MouseCursor.defer
                              : SystemMouseCursors.click,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: widget.onOpen == null
                                ? null
                                : () => widget.onOpen!(memory.id),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  memory.topic ?? 'Unsorted',
                                  style: style?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  memory.text,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: scheme.onSurface.withValues(
                                      alpha: 0.85,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Positioned(
                  top: -2,
                  right: -4,
                  // Given isn't used: Gaia can't tell what the reply relied on.
                  child: Tooltip(
                    message:
                        'Given to the agent with this message. It may not have '
                        'used them.',
                    child: Icon(
                      Icons.info_outline,
                      size: 12,
                      color: muted.withValues(alpha: 0.75),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// A running subagent under its chip's label, indented past the chip's
/// icon: "Find the release notes  ·  WebFetch https://…" on one line, its
/// tool's icon first, or "starting…" before its first call.
class _SubagentLine extends StatelessWidget {
  const _SubagentLine({required this.subagent, required this.style});

  final GaiaSubagentStatus subagent;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final (:task, :tool, :detail) = subagent;
    return Padding(
      padding: const EdgeInsets.only(left: 18, top: 3),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(_iconOf(tool ?? 'Agent'), size: 12, color: style?.color),
          const SizedBox(width: 6),
          Flexible(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: task ?? 'Subagent',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const TextSpan(text: '  ·  '),
                  TextSpan(
                    text: tool == null
                        ? 'starting…'
                        : [
                            tool,
                            ?detail?.replaceAll(RegExp(r'\s+'), ' '),
                          ].join(' '),
                  ),
                ],
              ),
              style: style,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

/// "Used Bash ×3, Edit".
String gaiaActivityLabel(List<String> tools) {
  final counts = <String, int>{};
  for (final tool in tools) {
    counts[tool] = (counts[tool] ?? 0) + 1;
  }
  return 'Used ${[for (final MapEntry(:key, :value) in counts.entries) value > 1 ? '$key ×$value' : key].join(', ')}';
}

/// [part] without its `os_*` actions, for a reply whose activity card already
/// lists them (GAIA_AUTONOMY_HLD.md §7): the reads stay, with what they kept.
/// A read is told by its kept id, as an `os_clipboard` read is named like a
/// write. Null when nothing is left.
GaiaActivityPart? gaiaWithoutControls(GaiaActivityPart part) {
  final kept = [
    for (var i = 0; i < part.tools.length; i++)
      if (!isGaiaOsControl(part.tools[i]) || part.idAt(i) != null) i,
  ];
  if (kept.isEmpty) return null;
  if (kept.length == part.tools.length) return part;
  return GaiaActivityPart(
    [for (final i in kept) part.tools[i]],
    details: [for (final i in kept) part.detailAt(i)],
    failures: [for (final i in kept) part.failureAt(i)],
    ids: [for (final i in kept) part.idAt(i)],
  );
}

/// A kept result as its tool answered it: the image first, as the agent was
/// shown it, then the text, which can run to a whole window's controls, in a
/// box of its own that scrolls.
class _KeptResult extends StatefulWidget {
  const _KeptResult({required this.result, required this.style});

  final Future<GaiaToolResult?> result;
  final TextStyle? style;

  @override
  State<_KeptResult> createState() => _KeptResultState();
}

class _KeptResultState extends State<_KeptResult> {
  /// How much of the text shows until Show all: a whole window's controls can
  /// run to tens of thousands of characters, slow to lay out and to read.
  static const _preview = 4000;

  var _all = false;

  /// Read and decoded once, not at each build.
  late final Future<({String text, Uint8List? image})?> _read = widget.result
      .then(
        (result) => result == null
            ? null
            : (
                text: result.text,
                image: result.image == null
                    ? null
                    : base64Decode(result.image!),
              ),
      );

  /// Whether the image has shown, so it's held in place as it grows once.
  var _imageShown = false;

  @override
  void initState() {
    super.initState();
    // The result fills in a frame after it opened: keep it held as it grows.
    _read.then((_) {
      if (mounted) GaiaHoldInPlace(context).dispatch(context);
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FutureBuilder(
      future: _read,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const SizedBox(height: 16);
        }
        final read = snapshot.data;
        if (read == null) {
          return Text("This device doesn't have it.", style: widget.style);
        }
        final long = read.text.length > _preview;
        final text = long && !_all
            ? '${read.text.substring(0, _preview)}…'
            : read.text;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (read.image case final image?)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 320),
                  child: Image.memory(
                    image,
                    fit: BoxFit.contain,
                    // Decoded a frame or more later: held as it takes its size.
                    frameBuilder: (context, child, frame, synchronous) {
                      if (frame != null && !synchronous && !_imageShown) {
                        _imageShown = true;
                        GaiaHoldInPlace(context).dispatch(context);
                      }
                      return child;
                    },
                  ),
                ),
              ),
            Container(
              constraints: const BoxConstraints(maxHeight: 240),
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: scheme.onSurface.withValues(alpha: 0.04),
                borderRadius: BorderRadius.circular(GaiaRadius.chip),
              ),
              child: SingleChildScrollView(
                child: Text(text, style: widget.style),
              ),
            ),
            if (long)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                // Its label isn't part of what's selected and copied.
                child: SelectionContainer.disabled(
                  child: GaiaButton(
                    size: 28,
                    padding: 12,
                    label: _all
                        ? 'Show less'
                        : 'Show all (${_count(read.text.length)} characters)',
                    onPressed: () {
                      GaiaHoldInPlace(context).dispatch(context);
                      setState(() => _all = !_all);
                    },
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// A count with thousands separated: 60,412.
final _count = NumberFormat.decimalPattern().format;

/// The icon for a call of [tool], by its kind.
IconData _iconOf(String tool) => switch (tool) {
  'Bash' || 'Shell' || 'PowerShell' => Icons.terminal,
  'WebSearch' => Icons.travel_explore,
  'Grep' || 'Glob' => Icons.search,
  'WebFetch' => Icons.link,
  'Read' || 'ViewImage' => Icons.description_outlined,
  'Write' || 'Edit' || 'MultiEdit' || 'NotebookEdit' => Icons.edit_outlined,
  'Task' || 'Agent' => Icons.account_tree_outlined,
  _ => Icons.extension_outlined,
};
