import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:voyager/features/gaia/companion/gaia_style.dart';

/// Sent as something in the chat opens or closes, so the chat keeps it where
/// it is on screen: what opens pushes what's below it down, rather than what's
/// above it up, out of reach.
class GaiaHoldInPlace extends Notification {
  GaiaHoldInPlace(this.context);

  final BuildContext context;
}

/// Whether what opens in the chat as [id] was left open. Kept in the
/// route's page storage, not the widget, so it outlives the list being built
/// afresh, as the window switching to or from a floater builds it. Always
/// closed for a null [id].
bool gaiaReadOpen(BuildContext context, String? id) =>
    id != null &&
    PageStorage.maybeOf(context)?.readState(context, identifier: id) == true;

/// Keeps [open] for what [gaiaReadOpen] reads as [id]; nothing for null.
void gaiaWriteOpen(BuildContext context, String? id, bool open) {
  if (id == null) return;
  PageStorage.maybeOf(context)?.writeState(context, open, identifier: id);
}

/// [child] opening and closing in a chat by its height, its top first,
/// fading as it goes; closing, it's what it was until it's gone. With
/// [hold], what it's in keeps its place on screen all the way, as
/// [GaiaHoldInPlace] does for a frame, so it opens downward.
class GaiaExpand extends StatefulWidget {
  const GaiaExpand({
    super.key,
    required this.open,
    required this.child,
    this.hold = false,
  });

  final bool open;
  final Widget child;
  final bool hold;

  @override
  State<GaiaExpand> createState() => _GaiaExpandState();
}

class _GaiaExpandState extends State<GaiaExpand>
    with SingleTickerProviderStateMixin {
  late final _open =
      AnimationController(
          vsync: this,
          duration: GaiaMotion.move,
          value: widget.open ? 1 : 0,
        )
        ..addListener(() {
          if (widget.hold && mounted) {
            GaiaHoldInPlace(context).dispatch(context);
          }
        })
        ..addStatusListener((status) {
          if (status == AnimationStatus.dismissed && mounted) setState(() {});
        });
  late final _size = CurvedAnimation(parent: _open, curve: GaiaMotion.curve);
  Widget? _last;

  @override
  void didUpdateWidget(GaiaExpand oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.open == oldWidget.open) return;
    if (widget.open) {
      _open.forward();
    } else {
      _open.reverse();
    }
  }

  @override
  void dispose() {
    _size.dispose();
    _open.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.open) {
      _last = widget.child;
    } else if (_open.isDismissed) {
      _last = null;
    }
    final last = _last;
    if (last == null) return const SizedBox.shrink();
    return SizeTransition(
      sizeFactor: _size,
      alignment: AlignmentDirectional.topStart,
      child: FadeTransition(opacity: _size, child: last),
    );
  }
}

/// A chat's reversed list, which holds a message in place as something in it
/// opens or closes ([GaiaHoldInPlace]). When [steady], scrolled up, what's
/// being read stays put as what's below it changes too; at the bottom, it
/// follows the newest.
class GaiaSteadyList extends ListView {
  GaiaSteadyList({
    super.key,
    super.controller,
    super.reverse,
    super.padding,
    super.children,
    this.steady = false,
    this.foot,
  });

  GaiaSteadyList.builder({
    super.key,
    super.controller,
    super.reverse,
    super.padding,
    super.itemCount,
    super.findChildIndexCallback,
    required super.itemBuilder,
    this.steady = false,
    this.foot,
  }) : super.builder();

  final bool steady;

  /// A sliver before the list's, past its padding: reversed, under it all.
  final Widget? foot;

  @override
  List<Widget> buildSlivers(BuildContext context) => [
    ?foot,
    ...super.buildSlivers(context),
  ];

  @override
  Widget build(BuildContext context) => NotificationListener<GaiaHoldInPlace>(
    onNotification: (notification) {
      // The message it's in, as the list's child.
      var box = notification.context.findRenderObject();
      while (box != null && box.parent is! _RenderSteadySliverList) {
        box = box.parent;
      }
      if (box is RenderBox) {
        (box.parent! as _RenderSteadySliverList).hold(box);
      }
      return true;
    },
    child: super.build(context),
  );

  @override
  Widget buildChildLayout(BuildContext context) =>
      _SteadySliverList(delegate: childrenDelegate, steady: steady);

  /// Lays the list out next around its child at [index], about where it
  /// would be, rather than through every child between, a frame's work
  /// for each: a long way off, as a search's message. The scroll offset of
  /// its bottom, as reckoned from [child], a child of the list's laid out;
  /// null when there's none.
  static double? jumpTo(BuildContext child, int index) {
    var box = child.findRenderObject();
    while (box != null && box.parent is! _RenderSteadySliverList) {
      box = box.parent;
    }
    return box == null
        ? null
        : (box.parent! as _RenderSteadySliverList).jumpTo(index);
  }
}

class _SteadySliverList extends SliverList {
  const _SteadySliverList({required super.delegate, required this.steady});

  final bool steady;

  @override
  RenderSliverList createRenderObject(BuildContext context) =>
      _RenderSteadySliverList(
        childManager: context as SliverMultiBoxAdaptorElement,
        steady: steady,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderSteadySliverList renderObject,
  ) => renderObject.steady = steady;
}

/// The list's offset counts from its bottom, so what changes below would move
/// what's above. It's put right here, in layout: from a frame callback the
/// moved list would already have been painted, and shake.
class _RenderSteadySliverList extends RenderSliverList {
  _RenderSteadySliverList({required super.childManager, required this.steady});

  bool steady;

  /// The child across the list's top, and how far along the list its top
  /// was, while scrolled up.
  RenderBox? _anchor;
  double _anchorTop = 0;

  /// [_anchor] was [hold]'s, kept even at the bottom.
  var _held = false;

  /// Keeps [child]'s top where it is on screen through the next layout, as it
  /// opens or closes something, even at the bottom, where the list would
  /// otherwise follow its newest: what it opens goes down, not up.
  void hold(RenderBox child) {
    final offset = childScrollOffset(child);
    if (offset == null) return;
    _anchor = child;
    _anchorTop = offset + paintExtentOf(child);
    _held = true;
    markNeedsLayout();
  }

  /// The child [jumpTo] has the next layout start from, and where along
  /// the list.
  (int, double)? _jump;

  /// See [GaiaSteadyList.jumpTo]. Where it would be is reckoned from the
  /// children laid out: the space they take on average for each between.
  /// The list corrects itself as the children between are laid out.
  double? jumpTo(int index) {
    final first = firstChild;
    final last = lastChild;
    if (first == null || last == null) return null;
    final start = childScrollOffset(first)!;
    final end = childScrollOffset(last)! + paintExtentOf(last);
    final average = (end - start) / (indexOf(last) - indexOf(first) + 1);
    final at = index > indexOf(last)
        ? end + (index - indexOf(last) - 1) * average
        : max(0.0, start - (indexOf(first) - index) * average);
    _jump = (index, at);
    markNeedsLayout();
    return at + constraints.precedingScrollExtent;
  }

  @override
  void performLayout() {
    if (_jump case (final index, final at)) {
      _jump = null;
      _anchor = null;
      collectGarbage(childCount, 0);
      addInitialChild(index: index, layoutOffset: at);
    }
    // Scrolled up since the last layout moves the list, not the anchor along
    // it, so only what's changed below it counts.
    final anchor = (steady && constraints.scrollOffset > 0) || _held
        ? _anchor
        : null;
    _held = false;
    final top = anchor == null ? null : _measureTopOf(anchor);
    if (top != null) {
      // Not past the bottom, counting the list's padding before it.
      final moved = max(
        top - _anchorTop,
        constraints.scrollOffset > 0
            ? -constraints.scrollOffset - constraints.precedingScrollExtent
            : 0.0,
      );
      _anchorTop = top;
      if (moved.abs() > 0.01) {
        geometry = SliverGeometry(scrollOffsetCorrection: moved);
        return;
      }
    }
    super.performLayout();
    final correction = geometry!.scrollOffsetCorrection;
    if (correction != null) {
      // Its own, for children it found the list's start isn't where it
      // thought: that moves every child along it.
      _anchorTop += correction;
    } else if (steady) {
      _anchorAcrossTop();
    }
  }

  /// How far along the list [anchor]'s top is, laying out what's below it
  /// first, as [anchor] could be dropped as out of view otherwise. Null once
  /// it's not among the children laid out, as when kept alive off screen.
  double? _measureTopOf(RenderBox anchor) {
    final constraints = this.constraints.asBoxConstraints();
    var child = firstChild;
    var top = child == null ? null : childScrollOffset(child);
    if (top == null) return null;
    while (child != null) {
      child.layout(constraints, parentUsesSize: true);
      top = top! + paintExtentOf(child);
      if (child == anchor) return top;
      var next = childAfter(child);
      // A message synced in between, not built yet.
      if (next != null && indexOf(next) != indexOf(child) + 1) {
        next = insertAndLayoutChild(
          constraints,
          after: child,
          parentUsesSize: true,
        );
      }
      child = next;
    }
    return null;
  }

  void _anchorAcrossTop() {
    _anchor = null;
    if (constraints.scrollOffset <= 0) return;
    final listTop = constraints.scrollOffset + constraints.remainingPaintExtent;
    for (var child = firstChild; child != null; child = childAfter(child)) {
      final top = childScrollOffset(child)! + paintExtentOf(child);
      _anchor = child;
      _anchorTop = top;
      if (top >= listTop) return;
    }
  }
}
