part of 'gaia_notch.dart';

/// One row in a [GaiaMenu].
class GaiaMenuItem {
  const GaiaMenuItem({
    required this.label,
    required this.onPressed,
    this.icon,
    this.accented,
    this.detail,
    this.shortcut,
    this.destructive = false,
  });

  final String label;
  final VoidCallback onPressed;
  final IconData? icon;

  /// In the accent right after the label, such as a project's name.
  final String? accented;

  /// Muted text after the label, such as what a command does.
  final String? detail;

  /// Muted, at the row's right, such as Ctrl+C.
  final String? shortcut;

  /// In the error colour, such as Delete.
  final bool destructive;
}

/// Opens a [GaiaMenu] of [items] at [position], in global coordinates, as a
/// right-click does. Any other context menu open closes. Its controller
/// says whether it's still open.
ContextMenuController showGaiaMenu(
  BuildContext context,
  Offset position,
  List<GaiaMenuItem> items, {
  bool drops = false,
}) {
  final menu = ContextMenuController();
  menu.show(
    context: context,
    contextMenuBuilder: (context) => GaiaMenu(
      anchor: position,
      items: items,
      onClose: menu.remove,
      autofocus: true,
      drops: drops,
    ),
  );
  return menu;
}

/// An [EditableText.contextMenuBuilder] for Gaia: [first], the field's own
/// buttons as a [GaiaMenu], then [extra]. With an [onPaste], Paste is always
/// offered and runs it, so it can take what plain text paste can't, such
/// as an image.
Widget gaiaTextMenu(
  BuildContext context,
  EditableTextState state, {
  List<GaiaMenuItem> first = const [],
  List<GaiaMenuItem> extra = const [],
  VoidCallback? onPaste,
}) {
  final items = [
    for (final button in state.contextMenuButtonItems)
      if (onPaste == null || button.type != ContextMenuButtonType.paste)
        _fromButton(context, button),
  ];
  if (onPaste != null && !state.widget.readOnly) {
    // Before Select all, as it would have been.
    final at = state.contextMenuButtonItems
        .where((button) => button.type != ContextMenuButtonType.paste)
        .toList()
        .indexWhere((button) => button.type == ContextMenuButtonType.selectAll);
    items.insert(
      at < 0 ? items.length : at,
      GaiaMenuItem(
        label: 'Paste',
        icon: Icons.content_paste,
        shortcut: 'Ctrl+V',
        onPressed: onPaste,
      ),
    );
  }
  return GaiaMenu(
    anchor: state.contextMenuAnchors.primaryAnchor,
    items: [...first, ...items, ...extra],
    onClose: state.hideToolbar,
  );
}

/// A [SelectionArea.contextMenuBuilder] for Gaia: [gaiaTextMenu]'s, for
/// selectable text that isn't a field, such as a rendered message; [first]
/// and [extra] as there.
Widget gaiaSelectionMenu(
  BuildContext context,
  SelectableRegionState state, {
  List<GaiaMenuItem> first = const [],
  List<GaiaMenuItem> extra = const [],
}) => GaiaMenu(
  anchor: state.contextMenuAnchors.primaryAnchor,
  items: [
    ...first,
    for (final button in state.contextMenuButtonItems)
      _fromButton(
        context,
        button.type == ContextMenuButtonType.copy
            ? button.copyWith(onPressed: () => _copySelection(state, button))
            : button,
      ),
    ...extra,
  ],
  onClose: state.hideToolbar,
);

/// As Ctrl+C does, by the copy of what the text is in, such as a message's,
/// if it has one.
void _copySelection(SelectableRegionState state, ContextMenuButtonItem button) {
  const intent = CopySelectionTextIntent.copy;
  if (Actions.maybeFind<CopySelectionTextIntent>(state.context) == null) {
    return button.onPressed!();
  }
  Actions.invoke(state.context, intent);
  state.hideToolbar();
}

GaiaMenuItem _fromButton(BuildContext context, ContextMenuButtonItem button) {
  final (icon, shortcut) = switch (button.type) {
    ContextMenuButtonType.cut => (Icons.content_cut, 'Ctrl+X'),
    ContextMenuButtonType.copy => (Icons.content_copy, 'Ctrl+C'),
    ContextMenuButtonType.paste => (Icons.content_paste, 'Ctrl+V'),
    ContextMenuButtonType.selectAll => (Icons.select_all, 'Ctrl+A'),
    _ => (null, null),
  };
  return GaiaMenuItem(
    label: AdaptiveTextSelectionToolbar.getButtonLabel(context, button),
    icon: icon,
    shortcut: shortcut,
    onPressed: button.onPressed ?? () {},
  );
}

/// Gaia's right-click menu, in the notch's look: its ring at [anchor],
/// growing on the notch's spring as the rows come in one by one out of a
/// blur. Up and Down or Tab move between rows, Enter or Space picks, Esc or
/// a click outside closes.
class GaiaMenu extends StatefulWidget {
  const GaiaMenu({
    super.key,
    required this.anchor,
    required this.items,
    required this.onClose,
    this.autofocus = false,
    this.drops = false,
  });

  /// Where it opens, in global coordinates; pushed back in from the
  /// window's edges.
  final Offset anchor;
  final List<GaiaMenuItem> items;
  final VoidCallback onClose;

  /// Takes the focus, so the keys work at once, and gives it back on close.
  /// Off for a text field's, which keeps the focus.
  final bool autofocus;

  /// Hung under something, such as a title: with [gaiaLiftMotion] on
  /// [GaiaLiftMotion.lift], it drops into place at its size, whole, rather
  /// than growing out of its corner, and rises back as it closes.
  final bool drops;

  @override
  State<GaiaMenu> createState() => _GaiaMenuState();
}

/// Between the menu and the window's edges.
const _menuMargin = 8.0;

/// How far behind the row above each of a menu's rows starts in: close
/// enough that they come in with the shell rather than after it.
const _menuStagger = Duration(milliseconds: 20);

class _GaiaMenuState extends State<GaiaMenu> with TickerProviderStateMixin {
  /// Fixed as it opens, as its look is.
  late final _drops = widget.drops && gaiaLiftMotion == GaiaLiftMotion.lift;

  /// Runs, linearly, until the last row has settled. Dropping, they're in.
  late final _entrance = AnimationController(
    vsync: this,
    duration: _menuStagger * (widget.items.length - 1) + _springTime,
    value: _drops ? 1 : 0,
  )..forward();

  /// Drops it in, and back up as it closes, from its first measured frame.
  late final _dropping = AnimationController(
    vsync: this,
    duration: GaiaMotion.liftIn,
    reverseDuration: GaiaMotion.liftOut,
  );

  /// Fades it out as it closes.
  late final _shown = AnimationController(
    vsync: this,
    duration: GaiaMotion.quick,
    value: 1,
  );
  var _leaving = false;

  /// Its full size, from its first frame's layout, unseen: its rows are laid
  /// out whole however far it's grown. Placed by that rather than by its
  /// size as it grows, it doesn't shift as it grows into an edge, and it
  /// grows out of the side it's held to.
  Size? _size;
  final _shell = GlobalKey();
  final _grownPart = GlobalKey();
  final _rowsWhole = GlobalKey();

  /// What had the focus when it opened, which gets it back on close.
  FocusNode? _returnFocus;

  @override
  void initState() {
    super.initState();
    // Now, before the menu's own autofocus takes it.
    if (widget.autofocus) _returnFocus = FocusManager.instance.primaryFocus;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final shell = _shell.currentContext?.size;
      final grown = _grownPart.currentContext?.size;
      final rows = _rowsWhole.currentContext?.size;
      if (!mounted || shell == null || grown == null || rows == null) return;
      // The rows whole, in the shell's ring.
      setState(() => _size = rows + (shell - grown as Offset));
      if (_drops) unawaited(_dropping.forward());
    });
  }

  @override
  void dispose() {
    _dropping.dispose();
    _shown.dispose();
    _entrance.dispose();
    super.dispose();
  }

  void _close() {
    if (_leaving) return;
    _leaving = true;
    _returnFocus?.requestFocus();
    (_drops ? _dropping : _shown).reverse().whenCompleteOrCancel(() {
      if (mounted) widget.onClose();
    });
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top + _menuMargin;
    // In the overlay, with nothing giving its text a style: without this,
    // Flutter's fallback underlines it in yellow (BUG-354).
    return Material(
      type: MaterialType.transparency,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          _menuMargin,
          top,
          _menuMargin,
          _menuMargin,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final size = _size;
            final area = constraints.biggest;
            final anchor = widget.anchor - Offset(_menuMargin, top);
            // Down and right of the anchor, as a desktop menu opens; pushed
            // back in from an edge it would cross, and held to that edge.
            // Unmeasured, on its first frame, it's unseen.
            final right = size != null && anchor.dx + size.width > area.width;
            final up = size != null && anchor.dy + size.height > area.height;
            return Stack(
              children: [
                Positioned(
                  left: right ? null : anchor.dx,
                  right: right ? 0 : null,
                  top: up ? null : anchor.dy,
                  bottom: up ? 0 : null,
                  // No bigger than the window, as a menu always was.
                  child: ConstrainedBox(
                    constraints: BoxConstraints.loose(area),
                    child: Opacity(
                      opacity: size == null ? 0 : 1,
                      child: IgnorePointer(
                        ignoring: size == null || _leaving,
                        child: TapRegion(
                          onTapOutside: (_) => _close(),
                          // Out of the side it's held to, nearest the cursor.
                          child: _MenuShell(
                            key: _shell,
                            growFrom: Alignment(right ? 1 : -1, up ? 1 : -1),
                            grownKey: _grownPart,
                            animate: !_drops,
                            lift: _drops ? _dropping : null,
                            drops: true,
                            fade: _shown,
                            child: KeyedSubtree(
                              key: _rowsWhole,
                              child: _rows(context),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _rows(BuildContext context) {
    // Outside the scope, so they're heard while the scope itself has the
    // focus, before Down moves it onto a row.
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _close,
        const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
            FocusManager.instance.primaryFocus?.nextFocus(),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
            FocusManager.instance.primaryFocus?.previousFocus(),
      },
      // A scope of its own, so Tab and the arrows stay among the rows.
      child: FocusScope(
        child: Focus(
          autofocus: widget.autofocus,
          skipTraversal: true,
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 168),
              child: IntrinsicWidth(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (index, item) in widget.items.indexed) ...[
                      if (index > 0) const SizedBox(height: 2),
                      _Entering(
                        entrance: _entrance,
                        delay: _menuStagger * index,
                        leaving: null,
                        leaveDelay: Duration.zero,
                        child: _Pressable(
                          onPressed: () {
                            _close();
                            item.onPressed();
                          },
                          builder: (lit) => _menuRow(context, item, lit),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The composer's `/` palette in a [GaiaMenu]'s look, [width] wide and
/// sliding up out of the composer, its top first. The focus stays in the
/// composer, whose keys move [highlight] and pick.
class GaiaPalette extends StatefulWidget {
  const GaiaPalette({
    super.key,
    required this.items,
    required this.highlight,
    required this.width,
    this.animate = true,
    this.lifts = false,
  });

  final List<GaiaMenuItem> items;

  /// Lit as a hovered row is.
  final int highlight;
  final double width;

  /// Grows in and brings its rows in one by one; false, already open, as
  /// when it takes the side questions' place.
  final bool animate;

  /// Lifts in, whole, rather than growing with its rows one by one.
  final bool lifts;

  @override
  State<GaiaPalette> createState() => _GaiaPaletteState();
}

class _GaiaPaletteState extends State<GaiaPalette>
    with TickerProviderStateMixin {
  /// The rows it opened with come in one by one; any more, as the query
  /// is backspaced, come in with the last of them.
  late final _rowsAtOpen = widget.items.length;
  late final _entrance = AnimationController(
    vsync: this,
    duration: _menuStagger * (_rowsAtOpen - 1) + _springTime,
    value: widget.animate && !widget.lifts ? 0 : 1,
  )..forward();

  /// Lifting in, whole, rather than growing with its rows one by one.
  late final _lifting = AnimationController(
    vsync: this,
    duration: GaiaMotion.liftIn,
    value: widget.animate ? 0 : 1,
  )..forward();

  /// Each row's, by its label, to bring the highlighted one into view.
  final _rows = <String, GlobalKey>{};

  /// For the frame the rows change under the highlight, which then moves at
  /// once: fading, a lit row's light would go with it as it moves, and the
  /// highlight would seem to jump to the row that took its place and back.
  /// A row's hover goes for that frame too: it's the pointer's until the
  /// next, and would light the row that moved out from under it.
  var _snap = false;

  @override
  void didUpdateWidget(GaiaPalette old) {
    super.didUpdateWidget(old);
    if (!listEquals(
      [for (final item in old.items) item.label],
      [for (final item in widget.items) item.label],
    )) {
      _snap = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _snap = false);
      });
    }
    if (old.highlight == widget.highlight) return;
    final up = widget.highlight < old.highlight;
    // Once its row is laid out.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.highlight >= widget.items.length) return;
      final row = _rows[_ids()[widget.highlight]]?.currentContext;
      final box = row?.findRenderObject();
      if (row == null || box == null) return;
      final position = Scrollable.of(row).position;
      // Clear of the edge's fade too, not just inside the edge.
      final target = RenderAbstractViewport.of(box)
          .getOffsetToReveal(
            box,
            up ? 0 : 1,
            rect: box.paintBounds.inflate(kGaiaScrollFade),
          )
          .offset
          .clamp(position.minScrollExtent, position.maxScrollExtent);
      if (up ? target >= position.pixels : target <= position.pixels) return;
      position.animateTo(
        target,
        duration: GaiaMotion.quick,
        curve: GaiaMotion.curve,
      );
    });
  }

  @override
  void dispose() {
    _lifting.dispose();
    _entrance.dispose();
    super.dispose();
  }

  /// Each row's id, for its keys: its text, numbered past the first when
  /// rows read the same, as two projects of one name do.
  List<String> _ids() {
    final seen = <String, int>{};
    final ids = <String>[];
    for (final item in widget.items) {
      final text = '${item.label}${item.accented ?? ''}';
      final n = seen[text] = (seen[text] ?? 0) + 1;
      ids.add(n == 1 ? text : '$text#$n');
    }
    return ids;
  }

  @override
  Widget build(BuildContext context) {
    final ids = _ids();
    _rows.removeWhere((id, _) => !ids.contains(id));
    return _MenuShell(
      growFrom: Alignment.bottomCenter,
      slides: true,
      animate: widget.animate && !widget.lifts,
      lift: widget.lifts ? _lifting : null,
      // Less the ring's edge.
      child: SizedBox(
        width: widget.width - 2,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 240),
          child: GaiaScrollFade(
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(
                context,
              ).copyWith(scrollbars: false),
              child: _rowsList(context, ids),
            ),
          ),
        ),
      ),
    );
  }

  Widget _rowsList(BuildContext context, List<String> ids) =>
      SingleChildScrollView(
        padding: const EdgeInsets.all(6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (index, item) in widget.items.indexed) ...[
              if (index > 0) const SizedBox(height: 2),
              // Keyed, so a row's hover stays with it as the query
              // filters the rows above it.
              KeyedSubtree(
                key: ValueKey(ids[index]),
                child: _Entering(
                  entrance: _entrance,
                  delay: _menuStagger * index.clamp(0, _rowsAtOpen - 1),
                  leaving: null,
                  leaveDelay: Duration.zero,
                  child: KeyedSubtree(
                    key: _rows.putIfAbsent(ids[index], GlobalKey.new),
                    child: _Pressable(
                      onPressed: item.onPressed,
                      builder: (lit) => _menuRow(
                        context,
                        item,
                        (lit && !_snap) || index == widget.highlight,
                        fade: _snap ? Duration.zero : _fade,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      );
}

/// [child] in [decoration], sliding up on the shell's spring from its bottom
/// edge, as a drawer out of what's under it, its contents fading in as it
/// rises. It comes in once, when first built; it takes the full width it's
/// given.
class GaiaGrowIn extends StatefulWidget {
  const GaiaGrowIn({
    super.key,
    required this.decoration,
    required this.child,
    this.above,
    this.animate = true,
    this.leaving = false,
    this.onLeft,
  });

  final BoxDecoration decoration;
  final Widget child;

  /// False: there at once, as it was, rather than coming in.
  final bool animate;

  /// Painted on its top edge, outside it, as wide as it is as it grows.
  final Widget? above;

  /// Slides back down, quicker than it came, then calls [onLeft].
  final bool leaving;
  final VoidCallback? onLeft;

  @override
  State<GaiaGrowIn> createState() => _GaiaGrowInState();
}

class _GaiaGrowInState extends State<GaiaGrowIn> with TickerProviderStateMixin {
  late final _entrance = AnimationController(
    vsync: this,
    duration: _springTime,
    value: widget.animate ? 0 : 1,
  )..forward();
  late final _grown = CurvedAnimation(
    parent: _entrance,
    curve: const _SpringCurve(_shellSpring),
  );
  late final _leave = AnimationController(
    vsync: this,
    duration: GaiaMotion.quick,
  );
  late final _left = CurvedAnimation(parent: _leave, curve: Curves.easeInCubic);

  @override
  void didUpdateWidget(GaiaGrowIn oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.leaving && !oldWidget.leaving) {
      _leave.forward().whenCompleteOrCancel(() {
        if (mounted && widget.leaving) widget.onLeft?.call();
      });
    }
  }

  @override
  void dispose() {
    _left.dispose();
    _leave.dispose();
    _grown.dispose();
    _entrance.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    // Loose, so it can be shorter than it's given while it grows.
    builder: (context, constraints) => Align(
      alignment: Alignment.bottomLeft,
      heightFactor: 1,
      child: AnimatedBuilder(
        animation: Listenable.merge([_grown, _left]),
        builder: (context, contents) => Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              decoration: widget.decoration,
              child: ClipRect(
                child: Align(
                  // Its top first, as though it rose from under its bottom.
                  alignment: Alignment.topCenter,
                  heightFactor:
                      lerpDouble(0.15, 1, _grown.value)! * (1 - _left.value),
                  // Never an empty shell: what it holds shows as it rises.
                  child: Opacity(
                    opacity: (_grown.value * 2).clamp(0.0, 1 - _left.value),
                    child: contents,
                  ),
                ),
              ),
            ),
            if (widget.above case final above?)
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                child: FractionalTranslation(
                  translation: const Offset(0, -1),
                  child: above,
                ),
              ),
          ],
        ),
        child: SizedBox(
          width: constraints.maxWidth - widget.decoration.padding.horizontal,
          child: widget.child,
        ),
      ),
    ),
  );
}

/// [child] at its full size, rising [GaiaMotion.lift] into place as it fades in, and
/// sinking back as it fades out, quicker, before [onLeft]. What sinks below
/// its foot is cut, so it never covers what it sits on. It comes in once,
/// when first built.
class GaiaLiftIn extends StatefulWidget {
  const GaiaLiftIn({
    super.key,
    required this.child,
    this.animate = true,
    this.leaving = false,
    this.onLeft,
  });

  final Widget child;

  /// False: there at once, as it was, rather than coming in.
  final bool animate;
  final bool leaving;
  final VoidCallback? onLeft;

  @override
  State<GaiaLiftIn> createState() => _GaiaLiftInState();
}

class _GaiaLiftInState extends State<GaiaLiftIn>
    with SingleTickerProviderStateMixin {
  late final _shown = AnimationController(
    vsync: this,
    duration: GaiaMotion.liftIn,
    reverseDuration: GaiaMotion.liftOut,
    value: widget.animate ? 0 : 1,
  )..forward();

  @override
  void didUpdateWidget(GaiaLiftIn oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.leaving && !oldWidget.leaving) {
      _shown.reverse().whenCompleteOrCancel(() {
        if (mounted && widget.leaving) widget.onLeft?.call();
      });
    }
  }

  @override
  void dispose() {
    _shown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      clipper: const _AboveFoot(),
      child: AnimatedBuilder(
        animation: _shown,
        builder: (context, child) {
          final lifted = gaiaLifted(_shown);
          return Transform.translate(
            offset: Offset(0, GaiaMotion.lift * (1 - lifted)),
            child: Opacity(opacity: lifted, child: child),
          );
        },
        child: widget.child,
      ),
    );
  }
}

/// Everything over its foot: what lies under it is cut, what rises above
/// it isn't.
class _AboveFoot extends CustomClipper<Rect> {
  const _AboveFoot();

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(-size.width, -size.height, size.width * 2, size.height);

  @override
  bool shouldReclip(_AboveFoot oldClipper) => false;
}

/// A [GaiaMenu]'s panel for a panel of Gaia's own, such as the search's:
/// [child] in its ring, growing out of its middle, or with [lift], lifting
/// in on it as a [_MenuShell] does.
class GaiaPanel extends StatelessWidget {
  const GaiaPanel({super.key, required this.child, this.lift});

  final Widget child;
  final Animation<double>? lift;

  @override
  Widget build(BuildContext context) => _MenuShell(
    growFrom: Alignment.center,
    scales: lift == null,
    animate: lift == null,
    lift: lift,
    child: child,
  );
}

/// A [GaiaMenu]'s panel: [child] in a [GaiaGlowRing] with its shadow,
/// growing on the notch's spring out of its [growFrom] corner, as the
/// notch grows out of its bar.
class _MenuShell extends StatefulWidget {
  const _MenuShell({
    super.key,
    required this.growFrom,
    required this.child,
    this.scales = false,
    this.slides = false,
    this.animate = true,
    this.grownKey,
    this.lift,
    this.drops = false,
    this.fade,
  });

  final Alignment growFrom;
  final Widget child;

  /// Opens at its full width, only its height growing, with its contents'
  /// top first, as a drawer out of what's at its [growFrom] edge.
  final bool slides;

  /// Grows as a whole, its contents with it, rather than its ring opening
  /// over contents already their size.
  final bool scales;

  /// Grows in; false, already grown.
  final bool animate;

  /// On what of [child] shows as it grows, to measure it by.
  final Key? grownKey;

  /// Rather than growing, it rises [GaiaMotion.lift] into place at its size
  /// as this runs from 0 to 1, eased by [gaiaLifted], its frosting, shadow and contents fading in with it.
  /// The frosting fades by its backdrop, as a fade over it would leave
  /// nothing behind it to blur until it ended.
  final Animation<double>? lift;

  /// With [lift], it drops into place from above instead, as from what it
  /// hangs under.
  final bool drops;

  /// Fades it, from 1 to 0, as its frosting, shadow and contents together,
  /// as [lift] does; the frosting by its backdrop.
  final Animation<double>? fade;

  @override
  State<_MenuShell> createState() => _MenuShellState();
}

class _MenuShellState extends State<_MenuShell>
    with SingleTickerProviderStateMixin {
  late final _grow = AnimationController(
    vsync: this,
    duration: _springTime,
    value: widget.animate ? 0 : 1,
  )..forward();
  late final _grown = CurvedAnimation(
    parent: _grow,
    curve: const _SpringCurve(_shellSpring),
  );

  var _hovered = false;

  @override
  void dispose() {
    _grown.dispose();
    _grow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The shell is see-through: its shadow skips what's under it, or it
    // would show through.
    GaiaShadowAround shadow(double shown) => GaiaShadowAround(
      BoxShadow(
        color: Colors.black.withValues(alpha: 0.55 * shown),
        offset: const Offset(0, 12),
        blurRadius: 40,
        spreadRadius: -8,
      ),
      radius: _radius,
    );
    if (widget.lift case final lift?) {
      return MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: AnimatedBuilder(
          animation: lift,
          builder: (context, rows) {
            final lifted = gaiaLifted(lift);
            return Transform.translate(
              offset: Offset(
                0,
                (widget.drops ? -1 : 1) * GaiaMotion.lift * (1 - lifted),
              ),
              child: CustomPaint(
                painter: shadow(lifted),
                child: GaiaGlowRing(
                  radius: _radius,
                  hovered: _hovered,
                  backdrop: lifted,
                  child: Opacity(
                    opacity: lifted,
                    // All of it shows: what's grown is the whole.
                    child: KeyedSubtree(key: widget.grownKey, child: rows!),
                  ),
                ),
              ),
            );
          },
          child: widget.child,
        ),
      );
    }
    final shell = MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedBuilder(
        animation: Listenable.merge([_grow, widget.fade]),
        builder: (context, contents) {
          final shown = widget.fade?.value ?? 1;
          return CustomPaint(
            painter: shadow(_grow.value * shown),
            child: GaiaGlowRing(
              radius: _radius,
              hovered: _hovered,
              backdrop: shown,
              child: widget.fade == null
                  ? contents!
                  : Opacity(opacity: shown, child: contents),
            ),
          );
        },
        child: widget.scales
            ? widget.child
            : AnimatedBuilder(
                animation: _grown,
                builder: (context, rows) => Align(
                  key: widget.grownKey,
                  alignment: widget.slides
                      ? Alignment.topCenter
                      : widget.growFrom,
                  widthFactor: widget.slides
                      ? 1
                      : lerpDouble(0.5, 1, _grown.value),
                  heightFactor: lerpDouble(0.15, 1, _grown.value),
                  child: rows,
                ),
                child: widget.child,
              ),
      ),
    );
    if (!widget.scales) return shell;
    return AnimatedBuilder(
      animation: _grown,
      builder: (context, shell) => Transform.scale(
        scale: lerpDouble(0.5, 1, _grown.value),
        alignment: widget.growFrom,
        child: shell,
      ),
      child: shell,
    );
  }
}

Widget _menuRow(
  BuildContext context,
  GaiaMenuItem item,
  bool lit, {
  Duration fade = _fade,
}) {
  final error = Theme.of(context).colorScheme.error;
  final color = item.destructive
      ? error
      : lit
      ? Colors.white
      : _dim;
  return AnimatedContainer(
    duration: fade,
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
    decoration: BoxDecoration(
      color: item.destructive
          ? error.withValues(alpha: lit ? 0.12 : 0)
          : Colors.white.withValues(alpha: lit ? 0.05 : 0),
      borderRadius: BorderRadius.circular(GaiaRadius.chip),
    ),
    child: Row(
      children: [
        if (item.icon case final icon?) ...[
          Icon(icon, size: 16, color: item.destructive || lit ? color : _muted),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(text: item.label),
                if (item.accented case final accented?)
                  TextSpan(
                    text: accented,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.primary,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                if (item.detail case final detail?)
                  TextSpan(
                    text: '  $detail',
                    style: const TextStyle(color: _muted),
                  ),
              ],
            ),
            style: _textStyle.copyWith(color: color),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (item.shortcut case final shortcut?) ...[
          const SizedBox(width: 24),
          Text(shortcut, style: _triggerStyle.copyWith(color: _muted)),
        ],
      ],
    ),
  );
}
