import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:voyager/features/gaia/companion/gaia_aurora_edge.dart';
import 'package:voyager/features/gaia/companion/gaia_style.dart';
import 'package:voyager/features/gaia/companion/gaia_text_field.dart';

/// The room round the composer's box its glow spreads into: the box itself
/// starts this far inside its edge.
const kGaiaFieldGlow = 2.0;

/// The composer's box: what the draft carries over its text, in one fill and
/// one edge (GAIA_HLD.md §9.3). What vanishes in it is cut off only at the
/// box's own edge. Its height eases as they and the text's lines come and
/// go, held to its foot, so the line being typed on stays in view. As the
/// text's lines come and go, all of it glides with the top edge; see
/// [GaiaComposerGlide].
class GaiaComposerBox extends StatefulWidget {
  const GaiaComposerBox({
    super.key,
    required this.focusNode,
    required this.draft,
    required this.field,
    this.hold,
  });

  /// [field]'s.
  final FocusNode focusNode;

  /// [GaiaAuroraEdge.hold].
  final ValueListenable<bool>? hold;

  /// The draft's attachments and context, top first; each empty without any.
  final List<Widget> draft;

  /// The text, in a [GaiaTextField] without its own edge.
  final Widget field;

  @override
  State<GaiaComposerBox> createState() => _GaiaComposerBoxState();
}

class _GaiaComposerBoxState extends State<GaiaComposerBox>
    with SingleTickerProviderStateMixin {
  late final _glide = GaiaComposerGlide._(
    AnimationController(vsync: this, duration: GaiaMotion.quick, value: 1),
  );

  @override
  void dispose() {
    _glide._animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(kGaiaFieldGlow),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: gaiaFieldFill,
        borderRadius: BorderRadius.circular(GaiaRadius.row),
      ),
      child: GaiaAuroraEdge(
        focusNode: widget.focusNode,
        hold: widget.hold,
        // So the aurora's frames don't paint the thumbnails and text again,
        // nor a thumbnail's spinner the aurora.
        child: RepaintBoundary(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(GaiaRadius.row),
            child: AnimatedSize(
              duration: GaiaMotion.quick,
              curve: GaiaMotion.curve,
              alignment: Alignment.bottomCenter,
              child: _GlideWithTop(
                glide: _glide,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Many of them scroll, in what the text leaves.
                    Flexible(
                      // Part of the field: a click here keeps the focus, or gives
                      // it to the text.
                      child: TextFieldTapRegion(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: widget.focusNode.requestFocus,
                          child: ConstrainedBox(
                            // Room for the chat.
                            constraints: BoxConstraints(
                              maxHeight: MediaQuery.sizeOf(context).height / 2,
                            ),
                            child: SingleChildScrollView(
                              primary: false,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: widget.draft,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    widget.field,
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// While a [GaiaComposerBox] eases to its text's new line count, has all of
/// it painted where the box's top edge has it rather than where it ends up:
/// a line typed on shows from the foot as the box rises, and one deleted
/// goes under it as the box falls, in place of the text and what's over it
/// jumping a line and the box catching up. In step with the box's
/// [AnimatedSize], which also restarts from where it is on each change. The
/// text in it reports its height changes ([shift]); attachments and context
/// coming and going don't glide.
class GaiaComposerGlide {
  GaiaComposerGlide._(this._animation);

  final AnimationController _animation;

  /// How far down it was painted when the text last changed height.
  double _from = 0;

  double get _offset =>
      _from * (1 - GaiaMotion.curve.transform(_animation.value));

  /// The text grew by [delta] (or shrank, negative). Grown, the box is still
  /// short by the new line: what's in it starts that far down, under the
  /// box's foot; shrunk, that far up.
  void shift(double delta) {
    _from = _offset + delta;
    _animation.forward(from: 0);
  }

  /// The composer box [context] is in, if any.
  static GaiaComposerGlide? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_GlideWithTop>()?.glide;
}

/// Paints what's in the box at [GaiaComposerGlide]'s offset.
class _GlideWithTop extends InheritedWidget {
  _GlideWithTop({required this.glide, required Widget child})
    : super(
        child: _GlidePaint(glide: glide, child: child),
      );

  final GaiaComposerGlide glide;

  @override
  bool updateShouldNotify(_GlideWithTop oldWidget) => false;
}

class _GlidePaint extends SingleChildRenderObjectWidget {
  const _GlidePaint({required this.glide, required super.child});

  final GaiaComposerGlide glide;

  @override
  _RenderGlidePaint createRenderObject(BuildContext context) =>
      _RenderGlidePaint(glide);
}

class _RenderGlidePaint extends RenderProxyBox {
  _RenderGlidePaint(this._glide);

  final GaiaComposerGlide _glide;

  double get _offset => _glide._offset;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _glide._animation.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _glide._animation.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      super.paint(context, offset.translate(0, _offset));

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      result.addWithPaintOffset(
        offset: Offset(0, _offset),
        position: position,
        hitTest: (result, position) =>
            super.hitTestChildren(result, position: position),
      );

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) =>
      transform.translateByDouble(0, _offset, 0, 1);
}

/// A row of the draft in a [GaiaComposerBox], wrapping: its attachments, or
/// its context's chips. Nothing without any.
class GaiaDraftRow extends StatelessWidget {
  const GaiaDraftRow({
    super.key,
    required this.spacing,
    required this.children,
  });

  final double spacing;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => children.isEmpty
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 0),
          child: Wrap(
            spacing: spacing,
            runSpacing: spacing,
            children: children,
          ),
        );
}
