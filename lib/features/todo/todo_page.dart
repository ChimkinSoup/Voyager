import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/constants/todo_constants.dart';
import 'package:voyager/core/dev/dev_flags.dart';
import 'package:voyager/core/dev/todo_sort_debug_logger.dart';
import 'package:voyager/core/effects/confetti.dart';
import 'package:voyager/core/layout/window_size_class.dart';
import 'package:voyager/core/motion/motion.dart';
import 'package:voyager/core/layout/touch_target.dart';
import 'package:voyager/core/platform/platform_info.dart';
import 'package:voyager/core/sound/app_sounds.dart';
import 'package:voyager/core/sync/firestore_collections.dart';
import 'package:voyager/core/sync/pending_flush_registry.dart';
import 'package:voyager/core/sync/scroll_activity_gate.dart';
import 'package:voyager/core/theme/palette_color.dart';
import 'package:voyager/core/theme/voyager_list_item_surface.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/utils/all_view_destination.dart';
import 'package:voyager/core/utils/ids.dart';
import 'package:voyager/core/utils/time_format.dart';
import 'package:voyager/core/widgets/keep_alive_scroll.dart';
import 'package:voyager/core/widgets/labeled_text_field.dart';
import 'package:voyager/core/widgets/clamp_to_target_bounds.dart';
import 'package:voyager/core/widgets/scope_switcher.dart';
import 'package:voyager/core/widgets/search_highlight_text.dart';
import 'package:voyager/core/widgets/context_menu.dart';
import 'package:voyager/core/soft_delete/soft_delete_toast.dart';
import 'package:voyager/core/widgets/confirm_dialog.dart';
import 'package:voyager/core/widgets/contextual_popover.dart';
import 'package:voyager/core/widgets/datetime_selector_popover.dart';
import 'package:voyager/core/widgets/journal_color_flag.dart';
import 'package:voyager/core/widgets/glass_button.dart';
import 'package:voyager/domain/models/todo_models.dart';
import 'package:voyager/domain/models/settings_models.dart';
import 'package:voyager/domain/services/recurrence_engine.dart';
import 'package:voyager/domain/todo/todo_recurring_completion.dart';
import 'package:voyager/domain/todo/todo_task_sorting.dart';
import 'package:voyager/features/shell/reveal_request.dart';
import 'package:voyager/features/shell/shell_page_storage_keys.dart';
import 'package:voyager/features/shell/shell_page_transition.dart';
import 'package:voyager/features/sync/sync_conflict_banner.dart';
import 'package:voyager/features/hotkeys/quick_capture.dart';
import 'package:voyager/features/todo/held_todo_task_store.dart';
import 'package:voyager/features/todo/todo_edit_panel.dart';
import 'package:voyager/features/todo/todo_list_actions.dart';
import 'package:voyager/features/todo/todo_list_search.dart';
import 'package:voyager/features/todo/todo_list_search_bar.dart';
import 'package:voyager/features/todo/todo_manage_sheet.dart';
import 'package:voyager/core/widgets/edit_side_panel_host.dart';

// The reveal, at the same length the Jobs and Rankings panels open in.
const _todoEditPanelDuration = EditSidePanelMetrics.duration;
// How long a completion toggle's write is held so it doesn't fire during the
// row's move + confetti. Toggles landing inside the window batch together.
const _todoCompletionSaveDelay = Duration(milliseconds: 900);

/// Everything that affects what a `_TaskRow` actually renders. Used to decide
/// whether a cached row widget instance (see `_TodoPageState._rowFor`) can be
/// reused as-is — deliberately excludes fields like `sortOrder` that only
/// affect the row's *position*, which the parent controls, not its content.
typedef _RowSignature = ({
  String listId,
  String title,
  String? notes,
  DateTime? dueDate,
  bool dueHasTime,
  bool completed,
  bool starred,
  bool isSelected,
  int? listColor,
  bool animateIn,
  bool forceCollapsed,
  // Drops a context-menu entry when false, so a cached row built in one view
  // isn't reused in the other.
  bool canMoveToBottom,
  String listsKey,
  int subtaskEpoch,
  ({int completed, int total})? subtaskStatsData,
  // Adds or drops the metadata row's image icon, so a row cached before an
  // image was attached isn't reused after it was.
  bool hasImages,
  // The list-search query the title is highlighted against, folded to one
  // string, plus whether this row is the active match and the list badge it
  // wears while filtering the all-tasks view. All three change what the row
  // paints, so a row cached before the query changed can't be reused after.
  String searchKeywordsKey,
  bool isActiveMatch,
  String? listBadgeName,
  // Whether a date-only due date is past depends on the day, so a row cached
  // before midnight can't be reused after it.
  DateTime today,
});

/// A [ScrollController] that can be told to hold whatever the view is
/// currently showing steady for a short window, even as content grows in
/// *above* it during that window (see [armStableView]).
///
/// Used only when uncompleting a task: the row it grows into lands at the
/// top of the active list — the very start of the whole scrollable — so its
/// growth pushes down everything the user is currently looking at, including
/// when they're scrolled all the way to the top themselves. Completing never
/// needs this: its regrown row lands in the completed section, which is
/// always *after* wherever the user is looking at active tasks, so it never
/// disturbs anything already on screen — same reasoning as why completing
/// the very top task has always been jump-free, generalized to any
/// position. Reacting to the growth after the fact — e.g. jumping to
/// `maxScrollExtent` once it settles, or even every frame via
/// `addPostFrameCallback` — always lags the actual layout by one frame,
/// since `addPostFrameCallback` fires after that frame has already painted.
/// Under any jank (slow frames), that lag is long enough to see as a
/// stutter or a snap after the animation looks like it's finished.
///
/// [_StableViewScrollPosition.applyContentDimensions] instead corrects the
/// offset synchronously, inside the same layout pass that first discovers
/// the content grew — before that frame paints — which is the mechanism
/// `ScrollPosition` itself documents for exactly this purpose.
class _StableViewScrollController extends ScrollController {
  _StableViewScrollController({required this.anchorOffset});

  /// The scroll offset of a marker that sits after everything an uncomplete
  /// can grow — the top of the completed section — or null while it isn't laid
  /// out. Holding it in place holds everything the user sees below it.
  final double? Function() anchorOffset;

  bool _armed = false;

  /// Holds whatever the view is currently showing steady for [duration],
  /// correcting for any growth above it during that window.
  void armStableView(Duration duration) {
    _armed = true;
    if (DevFlags.verboseSync) {
      debugPrint('[scroll] armStableView for ${duration.inMilliseconds}ms');
    }
    Future.delayed(duration, () {
      _armed = false;
      if (DevFlags.verboseSync) {
        debugPrint('[scroll] armStableView expired');
      }
    });
  }

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) {
    return _StableViewScrollPosition(
      physics: physics,
      context: context,
      oldPosition: oldPosition,
      isArmed: () => _armed,
      anchorOffset: anchorOffset,
    );
  }
}

class _StableViewScrollPosition extends ScrollPositionWithSingleContext {
  _StableViewScrollPosition({
    required super.physics,
    required super.context,
    super.oldPosition,
    required this.isArmed,
    required this.anchorOffset,
  });

  final bool Function() isArmed;
  final double? Function() anchorOffset;

  /// [anchorOffset] as of the last layout.
  ///
  /// Growth is measured as how far the anchor moved, not as a change in
  /// `maxScrollExtent`: a long list's extent is mostly an estimate for the
  /// rows that aren't laid out, and that estimate shifts whenever a row
  /// leaves or joins them, so the extent moved by more than two rows for a
  /// single row's move and the view jumped by the difference. The anchor
  /// only moves when what's above it really does. Measured against the last
  /// layout rather than the first try, so a correction's layout retries don't
  /// add the same growth again on every pass until the viewport gives up
  /// after 20 cycles.
  double? _lastAnchorOffset;

  /// Room this position lets the view scroll past the end of the content.
  ///
  /// Uncompleting a task moves its row from the completed section up into
  /// the active one, so the content's total length comes out the same. Scrolled
  /// to the bottom, holding the view steady over the regrown row then needs
  /// `pixels` past `maxScrollExtent`; left out of range, the physics springs
  /// it back, sliding everything on screen down by a row. The slack covers
  /// exactly that overhang, so the row's gap closes into blank space at the
  /// bottom instead. It is only ever taken while armed, and only ever trimmed
  /// otherwise: scrolling back up gives it back, and it never grows under the
  /// user afterwards.
  double _slack = 0;

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    final anchor = anchorOffset();
    final last = _lastAnchorOffset;
    final grew = anchor == null || last == null ? 0.0 : anchor - last;
    _lastAnchorOffset = anchor;
    // Only ever armed for uncompleting (see _TaskRowState._handleToggle),
    // whose regrown row lands at the very top of the whole scrollable. That
    // growth always displaces whatever the user currently sees at the
    // viewport's top edge — including when pixels is already 0: the
    // previously-topmost visible row still gets pushed down to make room for
    // the entering row growing in ahead of it, the same as it would at any
    // other scroll position. There is no "already at the top so nothing can
    // grow above me" case to special-case here; growth at position 0 is
    // always before-or-at the viewport's current top, so it always needs
    // correcting for. Corrected both ways: the anchor follows the estimates
    // for rows above it too, and those can settle smaller as well as larger.
    final willCorrect = isArmed() && grew != 0;
    // Held at the top rather than past it, which the physics would spring back.
    if (willCorrect) {
      correctPixels((pixels + grew).clamp(minScrollExtent, double.infinity));
    }
    // The toggle is really two animations in sequence: the row's old slot
    // (in the completed section) collapses to nothing first, THEN its new
    // slot (at the top of the active section) grows in. During that first,
    // shrinking half the content's extent can dip below `pixels`, and
    // ScrollPosition would clamp `pixels` down to it — corrupting the
    // baseline the growth correction then builds on. The slack holds
    // `pixels` where it was through the shrink, and past the content's end
    // after the growth when the view started at the bottom.
    final overhang = pixels > maxScrollExtent ? pixels - maxScrollExtent : 0.0;
    _slack = isArmed() || overhang < _slack ? overhang : _slack;
    if (DevFlags.verboseSync) {
      debugPrint(
        '[scroll] applyContentDimensions armed=${isArmed()} '
        'contentMax=$maxScrollExtent anchor=$anchor grew=$grew pixels=$pixels '
        'willCorrect=$willCorrect slack=$_slack',
      );
    }
    final accepted = super.applyContentDimensions(
      minScrollExtent,
      maxScrollExtent + _slack,
    );
    // A corrected offset needs the viewport to lay out again at it.
    return accepted && !willCorrect;
  }
}

/// A task id cut to 8 characters for debug logs; short ids are kept whole.
String _shortId(String id) => id.length <= 8 ? id : id.substring(0, 8);

class TodoPage extends ConsumerStatefulWidget {
  const TodoPage({super.key});

  @override
  ConsumerState<TodoPage> createState() => _TodoPageState();
}

class _TodoPageState extends ConsumerState<TodoPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _panelController;
  late CurvedAnimation _panelAnimation;
  var _configuredPanelMotion = false;
  String? _selectedListId;
  String? _selectedTaskId;
  TodoTask? _editPanelTask;
  // The hovered row's task id, tracked here rather than in _TaskRowState so
  // it survives the Element churn described where the active list's
  // SliverReorderableList is built: a completion shifts every row below it,
  // and Flutter destroys and recreates each shifted row's Element in the same
  // frame, which detaches and reattaches its MouseRegion out from under a
  // stationary cursor. Clearing hover is deferred a frame (see
  // _setRowHovered) so that detach/reattach pair cancels out before either
  // side ever paints, instead of flashing.
  //
  // A ValueNotifier rather than plain state + setState: hover changes far more
  // often than anything else on this page — every row the pointer crosses
  // while skimming, and (because rows slide under a stationary cursor) once
  // per frame all the way through a scroll — and rebuilding the whole page for
  // it meant repaying the page's entire fixed cost (the "Add task" field's
  // TextField/EditableText subtree, the list dropdown, and re-running every
  // mounted sliver child's builder) for a change that only ever alters one
  // row's background colour. Only [_RowHoverSurface] listens, and only the two
  // rows whose hovered-ness actually flipped rebuild — see its doc comment.
  final ValueNotifier<String?> _hoveredTaskId = ValueNotifier(null);
  String? _pendingUnhoverTaskId;

  void _setRowHovered(String taskId, bool hovered) {
    if (hovered) {
      _pendingUnhoverTaskId = null;
      _hoveredTaskId.value = taskId;
      return;
    }
    if (_hoveredTaskId.value != taskId) return;
    _pendingUnhoverTaskId = taskId;
    // A genuine mouse-leave doesn't otherwise need a new frame — nothing else
    // is dirty — so without this the callback below could sit pending
    // indefinitely instead of running at the next vsync.
    SchedulerBinding.instance.ensureVisualUpdate();
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _pendingUnhoverTaskId != taskId) return;
      _pendingUnhoverTaskId = null;
      if (_hoveredTaskId.value == taskId) {
        _hoveredTaskId.value = null;
      }
    });
  }

  final _taskController = TextEditingController();
  final _taskFocusNode = FocusNode();
  late final _taskScrollController = _StableViewScrollController(
    anchorOffset: _completedSectionScrollOffset,
  );
  // Timestamp of the last _taskScrollController position change. Used
  // instead of ScrollPosition.isScrollingNotifier, which reflects Flutter's
  // internal ScrollActivity state machine and can briefly flip back to
  // "idle" between individual wheel/trackpad delta events even during what
  // the user experiences as one continuous scroll — which would have caused
  // _refreshOrDeferWhileScrolling to misfire an immediate rebuild right in
  // the middle of a gesture. A short rolling window of "was there a scroll
  // event recently" is more robust across input devices.
  DateTime? _lastScrollActivityAt;
  Timer? _scrollIdleTimer;
  Timer? _coalescedRefreshTimer;
  bool _taskRefreshPending = false;
  static const _scrollIdleGrace = Duration(milliseconds: 200);

  /// Forced order for the single-list view, held until the write it belongs to
  /// comes back. The "All tasks" view never uses one — its order is derived
  /// from task fields, and [_taskOverrides] already carries those optimistically
  /// (see [_applyOptimisticActiveOrder]).
  List<String>? _optimisticActiveTaskOrder;
  // Ids that just completed but are still counted in the active list's
  // rendering for one extra frame (see the SliverReorderableList item-count
  // computation below). Their row is already collapsed to nothing by the
  // time this happens, so keeping them counted costs nothing visually — it
  // exists only so the item count and everything else about that toggle
  // don't change in the very same frame, since SliverReorderableList can't
  // cleanly reconcile a removal it wasn't told about the way findChildIndexCallback
  // lets a plain SliverList do (see the "show all tasks" list above, which
  // doesn't need any of this). Cleared one frame later in _toggleTask.
  final _lingeringActiveIds = <String>{};

  /// The toggled task per id, carrying the tap's completedAt so the completed
  /// section holds its order while the write, which reuses that stamp, lands.
  final _completionOverrides = <String, TodoTask>{};

  /// Pending roll-forwards, keyed by task id.
  ///
  /// A repeating task that is ticked off plays the whole completion animation
  /// and then comes back with a later due date. The write is held for the same
  /// [_todoCompletionSaveDelay] as an ordinary completion so it lands after the
  /// row has finished collapsing, not in the middle of it.
  final _rollForwardTimers = <String, Timer>{};
  final _taskOverrides = <String, TodoTask>{};
  final GlobalKey _taskListKey = GlobalKey();
  // Marks the top of the completed section (see _viewportPastActiveSection).
  final GlobalKey _completedSectionKey = GlobalKey();
  // Local override for the completed-section expand state. Null means "use the
  // persisted setting"; a non-null value reflects a toggle in this session for
  // immediate responsiveness before the settings stream updates. The persisted
  // value lives device-locally in settings (see [_persistCompletedExpanded]).
  bool? _completedExpandedOverride;
  var _showAllTasks = false;
  // settingsProvider can still be loading when initState reads it, so the
  // restore of _showAllTasks is retried once from build (see
  // _applySavedViewPreferences) — the same late recovery _resolveListId
  // performs for the selected list id.
  var _appliedSavedShowAllTasks = false;
  // The default-view list the saved view was last opened into. On a cold
  // sign-in the page opens before the pull brings the account's default in,
  // so a later change is followed too, until the user picks a view of their
  // own in this session (BUG-228).
  String? _appliedDefaultListId;
  var _userChoseView = false;
  // Whether that default has been checked against the loaded lists (see
  // _reopenPastDeadDefault).
  var _checkedDefaultIsLive = false;
  // Cache subtask stats futures by task ID to avoid re-querying the DB on
  // every rebuild (e.g. during drag-to-scroll), which would cause
  // FutureBuilder to restart and create visible jank.
  final _subtaskStatsCache = <String, Future<({int completed, int total})>>{};
  // Stores the last resolved result so FutureBuilders can use it as
  // initialData — preventing a blank frame on widget remount after reorder.
  final _subtaskResultsCache = <String, ({int completed, int total})>{};
  // Task ids with at least one image attached, refreshed from
  // mediaOwnersWithImagesProvider in build. Read by _rowFor for the metadata
  // icon; empty until the first resolution, which just means the icon appears
  // a frame late rather than the row waiting on it.
  var _tasksWithImages = const <String>{};
  // A task that was just toggled. Its row — in the completed section for a
  // completion, at the top of the active list for an uncomplete — grows
  // itself in instead of appearing at full height (see [_toggleTask]). Live
  // for exactly one build.
  String? _enteringTaskId;
  // Completion toggles whose writes are still waiting out the row's animation
  // (see [_schedulePersistTaskCompletion]). Keyed by task id, so a task toggled
  // twice inside the window only writes the state it ended on.
  final _pendingCompletionSaves = <String, TodoTask>{};
  Timer? _completionSaveTimer;
  // Captured up front so pending writes can still be flushed from dispose(),
  // where `ref` is already off limits.
  late final ProviderContainer _container;
  final _restoreFence = RestoreFence();
  // The active list computed by the last successful build. Row actions read
  // siblings from here instead of closing over the `active` list at row
  // construction time — a closure would go stale once cached row widgets
  // (see _rowFor) can outlive the frame that built them, and unlike
  // _writeCompletionBatch's disk re-read, _persistSortBatch writes whatever
  // sibling snapshot it's handed without re-verifying it.
  List<TodoTask> _lastActiveAll = const [];
  // Bumped whenever _invalidateTodoListData clears the subtask caches, so a
  // cached row (see _rowFor) that would otherwise look unchanged still picks
  // up fresh subtask data instead of serving stale futures indefinitely.
  int _subtaskCacheEpoch = 0;
  // Reuses the same _TaskRow widget instance across rebuilds for rows whose
  // _RowSignature hasn't changed, so Flutter's element reconciliation skips
  // rebuilding them entirely (it only ever skips a child when the new widget
  // is `identical()` to the old one — a completion toggle that invalidates a
  // shared provider would otherwise reconstruct, and thus rebuild, every
  // mounted row, not just the one that changed). Keyed by task id; pruned to
  // the ids actually on screen at the end of every build.
  final _rowWidgetCache = <String, _TaskRow>{};

  /// A touch's long press lifts a row into a drag (BUG-446), which took the
  /// long press the row's menu used to open on. A row let go where it was
  /// lifted opens its menu instead: [_liftedRow] is the row lifted, and
  /// [_menuAfterDropTaskId] the row whose menu opens once it is back in the
  /// list. The lifted row is rebuilt in the drag's overlay and again when it
  /// lands, so its menu is reached through [_rowMenuOpeners], which each
  /// mounted row keeps its own entry in.
  ({int index, String taskId})? _liftedRow;
  String? _menuAfterDropTaskId;
  final _rowMenuOpeners = <String, VoidCallback>{};

  void _setRowMenuOpener(
    String taskId,
    VoidCallback opener, {
    required bool mounted,
  }) {
    if (!mounted) {
      if (_rowMenuOpeners[taskId] == opener) _rowMenuOpeners.remove(taskId);
      return;
    }
    _rowMenuOpeners[taskId] = opener;
    if (_menuAfterDropTaskId != taskId) return;
    _menuAfterDropTaskId = null;
    SchedulerBinding.instance.addPostFrameCallback((_) => opener());
  }

  final _rowSignatureCache = <String, _RowSignature>{};

  // ---------------------------------------------------------------------
  // Ephemeral list search (TODO_LIST_SEARCH_HLD.md).
  //
  // Page-local and never persisted: the filter is cleared and the bar closed
  // whenever the view changes underneath it — another list, the all-tasks
  // toggle, or leaving the page — so a filter is never live while the bar
  // that explains it is gone.
  // ---------------------------------------------------------------------
  final _listSearchController = TextEditingController();
  final _listSearchFocusNode = FocusNode();
  final GlobalKey _activeMatchKey = GlobalKey();
  Timer? _listSearchDebounce;
  // Same delay as the journal Search page, for the same reason: a burst of
  // keystrokes costs one filter pass over the list, not one per character.
  static const _listSearchDebounceDelay = Duration(milliseconds: 150);
  var _listSearchBarOpen = false;
  // The debounced query actually being filtered on, as the tokens every match
  // has to satisfy. The un-split query itself lives in the field's controller.
  var _listSearchTokens = const <String>[];
  // The matches in display order (active section, then completed), rebuilt
  // every build from what is actually on screen. Enter / Shift+Enter walk
  // this, and the panel follows the one they land on.
  var _listSearchMatches = const <TodoTask>[];
  var _listSearchActiveMatchIndex = 0;
  // How long a walk stays "in progress" for the edit panel (see
  // [_armPanelFollow]). Shorter than the query debounce above: this one is
  // measured against key repeats, not typing.
  static const _panelFollowWindow = Duration(milliseconds: 120);
  Timer? _panelFollowTimer;
  var _panelFollowPending = false;
  // Subtask titles by parent id, so a query can match a task through one of
  // its subtasks. Loaded in one query per list when the bar opens rather than
  // per row: `listTasks` is top-level only, and the per-row subtask query
  // behind `_subtaskStats` fetches counts for the active section alone.
  var _subtaskTitlesByParent = const <String, List<String>>{};
  // The `_subtaskCacheEpoch` the titles above were loaded at. Anything older
  // is stale (see [_invalidateTodoListData]).
  var _subtaskTitlesEpoch = -1;
  // The view they were loaded for — a list id, or `*` for the all-tasks view.
  String? _subtaskTitlesScope;
  var _loadingSubtaskTitles = false;

  /// Whether a filter is actually applied — the bar being open with an empty
  /// query shows every task.
  bool get _listSearchActive =>
      _listSearchBarOpen && _listSearchTokens.isNotEmpty;

  /// The id of the match Enter / Shift+Enter is currently sitting on, or null
  /// when nothing is filtered.
  String? get _activeListSearchMatchId {
    if (!_listSearchActive) return null;
    final index = _listSearchActiveMatchIndex;
    if (index < 0 || index >= _listSearchMatches.length) return null;
    return _listSearchMatches[index].id;
  }

  /// Ctrl+F / Cmd+F, from anywhere on the page.
  ///
  /// A [HardwareKeyboard] handler rather than a [Shortcuts] widget for the
  /// same reason `ShellKeyboardShortcuts` uses one: shortcuts only fire for
  /// the subtree holding primary focus, and this one has to work with the
  /// composer focused, the edit panel's fields focused, or nothing focused at
  /// all. It deliberately outranks find-in-field (TODO_LIST_SEARCH_HLD.md,
  /// "Conflict note").
  bool _handleListSearchShortcut(KeyEvent event) {
    if (!mounted) return false;
    if (event is! KeyDownEvent) return false;
    if (event.logicalKey != LogicalKeyboardKey.keyF) return false;
    final keyboard = HardwareKeyboard.instance;
    if (!keyboard.isControlPressed && !keyboard.isMetaPressed) return false;
    if (!_todoPageIsForeground()) return false;
    _openListSearch();
    return true;
  }

  /// Whether this page is the one the keyboard belongs to: its shell branch is
  /// the visible one, and nothing (dialog, popover, sheet) is open over it.
  ///
  /// Every branch of the shell stays mounted, so without the first check a
  /// Ctrl+F pressed on the Journal page would open the To-Do page's search bar
  /// on a page nobody can see. [TickerMode.getValuesNotifier] rather than
  /// [TickerMode.valuesOf] because this runs from a key callback, not a
  /// build: the notifier lookup establishes no dependency.
  bool _todoPageIsForeground() {
    if (!TickerMode.getValuesNotifier(context).value.enabled) return false;
    return !(Navigator.maybeOf(context, rootNavigator: true)?.canPop() ??
        false);
  }

  /// Hands `/search` in the composer over to the search bar, taking whatever
  /// was typed after it as the query (TODO_LIST_SEARCH_HLD.md, "Composer
  /// /search handoff").
  ///
  /// Nothing is submitted as a task: the composer is cleared and unfocused, so
  /// everything typed from here lands in the search field instead.
  void _handleComposerTextChanged() {
    if (_takingDraftTitle) return;
    final notifier = ref.read(todoCaptureDraftProvider.notifier);
    if (notifier.state.title != _taskController.text) {
      if (notifier.state.title.isEmpty) _titleFromBar = false;
      notifier.state = notifier.state.copyWith(title: _taskController.text);
    }
    final query = todoSearchCommandQuery(_taskController.text);
    if (query == null) return;
    _taskController.clear();
    _taskFocusNode.unfocus();
    _openListSearch(initialQuery: query);
  }

  /// Set while the composer takes up the quick-add bar's title, which is no
  /// typing of its own: `/search` typed in the bar is the bar's text to keep.
  var _takingDraftTitle = false;

  /// Whether the composer's title started in the quick-add bar, so that the
  /// bar's due date and list are about it. One started here isn't, and leaves
  /// them to the next bar.
  var _titleFromBar = true;

  /// The composer and the quick-add bar hold one title, so what is typed in
  /// the bar while this page waits behind it is here on the way back.
  void _takeDraftTitle(String title) {
    if (title == _taskController.text) return;
    _titleFromBar = true;
    _takingDraftTitle = true;
    _taskController.value = TextEditingValue(
      text: title,
      selection: TextSelection.collapsed(offset: title.length),
    );
    _takingDraftTitle = false;
  }

  /// Esc closes, Enter walks to the next match, Shift+Enter to the previous.
  KeyEventResult _handleListSearchKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      _closeListSearch();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      _stepListSearchMatch(HardwareKeyboard.instance.isShiftPressed ? -1 : 1);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Opens the bar, or refocuses it when it is already up.
  ///
  /// [initialQuery] comes from the composer handoff and is applied without
  /// waiting out the debounce — the user already finished typing it somewhere
  /// else. A Ctrl+F onto an open bar selects the existing query instead, so
  /// the next keystroke replaces it.
  void _openListSearch({String? initialQuery}) {
    var applied = false;
    setState(() {
      _listSearchBarOpen = true;
      if (initialQuery != null) {
        _listSearchController.text = initialQuery;
        _listSearchController.selection = TextSelection.collapsed(
          offset: initialQuery.length,
        );
        _applyListSearchQuery(initialQuery);
        applied = true;
      } else if (_listSearchController.text.isNotEmpty) {
        _listSearchController.selection = TextSelection(
          baseOffset: 0,
          extentOffset: _listSearchController.text.length,
        );
      }
    });
    _listSearchFocusNode.requestFocus();
    // The composer handoff arrives with its query already typed, so the panel
    // lands on the top match without waiting out a debounce that never runs.
    if (applied) _revealActiveMatchInPanel();
    unawaited(_ensureSubtaskTitles());
  }

  void _closeListSearch() {
    if (!_listSearchBarOpen && _listSearchController.text.isEmpty) return;
    setState(_resetListSearchState);
  }

  /// Clears every trace of the filter. Callers outside a build wrap this in
  /// [setState]; [didChangeDependencies] calls it bare, since the build that
  /// picks the change up is already about to run.
  void _resetListSearchState() {
    _listSearchDebounce?.cancel();
    _listSearchDebounce = null;
    _panelFollowTimer?.cancel();
    _panelFollowTimer = null;
    _panelFollowPending = false;
    _listSearchBarOpen = false;
    _listSearchTokens = const [];
    _listSearchMatches = const [];
    _listSearchActiveMatchIndex = 0;
    if (_listSearchController.text.isNotEmpty) {
      // Deferred: clearing notifies the field's listeners, and this can run
      // from didChangeDependencies, where that is a build-phase setState.
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) _listSearchController.clear();
      });
    }
    if (_listSearchFocusNode.hasFocus) _listSearchFocusNode.unfocus();
  }

  void _onListSearchChanged(String _) {
    _listSearchDebounce?.cancel();
    _listSearchDebounce = Timer(_listSearchDebounceDelay, () {
      if (!mounted) return;
      setState(() => _applyListSearchQuery(_listSearchController.text));
      _scrollListSearchToTop();
      _revealActiveMatchInPanel();
    });
  }

  /// Applies a pending debounce early. Returns whether there was one, so Enter
  /// pressed straight after typing lands on the first match rather than
  /// stepping past it.
  bool _flushListSearchDebounce() {
    if (!(_listSearchDebounce?.isActive ?? false)) return false;
    _listSearchDebounce!.cancel();
    _listSearchDebounce = null;
    setState(() => _applyListSearchQuery(_listSearchController.text));
    _scrollListSearchToTop();
    _revealActiveMatchInPanel();
    return true;
  }

  /// Sets the filter itself. Must be called from inside a [setState].
  void _applyListSearchQuery(String query) {
    _listSearchTokens = todoSearchTokens(query);
    _listSearchActiveMatchIndex = 0;
  }

  /// Scrolls to the first match, which — since non-matching rows are hidden
  /// rather than dimmed — is the top of the list.
  void _scrollListSearchToTop() {
    if (!_listSearchActive || !_taskScrollController.hasClients) return;
    final position = _taskScrollController.position;
    if (position.pixels <= 0) return;
    position.animateTo(
      0,
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
    );
  }

  void _stepListSearchMatch(int delta) {
    if (_flushListSearchDebounce()) return;
    if (_listSearchMatches.isEmpty) return;
    // Dart's % is non-negative for a positive modulus, so this wraps at both
    // ends without a branch.
    final index =
        (_listSearchActiveMatchIndex + delta) % _listSearchMatches.length;
    final task = _listSearchMatches[index];
    // Leading edge: a step that arrives after the walk has gone quiet moves
    // the panel with it, so a single Enter is as immediate as it ever was.
    // The ones that arrive mid-walk only move the ring and the scroll, and
    // [_armPanelFollow] lands the panel on wherever the walk stops.
    // At phone width the panel covers the results, so a walk leaves it to
    // the user to open the match they want (BUG-453).
    final panelFollows = !context.isCompactWidth;
    final followNow = panelFollows && !(_panelFollowTimer?.isActive ?? false);
    setState(() {
      _listSearchActiveMatchIndex = index;
      // Moved in this same build, rather than through
      // [_revealActiveMatchInPanel]. That one defers a frame because it also
      // runs off a query change, where the match list is still the previous
      // build's — a step has no such problem, since the list it walks is
      // exactly what the last build produced. Deferring cost the page a
      // second full rebuild for every key repeat.
      if (followNow && _editPanelTask?.id != task.id) {
        _editPanelTask = task;
        _selectedTaskId = task.id;
      }
    });
    if (followNow) {
      _panelController.duration = _panelAnimationDuration;
      _panelController.forward();
    }
    if (panelFollows) _armPanelFollow(didFollow: followNow);
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) _scrollToActiveMatch();
    });
  }

  /// Holds the panel still while Enter is walking the matches quickly, and
  /// hands it the match the walk ended on.
  ///
  /// Rebuilding the panel is around three quarters of what one step costs —
  /// and, since it points at another task, it also runs a subtask query, a
  /// Firestore flush for the task it is leaving and a fresh editing session
  /// for the one it arrives at. At the keyboard's repeat rate that is what
  /// dropped frames, and none of the panels in between are on screen long
  /// enough to read.
  void _armPanelFollow({required bool didFollow}) {
    _panelFollowTimer?.cancel();
    // A step the panel didn't take is one it still owes; after a leading-edge
    // follow it owes nothing, and the timer below just marks the window.
    if (!didFollow) _panelFollowPending = true;
    _panelFollowTimer = Timer(_panelFollowWindow, () {
      if (!_panelFollowPending) return;
      _panelFollowPending = false;
      if (!mounted || !_listSearchActive) return;
      final index = _listSearchActiveMatchIndex;
      if (index < 0 || index >= _listSearchMatches.length) return;
      final task = _listSearchMatches[index];
      if (_editPanelTask?.id == task.id) return;
      _openEditPanel(task);
    });
  }

  /// Puts the edit panel on the match Enter / Shift+Enter is sitting on,
  /// opening it if it was closed — walking the results is how the user reads
  /// them, so the panel goes where the walk goes.
  ///
  /// Deferred a frame because [_listSearchMatches] is rebuilt *during* build
  /// from what the list actually renders: at the moment a query is applied or
  /// Enter steps, it still holds what the previous build showed. The guards
  /// re-check everything after that build, since the filter can have been
  /// closed or emptied in between.
  void _revealActiveMatchInPanel() {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_listSearchActive) return;
      // At phone width the panel would cover the results (BUG-453).
      if (context.isCompactWidth) return;
      final index = _listSearchActiveMatchIndex;
      if (index < 0 || index >= _listSearchMatches.length) return;
      final task = _listSearchMatches[index];
      // Already there: re-opening would restart the reveal animation and
      // re-read the task's subtasks for nothing.
      if (_editPanelTask?.id == task.id) return;
      _openEditPanel(task);
    });
  }

  /// A row opening its own panel while a filter is applied, which also moves
  /// the Enter cursor onto it — otherwise the row wearing the active-match
  /// ring and the row the panel is showing would be two different tasks, and
  /// the next Enter would jump back to wherever the walk had reached.
  void _openEditPanelFromRow(TodoTask task) {
    if (_listSearchActive) {
      final index = _listSearchMatches.indexWhere((m) => m.id == task.id);
      if (index >= 0) _listSearchActiveMatchIndex = index;
    }
    _openEditPanel(task);
  }

  /// Brings the active match on screen, centred so the floating bar never
  /// covers it.
  ///
  /// The row carries [_activeMatchKey] only while it *is* the active match, so
  /// stepping to a match that is scrolled out of view has no context to aim
  /// at. That case walks towards it instead: the match list is exactly what
  /// the list renders, so the match's index is its fraction of the scroll
  /// extent — jumping there materializes the row, and the next pass finds its
  /// key mounted. Bounded like the journal page's equivalent walk, because an
  /// estimate that never converges must not re-arm itself every frame.
  void _scrollToActiveMatch({int attempt = 0}) {
    if (!mounted || !_taskScrollController.hasClients) return;
    final anchor = _activeMatchKey.currentContext;
    if (anchor != null) {
      Scrollable.ensureVisible(
        anchor,
        alignment: 0.5,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
      return;
    }
    if (attempt >= 4 || _listSearchMatches.length < 2) return;
    final position = _taskScrollController.position;
    if (position.maxScrollExtent <= 0) return;
    final fraction =
        _listSearchActiveMatchIndex / (_listSearchMatches.length - 1);
    position.jumpTo(position.maxScrollExtent * fraction);
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) _scrollToActiveMatch(attempt: attempt + 1);
    });
  }

  /// Loads the subtask titles the filter matches through, one query per list
  /// in view, and only while the bar is open.
  ///
  /// Reuses [_subtaskCacheEpoch] — bumped whenever subtask data changes — as
  /// the freshness check, alongside the scope the titles were loaded for, so
  /// reopening the bar in another list doesn't match against the old one's.
  Future<void> _ensureSubtaskTitles() async {
    if (_loadingSubtaskTitles) return;
    final scope = _showAllTasks ? '*' : (_selectedListId ?? '');
    if (_subtaskTitlesEpoch == _subtaskCacheEpoch &&
        _subtaskTitlesScope == scope) {
      return;
    }
    final lists = ref.read(todoListsProvider).valueOrNull;
    final listIds = _showAllTasks
        ? [
            for (final list in lists ?? const <TodoListModel>[])
              if (list.includeInAllView) list.id,
          ]
        : [?_selectedListId];
    if (listIds.isEmpty) return;
    final epoch = _subtaskCacheEpoch;
    final repo = ref.read(todoRepositoryProvider);
    final titles = <String, List<String>>{};
    _loadingSubtaskTitles = true;
    try {
      for (final listId in listIds) {
        final tasks = await repo.listTasks(listId, topLevelOnly: false);
        for (final task in tasks) {
          final parentId = task.parentTaskId;
          if (parentId == null) continue;
          (titles[parentId] ??= <String>[]).add(task.title);
        }
      }
    } finally {
      _loadingSubtaskTitles = false;
    }
    if (!mounted) return;
    setState(() {
      _subtaskTitlesByParent = titles;
      _subtaskTitlesEpoch = epoch;
      _subtaskTitlesScope = scope;
    });
  }

  @override
  void initState() {
    super.initState();
    _container = ProviderScope.containerOf(context, listen: false);
    _taskScrollController.addListener(_onTaskScrollActivity);
    HardwareKeyboard.instance.addHandler(_handleListSearchShortcut);
    // A controller listener, not the composer field's onChanged: `/search`
    // has to be caught however the text got there, a paste included.
    _taskController.text = ref.read(todoCaptureDraftProvider).title;
    _taskController.addListener(_handleComposerTextChanged);
    _holdForSignedInAccount();
    // Set once, here, because FocusNode.onKeyEvent is a single slot and the
    // bar's field is inflated and torn down repeatedly as it opens and closes.
    _listSearchFocusNode.onKeyEvent = _handleListSearchKey;
    // Deferred toggles must reach disk before the window closes.
    PendingFlushRegistry.instance.register(_flushPendingCompletionSaves);
    _panelController = AnimationController(
      vsync: this,
      duration: _todoEditPanelDuration,
    );
    // Finalized in didChangeDependencies — inherited-widget lookups
    // (VoyagerMotion.reduced needs MediaQuery) aren't safe in initState.
    _panelAnimation = CurvedAnimation(
      parent: _panelController,
      curve: Curves.linear,
    );
    _panelController.addStatusListener((status) {
      if (!mounted) return;
      if (status == AnimationStatus.dismissed) {
        // Captured before clearing _editPanelTask below: onClose used to
        // invalidate immediately, in the very same frame the reverse
        // animation started — bumping _subtaskCacheEpoch and busting every
        // cached row's widget (see _rowFor) right as the panel began
        // sliding shut. Waiting for the animation to actually finish here
        // means that rebuild lands after the panel is already gone instead
        // of competing with it for frame budget.
        final closedListId = _editPanelTask?.listId;
        setState(() {
          _editPanelTask = null;
          _selectedTaskId = null;
        });
        if (closedListId != null) {
          _invalidateTodoListData(listId: closedListId);
        }
      }
    });
    final savedSettings = ref.read(settingsProvider).valueOrNull;
    final defaultListId = savedSettings?.defaultTodoListId;
    if (defaultListId != null) {
      // A default list replaces the whole "reopen where you left off" restore
      // — both the id and the all-tasks flag — rather than layering on it.
      _selectedListId = defaultListId;
      _showAllTasks = false;
    } else {
      final savedId = savedSettings?.lastViewedTodoListId;
      if (savedId != null) {
        _selectedListId = savedId;
      }
      // Both, not one or the other: reopening into the all-view still needs the
      // concrete list, since that is where new tasks are filed.
      _showAllTasks = savedSettings?.todoShowAllTasks ?? false;
    }
    _appliedSavedShowAllTasks = savedSettings != null;
    _appliedDefaultListId = defaultListId;
  }

  /// Restores the saved view — a default list if one is set, otherwise the
  /// last-viewed list and all-tasks flag — on the first build that has
  /// settings, for the case where [initState] read them while still loading.
  void _applySavedViewPreferences(AppSettings? settings) {
    if (settings == null) return;
    if (_appliedSavedShowAllTasks) {
      _followChangedDefaultList(settings);
      return;
    }
    _appliedSavedShowAllTasks = true;
    final defaultListId = settings.defaultTodoListId;
    _appliedDefaultListId = defaultListId;
    if (defaultListId != null) {
      // Assigned straight away rather than from the post-frame callback below:
      // this runs at the top of build and _resolveListId reads _selectedListId
      // further down the *same* build, so deferring it would let that resolve
      // against the stale id and write it back before this ever applied.
      _selectedListId = defaultListId;
    }
    // A default list replaces the saved all-tasks flag rather than layering on
    // top of it — the page opens into that list, not the combined view.
    final showAll = defaultListId == null && settings.todoShowAllTasks;
    if (showAll == _showAllTasks) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _showAllTasks = showAll);
    });
  }

  /// Opens into a default-view list that arrived after the saved view was
  /// applied — the pull of a cold sign-in, or another device setting one —
  /// as long as the user hasn't chosen a view here since (BUG-228).
  void _followChangedDefaultList(AppSettings settings) {
    final defaultListId = settings.defaultTodoListId;
    if (_userChoseView ||
        defaultListId == null ||
        defaultListId == _appliedDefaultListId) {
      return;
    }
    // The pull can write the setting before the list itself; until the list
    // is here _resolveListId would only fall back, so wait for a later build.
    final lists = ref.read(todoListsProvider).valueOrNull;
    if (lists == null || !lists.any((list) => list.id == defaultListId)) {
      return;
    }
    // Switching now would carry an open edit panel, a list filter or a
    // reorder in flight onto the other list; any of them means the user is
    // already working here.
    if (_editPanelTask != null ||
        _listSearchBarOpen ||
        _optimisticActiveTaskOrder != null) {
      _userChoseView = true;
      return;
    }
    _appliedDefaultListId = defaultListId;
    // Same-build assignment as in [_applySavedViewPreferences].
    _selectedListId = defaultListId;
    if (!_showAllTasks) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _showAllTasks = false);
    });
  }

  /// A deleted default list keeps its id, so restoring the list brings the
  /// setting back (BUG-072). Until then the page opens as if there were no
  /// default, the saved "All tasks" view included. The id can only be checked
  /// once the lists have loaded, which may be after the saved view was
  /// applied; the last-viewed list needs nothing here, since _resolveListId
  /// already falls back to it.
  void _reopenPastDeadDefault(AppSettings settings) {
    if (_checkedDefaultIsLive || !_appliedSavedShowAllTasks) return;
    final lists = ref.read(todoListsProvider).valueOrNull;
    if (lists == null) return;
    _checkedDefaultIsLive = true;
    final defaultListId = _appliedDefaultListId;
    if (_userChoseView ||
        defaultListId == null ||
        lists.any((list) => list.id == defaultListId) ||
        !settings.todoShowAllTasks) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _userChoseView) return;
      setState(() => _showAllTasks = true);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Every shell branch stays mounted, so leaving the page is a TickerMode
    // flip rather than a dispose. A filter must never outlive the bar that
    // explains it, so it goes with the page. Called bare: the build that
    // reflects it is the one this callback is running ahead of.
    if (!TickerMode.valuesOf(context).enabled && _listSearchBarOpen) {
      _resetListSearchState();
    }
    if (_configuredPanelMotion) return;
    _configuredPanelMotion = true;
    // The initState instance keeps its status listener on _panelController and
    // would otherwise tick for the page's lifetime, flagged by Flutter's
    // animation leak tracking.
    _panelAnimation.dispose();
    _panelAnimation = CurvedAnimation(
      parent: _panelController,
      curve: VoyagerMotion.reduced(context)
          ? Curves.easeOut
          : VoyagerSpring.drawerCurve,
    );
  }

  Future<void> _persistLastViewedList(String listId) async {
    final settingsRepo = ref.read(settingsRepositoryProvider);
    final settingsNotifier = ref.read(settingsProvider.notifier);
    final settings = await settingsRepo.getSettings();
    if (settings.lastViewedTodoListId == listId) return;
    await settingsNotifier.saveSettings(
      settings.copyWith(lastViewedTodoListId: listId),
    );
  }

  void _markListViewed(String listId) {
    _userChoseView = true;
    unawaited(_persistLastViewedList(listId));
  }

  Future<void> _persistShowAllTasks(bool showAll) async {
    final settingsRepo = ref.read(settingsRepositoryProvider);
    final settingsNotifier = ref.read(settingsProvider.notifier);
    final settings = await settingsRepo.getSettings();
    if (settings.todoShowAllTasks == showAll) return;
    await settingsNotifier.saveSettings(
      settings.copyWith(todoShowAllTasks: showAll),
    );
  }

  Future<void> _persistCompletedExpanded(bool expanded) async {
    final settingsRepo = ref.read(settingsRepositoryProvider);
    final settingsNotifier = ref.read(settingsProvider.notifier);
    final settings = await settingsRepo.getSettings();
    if (settings.todoCompletedSectionExpanded == expanded) return;
    await settingsNotifier.saveSettings(
      settings.copyWith(todoCompletedSectionExpanded: expanded),
    );
  }

  Future<void> _persistEditSidePanelWidth(double? width) async {
    final settingsRepo = ref.read(settingsRepositoryProvider);
    final settingsNotifier = ref.read(settingsProvider.notifier);
    final settings = await settingsRepo.getSettings();
    if (settings.editSidePanelWidth == width) return;
    await settingsNotifier.saveSettings(
      width == null
          ? settings.copyWith(clearEditSidePanelWidth: true)
          : settings.copyWith(editSidePanelWidth: width),
    );
  }

  TodoTask? _panelTaskFor(List<TodoTask> sorted) {
    final panelTask = _editPanelTask;
    if (panelTask == null) return null;
    final onScreen = sorted.cast<TodoTask?>().firstWhere(
      (task) => task!.id == panelTask.id,
      orElse: () => null,
    );
    if (onScreen != null) return onScreen;

    // Not in the list on screen: the panel's list flag moves a task without
    // following it. Resolved against its own list instead, so a roll-forward,
    // a remote edit or any other write still reaches the panel (BUG-065).
    // One list, already cached by its provider, and only while this lasts.
    final ownProvider = todoTasksProvider(panelTask.listId);
    ref.listen<AsyncValue<List<TodoTask>>>(
      ownProvider,
      (previous, next) => _refreshOrDeferWhileScrolling(),
    );
    final ownTasks = ref.read(ownProvider).valueOrNull;
    final persisted = ownTasks?.cast<TodoTask?>().firstWhere(
      (task) => task!.id == panelTask.id,
      orElse: () => null,
    );
    if (ownTasks == null || persisted == null) return panelTask;
    // The list on screen reconciles only its own rows, so this one's
    // optimistic overrides are settled here.
    _reconcileCompletionOverrides(ownTasks);
    _reconcileTaskOverrides(ownTasks);
    final task = _taskOverrides[persisted.id] ?? persisted;
    final toggled = _completionOverrides[persisted.id];
    return toggled == null ? task : _withCompletion(task, toggled);
  }

  /// [task] with [toggled]'s completion, stamp and all.
  TodoTask _withCompletion(TodoTask task, TodoTask toggled) => task.copyWith(
    completed: toggled.completed,
    completedAt: toggled.completedAt,
    completedUtcOffsetMinutes: toggled.completedUtcOffsetMinutes,
  );

  // Read live (not cached at construction) so toggling the dev flag takes
  // effect on the very next open/close, without needing to leave and
  // re-enter the todo page.
  Duration get _panelAnimationDuration => DevFlags.slowTodoEditPanelAnimation
      ? _todoEditPanelDuration * 10
      : _todoEditPanelDuration;

  void _openEditPanel(TodoTask task) {
    setState(() {
      _editPanelTask = task;
      _selectedTaskId = task.id;
    });
    _panelController.duration = _panelAnimationDuration;
    _panelController.forward();
  }

  void _closeEditPanel() {
    _panelController.duration = _panelAnimationDuration;
    _panelController.reverse();
  }

  /// The list being viewed, and — while "All tasks" is on, where there is no
  /// single list on screen — the list a new task belongs to. Shares
  /// [resolveNewItemTarget] with the journal page's `_journalIdForNewEntry` so
  /// the two views answer this the same way.
  String _resolveListId(List<TodoListModel> lists, AppSettings? settings) {
    return resolveNewItemTarget(
          currentId: _selectedListId,
          lastViewedId: settings?.lastViewedTodoListId,
          defaultId: settings?.defaultTodoListId,
          availableIds: [for (final list in lists) list.id],
        ) ??
        legacyTodoListId;
  }

  @override
  void dispose() {
    // Don't strand a deferred toggle: it hasn't been written yet, and the
    // providers it refreshes are kept alive app-wide (the calendar reads task
    // markers off allTodoTasksProvider), so both would outlive this page.
    PendingFlushRegistry.instance.unregister(_flushPendingCompletionSaves);
    unawaited(_flushPendingCompletionSaves());
    // Same reason as the completion flush: the write hasn't happened yet and
    // the providers it refreshes outlive this page.
    for (final taskId in _rollForwardTimers.keys.toList()) {
      _rollForwardTimers.remove(taskId)?.cancel();
      unawaited(_applyRecurringRollForward(taskId));
    }
    // Cancelled explicitly rather than relying on _flushPendingCompletionSaves
    // to do it: a push failure can re-arm either timer after that flush has
    // already run, leaving a live Timer on a disposed State that later
    // invalidates providers.
    _completionSaveTimer?.cancel();
    _scrollIdleTimer?.cancel();
    _coalescedRefreshTimer?.cancel();
    _taskScrollController.removeListener(_onTaskScrollActivity);
    HardwareKeyboard.instance.removeHandler(_handleListSearchShortcut);
    _taskController.removeListener(_handleComposerTextChanged);
    _listSearchDebounce?.cancel();
    _panelFollowTimer?.cancel();
    _listSearchController.dispose();
    _listSearchFocusNode.dispose();
    _hoveredTaskId.dispose();
    _panelAnimation.dispose();
    _panelController.dispose();
    _taskController.dispose();
    _taskFocusNode.dispose();
    _taskScrollController.dispose();
    super.dispose();
  }

  /// Creates the built-in list if there are no lists at all, and returns the
  /// current lists straight from the repository — the caller needs a set that
  /// is guaranteed to include anything just created, which the provider may
  /// not have yet.
  ///
  /// Not whenever the built-in list alone is missing: next to the user's own
  /// lists it stayed empty and hidden, and a new device opened on it (BUG-012).
  Future<List<TodoListModel>> _ensureDefaultList() async {
    final repo = ref.read(todoRepositoryProvider);
    var lists = await repo.listLists();
    if (lists.isEmpty) {
      final now = utcNow();
      final list = TodoListModel(
        id: legacyTodoListId,
        name: 'To-do',
        createdAt: now,
        updatedAt: now,
      );
      await repo.upsertList(list);
      ref.read(remoteSyncServiceProvider).pushTodoList(list);
      lists = await repo.listLists();
    }
    final defaultListId = ref
        .read(settingsProvider)
        .valueOrNull
        ?.defaultTodoListId;
    _selectedListId ??= lists
        .cast<TodoListModel?>()
        .firstWhere(
          (l) => l!.id == defaultListId,
          orElse: () => lists.isNotEmpty ? lists.first : null,
        )
        ?.id;
    return lists;
  }

  /// The list a new task belongs to. While "All tasks" is on this is the list
  /// last actually opened — see [resolveNewItemTarget], which the journal
  /// page's `_journalIdForNewEntry` also calls so the two views agree.
  String _listIdForNewTask(List<TodoListModel> lists) {
    final settings = ref.read(settingsProvider).valueOrNull;
    return resolveNewItemTarget(
          currentId: _selectedListId,
          lastViewedId: settings?.lastViewedTodoListId,
          defaultId: settings?.defaultTodoListId,
          availableIds: [for (final list in lists) list.id],
        ) ??
        legacyTodoListId;
  }

  /// The todo hotkey's in-app path: focus the composer, which already holds the
  /// quick-add bar's unsaved title.
  ///
  /// A list picked on the bar that still stands becomes the page's list. The
  /// due date stays in the draft, for [_addTask] to file the task with.
  Future<void> _takeQuickCaptureDraft() async {
    final draft = ref.read(todoCaptureDraftProvider);
    final carried = draft.title.isNotEmpty && _titleFromBar;
    if (carried) {
      if (draft.listId != null) {
        final lists = await ref.read(todoRepositoryProvider).listLists();
        final picked = await _pickedListId(draft, lists);
        if (!mounted) return;
        if (picked != null) _selectListFromSwitcher(picked);
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // A one-line field selects all of its text when it gains focus on
      // desktop, and the first keystroke would replace the carried draft
      // (BUG-033). Put the caret back at its end once focus lands; this
      // listener is added after the field's own, so it runs after that
      // select-all.
      if (carried && !_taskFocusNode.hasFocus) {
        void caretToEnd() {
          _taskFocusNode.removeListener(caretToEnd);
          if (!_taskFocusNode.hasFocus) return;
          _taskController.selection = TextSelection.collapsed(
            offset: _taskController.text.length,
          );
        }

        _taskFocusNode.addListener(caretToEnd);
      }
      _taskFocusNode.requestFocus();
    });
  }

  /// The add still being written, which the next one waits for. The composer
  /// wires [_addTask] to both onSubmitted and the Add button, neither
  /// debounced, and two adds running at once reindexed the undated section
  /// from the same sibling snapshot, leaving two rows sharing a sortOrder.
  /// Queued rather than dropped: the composer keeps focus, so a quick second
  /// Enter is a second task.
  Future<void> _pendingAdd = Future.value();

  Future<void> _addTask() {
    final title = _taskController.text.trim();
    if (title.isEmpty) return Future.value();
    final notifier = ref.read(todoCaptureDraftProvider.notifier);
    // The due date or list a bar picked for this title goes with it, rather
    // than onto the next bar.
    final add = (_titleFromBar ? notifier.state : const TodoCaptureDraft())
        .copyWith(title: title);
    // Before the awaits, so a quick second Enter can't read the same title.
    _taskController.clear();
    if (_titleFromBar) notifier.state = const TodoCaptureDraft();
    if (_holdingForPull) {
      _holdForSignedInAccount();
      setState(() => _heldForPull.add((id: newId(), draft: add)));
      unawaited(_saveHeldForPull());
      return Future.value();
    }
    return _queueInsert(add);
  }

  Future<void> _queueInsert(TodoCaptureDraft add, {String? id}) {
    // A failed add still reports to its own caller; the queue carries on.
    return _pendingAdd = _pendingAdd
        .catchError((Object _) {})
        .then((_) => _insertTask(add, id: id));
  }

  /// Tasks typed while the page had no lists and a sign-in's startup pull was
  /// still running. Adding one then would create the built-in list with a
  /// fresh stamp over the account's own, still on their way: a renamed
  /// built-in list renamed back on every device, or a stray "To-do" next to
  /// the user's lists (BUG-221). Held here and added, in order, once the
  /// pull is done. Kept on disk meanwhile, for a restore the app is killed
  /// during (BUG-786).
  final _heldForPull = <HeldTodoTask>[];
  late final _heldStore = ref.read(heldTodoTaskStoreProvider);
  Future<void> _heldLoaded = Future.value();

  /// The account [_heldForPull] is held for: another's are left in its own
  /// file, not added to this one's lists.
  String? _heldFor;

  /// Makes what's held the signed-in account's, loading what it kept, when
  /// another account's was held. False when no one is signed in.
  bool _holdForSignedInAccount() {
    final uid = ref.read(authNotifierProvider).userId;
    if (uid == null) return false;
    if (uid != _heldFor) {
      _heldFor = uid;
      _heldForPull.clear();
      _heldLoaded = _loadHeldForPull(uid);
    }
    return true;
  }

  Future<void> _loadHeldForPull(String uid) async {
    final kept = await _heldStore.load(uid);
    if (kept.isEmpty || !mounted || uid != _heldFor) return;
    setState(() => _heldForPull.insertAll(0, kept));
    _releaseHeldIfListsAreHere();
  }

  /// After the load, so what an earlier run held isn't written over; not
  /// once another account's are held.
  Future<void> _saveHeldForPull() {
    final uid = _heldFor;
    if (uid == null) return Future.value();
    return _heldLoaded.then((_) {
      if (uid == _heldFor) return _heldStore.save(uid, _heldForPull);
    });
  }

  /// For tasks an earlier run held: the pull they waited for can be over, or
  /// not begun, by the time this page opens. With no lists yet, the latter
  /// can't be told from an account that has none.
  void _releaseHeldIfListsAreHere() {
    if (ref.read(startupPullPendingProvider)) return;
    if ((ref.read(todoListsProvider).valueOrNull ?? const []).isEmpty) return;
    _releaseHeldForPull();
  }

  bool get _holdingForPull =>
      ref.read(startupPullPendingProvider) &&
      (ref.read(todoListsProvider).valueOrNull ?? const []).isEmpty;

  void _releaseHeldForPull() {
    // Signed out before the pull finished: kept for that account's next
    // sign-in.
    if (!_holdForSignedInAccount() || _heldForPull.isEmpty) return;
    final held = List.of(_heldForPull);
    setState(_heldForPull.clear);
    unawaited(
      Future.wait([
        for (final (:id, :draft) in held) _queueInsert(draft, id: id),
      ]).then((_) => _saveHeldForPull()),
    );
  }

  /// The list a bar picked, while the pick still stands.
  Future<String?> _pickedListId(
    TodoCaptureDraft draft,
    List<TodoListModel> lists,
  ) async {
    final picked = draft.listId;
    if (picked == null || !lists.any((list) => list.id == picked)) return null;
    // Off disk, as the bar reads it: [settingsProvider] can lag list touches.
    final settings = await ref.read(settingsRepositoryProvider).getSettings();
    return draft.listIdBasis == settings.lastViewedTodoListId ? picked : null;
  }

  Future<void> _insertTask(TodoCaptureDraft add, {String? id}) async {
    try {
      if (id != null &&
          await ref.read(todoRepositoryProvider).getTask(id) != null) {
        return;
      }
      final lists = await _ensureDefaultList();
      final picked = await _pickedListId(add, lists);
      final repo = ref.read(todoRepositoryProvider);
      final remoteSync = ref.read(remoteSyncServiceProvider);
      final sounds = ref.read(appSoundsProvider);
      final now = utcNow();
      final listId = picked ?? _listIdForNewTask(lists);
      if (picked != null && !_showAllTasks && picked != _selectedListId) {
        // The page follows, so the new task is in view.
        _selectListFromSwitcher(picked);
      } else {
        // Adding is a touch too: the todo hotkey's bar defaults to this list.
        _markListViewed(listId);
      }
      final due = add.dueDate?.toUtc();
      final task = TodoTask(
        id: id ?? newId(),
        listId: listId,
        title: add.title,
        dueDate: due,
        dueHasTime: due != null && add.dueHasTime,
        dueDateSetAt: due == null ? null : now,
        createdAt: now,
        updatedAt: now,
      );
      final siblings = await repo.listTasks(listId);
      final active = activeTopLevelTasks(siblings);
      final batch = applyTaskPlacement(task, active);
      for (final updated in batch.tasks) {
        await repo.upsertTask(updated);
        remoteSync.pushTodoTaskInBackground(updated);
      }
      sounds.play(AppSound.saved);
      final placed = batch.tasks.firstWhere((t) => t.id == task.id);
      if (!mounted) return;
      setState(() {
        _applySortBatchOptimistic(batch, [...active, task]);
      });
      logTodoSortDebug(
        ref.read(todoSortDebugLoggerProvider),
        'NEW_TASK',
        task: placed,
        details: 'listId=${task.listId} sortOrder: 0 → ${placed.sortOrder}',
      );
      ref.invalidate(todoTasksProvider(task.listId));
      _invalidateTodoListData();
    } finally {
      if (mounted) _taskFocusNode.requestFocus();
    }
  }

  /// Commits a toggle after its row has already played its own shrink
  /// animation (see [_TaskRowState._handleToggle], which awaits that before
  /// calling this). Both directions reach this point the same way — the row
  /// that just collapsed to nothing is about to disappear from the section
  /// it was in and reappear, growing in, in the other one — so there is
  /// nothing left here that differs by direction beyond which override flips
  /// and which sort placement applies.
  Future<void> _toggleTask(TodoTask task, bool? completed) async {
    final value = completed ?? false;
    final activeInList = _activeInList(_lastActiveAll, task.listId);
    // Uncompleting snaps the task back to the top of its section, renumbering
    // everything below it. With the write deferred, the row would otherwise
    // re-enter at the stale sort order it carried into the completed section
    // and only jump into place when the write lands — so place it optimistically
    // now, the same way the star and due-date menus do.
    final placement = value
        ? null
        : applyTaskUncomplete(task.copyWith(completed: false), activeInList);
    final toggled = task.copyWith(completed: value);
    setState(() {
      _enteringTaskId = task.id;
      _completionOverrides[task.id] = toggled;
      if (value) {
        // See _lingeringActiveIds: keeps this id counted in the active
        // section's rendering for one more frame than the data otherwise
        // would, so SliverReorderableList doesn't have to reconcile a
        // removal in the same frame everything else about this toggle
        // changes. Cleared below once that extra frame has rendered.
        _lingeringActiveIds.add(task.id);
        _optimisticActiveTaskOrder?.remove(task.id);
        if (_optimisticActiveTaskOrder?.isEmpty ?? false) {
          _optimisticActiveTaskOrder = null;
        }
        // A task added this session leaves a lingering entry in _taskOverrides
        // with completed:false. Once the deferred write lands and the completion
        // override is reconciled away, that stale override — which _tasksWithOverrides
        // applies — would flip the task straight back to active. Keep it in sync
        // with the completion so it reconciles cleanly instead.
        final lingering = _taskOverrides[task.id];
        if (lingering != null) {
          _taskOverrides[task.id] = _withCompletion(lingering, toggled);
        }
      } else if (placement != null) {
        _applySortBatchOptimistic(placement, activeInList);
        logTodoSortDebug(
          ref.read(todoSortDebugLoggerProvider),
          'UNCOMPLETE_OPTIMISTIC',
          task: task,
          details:
              'activeInListIds=${activeInList.map((t) => t.id).join(",")} '
              'placementIds=${placement.tasks.map((t) => t.id).join(",")} '
              'optimisticOrder=${_optimisticActiveTaskOrder?.join(",")}',
        );
      }
    });
    // Consumed by the row built for this task in its new section during the
    // build this setState schedules. Cleared straight after so the row
    // doesn't replay the animation every time it is rebuilt (scrolling it out
    // of the cache extent and back would otherwise re-run it). No setState:
    // nothing on screen reads this outside of row construction.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _enteringTaskId != task.id) return;
      _enteringTaskId = null;
    });
    if (value) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() => _lingeringActiveIds.remove(task.id));
      });
    }
    // Reached only after the row's own exit collapse
    // (_TaskRowState._exitDuration) has already played out — same for both
    // directions now — so the save it schedules is already held that long
    // past the tap.
    // The two deferred queues have to be mutually exclusive. Both are keyed by
    // task id and both fire _todoCompletionSaveDelay after the tap, so a second
    // tap inside that window would otherwise leave the first tap's timer live:
    // un-ticking a repeating task would still roll its due date forward a whole
    // occurrence, with nothing on screen to explain it.
    if (value && task.repeats) {
      _pendingCompletionSaves.remove(task.id);
      _scheduleRecurringRollForward(task.id);
    } else {
      _rollForwardTimers.remove(task.id)?.cancel();
      _schedulePersistTaskCompletion(toggled);
    }
  }

  /// Ticks a repeating task over to its next occurrence.
  ///
  /// [_toggleTask] has already played the optimistic completion, so the row
  /// shows its check and collapses out of the active section exactly as a
  /// one-off would. What lands at the end of that animation is a live task
  /// carrying the next due date rather than a completed one — which is what
  /// brings the row back.
  void _scheduleRecurringRollForward(String taskId) {
    _rollForwardTimers.remove(taskId)?.cancel();
    _rollForwardTimers[taskId] = Timer(
      _todoCompletionSaveDelay,
      () => unawaited(_applyRecurringRollForward(taskId)),
    );
  }

  Future<void> _applyRecurringRollForward(String taskId) async {
    _rollForwardTimers.remove(taskId);
    // A tick from before a restore; the restored row is what stands now.
    if (_restoreFence.isStale) return;
    // Through [completeTodoTask], which is the same write the calendar's task
    // panel and the notification inbox make: a repeat ticked anywhere comes
    // back at its next due date. Read through the container, not `ref`: a
    // flush from dispose() outlives the widget.
    final outcome = await completeTodoTask(
      repo: _container.read(todoRepositoryProvider),
      sync: _container.read(remoteSyncServiceProvider),
      taskId: taskId,
    );
    if (outcome == null) return;
    _finishRollForward(
      taskId,
      listId: outcome.listId,
      stayedActive: outcome.rolledForward,
    );
  }

  /// Drops the optimistic completion so the refreshed row renders live again.
  ///
  /// [_reconcileCompletionOverrides] cannot do this: it only clears an override
  /// that matches what came back, and a roll-forward deliberately writes
  /// `completed: false` against an override that says true.
  void _finishRollForward(
    String taskId, {
    required String listId,
    required bool stayedActive,
  }) {
    if (mounted) {
      setState(() {
        _completionOverrides.remove(taskId);
        _lingeringActiveIds.remove(taskId);
        if (stayedActive) _taskOverrides.remove(taskId);
      });
    } else {
      _completionOverrides.remove(taskId);
      _lingeringActiveIds.remove(taskId);
      if (stayedActive) _taskOverrides.remove(taskId);
    }
    _container.invalidate(todoTasksProvider(listId));
    _container.invalidate(allTodoTasksProvider);
    _container.invalidate(todoListStatsProvider);
  }

  /// Holds a toggle's writes until the completion animation has settled.
  ///
  /// Everything this defers costs the UI isolate time it doesn't have while the
  /// row animates and the confetti burst paints over the top: the local write
  /// and the Firestore push both marshal the task off this isolate, and the
  /// provider refresh that follows re-reads every list and rebuilds the page
  /// around it. Nothing on screen is waiting for any of it — [_toggleTask]'s
  /// entry in [_completionOverrides] already shows the task on the correct side
  /// until the fresh data arrives and drops it.
  ///
  /// Toggles landing during the wait extend it and flush together. The queue is
  /// also drained on dispose and, through [PendingFlushRegistry], before the
  /// window closes, so no more than [_todoCompletionSaveDelay] of toggles is
  /// ever unwritten.
  void _schedulePersistTaskCompletion(TodoTask updated) {
    _pendingCompletionSaves[updated.id] = updated;
    _completionSaveTimer?.cancel();
    _completionSaveTimer = Timer(
      _todoCompletionSaveDelay,
      () => unawaited(_flushPendingCompletionSaves()),
    );
  }

  Future<void> _flushPendingCompletionSaves() async {
    _completionSaveTimer?.cancel();
    _completionSaveTimer = null;
    if (_pendingCompletionSaves.isEmpty) return;
    final pending = _pendingCompletionSaves.values.toList();
    _pendingCompletionSaves.clear();
    // Toggles made on rows read before a restore; see [RestoreFence].
    if (_restoreFence.isStale) return;

    final callStart = DevFlags.verboseSync ? DateTime.now() : null;
    final touchedLists = await _writeCompletionBatch(pending);
    if (callStart != null) {
      final elapsed = DateTime.now().difference(callStart).inMilliseconds;
      debugPrint(
        '[sync] todo completion batch (${pending.length} task(s)) took ${elapsed}ms',
      );
    }
    if (touchedLists.isEmpty) return;

    // One refresh for the whole batch. Refreshing per task would re-read every
    // list and rebuild the page once for each. Read through the kept-alive
    // container, not `ref`: a flush from dispose() outlives the widget.
    for (final listId in touchedLists) {
      _container.invalidate(todoTasksProvider(listId));
    }
    _container.invalidate(allTodoTasksProvider);
    _container.invalidate(todoListStatsProvider);
  }

  /// Writes a batch of queued toggles, returning the lists they touched.
  ///
  /// Resolves the whole batch to its final shape before writing anything, so
  /// every row is written exactly once no matter how many toggles are in it.
  /// That matters for uncompleting: each one snaps its task back to the top of
  /// its section and renumbers everything below, so handling them one at a time
  /// rewrites and re-pushes every row in the list once per uncompleted task.
  Future<Set<String>> _writeCompletionBatch(List<TodoTask> pending) async {
    // Read through the container, not `ref`: a flush from dispose() outlives
    // the widget.
    final repo = _container.read(todoRepositoryProvider);
    final remoteSync = _container.read(remoteSyncServiceProvider);

    // Anything else that wrote these tasks while the toggles were waiting (a
    // rename or a star from the context menu) is already on disk, and the
    // snapshots taken back at toggle time would undo it. Re-read and carry over
    // only the completion. A missing row means the task was hard-deleted in the
    // meantime — writing would resurrect it.
    final resolved = <TodoTask>[];
    final onDisk = <String, TodoTask>{};
    for (final task in pending) {
      final latest = await repo.getTask(task.id);
      if (latest == null) continue;
      onDisk[latest.id] = latest;
      resolved.add(_withCompletion(latest, task));
    }
    if (resolved.isEmpty) return const {};

    final touchedLists = <String>{};
    // Final state per row. Keyed by id so the placement passes below can revise
    // a row without queueing a second write for it.
    final writes = <String, TodoTask>{};

    // Completions are flag-only — they don't disturb the active ordering.
    final completedIds = <String>{};
    for (final task in resolved.where((task) => task.completed)) {
      writes[task.id] = task;
      completedIds.add(task.id);
      touchedLists.add(task.listId);
    }

    // Uncompletions have to be composed against one evolving picture of each
    // list rather than against disk, so a run of them lands as a single
    // renumbering instead of one per task.
    final activeByList = <String, Map<String, TodoTask>>{};
    for (final task in resolved.where((task) => !task.completed)) {
      var active = activeByList[task.listId];
      if (active == null) {
        final siblings = await repo.listTasks(task.listId);
        active = {
          for (final sibling in activeTopLevelTasks(siblings))
            // Tasks this same batch is completing are on their way out of the
            // active section; placing around them would renumber against a
            // picture that is about to be wrong.
            if (!completedIds.contains(sibling.id)) sibling.id: sibling,
        };
        activeByList[task.listId] = active;
      }
      final batch = applyTaskUncomplete(task, active.values.toList());
      logTodoSortDebug(
        _container.read(todoSortDebugLoggerProvider),
        'UNCOMPLETE_PERSISTED',
        task: task,
        details:
            'diskActiveIds=${active.values.map((t) => t.id).join(",")} '
            'batchIds=${batch.tasks.map((t) => t.id).join(",")}',
      );
      for (final row in batch.tasks) {
        final toSave = row.id == task.id ? row.copyWith(completed: false) : row;
        writes[toSave.id] = toSave;
        active[toSave.id] = toSave;
      }
      touchedLists.add(task.listId);
    }

    // Only the tasks the user actually toggled need an immediate, individual
    // push — that's what makes a checkbox tap show up promptly on another
    // device. Everything else in `writes` is a pure sort-order cascade (every
    // row an uncomplete shifted past to make room at the top of its section),
    // which doesn't need per-row urgency. Firing all of those as their own
    // concurrent immediate pushes was flooding the UI isolate with dozens of
    // Firestore round-trips right as the local save landed — long enough to
    // stall other Timer-driven work sharing the isolate, like the background
    // animation. Batch them into one round-trip instead.
    final directIds = resolved.map((task) => task.id).toSet();
    final cascadeRows = <TodoTask>[];

    // One batched transaction for the whole write set instead of N sequential
    // upserts: an uncomplete's renumbering routinely touches the whole active
    // list, and running that as N awaited round-trips (even with a yield
    // between each) was the dominant cost behind uncompleting feeling
    // slower than completing, which only ever writes a single row.
    final rowsToWrite = writes.values.toList();
    final batchStart = DevFlags.verboseSync ? DateTime.now() : null;
    await repo.upsertTasksBatch(rowsToWrite);
    if (batchStart != null) {
      final elapsed = DateTime.now().difference(batchStart).inMilliseconds;
      debugPrint(
        '[sync] local upsertTasksBatch (${rowsToWrite.length} task(s)) took ${elapsed}ms',
      );
    }

    for (final task in rowsToWrite) {
      if (directIds.contains(task.id)) {
        // Deliberately not awaited: holding the isolate for N sequential
        // Firestore round-trips (2N writes, since each push does an op-log
        // append then a document upsert) is long enough to drop frames on
        // its own. A failure lands on the outbox, which retries with the row
        // as it is on disk then — not this snapshot, which an in-memory retry
        // used to re-send over newer edits.
        remoteSync.pushTodoTaskInBackground(task);
      } else {
        cascadeRows.add(task);
      }
    }

    if (cascadeRows.isNotEmpty) {
      unawaited(remoteSync.pushTodoTasksBatch(cascadeRows));
    }

    for (final task in resolved) {
      await recordTodoCompletionChange(
        repo: repo,
        sync: remoteSync,
        before: onDisk[task.id]!,
        after: task,
      );
    }

    return touchedLists;
  }

  /// Lists with a normalize pass currently in flight.
  ///
  /// This runs from build() and applies no optimistic state, so for the whole
  /// window between deciding to normalize and the data landing, `tasks` still
  /// describes the un-normalized order. Rebuilds in that window are routine
  /// (both ref.listen callbacks call _refreshOrDeferWhileScrolling, and
  /// skipLoadingOnReload keeps serving the stale value across the
  /// invalidation), and every one of them would re-detect the same condition
  /// and re-issue the whole write set plus another Firestore round-trip.
  final _normalizingLists = <String>{};

  void _maybeNormalizeListSort(List<TodoTask> tasks, String listId) {
    if (_showAllTasks || _normalizingLists.contains(listId)) return;
    final active = activeTopLevelTasks(
      _tasksWithOverrides(tasks, viewingListId: listId),
    );
    final batch = applyNormalizeUnstarredIfNeeded(active);
    if (batch == null) return;
    _normalizingLists.add(listId);
    unawaited(
      _persistSortBatch(
        batch,
        listId,
      ).whenComplete(() => _normalizingLists.remove(listId)),
    );
  }

  List<TodoTask> _tasksWithOverrides(
    List<TodoTask> tasks, {
    String? viewingListId,
    bool showAllTasks = false,
  }) {
    if (_completionOverrides.isEmpty && _taskOverrides.isEmpty) {
      return tasks;
    }

    final byId = <String, TodoTask>{for (final task in tasks) task.id: task};

    for (final entry in _taskOverrides.entries) {
      if (byId.containsKey(entry.key)) {
        byId[entry.key] = entry.value;
      }
    }

    if (!showAllTasks && viewingListId != null) {
      byId.removeWhere((_, task) => task.listId != viewingListId);

      for (final override in _taskOverrides.values) {
        if (byId.containsKey(override.id)) continue;
        if (override.isSubtask) continue;
        if (override.listId == viewingListId) {
          byId[override.id] = override;
        }
      }
    } else if (showAllTasks) {
      for (final override in _taskOverrides.values) {
        if (byId.containsKey(override.id)) continue;
        if (override.isSubtask) continue;
        byId[override.id] = override;
      }
    }

    return [
      for (final task in byId.values)
        switch (_completionOverrides[task.id]) {
          null => task,
          final toggled => _withCompletion(task, toggled),
        },
    ];
  }

  void _reconcileTaskOverrides(List<TodoTask> tasks) {
    final order = _optimisticActiveTaskOrder;
    if (_taskOverrides.isEmpty && order == null) return;
    final resolvedIds = <String>{
      for (final task in tasks)
        if (_taskOverrides.containsKey(task.id) &&
            _taskOverrideMatches(task, _taskOverrides[task.id]!))
          task.id,
    };
    // The forced order has done its job once every row it moved is back from
    // disk: the rows then sort to it by themselves. Kept any longer, it draws
    // over reorders that later arrive from another device (BUG-249).
    final orderLanded =
        order != null &&
        order.every(
          (id) => !_taskOverrides.containsKey(id) || resolvedIds.contains(id),
        );
    if (resolvedIds.isEmpty && !orderLanded) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() {
        for (final id in resolvedIds) {
          _taskOverrides.remove(id);
        }
        if (orderLanded && identical(_optimisticActiveTaskOrder, order)) {
          _optimisticActiveTaskOrder = null;
        }
      });
    });
  }

  void _reconcileCompletionOverrides(List<TodoTask> tasks) {
    if (_completionOverrides.isEmpty) return;
    final resolvedIds = <String>[
      for (final task in tasks)
        if (_completionOverrides[task.id]?.completed == task.completed) task.id,
    ];
    if (resolvedIds.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() {
        for (final id in resolvedIds) {
          _completionOverrides.remove(id);
        }
      });
    });
  }

  bool _taskOverrideMatches(TodoTask persisted, TodoTask override) {
    return persisted.title == override.title &&
        persisted.notes == override.notes &&
        persisted.dueDate == override.dueDate &&
        persisted.dueDateSetAt == override.dueDateSetAt &&
        persisted.completed == override.completed &&
        persisted.starred == override.starred &&
        persisted.sortOrder == override.sortOrder &&
        persisted.listId == override.listId;
  }

  Future<void> _persistSortBatch(TodoSortBatch batch, String listId) async {
    if (batch.tasks.isEmpty) return;
    final repo = ref.read(todoRepositoryProvider);
    final remoteSync = ref.read(remoteSyncServiceProvider);
    for (final task in batch.tasks) {
      await repo.upsertTask(task);
      // Hand the isolate back between rows, same reasoning as
      // _writeCompletionBatch: a reorder or normalize pass routinely touches
      // the whole list.
      await Future<void>.delayed(Duration.zero);
    }
    // One batched push for the whole reorder/normalize pass instead of one
    // immediate Firestore round-trip per row — see _writeCompletionBatch's
    // cascadeRows comment for why firing N concurrent pushes here stalls
    // other Timer-driven work sharing the UI isolate.
    unawaited(remoteSync.pushTodoTasksBatch(batch.tasks));
    if (!mounted) return;
    // A sort batch only changes sortOrder within one list — do a minimal,
    // targeted invalidation. Do NOT invalidate todoListsProvider or
    // allTodoTasksProvider; those trigger broad provider reloads that cause
    // unrelated task rows to flicker their subtext.
    ref.invalidate(todoTasksProvider(listId));
    ref.invalidate(todoListStatsProvider);
    // Subtask cache is unaffected by a reorder — keep it so FutureBuilders
    // don't restart and flash the subtask count badge.
  }

  void _applySortBatchOptimistic(
    TodoSortBatch batch,
    List<TodoTask> activeTasks,
  ) {
    final byId = {for (final task in activeTasks) task.id: task};
    for (final task in batch.tasks) {
      byId[task.id] = task;
      _taskOverrides[task.id] = task;
    }
    _optimisticActiveTaskOrder = sortTodoTasks(
      byId.values,
    ).map((task) => task.id).toList();
  }

  Future<void> _applyPersistedSortBatchToUi(
    TodoSortBatch batch, {
    required String reason,
    TodoTask? focusTask,
  }) async {
    if (batch.tasks.isEmpty) return;
    final listId = batch.tasks.first.listId;
    final repo = ref.read(todoRepositoryProvider);
    final siblings = await repo.listTasks(listId);
    final active = activeTopLevelTasks(siblings);
    if (!mounted) return;

    final naturalOrder = sortTodoTasks(active).map((task) => task.id).toList();
    final staleOrder = _optimisticActiveTaskOrder;
    final hadStaleForcedOrder =
        staleOrder != null &&
        staleOrder.length == active.length &&
        staleOrder.every(naturalOrder.contains) &&
        !_orderIdsMatchSortOrder(staleOrder, active);

    setState(() {
      _optimisticActiveTaskOrder = null;
      _applySortBatchOptimistic(batch, active);
      if (focusTask != null) {
        final updated = batch.tasks.cast<TodoTask?>().firstWhere(
          (task) => task!.id == focusTask.id,
          orElse: () => null,
        );
        if (updated != null) {
          _editPanelTask = updated.copyWith(
            title: focusTask.title,
            notes: focusTask.notes,
          );
        }
      }
    });

    if (hadStaleForcedOrder) {
      logTodoSortDebug(
        ref.read(todoSortDebugLoggerProvider),
        'UI_ORDER_MISMATCH',
        task: focusTask,
        details:
            '$reason: cleared stale forced order '
            '(was ${staleOrder.join(", ")}, '
            'natural ${naturalOrder.join(", ")})',
      );
    }
    logTodoSortDebug(
      ref.read(todoSortDebugLoggerProvider),
      'UI_SORT_APPLIED',
      task: focusTask,
      details: '$reason listId=$listId',
    );
  }

  bool _orderIdsMatchSortOrder(List<String> order, List<TodoTask> tasks) {
    final natural = sortTodoTasks(tasks).map((task) => task.id).toList();
    if (order.length != natural.length) return false;
    for (var i = 0; i < order.length; i++) {
      if (order[i] != natural[i]) return false;
    }
    return true;
  }

  Future<void> _toggleStar(TodoTask task) async {
    final activeTasks = _activeInList(_lastActiveAll, task.listId);
    final batch = applyStarToggle(task, activeTasks);
    setState(() {
      _applySortBatchOptimistic(batch, activeTasks);
    });
    final updated = batch.tasks.firstWhere(
      (t) => t.id == task.id,
      orElse: () => task,
    );
    await _persistSortBatch(batch, task.listId);
    logTodoSortDebug(
      ref.read(todoSortDebugLoggerProvider),
      'STAR_TOGGLE',
      task: updated,
      details:
          'starred: ${task.starred} → ${updated.starred}, '
          'sortOrder: ${task.sortOrder} → ${updated.sortOrder}',
    );
  }

  /// Sends a task to the bottom of its own category (starred/unstarred
  /// crossed with dated/undated) from the right-click menu.
  Future<void> _moveTaskToBottom(TodoTask task) async {
    final activeTasks = _activeInList(_lastActiveAll, task.listId);
    final batch = applyMoveToBottomOfCategory(task, activeTasks);
    setState(() {
      _applySortBatchOptimistic(batch, activeTasks);
    });
    final updated = batch.tasks.firstWhere(
      (t) => t.id == task.id,
      orElse: () => task,
    );
    await _persistSortBatch(batch, task.listId);
    logTodoSortDebug(
      ref.read(todoSortDebugLoggerProvider),
      'MOVE_TO_BOTTOM',
      task: updated,
      details:
          'right-click move to bottom of category, '
          'sortOrder: ${task.sortOrder} → ${updated.sortOrder}',
    );
  }

  /// Stamps [task] with the repeat anchor a manual reschedule implies. The edit
  /// panel applies the same policy in `_save`; the row's context menu used to
  /// reach [applyDueDateChange] without it, so the two disagreed about the same
  /// user action. See [rescheduledRecurrenceAnchor].
  static TodoTask _withRescheduledAnchor(TodoTask task, DateTime? newDue) {
    final anchor = rescheduledRecurrenceAnchor(
      rule: task.recurrence,
      newDue: newDue,
    );
    return task.copyWith(
      recurrenceAnchor: anchor,
      clearRecurrenceAnchor: anchor == null,
    );
  }

  /// Sets (or replaces) a task's due date from the right-click menu. [pick]
  /// is a local wall-clock time; a date-only selection arrives as local
  /// midnight with no time, matching the edit panel's picker contract.
  Future<void> _setTaskDueDate(TodoTask task, DateTimePick pick) async {
    final activeInList = _activeInList(_lastActiveAll, task.listId);
    final due = pick.dateTime.toUtc();
    if (task.dueDate == due && task.dueHasTime == pick.hasTime) return;
    // Picking a date here is a manual reschedule, exactly as it is in the edit
    // panel, so it re-anchors the repeat the same way. Without this, an "every
    // month on the 3rd" task rescheduled to the 20th from this menu would roll
    // forward to the 3rd of next month rather than the 20th.
    final batch = applyDueDateChange(
      _withRescheduledAnchor(task, due),
      activeInList,
      dueDate: due,
      clearDueDate: false,
      dueHasTime: pick.hasTime,
    );
    setState(() {
      _applySortBatchOptimistic(batch, activeInList);
      if (_editPanelTask?.id == task.id) {
        _editPanelTask = batch.tasks.cast<TodoTask?>().firstWhere(
          (t) => t!.id == task.id,
          orElse: () => _editPanelTask,
        );
      }
    });
    await _persistSortBatch(batch, task.listId);
    final updated = batch.tasks.firstWhere(
      (t) => t.id == task.id,
      orElse: () => task,
    );
    logTodoSortDebug(
      ref.read(todoSortDebugLoggerProvider),
      'DUE_DATE_CHANGED',
      task: updated,
      details: 'right-click set due ${due.toIso8601String()}',
    );
  }

  /// Clears a task's due date from the right-click menu, re-slotting it into the
  /// undated ordering (mirrors the edit panel's "Reset due date").
  Future<void> _clearTaskDueDate(TodoTask task) async {
    final activeInList = _activeInList(_lastActiveAll, task.listId);
    if (task.dueDate == null) return;
    final batch = applyDueDateChange(
      _withRescheduledAnchor(task, null),
      activeInList,
      dueDate: null,
      clearDueDate: true,
    );
    setState(() {
      _applySortBatchOptimistic(batch, activeInList);
      if (_editPanelTask?.id == task.id) {
        _editPanelTask = batch.tasks.cast<TodoTask?>().firstWhere(
          (t) => t!.id == task.id,
          orElse: () => _editPanelTask,
        );
      }
    });
    await _persistSortBatch(batch, task.listId);
    final updated = batch.tasks.firstWhere(
      (t) => t.id == task.id,
      orElse: () => task,
    );
    logTodoSortDebug(
      ref.read(todoSortDebugLoggerProvider),
      'DUE_DATE_CLEARED',
      task: updated,
      details: 'right-click cleared due date',
    );
  }

  /// Moves a task to another list from the right-click menu, placing it into the
  /// destination list's star/due ordering. The current view is left as-is; the
  /// task simply leaves the source list.
  Future<void> _moveTaskToList(TodoTask task, String destListId) async {
    if (destListId == task.listId) return;
    final repo = ref.read(todoRepositoryProvider);
    final remoteSync = ref.read(remoteSyncServiceProvider);
    final sourceListId = task.listId;
    final destSiblings = await repo.listTasks(destListId);
    final destActive = activeTopLevelTasks(destSiblings);
    if (!mounted) return;

    final moved = task.copyWith(listId: destListId);
    final batch = applyTaskListMove(moved, destActive);
    final placed = batch.tasks.firstWhere(
      (t) => t.id == task.id,
      orElse: () => moved,
    );

    setState(() {
      _optimisticActiveTaskOrder = null;
      _applySortBatchOptimistic(batch, [...destActive, moved]);
      _taskOverrides[task.id] = placed;
      if (_editPanelTask?.id == task.id) {
        _editPanelTask = placed;
      }
    });

    await saveTaskListMove(
      repo,
      remoteSync,
      task: placed,
      writes: [
        for (final t in batch.tasks)
          if (t.id != task.id) t,
        placed,
      ],
    );
    if (!mounted) return;
    ref.invalidate(todoTasksProvider(sourceListId));
    ref.invalidate(todoTasksProvider(destListId));
    ref.invalidate(allTodoTasksProvider);
    ref.invalidate(todoListStatsProvider);
    logTodoSortDebug(
      ref.read(todoSortDebugLoggerProvider),
      'LIST_MOVE',
      task: placed,
      details: 'right-click move from $sourceListId to $destListId',
    );
  }

  /// Soft-deletes a task from the right-click menu after a confirmation dialog,
  /// matching the delete flow used by the edit panel and journal entries.
  Future<void> _deleteTaskFromRow(TodoTask task) async {
    // Captured while this widget is certainly mounted: the toast that offers
    // the undo outlives the row it deleted, and a `WidgetRef` would not.
    final container = ProviderScope.containerOf(context, listen: false);
    final overlay = Overlay.of(context, rootOverlay: true);

    final confirmed = await showConfirmDialog(
      context,
      title: 'Delete task?',
      message: '"${task.title}" will be moved to trash.',
    );
    if (!confirmed || !mounted) return;
    late final TodoTaskDeletion deletion;
    await softDeleteWithUndo(
      overlay: overlay,
      message: deletedMessage(task.title, fallback: 'task'),
      // The row leaves the list *after* the write, not before it. Dropping it
      // optimistically first meant a failed delete took the row off screen
      // while it was still alive on disk, with nothing said about it.
      delete: () async {
        deletion = await softDeleteTaskWithSubtasks(container, task);
        if (!mounted) return;
        setState(() {
          _optimisticActiveTaskOrder?.remove(task.id);
          _taskOverrides.remove(task.id);
          _completionOverrides.remove(task.id);
          if (_editPanelTask?.id == task.id) {
            _closeEditPanel();
          }
        });
        _invalidateTodoListData(listId: task.listId);
      },
      restore: () async {
        // [restoreTaskWithSubtasks] invalidates the task providers itself, so
        // what is left here is this page's own caches — and re-opening the
        // panel, which is the point of the undo.
        await restoreTaskWithSubtasks(container, deletion);
        if (!mounted) return;
        // The optimistic order is rebuilt from the live task list, so nothing
        // has to be put back into it by hand — but it does have to be asked
        // for again, which is what the invalidate does.
        _invalidateTodoListData(listId: task.listId);
        // Opened on the pre-delete snapshot rather than a re-read row:
        // [_panelTaskFor] resolves the panel against the live list every
        // build, so this only has to name the task, not carry it.
        _openEditPanel(task);
      },
    );
  }

  Future<({int completed, int total})> _subtaskStats(String taskId) {
    return _subtaskStatsCache.putIfAbsent(taskId, () async {
      final subtasks = await ref
          .read(todoRepositoryProvider)
          .listSubtasks(taskId);
      final result = (
        completed: subtasks.where((s) => s.completed).length,
        total: subtasks.length,
      );
      // Store the result so it can be used as FutureBuilder.initialData,
      // preventing a blank frame when _TaskRow is remounted after a reorder.
      _subtaskResultsCache[taskId] = result;
      return result;
    });
  }

  ({int completed, int total})? _subtaskStatsData(String taskId) =>
      _subtaskResultsCache[taskId];

  /// Kicks off (or reuses, via `_subtaskStats`'s own `putIfAbsent`) every
  /// task's subtask-stats future up front, rather than waiting for `_rowFor`
  /// to request it while building that task's row. See the call site for
  /// why this matters specifically for the active section.
  void _warmSubtaskStatsCache(List<TodoTask> tasks) {
    for (final task in tasks) {
      _subtaskStats(task.id);
    }
  }

  void _invalidateTodoListData({
    String? listId,
    bool preserveSubtaskCache = false,
  }) {
    ref.invalidate(todoTasksProvider);
    if (listId != null) {
      ref.invalidate(todoTasksProvider(listId));
    }
    ref.invalidate(allTodoTasksProvider);
    ref.invalidate(todoListsProvider);
    ref.invalidate(todoListStatsProvider);
    // Subtask counts may have changed.
    if (!preserveSubtaskCache) _clearSubtaskCaches();
  }

  /// Clears the cached subtask futures so the next build fetches fresh data.
  void _clearSubtaskCaches() {
    _subtaskStatsCache.clear();
    _subtaskResultsCache.clear();
    _subtaskCacheEpoch++;
    // The search bar's own subtask titles are keyed off the same epoch and
    // reloaded on the next build that needs them (see [_ensureSubtaskTitles]).
    if (_listSearchBarOpen) unawaited(_ensureSubtaskTitles());
  }

  int? _listColorFor(String listId, List<TodoListModel> lists) {
    for (final list in lists) {
      if (list.id == listId) return list.colorValue;
    }
    return null;
  }

  String? _listNameFor(String listId, List<TodoListModel> lists) {
    for (final list in lists) {
      if (list.id == listId) return list.name;
    }
    return null;
  }

  /// Canonical rendering key for [lists], used in every row's [_RowSignature].
  ///
  /// `lists` is a fresh List instance (new identity, same content) any time
  /// todoListsProvider re-fetches — including on every remote sync landing,
  /// which invalidates it unconditionally even when only tasks changed (see
  /// liveSyncProvider.onChanged). Comparing it by reference in the signature
  /// would bust every row's cache on every sync round-trip; reducing it to the
  /// fields that actually affect rendering (name/color, not the List object)
  /// means the cache only busts when a list actually changed.
  ///
  /// Memoized on the List's identity so this is built once per build rather
  /// than once per row, and — more importantly — so consecutive builds share
  /// one String instance, which lets the signature's `==` settle on identity
  /// instead of comparing the characters for every mounted row.
  String _listsKeyFor(List<TodoListModel> lists) {
    if (identical(lists, _listsKeySource)) return _listsKey!;
    final key = lists
        .map((l) => '${l.id}:${l.name}:${l.colorValue}')
        .join(String.fromCharCode(0));
    _listsKeySource = lists;
    // Reuse the previous instance when the content is unchanged, so a
    // re-fetch that didn't actually alter any list can't bust the row cache.
    _listsKey = key == _listsKey ? _listsKey : key;
    return _listsKey!;
  }

  List<TodoListModel>? _listsKeySource;
  String? _listsKey;

  List<TodoTask> _activeInList(List<TodoTask> active, String listId) {
    return active.where((task) => task.listId == listId).toList();
  }

  /// The active section's total rendered height, measured against the
  /// completed section's marker widget (`_completedSectionKey`) via
  /// `RenderAbstractViewport.getOffsetToReveal` — i.e. the scroll offset at
  /// which the completed section's top edge would align with the viewport's
  /// leading edge, which is exactly the active section's height since
  /// nothing else precedes the completed section. Null if the marker isn't
  /// currently laid out (completed section hidden, or not yet attached).
  double? _activeSectionHeight() {
    if (!_taskScrollController.hasClients) return null;
    final box =
        _completedSectionKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached) return null;
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport == null) return null;
    return viewport.getOffsetToReveal(box, 0.0).offset;
  }

  /// Where the completed section starts in the scrollable, read off its
  /// sliver's layout rather than through [_activeSectionHeight]: this runs
  /// inside the viewport's own layout (see [_StableViewScrollController]),
  /// where reaching into the rows' sizes is off limits.
  double? _completedSectionScrollOffset() {
    // Element.renderObject rather than findRenderObject, which asserts on the
    // inactive element a section being hidden leaves behind until the frame
    // ends (BUG-454); that one's render object is detached, so it reads null.
    RenderObject? node =
        (_completedSectionKey.currentContext as Element?)?.renderObject;
    while (node != null && node is! RenderSliver) {
      node = node.parent;
    }
    if (node is! RenderSliver || !node.attached) return null;
    return node.constraints.precedingScrollExtent;
  }

  /// Whether the viewport's top edge is already scrolled past the entire
  /// active section (i.e. the user is looking at the completed section).
  bool _viewportPastActiveSection() {
    final sectionStart = _activeSectionHeight();
    if (sectionStart == null) return false;
    return _taskScrollController.position.pixels >= sectionStart;
  }

  /// Whether uncompleting [task] right now would grow content above the
  /// user's current viewport — i.e. whether `_StableViewScrollController`'s
  /// offset-correction should be armed to keep the visible content steady.
  ///
  /// The entering row always lands somewhere in the active section (see
  /// `applyTaskUncomplete`), which is always rendered above the completed
  /// section as a whole — so if the viewport is already scrolled past the
  /// active section entirely (`_viewportPastActiveSection`), the growth is
  /// unconditionally above it, no matter where in the active section it
  /// lands. Otherwise — viewport still within the active section itself —
  /// whether it needs correcting depends on whether the insertion index sits
  /// above or below wherever the user is currently scrolled. Row heights
  /// vary (notes, due dates, subtasks), so the insertion index's position is
  /// approximated as a uniform fraction of the measured active-section
  /// height rather than computed exactly; that's still far closer than
  /// treating every mid-list landing as never needing correction, which
  /// under-armed exactly this case: an unstarred, undated task landing well
  /// inside the active section (behind other starred/dated tasks) while the
  /// user was scrolled deep enough into it that the insertion point was
  /// still above their viewport.
  bool _uncompleteGrowsAboveViewport(TodoTask task) {
    // A tick un-done before it was committed — a second click on a row still
    // playing its check — leaves the row in the active section, where it
    // collapses and regrows in place. Nothing enters from the completed
    // section, so correcting for that regrowth only pushes the view down.
    if (!task.completed) return false;

    // Starred tasks always land in the starred section — the topmost segment
    // of the active list, always above the completed section.
    if (task.starred) return true;

    final activeInList = _activeInList(_lastActiveAll, task.listId);
    final placement = applyTaskUncomplete(
      task.copyWith(completed: false),
      activeInList,
    );
    final placedTask = placement.tasks.firstWhere(
      (t) => t.id == task.id,
      orElse: () => task.copyWith(completed: false),
    );
    final placementById = {for (final t in placement.tasks) t.id: t};
    final projected = [
      for (final t in _lastActiveAll) placementById[t.id] ?? t,
    ];
    final resorted = sortTodoTasks([...projected, placedTask]);
    final insertIndex = resorted.indexWhere((t) => t.id == task.id);
    if (insertIndex <= 0) return true;

    if (_viewportPastActiveSection()) return true;

    final sectionHeight = _activeSectionHeight();
    if (sectionHeight == null || resorted.isEmpty) return false;
    final avgRowHeight = sectionHeight / resorted.length;
    final estimatedOffset = insertIndex * avgRowHeight;
    final pixels = _taskScrollController.hasClients
        ? _taskScrollController.position.pixels
        : 0.0;
    final growsAboveViewport = estimatedOffset < pixels;
    if (DevFlags.verboseSync) {
      debugPrint(
        '[scroll] uncompleteGrowsAboveViewport task=${_shortId(task.id)} '
        'insertIndex=$insertIndex total=${resorted.length} '
        'avgRowHeight=$avgRowHeight estimatedOffset=$estimatedOffset '
        'pixels=$pixels result=$growsAboveViewport',
      );
    }
    return growsAboveViewport;
  }

  /// Returns a `_TaskRow` for [task], reusing the previous frame's widget
  /// instance when nothing that affects its rendering has changed. See
  /// `_rowWidgetCache` for why that matters.
  _TaskRow _rowFor(
    TodoTask task, {
    required bool isSelected,
    required int? listColor,
    required List<TodoListModel> lists,
    bool forceCollapsed = false,
  }) {
    final animateIn = task.id == _enteringTaskId;
    final listsKey = _listsKeyFor(lists);
    final subtaskStatsData = _subtaskStatsData(task.id);
    final hasImages = _tasksWithImages.contains(task.id);
    // Read off page state rather than passed in, so the eight call sites that
    // build rows don't each have to know about search.
    final searchKeywords = _listSearchActive
        ? _listSearchTokens
        : const <String>[];
    final isActiveMatch = task.id == _activeListSearchMatchId;
    // Which list a match belongs to is invisible in the all-tasks view once
    // most of its rows are filtered away, so a filtered row names it.
    final listBadgeName = _listSearchActive && _showAllTasks
        ? _listNameFor(task.listId, lists)
        : null;
    final signature = (
      listId: task.listId,
      title: task.title,
      notes: task.notes,
      dueDate: task.dueDate,
      dueHasTime: task.dueHasTime,
      completed: task.completed,
      starred: task.starred,
      isSelected: isSelected,
      listColor: listColor,
      animateIn: animateIn,
      forceCollapsed: forceCollapsed,
      canMoveToBottom: !_showAllTasks,
      listsKey: listsKey,
      subtaskEpoch: _subtaskCacheEpoch,
      // Without this, a row built before its subtask query resolves keeps
      // returning that same cached widget instance forever afterward — none
      // of the other fields above ever change just because the async data
      // arrived — freezing `subtaskStatsData` at null even after
      // `_subtaskResultsCache` has the real answer. Then any time that row's
      // Element gets torn down and recreated (e.g. an index shift elsewhere
      // in the list), FutureBuilder mounts fresh with that frozen (null)
      // initialData and has to wait a real frame for its already-resolved
      // Future to notify it via a microtask — that wait is the blank frame.
      // Including the resolved data here means a resolution invalidates the
      // cached widget, so the next build recaptures it.
      subtaskStatsData: subtaskStatsData,
      hasImages: hasImages,
      // Tokens can't contain whitespace (they were split on it), so joining
      // on a space is a faithful key for them.
      searchKeywordsKey: searchKeywords.join(' '),
      isActiveMatch: isActiveMatch,
      listBadgeName: listBadgeName,
      today: ref.read(todayProvider(0)),
    );
    if (!DevFlags.disableCache) {
      final cached = _rowWidgetCache[task.id];
      if (cached != null && _rowSignatureCache[task.id] == signature) {
        return cached;
      }
    }
    final row = _TaskRow(
      key: ValueKey(task.id),
      task: task,
      animateIn: animateIn,
      forceCollapsed: forceCollapsed,
      isSelected: isSelected,
      hoveredTaskId: _hoveredTaskId,
      listColor: listColor,
      lists: lists,
      subtaskStats: _subtaskStats(task.id),
      subtaskStatsData: subtaskStatsData,
      hasImages: hasImages,
      searchKeywords: searchKeywords,
      isActiveMatch: isActiveMatch,
      listBadgeName: listBadgeName,
      onToggle: (v) => _toggleTask(task, v),
      onHoverChanged: (h) => _setRowHovered(task.id, h),
      onStar: () => _toggleStar(task),
      // "Send to bottom" writes the task's per-list `sortOrder`, which the
      // "All tasks" view ignores entirely — offering it there would look like
      // it silently did nothing. See [resolveGlobalTaskOrder].
      onMoveToBottom: _showAllTasks ? null : () => _moveTaskToBottom(task),
      onSetDueDate: (due) => _setTaskDueDate(task, due),
      onClearDueDate: () => _clearTaskDueDate(task),
      onMoveToList: (destId) => _moveTaskToList(task, destId),
      onDelete: () => _deleteTaskFromRow(task),
      onEdit: () => _openEditPanelFromRow(task),
      onMenuOpener: _setRowMenuOpener,
      onArmScrollStability: () {
        if (!_uncompleteGrowsAboveViewport(task)) return;
        _taskScrollController.armStableView(
          _TaskRowState._exitDuration * 2 + const Duration(milliseconds: 50),
        );
      },
    );
    if (!DevFlags.disableCache) {
      _rowWidgetCache[task.id] = row;
      _rowSignatureCache[task.id] = signature;
    }
    return row;
  }

  /// A row plus, when it is the match Enter is sitting on, the anchor
  /// [_scrollToActiveMatch] scrolls to.
  ///
  /// The anchor is wrapped in a [KeyedSubtree] carrying the row's own
  /// [ValueKey] so the sliver delegate still sees the key its
  /// `findChildIndexCallback` expects — the extra layer is invisible to it.
  Widget _searchAnchoredRow(
    TodoTask task, {
    required bool isSelected,
    required int? listColor,
    required List<TodoListModel> lists,
  }) {
    final row = _rowFor(
      task,
      isSelected: isSelected,
      listColor: listColor,
      lists: lists,
    );
    if (task.id != _activeListSearchMatchId) return row;
    return KeyedSubtree(
      key: ValueKey(task.id),
      child: KeyedSubtree(key: _activeMatchKey, child: row),
    );
  }

  /// The "Add task" field and its button, cached on the one thing they
  /// actually depend on.
  ///
  /// Same reasoning as `_rowFor`'s widget cache, for the other end of the
  /// page: a `LabeledTextField` expands to a TextField/EditableText subtree of
  /// well over a hundred widgets — on its own the single most expensive thing
  /// in this build — and none of it has anything to say about the task list.
  /// Returning the identical instance lets the framework skip the whole
  /// subtree (`Element.updateChild` reuses a child outright when the new
  /// widget is `identical` to the old one), so a rebuild triggered by task
  /// data stops paying for the composer.
  Widget _composerBar(Color accent, String hintText) {
    final cached = _composerBarCache;
    if (cached != null &&
        _composerBarColor == accent &&
        _composerBarHint == hintText) {
      return cached;
    }
    // Keyed so the field keeps its focus when the page moves it, as when the
    // lists arrive while it is being typed into (BUG-221).
    final bar = Row(
      key: _composerBarKey,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: LabeledTextField(
            label: '',
            showLabel: false,
            hintText: hintText,
            controller: _taskController,
            focusNode: _taskFocusNode,
            accentColor: accent,
            softWrap: true,
            onSubmitted: (_) => _addTask(),
            // Keep the keyboard on Enter: tasks are entered back to back, and
            // letting go until the write lands dropped whatever was typed
            // meanwhile.
            onEditingComplete: () {},
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          height: 48,
          child: GlassButton(
            onPressed: _addTask,
            label: 'Add',
            height: 48,
            color: accent,
          ),
        ),
      ],
    );
    _composerBarCache = bar;
    _composerBarColor = accent;
    _composerBarHint = hintText;
    return bar;
  }

  /// The search bar, cached on the three things it actually shows.
  ///
  /// Same reasoning as [_composerBar]: it wraps a [TextField], so it is over a
  /// hundred widgets that have nothing to say about which match Enter is
  /// sitting on — and stepping through matches rebuilds this page on every
  /// key repeat while the bar's own inputs sit still.
  Widget _listSearchBar({
    required Color accent,
    required int matchCount,
    required bool showMatchCount,
  }) {
    final cached = _listSearchBarCache;
    if (cached != null &&
        _listSearchBarColor == accent &&
        _listSearchBarMatchCount == matchCount &&
        _listSearchBarShowMatchCount == showMatchCount) {
      return cached;
    }
    final bar = TodoListSearchBar(
      controller: _listSearchController,
      focusNode: _listSearchFocusNode,
      accentColor: accent,
      matchCount: matchCount,
      showMatchCount: showMatchCount,
      onChanged: _onListSearchChanged,
      onSubmitted: () => _stepListSearchMatch(1),
      onClose: _closeListSearch,
    );
    _listSearchBarCache = bar;
    _listSearchBarColor = accent;
    _listSearchBarMatchCount = matchCount;
    _listSearchBarShowMatchCount = showMatchCount;
    return bar;
  }

  Widget? _listSearchBarCache;
  Color? _listSearchBarColor;
  int? _listSearchBarMatchCount;
  bool? _listSearchBarShowMatchCount;

  /// The edit panel, cached on the task it is showing.
  ///
  /// Same reasoning as [_composerBar], and it matters most while the list
  /// search is open: the panel is the single most expensive subtree on this
  /// page, and every step of an Enter walk rebuilds the page while the panel's
  /// own contents sit still. Returning the identical instance lets
  /// `Element.updateChild` skip it outright.
  ///
  /// Because the returned widget can outlive the build that made it, its
  /// callbacks close over nothing build-local but [panelTask] and [lists],
  /// which are what the cache is keyed on — the same rule the row cache
  /// follows (see [_lastActiveAll]).
  Widget _editPanel(TodoTask panelTask, List<TodoListModel> lists) {
    final cached = _editPanelCache;
    if (cached != null &&
        identical(_editPanelCacheTask, panelTask) &&
        identical(_editPanelCacheLists, lists)) {
      return cached;
    }
    final panel = TodoEditPanel(
      // Deliberately unkeyed: pointing the existing panel at another task
      // (didUpdateWidget's hand-off) is far cheaper than building a new one,
      // and Enter in the search bar does it at the keyboard's repeat rate.
      task: panelTask,
      listColor: _listColorFor(panelTask.listId, lists),
      lists: lists,
      onClose: _closeEditPanel,
      onChanged: () {
        _invalidateTodoListData();
      },
      onToggleCompleted: (completed) =>
          unawaited(_toggleTask(panelTask, completed)),
      onSortBatchApplied: (batch) {
        unawaited(
          _applyPersistedSortBatchToUi(
            batch,
            reason: 'persisted_sort_batch',
            focusTask: panelTask,
          ),
        );
      },
      onTaskOptimistic: (task) {
        final dueDateChanged =
            task.dueDate != panelTask.dueDate ||
            task.dueHasTime != panelTask.dueHasTime ||
            task.dueDateSetAt != panelTask.dueDateSetAt;
        final movedList = task.listId != panelTask.listId;

        if (movedList && !task.isSubtask) {
          unawaited(_applyListMoveOptimistic(task: task, panelTask: panelTask));
          return;
        }

        if (dueDateChanged && !task.isSubtask) {
          // Scoped to the task's own list, the way every other mutation on
          // this page does it. In the all-tasks view [_lastActiveAll] is
          // every list's tasks merged — and sortOrder is per-list (see
          // resolveGlobalTaskOrder, which ignores the field for exactly this
          // reason). Reindexing across the merged set stamps other lists'
          // rows with numbering they can never reconcile against disk.
          final listActive = _activeInList(_lastActiveAll, panelTask.listId);
          final batch = applyDueDateChange(
            panelTask,
            listActive,
            dueDate: task.dueDate,
            clearDueDate: task.dueDate == null && panelTask.dueDate != null,
            dueHasTime: task.dueHasTime,
          );
          final sortedTask = batch.tasks.firstWhere(
            (updated) => updated.id == task.id,
            orElse: () => task,
          );
          final merged = sortedTask.copyWith(
            title: task.title,
            notes: task.notes,
            listId: task.listId,
          );
          setState(() {
            _applySortBatchOptimistic(batch, listActive);
            _taskOverrides[task.id] = merged;
            _editPanelTask = merged;
          });
          return;
        }

        _taskOverrides[task.id] = task;
        final affectsSort =
            task.starred != panelTask.starred ||
            task.sortOrder != panelTask.sortOrder ||
            movedList;
        if (affectsSort || movedList) {
          setState(() {
            _editPanelTask = task;
            if (movedList) {
              _selectedListId = task.listId;
              _selectedTaskId = task.id;
            }
          });
          if (movedList) {
            _markListViewed(task.listId);
          }
        }
      },
    );
    _editPanelCache = panel;
    _editPanelCacheTask = panelTask;
    _editPanelCacheLists = lists;
    return panel;
  }

  Widget? _editPanelCache;
  TodoTask? _editPanelCacheTask;
  List<TodoListModel>? _editPanelCacheLists;

  Widget? _composerBarCache;
  final _composerBarKey = GlobalKey();
  Color? _composerBarColor;
  String? _composerBarHint;

  ({int active, int completed}) _statsForList(
    String listId,
    Map<String, ({int active, int completed})>? stats, {
    required int activeCount,
    required int completedCount,
  }) {
    if (!_showAllTasks && listId == _selectedListId) {
      return (active: activeCount, completed: completedCount);
    }
    return stats?[listId] ?? (active: 0, completed: 0);
  }

  /// Points the page at [listId] and leaves the all-tasks view.
  ///
  /// Picking a specific list is an explicit request to view *that* list, so it
  /// also clears the all-tasks flag — same contract the dropdown had.
  void _selectListFromSwitcher(String listId) {
    setState(() {
      _selectedListId = listId;
      _showAllTasks = false;
      _optimisticActiveTaskOrder = null;
    });
    _closeEditPanel();
    _closeListSearch();
    _markListViewed(listId);
    unawaited(_persistShowAllTasks(false));
  }

  /// Turns the all-tasks view on.
  ///
  /// Only the view flag is written: [_selectedListId] deliberately stays on
  /// the list that was open, and it is what new tasks created from this view
  /// are filed under.
  void _selectAllTasksFromSwitcher() {
    if (_showAllTasks) return;
    _userChoseView = true;
    // The filter belongs to the view it was typed in, and this is a different
    // one.
    _closeListSearch();
    setState(() => _showAllTasks = true);
    unawaited(_persistShowAllTasks(true));
  }

  /// The gear beside the switcher: create, rename, recolour, configure and
  /// delete lists, all in one dialog rather than a menu nested in the picker.
  Future<void> _openListManageSheet() async {
    // A default set from in here takes effect on the next open, as it always
    // has, rather than moving the page under the dialog.
    _userChoseView = true;
    final createdId = await showTodoListManageSheet(context, ref);
    if (!mounted) return;
    // A list may have been deleted out from under the open panel, and the
    // list the page was pointed at may be gone too — _resolveListId picks the
    // fallback on the next build, but the panel holds its own task.
    _closeEditPanel();
    if (createdId == null) {
      setState(() => _optimisticActiveTaskOrder = null);
      return;
    }
    await ref.read(todoListsProvider.future);
    if (!mounted) return;
    _selectListFromSwitcher(createdId);
  }

  TodoListModel? _selectedList(List<TodoListModel> lists) {
    if (_selectedListId == null) return lists.isNotEmpty ? lists.first : null;
    return lists.cast<TodoListModel?>().firstWhere(
      (l) => l!.id == _selectedListId,
      orElse: () => lists.isNotEmpty ? lists.first : null,
    );
  }

  Future<void> _applyListMoveOptimistic({
    required TodoTask task,
    required TodoTask panelTask,
  }) async {
    final repo = ref.read(todoRepositoryProvider);
    final destSiblings = await repo.listTasks(task.listId);
    final destActive = activeTopLevelTasks(destSiblings);
    if (!mounted) return;

    final batch = applyTaskListMove(
      panelTask.copyWith(
        listId: task.listId,
        dueDate: task.dueDate ?? panelTask.dueDate,
        dueHasTime: task.dueDate != null
            ? task.dueHasTime
            : panelTask.dueHasTime,
        dueDateSetAt: task.dueDateSetAt ?? panelTask.dueDateSetAt,
        starred: task.starred,
      ),
      destActive,
    );
    final sortedTask = batch.tasks.firstWhere(
      (updated) => updated.id == task.id,
      orElse: () => task,
    );
    final merged = sortedTask.copyWith(
      title: task.title,
      notes: task.notes,
      listId: task.listId,
    );
    setState(() {
      _optimisticActiveTaskOrder = null;
      _applySortBatchOptimistic(batch, [...destActive, panelTask]);
      _taskOverrides[task.id] = merged;
      _editPanelTask = merged;
      _selectedTaskId = task.id;
    });
  }

  /// Reorders the single-list view. Only ever reached from there: "All tasks"
  /// derives its order and renders a plain, non-reorderable list.
  Future<void> _reorderActiveTasks(
    List<TodoTask> active,
    int oldIndex,
    int newIndex,
  ) async {
    final batch = applyReorder(active, oldIndex, newIndex);
    if (batch == null) return;

    final moved = active[oldIndex];
    setState(() {
      _applySortBatchOptimistic(batch, active);
    });
    // Yield to the event loop so the optimistic UI updates render first,
    // before we hit the database and potentially block the frame.
    unawaited(
      Future.delayed(Duration.zero, () async {
        await _persistSortBatch(batch, _selectedListId!);
        final updated = batch.tasks.firstWhere(
          (t) => t.id == moved.id,
          orElse: () => moved,
        );
        logTodoSortDebug(
          ref.read(todoSortDebugLoggerProvider),
          'MANUAL_REORDER',
          task: updated,
          details:
              'listId=${_selectedListId!} oldIndex=$oldIndex newIndex=$newIndex, '
              'sortOrder: ${moved.sortOrder} → ${updated.sortOrder}',
        );
      }),
    );
  }

  List<TodoTask> _applyOptimisticActiveOrder(List<TodoTask> active) {
    final order = _optimisticActiveTaskOrder;
    if (order == null) return active;
    // A forced order is only ever built for the single-list view: it sorts on
    // `sortOrder`, which says nothing about where a task belongs among another
    // list's. "All tasks" doesn't want one anyway — it derives its order from
    // fields that `_taskOverrides` has already updated optimistically, so it
    // repositions a starred or newly-dated task without any help here.
    if (_showAllTasks) return active;
    if (order.length != active.length) {
      logTodoSortDebug(
        ref.read(todoSortDebugLoggerProvider),
        'OPTIMISTIC_ORDER_LENGTH_MISMATCH',
        details:
            'forcedCount=${order.length} actualCount=${active.length} '
            'forcedIds=${order.join(",")} '
            'actualIds=${active.map((t) => t.id).join(",")}',
      );
      return active;
    }
    final byId = {for (final task in active) task.id: task};
    if (!order.every(byId.containsKey)) {
      logTodoSortDebug(
        ref.read(todoSortDebugLoggerProvider),
        'OPTIMISTIC_ORDER_ID_MISMATCH',
        details:
            'forcedIds=${order.join(",")} '
            'actualIds=${active.map((t) => t.id).join(",")}',
      );
      return active;
    }
    return [for (final id in order) byId[id]!];
  }

  bool get _isTaskListScrolling {
    final last = _lastScrollActivityAt;
    return last != null && DateTime.now().difference(last) < _scrollIdleGrace;
  }

  // Fires on every _taskScrollController position change — i.e. any actual
  // scroll movement, regardless of input device. Also feeds
  // ScrollActivityGate so pending remote sync calls (which can hold the UI
  // isolate for their full round trip — see ScrollActivityGate) wait for
  // the gesture to settle instead of firing mid-scroll.
  void _onTaskScrollActivity() {
    _lastScrollActivityAt = DateTime.now();
    ScrollActivityGate.instance.noteActivity();
    if (_taskRefreshPending) {
      _armScrollIdleTimer();
    }
  }

  void _armScrollIdleTimer() {
    _scrollIdleTimer?.cancel();
    _scrollIdleTimer = Timer(_scrollIdleGrace, () {
      _scrollIdleTimer = null;
      if (_taskRefreshPending) {
        _taskRefreshPending = false;
        if (mounted) setState(() {});
      }
    });
  }

  /// Rebuilds immediately, unless the task list is actively being scrolled —
  /// in which case the rebuild (which re-lays-out every row within the
  /// sliver's cache extent) is deferred until the gesture ends. A save
  /// landing mid-scroll — this device's own debounced write, or a remote
  /// change pulled in live — would otherwise invalidate todoTasksProvider /
  /// todoListStatsProvider right as the user is dragging, stalling the
  /// scroll for a frame or more.
  void _refreshOrDeferWhileScrolling() {
    if (!mounted) return;
    if (!_isTaskListScrolling) {
      _scheduleCoalescedRefresh();
      return;
    }
    _taskRefreshPending = true;
    _armScrollIdleTimer();
  }

  // A single completion save invalidates todoTasksProvider(listId) and
  // todoListStatsProvider together, and each has its own ref.listen above —
  // when the two futures resolve a frame apart (they're independent async
  // chains) this fired setState twice, paying the full row-rebuild cost of
  // this same toggle twice in a row. A zero-duration timer coalesces any
  // refreshes requested in the same burst into a single rebuild.
  void _scheduleCoalescedRefresh() {
    if (_coalescedRefreshTimer != null) return;
    _coalescedRefreshTimer = Timer(Duration.zero, () {
      _coalescedRefreshTimer = null;
      if (mounted) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(startupPullPendingProvider, (_, pending) {
      if (!pending) _releaseHeldForPull();
    });
    ref.listen(todoListsProvider, (_, _) => _releaseHeldIfListsAreHere());
    // Subtasks from another device: nothing else reaches the subtask cache,
    // which this page's own writes deliberately leave alone (BUG-251).
    ref.listen<int>(remoteTodoTasksEpochProvider, (_, _) {
      setState(_clearSubtaskCaches);
    });
    ref.listen(
      todoCaptureDraftProvider.select((draft) => draft.title),
      (_, title) => _takeDraftTitle(title),
    );
    ref.listen<QuickCaptureRequest?>(quickCaptureRequestProvider, (_, request) {
      if (request?.kind == QuickCaptureKind.todo) {
        unawaited(_takeQuickCaptureDraft());
      }
    });
    // The page stays mounted, so rebuild when the day turns over: rows show a
    // date-only due date as overdue from the day after it.
    ref.watch(todayProvider(0));
    final settingsAsync = ref.watch(settingsProvider.settled);
    final settings = settingsAsync.valueOrNull;
    _applySavedViewPreferences(settings);
    if (settings != null) _reopenPastDeadDefault(settings);
    final hideCompleted = settingsAsync.maybeWhen(
      data: (settings) => settings.hideCompletedTasks,
      orElse: () => false,
    );
    final effectiveHideCompleted = hideCompleted && !_showAllTasks;
    final completedExpanded =
        _completedExpandedOverride ??
        settings?.todoCompletedSectionExpanded ??
        true;
    final listsAsync = ref.watch(todoListsProvider.settled);
    // Watched so attaching or removing an image in the edit panel adds or
    // drops the row's image icon without anything else having to invalidate.
    // Selected, so a reload that finds the same set doesn't rebuild the page.
    _tasksWithImages =
        ref.watch(
          mediaOwnersWithImagesProvider(
            FirestoreCollections.todoTasks,
          ).select((owners) => owners.valueOrNull),
        ) ??
        const <String>{};
    ref.listen<AsyncValue<Map<String, ({int active, int completed})>>>(
      todoListStatsProvider,
      (previous, next) => _refreshOrDeferWhileScrolling(),
    );
    // Handles "Show in To-Do" from the notification popover: jump to the
    // task's list and open its edit panel, then consume the request.
    ref.listen<RevealRequest?>(revealRequestProvider, (previous, next) {
      if (next == null || next.type != RevealTargetType.task) return;
      final task = next.task!;
      ref.read(revealRequestProvider.notifier).state = null;
      _closeListSearch();
      setState(() => _selectedListId = task.listId);
      // Recorded, not just set: this moves the list new tasks are filed under
      // while the all-tasks view stays on, and the persisted id has to agree
      // with that or a restart would silently move it back.
      _markListViewed(task.listId);
      // Once the page has arrived: opened as it crossfades in, the panel
      // slides under the departing page's fade.
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await shellBranchSwitchSettled();
        if (mounted) _openEditPanel(task);
      });
    });
    final statsAsync = ref.read(todoListStatsProvider);

    return listsAsync.when(
      skipLoadingOnReload: true,
      data: (lists) {
        if (lists.isEmpty) {
          // The composer too: the todo hotkey focuses it, and on a cold
          // sign-in the lists are often still being pulled, so without it the
          // typed task went nowhere (BUG-221). While they are, a task typed
          // here is held for them (see [_heldForPull]); otherwise it files
          // under the built-in list, created on demand as the hotkey's bar
          // does.
          final pulling = ref.watch(startupPullPendingProvider);
          final held = _heldForPull.length;
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _composerBar(
                      Theme.of(context).colorScheme.primary,
                      'Add task',
                    ),
                    const SizedBox(height: 16),
                    if (pulling)
                      Text(
                        held == 0
                            ? 'Your lists are on their way…'
                            : 'Your lists are on their way. '
                                  '${held == 1 ? '1 task' : '$held tasks'} '
                                  'will be added when they arrive.',
                        textAlign: TextAlign.center,
                      )
                    else
                      GlassButton(
                        onPressed: () => unawaited(_openListManageSheet()),
                        label: 'Create your first list',
                      ),
                  ],
                ),
              ),
            ),
          );
        }
        final listId = _resolveListId(lists, settings);
        if (_selectedListId != listId) {
          _selectedListId = listId;
        }
        final currentList = _selectedList(lists);
        // The shade the task bar is keyed to: the list being viewed, or the
        // plain accent while "All tasks" is on — that view spans every list
        // and so has no colour of its own. Worn by the list dropdown.
        final taskBarColor = Color(
          (_showAllTasks ? null : currentList?.colorValue) ??
              Theme.of(context).colorScheme.primary.toARGB32(),
        );
        // The composer at the other end of the page answers a different
        // question — not "what am I looking at?" but "where does this go?" —
        // and in the all-tasks view those diverge. It names and wears the
        // destination list so the answer isn't invisible as you type.
        final destinationList = lists.cast<TodoListModel?>().firstWhere(
          (l) => l!.id == _listIdForNewTask(lists),
          orElse: () => null,
        );
        final composerColor = _showAllTasks && destinationList != null
            ? Color(
                destinationList.colorValue ??
                    Theme.of(context).colorScheme.primary.toARGB32(),
              )
            : taskBarColor;
        final composerHint = _showAllTasks && destinationList != null
            ? 'Add task to ${shortDestinationName(destinationList.name)}'
            : 'Add task';
        final stats = statsAsync.valueOrNull;

        ref.listen<AsyncValue<List<TodoTask>>>(
          _showAllTasks ? allTodoTasksProvider : todoTasksProvider(listId),
          (previous, next) => _refreshOrDeferWhileScrolling(),
        );
        // Lists opted out of the combined view are dropped here rather than in
        // the provider: allTodoTasksProvider also feeds the calendar's due-date
        // markers and the search index, which the opt-out doesn't touch.
        final excludedListIds = _showAllTasks
            ? {
                for (final list in lists)
                  if (!list.includeInAllView) list.id,
              }
            : const <String>{};
        final rawTasksAsync = _showAllTasks
            ? ref.read(allTodoTasksProvider)
            : ref.read(todoTasksProvider(listId));
        final tasksAsync = excludedListIds.isEmpty
            ? rawTasksAsync
            : rawTasksAsync.whenData(
                (tasks) => tasks
                    .where((task) => !excludedListIds.contains(task.listId))
                    .toList(),
              );
        return tasksAsync.when(
          skipLoadingOnReload: true,
          data: (tasks) {
            final prepStart = DevFlags.verboseSync ? DateTime.now() : null;
            _reconcileCompletionOverrides(tasks);
            _reconcileTaskOverrides(tasks);
            _maybeNormalizeListSort(tasks, listId);
            final withOverrides = _tasksWithOverrides(
              tasks,
              viewingListId: listId,
              showAllTasks: _showAllTasks,
            );
            // "All tasks" merges lists whose sortOrders are independent of one
            // another, so it ignores that field and derives an order from the
            // tasks themselves instead — see [resolveGlobalTaskOrder].
            final sorted = _showAllTasks
                ? resolveGlobalTaskOrder(withOverrides)
                : sortTodoTasks(withOverrides);
            final active = _applyOptimisticActiveOrder(
              sorted.where((t) => !t.completed).toList(),
            );
            _lastActiveAll = active;
            // SliverReorderableList (used below for the active section)
            // wraps every item's key with its current index baked in
            // (Flutter's own `_ReorderableItemGlobalKey`), so completing or
            // uncompleting any task but the last one shifts somebody's
            // index — which changes that wrapped key's value and forces the
            // framework to destroy and recreate that row's whole State,
            // bypassing findChildIndexCallback entirely (that callback only
            // helps the delegate decide what to move; it can't override the
            // key-equality check that actually gates State reuse). A fresh
            // State means a fresh FutureBuilder with no initialData unless
            // `_subtaskResultsCache` already has this task's answer —
            // normally guaranteed by `_rowFor` calling `_subtaskStats`
            // whenever it builds a row, but a row can be torn down and
            // rebuilt in the very same frame its own toggle input its
            // shift, before `_rowFor` has had a chance to run for it again.
            // Warming every active task's stats here — independent of
            // whether `_rowFor` happens to touch it this frame — closes
            // that gap. Scoped to `active` only (not the completed list,
            // which can hold a list's entire history): the completed
            // section's plain SliverList keys rows with a bare ValueKey, so
            // its findChildIndexCallback isn't undermined this way and
            // doesn't need this.
            _warmSubtaskStatsCache(active);
            if (DevFlags.verboseSync) {
              final dated = active.where((t) => t.dueDate != null).toList();
              debugPrint(
                '[sort] dated active order: '
                '${dated.map((t) => '${_shortId(t.id)}'
                    '(due=${t.dueDate!.toIso8601String().substring(0, 10)},'
                    'sort=${t.sortOrder},star=${t.starred})').join(" | ")}',
              );
            }
            // Rendering-only view for the drag-reorderable active list (see
            // _lingeringActiveIds): pads `active` back out with any task
            // that just completed, so SliverReorderableList's item count
            // doesn't drop in the same frame the rest of that toggle
            // commits. Never used for anything but that list's item
            // count/builder — sort placement, stats, and _lastActiveAll all
            // keep using the real `active` above.
            final reorderableActive = _lingeringActiveIds.isEmpty
                ? active
                : [
                    ...active,
                    for (final t in sorted)
                      if (_lingeringActiveIds.contains(t.id) &&
                          !active.any((a) => a.id == t.id))
                        t,
                  ];
            // Switched or filtered away before the dropped row came back:
            // its menu doesn't open on its own later.
            if (_menuAfterDropTaskId case final id?
                when !reorderableActive.any((t) => t.id == id)) {
              _menuAfterDropTaskId = null;
            }
            final completed = sorted.where((t) => t.completed).toList()
              ..sort(compareCompletedTasks);
            // A toggled task's row has already fully played its exit
            // collapse by the time it moves between sections (see
            // _TaskRowState._handleToggle), so there's no leftover row to
            // keep rendering here — completed and active both just reflect
            // the current data.
            // The ephemeral search filter, applied after the page's own
            // sort so display order is untouched
            // (TODO_LIST_SEARCH_HLD.md). Deliberately downstream of `active`
            // and `_lastActiveAll` above: row actions read their siblings
            // from those to compute sort orders, and a filtered sibling set
            // would write orders that ignore every hidden task.
            final searching = _listSearchActive;
            final activeForDisplay = searching
                ? filterTodoTasks(
                    active,
                    _listSearchTokens,
                    subtaskTitles: _subtaskTitlesByParent,
                  )
                : active;
            // Completed tasks the page isn't showing aren't searched either
            // (HLD: "Respect hideCompletedTasks"), so a query that only hits
            // one of them reports no matches rather than a row nobody can see.
            final completedForDisplay = effectiveHideCompleted
                ? const <TodoTask>[]
                : searching
                ? filterTodoTasks(
                    completed,
                    _listSearchTokens,
                    subtaskTitles: _subtaskTitlesByParent,
                  )
                : completed;
            // Match order is display order: the active section, then the
            // completed one. Assigned from build (like `_lastActiveAll`)
            // because it is derived from exactly what this build renders — a
            // collapsed completed section builds no rows, so Enter has
            // nothing to walk to there.
            _listSearchMatches = searching
                ? [
                    ...activeForDisplay,
                    if (completedExpanded) ...completedForDisplay,
                  ]
                : const [];
            if (_listSearchActiveMatchIndex >= _listSearchMatches.length) {
              _listSearchActiveMatchIndex = 0;
            }
            // A filter that matches nothing leaves the panel nothing to
            // stand on, so it closes the same way an explicit close does.
            // While there *are* matches the panel moves to the active one
            // rather than closing (see [_revealActiveMatchInPanel]), even when
            // the task it was showing has dropped out of the results.
            // Deferred a frame: this is a build.
            if (searching &&
                _selectedTaskId != null &&
                _listSearchMatches.isEmpty) {
              SchedulerBinding.instance.addPostFrameCallback((_) {
                if (!mounted || !_listSearchActive) return;
                if (_listSearchMatches.isNotEmpty) return;
                _closeEditPanel();
              });
            }
            // Drop cached row widgets for tasks no longer displayed, so
            // deleted/moved-away tasks don't leak entries indefinitely.
            final liveRowIds = {
              for (final t in activeForDisplay) t.id,
              for (final t in completedForDisplay) t.id,
            };
            _rowWidgetCache.removeWhere((id, _) => !liveRowIds.contains(id));
            _rowSignatureCache.removeWhere((id, _) => !liveRowIds.contains(id));
            // Id → index for each section, so the findChildIndexCallbacks
            // below are a map lookup rather than a linear scan. The framework
            // calls those once per mounted child whenever indices shift — a
            // scan made that quadratic in the section's length, which is the
            // one part of reconciling a completion that got worse the longer
            // the list got.
            final activeIndexById = {
              for (var i = 0; i < activeForDisplay.length; i++)
                activeForDisplay[i].id: i,
            };
            final reorderableIndexById = identical(reorderableActive, active)
                ? activeIndexById
                : {
                    for (var i = 0; i < reorderableActive.length; i++)
                      reorderableActive[i].id: i,
                  };
            final completedIndexById = {
              for (var i = 0; i < completedForDisplay.length; i++)
                completedForDisplay[i].id: i,
            };
            final panelTask = _panelTaskFor(sorted);
            if (prepStart != null) {
              final elapsed = DateTime.now()
                  .difference(prepStart)
                  .inMicroseconds;
              debugPrint(
                '[jank] todo build prep (sort/reconcile) took '
                '${elapsed / 1000}ms for ${tasks.length} task(s)',
              );
            }

            return _TodoPageColumn(
              children: [
                const SyncConflictBanner(),
                Expanded(
                  // Shared host: push when the list still has room, overlay
                  // when it does not, with a capped resizable panel width.
                  child: EditSidePanelHost(
                    animation: _panelAnimation,
                    listMinWidth: EditSidePanelMetrics.todoListMinWidth,
                    storedWidth: settings?.editSidePanelWidth,
                    onWidthCommitted: (width) =>
                        unawaited(_persistEditSidePanelWidth(width)),
                    // The list is the host's `list` child so it is built once
                    // per page build and NOT rebuilt per reveal frame — the
                    // host only re-wraps it with a new inset. Keeping that
                    // contract is load-bearing: this subtree is the page's
                    // entire sort/filter/group result.
                    list: Padding(
                      // Narrower on a phone, and nothing above the header:
                      // the shell's strip is right there already.
                      padding: context.isCompactWidth
                          ? const EdgeInsets.fromLTRB(8, 0, 8, 8)
                          : const EdgeInsets.all(12),
                      child: _TodoListColumn(
                        header: _TodoScopeHeader(
                          lists: lists,
                          stats: stats,
                          activeCount: active.length,
                          completedCount: completed.length,
                          selectedListId: listId,
                          showAllTasks: _showAllTasks,
                          accent: taskBarColor,
                          statsFor: _statsForList,
                          onSelectList: _selectListFromSwitcher,
                          onSelectAllTasks: _selectAllTasksFromSwitcher,
                          onManage: () => unawaited(_openListManageSheet()),
                          onSearch: _openListSearch,
                        ),
                        // The search bar floats over the top of the
                        // list rather than sitting in the page's
                        // chrome, so opening it costs the list no
                        // height (TODO_LIST_SEARCH_HLD.md,
                        // "Placement").
                        list: Stack(
                          children: [
                            KeepAliveCustomScrollView(
                              storageKey: ShellPageStorageKeys.todoTaskList,
                              controller: _taskScrollController,
                              // Was 10000.0, then 2000.0 — every mounted
                              // row is laid out again on any change to the
                              // list's constraints, so this number is a
                              // direct multiplier on both the full-page
                              // rebuild the deferred completion write
                              // triggers ~900ms after each toggle (see
                              // _flushPendingCompletionSaves) and, now,
                              // every frame of the edit panel's reveal,
                              // which animates the list's width. 600 is
                              // roughly one extra screen of warm rows each
                              // way: still enough that a normal scroll
                              // doesn't rebuild rows under the user, but
                              // ~3x cheaper per relayout than 2000.
                              cacheExtent: 600.0,
                              slivers: [
                                // Reserved only while a filter is
                                // actually applied, so the bar merely
                                // appearing never shifts the list — but
                                // the first match, which the filter
                                // scrolls to, is never left under the
                                // floating bar either.
                                if (searching)
                                  const SliverToBoxAdapter(
                                    child: SizedBox(
                                      height: todoListSearchBarHeight + 8,
                                    ),
                                  ),
                                if (activeForDisplay.isNotEmpty)
                                  // Deliberately a plain SliverList: "All
                                  // tasks" is not reorderable. Its order is
                                  // derived from the tasks themselves (see
                                  // resolveGlobalTaskOrder), so there is no
                                  // manual order for a drag to write to —
                                  // one would either be discarded on the
                                  // next rebuild or have to invent a
                                  // cross-list ordering key that every
                                  // per-list drag then had to keep in sync.
                                  // "Send to bottom" is dropped from the
                                  // row context menu here for the same
                                  // reason (see _rowFor).
                                  // Filtering takes this branch too:
                                  // there is no manual order to drag
                                  // rows into while most of them are
                                  // hidden, so reorder is off (HLD
                                  // decision 9) and a plain list is what
                                  // is left.
                                  if (_showAllTasks || searching)
                                    SliverList(
                                      // A list delegate here (instead of a
                                      // builder) would construct a
                                      // _TaskRow for every active task on
                                      // every rebuild regardless of what's
                                      // on screen — the deferred rebuild a
                                      // completion write triggers (see
                                      // _flushPendingCompletionSaves) then
                                      // pays for the entire dataset instead
                                      // of just the visible rows.
                                      delegate: SliverChildBuilderDelegate(
                                        (context, index) {
                                          final task = activeForDisplay[index];
                                          return _searchAnchoredRow(
                                            task,
                                            isSelected:
                                                task.id == _selectedTaskId,
                                            listColor: _listColorFor(
                                              task.listId,
                                              lists,
                                            ),
                                            lists: lists,
                                          );
                                        },
                                        childCount: activeForDisplay.length,
                                        // Without this, a completion
                                        // that removes a task from the
                                        // middle of this list shifts
                                        // every task below it down one
                                        // index — and since this
                                        // delegate has no way to match a
                                        // shifted key back to its old
                                        // Element, the framework treats
                                        // every shifted slot as a brand
                                        // new child (destroy + recreate,
                                        // forcing a real build() on each
                                        // one) even though `_rowFor`
                                        // returns the exact same cached
                                        // widget instance for it. This
                                        // callback lets the framework
                                        // find and reuse the existing
                                        // Element by key instead.
                                        findChildIndexCallback: (key) =>
                                            activeIndexById[(key
                                                    as ValueKey<String>)
                                                .value],
                                      ),
                                    )
                                  else
                                    SliverReorderableList(
                                      key: _taskListKey,
                                      proxyDecorator:
                                          (child, index, animation) {
                                            return ClampToTargetBounds(
                                              targetKey: _taskListKey,
                                              child: Material(
                                                type: MaterialType.transparency,
                                                child: child,
                                              ),
                                            );
                                          },
                                      onReorderItem: (oldIndex, newIndex) {
                                        _reorderActiveTasks(
                                          active,
                                          oldIndex,
                                          newIndex,
                                        );
                                      },
                                      onReorderStart: (index) => _liftedRow = (
                                        index: index,
                                        taskId: reorderableActive[index].id,
                                      ),
                                      // The insert index is the lifted row's
                                      // own, or one past it from below, when
                                      // it lands where it was lifted.
                                      onReorderEnd: (index) {
                                        final lifted = _liftedRow;
                                        _liftedRow = null;
                                        if (!isAndroid || lifted == null) {
                                          return;
                                        }
                                        if (index != lifted.index &&
                                            index != lifted.index + 1) {
                                          return;
                                        }
                                        _menuAfterDropTaskId = lifted.taskId;
                                      },
                                      itemCount: reorderableActive.length,
                                      itemBuilder: (context, i) {
                                        final task = reorderableActive[i];
                                        // On a touch screen a swipe has
                                        // to scroll the list, so a
                                        // reorder starts on a long press
                                        // there (BUG-446), as in
                                        // Settings' page order.
                                        return (isAndroid
                                            ? ReorderableDelayedDragStartListener
                                                  .new
                                            : ReorderableDragStartListener.new)(
                                          key: ValueKey(task.id),
                                          index: i,
                                          child: _rowFor(
                                            task,
                                            isSelected:
                                                task.id == _selectedTaskId,
                                            listColor: currentList?.colorValue,
                                            lists: lists,
                                            forceCollapsed: _lingeringActiveIds
                                                .contains(task.id),
                                          ),
                                        );
                                      },
                                      // KNOWN LIMITATION — unlike the plain
                                      // SliverList's findChildIndexCallback
                                      // above, this one CANNOT stop
                                      // SliverReorderableList from
                                      // destroying and recreating a row's
                                      // Element (and therefore its
                                      // _TaskRowState — fresh
                                      // AnimationControllers, fresh
                                      // FutureBuilder subscriptions, etc.)
                                      // whenever that row's index shifts —
                                      // which completing or uncompleting
                                      // any task but the last one in this
                                      // list does, for every row below the
                                      // shift point, all in the same
                                      // frame.
                                      //
                                      // Root cause (see
                                      // package:flutter's
                                      // src/widgets/reorderable_list.dart,
                                      // `_SliverReorderableListState._itemBuilder`):
                                      // every item is internally rewrapped
                                      // as
                                      // `_ReorderableItemGlobalKey(child.key!, index, this)`,
                                      // whose `==`/`hashCode` include
                                      // `index`. So the *effective* key
                                      // Flutter sees for a row changes
                                      // value the moment its index moves,
                                      // even though the ValueKey(task.id)
                                      // we gave ReorderableDragStartListener
                                      // below didn't change. Element reuse
                                      // (`Widget.canUpdate`) requires key
                                      // equality, so a changed index always
                                      // fails that check — old Element
                                      // destroyed, brand new one built at
                                      // the new index. findChildIndexCallback
                                      // only tells the delegate which old
                                      // slot a key used to occupy; it has
                                      // no way to override the key-equality
                                      // check that actually gates whether
                                      // the framework can reuse that slot's
                                      // Element, so it's structurally
                                      // unable to prevent this — kept here
                                      // anyway because it's harmless and
                                      // this callback still unwraps
                                      // correctly (see below).
                                      //
                                      // Debugging hook: `_TaskRowState`
                                      // logs `[jank] _TaskRow builds this
                                      // frame: N` and `[jank] _TaskRow
                                      // initState (fresh State) task=...`
                                      // under DevFlags.verboseSync — a
                                      // spike in N matching most of the
                                      // active list's size, right when a
                                      // completion/uncompletion commits, is
                                      // this. If it's ever a measurable
                                      // bottleneck (vs. today, where it's
                                      // absorbed within one frame budget on
                                      // typical list sizes), the real fix
                                      // is dropping this widget's built-in
                                      // drag-reorder for a hand-rolled one
                                      // over a plain SliverList — proven
                                      // elsewhere in this file (the
                                      // "show all tasks" list above, and
                                      // the completed list below) to
                                      // reconcile shifted ValueKeys
                                      // correctly via
                                      // findChildIndexCallback, since
                                      // neither wraps keys with the index
                                      // baked in.
                                      //
                                      // Separately: SliverReorderableList
                                      // doesn't hand this callback the
                                      // ValueKey we gave
                                      // ReorderableDragStartListener
                                      // directly — it hands us the
                                      // GlobalObjectKey wrapper described
                                      // above, so the key this callback
                                      // receives has to be unwrapped one
                                      // layer first.
                                      findChildIndexCallback: (key) {
                                        final wrapped = key as GlobalObjectKey;
                                        final id =
                                            (wrapped.value as ValueKey<String>)
                                                .value;
                                        return reorderableIndexById[id];
                                      },
                                    ),
                                if (!effectiveHideCompleted)
                                  SliverToBoxAdapter(
                                    // Animated so the header + divider
                                    // collapsing away (last completed
                                    // task removed) or appearing (first
                                    // one added) doesn't snap in a single
                                    // frame.
                                    child: AnimatedSize(
                                      key: _completedSectionKey,
                                      duration: _TaskRowState._exitDuration,
                                      curve: Curves.easeInCubic,
                                      alignment: Alignment.topCenter,
                                      child: completedForDisplay.isEmpty
                                          ? const SizedBox(
                                              width: double.infinity,
                                            )
                                          : Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.stretch,
                                              children: [
                                                const Divider(height: 32),
                                                InkWell(
                                                  onTap: () {
                                                    final next =
                                                        !completedExpanded;
                                                    setState(
                                                      () =>
                                                          _completedExpandedOverride =
                                                              next,
                                                    );
                                                    unawaited(
                                                      _persistCompletedExpanded(
                                                        next,
                                                      ),
                                                    );
                                                  },
                                                  borderRadius:
                                                      BorderRadius.circular(14),
                                                  child: Padding(
                                                    padding:
                                                        const EdgeInsets.fromLTRB(
                                                          12,
                                                          8,
                                                          8,
                                                          8,
                                                        ),
                                                    child: Row(
                                                      children: [
                                                        Expanded(
                                                          child: Text(
                                                            'Completed (${completedForDisplay.length})',
                                                            style:
                                                                Theme.of(
                                                                      context,
                                                                    )
                                                                    .textTheme
                                                                    .titleSmall,
                                                          ),
                                                        ),
                                                        Icon(
                                                          completedExpanded
                                                              ? PhosphorIconsRegular
                                                                    .caretUp
                                                              : PhosphorIconsRegular
                                                                    .caretDown,
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                    ),
                                  ),
                                if (!effectiveHideCompleted &&
                                    completedForDisplay.isNotEmpty &&
                                    completedExpanded)
                                  SliverList(
                                    // Same lazy-builder rationale as the
                                    // "all tasks" active section above —
                                    // this section can hold every
                                    // completed task ever created, and a
                                    // list delegate would eagerly build a
                                    // _TaskRow for all of them on every
                                    // rebuild.
                                    delegate: SliverChildBuilderDelegate(
                                      (context, index) {
                                        final task = completedForDisplay[index];
                                        return _searchAnchoredRow(
                                          task,
                                          isSelected:
                                              task.id == _selectedTaskId,
                                          listColor: _listColorFor(
                                            task.listId,
                                            lists,
                                          ),
                                          lists: lists,
                                        );
                                      },
                                      childCount: completedForDisplay.length,
                                      // See the matching comment on the
                                      // active-list delegate above — an
                                      // uncompletion (or a newly-completed
                                      // task entering here) shifts every
                                      // row below it to a new index, and
                                      // without this callback the
                                      // framework can't match a shifted
                                      // key back to its old Element, so it
                                      // destroys and recreates every one
                                      // of them instead of reusing
                                      // `_rowFor`'s cached widget.
                                      findChildIndexCallback: (key) =>
                                          completedIndexById[(key
                                                  as ValueKey<String>)
                                              .value],
                                    ),
                                  ),
                                if (searching &&
                                    activeForDisplay.isEmpty &&
                                    completedForDisplay.isEmpty)
                                  SliverFillRemaining(
                                    hasScrollBody: false,
                                    child: Padding(
                                      padding: const EdgeInsets.only(top: 24),
                                      child: Align(
                                        alignment: Alignment.topCenter,
                                        child: Text(
                                          'No tasks match',
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodyMedium
                                              ?.copyWith(
                                                color: Theme.of(context)
                                                    .colorScheme
                                                    .onSurface
                                                    .withValues(alpha: 0.6),
                                              ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            if (_listSearchBarOpen)
                              Positioned(
                                left: 0,
                                right: 0,
                                top: 0,
                                child: _listSearchBar(
                                  accent: taskBarColor,
                                  matchCount: _listSearchMatches.length,
                                  showMatchCount: searching,
                                ),
                              ),
                          ],
                        ),
                        composer: _composerBar(composerColor, composerHint),
                      ),
                    ),
                    panel: panelTask == null
                        ? null
                        : _editPanel(panelTask, lists),
                  ),
                ),
              ],
            );
          },
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(child: Text('$e')),
        );
      },
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('$e')),
    );
  }
}

/// The page under its sync conflict banner.
///
/// A landscape phone with the keyboard up has no height for both: the banner
/// left the composer 19 px (BUG-792), so below [_bannerHeight] it waits until
/// the keyboard goes.
class _TodoPageColumn extends StatelessWidget {
  const _TodoPageColumn({required this.children});

  /// The banner, then the page.
  final List<Widget> children;

  static const _bannerHeight = 200.0;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: constraints.maxHeight >= _bannerHeight
            ? children
            : children.sublist(1),
      ),
    );
  }
}

/// The list column: its header, the task list and the composer under it.
///
/// A landscape phone with the keyboard up leaves the column too little height
/// for all three, which overflowed (BUG-455): below [_fullHeight] the header
/// gives up its room. The three are built by the page and only placed here,
/// so the reveal of the edit panel, which narrows the column every frame,
/// doesn't rebuild them.
class _TodoListColumn extends StatelessWidget {
  const _TodoListColumn({
    required this.header,
    required this.list,
    required this.composer,
  });

  final Widget header;
  final Widget list;
  final Widget composer;

  static const _fullHeight = 240.0;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (constraints.maxHeight >= _fullHeight) ...[
            header,
            const SizedBox(height: 8),
          ],
          Expanded(child: list),
          const SizedBox(height: 12),
          composer,
        ],
      ),
    );
  }
}

/// The list column's title: which list is open, how much of it is left, and
/// the way into Manage.
///
/// The all-tasks view used to be a second control beside the picker — an icon
/// for the same scope decision the dropdown was already making. It is the
/// first row of the popover now, so there is one place to answer "what am I
/// looking at?" and one gear beside it for everything else.
class _TodoScopeHeader extends StatelessWidget {
  const _TodoScopeHeader({
    required this.lists,
    required this.stats,
    required this.activeCount,
    required this.completedCount,
    required this.selectedListId,
    required this.showAllTasks,
    required this.accent,
    required this.statsFor,
    required this.onSelectList,
    required this.onSelectAllTasks,
    required this.onManage,
    required this.onSearch,
  });

  final List<TodoListModel> lists;
  final Map<String, ({int active, int completed})>? stats;
  final int activeCount;
  final int completedCount;
  final String selectedListId;
  final bool showAllTasks;
  final Color accent;
  final ({int active, int completed}) Function(
    String listId,
    Map<String, ({int active, int completed})>? stats, {
    required int activeCount,
    required int completedCount,
  })
  statsFor;
  final ValueChanged<String> onSelectList;
  final VoidCallback onSelectAllTasks;
  final VoidCallback onManage;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    var allActive = 0;
    var allCompleted = 0;
    final items = <ScopeSwitcherItem<String?>>[];
    for (final list in lists) {
      final stat = statsFor(
        list.id,
        stats,
        activeCount: activeCount,
        completedCount: completedCount,
      );
      // The all-tasks view drops lists opted out of it (see excludedListIds),
      // so its count is summed over the same lists that reach the screen.
      if (list.includeInAllView) {
        allActive += stat.active;
        allCompleted += stat.completed;
      }
      items.add(
        ScopeSwitcherItem<String?>(
          value: list.id,
          label: list.name,
          count: '${stat.active} | ${stat.completed}',
          color: paletteColor(list.colorValue ?? primary.toARGB32(), context),
        ),
      );
    }

    return Row(
      children: [
        // The switcher takes the whole leftover width so the gear stays
        // pinned to the row's right edge; the name itself still sits
        // left at its natural width, whichever scope is selected.
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: ScopeSwitcher<String?>(
              // Null while "All tasks" is on: no single list is being viewed.
              selectedValue: showAllTasks ? null : selectedListId,
              accent: accent,
              onSelected: (value) {
                if (value == null) {
                  onSelectAllTasks();
                } else {
                  onSelectList(value);
                }
              },
              items: [
                ScopeSwitcherItem<String?>(
                  value: null,
                  label: 'All tasks',
                  count: '$allActive | $allCompleted',
                ),
                ...items,
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        // Ctrl+F and the composer's /search are no way in on a phone
        // (BUG-453).
        if (isAndroid)
          IconButton(
            tooltip: 'Search this list',
            iconSize: 18,
            constraints: kMinTouchTarget,
            onPressed: onSearch,
            icon: const Icon(PhosphorIconsRegular.magnifyingGlass),
          ),
        IconButton(
          tooltip: 'Manage lists',
          iconSize: 18,
          // A fingertip's 48 on a phone (BUG-457).
          visualDensity: isAndroid ? null : VisualDensity.compact,
          constraints: isAndroid ? kMinTouchTarget : null,
          onPressed: onManage,
          icon: const Icon(PhosphorIconsRegular.gear),
        ),
      ],
    );
  }
}

class _TaskRow extends StatefulWidget {
  const _TaskRow({
    super.key,
    required this.task,
    required this.isSelected,
    required this.hoveredTaskId,
    required this.onToggle,
    required this.onHoverChanged,
    required this.onStar,
    required this.onMoveToBottom,
    required this.onEdit,
    required this.onSetDueDate,
    required this.onClearDueDate,
    required this.onMoveToList,
    required this.onDelete,
    required this.onArmScrollStability,
    required this.onMenuOpener,
    required this.lists,
    required this.subtaskStats,
    required this.hasImages,
    this.subtaskStatsData,
    this.listColor,
    this.animateIn = false,
    this.forceCollapsed = false,
    this.searchKeywords = const [],
    this.isActiveMatch = false,
    this.listBadgeName,
  });

  final TodoTask task;
  final bool isSelected;

  /// Which row the pointer is currently over, if any. Owned by _TodoPageState
  /// (see _setRowHovered) rather than tracked locally, so the highlight
  /// survives this row's Element being torn down and recreated when a
  /// completion shifts its index in the active list's SliverReorderableList.
  ///
  /// Held as a notifier rather than a resolved bool so a hover change doesn't
  /// have to travel back through the page's build to reach the one row it
  /// affects — see [_RowHoverSurface], the only thing that reads it.
  final ValueListenable<String?> hoveredTaskId;
  final Future<void> Function(bool?) onToggle;

  /// Reports this row's own hover-enter/exit up to _TodoPageState.
  final ValueChanged<bool> onHoverChanged;
  final VoidCallback onStar;

  /// Sends the task to the bottom of its own category (see
  /// [applyMoveToBottomOfCategory]). Null in the "All tasks" view, which has no
  /// manual order to send it to the bottom of — the entry is then left out of
  /// the context menu entirely.
  final VoidCallback? onMoveToBottom;
  final VoidCallback onEdit;

  /// Applies a due date picked from the right-click menu. The value is a local
  /// wall-clock time (date-only selections arrive as local midnight, without a
  /// time).
  final ValueChanged<DateTimePick> onSetDueDate;

  /// Clears the task's due date (resets it to nothing).
  final VoidCallback onClearDueDate;

  /// Moves the task to the list with the given id.
  final ValueChanged<String> onMoveToList;

  /// Deletes the task (shows its own confirmation dialog).
  final Future<void> Function() onDelete;

  /// Called right before this row starts shrinking away, but only when it's
  /// uncompleting. The row it grows into afterwards lands at the top of the
  /// active list, above wherever the user is scrolled, unless something
  /// holds the view steady through it — see
  /// _TodoPageState._StableViewScrollController. Completing never calls
  /// this: its regrown row lands in the completed section, always after
  /// wherever the user is looking at active tasks, so it never needs this.
  final VoidCallback onArmScrollStability;

  /// Hands the page this row's way to open its menu while it is mounted
  /// (see _TodoPageState._rowMenuOpeners).
  final void Function(
    String taskId,
    VoidCallback opener, {
    required bool mounted,
  })
  onMenuOpener;

  /// Lists available as move-to targets in the right-click submenu.
  final List<TodoListModel> lists;

  final Future<({int completed, int total})> subtaskStats;

  /// Last known resolved value for [subtaskStats]. Passed as [FutureBuilder.initialData]
  /// so remounted rows never show a blank frame while awaiting the future.
  final ({int completed, int total})? subtaskStatsData;

  /// Whether this task has at least one image attached, for the metadata
  /// icon. Resolved once for the whole page — see
  /// [mediaOwnersWithImagesProvider] — rather than queried per row.
  final bool hasImages;
  final int? listColor;

  /// True when this row is the far half of a toggle the user just made — it is
  /// being inserted where the task landed, so it grows itself in rather than
  /// letting the section below jump down by a full row in one frame.
  final bool animateIn;

  /// True for a task that just left the active list (completed) but is
  /// still being counted in its old section's item list for one extra
  /// frame, so SliverReorderableList's item count doesn't change in the
  /// same frame its data does (see _TodoPageState._lingeringActiveIds).
  /// This row already finished collapsing before that happened, so it's
  /// already invisible — this only suppresses didUpdateWidget's normal
  /// "un-collapse a row that survived" safety net, which would otherwise
  /// spring it back open since, as far as it can tell, it's a normal row
  /// that happens to still be here.
  final bool forceCollapsed;

  /// The list-search tokens to emphasise in the title, empty when no filter is
  /// applied. A token that only matched the notes or a subtask simply isn't
  /// found in the title, so nothing is highlighted for it — the row is here on
  /// its own merits, and inventing a title highlight would misreport why.
  final List<String> searchKeywords;

  /// True for the one match Enter / Shift+Enter is currently sitting on. Wears
  /// a wash and a ring of its own so it reads apart from the row the edit panel
  /// is open on, which is outlined but not filled.
  final bool isActiveMatch;

  /// The list this task belongs to, shown on the row while the all-tasks view
  /// is filtered. Null everywhere else.
  final String? listBadgeName;

  @override
  State<_TaskRow> createState() => _TaskRowState();
}

class _TaskRowState extends State<_TaskRow> with TickerProviderStateMixin {
  static const _exitDuration = Duration(milliseconds: 160);

  // Counts how many _TaskRow builds land in the same frame, to check whether
  // a jank spike is proportional to how many rows the sliver's cacheExtent
  // keeps mounted (and therefore rebuilt on every setState) rather than to
  // how many rows are actually on screen.
  static var _rowBuildsThisFrame = 0;
  static var _rowBuildFlushScheduled = false;

  static void _noteRowBuild() {
    if (!DevFlags.verboseSync) return;
    _rowBuildsThisFrame++;
    if (_rowBuildFlushScheduled) return;
    _rowBuildFlushScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      debugPrint('[jank] _TaskRow builds this frame: $_rowBuildsThisFrame');
      _rowBuildsThisFrame = 0;
      _rowBuildFlushScheduled = false;
    });
  }

  late final AnimationController _animController;
  late Animation<double> _checkScale;
  var _configuredCheckMotion = false;

  // Drives the row between "full height" (0.0) and "collapsed to nothing"
  // (1.0). Run forward it collapses the row out of its section before the
  // toggle is committed; run in reverse it grows the row back in where the task
  // landed, so neither side of the move happens in a single frame.
  late final AnimationController _exitController;
  late final Animation<double> _exitSize;
  late final Animation<double> _exitFade;

  // True while the row is collapsing out of its section. Only guards input — it
  // is deliberately not read during build, so turning it on can't restyle the
  // row mid-animation.
  bool _isShifting = false;

  var _displayCompleted = false;
  int _toggleGeneration = 0;
  // True while the pointer is over the checkbox hitbox specifically — drives the
  // outline "preview" check without coloring in the box.
  bool _checkHovered = false;
  // Anchors the confetti burst to the checkbox the user actually clicked.
  final GlobalKey _checkboxKey = GlobalKey();

  ({int completed, int total})? _cachedStats;

  final _menuKey = GlobalKey<ContextMenuRegionState>();

  void _openMenu() {
    if (!mounted) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    _menuKey.currentState?.openMenuAt(
      box.localToGlobal(box.size.center(Offset.zero)),
    );
  }

  @override
  void initState() {
    super.initState();
    widget.onMenuOpener(widget.task.id, _openMenu, mounted: true);
    if (DevFlags.verboseSync) {
      debugPrint(
        '[jank] _TaskRow initState (fresh State) task=${_shortId(widget.task.id)} '
        'hasCachedStats=${_cachedStats != null} '
        'hasInitialData=${widget.subtaskStatsData != null}',
      );
    }
    _displayCompleted = widget.task.completed;
    // Finalized in didChangeDependencies — inherited-widget lookups
    // (VoyagerMotion.reduced needs MediaQuery) aren't safe in initState.
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );
    _checkScale = _animController;

    if (widget.task.completed) {
      _animController.value = 1.0;
    }

    _exitController = AnimationController(vsync: this, duration: _exitDuration);
    _exitSize = Tween<double>(begin: 1.0, end: 0.0).animate(
      CurvedAnimation(parent: _exitController, curve: Curves.easeInCubic),
    );
    // Deliberately the exact same animation as _exitSize, not a separately
    // curved one: SizeTransition clips its child to whatever height
    // sizeFactor currently allows, from the top down, so a row's due
    // date/notes/subtask line — sitting below the title — clips out before
    // the title does on the way down, and clips back in after it on the way
    // up. An earlier version gave fade its own lead/lag curve to try to
    // keep the whole row invisible until it was too squashed to look
    // clipped, but that only bounded the *row's* clip point, not the
    // metadata line's, which sits at a different fraction of the row's
    // height than the curves assumed — so the subtext still flashed in and
    // out out of sync with its own clip. Tying opacity to the identical
    // value as size instead guarantees the two can never disagree: whatever
    // fraction of the row's height is visible is exactly its opacity too,
    // for every part of the row, at every instant.
    _exitFade = _exitSize;

    // This row is the far half of a toggle the user just made: it is being
    // inserted where the task landed, so grow it in rather than letting the
    // section below it jump down by a full row in one frame.
    if (widget.animateIn) {
      _exitController.value = 1.0;
      _exitController.reverse();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_configuredCheckMotion) return;
    _configuredCheckMotion = true;
    final reducedMotion = VoyagerMotion.reduced(context);
    _animController.duration = reducedMotion
        ? VoyagerMotion.crossfade
        : const Duration(milliseconds: 200);
    // Reduced motion drops the pop-overshoot entirely, matching
    // VoyagerCheckbox's treatment of the same interaction.
    _checkScale = reducedMotion
        ? const AlwaysStoppedAnimation<double>(1.0)
        : TweenSequence<double>([
            TweenSequenceItem(
              tween: Tween(
                begin: 1.0,
                end: 1.25,
              ).chain(CurveTween(curve: Curves.easeOut)),
              weight: 45,
            ),
            TweenSequenceItem(
              tween: Tween(
                begin: 1.25,
                end: 1.0,
              ).chain(CurveTween(curve: Curves.easeOutBack)),
              weight: 55,
            ),
          ]).animate(
            CurvedAnimation(
              parent: _animController,
              curve: const Interval(0, 0.55, curve: Curves.linear),
            ),
          );
  }

  @override
  void didUpdateWidget(covariant _TaskRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    // This row collapsed for a toggle but survived the commit's rebuild rather
    // than being disposed (e.g. the completed section is hidden, or the toggle
    // didn't take). Un-collapse it so it isn't stranded at zero height. Gated on
    // isCompleted so an unrelated rebuild mid-collapse can't cut the animation
    // short — only a fully collapsed, superseded row is restored here. Also
    // skipped while forceCollapsed: that means it's deliberately still here
    // for one more frame (see _TodoPageState._lingeringActiveIds), not
    // stranded, and un-collapsing it now would be exactly the harmful
    // spring-back this check exists to prevent.
    if (_isShifting && _exitController.isCompleted && !widget.forceCollapsed) {
      _isShifting = false;
      _exitController.value = 0;
    }
    if (_animController.isAnimating) return;
    if (oldWidget.task.completed != widget.task.completed) {
      if (widget.task.completed) {
        _displayCompleted = true;
        _animController.value = 1.0;
      } else {
        _displayCompleted = false;
        _animController.value = 0.0;
      }
    }
  }

  @override
  void dispose() {
    widget.onMenuOpener(widget.task.id, _openMenu, mounted: false);
    _animController.dispose();
    _exitController.dispose();
    super.dispose();
  }

  Future<void> _handleToggle(bool? value) async {
    final target = value ?? false;
    // Every tap counts and the latest one wins: bump the generation so any
    // toggle already in flight bows out at its next checkpoint.
    final currentGen = ++_toggleGeneration;

    // A superseded toggle may have left the row mid-collapse. Restore it to full
    // height first so this toggle animates from a known state — and so a row can
    // never be stranded collapsed to nothing (and thus untappable) when taps
    // land faster than the animation.
    if (_isShifting) {
      _isShifting = false;
      _exitController.value = 0;
    }

    setState(() {
      _displayCompleted = target;
    });

    if (target) {
      _celebrate();
      await _animController.forward();
    } else {
      await _animController.reverse();
    }

    if (!mounted || _toggleGeneration != currentGen) return;

    // Only uncompleting needs this: its regrown row lands at the very top
    // of the active list, above wherever the user is scrolled. Completing's
    // regrown row lands in the completed section — after wherever the user
    // is looking at active tasks — so it never needs correction, the same
    // way completing the very top task never has. Armed before the shrink
    // starts, not after: by the time widget.onToggle's caller could arm it,
    // this row would already have played its shrink — though that part is
    // never explicitly corrected either way (see
    // _StableViewScrollPosition.applyContentDimensions).
    if (!target) {
      widget.onArmScrollStability();
    }

    // Shrink the row away in place first, in whichever section it's
    // currently in, before committing. Committing moves the task to the
    // other section on the very next build, so without this the rows left
    // behind would jump into the gap in a single frame instead of the gap
    // closing smoothly underneath a row that's already gone.
    //
    // Leave the row collapsed once this finishes. The commit rebuilds it
    // into the other section as a fresh State and disposes this one, so
    // restoring its height here is both unnecessary and harmful: it would
    // run in the frame before that rebuild lands, briefly re-expanding the
    // outgoing row to full height while the incoming row is already full
    // height — the whole list shudders down then up. A row that survives
    // the commit instead (its section is hidden, or the toggle didn't take)
    // is un-collapsed in didUpdateWidget.
    _isShifting = true;
    await _exitController.forward();
    if (!mounted || _toggleGeneration != currentGen) return;
    unawaited(widget.onToggle(target));
  }

  /// Fires a confetti burst from the checkbox's center to celebrate completing
  /// a task. Reuses the shared [ConfettiOverlay] engine so the effect floats
  /// above the list and survives the row animating away.
  void _celebrate() {
    playTaskCompleteSound(context);
    final box = _checkboxKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    ConfettiOverlay.burst(
      context,
      globalPosition: box.localToGlobal(box.size.center(Offset.zero)),
      effect: ConfettiEffect.taskComplete(
        widget.listColor == null
            ? Theme.of(context).colorScheme.primary
            : Color(widget.listColor!),
      ),
    );
  }

  /// The task's checkbox. Uses a custom visual (not Material [Checkbox]) so it
  /// can show an outline preview check while hovered, keep the completion pop
  /// animation, and not occlude the row-wide hover highlight.
  Widget _buildCheckbox(Color? listColor) {
    final theme = Theme.of(context);
    final accent = listColor ?? theme.colorScheme.primary;
    final box = MouseRegion(
      // opaque:false so the row-wide InkWell hover keeps showing while the
      // pointer is over the checkbox.
      opaque: false,
      cursor: SystemMouseCursors.click,
      onEnter: (_) {
        if (!_checkHovered) setState(() => _checkHovered = true);
      },
      onExit: (_) {
        if (_checkHovered) setState(() => _checkHovered = false);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => unawaited(_handleToggle(!_displayCompleted)),
        child: Padding(
          key: _checkboxKey,
          padding: EdgeInsets.all(context.isCompactWidth ? 8 : 10),
          child: AnimatedBuilder(
            animation: _animController,
            builder: (context, _) => Transform.scale(
              scale: _checkScale.value,
              child: _checkboxVisual(
                theme: theme,
                accent: accent,
                progress: _animController.value,
                hovered: _checkHovered,
              ),
            ),
          ),
        ),
      ),
    );
    return Semantics(
      container: true,
      checked: _displayCompleted,
      label: widget.task.title,
      child: box,
    );
  }

  Widget _checkboxVisual({
    required ThemeData theme,
    required Color accent,
    required double progress,
    required bool hovered,
  }) {
    final p = progress.clamp(0.0, 1.0);
    final borderRest = theme.colorScheme.onSurface.withValues(alpha: 0.5);
    // Show a faint preview check on hover; once completing, the check tracks the
    // fill so there's no flicker. The box itself is only colored by [p].
    final checkOpacity = hovered ? (p < 0.5 ? 0.5 : p) : p;
    return Container(
      width: 20,
      height: 20,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: accent.withValues(alpha: p),
        borderRadius: BorderRadius.circular(2),
        border: Border.all(
          color: Color.lerp(borderRest, accent, p)!,
          width: 1.5,
        ),
      ),
      child: Opacity(
        opacity: checkOpacity,
        child: CustomPaint(
          size: const Size(14, 14),
          painter: _CheckMarkPainter(
            color: Color.lerp(accent, onColorLabel(accent), p)!,
          ),
        ),
      ),
    );
  }

  /// The star toggle. A plain tappable icon (not [IconButton]) so its mouse
  /// region doesn't punch a hole in the row-wide hover highlight.
  Widget _buildStar(Color? listColor) {
    final starred = widget.task.starred;
    final star = MouseRegion(
      opaque: false,
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onStar,
        child: Padding(
          padding: EdgeInsets.all(context.isCompactWidth ? 6 : 8),
          child: Icon(
            starred ? PhosphorIconsFill.star : PhosphorIconsRegular.star,
            size: context.isCompactWidth ? 20 : 24,
            color: starred
                ? (listColor ?? Theme.of(context).colorScheme.primary)
                : null,
          ),
        ),
      ),
    );
    return Semantics(
      container: true,
      button: true,
      label: starred ? 'Unstar' : 'Star',
      child: star,
    );
  }

  String? _formatDue(TodoTask task) {
    final dueDate = task.dueDate;
    if (dueDate == null) return null;
    final local = dueDate.toLocal();
    if (!task.dueHasTime) return DateFormat.MMMd().format(local);
    return '${DateFormat.MMMd().format(local)} · ${formatTime12Hour(dueDate)}';
  }

  bool _isDueDatePast(TodoTask task) {
    final local = task.dueDate!.toLocal();
    final now = DateTime.now();
    if (!task.dueHasTime) {
      return DateUtils.dateOnly(local).isBefore(DateUtils.dateOnly(now));
    }
    return local.isBefore(now);
  }

  List<ContextMenuItem> _buildContextMenuItems(Color? listColor) {
    final task = widget.task;
    final theme = Theme.of(context);
    final accent = listColor ?? theme.colorScheme.primary;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = DateTime(now.year, now.month, now.day + 1);

    return [
      ContextMenuItem(
        label: task.starred ? 'Unstar' : 'Star',
        icon: task.starred ? PhosphorIconsFill.star : PhosphorIconsRegular.star,
        onTap: widget.onStar,
      ),
      ContextMenuItem(
        label: task.completed ? 'Mark as incomplete' : 'Mark as completed',
        icon: task.completed
            ? PhosphorIconsRegular.arrowCounterClockwise
            : PhosphorIconsRegular.checkCircle,
        onTap: () => unawaited(_handleToggle(!task.completed)),
      ),
      if (widget.onMoveToBottom case final onMoveToBottom?)
        ContextMenuItem(
          label: 'Send to bottom',
          icon: PhosphorIconsRegular.arrowDown,
          onTap: onMoveToBottom,
        ),
      ContextMenuItem(
        label: 'Due today',
        icon: PhosphorIconsRegular.calendarDot,
        onTap: () => widget.onSetDueDate((dateTime: today, hasTime: false)),
      ),
      ContextMenuItem(
        label: 'Due tomorrow',
        icon: PhosphorIconsRegular.calendarPlus,
        onTap: () => widget.onSetDueDate((dateTime: tomorrow, hasTime: false)),
      ),
      ContextMenuItem(
        label: 'Pick a date',
        icon: PhosphorIconsRegular.calendarBlank,
        onTap: _openDatePicker,
      ),
      if (task.dueDate != null)
        ContextMenuItem(
          label: 'Reset due date',
          icon: PhosphorIconsRegular.calendarX,
          onTap: widget.onClearDueDate,
        ),
      if (widget.lists.isNotEmpty)
        ContextMenuItem(
          label: 'Move task to',
          icon: PhosphorIconsRegular.folder,
          children: [
            for (final list in widget.lists)
              ContextMenuItem(
                label: list.name,
                leading: JournalBookmarkFlag(
                  colorValue:
                      list.colorValue ?? theme.colorScheme.primary.toARGB32(),
                  size: 14,
                ),
                trailing: list.id == task.listId
                    ? Icon(PhosphorIconsRegular.check, size: 16, color: accent)
                    : null,
                onTap: list.id == task.listId
                    ? null
                    : () => widget.onMoveToList(list.id),
              ),
          ],
        ),
      ContextMenuItem(
        label: 'Delete task',
        icon: PhosphorIconsRegular.trash,
        isDestructive: true,
        onTap: () => unawaited(widget.onDelete()),
      ),
    ];
  }

  /// Opens the same date/time picker the edit panel uses (date-only by default;
  /// a time is only attached if the user touches the time field).
  Future<void> _openDatePicker() async {
    final task = widget.task;
    final listColor = widget.listColor == null
        ? null
        : Color(widget.listColor!);
    final hasTime = task.dueDate != null && task.dueHasTime;
    final initialDt = task.dueDate != null && hasTime
        ? task.dueDate!.toLocal()
        : (task.dueDate != null
              ? task.dueDate!.toLocal().copyWith(hour: 12, minute: 0)
              : DateTime.now());

    final picked = await showContextualPopover<DateTimePick>(
      context: context,
      buttonContext: context,
      width: kDateTimeSelectorPopoverSize.width,
      height: kDateTimeSelectorPopoverSize.height,
      accentColor: listColor,
      builder: (ctx) => DateTimeSelectorPopover(
        initialDateTime: initialDt,
        accentColor: listColor,
        optionalTime: true,
        initialHasTime: hasTime,
      ),
    );
    if (picked == null || !mounted) return;
    widget.onSetDueDate(picked);
  }

  @override
  Widget build(BuildContext context) {
    _noteRowBuild();
    final dueLabel = _formatDue(widget.task);
    final dueDatePast =
        widget.task.dueDate != null && _isDueDatePast(widget.task);
    final listColor = widget.listColor == null
        ? null
        : Color(widget.listColor!);
    final strikeColor = Theme.of(
      context,
    ).colorScheme.onSurface.withValues(alpha: 0.55);
    final compact = context.isCompactWidth;
    return SizeTransition(
      sizeFactor: _exitSize,
      alignment: AlignmentDirectional.topStart,
      child: FadeTransition(
        opacity: _exitFade,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: MouseRegion(
            onEnter: (_) => widget.onHoverChanged(true),
            onExit: (_) => widget.onHoverChanged(false),
            child: ContextMenuRegion(
              key: _menuKey,
              itemsBuilder: () => _buildContextMenuItems(listColor),
              child: _RowHoverSurface(
                taskId: widget.task.id,
                hoveredTaskId: widget.hoveredTaskId,
                selected: widget.isSelected,
                isActiveMatch: widget.isActiveMatch,
                accentColor: listColor ?? Theme.of(context).colorScheme.primary,
                child: InkWell(
                  onTap: widget.onEdit,
                  borderRadius: BorderRadius.circular(14),
                  // The hover tint is painted by _RowHoverSurface above (from
                  // _TodoPageState._setRowHovered) instead of this InkWell's
                  // own ephemeral hover state, so it survives this row's
                  // Element being torn down and recreated whenever a
                  // completion shifts its index in the active list's
                  // SliverReorderableList — see the KNOWN LIMITATION comment
                  // where that list is built. Left as its own overlay here,
                  // this would blink off and back on for a frame every time
                  // that happens, even though the pointer never moved.
                  hoverColor: Colors.transparent,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Padding(
                        padding: EdgeInsets.only(left: compact ? 4 : 8),
                        child: _buildCheckbox(listColor),
                      ),
                      Expanded(
                        child: Padding(
                          // A phone row gives its width to the title.
                          padding: EdgeInsets.symmetric(
                            vertical: compact ? 8 : 10,
                            horizontal: compact ? 6 : 12,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  AnimatedDefaultTextStyle(
                                    duration: const Duration(milliseconds: 180),
                                    curve: Curves.easeOut,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyLarge!
                                        .copyWith(
                                          color: _displayCompleted
                                              ? strikeColor
                                              : null,
                                          decoration: _displayCompleted
                                              ? TextDecoration.lineThrough
                                              : null,
                                        ),
                                    // Style comes from the
                                    // AnimatedDefaultTextStyle above, so the
                                    // strike-through and fade a completion
                                    // animates still apply to every span.
                                    child: keywordHighlightedText(
                                      widget.task.title,
                                      keywords: widget.searchKeywords,
                                      highlightColor:
                                          (listColor ??
                                                  Theme.of(
                                                    context,
                                                  ).colorScheme.primary)
                                              .withValues(alpha: 0.28),
                                    ),
                                  ),
                                ],
                              ),
                              Builder(
                                builder: (context) {
                                  final metadataColor = Theme.of(context)
                                      .colorScheme
                                      .onSurface
                                      .withValues(alpha: 0.72);
                                  final overdueColor = Theme.of(
                                    context,
                                  ).colorScheme.error;
                                  final textStyle =
                                      Theme.of(
                                        context,
                                      ).textTheme.labelSmall?.copyWith(
                                        fontSize: 10,
                                        color: metadataColor,
                                      ) ??
                                      TextStyle(
                                        fontSize: 10,
                                        color: metadataColor,
                                      );

                                  // Stable metadata: never depends on the Future.
                                  final stableWidgets = <Widget>[];
                                  final listBadgeName = widget.listBadgeName;
                                  if (listBadgeName != null) {
                                    stableWidgets.add(
                                      Text(
                                        shortDestinationName(listBadgeName),
                                        style: TextStyle(
                                          color:
                                              listColor ??
                                              Theme.of(
                                                context,
                                              ).colorScheme.primary,
                                        ),
                                      ),
                                    );
                                  }
                                  if (dueLabel != null) {
                                    if (stableWidgets.isNotEmpty) {
                                      stableWidgets.add(const Text(' · '));
                                    }
                                    stableWidgets.add(
                                      Text(
                                        dueLabel,
                                        style: dueDatePast
                                            ? TextStyle(color: overdueColor)
                                            : null,
                                      ),
                                    );
                                  }
                                  final hasNotes =
                                      widget.task.notes?.trim().isNotEmpty ==
                                      true;
                                  if (hasNotes) {
                                    if (stableWidgets.isNotEmpty) {
                                      stableWidgets.add(const Text(' · '));
                                    }
                                    stableWidgets.add(
                                      Icon(
                                        PhosphorIconsRegular.note,
                                        size: 10,
                                        color: metadataColor,
                                      ),
                                    );
                                  }

                                  // The whole metadata line is built from
                                  // the subtask Future, because two of the
                                  // three separators depend on whether the
                                  // count rendered. The builder still runs on
                                  // the first frame, so a pending Future
                                  // never hides the stable widgets — it just
                                  // leaves the count out until it resolves.
                                  return FutureBuilder(
                                    future: widget.subtaskStats,
                                    initialData: widget.subtaskStatsData,
                                    builder: (context, snapshot) {
                                      if (snapshot.hasData) {
                                        _cachedStats = snapshot.data;
                                      }
                                      final stats = snapshot.hasData
                                          ? snapshot.data
                                          : _cachedStats;
                                      final hasSubtasks =
                                          stats != null && stats.total > 0;

                                      // Ordered time · notes · subtasks ·
                                      // images.
                                      final parts = <Widget>[
                                        ...stableWidgets,
                                        if (hasSubtasks) ...[
                                          if (stableWidgets.isNotEmpty)
                                            const Text(' · '),
                                          Text(
                                            '${stats.completed} | ${stats.total}',
                                          ),
                                        ],
                                        if (widget.hasImages) ...[
                                          if (stableWidgets.isNotEmpty ||
                                              hasSubtasks)
                                            const Text(' · '),
                                          Icon(
                                            PhosphorIconsRegular.image,
                                            size: 10,
                                            color: metadataColor,
                                          ),
                                        ],
                                      ];
                                      if (parts.isEmpty) {
                                        return const SizedBox.shrink();
                                      }

                                      return Padding(
                                        padding: const EdgeInsets.only(top: 2),
                                        child: DefaultTextStyle(
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: textStyle,
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: parts,
                                          ),
                                        ),
                                      );
                                    },
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                      _buildStar(listColor),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The rounded surface a task row sits on, and the only part of the row whose
/// appearance depends on hover.
///
/// It listens to the page-wide "which row is hovered" notifier directly and
/// rebuilds itself only when *this* row's answer flips, so crossing a row
/// costs two of these tiny rebuilds instead of one rebuild of the whole page.
/// [child] is passed in already-built and handed straight back through, so the
/// row's actual contents — checkbox, title, metadata, star — are never
/// rebuilt by a hover at all.
///
/// A ValueListenableBuilder would be the obvious spelling, but it rebuilds on
/// every notification, which here means every mounted row reacting to a change
/// that concerns two of them.
class _RowHoverSurface extends StatefulWidget {
  const _RowHoverSurface({
    required this.taskId,
    required this.hoveredTaskId,
    required this.selected,
    required this.isActiveMatch,
    required this.accentColor,
    required this.child,
  });

  final String taskId;
  final ValueListenable<String?> hoveredTaskId;
  final bool selected;

  /// The list-search match Enter is sitting on (see [_TaskRow.isActiveMatch]).
  final bool isActiveMatch;

  /// The task's list colour, which outlines the row the edit panel is open
  /// on. Only read when [selected].
  final Color accentColor;
  final Widget child;

  @override
  State<_RowHoverSurface> createState() => _RowHoverSurfaceState();
}

class _RowHoverSurfaceState extends State<_RowHoverSurface> {
  late bool _hovered;

  @override
  void initState() {
    super.initState();
    // Read rather than assume false: this row's Element may have just been
    // recreated under a stationary cursor (see _TaskRow.hoveredTaskId), in
    // which case it is already the hovered one and must paint that way on its
    // very first frame.
    _hovered = widget.hoveredTaskId.value == widget.taskId;
    widget.hoveredTaskId.addListener(_onHoverChanged);
  }

  @override
  void didUpdateWidget(covariant _RowHoverSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.hoveredTaskId != widget.hoveredTaskId) {
      oldWidget.hoveredTaskId.removeListener(_onHoverChanged);
      widget.hoveredTaskId.addListener(_onHoverChanged);
    }
    if (oldWidget.taskId != widget.taskId) {
      _hovered = widget.hoveredTaskId.value == widget.taskId;
    }
  }

  @override
  void dispose() {
    widget.hoveredTaskId.removeListener(_onHoverChanged);
    super.dispose();
  }

  void _onHoverChanged() {
    final hovered = widget.hoveredTaskId.value == widget.taskId;
    if (hovered == _hovered) return;
    setState(() => _hovered = hovered);
  }

  @override
  Widget build(BuildContext context) {
    final base = VoyagerListItemSurface.decoration(
      context,
      selected: widget.selected,
      hovered: _hovered,
      borderRadius: 14,
    );
    // The row the panel is open on is outlined in its list's colour rather
    // than the neutral focus one, so the link between the two is the same
    // accent the rest of the row already carries.
    var decoration = widget.selected
        ? base.copyWith(
            border: Border.all(
              color: widget.accentColor.withValues(alpha: 0.7),
            ),
          )
        : base;
    // The active search match is *filled* with the accent as well as ringed
    // by it — the outline alone is what "open in the panel" already means,
    // and the two can be true of the same row at once. Width stays at one
    // pixel: a BoxDecoration's border insets its child, so a thicker ring
    // would nudge every row's contents as the match moved.
    if (widget.isActiveMatch) {
      decoration = decoration.copyWith(
        color: Color.alphaBlend(
          widget.accentColor.withValues(alpha: 0.14),
          decoration.color ?? Colors.transparent,
        ),
        border: Border.all(
          color: widget.accentColor.withValues(
            alpha: widget.selected ? 0.7 : 0.55,
          ),
        ),
      );
    }
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOut,
      decoration: decoration,
      child: widget.child,
    );
  }
}

/// Draws the same checkmark shape Material's [Checkbox] uses — the classic
/// three-point polyline (start → mid → end) at the same relative positions and
/// 2px stroke — so the custom checkbox reads identically to the stock one.
class _CheckMarkPainter extends CustomPainter {
  _CheckMarkPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;
    final start = Offset(w * 0.15, w * 0.45);
    final mid = Offset(w * 0.4, w * 0.7);
    final end = Offset(w * 0.85, w * 0.25);
    final path = Path()
      ..moveTo(start.dx, start.dy)
      ..lineTo(mid.dx, mid.dy)
      ..lineTo(end.dx, end.dy);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _CheckMarkPainter oldDelegate) =>
      oldDelegate.color != color;
}
