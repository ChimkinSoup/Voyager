import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:voyager/core/motion/motion.dart';
import 'package:voyager/core/platform/platform_info.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/widgets/voyager_dialog.dart';

/// How much a [GlassSurface] separates itself from what's behind it.
///
/// Mirrors the Apple materials guidance: heavier materials read as
/// structural (a sheet or dialog sitting over the whole app), lighter
/// materials draw attention to something interactive without stealing focus
/// (a popover, a dropdown). Never stack two [light] surfaces — legibility
/// collapses.
enum GlassWeight { light, heavy }

/// A translucent "material" surface — the general-purpose version of the
/// blur/gradient/specular-border treatment [GlassButton] uses, for anything
/// that floats over content: popovers, dropdowns, dialogs, sheets, toolbars.
///
/// Content scrolls/sits underneath and shows through the blur; this widget
/// does not clip or constrain [child] beyond rounding its corners.
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.weight = GlassWeight.light,
    this.borderRadius = const BorderRadius.all(Radius.circular(14)),
    this.tint,
    this.accentBorder,
  });

  final Widget child;
  final GlassWeight weight;
  final BorderRadius borderRadius;

  /// Base fill color. Defaults to the theme's card surface.
  final Color? tint;

  /// When set, draws a colored border instead of the neutral hairline —
  /// used where the surface needs to read as belonging to a specific item
  /// (e.g. a popover anchored to a colored tag).
  final Color? accentBorder;

  /// How much of the backdrop's colour survives the material, and how much of
  /// its contrast.
  ///
  /// A blur spreads what is behind the surface out but does not weaken it, so
  /// a bright or saturated thing back there arrives as a soft glow or a colour
  /// cast with nothing visible causing it — a blush. Draining most of the
  /// saturation and pulling what is left toward the surface's own tone is what
  /// makes "something is behind this" read as depth instead of as a smudge.
  static const _backdropSaturation = 0.18;
  static const _backdropContrast = 0.22;

  /// Blurs the backdrop, then drains it toward [tint].
  ///
  /// The colour work has to ride on the same filter as the blur: a
  /// [BackdropFilter] takes one filter, and anything painted afterwards
  /// composites over the surface's own fill rather than over what it sampled.
  static ImageFilter _backdropFilter(double sigma, Color tint) {
    const s = _backdropSaturation;
    const c = _backdropContrast;
    // Luma weights, so a drained backdrop keeps its brightness ordering.
    const lr = 0.2126, lg = 0.7152, lb = 0.0722;
    // Saturation toward luma, then contrast toward `tint`, folded into one
    // matrix: out = c * desaturate(in) + (1 - c) * tint.
    double keep(double luma) => c * (luma + s * (1 - luma));
    double drop(double luma) => c * luma * (1 - s);
    double pivot(double channel) => (1 - c) * channel;
    final blur = ImageFilter.blur(sigmaX: sigma, sigmaY: sigma);
    return ImageFilter.compose(
      outer: ColorFilter.matrix(<double>[
        keep(lr),
        drop(lg),
        drop(lb),
        0,
        pivot(tint.r * 255),
        drop(lr),
        keep(lg),
        drop(lb),
        0,
        pivot(tint.g * 255),
        drop(lr),
        drop(lg),
        keep(lb),
        0,
        pivot(tint.b * 255),
        0,
        0,
        0,
        1,
        0,
      ]),
      inner: blur,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final vc = VoyagerColors.of(context);
    // Flutter has no cross-platform "prefers-reduced-transparency" signal;
    // `highContrast` is the closest accessibility proxy it exposes for
    // wanting a near-solid, clearly-bordered surface instead of a blur.
    final nearSolid = MediaQuery.maybeOf(context)?.highContrast ?? false;
    final baseTint = tint ?? theme.cardColor;

    final isHeavy = weight == GlassWeight.heavy;
    final blurSigma = isHeavy ? 24.0 : 14.0;
    final fillAlpha = nearSolid ? 0.97 : (isHeavy ? 0.82 : 0.72);
    final shadowBlur = isHeavy ? 28.0 : 16.0;
    final shadowAlpha = isHeavy ? vc.strongShadowAlpha : vc.subtleShadowAlpha;

    Widget surface = ClipRRect(
      borderRadius: borderRadius,
      child: BackdropFilter(
        // High contrast fills to 0.97, so there is no backdrop left to drain
        // and nothing to drain it for — the branch stays exactly the bare
        // zero-sigma blur that "no filtering" is read off.
        filter: nearSolid
            ? ImageFilter.blur(sigmaX: 0, sigmaY: 0)
            : _backdropFilter(blurSigma, baseTint),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: baseTint.withValues(alpha: fillAlpha),
            borderRadius: borderRadius,
          ),
          // The border is drawn *over* the content, not behind it.
          //
          // A [DecoratedBox] does not inset its child by the border it paints,
          // so a full-bleed child — a dropdown whose first and last rows run
          // edge to edge, a list with a selected row at either end — lands on
          // top of the border and swallows it: the surface loses its outline
          // for exactly the rows a user is most likely to be looking at.
          // Insetting the child instead would leave those same rows short of
          // the edge, with a strip of the fill showing through between the
          // highlight and the border. Painting the border last is what lets
          // the content run all the way out *and* keeps the outline crisp.
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: borderRadius,
              border: Border.all(
                color:
                    accentBorder?.withValues(alpha: 0.85) ?? vc.strongHairline,
                width: accentBorder != null ? 2.0 : 1.0,
              ),
            ),
            child: child,
          ),
        ),
      ),
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: [
          BoxShadow(
            color: vc.shadow.withValues(alpha: shadowAlpha),
            blurRadius: shadowBlur * vc.shadowBlurScale,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: surface,
    );
  }
}

/// What a bottom sheet holds, which decides whether it drags to dismiss
/// (VOYAGER_SHEET_DISMISS_HLD.md §4).
///
/// Pick [editor] when the sheet is mostly typing, editing or dialling, when
/// flinging it away mid-task would lose painful work, or when it has vertical
/// gestures inside (wheels, code selection, nested scroll). Otherwise [sheet].
/// Unsure, near full-screen, with Save and Close: [editor].
enum VoyagerSheetKind {
  /// Dense create/edit work. Drags to dismiss on Android only: on desktop a
  /// mouse drag or a text selection that strays down would throw the work away.
  editor,

  /// A short form, picker, inspector or menu. Drags to dismiss everywhere.
  sheet,
}

/// Whether a sheet of [kind] drags to dismiss on this platform. A grab handle
/// is shown exactly when this is true — it is the affordance for the drag, not
/// decoration.
bool voyagerSheetDrags(VoyagerSheetKind kind) =>
    kind == VoyagerSheetKind.sheet || isAndroid;

/// The 36×4 grab pill at the top of a sheet. Only show it where
/// [voyagerSheetDrags] is true.
class VoyagerSheetHandle extends StatelessWidget {
  const VoyagerSheetHandle({super.key});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: 36,
        height: 4,
        margin: const EdgeInsets.only(bottom: 16),
        decoration: BoxDecoration(
          color: Theme.of(
            context,
          ).colorScheme.onSurfaceVariant.withValues(alpha: 0.3),
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }
}

/// Opens [builder] in the app's standard bottom sheet chrome: rounded top
/// corners, translucent [GlassWeight.heavy] material background instead of a
/// solid fill, drag-to-dismiss with velocity (built into [showModalBottomSheet])
/// where [kind] allows it — see [voyagerSheetDrags]. [enableDrag] overrides the
/// kind; prefer the kind.
///
/// [dragAsksFirst] is for a sheet whose [PopScope] asks before it closes —
/// "Discard changes?". The route's own drag pops straight past a [PopScope];
/// with this set, a drag that would close the sheet asks it the way Back
/// does, and the sheet slides back up if it stays.
Future<T?> showVoyagerSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  VoyagerSheetKind kind = VoyagerSheetKind.sheet,
  bool? enableDrag,
  bool dragAsksFirst = false,
  BorderRadius borderRadius = const BorderRadius.vertical(
    top: Radius.circular(20),
  ),
  BoxConstraints? constraints,
}) {
  final drags = enableDrag ?? voyagerSheetDrags(kind);
  return showModalBottomSheet<T>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    enableDrag: drags && !dragAsksFirst,
    backgroundColor: Colors.transparent,
    elevation: 0,
    constraints: constraints,
    shape: RoundedRectangleBorder(borderRadius: borderRadius),
    builder: (ctx) {
      final sheet = GlassSurface(
        weight: GlassWeight.heavy,
        borderRadius: borderRadius,
        // The frosted fill sits between the BottomSheet's Material and the
        // sheet's content, so ink (ListTile rows, InkWells) would paint under
        // it. A Material of its own above the fill brings the ink back on top.
        child: Material(type: MaterialType.transparency, child: builder(ctx)),
      );
      return drags && dragAsksFirst ? _DragAsksFirst(child: sheet) : sheet;
    },
  );
}

/// The drag-to-dismiss of a [showVoyagerSheet] opened with `dragAsksFirst`.
///
/// A [BottomSheet] of its own, with its own controller, so the drag behaves
/// as the route's does; only the close differs. Where the route's calls
/// [Navigator.pop], this calls [Navigator.maybePop], which the sheet's
/// [PopScope] can turn into a question.
class _DragAsksFirst extends StatefulWidget {
  const _DragAsksFirst({required this.child});

  final Widget child;

  @override
  State<_DragAsksFirst> createState() => _DragAsksFirstState();
}

class _DragAsksFirstState extends State<_DragAsksFirst>
    with SingleTickerProviderStateMixin {
  late final AnimationController _position =
      BottomSheet.createAnimationController(this)..value = 1;

  @override
  void dispose() {
    _position.dispose();
    super.dispose();
  }

  Future<void> _closing() async {
    final route = ModalRoute.of(context);
    await Navigator.of(context).maybePop();
    // Still up: nothing to discard closed it, or the sheet asked and is
    // waiting on the answer. Either way it comes back into view.
    if (mounted && (route?.isActive ?? false)) _position.forward();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _position,
      builder: (context, child) => FractionalTranslation(
        translation: Offset(0, 1 - _position.value),
        child: child,
      ),
      child: BottomSheet(
        animationController: _position,
        onClosing: _closing,
        backgroundColor: Colors.transparent,
        elevation: 0,
        // Unconstrained and unshaped: the route has already sized and
        // shaped the sheet, and the theme's defaults would do it again.
        constraints: const BoxConstraints(),
        shape: const RoundedRectangleBorder(),
        builder: (_) => widget.child,
      ),
    );
  }
}

/// A [showVoyagerModal]'s content under the grab handle of the sheet it is on
/// Android, where every sheet drags; unchanged on desktop, where the modal is
/// a dialog. The handle sits outside [child], so a drag on it moves the sheet
/// even when [child] scrolls.
Widget withVoyagerModalHandle(Widget child) {
  if (!isAndroid) return child;
  return Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Padding(
        padding: EdgeInsets.only(top: 12),
        child: VoyagerSheetHandle(),
      ),
      Flexible(child: child),
    ],
  );
}

/// Opens [builder] as the app's standard modal, shaped for the platform.
///
/// On desktop it floats: the same frosted [GlassWeight.heavy] material as
/// [showVoyagerSheet], centred over the darkened app and rounded on every
/// corner. Sized to its content within [constraints] — 640px wide by default,
/// the width the bottom sheets had — and closed by the backdrop or Esc.
///
/// On Android it stays a bottom sheet, where a downward flick is the expected
/// cancel gesture; [kind], [enableDrag] and [dragAsksFirst] only decide that
/// sheet's drag (VOYAGER_SHEET_DISMISS_HLD.md §4).
Future<T?> showVoyagerModal<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  BoxConstraints? constraints,
  VoyagerSheetKind kind = VoyagerSheetKind.sheet,
  bool? enableDrag,
  bool dragAsksFirst = false,
}) {
  if (isAndroid) {
    return showVoyagerSheet<T>(
      context: context,
      builder: builder,
      kind: kind,
      enableDrag: enableDrag,
      dragAsksFirst: dragAsksFirst,
      constraints: constraints,
    );
  }
  const borderRadius = BorderRadius.all(Radius.circular(20));
  return showVoyagerDialog<T>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: constraints ?? const BoxConstraints(maxWidth: 640),
            child: GlassSurface(
              weight: GlassWeight.heavy,
              borderRadius: borderRadius,
              // Same reason as the sheet: ink paints above the frosted fill
              // only with a Material of its own on top of it.
              child: Material(
                type: MaterialType.transparency,
                borderRadius: borderRadius,
                clipBehavior: Clip.antiAlias,
                child: builder(ctx),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Progress at which the surface is fully opaque — early enough that the scale
/// and the arriving blur are still running when the opacity layer drops out.
const double _kOpaqueAt = 0.45;

/// Animates a [GlassSurface]'s entrance/exit as a material arriving, not a
/// plain fade: blur radius and scale move together. Drive [t] (0 = hidden,
/// 1 = shown) from a spring, not a curve, so it stays interruptible.
///
/// The blur ramps what is *behind* the surface, so the backdrop frosts over as
/// the surface arrives instead of the surface simply fading in over a sharp
/// background. That is a second [BackdropFilter] stacked on the one the
/// [GlassSurface] already owns, and it is only paid for while [t] is in
/// flight — it collapses to nothing at rest, and is skipped entirely under
/// reduced motion, where a surface materializing is the effect being opted
/// out of.
class MaterializeTransition extends StatelessWidget {
  const MaterializeTransition({
    super.key,
    required this.t,
    required this.child,
    this.alignment = Alignment.center,
    this.blurSigma = 12.0,
  });

  final Animation<double> t;
  final Widget child;
  final Alignment alignment;

  /// Peak sigma of the arriving blur, reached at `t == 0` and falling to zero
  /// once the surface has fully materialized.
  final double blurSigma;

  @override
  Widget build(BuildContext context) {
    final reduced = VoyagerMotion.reduced(context);
    return AnimatedBuilder(
      animation: t,
      child: child,
      builder: (context, child) {
        final v = t.value.clamp(0.0, 1.5);
        final shown = v.clamp(0.0, 1.0);
        Widget surface = Transform.scale(
          scale: 0.92 + 0.08 * v,
          alignment: alignment,
          child: child,
        );
        // At rest there is no filter in the tree at all, so a settled surface
        // costs exactly what it did before.
        final sigma = reduced ? 0.0 : blurSigma * (1 - shown);
        if (sigma > 0.01) {
          surface = BackdropFilter(
            filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
            child: surface,
          );
        }
        // Opaque well before the scale and the arriving blur have finished.
        // While opacity is fractional the surface is inside an opacity layer,
        // and a layer confines what the [GlassSurface]'s own BackdropFilter
        // can sample — it frosts an empty backdrop until the layer goes away.
        // Reaching 1.0 early hands that transition back to the eye while the
        // surface is still visibly moving, instead of letting it land as a
        // snap on an otherwise settled popover. Kept in the tree rather than
        // dropped at 1.0 so the child never changes depth mid-animation;
        // `Opacity` skips the layer on its own at full opacity.
        return Opacity(
          opacity: (shown / _kOpaqueAt).clamp(0.0, 1.0),
          child: surface,
        );
      },
    );
  }
}
