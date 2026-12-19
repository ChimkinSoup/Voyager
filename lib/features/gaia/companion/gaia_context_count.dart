import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:voyager/features/gaia/companion/gaia_orb_materials.dart';

/// How [GaiaContextCount] marks a change.
enum GaiaCountFlash {
  sweep('Sweep', 'A band of light, edged with gold, crossing the count once.'),
  aurora(
    'Aurora',
    'The whole count lit at once by drifting blue, white and gold, glowing, '
        'held a moment, then fading back.',
  ),
  pulse(
    'Pulse',
    "Aurora's colours and glow breathing in twice, the second softer.",
  ),
  curtain(
    'Curtain',
    'Blue, white and gold rising up through the letters like an aurora '
        'curtain.',
  ),
  halo(
    'Halo',
    'Aurora with a soft blur of its colours lit behind the count too.',
  ),
  ripple(
    'Ripple',
    'Narrow bands of blue, white and gold rippling quickly along the '
        'count.',
  );

  const GaiaCountFlash(this.label, this.description);

  final String label;
  final String description;
}

/// The status line's context count, lit as [look] each time [text]
/// changes; reduced motion only changes it. A count coming in or going
/// isn't a change, so give each chat's its own key.
class GaiaContextCount extends StatefulWidget {
  const GaiaContextCount(
    this.text, {
    super.key,
    this.look = GaiaCountFlash.aurora,
  });

  /// Empty when the chat has no count yet.
  final String text;

  final GaiaCountFlash look;

  @override
  State<GaiaContextCount> createState() => _GaiaContextCountState();
}

class _GaiaContextCountState extends State<GaiaContextCount>
    with SingleTickerProviderStateMixin {
  late final _sweep = AnimationController(vsync: this, duration: _duration);

  Duration get _duration => switch (widget.look) {
    GaiaCountFlash.sweep => const Duration(milliseconds: 900),
    GaiaCountFlash.pulse => const Duration(milliseconds: 1800),
    _ => const Duration(milliseconds: 1600),
  };

  @override
  void didUpdateWidget(GaiaContextCount old) {
    super.didUpdateWidget(old);
    _sweep.duration = _duration;
    if (old.text == widget.text) return;
    if (old.text.isEmpty ||
        widget.text.isEmpty ||
        MediaQuery.disableAnimationsOf(context)) {
      _sweep.reset();
    } else {
      _sweep.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = theme.colorScheme.onSurfaceVariant;
    final accent = theme.colorScheme.primary;
    final light = gaiaAstralLightFor(accent, theme.brightness);
    final gold = gaiaAstralGoldFor(theme.brightness);
    return AnimatedBuilder(
      animation: _sweep,
      builder: (context, child) => !_sweep.isAnimating
          ? child!
          : switch (widget.look) {
              GaiaCountFlash.sweep => _sweepMask(
                child!,
                ink,
                light,
                accent,
                gold,
              ),
              final look => _aurora(child!, look),
            },
      child: Text(
        widget.text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodySmall?.copyWith(color: ink),
      ),
    );
  }

  Widget _sweepMask(
    Widget child,
    Color ink,
    Color light,
    Color accent,
    Color gold,
  ) => ShaderMask(
    blendMode: BlendMode.srcIn,
    shaderCallback: (bounds) {
      // From just before the text to just past it, so it starts and ends in
      // the text's own colour.
      final band = bounds.width * 0.8;
      final at = Curves.easeInOut.transform(_sweep.value);
      return LinearGradient(
        colors: [ink, gold, light, light, accent, ink],
        stops: const [0, 0.2, 0.4, 0.6, 0.8, 1],
      ).createShader(
        Rect.fromLTWH(
          bounds.left - band + (bounds.width + band) * at,
          bounds.top,
          band,
          bounds.height,
        ),
      );
    },
    child: child,
  );

  /// Every letter lit at once in [look]'s way, with a glow of the colours.
  Widget _aurora(Widget child, GaiaCountFlash look) {
    final theme = Theme.of(context);
    final ink = theme.colorScheme.onSurfaceVariant;
    final accent = theme.colorScheme.primary;
    final dark = theme.brightness == Brightness.dark;
    final light = gaiaAstralLightFor(accent, theme.brightness);
    final gold = gaiaAstralGoldFor(theme.brightness);
    final v = _sweep.value;
    final lit = switch (look) {
      // Breathing in twice, the second softer.
      GaiaCountFlash.pulse =>
        math.pow(math.sin(math.pi * 2 * v), 2) * (v < 0.5 ? 1.0 : 0.7),
      // Quick to brighten, held, then fading back.
      _ =>
        v < 0.12
            ? Curves.easeOut.transform(v / 0.12)
            : v < 0.45
            ? 1.0
            : 1 - Curves.easeInOut.transform((v - 0.45) / 0.55),
    }.toDouble();
    Color tint(Color color) => Color.lerp(ink, color, lit)!;
    final colors = [accent, light, gold, light, accent].map(tint).toList();
    final vertical = look == GaiaCountFlash.curtain;
    final ripple = look == GaiaCountFlash.ripple;
    final text = child as Text;
    Shader shader(Rect bounds) =>
        LinearGradient(
          begin: vertical ? Alignment.bottomCenter : Alignment.centerLeft,
          end: vertical ? Alignment.topCenter : Alignment.centerRight,
          colors: colors,
          tileMode: TileMode.mirror,
          // The colours drifting: up a curtain, quickly along a ripple's narrow
          // bands, slowly left otherwise.
          transform: _Slide(-v * (ripple ? 4 : 1.5), vertical: vertical),
        ).createShader(
          vertical
              ? Rect.fromLTWH(
                  bounds.left,
                  bounds.top,
                  bounds.width,
                  bounds.height,
                )
              : Rect.fromLTWH(
                  bounds.left,
                  bounds.top,
                  bounds.width / (ripple ? 5 : 2),
                  bounds.height,
                ),
        );
    final shown = ShaderMask(
      blendMode: BlendMode.srcIn,
      shaderCallback: shader,
      child: Text(
        text.data!,
        maxLines: text.maxLines,
        overflow: text.overflow,
        // The glow takes the shader's colours; only its strength is set here.
        style: text.style?.copyWith(
          shadows: [
            Shadow(
              color: Colors.white.withValues(alpha: 0.7 * lit),
              blurRadius: 6 * math.max(lit, 0.01),
            ),
          ],
        ),
      ),
    );
    if (look != GaiaCountFlash.halo) return shown;
    return CustomPaint(
      painter: _Halo(shader: shader, strength: lit * (dark ? 0.35 : 0.22)),
      child: shown,
    );
  }
}

/// A gradient moved along its own length by [by] of it.
class _Slide extends GradientTransform {
  const _Slide(this.by, {this.vertical = false});

  final double by;
  final bool vertical;

  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) => vertical
      ? Matrix4.translationValues(0, -bounds.height * by, 0)
      : Matrix4.translationValues(bounds.width * by, 0, 0);
}

/// A soft blur of the aurora's colours behind the count, at [strength].
class _Halo extends CustomPainter {
  _Halo({required this.shader, required this.strength});

  final Shader Function(Rect bounds) shader;
  final double strength;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).inflate(4);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(rect.height / 2)),
      Paint()
        ..shader = shader(Offset.zero & size)
        ..color = Colors.white.withValues(alpha: strength)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
    );
  }

  @override
  bool shouldRepaint(_Halo old) => true;
}
