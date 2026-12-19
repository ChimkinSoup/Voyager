import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/features/gaia/companion/gaia_btw_fork.dart';
import 'package:voyager/features/gaia/companion/gaia_button.dart';
import 'package:voyager/features/gaia/companion/gaia_controller.dart';
import 'package:voyager/features/gaia/companion/gaia_debug.dart';
import 'package:voyager/features/gaia/companion/gaia_markdown.dart';
import 'package:voyager/features/gaia/companion/gaia_notch.dart';
import 'package:voyager/features/gaia/companion/gaia_orb_materials.dart';
import 'package:voyager/features/gaia/companion/gaia_retry_line.dart';
import 'package:voyager/features/gaia/companion/gaia_scroll_fade.dart';
import 'package:voyager/features/gaia/companion/gaia_spinner.dart';
import 'package:voyager/features/gaia/companion/gaia_style.dart';
import 'package:voyager/features/gaia/companion/gaia_text_field.dart';
import 'package:voyager/features/gaia/companion/gaia_toast.dart';

const _dim = GaiaInk.dim;
const _muted = GaiaInk.muted;
const _faint = GaiaInk.faint;

/// The answer's card: darker than the field fill the panel is.
const _tray = Color(0xFF1C1C1F);
const _cardEdge = Color(0xFF3F3F46);

/// The tallest the answer gets before it scrolls, the list aside.
const _answerMax = 420.0;

/// The [TapRegion] group of the side questions and the composer: a click
/// outside all of it closes them.
const gaiaBtwTapGroup = #gaiaBtw;

/// The chat in view's side questions (GAIA_BTW_HLD.md §8.1), docked under
/// the chat, on top of the composer, while open: the list, newest first,
/// over the selected one's answer. It opens where the controller asks
/// (§8.2): `/btw`, a btw just asked, the chip, or a search's hit; already
/// open, it moves there. Up and Down move between them, from the composer
/// too ([GaiaBtwDockState.move]); Alt+C copies the answer, Alt+F forks it,
/// Alt+X clears them all ([GaiaBtwDockState.shortcut]). Esc closes it, as
/// does another chat; one still streaming carries on.
class GaiaBtwDock extends StatefulWidget {
  const GaiaBtwDock({
    super.key,
    required this.controller,
    required this.maxHeight,
    this.covered = false,
  });

  final GaiaController controller;

  /// Hidden under the palette, which stands in for it: closing then, it
  /// goes at once, so it never comes back out from under it to leave.
  final bool covered;

  /// The chat's height over the field, which it may fill before its answer
  /// scrolls.
  final double maxHeight;

  @override
  State<GaiaBtwDock> createState() => GaiaBtwDockState();
}

/// A row of the list, and how many show before it scrolls.
const _rowExtent = 34.0;
const _rowsShown = 5;
const _listPad = EdgeInsets.fromLTRB(6, 6, 6, 4);

/// Each controller's panel built last. A panel built afresh is built before
/// the one it replaces goes.
final _docks = Expando<GaiaBtwDockState>();

class GaiaBtwDockState extends State<GaiaBtwDock> {
  /// The chat it was opened on; null while closed.
  String? _openOn;

  /// Sliding away, closed already as far as anything else knows.
  var _leaving = false;

  /// Bumped as it opens again while still leaving, so it rises afresh.
  var _rise = 0;

  bool get _shown => _openOn != null && !_leaving;

  /// Saying so while the fork it's flying into its chat is made: it stays
  /// as it is until the chat's there.
  var _forking = false;

  /// What flies: the panel, its card's view, the card, and its question and
  /// answer.
  final _panelKey = GlobalKey();
  final _viewKey = GlobalKey();
  final _cardKey = GlobalKey();
  final _questionKey = GlobalKey();
  final _answerKey = GlobalKey();
  String? _selected;
  final _focus = FocusNode(debugLabel: 'Side questions');
  final _list = ScrollController();
  late final _answer = _FollowController(
    () => _following && _current(_btws)?.status == GaiaMessageStatus.streaming,
  );

  /// At the answer's end, as it streams on, it stays there, as the chat
  /// does; scrolled up from it, it's left where it is.
  var _following = true;

  late final StreamSubscription<String?> _opens;

  /// Open already as it's built: the panel before it went with the tree it
  /// was in, as the window switching to or from a floater takes it. It's
  /// simply there again, not coming in.
  var _reopened = false;

  GaiaController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _opens = _controller.btwOpens.listen(_open);
    _docks[_controller] = this;
    _openOn = _controller.btwOpenOn;
    _reopened = _openOn != null;
    if (_reopened) _selected = _controller.btwLastViewed[_openOn];
  }

  @override
  void dispose() {
    unawaited(_opens.cancel());
    _focus.dispose();
    _list.dispose();
    _answer.dispose();
    // Left open on the controller, for the panel built in its place. Only
    // what this one shows is forgotten, so its end raises a toast, and only
    // with no panel built since: that one's is shown.
    if (identical(_docks[_controller], this)) {
      _docks[_controller] = null;
      _controller.btwShown = null;
    }
    super.dispose();
  }

  @override
  void didUpdateWidget(GaiaBtwDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.covered && _leaving) _left();
  }

  void _open(String? at) {
    if (!mounted) return;
    setState(() {
      _reopened = false;
      if (_leaving) {
        _leaving = false;
        _rise++;
      }
      _openOn = _controller.currentChatId;
      _selected = at ?? _controller.btwLastViewed[_openOn];
      _following = true;
    });
    _controller.btwOpenOn = _openOn;
    // Its keys work at once, as the dialog's did.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _openOn != null) _focus.requestFocus();
    });
    _reveal();
  }

  /// Selects the btw [by] rows down the list, or up for negative; false
  /// while closed, or with none to move along.
  bool move(int by) {
    if (!_shown || _forking) return false;
    final btws = _btws;
    final current = _current(btws);
    if (current == null) return false;
    final to = (btws.indexOf(current) + by).clamp(0, btws.length - 1);
    _select(btws[to].id);
    return true;
  }

  void _select(String id) {
    if (_forking) return;
    setState(() {
      _selected = id;
      _following = true;
    });
    _reveal();
  }

  /// Scrolls the list just far enough to show the selected row, once laid
  /// out.
  void _reveal() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_list.hasClients) return;
      final btws = _btws;
      final current = _current(btws);
      if (current == null) return;
      final position = _list.position;
      final top = _listPad.top + btws.indexOf(current) * _rowExtent;
      final bottom = top + _rowExtent + _listPad.bottom;
      final double to;
      if (top - _listPad.top < position.pixels) {
        to = top - _listPad.top;
      } else if (bottom > position.pixels + position.viewportDimension) {
        to = bottom - position.viewportDimension;
      } else {
        return;
      }
      unawaited(
        _list.animateTo(
          to.clamp(0, position.maxScrollExtent),
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
        ),
      );
    });
  }

  /// Closes it, sliding it away unless [animate] is false or it's under
  /// the palette; false when it wasn't open.
  bool close({bool animate = true}) {
    if (!_shown) {
      // Asked again to go at once, it stops leaving.
      if (_leaving && !animate) _left();
      return false;
    }
    // Forking, only the new chat closes it, at once.
    if (_forking && animate) return false;
    if (animate && !widget.covered) {
      setState(() => _leaving = true);
    } else {
      _left();
    }
    _focus.unfocus();
    _controller.btwOpenOn = null;
    _controller.btwShown = null;
    return true;
  }

  /// Gone, once it's slid away or at once.
  void _left() {
    if (!mounted) return;
    setState(() {
      _openOn = null;
      _leaving = false;
      _forking = false;
    });
  }

  /// Newest first.
  List<GaiaBtw> get _btws =>
      _controller.btwsFor(_controller.currentChatId).reversed.toList();

  /// The selected one; the newest when none is, or it's gone.
  GaiaBtw? _current(List<GaiaBtw> btws) =>
      btws.where((btw) => btw.id == _selected).firstOrNull ?? btws.firstOrNull;

  /// Alt+C copies the selected answer, Alt+F forks it and Alt+X clears them
  /// all, from the composer too; with Alt, so a letter typed always types.
  /// False when [event] is none of them, or it's closed.
  bool shortcut(KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    if (!_shown ||
        event is! KeyDownEvent ||
        !keyboard.isAltPressed ||
        keyboard.isControlPressed ||
        keyboard.isShiftPressed ||
        keyboard.isMetaPressed) {
      return false;
    }
    final current = _current(_btws);
    switch (event.logicalKey) {
      case LogicalKeyboardKey.keyC:
        if (current != null && current.answer.isNotEmpty) _copy(current);
      case LogicalKeyboardKey.keyF:
        if (!_forking && current != null && _forkable(current)) _fork(current);
      case LogicalKeyboardKey.keyX:
        if (!_forking) unawaited(_clear());
      default:
        return false;
    }
    return true;
  }

  /// Its own keys while focused; the letters go on to the composer.
  KeyEventResult _key(KeyEvent event) {
    if (shortcut(event)) return KeyEventResult.handled;
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowUp:
        move(-1);
      case LogicalKeyboardKey.arrowDown:
        move(1);
      case LogicalKeyboardKey.escape when event is KeyDownEvent:
        close();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  /// Failed and stopped ones too, as a handoff (§7).
  static bool _forkable(GaiaBtw btw) =>
      btw.status != GaiaMessageStatus.streaming;

  /// One that ended without its whole answer.
  static bool _retryable(GaiaBtw btw) =>
      btw.status != GaiaMessageStatus.streaming &&
      btw.status != GaiaMessageStatus.complete;

  void _copy(GaiaBtw btw) {
    unawaited(Clipboard.setData(ClipboardData(text: btw.answer)));
    showGaiaToast(
      context,
      mark: GaiaToastMark.done,
      title: 'Copied',
      body: 'The answer is on the clipboard.',
    );
  }

  void _fork(GaiaBtw btw) {
    final lander = gaiaBtwForkLanders[_controller];
    // Flown into its chat (GaiaBtwForkFlight): only a whole answer, with
    // nothing beside it the chat's reply wouldn't show.
    if (lander == null ||
        btw.status != GaiaMessageStatus.complete ||
        btw.error != null ||
        btw.answer.isEmpty ||
        MediaQuery.disableAnimationsOf(context)) {
      // At once: the chat it's in is about to change under it.
      close(animate: false);
      unawaited(_controller.forkBtw(btw));
      return;
    }
    setState(() => _forking = true);
    unawaited(_fly(btw, lander));
  }

  /// [btw] forked, its card flying into the new chat from where it is,
  /// once it says it's forking.
  Future<void> _fly(GaiaBtw btw, GaiaBtwForkLander lander) async {
    await WidgetsBinding.instance.endOfFrame;
    final card = mounted ? await _forkCard() : null;
    if (card == null || !mounted) {
      card?.dispose();
      if (mounted) {
        _forking = false;
        close(animate: false);
      }
      return _controller.forkBtw(btw);
    }
    try {
      await lander.land(btw, card, () => _controller.forkBtw(btw));
    } finally {
      // Gone already with the chat it was on, or the fork wasn't made.
      if (mounted) {
        _forking = false;
        close(animate: false);
      }
    }
  }

  /// The panel and its card as they show, for [GaiaBtwForkLander.land];
  /// null where any of it isn't laid out. Its pictures are drawn now, while
  /// the fork is made, rather than on the flight's first frame.
  Future<GaiaBtwForkCard?> _forkCard() async {
    RenderBox? box(GlobalKey key) =>
        switch (key.currentContext?.findRenderObject()) {
          final RenderBox box when box.attached && box.hasSize => box,
          _ => null,
        };
    final panel = box(_panelKey);
    final view = box(_viewKey);
    final card = box(_cardKey);
    final question = box(_questionKey);
    final answer = box(_answerKey);
    if (panel is! RenderRepaintBoundary ||
        view == null ||
        card == null ||
        question is! RenderRepaintBoundary ||
        answer is! RenderRepaintBoundary) {
      return null;
    }
    Rect at(RenderBox box) => box.localToGlobal(Offset.zero) & box.size;
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    final scrolled = _answer.hasClients ? _answer.position : null;
    double faded(double extent) => (extent / kGaiaScrollFade).clamp(0.0, 1.0);
    final places = (
      panel: at(panel),
      view: at(view),
      card: at(card),
      question: at(question),
      answer: at(answer),
      fadedAbove: scrolled == null ? 0.0 : faded(scrolled.extentBefore),
      fadedBelow: scrolled == null ? 0.0 : faded(scrolled.extentAfter),
    );
    final [panelImage, questionImage, answerImage] = await Future.wait([
      panel.toImage(pixelRatio: pixelRatio),
      question.toImage(pixelRatio: pixelRatio),
      answer.toImage(pixelRatio: pixelRatio),
    ]);
    return GaiaBtwForkCard(
      panel: places.panel,
      panelImage: panelImage,
      view: places.view,
      card: places.card,
      question: places.question,
      questionImage: questionImage,
      answer: places.answer,
      answerImage: answerImage,
      fadedAbove: places.fadedAbove,
      fadedBelow: places.fadedBelow,
    );
  }

  /// All of them, with a toast to undo it (§4.2).
  Future<void> _clear() async {
    final chatId = _controller.currentChatId;
    final ids = await _controller.clearBtws();
    if (chatId == null || ids == null || !mounted) return;
    showGaiaToast(
      context,
      mark: GaiaToastMark.done,
      title: 'Cleared side questions',
      body: 'Click to undo',
      onTap: () => _controller.restoreBtws(chatId, ids),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_openOn == null) return const SizedBox.shrink();
    final accent = Theme.of(context).colorScheme.primary;
    // The chat under it fades into the surface over its top edge, rather
    // than its lines being cut through at it. In full however far the
    // chat's scrolled: it lies over the chat rather than lifting it, so even
    // at its newest the chat runs on under it.
    final above = IgnorePointer(
      child: SizedBox(
        height: kGaiaChatFade,
        child: Builder(
          builder: (context) {
            final (:colors, :stops) = gaiaFade(
              Theme.of(context).scaffoldBackgroundColor,
              clear: 0,
              full: 1,
            );
            return DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: colors,
                  stops: stops,
                ),
              ),
            );
          },
        ),
      ),
    );
    // Squared off at the bottom, where it meets the composer.
    final decoration = BoxDecoration(
      // Opaque, as the field it sits on.
      color: gaiaFieldFill,
      borderRadius: const BorderRadius.vertical(
        top: Radius.circular(GaiaRadius.row),
      ),
      border: Border(top: BorderSide(color: accent, width: 2)),
    );
    final panel = ConstrainedBox(
      // Less the accent's edge.
      constraints: BoxConstraints(maxHeight: max(160, widget.maxHeight) - 2),
      child: ListenableBuilder(
        listenable: Listenable.merge([_controller, _controller.btwStreamed]),
        builder: (context, _) {
          if (_controller.currentChatId != _openOn) {
            // Another chat in view: they're that chat's no longer.
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) close(animate: false);
            });
            return const SizedBox.shrink();
          }
          return _body(context, accent);
        },
      ),
    );
    // A click outside both it and the composer closes it.
    return TapRegion(
      groupId: gaiaBtwTapGroup,
      onTapOutside: (_) => close(),
      child: IgnorePointer(
        ignoring: _leaving,
        child: TapRegion(
          // A click elsewhere gives up its keys, so the composer can take them.
          onTapOutside: (_) {
            if (_focus.hasFocus) _focus.unfocus();
          },
          onTapInside: (_) {
            if (!_focus.hasFocus) _focus.requestFocus();
          },
          child: Focus(
            focusNode: _focus,
            onKeyEvent: (_, event) => _key(event),
            // Comes in as it opens. Only then: hidden under the palette and
            // back, it keeps its state, so it's simply there again. Its own
            // layer, which a fork takes a picture of.
            child: RepaintBoundary(
              key: _panelKey,
              child: switch (_controller.debug.liftMotion) {
                GaiaLiftMotion.lift => GaiaLiftIn(
                  key: ValueKey(_rise),
                  animate: !_reopened,
                  leaving: _leaving,
                  onLeft: _left,
                  child: Stack(
                    clipBehavior: Clip.none,
                    fit: StackFit.passthrough,
                    children: [
                      Container(decoration: decoration, child: panel),
                      Positioned(
                        left: 0,
                        right: 0,
                        top: 0,
                        child: FractionalTranslation(
                          translation: const Offset(0, -1),
                          child: above,
                        ),
                      ),
                    ],
                  ),
                ),
                GaiaLiftMotion.slide => GaiaGrowIn(
                  key: ValueKey(_rise),
                  animate: !_reopened,
                  leaving: _leaving,
                  onLeft: _left,
                  above: above,
                  decoration: decoration,
                  child: panel,
                ),
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context, Color accent) {
    final btws = _btws;
    final current = _current(btws);
    final closer = Tooltip(
      message: 'Close (Esc)',
      child: GaiaButton(icon: Icons.close, size: 28, onPressed: close),
    );
    if (current == null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(
          children: [
            const Expanded(
              child: Text(
                'No side questions in this chat yet. Ask one with '
                '/btw <question>.',
                style: TextStyle(fontSize: 13, color: _faint),
              ),
            ),
            closer,
          ],
        ),
      );
    }
    _controller.btwLastViewed[_openOn!] = current.id;
    // One that would fly: a flight's drawn unseen beforehand, the first
    // time, so the first fork doesn't build its GPU programs mid-flight.
    if (!GaiaBtwForkWarmUp.done &&
        current.status == GaiaMessageStatus.complete &&
        current.error == null &&
        current.answer.isNotEmpty &&
        !MediaQuery.disableAnimationsOf(context)) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => gaiaBtwForkLanders[_controller]?.warmUp(current),
      );
    }
    // Not while it slides away: close() has said it's gone, and its toast
    // should come.
    if (!_leaving) _controller.btwShown = current.id;
    final ours = _controller.btwRunning(current.id);
    final picker = btws.length > 1 ? _rows(context, btws, current) : null;
    final answer = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        if (current.answer.isNotEmpty)
          RepaintBoundary(
            key: _answerKey,
            child: GaiaMarkdown(text: current.answer),
          ),
        if (_trouble(current) case final trouble?)
          trouble
        else if (_status(current, ours: ours) case final status?)
          Text(status, style: const TextStyle(fontSize: 12, color: _faint)),
        if (_retryable(current))
          Align(
            alignment: Alignment.centerLeft,
            child: GaiaButton(
              label: 'Retry',
              size: 28,
              padding: 12,
              onPressed: () => unawaited(_controller.retryBtw(current)),
            ),
          ),
      ],
    );
    final behavior = ScrollConfiguration.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // With more than one, the list over the answer's card.
        ?picker,
        Flexible(
          // No scrollbar of its own; a code block's keeps its.
          child: ConstrainedBox(
            key: _viewKey,
            constraints: const BoxConstraints(maxHeight: _answerMax),
            child: ScrollConfiguration(
              behavior: behavior.copyWith(scrollbars: false),
              child: GaiaScrollFade(
                child: NotificationListener<ScrollUpdateNotification>(
                  onNotification: _follow,
                  child: SingleChildScrollView(
                    controller: _answer,
                    padding: EdgeInsets.fromLTRB(
                      8,
                      picker == null ? 8 : 0,
                      8,
                      4,
                    ),
                    child: ScrollConfiguration(
                      behavior: behavior,
                      child: _card(current, answer, accent),
                    ),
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
                  _forking
                      ? 'Forking…'
                      : [
                          if (btws.length > 1) '↑/↓ to switch',
                          'Alt+C to copy',
                          'Alt+F to fork',
                          'Alt+X to clear',
                          'Esc to close',
                        ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: _faint),
                ),
              ),
              if (ours)
                Tooltip(
                  message: 'Stop',
                  child: GaiaButton(
                    icon: Icons.stop,
                    size: 28,
                    onPressed: () => _controller.stopBtw(current.id),
                  ),
                ),
              Tooltip(
                message: 'Copy (Alt+C)',
                child: GaiaButton(
                  icon: Icons.copy,
                  size: 28,
                  onPressed: current.answer.isEmpty
                      ? null
                      : () => _copy(current),
                ),
              ),
              Tooltip(
                message: 'Continue as a chat (Alt+F)',
                child: GaiaButton(
                  icon: Icons.call_split,
                  size: 28,
                  onPressed: !_forking && _forkable(current)
                      ? () => _fork(current)
                      : null,
                ),
              ),
              Tooltip(
                message: 'Clear history (Alt+X)',
                child: GaiaButton(
                  icon: Icons.delete_sweep_outlined,
                  size: 28,
                  onPressed: _forking ? null : () => unawaited(_clear()),
                ),
              ),
              closer,
            ],
          ),
        ),
      ],
    );
  }

  /// Whether it's at the answer's end, which a scroll decides; its code
  /// blocks' own scrolls aside.
  bool _follow(ScrollUpdateNotification notification) {
    if (notification.depth == 0) {
      _following = notification.metrics.extentAfter < 4;
    }
    return false;
  }

  /// The answer in an inset card, headed by its question in bold accent, so
  /// the question never reads as part of the answer.
  Widget _card(GaiaBtw btw, Widget answer, Color accent) => Container(
    key: _cardKey,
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
        // Its own layer, which a fork takes a picture of.
        RepaintBoundary(
          key: _questionKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              for (final quote in btw.quotes)
                GaiaQuoteReveal(
                  text: quote.text,
                  fill: true,
                  chip: _QuoteChip(quote.label),
                ),
              Text(
                btw.question,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: accent,
                ),
              ),
            ],
          ),
        ),
        answer,
      ],
    ),
  );

  /// The list, five rows tall before it scrolls.
  Widget _rows(BuildContext context, List<GaiaBtw> btws, GaiaBtw current) =>
      ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: _listPad.vertical + _rowsShown * _rowExtent,
        ),
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: GaiaScrollFade(
            child: ListView(
              controller: _list,
              shrinkWrap: true,
              itemExtent: _rowExtent,
              padding: _listPad,
              children: [for (final btw in btws) _row(btw, current)],
            ),
          ),
        ),
      );

  Widget _row(GaiaBtw btw, GaiaBtw current) => _Row(
    btw: btw,
    lit: btw.id == current.id,
    elsewhere:
        btw.status == GaiaMessageStatus.streaming &&
        !_controller.btwRunning(btw.id),
    onTap: () => _select(btw.id),
  );

  /// What's holding up a side question running here, as under a chat's
  /// reply; null for nothing.
  Widget? _trouble(GaiaBtw btw) {
    const style = TextStyle(fontSize: 12, color: kGaiaStatusRose);
    if (!_controller.btwRunning(btw.id)) return null;
    if (_controller.retryingOf(btw.id) case final retry?) {
      return GaiaRetryLine(key: ValueKey(retry), retry: retry, style: style);
    }
    if (_controller.cutOff(btw.id)) {
      return const Text('Connection dropped, retrying…', style: style);
    }
    if (_controller.btwResent(btw.id)) {
      return const Text('No response, asked again. Waiting…', style: style);
    }
    if (_controller.btwQuiet(btw.id)) {
      return const Text(
        'No response for a while, the connection may have dropped…',
        style: style,
      );
    }
    if (_controller.waitingSince(btw.id) case final since?) {
      return GaiaWaitingLine(
        key: ValueKey(since),
        since: since,
        style: const TextStyle(fontSize: 12, color: _faint),
      );
    }
    return null;
  }

  /// What the answer's end says of how it ended, or that it hasn't.
  static String? _status(GaiaBtw btw, {required bool ours}) =>
      switch (btw.status) {
        GaiaMessageStatus.streaming when !ours =>
          'Answering on ${btw.device.isEmpty ? 'another device' : btw.device}…',
        GaiaMessageStatus.streaming when btw.answer.isEmpty => 'Answering…',
        GaiaMessageStatus.error => btw.error ?? 'It failed.',
        // A notice beside an answer (GAIA_BTW_HLD.md §5.1).
        GaiaMessageStatus.complete => btw.error,
        GaiaMessageStatus.cancelled => 'Stopped.',
        _ => null,
      };
}

/// One of a side question's quotes on its card, as a message's chip.
class _QuoteChip extends StatelessWidget {
  const _QuoteChip(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 420),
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
                overflow: TextOverflow.ellipsis,
                style: Theme.of(
                  context,
                ).textTheme.labelSmall?.copyWith(color: accent),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A sent quote's [chip], which opens under it to the whole quote, typeset
/// as the reply it came from was, and closes on a second click.
class GaiaQuoteReveal extends StatefulWidget {
  const GaiaQuoteReveal({
    super.key,
    required this.text,
    required this.chip,
    this.alignment = CrossAxisAlignment.start,
    this.fill = false,
  });

  final String text;
  final Widget chip;

  /// Which side the chip and the opened quote keep to.
  final CrossAxisAlignment alignment;

  /// Whether the opened quote takes the whole width, as on a btw card,
  /// rather than only its longest line's.
  final bool fill;

  @override
  State<GaiaQuoteReveal> createState() => _GaiaQuoteRevealState();
}

class _GaiaQuoteRevealState extends State<GaiaQuoteReveal> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: widget.alignment,
      children: [
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _open = !_open),
            child: widget.chip,
          ),
        ),
        if (_open)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            // Clipped rather than given a radius: a one-sided border can't
            // take one, and the clip curves the bar's ends with the box.
            child: ClipRRect(
              borderRadius: BorderRadius.circular(GaiaRadius.row),
              child: Container(
                width: widget.fill ? double.infinity : null,
                padding: const EdgeInsets.fromLTRB(10, 4, 8, 4),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.06),
                  border: Border(
                    left: BorderSide(
                      color: accent.withValues(alpha: 0.6),
                      width: 2,
                    ),
                  ),
                ),
                child: GaiaMarkdown(text: widget.text),
              ),
            ),
          ),
      ],
    );
  }
}

/// The answer's scroll, which stays at the end as the answer grows while
/// [follow] says. Put right in layout, as the chat's list is
/// ([GaiaSteadyList]): from a frame callback the grown answer would already
/// have been painted past the end for a frame.
class _FollowController extends ScrollController {
  _FollowController(this.follow);

  final bool Function() follow;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _FollowPosition(
    follow,
    physics: physics,
    context: context,
    oldPosition: oldPosition,
  );
}

class _FollowPosition extends ScrollPositionWithSingleContext {
  _FollowPosition(
    this.follow, {
    required super.physics,
    required super.context,
    super.oldPosition,
  });

  final bool Function() follow;

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    if (hasPixels && pixels != maxScrollExtent && follow()) {
      correctPixels(maxScrollExtent);
    }
    return super.applyContentDimensions(minScrollExtent, maxScrollExtent);
  }
}

/// A side question in the list: its question on one line, with a spinner while it's answered. It lights under the mouse,
/// and more in the accent when selected.
class _Row extends StatefulWidget {
  const _Row({
    required this.btw,
    required this.lit,
    required this.elsewhere,
    required this.onTap,
  });

  final GaiaBtw btw;
  final bool lit;

  /// Answered on another device, which it names.
  final bool elsewhere;
  final VoidCallback onTap;

  @override
  State<_Row> createState() => _RowState();
}

class _RowState extends State<_Row> {
  var _hovered = false;

  @override
  Widget build(BuildContext context) {
    final btw = widget.btw;
    final lit = widget.lit;
    final accent = Theme.of(context).colorScheme.primary;
    final question = Text(
      btw.question.replaceAll(RegExp(r'\s+'), ' '),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 13,
        color: lit || _hovered ? Colors.white : _dim,
      ),
    );
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: GaiaMotion.quick,
          margin: const EdgeInsets.only(bottom: 2),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            // In the accent, as the card's question below it.
            color: lit
                ? accent.withValues(alpha: 0.16)
                : Colors.white.withValues(alpha: _hovered ? 0.06 : 0),
            borderRadius: BorderRadius.circular(GaiaRadius.chip),
          ),
          child: Row(
            spacing: 8,
            children: [
              if (btw.quotes.isNotEmpty)
                const Icon(Icons.format_quote, size: 14, color: _muted),
              Expanded(child: question),
              if (btw.status == GaiaMessageStatus.streaming) ...[
                if (widget.elsewhere)
                  Text(
                    btw.device.isEmpty ? 'elsewhere' : btw.device,
                    style: const TextStyle(fontSize: 11, color: _muted),
                  ),
                const GaiaSpinner(size: 14, label: 'Answering'),
              ] else if (btw.status == GaiaMessageStatus.error)
                const Icon(Icons.error_outline, size: 14, color: _muted),
            ],
          ),
        ),
      ),
    );
  }
}

/// Above the composer while the chat in view has side questions (§8.2):
/// how many, spinning while one streams with the panel closed. Clicked, it
/// opens them.
class GaiaBtwChip extends StatelessWidget {
  const GaiaBtwChip({super.key, required this.controller});

  final GaiaController controller;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: controller.btwStreamed,
    builder: (context, _, _) {
      final btws = controller.btwsFor(controller.currentChatId);
      if (btws.isEmpty) return const SizedBox.shrink();
      final theme = Theme.of(context);
      final accent = theme.colorScheme.primary;
      final streaming =
          !controller.btwPanelOpen &&
          btws.any((btw) => btw.status == GaiaMessageStatus.streaming);
      return InkWell(
        borderRadius: BorderRadius.circular(GaiaRadius.chip),
        onTap: controller.openBtws,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            // Solid, as it floats over the chat's text.
            color: Color.alphaBlend(
              accent.withValues(alpha: 0.15),
              theme.scaffoldBackgroundColor,
            ),
            borderRadius: BorderRadius.circular(GaiaRadius.chip),
            boxShadow: const [kGaiaChipShadow],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [
              if (streaming)
                GaiaSpinner(size: 12, color: accent, label: 'Answering')
              else
                Icon(Icons.forum_outlined, size: 12, color: accent),
              Text(
                btws.length == 1 ? '1 btw' : '${btws.length} btws',
                style: theme.textTheme.labelSmall?.copyWith(color: accent),
              ),
            ],
          ),
        ),
      );
    },
  );
}
