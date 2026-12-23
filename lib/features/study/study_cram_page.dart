import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/sound/app_sounds.dart';
import 'package:voyager/core/media/widgets/media_lightbox.dart';
import 'package:voyager/core/session_resume/session_checkpoint.dart';
import 'package:voyager/core/session_resume/session_checkpoint_controller.dart';
import 'package:voyager/core/session_resume/session_checkpoint_store.dart';
import 'package:voyager/core/session_resume/session_resume_toast.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/widgets/context_menu.dart';
import 'package:voyager/core/widgets/glass_button.dart';
import 'package:voyager/core/widgets/voyager_toast.dart';
import 'package:voyager/domain/models/media_models.dart';
import 'package:voyager/domain/models/study_models.dart';
import 'package:voyager/domain/services/study_srs_engine.dart';
import 'package:voyager/core/utils/keyboard_focus_utils.dart';
import 'package:voyager/core/utils/live_snapshot.dart';
import 'package:voyager/features/study/study_actions.dart';
import 'package:voyager/features/study/study_card_editor_modal.dart';
import 'package:voyager/features/study/study_card_face.dart';
import 'package:voyager/features/study/study_flip_card.dart';
import 'package:voyager/features/study/study_history_controls.dart';
import 'package:voyager/features/study/study_keyboard_shortcuts.dart';
import 'dart:math' as math;
import 'package:voyager/core/motion/motion.dart';

const _kBucketFailColor = Color(0xFFE0714A);
const _kBucketMidColor = Color(0xFFE0A63A);
const _kBucketDoneColor = Color(0xFF4CAF7D);

/// Cram mode: every card starts in bucket 0 (unseen/failed), passing moves
/// it up a bucket, failing drops it back to bucket 0, and the session ends
/// once every card reaches bucket 2. Purely in-memory — never touches the
/// cards' persisted SRS state (STUDY.md is explicit about this).
class StudyCramPage extends ConsumerStatefulWidget {
  const StudyCramPage({
    super.key,
    required this.deckId,
    this.cardIds,
    this.checkpointScope,
  });

  /// The deck the run is framed as. A card whose home is another deck — one
  /// it reached through a link — carries that deck's name on its face.
  final String deckId;

  /// The cards to cram, when they are not simply [deckId]'s own — a deck's
  /// effective set with its links, or one linked deck's subset.
  final Set<String>? cardIds;

  /// The resume slot, when the run is not [deckId]'s own Cram: a linked
  /// deck's own cards are a different run from that deck's effective set
  /// (BUG-193).
  final String? checkpointScope;

  @override
  ConsumerState<StudyCramPage> createState() => _StudyCramPageState();
}

/// The three buckets as they stood before one decision. Cram writes nothing
/// down, so a decision *is* this arrangement — stepping back to the previous
/// card is putting the arrangement back.
class _CramStep {
  _CramStep(this.bucket0, this.bucket1, this.bucket2);

  final List<String> bucket0;
  final List<String> bucket1;
  final List<String> bucket2;

  /// Drops cards that have been deleted since the step was taken, so a
  /// snapshot can never bring one back.
  void retainOnly(Set<String> ids) {
    for (final bucket in [bucket0, bucket1, bucket2]) {
      bucket.removeWhere((id) => !ids.contains(id));
    }
  }
}

class _StudyCramPageState extends ConsumerState<StudyCramPage>
    with SingleTickerProviderStateMixin {
  /// How far the card's *projected* resting place has to be off centre for
  /// the swipe to count as a decision rather than a nudge.
  static const _commitThreshold = 120.0;

  /// Covers the fade/shrink of the outgoing card, and gates how soon the next
  /// one takes its place.
  static const _exitDuration = Duration(milliseconds: 220);

  final _flipController = StudyFlipController();
  Map<String, StudyCard>? _cardsById;
  List<String> _bucket0 = [];
  final List<String> _bucket1 = [];
  final List<String> _bucket2 = [];
  bool _showingBack = false;

  /// Decisions made this session, and the ones stepped back off. Redo only
  /// ever replays out of [_undone], so the session can never step forward past
  /// the furthest card it has actually reached.
  final _decided = <_CramStep>[];
  final _undone = <_CramStep>[];

  /// The card's horizontal offset, as a spring rather than a plain double, so
  /// a card that is still travelling can be grabbed and redirected: the drag
  /// picks it up at its live position and a release re-targets from there.
  late final SpringMotion _cardX = SpringMotion(
    vsync: this,
    spring: VoyagerSpring.momentum,
  );
  bool _exiting = false;

  late final SessionCheckpointController _checkpoint;

  /// The deck's roster as it stood when the buckets were last built. A card
  /// added while the run was away is missing from here, and joins bucket 0
  /// rather than the bucket its neighbours are in.
  final _sourceIds = <String>{};

  /// The unfinished run the slot was holding when the page opened, kept until
  /// the cards arrive and it can be hydrated.
  SessionCheckpoint? _restored;

  /// The resume toast, taken down with the page: its Start over is about this
  /// round, and from anywhere else it would throw the saved one away unseen.
  VoyagerToast? _resumeToast;

  /// Whether the slot has been read. The buckets wait for it rather than
  /// being filled and then replaced a frame later.
  bool _checkpointRead = false;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleArrowKey);
    _checkpoint = SessionCheckpointController(
      store: ref.read(sessionCheckpointStoreProvider),
      kind: SessionCheckpointKind.studyCram,
      scopeKey: widget.checkpointScope ?? 'deck:${widget.deckId}',
      build: _buildCheckpoint,
    );
    _checkpoint.load().then((restored) {
      if (!mounted) return;
      setState(() {
        _restored = restored;
        _checkpointRead = true;
      });
    });
  }

  @override
  void dispose() {
    _resumeToast?.dismiss();
    HardwareKeyboard.instance.removeHandler(_handleArrowKey);
    _cardX.dispose();
    // Disposal is every incomplete exit there is. Fired rather than awaited —
    // the store chains its writes, so this lands even though the page is gone.
    _checkpoint.flush();
    _checkpoint.dispose();
    super.dispose();
  }

  /// The run as it stands, or null when there is nothing to come back to: a
  /// deck emptied out from under it, or every card mastered.
  SessionCheckpoint? _buildCheckpoint() {
    final held = _cardsById;
    if (held == null || held.isEmpty || _complete) return null;
    return _checkpoint.envelope(
      sourceIds: _sourceIds,
      buckets: _bucketsNow(),
      decided: [for (final step in _decided) _dtoFor(step)],
      undoneCram: [for (final step in _undone) _dtoFor(step)],
    );
  }

  CramBucketsDto _bucketsNow() => CramBucketsDto(
    bucket0: [..._bucket0],
    bucket1: [..._bucket1],
    bucket2: [..._bucket2],
  );

  CramBucketsDto _dtoFor(_CramStep step) => CramBucketsDto(
    bucket0: [...step.bucket0],
    bucket1: [...step.bucket1],
    bucket2: [...step.bucket2],
  );

  /// Every card in bucket 0, shuffled — what a run with no checkpoint behind
  /// it does, and what Start over goes back to.
  void _startFresh(List<StudyCard> cards) {
    final ordered = orderStudyCramQueue(
      cards,
      random: ref.read(sessionShuffleRandomProvider),
    );
    _cardsById = {for (final c in ordered) c.id: c};
    _bucket0 = [for (final c in ordered) c.id];
    _bucket1.clear();
    _bucket2.clear();
    _sourceIds
      ..clear()
      ..addAll(_bucket0);
  }

  /// Puts the buckets back as the user left them, against the deck as it now
  /// stands. False when there is nothing usable left, which opens a fresh run
  /// instead.
  bool _hydrate(SessionCheckpoint checkpoint, List<StudyCard> cards) {
    final byId = {for (final c in cards) c.id: c};
    final buckets = checkpoint.buckets;
    List<String> surviving(List<String> ids) => [
      for (final id in ids)
        if (byId.containsKey(id)) id,
    ];

    final held0 = surviving(buckets?.bucket0 ?? const []);
    final held1 = surviving(buckets?.bucket1 ?? const []);
    final held2 = surviving(buckets?.bucket2 ?? const []);
    // Only cards still here count as known: one deleted while the run was
    // away and brought back later joins bucket 0 as a newcomer.
    final known = {
      ...checkpoint.sourceIds.where(byId.containsKey),
      ...held0,
      ...held1,
      ...held2,
    };
    final newcomers = [
      for (final card in cards)
        if (!known.contains(card.id)) card.id,
    ]..shuffle(ref.read(sessionShuffleRandomProvider));

    // Nothing left to decide: the run either finished or lost its deck, and
    // either way there is no round here to come back to.
    if (held0.isEmpty && held1.isEmpty && newcomers.isEmpty) {
      _checkpoint.discard();
      return false;
    }

    // A card that arrived while the run was away is unseen, which is what
    // bucket 0 means — including in the arrangements an undo steps back into,
    // which would otherwise drop it again.
    _bucket0 = [...held0, ...newcomers];
    _bucket1
      ..clear()
      ..addAll(held1);
    _bucket2
      ..clear()
      ..addAll(held2);
    _cardsById = {
      for (final id in [..._bucket0, ..._bucket1, ..._bucket2]) id: byId[id]!,
    };

    _CramStep restore(CramBucketsDto step) => _CramStep(
      [...surviving(step.bucket0), ...newcomers],
      surviving(step.bucket1),
      surviving(step.bucket2),
    );

    _decided
      ..clear()
      ..addAll([for (final step in checkpoint.decided) restore(step)]);
    _undone
      ..clear()
      ..addAll([for (final step in checkpoint.undoneCram) restore(step)]);
    _sourceIds
      ..clear()
      ..addAll(_cardsById!.keys);
    // The reconciled round, written back before the user touches it.
    _checkpoint.flush();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _resumeToast = showSessionResumeToast(
        context,
        remaining: _bucket0.length + _bucket1.length,
        onStartOver: _startOver,
      );
    });
    return true;
  }

  /// Throws the restored run away and drills the deck as it stands now, every
  /// card back in bucket 0.
  Future<void> _startOver() async {
    if (!mounted) return;
    await _checkpoint.discard();
    if (!mounted) return;
    setState(() {
      _decided.clear();
      _undone.clear();
      _startFresh(
        _pool(ref.read(studyAllCardsProvider).valueOrNull ?? const []),
      );
      _showingBack = false;
    });
    _flipController.showFront();
    _checkpoint.persist();
  }

  /// Far enough that the card is fully clear of the window, whatever its size.
  double get _exitDistance => MediaQuery.sizeOf(context).width;

  /// Overshoot on the way back to centre reads as playful when the user threw
  /// the card and it bounced; under reduced motion it just reads as wobble.
  SpringDescription get _snapBackSpring => VoyagerMotion.reduced(context)
      ? VoyagerSpring.dampen(VoyagerSpring.momentum)
      : VoyagerSpring.momentum;

  /// This run's share of the library's cards.
  List<StudyCard> _pool(List<StudyCard> all) {
    final ids = widget.cardIds;
    return [
      for (final card in all)
        if (ids == null ? card.deckId == widget.deckId : ids.contains(card.id))
          card,
    ];
  }

  void _syncCards(List<StudyCard> cards) {
    final held = _cardsById;
    if (held == null) {
      if (!_checkpointRead) return;
      final restored = _restored;
      _restored = null;
      if (restored != null && _hydrate(restored, cards)) return;
      _startFresh(cards);
      return;
    }
    // Same reason a review session re-reads its queue: these cards are a
    // snapshot taken when cram opened, and an edit made from the card's own
    // menu has to show up on the card itself. A deleted card leaves the
    // buckets with it.
    final fresh = refreshFromLive(held.values, cards);
    _cardsById = {for (final c in fresh) c.id: c};
    final live = _cardsById!.keys.toSet();
    for (final bucket in [_bucket0, _bucket1, _bucket2]) {
      bucket.removeWhere((id) => !live.contains(id));
    }
    // Forgotten as well, so a card restored from the Trash after the run is
    // left comes back as a newcomer rather than as one the run already had.
    // The toast's Undo puts it back, in bucket 0 and in the known set.
    _sourceIds.removeWhere((id) => !live.contains(id));
    for (final step in [..._decided, ..._undone]) {
      step.retainOnly(live);
    }
  }

  StudyCard? get _current {
    final id = _bucket0.isNotEmpty
        ? _bucket0.first
        : (_bucket1.isNotEmpty ? _bucket1.first : null);
    return id == null ? null : _cardsById![id];
  }

  /// Every card reached bucket 2. Distinct from having no cards at all: a deck
  /// emptied while cram is open — from the card menu, or a sync pull — used to
  /// satisfy this immediately and render the congratulatory screen.
  bool get _complete =>
      _cardsById != null &&
      _cardsById!.isNotEmpty &&
      _bucket0.isEmpty &&
      _bucket1.isEmpty;

  /// The deck has nothing left to cram, which is not the same as finishing it.
  bool get _emptied => _cardsById != null && _cardsById!.isEmpty;

  bool _handleArrowKey(KeyEvent event) {
    if (!mounted) return false;
    final route = ModalRoute.of(context);
    if (route?.isCurrent != true) return false;
    // A dialog over the run (the card editor, the delete confirm) sits on the
    // root navigator and leaves this route current: ask where focus is
    // (BUG-194).
    if (focusIsInPopupRoute()) return false;
    if (isTextInputFocused() || !subtreeIsVisible(context)) return false;
    // The viewer binds the arrows to its own pages, and grading a card blind
    // from behind it would be the worse of the two readings anyway.
    if (mediaLightboxIsOpen) return false;
    // Presses only. A deliberate decision is a key press, not a stream of
    // auto-repeats: `_decide` is gated on `_exiting`, which clears 220 ms later
    // inside its own Future.delayed, so a held arrow used to pass one card
    // every 220 ms until the deck was exhausted — unseen, faster than the exit
    // animation could render them, and ending on "All cards mastered".
    if (event is! KeyDownEvent) return false;

    if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
      _decide(true);
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      _decide(false);
      return true;
    }
    return false;
  }

  /// Takes the id rather than re-reading `_current`: the decision belongs to
  /// the card the user acted on, which by the time this runs may no longer be
  /// at the head of the buckets.
  void _applyDecision(String id, bool passed) {
    if (_bucket0.remove(id)) {
      (passed ? _bucket1 : _bucket0).add(id);
    } else if (_bucket1.remove(id)) {
      (passed ? _bucket2 : _bucket0).add(id);
    }
  }

  /// [velocity] is the release velocity of the swipe that triggered this, in
  /// px/s, so the card leaves at exactly the speed the finger let go at
  /// instead of restarting from a standstill. Zero for the arrow keys and the
  /// pass/fail buttons, which carry no momentum of their own.
  void _decide(bool passed, {double velocity = 0}) {
    final card = _current;
    if (card == null || _exiting) return;
    final decidedId = card.id;
    setState(() => _exiting = true);
    if (VoyagerMotion.reduced(context)) {
      // A card flying the full width of the window is exactly the kind of
      // large travel reduced motion asks us to drop — fade it out in place.
      _cardX.jumpTo(0);
    } else {
      _cardX.animateTo(
        passed ? _exitDistance : -_exitDistance,
        velocity: velocity,
      );
    }
    Future.delayed(_exitDuration, () {
      if (!mounted) return;
      _cardX.jumpTo(0);
      // The card may have gone while it was flying out — a sync pull dropping
      // it through _syncCards, or _returnRestoredCard inserting a different
      // card at the head of bucket 0. The decision belongs to the card the
      // user swiped, not to whatever is at the head now.
      if (_cardsById?.containsKey(decidedId) != true) {
        setState(() => _exiting = false);
        return;
      }
      setState(() {
        _decided.add(_snapshot());
        // Deciding a card the user had stepped back to replaces whatever came
        // after it — there is no longer a forward to step into.
        _undone.clear();
        _applyDecision(decidedId, passed);
        _exiting = false;
        _showingBack = false;
      });
      _flipController.showFront();
      _checkpoint.persist();
      if (_complete) {
        ref.read(appSoundsProvider).play(AppSound.studyDeckFinished);
      }
    });
  }

  _CramStep _snapshot() =>
      _CramStep([..._bucket0], [..._bucket1], [..._bucket2]);

  void _restore(_CramStep step) {
    _bucket0 = [...step.bucket0];
    _bucket1
      ..clear()
      ..addAll(step.bucket1);
    _bucket2
      ..clear()
      ..addAll(step.bucket2);
  }

  bool get _canUndo => _decided.isNotEmpty && !_exiting;
  bool get _canRedo => _undone.isNotEmpty && !_exiting;

  /// Steps back to the card decided last. Cram holds no rating to put back —
  /// the card simply comes round again, and whatever is done with it this time
  /// is the decision that counts.
  void _undo() => _step(_decided, _undone);

  /// Steps forward again into a decision that was stepped back off, with the
  /// bucket move it made.
  void _redo() => _step(_undone, _decided);

  void _step(List<_CramStep> from, List<_CramStep> to) {
    if (from.isEmpty || _exiting) return;
    setState(() {
      to.add(_snapshot());
      _restore(from.removeLast());
      _showingBack = false;
    });
    _flipController.showFront();
    _checkpoint.persist();
  }

  void _handleFlip() => _flipController.flip();

  Future<void> _editCurrent() async {
    final card = _current;
    if (card == null) return;
    await showStudyCardEditorModal(
      context,
      ref,
      deckId: card.deckId,
      existing: card,
    );
  }

  Future<void> _reverseCurrent() async {
    final card = _current;
    if (card == null) return;
    await reverseStudyCard(ref, card);
    if (!mounted) return;
    // Whichever face was showing is no longer the one the user asked to see.
    setState(() => _showingBack = false);
    _flipController.showFront();
  }

  Future<void> _deleteCurrent() async {
    final card = _current;
    if (card == null || _exiting) return;

    final deleted = await deleteStudyCard(
      context,
      ref,
      card,
      onRestored: () => _returnRestoredCard(card.id),
    );
    if (!mounted || !deleted) return;

    setState(() {
      _cardsById!.remove(card.id);
      for (final bucket in [_bucket0, _bucket1, _bucket2]) {
        bucket.remove(card.id);
      }
      _showingBack = false;
    });
    _flipController.showFront();
    _checkpoint.persist();
  }

  /// Puts a card the toast's Undo brought back at the front of bucket 0, so
  /// cram returns to the card the delete took it off — unseen, which is where
  /// bucket 0 means it stands.
  ///
  /// The wait on [studyAllCardsProvider] is what makes it stick. [_syncCards]
  /// drops any held card the provider's list no longer has, and re-adding
  /// before the restore has landed there would have the card dropped again on
  /// the very next build — permanently, since the held map is only ever
  /// refreshed *from* itself and so can never re-admit a card it has lost.
  Future<void> _returnRestoredCard(String cardId) async {
    final live = await ref.read(studyAllCardsProvider.future);
    if (!mounted) return;
    final held = _cardsById;
    if (held == null) return;
    final restored = live.where((c) => c.id == cardId).firstOrNull;
    if (restored == null) return;
    setState(() {
      held[restored.id] = restored;
      _sourceIds.add(restored.id);
      _bucket0.remove(restored.id);
      _bucket0.insert(0, restored.id);
      _showingBack = false;
    });
    _flipController.showFront();
    _checkpoint.persist();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cardsAsync = ref.watch(studyAllCardsProvider.settled);
    final cards = cardsAsync.valueOrNull;
    if (cards != null) _syncCards(_pool(cards));

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: _cardsById == null
            ? const Center(child: CircularProgressIndicator())
            // Wrapped even once every card is mastered, so the last decision
            // can still be stepped back from the completion screen.
            : StudyKeyboardShortcuts(
                onSpace: _handleFlip,
                showingBack: _showingBack,
                onUndo: _canUndo ? _undo : null,
                onRedo: _canRedo ? _redo : null,
                child: _emptied
                    ? _CramEmpty(onDone: () => Navigator.of(context).pop())
                    : _complete
                    ? _CramComplete(
                        onDone: () => Navigator.of(context).pop(),
                        onUndo: _canUndo ? _undo : null,
                      )
                    : Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          children: [
                            Row(
                              children: [
                                IconButton(
                                  onPressed: () => Navigator.of(context).pop(),
                                  icon: const Icon(PhosphorIconsRegular.x),
                                  tooltip: 'Close',
                                ),
                                // Balances the two history buttons on the right, so
                                // the title stays centred.
                                const SizedBox(width: 48),
                                const Spacer(),
                                Text(
                                  'Cram mode',
                                  style: theme.textTheme.titleMedium,
                                ),
                                const Spacer(),
                                StudyHistoryControls(
                                  onUndo: _canUndo ? _undo : null,
                                  onRedo: _canRedo ? _redo : null,
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            _BucketProgressBar(
                              bucket0: _bucket0.length,
                              bucket1: _bucket1.length,
                              bucket2: _bucket2.length,
                            ),
                            Expanded(
                              child: Center(
                                // Same sizing as a review session's card: take the
                                // whole free area, capped so a very large or very
                                // tall window keeps card proportions.
                                child: LayoutBuilder(
                                  builder: (context, constraints) => SizedBox(
                                    width: math.min(constraints.maxWidth, 760),
                                    height: math.min(
                                      constraints.maxHeight,
                                      720,
                                    ),
                                    child: GestureDetector(
                                      onHorizontalDragUpdate: (details) {
                                        if (_exiting) return;
                                        // Glued to the pointer. Going through the spring
                                        // rather than a plain field means grabbing a card
                                        // that is still springing back picks it up where
                                        // it actually is, with no jump.
                                        _cardX.jumpTo(
                                          _cardX.value + details.delta.dx,
                                        );
                                      },
                                      onHorizontalDragEnd: (details) {
                                        if (_exiting) return;
                                        final velocity =
                                            details.velocity.pixelsPerSecond.dx;
                                        // Decide on where the flick is *heading*, not
                                        // where the finger happened to stop, so a short
                                        // fast throw commits and a long slow drag that
                                        // stalls at the edge does not.
                                        final projected =
                                            _cardX.value +
                                            projectMomentum(velocity);
                                        if (projected.abs() >
                                            _commitThreshold) {
                                          _decide(
                                            projected > 0,
                                            velocity: velocity,
                                          );
                                        } else {
                                          _cardX.animateTo(
                                            0,
                                            velocity: velocity,
                                            spring: _snapBackSpring,
                                          );
                                        }
                                      },
                                      child: AnimatedScale(
                                        scale: _exiting ? 0.8 : 1.0,
                                        duration: _exitDuration,
                                        curve: VoyagerSpring.moveCurve,
                                        child: AnimatedOpacity(
                                          opacity: _exiting ? 0.0 : 1.0,
                                          duration: _exitDuration,
                                          child: AnimatedBuilder(
                                            animation: _cardX.controller,
                                            builder: (context, child) =>
                                                Transform.translate(
                                                  offset: Offset(
                                                    _cardX.value,
                                                    0,
                                                  ),
                                                  child: child,
                                                ),
                                            child: _cramCard(theme),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 16),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                GlassButton(
                                  width: 56,
                                  height: 56,
                                  borderRadius: BorderRadius.circular(28),
                                  color: theme.colorScheme.error,
                                  icon: const Icon(
                                    PhosphorIconsRegular.arrowLeft,
                                  ),
                                  onPressed: () => _decide(false),
                                ),
                                const SizedBox(width: 24),
                                GlassButton(
                                  width: 56,
                                  height: 56,
                                  borderRadius: BorderRadius.circular(28),
                                  color: const Color(0xFF4CAF7D),
                                  icon: const Icon(
                                    PhosphorIconsRegular.arrowRight,
                                  ),
                                  onPressed: () => _decide(true),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
              ),
      ),
    );
  }

  Widget _cramCard(ThemeData theme) {
    final card = _current!;
    final vc = VoyagerColors.of(context);
    // Rebuilt off the media module, so an image arriving mid-run lands on the
    // card it belongs to.
    final images = ref
        .watch(studyCardImagesProvider.settled)
        .valueOrNull?[card.id];
    final source = studyCardSourceName(
      card,
      frameDeckId: widget.deckId,
      decksById: {
        for (final deck
            in ref.watch(studyAllDecksProvider.settled).valueOrNull ??
                const <StudyDeck>[])
          deck.id: deck,
      },
    );
    Widget face(
      String text, {
      List<MediaAsset> pictures = const [],
      bool accent = false,
    }) => Container(
      // Infinities collapse to whatever the page lays out for the card, so the
      // face fills its slot instead of shrink-wrapping short text.
      width: double.infinity,
      height: double.infinity,
      padding: const EdgeInsets.all(36),
      decoration: BoxDecoration(
        color: theme.cardTheme.color ?? theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: vc.strongHairline),
        boxShadow: vc.surfaceShadow(),
      ),
      // The card no longer grows with its text, so long content scrolls
      // inside the face rather than overflowing it.
      child: Stack(
        fit: StackFit.expand,
        // The label sits out in the face's padding band, above the content.
        clipBehavior: Clip.none,
        children: [
          StudyCardFace(
            text: text,
            images: pictures,
            style: theme.textTheme.headlineMedium?.copyWith(
              color: accent
                  ? theme.colorScheme.primary
                  : theme.colorScheme.onSurface,
            ),
          ),
          if (source != null)
            Positioned(
              left: -20,
              right: -20,
              top: -24,
              child: StudyCardSourceLabel(source),
            ),
        ],
      ),
    );

    // The same menu a tile in the deck grid gives, so a card is the same
    // object here as it is there.
    return ContextMenuRegion(
      itemsBuilder: () => studyCardMenuItems(
        card: card,
        onEdit: _editCurrent,
        onReverse: _reverseCurrent,
        // No onResetProgress: cram must not touch persisted SRS metadata, so
        // the item is not offered here — see studyCardMenuItems.
        onDelete: _deleteCurrent,
      ),
      child: StudyFlipCard(
        controller: _flipController,
        onFlipChanged: (back) => setState(() => _showingBack = back),
        front: face(card.frontText, pictures: images?.front ?? const []),
        back: face(
          card.backText,
          pictures: images?.back ?? const [],
          accent: true,
        ),
      ),
    );
  }
}

class _BucketProgressBar extends StatelessWidget {
  const _BucketProgressBar({
    required this.bucket0,
    required this.bucket1,
    required this.bucket2,
  });

  final int bucket0;
  final int bucket1;
  final int bucket2;

  @override
  Widget build(BuildContext context) {
    final total = bucket0 + bucket1 + bucket2;
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: SizedBox(
        height: 8,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final w = constraints.maxWidth;
            double widthFor(int n) => total == 0 ? 0 : w * n / total;
            return Row(
              children: [
                Container(width: widthFor(bucket0), color: _kBucketFailColor),
                Container(width: widthFor(bucket1), color: _kBucketMidColor),
                Container(width: widthFor(bucket2), color: _kBucketDoneColor),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _CramComplete extends StatelessWidget {
  const _CramComplete({required this.onDone, this.onUndo});

  final VoidCallback onDone;

  /// Steps back into the session for the card decided last — null when there
  /// is nothing to step back to.
  final VoidCallback? onUndo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onUndo = this.onUndo;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            PhosphorIconsRegular.checkCircle,
            size: 48,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(height: 16),
          Text('All cards mastered', style: theme.textTheme.titleLarge),
          const SizedBox(height: 20),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (onUndo != null) ...[
                GlassButton(onPressed: onUndo, label: 'Previous card'),
                const SizedBox(width: 12),
              ],
              GlassButton(onPressed: onDone, label: 'Back to deck'),
            ],
          ),
        ],
      ),
    );
  }
}

/// Shown when every card has been deleted out from under a running cram — the
/// buckets are empty, but nothing was mastered.
class _CramEmpty extends StatelessWidget {
  const _CramEmpty({required this.onDone});

  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            PhosphorIconsRegular.cardsThree,
            size: 48,
            color: theme.colorScheme.onSurface.withValues(alpha: 0.4),
          ),
          const SizedBox(height: 16),
          Text(
            'This deck has no cards left',
            style: theme.textTheme.titleLarge,
          ),
          const SizedBox(height: 20),
          GlassButton(onPressed: onDone, label: 'Back to deck'),
        ],
      ),
    );
  }
}
