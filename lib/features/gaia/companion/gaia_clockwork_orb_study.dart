import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Debug-menu study of a clockwork orb in cold blue: a broken ring of steel
/// plates, glowing tilted dials with ticks round a dark hub, an axle driven
/// through it, stray lightning and four-point sparkles. Still for now, with
/// no animation.
class GaiaClockworkOrbStudy extends StatelessWidget {
  const GaiaClockworkOrbStudy({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Steel plates broken round a tilted ring, white dials ticking round '
          'a dark hub, an axle through the middle, and sparks off the edges. '
          'Still for now.',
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
              center: Alignment(-0.1, -0.2),
              radius: 1.2,
              colors: [Color(0xFF3A3FA8), Color(0xFF1A1D5E), Color(0xFF070922)],
              stops: [0, 0.55, 1],
            ),
          ),
          child: const RepaintBoundary(
            child: CustomPaint(painter: _ClockworkOrbPainter(radius: 82)),
          ),
        ),
      ],
    );
  }
}

const _steel = Color(0xFF4A62B0);
const _steelLight = Color(0xFFA9BBF2);
const _steelDark = Color(0xFF151A4A);
const _halo = Color(0xFF8C9CFF);
const _frost = Color(0xFFE8EDFF);
const _night = Color(0xFF0B0E30);

typedef _V = (double, double, double);

_V _add(_V a, _V b) => (a.$1 + b.$1, a.$2 + b.$2, a.$3 + b.$3);
_V _scale(_V a, double k) => (a.$1 * k, a.$2 * k, a.$3 * k);
double _dot(_V a, _V b) => a.$1 * b.$1 + a.$2 * b.$2 + a.$3 * b.$3;
_V _unit(_V a) => _scale(a, 1 / math.sqrt(_dot(a, a)));
_V _cross(_V a, _V b) => (
  a.$2 * b.$3 - a.$3 * b.$2,
  a.$3 * b.$1 - a.$1 * b.$3,
  a.$1 * b.$2 - a.$2 * b.$1,
);

/// Distance from the eye to the picture plane, in pixels: a mild perspective,
/// so near parts swell a little and far ones shrink.
const _focal = 900.0;
const _eye = (0.0, 0.0, _focal);

Offset _project(Offset c, _V v) {
  final s = _focal / (_focal - v.$3);
  return c + Offset(v.$1 * s, v.$2 * s);
}

/// Key light from the upper left and a little in front.
final _key = _unit((-0.45, -0.7, 0.55));
final _keyHalf = _unit(_add(_key, (0.0, 0.0, 1.0)));

/// Fill light from the glowing dials, low and in front.
final _fill = _unit((0.3, 0.55, 0.8));

/// The colour of a surface facing [n]: diffuse and specular from the key
/// light, a blue fill from the dials, and [emissive] for parts that glow.
Color _shade(_V n, Color base, {double gloss = 0.8, double emissive = 0}) {
  final diffuse = math.max(0.0, _dot(n, _key));
  final fill = math.max(0.0, _dot(n, _fill)) * 0.3;
  final spec = math.pow(math.max(0.0, _dot(n, _keyHalf)), 30) * gloss;
  var color = Color.lerp(
    _night,
    base,
    (0.15 + diffuse * 0.85).clamp(0.0, 1.0),
  )!;
  color = Color.lerp(color, _halo, fill)!;
  color = Color.lerp(color, Colors.white, spec.clamp(0.0, 1.0))!;
  return Color.lerp(color, base, emissive)!;
}

/// The light falls from the upper left: 1 facing it, 0 facing away. For
/// flat glowing lines, where a full normal would be overkill.
double _lit(Offset dir) {
  const light = Offset(-0.6, -0.8);
  final d = dir.distance;
  if (d == 0) return 0.5;
  return ((dir.dx * light.dx + dir.dy * light.dy) / d) * 0.5 + 0.5;
}

/// A tilted circle: its plane is turned [pitch] about the horizontal, [yaw]
/// about the vertical, then [roll] in the picture plane.
class _Plane {
  const _Plane(this.yaw, this.pitch, this.roll);

  final double yaw;
  final double pitch;
  final double roll;

  /// A point given in the plane's own axes (z along its normal), turned into
  /// the scene.
  _V local(double x, double y, double z) {
    final y1 = y * math.cos(pitch) - z * math.sin(pitch);
    final z1 = y * math.sin(pitch) + z * math.cos(pitch);
    final x2 = x * math.cos(yaw) + z1 * math.sin(yaw);
    final z2 = -x * math.sin(yaw) + z1 * math.cos(yaw);
    return (
      x2 * math.cos(roll) - y1 * math.sin(roll),
      x2 * math.sin(roll) + y1 * math.cos(roll),
      z2,
    );
  }

  /// The point at angle [a] on the circle of [radius], lifted [h] off the
  /// plane, as (x, y, depth) with depth positive toward the viewer.
  _V at(double a, double radius, [double h = 0]) =>
      local(math.cos(a) * radius, math.sin(a) * radius, h);

  Offset point(Offset c, double a, double radius, [double h = 0]) =>
      _project(c, at(a, radius, h));

  Path arc(Offset c, double radius, double from, double to, [double h = 0]) {
    final path = Path();
    for (var a = from; a <= to + 1e-9; a += 0.03) {
      final p = point(c, math.min(a, to), radius, h);
      a == from ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    return path;
  }

  /// +1 when the plane's top side faces the viewer, -1 when its underside
  /// does.
  double get facing => local(0, 0, 1).$3 >= 0 ? 1 : -1;
}

const _outer = _Plane(0.35, 0.95, 0.75);

/// The axle's direction: down to the right and toward the viewer.
final _axis = _unit((0.5, 0.72, 0.75));

/// The dials, bezel and hub gear lie square to the axle, so it runs through
/// their centre: the plane's normal is turned onto [_axis].
final _dial = _Plane(math.atan2(_axis.$1, _axis.$3), math.asin(-_axis.$2), 0);
final _axisSide = _unit(_cross(_axis, (0.0, 0.0, 1.0)));
final _axisUp = () {
  final up = _cross(_axisSide, _axis);
  return up.$3 >= 0 ? up : _scale(up, -1);
}();

/// One piece of something solid, drawn far to near by [depth].
typedef _Piece = (double depth, void Function() draw);

class _ClockworkOrbPainter extends CustomPainter {
  const _ClockworkOrbPainter({required this.radius});

  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = radius;
    _nebula(canvas, c, size, r);
    _smoke(canvas, c, r, front: false);
    _plates(canvas, c, r, front: false);
    _bezel(canvas, c, r, front: false);
    _dials(canvas, c, r);
    _axle(canvas, c, r, front: false);
    _rays(canvas, c, r);
    _hub(canvas, c, r);
    _axle(canvas, c, r, front: true);
    _bezel(canvas, c, r, front: true);
    _plates(canvas, c, r, front: true);
    _smoke(canvas, c, r, front: true);
    _lightning(canvas, c, r);
    _sparkles(canvas, c, r);
    _grain(canvas, size);
  }

  /// A solid ring segment in [plane]: angles [a0] to [a1], radii [ri] to
  /// [ro], [t] thick either side of the plane. Only the faces turned to the
  /// eye are drawn, far ones first, each lit by [_shade]. [coreLight] tints
  /// faces turned toward the orb's centre with the dials' glow, and [dim]
  /// sinks the whole block into shadow.
  void _block(
    Canvas canvas,
    Offset c,
    _Plane plane,
    double a0,
    double a1,
    double ri,
    double ro,
    double t,
    Color base, {
    int steps = 4,
    double gloss = 0.8,
    double emissive = 0,
    double coreLight = 0,
    double dim = 0,
  }) {
    final faces = <(List<_V>, _V)>[];
    // Curved walls are built from strips; outlining each would draw seams.
    final strips = <List<_V>>{};
    final up = plane.local(0, 0, 1);
    final angles = [
      for (var k = 0; k <= steps; k++) a0 + (a1 - a0) * k / steps,
    ];
    for (final h in [t, -t]) {
      faces.add((
        [
          for (final a in angles) plane.at(a, ro, h),
          for (final a in angles.reversed) plane.at(a, ri, h),
        ],
        _scale(up, h.sign),
      ));
    }
    // The curved outer and inner walls, a strip per step so the light rolls
    // across them.
    for (var k = 0; k < steps; k++) {
      final x = angles[k];
      final y = angles[k + 1];
      final mid = (x + y) / 2;
      final radial = plane.local(math.cos(mid), math.sin(mid), 0);
      for (final (radius, sign) in [(ro, 1.0), (ri, -1.0)]) {
        final strip = [
          plane.at(x, radius, t),
          plane.at(y, radius, t),
          plane.at(y, radius, -t),
          plane.at(x, radius, -t),
        ];
        strips.add(strip);
        faces.add((strip, _scale(radial, sign)));
      }
    }
    for (final (a, sign) in [(a0, -1.0), (a1, 1.0)]) {
      faces.add((
        [
          plane.at(a, ri, t),
          plane.at(a, ro, t),
          plane.at(a, ro, -t),
          plane.at(a, ri, -t),
        ],
        _scale(plane.local(-math.sin(a), math.cos(a), 0), sign),
      ));
    }
    _V centre(List<_V> f) =>
        _scale(f.fold((0.0, 0.0, 0.0), _add), 1 / f.length);
    final visible = [
      for (final f in faces)
        if (_dot(f.$2, _add(_eye, _scale(centre(f.$1), -1))) > 0) f,
    ]..sort((a, b) => centre(a.$1).$3.compareTo(centre(b.$1).$3));
    final fill = Paint();
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.6
      ..strokeJoin = StrokeJoin.round;
    for (final (points, normal) in visible) {
      final path = Path()
        ..addPolygon([for (final v in points) _project(c, v)], true);
      var color = _shade(normal, base, gloss: gloss, emissive: emissive);
      if (coreLight > 0) {
        final toCore = _unit(_scale(centre(points), -1));
        final k = math.max(0.0, _dot(normal, toCore)) * coreLight;
        color = Color.lerp(color, _halo, k)!;
      }
      color = Color.lerp(color, _night, dim)!;
      fill.color = color;
      canvas.drawPath(path, fill);
      if (strips.contains(points)) continue;
      edge.color = Color.lerp(color, _frost, 0.3)!.withValues(alpha: 0.5);
      canvas.drawPath(path, edge);
    }
  }

  /// Soft clouds and smeared streaks behind everything, so the backdrop has
  /// depth instead of one flat gradient.
  void _nebula(Canvas canvas, Offset c, Size size, double r) {
    canvas.drawCircle(
      c,
      r * 1.8,
      Paint()
        ..shader = ui.Gradient.radial(
          c,
          r * 1.8,
          [
            _halo.withValues(alpha: 0.4),
            const Color(0xFF5A4FD8).withValues(alpha: 0.15),
            Colors.transparent,
          ],
          [0, 0.5, 1],
        ),
    );
    final random = math.Random(4);
    final cloud = Paint()
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 22);
    for (var i = 0; i < 18; i++) {
      final p = Offset(
        random.nextDouble() * size.width,
        random.nextDouble() * size.height,
      );
      cloud.color = Color.lerp(
        const Color(0xFF6C5CF0),
        const Color(0xFF9FC2FF),
        random.nextDouble(),
      )!.withValues(alpha: 0.06 + random.nextDouble() * 0.12);
      canvas.save();
      canvas.translate(p.dx, p.dy);
      canvas.rotate(random.nextDouble() * math.pi);
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset.zero,
          width: 60 + random.nextDouble() * 140,
          height: 20 + random.nextDouble() * 50,
        ),
        cloud,
      );
      canvas.restore();
    }
    // Long diagonal smears, as if the light were moving fast.
    final smear = Paint()
      ..blendMode = BlendMode.plus
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3);
    for (var i = 0; i < 14; i++) {
      final p =
          c +
          Offset(
            (random.nextDouble() - 0.5) * size.width,
            (random.nextDouble() - 0.5) * size.height,
          );
      final length = 40 + random.nextDouble() * 120;
      smear.color = _frost.withValues(alpha: 0.03 + random.nextDouble() * 0.06);
      canvas.save();
      canvas.translate(p.dx, p.dy);
      canvas.rotate(-0.6 + random.nextDouble() * 0.2);
      canvas.drawRect(
        Rect.fromCenter(
          center: Offset.zero,
          width: length,
          height: 1 + random.nextDouble() * 3,
        ),
        smear,
      );
      canvas.restore();
    }
  }

  /// A wisp of white smoke trailing the plate ring, built from many faint
  /// blurred puffs.
  void _smoke(Canvas canvas, Offset c, double r, {required bool front}) {
    final random = math.Random(13);
    final puff = Paint()
      ..blendMode = BlendMode.plus
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7);
    for (final (from, to) in [(1.6, 3.7), (5.3, 6.0)]) {
      for (var a = from; a < to; a += 0.035) {
        final drift = random.nextDouble();
        final size = 3 + random.nextDouble() * 9;
        final alpha = random.nextDouble();
        final (_, _, z) = _outer.at(a, r);
        if ((z >= 0) != front) continue;
        // Thickest in the middle of the wisp, fading at its ends.
        final fade = math.sin((a - from) / (to - from) * math.pi);
        final p = _outer.point(c, a, r * (1.55 + drift * 0.22));
        puff.color = _frost.withValues(alpha: (0.07 + alpha * 0.14) * fade);
        canvas.drawCircle(p, size, puff);
      }
    }
  }

  /// The broken outer ring: solid plates, drawn far to near, with panel
  /// lines, rivets, scratches and the odd lit window on their visible face.
  void _plates(Canvas canvas, Offset c, double r, {required bool front}) {
    final random = math.Random(9);
    final pieces = <_Piece>[];
    var a = 0.4;
    var index = 0;
    while (a < 0.4 + math.pi * 2) {
      final sweep = 0.14 + random.nextDouble() * 0.26;
      final inner = r * (1.32 + random.nextDouble() * 0.1);
      final outer = inner + r * (0.12 + random.nextDouble() * 0.16);
      final gap = 0.04 + (random.nextDouble() < 0.12 ? 0.3 : 0.02);
      final (_, _, z) = _outer.at(a + sweep / 2, r);
      if ((z >= 0) == front) {
        final start = a;
        final seed = index * 31 + 7;
        pieces.add((
          z,
          () => _plate(
            canvas,
            c,
            r,
            start,
            sweep,
            inner,
            outer,
            math.Random(seed),
            front,
          ),
        ));
      }
      a += sweep + gap;
      index++;
    }
    pieces.sort((x, y) => x.$1.compareTo(y.$1));
    for (final (_, draw) in pieces) {
      draw();
    }
  }

  void _plate(
    Canvas canvas,
    Offset c,
    double r,
    double a,
    double sweep,
    double inner,
    double outer,
    math.Random random,
    bool front,
  ) {
    final thick = r * 0.07;
    final dim = front ? 0.0 : 0.45;
    final tone = random.nextDouble();
    _block(
      canvas,
      c,
      _outer,
      a,
      a + sweep,
      inner,
      outer,
      thick,
      Color.lerp(_steel, _steelLight, tone * 0.4)!,
      steps: 5,
      coreLight: 0.45,
      dim: dim,
    );

    // Details sit on whichever flat face is turned to the viewer.
    final h = _outer.facing * thick;
    Offset q(double t, double u) =>
        _outer.point(c, a + sweep * t, inner + (outer - inner) * u, h);
    List<Offset> quad(double t0, double t1, double u0, double u1) => [
      for (var t = 0.0; t <= 1.0001; t += 0.2) q(t0 + (t1 - t0) * t, u1),
      for (var t = 1.0; t >= -0.0001; t -= 0.2) q(t0 + (t1 - t0) * t, u0),
    ];
    final face = Path()..addPolygon(quad(0, 1, 0, 1), true);
    final alpha = front ? 1.0 : 0.5;
    final lit = _lit(q(0.5, 0.5) - c);

    canvas.save();
    canvas.clipPath(face);

    final grit = Paint();
    for (var i = 0; i < 40; i++) {
      final p = q(random.nextDouble(), random.nextDouble());
      grit.color = (random.nextBool() ? _frost : _night).withValues(
        alpha: (0.08 + random.nextDouble() * 0.15) * alpha,
      );
      canvas.drawCircle(p, 0.5 + random.nextDouble() * 0.6, grit);
    }

    final scratch = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.5
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 5; i++) {
      final t = random.nextDouble();
      final u = random.nextDouble();
      scratch.color = _frost.withValues(
        alpha: (0.15 + random.nextDouble() * 0.25) * alpha,
      );
      canvas.drawLine(
        q(t, u),
        q(
          t + 0.15 + random.nextDouble() * 0.3,
          u + (random.nextDouble() - 0.5) * 0.3,
        ),
        scratch,
      );
    }

    // An engraved panel: a dark groove with a pale lip on its lit side.
    final panel = Path()..addPolygon(quad(0.12, 0.88, 0.25, 0.75), true);
    if (random.nextDouble() < 0.35) {
      // A lit window sunk into the panel, darker where its rim shades it.
      canvas.drawPath(
        panel,
        Paint()
          ..shader = ui.Gradient.linear(
            q(0.12, 0.75),
            q(0.88, 0.25),
            [
              _frost.withValues(alpha: 0.9 * alpha),
              _halo.withValues(alpha: 0.75 * alpha),
              const Color(0xFF3B47B8).withValues(alpha: 0.85 * alpha),
            ],
            [0, 0.4, 1],
          ),
      );
      canvas.drawPath(
        panel,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.5)
          ..color = _night.withValues(alpha: 0.55 * alpha),
      );
      final slat = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = _night.withValues(alpha: 0.6 * alpha);
      for (final t in [0.4, 0.62]) {
        canvas.drawLine(q(t, 0.25), q(t, 0.75), slat);
      }
    }
    canvas.drawPath(
      panel.shift(const Offset(0.6, 0.8)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.7
        ..color = _frost.withValues(alpha: 0.35 * alpha),
    );
    canvas.drawPath(
      panel,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9
        ..color = _night.withValues(alpha: 0.75 * alpha),
    );

    // Domed rivets: a shadow, a body, and a pinpoint of light.
    for (final (t, u) in [
      (0.05, 0.12),
      (0.95, 0.12),
      (0.05, 0.88),
      (0.95, 0.88),
    ]) {
      final p = q(t, u);
      canvas.drawCircle(
        p + const Offset(0.6, 0.8),
        1.5,
        Paint()..color = _night.withValues(alpha: 0.7 * alpha),
      );
      canvas.drawCircle(
        p,
        1.3,
        Paint()
          ..shader = ui.Gradient.radial(
            p - const Offset(0.4, 0.5),
            1.6,
            [
              _frost.withValues(alpha: alpha),
              _steel.withValues(alpha: alpha),
              _steelDark.withValues(alpha: alpha),
            ],
            [0, 0.4, 1],
          ),
      );
    }
    canvas.restore();

    if (front) {
      // The outer rim catches the dials' light.
      canvas.drawPath(
        Path()..addPolygon([
          for (var t = 0.0; t <= 1.0001; t += 0.1) q(t, 1),
        ], false),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..blendMode = BlendMode.plus
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3)
          ..color = _halo.withValues(alpha: 0.15 + lit * 0.35),
      );
    }
  }

  /// The dial's metal bezel: a solid ring cut into short blocks so it can be
  /// drawn far to near, with a glowing inlay round its top.
  void _bezel(Canvas canvas, Offset c, double r, {required bool front}) {
    const count = 48;
    const full = math.pi * 2;
    final thick = r * 0.04;
    final pieces = <_Piece>[];
    for (var i = 0; i < count; i++) {
      final a0 = i / count * full;
      final a1 = (i + 1) / count * full + 0.002;
      final (_, _, z) = _dial.at((a0 + a1) / 2, r);
      if ((z >= 0) != front) continue;
      pieces.add((
        z,
        () => _block(
          canvas,
          c,
          _dial,
          a0,
          a1,
          r * 0.93,
          r * 1.04,
          thick,
          _steel,
          steps: 1,
          gloss: 1,
          coreLight: 0.6,
        ),
      ));
    }
    pieces.sort((x, y) => x.$1.compareTo(y.$1));
    for (final (_, draw) in pieces) {
      draw();
    }

    // The glowing inlay on the bezel's top, with a faint colour fringe.
    final h = _dial.facing * thick;
    for (var a = 0.0; a < full; a += 0.1) {
      final (_, _, z) = _dial.at(a + 0.05, r);
      if ((z >= 0) != front) continue;
      final path = _dial.arc(c, r * 0.985, a, a + 0.11, h);
      final lit = _lit(_dial.point(c, a, r) - c);
      for (final (shift, color) in [
        (const Offset(-1.4, 0.7), const Color(0xFFFF6FD8)),
        (const Offset(1.4, -0.7), const Color(0xFF6FE8FF)),
      ]) {
        canvas.drawPath(
          path.shift(shift),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2
            ..blendMode = BlendMode.plus
            ..color = color.withValues(alpha: 0.3),
        );
      }
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6
          ..blendMode = BlendMode.plus
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4)
          ..color = _halo.withValues(alpha: 0.5),
      );
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8
          ..blendMode = BlendMode.plus
          ..color = _frost.withValues(alpha: 0.55 + lit * 0.45),
      );
    }
    if (!front) return;
    // Tapered streaks of light swinging round outside the dial.
    final glow = Paint()
      ..style = PaintingStyle.stroke
      ..blendMode = BlendMode.plus
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.5);
    for (final (start, length, radius) in [(3.6, 1.6, 1.1), (0.2, 1.1, 1.14)]) {
      for (var k = 0; k < 12; k++) {
        final t = k / 12;
        final a = start + length * t;
        glow
          ..strokeWidth = 0.5 + t * 3
          ..color = _frost.withValues(alpha: t * 0.8);
        canvas.drawPath(
          _dial.arc(c, r * radius, a, a + length / 12 + 0.01),
          glow,
        );
      }
    }
  }

  /// The glowing face inside the bezel: rings of uneven light, ticks, and a
  /// band of raised glowing teeth.
  void _dials(Canvas canvas, Offset c, double r) {
    const full = math.pi * 2;
    final random = math.Random(21);

    final disc = Path()
      ..addPolygon([
        for (var a = 0.0; a < full; a += 0.05) _dial.point(c, a, r * 0.93),
      ], true);
    canvas.drawPath(
      disc,
      Paint()
        ..blendMode = BlendMode.plus
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14)
        ..color = _halo.withValues(alpha: 0.26),
    );

    final glow = Paint()
      ..style = PaintingStyle.stroke
      ..blendMode = BlendMode.plus;
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..blendMode = BlendMode.plus;
    for (final (radius, width) in [
      (r * 0.74, 1.0),
      (r * 0.62, 2.0),
      (r * 0.36, 1.4),
    ]) {
      for (final (blur, spread, alpha) in [(10.0, 6.0, 0.3), (3.0, 2.5, 0.5)]) {
        glow
          ..strokeWidth = width * spread
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, blur)
          ..color = _halo.withValues(alpha: alpha);
        canvas.drawPath(_dial.arc(c, radius, 0, full), glow);
      }
      for (var a = 0.0; a < full; a += 0.12) {
        final lit = _lit(_dial.point(c, a, radius) - c);
        line
          ..strokeWidth = width * (0.7 + random.nextDouble() * 0.6)
          ..color = _frost.withValues(
            alpha: (0.45 + lit * 0.55) * (0.75 + random.nextDouble() * 0.25),
          );
        canvas.drawPath(_dial.arc(c, radius, a, a + 0.13), line);
      }
    }

    line.strokeCap = StrokeCap.butt;
    for (var i = 0; i < 60; i++) {
      final a = i / 60 * full;
      final long = i % 5 == 0;
      final lit = _lit(_dial.point(c, a, r) - c);
      line
        ..strokeWidth = long ? 2.2 : 1.0
        ..color = _frost.withValues(alpha: 0.5 + lit * 0.5);
      canvas.drawLine(
        _dial.point(c, a, r * 0.92),
        _dial.point(c, a, r * (long ? 0.8 : 0.86 + random.nextDouble() * 0.03)),
        line,
      );
    }
    line.strokeWidth = 0.6;
    for (var i = 0; i < 120; i++) {
      final a = i / 120 * full;
      line.color = _frost.withValues(alpha: 0.35 + random.nextDouble() * 0.3);
      canvas.drawLine(
        _dial.point(c, a, r * 0.74),
        _dial.point(c, a, r * (i.isEven ? 0.7 : 0.72)),
        line,
      );
    }

    // Raised glowing teeth, each a small solid block with light under it.
    final pieces = <_Piece>[];
    for (var i = 0; i < 24; i++) {
      if (random.nextDouble() < 0.12) continue;
      final a = i / 24 * full;
      final to = a + full / 24 * 0.55;
      final (_, _, z) = _dial.at(a, r * 0.5);
      pieces.add((
        z,
        () {
          canvas.drawPath(
            _dial.arc(c, r * 0.5, a, to),
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 10
              ..blendMode = BlendMode.plus
              ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5)
              ..color = _halo.withValues(alpha: 0.5),
          );
          _block(
            canvas,
            c,
            _dial,
            a,
            to,
            r * 0.46,
            r * 0.54,
            r * 0.025,
            const Color(0xFFDCE4FF),
            steps: 2,
            gloss: 1,
            emissive: 0.85,
          );
        },
      ));
    }
    pieces.sort((x, y) => x.$1.compareTo(y.$1));
    for (final (_, draw) in pieces) {
      draw();
    }
  }

  /// Fine rays thrown out of the core, behind the axle and hub.
  void _rays(Canvas canvas, Offset c, double r) {
    final random = math.Random(5);
    final add = Paint()
      ..blendMode = BlendMode.plus
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.2);
    for (var i = 0; i < 64; i++) {
      final a = random.nextDouble() * math.pi * 2;
      final length = r * (0.3 + math.pow(random.nextDouble(), 2) * 1.3);
      final spread = 0.008 + random.nextDouble() * 0.02;
      add.shader = ui.Gradient.radial(c, length, [
        _frost.withValues(alpha: 0.2 + random.nextDouble() * 0.5),
        _halo.withValues(alpha: 0),
      ]);
      canvas.drawPath(
        Path()
          ..moveTo(c.dx, c.dy)
          ..lineTo(
            c.dx + math.cos(a - spread) * length,
            c.dy + math.sin(a - spread) * length,
          )
          ..lineTo(
            c.dx + math.cos(a + spread) * length,
            c.dy + math.sin(a + spread) * length,
          )
          ..close(),
        add,
      );
    }
  }

  /// The axle as a polished steel cylinder seen in perspective, with turned
  /// grooves and solid collars. Its far half goes behind the dials, its near
  /// half in front.
  void _axle(Canvas canvas, Offset c, double r, {required bool front}) {
    const shaft = 4.0;
    final colors = _cylinder(_steel);
    final collarColors = _cylinder(Color.lerp(_steel, _steelLight, 0.2)!);
    final collars = [
      (-1.25 * r, 6.0, 9.0),
      (0.55 * r, 4.5, 13.0),
      (1.05 * r, 11.0, 10.0),
      (1.6 * r, 4.0, 8.0),
    ];
    final pieces = <_Piece>[];
    const step = 6.0;
    for (var s = -2.9 * r; s < 3.0 * r; s += step) {
      final mid = s + step / 2;
      if ((mid >= 0) != front) continue;
      if (collars.any((k) => (mid - k.$1).abs() < k.$2)) continue;
      final from = s;
      pieces.add((
        mid,
        () => _tube(canvas, c, from, from + step + 0.8, shaft, colors),
      ));
    }
    for (final (at, half, radius) in collars) {
      if ((at >= 0) != front) continue;
      pieces.add((
        at,
        () => _collar(canvas, c, at, half, radius, shaft, collarColors),
      ));
    }
    pieces.sort((x, y) => x.$1.compareTo(y.$1));
    for (final (_, draw) in pieces) {
      draw();
    }

    // Turned grooves: dark rings round the visible half of the shaft.
    final random = math.Random(17 + (front ? 1 : 0));
    final groove = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.7;
    for (
      var s = front ? 0.0 : -2.9 * r;
      s < (front ? 3.0 * r : 0);
      s += 16 + random.nextDouble() * 26
    ) {
      if (collars.any((k) => (s - k.$1).abs() < k.$2 + 1)) continue;
      groove.color = _night.withValues(alpha: 0.2 + random.nextDouble() * 0.25);
      canvas.drawPath(
        Path()
          ..addPolygon(_ring(c, _scale(_axis, s), shaft, 0, math.pi), false),
        groove,
      );
    }
  }

  /// Colours across a cylinder from one silhouette edge to the other, lit
  /// like everything else.
  List<Color> _cylinder(Color base) => [
    for (var k = 0; k <= 12; k++)
      _shade(
        _add(
          _scale(_axisSide, 1 - k / 6),
          _scale(_axisUp, math.sqrt(math.max(0.0, 1 - math.pow(1 - k / 6, 2)))),
        ),
        base,
        gloss: 1,
      ),
  ];

  /// Points round the circle of [radius] about the axle at [centre], from
  /// angle [from] to [to]; 0 to pi is the half turned to the viewer.
  List<Offset> _ring(
    Offset c,
    _V centre,
    double radius,
    double from,
    double to,
  ) => [
    for (var k = 0; k <= 24; k++)
      _project(
        c,
        _add(
          centre,
          _add(
            _scale(_axisSide, math.cos(from + (to - from) * k / 24) * radius),
            _scale(_axisUp, math.sin(from + (to - from) * k / 24) * radius),
          ),
        ),
      ),
  ];

  /// A length of cylinder from [s0] to [s1] along the axle.
  void _tube(
    Canvas canvas,
    Offset c,
    double s0,
    double s1,
    double radius,
    List<Color> colors,
  ) {
    final p0 = _scale(_axis, s0);
    final p1 = _scale(_axis, s1);
    final side = _scale(_axisSide, radius);
    final left = _project(c, _add(_scale(_axis, (s0 + s1) / 2), side));
    final right = _project(
      c,
      _add(_scale(_axis, (s0 + s1) / 2), _scale(side, -1)),
    );
    canvas.drawPath(
      Path()..addPolygon([
        _project(c, _add(p0, side)),
        _project(c, _add(p1, side)),
        _project(c, _add(p1, _scale(side, -1))),
        _project(c, _add(p0, _scale(side, -1))),
      ], true),
      Paint()
        ..shader = ui.Gradient.linear(left, right, colors, [
          for (var k = 0; k < colors.length; k++) k / (colors.length - 1),
        ]),
    );
  }

  /// A collar clamped round the axle: a short fat cylinder whose near end
  /// shows as a lit disc with bolts and the shaft coming through.
  void _collar(
    Canvas canvas,
    Offset c,
    double at,
    double half,
    double radius,
    double shaft,
    List<Color> colors,
  ) {
    // The far end first, so the body's silhouette is rounded there.
    canvas.drawPath(
      Path()..addPolygon(
        _ring(c, _scale(_axis, at - half), radius, 0, math.pi * 2),
        true,
      ),
      Paint()..color = colors[colors.length ~/ 2],
    );
    _tube(canvas, c, at - half, at + half, radius, colors);
    final cap = _scale(_axis, at + half);
    final face = _shade(_axis, _steel, gloss: 1);
    canvas.drawPath(
      Path()..addPolygon(_ring(c, cap, radius, 0, math.pi * 2), true),
      Paint()..color = face,
    );
    // A chamfer: a pale ring just inside the cap's edge, a dark one inside it.
    canvas.drawPath(
      Path()..addPolygon(_ring(c, cap, radius - 0.8, 0, math.pi * 2), true),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = _frost.withValues(alpha: 0.6),
    );
    canvas.drawPath(
      Path()..addPolygon(_ring(c, cap, radius * 0.75, 0, math.pi * 2), true),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.7
        ..color = _night.withValues(alpha: 0.6),
    );
    for (var k = 0; k < 4; k++) {
      final a = k / 4 * math.pi * 2 + 0.4;
      final p = _project(
        c,
        _add(
          cap,
          _add(
            _scale(_axisSide, math.cos(a) * radius * 0.6),
            _scale(_axisUp, math.sin(a) * radius * 0.6),
          ),
        ),
      );
      canvas.drawCircle(p, 1.1, Paint()..color = _night);
      canvas.drawCircle(
        p - const Offset(0.3, 0.3),
        0.45,
        Paint()..color = _frost,
      );
    }
    // The hole the shaft comes out of, shadowed round the shaft.
    canvas.drawPath(
      Path()..addPolygon(_ring(c, cap, shaft * 1.25, 0, math.pi * 2), true),
      Paint()..color = _night,
    );
  }

  /// The hub: a raised gear in the dial's plane, and a glossy sphere sitting
  /// on it.
  void _hub(Canvas canvas, Offset c, double r) {
    const full = math.pi * 2;
    final pieces = <_Piece>[];
    void add(double a0, double a1, double ri, double ro, double t) {
      final (_, _, z) = _dial.at((a0 + a1) / 2, (ri + ro) / 2);
      pieces.add((
        z,
        () => _block(
          canvas,
          c,
          _dial,
          a0,
          a1,
          ri,
          ro,
          t,
          _steel,
          steps: 2,
          gloss: 1,
          coreLight: 0.3,
        ),
      ));
    }

    for (var i = 0; i < 12; i++) {
      add(
        i / 12 * full,
        (i + 1) / 12 * full + 0.003,
        r * 0.1,
        r * 0.2,
        r * 0.05,
      );
    }
    for (var i = 0; i < 14; i++) {
      final a = i / 14 * full;
      add(a - 0.1, a + 0.1, r * 0.195, r * 0.26, r * 0.04);
    }
    pieces.sort((x, y) => x.$1.compareTo(y.$1));
    for (final (_, draw) in pieces) {
      draw();
    }

    final lift = _dial.facing * r * 0.05;
    final centre = _dial.point(c, 0, 0, lift);
    final sr = r * 0.13;
    // Contact shadow where the sphere sits in the gear.
    canvas.drawOval(
      Rect.fromCenter(
        center: centre + const Offset(2, 3),
        width: sr * 2.5,
        height: sr * 2,
      ),
      Paint()
        ..color = _night.withValues(alpha: 0.75)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
    canvas.drawCircle(
      centre,
      sr,
      Paint()
        ..shader = ui.Gradient.radial(
          centre + Offset(-0.35 * sr, -0.45 * sr),
          sr * 1.5,
          [_frost, _halo, const Color(0xFF2A2F8A), _night],
          [0, 0.2, 0.55, 1],
        ),
    );
    // Rim light from the dials, round the side away from the key light.
    canvas.drawCircle(
      centre,
      sr,
      Paint()
        ..blendMode = BlendMode.plus
        ..shader = ui.Gradient.radial(
          centre + Offset(-0.3 * sr, -0.35 * sr),
          sr * 1.45,
          [Colors.transparent, Colors.transparent, _halo],
          [0, 0.72, 1],
        ),
    );
    // A reflected window of light and a hard highlight.
    canvas.drawArc(
      Rect.fromCircle(center: centre, radius: sr * 0.72),
      math.pi * 0.15,
      math.pi * 0.5,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..strokeCap = StrokeCap.round
        ..blendMode = BlendMode.plus
        ..color = _frost.withValues(alpha: 0.5),
    );
    canvas.drawOval(
      Rect.fromCenter(
        center: centre + Offset(-0.38 * sr, -0.46 * sr),
        width: sr * 0.55,
        height: sr * 0.32,
      ),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.8)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.2),
    );
    canvas.drawCircle(
      centre + Offset(-0.4 * sr, -0.48 * sr),
      sr * 0.09,
      Paint()..color = Colors.white,
    );
  }

  /// Jagged branching lightning hugging the outer ring, thinning toward its
  /// tips.
  void _lightning(Canvas canvas, Offset c, double r) {
    final random = math.Random(31);
    for (final (start, sweep, reach) in [
      (2.6, 0.9, 1.45),
      (4.9, 0.6, 1.3),
      (0.3, 0.5, 1.55),
      (3.9, 0.4, 0.75),
    ]) {
      final anchors = [
        for (var t = 0.0; t <= 1.0001; t += 0.25)
          c +
              Offset(math.cos(start + sweep * t), math.sin(start + sweep * t)) *
                  (r * reach),
      ];
      final points = <Offset>[anchors.first];
      for (var i = 1; i < anchors.length; i++) {
        points.addAll(_jag(points.last, anchors[i], random).skip(1));
      }
      _bolt(canvas, points, 1.6);
      // Branches peeling off outward.
      for (var b = 0; b < 3; b++) {
        final at = points[1 + random.nextInt(points.length - 2)];
        final out = at - c;
        final end =
            at +
            out / out.distance * (8 + random.nextDouble() * 16) +
            Offset(
              (random.nextDouble() - 0.5) * 14,
              (random.nextDouble() - 0.5) * 14,
            );
        _bolt(canvas, _jag(at, end, random), 0.8);
      }
    }
  }

  /// Midpoint displacement: a straight line from [a] to [b], broken into a
  /// crooked one.
  List<Offset> _jag(Offset a, Offset b, math.Random random) {
    var points = [a, b];
    for (var pass = 0; pass < 4; pass++) {
      final next = <Offset>[points.first];
      for (var i = 1; i < points.length; i++) {
        final p = points[i - 1];
        final q = points[i];
        final d = q - p;
        final normal = Offset(-d.dy, d.dx);
        next
          ..add((p + q) / 2 + normal * ((random.nextDouble() - 0.5) * 0.45))
          ..add(q);
      }
      points = next;
    }
    return points;
  }

  void _bolt(Canvas canvas, List<Offset> points, double width) {
    final glow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..blendMode = BlendMode.plus
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3);
    final core = Paint()
      ..strokeCap = StrokeCap.round
      ..color = Colors.white;
    for (var i = 1; i < points.length; i++) {
      final t = 1 - i / points.length;
      glow
        ..strokeWidth = 1 + width * 2.5 * t
        ..color = _halo.withValues(alpha: 0.3 + t * 0.4);
      canvas.drawLine(points[i - 1], points[i], glow);
      core.strokeWidth = 0.3 + width * t;
      canvas.drawLine(points[i - 1], points[i], core);
    }
  }

  /// Four-point stars with long thin points and pinched sides, each with a
  /// halo, a hairline cross and a faint colour fringe.
  void _sparkles(Canvas canvas, Offset c, double r) {
    final halo = Paint()
      ..blendMode = BlendMode.plus
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10);
    final glow = Paint()
      ..blendMode = BlendMode.plus
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4)
      ..color = _halo.withValues(alpha: 0.8);
    final fringe = Paint()..blendMode = BlendMode.plus;
    final fill = Paint();
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = _halo;
    final hair = Paint()
      ..strokeWidth = 0.5
      ..blendMode = BlendMode.plus;
    for (final (dx, dy, size, stretch) in [
      (-1.55, 0.95, 26.0, 1.9),
      (-1.2, 1.15, 16.0, 2.2),
      (1.15, -0.25, 22.0, 1.3),
      (1.6, 0.85, 30.0, 1.5),
      (0.35, -1.25, 12.0, 1.6),
      (-0.55, -0.75, 9.0, 1.2),
      (2.3, -0.9, 11.0, 1.8),
      (-2.2, -0.4, 8.0, 1.4),
    ]) {
      final p = c + Offset(dx * r, dy * r);
      final across = size * 0.55;
      final down = size * stretch;
      halo.color = _halo.withValues(alpha: 0.35);
      canvas.drawCircle(p, size * 0.6, halo);
      final star = _star(p, across, down, size * 0.07);
      canvas.drawPath(star, glow);
      for (final (shift, color) in [
        (const Offset(-1.2, 0), const Color(0xFFFF6FD8)),
        (const Offset(1.2, 0), const Color(0xFF6FE8FF)),
      ]) {
        fringe.color = color.withValues(alpha: 0.45);
        canvas.drawPath(star.shift(shift), fringe);
      }
      fill.shader = ui.Gradient.radial(
        p,
        down,
        [Colors.white, Colors.white, _frost.withValues(alpha: 0.7)],
        [0, 0.35, 1],
      );
      canvas.drawPath(star, fill);
      canvas.drawPath(star, edge);
      // Hairlines running past the points.
      hair.shader = ui.Gradient.linear(
        p - Offset(0, down * 1.6),
        p + Offset(0, down * 1.6),
        [Colors.transparent, _frost.withValues(alpha: 0.7), Colors.transparent],
        [0, 0.5, 1],
      );
      canvas.drawLine(
        p - Offset(0, down * 1.6),
        p + Offset(0, down * 1.6),
        hair,
      );
      hair.shader = ui.Gradient.linear(
        p - Offset(across * 2, 0),
        p + Offset(across * 2, 0),
        [Colors.transparent, _frost.withValues(alpha: 0.6), Colors.transparent],
        [0, 0.5, 1],
      );
      canvas.drawLine(
        p - Offset(across * 2, 0),
        p + Offset(across * 2, 0),
        hair,
      );
    }
  }

  Path _star(Offset p, double across, double down, double waist) {
    return Path()
      ..moveTo(p.dx, p.dy - down)
      ..quadraticBezierTo(p.dx + waist, p.dy - waist, p.dx + across, p.dy)
      ..quadraticBezierTo(p.dx + waist, p.dy + waist, p.dx, p.dy + down)
      ..quadraticBezierTo(p.dx - waist, p.dy + waist, p.dx - across, p.dy)
      ..quadraticBezierTo(p.dx - waist, p.dy - waist, p.dx, p.dy - down)
      ..close();
  }

  /// Film grain over the whole tile: faint light and dark specks.
  void _grain(Canvas canvas, Size size) {
    final random = math.Random(77);
    for (final (color, alpha) in [(Colors.white, 0.07), (Colors.black, 0.12)]) {
      final points = Float32List(3000 * 2);
      for (var i = 0; i < points.length; i += 2) {
        points[i] = random.nextDouble() * size.width;
        points[i + 1] = random.nextDouble() * size.height;
      }
      canvas.drawRawPoints(
        ui.PointMode.points,
        points,
        Paint()
          ..strokeWidth = 1
          ..color = color.withValues(alpha: alpha),
      );
    }
  }

  @override
  bool shouldRepaint(_ClockworkOrbPainter oldDelegate) =>
      oldDelegate.radius != radius;
}
