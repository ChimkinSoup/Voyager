import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_highlight/themes/atom-one-dark.dart';
import 'package:flutter_highlight/themes/atom-one-light.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:highlight/highlight.dart' as hl;
import 'package:markdown/markdown.dart' as md;
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';
import 'package:voyager/core/theme/app_fonts.dart';
import 'package:voyager/features/gaia/companion/gaia_button.dart';
import 'package:voyager/features/gaia/companion/gaia_copy.dart';
import 'package:voyager/features/gaia/companion/gaia_notch.dart';
import 'package:voyager/features/gaia/companion/gaia_style.dart';

/// The accent's alpha behind inline code and inline math, alike.
const _inlineTint = 0.1;

/// A message's text rendered as Markdown (§9.5): the one renderer for the
/// companion, the Gaia page and the phone. Selectable across its blocks,
/// with a copy button on each code block, its URLs and paths clickable and
/// its LaTeX typeset.
///
/// Cut into top-level blocks, each built once for its text, so a streaming
/// reply rebuilds only its last.
///
/// Its task-list checkboxes are circles, shown the other way from how
/// they're written for each task index in [checks] (counted through the
/// text); tapping one calls [onCheck] with its index.
class GaiaMarkdown extends StatefulWidget {
  const GaiaMarkdown({
    super.key,
    required this.text,
    this.contextMenuBuilder,
    this.checks = const {},
    this.onCheck,
  });

  final String text;
  final Set<int> checks;

  /// Null where the checkboxes can't be ticked.
  final ValueChanged<int>? onCheck;

  /// The selection's right-click menu, given what was right-clicked; Gaia's
  /// (the platform's on a phone), with its [GaiaMarkdownTarget.actions],
  /// when null.
  final Widget Function(
    BuildContext,
    SelectableRegionState,
    GaiaMarkdownTarget,
  )?
  contextMenuBuilder;

  /// What's selected in the one [context] is in; null for none.
  static String? selectedAt(BuildContext context) => context
      .findAncestorStateOfType<_GaiaMarkdownState>()
      ?._selection
      .getSelectedContent()
      ?.plainText;

  @override
  State<GaiaMarkdown> createState() => _GaiaMarkdownState();
}

class _GaiaMarkdownState extends State<GaiaMarkdown> {
  /// The last build's blocks, by their text: the same widget again is one
  /// Flutter doesn't rebuild.
  var _built = <String, _Block>{};

  /// How many tasks each block has, by its text.
  var _tasks = <String, int>{};
  final _selection = _LineSelection();

  /// What the last press right-clicked.
  var _target = const GaiaMarkdownTarget();

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

  void _findTarget(PointerDownEvent event) {
    _target = const GaiaMarkdownTarget();
    if (event.buttons != kSecondaryButton) return;
    final hit = BoxHitTestResult();
    (context.findRenderObject()! as RenderBox).hitTest(
      hit,
      position: event.localPosition,
    );
    Uri? link;
    String? table;
    String? code;
    String? latex;
    int? headingLine;
    String? section;
    // From the innermost out.
    for (final entry in hit.path) {
      switch (entry.target) {
        case TextSpan(recognizer: _LinkTap(:final target)):
          link = target;
        case _RenderMathSelectable(:final equation?):
          latex = equation.textContent.trim();
        case RenderMetaData(metaData: final md.Element node):
          switch (node.tag) {
            case 'table':
              table = _tableText(node);
            case 'pre':
              code = _codeText(node);
            default:
              headingLine = _headingLine(node);
          }
        case RenderMetaData(metaData: final int block) when headingLine != null:
          section = _section(widget.text, block, headingLine);
      }
    }
    _target = GaiaMarkdownTarget(
      link: link,
      section: section,
      table: table,
      code: code,
      latex: latex,
    );
  }

  /// Copies what's selected, as Markdown too.
  void _copySelection() {
    final plain = _selection.getSelectedContent()?.plainText;
    if (plain == null) return;
    unawaited(gaiaCopyText(plain, markdown: _selection.markdown()));
  }

  /// The same function every build, so a streaming reply doesn't rebuild its
  /// open menu.
  Widget _contextMenu(BuildContext context, SelectableRegionState state) {
    final target = _target._withSelected(
      _selection.getSelectedContent()?.plainText,
    );
    if (widget.contextMenuBuilder case final builder?) {
      return builder(context, state, target);
    }
    return _selectionMenu(context, state, target.actions);
  }

  @override
  Widget build(BuildContext context) {
    final built = <String, _Block>{};
    final tasks = <String, int>{};
    final sources = gaiaMarkdownBlocks(widget.text);
    var firstTask = 0;
    final blocks = <Widget>[];
    for (final (i, source) in sources.indexed) {
      // Only a later block needs the count: the last, as it streams, isn't
      // parsed twice.
      final count = i < sources.length - 1
          ? tasks[source] ??=
                _tasks[source] ?? _taskCount(_BlockState._parse(source))
          : null;
      final old = built[source] ?? _built[source];
      final block =
          old != null &&
              old.firstTask == firstTask &&
              old.tickable == (widget.onCheck != null) &&
              _sameChecks(old, widget.checks, count)
          ? old
          : _Block(
              source: source,
              firstTask: firstTask,
              checks: widget.checks,
              onCheck: widget.onCheck,
            );
      built[source] ??= block;
      // Its place, for a right-click: the same block can be in two.
      blocks.add(MetaData(metaData: i, child: block));
      if (count != null) firstTask += count;
    }
    _built = built;
    _tasks = tasks;
    return Listener(
      // The menu opens from the blank space beside a text too.
      behavior: HitTestBehavior.translucent,
      onPointerDown: _findTarget,
      // In place of the area's own copy, for Ctrl+C and the menu's.
      child: Actions(
        actions: {
          CopySelectionTextIntent: CallbackAction<CopySelectionTextIntent>(
            onInvoke: (_) {
              _copySelection();
              return null;
            },
          ),
        },
        child: SelectionArea(
          contextMenuBuilder: _contextMenu,
          child: SelectionContainer(
            delegate: _selection,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: _spaced(blocks, _blockGap),
            ),
          ),
        ),
      ),
    );
  }
}

/// What in a [GaiaMarkdown] was right-clicked; null for each it wasn't.
class GaiaMarkdownTarget {
  const GaiaMarkdownTarget({
    this.link,
    this.section,
    this.table,
    this.code,
    this.latex,
    this.selected,
  });

  final Uri? link;

  /// From the heading to the next of its level or above, as written.
  final String? section;

  /// Tab-separated, as a spreadsheet pastes into cells.
  final String? table;

  /// The code block's.
  final String? code;

  /// The equation's, without its dollar signs.
  final String? latex;

  /// The text selected when the menu opened.
  final String? selected;

  GaiaMarkdownTarget _withSelected(String? selected) => GaiaMarkdownTarget(
    link: link,
    section: section,
    table: table,
    code: code,
    latex: latex,
    selected: selected == null || selected.trim().isEmpty ? null : selected,
  );

  /// This in a message of [text]: without a section that's all of it, which
  /// the message's own actions are for.
  GaiaMarkdownTarget inMessage(String text) =>
      section != null && section == text.trim()
      ? GaiaMarkdownTarget(
          link: link,
          table: table,
          code: code,
          latex: latex,
          selected: selected,
        )
      : this;

  /// What its menu offers for it.
  List<({String label, IconData icon, VoidCallback onPressed})> get actions => [
    if (link case final link? when link.scheme == 'file') ...[
      (
        label: 'Copy path',
        icon: Icons.link,
        onPressed: () => _copy(link.toFilePath(windows: true)),
      ),
      // Clicking a folder opens it.
      if (!FileSystemEntity.isDirectorySync(link.toFilePath(windows: true)))
        (
          label: 'Show in folder',
          icon: Icons.folder_open,
          onPressed: () => unawaited(_showInFolder(link)),
        ),
    ] else if (link case final link?)
      (label: 'Copy link', icon: Icons.link, onPressed: () => _copy('$link')),
    if (section case final section?)
      (
        label: 'Copy section',
        icon: Icons.segment,
        onPressed: () => _copy(section),
      ),
    if (table case final table?)
      (
        label: 'Copy table',
        icon: Icons.table_chart_outlined,
        onPressed: () => _copy(table),
      ),
    if (code case final code?)
      (label: 'Copy code', icon: Icons.code, onPressed: () => _copy(code)),
    if (latex case final latex?)
      (
        label: 'Copy LaTeX',
        icon: Icons.functions,
        onPressed: () => _copy(latex),
      ),
  ];

  static void _copy(String text) =>
      unawaited(Clipboard.setData(ClipboardData(text: text)));
}

/// [child]'s texts selectable as one, a drag running from row to row, copied
/// a line each as [GaiaMarkdown]'s are: for a card's rows, which a
/// [SelectableText] each would keep a selection to one of.
class GaiaSelectableLines extends StatefulWidget {
  const GaiaSelectableLines({super.key, required this.child});

  final Widget child;

  @override
  State<GaiaSelectableLines> createState() => _GaiaSelectableLinesState();
}

class _GaiaSelectableLinesState extends State<GaiaSelectableLines> {
  final _selection = _LineSelection();

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SelectionArea(
    contextMenuBuilder: _selectionMenu,
    child: SelectionContainer(delegate: _selection, child: widget.child),
  );
}

/// A selection's right-click menu: Gaia's, with [actions] first; the
/// platform's on a phone, where a remote chat shows Gaia's text.
Widget _selectionMenu(
  BuildContext context,
  SelectableRegionState state, [
  List<({String label, IconData icon, VoidCallback onPressed})> actions =
      const [],
]) => switch (defaultTargetPlatform) {
  TargetPlatform.windows ||
  TargetPlatform.macOS ||
  TargetPlatform.linux => gaiaSelectionMenu(
    context,
    state,
    first: [
      for (final action in actions)
        GaiaMenuItem(
          label: action.label,
          icon: action.icon,
          onPressed: action.onPressed,
        ),
    ],
  ),
  _ => AdaptiveTextSelectionToolbar.buttonItems(
    anchors: state.contextMenuAnchors,
    buttonItems: [
      for (final action in actions)
        ContextMenuButtonItem(
          label: action.label,
          onPressed: () {
            action.onPressed();
            state.hideToolbar();
          },
        ),
      ...state.contextMenuButtonItems,
    ],
  ),
};

/// Whether [block] shows the same [checks] as it was built with, among the
/// [count] tasks it has; all after its first, for the last block's null.
bool _sameChecks(_Block block, Set<int> checks, int? count) {
  bool mine(int task) =>
      task >= block.firstTask &&
      (count == null || task < block.firstTask + count);
  return setEquals(
    block.checks.where(mine).toSet(),
    checks.where(mine).toSet(),
  );
}

/// The task-list checkboxes in [nodes].
int _taskCount(List<md.Node> nodes) {
  var count = 0;
  for (final node in nodes) {
    if (node is! md.Element) continue;
    if (node.tag == 'input') count++;
    count += _taskCount(node.children ?? const []);
  }
  return count;
}

/// Between blocks.
const _blockGap = 8.0;

/// Between a list's items.
const _itemGap = 4.0;

List<Widget> _spaced(List<Widget> children, double gap) => [
  for (var i = 0; i < children.length; i++) ...[
    if (i > 0) SizedBox(height: gap),
    children[i],
  ],
];

/// [text] cut into its top-level blocks: at a blank line before an
/// unindented line, and before an unindented heading, outside a fence. A list's items stay together, so it
/// keeps its numbering, and an indented line stays with what it continues.
///
/// A text with a link or footnote definition isn't cut: what refers to one
/// can only find it in the same parse.
List<String> gaiaMarkdownBlocks(String text) {
  if (_definition.hasMatch(text)) return [text.trimRight()];
  final lines = text.split('\n');
  final blocks = <String>[];
  var start = 0;
  String? fence;
  var blank = false;
  var started = false;
  var list = false;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (fence != null) {
      if (_fenceClose(line, fence)) fence = null;
      continue;
    }
    if (line.trim().isEmpty) {
      blank = true;
      continue;
    }
    final item = _listItem.hasMatch(line);
    if (!started) {
      started = true;
      list = item;
    } else if (_heading.hasMatch(line) ||
        blank && !line.startsWith(RegExp('[ \t]')) && !(list && item)) {
      blocks.add(lines.sublist(start, i).join('\n').trimRight());
      start = i;
      list = item;
    }
    blank = false;
    fence = _fenceOpen.firstMatch(line)?.group(1);
  }
  final last = lines.sublist(start).join('\n').trimRight();
  if (last.isNotEmpty || blocks.isEmpty) blocks.add(last);
  return blocks;
}

final _definition = RegExp(r'^ {0,3}\[[^\]\n]+\]:', multiLine: true);
// A heading ends what's before it, blank line or not: a reply written as
// headings over lists would otherwise be one block, rebuilt whole per chunk.
final _heading = RegExp(r'^#{1,6}(?:[ \t]|$)');
final _listItem = RegExp(r'^(?:[-*+]|\d{1,9}[.)])(?:[ \t]|$)');
final _fenceOpen = RegExp(r'^ {0,3}(`{3,}|~{3,})');

bool _fenceClose(String line, String fence) {
  final trimmed = line.trimLeft();
  return line.length - trimmed.length <= 3 &&
      trimmed.startsWith(fence) &&
      trimmed.replaceAll(fence[0], '').trim().isEmpty;
}

/// The section of the heading at [line] of [text]'s [block]: to the next of
/// its level or above, as written.
String _section(String text, int block, int line) {
  final blocks = gaiaMarkdownBlocks(text);
  final starts = <int>[];
  var start = 0;
  for (final source in blocks) {
    start = text.indexOf(source, start);
    starts.add(start);
    start += source.length;
  }
  // Where [block]'s [line] starts in [text].
  int offset(int block, int line) =>
      starts[block] +
      blocks[block].split('\n').take(line).fold(0, (n, l) => n + l.length + 1);
  int? level;
  for (var i = block; i < blocks.length; i++) {
    final from = i == block ? line : 0;
    for (final node in _BlockState._parse(blocks[i])) {
      if (node is! md.Element) continue;
      final at = _headingLine(node);
      if (at == null || at < from) continue;
      final its = int.parse(node.tag.substring(1));
      if (level == null) {
        level = its;
      } else if (its <= level) {
        return text.substring(offset(block, line), offset(i, at)).trimRight();
      }
    }
  }
  return text.substring(offset(block, line)).trimRight();
}

/// The line of its block [node] starts on; null if it isn't a heading.
int? _headingLine(md.Element node) =>
    int.tryParse(node.attributes[_lineAttribute] ?? '');

const _lineAttribute = 'data-line';

/// Headings with the line they start on, which the parser doesn't keep.
class _HeadingSyntax extends md.HeaderSyntax {
  const _HeadingSyntax();

  @override
  md.Node parse(md.BlockParser parser) {
    final line = parser.lines.indexOf(parser.current);
    return (super.parse(parser) as md.Element)
      ..attributes[_lineAttribute] = '$line';
  }
}

class _UnderlinedHeadingSyntax extends md.SetextHeaderSyntax {
  const _UnderlinedHeadingSyntax();

  @override
  md.Node? parse(md.BlockParser parser) {
    final line = parser.lines.indexOf(parser.linesToConsume.first);
    final node = super.parse(parser);
    if (node is md.Element) node.attributes[_lineAttribute] = '$line';
    return node;
  }
}

/// GitHub's, with our headings where the parser's own would come: after its
/// tables and lists.
final _extensions = md.ExtensionSet([
  ...md.ExtensionSet.gitHubFlavored.blockSyntaxes,
  const _UnderlinedHeadingSyntax(),
  const _HeadingSyntax(),
], md.ExtensionSet.gitHubFlavored.inlineSyntaxes);

/// [table]'s rows a line each, its cells tab-separated; one a spreadsheet
/// would split or unquote is quoted.
String _tableText(md.Element table) => [
  for (final section in table.children ?? const <md.Node>[])
    if (section is md.Element)
      for (final row in section.children ?? const <md.Node>[])
        if (row is md.Element)
          [
            for (final cell in row.children ?? const <md.Node>[])
              _cellText(cell),
          ].join('\t'),
].join('\n');

String _cellText(md.Node cell) {
  final text = _shownText(cell).trim();
  return text.startsWith('"') || text.contains(RegExp('[\t\n]'))
      ? '"${text.replaceAll('"', '""')}"'
      : text;
}

/// [node]'s text as a selection copies it: an equation as written, an image
/// its alt text.
String _shownText(md.Node node) => switch (node) {
  md.Element(tag: 'math') => node.attributes['source']!,
  md.Element(tag: 'img') => node.attributes['alt'] ?? '',
  md.Element(tag: 'br') => '\n',
  md.Element(:final children) => (children ?? const []).map(_shownText).join(),
  _ => node.textContent,
};

/// A code block's code, without the newline the parser keeps before the
/// closing fence.
String _codeText(md.Element pre) {
  final text = pre.textContent;
  return text.endsWith('\n') ? text.substring(0, text.length - 1) : text;
}

/// Joins what's selected in each of its texts with a line break, where
/// [SelectionArea] runs paragraphs together.
///
/// Its texts are in reading order as they're built, not as they're laid
/// out: the screen order it would otherwise sort by needs every text laid
/// out, which a reply streaming while kept alive out of view isn't.
class _LineSelection extends StaticSelectionContainerDelegate {
  _LineSelection() {
    addListener(SchedulerBinding.instance.scheduleFrame);
  }

  /// Containers in each other register one after a frame each, which none of
  /// them asks for: a still chat's table couldn't be selected or right-clicked
  /// until something else drew one.
  @override
  void add(Selectable selectable) {
    super.add(selectable);
    SchedulerBinding.instance.scheduleFrame();
  }

  @override
  Comparator<Selectable> get compareOrder => (a, b) {
    // Each text registers through a SelectionContainer of its own, whose
    // State is the selectable; anything else goes by the screen.
    if (a is! State || b is! State) return super.compareOrder(a, b);
    final pathA = _path((a as State).context as Element);
    final pathB = _path((b as State).context as Element);
    var i = 0;
    while (i < pathA.length && i < pathB.length && pathA[i] == pathB[i]) {
      i++;
    }
    if (i == pathA.length || i == pathB.length || i == 0) {
      return pathA.length.compareTo(pathB.length);
    }
    var order = 0;
    pathA[i - 1].visitChildren((child) {
      if (order != 0) return;
      if (child == pathA[i]) order = -1;
      if (child == pathB[i]) order = 1;
    });
    return order;
  };

  /// [element]'s ancestors down from this delegate's container, then it.
  List<Element> _path(Element element) {
    final path = [element];
    element.visitAncestorElements((ancestor) {
      path.add(ancestor);
      final widget = ancestor.widget;
      return widget is! SelectionContainer || widget.delegate != this;
    });
    return path.reversed.toList();
  }

  /// Moves the other edge's kept screen point to where its text is now
  /// before [event] moves this one. A text the drag reaches later is handed
  /// that point as its start, and a chat scrolled since the drag began put
  /// the point on one of its later lines, so the lines above it were left
  /// out of the copy.
  @override
  SelectionResult handleSelectionEdgeUpdate(SelectionEdgeUpdateEvent event) {
    final forEnd = event.type == SelectionEventType.endEdgeUpdate;
    final index = forEnd
        ? currentSelectionStartIndex
        : currentSelectionEndIndex;
    final selectable = index == -1 ? null : selectables[index];
    // No point when that edge is outside the text's own bounds.
    final point = selectable == null || !selectable.value.hasSelection
        ? null
        : forEnd
        ? selectable.value.startSelectionPoint
        : selectable.value.endSelectionPoint;
    final edge = selectable == null || point == null
        ? null
        : MatrixUtils.transformPoint(
            selectable.getTransformTo(null),
            point.localPosition + Offset(0, -point.lineHeight / 2),
          );
    if (edge != null) {
      updateLastSelectionEdgeLocation(
        globalSelectionEdgeLocation: edge,
        forEnd: !forEnd,
      );
    }
    // A triple click that moves goes on by the line, on an equation too, and
    // a double click by the whole equation.
    final at = event.globalPosition;
    final whole = switch (event.granularity) {
      TextGranularity.paragraph => _mathLine(at),
      TextGranularity.word => _cutEquation(at),
      _ => null,
    };
    if (whole != null) {
      final (:start, :end, text: _) = whole;
      final before = edge == null
          ? !forEnd
          : end.dy < edge.dy ||
                (event.granularity == TextGranularity.word &&
                    start.dy < edge.dy &&
                    end.dx < edge.dx);
      final to = before ? start : end;
      event = forEnd
          ? SelectionEdgeUpdateEvent.forEnd(
              globalPosition: to,
              granularity: event.granularity,
            )
          : SelectionEdgeUpdateEvent.forStart(
              globalPosition: to,
              granularity: event.granularity,
            );
    }
    return super.handleSelectionEdgeUpdate(event);
  }

  /// The line of text with an equation in it at [position], as a triple click
  /// takes it: a point on its words, if any, and its two ends. Null off an
  /// equation, or on one in a block of its own.
  ({Offset? text, Offset start, Offset end})? _mathLine(Offset position) {
    if (_mathAt(position) case (math: _, :final paragraph)) {
      final plain = paragraph.text.toPlainText(includeSemanticsLabels: false);
      final at = paragraph
          .getPositionForOffset(paragraph.globalToLocal(position))
          .offset;
      final from = plain.substring(0, at).lastIndexOf('\n') + 1;
      final to = plain.indexOf('\n', at);
      Rect? first;
      Rect? last;
      Offset? text;
      for (var i = from; i < (to == -1 ? plain.length : to); i++) {
        final rect = paragraph
            .getBoxesForSelection(
              TextSelection(baseOffset: i, extentOffset: i + 1),
            )
            .firstOrNull
            ?.toRect();
        if (rect == null || rect.isEmpty) continue;
        first ??= rect;
        last = rect;
        if (plain.codeUnitAt(i) != PlaceholderSpan.placeholderCodeUnit) {
          text ??= paragraph.localToGlobal(rect.center);
        }
      }
      // Just inside, as an edge on the line's bounds can be the next line's.
      return (
        text: text,
        start: paragraph.localToGlobal(first!.deflate(0.5).topLeft),
        end: paragraph.localToGlobal(last!.deflate(0.5).bottomRight),
      );
    }
    return null;
  }

  /// The equation in a line of text at [position], and the text; null for
  /// none.
  ({_RenderMathSelectable math, RenderParagraph paragraph})? _mathAt(
    Offset position,
  ) {
    for (final selectable in selectables) {
      final box =
          (selectable as State).context.findRenderObject()! as RenderBox;
      final hit = BoxHitTestResult();
      box.hitTest(hit, position: box.globalToLocal(position));
      final around = hit.path
          .map((entry) => entry.target)
          .skipWhile((target) => target is! _RenderMathSelectable);
      final paragraph = around.whereType<RenderParagraph>().firstOrNull;
      if (paragraph != null) {
        return (
          math: around.first as _RenderMathSelectable,
          paragraph: paragraph,
        );
      }
    }
    return null;
  }

  /// The two ends of the equation at [position], if it's cut to wrap.
  ({Offset? text, Offset start, Offset end})? _cutEquation(Offset position) {
    final at = _mathAt(position);
    if (at == null || at.math.equation == null) return null;
    final pieces = <_RenderMathSelectable>[];
    void find(RenderObject object) {
      if (object is! _RenderMathSelectable) return object.visitChildren(find);
      if (identical(object.equation, at.math.equation)) pieces.add(object);
    }

    at.paragraph.visitChildren(find);
    if (pieces.length < 2) return null;
    Rect inside(RenderBox piece) => (Offset.zero & piece.size).deflate(0.5);
    return (
      text: null,
      start: pieces.first.localToGlobal(inside(pieces.first).topLeft),
      end: pieces.last.localToGlobal(inside(pieces.last).bottomRight),
    );
  }

  SelectionResult _selectBetween(Offset start, Offset end) {
    handleClearSelection(const ClearSelectionEvent());
    handleSelectionEdgeUpdate(
      SelectionEdgeUpdateEvent.forStart(globalPosition: start),
    );
    return handleSelectionEdgeUpdate(
      SelectionEdgeUpdateEvent.forEnd(globalPosition: end),
    );
  }

  /// On an equation cut to wrap, all its pieces: one's source alone isn't
  /// an equation.
  @override
  SelectionResult handleSelectWord(SelectWordSelectionEvent event) {
    final equation = _cutEquation(event.globalPosition);
    return equation == null
        ? super.handleSelectWord(event)
        : _selectBetween(equation.start, equation.end);
  }

  /// On an equation in a line, the line: Flutter stops at the equation.
  @override
  SelectionResult handleSelectParagraph(SelectParagraphSelectionEvent event) {
    final line = event.absorb ? null : _mathLine(event.globalPosition);
    if (line == null) return super.handleSelectParagraph(event);
    if (line.text case final text?) {
      return super.handleSelectParagraph(
        SelectParagraphSelectionEvent(globalPosition: text),
      );
    }
    // Nothing but equations, or the pieces of one.
    return _selectBetween(line.start, line.end);
  }

  /// All of it while something in it is selected, so a right-click anywhere
  /// on it keeps the selection for the menu to take. Flutter keeps it only on
  /// a selected glyph's box: the gap between lines, a line's end or an
  /// equation cleared it first.
  @override
  SelectionGeometry getSelectionGeometry() {
    final geometry = super.getSelectionGeometry();
    if (geometry.status != SelectionStatus.uncollapsed || !hasSize) {
      return geometry;
    }
    return geometry.copyWith(selectionRects: [Offset.zero & containerSize]);
  }

  /// What's selected in each text with any, in order. A text the selection
  /// only touches the edge of has nothing in it, and no line of its own.
  List<(Selectable, String)> get _selected => [
    for (final selectable in selectables)
      if (selectable.getSelectedContent() case final content?
          when content.plainText.isNotEmpty)
        (selectable, content.plainText),
  ];

  @override
  SelectedContent? getSelectedContent() {
    final parts = [
      for (final (selectable, text) in _selected)
        (text: text, nests: _nestsOf(selectable)),
    ];
    // Without the line break a triple click takes with its line, which a
    // terminal would run the command on as it's pasted.
    return parts.isEmpty
        ? null
        : SelectedContent(
            plainText: _joined(
              parts,
              markdown: false,
            ).replaceFirst(_trailingBreaks, ''),
          );
  }

  /// What's selected, as Markdown; null for nothing.
  String? markdown() {
    final selected = _selected;
    if (selected.isEmpty) return null;
    final alone = selected.length == 1;
    return _joined([
      for (final (selectable, text) in selected)
        (
          text: _markdownOf(selectable, text, alone: alone),
          nests: _nestsOf(selectable),
        ),
    ], markdown: true).replaceFirst(_trailingBreaks, '');
  }

  /// [selectable]'s selected [text] as Markdown: not marked as a heading or
  /// as code when it's [alone], as a word taken from one isn't one.
  static String _markdownOf(
    Selectable selectable,
    String text, {
    required bool alone,
  }) {
    final context = (selectable as State).context;
    final block = context.findAncestorWidgetOfExactType<GaiaCodeBlock>();
    if (block != null) {
      if (alone) return text;
      final fence = _fenceFor(text, 3);
      final code = text.replaceFirst(_trailingBreaks, '');
      return '$fence${block.language ?? ''}\n$code\n$fence';
    }
    // A table's own container is inside the scrollable that's registered.
    _SelectableCellsState? cells;
    void find(Element element) {
      if (cells != null) return;
      if (element case StatefulElement(
        state: final _SelectableCellsState state,
      )) {
        cells = state;
      } else {
        element.visitChildren(find);
      }
    }

    (context as Element).visitChildren(find);
    if (cells?._selection.markdown() case final table?) return table;
    final inline = context.findAncestorWidgetOfExactType<_Inline>();
    final range = selectable.getSelection();
    if (inline == null || range == null) return text;
    final written = _inlineMarkdown(
      inline.nodes,
      min(range.startOffset, range.endOffset),
      max(range.startOffset, range.endOffset),
    );
    return alone ? written : '${inline.prefix}$written';
  }
}

/// A list's item or a quote, for a copy to mark what's in it.
class _Nest extends StatelessWidget {
  const _Nest({required this.marker, this.task = false, required this.child});

  /// As Markdown has it: `1. `, `- ` or `> `.
  final String marker;

  /// Whether its checkbox is its marker.
  final bool task;
  final Widget child;

  bool get quote => marker == '> ';

  @override
  Widget build(BuildContext context) => child;
}

/// A text's [nodes], for a copy to write as Markdown, after [prefix] for a
/// heading's.
class _Inline extends StatelessWidget {
  const _Inline({required this.nodes, this.prefix = '', required this.child});

  final List<md.Node> nodes;
  final String prefix;
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// The [_Nest]s [selectable] is in, from the outermost.
List<Element> _nestsOf(Selectable selectable) {
  final nests = <Element>[];
  (selectable as State).context.visitAncestorElements((ancestor) {
    if (ancestor.widget is _Nest) nests.add(ancestor);
    return ancestor.widget is! GaiaMarkdown;
  });
  return nests.reversed.toList();
}

/// [parts] a line each, or a block each in [markdown]. Items are marked and
/// indented once there's more than one, so a word or a line copied from a
/// list is only itself; in [markdown], also next to what isn't in the list.
String _joined(
  List<({String text, List<Element> nests})> parts, {
  required bool markdown,
}) {
  _Nest nest(Element element) => element.widget as _Nest;
  Element? itemOf(List<Element> nests) =>
      nests.where((element) => !nest(element).quote).lastOrNull;
  // The items with text of their own selected, null for what's in none.
  final items = {for (final part in parts) itemOf(part.nests)};
  final marked = markdown
      ? items.length > 1
      : items.whereType<Element>().length > 1;
  final out = StringBuffer();
  final begun = <Element>{};
  List<Element>? last;
  for (final (:text, :nests) in parts) {
    var first = '';
    var rest = '';
    var starts = false;
    for (final element in nests) {
      final _Nest(:marker, :task, :quote) = nest(element);
      if (quote) {
        if (!markdown || parts.length == 1) continue;
        first += marker;
        rest += marker;
      } else if (marked && items.contains(element)) {
        final indent = ' ' * marker.length;
        starts = begun.add(element);
        first += !starts
            ? indent
            : task && !markdown
            ? ''
            : marker;
        rest += indent;
      } else if (markdown && task && text.startsWith(_taskBox)) {
        first += marker;
      }
    }
    if (last != null) {
      final sameQuote =
          nests.isNotEmpty &&
          nest(nests.first).quote &&
          last.firstOrNull == nests.first;
      out.write(
        !markdown || (starts && itemOf(last) != null)
            ? '\n'
            : sameQuote
            ? '\n>\n'
            : '\n\n',
      );
    }
    out.write(first + text.replaceAll('\n', '\n$rest'));
    last = nests;
  }
  return out.toString();
}

final _taskBox = RegExp(r'\[[ x]\] ');

/// The run of backticks, at least [least], that [code] can go between.
String _fenceFor(String code, int least) {
  var length = least;
  for (final run in RegExp('`+').allMatches(code)) {
    length = max(length, run[0]!.length + 1);
  }
  return '`' * length;
}

/// [nodes] as Markdown, from [start] to [end] of their text as a selection
/// counts it: an equation's piece, or a checkbox, as one character.
String _inlineMarkdown(List<md.Node> nodes, int start, int end) {
  var at = 0;
  String clip(String text) {
    final from = at;
    at += text.length;
    final first = max(start, from);
    final last = min(end, at);
    return first < last ? text.substring(first - from, last - from) : '';
  }

  // Markers don't count beside a space inside them.
  String wrap(String text, String marker) {
    final inner = text.trim();
    if (inner.isEmpty) return text;
    final from = text.indexOf(inner);
    return '${text.substring(0, from)}$marker$inner$marker'
        '${text.substring(from + inner.length)}';
  }

  String write(List<md.Node> nodes) => nodes.map((node) {
    if (node is md.Text) return clip(node.text);
    if (node is! md.Element) return '';
    final children = node.children ?? const <md.Node>[];
    switch (node.tag) {
      case 'strong':
        return wrap(write(children), '**');
      case 'em':
        return wrap(write(children), '*');
      case 'del':
        return wrap(write(children), '~~');
      case 'code':
        final code = clip(node.textContent);
        if (code.isEmpty) return '';
        final fence = _fenceFor(code, 1);
        // A space each side keeps its own backticks off the fence's.
        final pad = code.startsWith('`') || code.endsWith('`') ? ' ' : '';
        return '$fence$pad$code$pad$fence';
      case 'a':
        final text = write(children);
        final href = node.attributes['href'];
        if (text.isEmpty || href == null) return text;
        // A bare URL is a link as it is: its text the href, or the href
        // without the scheme an autolink adds.
        final shown = node.textContent;
        if (href.endsWith(shown) &&
            RegExp(
              r'^(?:(?:https?|ftp)://|mailto:)?$',
            ).hasMatch(href.substring(0, href.length - shown.length))) {
          return text;
        }
        return href.contains(RegExp(r'[\s()]'))
            ? '[$text](<$href>)'
            : '[$text]($href)';
      case 'math':
        final source = node.attributes['source']!;
        // One that doesn't parse is shown as written.
        if (Math.tex(node.textContent).parseError != null) return clip(source);
        return [
          for (final piece in _BlockState._mathPieces(node))
            if (clip(' ').isNotEmpty) piece.attributes['source']!,
        ].join();
      case 'br':
        return clip('\n');
      case 'img':
        return clip(node.attributes['alt'] ?? '');
      case 'input':
        if (clip(' ').isEmpty) return '';
        return node.attributes[_shownChecked] == 'true' ? '[x] ' : '[ ] ';
      default:
        return write(children);
    }
  }).join();

  return write(nodes);
}

/// On a checkbox, whether it's shown checked, which a tap changes.
const _shownChecked = 'data-checked';

final _trailingBreaks = RegExp(r'[\r\n]+$');

/// A table's cell, for [_CellSelection] to find where a text is.
class _Cell extends StatelessWidget {
  const _Cell({required this.row, required this.column, required this.child});

  final int row;
  final int column;
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// A table whose selection copies by [_CellSelection]. Inside its scrollable,
/// which would run the cells together.
class _SelectableCells extends StatefulWidget {
  const _SelectableCells({required this.child});

  final Widget child;

  @override
  State<_SelectableCells> createState() => _SelectableCellsState();
}

class _SelectableCellsState extends State<_SelectableCells> {
  final _selection = _CellSelection();

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      SelectionContainer(delegate: _selection, child: widget.child);
}

/// Joins what's selected in each row's cells with tabs, and the rows with
/// line breaks. Not quoted as [_tableText] is: it's as likely pasted as text.
class _CellSelection extends _LineSelection {
  @override
  SelectedContent? getSelectedContent() {
    final cells = <(int, int), String>{};
    for (final selectable in selectables) {
      final text = selectable.getSelectedContent()?.plainText ?? '';
      if (text.isEmpty) continue;
      final cell = (selectable as State).context
          .findAncestorWidgetOfExactType<_Cell>()!;
      cells[(cell.row, cell.column)] = text;
    }
    if (cells.isEmpty) return null;
    if (cells.length == 1) {
      return SelectedContent(plainText: cells.values.single);
    }
    final rows = cells.keys.map((at) => at.$1);
    final columns = cells.keys.map((at) => at.$2);
    return SelectedContent(
      plainText: [
        for (var row = rows.reduce(min); row <= rows.reduce(max); row++)
          [
            // From the same column in each row, so they stay lined up.
            for (
              var column = columns.reduce(min);
              column <= columns.reduce(max);
              column++
            )
              (cells[(row, column)] ?? '').trim().replaceAll(_breaks, ' '),
          ].join('\t'),
      ].join('\n'),
    );
  }

  /// A cell alone as its text, more as a table, headed by the table's own
  /// header if that's selected.
  @override
  String? markdown() {
    final cells = <(int, int), String>{};
    for (final (selectable, text) in _selected) {
      final cell = (selectable as State).context
          .findAncestorWidgetOfExactType<_Cell>()!;
      cells[(cell.row, cell.column)] = _LineSelection._markdownOf(
        selectable,
        text,
        alone: true,
      );
    }
    if (cells.length < 2) return cells.values.firstOrNull;
    final rows = cells.keys.map((at) => at.$1);
    final columns = cells.keys.map((at) => at.$2);
    String line(String Function(int column) cell) => [
      '|',
      for (
        var column = columns.reduce(min);
        column <= columns.reduce(max);
        column++
      )
        ' ${cell(column)} |',
    ].join();
    String row(int row) => line(
      (column) => (cells[(row, column)] ?? '')
          .trim()
          .replaceAll(_breaks, ' ')
          .replaceAll('|', r'\|'),
    );
    final top = rows.reduce(min);
    return [
      top == 0 ? row(0) : line((_) => ''),
      line((_) => '---'),
      for (var i = max(top, 1); i <= rows.reduce(max); i++) row(i),
    ].join('\n');
  }
}

final _breaks = RegExp(r'[\r\n]+');

/// One top-level block, parsed once for its [source].
class _Block extends StatefulWidget {
  const _Block({
    required this.source,
    required this.firstTask,
    required this.checks,
    required this.onCheck,
  });

  final String source;

  /// The index, through the whole text, of this block's first task.
  final int firstTask;
  final Set<int> checks;
  final ValueChanged<int>? onCheck;

  bool get tickable => onCheck != null;

  @override
  State<_Block> createState() => _BlockState();
}

class _BlockState extends State<_Block> {
  late var _nodes = _parse(widget.source);

  /// The last block, as it streams, is the same block with more text.
  @override
  void didUpdateWidget(_Block old) {
    super.didUpdateWidget(old);
    if (widget.source != old.source) _nodes = _parse(widget.source);
  }

  static List<md.Node> _parse(String source) => md.Document(
    extensionSet: _extensions,
    blockSyntaxes: const [_DisplayMathSyntax()],
    inlineSyntaxes: [_MathSyntax()],
    encodeHtml: false,
  ).parse(source);

  /// A link's, by its target, kept for the block's life.
  final _taps = <String, _LinkTap>{};

  @override
  void dispose() {
    for (final tap in _taps.values) {
      tap.dispose();
    }
    super.dispose();
  }

  /// The next task's index through the whole text, as the build meets them
  /// in reading order.
  var _task = 0;

  @override
  Widget build(BuildContext context) {
    _task = widget.firstTask;
    final children = _blocks(
      context,
      _nodes,
      DefaultTextStyle.of(context).style,
    );
    return children.length == 1
        ? children.single
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: _spaced(children, _blockGap),
          );
  }

  List<Widget> _blocks(
    BuildContext context,
    List<md.Node> nodes,
    TextStyle style, {
    int depth = 0,
  }) {
    final theme = Theme.of(context);
    final widgets = <Widget>[];
    // Inline nodes beside blocks, as in a tight list's item, make a
    // paragraph of their own.
    final inline = <md.Node>[];
    void flush() {
      if (inline.isEmpty) return;
      widgets.add(_paragraph(context, [...inline], style));
      inline.clear();
    }

    for (final node in nodes) {
      if (node is! md.Element || !_blockTags.contains(node.tag)) {
        inline.add(node);
        continue;
      }
      flush();
      if (_displayMathOnly(node) case final math?) {
        widgets.add(Center(child: _math(math, style, scrolls: true)));
        continue;
      }
      widgets.add(switch (node.tag) {
        'p' => _paragraph(context, node.children ?? const [], style),
        'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6' => MetaData(
          // One in a list or quote has no section of its own.
          metaData: _nodes.contains(node) ? node : null,
          child: _heading(context, node, style),
        ),
        'ul' || 'ol' => _list(context, node, style, depth),
        'blockquote' => _Nest(
          marker: '> ',
          child: Container(
            padding: const EdgeInsets.only(left: 10),
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(
                  color: theme.colorScheme.outlineVariant,
                  width: 3,
                ),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: _spaced(
                _blocks(
                  context,
                  node.children ?? const [],
                  style.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  depth: depth,
                ),
                _blockGap,
              ),
            ),
          ),
        ),
        'pre' => MetaData(metaData: node, child: _codeBlock(node)),
        'hr' => Divider(height: 1, color: theme.colorScheme.outlineVariant),
        'table' => MetaData(
          metaData: node,
          // Between its cells' texts too.
          behavior: HitTestBehavior.opaque,
          child: _table(context, node, style),
        ),
        _ => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: _spaced(
            _blocks(context, node.children ?? const [], style, depth: depth),
            _blockGap,
          ),
        ),
      });
    }
    flush();
    return widgets;
  }

  /// The math of a paragraph that's display math alone, set as a block.
  static md.Element? _displayMathOnly(md.Element node) {
    if (node.tag != 'p') return null;
    final children = [
      for (final child in node.children ?? const <md.Node>[])
        if (child is! md.Text || child.text.trim().isNotEmpty) child,
    ];
    return switch (children) {
      [final md.Element math]
          when math.tag == 'math' && math.attributes['display'] == 'true' =>
        math,
      _ => null,
    };
  }

  /// A [_MathSyntax] element typeset, copying as written; as written if it
  /// doesn't parse. Scrolling sideways inside what's selected, if [scrolls]:
  /// a selection the scrollable passes on loses the drag past it. In
  /// [frame], if given, inside what's selected too. [inSpan] for math in a
  /// line of text, whose span scales it with the text already. A piece of
  /// [whole], if given.
  static Widget _math(
    md.Element math,
    TextStyle style, {
    md.Element? whole,
    bool scrolls = false,
    bool inSpan = false,
    Widget Function(Widget math)? frame,
  }) {
    final source = math.attributes['source']!;
    final display = math.attributes['display'] == 'true';
    // Not bold in a table's header or bold text, as KaTeX resets the weight:
    // Math.tex swaps any weight for upright bold glyphs, laid out by the
    // regular ones' metrics, so they spilled out of its box and were cut.
    // Its source, should it not parse, keeps the weight as any text.
    final upright = style.copyWith(fontWeight: FontWeight.normal);
    final typeset = Math.tex(
      math.textContent,
      mathStyle: display ? MathStyle.display : MathStyle.text,
      textStyle: upright,
      onErrorFallback: (_) => Text(source, style: style),
    );
    final measured = _MeasuredMath(
      id: (math.textContent, display, style),
      // By the text scaler, as text is: Math reads the deprecated
      // textScaleFactor, which Android's nonlinear scaler leaves at 1
      // (BUG-759).
      child: Builder(
        builder: (context) {
          final size = upright.fontSize ?? 14;
          return Math(
            ast: typeset.ast,
            parseError: typeset.parseError,
            mathStyle: typeset.mathStyle,
            textStyle: upright,
            onErrorFallback: typeset.onErrorFallback,
            textScaleFactor: inSpan
                ? 1
                : MediaQuery.textScalerOf(context).scale(size) / size,
          );
        },
      ),
    );
    final shown = scrolls
        ? _MathBaseline(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: measured,
            ),
          )
        : measured;
    final framed = frame?.call(shown) ?? shown;
    return typeset.parseError == null
        ? _SelectableMath(
            source: source,
            equation: whole ?? math,
            child: framed,
          )
        : framed;
  }

  /// Inline [math] cut where a line too narrow for it wraps: after each
  /// comma outside any brackets that a space follows, as a list like
  /// `\{P\}, \{Q\}` would in prose, and as KaTeX does, after each binary
  /// operator or relation outside any braces, each piece's source with the
  /// space after it. Display math only at its commas, scrolling as any
  /// engine's does. Whole if there's no cut, or a piece doesn't typeset
  /// alone. The pieces' sources are the whole source, so a selection copies
  /// it as written.
  static final _texWord = RegExp('[a-zA-Z]+');
  static final _space = RegExp(r'\s+');

  /// A negative space, its amount and all when it's unbraced.
  static final _negativeSpace = RegExp(
    r'\\(?:!|neg(?:thin|med|thick)space(?![a-zA-Z])'
    r'|(?:mkern|kern|mskip|hskip)\s*-\s*[\d.]+\s*[a-z]{2}'
    r'|hspace\*?(?=\s*\{\s*-))',
  );

  /// TeX's infix fractions and its switches, which reach to the end of the
  /// group they're in.
  static const _groupWide = {
    'over', 'atop', 'choose', 'above', 'brace', 'brack', //
    'displaystyle', 'textstyle', 'scriptstyle', 'scriptscriptstyle', //
    'color', 'bf', 'it', 'rm', 'sf', 'tt', 'cal', 'frak', 'Bbb', //
    'tiny', 'scriptsize', 'footnotesize', 'small', 'normalsize', //
    'large', 'Large', 'LARGE', 'huge', 'Huge',
  };

  static const _texBins = {
    'vee', 'wedge', 'lor', 'land', 'cup', 'cap', 'sqcup', 'sqcap', //
    'uplus', 'setminus', 'pm', 'mp', 'times', 'div', 'cdot', 'ast', //
    'star', 'circ', 'bullet', 'oplus', 'ominus', 'otimes', 'oslash', //
    'odot', 'amalg', 'diamond', 'wr', 'dagger', 'ddagger', 'barwedge', //
    'veebar', 'boxplus', 'boxminus', 'boxtimes', 'boxdot',
  };

  static const _texRels = {
    'le', 'leq', 'ge', 'geq', 'ne', 'neq', 'lt', 'gt', 'leqslant', //
    'geqslant', 'll', 'gg', 'equiv', 'approx', 'approxeq', 'sim', 'simeq', //
    'cong', 'asymp', 'doteq', 'propto', 'coloneqq', 'in', 'notin', 'ni', //
    'subset', 'subseteq', 'supset', 'supseteq', 'subsetneq', 'supsetneq', //
    'sqsubseteq', 'sqsupseteq', 'prec', 'succ', 'preceq', 'succeq', //
    'to', 'gets', 'rightarrow', 'leftarrow', 'leftrightarrow', //
    'Rightarrow', 'Leftarrow', 'Leftrightarrow', 'longrightarrow', //
    'longleftarrow', 'Longrightarrow', 'Longleftarrow', //
    'longleftrightarrow', 'Longleftrightarrow', 'iff', 'implies', //
    'impliedby', 'mapsto', 'models', 'vdash', 'dashv', 'perp', //
    'parallel', 'mid', 'vDash', 'Vdash', 'nvDash', 'nvdash', 'nVdash', //
    'nmid', 'nparallel', 'nsim', 'ncong', 'nless', 'ngtr', 'nleq', 'ngeq', //
    'nsubseteq', 'nsupseteq', 'nprec', 'nsucc', 'nleftarrow', //
    'nrightarrow', 'nLeftarrow', 'nRightarrow', 'nleftrightarrow', //
    'nLeftrightarrow',
  };

  /// Neither a symbol nor a group: `\not` before a relation, and spacing.
  static const _texNoAtom = {'not', 'quad', 'qquad'};

  static List<md.Element> _mathPieces(md.Element math) {
    final whole = [math];
    final source = math.attributes['source']!;
    final tex = math.textContent;
    final texStart = source.indexOf(tex);
    final inline = math.attributes['display'] != 'true';
    // Where a piece ends, where the next starts, and if after an operator.
    final cuts = <(int, int, bool)>[];
    var depth = 0;
    // Braces, \left…\right and environments, which nothing cuts inside.
    var group = 0;
    // As TeX reads them outside any braces: a binary operator after nothing,
    // an opening, punctuation or another operator, or before a relation, a
    // closing or punctuation, is an ordinary symbol, as is one at the end:
    // `-a`. A relation before another is one with it: `:=`.
    var previous = _Atom.open;
    (int, _Atom)? operator;
    // A sign as the next symbol is a script's: `x^-1`.
    var script = false;
    void cut(int at) {
      final gap = _space.matchAsPrefix(tex, at);
      cuts.add((texStart + at, texStart + (gap?.end ?? at), true));
    }

    // A negative space pulls back what follows it, so no cut goes just
    // before it: leading a piece, it would hang off the line's start when
    // the line wraps there.
    void glue(int at) {
      operator = null;
      if (cuts.lastOrNull case (
        _,
        final next,
        false,
      ) when next == texStart + at) {
        cuts.removeLast();
      }
    }

    void atom(_Atom kind, int end) {
      if (operator case (final at, final was)) {
        final follows = was == _Atom.rel
            ? kind != _Atom.rel
            : !{_Atom.rel, _Atom.close, _Atom.punct}.contains(kind);
        if (follows) cut(at);
        operator = null;
      }
      final binary =
          kind == _Atom.bin &&
          !{_Atom.open, _Atom.punct, _Atom.bin, _Atom.rel}.contains(previous);
      if (inline && (binary || kind == _Atom.rel)) operator = (end, kind);
      previous = kind == _Atom.bin && !binary ? _Atom.ord : kind;
    }

    for (var i = 0; i < tex.length; i++) {
      final char = tex[i];
      if (char.trim().isEmpty) continue;
      final top = group == 0 && !script;
      if (group == 0) script = false;
      switch (char) {
        case r'\':
          if (_negativeSpace.matchAsPrefix(tex, i) case final negative?) {
            glue(i);
            i = negative.end - 1;
            continue;
          }
          final word = _texWord.matchAsPrefix(tex, i + 1)?[0];
          // It acts on the rest of the group, so on pieces after a cut too.
          if (depth == 0 && _groupWide.contains(word)) return whole;
          final end = i + 1 + (word?.length ?? 1);
          if (word == 'left' || word == 'begin') {
            if (top) atom(_Atom.open, end);
            depth++;
            group++;
          } else if (word == 'right' || word == 'end') {
            depth--;
            group--;
          } else if (word == null) {
            if (i + 1 < tex.length) {
              if (tex[i + 1] == '{') {
                if (top) atom(_Atom.open, end);
                depth++;
              }
              if (tex[i + 1] == '}') {
                depth--;
                if (top) atom(_Atom.close, end);
              }
            }
          } else if (top && !_texNoAtom.contains(word)) {
            atom(
              _texBins.contains(word)
                  ? _Atom.bin
                  : _texRels.contains(word)
                  ? _Atom.rel
                  : _Atom.ord,
              end,
            );
          }
          i = end - 1;
        case '{':
          final inside = _space.matchAsPrefix(tex, i + 1)?.end ?? i + 1;
          if (_negativeSpace.matchAsPrefix(tex, inside) != null) glue(i);
          if (top) atom(_Atom.ord, i + 1);
          depth++;
          group++;
        case '}':
          depth--;
          group--;
        case '(' || '[':
          if (top) atom(_Atom.open, i + 1);
          depth++;
        case ')' || ']':
          depth--;
          if (top) atom(_Atom.close, i + 1);
        case '^' || '_':
          if (group == 0) script = true;
        case ',':
          if (top) atom(_Atom.punct, i + 1);
          if (depth == 0) {
            final gap = _space.matchAsPrefix(tex, i + 1);
            if (gap != null) {
              cuts.add((texStart + i + 1, texStart + gap.end, false));
            }
          }
        case "'":
          break;
        default:
          if (top) {
            atom(switch (char) {
              '+' || '-' || '*' => _Atom.bin,
              '=' || '<' || '>' || ':' => _Atom.rel,
              '!' || '?' => _Atom.close,
              ';' => _Atom.punct,
              _ => _Atom.ord,
            }, i + 1);
          }
      }
      if (depth < 0) return whole;
    }
    if (depth != 0 || cuts.isEmpty) return whole;
    final pieces = <md.Element>[];
    var at = 0;
    for (final (end, next, after) in [
      ...cuts,
      (source.length, source.length, false),
    ]) {
      final pieceTex = source
          .substring(max(at, texStart), min(end, texStart + tex.length))
          .trim();
      // Spaced each side as in the whole: last in its piece, an operator
      // would be typeset as an ordinary symbol. Its space after it ends the
      // piece, as the comma's one does.
      final shown = after ? '$pieceTex{}' : pieceTex;
      if (Math.tex(shown).parseError != null) return whole;
      pieces.add(
        md.Element('math', [md.Text(shown)])
          ..attributes['display'] = math.attributes['display']!
          ..attributes['source'] = source.substring(at, next)
          ..attributes['gap'] = after ? '' : '\u00A0',
      );
      at = next;
    }
    return pieces;
  }

  Widget _paragraph(
    BuildContext context,
    List<md.Node> nodes,
    TextStyle style, {
    String prefix = '',
  }) => _Inline(
    nodes: nodes,
    prefix: prefix,
    child: Text.rich(TextSpan(children: _spans(context, nodes, style))),
  );

  /// h1 in gold; h2 in the text's colour; h3 to h6 in matte hues drifting a
  /// step a level from the accent's periwinkle through sky and teal to the
  /// sky aurora's green, so the levels near or at body size tell apart and
  /// still read in order. Darker for a light background, where the pale ones
  /// wouldn't show.
  Widget _heading(BuildContext context, md.Element node, TextStyle style) {
    final light = Theme.of(context).brightness == Brightness.light;
    final (gold, hues) = light ? _headingColorsOnLight : _headingColors;
    final color = switch (node.tag) {
      'h1' => gold,
      'h2' => style.color,
      'h3' => hues[0],
      'h4' => hues[1],
      'h5' => hues[2],
      _ => hues[3],
    };
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: _paragraph(
        context,
        node.children ?? const [],
        style.copyWith(
          fontSize: (style.fontSize ?? 14) * _headingScale[node.tag]!,
          fontWeight: FontWeight.w600,
          color: color,
        ),
        prefix: '${'#' * int.parse(node.tag.substring(1))} ',
      ),
    );
  }

  /// h1's gold, then h3 to h6's hues.
  static const _headingColors = (
    Color(0xFFE0B860),
    [
      Color(0xFFB0B7EB),
      Color(0xFF87C2DF),
      Color(0xFF64CBBA),
      Color(0xFF75CC8F),
    ],
  );
  static const _headingColorsOnLight = (
    Color(0xFF8A5F00),
    [
      Color(0xFF3C4BAA),
      Color(0xFF205A77),
      Color(0xFF185E52),
      Color(0xFF205F33),
    ],
  );

  Widget _codeBlock(md.Element pre) {
    final code = pre.children?.firstOrNull;
    final language = code is md.Element
        ? code.attributes['class']?.replaceFirst('language-', '')
        : null;
    return GaiaCodeBlock(code: _codeText(pre), language: language);
  }

  Widget _list(
    BuildContext context,
    md.Element list,
    TextStyle style,
    int depth,
  ) {
    final ordered = list.tag == 'ol';
    final start = int.tryParse(list.attributes['start'] ?? '') ?? 1;
    final items = [
      for (final item in list.children ?? const <md.Node>[])
        if (item is md.Element && item.tag == 'li') item,
    ];
    final fontSize = style.fontSize ?? 14;
    final markerWidth = ordered
        ? fontSize * (0.6 * '${start + items.length}'.length + 0.9)
        // A task's checkbox and its gap.
        : fontSize * 1.5;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: _spaced([
        for (final (i, item) in items.indexed)
          _Nest(
            marker: ordered ? '${start + i}. ' : '- ',
            task: item.attributes['class'] == 'task-list-item',
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // A task's checkbox is its marker.
                if (item.attributes['class'] != 'task-list-item')
                  SelectionContainer.disabled(
                    child: SizedBox(
                      width: markerWidth,
                      child: ordered
                          ? Text('${start + i}.', style: style)
                          // Centred where a task's checkbox is.
                          : Padding(
                              padding: EdgeInsets.only(right: fontSize * 0.4),
                              child: Text(
                                _bullets[depth % _bullets.length],
                                style: style,
                                textAlign: TextAlign.center,
                              ),
                            ),
                    ),
                  ),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: _spaced([
                      for (final (j, block) in _blocks(
                        context,
                        item.children ?? const [],
                        style,
                        depth: depth + 1,
                      ).indexed)
                        // Under a task's text, past its checkbox.
                        if (j > 0 &&
                            item.attributes['class'] == 'task-list-item')
                          Padding(
                            padding: EdgeInsets.only(left: fontSize * 1.5),
                            child: block,
                          )
                        else
                          block,
                    ], _itemGap),
                  ),
                ),
              ],
            ),
          ),
      ], _itemGap),
    );
  }

  Widget _table(BuildContext context, md.Element table, TextStyle style) {
    final outline = Theme.of(context).colorScheme.outlineVariant;
    final rows = <TableRow>[];
    for (final section in table.children ?? const <md.Node>[]) {
      if (section is! md.Element) continue;
      for (final row in section.children ?? const <md.Node>[]) {
        if (row is! md.Element || row.tag != 'tr') continue;
        final cells = [
          for (final cell in row.children ?? const <md.Node>[])
            if (cell is md.Element) cell,
        ];
        rows.add(
          TableRow(
            children: [
              for (final (column, cell) in cells.indexed)
                _Cell(
                  row: rows.length,
                  column: column,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    child: _Inline(
                      nodes: cell.children ?? const [],
                      child: Text.rich(
                        TextSpan(
                          children: _spans(
                            context,
                            cell.children ?? const [],
                            cell.tag == 'th'
                                ? style.copyWith(fontWeight: FontWeight.w600)
                                : style,
                          ),
                        ),
                        textAlign: switch (cell.attributes['align']) {
                          'center' => TextAlign.center,
                          'right' => TextAlign.right,
                          _ => TextAlign.left,
                        },
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      }
    }
    // A row the parser left short would fail the table.
    final columns = rows.fold(0, (most, row) => max(most, row.children.length));
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: _TableFit(
          room: constraints.maxWidth,
          child: _SelectableCells(
            child: Table(
              defaultColumnWidth: const _TableColumnWidth(),
              border: TableBorder.all(color: outline),
              children: [
                for (final row in rows)
                  TableRow(
                    children: [
                      ...row.children,
                      for (var i = row.children.length; i < columns; i++)
                        const SizedBox.shrink(),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<InlineSpan> _spans(
    BuildContext context,
    List<md.Node> nodes,
    TextStyle style,
  ) {
    final theme = Theme.of(context);
    final spans = <InlineSpan>[];
    for (final node in nodes) {
      if (node is md.Text) {
        spans.addAll(_withPaths(context, node.text, style));
        continue;
      }
      if (node is! md.Element) continue;
      final children = node.children ?? const <md.Node>[];
      switch (node.tag) {
        case 'strong':
          spans.addAll(
            _spans(
              context,
              children,
              style.copyWith(fontWeight: FontWeight.w700),
            ),
          );
        case 'em':
          spans.addAll(
            _spans(
              context,
              children,
              style.copyWith(fontStyle: FontStyle.italic),
            ),
          );
        case 'del':
          spans.addAll(
            _spans(
              context,
              children,
              style.copyWith(decoration: TextDecoration.lineThrough),
            ),
          );
        case 'code':
          final code = node.textContent;
          final codeStyle = style.copyWith(
            fontFamily: AppFonts.monoFamily,
            backgroundColor: theme.colorScheme.primary.withValues(
              alpha: _inlineTint,
            ),
          );
          final target = gaiaLinkTarget(code.trim());
          spans.add(
            target == null
                ? TextSpan(text: code, style: codeStyle)
                : _link(context, code, target, codeStyle),
          );
        case 'a':
          final href = node.attributes['href'];
          final target = href == null ? null : gaiaHrefTarget(href);
          if (target == null) {
            spans.addAll(_spans(context, children, style));
          } else {
            // A recognizer acts only on the span it's on, so on each part.
            for (final span in _spans(
              context,
              children,
              _linkStyle(context, style),
            )) {
              spans.add(
                span is TextSpan && span.recognizer == null
                    ? TextSpan(
                        text: span.text,
                        style: span.style,
                        mouseCursor: SystemMouseCursors.click,
                        recognizer: _tap(target),
                      )
                    : span,
              );
            }
          }
        case 'math':
          final pieces = _mathPieces(node);
          for (final (i, piece) in pieces.indexed) {
            final first = i == 0;
            final last = i == pieces.length - 1;
            spans.add(
              WidgetSpan(
                // On the text's baseline: centred, math with nothing below
                // its baseline, like `$n$`, rode above the line.
                alignment: PlaceholderAlignment.baseline,
                baseline: TextBaseline.alphabetic,
                // A faint accent behind it, as inline code has. A cut
                // math's pieces meet as one box: each but the last holds
                // the space after it, and only the outer ends are rounded.
                // All of it is what's selected: a drag along the line
                // passes over `\dots`, whose glyphs sit on the baseline.
                child: _math(
                  piece,
                  style,
                  whole: node,
                  scrolls: true,
                  inSpan: true,
                  frame: (math) => DecoratedBox(
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primary.withValues(
                        alpha: _inlineTint,
                      ),
                      borderRadius: BorderRadius.horizontal(
                        left: first ? const Radius.circular(3) : Radius.zero,
                        right: last ? const Radius.circular(3) : Radius.zero,
                      ),
                    ),
                    child: Padding(
                      padding: EdgeInsets.only(
                        left: first ? 2 : 0,
                        right: last ? 2 : 0,
                      ),
                      // At least as tall as the text, so `F` and `f` get
                      // the same box: a line of it beside the math, without
                      // the line height's leading. Empty, or the space after
                      // a piece, unbroken so it isn't trimmed.
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          // A piece still wider than the line scrolls, not
                          // cut off.
                          Flexible(child: math),
                          SelectionContainer.disabled(
                            child: Text(
                              last ? '' : piece.attributes['gap']!,
                              style: style,
                              textHeightBehavior: const TextHeightBehavior(
                                applyHeightToFirstAscent: false,
                                applyHeightToLastDescent: false,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          }
        case 'br':
          spans.add(const TextSpan(text: '\n'));
        case 'img':
          spans.add(TextSpan(text: node.attributes['alt'] ?? '', style: style));
        case 'input':
          final task = _task++;
          final checked =
              (node.attributes['checked'] == 'true') !=
              widget.checks.contains(task);
          node.attributes[_shownChecked] = '$checked';
          spans.add(
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              // Copies as the box character for how it's shown.
              child: _SelectableMath(
                source: checked ? '☑ ' : '☐ ',
                child: Padding(
                  padding: EdgeInsets.only(right: (style.fontSize ?? 14) * 0.4),
                  child: _TaskCircle(
                    checked: checked,
                    size: (style.fontSize ?? 14) * 1.1,
                    onTap: switch (widget.onCheck) {
                      final onCheck? => () => onCheck(task),
                      null => null,
                    },
                  ),
                ),
              ),
            ),
          );
        default:
          spans.addAll(_spans(context, children, style));
      }
    }
    return spans;
  }

  /// [text] with the paths in it that exist here as links.
  List<InlineSpan> _withPaths(
    BuildContext context,
    String text,
    TextStyle style,
  ) {
    final spans = <InlineSpan>[];
    var at = 0;
    for (final match in _pathInText.allMatches(text)) {
      final path = match[0]!.replaceFirst(_trailingPunctuation, '');
      final target = gaiaLinkTarget(path);
      if (target == null) continue;
      if (match.start > at) {
        spans.add(
          TextSpan(text: text.substring(at, match.start), style: style),
        );
      }
      spans.add(_link(context, path, target, style));
      at = match.start + path.length;
    }
    if (at < text.length) {
      spans.add(TextSpan(text: text.substring(at), style: style));
    }
    return spans;
  }

  TextSpan _link(
    BuildContext context,
    String text,
    Uri target,
    TextStyle style,
  ) => TextSpan(
    text: text,
    style: _linkStyle(context, style),
    mouseCursor: SystemMouseCursors.click,
    recognizer: _tap(target),
  );

  TextStyle _linkStyle(BuildContext context, TextStyle style) {
    final color = Theme.of(context).colorScheme.primary;
    return style.copyWith(color: color, fontWeight: FontWeight.w500);
  }

  _LinkTap _tap(Uri target) =>
      _taps.putIfAbsent('$target', () => _LinkTap(target));

  static const _blockTags = {
    'p',
    'h1',
    'h2',
    'h3',
    'h4',
    'h5',
    'h6',
    'ul',
    'ol',
    'blockquote',
    'pre',
    'hr',
    'table',
    'section',
    'div',
  };

  static const _headingScale = {
    'h1': 1.4,
    'h2': 1.34,
    'h3': 1.26,
    'h4': 1.14,
    'h5': 1.0,
    'h6': 0.92,
  };

  static const _bullets = ['•', '◦', '▪'];
}

/// A task-list checkbox: an outlined circle, filled with a tick once done.
class _TaskCircle extends StatelessWidget {
  const _TaskCircle({
    required this.checked,
    required this.size,
    required this.onTap,
  });

  final bool checked;
  final double size;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final circle = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: checked ? scheme.primary : null,
        border: Border.all(
          color: checked ? scheme.primary : scheme.onSurfaceVariant,
          width: 1.5,
        ),
      ),
      child: checked
          ? Icon(Icons.check, size: size * 0.7, color: scheme.onPrimary)
          : null,
    );
    if (onTap == null) return circle;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: circle,
      ),
    );
  }
}

/// LaTeX in a message: `$$…$$` or `\[…\]` displayed, `\(…\)` or `$…$`
/// inline. A single `$` opens only before a non-space and closes only after
/// one and not before a digit, so prices stay text, nor before what continues
/// a shell variable's name or opens the next, so `$A/$B` does; one opening
/// with a command, `$\neg$(P)`, is neither and closes before anything. `\$` is
/// a dollar sign. `\[…\]` right before `(` is an escaped link, `\[a\](x)`.
///
/// Matched as the block streams in, so an equation is typeset once it's
/// closed, before the reply finishes.
class _MathSyntax extends md.InlineSyntax {
  _MathSyntax() : super(_mathPattern.pattern);

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(_mathElement(match));
    return true;
  }
}

final _mathPattern = RegExp(
  r'\$\$([\s\S]+?)\$\$|\\\[((?:(?!\\\])[\s\S])+?)\\\](?!\()|\\\(([\s\S]+?)\\\)'
  r'|\$(\\[a-zA-Z](?:\\.|[^$\\\n])*?)(?<!\s)\$'
  r'|\$(?![\s$])((?:\\.|[^$\\\n])+?)(?<!\s)\$(?![\w{(])',
);

md.Element _mathElement(Match match) {
  final display = match[1] ?? match[2];
  final tex = (display ?? match[3] ?? match[4] ?? match[5]!).trim();
  return md.Element('math', [md.Text(tex)])
    ..attributes['display'] = '${display != null}'
    ..attributes['source'] = match[0]!;
}

/// Display math opening a line and closing at the end of one, taken whole
/// before the other blocks: its lines that start like a list item or
/// underline a heading stay TeX. Unclosed, as it streams, it's its text
/// up to a blank line.
class _DisplayMathSyntax extends md.BlockSyntax {
  const _DisplayMathSyntax();

  @override
  RegExp get pattern => _displayMathOpen;

  @override
  bool canParse(md.BlockParser parser) => _lastLine(parser) != null;

  /// How many lines on from the current one the math ends; null when what
  /// closes it has more text after it on its line, left to [_MathSyntax].
  static int? _lastLine(md.BlockParser parser) {
    final open = _displayMathOpen.firstMatch(parser.current.content);
    if (open == null) return null;
    final close = open[1] == r'$$' ? r'$$' : r'\]';
    var rest = parser.current.content.substring(open.end);
    for (var i = 0; ; i++) {
      final at = rest.indexOf(close);
      if (at >= 0) {
        return rest.substring(at + close.length).trim().isEmpty ? i : null;
      }
      final next = parser.peek(i + 1);
      if (next == null || next.isBlankLine) return i;
      rest = next.content;
    }
  }

  @override
  md.Node parse(md.BlockParser parser) {
    final lines = <String>[];
    for (var i = _lastLine(parser)!; i >= 0; i--) {
      lines.add(parser.current.content);
      parser.advance();
    }
    final source = lines.join('\n').trim();
    final math = _mathPattern.matchAsPrefix(source);
    return md.Element('p', [
      if (math != null && math.end == source.length)
        _mathElement(math)
      else
        md.Text(source),
    ]);
  }
}

final _displayMathOpen = RegExp(r'^ {0,3}(\$\$|\\\[)');

/// Typeset math that answers a table's width question with the size it
/// last laid out at. flutter_math_fork typesets `\binom`, `\sqrt` and
/// `\left…\right` with a LayoutBuilder, which throws when asked in debug,
/// failing the whole chat's layout, and answers 0 in release. Math not
/// laid out yet answers 0, then has what asked measure again.
class _MeasuredMath extends SingleChildRenderObjectWidget {
  const _MeasuredMath({required this.id, required super.child});

  /// The TeX, whether it's display math, and its style: what its size
  /// depends on.
  final Object id;

  /// Kept past the render object, so math built again, as when a chat
  /// scrolls back to it, sizes its table right on the first frame.
  static final _sizes = <Object, Size>{};

  @override
  _RenderMeasuredMath createRenderObject(BuildContext context) =>
      _RenderMeasuredMath(id);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderMeasuredMath renderObject,
  ) => renderObject.id = id;
}

class _RenderMeasuredMath extends RenderProxyBox {
  _RenderMeasuredMath(this.id);

  Object id;

  /// Whether something asked its size: math in prose never is.
  var _asked = false;

  /// Its baseline from the top as last laid out, for [_MathBaseline], and
  /// whether a dry layout asked it, which may have been before it had one.
  double? _baseline;
  var _baselineAsked = false;

  Size get _size {
    _asked = true;
    return _MeasuredMath._sizes[id] ?? Size.zero;
  }

  @override
  double computeMinIntrinsicWidth(double height) => _size.width;

  @override
  double computeMaxIntrinsicWidth(double height) => _size.width;

  @override
  double computeMinIntrinsicHeight(double width) => _size.height;

  @override
  double computeMaxIntrinsicHeight(double width) => _size.height;

  /// As a table asks it, through a row that lines its math up by baseline.
  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      constraints.constrain(_size);

  @override
  void performLayout() {
    super.performLayout();
    // Its height if it has none, as the line places a child without one.
    final baseline =
        child?.getDistanceToBaseline(TextBaseline.alphabetic) ?? size.height;
    final moved = _baselineAsked && baseline != _baseline;
    _baseline = baseline;
    final answered = _MeasuredMath._sizes[id];
    _MeasuredMath._sizes[id] = size;
    if (!moved && (!_asked || answered == size)) return;
    // Not now, mid-layout, and not after this frame, when selection reads
    // the text around it: just before the next frame lays out. This clears
    // the old answer from every ancestor that cached it, up to what asked.
    SchedulerBinding.instance.scheduleFrameCallback((_) {
      if (attached) markNeedsLayout();
    });
  }
}

/// A table's column: as wide as its content, which a table short of room
/// narrows to no less than 320.
class _TableColumnWidth extends IntrinsicColumnWidth {
  const _TableColumnWidth();

  @override
  double minIntrinsicWidth(Iterable<RenderBox> cells, double containerWidth) =>
      min(maxIntrinsicWidth(cells, containerWidth), 320);
}

/// Keeps a table in a sideways scrollable within the [room] there, unless
/// its columns at their narrowest need more, which then scrolls.
class _TableFit extends SingleChildRenderObjectWidget {
  const _TableFit({required this.room, required super.child});

  final double room;

  @override
  _RenderTableFit createRenderObject(BuildContext context) =>
      _RenderTableFit(room);

  @override
  void updateRenderObject(BuildContext context, _RenderTableFit renderObject) =>
      renderObject.room = room;
}

class _RenderTableFit extends RenderProxyBox {
  _RenderTableFit(this._room);

  double _room;
  set room(double value) {
    if (value == _room) return;
    _room = value;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    final table = child!;
    table.layout(
      BoxConstraints(
        maxWidth: max(_room, table.getMinIntrinsicWidth(double.infinity)),
      ),
      parentUsesSize: true,
    );
    size = table.size;
  }
}

/// The baseline of the [_MeasuredMath] inside its scrollable, which keeps
/// its child's to itself; scrolling sideways doesn't move it. Also what a
/// dry layout gets, as the math can't answer one.
class _MathBaseline extends SingleChildRenderObjectWidget {
  const _MathBaseline({required super.child});

  @override
  _RenderMathBaseline createRenderObject(BuildContext context) =>
      _RenderMathBaseline();
}

class _RenderMathBaseline extends RenderProxyBox {
  _RenderMeasuredMath? get _math {
    for (RenderObject? box = child; box != null;) {
      if (box is _RenderMeasuredMath) return box;
      box = box is RenderObjectWithChildMixin ? box.child : null;
    }
    return null;
  }

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) =>
      _math?._baseline;

  /// 0 for math not laid out yet, which is 0 tall, and lays out again once
  /// it has one: null has the proxies above ask [RenderBox]'s own, which
  /// throws. Not the scrollable's, which can't answer a dry one.
  @override
  double? computeDryBaseline(
    BoxConstraints constraints,
    TextBaseline baseline,
  ) {
    final math = _math?.._baselineAsked = true;
    return math?._baseline ?? 0;
  }
}

/// An equation selected whole, copying its [source]: the typeset glyphs
/// aren't text a selection can take. A task's circle copies the same way. After Flutter's [SelectableRegion]
/// adapter sample.
class _SelectableMath extends StatefulWidget {
  const _SelectableMath({
    required this.source,
    this.equation,
    required this.child,
  });

  final String source;

  /// What it's a piece of, or all of; null for a task's circle.
  final md.Element? equation;
  final Widget child;

  @override
  State<_SelectableMath> createState() => _SelectableMathState();
}

class _SelectableMathState extends State<_SelectableMath> {
  /// A container of its own, as a text has: [_LineSelection] orders what
  /// registers with it by the tree only when it's a container's State.
  final _container = StaticSelectionContainerDelegate();

  @override
  void dispose() {
    _container.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (SelectionContainer.maybeOf(context) == null) return widget.child;
    return SelectionContainer(
      delegate: _container,
      child: MouseRegion(
        cursor: SystemMouseCursors.text,
        child: _MathSelectable(
          source: widget.source,
          equation: widget.equation,
          registrar: _container,
          child: widget.child,
        ),
      ),
    );
  }
}

class _MathSelectable extends SingleChildRenderObjectWidget {
  const _MathSelectable({
    required this.source,
    required this.equation,
    required this.registrar,
    required super.child,
  });

  final String source;
  final md.Element? equation;
  final SelectionRegistrar registrar;

  @override
  _RenderMathSelectable createRenderObject(BuildContext context) =>
      _RenderMathSelectable(
        source,
        equation,
        DefaultSelectionStyle.of(context).selectionColor!,
        registrar,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderMathSelectable renderObject,
  ) {
    renderObject
      ..source = source
      ..equation = equation
      ..selectionColor = DefaultSelectionStyle.of(context).selectionColor!
      ..registrar = registrar;
  }
}

class _RenderMathSelectable extends RenderProxyBox
    with Selectable, SelectionRegistrant {
  _RenderMathSelectable(
    this.source,
    this.equation,
    this._selectionColor,
    SelectionRegistrar r,
  ) : _geometry = ValueNotifier(_noSelection) {
    registrar = r;
    _geometry.addListener(markNeedsPaint);
  }

  static const _noSelection = SelectionGeometry(
    status: SelectionStatus.none,
    hasContent: true,
  );

  String source;
  md.Element? equation;
  final ValueNotifier<SelectionGeometry> _geometry;

  Color _selectionColor;
  set selectionColor(Color value) {
    if (_selectionColor == value) return;
    _selectionColor = value;
    markNeedsPaint();
  }

  @override
  void addListener(VoidCallback listener) => _geometry.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      _geometry.removeListener(listener);

  @override
  SelectionGeometry get value => _geometry.value;

  @override
  List<Rect> get boundingBoxes => [paintBounds];

  Offset? _start;
  Offset? _end;

  void _updateGeometry() {
    final bounds = Offset.zero & size;
    // As a right-click leaves it: without a point, its menu wouldn't open.
    if (_start != null && _start == _end) {
      final point = SelectionPoint(
        localPosition: bounds.bottomLeft,
        lineHeight: bounds.height,
        handleType: TextSelectionHandleType.collapsed,
      );
      _geometry.value = SelectionGeometry(
        status: SelectionStatus.collapsed,
        hasContent: true,
        startSelectionPoint: point,
        endSelectionPoint: point,
      );
      return;
    }
    if (_start == null ||
        _end == null ||
        bounds.intersect(Rect.fromPoints(_start!, _end!)).isEmpty) {
      _geometry.value = _noSelection;
      return;
    }
    final first = SelectionPoint(
      localPosition: bounds.bottomLeft,
      lineHeight: bounds.height,
      handleType: TextSelectionHandleType.left,
    );
    final second = SelectionPoint(
      localPosition: bounds.bottomRight,
      lineHeight: bounds.height,
      handleType: TextSelectionHandleType.right,
    );
    final reversed = _start!.dy != _end!.dy
        ? _start!.dy > _end!.dy
        : _start!.dx > _end!.dx;
    _geometry.value = SelectionGeometry(
      status: SelectionStatus.uncollapsed,
      hasContent: true,
      startSelectionPoint: reversed ? second : first,
      endSelectionPoint: reversed ? first : second,
      selectionRects: [bounds],
    );
  }

  @override
  SelectionResult dispatchSelectionEvent(SelectionEvent event) {
    var result = SelectionResult.none;
    switch (event) {
      case SelectionEdgeUpdateEvent(:final globalPosition):
        final bounds = Offset.zero & size;
        // A scrollable stands for past its end with an infinite position.
        final point = globalPosition.isInfinite
            ? Offset.infinite
            : globalToLocal(globalPosition);
        final adjusted = SelectionUtils.adjustDragOffset(bounds, point);
        if (event.type == SelectionEventType.startEdgeUpdate) {
          _start = adjusted;
        } else {
          _end = adjusted;
        }
        result = SelectionUtils.getResultBasedOnRect(bounds, point);
      case ClearSelectionEvent():
        _start = _end = null;
      case SelectAllSelectionEvent() ||
          SelectWordSelectionEvent() ||
          SelectParagraphSelectionEvent():
        _start = Offset.zero;
        _end = Offset.infinite;
      case GranularlyExtendSelectionEvent(:final forward, :final isEnd):
        if (_start == null || _end == null) {
          _start = _end = forward ? Offset.zero : Offset.infinite;
        }
        result = _extend(
          forward ? Offset.infinite : Offset.zero,
          forward,
          isEnd,
        );
      case DirectionallyExtendSelectionEvent(
        :final direction,
        :final dx,
        :final isEnd,
      ):
        final x = globalToLocal(Offset(dx, 0)).dx;
        final forward =
            direction == SelectionExtendDirection.forward ||
            direction == SelectionExtendDirection.nextLine;
        if (_start == null || _end == null) {
          _start = _end = forward ? Offset.zero : Offset.infinite;
        }
        final to = switch (direction) {
          SelectionExtendDirection.previousLine => Offset.zero,
          SelectionExtendDirection.backward =>
            x < 0 ? Offset.zero : Offset.infinite,
          SelectionExtendDirection.nextLine => Offset.infinite,
          SelectionExtendDirection.forward =>
            x > size.width ? Offset.infinite : Offset.zero,
        };
        result = _extend(to, forward, isEnd);
      default:
    }
    _updateGeometry();
    return result;
  }

  /// Moves an edge of the selection [to] one end of the equation, passing
  /// the move on when it's there already.
  SelectionResult _extend(Offset to, bool forward, bool isEnd) {
    final at = isEnd ? _end : _start;
    if (isEnd) {
      _end = to;
    } else {
      _start = to;
    }
    if (at != to) return SelectionResult.end;
    return forward ? SelectionResult.next : SelectionResult.previous;
  }

  bool get _selected => value.status == SelectionStatus.uncollapsed;

  @override
  SelectedContent? getSelectedContent() =>
      _selected ? SelectedContent(plainText: source) : null;

  @override
  SelectedContentRange? getSelection() => _selected
      ? const SelectedContentRange(startOffset: 0, endOffset: 1)
      : null;

  @override
  int get contentLength => 1;

  LayerLink? _startHandle;
  LayerLink? _endHandle;

  @override
  void pushHandleLayers(LayerLink? startHandle, LayerLink? endHandle) {
    if (_startHandle == startHandle && _endHandle == endHandle) return;
    _startHandle = startHandle;
    _endHandle = endHandle;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_selected) {
      context.canvas.drawRect(offset & size, Paint()..color = _selectionColor);
    }
    super.paint(context, offset);
    for (final (link, point) in [
      (_startHandle, value.startSelectionPoint),
      (_endHandle, value.endSelectionPoint),
    ]) {
      if (link == null || point == null) continue;
      context.pushLayer(
        LeaderLayer(link: link, offset: offset + point.localPosition),
        (_, _) {},
        Offset.zero,
      );
    }
  }

  @override
  void dispose() {
    _geometry.dispose();
    _startHandle = null;
    _endHandle = null;
    super.dispose();
  }
}

/// A Windows path in running text: up to whitespace, so one with a space
/// in it is found only in a code span.
final _pathInText = RegExp(r'(?<![\w/\\])[A-Za-z]:[\\/][^\s<>"|*?`]*');
final _trailingPunctuation = RegExp(r'''[.,;:!?)\]}'"]+$''');

/// A `:12` or `:12:5` after a path, as tools cite a line.
final _lineSuffix = RegExp(r':\d+(?::\d+)?$');

/// A link's click, which a right-click reads its [target] from.
class _LinkTap extends TapGestureRecognizer {
  _LinkTap(this.target) {
    onTap = () => unawaited(_follow(target));
  }

  final Uri target;
}

/// Opens [target], or shows it in Explorer if [gaiaOpensDirectly] says no.
Future<void> _follow(Uri target) async {
  if (gaiaOpensDirectly(target)) {
    await launchUrl(target, mode: LaunchMode.externalApplication);
    return;
  }
  await _showInFolder(target);
}

Future<void> _showInFolder(Uri target) async {
  // Separate arguments: Dart quotes one with a space whole, which Explorer
  // can't parse.
  await Process.run('explorer', ['/select,', target.toFilePath(windows: true)]);
}

/// Whether a click may open [target] itself: a URL, a folder or a file of a
/// type that doesn't run anything when opened. The agent wrote the link, and
/// opening a program or script runs it, so anything not known to be safe is
/// only shown (§9.5).
bool gaiaOpensDirectly(Uri target) {
  if (target.scheme != 'file') return true;
  final path = target.toFilePath(windows: true);
  return FileSystemEntity.isDirectorySync(path) ||
      _opensDirectly.contains(p.windows.extension(path).toLowerCase());
}

/// Not scripts a default app may run (`.py`, `.js`, `.ps1`), pages (`.html`,
/// `.svg`) or Office files, which can hold macros.
const _opensDirectly = {
  '.txt',
  '.md',
  '.log',
  '.pdf',
  '.png',
  '.jpg',
  '.jpeg',
  '.gif',
  '.webp',
  '.bmp',
  '.json',
  '.yaml',
  '.yml',
  '.toml',
  '.dart',
  '.ts',
  '.tsx',
  '.css',
  '.rs',
  '.go',
  '.java',
  '.kt',
  '.swift',
  '.c',
  '.cpp',
  '.h',
  '.cs',
};

/// What clicking a Markdown link to [href] opens, as [gaiaLinkTarget]. Only a
/// path is unescaped, the parser having escaped its backslashes: a URL's
/// escapes are part of what it asks for. A path that doesn't decode is text.
Uri? gaiaHrefTarget(String href) {
  if (href.toLowerCase().startsWith('http')) return gaiaLinkTarget(href);
  try {
    return gaiaLinkTarget(Uri.decodeFull(href));
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  }
}

/// What clicking [text] opens: an http(s) URL, or a file or folder that
/// exists on this device. Null for anything else, which stays text: the
/// agent wrote it, so no other scheme is followed (§9.5).
Uri? gaiaLinkTarget(String text) {
  final uri = Uri.tryParse(text);
  if (uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty) {
    return uri;
  }
  if (!_pathStart.hasMatch(text)) return null;
  final path = text.replaceFirst(_lineSuffix, '');
  return _exists(path) ? Uri.file(path, windows: true) : null;
}

final _pathStart = RegExp(r'^[A-Za-z]:[\\/]');

/// Whether each path is there, asked again only after [_existenceLife]: a
/// message's blocks are built again as it streams and scrolls, but the agent
/// may create or delete what it named.
final _existence = <String, ({bool exists, DateTime asked})>{};
const _existenceLife = Duration(seconds: 5);

bool _exists(String path) {
  final now = DateTime.now();
  final known = _existence[path];
  if (known != null && now.difference(known.asked) < _existenceLife) {
    return known.exists;
  }
  if (_existence.length > 512) _existence.clear();
  final exists =
      FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound;
  _existence[path] = (exists: exists, asked: now);
  return exists;
}

/// A fenced block of code: highlighted by its language, scrolling sideways
/// rather than wrapping, with its language and a copy button above it.
class GaiaCodeBlock extends StatefulWidget {
  const GaiaCodeBlock({super.key, required this.code, this.language});

  final String code;
  final String? language;

  @override
  State<GaiaCodeBlock> createState() => _GaiaCodeBlockState();
}

class _GaiaCodeBlockState extends State<GaiaCodeBlock> {
  /// Shows a tick for a moment after copying.
  Timer? _copied;

  @override
  void dispose() {
    _copied?.cancel();
    super.dispose();
  }

  void _copy() {
    unawaited(Clipboard.setData(ClipboardData(text: widget.code)));
    _copied?.cancel();
    setState(
      () => _copied = Timer(const Duration(milliseconds: 1500), () {
        if (mounted) setState(() => _copied = null);
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = theme.brightness == Brightness.dark
        ? atomOneDarkTheme
        : atomOneLightTheme;
    final root = palette['root'];
    final base = DefaultTextStyle.of(context).style;
    final style = base.copyWith(
      fontFamily: AppFonts.monoFamily,
      fontSize: (base.fontSize ?? 14) * 0.92,
      color: root?.color,
    );
    final label = style.copyWith(
      fontFamily: AppFonts.family,
      fontSize: style.fontSize! * 0.82,
      color: theme.colorScheme.primary.withValues(alpha: 0.7),
    );
    final language = widget.language;
    final copy = SelectionContainer.disabled(
      child: GaiaButton(
        tooltip: _copied == null ? 'Copy code' : 'Copied',
        icon: _copied == null ? Icons.content_copy : Icons.check,
        size: 28,
        iconSize: 16,
        onPressed: _copy,
      ),
    );
    final body = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.fromLTRB(12, language == null ? 10 : 0, 12, 10),
      child: Text.rich(
        TextSpan(
          style: style,
          children: _highlighted(widget.code, language, palette),
        ),
        softWrap: false,
      ),
    );
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Color.alphaBlend(
          Colors.black.withValues(alpha: 0.35),
          root?.backgroundColor ?? theme.colorScheme.surface,
        ),
        border: Border.all(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.14),
        ),
        borderRadius: BorderRadius.circular(GaiaRadius.row),
      ),
      // Without a language there's no header line: the copy button sits
      // beside the code instead.
      child: language == null
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: body),
                Padding(padding: const EdgeInsets.all(4), child: copy),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 4, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: SelectionContainer.disabled(
                          child: Text(language, style: label),
                        ),
                      ),
                      copy,
                    ],
                  ),
                ),
                body,
              ],
            ),
    );
  }
}

/// [code] coloured by [language]'s grammar; plain without one, or for one
/// the highlighter doesn't know or fails on.
List<TextSpan> _highlighted(
  String code,
  String? language,
  Map<String, TextStyle> palette,
) {
  if (language == null || language.isEmpty) return [TextSpan(text: code)];
  final List<hl.Node> nodes;
  try {
    nodes = hl.highlight.parse(code, language: language).nodes ?? const [];
  } on Object {
    return [TextSpan(text: code)];
  }
  List<TextSpan> walk(List<hl.Node> nodes) => [
    for (final node in nodes)
      TextSpan(
        text: node.value,
        style: palette[node.className],
        children: node.children == null ? null : walk(node.children!),
      ),
  ];
  return walk(nodes);
}

/// A symbol's class, as TeX spaces and breaks math by it.
enum _Atom { ord, bin, rel, open, close, punct }
