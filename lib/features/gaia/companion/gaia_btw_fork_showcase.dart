import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:voyager/features/gaia/companion/gaia_action_icon.dart';
import 'package:voyager/features/gaia/companion/gaia_appear.dart';
import 'package:voyager/features/gaia/companion/gaia_button.dart';
import 'package:voyager/features/gaia/companion/gaia_markdown.dart';
import 'package:voyager/features/gaia/companion/gaia_orb.dart';
import 'package:voyager/features/gaia/companion/gaia_pinned_prompt.dart';
import 'package:voyager/features/gaia/companion/gaia_scroll_fade.dart';
import 'package:voyager/features/gaia/companion/gaia_style.dart';
import 'package:voyager/features/gaia/companion/gaia_text_field.dart';
import 'package:voyager/features/gaia/companion/gaia_vanish.dart';

part 'gaia_btw_fork_samples.dart';

/// How a side question forked into its own chat could get there.
enum GaiaBtwForkStyle {
  current(
    'Current',
    'As it is now: the panel goes at once, the old chat waits for the fork, '
        "then the new chat's messages rise in.",
    Duration(milliseconds: 650),
  ),
  glide(
    'Glide',
    'The card opens out into the chat: its question glides into a prompt, its '
        'answer into a reply, and the history moves up to make room.',
    Duration(milliseconds: 520),
  ),
  expand(
    'Expand',
    'The panel grows up over the old chat until it is the new one.',
    Duration(milliseconds: 520),
  ),
  slide(
    'Slide',
    'The panel sinks away, as when closed, and the new chat rises in.',
    Duration(milliseconds: 760),
  ),
  particles(
    'Particles',
    'The card dissolves, the history moves up, and the question and answer '
        'gather in as messages.',
    Duration(milliseconds: 1500),
  );

  const GaiaBtwForkStyle(this.label, this.description, this.duration);

  final String label;
  final String description;
  final Duration duration;
}

/// The debug menu's way into [GaiaBtwForkShowcase], which needs the window.
class GaiaBtwForkStudies extends StatelessWidget {
  const GaiaBtwForkStudies({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'A side question forked into its own chat, in made-up chats, with '
          'each way it could move. Nothing is really forked.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        GaiaButton(
          label: 'Open the showcase',
          icon: Icons.call_split,
          onPressed: () => showDialog<void>(
            context: context,
            builder: (context) => const Dialog(
              insetPadding: EdgeInsets.all(16),
              clipBehavior: Clip.antiAlias,
              child: GaiaBtwForkShowcase(),
            ),
          ),
        ),
      ],
    );
  }
}

/// A stand-in Gaia window, to fork a side question in over and over.
class GaiaBtwForkShowcase extends StatefulWidget {
  const GaiaBtwForkShowcase({super.key});

  @override
  State<GaiaBtwForkShowcase> createState() => _GaiaBtwForkShowcaseState();
}

/// [open]: the panel is open over the old chat. [forking]: the fork is being
/// made. [running]: the new chat is there, and the animation plays, or has.
enum _Phase { open, forking, running }

/// Where everything is as the animation starts, in the chat area.
class _Places {
  _Places({
    required this.area,
    required this.panel,
    required this.card,
    required this.pair,
    required this.question,
    required this.questionImage,
    required this.questionBy,
    required this.answer,
    required this.answerImage,
    required this.answerBy,
    required this.historyBy,
  });

  final Size area;
  final Rect panel;

  /// What shows of the card in the panel.
  final Rect card;

  /// The question and answer's rows in the new chat.
  final Rect pair;

  /// The card's question and answer, and how far each one's message starts
  /// from its own place, so its text starts on the card's.
  final Offset question, answer;
  final ui.Image questionImage, answerImage;
  final Offset questionBy, answerBy;

  /// How far down the history starts, to be where the old chat has it; null
  /// when that's too far to follow, and it fades across.
  final double? historyBy;

  void dispose() {
    questionImage.dispose();
    answerImage.dispose();
  }
}

class _GaiaBtwForkShowcaseState extends State<GaiaBtwForkShowcase>
    with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(vsync: this);
  var _sample = _samples.first;
  var _style = GaiaBtwForkStyle.glide;
  var _slower = 1;
  var _wait = const Duration(milliseconds: 150);
  var _branch = true;

  var _phase = _Phase.open;

  /// Bumped by every play and reset, so one overtaken stops.
  var _run = 0;
  _Places? _places;

  /// Let go as the particles may gather.
  Completer<void>? _gather;

  final _area = GlobalKey();
  final _panel = GlobalKey();
  final _cardView = GlobalKey();
  final _card = GlobalKey();
  final _cardQuestion = GlobalKey();
  final _cardAnswer = GlobalKey();
  final _vanish = GlobalKey<GaiaVanishState>();
  final _oldAnchor = GlobalKey();
  final _newAnchor = GlobalKey();
  final _pair = GlobalKey();
  final _bubble = GlobalKey();
  final _reply = GlobalKey();

  @override
  void initState() {
    super.initState();
    _motion.addListener(() {
      if (_motion.value >= 0.4) _letGather();
    });
  }

  @override
  void dispose() {
    timeDilation = 1;
    _letGather();
    _motion.dispose();
    _places?.dispose();
    super.dispose();
  }

  void _letGather() {
    if (_gather case final gather? when !gather.isCompleted) gather.complete();
  }

  void _reset() {
    _run++;
    _motion.stop();
    _letGather();
    final places = _places;
    setState(() {
      _places = null;
      _phase = _Phase.open;
    });
    // Still painted until the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => places?.dispose());
  }

  /// From the panel open again, held a moment to be seen.
  Future<void> _replay() async {
    _reset();
    final run = _run;
    await Future<void>.delayed(const Duration(milliseconds: 600));
    if (mounted && run == _run) await _fork();
  }

  Future<void> _fork() async {
    if (_phase != _Phase.open) return;
    final run = ++_run;
    setState(() => _phase = _Phase.forking);
    await Future<void>.delayed(_wait);
    if (!mounted || run != _run) return;
    _gather = Completer<void>();
    _motion
      ..duration = _style.duration
      ..value = 0;
    // The new chat's laid out unseen first, to find where everything goes.
    setState(() => _phase = _Phase.running);
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || run != _run) return;
    if (_style != GaiaBtwForkStyle.current) {
      final places = _measure();
      setState(() => _places = places);
    }
    if (_style == GaiaBtwForkStyle.particles) _vanish.currentState?.vanish();
    unawaited(_motion.forward());
  }

  Rect _rect(GlobalKey key) {
    final box = key.currentContext!.findRenderObject()! as RenderBox;
    return box.localToGlobal(
          Offset.zero,
          ancestor: _area.currentContext!.findRenderObject(),
        ) &
        box.size;
  }

  _Places _measure() {
    ui.Image image(GlobalKey key) =>
        (key.currentContext!.findRenderObject()! as RenderRepaintBoundary)
            .toImageSync(pixelRatio: MediaQuery.devicePixelRatioOf(context));
    final area = _area.currentContext!.size!;
    final question = _rect(_cardQuestion).topLeft;
    final answer = _rect(_cardAnswer).topLeft;
    var questionBy = question - _rect(_bubble).topLeft - _bubblePadding.topLeft;
    var answerBy = answer - _rect(_reply).topLeft - _replyPadding.topLeft;
    // A long answer's start is far above where its chat opens: it fades
    // across about where it is, rather than rushing by.
    if (answerBy.dy.abs() > area.height * 0.8) {
      questionBy = answerBy = Offset(answerBy.dx, 48);
    }
    final historyBy = _rect(_oldAnchor).top - _rect(_newAnchor).top;
    return _Places(
      area: area,
      panel: _rect(_panel),
      card: _rect(_card).intersect(_rect(_cardView)),
      pair: _rect(_pair),
      question: question,
      questionImage: image(_cardQuestion),
      questionBy: questionBy,
      answer: answer,
      answerImage: image(_cardAnswer),
      answerBy: answerBy,
      historyBy: historyBy.abs() > area.height * 0.8 ? null : historyBy,
    );
  }

  /// How far through [from] to [to] of the animation it is, on [curve].
  double _at(double from, double to, [Curve curve = Curves.linear]) =>
      curve.transform(((_motion.value - from) / (to - from)).clamp(0.0, 1.0));

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final beside = constraints.maxWidth >= 1000;
      // Play and Close stay put as the choices scroll.
      final controls = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
            child: _top(context),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: _controls(context),
            ),
          ),
        ],
      );
      final stage = AnimatedBuilder(
        animation: _motion,
        builder: (context, _) => _stage(context),
      );
      return beside
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(width: 280, child: controls),
                Expanded(child: stage),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: min(240, constraints.maxHeight * 0.4),
                  child: controls,
                ),
                Expanded(child: stage),
              ],
            );
    },
  );

  Widget _top(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Expanded(
            child: Text(
              'Fork a side question',
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          GaiaButton(
            icon: Icons.close,
            size: 28,
            tooltip: 'Close',
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          GaiaButton(
            label: 'Play',
            icon: Icons.play_arrow,
            onPressed: () =>
                unawaited(_phase == _Phase.open ? _fork() : _replay()),
          ),
          GaiaButton(label: 'Reset', onPressed: _reset),
        ],
      ),
    ],
  );

  Widget _controls(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    Widget choices<T>(
      String title,
      Map<T, String> values,
      T selected,
      ValueChanged<T> onPicked, [
      String? note,
    ]) => Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: GaiaType.heading),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final MapEntry(:key, :value) in values.entries)
                ChoiceChip(
                  label: Text(value),
                  visualDensity: VisualDensity.compact,
                  selected: key == selected,
                  onSelected: (_) => onPicked(key),
                ),
            ],
          ),
          if (note != null) ...[
            const SizedBox(height: 6),
            Text(note, style: muted),
          ],
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        choices(
          'Style',
          {for (final style in GaiaBtwForkStyle.values) style: style.label},
          _style,
          (style) {
            setState(() => _style = style);
            unawaited(_replay());
          },
          _style.description,
        ),
        choices(
          'Chat',
          {for (final sample in _samples) sample: sample.name},
          _sample,
          (sample) {
            setState(() => _sample = sample);
            _reset();
          },
          _sample.note,
        ),
        choices('Speed', const {1: '1×', 2: '½×', 4: '¼×', 10: '⅒×'}, _slower, (
          slower,
        ) {
          setState(() => _slower = slower);
          timeDilation = slower.toDouble();
        }),
        choices(
          'Time to make the fork',
          {
            Duration.zero: 'None',
            const Duration(milliseconds: 150): '150 ms',
            const Duration(seconds: 1): '1 s',
          },
          _wait,
          (wait) => setState(() => _wait = wait),
        ),
        choices(
          'Sidebar',
          const {true: 'Branch grows', false: 'At once'},
          _branch,
          (branch) => setState(() => _branch = branch),
          'With any style; the sidebar shows in a wide enough window.',
        ),
      ],
    );
  }

  Widget _stage(BuildContext context) {
    final theme = Theme.of(context);
    final forked = _phase == _Phase.running;
    return ColoredBox(
      color: theme.scaffoldBackgroundColor,
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (constraints.maxWidth >= 720)
              _Sidebar(
                title: _sample.title,
                forked: forked,
                grown: _branch ? _at(0.1, 0.8, GaiaMotion.curve) : 1,
              ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    height: kGaiaHeaderHeight,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    alignment: Alignment.centerLeft,
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(color: GaiaInk.hairline),
                      ),
                    ),
                    child: Text(
                      forked ? '${_sample.title} (btw)' : _sample.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  Expanded(
                    child: ClipRect(
                      child: LayoutBuilder(
                        key: _area,
                        builder: (context, constraints) =>
                            _chatArea(context, constraints.biggest),
                      ),
                    ),
                  ),
                  Container(
                    margin: const EdgeInsets.fromLTRB(_side, 0, _side, 16),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    height: 46,
                    alignment: Alignment.centerLeft,
                    decoration: BoxDecoration(
                      color: gaiaFieldFill,
                      borderRadius: BorderRadius.circular(GaiaRadius.row),
                    ),
                    child: const Text(
                      'Message Gaia',
                      style: TextStyle(color: GaiaInk.faint),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _chatArea(BuildContext context, Size size) {
    final running = _phase == _Phase.running;
    final places = _places;
    final background = Theme.of(context).scaffoldBackgroundColor;
    final style = _style;
    // Laid out, not yet placed: the old chat and the panel still show.
    final started =
        running && (places != null || style == GaiaBtwForkStyle.current);
    final moves =
        style == GaiaBtwForkStyle.glide || style == GaiaBtwForkStyle.particles;
    final particles = style == GaiaBtwForkStyle.particles;
    final travel = particles
        ? _at(0.2, 0.5, GaiaMotion.travel)
        : _at(0, 1, GaiaMotion.travel);
    final follows = started && moves && places?.historyBy != null;
    final historyBy = follows ? places!.historyBy! : 0.0;

    // The old chat: all of it fades, or only what came after the question,
    // the rest being the new chat's history where it was.
    final oldGone = switch (style) {
      _ when !started => 0.0,
      GaiaBtwForkStyle.current => 1.0,
      GaiaBtwForkStyle.slide => _at(0, 0.15),
      GaiaBtwForkStyle.expand => _motion.isCompleted ? 1.0 : 0.0,
      GaiaBtwForkStyle.glide => _at(0, 0.4),
      GaiaBtwForkStyle.particles => _at(0.15, 0.4),
    };
    final old = KeyedSubtree(
      key: const ValueKey('old'),
      child: Transform.translate(
        offset: Offset(0, -historyBy * travel),
        child: _Chat(
          key: ValueKey((_sample, 'old')),
          width: size.width,
          children: [
            for (final (i, message) in _sample.messages.indexed)
              Opacity(
                opacity: follows && i < _sample.copied ? 0 : 1 - oldGone,
                child: KeyedSubtree(
                  key: i == _sample.copied - 1 ? _oldAnchor : null,
                  child: _message(message, size.width),
                ),
              ),
          ],
        ),
      ),
    );

    final rises =
        style == GaiaBtwForkStyle.current || style == GaiaBtwForkStyle.slide;
    final count = _sample.copied + 2;
    // As the chat's own messages come in when it opens.
    Widget entering(int i, Widget child) {
      if (!rises) return child;
      // Sliding, once the old chat has gone.
      final after = style == GaiaBtwForkStyle.slide ? 0.15 : 0.0;
      final start = after + min(count - 1 - i, 7) * 0.06 * (1 - after);
      final t = _at(start, start + 0.5 * (1 - after), Curves.easeOutCubic);
      return Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, 8 * (1 - t)),
          child: child,
        ),
      );
    }

    final grown = places == null
        ? null
        : Rect.lerp(
            places.panel,
            Offset.zero & places.area,
            _at(0, 0.85, GaiaMotion.travel),
          )!;
    Widget chatOf() => _Chat(
      key: ValueKey((_run, 'new')),
      width: size.width,
      children: [
        for (final (i, message)
            in _sample.messages.take(_sample.copied).indexed)
          entering(
            i,
            Opacity(
              opacity: moves && !follows ? _at(0.5, 1) : 1,
              child: Transform.translate(
                offset: Offset(0, historyBy * (1 - travel)),
                child: KeyedSubtree(
                  key: i == _sample.copied - 1 ? _newAnchor : null,
                  child: _message(message, size.width),
                ),
              ),
            ),
          ),
        // Gliding, what glides stands in for it until it's there.
        Opacity(
          key: _pair,
          opacity: style == GaiaBtwForkStyle.glide && !_motion.isCompleted
              ? 0
              : 1,
          child: GaiaAppear(
            play: particles,
            ready: () => _gather!.future,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                entering(
                  count - 2,
                  _Prompt(
                    bubble: _bubble,
                    text: _sample.question,
                    quote: _sample.quote,
                    filled: particles ? _at(0.35, 0.55) : 1,
                  ),
                ),
                entering(
                  count - 1,
                  _Reply(
                    body: _reply,
                    text: _sample.answer,
                    indent: _replyIndent(size.width),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
    final fresh = !running
        ? null
        : KeyedSubtree(
            key: const ValueKey('new'),
            child: Opacity(
              opacity: !started
                  ? 0
                  : style == GaiaBtwForkStyle.expand
                  ? _at(0.32, 0.85)
                  : 1,
              child: ClipRect(
                clipper: style == GaiaBtwForkStyle.expand && grown != null
                    ? _RectClipper(grown)
                    : null,
                child: chatOf(),
              ),
            ),
          );

    // The panel goes at once as it is now; otherwise it waits for the fork.
    final panelShown = style == GaiaBtwForkStyle.current
        ? _phase == _Phase.open
        : !started || !_motion.isCompleted;
    final sunk = !started
        ? 0.0
        : switch (style) {
            GaiaBtwForkStyle.slide => _at(0, 0.22, Curves.easeInCubic),
            GaiaBtwForkStyle.glide => _at(0, 0.25),
            _ => 0.0,
          };
    final panelGone = !started
        ? 0.0
        : style == GaiaBtwForkStyle.expand
        ? _at(0, 0.28)
        : sunk;
    final panel = !panelShown
        ? null
        : Positioned(
            key: const ValueKey('panel'),
            left: _side,
            right: _side,
            bottom: 0,
            child: IgnorePointer(
              ignoring: _phase != _Phase.open,
              child: Transform.translate(
                offset: Offset(
                  0,
                  style == GaiaBtwForkStyle.expand && started
                      ? grown!.top - places!.panel.top
                      : GaiaMotion.lift * sunk,
                ),
                child: Opacity(
                  opacity: 1 - panelGone,
                  child: _SidePanel(
                    key: _panel,
                    sample: _sample,
                    maxHeight: max(160, size.height - 24),
                    chrome: started && particles ? 1 - _at(0.15, 0.4) : 1,
                    cardShown: !(started && style == GaiaBtwForkStyle.glide),
                    dissolved: started && particles,
                    viewKey: _cardView,
                    cardKey: _card,
                    questionKey: _cardQuestion,
                    answerKey: _cardAnswer,
                    vanishKey: _vanish,
                    forking: _phase == _Phase.forking,
                    onFork: () => unawaited(_fork()),
                  ),
                ),
              ),
            ),
          );

    return Stack(
      fit: StackFit.expand,
      children: [
        old,
        if (style == GaiaBtwForkStyle.expand) ...[
          if (started && !_motion.isCompleted)
            Positioned.fromRect(
              key: const ValueKey('grown'),
              rect: grown!,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Color.lerp(gaiaFieldFill, background, _at(0.2, 0.85)),
                  border: Border(
                    top: BorderSide(
                      color: Theme.of(context).colorScheme.primary.withValues(
                        alpha: 1 - _at(0.6, 0.85),
                      ),
                      width: 2,
                    ),
                  ),
                ),
              ),
            ),
          ?panel,
          ?fresh,
        ] else ...[
          ?fresh,
          ?panel,
        ],
        if (style == GaiaBtwForkStyle.glide && started && !_motion.isCompleted)
          _gliding(context, places!, travel),
      ],
    );
  }

  /// The card on its way: its own box opening out into the chat's surface,
  /// over the history, with its text turning into the messages' as it goes.
  Widget _gliding(BuildContext context, _Places places, double travel) {
    final box = Rect.lerp(
      places.card,
      places.pair.intersect(Offset.zero & places.area),
      travel,
    )!;
    // In over it before it goes, so the text never dims on its way.
    final fadeOut = 1 - _at(0.25, 0.55);
    final fadeIn = _at(0.15, 0.45);
    Widget was(ui.Image image, Offset from, Offset by) {
      final at = from - by * travel - box.topLeft;
      return Positioned(
        left: at.dx,
        top: at.dy,
        child: Opacity(
          opacity: fadeOut,
          child: RawImage(
            image: image,
            scale: MediaQuery.devicePixelRatioOf(context),
          ),
        ),
      );
    }

    // At the rows' own width, so it wraps just as they do.
    Widget becomes(Offset by, Widget Function() of, {required bool answer}) {
      final at = places.pair.topLeft + by * (1 - travel) - box.topLeft;
      return Positioned(
        left: at.dx,
        top: at.dy,
        width: places.pair.width,
        child: Opacity(
          opacity: fadeIn,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Both, for the answer to sit right under the question's row.
              Opacity(
                opacity: answer ? 0 : 1,
                child: _Prompt(text: _sample.question, quote: _sample.quote),
              ),
              if (answer) of(),
            ],
          ),
        ),
      );
    }

    return Positioned.fromRect(
      key: const ValueKey('gliding'),
      rect: box,
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: Color.lerp(
            _tray,
            Theme.of(context).scaffoldBackgroundColor,
            _at(0.2, 0.9),
          ),
          borderRadius: BorderRadius.circular(GaiaRadius.row * (1 - travel)),
        ),
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(GaiaRadius.row * (1 - travel)),
          border: Border.all(
            color: _cardEdge.withValues(alpha: 1 - _at(0.2, 0.8)),
          ),
        ),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            was(places.questionImage, places.question, places.questionBy),
            was(places.answerImage, places.answer, places.answerBy),
            becomes(
              places.questionBy,
              () => const SizedBox.shrink(),
              answer: false,
            ),
            becomes(
              places.answerBy,
              () => _Reply(
                text: _sample.answer,
                indent: _replyIndent(places.area.width),
              ),
              answer: true,
            ),
          ],
        ),
      ),
    );
  }

  Widget _message(_Message message, double width) => message.mine
      ? _Prompt(text: message.text)
      : _Reply(text: message.text, indent: _replyIndent(width));
}

/// The stage's, as the chat has them.
const _side = 16.0;
const _bubblePadding = EdgeInsets.symmetric(horizontal: 12, vertical: 8);
const _replyPadding = EdgeInsets.fromLTRB(12, 8, 12, 4);
const _tray = Color(0xFF1C1C1F);
const _cardEdge = Color(0xFF3F3F46);

/// Under each message: its hover icons' room.
const _under = SizedBox(height: 4 + kGaiaActionIconExtent + 8);

double _gutter(double width) => max(16.0, (width - 860) / 2);

/// What a reply keeps clear for the orb, where the gutter doesn't.
double _replyIndent(double width) =>
    max(0.0, 16 + kGaiaOrbSize + 10 - _gutter(width) - _bubblePadding.left);

class _RectClipper extends CustomClipper<Rect> {
  const _RectClipper(this.rect);

  final Rect rect;

  @override
  Rect getClip(Size size) => rect;

  @override
  bool shouldReclip(_RectClipper oldClipper) => rect != oldClipper.rect;
}

/// Messages, at the newest. All laid out, unlike the chat's own list, so
/// each can be found wherever it is.
class _Chat extends StatelessWidget {
  const _Chat({super.key, required this.width, required this.children});

  final double width;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ScrollConfiguration(
    behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
    child: SingleChildScrollView(
      reverse: true,
      clipBehavior: Clip.none,
      padding: EdgeInsets.symmetric(horizontal: _gutter(width), vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  );
}

/// The user's message. [bubble] finds its bubble.
class _Prompt extends StatelessWidget {
  const _Prompt({required this.text, this.quote, this.bubble, this.filled = 1});

  final String text;
  final String? quote;
  final GlobalKey? bubble;

  /// How much of the bubble shows behind its text.
  final double filled;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.end,
    children: [
      Padding(
        padding: const EdgeInsets.only(left: 48),
        child: Container(
          key: bubble,
          padding: _bubblePadding,
          decoration: BoxDecoration(
            color: gaiaPromptColor(
              Theme.of(context),
            ).withValues(alpha: 0.92 * filled),
            borderRadius: BorderRadius.circular(GaiaRadius.panel),
          ),
          child: GaiaAppearPart(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (quote case final quote?) ...[
                  _Quote(quote),
                  const SizedBox(height: 6),
                ],
                Text(text),
              ],
            ),
          ),
        ),
      ),
      _under,
    ],
  );
}

/// Gaia's message. [body] finds it, its padding and all.
class _Reply extends StatelessWidget {
  const _Reply({required this.text, required this.indent, this.body});

  final String text;
  final double indent;
  final GlobalKey? body;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: EdgeInsets.only(left: indent),
        child: Padding(
          key: body,
          padding: _replyPadding,
          child: GaiaAppearPart(child: GaiaMarkdown(text: text)),
        ),
      ),
      _under,
    ],
  );
}

class _Quote extends StatelessWidget {
  const _Quote(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(GaiaRadius.chip),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          Icon(Icons.format_quote, size: 12, color: accent),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: accent),
            ),
          ),
        ],
      ),
    );
  }
}

/// The side questions' panel, as GaiaBtwDock draws it.
class _SidePanel extends StatelessWidget {
  const _SidePanel({
    super.key,
    required this.sample,
    required this.maxHeight,
    required this.chrome,
    required this.cardShown,
    required this.dissolved,
    required this.viewKey,
    required this.cardKey,
    required this.questionKey,
    required this.answerKey,
    required this.vanishKey,
    required this.forking,
    required this.onFork,
  });

  final _Sample sample;
  final double maxHeight;

  /// How much of all but the card shows.
  final double chrome;
  final bool cardShown;

  /// Turned to particles, which are all that's left of it.
  final bool dissolved;
  final GlobalKey viewKey, cardKey, questionKey, answerKey;
  final GlobalKey<GaiaVanishState> vanishKey;
  final bool forking;
  final VoidCallback onFork;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final card = Container(
      key: cardKey,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: _tray,
        borderRadius: BorderRadius.circular(GaiaRadius.row),
        border: Border.all(color: _cardEdge),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          RepaintBoundary(
            key: questionKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [
                if (sample.quote case final quote?) _Quote(quote),
                Text(
                  sample.question,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: accent,
                  ),
                ),
              ],
            ),
          ),
          RepaintBoundary(
            key: answerKey,
            child: GaiaMarkdown(text: sample.answer),
          ),
        ],
      ),
    );
    return Container(
      constraints: BoxConstraints(maxHeight: maxHeight),
      decoration: BoxDecoration(
        color: gaiaFieldFill.withValues(alpha: chrome),
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(GaiaRadius.row),
        ),
        border: Border(
          top: BorderSide(color: accent.withValues(alpha: chrome), width: 2),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (sample.others.isNotEmpty)
            Opacity(
              opacity: chrome,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(6, 6, 6, 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (i, question) in [
                      sample.question,
                      ...sample.others,
                    ].indexed)
                      Container(
                        height: 32,
                        margin: const EdgeInsets.only(bottom: 2),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        alignment: Alignment.centerLeft,
                        decoration: BoxDecoration(
                          color: i == 0 ? accent.withValues(alpha: 0.16) : null,
                          borderRadius: BorderRadius.circular(GaiaRadius.chip),
                        ),
                        child: Text(
                          question,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            color: i == 0 ? Colors.white : GaiaInk.dim,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          Flexible(
            child: Opacity(
              opacity: cardShown ? 1 : 0,
              child: GaiaVanish(
                key: vanishKey,
                builder: (context, vanishing) => Opacity(
                  opacity: vanishing || dissolved ? 0 : 1,
                  child: ConstrainedBox(
                    key: viewKey,
                    constraints: const BoxConstraints(maxHeight: 420),
                    child: ScrollConfiguration(
                      behavior: ScrollConfiguration.of(
                        context,
                      ).copyWith(scrollbars: false),
                      child: GaiaScrollFade(
                        child: SingleChildScrollView(
                          padding: EdgeInsets.fromLTRB(
                            8,
                            sample.others.isEmpty ? 8 : 0,
                            8,
                            4,
                          ),
                          child: card,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Opacity(
            opacity: chrome,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 8, 8),
              child: Row(
                spacing: 6,
                children: [
                  Expanded(
                    child: Text(
                      forking ? 'Forking…' : 'Alt+F to fork · Esc to close',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: GaiaInk.faint,
                      ),
                    ),
                  ),
                  GaiaButton(
                    icon: Icons.call_split,
                    size: 28,
                    tooltip: 'Continue as a chat',
                    onPressed: forking ? null : onFork,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The chats, with the fork bracketed under its own once [forked]: [grown]
/// of its room and its line there, 0 to 1.
class _Sidebar extends StatelessWidget {
  const _Sidebar({
    required this.title,
    required this.forked,
    required this.grown,
  });

  final String title;
  final bool forked;
  final double grown;

  @override
  Widget build(BuildContext context) {
    Widget tile(String title, {bool selected = false}) => Container(
      height: 36,
      margin: const EdgeInsets.only(bottom: 2),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        color: selected ? GaiaInk.selected : null,
        borderRadius: BorderRadius.circular(GaiaRadius.row),
        border: Border.all(
          color: selected ? GaiaInk.hairline : Colors.transparent,
        ),
      ),
      child: Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: GaiaType.row.copyWith(
          color: selected ? Colors.white : GaiaInk.muted,
        ),
      ),
    );
    return Container(
      width: 220,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        border: Border(right: BorderSide(color: GaiaInk.hairline)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(10, 10, 10, 8),
            child: Text('Chats', style: GaiaType.heading),
          ),
          tile(title, selected: !forked),
          if (forked)
            ClipRect(
              child: Align(
                alignment: Alignment.topCenter,
                heightFactor: grown,
                child: CustomPaint(
                  painter: _BranchPainter(grown),
                  child: Padding(
                    padding: const EdgeInsets.only(left: 22),
                    child: Opacity(
                      opacity: grown,
                      child: tile('$title (btw)', selected: true),
                    ),
                  ),
                ),
              ),
            ),
          tile('Birthday dinner ideas'),
          tile('Sorting out the garage'),
          tile('Spanish practice'),
        ],
      ),
    );
  }
}

/// The line from a chat to its fork, [drawn] of the way there.
class _BranchPainter extends CustomPainter {
  const _BranchPainter(this.drawn);

  final double drawn;

  @override
  void paint(Canvas canvas, Size size) {
    const x = 12.0, radius = 6.0;
    final y = size.height - 2 - 18;
    final line =
        (Path()
              ..moveTo(x, 0)
              ..lineTo(x, y - radius)
              ..quadraticBezierTo(x, y, x + radius, y)
              ..lineTo(18, y))
            .computeMetrics()
            .single;
    canvas.drawPath(
      line.extractPath(0, line.length * drawn),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = Colors.white.withValues(alpha: 0.2),
    );
  }

  @override
  bool shouldRepaint(_BranchPainter oldDelegate) => drawn != oldDelegate.drawn;
}
