import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:voyager/features/gaia/companion/gaia_action_icon.dart';
import 'package:voyager/features/gaia/companion/gaia_button.dart';
import 'package:voyager/features/gaia/companion/gaia_markdown.dart';
import 'package:voyager/features/gaia/companion/gaia_orb.dart';
import 'package:voyager/features/gaia/companion/gaia_pinned_prompt.dart';
import 'package:voyager/features/gaia/companion/gaia_scroll_fade.dart';
import 'package:voyager/features/gaia/companion/gaia_style.dart';
import 'package:voyager/features/gaia/companion/gaia_text_field.dart';

part 'gaia_btw_fork_samples.dart';

/// How a side question forked into its own chat could get there.
enum GaiaBtwForkStyle {
  softFocus(
    'Soft focus',
    "The card's box lifts off as the question's bubble and is set down in "
        'its place, as its answer glides to the reply; the panel blurs a '
        'little, sinks a touch and fades. Where the question lands out of '
        'view, it goes there all the same.',
  ),
  landThenScroll(
    'Land, then scroll',
    'Soft focus, but where the question would land out of view, or half out '
        'of it, the new chat opens scrolled up to it, and once it has landed '
        'scrolls on down to its end.',
    reveals: true,
  ),
  openAtQuestion(
    'Open at the question',
    'Soft focus, but where the question would land out of view, or half out '
        'of it, the new chat opens with it in view and stays there, to read '
        'the answer from its start.',
    reveals: true,
  ),
  leaveAtSpeed(
    'Leave at speed',
    'Soft focus, but where the question lands out of view it speeds up as '
        'it goes rather than slowing, and leaves over the top without '
        'settling against it. Half out of view, it lands as Soft focus does.',
  ),
  dissolve(
    'Dissolve',
    'Soft focus, but where the question lands out of view it goes as far '
        'as the top of the chat, at its right, and blurs and fades there as '
        'the panel does, to say it is up there. Half out of view, it lands as '
        'Soft focus does.',
  );

  const GaiaBtwForkStyle(this.label, this.description, {this.reveals = false});

  final String label;
  final String description;

  /// The new chat opens scrolled so the question lands in full view.
  final bool reveals;
}

/// The fork's animation; after it, [GaiaBtwForkStyle.landThenScroll]'s
/// scroll.
const _duration = Duration(milliseconds: 720);
const _scrollDuration = Duration(milliseconds: 480);

/// How far the panel blurs as it goes, and a question as it dissolves.
const _blurSigma = 2.5;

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
    required this.card,
    required this.pair,
    required this.bubble,
    required this.question,
    required this.questionImage,
    required this.questionBy,
    required this.answer,
    required this.answerImage,
    required this.answerBy,
    required this.historyBy,
    required this.far,
    required this.questionWidth,
    required this.answerWidth,
    required this.replyWidth,
    required this.shift,
    required this.rest,
    required this.offView,
    required this.questionHidden,
    required this.fadedAbove,
    required this.fadedBelow,
    required this.opensAtAnswer,
  });

  final Size area;

  /// What shows of the card in the panel.
  final Rect card;

  /// The question and answer's rows in the new chat.
  final Rect pair;

  /// The question's bubble in the new chat.
  final Rect bubble;

  /// The card's question and answer, and how far each one's message starts
  /// from its own place, so its text starts on the card's.
  final Offset question, answer;
  final ui.Image questionImage, answerImage;
  final Offset questionBy, answerBy;

  /// How far down the history starts, to be where the old chat has it; null
  /// when that's too far to follow, and it fades across.
  final double? historyBy;

  /// The answer's message starts too far from the card's to follow, and
  /// [questionBy] and [answerBy] only drift it a little.
  final bool far;

  /// The widths the card's question and answer are laid out at, and the
  /// reply's text.
  final double questionWidth, answerWidth, replyWidth;

  /// How far down the new chat is, from where it opens at its end, as the
  /// question lands; and after, once scrolled.
  final double shift, rest;

  /// The question's bubble lands wholly above the chat's top.
  final bool offView;

  /// The card's question was scrolled out of the panel's view, and [question]
  /// is the view's top, where it fades in.
  final bool questionHidden;

  /// How much of the panel's scroll fades show over the card's top and
  /// bottom, 0 to 1, as [GaiaScrollFade] has them.
  final double fadedAbove, fadedBelow;

  /// The new chat opens at the lines the panel showed, so the answer's text
  /// hardly moves.
  final bool opensAtAnswer;

  void dispose() {
    questionImage.dispose();
    answerImage.dispose();
  }
}

class _GaiaBtwForkShowcaseState extends State<GaiaBtwForkShowcase>
    with TickerProviderStateMixin {
  late final _motion = AnimationController(vsync: this, duration: _duration);
  late final _scroll = AnimationController(
    vsync: this,
    duration: _scrollDuration,
  );
  var _sample = _samples.first;
  var _style = GaiaBtwForkStyle.dissolve;
  var _slower = 1;
  var _wait = const Duration(milliseconds: 150);
  var _branch = true;

  /// The panel and a dissolving question blur at full strength from the
  /// start, the blurred copy fading in over the sharp one, rather than the
  /// blur growing: Skia builds a GPU program per blur radius the first time
  /// it draws one, and a growing blur goes through a dozen, missing frames on
  /// the first fork.
  var _crossfade = true;

  /// The panel as the fork starts, its card gone: what [_crossfade] blurs,
  /// as the panel itself can't be drawn twice.
  ui.Image? _panelShot;

  /// The new chat opens at the lines the panel showed, so the answer's text
  /// glides across into it, however long it is.
  var _tooLong = _TooLong.openAt;

  var _phase = _Phase.open;

  /// Bumped by every play and reset, so one overtaken stops.
  var _run = 0;
  _Places? _places;

  final _area = GlobalKey();
  final _cardView = GlobalKey();
  final _card = GlobalKey();
  final _cardQuestion = GlobalKey();
  final _cardAnswer = GlobalKey();
  final _oldAnchor = GlobalKey();
  final _newAnchor = GlobalKey();
  final _pair = GlobalKey();
  final _bubble = GlobalKey();
  final _reply = GlobalKey();
  final _panel = GlobalKey();

  @override
  void dispose() {
    timeDilation = 1;
    _motion.dispose();
    _scroll.dispose();
    _places?.dispose();
    _panelShot?.dispose();
    super.dispose();
  }

  void _reset() {
    _run++;
    _motion.stop();
    _scroll.value = 0;
    final places = _places;
    final shot = _panelShot;
    setState(() {
      _places = null;
      _panelShot = null;
      _phase = _Phase.open;
    });
    // Still painted until the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      places?.dispose();
      shot?.dispose();
    });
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
    _motion.value = 0;
    _scroll.value = 0;
    // The new chat's laid out unseen first, to find where everything goes.
    setState(() => _phase = _Phase.running);
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || run != _run) return;
    final places = _measure();
    setState(() => _places = places);
    final motion = _motion.forward();
    if (_crossfade) {
      // Once the panel's drawn without its card, as it starts to go.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || run != _run) return;
      final shot =
          (_panel.currentContext!.findRenderObject()! as RenderRepaintBoundary)
              .toImageSync(pixelRatio: MediaQuery.devicePixelRatioOf(context));
      setState(() => _panelShot = shot);
    }
    await motion;
    if (!mounted || run != _run || places.rest == places.shift) return;
    await _scroll.forward();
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
    final view = _rect(_cardView);
    // Scrolled out of the panel's view above, the question starts at its
    // top, where its box does, rather than out of sight.
    final questionHidden = _rect(_cardQuestion).bottom <= view.top;
    final question = questionHidden
        ? Offset(_rect(_cardQuestion).left, view.top + 10)
        : _rect(_cardQuestion).topLeft;
    final answer = _rect(_cardAnswer).topLeft;
    // The new chat as it's laid out, at its end; for [_Sample.peek], down
    // so the question's half above the top, as a reply just too tall would
    // have it; and down again for its question to land in view, if the
    // style does that.
    final opens = _rect(_bubble);
    final peek = _sample.peek ? max(0.0, -opens.height / 2 - opens.top) : 0.0;
    final reveal = _style.reveals && opens.top + peek < 0
        ? _revealMargin - opens.top - peek
        : 0.0;
    var shift = peek + reveal;
    Rect fresh(GlobalKey key) => _rect(key).shift(Offset(0, shift));
    Offset answerTo() => answer - fresh(_reply).topLeft - _replyPadding.topLeft;
    bool tooFar(Offset by) => by.dy.abs() > area.height * 0.8;
    // Opening at the answer, whatever its length, the chat opens at the
    // lines the panel showed: no further up than its question in view, nor
    // further down than its end.
    final opensAtAnswer = _tooLong == _TooLong.openAt;
    if (opensAtAnswer) {
      shift += answerTo().dy.clamp(
        -shift,
        max(0.0, _revealMargin - fresh(_bubble).top),
      );
    }
    final bubble = fresh(_bubble);
    var questionBy = question - bubble.topLeft - _bubblePadding.topLeft;
    var answerBy = answerTo();
    // A long answer's start is far above where its chat opens: it fades
    // across about where it is, rather than rushing by.
    final far = tooFar(answerBy);
    final offView = bubble.bottom <= 0;
    if (far) {
      answerBy = Offset(answerBy.dx, 48);
      // Dissolving, the question still goes to the chat's top.
      if (!(offView && _style == GaiaBtwForkStyle.dissolve)) {
        questionBy = answerBy;
      }
    }
    final historyBy = _rect(_oldAnchor).top - fresh(_newAnchor).top;
    final card = _rect(_card);
    // How far it's scrolled from each end, past the view's padding.
    final scrolled = view.top + (_sample.others.isEmpty ? 8 : 0) - card.top;
    final unseen = card.bottom + 4 - view.bottom;
    return _Places(
      area: area,
      card: card.intersect(view),
      pair: fresh(_pair),
      bubble: bubble,
      question: question,
      questionImage: image(_cardQuestion),
      questionBy: questionBy,
      answer: answer,
      answerImage: image(_cardAnswer),
      answerBy: answerBy,
      historyBy: historyBy.abs() > area.height * 0.8 ? null : historyBy,
      far: far,
      questionWidth: _rect(_cardQuestion).width,
      answerWidth: _rect(_cardAnswer).width,
      replyWidth: _rect(_reply).width - _replyPadding.horizontal,
      shift: shift,
      rest: _style == GaiaBtwForkStyle.landThenScroll && !opensAtAnswer
          ? peek
          : shift,
      offView: offView,
      questionHidden: questionHidden,
      fadedAbove: (scrolled / kGaiaScrollFade).clamp(0.0, 1.0),
      fadedBelow: (unseen / kGaiaScrollFade).clamp(0.0, 1.0),
      opensAtAnswer: opensAtAnswer,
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
        animation: Listenable.merge([_motion, _scroll]),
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
          'Blur',
          const {true: 'Crossfade', false: 'Growing'},
          _crossfade,
          (crossfade) {
            setState(() => _crossfade = crossfade);
            unawaited(_replay());
          },
          _crossfade
              ? 'At full strength throughout, fading in under the sharp '
                    'copy: no GPU programs to build mid-motion.'
              : 'Growing to full strength: smoothest, but the first fork '
                    'after launch builds a GPU program per blur radius, and '
                    'misses frames.',
        ),
        choices(
          'Too-long answer',
          const {
            _TooLong.held: 'Held back',
            _TooLong.inPlace: 'In place',
            _TooLong.openAt: 'Open at the answer',
          },
          _tooLong,
          (tooLong) {
            setState(() => _tooLong = tooLong);
            unawaited(_replay());
          },
          switch (_tooLong) {
            _TooLong.held =>
              'Gone as the question lifts off; the new chat\'s comes in as '
                  'the question gets there.',
            _TooLong.inPlace =>
              'Crossing over midway, about where it was: it looks never '
                  'to go.',
            _TooLong.openAt =>
              'For every answer: the new chat opens at the lines you were '
                  'reading, and they glide across into it.',
          },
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
    // Laid out, not yet placed: the old chat and the panel still show.
    final started = running && places != null;
    final travel = _at(0, 1, GaiaMotion.travel);
    final follows = started && places.historyBy != null;
    final historyBy = follows ? places.historyBy! : 0.0;

    // The old chat: all of it fades, or only what came after the question,
    // the rest being the new chat's history where it was.
    final oldGone = started ? _at(0, 0.3) : 0.0;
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

    // Measured unmoved, then moved to where the question lands, and on from
    // there by the scroll after.
    final chatShift = !started
        ? 0.0
        : ui.lerpDouble(
            places.shift,
            places.rest,
            GaiaMotion.travel.transform(_scroll.value),
          )!;
    final fresh = !running
        ? null
        : KeyedSubtree(
            key: const ValueKey('new'),
            child: Opacity(
              opacity: started ? 1 : 0,
              child: Transform.translate(
                offset: Offset(0, chatShift),
                child: _Chat(
                  key: ValueKey((_run, 'new')),
                  width: size.width,
                  children: [
                    for (final (i, message)
                        in _sample.messages.take(_sample.copied).indexed)
                      Opacity(
                        opacity: follows ? 1 : _at(0.5, 1),
                        child: Transform.translate(
                          offset: Offset(0, historyBy * (1 - travel)),
                          child: KeyedSubtree(
                            key: i == _sample.copied - 1 ? _newAnchor : null,
                            child: _message(message, size.width),
                          ),
                        ),
                      ),
                    // What moves stands in for it until it's there.
                    Opacity(
                      key: _pair,
                      opacity: _motion.isCompleted ? 1 : 0,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _Prompt(
                            bubble: _bubble,
                            text: _sample.question,
                            quote: _sample.quote,
                          ),
                          _Reply(
                            body: _reply,
                            text: _sample.answer,
                            indent: _replyIndent(size.width),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );

    final panel = started && _motion.isCompleted
        ? null
        : Positioned(
            key: const ValueKey('panel'),
            left: _side,
            right: _side,
            bottom: 0,
            child: IgnorePointer(
              ignoring: _phase != _Phase.open,
              child: _leaving(
                started,
                RepaintBoundary(
                  key: _panel,
                  child: _SidePanel(
                    sample: _sample,
                    maxHeight: max(160, size.height - 24),
                    cardShown: !started,
                    viewKey: _cardView,
                    cardKey: _card,
                    questionKey: _cardQuestion,
                    answerKey: _cardAnswer,
                    // From the click until it's gone, not back to the hint
                    // once the fork's made.
                    forking: _phase != _Phase.open,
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
        ?fresh,
        ?panel,
        if (started && !_motion.isCompleted)
          ..._pressing(context, places, travel),
      ],
    );
  }

  /// The side questions' panel on its way out, once [started]: blurring a
  /// little, sinking a touch and fading.
  Widget _leaving(bool started, Widget panel) {
    if (!started) return panel;
    final gone = _at(0, 0.35, Curves.easeOut);
    final offset = Offset(0, GaiaMotion.lift * 0.5 * gone);
    if (_crossfade) {
      final shot = _panelShot;
      return Transform.translate(
        offset: offset,
        child: Stack(
          children: [
            // Kept in place, unseen, once its picture stands in for it.
            Opacity(opacity: shot == null ? 1 - gone : 0, child: panel),
            if (shot != null)
              Positioned.fill(
                child: _softFocus(
                  gone,
                  RawImage(image: shot, fit: BoxFit.fill),
                ),
              ),
          ],
        ),
      );
    }
    return Transform.translate(
      offset: offset,
      child: ImageFiltered(
        enabled: gone > 0,
        imageFilter: ui.ImageFilter.blur(
          sigmaX: _blurSigma * gone,
          sigmaY: _blurSigma * gone,
        ),
        child: Opacity(opacity: 1 - gone, child: panel),
      ),
    );
  }

  /// [child] going by [amount], 0 to 1: fading to `1 - amount`, as the
  /// growing blur does, as a copy blurred at [_blurSigma] fades in under it.
  /// The sharp copy's opacity keeps the two together at that, rather than
  /// both fading and the whole fading again. Drawn twice, so with no global
  /// keys.
  Widget _softFocus(double amount, Widget child) {
    final blurred = amount * (1 - amount);
    final sharp = (1 - amount - blurred) / (1 - blurred);
    return Stack(
      fit: StackFit.passthrough,
      children: [
        Opacity(
          opacity: blurred,
          child: ImageFiltered(
            imageFilter: ui.ImageFilter.blur(
              sigmaX: _blurSigma,
              sigmaY: _blurSigma,
            ),
            child: child,
          ),
        ),
        Opacity(opacity: sharp, child: child),
      ],
    );
  }

  /// The card on its way: its box lifting off as the question's bubble, its
  /// shadow under it, and set down in its place, as its answer glides to
  /// Gaia's reply. Each text is one copy, restyled and rewrapped as it goes;
  /// unless the answer has too far to go, and the two fade across.
  List<Widget> _pressing(BuildContext context, _Places places, double travel) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final live = !places.far;
    // The text moves for 560 ms on its curve; what's after is the shadow
    // going as it meets the surface.
    final moved = _at(0, 0.78, GaiaMotion.travel);
    // Where the question lands wholly out of view, as some styles take it:
    // speeding up as it goes; or going as far as the chat's top and
    // dissolving there, however far the answer has to go.
    final speeds =
        live && places.offView && _style == GaiaBtwForkStyle.leaveAtSpeed;
    final dissolves = places.offView && _style == GaiaBtwForkStyle.dissolve;
    final questionMoved = speeds ? _at(0, 0.78, Curves.easeInCubic) : moved;
    // Dissolving, it goes as far as the chat's top, its bubble against it,
    // to say it's up there.
    final questionBy = dissolves
        ? places.questionBy + Offset(0, places.bubble.top)
        : places.questionBy;
    final dissolved = dissolves ? _at(0.55, 0.9, Curves.easeOut) : 0.0;
    // Still drifting up into the top as it goes, rather than stopped at it.
    final drift = Offset(0, -_dissolveDrift * (dissolves ? _at(0.55, 0.9) : 0));
    Widget dissolving(Widget child) => dissolved <= 0
        ? child
        : _crossfade
        ? _softFocus(dissolved, child)
        : ImageFiltered(
            imageFilter: ui.ImageFilter.blur(
              sigmaX: _blurSigma * dissolved,
              sigmaY: _blurSigma * dissolved,
            ),
            child: Opacity(opacity: 1 - dissolved, child: child),
          );
    final target = places.pair.intersect(Offset.zero & places.area);
    final growing = Rect.lerp(places.card, target, moved)!;
    // Opening at the answer, its text hardly moves, so a growing box would
    // uncover the lines past the card's a line at a time: the box is the
    // chat's height throughout, and those lines fade in together.
    final spans = places.opensAtAnswer;
    final box = spans
        ? Rect.fromLTRB(
            growing.left,
            min(places.card.top, target.top),
            growing.right,
            max(places.card.bottom, target.bottom),
          )
        : growing;
    final beyond = spans ? _at(0.15, 0.6, Curves.easeOut) : 1.0;

    // One out before the other's in, never both at once.
    final fadeOut = 1 - _at(0.2, 0.42, Curves.easeIn);
    final fadeIn = _at(0.42, 0.65, Curves.easeOut);
    // Scrolled out of view, the question fades in as it sets off.
    final arriving = places.questionHidden ? _at(0, 0.2, Curves.easeOut) : 1.0;
    // A held back answer, out as the question lifts off, in as it gets there.
    final held = _tooLong == _TooLong.held;
    final answerOut = held ? 1 - _at(0, 0.2, Curves.easeIn) : fadeOut;
    final answerIn = held ? _at(0.55, 0.9, Curves.easeOut) : fadeIn;
    Widget was(
      ui.Image image,
      Offset from,
      Offset by, {
      double shown = 1,
      bool answer = false,
    }) {
      final at = from - by * moved - (answer ? box : growing).topLeft;
      return Positioned(
        left: at.dx,
        top: at.dy,
        child: Opacity(
          opacity: (answer ? answerOut : fadeOut) * shown,
          child: RawImage(
            image: image,
            scale: MediaQuery.devicePixelRatioOf(context),
          ),
        ),
      );
    }

    // At the rows' own width, so it wraps just as they do.
    Widget becomes(Offset by, {required bool answer}) {
      final at =
          places.pair.topLeft +
          by * (1 - moved) -
          (answer ? box : growing).topLeft;
      return Positioned(
        left: at.dx,
        top: at.dy,
        width: places.pair.width,
        child: Opacity(
          opacity: answer ? answerIn : fadeIn,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Both, for the answer to sit right under the question's row.
              Opacity(
                opacity: answer ? 0 : 1,
                // The card's box is the bubble.
                child: _Prompt(
                  text: _sample.question,
                  quote: _sample.quote,
                  filled: 0,
                ),
              ),
              if (answer)
                _Reply(
                  text: _sample.answer,
                  indent: _replyIndent(places.area.width),
                ),
            ],
          ),
        ),
      );
    }

    // How far off the surface the bubble is, 0 to 1: up as it sets off,
    // down by the time it lands, unless it dissolves, still up. It and its
    // text grow a touch with it.
    final lowered = dissolves ? 0.0 : _at(0.6, 0.78, Curves.easeIn);
    final lifted = _at(0, 0.2, Curves.easeOut) * (1 - lowered);
    final scale = 1 + 0.02 * lifted;
    // The shadow tightens and darkens as the bubble comes down, to a
    // contact shadow that goes as it meets the surface.
    final shadow = BoxShadow(
      color: Colors.black.withValues(
        alpha:
            _at(0, 0.2, Curves.easeOut) *
            (0.3 + 0.1 * lowered) *
            (dissolves ? 1 : 1 - _at(0.78, 0.88)),
      ),
      blurRadius: 4 + 16 * lifted,
      offset: Offset(0, 1.5 + 5 * lifted),
    );

    // The question as one text, from the card's look and width to the
    // bubble's, and from the card's left to the bubble's right.
    Widget liveQuestion() {
      final moved = questionMoved;
      final at = places.question - questionBy * moved + drift - growing.topLeft;
      final base = DefaultTextStyle.of(context).style;
      final style = TextStyle.lerp(
        base.merge(_cardQuestionStyle(accent)),
        base,
        moved,
      )!;
      // The font has no weights between regular and bold, so a lerped weight
      // would snap from one to the other in a frame. Its two faces share
      // their widths, so the bold fades out over the regular instead, both
      // wrapping alike.
      final side = Alignment(-1 + 2 * moved, -1);
      return Positioned(
        left: at.dx,
        top: at.dy,
        width: ui.lerpDouble(
          places.questionWidth,
          places.bubble.width - _bubblePadding.horizontal,
          moved,
        ),
        child: Transform.scale(
          scale: scale,
          child: dissolving(
            Opacity(
              opacity: arriving,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_sample.quote case final quote?) ...[
                    Align(alignment: side, child: _Quote(quote)),
                    SizedBox(height: ui.lerpDouble(8, 6, moved)),
                  ],
                  Align(
                    alignment: side,
                    child: Stack(
                      children: [
                        Text(
                          _sample.question,
                          style: style.copyWith(
                            fontWeight: base.fontWeight ?? FontWeight.w400,
                          ),
                        ),
                        Opacity(
                          opacity: 1 - moved,
                          child: Text(
                            _sample.question,
                            style: style.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    // The answer as one text, rewrapping from the card's width to the
    // reply's as it goes.
    Widget liveAnswer() {
      final at = places.answer - places.answerBy * moved - box.topLeft;
      return Positioned(
        left: at.dx,
        top: at.dy,
        width: ui.lerpDouble(places.answerWidth, places.replyWidth, moved),
        child: GaiaMarkdown(text: _sample.answer),
      );
    }

    final question = live || dissolves
        ? [liveQuestion()]
        : [
            was(
              places.questionImage,
              places.question,
              places.questionBy,
              shown: arriving,
            ),
            becomes(places.questionBy, answer: false),
          ];
    final answer = live
        ? [liveAnswer()]
        : [
            was(
              places.answerImage,
              places.answer,
              places.answerBy,
              answer: true,
            ),
            becomes(places.answerBy, answer: true),
          ];
    // What the box cuts off fades out at its edges midway, and not at all
    // where it starts or lands.
    final soft = spans
        ? 0.0
        : min(0.5, 18 / max(box.height, 1)) * 4 * moved * (1 - moved);
    // Scrolled, the panel fades the card's edges; they go as it lifts off,
    // rather than at once.
    final leaving = 1 - _at(0, 0.3, Curves.easeOut);
    Widget edged(Widget child, {required double height, double soft = 0}) {
      final fade = min(0.5, kGaiaScrollFade / max(height, 1)) * leaving;
      final above = max(soft, fade * places.fadedAbove);
      final below = max(soft, fade * places.fadedBelow);
      if (above <= 0 && below <= 0) return child;
      return ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (bounds) => LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: const [
            Colors.transparent,
            Colors.white,
            Colors.white,
            Colors.transparent,
          ],
          stops: [0, above, 1 - below, 1],
        ).createShader(bounds),
        child: child,
      );
    }

    // Where the card's box goes: its question's bubble, or, too far to
    // follow, where its text goes, fading as it gets there.
    final bubbleTo = live || dissolves
        ? places.bubble.shift(places.questionBy - questionBy)
        : (places.question - places.questionBy - _bubblePadding.topLeft) &
              places.bubble.size;
    final shade = ((questionMoved - 0.1) / 0.75).clamp(0.0, 1.0);
    final bubbleRect = Rect.lerp(
      places.card,
      bubbleTo,
      questionMoved,
    )!.shift(drift);
    // Dissolving, it's solid, for crossing the answer on its way up.
    final fill = Color.lerp(
      _tray,
      gaiaPromptColor(theme).withValues(alpha: dissolves ? 1 : 0.92),
      shade,
    )!;
    Widget bubble(
      String key, {
      double shown = 1,
      bool edge = true,
      double shadowed = 1,
    }) => Positioned.fromRect(
      key: ValueKey(key),
      rect: bubbleRect,
      child: Opacity(
        opacity: live || dissolves ? 1 : 1 - _at(0.4, 0.8),
        child: Transform.scale(
          scale: scale,
          child: dissolving(
            edged(
              height: bubbleRect.height,
              DecoratedBox(
                decoration: BoxDecoration(
                  color: fill.withValues(alpha: fill.a * shown),
                  borderRadius: BorderRadius.circular(
                    ui.lerpDouble(
                      GaiaRadius.row,
                      GaiaRadius.panel,
                      questionMoved,
                    )!,
                  ),
                  border: edge
                      ? Border.all(
                          color: _cardEdge.withValues(
                            alpha: 1 - (questionMoved / 0.5).clamp(0.0, 1.0),
                          ),
                        )
                      : null,
                  boxShadow: [
                    if (shadow.color.a * shadowed > 0)
                      shadow.copyWith(
                        color: shadow.color.withValues(
                          alpha: shadow.color.a * shadowed,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    // Past the card's top and bottom, faded by [beyond]; just inside them,
    // the panel's own scroll fades, going as it lifts off, as [edged] has
    // them.
    Widget pastCard(Widget child) {
      if (beyond >= 1) return child;
      final h = max(box.height, 1.0);
      final top = ((places.card.top - box.top) / h).clamp(0.0, 1.0);
      final bottom = ((places.card.bottom - box.top) / h).clamp(top, 1.0);
      final fade = min(kGaiaScrollFade, places.card.height / 2) / h;
      final dim = Colors.white.withValues(alpha: beyond);
      // [shown] of the way from opaque to the panel's full fade, never under
      // what's past the card.
      List<Color> edge(List<Color> colors, double shown) => [
        for (final color in colors)
          Colors.white.withValues(
            alpha: max(beyond, 1 - shown * leaving * (1 - color.a)),
          ),
      ];
      final above = gaiaFade(Colors.white, clear: top, full: top + fade);
      final below = gaiaFade(Colors.white, clear: bottom, full: bottom - fade);
      return ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (bounds) => LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            dim,
            dim,
            ...edge(above.colors, places.fadedAbove),
            ...edge(below.colors, places.fadedBelow),
            dim,
            dim,
          ],
          stops: [0, top, ...above.stops, ...below.stops, bottom, 1],
        ).createShader(bounds),
        child: child,
      );
    }

    // The question in the growing box, even opening at the answer: the box
    // the chat's height would uncover what was scrolled out of the card.
    Widget layer(String key, List<Widget> children, {bool answer = false}) =>
        Positioned.fromRect(
          key: ValueKey(key),
          rect: answer ? box : growing,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(GaiaRadius.row * (1 - travel)),
            // Spanning, the card's edges are [pastCard]'s, not the box's.
            child: answer && spans
                ? pastCard(Stack(clipBehavior: Clip.none, children: children))
                : edged(
                    Stack(clipBehavior: Clip.none, children: children),
                    height: (answer ? box : growing).height,
                    soft: soft,
                  ),
          ),
        );

    if (!dissolves) {
      return [
        bubble('bubble'),
        if (spans) ...[
          layer('answer', answer, answer: true),
          layer('question', question),
        ] else
          layer('texts', [...question, ...answer]),
      ];
    }
    // Dissolving, the bubble crosses the answer: it starts under it, as the
    // card's box, and comes over it as it lifts off.
    final over = _at(0.1, 0.3);
    return [
      if (over < 1) bubble('under', shadowed: 1 - over),
      layer('answer', answer, answer: true),
      bubble('over', shown: over, edge: false, shadowed: over),
      layer('question', question),
    ];
  }

  Widget _message(_Message message, double width) => message.mine
      ? _Prompt(text: message.text)
      : _Reply(text: message.text, indent: _replyIndent(width));
}

/// The stage's, as the chat has them.
const _side = 16.0;

/// Room kept over the question, where the new chat opens scrolled to it.
const _revealMargin = 12.0;

/// What a fork does with an answer too long for its text to follow.
enum _TooLong { held, inPlace, openAt }

/// How far [GaiaBtwForkStyle.dissolve]'s question drifts on into the chat's
/// top as it goes.
const _dissolveDrift = 12.0;

const _bubblePadding = EdgeInsets.symmetric(horizontal: 12, vertical: 8);
const _replyPadding = EdgeInsets.fromLTRB(12, 8, 12, 4);
const _tray = Color(0xFF1C1C1F);
const _cardEdge = Color(0xFF3F3F46);

/// The card's question, as the panel shows it.
TextStyle _cardQuestionStyle(Color accent) =>
    TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: accent);

/// Under each message: its hover icons' room.
const _under = SizedBox(height: 4 + kGaiaActionIconExtent + 8);

double _gutter(double width) => max(16.0, (width - 860) / 2);

/// What a reply keeps clear for the orb, where the gutter doesn't.
double _replyIndent(double width) =>
    max(0.0, 16 + kGaiaOrbSize + 10 - _gutter(width) - _bubblePadding.left);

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
          child: GaiaMarkdown(text: text),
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
    required this.sample,
    required this.maxHeight,
    required this.cardShown,
    required this.viewKey,
    required this.cardKey,
    required this.questionKey,
    required this.answerKey,
    required this.forking,
    required this.onFork,
  });

  final _Sample sample;
  final double maxHeight;
  final bool cardShown;
  final GlobalKey viewKey, cardKey, questionKey, answerKey;

  /// Says so instead of the keys, once the fork's under way.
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
                Text(sample.question, style: _cardQuestionStyle(accent)),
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
        color: gaiaFieldFill,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(GaiaRadius.row),
        ),
        border: Border(top: BorderSide(color: accent, width: 2)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (sample.others.isNotEmpty)
            Padding(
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
          Flexible(
            child: Opacity(
              opacity: cardShown ? 1 : 0,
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
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 8, 8),
            child: Row(
              spacing: 6,
              children: [
                Expanded(
                  child: Text(
                    forking ? 'Forking…' : 'Alt+F to fork · Esc to close',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11, color: GaiaInk.faint),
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
