import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/features/gaia/companion/gaia_orb_materials.dart';
import 'package:voyager/features/gaia/companion/gaia_spinner.dart';
import 'package:voyager/features/gaia/companion/gaia_style.dart';

/// How the line under a reply looks while its session compacts. Neither CLI
/// says how far along it is, so none of them fills up.
enum GaiaCompactLook {
  bar('Bar', 'A thin bar sliding back and forth under the line.'),
  stardust(
    'Stardust',
    'Motes of light and gold drifting in from either side and gathering '
        'into a glowing core.',
  ),
  condense(
    'Condense',
    'The letters slowly squeezing together, brightening as they tighten.',
  ),
  ellipsis(
    'Ellipsis',
    "The ellipsis's three points drifting together into a small star that "
        'flares, then parting again.',
  ),
  glint('Glint', 'A soft light sweeping through the words, the way they read.'),
  stardustAlone(
    'Stardust alone',
    "Stardust's motes and core in the text's place, with no words.",
  ),
  spinner('Spinner', "Gaia's spinner beside the line.");

  const GaiaCompactLook(this.label, this.description);

  final String label;
  final String description;
}

/// "Compacting context…", shown as [look]. Stardust and the spinner stay on
/// the text's own line, so what replaces it takes the same height.
class GaiaCompactingLine extends StatelessWidget {
  const GaiaCompactingLine({super.key, required this.look, this.style});

  final GaiaCompactLook look;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final text = Text('Compacting context…', style: style);
    return switch (look) {
      GaiaCompactLook.spinner => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const GaiaSpinner(size: 14, label: 'Compacting'),
          const SizedBox(width: 6),
          text,
        ],
      ),
      GaiaCompactLook.stardust => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          text,
          const SizedBox(width: 10),
          const SizedBox(width: 96, child: _Stardust()),
        ],
      ),
      // No words, so a screen reader still hears what it is. The line's
      // height, so what replaces it takes the same.
      // Across the whole row, as the chip that replaces it is.
      GaiaCompactLook.stardustAlone => Semantics(
        label: 'Compacting context',
        child: SizedBox(
          width: double.infinity,
          height: (style?.fontSize ?? 14) * (style?.height ?? 1.4),
          child: const Center(
            child: SizedBox(width: double.infinity, child: _Stardust()),
          ),
        ),
      ),
      GaiaCompactLook.condense => _Condense(style: style),
      GaiaCompactLook.ellipsis => _Ellipsis(style: style),
      GaiaCompactLook.glint => _Glint(style: style),
      GaiaCompactLook.bar => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          text,
          const SizedBox(height: 6),
          SizedBox(
            width: 160,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                minHeight: 3,
                backgroundColor: GaiaInk.hairline,
                color: GaiaInk.muted,
              ),
            ),
          ),
        ],
      ),
    };
  }
}

/// Motes drifting in from both ends, quickening, and gathering into a core
/// that brightens as each arrives: the context being drawn in.
class _Stardust extends StatefulWidget {
  const _Stardust();

  @override
  State<_Stardust> createState() => _StardustState();
}

class _StardustState extends State<_Stardust>
    with SingleTickerProviderStateMixin {
  late final _turn = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3200),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final animate =
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    if (animate && !_turn.isAnimating) {
      _turn.repeat();
    } else if (!animate) {
      _turn.stop();
    }
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    return SizedBox(
      height: 14,
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _StardustPainter(
            turn: _turn,
            light: gaiaAstralLightFor(accent, theme.brightness),
            glow: gaiaAstralLight(accent),
            gold: gaiaAstralGoldFor(theme.brightness),
          ),
        ),
      ),
    );
  }
}

/// Each mote's start in the cycle and its lane above or below the centre
/// line, fixed so the field doesn't reshuffle between frames. Each 16 spread
/// through the cycle, each next 16 offset from the last.
final _motes = List.generate(64, (i) {
  final random = math.Random(i * 7919);
  return (
    phase: ((i % 16 + random.nextDouble() * 0.6) / 16 + i ~/ 16 * 0.618) % 1,
    side: i.isEven ? -1.0 : 1.0,
    lane: random.nextDouble() * 2 - 1,
    // Whole crossings a cycle, so the loop is seamless, some motes faster.
    speed: 2 + random.nextInt(2),
    gold: i % 3 == 0,
  );
});

/// How many of [_motes] a field [width] wide shows: 16 in 120, as dense in
/// a wider one.
int _moteCount(double width) =>
    (width / 120 * 16).round().clamp(16, _motes.length);

/// The turn the last Stardust field painted at, so Settle picks its motes
/// up where they were. One field shows at a time, so the last is the one
/// being replaced.
var _stardustTurn = 0.0;

/// Where Stardust's field puts [mote] at [turn], from the field's centre,
/// in a field [reach] wide each way and [spread] tall: its offset, how
/// faded in it is, its radius, and how long its streak is.
({Offset at, double fade, double radius, double streak}) _stardustMote(
  ({double phase, double side, double lane, int speed, bool gold}) mote,
  double turn,
  double reach,
  double spread,
) {
  final t = (turn * mote.speed + mote.phase) % 1;
  // Quickening as it nears the core, its lane narrowing to the line.
  final travel = t * t;
  return (
    at: Offset(
      mote.side * reach * (1 - travel),
      mote.lane * spread * (1 - travel),
    ),
    fade: math.min(t / 0.2, 1.0) * math.min((1 - t) / 0.08, 1.0),
    radius: 0.6 + 0.7 * t,
    streak: 1 + 10 * t,
  );
}

class _StardustPainter extends CustomPainter {
  _StardustPainter({
    required this.turn,
    required this.light,
    required this.glow,
    required this.gold,
  }) : super(repaint: turn);

  final Animation<double> turn;
  final Color light;
  final Color glow;
  final Color gold;

  @override
  void paint(Canvas canvas, Size size) {
    _stardustTurn = turn.value;
    final centre = size.center(Offset.zero);
    final reach = size.width / 2 - 2;
    final spread = size.height / 2 - 2;
    // How close the nearest mote is to arriving, for the core's swell.
    var arriving = 0.0;
    final paint = Paint()..strokeCap = StrokeCap.round;
    final dot = Paint();
    for (final mote in _motes.take(_moteCount(size.width))) {
      final t = (turn.value * mote.speed + mote.phase) % 1;
      final placed = _stardustMote(mote, turn.value, reach, spread);
      final at = centre + placed.at;
      final fade = placed.fade;
      if (t > 0.85) arriving = math.max(arriving, (t - 0.85) / 0.15);
      final tint = mote.gold ? gold : light;
      // A short streak behind it, longer as it speeds up.
      final streak = 1 + 10 * t;
      paint
        ..color = tint.withValues(alpha: tint.a * fade * 0.35)
        ..strokeWidth = 0.8 + 0.6 * t;
      canvas.drawLine(
        at,
        at.translate(mote.side * streak, mote.lane * spread * 2 * t * 0.08),
        paint,
      );
      canvas.drawCircle(
        at,
        0.6 + 0.7 * t,
        dot..color = tint.withValues(alpha: tint.a * fade),
      );
    }
    final swell = 1 + 0.35 * arriving;
    final halo = 6.0 * swell;
    canvas.drawCircle(
      centre,
      halo,
      Paint()
        ..shader = RadialGradient(
          colors: [
            glow.withValues(alpha: glow.a * (0.35 + 0.2 * arriving)),
            glow.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromCircle(center: centre, radius: halo)),
    );
    canvas.drawCircle(centre, 1.6 * swell, Paint()..color = light);
  }

  @override
  bool shouldRepaint(_StardustPainter oldDelegate) =>
      oldDelegate.light != light ||
      oldDelegate.glow != glow ||
      oldDelegate.gold != gold ||
      oldDelegate.turn != turn;
}

/// A looping animation of [duration] that stands still under reduced
/// motion, as [GaiaSpinner] does.
mixin _Looping<T extends StatefulWidget>
    on State<T>, SingleTickerProviderStateMixin<T> {
  Duration get duration;

  late final turn = AnimationController(vsync: this, duration: duration);

  /// Back and forth rather than round, for a breath.
  bool get breathes => false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final animate =
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    if (animate && !turn.isAnimating) {
      turn.repeat(reverse: breathes);
    } else if (!animate) {
      turn.stop();
    }
  }

  @override
  void dispose() {
    turn.dispose();
    super.dispose();
  }
}

/// The text's colour, and the accent's Astral light for it to brighten to.
(Color, Color) _inks(BuildContext context, TextStyle? style) {
  final theme = Theme.of(context);
  return (
    style?.color ?? DefaultTextStyle.of(context).style.color!,
    gaiaAstralLightFor(theme.colorScheme.primary, theme.brightness),
  );
}

const _compactingText = 'Compacting context';

/// The letters squeezing together and brightening as they tighten, then
/// easing apart. Tight is the text's own spacing, the spacing of what
/// replaces it.
class _Condense extends StatefulWidget {
  const _Condense({this.style});

  final TextStyle? style;

  @override
  State<_Condense> createState() => _CondenseState();
}

class _CondenseState extends State<_Condense>
    with SingleTickerProviderStateMixin, _Looping {
  @override
  Duration get duration => const Duration(milliseconds: 1600);

  @override
  bool get breathes => true;

  @override
  Widget build(BuildContext context) {
    final (base, light) = _inks(context, widget.style);
    return AnimatedBuilder(
      animation: turn,
      builder: (context, _) {
        final tight = Curves.easeInOutCubic.transform(turn.value);
        return Text(
          '$_compactingText…',
          style: widget.style?.copyWith(
            letterSpacing: 1.4 * (1 - tight),
            color: Color.lerp(base, light, 0.7 * tight),
          ),
        );
      },
    );
  }
}

/// "Compacting context" with its ellipsis as three Astral points that
/// drift together into a small star, flare, and part again.
class _Ellipsis extends StatefulWidget {
  const _Ellipsis({this.style});

  final TextStyle? style;

  @override
  State<_Ellipsis> createState() => _EllipsisState();
}

class _EllipsisState extends State<_Ellipsis>
    with SingleTickerProviderStateMixin, _Looping {
  @override
  Duration get duration => const Duration(milliseconds: 2000);

  @override
  Widget build(BuildContext context) {
    final (base, light) = _inks(context, widget.style);
    final size = widget.style?.fontSize ?? 14;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(_compactingText, style: widget.style),
        SizedBox(
          width: size * 1.3,
          height: size * (widget.style?.height ?? 1.4),
          child: CustomPaint(
            painter: _EllipsisPainter(
              turn: turn,
              dot: base,
              light: light,
              gold: gaiaAstralGoldFor(Theme.of(context).brightness),
              size: size,
            ),
          ),
        ),
      ],
    );
  }
}

class _EllipsisPainter extends CustomPainter {
  _EllipsisPainter({
    required this.turn,
    required this.dot,
    required this.light,
    required this.gold,
    required this.size,
  }) : super(repaint: turn);

  final Animation<double> turn;
  final Color dot;
  final Color light;
  final Color gold;

  /// The text's font size, for the points' size and spacing.
  final double size;

  double _ease(double t, double from, double to) =>
      Curves.easeInOutCubic.transform(((t - from) / (to - from)).clamp(0, 1));

  @override
  void paint(Canvas canvas, Size box) {
    final t = turn.value;
    // Where an ellipsis's points sit: on the baseline, a little in.
    final y = box.height * 0.68;
    final gap = size * 0.3;
    final centre = Offset(size * 0.15 + gap, y);
    // Gathered by 0.4, a flare to 0.6, parted again by 0.9.
    final gathered = t < 0.5 ? _ease(t, 0.05, 0.4) : 1 - _ease(t, 0.6, 0.9);
    final flare = math.sin(math.pi * _ease(t, 0.35, 0.7));
    final radius = size * 0.07;
    for (var i = -1; i <= 1; i++) {
      final at = centre.translate(i * gap * (1 - gathered), 0);
      canvas.drawCircle(
        at,
        radius * (1 + 0.3 * gathered),
        Paint()..color = Color.lerp(dot, light, gathered)!,
      );
    }
    if (flare <= 0) return;
    final glow = size * 0.45 * flare;
    canvas.drawCircle(
      centre,
      glow,
      Paint()
        ..shader = RadialGradient(
          colors: [
            light.withValues(alpha: light.a * 0.55 * flare),
            gold.withValues(alpha: gold.a * 0.2 * flare),
            gold.withValues(alpha: 0),
          ],
          stops: const [0, 0.45, 1],
        ).createShader(Rect.fromCircle(center: centre, radius: glow)),
    );
    // Four fine spikes, a star's.
    final spike = size * 0.55 * flare;
    final paint = Paint()
      ..color = light.withValues(alpha: light.a * 0.9 * flare)
      ..strokeWidth = 1
      ..strokeCap = StrokeCap.round;
    canvas
      ..drawLine(centre.translate(-spike, 0), centre.translate(spike, 0), paint)
      ..drawLine(
        centre.translate(0, -spike * 0.7),
        centre.translate(0, spike * 0.7),
        paint,
      );
  }

  @override
  bool shouldRepaint(_EllipsisPainter oldDelegate) =>
      oldDelegate.dot != dot ||
      oldDelegate.light != light ||
      oldDelegate.gold != gold ||
      oldDelegate.size != size ||
      oldDelegate.turn != turn;
}

/// A soft band of the Astral light sweeping through the words, left to
/// right, then a rest before the next.
class _Glint extends StatefulWidget {
  const _Glint({this.style});

  final TextStyle? style;

  @override
  State<_Glint> createState() => _GlintState();
}

class _GlintState extends State<_Glint>
    with SingleTickerProviderStateMixin, _Looping {
  @override
  Duration get duration => const Duration(milliseconds: 2800);

  @override
  Widget build(BuildContext context) {
    final (ink, light) = _inks(context, widget.style);
    // Dimmed, so the light shows against it however close the text's own
    // colour is to it.
    final base = ink.withValues(alpha: ink.a * 0.55);
    return AnimatedBuilder(
      animation: turn,
      // The sweep takes the first 75%, from before the text to past it.
      builder: (context, child) {
        final at =
            -0.25 +
            1.5 *
                Curves.easeInOut.transform((turn.value / 0.75).clamp(0.0, 1.0));
        return ShaderMask(
          blendMode: BlendMode.srcIn,
          shaderCallback: (bounds) => LinearGradient(
            colors: [base, base, light, base, base],
            stops: [
              0,
              (at - 0.2).clamp(0.0, 1.0),
              at.clamp(0.0, 1.0),
              (at + 0.2).clamp(0.0, 1.0),
              1,
            ],
          ).createShader(bounds),
          child: child,
        );
      },
      child: Text('$_compactingText…', style: widget.style),
    );
  }
}

/// How Stardust alone hands over to what takes its place.
enum GaiaCompactEnding {
  flare(
    'Flare',
    'The motes fall into the core, which flares into a star; the words '
        'unfold outward from it.',
  ),
  comet(
    'Comet',
    'The core parts into two heads sweeping out to both ends of the line, '
        'the words appearing in their wake, lit and cooling.',
  ),
  settle(
    'Settle',
    'The motes finish their run into the core, which bursts, scattering '
        'them along the line; each lands with a sparkle in its own colour, '
        'and the letters fade in where the dust settles.',
  ),
  burst(
    'Burst',
    'The core pops in a thin ring, flinging its motes outward; the letters '
        'light as the wave passes, then cool.',
  ),
  fade('Fade', 'The core fades as the words fade in: a plain crossfade.');

  const GaiaCompactEnding(this.label, this.description);

  final String label;
  final String description;
}

/// Where a reply's session compacted its context ([GaiaCompactPart]): a
/// gold rule across the reply with how far it shrank, when the CLI said.
/// One line of the reply's text tall, centred on it, so Comet's heads run
/// along the rule.
class GaiaCompactChip extends StatelessWidget {
  const GaiaCompactChip({super.key, required this.part});

  final GaiaCompactPart part;

  @override
  Widget build(BuildContext context) {
    String tokens(int n) =>
        n < 1000 ? '$n' : '${(n / 1000).toStringAsFixed(1)}k';
    final label = switch (part) {
      GaiaCompactPart(preTokens: final pre?, postTokens: final post?) =>
        'Context compacted · ${tokens(pre)} → ${tokens(post)} tokens',
      _ => 'Context compacted',
    };
    return GaiaRuleLabel(label);
  }
}

/// [label] in the middle of a gold rule across a reply.
class GaiaRuleLabel extends StatelessWidget {
  const GaiaRuleLabel(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final gold = gaiaAstralGoldFor(theme.brightness);
    final text = DefaultTextStyle.of(context).style;
    Widget rule() => Expanded(
      child: Container(height: 1, color: gold.withValues(alpha: 0.22)),
    );
    // The label at its own width, cut only where the reply is too narrow
    // to leave the rules some.
    return SizedBox(
      height: (text.fontSize ?? 14) * (text.height ?? 1.4),
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          children: [
            rule(),
            const SizedBox(width: 10),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: math.max(0, constraints.maxWidth - 60),
              ),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: gold.withValues(alpha: 0.8),
                ),
              ),
            ),
            const SizedBox(width: 10),
            rule(),
          ],
        ),
      ),
    );
  }
}

/// A reply's [GaiaOverlapPart].
class GaiaOverlapChip extends StatelessWidget {
  const GaiaOverlapChip({super.key, required this.part});

  final GaiaOverlapPart part;

  @override
  Widget build(BuildContext context) => Tooltip(
    message:
        'Gaia began this reply itself while ${part.device} was running this '
        "chat. Neither reply knows of the other's.",
    child: GaiaRuleLabel('Overlapped with ${part.device}'),
  );
}

/// What takes a compaction's place in [GaiaCompactLook.stardustAlone],
/// arriving out of its core as [ending]. Plays once, when built with
/// [play]; otherwise just [child].
class GaiaCompactArrival extends StatefulWidget {
  const GaiaCompactArrival({
    super.key,
    required this.play,
    this.ending = GaiaCompactEnding.comet,
    required this.child,
  });

  final bool play;
  final GaiaCompactEnding ending;
  final Widget child;

  @override
  State<GaiaCompactArrival> createState() => _GaiaCompactArrivalState();
}

class _GaiaCompactArrivalState extends State<GaiaCompactArrival>
    with SingleTickerProviderStateMixin {
  late final _t = AnimationController(
    vsync: this,
    duration: switch (widget.ending) {
      GaiaCompactEnding.flare => const Duration(milliseconds: 1500),
      GaiaCompactEnding.comet => const Duration(milliseconds: 1500),
      GaiaCompactEnding.settle => const Duration(milliseconds: 2200),
      GaiaCompactEnding.burst => const Duration(milliseconds: 1100),
      GaiaCompactEnding.fade => const Duration(milliseconds: 800),
    },
  );

  /// Fixed at the start, so the tree keeps its shape after [play] goes.
  late final bool _played = widget.play;
  late final GaiaCompactEnding _ending = widget.ending;

  /// Where the field's motes were as it was replaced.
  final double _handoff = _stardustTurn;

  /// Keeps the child's state as the masks come off it once played.
  late final _childKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    if (_played) _t.forward();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) _t.value = 1;
  }

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_played) return widget.child;
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final text = DefaultTextStyle.of(context).style;
    final light = gaiaAstralLightFor(accent, theme.brightness);
    // Where Stardust alone's core was: the middle of its field, which
    // spans the row, on the first line.
    final coreY = (text.fontSize ?? 14) * (text.height ?? 1.4) / 2;
    Offset core(Rect bounds) => Offset(bounds.width / 2, coreY);
    // Behind the child, so Comet's heads pass behind the chip's words. Its
    // own layer, so a frame of it repaints only it, not the whole reply.
    return RepaintBoundary(
      child: CustomPaint(
        painter: _ArrivalPainter(
          ending: _ending,
          handoff: _handoff,
          t: _t,
          coreY: coreY,
          light: light,
          glow: gaiaAstralLight(accent),
          gold: gaiaAstralGoldFor(theme.brightness),
        ),
        // The masks only while it plays: each is an offscreen layer every
        // time the child repaints, as a streaming reply does on every token.
        // Meanwhile the child is its own layer, so the masks changing each
        // frame don't repaint it.
        child: AnimatedBuilder(
          animation: _t,
          builder: (context, child) => _t.isCompleted
              ? child!
              : ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (bounds) =>
                      _reveal(_ending, _t.value, core(bounds), bounds),
                  child: ShaderMask(
                    blendMode: BlendMode.srcATop,
                    shaderCallback: (bounds) =>
                        _tint(_ending, _t.value, core(bounds), bounds, light),
                    child: RepaintBoundary(child: child),
                  ),
                ),
          child: KeyedSubtree(key: _childKey, child: widget.child),
        ),
      ),
    );
  }
}

double _span(double v, double from, double to) =>
    ((v - from) / (to - from)).clamp(0.0, 1.0);

/// The farthest of [bounds]' corners from [core].
double _reach(Offset core, Rect bounds) => [
  bounds.topLeft,
  bounds.topRight,
  bounds.bottomLeft,
  bounds.bottomRight,
].map((corner) => (corner - core).distance).reduce(math.max);

const _clear = Color(0x00FFFFFF);

/// A radial reveal from [core], [spread] of the way to past [bounds], with
/// a soft edge [soft] of its radius wide.
Shader _radialReveal(Offset core, Rect bounds, double spread, double soft) {
  final radius = math.max(
    1.0,
    spread * (_reach(core, bounds) + 40) / (1 - soft),
  );
  return ui.Gradient.radial(
    core,
    radius,
    [Colors.white, Colors.white, _clear],
    [0, 1 - soft, 1],
  );
}

/// When Settle's motes are all in the core, which bursts.
const _settleGather = 0.3;

/// When each of [_settleColumns] columns of the line shows, in Settle:
/// after the burst, shown by 0.87 and cooled by 0.97, so nothing is left
/// lit at the end.
final _settleColumns = List.generate(48, (i) {
  final random = math.Random(i * 7727 + 3);
  return 0.45 + random.nextDouble() * 0.3;
});

/// How much of [child] shows at [v]: white where it does.
Shader _reveal(GaiaCompactEnding ending, double v, Offset core, Rect bounds) {
  switch (ending) {
    case GaiaCompactEnding.flare:
      // Unfolding gently from the flare's peak on, over most of it.
      return _radialReveal(
        core,
        bounds,
        Curves.easeInOutCubic.transform(_span(v, 0.12, 1)),
        0.45,
      );
    case GaiaCompactEnding.burst:
      return _radialReveal(
        core,
        bounds,
        Curves.easeOutCubic.transform(_span(v, 0.08, 0.75)),
        0.25,
      );
    case GaiaCompactEnding.comet:
      // Between the heads, soft just ahead of each; nothing before they
      // part.
      final spread = _cometSpread(v, bounds.width);
      if (spread < 2) {
        return ui.Gradient.linear(Offset.zero, const Offset(1, 0), [
          _clear,
          _clear,
        ]);
      }
      final edge = 16 / (2 * spread + 28);
      return ui.Gradient.linear(
        Offset(core.dx - spread - 14, 0),
        Offset(core.dx + spread + 14, 0),
        [_clear, Colors.white, Colors.white, _clear],
        [0, edge, 1 - edge, 1],
      );
    case GaiaCompactEnding.settle:
      final n = _settleColumns.length;
      return ui.Gradient.linear(
        Offset.zero,
        Offset(bounds.width, 0),
        [
          for (final at in _settleColumns)
            Colors.white.withValues(alpha: _span(v, at, at + 0.12)),
        ],
        [for (var i = 0; i < n; i++) (i + 0.5) / n],
      );
    case GaiaCompactEnding.fade:
      final shown = Curves.easeOut.transform(_span(v, 0.1, 1));
      final white = Colors.white.withValues(alpha: shown);
      return ui.Gradient.linear(Offset.zero, const Offset(1, 0), [
        white,
        white,
      ]);
  }
}

/// The light laid over the revealed letters at [v], cooling to none.
Shader _tint(
  GaiaCompactEnding ending,
  double v,
  Offset core,
  Rect bounds,
  Color light,
) {
  Color lit(double a) => light.withValues(alpha: light.a * a);
  switch (ending) {
    case GaiaCompactEnding.comet:
      // A wake behind each head, cooling over 80 px back towards the core.
      final spread = math.max(1.0, _cometSpread(v, bounds.width));
      final wake = math.min(80 / (2 * spread), 0.5);
      final lead = lit(0.85 * (1 - _span(v, 0.85, 1)));
      return ui.Gradient.linear(
        Offset(core.dx - spread, 0),
        Offset(core.dx + spread, 0),
        [lead, _clear, _clear, lead],
        [0, wake, 1 - wake, 1],
      );
    case GaiaCompactEnding.burst:
      // The wavefront lit, all of it cooling as the wave goes out.
      final spread = Curves.easeOutCubic.transform(_span(v, 0.08, 0.75));
      final radius = math.max(1.0, spread * (_reach(core, bounds) + 40) / 0.75);
      final cool = 1 - _span(v, 0.3, 1);
      return ui.Gradient.radial(
        core,
        radius,
        [_clear, _clear, lit(0.9 * cool), lit(0.9 * cool)],
        [0, 0.45, 0.75, 1],
      );
    case GaiaCompactEnding.settle:
      // Each column lit as it settles, cooling after.
      final n = _settleColumns.length;
      return ui.Gradient.linear(
        Offset.zero,
        Offset(bounds.width, 0),
        [
          for (final at in _settleColumns)
            lit(0.8 * (1 - _span(v, at + 0.08, at + 0.22))),
        ],
        [for (var i = 0; i < n; i++) (i + 0.5) / n],
      );
    case GaiaCompactEnding.flare || GaiaCompactEnding.fade:
      return ui.Gradient.linear(Offset.zero, const Offset(1, 0), [
        _clear,
        _clear,
      ]);
  }
}

/// How far each of Comet's two heads is from the core, the middle of a
/// line [width] wide, at [v]: still as the last motes land, then easing out
/// to past either end.
double _cometSpread(double v, double width) =>
    (width / 2 + 30) * Curves.easeInOutCubic.transform(_span(v, 0.15, 0.92));

class _ArrivalPainter extends CustomPainter {
  _ArrivalPainter({
    required this.ending,
    required this.handoff,
    required this.t,
    required this.coreY,
    required this.light,
    required this.glow,
    required this.gold,
  }) : super(repaint: t);

  final GaiaCompactEnding ending;

  /// The Stardust field's turn as it was replaced.
  final double handoff;
  final Animation<double> t;

  /// The core's height on the line; it's in the middle of the row.
  final double coreY;
  final Color light;
  final Color glow;
  final Color gold;

  Color _a(Color c, double a) => c.withValues(alpha: c.a * a.clamp(0, 1));

  /// The last motes, from where the field [size] ended, falling into
  /// [core] by [by].
  void _fallIn(Canvas canvas, Size size, Offset core, double v, double by) {
    final fall = (v / by).clamp(0.0, 1.0);
    if (fall >= 1) return;
    final paint = Paint()..strokeCap = StrokeCap.round;
    for (final mote in _motes.take(_moteCount(size.width) ~/ 2)) {
      final left = 1 - Curves.easeIn.transform(fall);
      final at = core.translate(
        mote.side * (size.width / 2 - 4) * left * (0.5 + mote.phase),
        mote.lane * 5 * left,
      );
      final tint = mote.gold ? gold : light;
      paint
        ..color = _a(tint, (1 - fall) * 0.4)
        ..strokeWidth = 1.2;
      canvas
        ..drawLine(at, at.translate(mote.side * 8 * left, 0), paint)
        ..drawCircle(at, 1.1, Paint()..color = _a(tint, 1 - fall));
    }
  }

  void _glow(Canvas canvas, Offset at, double radius, double strength) {
    if (strength <= 0) return;
    canvas.drawCircle(
      at,
      radius,
      Paint()
        ..shader = ui.Gradient.radial(
          at,
          radius,
          [_a(glow, 0.55 * strength), _a(gold, 0.18 * strength), _a(gold, 0)],
          [0, 0.45, 1],
        ),
    );
  }

  void _star(
    Canvas canvas,
    Offset at,
    double size,
    double strength, {
    Color? color,
  }) {
    if (strength <= 0) return;
    final paint = Paint()
      ..color = _a(color ?? light, 0.9 * strength)
      ..strokeWidth = 1
      ..strokeCap = StrokeCap.round;
    canvas
      ..drawLine(at.translate(-size, 0), at.translate(size, 0), paint)
      ..drawLine(
        at.translate(0, -size * 0.55),
        at.translate(0, size * 0.55),
        paint,
      );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final v = t.value;
    if (v >= 1) return;
    final core = Offset(size.width / 2, coreY);
    switch (ending) {
      case GaiaCompactEnding.flare:
        _fallIn(canvas, size, core, v, 0.15);
        // The core: as it was, swelling to a flare as they land, then gone.
        final flare = math.sin(math.pi * (0.25 + 0.75 * _span(v, 0, 0.45)));
        if (flare <= 0) return;
        _glow(canvas, core, 6 + 10 * flare, flare);
        _star(canvas, core, 14 * flare, flare);
        canvas.drawCircle(
          core,
          1.6 * (1 + flare),
          Paint()..color = _a(light, flare),
        );
      case GaiaCompactEnding.comet:
        _fallIn(canvas, size, core, v, 0.12);
        final strength = 1 - _span(v, 0.85, 0.97);
        final tail = Paint()..strokeCap = StrokeCap.round;
        // One head on the core until they part, then one each way.
        final sides = _cometSpread(v, size.width) > 0
            ? const [-1.0, 1.0]
            : const [1.0];
        for (final side in sides) {
          Offset headAt(double at) =>
              core.translate(side * _cometSpread(at, size.width), 0);
          final head = headAt(v);
          // The tail is where the head was over the last moment, so it's
          // as long as the head is fast: growing as it leaves the core.
          const pieces = 12;
          for (var i = 0; i < pieces; i++) {
            final near = headAt(v - 0.05 * i / pieces);
            final far = headAt(v - 0.05 * (i + 1) / pieces);
            final left = 1 - i / pieces;
            canvas.drawLine(
              near,
              far,
              tail
                ..color = Color.lerp(
                  _a(light, 0.7 * strength * left),
                  _a(gold, 0.4 * strength * left),
                  i / pieces,
                )!
                ..strokeWidth = 0.6 + 1.2 * left,
            );
          }
          _glow(canvas, head, 8, strength);
          canvas.drawCircle(head, 1.8, Paint()..color = _a(light, strength));
        }
      case GaiaCompactEnding.settle:
        // Gathering: each mote finishes its run into the core along its
        // own path, from where the field had it (a field 120 wide and 14
        // tall about the core), its streak trailing as in the field.
        final gathered = Curves.easeIn.transform(_span(v, 0, _settleGather));
        // The burst once they're all in: a flash and a star.
        final burst = _span(v, _settleGather, _settleGather + 0.14);
        final flash = math.sin(math.pi * burst);
        final coreLeft = v < _settleGather ? 1.0 : 1 - burst;
        _glow(
          canvas,
          core,
          6 * (1 + 0.6 * gathered) + 12 * flash,
          coreLeft + flash,
        );
        canvas.drawCircle(
          core,
          1.6 * (1 + 0.6 * gathered + flash),
          Paint()..color = _a(light, coreLeft + flash),
        );
        _star(canvas, core, 12 * flash, flash);
        for (final (i, mote) in _motes.take(_moteCount(size.width)).indexed) {
          final column = (i * 3 + 1) % _settleColumns.length;
          final lands = _settleColumns[column];
          final x = (column + 0.5) / _settleColumns.length * size.width;
          final tint = mote.gold ? gold : light;
          final end = Offset(x, core.dy + mote.lane * 2);
          if (v < _settleGather) {
            final from = _stardustMote(mote, handoff, size.width / 2 - 2, 5);
            final at = core + from.at * (1 - gathered);
            // A faint mote brightens as it goes, so none pops in or out.
            final strength = from.fade + (1 - from.fade) * gathered;
            canvas
              ..drawLine(
                at,
                at.translate(mote.side * from.streak * (1 - gathered), 0),
                Paint()
                  ..color = _a(tint, strength * 0.35)
                  ..strokeWidth = 0.8 + 0.6 * from.radius
                  ..strokeCap = StrokeCap.round,
              )
              ..drawCircle(
                at,
                from.radius,
                Paint()..color = _a(tint, strength),
              );
            continue;
          }
          // Flung out of the burst, arcing to its column, landing as it
          // shows and sparkling there in its own colour.
          final p = _span(v, _settleGather + 0.02, lands);
          if (p < 1) {
            final eased = Curves.easeOutCubic.transform(p);
            final at =
                Offset.lerp(core, end, eased)! +
                Offset(0, -7 * math.sin(math.pi * eased));
            canvas.drawCircle(at, 1.1, Paint()..color = _a(tint, 1));
          } else {
            final after = _span(v, lands, lands + 0.12);
            if (after < 1) {
              _star(canvas, end, 4 * (1 - after), 1 - after, color: tint);
            }
          }
        }
      case GaiaCompactEnding.burst:
        final pop = _span(v, 0, 0.12);
        // A flash as it pops.
        _glow(canvas, core, 6 + 14 * pop, math.sin(math.pi * pop));
        final ring = Curves.easeOutCubic.transform(_span(v, 0.05, 0.7));
        final fading = 1 - _span(v, 0.2, 0.8);
        if (fading > 0) {
          // Flattened to the line, so it doesn't cross what's around it.
          final across = 4 + ring * (size.width / 2 + 40);
          canvas.drawOval(
            Rect.fromCenter(
              center: core,
              width: across * 2,
              height: math.min(across * 2, core.dy * 2.4),
            ),
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1
              ..color = _a(light, 0.35 * fading),
          );
        }
        // Motes flung outward, slowing as they go.
        for (final mote in _motes.take(_moteCount(size.width))) {
          final reach =
              (40 + mote.phase * 160) *
              Curves.easeOutCubic.transform(_span(v, 0.05, 0.8));
          final at = core.translate(mote.side * reach, mote.lane * 7 * ring);
          final tint = mote.gold ? gold : light;
          canvas.drawCircle(
            at,
            1.1,
            Paint()..color = _a(tint, 1 - _span(v, 0.35, 0.9)),
          );
        }
      case GaiaCompactEnding.fade:
        final fading = 1 - _span(v, 0, 0.5);
        _glow(canvas, core, 6, fading);
        canvas.drawCircle(core, 1.6, Paint()..color = _a(light, fading));
    }
  }

  @override
  bool shouldRepaint(_ArrivalPainter oldDelegate) =>
      oldDelegate.ending != ending ||
      oldDelegate.coreY != coreY ||
      oldDelegate.light != light ||
      oldDelegate.glow != glow ||
      oldDelegate.gold != gold ||
      oldDelegate.t != t;
}
