import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/features/gaia/companion/gaia_markdown.dart';
import 'package:voyager/features/gaia/companion/gaia_pinned_prompt.dart';
import 'package:voyager/features/gaia/companion/gaia_scroll_fade.dart';
import 'package:voyager/features/gaia/companion/gaia_style.dart';
import 'package:voyager/features/gaia/companion/gaia_text_field.dart';

/// A side question forked into its own chat, flying there
/// (GaiaBtwForkShowcase's Dissolve, with its blur crossfading, opening at the
/// answer): the card's box lifts off as the question's bubble and is set down
/// in its place, as its answer glides to the reply, the new chat opened at the
/// lines the panel showed; the panel blurs a little, sinks a touch and fades.
/// Where the question lands wholly out of view it goes as far as the chat's
/// top and dissolves there.
const kGaiaBtwForkDuration = Duration(milliseconds: 720);

/// The side questions' panel as a fork starts, in global coordinates: what
/// GaiaBtwDock showed, and the lines of its card. Its pictures are the
/// receiver's to [dispose].
class GaiaBtwForkCard {
  GaiaBtwForkCard({
    required this.panel,
    required this.panelImage,
    required this.view,
    required this.card,
    required this.question,
    required this.questionImage,
    required this.answer,
    required this.answerImage,
    required this.fadedAbove,
    required this.fadedBelow,
  });

  /// The panel, and the scrolling view its card is in.
  final Rect panel, view;
  final ui.Image panelImage;

  /// The card, and its question (with any quotes) and answer.
  final Rect card, question, answer;
  final ui.Image questionImage, answerImage;

  /// How much of the view's scroll fades show over its top and bottom, 0 to
  /// 1, as [GaiaScrollFade] has them.
  final double fadedAbove, fadedBelow;

  void dispose() {
    panelImage.dispose();
    questionImage.dispose();
    answerImage.dispose();
  }
}

/// What flies a fork into the chat: the chat's message list.
abstract interface class GaiaBtwForkLander {
  /// Covers the chat with what it shows, runs [fork], and flies [card] into
  /// the chat it opens. Done once [fork] is, and the chat's there or it
  /// isn't; [card] is the lander's from here.
  Future<void> land(
    GaiaBtw btw,
    GaiaBtwForkCard card,
    Future<void> Function() fork,
  );

  /// Draws a flight unseen once ([GaiaBtwForkWarmUp]), with [btw]'s
  /// question and answer, unless one's been drawn already.
  void warmUp(GaiaBtw btw);
}

/// Each controller's lander, while its chat is shown.
final gaiaBtwForkLanders = Expando<GaiaBtwForkLander>('btw fork landers');

/// The chat's paddings, as its message views have them.
const _bubblePadding = EdgeInsets.symmetric(horizontal: 12, vertical: 8);
const _replyPadding = EdgeInsets.fromLTRB(12, 8, 12, 4);

/// The answer's card, as GaiaBtwDock draws it.
const _tray = Color(0xFF1C1C1F);
const _cardEdge = Color(0xFF3F3F46);

/// How far the panel blurs as it goes, and a question as it dissolves.
const _blurSigma = 2.5;

/// How far a dissolving question drifts on into the chat's top as it goes.
const _dissolveDrift = 12.0;

/// Where everything is as the flight starts, in the chat's box.
class GaiaBtwForkPlaces {
  GaiaBtwForkPlaces._({
    required this.area,
    required this.panel,
    required this.view,
    required this.card,
    required this.pair,
    required this.bubble,
    required this.reply,
    required this.question,
    required this.questionBy,
    required this.answer,
    required this.answerBy,
    required this.far,
    required this.questionWidth,
    required this.answerWidth,
    required this.replyWidth,
    required this.offView,
    required this.questionHidden,
  });

  /// From [card], laid over a chat of [area], whose question's [bubble] and
  /// reply's [reply] (its padding and all) are where they land; [local]
  /// takes a global point into the chat.
  factory GaiaBtwForkPlaces.measure(
    GaiaBtwForkCard card, {
    required Offset Function(Offset global) local,
    required Size area,
    required Rect bubble,
    required Rect reply,
  }) {
    Rect at(Rect global) => local(global.topLeft) & global.size;
    final view = at(card.view);
    final cardQuestion = at(card.question);
    final answer = at(card.answer).topLeft;
    // Scrolled out of the panel's view above, the question starts at its
    // top, where its box does, rather than out of sight.
    final questionHidden = cardQuestion.bottom <= view.top;
    final question = questionHidden
        ? Offset(cardQuestion.left, view.top + 10)
        : cardQuestion.topLeft;
    var questionBy = question - bubble.topLeft - _bubblePadding.topLeft;
    var answerBy = answer - reply.topLeft - _replyPadding.topLeft;
    final offView = bubble.bottom <= 0;
    // Opened at the answer as far as it goes, its start may still be far
    // from the card's: it fades across about where it is, rather than
    // rushing by. The question too, unless it's going to the chat's top.
    final far = answerBy.dy.abs() > area.height * 0.8;
    if (far) {
      answerBy = Offset(answerBy.dx, 48);
      if (!offView) questionBy = answerBy;
    }
    return GaiaBtwForkPlaces._(
      area: area,
      panel: at(card.panel),
      view: view,
      card: at(card.card).intersect(view),
      pair: bubble.expandToInclude(reply),
      bubble: bubble,
      reply: reply,
      question: question,
      questionBy: questionBy,
      answer: answer,
      answerBy: answerBy,
      far: far,
      questionWidth: cardQuestion.width,
      answerWidth: card.answer.width,
      replyWidth: reply.width - _replyPadding.horizontal,
      offView: offView,
      questionHidden: questionHidden,
    );
  }

  /// As these, but landing [by] further: the chat moved under the flight.
  GaiaBtwForkPlaces shifted(Offset by) => GaiaBtwForkPlaces._(
    area: area,
    panel: panel,
    view: view,
    card: card,
    pair: pair.shift(by),
    bubble: bubble.shift(by),
    reply: reply.shift(by),
    question: question,
    questionBy: questionBy - by,
    answer: answer,
    answerBy: answerBy - by,
    far: far,
    questionWidth: questionWidth,
    answerWidth: answerWidth,
    replyWidth: replyWidth,
    offView: offView,
    questionHidden: questionHidden,
  );

  final Size area;

  /// The panel, and its card's view.
  final Rect panel, view;

  /// What shows of the card in the panel.
  final Rect card;

  /// The question's bubble and the reply together in the new chat, the
  /// bubble, and the reply, its padding and all.
  final Rect pair, bubble, reply;

  /// The card's question and answer, and how far each one's message starts
  /// from its own place, so its text starts on the card's.
  final Offset question, questionBy, answer, answerBy;

  /// The answer's message starts too far from the card's to follow, and
  /// [questionBy] and [answerBy] only drift it a little.
  final bool far;

  /// The widths the card's question and answer are laid out at, and the
  /// reply's text.
  final double questionWidth, answerWidth, replyWidth;

  /// The question's bubble lands wholly above the chat's top.
  final bool offView;

  /// The card's question was scrolled out of the panel's view, and
  /// [question] is the view's top, where it fades in.
  final bool questionHidden;
}

/// [child] going by [amount], 0 to 1: fading to `1 - amount`, as a copy
/// blurred at [_blurSigma] fades in under it. At full strength throughout,
/// so no GPU program is built per blur radius mid-motion. The sharp copy's
/// opacity keeps the two together at `1 - amount`. Drawn twice, so with no
/// global keys.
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

/// How far the question and answer have moved at [t] of the flight, 0 to 1:
/// the history around them moves with them, so it isn't left to catch up.
double gaiaBtwForkMoved(double t) =>
    _travel.transform((t / 0.78).clamp(0.0, 1.0));

/// [GaiaMotion.travel], solved exactly. [Cubic] stops within 0.001 of the
/// time, which over the couple of hundred pixels the chat moves puts each
/// frame's step up to half a pixel off the next: a stutter, at a full frame
/// rate.
const _travel = _ExactCubic(GaiaMotion.travel);

class _ExactCubic extends Curve {
  const _ExactCubic(this.cubic);

  final Cubic cubic;

  static double _along(double a, double b, double m) =>
      3 * a * (1 - m) * (1 - m) * m + 3 * b * (1 - m) * m * m + m * m * m;

  @override
  double transformInternal(double t) {
    // Its x only rises with m, so halving finds it: 30 times is to 1e-9.
    var start = 0.0;
    var end = 1.0;
    for (var i = 0; i < 30; i++) {
      final mid = (start + end) / 2;
      if (_along(cubic.a, cubic.c, mid) < t) {
        start = mid;
      } else {
        end = mid;
      }
    }
    return _along(cubic.b, cubic.d, (start + end) / 2);
  }
}

/// How far the panel has gone at [t] of the flight, 0 to 1: what the chat's
/// fades at its edges come in by, as it goes.
double gaiaBtwForkPanelGone(double t) =>
    Curves.easeOut.transform((t / 0.35).clamp(0.0, 1.0));

/// All of a box below [top], or all of it while null.
class _Below extends CustomClipper<Rect> {
  const _Below(this.top);

  final double? top;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(0, min(top ?? 0, size.height), size.width, size.height);

  @override
  bool shouldReclip(_Below oldClipper) => top != oldClipper.top;
}

/// Only [rect] of a box.
class _Within extends CustomClipper<Rect> {
  const _Within(this.rect);

  final Rect rect;

  @override
  Rect getClip(Size size) => rect;

  @override
  bool shouldReclip(_Within oldClipper) => rect != oldClipper.rect;
}

/// The flight over the chat, at [motion]'s value: the old chat's picture
/// [oldChat] going, [historyBy] up with the history it shares unless null,
/// the panel leaving and the card on its way; before [places] are known,
/// the old chat and the panel as they were.
class GaiaBtwForkFlight extends StatelessWidget {
  const GaiaBtwForkFlight({
    super.key,
    required this.motion,
    required this.card,
    required this.panel,
    required this.oldChat,
    required this.places,
    required this.historyBy,
    required this.oldShared,
    required this.oldPinned,
    required this.btw,
  });

  final Animation<double> motion;
  final GaiaBtwForkCard card;

  /// The panel and its card's view, in the chat's box.
  final ({Rect panel, Rect view}) panel;
  final ui.Image oldChat;
  final GaiaBtwForkPlaces? places;
  final double? historyBy;

  /// How far down [oldChat] the history the fork copies goes: only what's
  /// below is shown of it as the history follows, which the chat shows
  /// itself, as two copies a pixel or two apart would read as blurred.
  final double? oldShared;

  /// Where [oldChat] had its pinned prompt, if it had one: it fades out in
  /// place, as the history it was over goes.
  final Rect? oldPinned;
  final GaiaBtw btw;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: motion,
    // Built once rather than each frame: as it flies it only rewraps.
    child: GaiaMarkdown(text: btw.answer),
    builder: (context, answerText) {
      final places = this.places;
      final t = places == null ? 0.0 : motion.value;
      final moved = gaiaBtwForkMoved(t);
      final dpr = MediaQuery.devicePixelRatioOf(context);
      return Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: Opacity(
              opacity: 1 - _at(t, 0, 0.3),
              child: Transform.translate(
                offset: Offset(0, -(historyBy ?? 0) * moved),
                child: ClipRect(
                  clipper: _Below(
                    places != null && historyBy != null ? oldShared : null,
                  ),
                  child: RawImage(
                    image: oldChat,
                    scale: dpr,
                    alignment: Alignment.topLeft,
                    fit: BoxFit.none,
                  ),
                ),
              ),
            ),
          ),
          if (places != null && oldPinned != null)
            Positioned.fill(
              child: Opacity(
                opacity: 1 - _at(t, 0, 0.3),
                child: ClipRect(
                  clipper: _Within(oldPinned!),
                  child: RawImage(
                    image: oldChat,
                    scale: dpr,
                    alignment: Alignment.topLeft,
                    fit: BoxFit.none,
                  ),
                ),
              ),
            ),
          ..._leaving(context, t, flying: places != null),
          if (places != null && t < 1)
            ..._pressing(context, places, t, answerText!),
        ],
      );
    },
  );

  /// How far through [from] to [to] of the flight [t] is, on [curve].
  static double _at(
    double t,
    double from,
    double to, [
    Curve curve = Curves.linear,
  ]) => curve.transform(((t - from) / (to - from)).clamp(0.0, 1.0));

  /// The panel as it was, and the chat fading into it over its top; once
  /// [flying], its card gone, and going, blurring a little, sinking a touch
  /// and fading.
  List<Widget> _leaving(
    BuildContext context,
    double t, {
    required bool flying,
  }) {
    final gone = gaiaBtwForkPanelGone(t);
    if (gone >= 1) return const [];
    final shift = Offset(0, GaiaMotion.lift * 0.5 * gone);
    final rect = panel.panel.shift(shift);
    final (:colors, :stops) = gaiaFade(
      Theme.of(context).scaffoldBackgroundColor,
      clear: 0,
      full: 1,
    );
    final shot = Stack(
      fit: StackFit.expand,
      children: [
        RawImage(image: card.panelImage, fit: BoxFit.fill),
        // The view's fill, behind its card, which flies.
        if (flying)
          Positioned.fromRect(
            rect: panel.view.shift(-panel.panel.topLeft),
            child: const ColoredBox(color: gaiaFieldFill),
          ),
      ],
    );
    return [
      Positioned(
        left: rect.left,
        top: rect.top - kGaiaChatFade,
        width: rect.width,
        height: kGaiaChatFade,
        child: Opacity(
          opacity: 1 - gone,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: colors,
                stops: stops,
              ),
            ),
          ),
        ),
      ),
      Positioned.fromRect(
        rect: rect,
        child: gone <= 0 ? shot : _softFocus(gone, shot),
      ),
    ];
  }

  /// The card on its way: its box lifting off as the question's bubble, its
  /// shadow under it, and set down in its place, as its answer glides to
  /// Gaia's reply. Each text is one copy, restyled and rewrapped as it goes;
  /// unless the answer has too far to go, and the two fade across.
  List<Widget> _pressing(
    BuildContext context,
    GaiaBtwForkPlaces places,
    double t,
    Widget answerText,
  ) {
    double at(double from, double to, [Curve curve = Curves.linear]) =>
        _at(t, from, to, curve);
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final live = !places.far;
    final travel = at(0, 1, GaiaMotion.travel);
    // The text moves for 560 ms on its curve; what's after is the shadow
    // going as it meets the surface.
    final moved = gaiaBtwForkMoved(t);
    // Landing wholly out of view, the question goes as far as the chat's
    // top, its bubble against it, and dissolves there, to say it's up there.
    final dissolves = places.offView;
    final questionBy = dissolves
        ? places.questionBy + Offset(0, places.bubble.top)
        : places.questionBy;
    final dissolved = dissolves ? at(0.55, 0.9, Curves.easeOut) : 0.0;
    // Still drifting up into the top as it goes, rather than stopped at it.
    final drift = Offset(0, -_dissolveDrift * (dissolves ? at(0.55, 0.9) : 0));
    Widget dissolving(Widget child) =>
        dissolved <= 0 ? child : _softFocus(dissolved, child);
    final target = places.pair.intersect(Offset.zero & places.area);
    final growing = Rect.lerp(places.card, target, moved)!;
    // Opening at the answer, its text hardly moves, so a growing box would
    // uncover the lines past the card's a line at a time: the answer's box
    // is the chat's height throughout, and those lines fade in together.
    final box = Rect.fromLTRB(
      growing.left,
      min(places.card.top, target.top),
      growing.right,
      max(places.card.bottom, target.bottom),
    );
    final beyond = at(0.15, 0.6, Curves.easeOut);

    // One out before the other's in, never both at once.
    final fadeOut = 1 - at(0.2, 0.42, Curves.easeIn);
    final fadeIn = at(0.42, 0.65, Curves.easeOut);
    // Scrolled out of view, the question fades in as it sets off.
    final arriving = places.questionHidden ? at(0, 0.2, Curves.easeOut) : 1.0;
    Widget was(
      ui.Image image,
      Offset from,
      Offset by, {
      double shown = 1,
      bool answer = false,
    }) {
      final place = from - by * moved - (answer ? box : growing).topLeft;
      return Positioned(
        left: place.dx,
        top: place.dy,
        child: Opacity(
          opacity: fadeOut * shown,
          child: RawImage(image: image, scale: dpr),
        ),
      );
    }

    // Where they land, faded in: the bubble's text, the card's box being
    // the bubble, and the reply, its backdrop and all.
    Widget becomes(Offset by, {required bool answer}) {
      final land = answer
          ? places.reply.topLeft
          : places.bubble.topLeft + _bubblePadding.topLeft;
      final place = land + by * (1 - moved) - (answer ? box : growing).topLeft;
      return Positioned(
        left: place.dx,
        top: place.dy,
        width: answer
            ? places.reply.width
            : places.bubble.width - _bubblePadding.horizontal,
        child: Opacity(
          opacity: fadeIn,
          child: answer
              ? _replyBackdrop(context, 1, answerText)
              : _question(context, accent, 1),
        ),
      );
    }

    // How far off the surface the bubble is, 0 to 1: up as it sets off,
    // down by the time it lands, unless it dissolves, still up. It and its
    // text grow a touch with it.
    final lowered = dissolves ? 0.0 : at(0.6, 0.78, Curves.easeIn);
    final lifted = at(0, 0.2, Curves.easeOut) * (1 - lowered);
    final scale = 1 + 0.02 * lifted;
    // The shadow tightens and darkens as the bubble comes down, to a
    // contact shadow that goes as it meets the surface.
    final shadow = BoxShadow(
      color: Colors.black.withValues(
        alpha:
            at(0, 0.2, Curves.easeOut) *
            (0.3 + 0.1 * lowered) *
            (dissolves ? 1 : 1 - at(0.78, 0.88)),
      ),
      blurRadius: 4 + 16 * lifted,
      offset: Offset(0, 1.5 + 5 * lifted),
    );

    // The question as one text, from the card's look and width to the
    // bubble's, and from the card's left to the bubble's right.
    Widget liveQuestion() {
      final place =
          places.question - questionBy * moved + drift - growing.topLeft;
      return Positioned(
        left: place.dx,
        top: place.dy,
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
              child: _question(context, accent, moved),
            ),
          ),
        ),
      );
    }

    // The answer as one text, rewrapping from the card's width to the
    // reply's as it goes, its backdrop coming in under it.
    Widget liveAnswer() {
      final place = places.answer - places.answerBy * moved - box.topLeft;
      return Positioned(
        left: place.dx - _replyPadding.left,
        top: place.dy - _replyPadding.top,
        width:
            ui.lerpDouble(places.answerWidth, places.replyWidth, moved)! +
            _replyPadding.horizontal,
        child: _replyBackdrop(context, moved, answerText),
      );
    }

    final question = live || dissolves
        ? [liveQuestion()]
        : [
            was(
              card.questionImage,
              places.question,
              places.questionBy,
              shown: arriving,
            ),
            becomes(places.questionBy, answer: false),
          ];
    final answer = live
        ? [liveAnswer()]
        : [
            was(card.answerImage, places.answer, places.answerBy, answer: true),
            becomes(places.answerBy, answer: true),
          ];
    // Scrolled, the panel fades the card's edges; they go as it lifts off,
    // rather than at once.
    final leaving = 1 - at(0, 0.3, Curves.easeOut);
    final fadedAbove = card.fadedAbove;
    final fadedBelow = card.fadedBelow;
    Widget edged(Widget child, {required double height}) {
      final fade = min(0.5, kGaiaScrollFade / max(height, 1)) * leaving;
      final above = fade * fadedAbove;
      final below = fade * fadedBelow;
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
    final shade = ((moved - 0.1) / 0.75).clamp(0.0, 1.0);
    final bubbleRect = Rect.lerp(places.card, bubbleTo, moved)!.shift(drift);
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
        opacity: live || dissolves ? 1 : 1 - at(0.4, 0.8),
        child: Transform.scale(
          scale: scale,
          child: dissolving(
            edged(
              height: bubbleRect.height,
              DecoratedBox(
                decoration: BoxDecoration(
                  color: fill.withValues(alpha: fill.a * shown),
                  borderRadius: BorderRadius.circular(
                    ui.lerpDouble(GaiaRadius.row, GaiaRadius.panel, moved)!,
                  ),
                  border: edge
                      ? Border.all(
                          color: _cardEdge.withValues(
                            alpha: 1 - (moved / 0.5).clamp(0.0, 1.0),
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
    // the panel's own scroll fades, going as it lifts off.
    Widget pastCard(Widget child) {
      if (beyond >= 1) return child;
      final h = max(box.height, 1.0);
      final top = ((places.card.top - box.top) / h).clamp(0.0, 1.0);
      final bottom = ((places.card.bottom - box.top) / h).clamp(top, 1.0);
      final fade = min(kGaiaScrollFade, places.card.height / 2) / h;
      final dim = Colors.white.withValues(alpha: beyond);
      // [shown] of the way from opaque to the panel's full fade, never
      // under what's past the card.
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
            ...edge(above.colors, fadedAbove),
            ...edge(below.colors, fadedBelow),
            dim,
            dim,
          ],
          stops: [0, top, ...above.stops, ...below.stops, bottom, 1],
        ).createShader(bounds),
        child: child,
      );
    }

    // The answer in the box the chat's height, the question in the growing
    // one: the taller box would uncover what was scrolled out of the card.
    Widget layer(String key, List<Widget> children, {bool answer = false}) {
      final rect = answer ? box : growing;
      final stack = Stack(clipBehavior: Clip.none, children: children);
      return Positioned.fromRect(
        key: ValueKey(key),
        rect: rect,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(GaiaRadius.row * (1 - travel)),
          child: answer ? pastCard(stack) : edged(stack, height: rect.height),
        ),
      );
    }

    if (!dissolves) {
      return [
        bubble('bubble'),
        layer('answer', answer, answer: true),
        layer('question', question),
      ];
    }
    // Dissolving, the bubble crosses the answer: it starts under it, as the
    // card's box, and comes over it as it lifts off.
    final over = at(0.1, 0.3);
    return [
      if (over < 1) bubble('under', shadowed: 1 - over),
      layer('answer', answer, answer: true),
      bubble('over', shown: over, edge: false, shadowed: over),
      layer('question', question),
    ];
  }

  /// The question's quotes and text, from the card's look at 0 to the
  /// bubble's at 1, [moved] of the way; at the left on the card, at the
  /// right in the bubble.
  Widget _question(BuildContext context, Color accent, double moved) {
    final base = DefaultTextStyle.of(context).style;
    final style = TextStyle.lerp(
      base.merge(
        TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: accent),
      ),
      base,
      moved,
    )!;
    final side = Alignment(-1 + 2 * moved, -1);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final quote in btw.quotes) ...[
          Align(
            alignment: side,
            child: _QuoteChip(label: quote.label, solid: moved),
          ),
          SizedBox(height: ui.lerpDouble(8, 6, moved)),
        ],
        Align(
          alignment: side,
          // The font has no weights between regular and bold, so a lerped
          // weight would snap from one to the other in a frame. Its two faces
          // share their widths, so the bold fades out over the regular
          // instead, both wrapping alike.
          child: Stack(
            children: [
              Text(
                btw.question,
                style: style.copyWith(
                  fontWeight: base.fontWeight ?? FontWeight.w400,
                ),
              ),
              Opacity(
                opacity: 1 - moved,
                child: Text(
                  btw.question,
                  style: style.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// Gaia's reply's backdrop behind [child], [shown] of it, as the chat has
  /// it: the chat's own background, nearly opaque.
  static Widget _replyBackdrop(
    BuildContext context,
    double shown,
    Widget child,
  ) => DecoratedBox(
    decoration: BoxDecoration(
      color: Theme.of(
        context,
      ).scaffoldBackgroundColor.withValues(alpha: 0.92 * shown),
      borderRadius: BorderRadius.circular(GaiaRadius.panel),
    ),
    child: Padding(padding: _replyPadding, child: child),
  );
}

/// A fork's flight drawn through its stages once, unseen, each stage
/// pictured off screen: the GPU programs its blurs, masks and fades take are
/// built the first time they're drawn, which in the first fork would hold up
/// its frames. Once a run of the app; [onDone] once drawn.
class GaiaBtwForkWarmUp extends StatefulWidget {
  const GaiaBtwForkWarmUp({super.key, required this.btw, required this.onDone});

  final GaiaBtw btw;
  final VoidCallback onDone;

  /// Drawn already in this run of the app, or a fork has flown.
  static var done = false;

  @override
  State<GaiaBtwForkWarmUp> createState() => _GaiaBtwForkWarmUpState();
}

/// Where a warm-up's question and answer land: in view, too far to follow,
/// or wholly above the chat's top.
enum _Landing { inView, far, offView }

class _GaiaBtwForkWarmUpState extends State<GaiaBtwForkWarmUp> {
  final _shot = GlobalKey();
  final _panel = _picture();
  final _question = _picture();
  final _answer = _picture();
  final _oldChat = _picture();

  /// The stage drawn: where it lands and how far through; before it's
  /// placed while null.
  ({_Landing landing, double t})? _stage;

  static ui.Image _picture() {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawRect(
      const Rect.fromLTWH(0, 0, 16, 16),
      Paint()..color = const Color(0xFF808080),
    );
    final picture = recorder.endRecording();
    final image = picture.toImageSync(16, 16);
    picture.dispose();
    return image;
  }

  @override
  void initState() {
    super.initState();
    GaiaBtwForkWarmUp.done = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  Future<void> _run() async {
    final stages = [
      null,
      for (final landing in _Landing.values)
        for (var i = 0; i < 10; i++) (landing: landing, t: 0.05 + i * 0.1),
    ];
    for (final stage in stages) {
      if (!mounted) return;
      setState(() => _stage = stage);
      await WidgetsBinding.instance.endOfFrame;
      final shot = _shot.currentContext?.findRenderObject();
      if (!mounted || shot is! RenderRepaintBoundary) return;
      final dpr = MediaQuery.devicePixelRatioOf(context);
      (await shot.toImage(pixelRatio: dpr)).dispose();
    }
    if (mounted) widget.onDone();
  }

  @override
  void dispose() {
    // Once the frame that last drew them is done with them.
    final images = [_panel, _question, _answer, _oldChat];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final image in images) {
        image.dispose();
      }
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final size = constraints.biggest;
      final w = size.width;
      final h = size.height;
      final panel = Rect.fromLTWH(w * 0.1, h * 0.4, w * 0.8, h * 0.55);
      final view = panel.deflate(8);
      // Running on past its view, which fades it there.
      final cardRect = Rect.fromLTRB(
        view.left + 8,
        view.top + 8,
        view.right - 8,
        view.bottom + 40,
      );
      final card = GaiaBtwForkCard(
        panel: panel,
        panelImage: _panel,
        view: view,
        card: cardRect,
        question: Rect.fromLTWH(
          cardRect.left + 12,
          cardRect.top + 10,
          cardRect.width - 24,
          40,
        ),
        questionImage: _question,
        answer: Rect.fromLTWH(
          cardRect.left + 12,
          cardRect.top + 60,
          cardRect.width - 24,
          h * 0.4,
        ),
        answerImage: _answer,
        fadedAbove: 1,
        fadedBelow: 1,
      );
      final stage = _stage;
      final bubbleTop = switch (stage?.landing) {
        _Landing.far => h * 2,
        _Landing.offView => -100.0,
        _ => h * 0.05,
      };
      final bubble = Rect.fromLTWH(w * 0.4, bubbleTop, w * 0.5, 60);
      final places = stage == null
          ? null
          : GaiaBtwForkPlaces.measure(
              card,
              local: (global) => global,
              area: size,
              bubble: bubble,
              reply: Rect.fromLTWH(
                w * 0.05,
                bubble.bottom + 10,
                w * 0.9,
                h * 0.5,
              ),
            );
      final shares = stage?.landing != _Landing.far;
      return IgnorePointer(
        child: ExcludeSemantics(
          child: ClipRect(
            clipper: const _Within(Rect.zero),
            child: RepaintBoundary(
              key: _shot,
              child: GaiaBtwForkFlight(
                motion: AlwaysStoppedAnimation(stage?.t ?? 0),
                card: card,
                panel: (panel: panel, view: view),
                oldChat: _oldChat,
                places: places,
                historyBy: shares ? 40 : null,
                oldShared: h * 0.3,
                oldPinned: Rect.fromLTWH(0, 0, w, 40),
                btw: widget.btw,
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// A quote's chip, from the card's at 0 to the bubble's at 1, [solid] of the
/// way: solid in the bubble, as it floats over the chat's text, with a
/// shadow.
class _QuoteChip extends StatelessWidget {
  const _QuoteChip({required this.label, required this.solid});

  final String label;
  final double solid;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final tint = accent.withValues(alpha: 0.15);
    return Container(
      constraints: const BoxConstraints(maxWidth: 420),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: Color.lerp(
          tint,
          Color.alphaBlend(tint, theme.scaffoldBackgroundColor),
          solid,
        ),
        borderRadius: BorderRadius.circular(GaiaRadius.chip),
        boxShadow: [
          kGaiaChipShadow.copyWith(
            color: kGaiaChipShadow.color.withValues(
              alpha: kGaiaChipShadow.color.a * solid,
            ),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          Icon(Icons.format_quote, size: 12, color: accent),
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(color: accent),
            ),
          ),
        ],
      ),
    );
  }
}
