import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Slows the editor's page scroll while a finger is down.
///
/// Dragging a selection handle to the edge of what's visible (with the soft
/// keyboard up, its top edge) asks for the selection's end to be shown on
/// every pointer move; each request scrolled the page a line, so the page
/// raced and the selection grew line after line with the finger held still.
/// While a pointer is down this lets one such request through every
/// [_interval] and holds back the rest, keeping only the latest, which runs
/// once the interval is up, so the page creeps at a pace that can be steered
/// and still ends on where the finger stopped. Requests with no finger down (typing, the keyboard opening) pass
/// as before.
class DragRevealThrottle extends StatefulWidget {
  const DragRevealThrottle({super.key, required this.child});

  final Widget child;

  @override
  State<DragRevealThrottle> createState() => _DragRevealThrottleState();
}

class _DragRevealThrottleState extends State<DragRevealThrottle> {
  var _pointers = 0;

  void _set(int delta) {
    final wasDown = _pointers > 0;
    _pointers = math.max(0, _pointers + delta);
    if (wasDown != _pointers > 0) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _set(1),
      onPointerUp: (_) => _set(-1),
      onPointerCancel: (_) => _set(-1),
      child: _RevealThrottle(active: _pointers > 0, child: widget.child),
    );
  }
}

class _RevealThrottle extends SingleChildRenderObjectWidget {
  const _RevealThrottle({required this.active, required super.child});

  final bool active;

  @override
  _RenderRevealThrottle createRenderObject(BuildContext context) =>
      _RenderRevealThrottle(active);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderRevealThrottle renderObject,
  ) => renderObject.active = active;
}

class _RenderRevealThrottle extends RenderProxyBox {
  _RenderRevealThrottle(this.active);

  bool active;
  final _sinceLast = Stopwatch();
  Timer? _held;

  static const _interval = Duration(milliseconds: 150);

  @override
  void showOnScreen({
    RenderObject? descendant,
    Rect? rect,
    Duration duration = Duration.zero,
    Curve curve = Curves.ease,
  }) {
    if (active) {
      final wait = _interval - _sinceLast.elapsed;
      if (_sinceLast.isRunning && wait > Duration.zero) {
        _held?.cancel();
        _held = Timer(wait, () {
          _held = null;
          if (!attached || descendant?.attached == false) return;
          showOnScreen(
            descendant: descendant,
            rect: rect,
            duration: duration,
            curve: curve,
          );
        });
        return;
      }
      _sinceLast
        ..reset()
        ..start();
    }
    _held?.cancel();
    _held = null;
    super.showOnScreen(
      descendant: descendant,
      rect: rect,
      duration: duration,
      curve: curve,
    );
  }

  @override
  void dispose() {
    _held?.cancel();
    super.dispose();
  }
}
