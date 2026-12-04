import 'package:flutter/material.dart';
import 'package:voyager/core/layout/window_size_class.dart';
import 'package:voyager/core/text/prose_editing_controller.dart';
import 'package:voyager/core/text/prose_text_span.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/vim/vim_enabled_scope.dart';
import 'package:voyager/core/vim/vim_text_overlay.dart';
import 'package:voyager/core/vim/vim_text_scope.dart';
import 'package:voyager/core/motion/motion.dart';
import 'package:voyager/core/widgets/field_hint_style.dart';
import 'package:voyager/core/widgets/field_scroll_padding.dart';
import 'package:voyager/core/widgets/spell_check_field_support.dart';
import 'package:voyager/core/widgets/spell_check_squiggle_layer.dart';
import 'package:voyager/features/shell/shell_back_interceptor.dart';

/// Content padding the note field renders with — spelled out explicitly,
/// rather than left for Flutter's InputDecorator to compute implicitly, so
/// [SpellCheckSquiggleLayer]'s overlay can derive the exact same geometry and
/// stay pixel-aligned with the real text.
///
/// The field carries the theme's outline border (an `InputDecoration.border`
/// of [InputBorder.none] would not suppress it — the theme's state-specific
/// `enabledBorder`/`focusedBorder` win), so these insets are measured from
/// that outline: the horizontal ones are short by the input gap InputDecorator
/// adds for it (see [withInputGap]), leaving the text 10px in from the stroke
/// on every side.
const _kNoteFieldContentPadding = EdgeInsets.fromLTRB(6, 10, 6, 10);

/// The Dream Journal's collapsible scratchpad: a corner "sticky note" that
/// peeks from the bottom-right and expands into a small note-taking card on
/// tap.
class DreamStickyNote extends StatefulWidget {
  const DreamStickyNote({
    super.key,
    required this.controller,
    required this.onChanged,
    this.focusNode,
    this.accentColor,
  });

  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final FocusNode? focusNode;
  final Color? accentColor;

  /// Where the note sits in its [Stack], so a dream's image fan can sit just
  /// left of the collapsed note rather than under it.
  static const edgeInset = 20.0;
  static const besideInset = edgeInset + _DreamStickyNoteState._peekSize + 8;

  /// How far up from the bottom the collapsed note reaches, so a body it
  /// floats over can scroll its last line out from beneath it.
  static const collapsedReach = edgeInset + _DreamStickyNoteState._peekSize;

  @override
  State<DreamStickyNote> createState() => _DreamStickyNoteState();
}

class _DreamStickyNoteState extends State<DreamStickyNote>
    with SingleTickerProviderStateMixin {
  static const _peekSize = 56.0;
  static const _expandedWidth = 280.0;
  static const _expandedHeight = 220.0;

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
  );
  var _expanded = false;

  /// Opening the note is a request to write in it — unless the user is
  /// already typing in another field, which keeps the caret (BUG-062). Read
  /// by the field when it is built, half way through the opening animation,
  /// so a note closed before then leaves no focus request behind.
  var _focusNoteOnOpen = false;

  /// Lets Android Back close the open note before it leaves the editor
  /// (BUG-437). Registered only while the note is open.
  VoidCallback? _removeBackInterceptor;

  @override
  void dispose() {
    _removeBackInterceptor?.call();
    _controller.dispose();
    super.dispose();
  }

  bool _handleSystemBack() {
    if (!mounted || !_expanded) return false;
    // The page stays mounted while other sections show.
    if (!TickerMode.getValuesNotifier(context).value.enabled) return false;
    _toggleExpanded();
    return true;
  }

  void _toggleExpanded() {
    setState(() {
      _expanded = !_expanded;
      // At phone width the open note covers the body, so typing on into the
      // hidden body made no sense (BUG-435): the note takes the caret there.
      _focusNoteOnOpen =
          _expanded && (context.isCompactWidth || !_textFieldHasFocus());
    });
    _removeBackInterceptor?.call();
    _removeBackInterceptor = _expanded
        ? ShellBackInterceptors.instance.register(_handleSystemBack)
        : null;
    if (_expanded) {
      _controller.forward();
    } else {
      // The field goes once the card has shrunk, but its node kept the focus,
      // so the page went on treating the note as being typed in and never
      // showed it a note from another device (BUG-239).
      if (widget.focusNode?.hasFocus ?? false) widget.focusNode!.unfocus();
      _controller.reverse();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = widget.accentColor ?? theme.colorScheme.primary;
    final reduced = VoyagerMotion.reduced(context);
    final curved = CurvedAnimation(
      parent: _controller,
      curve: reduced ? Curves.easeOut : VoyagerSpring.drawerCurve,
      reverseCurve: Curves.easeIn,
    );

    return Positioned(
      // With the keyboard up on a short screen the editor is shorter than the
      // open card, which rose under the top bar or off the screen (BUG-436).
      // Given the editor's whole height, the card gives up its bottom inset
      // and then its height to stay inside it.
      top: 0,
      right: DreamStickyNote.edgeInset,
      bottom: 0,
      child: LayoutBuilder(
        builder: (context, constraints) => Align(
          alignment: Alignment.bottomRight,
          // Counts as part of the text fields for taps, so opening or closing the
          // note doesn't blur the body (or title) the user is typing in.
          child: TextFieldTapRegion(
            child: AnimatedBuilder(
              animation: curved,
              builder: (context, _) {
                final t = curved.value;
                final width = lerpDouble(_peekSize, _expandedWidth, t);
                final room = constraints.maxHeight;
                final full = lerpDouble(_peekSize, _expandedHeight, t);
                final height = full < room ? full : room;
                final bottomGap = (room - height).clamp(
                  0.0,
                  DreamStickyNote.edgeInset,
                );
                final contentOpacity = ((t - 0.5) / 0.5).clamp(0.0, 1.0);
                return Padding(
                  padding: EdgeInsets.only(bottom: bottomGap),
                  child: Material(
                    elevation: 3 + 5 * t,
                    color: Color.lerp(
                      theme.colorScheme.surfaceContainerHighest,
                      theme.colorScheme.surface,
                      t,
                    ),
                    shadowColor: VoyagerColors.of(
                      context,
                    ).shadow.withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(14),
                    // Material clips nothing by default, so note text scrolling
                    // through the field's viewport painted straight over the card's
                    // rounded top corners instead of disappearing behind them.
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: _expanded ? null : _toggleExpanded,
                      child: SizedBox(
                        width: width,
                        height: height,
                        child: contentOpacity <= 0
                            ? _StickyNoteCorner(color: accent)
                            : Opacity(
                                opacity: contentOpacity,
                                child: _StickyNoteContents(
                                  controller: widget.controller,
                                  onChanged: widget.onChanged,
                                  focusNode: widget.focusNode,
                                  accentColor: accent,
                                  focusOnOpen: _focusNoteOnOpen,
                                  focusOverOtherField: context.isCompactWidth,
                                  onClose: _toggleExpanded,
                                ),
                              ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  double lerpDouble(double a, double b, double t) => a + (b - a) * t;

  static bool _textFieldHasFocus() =>
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorStateOfType<EditableTextState>() !=
      null;
}

/// The peeking corner sliver — a hint of the note before the user taps it.
///
/// Drawn in the page accent rather than the usual muted on-surface tone: it
/// floats over the dream body's text field, where the muted shade was close
/// enough to the field's own text colour that the icon disappeared into it.
class _StickyNoteCorner extends StatelessWidget {
  const _StickyNoteCorner({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Icon(Icons.sticky_note_2_outlined, size: 22, color: color),
    );
  }
}

class _StickyNoteContents extends StatefulWidget {
  const _StickyNoteContents({
    required this.controller,
    required this.onChanged,
    required this.accentColor,
    required this.onClose,
    required this.focusOnOpen,
    required this.focusOverOtherField,
    this.focusNode,
  });

  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final Color accentColor;
  final VoidCallback onClose;
  final bool focusOnOpen;

  /// Takes the caret on open even from another field (phone width).
  final bool focusOverOtherField;
  final FocusNode? focusNode;

  @override
  State<_StickyNoteContents> createState() => _StickyNoteContentsState();
}

class _StickyNoteContentsState extends State<_StickyNoteContents> {
  FocusNode? _ownedFocusNode;
  final GlobalKey<State<TextField>> _fieldKey = GlobalKey();
  late final ScrollController _scrollController = ScrollController();

  FocusNode get _focusNode => widget.focusNode ?? _ownedFocusNode!;

  /// This note is a multiline prose body, so emphasis is always on here — the
  /// field is built from a raw [TextField] rather than one of the shared
  /// widgets, so it does its own wrapping (EMPHASIS_FORMATTING.md §5.2).
  late ProseEditingController _prose;

  @override
  void initState() {
    super.initState();
    if (widget.focusNode == null) {
      _ownedFocusNode = FocusNode();
    }
    _prose = ProseEditingController(
      source: widget.controller,
      focusNode: _focusNode,
    );
    // Not in the tree until this build; the node takes the focus as it joins.
    // Checked again here: a click into the body while the card was opening
    // keeps the caret there.
    if (widget.focusOnOpen &&
        (widget.focusOverOtherField ||
            !_DreamStickyNoteState._textFieldHasFocus())) {
      _focusNode.requestFocus();
    }
  }

  @override
  void didUpdateWidget(covariant _StickyNoteContents oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Reopened before closing got far enough to remove the field.
    if (widget.focusOnOpen && !oldWidget.focusOnOpen) {
      _focusNode.requestFocus();
    }
    if (oldWidget.controller != widget.controller ||
        oldWidget.focusNode != widget.focusNode) {
      _prose.dispose();
      _prose = ProseEditingController(
        source: widget.controller,
        focusNode: _focusNode,
      );
    }
  }

  @override
  void dispose() {
    // Before the focus node it listens to, and never the caller's controller.
    _prose.dispose();
    _ownedFocusNode?.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final textStyle = withSquiggleRoom(
      theme.textTheme.bodySmall ?? const TextStyle(),
    );
    final emphasisTheme = ProseEmphasisTheme.of(
      theme.colorScheme,
      theme.colorScheme.primary,
    );
    _prose.emphasis = emphasisTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Dream notes',
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Close',
                icon: const Icon(Icons.close, size: 18),
                visualDensity: VisualDensity.compact,
                onPressed: widget.onClose,
              ),
            ],
          ),
          Expanded(
            // The header's trailing padding is cut short to let the close
            // button's own hit-box padding reach the card edge; the field's
            // outline is a visible box, so it makes that gap up here and sits
            // evenly inset on both sides.
            child: Padding(
              padding: const EdgeInsets.only(right: 8),
              child: VimTextScope(
                enabled: VimEnabledScope.of(context) && vimSuitsField(),
                controller: widget.controller,
                multiline: true,
                proseEmphasis: true,
                builder: (context, vim) {
                  const hintText =
                      'Jot a quick note to jog your memory later...';
                  final overlayPadding = vimOverlayPadding(
                    contentPadding: _kNoteFieldContentPadding,
                    density: theme.visualDensity,
                    cursorWidth: vim.overlayCaretWidth,
                    outlineGap: true,
                  );
                  return VimOverlayHost(
                    session: vim.session,
                    snippetSession: vim.snippetSession,
                    autocorrectSession: vim.autocorrectSession,
                    overlayPaintsSelection: vim.overlayPaintsSelection,
                    spanBuilder: _prose.overlaySpan,
                    highlightFill: emphasisTheme.highlightColor,
                    controller: _prose,
                    focusNode: _focusNode,
                    style: textStyle,
                    accentColor: theme.colorScheme.primary,
                    overlayPadding: overlayPadding,
                    scrollController: _scrollController,
                    hintText: hintText,
                    fit: StackFit.expand,
                    underlay: SpellCheckSquiggleLayer(
                      spanBuilder: _prose.overlaySpan,
                      controller: _prose,
                      focusNode: _focusNode,
                      style: textStyle,
                      scrollController: _scrollController,
                      suppressActiveWord: vim.suppressSpellcheckActiveWord,
                    ),
                    child: wrapWithSecondaryTapWordSelect(
                      fieldKey: _fieldKey,
                      child: TextField(
                        key: _fieldKey,
                        controller: _prose,
                        focusNode: _focusNode,
                        scrollController: _scrollController,
                        onChanged: widget.onChanged,
                        cursorColor: vim.overlayCaretColor(
                          theme.colorScheme.primary,
                        ),
                        cursorWidth: vim.overlayCaretWidth,
                        undoController: vim.undoController,
                        maxLines: null,
                        expands: true,
                        scrollPadding: kVoyagerFieldScrollPadding,
                        scrollPhysics: const VoyagerFieldScrollPhysics(),
                        // Clipped at the border by [VimOverlayHost] instead.
                        clipBehavior: Clip.none,
                        contextMenuBuilder: voyagerTextContextMenuBuilder(
                          context,
                          snippetsAllowed: vim.snippetsAllowed,
                          spellcheckAllowed: true,
                          autocorrectSession: vim.autocorrectSession,
                        ),
                        spellCheckConfiguration:
                            const SpellCheckConfiguration.disabled(),
                        textAlignVertical: TextAlignVertical.top,
                        style: textStyle,
                        decoration: InputDecoration(
                          isDense: true,
                          contentPadding: _kNoteFieldContentPadding,
                          hintText: hintText,
                          // Matched to the field's own text metrics — see
                          // [fieldHintStyle]. The theme's hint is a `bodyMedium`
                          // with a lower baseline than this `bodySmall` text, and
                          // InputDecorator baseline-aligns the input to whichever
                          // of the two sits lower — pushing the real glyphs a
                          // couple of pixels below where this field's overlays
                          // (the Vim block caret, the squiggles) compute them.
                          hintStyle: fieldHintStyle(context, textStyle),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
