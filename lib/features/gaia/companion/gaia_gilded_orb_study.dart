import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Debug-menu study of a gilded armillary orb: broken inked rings with gold
/// chips around a white-hot core, crossed by an anamorphic flare. Still for
/// now, with no animation.
class GaiaGildedOrbStudy extends StatelessWidget {
  const GaiaGildedOrbStudy({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Broken rings inked dark with a pale edge, gold chips riding the '
          'outer one, and a white-hot core flaring sideways. Still for now.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          height: 260,
          width: double.infinity,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            gradient: const RadialGradient(
              center: Alignment(0.3, -0.2),
              radius: 1.2,
              colors: [Color(0xFF4A1F3A), Color(0xFF241433), Color(0xFF0C0A1A)],
              stops: [0, 0.55, 1],
            ),
          ),
          child: const RepaintBoundary(
            child: CustomPaint(painter: _GildedOrbPainter(radius: 82)),
          ),
        ),
      ],
    );
  }
}

const _gold = Color(0xFFFFC46B);
const _ember = Color(0xFFFF7A2E);
const _ink = Color(0xFF180C14);
const _cream = Color(0xFFFFF3DC);

/// One great circle of the orb: its plane is turned [yaw] about the vertical
/// and [pitch] about the horizontal before being drawn face on.
class _Ring {
  const _Ring({
    required this.yaw,
    required this.pitch,
    required this.roll,
    required this.scale,
    required this.width,
    required this.seed,
    this.chips = false,
  });

  final double yaw;
  final double pitch;
  final double roll;
  final double scale;
  final double width;
  final int seed;
  final bool chips;

  /// The point at angle [a] round the ring, as (x, y, depth) with depth
  /// positive toward the viewer.
  (double, double, double) at(double a, double r) {
    var x = math.cos(a) * r * scale;
    var y = math.sin(a) * r * scale;
    var z = 0.0;
    // Pitch about x, then yaw about y, then roll in the picture plane.
    final y1 = y * math.cos(pitch) - z * math.sin(pitch);
    final z1 = y * math.sin(pitch) + z * math.cos(pitch);
    y = y1;
    z = z1;
    final x2 = x * math.cos(yaw) + z * math.sin(yaw);
    final z2 = -x * math.sin(yaw) + z * math.cos(yaw);
    x = x2;
    z = z2;
    final x3 = x * math.cos(roll) - y * math.sin(roll);
    final y3 = x * math.sin(roll) + y * math.cos(roll);
    return (x3, y3, z);
  }

  /// The ring's unbroken stretches, as (start, sweep) in radians.
  List<(double, double)> arcs() {
    final random = math.Random(seed);
    final out = <(double, double)>[];
    var a = random.nextDouble() * math.pi;
    final end = a + math.pi * 2;
    while (a < end) {
      final sweep = 0.25 + random.nextDouble() * 1.1;
      out.add((a, math.min(sweep, end - a)));
      a += sweep + 0.06 + random.nextDouble() * 0.22;
    }
    return out;
  }
}

const _rings = [
  _Ring(
    yaw: 0.6,
    pitch: 0.3,
    roll: 0.15,
    scale: 1.08,
    width: 7,
    seed: 3,
    chips: true,
  ),
  _Ring(yaw: 1.25, pitch: 0.15, roll: -0.75, scale: 0.97, width: 5.5, seed: 11),
  _Ring(yaw: 0.2, pitch: 1.2, roll: 0.35, scale: 0.94, width: 3.6, seed: 7),
  _Ring(yaw: -1.0, pitch: 0.55, roll: 0.9, scale: 0.9, width: 2.4, seed: 19),
];

class _GildedOrbPainter extends CustomPainter {
  const _GildedOrbPainter({required this.radius});

  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = radius;
    _haze(canvas, c, r);
    // Back halves first, so the core and the front halves cover them.
    for (final ring in _rings) {
      _ring(canvas, c, r, ring, front: false);
    }
    _shellEmbers(canvas, c, r, front: false);
    _core(canvas, c, r);
    for (final ring in _rings) {
      _ring(canvas, c, r, ring, front: true);
    }
    _shellEmbers(canvas, c, r, front: true);
    for (final ring in _rings.where((ring) => ring.chips)) {
      _chips(canvas, c, r, ring);
    }
    _sparks(canvas, c, r);
    _embers(canvas, c, r);
    _flare(canvas, c, size, r);
  }

  void _haze(Canvas canvas, Offset c, double r) {
    canvas.drawCircle(
      c,
      r * 1.6,
      Paint()
        ..shader = ui.Gradient.radial(
          c,
          r * 1.6,
          [
            _ember.withValues(alpha: 0.32),
            const Color(0xFF8A2A3A).withValues(alpha: 0.14),
            Colors.transparent,
          ],
          [0, 0.5, 1],
        ),
    );
    // The sphere's dark body, so the rings read against it.
    canvas.drawCircle(
      c,
      r * 0.98,
      Paint()
        ..shader = ui.Gradient.radial(
          c + Offset(r * 0.2, r * 0.25),
          r,
          [
            Colors.transparent,
            _ink.withValues(alpha: 0.15),
            _ink.withValues(alpha: 0.35),
          ],
          [0, 0.6, 1],
        ),
    );
  }

  void _ring(
    Canvas canvas,
    Offset c,
    double r,
    _Ring ring, {
    required bool front,
  }) {
    final ink = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.butt
      ..strokeWidth = ring.width
      ..color = _ink.withValues(alpha: front ? 0.95 : 0.55);
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = front ? 1.3 : 0.8
      ..color = _cream.withValues(alpha: front ? 0.95 : 0.3);
    final glow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..blendMode = BlendMode.plus
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3)
      ..color = _gold.withValues(alpha: 0.35);
    const step = 0.03;
    for (final (start, sweep) in ring.arcs()) {
      // Split each arc where it crosses between the back and front halves.
      Path? inkPath;
      Path? edgePath;
      for (var a = start; a <= start + sweep; a += step) {
        final (x, y, z) = ring.at(a, r);
        final (ex, ey, _) = ring.at(a, r + ring.width * 0.55);
        if ((z >= 0) != front) {
          if (inkPath != null) {
            _strokeRing(canvas, inkPath, edgePath!, ink, edge, glow, front);
          }
          inkPath = null;
          edgePath = null;
          continue;
        }
        if (inkPath == null) {
          inkPath = Path()..moveTo(c.dx + x, c.dy + y);
          edgePath = Path()..moveTo(c.dx + ex, c.dy + ey);
        } else {
          inkPath.lineTo(c.dx + x, c.dy + y);
          edgePath!.lineTo(c.dx + ex, c.dy + ey);
        }
      }
      if (inkPath != null) {
        _strokeRing(canvas, inkPath, edgePath!, ink, edge, glow, front);
      }
    }
  }

  void _strokeRing(
    Canvas canvas,
    Path ink,
    Path edge,
    Paint inkPaint,
    Paint edgePaint,
    Paint glowPaint,
    bool front,
  ) {
    canvas.drawPath(ink, inkPaint);
    if (front) canvas.drawPath(edge, glowPaint);
    canvas.drawPath(edge, edgePaint);
  }

  /// Glowing gold blocks set into the ring, turned along it.
  void _chips(Canvas canvas, Offset c, double r, _Ring ring) {
    final random = math.Random(ring.seed + 100);
    final glow = Paint()
      ..blendMode = BlendMode.plus
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);
    final fill = Paint();
    for (var a = 0.0; a < math.pi * 2; a += 0.33) {
      if (random.nextDouble() < 0.2) continue;
      final (x, y, z) = ring.at(a, r);
      final (nx, ny, _) = ring.at(a + 0.01, r);
      final front = z >= 0;
      final p = c + Offset(x, y);
      final angle = math.atan2(ny - y, nx - x);
      final w = (front ? 10.0 : 6.0) + random.nextDouble() * 4;
      final h = front ? 7.0 : 4.5;
      canvas.save();
      canvas.translate(p.dx, p.dy);
      canvas.rotate(angle);
      glow.color = _ember.withValues(alpha: front ? 0.8 : 0.35);
      canvas.drawRect(
        Rect.fromCenter(center: Offset.zero, width: w * 1.8, height: h * 2),
        glow,
      );
      fill.color = Color.lerp(
        _gold,
        _cream,
        front ? 0.6 : 0.1,
      )!.withValues(alpha: front ? 1 : 0.55);
      canvas.drawRect(
        Rect.fromCenter(center: Offset.zero, width: w, height: h),
        fill,
      );
      // A dark notch on one side, like a lit window in a block.
      fill.color = _ink.withValues(alpha: front ? 0.7 : 0.4);
      canvas.drawRect(Rect.fromLTWH(-w / 2, -h / 2, w * 0.35, h * 0.55), fill);
      canvas.restore();
    }
  }

  void _core(Canvas canvas, Offset c, double r) {
    final add = Paint()..blendMode = BlendMode.plus;
    for (final (radius, color, alpha) in [
      (r * 0.5, _ember, 0.45),
      (r * 0.3, _gold, 0.65),
      (r * 0.14, const Color(0xFFFFE7B0), 0.95),
    ]) {
      add.shader = ui.Gradient.radial(c, radius, [
        color.withValues(alpha: alpha),
        color.withValues(alpha: 0),
      ]);
      canvas.drawCircle(c, radius, add);
    }
    add.shader = null;
    // Rays: thin wedges of light thrown out of the core.
    final random = math.Random(5);
    add.maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.2);
    for (var i = 0; i < 36; i++) {
      final a = i / 36 * math.pi * 2 + random.nextDouble() * 0.12;
      final length = r * (0.35 + random.nextDouble() * 0.75);
      final spread = 0.03 + random.nextDouble() * 0.03;
      add.color = Color.lerp(
        _gold,
        _cream,
        random.nextDouble(),
      )!.withValues(alpha: 0.4 + random.nextDouble() * 0.45);
      canvas.drawPath(
        Path()
          ..moveTo(
            c.dx + math.cos(a - spread) * r * 0.06,
            c.dy + math.sin(a - spread) * r * 0.06,
          )
          ..lineTo(c.dx + math.cos(a) * length, c.dy + math.sin(a) * length)
          ..lineTo(
            c.dx + math.cos(a + spread) * r * 0.06,
            c.dy + math.sin(a + spread) * r * 0.06,
          )
          ..close(),
        add,
      );
    }
    add.maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);
    add.color = Colors.white;
    canvas.drawCircle(c, r * 0.06, add);
    add.maskFilter = null;
    canvas.drawCircle(c, r * 0.035, add);
  }

  void _sparks(Canvas canvas, Offset c, double r) {
    final random = math.Random(23);
    final paint = Paint()..blendMode = BlendMode.plus;
    for (var i = 0; i < 26; i++) {
      final a = random.nextDouble() * math.pi * 2;
      final d = r * (0.85 + random.nextDouble() * 0.6);
      final p = c + Offset(math.cos(a) * d, math.sin(a) * d);
      paint.color = _gold.withValues(alpha: 0.3 + random.nextDouble() * 0.6);
      canvas.drawRect(
        Rect.fromCenter(
          center: p,
          width: 1 + random.nextDouble() * 2.2,
          height: 1 + random.nextDouble() * 1.6,
        ),
        paint,
      );
    }
  }

  /// Glowing embers drifting round the orb, thickest near its rim, some
  /// drawn out into short upward streaks.
  void _embers(Canvas canvas, Offset c, double r) {
    final random = math.Random(31);
    for (var i = 0; i < 70; i++) {
      final a = random.nextDouble() * math.pi * 2;
      // Squaring the spread keeps most embers close to the rim.
      final spread = random.nextDouble();
      final d = r * (0.75 + spread * spread * 1.3);
      _drawEmber(
        canvas,
        c + Offset(math.cos(a) * d * 1.15, math.sin(a) * d),
        size: 0.8 + random.nextDouble() * random.nextDouble() * 2.6,
        stretch: random.nextDouble() < 0.35 ? 2 + random.nextDouble() * 3 : 1,
        heat: random.nextDouble(),
        angle: -math.pi / 2 + (random.nextDouble() - 0.5) * 0.9,
      );
    }
  }

  /// Embers resting on the orb's surface, so they trace the sphere: the far
  /// side's dim and drawn behind the core, the near side's bright over it.
  void _shellEmbers(Canvas canvas, Offset c, double r, {required bool front}) {
    final random = math.Random(57);
    for (var i = 0; i < 110; i++) {
      // Uniform over the sphere: height uniform, angle round it uniform.
      final y = random.nextDouble() * 2 - 1;
      final phi = random.nextDouble() * math.pi * 2;
      final across = math.sqrt(1 - y * y);
      final z = across * math.sin(phi);
      final size = 0.7 + random.nextDouble() * random.nextDouble() * 2.2;
      final heat = random.nextDouble();
      if ((z >= 0) != front) continue;
      _drawEmber(
        canvas,
        c + Offset(across * math.cos(phi) * r * 0.96, y * r * 0.96),
        size: size,
        stretch: 1,
        heat: heat,
        angle: 0,
        // Fainter toward the far pole, so the sphere reads as round.
        fade: 0.3 + 0.7 * (z + 1) / 2,
      );
    }
  }

  /// One ember: a soft halo round a hot point, turned to [angle] and drawn
  /// out [stretch] times along it.
  void _drawEmber(
    Canvas canvas,
    Offset p, {
    required double size,
    required double stretch,
    required double heat,
    required double angle,
    double fade = 1,
  }) {
    canvas.save();
    canvas.translate(p.dx, p.dy);
    canvas.rotate(angle);
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset.zero,
        width: size * 4 * stretch,
        height: size * 4,
      ),
      Paint()
        ..blendMode = BlendMode.plus
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3)
        ..color = Color.lerp(
          const Color(0xFFFF4A1C),
          _ember,
          heat,
        )!.withValues(alpha: (0.35 + heat * 0.35) * fade),
    );
    canvas.drawOval(
      Rect.fromCenter(center: Offset.zero, width: size * stretch, height: size),
      Paint()
        ..blendMode = BlendMode.plus
        ..color = Color.lerp(
          _gold,
          _cream,
          heat,
        )!.withValues(alpha: (0.6 + heat * 0.4) * fade),
    );
    canvas.restore();
  }

  /// The anamorphic streak across the whole tile, with a few coloured ghosts
  /// along it.
  void _flare(Canvas canvas, Offset c, Size size, double r) {
    final add = Paint()..blendMode = BlendMode.plus;
    final across = Rect.fromLTRB(0, c.dy - 7, size.width, c.dy + 7);
    add
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5)
      ..shader = ui.Gradient.linear(
        across.centerLeft,
        across.centerRight,
        [
          Colors.transparent,
          _ember.withValues(alpha: 0.45),
          _gold.withValues(alpha: 0.6),
          _ember.withValues(alpha: 0.45),
          Colors.transparent,
        ],
        [0, 0.3, 0.5, 0.7, 1],
      );
    canvas.drawRect(across, add);
    add
      ..maskFilter = null
      ..shader = ui.Gradient.linear(
        across.centerLeft,
        across.centerRight,
        [
          Colors.transparent,
          _cream.withValues(alpha: 0.7),
          Colors.white,
          _cream.withValues(alpha: 0.7),
          Colors.transparent,
        ],
        [0, 0.25, 0.5, 0.75, 1],
      );
    canvas.drawRect(Rect.fromLTRB(0, c.dy - 0.7, size.width, c.dy + 0.7), add);
    // A short, fainter vertical streak through the core.
    add.shader = ui.Gradient.linear(
      c - Offset(0, r * 1.1),
      c + Offset(0, r * 1.1),
      [Colors.transparent, _cream.withValues(alpha: 0.6), Colors.transparent],
      [0, 0.5, 1],
    );
    canvas.drawRect(
      Rect.fromCenter(center: c, width: 1.2, height: r * 2.2),
      add,
    );
    add
      ..shader = null
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);
    for (final (dx, color, radius) in [
      (-r * 1.55, const Color(0xFF7CFFB0), 7.0),
      (r * 1.25, _gold, 12.0),
      (r * 1.7, const Color(0xFFFF5A8A), 6.0),
    ]) {
      add.color = color.withValues(alpha: 0.35);
      canvas.drawCircle(c + Offset(dx, 0), radius, add);
    }
  }

  @override
  bool shouldRepaint(_GildedOrbPainter oldDelegate) =>
      oldDelegate.radius != radius;
}
