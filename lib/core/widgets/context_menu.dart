import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:voyager/core/motion/motion.dart';
import 'package:voyager/core/platform/platform_info.dart';
import 'package:voyager/core/theme/voyager_menu_theme.dart';
import 'package:voyager/core/widgets/glass_button.dart';
import 'package:voyager/core/widgets/glass_surface.dart';
import 'package:voyager/features/shell/shell_back_interceptor.dart';

// ---------------------------------------------------------------------------
// Public API
// ---------------------------------------------------------------------------

/// A single item in a [ContextMenuRegion].
///
/// Provide [children] to turn the item into a submenu parent: hovering (or
/// clicking) it opens a flyout listing the children to the side.
class ContextMenuItem {
  const ContextMenuItem({
    required this.label,
    this.icon,
    this.leading,
    this.trailing,
    this.isDestructive = false,
    this.onTap,
    this.enabled = true,
    this.children,
  });

  final String label;
  final IconData? icon;

  /// Optional widget rendered in the leading (icon) slot. Overrides [icon].
  final Widget? leading;

  /// Optional widget rendered on the trailing edge (e.g. a checkmark). When the
  /// item [hasChildren] and no [trailing] is given, a submenu caret is shown.
  final Widget? trailing;

  final bool isDestructive;
  final bool enabled;

  /// Called when the item is tapped. If null (and the item has no [children]),
  /// the item is rendered as disabled.
  final VoidCallback? onTap;

  /// Submenu items. When non-empty this item becomes a submenu parent and its
  /// own [onTap] is ignored (tapping/hovering opens the flyout instead).
  final List<ContextMenuItem>? children;

  bool get hasChildren => children != null && children!.isNotEmpty;
}

/// Wraps [child] so that right-clicking anywhere inside it opens a context
/// menu anchored to the pointer position. On a touch screen a long press opens
/// the same menu (BUG-395) — except under a [ReorderableDelayedDragStartListener],
/// whose long press lifts the row into a drag.
///
/// The menu is inserted directly into the nearest [Overlay] — it does NOT
/// use [showMenu] or the Navigator, so it cannot cause the modal-barrier focus
/// lock that occurs on Windows.
///
/// Example:
/// ```dart
/// ContextMenuRegion(
///   items: [
///     ContextMenuItem(label: 'Edit', icon: PhosphorIconsRegular.pencil, onTap: _edit),
///     ContextMenuItem(
///       label: 'Move to',
///       icon: PhosphorIconsRegular.folder,
///       children: [
///         ContextMenuItem(label: 'Work', onTap: () => _move('work')),
///         ContextMenuItem(label: 'Personal', onTap: () => _move('personal')),
///       ],
///     ),
///     ContextMenuItem(label: 'Delete', icon: PhosphorIconsRegular.trash,
///                     isDestructive: true, onTap: _delete),
///   ],
///   child: MyWidget(),
/// )
/// ```
class ContextMenuRegion extends StatefulWidget {
  const ContextMenuRegion({
    super.key,
    required this.child,
    this.items,
    this.itemsBuilder,
    this.dismissDistance = 220.0,
    this.onClosed,
  }) : assert(
         (items == null) != (itemsBuilder == null),
         'Provide exactly one of items or itemsBuilder',
       );

  final Widget child;

  /// The menu's entries, built eagerly by the caller.
  final List<ContextMenuItem>? items;

  /// Builds the menu's entries when it is actually opened, instead of on
  /// every rebuild of the widget wrapping [child]. Worth preferring for rows
  /// in a long list: the entries are only ever looked at on right-click, but
  /// building them eagerly allocates the whole menu — icons, submenu children,
  /// one entry per move-to-list target — for every row on screen every time
  /// that list rebuilds.
  final ValueGetter<List<ContextMenuItem>>? itemsBuilder;

  final double dismissDistance;

  /// Called when an open menu goes away — dismissed, or an item picked — but
  /// not when the region is disposed with it open.
  final VoidCallback? onClosed;

  @override
  ContextMenuRegionState createState() => ContextMenuRegionState();
}

/// Public so a region can also be opened by something other than a
/// right-click — a hover-revealed "⋯" affordance, say, which needs the same
/// menu the right-click gives rather than a lookalike built somewhere else.
/// Reach it with a `GlobalKey<ContextMenuRegionState>` on the region.
class ContextMenuRegionState extends State<ContextMenuRegion> {
  OverlayEntry? _menuEntry;

  /// Lets Android Back close the menu, which is an overlay entry rather than
  /// a route, before it leaves the page under it (BUG-447).
  VoidCallback? _removeBackInterceptor;

  /// The same for a menu opened inside a dialog, whose route takes Back
  /// before the shell's interceptors hear it: Back closed the menu and the
  /// dialog under it at once.
  ({ModalRoute<Object?> route, _MenuPopEntry entry})? _dialogPopEntry;

  /// Opens this region's menu anchored to [globalPosition], exactly as a
  /// right-click at that point would.
  void openMenuAt(Offset globalPosition) =>
      _openMenu(Rect.fromPoints(globalPosition, globalPosition));

  /// Opens this region's menu under [globalRect], a button's, from its left
  /// edge; where that runs off the screen, ending at its right edge instead,
  /// or above it.
  void openMenuUnder(Rect globalRect) => _openMenu(globalRect);

  /// Whether this region's menu is on screen.
  bool get isMenuOpen => _menuEntry != null;

  /// Closes this region's menu, if it is open. For a route over the page
  /// whose own Back handling would otherwise run first.
  void closeMenu() => _closeMenu();

  /// On a touch screen — a phone, or anywhere a long press opened it — a tap
  /// outside the menu only closes it. Under a mouse the click also lands on
  /// what it hit, as a desktop menu's does.
  void _openMenu(Rect anchor, {bool byTouch = false}) {
    _closeMenu();
    final items = widget.items ?? widget.itemsBuilder!();
    final entry = OverlayEntry(
      builder: (ctx) => _ContextMenuOverlay(
        anchor: anchor,
        items: items,
        dismissDistance: widget.dismissDistance,
        swallowsOutsideTap: byTouch || isAndroid,
        onDismiss: _closeMenu,
        capturedThemes: InheritedTheme.capture(
          from: context,
          to: Overlay.of(context, rootOverlay: true).context,
        ),
      ),
    );
    _menuEntry = entry;
    Overlay.of(context, rootOverlay: true).insert(entry);
    _removeBackInterceptor = ShellBackInterceptors.instance.register(() {
      _closeMenu();
      return true;
    });
    final route = ModalRoute.of(context);
    if (route is PopupRoute<Object?>) {
      final popEntry = _MenuPopEntry(_closeMenu);
      route.registerPopEntry(popEntry);
      _dialogPopEntry = (route: route, entry: popEntry);
    }
  }

  void _closeMenu() {
    final entry = _menuEntry;
    if (entry == null) return;
    _menuEntry = null;
    _removeBackInterceptor?.call();
    _removeBackInterceptor = null;
    _removeDialogPopEntry();
    entry.remove();
    widget.onClosed?.call();
  }

  void _removeDialogPopEntry() {
    final popEntry = _dialogPopEntry;
    _dialogPopEntry = null;
    popEntry?.route.unregisterPopEntry(popEntry.entry);
    popEntry?.entry.canPopNotifier.dispose();
  }

  @override
  void dispose() {
    _removeBackInterceptor?.call();
    _removeDialogPopEntry();
    _menuEntry?.remove();
    _menuEntry = null;
    super.dispose();
  }

  static const _touchDevices = {
    PointerDeviceKind.touch,
    PointerDeviceKind.stylus,
    PointerDeviceKind.invertedStylus,
  };

  @override
  Widget build(BuildContext context) {
    final region = GestureDetector(
      onSecondaryTapUp: (details) => openMenuAt(details.globalPosition),
      behavior: HitTestBehavior.translucent,
      // Its semantics are a plain tap that does nothing, which set an
      // unlabelled button around every row (BUG-803).
      excludeFromSemantics: true,
      child: widget.child,
    );
    // This recognizer sits deeper than the listener's and so would win the
    // long press from it, and the row could no longer be reordered.
    if (context
            .findAncestorWidgetOfExactType<
              ReorderableDelayedDragStartListener
            >() !=
        null) {
      return region;
    }
    return GestureDetector(
      supportedDevices: _touchDevices,
      onLongPressStart: (details) {
        Feedback.forLongPress(context);
        final at = details.globalPosition;
        _openMenu(Rect.fromPoints(at, at), byTouch: true);
      },
      behavior: HitTestBehavior.translucent,
      child: region,
    );
  }
}

/// Holds a dialog open while its menu is up, and closes the menu on Back.
class _MenuPopEntry extends PopEntry<Object?> {
  _MenuPopEntry(this.onBack);

  final VoidCallback onBack;

  @override
  final ValueNotifier<bool> canPopNotifier = ValueNotifier(false);

  @override
  void onPopInvokedWithResult(bool didPop, Object? result) {
    // After the route has finished telling its pop entries: closing the menu
    // takes this one off the list being walked.
    if (!didPop) scheduleMicrotask(onBack);
  }
}

/// A "⋯" button opening this menu of [items] under itself, for a row whose
/// actions have nothing else to right-click on.
class ContextMenuButton extends StatefulWidget {
  const ContextMenuButton({
    super.key,
    required this.items,
    this.enabled = true,
  });

  final List<ContextMenuItem> items;
  final bool enabled;

  @override
  State<ContextMenuButton> createState() => _ContextMenuButtonState();
}

class _ContextMenuButtonState extends State<ContextMenuButton> {
  final _menuKey = GlobalKey<ContextMenuRegionState>();

  void _open() {
    final menu = _menuKey.currentState;
    // A second click on the button closes its menu.
    if (menu?._menuEntry != null) return menu!._closeMenu();
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return;
    menu?.openMenuUnder(box.localToGlobal(Offset.zero) & box.size);
  }

  @override
  Widget build(BuildContext context) {
    return ContextMenuRegion(
      key: _menuKey,
      items: widget.items,
      child: GlassButton(
        dense: true,
        enabled: widget.enabled,
        tooltip: 'More',
        onPressed: _open,
        icon: const Icon(PhosphorIconsRegular.dotsThree, size: 18),
      ),
    );
  }
}

int _openContextMenus = 0;

/// Whether a right-click menu is on screen anywhere in the app.
///
/// The menu is an [OverlayEntry], not a route, so a page's route stays current
/// under it. Every [HardwareKeyboard] handler hears the Esc that closes it, so
/// one whose key would also act on the page — leaving it, say — consults
/// this, as it does `mediaLightboxIsOpen`. The count drops as the menu
/// unmounts, a frame after that Esc, so every handler of the keypress still
/// reads it open, whichever order they run in.
bool get contextMenuIsOpen => _openContextMenus > 0;

// ---------------------------------------------------------------------------
// Internal overlay widget
// ---------------------------------------------------------------------------

class _ContextMenuOverlay extends StatefulWidget {
  const _ContextMenuOverlay({
    required this.anchor,
    required this.items,
    required this.dismissDistance,
    required this.swallowsOutsideTap,
    required this.onDismiss,
    required this.capturedThemes,
  });

  /// What the menu hangs from: a point, for a right-click, or a button.
  final Rect anchor;
  final List<ContextMenuItem> items;
  final double dismissDistance;

  /// Whether a tap outside the menu stops at its barrier rather than also
  /// reaching the control under it (BUG-774).
  final bool swallowsOutsideTap;

  /// Called SYNCHRONOUSLY when the menu should be removed from the overlay.
  final VoidCallback onDismiss;
  final CapturedThemes capturedThemes;

  @override
  State<_ContextMenuOverlay> createState() => _ContextMenuOverlayState();
}

class _ContextMenuOverlayState extends State<_ContextMenuOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late Animation<double> _anim;
  final GlobalKey _menuKey = GlobalKey();
  final GlobalKey _submenuKey = GlobalKey();

  int? _hoveredIndex;
  int? _hoveredSubIndex;

  // Which root item's submenu is currently open (null = none) and the global
  // rect of that parent tile, used to anchor the flyout.
  int? _openSubmenuIndex;
  Rect? _submenuAnchor;

  // GlobalKeys for the root tiles so their on-screen rect can be measured when
  // a submenu opens.
  final Map<int, GlobalKey> _itemKeys = {};

  GlobalKey _keyFor(int index) =>
      _itemKeys.putIfAbsent(index, () => GlobalKey());

  static const double _minWidth = 190.0;
  static const double _radius = 12.0;
  static const double _verticalPadding = 6.0;

  @override
  void initState() {
    super.initState();
    _openContextMenus++;
    // Ahead of the focus tree rather than in it: the page under the menu keeps
    // focus — a field its caret and selection — yet the menu's keys stop here,
    // so nothing on the page, a dialog's or a viewer's own Esc, acts on them
    // too.
    FocusManager.instance.addEarlyKeyEventHandler(_handleKey);
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    );
    // Placeholder until didChangeDependencies runs (inherited-widget lookups
    // like MediaQuery aren't safe to make in initState).
    _anim = _controller;
    _controller.forward();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = VoyagerMotion.reduced(context);
    _anim = CurvedAnimation(
      parent: _controller,
      curve: reduced ? Curves.easeOut : VoyagerSpring.drawerCurve,
    );
  }

  @override
  void dispose() {
    _openContextMenus--;
    FocusManager.instance.removeEarlyKeyEventHandler(_handleKey);
    _controller.dispose();
    super.dispose();
  }

  static final _menuKeys = {
    LogicalKeyboardKey.escape,
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.space,
  };

  static bool _selectable(ContextMenuItem item) =>
      item.enabled && (item.onTap != null || item.hasChildren);

  /// The next selectable index in [items] after [from] going [step], wrapping;
  /// from null, the first one going down or the last going up.
  static int? _step(List<ContextMenuItem> items, int? from, int step) {
    for (var n = 1; n <= items.length; n++) {
      final i =
          ((from ?? (step > 0 ? -1 : items.length)) + step * n) % items.length;
      if (_selectable(items[i])) return i;
    }
    return null;
  }

  /// Arrows move through the menu, Right or Enter opens a submenu, Left backs
  /// out of it, Enter or Space picks, Esc closes. Ups and repeats of those
  /// keys stop here too, so the page hears none of them.
  KeyEventResult _handleKey(KeyEvent event) {
    final key = event.logicalKey;
    if (!_menuKeys.contains(key)) return KeyEventResult.ignored;
    final arrow =
        key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown;
    if (event is KeyUpEvent || (event is KeyRepeatEvent && !arrow)) {
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      _dismiss();
      return KeyEventResult.handled;
    }
    final parent = _openSubmenuIndex;
    final inSubmenu = parent != null && _hoveredSubIndex != null;
    final items = inSubmenu ? widget.items[parent].children! : widget.items;
    final current = inSubmenu ? _hoveredSubIndex : _hoveredIndex;
    final item = current == null ? null : items[current];
    if (arrow) {
      final next = _step(
        items,
        current,
        key == LogicalKeyboardKey.arrowDown ? 1 : -1,
      );
      setState(() {
        if (inSubmenu) {
          _hoveredSubIndex = next;
        } else {
          _hoveredIndex = next;
          _openSubmenuIndex = null;
          _submenuAnchor = null;
        }
      });
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      if (inSubmenu) {
        setState(() {
          _hoveredIndex = parent;
          _hoveredSubIndex = null;
          _openSubmenuIndex = null;
          _submenuAnchor = null;
        });
      }
    } else if (item != null && _selectable(item)) {
      if (item.hasChildren) {
        if (!inSubmenu) {
          setState(() {
            _openSubmenuIndex = current;
            _submenuAnchor = _rectForKey(_keyFor(current!));
            _hoveredSubIndex = _step(item.children!, null, 1);
          });
        }
      } else if (key != LogicalKeyboardKey.arrowRight) {
        _handleItemTap(item);
      }
    }
    return KeyEventResult.handled;
  }

  /// Dismiss the menu SYNCHRONOUSLY — removes the overlay entry immediately
  /// so no click-blocking barrier lingers.  The entrance animation plays but
  /// there is no exit animation; instant removal feels snappy.
  void _dismiss() {
    widget.onDismiss();
  }

  Rect? _rectForKey(GlobalKey key) {
    final box = key.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  double _distanceToRect(GlobalKey key, Offset point) {
    final rect = _rectForKey(key);
    if (rect == null) return double.infinity;
    final dx = point.dx < rect.left
        ? rect.left - point.dx
        : (point.dx > rect.right ? point.dx - rect.right : 0.0);
    final dy = point.dy < rect.top
        ? rect.top - point.dy
        : (point.dy > rect.bottom ? point.dy - rect.bottom : 0.0);
    return math.sqrt(dx * dx + dy * dy);
  }

  void _handlePointerMove(PointerEvent event) {
    // Dismiss only when the pointer strays far from BOTH menu panels — measured
    // from the panel edges (not the original anchor) so tall/wide menus and
    // open submenus don't dismiss while the pointer is still traversing them.
    final gap = math.min(
      _distanceToRect(_menuKey, event.position),
      _distanceToRect(_submenuKey, event.position),
    );
    if (gap > widget.dismissDistance) {
      _dismiss();
    }
  }

  bool _isInsideKey(GlobalKey key, Offset globalPosition) {
    final box = key.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return false;
    final localOffset = box.globalToLocal(globalPosition);
    return box.paintBounds.contains(localOffset);
  }

  void _handlePointerDown(PointerDownEvent event) {
    if (_isInsideKey(_menuKey, event.position) ||
        _isInsideKey(_submenuKey, event.position) ||
        // Left to the button the menu hangs from, which toggles it; dismissed
        // here, that same click reopened it. One the barrier swallows never
        // reaches the button.
        (!widget.swallowsOutsideTap &&
            widget.anchor.contains(event.position))) {
      return;
    }
    _dismiss();
  }

  void _handleRootHover(int index, bool hovering) {
    setState(() {
      if (hovering) {
        _hoveredIndex = index;
        final item = widget.items[index];
        if (item.enabled && item.hasChildren) {
          _openSubmenuIndex = index;
          _hoveredSubIndex = null;
          _submenuAnchor = _rectForKey(_keyFor(index));
        } else {
          // Hovering a leaf item closes any open submenu.
          _openSubmenuIndex = null;
          _submenuAnchor = null;
        }
      } else if (_hoveredIndex == index) {
        _hoveredIndex = null;
      }
    });
  }

  void _handleItemTap(ContextMenuItem item) {
    if (!item.enabled) return;
    // A submenu parent's flyout is already open under a mouse, which hovered
    // it; a touch has no hover, so the tap opens it.
    if (item.hasChildren) {
      final index = widget.items.indexOf(item);
      if (index < 0 || _openSubmenuIndex == index) return;
      setState(() {
        _hoveredIndex = index;
        _openSubmenuIndex = index;
        _hoveredSubIndex = null;
        _submenuAnchor = _rectForKey(_keyFor(index));
      });
      return;
    }
    if (item.onTap == null) return;
    _dismiss(); // Remove overlay immediately.
    // Microtask so the overlay teardown finishes before the action runs.
    Future.microtask(item.onTap!);
  }

  BorderRadius _itemRadius(int index, int count) {
    if (count == 1) return BorderRadius.circular(_radius);
    if (index == 0) {
      return const BorderRadius.vertical(top: Radius.circular(_radius));
    }
    if (index == count - 1) {
      return const BorderRadius.vertical(bottom: Radius.circular(_radius));
    }
    return BorderRadius.zero;
  }

  @override
  Widget build(BuildContext context) {
    return widget.capturedThemes.wrap(
      Listener(
        onPointerMove: _handlePointerMove,
        behavior: HitTestBehavior.translucent,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Transparent full-screen barrier.
            // We use Listener with onPointerDown so any click anywhere (even if absorbed by
            // a child widget's gesture recognizer) will dismiss the menu immediately.
            Listener(
              onPointerDown: _handlePointerDown,
              behavior: widget.swallowsOutsideTap
                  ? HitTestBehavior.opaque
                  : HitTestBehavior.translucent,
              child: const SizedBox.expand(),
            ),
            // The positioned, animated menu.
            CustomSingleChildLayout(
              delegate: _ContextMenuLayoutDelegate(
                anchor: widget.anchor,
                minWidth: _minWidth,
              ),
              child: FadeTransition(
                opacity: _anim,
                child: ScaleTransition(
                  // Anchored to the pointer position that opened the menu
                  // (topLeft of the panel sits at the anchor — see
                  // _ContextMenuLayoutDelegate), so the menu visibly grows
                  // from the right-click point instead of its own center.
                  scale: Tween<double>(begin: 0.92, end: 1.0).animate(_anim),
                  alignment: Alignment.topLeft,
                  child: _buildRootMenu(context),
                ),
              ),
            ),
            // The submenu flyout (if any) anchored to the parent tile.
            if (_openSubmenuIndex != null && _submenuAnchor != null)
              _buildSubmenu(context),
          ],
        ),
      ),
    );
  }

  Widget _buildRootMenu(BuildContext context) {
    return ContextMenuPanel(
      panelKey: _menuKey,
      items: widget.items,
      radius: _radius,
      verticalPadding: _verticalPadding,
      minWidth: _minWidth,
      itemRadius: _itemRadius,
      isHovered: (i) => _hoveredIndex == i || _openSubmenuIndex == i,
      onHover: _handleRootHover,
      onTap: _handleItemTap,
      itemKeyFor: _keyFor,
    );
  }

  Widget _buildSubmenu(BuildContext context) {
    final children = widget.items[_openSubmenuIndex!].children!;
    return CustomSingleChildLayout(
      delegate: _SubmenuLayoutDelegate(anchor: _submenuAnchor!),
      child: FadeTransition(
        opacity: _anim,
        child: ContextMenuPanel(
          panelKey: _submenuKey,
          items: children,
          radius: _radius,
          verticalPadding: _verticalPadding,
          minWidth: _minWidth,
          itemRadius: _itemRadius,
          isHovered: (i) => _hoveredSubIndex == i,
          onHover: (i, hovering) => setState(() {
            if (hovering) {
              _hoveredSubIndex = i;
            } else if (_hoveredSubIndex == i) {
              _hoveredSubIndex = null;
            }
          }),
          onTap: _handleItemTap,
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Menu panel (shared by the root menu and submenu flyouts)
// ---------------------------------------------------------------------------

class ContextMenuPanel extends StatelessWidget {
  const ContextMenuPanel({
    super.key,
    required this.panelKey,
    required this.items,
    required this.radius,
    required this.verticalPadding,
    required this.minWidth,
    required this.itemRadius,
    required this.isHovered,
    required this.onHover,
    required this.onTap,
    this.itemKeyFor,
  });

  final GlobalKey panelKey;
  final List<ContextMenuItem> items;
  final double radius;
  final double verticalPadding;
  final double minWidth;
  final BorderRadius Function(int index, int count) itemRadius;
  final bool Function(int index) isHovered;
  final void Function(int index, bool hovering) onHover;
  final void Function(ContextMenuItem item) onTap;
  final GlobalKey Function(int index)? itemKeyFor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      key: panelKey,
      color: Colors.transparent,
      child: Container(
        constraints: BoxConstraints(minWidth: minWidth),
        child: GlassSurface(
          borderRadius: BorderRadius.circular(radius),
          tint: VoyagerMenuTheme.menuColorOf(context),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0 &&
                    items[i].isDestructive &&
                    !items[i - 1].isDestructive)
                  Divider(
                    height: 1,
                    thickness: 1,
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.10),
                    indent: 14,
                    endIndent: 14,
                  ),
                _ContextMenuItemTile(
                  key: itemKeyFor?.call(i),
                  item: items[i],
                  isHovered: isHovered(i),
                  borderRadius: itemRadius(i, items.length),
                  padding: VoyagerMenuTheme.endRowPadding(
                    i,
                    items.length,
                    horizontal: 14,
                    vertical: 10,
                    endExtra: verticalPadding,
                  ),
                  onHover: (v) => onHover(i, v),
                  onTap: () => onTap(items[i]),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Item tile
// ---------------------------------------------------------------------------

class _ContextMenuItemTile extends StatelessWidget {
  const _ContextMenuItemTile({
    super.key,
    required this.item,
    required this.isHovered,
    required this.borderRadius,
    required this.padding,
    required this.onHover,
    required this.onTap,
  });

  final ContextMenuItem item;
  final bool isHovered;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry padding;
  final void Function(bool) onHover;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Submenu parents are always interactive even without an onTap.
    final isEnabled = item.enabled && (item.onTap != null || item.hasChildren);
    final double opacity = isEnabled ? 1.0 : 0.38;

    final Color textColor = item.isDestructive
        ? Colors.red.shade400.withValues(alpha: opacity)
        : theme.colorScheme.onSurface.withValues(alpha: opacity);
    final Color iconColor = item.isDestructive
        ? Colors.red.shade400.withValues(alpha: opacity)
        : theme.colorScheme.onSurface.withValues(alpha: opacity * 0.85);
    final Color hoverColor = item.isDestructive
        ? Colors.red.withValues(alpha: 0.12)
        : theme.colorScheme.onSurface.withValues(alpha: 0.08);

    final Widget? leading =
        item.leading ??
        (item.icon != null
            ? Icon(item.icon, size: 16, color: iconColor)
            : null);

    final Widget? trailing =
        item.trailing ??
        (item.hasChildren
            ? Icon(PhosphorIconsRegular.caretRight, size: 14, color: iconColor)
            : null);

    return MouseRegion(
      onEnter: (_) => onHover(true),
      onExit: (_) => onHover(false),
      cursor: isEnabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      child: GestureDetector(
        onTap: isEnabled ? onTap : null,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 80),
          decoration: BoxDecoration(
            color: isHovered && isEnabled ? hoverColor : Colors.transparent,
            borderRadius: borderRadius,
          ),
          padding: padding,
          child: Row(
            children: [
              if (leading != null) ...[
                leading,
                const SizedBox(width: 10),
              ] else
                const SizedBox(width: 2),
              Expanded(
                child: Text(
                  item.label,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: textColor,
                    fontWeight: FontWeight.w500,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 10), trailing],
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Layout delegates
// ---------------------------------------------------------------------------

class _ContextMenuLayoutDelegate extends SingleChildLayoutDelegate {
  _ContextMenuLayoutDelegate({required this.anchor, required this.minWidth});

  /// Below and right of its bottom-left; flipped, the menu ends at its right
  /// edge or its top. A right-click's is a point.
  final Rect anchor;
  final double minWidth;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    return BoxConstraints(
      minWidth: minWidth,
      maxWidth: math.min(280.0, constraints.maxWidth - 16),
      minHeight: 0,
      maxHeight: constraints.maxHeight * 0.85,
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    const margin = 8.0;
    double x = anchor.left;
    double y = anchor.bottom;

    if (x + childSize.width > size.width - margin) {
      x = anchor.right - childSize.width;
    }
    x = x.clamp(margin, size.width - childSize.width - margin);

    if (y + childSize.height > size.height - margin) {
      y = anchor.top - childSize.height;
    }
    y = y.clamp(margin, size.height - childSize.height - margin);

    return Offset(x, y);
  }

  @override
  bool shouldRelayout(_ContextMenuLayoutDelegate oldDelegate) =>
      anchor != oldDelegate.anchor;
}

/// Positions a submenu flyout beside its parent tile [anchor] (a global rect),
/// preferring the right side and flipping to the left when there isn't room.
class _SubmenuLayoutDelegate extends SingleChildLayoutDelegate {
  _SubmenuLayoutDelegate({required this.anchor});

  final Rect anchor;

  static const double _gap = 3.0;
  static const double _margin = 8.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    return BoxConstraints(
      minWidth: 180,
      maxWidth: math.min(280.0, constraints.maxWidth - 16),
      minHeight: 0,
      maxHeight: constraints.maxHeight * 0.85,
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    // Prefer to the right of the parent; flip left if it would overflow.
    double x = anchor.right + _gap;
    if (x + childSize.width > size.width - _margin) {
      x = anchor.left - _gap - childSize.width;
    }
    x = x.clamp(_margin, size.width - childSize.width - _margin);

    // Align the flyout's top with the parent tile's top, then clamp on screen.
    double y = anchor.top - _gap;
    if (y + childSize.height > size.height - _margin) {
      y = size.height - _margin - childSize.height;
    }
    y = y.clamp(_margin, size.height - childSize.height - _margin);

    return Offset(x, y);
  }

  @override
  bool shouldRelayout(_SubmenuLayoutDelegate oldDelegate) =>
      anchor != oldDelegate.anchor;
}
