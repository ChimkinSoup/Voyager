import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/features/gaia/companion/gaia_button.dart';
import 'package:voyager/features/gaia/companion/gaia_card_text_field.dart';
import 'package:voyager/features/gaia/companion/gaia_controller.dart';
import 'package:voyager/features/gaia/companion/gaia_controls.dart';
import 'package:voyager/features/gaia/companion/gaia_memory_card.dart';
import 'package:voyager/features/gaia/companion/gaia_memory_review.dart';
import 'package:voyager/features/gaia/companion/gaia_notch.dart';
import 'package:voyager/features/gaia/companion/gaia_orb_materials.dart';
import 'package:voyager/features/gaia/companion/gaia_settings_panel.dart';
import 'package:voyager/features/gaia/companion/gaia_spinner.dart';
import 'package:voyager/features/gaia/companion/gaia_style.dart';
import 'package:voyager/features/gaia/companion/gaia_text_field.dart';
import 'package:voyager/features/gaia/companion/gaia_toast.dart';
import 'package:voyager/features/gaia/companion/gaia_topic_picker.dart';
import 'package:voyager/features/gaia/gaia_pipe.dart';
import 'package:voyager/features/gaia/host/gaia_memories.dart';

/// The topic in view for memories in no topic (GAIA_MEMORY_TOPICS_HLD.md
/// §3.1).
const _unsorted = '';

/// A reveal's glide into place, over the last two screens.
const _revealGlide = Duration(milliseconds: 450);

/// What's dragged on the tab: a memory's card onto a topic, or a topic's
/// chip onto another or onto All memories, for the root.
sealed class _Dragged {
  const _Dragged(this.id);

  final String id;
}

class _DraggedMemory extends _Dragged {
  const _DraggedMemory(super.id);
}

class _DraggedTopic extends _Dragged {
  const _DraggedTopic(super.id);
}

/// The settings panel's Memories tab (GAIA_SETTINGS_HLD.md §5): one scroll
/// with the search, a breadcrumb and the topic in view's subtopics as chips
/// instead of a tree, the inbox, then the memories of the topic in view.
/// Everything the Gaia page's Memories tab does, through the pipe.
class GaiaMemoriesTab extends StatefulWidget {
  const GaiaMemoriesTab({super.key, required this.controller, this.askChat});

  final GaiaController controller;

  /// The review's Ask Gaia chat, while it shows one (GAIA_SETTINGS_HLD.md §7).
  final Widget? askChat;

  @override
  State<GaiaMemoriesTab> createState() => _GaiaMemoriesTabState();
}

class _GaiaMemoriesTabState extends State<GaiaMemoriesTab> {
  GaiaController get _controller => widget.controller;

  /// The topic in view: null for every memory, [_unsorted] for those in
  /// none.
  String? _topic;

  /// Whether a topic shows its subtopics' memories too.
  var _subtopics = true;

  var _showArchived = false;

  /// Whether the inbox is open; null for its default: open at All memories
  /// and in a search, folded in a topic, whose own memories it would bury.
  bool? _showInbox;

  var _showPinned = true;
  var _showRemembered = true;

  /// The search box, whose context reaches the tab's scroll from anywhere.
  final _searchKey = GlobalKey();

  /// Where each folding section starts, scrolled back to when it's folded
  /// from its stuck heading.
  final _inboxKey = GlobalKey();
  final _pinnedKey = GlobalKey();
  final _rememberedKey = GlobalKey();
  final _archivedKey = GlobalKey();

  /// Set while a reveal clears the search, which happens during a build.
  var _revealing = false;

  void _clearForReveal() {
    _revealing = true;
    _search.clear();
    _revealing = false;
  }

  final _search = TextEditingController();

  /// Esc clears the search, then lets go of it, so the next Esc closes
  /// the panel.
  late final _searchFocus = FocusNode(
    debugLabel: 'gaia memories search',
    onKeyEvent: (node, event) {
      if (event is! KeyDownEvent ||
          event.logicalKey != LogicalKeyboardKey.escape) {
        return KeyEventResult.ignored;
      }
      if (_search.text.isNotEmpty) {
        _search.clear();
      } else {
        node.unfocus();
      }
      return KeyEventResult.handled;
    },
  );

  /// The memory a recall chip asked for, shown and edged until the view
  /// changes.
  String? _highlighted;
  final _highlightKey = GlobalKey();

  /// Whether a reveal is still looking for its card, stepping down the
  /// list: hidden meanwhile, so what shows is one glide, not the jumps.
  var _locating = false;

  /// The topic chip being renamed in place, and the new topic being named
  /// in the strip.
  String? _renaming;
  var _naming = false;

  @override
  void initState() {
    super.initState();
    _search.addListener(() {
      // A reveal clears it mid-build, and sets what it needs itself.
      if (_revealing) return;
      setState(() => _highlighted = null);
    });
  }

  /// Whether the list has just scrolled: until it settles, a card passing
  /// under a still cursor waits to take its hover, since each one building
  /// its hover look was most of a fast wheel scroll's frame.
  final _scrolling = ValueNotifier(false);
  Timer? _settle;

  bool _onScroll(ScrollUpdateNotification notification) {
    if (notification.depth != 0) return false;
    _scrolling.value = true;
    _settle?.cancel();
    _settle = Timer(
      const Duration(milliseconds: 150),
      () => _scrolling.value = false,
    );
    return false;
  }

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    _settle?.cancel();
    _scrolling.dispose();
    super.dispose();
  }

  void _show(String? topic) => setState(() {
    _topic = topic;
    _showInbox = null;
    _highlighted = null;
    _renaming = null;
    _naming = false;
  });

  /// [action], with a refusal said in a toast titled [failed]; whether it
  /// went through.
  Future<bool> _run(Future<void> Function() action, String failed) async {
    try {
      await action();
      return true;
    } on GaiaPipeException catch (error) {
      if (mounted) {
        showGaiaToast(
          context,
          mark: GaiaToastMark.error,
          title: failed,
          body: error.message,
        );
      }
      return false;
    }
  }

  Future<bool> _write(
    String method,
    Map<String, Object?> params, {
    String failed = "Couldn't save that",
  }) => _run(() => _controller.writeMemories(method, params), failed);

  /// The sweep's [suggestion] decided (GAIA_MEMORY_TOPICS_HLD.md §27.4) as
  /// [GaiaController.decideSuggestion] does, then said in a toast titled
  /// [done] that offers to undo it.
  Future<void> _decideSuggestion(
    GaiaMemorySuggestion suggestion,
    String done, {
    bool accept = false,
    String? keep,
    String? text,
  }) async {
    // Said before it's decided: a merged topic is gone after.
    final heading = gaiaSuggestionHeading(
      suggestion,
      GaiaTopicTree(_controller.memoryList?.topics ?? const []),
    ).replaceFirst(RegExp(r'\?$'), '');
    Future<void> Function()? undo;
    if (!await _run(
          () async => undo = await _controller.decideSuggestion(
            suggestion,
            accept: accept,
            keep: keep,
            text: text,
          ),
          "Couldn't save that",
        ) ||
        !mounted) {
      return;
    }
    showGaiaToast(
      context,
      mark: GaiaToastMark.done,
      title: done,
      body: heading,
      onUndo: () => unawaited(_run(undo!, "Couldn't undo it")),
    );
  }

  /// The memory a recall chip asked for, taken from the controller: the
  /// view cleared so nothing hides it, then scrolled to once it's built.
  void _takeReveal(GaiaMemoryList list) {
    if (_controller.revealInbox) {
      _controller.revealInbox = false;
      _topic = null;
      _clearForReveal();
      _highlighted = null;
      _showInbox = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final inbox = _inboxKey.currentContext;
        final search = _searchKey.currentContext;
        if (!mounted) return;
        if (inbox != null) {
          unawaited(
            Scrollable.ensureVisible(inbox, duration: GaiaMotion.quick),
          );
        } else if (search != null) {
          Scrollable.of(search).position.jumpTo(0);
        }
      });
    }
    final id = _controller.revealMemoryId;
    if (id == null) return;
    _controller.revealMemoryId = null;
    final memory = list.memories.where((memory) => memory.id == id).firstOrNull;
    if (memory == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        showGaiaToast(
          context,
          mark: GaiaToastMark.info,
          title: 'Not found',
          body: 'That memory is gone.',
        );
      });
      return;
    }
    _topic = null;
    _clearForReveal();
    _highlighted = id;
    _locating = true;
    if (memory.status == GaiaMemoryStatus.archived) _showArchived = true;
    if (memory.status == GaiaMemoryStatus.proposed) _showInbox = true;
    if (memory.status == GaiaMemoryStatus.active) {
      if (memory.pinned) {
        _showPinned = true;
      } else {
        _showRemembered = true;
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToHighlight(0));
  }

  /// Scrolls to the highlighted card. The lists build their cards lazily, so
  /// one far down isn't built yet: the tab steps down a screen at a time,
  /// hidden, until it is, then shows two screens above it and glides there.
  void _scrollToHighlight(int steps) {
    if (!mounted) return;
    if (_highlighted == null) {
      _located();
      return;
    }
    final card = _highlightKey.currentContext;
    if (card != null) {
      _located();
      if (steps == 0) {
        unawaited(
          Scrollable.ensureVisible(
            card,
            alignment: 0.3,
            duration: GaiaMotion.quick,
          ),
        );
        return;
      }
      final box = card.findRenderObject()! as RenderBox;
      final position = Scrollable.of(card).position;
      final target = RenderAbstractViewport.of(box)
          .getOffsetToReveal(box, 0.3)
          .offset
          .clamp(position.minScrollExtent, position.maxScrollExtent);
      position.jumpTo(
        (target - position.viewportDimension * 2).clamp(
          position.minScrollExtent,
          target,
        ),
      );
      unawaited(
        position.animateTo(
          target,
          duration: _revealGlide,
          curve: GaiaMotion.travel,
        ),
      );
      return;
    }
    final search = _searchKey.currentContext;
    if (search == null || steps > 200) {
      _located();
      return;
    }
    final position = Scrollable.of(search).position;
    if (steps == 0) {
      position.jumpTo(0);
    } else if (position.pixels >= position.maxScrollExtent) {
      _located();
      return;
    } else {
      position.jumpTo(
        (position.pixels + position.viewportDimension * 0.8).clamp(
          0,
          position.maxScrollExtent,
        ),
      );
    }
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _scrollToHighlight(steps + 1),
    );
  }

  /// A section that folds: its heading stays at the top while the section
  /// scrolls under it, so it folds from anywhere in it, and folding it from
  /// there goes back up to where it starts.
  Widget _section(
    GlobalKey start,
    String heading, {
    required bool shown,
    required VoidCallback onFold,
    required List<Widget> slivers,
  }) => SliverMainAxisGroup(
    slivers: [
      SliverToBoxAdapter(child: SizedBox.shrink(key: start)),
      PinnedHeaderSliver(
        // A fade under it, over what follows and taking no room, so what
        // scrolls under it doesn't meet a hard edge.
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            ColoredBox(
              color: Theme.of(context).scaffoldBackgroundColor,
              child: _FoldHeading(
                heading,
                shown: shown,
                onTap: () {
                  setState(onFold);
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    final context = start.currentContext;
                    if (context == null) return;
                    unawaited(
                      Scrollable.ensureVisible(
                        context,
                        alignmentPolicy:
                            ScrollPositionAlignmentPolicy.keepVisibleAtStart,
                      ),
                    );
                  });
                },
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: -10,
              height: 10,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Theme.of(context).scaffoldBackgroundColor,
                        Theme.of(
                          context,
                        ).scaffoldBackgroundColor.withValues(alpha: 0),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      if (shown) ...slivers,
    ],
  );

  /// The tab shown again once a reveal is done looking.
  void _located() {
    if (_locating) setState(() => _locating = false);
  }

  @override
  Widget build(BuildContext context) {
    final list = _controller.memoryList;
    if (list == null) {
      return const GaiaPanelScroll(
        slivers: [SliverToBoxAdapter(child: SizedBox.shrink())],
      );
    }
    if (_controller.review case final review?) {
      return GaiaMemoryReviewView(
        controller: _controller,
        review: review,
        chat: widget.askChat,
      );
    }
    _takeReveal(list);
    final tree = GaiaTopicTree(list.topics);
    final topic =
        _topic == null || _topic == _unsorted || tree.path(_topic!).isNotEmpty
        ? _topic
        : null;
    final query = _search.text.trim().toLowerCase();
    final named = {
      for (final topic in list.topics)
        if (query.isNotEmpty && topic.name.toLowerCase().contains(query))
          topic.id,
    };
    bool matches(GaiaMemory memory) =>
        query.isEmpty ||
        memory.text.toLowerCase().contains(query) ||
        memory.tags.any((tag) => tag.toLowerCase().contains(query)) ||
        memory.topicIds.any(named.contains);
    bool unsorted(GaiaMemory memory) =>
        memory.topicIds.every((id) => tree.path(id).isEmpty);
    // A memory dropped on a topic leaves the ones it has in the topic in
    // view's subtree, or every one it has from All and Unsorted.
    final moveWithin = topic == null || topic == _unsorted
        ? null
        : tree.subtree(topic);
    final scope = moveWithin == null || _subtopics ? moveWithin : {topic!};
    bool inScope(GaiaMemory memory) => switch (topic) {
      null => true,
      _unsorted => unsorted(memory),
      _ => memory.topicIds.any(scope!.contains),
    };
    final newest = list.memories.reversed;
    final inbox = [
      for (final memory in list.memories)
        // Across every topic, as on the page.
        if (memory.status == GaiaMemoryStatus.proposed && matches(memory))
          memory,
    ];
    List<GaiaMemory> filed(bool Function(GaiaMemory) test) => [
      for (final memory in newest)
        if (memory.status != GaiaMemoryStatus.proposed &&
            matches(memory) &&
            inScope(memory) &&
            test(memory))
          memory,
    ];
    final pinned = filed(
      (memory) => memory.status == GaiaMemoryStatus.active && memory.pinned,
    );
    final active = filed(
      (memory) => memory.status == GaiaMemoryStatus.active && !memory.pinned,
    );
    final archived = filed(
      (memory) => memory.status == GaiaMemoryStatus.archived,
    );
    final pins = [
      for (final pin in list.pins)
        if (matches(pin.memory)) pin,
    ];
    final merges = [
      for (final merge in list.merges)
        if (query.isEmpty ||
            named.contains(merge.from.id) ||
            named.contains(merge.into.id))
          merge,
    ];
    final byId = {for (final memory in list.memories) memory.id: memory};
    // The weekly sweep's (GAIA_MEMORY_TOPICS_HLD.md §27.4); its placements
    // show on their Unsorted rows instead.
    final sweeps = [
      for (final suggestion in list.suggestions)
        if (suggestion.kind != GaiaSuggestionKind.place &&
            (query.isEmpty ||
                suggestion.topicIds.any(named.contains) ||
                suggestion.memoryIds.any(
                  (id) => byId[id] != null && matches(byId[id]!),
                )))
          suggestion,
    ];
    // What a chip counts and its topic shows: remembered and archived ones.
    final shelved = [
      for (final memory in list.memories)
        if (memory.status != GaiaMemoryStatus.proposed && matches(memory))
          memory,
    ];
    int count(String id) {
      final ids = tree.subtree(id);
      return shelved
          .where((memory) => memory.topicIds.any(ids.contains))
          .length;
    }

    final toSort = topic == _unsorted
        ? [...pinned, ...active, if (_showArchived) ...archived]
        : const <GaiaMemory>[];
    final sortedHere = [
      for (final memory in toSort)
        if (_controller.memorySorted.containsKey(memory.id)) memory.id,
    ];

    Widget card(GaiaMemory memory) => _MemoryCard(
      key: memory.id == _highlighted ? _highlightKey : ValueKey(memory.id),
      controller: _controller,
      memory: memory,
      tree: tree,
      moveWithin: moveWithin,
      newUnder: topic == null || topic == _unsorted ? null : topic,
      highlighted: memory.id == _highlighted,
      sorted: unsorted(memory) ? _controller.memorySorted[memory.id] : null,
      scrolling: _scrolling,
      write: _write,
      run: _run,
    );

    // Built as they scroll in: a few hundred cards at once is a slow frame.
    Widget cards(List<GaiaMemory> memories) => SliverList.builder(
      itemCount: memories.length,
      itemBuilder: (context, i) => card(memories[i]),
    );
    final showInbox = _showInbox ?? (topic == null || query.isNotEmpty);

    final settings = _controller.settings;
    final tidyOn = settings['tidyMemories'] == true;
    final tidyHere =
        tidyOn && settings['tidyMemoriesDevice'] == _controller.deviceId;
    // On by default with no device yet isn't another computer's (§27.7).
    final tidyElsewhere =
        tidyOn && !tidyHere && settings['tidyMemoriesDevice'] != '';
    final tab = CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            _searchFocus.requestFocus,
        const SingleActivator(LogicalKeyboardKey.f2): () {
          if (topic != null && topic != _unsorted) {
            setState(() => _renaming = topic);
          }
        },
      },
      // The tab's own scope, so its keys beat the shell's (Ctrl+F is Gaia's
      // chat search there), and a text box letting go leaves focus here.
      child: FocusScope(
        autofocus: true,
        child: GaiaPanelScroll(
          key: const PageStorageKey('gaia panel memories'),
          slivers: [
            const SliverToBoxAdapter(
              child: GaiaPanelNote(
                'Gaia adds the ones that fit to each message you send, '
                'whichever agent answers, and pinned ones go in every chat. Save '
                'one yourself with /remember. What Gaia offers, or notices once '
                'a chat goes quiet, waits in the inbox.',
              ),
            ),
            SliverToBoxAdapter(
              child: GaiaPanelSwitch(
                title: 'Keep what Gaia notices without asking',
                subtitle:
                    'What Gaia picks out of a chat once it goes quiet skips the '
                    'inbox. What an agent offers mid-chat still waits for you.',
                value: settings['autoAcceptCurator'] == true,
                onChanged: (value) => unawaited(
                  _run(
                    () => _controller.putSettings({'autoAcceptCurator': value}),
                    'Not saved',
                  ),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: GaiaPanelSwitch(
                title: 'Tidy memories weekly',
                subtitle:
                    'Once a week, while this computer is idle, Gaia looks over '
                    'what changed for memories that say the same thing, '
                    "disagree or have gone out of date, and topics to merge or "
                    'rename, and finds topics for Unsorted ones. What it finds '
                    'waits in the inbox here.'
                    '${tidyElsewhere ? ' On for another computer; turning it '
                              'on here moves it.' : ''}',
                value:
                    tidyHere ||
                    (tidyOn && settings['tidyMemoriesDevice'] == ''),
                onChanged: (value) => unawaited(
                  _run(
                    () => _controller.putSettings({
                      'tidyMemories': value,
                      if (value) 'tidyMemoriesDevice': _controller.deviceId,
                    }),
                    'Not saved',
                  ),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
                child: GaiaTextField(
                  key: _searchKey,
                  controller: _search,
                  focusNode: _searchFocus,
                  hintText: 'Search memories and topics (Ctrl+F)',
                  style: kGaiaPanelFieldStyle,
                  fill: gaiaPanelFieldFill(context),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: _Breadcrumb(
                tree: tree,
                topic: topic,
                subtopics: _subtopics,
                onSubtopics: (value) => setState(() => _subtopics = value),
                onShow: _show,
                accepts: (dragged, onto) => _accepts(tree, dragged, onto),
                onDrop: (dragged, onto) => _drop(dragged, onto, moveWithin),
                // F2, or Rename on the chip before going in.
                rename: _renaming != null && _renaming == topic
                    ? _NameField(
                        key: ValueKey('rename crumb $topic'),
                        initial: tree[topic!]!.name,
                        onDone: (name) {
                          setState(() => _renaming = null);
                          if (name != null &&
                              name.isNotEmpty &&
                              name != tree[topic]?.name) {
                            unawaited(
                              _write('renameTopic', {
                                'topicId': topic,
                                'name': name,
                              }, failed: 'Not renamed'),
                            );
                          }
                        },
                      )
                    : null,
              ),
            ),
            SliverToBoxAdapter(
              child: _strip(
                tree,
                topic,
                list.projects,
                query,
                named,
                count,
                shelved.where(unsorted).length,
                moveWithin,
              ),
            ),
            SliverToBoxAdapter(
              child: _reviewBar(list, tree, topic, scope, unsorted),
            ),
            if (inbox.isNotEmpty ||
                pins.isNotEmpty ||
                merges.isNotEmpty ||
                sweeps.isNotEmpty)
              _section(
                _inboxKey,
                'Inbox '
                '(${inbox.length + pins.length + merges.length + sweeps.length})',
                shown: showInbox,
                onFold: () => _showInbox = !showInbox,
                slivers: [
                  // In the Inbox deck's order: proposed memories oldest first,
                  // then pin and merge suggestions.
                  cards(inbox),
                  SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final pin in pins)
                          _SuggestionRow(
                            key: ValueKey('pin ${pin.memory.id}'),
                            icon: Icons.push_pin_outlined,
                            title: pin.memory.text,
                            why: 'Pin this? ${pin.why}.',
                            yes: 'Pin',
                            no: 'Not now',
                            onYes: () => _write('pinMemory', {
                              'memoryId': pin.memory.id,
                              'pinned': true,
                            }, failed: 'Not pinned'),
                            onNo: () =>
                                _write('pinLater', {'memoryId': pin.memory.id}),
                          ),
                        for (final merge in merges)
                          _SuggestionRow(
                            key: ValueKey(
                              'merge ${merge.from.id} ${merge.into.id}',
                            ),
                            icon: Icons.merge,
                            title:
                                'Merge "${tree.path(merge.from.id).join(' › ')}" '
                                'into "${tree.path(merge.into.id).join(' › ')}"?',
                            why: '${merge.why}.',
                            yes: 'Merge',
                            no: 'Keep both',
                            onYes: () => _write('mergeTopic', {
                              'topicId': merge.from.id,
                              'intoId': merge.into.id,
                            }, failed: "Couldn't merge"),
                            onNo: () => _write('keepApart', {
                              'topicId': merge.from.id,
                              'intoId': merge.into.id,
                            }),
                          ),
                        for (final suggestion in sweeps)
                          _SweepRow(
                            key: ValueKey('sweep ${suggestion.id}'),
                            suggestion: suggestion,
                            memories: byId,
                            tree: tree,
                            onDecide: _decideSuggestion,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            if (toSort.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      GaiaButton(
                        label: _controller.memorySorting
                            ? 'Sorting…'
                            : 'Sort these',
                        icon: Icons.auto_awesome,
                        size: 30,
                        padding: 12,
                        onPressed: _controller.memorySorting
                            ? null
                            : () => unawaited(_controller.sortMemories(toSort)),
                      ),
                      if (sortedHere.isNotEmpty)
                        GaiaButton(
                          label: 'Accept all (${sortedHere.length})',
                          icon: Icons.done_all,
                          size: 30,
                          padding: 12,
                          onPressed: () async {
                            for (final id in sortedHere) {
                              if (!await _run(
                                () => _controller.acceptSorted(id),
                                "Couldn't file it",
                              )) {
                                break;
                              }
                            }
                          },
                        ),
                      if (_controller.memorySortError case final error?)
                        Text(
                          error,
                          style: GaiaType.label.copyWith(
                            color: kGaiaStatusRose,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            if (pinned.isNotEmpty)
              _section(
                _pinnedKey,
                'Pinned (${pinned.length})',
                shown: _showPinned,
                onFold: () => _showPinned = !_showPinned,
                slivers: [cards(pinned)],
              ),
            _section(
              _rememberedKey,
              active.isEmpty ? 'Remembered' : 'Remembered (${active.length})',
              shown: _showRemembered,
              onFold: () => _showRemembered = !_showRemembered,
              slivers: [
                if (active.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
                      child: Text(
                        query.isEmpty
                            ? 'Nothing here yet.'
                            : 'Nothing matches.',
                        style: GaiaType.row.copyWith(color: GaiaInk.muted),
                      ),
                    ),
                  ),
                cards(active),
              ],
            ),
            if (archived.isNotEmpty)
              _section(
                _archivedKey,
                'Archived (${archived.length})',
                shown: _showArchived,
                onFold: () => _showArchived = !_showArchived,
                slivers: [cards(archived)],
              ),
          ],
        ),
      ),
    );
    return AnimatedOpacity(
      // Hidden at once, and shown with a fade where the glide starts.
      opacity: _locating ? 0 : 1,
      duration: _locating ? Duration.zero : GaiaMotion.quick,
      child: IgnorePointer(
        ignoring: _locating,
        child: NotificationListener<ScrollUpdateNotification>(
          onNotification: _onScroll,
          child: tab,
        ),
      ),
    );
  }

  /// The review bar (GAIA_SETTINGS_HLD.md §5.2 item 4): what's waiting in
  /// the inbox with Review, and Review these for the topic in view's
  /// remembered memories, or Unsorted's. Counted without the search.
  Widget _reviewBar(
    GaiaMemoryList list,
    GaiaTopicTree tree,
    String? topic,
    Set<String>? scope,
    bool Function(GaiaMemory memory) unsorted,
  ) {
    final waiting = list.memories
        .where((memory) => memory.status == GaiaMemoryStatus.proposed)
        .length;
    final suggestions =
        list.pins.length +
        list.merges.length +
        list.suggestions
            .where((suggestion) => suggestion.kind != GaiaSuggestionKind.place)
            .length;
    final here = topic == null
        ? 0
        : list.memories
              .where(
                (memory) =>
                    memory.status == GaiaMemoryStatus.active &&
                    (topic == _unsorted
                        ? unsorted(memory)
                        : memory.topicIds.any(scope!.contains)),
              )
              .length;
    if (waiting + suggestions == 0 && here == 0) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 10, 4, 0),
      child: Wrap(
        spacing: 10,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (waiting + suggestions > 0) ...[
            Text(
              [
                if (waiting > 0) '$waiting in the inbox',
                if (suggestions > 0)
                  '$suggestions ${suggestions == 1 ? 'suggestion' : 'suggestions'}',
              ].join(' · '),
              style: GaiaType.row.copyWith(color: GaiaInk.dim),
            ),
            GaiaButton(
              label: 'Review',
              icon: Icons.style_outlined,
              size: 30,
              padding: 12,
              onPressed: () =>
                  _controller.startReview(GaiaMemoryReview.inbox(_controller)),
            ),
          ],
          if (here > 0)
            GaiaButton(
              label: 'Review these ($here)',
              size: 30,
              padding: 12,
              color: GaiaInk.muted,
              onPressed: () => _controller.startReview(
                topic == _unsorted
                    ? GaiaMemoryReview.unsorted(_controller)
                    : GaiaMemoryReview.topic(
                        _controller,
                        scope!,
                        tree.path(topic!).join(' › '),
                      ),
              ),
            ),
        ],
      ),
    );
  }

  /// The topic in view's subtopics as chips (the roots at the top), then
  /// Unsorted at the root and + Topic. A search keeps the chips holding
  /// something it finds, or named by it.
  Widget _strip(
    GaiaTopicTree tree,
    String? topic,
    Set<String> projects,
    String query,
    Set<String> named,
    int Function(String id) count,
    int unsortedCount,
    Set<String>? moveWithin,
  ) {
    if (topic == _unsorted) return const SizedBox(height: 4);
    final children = [
      for (final child in tree.childrenOf(topic))
        if (query.isEmpty ||
            count(child.id) > 0 ||
            tree.subtree(child.id).any(named.contains))
          child,
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 2, 4, 4),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final child in children)
            if (_renaming == child.id)
              _NameField(
                key: ValueKey('rename ${child.id}'),
                initial: child.name,
                onDone: (name) {
                  setState(() => _renaming = null);
                  if (name != null && name != child.name) {
                    unawaited(
                      _write('renameTopic', {
                        'topicId': child.id,
                        'name': name,
                      }, failed: 'Not renamed'),
                    );
                  }
                },
              )
            else
              _TopicStripChip(
                key: ValueKey(child.id),
                label: child.name,
                count: count(child.id),
                drag: _DraggedTopic(child.id),
                onTap: () => _show(child.id),
                onMenu: (position) => showGaiaMenu(
                  context,
                  position,
                  _topicMenu(tree, child, projects),
                ),
                accepts: (dragged) => _accepts(tree, dragged, child.id),
                onDrop: (dragged) => _drop(dragged, child.id, moveWithin),
              ),
          if (topic == null)
            _TopicStripChip(
              label: 'Unsorted',
              count: unsortedCount,
              icon: Icons.inbox_outlined,
              onTap: () => _show(_unsorted),
            ),
          if (_naming)
            _NameField(
              key: const ValueKey('new topic'),
              initial: '',
              hint: topic == null ? 'New topic' : 'New subtopic',
              onDone: (name) async {
                setState(() => _naming = false);
                if (name == null || name.isEmpty) return;
                await _write('newTopic', {
                  'name': name,
                  'parentId': ?topic,
                }, failed: 'No topic made');
              },
            )
          else
            _TopicStripChip(
              label: topic == null ? '+ Topic' : '+ Subtopic',
              onTap: () => setState(() => _naming = true),
            ),
        ],
      ),
    );
  }

  /// A topic chip's right-click menu. A project's topic can be merged into,
  /// not merged away, and goes when its project is deleted
  /// (GAIA_MEMORY_TOPICS_HLD.md §7).
  List<GaiaMenuItem> _topicMenu(
    GaiaTopicTree tree,
    GaiaMemoryTopic topic,
    Set<String> projects,
  ) {
    final linked = projects.contains(topic.projectId);
    return [
      GaiaMenuItem(
        label: 'Rename',
        icon: Icons.edit_outlined,
        onPressed: () => setState(() => _renaming = topic.id),
      ),
      GaiaMenuItem(
        label: 'New subtopic',
        icon: Icons.add,
        onPressed: () => setState(() {
          _show(topic.id);
          _naming = true;
        }),
      ),
      GaiaMenuItem(
        label: 'Move under…',
        icon: Icons.subdirectory_arrow_right,
        onPressed: () => unawaited(_moveUnder(tree, topic)),
      ),
      if (!linked) ...[
        GaiaMenuItem(
          label: 'Merge into…',
          icon: Icons.merge,
          onPressed: () => unawaited(_merge(tree, topic)),
        ),
        GaiaMenuItem(
          label: 'Delete',
          icon: Icons.delete_outline,
          destructive: true,
          onPressed: () => unawaited(_delete(tree, topic)),
        ),
      ] else
        GaiaMenuItem(
          label: "A project's topic",
          detail: 'goes with its project',
          icon: Icons.folder_outlined,
          onPressed: () {},
        ),
    ];
  }

  List<GaiaTopicLine> _lines(
    GaiaTopicTree tree, {
    Set<String> except = const {},
  }) => [
    for (final line in gaiaTopicLines(tree))
      if (!except.contains(line.id)) line,
  ];

  Future<void> _moveUnder(GaiaTopicTree tree, GaiaMemoryTopic topic) async {
    final pick = await showGaiaTopicPicker(
      context,
      title: 'Move "${topic.name}" under',
      topics: _lines(tree, except: tree.subtree(topic.id)),
      topLevel: true,
    );
    if (pick == null) return;
    await _write('moveTopic', {
      'topicId': topic.id,
      'parentId': pick.topicId,
    }, failed: 'Not moved');
  }

  Future<void> _merge(GaiaTopicTree tree, GaiaMemoryTopic topic) async {
    final pick = await showGaiaTopicPicker(
      context,
      title: 'Merge "${topic.name}" into',
      topics: _lines(tree, except: {topic.id}),
    );
    final into = pick?.topicId;
    if (into == null || !mounted) return;
    final kept = tree.path(into).join(' › ');
    final confirmed = await _confirm(
      context,
      title: 'Merge "${topic.name}" into "$kept"?',
      message:
          'Its memories and subtopics move to $kept, and "${topic.name}" '
          'goes to the trash.',
      confirm: 'Merge',
    );
    if (!confirmed) return;
    if (await _write('mergeTopic', {
      'topicId': topic.id,
      'intoId': into,
    }, failed: "Couldn't merge")) {
      _show(into);
    }
  }

  Future<void> _delete(GaiaTopicTree tree, GaiaMemoryTopic topic) async {
    final parent = tree.parentOf(topic.id);
    final confirmed = await _confirm(
      context,
      title: 'Delete "${topic.name}"?',
      message: [
        'Its memories stay in their other topics, or go to Unsorted.',
        if (tree.childrenOf(topic.id).isNotEmpty)
          'Its subtopics move up to '
              '${parent == null ? 'the top level' : tree.path(parent).last}.',
      ].join(' '),
      confirm: 'Delete',
    );
    if (!confirmed) return;
    await _write('deleteTopic', {'topicId': topic.id}, failed: 'Not deleted');
  }

  /// Whether [dragged] can go onto [onto] (null for the root): a memory onto
  /// any topic; a topic not under itself or where it already is.
  bool _accepts(GaiaTopicTree tree, _Dragged dragged, String? onto) =>
      switch (dragged) {
        _DraggedMemory() => onto != null,
        _DraggedTopic(:final id) =>
          id != onto &&
              tree.parentOf(id) != onto &&
              (onto == null || !tree.subtree(id).contains(onto)),
      };

  /// A memory dropped onto topic [onto] moves there, or with Ctrl is added;
  /// a topic goes under it, or to the root for null.
  void _drop(_Dragged dragged, String? onto, Set<String>? moveWithin) =>
      unawaited(switch (dragged) {
        _DraggedMemory(:final id) when onto != null =>
          HardwareKeyboard.instance.isControlPressed
              ? _write('addMemoryTopic', {'memoryId': id, 'topicId': onto})
              : _write('moveMemory', {
                  'memoryId': id,
                  'topicId': onto,
                  'within': ?moveWithin?.toList(),
                }),
        _DraggedTopic(:final id) => _write('moveTopic', {
          'topicId': id,
          'parentId': onto,
        }, failed: 'Not moved'),
        _ => Future<bool>.value(false),
      });
}

/// Confirms something destructive, drawn as the panel's other dialogs.
Future<bool> _confirm(
  BuildContext context, {
  required String title,
  required String message,
  required String confirm,
}) async =>
    await showGaiaDialog<bool>(
      context: context,
      builder: (context) => GaiaDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          GaiaButton(
            label: 'Cancel',
            onPressed: () => Navigator.of(context).pop(false),
          ),
          GaiaButton(
            label: confirm,
            color: kGaiaStatusRose,
            onPressed: () => Navigator.of(context).pop(true),
          ),
        ],
      ),
    ) ??
    false;

/// The breadcrumb: All memories › CS246 › Assignments, each crumb a click
/// back to it and a place to drop a memory or topic. With a topic in view,
/// whether its subtopics' memories show too.
class _Breadcrumb extends StatelessWidget {
  const _Breadcrumb({
    required this.tree,
    required this.topic,
    required this.subtopics,
    required this.onSubtopics,
    required this.onShow,
    required this.accepts,
    required this.onDrop,
    this.rename,
  });

  /// The topic in view's name being typed, in place of its crumb.
  final Widget? rename;
  final GaiaTopicTree tree;
  final String? topic;
  final bool subtopics;
  final ValueChanged<bool> onSubtopics;
  final ValueChanged<String?> onShow;
  final bool Function(_Dragged dragged, String? onto) accepts;
  final void Function(_Dragged dragged, String? onto) onDrop;

  @override
  Widget build(BuildContext context) {
    final topic = this.topic;
    final ids = <String>[
      if (topic != null && topic != _unsorted)
        for (String? at = topic; at != null; at = tree.parentOf(at)) at,
    ].reversed.toList();
    final separator = Text(
      '›',
      style: GaiaType.row.copyWith(color: GaiaInk.faint),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 10, 4, 4),
      child: Row(
        children: [
          Expanded(
            child: Wrap(
              spacing: 4,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _Crumb(
                  label: 'All memories',
                  current: topic == null,
                  onTap: () => onShow(null),
                  accepts: (dragged) =>
                      dragged is _DraggedTopic && accepts(dragged, null),
                  onDrop: (dragged) => onDrop(dragged, null),
                ),
                if (topic == _unsorted) ...[
                  separator,
                  _Crumb(label: 'Unsorted', current: true, onTap: () {}),
                ],
                for (final id in ids) ...[
                  separator,
                  if (id == topic && rename != null)
                    rename!
                  else
                    _Crumb(
                      label: tree[id]!.name,
                      current: id == topic,
                      onTap: () => onShow(id),
                      accepts: (dragged) => accepts(dragged, id),
                      onDrop: (dragged) => onDrop(dragged, id),
                    ),
                ],
              ],
            ),
          ),
          if (topic != null &&
              topic != _unsorted &&
              tree.childrenOf(topic).isNotEmpty)
            GaiaPanelChoice(
              label: 'Include subtopics',
              selected: subtopics,
              onTap: () => onSubtopics(!subtopics),
            ),
        ],
      ),
    );
  }
}

class _Crumb extends StatefulWidget {
  const _Crumb({
    required this.label,
    required this.current,
    required this.onTap,
    this.accepts,
    this.onDrop,
  });

  final String label;
  final bool current;
  final VoidCallback onTap;
  final bool Function(_Dragged dragged)? accepts;
  final ValueChanged<_Dragged>? onDrop;

  @override
  State<_Crumb> createState() => _CrumbState();
}

class _CrumbState extends State<_Crumb> {
  var _hovered = false;

  @override
  Widget build(BuildContext context) {
    Widget crumb(bool over) => MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: GaiaMotion.quick,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          decoration: BoxDecoration(
            color: over || _hovered
                ? GaiaInk.hover
                : GaiaInk.hover.withValues(alpha: 0),
            borderRadius: BorderRadius.circular(GaiaRadius.chip),
            border: Border.all(
              color: over
                  ? Theme.of(context).colorScheme.primary
                  : Colors.transparent,
            ),
          ),
          child: Text(
            widget.label,
            style: GaiaType.row.copyWith(
              color: widget.current || _hovered
                  ? GaiaInk.bright
                  : GaiaInk.muted,
            ),
          ),
        ),
      ),
    );
    final accepts = widget.accepts;
    if (accepts == null) return crumb(false);
    return DragTarget<_Dragged>(
      onWillAcceptWithDetails: (details) => accepts(details.data),
      onAcceptWithDetails: (details) => widget.onDrop!(details.data),
      builder: (context, candidates, _) => crumb(candidates.isNotEmpty),
    );
  }
}

/// A chip in the topic strip: its name and count. A click goes into it; a
/// right-click opens [onMenu]; with [drag], it can be dragged onto another
/// topic, and it takes a memory or topic dropped on it.
class _TopicStripChip extends StatefulWidget {
  const _TopicStripChip({
    super.key,
    required this.label,
    required this.onTap,
    this.count,
    this.icon,
    this.drag,
    this.onMenu,
    this.accepts,
    this.onDrop,
  });

  final String label;
  final int? count;
  final IconData? icon;
  final VoidCallback onTap;
  final _Dragged? drag;
  final void Function(Offset position)? onMenu;
  final bool Function(_Dragged dragged)? accepts;
  final ValueChanged<_Dragged>? onDrop;

  @override
  State<_TopicStripChip> createState() => _TopicStripChipState();
}

class _TopicStripChipState extends State<_TopicStripChip> {
  var _hovered = false;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    Widget chip(bool over) => MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        onSecondaryTapUp: widget.onMenu == null
            ? null
            : (details) => widget.onMenu!(details.globalPosition),
        child: AnimatedContainer(
          duration: GaiaMotion.quick,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: over || _hovered
                ? GaiaInk.hover
                : GaiaInk.hover.withValues(alpha: 0),
            borderRadius: BorderRadius.circular(GaiaRadius.chip),
            border: Border.all(color: over ? accent : GaiaInk.hairline),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.icon case final icon?) ...[
                Icon(
                  icon,
                  size: 13,
                  color: _hovered ? GaiaInk.bright : GaiaInk.muted,
                ),
                const SizedBox(width: 5),
              ],
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 220),
                child: Text(
                  widget.label,
                  overflow: TextOverflow.ellipsis,
                  style: GaiaType.row.copyWith(
                    color: _hovered ? GaiaInk.bright : GaiaInk.dim,
                  ),
                ),
              ),
              if (widget.count case final count?) ...[
                const SizedBox(width: 6),
                Text(
                  '$count',
                  style: GaiaType.label.copyWith(color: GaiaInk.faint),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    final accepts = widget.accepts;
    Widget target = accepts == null
        ? chip(false)
        : DragTarget<_Dragged>(
            onWillAcceptWithDetails: (details) => accepts(details.data),
            onAcceptWithDetails: (details) => widget.onDrop!(details.data),
            builder: (context, candidates, _) => chip(candidates.isNotEmpty),
          );
    if (widget.drag case final drag?) {
      target = Draggable<_Dragged>(
        data: drag,
        dragAnchorStrategy: pointerDragAnchorStrategy,
        feedback: _dragLabel(context, widget.label),
        child: target,
      );
    }
    return target;
  }
}

/// A name typed in place: a topic renamed on its chip, or a new one in the
/// strip. Enter or a click away gives the name, Esc null.
class _NameField extends StatefulWidget {
  const _NameField({
    super.key,
    required this.initial,
    required this.onDone,
    this.hint,
  });

  final String initial;
  final String? hint;
  final ValueChanged<String?> onDone;

  @override
  State<_NameField> createState() => _NameFieldState();
}

class _NameFieldState extends State<_NameField> {
  late final _text = TextEditingController(text: widget.initial)
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.initial.length,
    );
  late final _focus = FocusNode(
    debugLabel: 'gaia topic name',
    onKeyEvent: (node, event) {
      if (event is! KeyDownEvent) return KeyEventResult.ignored;
      if (event.logicalKey == LogicalKeyboardKey.escape) {
        _finish(null);
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.enter ||
          event.logicalKey == LogicalKeyboardKey.numpadEnter) {
        _finish(_text.text.trim());
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
  );
  var _done = false;

  void _finish(String? name) {
    if (_done) return;
    _done = true;
    widget.onDone(name);
  }

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _finish(_text.text.trim());
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 200,
    child: GaiaTextField(
      controller: _text,
      focusNode: _focus,
      hintText: widget.hint,
      style: kGaiaPanelFieldStyle,
      fill: gaiaPanelFieldFill(context),
    ),
  );
}

/// What follows the pointer while a card or chip is dragged.
Widget _dragLabel(BuildContext context, String text) => Transform.translate(
  offset: const Offset(14, -12),
  child: Container(
    constraints: const BoxConstraints(maxWidth: 260),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: gaiaFloating(
      Theme.of(context).colorScheme,
      radius: GaiaRadius.row,
    ),
    child: Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: GaiaType.label.copyWith(
        color: GaiaInk.bright,
        decoration: TextDecoration.none,
      ),
    ),
  ),
);

/// A pin or merge suggestion in the inbox: what it is, why, and its two
/// answers.
class _SuggestionRow extends StatefulWidget {
  const _SuggestionRow({
    super.key,
    required this.icon,
    required this.title,
    required this.why,
    required this.yes,
    required this.no,
    required this.onYes,
    required this.onNo,
  });

  final IconData icon;
  final String title;
  final String why;
  final String yes;
  final String no;
  final Future<void> Function() onYes;
  final Future<void> Function() onNo;

  @override
  State<_SuggestionRow> createState() => _SuggestionRowState();
}

class _SuggestionRowState extends State<_SuggestionRow> {
  var _hovered = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => setState(() => _hovered = true),
    onExit: (_) => setState(() => _hovered = false),
    child: AnimatedContainer(
      duration: GaiaMotion.quick,
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
      decoration: BoxDecoration(
        color: _hovered ? GaiaInk.hover : GaiaInk.hover.withValues(alpha: 0),
        borderRadius: BorderRadius.circular(GaiaRadius.row),
      ),
      child: Row(
        children: [
          Icon(widget.icon, size: 16, color: kGaiaAstralGold),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.title,
                  style: GaiaType.row.copyWith(
                    color: _hovered ? GaiaInk.bright : GaiaInk.dim,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  widget.why,
                  style: GaiaType.label.copyWith(color: GaiaInk.muted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          GaiaButton(
            label: widget.no,
            size: 28,
            padding: 10,
            color: GaiaInk.muted,
            onPressed: () => unawaited(widget.onNo()),
          ),
          const SizedBox(width: 6),
          GaiaButton(
            label: widget.yes,
            size: 28,
            padding: 10,
            onPressed: () => unawaited(widget.onYes()),
          ),
        ],
      ),
    ),
  );
}

/// One of the weekly sweep's suggestions in the inbox
/// (GAIA_MEMORY_TOPICS_HLD.md §27.4): what it asks, the memories it names,
/// the model's why, and its buttons. Same thing's merged text can be edited
/// before Merge.
class _SweepRow extends StatefulWidget {
  const _SweepRow({
    super.key,
    required this.suggestion,
    required this.memories,
    required this.tree,
    required this.onDecide,
  });

  final GaiaMemorySuggestion suggestion;
  final Map<String, GaiaMemory> memories;
  final GaiaTopicTree tree;
  final Future<void> Function(
    GaiaMemorySuggestion suggestion,
    String done, {
    bool accept,
    String? keep,
    String? text,
  })
  onDecide;

  @override
  State<_SweepRow> createState() => _SweepRowState();
}

class _SweepRowState extends State<_SweepRow> {
  late final _text = TextEditingController(text: widget.suggestion.text ?? '');

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Widget _button(String label, VoidCallback onPressed, {bool main = false}) =>
      Padding(
        padding: const EdgeInsets.only(left: 6),
        child: GaiaButton(
          label: label,
          size: 28,
          padding: 10,
          color: main ? null : GaiaInk.muted,
          onPressed: onPressed,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final suggestion = widget.suggestion;
    final named = [for (final id in suggestion.memoryIds) ?widget.memories[id]];
    void decide(String done, {bool accept = false, String? keep}) => unawaited(
      widget.onDecide(
        suggestion,
        done,
        accept: accept,
        keep: keep,
        text: suggestion.kind == GaiaSuggestionKind.same && accept
            ? _text.text.trim()
            : null,
      ),
    );
    final text = GaiaType.row.copyWith(color: GaiaInk.dim);
    final muted = GaiaType.label.copyWith(color: GaiaInk.muted);
    final (
      String yes,
      String no,
      String yesDone,
      String noDone,
    ) = switch (suggestion.kind) {
      GaiaSuggestionKind.same => (
        'Merge',
        'Keep apart',
        'Merged',
        'Kept apart',
      ),
      GaiaSuggestionKind.conflict => ('', 'Keep both', '', 'Kept both'),
      GaiaSuggestionKind.expired => ('Archive', 'Keep', 'Archived', 'Kept'),
      GaiaSuggestionKind.topicMerge => (
        'Merge',
        'Keep both',
        'Merged',
        'Kept both',
      ),
      GaiaSuggestionKind.topicRename => ('Rename', 'Keep', 'Renamed', 'Kept'),
      GaiaSuggestionKind.place => ('', '', '', ''),
    };
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            gaiaSuggestionIcon(suggestion.kind),
            size: 16,
            color: kGaiaAstralGold,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  gaiaSuggestionHeading(suggestion, widget.tree),
                  style: GaiaType.row.copyWith(color: GaiaInk.bright),
                ),
                for (final memory in named)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            suggestion.kind == GaiaSuggestionKind.expired
                                ? '${memory.text} (saved '
                                      '${DateFormat.yMMMd().format(memory.createdAt.toLocal())})'
                                : memory.text,
                            style: text,
                          ),
                        ),
                        if (suggestion.kind == GaiaSuggestionKind.conflict)
                          _button(
                            'Keep',
                            () => decide('Kept', keep: memory.id),
                          ),
                      ],
                    ),
                  ),
                if (suggestion.kind == GaiaSuggestionKind.same) ...[
                  const SizedBox(height: 6),
                  GaiaCardTextField(
                    controller: _text,
                    labelText: 'As one memory',
                    maxLines: 4,
                    style: GaiaType.row.copyWith(color: GaiaInk.bright),
                  ),
                ],
                if (suggestion.why case final why?) ...[
                  const SizedBox(height: 2),
                  Text(why, style: muted),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          _button(no, () => decide(noDone)),
          if (yes.isNotEmpty)
            _button(yes, () => decide(yesDone, accept: true), main: true),
        ],
      ),
    );
  }
}

/// A memory's card in the list (GAIA_SETTINGS_HLD.md §5.3): its text, a
/// click to edit it in place with its tags; its topics as the chat's memory
/// card shows them, a click taking one out, + Topic adding one through the
/// topic picker, and a new topic offered. Where it came from and when.
/// On hover: Suggest topics, pin, its main action (Remember, Archive,
/// Remember again), Dismiss or Delete with an undo, and a menu. Dragged
/// onto a topic, it moves there.
class _MemoryCard extends StatefulWidget {
  const _MemoryCard({
    super.key,
    required this.controller,
    required this.memory,
    required this.tree,
    required this.moveWithin,
    required this.newUnder,
    required this.highlighted,
    required this.sorted,
    required this.scrolling,
    required this.write,
    required this.run,
  });

  final GaiaController controller;
  final GaiaMemory memory;
  final GaiaTopicTree tree;
  final Set<String>? moveWithin;

  /// The topic in view, which a new topic named in the picker goes under.
  final String? newUnder;
  final bool highlighted;

  /// Where Sort these would file it; null for nowhere.
  final GaiaPlacement? sorted;

  /// Whether the list has just scrolled, so a hover waits for it to settle.
  final ValueNotifier<bool> scrolling;
  final Future<bool> Function(
    String method,
    Map<String, Object?> params, {
    String failed,
  })
  write;
  final Future<bool> Function(Future<void> Function() action, String failed)
  run;

  @override
  State<_MemoryCard> createState() => _MemoryCardState();
}

class _MemoryCardState extends State<_MemoryCard> {
  var _hovered = false;

  /// Whether it's been hovered: its hover actions are built from then on,
  /// so they can fade out. Until then a gap holds their place, since the
  /// buttons are most of what a card costs to build, and a reveal far down
  /// the list builds every card above it.
  var _everHovered = false;
  var _suggesting = false;

  /// The text and tags being edited in place; null when not editing.
  ({TextEditingController text, TextEditingController tags})? _editing;
  final _editFocus = FocusNode(debugLabel: 'gaia memory edit');

  /// Whether the cursor came onto it while the list scrolled: it's hovered
  /// once the list settles, if the cursor is still on it.
  var _entered = false;

  GaiaMemory get _memory => widget.memory;

  @override
  void initState() {
    super.initState();
    widget.scrolling.addListener(_settled);
  }

  void _settled() {
    if (widget.scrolling.value || !_entered) return;
    _entered = false;
    setState(() => _hovered = _everHovered = true);
  }

  @override
  void dispose() {
    widget.scrolling.removeListener(_settled);
    _editing?.text.dispose();
    _editing?.tags.dispose();
    _editFocus.dispose();
    super.dispose();
  }

  void _startEdit() {
    setState(
      () => _editing = (
        text: TextEditingController(text: _memory.text)
          ..selection = TextSelection.collapsed(offset: _memory.text.length),
        tags: TextEditingController(text: _memory.tags.join(', ')),
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _editFocus.requestFocus();
    });
  }

  void _endEdit({required bool save}) {
    final editing = _editing;
    if (editing == null) return;
    final text = editing.text.text.trim();
    final tags = editing.tags.text.split(',');
    setState(() => _editing = null);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      editing.text.dispose();
      editing.tags.dispose();
    });
    if (!save || text.isEmpty) return;
    unawaited(
      widget.write('editMemory', {
        'memoryId': _memory.id,
        'text': text,
        'tags': tags,
      }, failed: 'Not saved'),
    );
  }

  /// Enter saves (Shift+Enter is a newline in the text), Esc cancels.
  KeyEventResult _onEditKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      _endEdit(save: false);
      return KeyEventResult.handled;
    }
    if ((event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.numpadEnter) &&
        !HardwareKeyboard.instance.isShiftPressed) {
      _endEdit(save: true);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _delete() async {
    final proposed = _memory.status == GaiaMemoryStatus.proposed;
    final id = _memory.id;
    final controller = widget.controller;
    if (!await widget.write('deleteMemory', {'memoryId': id})) return;
    if (!mounted) return;
    showGaiaToast(
      context,
      mark: GaiaToastMark.done,
      title: proposed ? 'Dismissed' : 'Deleted',
      body: 'Click to undo.',
      onTap: () => unawaited(
        controller.writeMemories('undeleteMemory', {'memoryId': id}).catchError(
          (Object error) {
            debugPrint('[gaia] memory not restored: $error');
            return null;
          },
        ),
      ),
    );
  }

  /// Leave unsorted: not asked about again, a toast offering to undo it.
  Future<void> _leaveUnsorted(GaiaPlacement placement) async {
    final controller = widget.controller;
    final id = _memory.id;
    if (!await widget.run(
          () => controller.leaveUnsorted(id),
          "Couldn't save that",
        ) ||
        !mounted) {
      return;
    }
    showGaiaToast(
      context,
      mark: GaiaToastMark.done,
      title: 'Left unsorted',
      body: "Sort these won't ask about it again.",
      onUndo: () => unawaited(
        widget.run(
          () => controller.undoLeaveUnsorted(id, placement),
          "Couldn't undo it",
        ),
      ),
    );
  }

  /// "Update this?" accepted (GAIA_MEMORY_TOPICS_HLD.md §27.3): the
  /// memory it updates takes its text, a toast offering to undo it.
  Future<void> _update() async {
    final controller = widget.controller;
    var was = const <GaiaMemory>[];
    if (!await widget.run(
      () async => was = await controller.updateMemory(_memory.id),
      "Couldn't update it",
    )) {
      return;
    }
    if (!mounted) return;
    showGaiaToast(
      context,
      mark: GaiaToastMark.done,
      title: 'Updated',
      body: was.first.text,
      onUndo: () => unawaited(
        widget.run(
          () => controller.revertMemories(memories: was),
          "Couldn't undo it",
        ),
      ),
    );
  }

  Future<void> _suggest() async {
    setState(() => _suggesting = true);
    final said = await widget.controller.suggestTopics(_memory);
    if (!mounted) return;
    setState(() => _suggesting = false);
    if (said != null) {
      showGaiaToast(
        context,
        mark: GaiaToastMark.info,
        title: 'No topic',
        body: said,
      );
    }
  }

  /// + Topic: a topic picked, or a new one named, which is made under the
  /// topic in view first. The topics it's in are listed ticked, as the
  /// review's T has them, so a path typed can start from one; picked, one
  /// is taken out.
  Future<void> _addTopic() async {
    final tree = widget.tree;
    final pick = await showGaiaTopicPicker(
      context,
      title: 'Topics',
      topics: gaiaTopicLines(tree),
      newUnder: widget.newUnder == null
          ? ''
          : tree.path(widget.newUnder!).join(' › '),
      ticked: _memory.topicIds.toSet(),
    );
    if (pick == null) return;
    if (_memory.topicIds.contains(pick.topicId)) {
      await widget.write('removeMemoryTopic', {
        'memoryId': _memory.id,
        'topicId': pick.topicId,
      });
      return;
    }
    var topicId = pick.topicId;
    if (pick.newName case final name?) {
      await widget.run(() async {
        topicId =
            await widget.controller.writeMemories('newTopic', {
                  'name': name,
                  'parentId': ?(pick.parentId ?? widget.newUnder),
                })
                as String?;
      }, 'No topic made');
    }
    if (topicId == null) return;
    await widget.write('addMemoryTopic', {
      'memoryId': _memory.id,
      'topicId': topicId,
    });
  }

  /// Move to topic…: out of its topics in the topic in view (all of them
  /// from All memories), into the one picked.
  Future<void> _moveTo() async {
    final pick = await showGaiaTopicPicker(
      context,
      title: 'Move to topic',
      topics: gaiaTopicLines(widget.tree),
    );
    final topicId = pick?.topicId;
    if (topicId == null) return;
    await widget.write('moveMemory', {
      'memoryId': _memory.id,
      'topicId': topicId,
      'within': ?widget.moveWithin?.toList(),
    });
  }

  /// Ask Gaia (GAIA_SETTINGS_HLD.md §7.1): this memory as a one-card review,
  /// its chat open.
  void _askGaia() => widget.controller.startReview(
    GaiaMemoryReview.memory(widget.controller, _memory),
  );

  /// The memory this proposal would update (GAIA_MEMORY_TOPICS_HLD.md
  /// §27.3); null for a plain proposal.
  GaiaMemory? get _replaced => gaiaReplacedMemory(
    _memory,
    widget.controller.memoryList?.memories ?? const [],
  );

  List<GaiaMenuItem> _menu() {
    final memory = _memory;
    final chatId = memory.sourceChatId;
    final proposed = memory.status == GaiaMemoryStatus.proposed;
    return [
      if (chatId != null &&
          widget.controller.chats.any((chat) => chat.id == chatId))
        GaiaMenuItem(
          label: 'Open its chat',
          icon: Icons.chat_bubble_outline,
          onPressed: () => unawaited(widget.controller.selectChat(chatId)),
        ),
      GaiaMenuItem(
        label: 'Edit',
        icon: Icons.edit_outlined,
        onPressed: _startEdit,
      ),
      if (memory.status != GaiaMemoryStatus.archived)
        GaiaMenuItem(
          label: 'Ask Gaia',
          icon: Icons.forum_outlined,
          onPressed: _askGaia,
        ),
      if (proposed && _replaced != null)
        GaiaMenuItem(
          label: 'Keep both',
          icon: Icons.check,
          onPressed: () => unawaited(
            widget.run(
              () => widget.controller.rememberMemory(memory),
              "Couldn't remember it",
            ),
          ),
        ),
      if (proposed)
        GaiaMenuItem(
          label: 'Remember and pin',
          icon: Icons.push_pin_outlined,
          onPressed: () => unawaited(
            widget.run(
              () => widget.controller.rememberMemory(memory, pin: true),
              "Couldn't remember it",
            ),
          ),
        ),
      if (widget.tree.childrenOf(null).isNotEmpty)
        GaiaMenuItem(
          label: 'Move to topic…',
          icon: Icons.drive_file_move_outline,
          onPressed: () => unawaited(_moveTo()),
        ),
      GaiaMenuItem(
        label: proposed ? 'Dismiss' : 'Delete',
        icon: proposed ? Icons.close : Icons.delete_outline,
        destructive: true,
        onPressed: () => unawaited(_delete()),
      ),
    ];
  }

  Widget _chips(ThemeData theme) {
    final memory = _memory;
    final tree = widget.tree;
    // In the topic strip's ink, not the accent: a card's topics are
    // details of it.
    final label = GaiaType.label.copyWith(color: GaiaInk.dim);
    final background = theme.scaffoldBackgroundColor;
    final suggested = memory.suggestedTopic;
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final id in memory.topicIds)
          if (tree.path(id) case final path when path.isNotEmpty)
            GaiaTopicChip(
              label: path.join(' › '),
              style: label,
              background: background,
              tint: gaiaTopicTint(id, theme.brightness),
              tooltip: 'Remove from topic',
              removes: true,
              onTap: () => unawaited(
                widget.write('removeMemoryTopic', {
                  'memoryId': memory.id,
                  'topicId': id,
                }),
              ),
            ),
        if (suggested != null) ...[
          GaiaTopicChip(
            label: gaiaSuggestedTopicLabel(suggested, tree),
            style: label,
            background: background,
            checked: false,
            tooltip: gaiaSuggestedTopicLabel(suggested, tree).startsWith('Move')
                ? 'File it there'
                : 'Make this topic and file it there',
            onTap: () => unawaited(
              widget.write('acceptSuggestedTopic', {'memoryId': memory.id}),
            ),
          ),
          GaiaTopicChip(
            label: '✕',
            style: label,
            background: background,
            tooltip: "Don't make it",
            removes: true,
            onTap: () => unawaited(
              widget.write('dropSuggestedTopic', {'memoryId': memory.id}),
            ),
          ),
        ],
        GaiaTopicChip(
          label: '+ Topic',
          style: label,
          background: background,
          onTap: () => unawaited(_addTopic()),
        ),
        if (_suggesting)
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const GaiaSpinner(size: 12, label: 'Suggesting topics'),
                const SizedBox(width: 6),
                Text(
                  'Suggesting topics…',
                  style: GaiaType.label.copyWith(color: GaiaInk.muted),
                ),
              ],
            ),
          ),
      ],
    );
  }

  /// Sort these's suggestion: each topic and any new one, a click leaving
  /// it out, then Accept or Leave unsorted, which is remembered
  /// (GAIA_MEMORY_TOPICS_HLD.md §27.5).
  Widget _sortedLine(ThemeData theme, GaiaPlacement placement) {
    final controller = widget.controller;
    final tree = widget.tree;
    // In the topic strip's ink, not the accent: a card's topics are
    // details of it.
    final label = GaiaType.label.copyWith(color: GaiaInk.dim);
    final background = theme.scaffoldBackgroundColor;
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          'Suggested:',
          style: GaiaType.label.copyWith(color: GaiaInk.muted),
        ),
        for (final id in placement.topicIds)
          if (tree.path(id) case final path when path.isNotEmpty)
            GaiaTopicChip(
              label: path.join(' › '),
              style: label,
              background: background,
              tint: gaiaTopicTint(id, theme.brightness),
              tooltip: 'Leave this topic out',
              removes: true,
              onTap: () => controller.changeSorted(_memory.id, (
                topicIds: [
                  for (final other in placement.topicIds)
                    if (other != id) other,
                ],
                suggested: placement.suggested,
                tags: placement.tags,
              )),
            ),
        if (placement.suggested case final offer?)
          GaiaTopicChip(
            label: gaiaSuggestedTopicLabel(offer, tree),
            style: label,
            background: background,
            tooltip: "Don't make it",
            removes: true,
            onTap: () => controller.changeSorted(_memory.id, (
              topicIds: placement.topicIds,
              suggested: null,
              tags: placement.tags,
            )),
          ),
        GaiaButton(
          label: 'Accept',
          size: 24,
          padding: 8,
          onPressed: () => unawaited(
            widget.run(
              () => controller.acceptSorted(_memory.id),
              "Couldn't file it",
            ),
          ),
        ),
        GaiaButton(
          label: 'Leave unsorted',
          size: 24,
          padding: 8,
          color: GaiaInk.muted,
          onPressed: () => unawaited(_leaveUnsorted(placement)),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final memory = _memory;
    final controller = widget.controller;
    final editing = _editing;
    final proposed = memory.status == GaiaMemoryStatus.proposed;
    final chat = memory.sourceChatId == null
        ? null
        : controller.chats
              .where((chat) => chat.id == memory.sourceChatId)
              .firstOrNull;
    final unsorted = memory.topicIds.every(
      (id) => widget.tree.path(id).isEmpty,
    );
    final shown = _hovered && editing == null;
    final replaced = _replaced;
    final (primaryIcon, primaryLabel, primary) = switch (memory.status) {
      GaiaMemoryStatus.proposed when replaced != null => (
        Icons.update,
        'Update',
        _update,
      ),
      GaiaMemoryStatus.proposed => (
        Icons.check,
        'Remember',
        () => widget.run(
          () => controller.rememberMemory(memory),
          "Couldn't remember it",
        ),
      ),
      GaiaMemoryStatus.active => (
        Icons.archive_outlined,
        'Archive',
        () => widget.write('archiveMemory', {'memoryId': memory.id}),
      ),
      GaiaMemoryStatus.archived => (
        Icons.unarchive_outlined,
        'Remember again',
        () => widget.write('unarchiveMemory', {
          'memoryId': memory.id,
        }, failed: 'Not remembered'),
      ),
    };
    final actions = <Widget>[
      // Unsorted with nothing offered: the utility model can
      // file it.
      if (unsorted && memory.suggestedTopic == null && widget.sorted == null)
        GaiaButton(
          tooltip: _suggesting ? 'Suggesting…' : 'Suggest topics',
          icon: Icons.auto_awesome,
          size: 24,
          iconSize: 16,
          onPressed: _suggesting ? null : _suggest,
        ),
      if (memory.status == GaiaMemoryStatus.active || memory.pinned)
        GaiaButton(
          tooltip: memory.pinned ? 'Unpin' : 'Pin to every chat',
          icon: memory.pinned ? Icons.push_pin : Icons.push_pin_outlined,
          size: 24,
          iconSize: 16,
          onPressed: () => unawaited(
            widget.write('pinMemory', {
              'memoryId': memory.id,
              'pinned': !memory.pinned,
            }, failed: 'Not pinned'),
          ),
        ),
      if (memory.status != GaiaMemoryStatus.archived)
        GaiaButton(
          tooltip: 'Ask Gaia',
          icon: Icons.forum_outlined,
          size: 24,
          iconSize: 16,
          onPressed: _askGaia,
        ),
      GaiaButton(
        tooltip: primaryLabel,
        icon: primaryIcon,
        size: 24,
        iconSize: 16,
        onPressed: () => unawaited(primary()),
      ),
      if (replaced != null)
        GaiaButton(
          tooltip: 'Keep both',
          icon: Icons.check,
          size: 24,
          iconSize: 16,
          onPressed: () => unawaited(
            widget.run(
              () => controller.rememberMemory(memory),
              "Couldn't remember it",
            ),
          ),
        ),
      GaiaButton(
        tooltip: proposed ? 'Dismiss' : 'Delete',
        icon: proposed ? Icons.close : Icons.delete_outline,
        size: 24,
        iconSize: 16,
        onPressed: () => unawaited(_delete()),
      ),
      Builder(
        builder: (context) => GaiaButton(
          tooltip: 'More',
          icon: Icons.more_horiz,
          size: 24,
          iconSize: 16,
          onPressed: () {
            final box = context.findRenderObject()! as RenderBox;
            showGaiaMenu(
              context,
              box.localToGlobal(Offset(0, box.size.height)),
              _menu(),
            );
          },
        ),
      ),
    ];
    final faded = memory.status == GaiaMemoryStatus.archived;
    final body = AnimatedContainer(
      duration: GaiaMotion.quick,
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
      decoration: BoxDecoration(
        color: _hovered ? GaiaInk.hover : GaiaInk.hover.withValues(alpha: 0),
        borderRadius: BorderRadius.circular(GaiaRadius.row),
        border: Border.all(
          color: widget.highlighted
              ? theme.colorScheme.primary
              : GaiaInk.hairline.withValues(alpha: 0),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(
                  replaced != null
                      ? Icons.update
                      : proposed
                      ? Icons.bookmark_add_outlined
                      : memory.pinned
                      ? Icons.push_pin
                      : Icons.bookmark_outline,
                  size: 16,
                  color: proposed || memory.pinned
                      ? gaiaAstralGoldFor(theme.brightness)
                      : GaiaInk.faint,
                ),
                // A topic offered for one already kept, waiting on its card.
                if (!proposed &&
                    (memory.suggestedTopic != null || widget.sorted != null))
                  Positioned(
                    top: -1,
                    right: -2,
                    child: Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: gaiaAstralGoldFor(theme.brightness),
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // "Update this?": the text it replaces, struck through.
                if (replaced != null) ...[
                  Text(
                    replaced.text,
                    style: GaiaType.row.copyWith(
                      color: GaiaInk.faint,
                      decoration: TextDecoration.lineThrough,
                    ),
                  ),
                  const SizedBox(height: 2),
                ],
                if (editing != null)
                  Focus(
                    onKeyEvent: _onEditKey,
                    onFocusChange: (focused) {
                      // A click away keeps what was typed.
                      if (!focused && _editing == editing) {
                        _endEdit(save: true);
                      }
                    },
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        GaiaCardTextField(
                          controller: editing.text,
                          focusNode: _editFocus,
                          maxLines: 6,
                          style: GaiaType.row.copyWith(color: GaiaInk.bright),
                        ),
                        const SizedBox(height: 6),
                        GaiaCardTextField(
                          controller: editing.tags,
                          labelText: 'Tags, separated by commas',
                          style: GaiaType.label.copyWith(color: GaiaInk.bright),
                        ),
                      ],
                    ),
                  )
                else
                  MouseRegion(
                    cursor: SystemMouseCursors.text,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _startEdit,
                      child: Text(
                        memory.text,
                        style: GaiaType.row.copyWith(
                          color: faded
                              ? GaiaInk.muted
                              : _hovered
                              ? GaiaInk.bright
                              : GaiaInk.dim,
                        ),
                      ),
                    ),
                  ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    if (memory.tags.isNotEmpty)
                      Flexible(
                        child: Text(
                          '${memory.tags.map((tag) => '#$tag').join(' ')} · ',
                          overflow: TextOverflow.ellipsis,
                          style: GaiaType.label.copyWith(color: GaiaInk.faint),
                        ),
                      ),
                    if (chat != null)
                      Flexible(
                        child: _ChatLink(
                          title: chat.title.isEmpty
                              ? 'Untitled chat'
                              : chat.title,
                          onTap: () =>
                              unawaited(controller.selectChat(chat.id)),
                        ),
                      ),
                    Text(
                      '${chat == null ? '' : ' · '}'
                      '${DateFormat.yMMMd().format(memory.createdAt.toLocal())}',
                      style: GaiaType.label.copyWith(color: GaiaInk.faint),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                _chips(theme),
                if (widget.sorted case final placement?) ...[
                  const SizedBox(height: 6),
                  _sortedLine(theme, placement),
                ],
              ],
            ),
          ),
          const SizedBox(width: 6),
          if (_everHovered)
            AnimatedOpacity(
              duration: GaiaMotion.quick,
              opacity: shown ? 1 : 0,
              child: IgnorePointer(
                ignoring: !shown,
                child: Row(mainAxisSize: MainAxisSize.min, children: actions),
              ),
            )
          else
            // Each icon-only button is as wide as its size.
            SizedBox(width: actions.length * 24.0),
        ],
      ),
    );
    final card = MouseRegion(
      onEnter: (_) {
        if (widget.scrolling.value) {
          _entered = true;
        } else {
          setState(() => _hovered = _everHovered = true);
        }
      },
      onExit: (_) {
        _entered = false;
        if (_hovered) setState(() => _hovered = false);
      },
      child: GestureDetector(
        onSecondaryTapUp: editing != null
            ? null
            : (details) =>
                  showGaiaMenu(context, details.globalPosition, _menu()),
        child: body,
      ),
    );
    if (editing != null) return card;
    return Draggable<_Dragged>(
      data: _DraggedMemory(memory.id),
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: _dragLabel(context, memory.text),
      childWhenDragging: Opacity(opacity: 0.5, child: card),
      child: card,
    );
  }
}

/// A memory's chat, which a click opens, closing the panel.
class _ChatLink extends StatefulWidget {
  const _ChatLink({required this.title, required this.onTap});

  final String title;
  final VoidCallback onTap;

  @override
  State<_ChatLink> createState() => _ChatLinkState();
}

class _ChatLinkState extends State<_ChatLink> {
  var _hovered = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.click,
    onEnter: (_) => setState(() => _hovered = true),
    onExit: (_) => setState(() => _hovered = false),
    child: GestureDetector(
      onTap: widget.onTap,
      child: Text(
        widget.title,
        overflow: TextOverflow.ellipsis,
        style: GaiaType.label.copyWith(
          color: _hovered ? GaiaInk.bright : GaiaInk.muted,
          decoration: _hovered ? TextDecoration.underline : null,
          decorationColor: GaiaInk.bright,
        ),
      ),
    ),
  );
}

/// A section's heading that folds it away: the heading, then a chevron
/// beside it, pointing down while what's under it shows. A click anywhere
/// on its row flips it.
class _FoldHeading extends StatefulWidget {
  const _FoldHeading(this.text, {required this.shown, required this.onTap});

  final String text;
  final bool shown;
  final VoidCallback onTap;

  @override
  State<_FoldHeading> createState() => _FoldHeadingState();
}

class _FoldHeadingState extends State<_FoldHeading> {
  var _hovered = false;

  /// Reached with Tab, and flipped with Enter or Space: lit as hovered.
  var _focused = false;

  @override
  Widget build(BuildContext context) {
    final color = _hovered || _focused ? GaiaInk.muted : GaiaInk.faint;
    return FocusableActionDetector(
      mouseCursor: SystemMouseCursors.click,
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) => widget.onTap(),
        ),
      },
      onShowHoverHighlight: (hovered) => setState(() => _hovered = hovered),
      onShowFocusHighlight: (focused) => setState(() => _focused = focused),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        // As much under the heading's text as above it when it's stuck at
        // the top, before the fade.
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 4, 3),
          child: SizedBox(
            height: 28,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    widget.text,
                    style: GaiaType.heading.copyWith(color: color),
                  ),
                  const SizedBox(width: 4),
                  AnimatedRotation(
                    duration: GaiaMotion.quick,
                    curve: GaiaMotion.curve,
                    turns: widget.shown ? 0 : -0.25,
                    child: Icon(Icons.expand_more, size: 16, color: color),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
