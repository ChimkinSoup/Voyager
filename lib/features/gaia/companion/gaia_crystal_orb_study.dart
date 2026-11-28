import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:voyager/features/gaia/companion/gaia_button.dart';
import 'package:voyager/features/gaia/companion/gaia_orb_studio.dart';

/// Debug-menu study of a crystal orb: shards of pink and blue light standing
/// out of a turning sphere, all pointing away from the core and all about
/// the same length. It plays the same moods as the Astral core study, with an
/// arrival, a pulse and a lean toward the pointer.
class GaiaCrystalOrbStudy extends StatefulWidget {
  const GaiaCrystalOrbStudy({super.key});

  @override
  State<GaiaCrystalOrbStudy> createState() => _GaiaCrystalOrbStudyState();
}

class _GaiaCrystalOrbStudyState extends State<GaiaCrystalOrbStudy>
    with SingleTickerProviderStateMixin {
  final _motion = _CrystalMotion();
  late final Ticker _ticker = createTicker(_tick);
  var _last = Duration.zero;
  var _mood = GaiaOrbMood.idle;
  var _scale = 1.0;
  var _paused = false;
  var _reduced = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context);
    _sync();
  }

  void _sync() {
    if (_reduced) _motion.snap(_mood);
    final run =
        !_reduced &&
        !_paused &&
        TickerMode.valuesOf(context).enabled &&
        GaiaAmbient.of(context);
    if (run && !_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    } else if (!run) {
      _ticker.stop();
    }
  }

  void _tick(Duration elapsed) {
    final dt = math.min((elapsed - _last).inMicroseconds / 1e6, 0.05);
    _last = elapsed;
    _motion.step(dt, _mood);
  }

  void _update(VoidCallback change) {
    setState(change);
    _sync();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    Widget action({
      required String label,
      required IconData icon,
      required VoidCallback onPressed,
    }) => IntrinsicWidth(
      child: GaiaButton(label: label, icon: icon, onPressed: onPressed),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'A turning sphere of light shards. Thinking spins it up and sends a '
          'wave down the shards; replying beats them outward; done draws them '
          'into the core. Point at it to tilt it.',
          style: muted,
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final mood in GaiaOrbMood.values)
              ChoiceChip(
                label: Text(mood.label),
                selected: _mood == mood,
                onSelected: (_) => _update(() {
                  _mood = mood;
                  if (_reduced) _motion.snap(mood);
                }),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            action(
              label: 'Replay arrival',
              icon: Icons.replay,
              onPressed: () => _update(() {
                if (_mood == GaiaOrbMood.done) _mood = GaiaOrbMood.idle;
                _paused = false;
                _motion.arrivalAge = 0;
              }),
            ),
            action(
              label: _paused ? 'Play' : 'Pause',
              icon: _paused ? Icons.play_arrow : Icons.pause,
              onPressed: () => _update(() => _paused = !_paused),
            ),
            action(
              label: 'Pulse',
              icon: Icons.flare,
              onPressed: () => _update(() {
                if (_mood == GaiaOrbMood.done) _mood = GaiaOrbMood.idle;
                _paused = false;
                _motion.burstAge = 0;
              }),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final preset in const {
              'Showcase · 176 px': 1.0,
              'Chat · 48 px': 24 / 88,
            }.entries)
              ChoiceChip(
                label: Text(preset.key),
                selected: _scale == preset.value,
                onSelected: (_) => setState(() => _scale = preset.value),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          height: 300,
          width: double.infinity,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            gradient: const RadialGradient(
              radius: 1.1,
              colors: [Color(0xFF1C1433), Color(0xFF0B0915), Color(0xFF040308)],
              stops: [0, 0.5, 1],
            ),
          ),
          child: MouseRegion(
            onHover: (event) {
              if (_reduced || _paused) return;
              final size = context.size;
              if (size == null) return;
              // Up to about a quarter turn toward the pointer at the edges.
              final centre = Offset(size.width / 2, 150);
              _motion.cursor = (event.localPosition - centre) / 150 * 0.45;
            },
            onExit: (_) => _motion.cursor = null,
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _CrystalOrbPainter(motion: _motion, scale: _scale),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Everything the painter animates, stepped by the study's ticker.
class _CrystalMotion extends ChangeNotifier {
  double time = 0;

  /// How far the sphere has turned about its own tilted axis.
  double spin = 0;

  /// Each mood, eased from 0 to 1 as the orb moves into it.
  double thinking = 0, speaking = 0, done = 0;

  /// Seconds since the shards last shot out of the core, and since the last
  /// pulse; both rest at 4, when nothing is playing.
  double arrivalAge = 0, burstAge = 4;

  /// The pointer's pull, as a pitch and yaw, and the tilt easing after it.
  Offset? cursor;
  Offset lean = Offset.zero;

  void snap(GaiaOrbMood mood) {
    thinking = mood == GaiaOrbMood.thinking ? 1 : 0;
    speaking = mood == GaiaOrbMood.speaking ? 1 : 0;
    done = mood == GaiaOrbMood.done ? 1 : 0;
    arrivalAge = 4;
    burstAge = 4;
    lean = Offset.zero;
    notifyListeners();
  }

  void step(double dt, GaiaOrbMood mood) {
    final ease = 1 - math.exp(-dt * 3);
    thinking += ((mood == GaiaOrbMood.thinking ? 1 : 0) - thinking) * ease;
    speaking += ((mood == GaiaOrbMood.speaking ? 1 : 0) - speaking) * ease;
    done += ((mood == GaiaOrbMood.done ? 1 : 0) - done) * ease;
    time += dt;
    // Idle drifts, thinking races, replying turns steadily, done all but stops.
    final rate = (0.3 + thinking * 0.9 + speaking * 0.25) * (1 - done * 0.9);
    spin += rate * dt;
    arrivalAge = math.min(arrivalAge + dt, 4);
    burstAge = math.min(burstAge + dt, 4);
    lean = Offset.lerp(lean, cursor ?? Offset.zero, 1 - math.exp(-dt * 5))!;
    notifyListeners();
  }
}

const _pink = Color(0xFFE8609E);
const _blue = Color(0xFF6F86F0);
const _lilac = Color(0xFFB8A6FF);

/// A point or direction in orb space: x right, y down, z toward the viewer,
/// with the sphere's radius as 1.
typedef _V = (double, double, double);

_V _add(_V a, _V b) => (a.$1 + b.$1, a.$2 + b.$2, a.$3 + b.$3);
_V _mul(_V a, double s) => (a.$1 * s, a.$2 * s, a.$3 * s);
double _dot(_V a, _V b) => a.$1 * b.$1 + a.$2 * b.$2 + a.$3 * b.$3;
_V _cross(_V a, _V b) => (
  a.$2 * b.$3 - a.$3 * b.$2,
  a.$3 * b.$1 - a.$1 * b.$3,
  a.$1 * b.$2 - a.$2 * b.$1,
);
_V _unit(_V a) => _mul(a, 1 / math.sqrt(_dot(a, a)));

/// [v] turned [yaw] about the vertical, then [pitch] about the horizontal.
_V _turn(_V v, double yaw, double pitch) {
  final x = v.$1 * math.cos(yaw) + v.$3 * math.sin(yaw);
  final z = -v.$1 * math.sin(yaw) + v.$3 * math.cos(yaw);
  return (
    x,
    v.$2 * math.cos(pitch) - z * math.sin(pitch),
    v.$2 * math.sin(pitch) + z * math.cos(pitch),
  );
}

/// One shard of light standing on the sphere along [axis], from [base] just
/// inside the surface out to its tip.
class _Shard {
  const _Shard({
    required this.base,
    required this.axis,
    required this.side,
    required this.length,
    required this.width,
    required this.tint,
  });

  /// Where the spindle is widest.
  final _V base;

  /// Outward from the core.
  final _V axis;

  /// One of the two directions across the spindle; the other is axis × side.
  final _V side;
  final double length;
  final double width;

  /// 0 is pink, 1 is blue, and above 1 is near white.
  final double tint;

  _V get tip => _add(base, _mul(axis, length));
}

/// Shards over the sphere, one per point of a Fibonacci lattice so
/// they cover it evenly, all pointing away from the core and all short, so
/// the outline stays round.
final _shards = () {
  final random = math.Random(9);
  const count = 70;
  final golden = math.pi * (3 - math.sqrt(5));
  final out = <_Shard>[];
  for (var i = 0; i < count; i++) {
    final y = 1 - (i + 0.5) / count * 2;
    final ring = math.sqrt(1 - y * y);
    final axis = _unit((
      math.cos(golden * i) * ring + (random.nextDouble() - 0.5) * 0.06,
      y + (random.nextDouble() - 0.5) * 0.06,
      math.sin(golden * i) * ring + (random.nextDouble() - 0.5) * 0.06,
    ));
    final length = 0.26 + random.nextDouble() * 0.1;
    final helper = axis.$2.abs() < 0.9 ? (0.0, 1.0, 0.0) : (1.0, 0.0, 0.0);
    final e1 = _unit(_cross(axis, helper));
    final e2 = _cross(axis, e1);
    final turn = random.nextDouble() * math.pi / 2;
    out.add(
      _Shard(
        base: _mul(axis, 0.86),
        axis: axis,
        side: _add(_mul(e1, math.cos(turn)), _mul(e2, math.sin(turn))),
        length: length,
        width: 0.13 + random.nextDouble() * 0.04,
        tint: random.nextDouble() < 0.14 ? 1.5 : random.nextDouble(),
      ),
    );
  }
  return out;
}();

class _CrystalOrbPainter extends CustomPainter {
  _CrystalOrbPainter({required this.motion, required this.scale})
    : super(repaint: motion);

  final _CrystalMotion motion;

  /// The orb is drawn at [radius] and then scaled, so blurs and strokes keep
  /// their proportions at every size.
  final double scale;

  static const radius = 88.0;
  static const _focal = 3.4;

  Offset _project(Offset c, _V p) {
    final s = _focal / (_focal - p.$3) * radius;
    return c + Offset(p.$1 * s, p.$2 * s);
  }

  /// The shards as they stand this frame: turned with the sphere, grown out
  /// of the core on arrival, and stretched by the mood.
  List<_Shard> _pose() {
    final m = motion;
    final t = m.time;
    final yaw = m.spin + m.lean.dx;
    final pitch = 0.35 - m.lean.dy;
    final burst = math.exp(-m.burstAge * 3.5) * math.min(m.burstAge * 12, 1);
    final out = <_Shard>[];
    for (var i = 0; i < _shards.length; i++) {
      final s = _shards[i];
      final phase = i * 2.399;
      final axis = _turn(s.axis, yaw, pitch);
      // Shards leave the core one after another, overshooting a little.
      final delay = (phase % 1) * 0.7;
      final grown = Curves.easeOutBack.transform(
        ((m.arrivalAge - delay) / 0.8).clamp(0.0, 1.0),
      );
      if (grown <= 0) continue;
      final breath = 0.1 * math.sin(t * 1.3 + phase);
      // A band of light running down the screen through the turning sphere.
      final wave = math.pow(math.max(0.0, math.sin(t * 3.2 - axis.$2 * 3)), 4);
      final beat = math.pow(0.5 + 0.5 * math.sin(t * 6.5 + phase * 0.25), 3);
      final stretch =
          (1 + breath) *
          (1 - m.thinking * 0.25 + m.thinking * 0.7 * wave) *
          (1 + m.speaking * 0.55 * beat) *
          (1 + burst * 1.3) *
          (1 - m.done * 0.85);
      final base = 0.86 * grown * (1 - m.done * 0.55);
      out.add(
        _Shard(
          base: _mul(axis, base),
          axis: axis,
          side: _turn(s.side, yaw, pitch),
          length: s.length * stretch * grown,
          width: s.width * (1 - m.done * 0.4),
          tint: s.tint,
        ),
      );
    }
    out.sort((a, b) => a.tip.$3.compareTo(b.tip.$3));
    return out;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final m = motion;
    final c = size.center(Offset.zero);
    const r = radius;
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.scale(scale);
    canvas.translate(-c.dx, -c.dy);
    final shards = _pose();
    final glow =
        1 +
        m.thinking * 0.35 * (0.5 + 0.5 * math.sin(m.time * 5)) +
        m.speaking * 0.4 * math.pow(0.5 + 0.5 * math.sin(m.time * 6.5), 3) +
        m.done * 0.5 +
        math.exp(-m.burstAge * 3) * 1.2;
    _backGlow(canvas, c, r);
    _streaks(canvas, c, r, behind: true);
    // The far side first, then the lit heart that shows through the gaps,
    // then the near side over it.
    for (final s in shards.where((s) => s.tip.$3 < 0)) {
      _shard(canvas, c, s);
    }
    _body(canvas, c, r, glow);
    for (final s in shards.where((s) => s.tip.$3 >= 0)) {
      _shard(canvas, c, s);
    }
    _shell(canvas, c, r);
    _pulseRing(canvas, c, r);
    _glints(canvas, c, r);
    canvas.restore();
  }

  /// A ring of light thrown out by a pulse.
  void _pulseRing(Canvas canvas, Offset c, double r) {
    final age = motion.burstAge;
    if (age >= 1.2) return;
    final k = age / 1.2;
    canvas.drawCircle(
      c,
      r * (0.9 + Curves.easeOutCubic.transform(k) * 1.1),
      Paint()
        ..style = PaintingStyle.stroke
        ..blendMode = BlendMode.plus
        ..strokeWidth = 6 * (1 - k) + 1
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4)
        ..color = _lilac.withValues(alpha: 0.6 * (1 - k)),
    );
  }

  void _backGlow(Canvas canvas, Offset c, double r) {
    canvas.drawCircle(
      c,
      r * 1.9,
      Paint()
        ..shader = ui.Gradient.radial(
          c,
          r * 1.9,
          [
            _lilac.withValues(alpha: 0.12),
            _pink.withValues(alpha: 0.08),
            Colors.transparent,
          ],
          [0, 0.45, 1],
        ),
    );
  }

  /// The pink heart deep inside the orb, seen through the gaps.
  void _body(Canvas canvas, Offset c, double r, double glow) {
    final add = Paint()..blendMode = BlendMode.plus;
    for (final (radius, color, alpha) in [
      (r * 0.8, _pink, 0.28),
      (r * 0.4, const Color(0xFFFFB3D6), 0.45),
      (r * 0.12, Colors.white, 0.8),
    ]) {
      add.shader = ui.Gradient.radial(c, radius, [
        color.withValues(alpha: math.min(alpha * glow, 1)),
        color.withValues(alpha: 0),
      ]);
      canvas.drawCircle(c, radius, add);
    }
  }

  /// A shard of light: a tapered beam from the base out to the tip, white-hot
  /// at its root and fading into its tint, with a soft halo round it. Seen
  /// end on it shrinks to a glowing point.
  void _shard(Canvas canvas, Offset c, _Shard s) {
    final from = _project(c, s.base);
    final to = _project(c, s.tip);
    final z = s.tip.$3;
    final near = ((z + 1.2) / 2.4).clamp(0.0, 1.0);
    final back = z < 0;
    final strength = back ? 0.35 + 0.45 * near : 1.0;
    final tint = s.tint > 1
        ? const Color(0xFFE9E6FF)
        : Color.lerp(_pink, _blue, s.tint)!;
    final half = s.width * radius * _focal / (_focal - s.base.$3) * 0.55;
    final along = to - from;
    final reach = along.distance;
    final paint = Paint()..blendMode = BlendMode.plus;
    // The halo, wider than the beam and the same for every view of it.
    paint
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, back ? 5 : 4)
      ..shader = null
      ..color = tint.withValues(alpha: 0.12 * strength);
    canvas.drawCircle(from + along * 0.3, half * 0.8 + reach * 0.12, paint);
    if (reach > 1) {
      final perp = Offset(-along.dy, along.dx) / reach;
      Path beam(double w) => Path()
        ..moveTo(from.dx - along.dx * 0.08, from.dy - along.dy * 0.08)
        ..lineTo(
          from.dx + along.dx * 0.22 + perp.dx * w,
          from.dy + along.dy * 0.22 + perp.dy * w,
        )
        ..lineTo(to.dx, to.dy)
        ..lineTo(
          from.dx + along.dx * 0.22 - perp.dx * w,
          from.dy + along.dy * 0.22 - perp.dy * w,
        )
        ..close();
      Shader fade(Color root, double alpha) => ui.Gradient.linear(
        from,
        to,
        [
          root.withValues(alpha: alpha),
          tint.withValues(alpha: alpha),
          tint.withValues(alpha: 0),
        ],
        [0, 0.6, 1],
      );
      // A solid body under the light, so the shard hides what is behind it
      // instead of only adding to it.
      canvas.drawPath(
        beam(half * 1.7),
        Paint()
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, back ? 1.5 : 0.5)
          ..shader = fade(
            Color.lerp(tint, const Color(0xFF0B0915), 0.35)!,
            0.8 * strength,
          ),
      );
      // Soft body, then a thin hot core down its middle.
      paint
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, back ? 1.5 : 0.5)
        ..shader = fade(Color.lerp(tint, Colors.white, 0.4)!, strength);
      canvas.drawPath(beam(half * 1.7), paint);
      paint
        ..maskFilter = null
        ..shader = fade(Colors.white, strength);
      canvas.drawPath(beam(half * 0.7), paint);
    }
    // Seen end on, a beam is light coming straight at the viewer: draw it as
    // a four-pointed glint at its tip instead.
    final endOn = (1 - reach / (s.length * radius)).clamp(0.0, 1.0);
    if (endOn > 0.15) {
      final g = (endOn - 0.15) / 0.85 * strength;
      final arm = half * (0.8 + 1.4 * endOn);
      final pinch = arm * 0.1;
      paint
        ..shader = null
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.5)
        ..color = Color.lerp(tint, Colors.white, 0.6)!.withValues(alpha: g);
      canvas.drawPath(
        Path()
          ..moveTo(to.dx, to.dy - arm)
          ..lineTo(to.dx + pinch, to.dy - pinch)
          ..lineTo(to.dx + arm, to.dy)
          ..lineTo(to.dx + pinch, to.dy + pinch)
          ..lineTo(to.dx, to.dy + arm)
          ..lineTo(to.dx - pinch, to.dy + pinch)
          ..lineTo(to.dx - arm, to.dy)
          ..lineTo(to.dx - pinch, to.dy - pinch)
          ..close(),
        paint,
      );
      paint
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5)
        ..color = tint.withValues(alpha: 0.6 * g);
      canvas.drawCircle(to, arm * 0.3, paint);
    }
    // The root, where the beam leaves the orb.
    paint
      ..shader = null
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2)
      ..color = Colors.white.withValues(alpha: 0.4 * strength);
    canvas.drawCircle(from, half * 0.25, paint);
  }

  /// A soft lilac rim round the silhouette and a pink bounce lower right.
  void _shell(Canvas canvas, Offset c, double r) {
    canvas.drawCircle(
      c,
      r * 1.15,
      Paint()
        ..blendMode = BlendMode.plus
        ..shader = ui.Gradient.radial(
          c,
          r * 1.15,
          [
            Colors.transparent,
            _lilac.withValues(alpha: 0.06),
            Colors.transparent,
          ],
          [0.75, 0.88, 1],
        ),
    );
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r * 1.02),
      math.pi * 0.1,
      math.pi * 0.4,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..blendMode = BlendMode.plus
        ..strokeWidth = 6
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5)
        ..color = _pink.withValues(alpha: 0.35),
    );
  }

  /// Speed lines out of the core: dim ones behind the sphere, a few bright
  /// ones over it.
  void _streaks(Canvas canvas, Offset c, double r, {required bool behind}) {
    final random = math.Random(behind ? 31 : 37);
    final paint = Paint()
      ..blendMode = BlendMode.plus
      ..strokeCap = StrokeCap.round;
    final t = motion.time;
    for (var i = 0; i < (behind ? 36 : 22); i++) {
      final a = random.nextDouble() * math.pi * 2 + t * (behind ? 0.04 : -0.06);
      final shimmer = 0.6 + 0.4 * math.sin(t * 1.7 + i * 1.3);
      final dir = Offset(math.cos(a), math.sin(a));
      final from =
          c + dir * r * (behind ? 0.9 : 0.25 + random.nextDouble() * 0.5);
      final to =
          c + dir * r * (1.3 + random.nextDouble() * (behind ? 1.2 : 0.6));
      final color = Color.lerp(_lilac, Colors.white, random.nextDouble())!;
      final alpha =
          (behind ? 0.18 : 0.35) * (0.4 + random.nextDouble() * 0.6) * shimmer;
      paint
        ..strokeWidth = behind ? 0.8 + random.nextDouble() * 1.6 : 0.7
        ..shader = ui.Gradient.linear(
          from,
          to,
          [
            color.withValues(alpha: 0),
            color.withValues(alpha: alpha),
            color.withValues(alpha: 0),
          ],
          [0, 0.4, 1],
        );
      canvas.drawLine(from, to, paint);
    }
  }

  /// Four-pointed star glints, mostly near the shell.
  void _glints(Canvas canvas, Offset c, double r) {
    final random = math.Random(13);
    final paint = Paint()..blendMode = BlendMode.plus;
    for (var i = 0; i < 6; i++) {
      final a = random.nextDouble() * math.pi * 2;
      final p =
          c +
          Offset(math.cos(a), math.sin(a)) *
              r *
              (0.3 + random.nextDouble() * 1.2);
      final twinkle = math.pow(
        0.5 + 0.5 * math.sin(motion.time * (1.2 + i * 0.35) + i * 2.1),
        2,
      );
      final s =
          (4 + random.nextDouble() * (i < 3 ? 14 : 6)) * (0.5 + 0.5 * twinkle);
      final t = s * 0.09;
      paint
        ..maskFilter = null
        ..color = Colors.white.withValues(alpha: 0.85 * twinkle);
      canvas.drawPath(
        Path()
          ..moveTo(p.dx, p.dy - s)
          ..lineTo(p.dx + t, p.dy - t)
          ..lineTo(p.dx + s, p.dy)
          ..lineTo(p.dx + t, p.dy + t)
          ..lineTo(p.dx, p.dy + s)
          ..lineTo(p.dx - t, p.dy + t)
          ..lineTo(p.dx - s, p.dy)
          ..lineTo(p.dx - t, p.dy - t)
          ..close(),
        paint,
      );
      paint
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3)
        ..color = _lilac.withValues(alpha: 0.5 * twinkle);
      canvas.drawCircle(p, s * 0.3, paint);
    }
  }

  @override
  bool shouldRepaint(_CrystalOrbPainter oldDelegate) =>
      oldDelegate.motion != motion || oldDelegate.scale != scale;
}
