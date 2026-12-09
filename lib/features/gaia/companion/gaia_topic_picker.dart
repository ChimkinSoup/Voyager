import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:voyager/core/vim/vim_text_scope.dart';
import 'package:voyager/features/gaia/companion/gaia_style.dart';
import 'package:voyager/features/gaia/companion/gaia_text_field.dart';
import 'package:voyager/features/gaia/host/gaia_memories.dart';

/// What [showGaiaTopicPicker] gives back: a topic by [topicId], a new topic
/// named [newName] (under [parentId] when the name was typed as a path), or
/// with neither, the top level.
typedef GaiaTopicPick = ({String? topicId, String? newName, String? parentId});

/// The one picker for every "which topic" question (GAIA_SETTINGS_HLD.md
/// §5.4): a search box over [topics] by path ("CS246 › Assignments"), Enter
/// taking the first match. With [topLevel], "Top level" is offered first;
/// with [newUnder], a name that matches no topic offers "New topic: …",
/// under that path ('' for the root), or typed as a path ("CS246 >
/// Midterms", `>` or `›`, spaced or not) whose parent is a topic, under
/// that parent. The topics in [ticked] are marked ✓,
/// for a picker that takes one out as well as adding one. Tab, while typing,
/// fills in the first topic's path and ` › `, for a subtopic's name to
/// follow. Null when it's
/// closed: Esc, once Vim has no use for it (from Insert, it goes to Normal
/// first).
Future<GaiaTopicPick?> showGaiaTopicPicker(
  BuildContext context, {
  required String title,
  required List<({String id, String path})> topics,
  bool topLevel = false,
  String? newUnder,
  Set<String>? ticked,
}) => showDialog<GaiaTopicPick>(
  context: context,
  builder: (_) => _TopicPicker(
    title: title,
    topics: topics,
    topLevel: topLevel,
    newUnder: newUnder,
    ticked: ticked,
  ),
);

class _TopicPicker extends StatefulWidget {
  const _TopicPicker({
    required this.title,
    required this.topics,
    required this.topLevel,
    required this.newUnder,
    required this.ticked,
  });

  final String title;
  final List<({String id, String path})> topics;
  final bool topLevel;
  final String? newUnder;
  final Set<String>? ticked;

  @override
  State<_TopicPicker> createState() => _TopicPickerState();
}

/// One row of the picker: what it says and what picking it gives.
typedef _Choice = ({String label, GaiaTopicPick pick});

class _TopicPickerState extends State<_TopicPicker> {
  final _query = TextEditingController();
  late final _focus = FocusNode(
    debugLabel: 'gaia topic picker',
    onKeyEvent: (node, event) {
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.escape &&
          VimTextScope.escapeIsSpare(node.context)) {
        Navigator.of(context).pop();
        return KeyEventResult.handled;
      }
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.tab &&
          !HardwareKeyboard.instance.isShiftPressed &&
          VimTextScope.isTyping(node.context)) {
        return _complete() ? KeyEventResult.handled : KeyEventResult.ignored;
      }
      if (event is! KeyDownEvent ||
          (event.logicalKey != LogicalKeyboardKey.enter &&
              event.logicalKey != LogicalKeyboardKey.numpadEnter)) {
        return KeyEventResult.ignored;
      }
      final first = _choices().firstOrNull;
      if (first != null) Navigator.of(context).pop(first.pick);
      return KeyEventResult.handled;
    },
  );

  @override
  void initState() {
    super.initState();
    _query.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _query.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Tab: the query is the first topic's path and ` › `, for a subtopic's
  /// name to follow, as Enter would pick it. False with no topic first (a
  /// new one, Top level, or none), so Tab moves the focus as usual.
  bool _complete() {
    final first = _choices().firstOrNull;
    if (first?.pick.topicId == null) return false;
    final text = '${first!.label} › ';
    _query.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    return true;
  }

  List<_Choice> _choices() {
    final query = _query.text.trim();
    // "CS246>Midterms" reads as the path "CS246 › Midterms".
    final parts = gaiaTopicPathParts(query);
    final lower = parts.join(' › ').toLowerCase();
    // As typed too, for a name made before `>` was refused ("A -> B").
    final raw = query.toLowerCase();
    final found = [
      for (final topic in widget.topics)
        if (topic.path.toLowerCase().contains(lower) ||
            topic.path.toLowerCase().contains(raw))
          topic,
    ];
    final exact = widget.topics.any(
      (topic) =>
          topic.path.toLowerCase() == lower ||
          topic.path.toLowerCase() == raw ||
          topic.path.split(' › ').last.toLowerCase() == raw ||
          (parts.length == 1 &&
              topic.path.split(' › ').last.toLowerCase() == lower),
    );
    final under = widget.newUnder;
    // Typed as a path, it's made under the topic the rest of it names, so
    // with none of that name there's nothing to make.
    final parent = parts.length < 2
        ? null
        : widget.topics
              .where(
                (topic) =>
                    topic.path.toLowerCase() ==
                    parts
                        .sublist(0, parts.length - 1)
                        .join(' › ')
                        .toLowerCase(),
              )
              .firstOrNull;
    return [
      if (widget.topLevel && (query.isEmpty || 'top level'.contains(lower)))
        (
          label: 'Top level',
          pick: (topicId: null, newName: null, parentId: null),
        ),
      for (final topic in found)
        (
          label: topic.path,
          pick: (topicId: topic.id, newName: null, parentId: null),
        ),
      if (under != null && parts.length == 1 && !exact)
        (
          label:
              'New topic: ${under.isEmpty ? parts.single : '$under › ${parts.single}'}',
          pick: (topicId: null, newName: parts.single, parentId: null),
        ),
      if (under != null && parent != null && !exact)
        (
          label: 'New topic: ${parent.path} › ${parts.last}',
          pick: (topicId: null, newName: parts.last, parentId: parent.id),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final choices = _choices();
    return Center(
      child: Container(
        width: 400,
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        decoration: gaiaFloating(
          Theme.of(context).colorScheme,
          radius: GaiaRadius.panel,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                child: Text(
                  widget.title,
                  style: GaiaType.row.copyWith(color: GaiaInk.bright),
                ),
              ),
              GaiaTextField(
                controller: _query,
                focusNode: _focus,
                autofocus: true,
                hintText: widget.newUnder == null
                    ? 'Find a topic'
                    : 'Find a topic, or name a new one',
              ),
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 320),
                child: choices.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(10),
                        child: Text(
                          'No topic matches.',
                          style: GaiaType.row.copyWith(color: GaiaInk.muted),
                        ),
                      )
                    : ListView(
                        shrinkWrap: true,
                        children: [
                          for (final (i, choice) in choices.indexed)
                            _PickerRow(
                              label: choice.label,
                              first: i == 0,
                              ticked: switch (widget.ticked) {
                                final ticked? => ticked.contains(
                                  choice.pick.topicId,
                                ),
                                null => null,
                              },
                              onTap: () =>
                                  Navigator.of(context).pop(choice.pick),
                            ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A choice in the picker: lit under the cursor, and the first, which Enter
/// takes, filled as a selection is and marked ↵.
class _PickerRow extends StatefulWidget {
  const _PickerRow({
    required this.label,
    required this.first,
    required this.ticked,
    required this.onTap,
  });

  final String label;
  final bool first;

  /// A ✓ before the label when true, its room kept when false; neither
  /// when null.
  final bool? ticked;
  final VoidCallback onTap;

  @override
  State<_PickerRow> createState() => _PickerRowState();
}

class _PickerRowState extends State<_PickerRow> {
  var _hovered = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.click,
    onEnter: (_) => setState(() => _hovered = true),
    onExit: (_) => setState(() => _hovered = false),
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 2),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: widget.first
              ? GaiaInk.selected
              : _hovered
              ? GaiaInk.hover
              : GaiaInk.hover.withValues(alpha: 0),
          borderRadius: BorderRadius.circular(GaiaRadius.row),
        ),
        child: Row(
          children: [
            if (widget.ticked case final ticked?)
              SizedBox(
                width: 18,
                child: Text(
                  ticked ? '✓' : '',
                  style: GaiaType.row.copyWith(color: GaiaInk.bright),
                ),
              ),
            Expanded(
              child: Text(
                widget.label,
                overflow: TextOverflow.ellipsis,
                style: GaiaType.row.copyWith(
                  color: _hovered || widget.first
                      ? GaiaInk.bright
                      : GaiaInk.dim,
                ),
              ),
            ),
            if (widget.first) ...[
              const SizedBox(width: 8),
              Text('↵', style: GaiaType.label.copyWith(color: GaiaInk.muted)),
            ],
          ],
        ),
      ),
    ),
  );
}
