import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/layout/window_size_class.dart';
import 'package:voyager/core/platform/platform_info.dart';
import 'package:voyager/core/text/list_text_editing.dart';
import 'package:voyager/core/vim/vim_text_scope.dart';
import 'package:voyager/core/vim/vim_enabled_scope.dart';
import 'package:voyager/core/text/prose_text_span.dart';
import 'package:voyager/core/media/widgets/media_drop_target.dart';
import 'package:voyager/core/media/widgets/media_fan_stack.dart';
import 'package:voyager/core/media/widgets/media_paste_scope.dart';
import 'package:voyager/core/widgets/confirm_dialog.dart';
import 'package:voyager/core/widgets/context_menu.dart';
import 'package:voyager/features/journal/journal_entry_actions.dart';
import 'package:voyager/core/utils/time_format.dart';
import 'package:intl/intl.dart';
import 'package:voyager/core/widgets/contextual_popover.dart';
import 'package:voyager/core/widgets/ctrl_enter_to_submit_scope.dart';
import 'package:voyager/core/widgets/datetime_selector_popover.dart';
import 'package:voyager/core/widgets/journal_color_flag.dart';
import 'package:voyager/core/widgets/scope_switcher.dart';
import 'package:voyager/core/widgets/selector_pill.dart';
import 'package:voyager/core/widgets/enter_to_submit_scope.dart';
import 'package:voyager/core/widgets/glass_button.dart';
import 'package:voyager/core/widgets/keep_alive_scroll.dart';
import 'package:voyager/core/widgets/labeled_text_field.dart';
import 'package:voyager/core/widgets/mood_gradient_slider.dart';
import 'package:voyager/core/widgets/search_highlight_text.dart';
import 'package:voyager/core/widgets/tag_highlighted_text_field.dart';
import 'package:voyager/core/widgets/voyager_dialog.dart';
import 'package:voyager/core/widgets/voyager_menu_catalog.dart';
import 'package:voyager/core/widgets/weather_icon.dart';
import 'package:voyager/domain/models/dream_models.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/domain/models/journal_models.dart';
import 'package:voyager/features/dream_journal/dream_journal_page.dart';
import 'package:voyager/features/dream_journal/dream_sticky_note.dart';
import 'package:voyager/features/gaia/companion/gaia_controller.dart'
    show gaiaPlainSnippet;
import 'package:voyager/features/gaia/page/gaia_providers.dart';
import 'package:voyager/features/gaia/page/gaia_remote_chat.dart';
import 'package:voyager/features/journal/journal_entry_delete.dart';
import 'package:voyager/features/search/dream_search.dart';
import 'package:voyager/features/search/search_dream_save_helper.dart';
import 'package:voyager/core/soft_delete/soft_delete_toast.dart';
import 'package:voyager/core/utils/ids.dart';
import 'package:voyager/core/utils/keyboard_focus_utils.dart';
import 'package:voyager/core/sync/firestore_collections.dart';
import 'package:voyager/core/sync/remote_sync_service.dart';
import 'package:voyager/core/sync/journal_write_coordinator.dart';
import 'package:voyager/domain/repositories/repositories.dart';
import 'package:voyager/domain/services/search_service.dart';
import 'package:voyager/features/search/search_entry_save_helper.dart';
import 'package:voyager/features/shell/shell_page_storage_keys.dart';
import 'package:voyager/core/sync/pending_flush_registry.dart';
import 'package:voyager/core/tags/tag_suggestions.dart';
import 'package:voyager/core/theme/voyager_menu_theme.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/widgets/voyager_scroll_view.dart';
import 'package:voyager/core/widgets/voyager_toast.dart';

class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key});

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  final _queryController = TextEditingController();
  final _queryFocusNode = FocusNode();
  final _resultsController = ScrollController();

  /// Set while a Gaia chat opened from the results is up: the page coming
  /// back on screen after it is no arrival, so focus stays as it was left.
  bool _backFromChat = false;

  final Map<String, JournalEntry> _localUpdates = {};

  /// Entries deleted from the search results this session, hidden immediately
  /// so the list doesn't wait for the provider to refresh.
  final Set<String> _deletedIds = {};

  /// Bumped by every mutation of [_localUpdates] or [_deletedIds], so the
  /// folded-text cache can tell a merged list apart from the previous one
  /// without comparing its contents.
  int _localRevision = 0;

  /// The query the results are actually computed from. Trails the controller
  /// by [_queryDebounceDelay] so a burst of keystrokes costs one pass over the
  /// corpus rather than one per character.
  String _activeQuery = '';
  Timer? _queryDebounce;
  static const _queryDebounceDelay = Duration(milliseconds: 150);

  /// `entry.id -> SearchService.foldEntry`, rebuilt only when the merged list
  /// changes. Folding per keystroke allocated a full-body concat and a
  /// full-body lowercase for every entry in the database — the dominant cost
  /// of typing in this field, all of it on the UI isolate.
  final Map<String, String> _haystack = {};
  List<JournalEntry>? _haystackEntries;
  int _haystackRevision = -1;

  /// Whether the query field is searching dreams rather than journal entries.
  /// Entered by typing [dreamSearchCommand], left through the scope chip, Esc,
  /// or Backspace on an empty query.
  bool _dreamScope = false;

  /// Whether the query field is searching Gaia's chat messages, entered by
  /// typing [_gaiaSearchCommand] and left the same ways as the dream scope
  /// (GAIA_HLD.md §17, BUG-615).
  bool _gaiaScope = false;

  /// [_localUpdates] and [_deletedIds] for the dream scope, pruned the same
  /// way by [_mergeAndPruneDreams]. Its own list needs its own ScrollPosition
  /// too: the two result sets are unrelated, so an offset from one must not
  /// carry into the other.
  final Map<String, DreamEntry> _dreamUpdates = {};
  final Set<String> _deletedDreamIds = {};
  final _dreamResultsController = ScrollController();

  /// `dream.id -> (the row it was folded from, dreamSearchCorpus)`. A row the
  /// provider hands back unchanged is the same object, so its fold is reused;
  /// a refreshed or edited one is folded again.
  var _dreamFolded = <String, (DreamEntry, String)>{};

  /// Whether a Vim session owns the query field, and with it Escape.
  ///
  /// Read here rather than in [_handleQueryKey]: `VimEnabledScope.of`
  /// registers an inherited dependency, and that callback runs from a key
  /// dispatch rather than a build — the same reason the Todo page reads
  /// [TickerMode] through its notifier.
  bool _vimOwnsEscape = false;

  /// Whether this shell branch was the visible one at the last dependency
  /// change, so arriving on the page can be told apart from staying on it.
  bool _onScreen = false;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleFindShortcut);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _vimOwnsEscape = VimEnabledScope.of(context);
    // Every shell branch stays mounted, so arriving is a TickerMode flip. The
    // query field is the page's only control: without this, what the user
    // typed on arrival went nowhere until they clicked it (BUG-088).
    final onScreen = TickerMode.valuesOf(context).enabled;
    if (onScreen && !_onScreen && !_backFromChat) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _isForeground()) _queryFocusNode.requestFocus();
      });
    }
    _onScreen = onScreen;
  }

  /// Whether this page is the one the keyboard belongs to: its branch is the
  /// visible one and nothing (dialog, popover) is open over it — the To-Do
  /// page's check.
  bool _isForeground() {
    if (!subtreeIsVisible(context)) return false;
    return !(Navigator.maybeOf(context, rootNavigator: true)?.canPop() ??
        false);
  }

  /// Ctrl+F / Cmd+F focuses the query and selects it, as on To-Do and
  /// Finance. A [HardwareKeyboard] handler for their reason: it has to fire
  /// whatever holds focus, including nothing.
  bool _handleFindShortcut(KeyEvent event) {
    if (!mounted) return false;
    if (event is! KeyDownEvent) return false;
    if (event.logicalKey != LogicalKeyboardKey.keyF) return false;
    final keyboard = HardwareKeyboard.instance;
    if (!keyboard.isControlPressed && !keyboard.isMetaPressed) return false;
    if (!_isForeground()) return false;
    _queryFocusNode.requestFocus();
    _queryController.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _queryController.text.length,
    );
    return true;
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleFindShortcut);
    _queryDebounce?.cancel();
    _queryController.dispose();
    _queryFocusNode.dispose();
    _resultsController.dispose();
    _dreamResultsController.dispose();
    super.dispose();
  }

  /// Switches the field to dreams, carrying whatever followed the command over
  /// as the query — the same handoff the Todo composer's `/search` performs.
  ///
  /// Applied immediately rather than through [_queryDebounce]: the command
  /// text leaving the field is the user's confirmation that it was recognised,
  /// and a debounced apply would leave `/dream` on screen for a frame first.
  void _enterDreamScope(String query) {
    _queryDebounce?.cancel();
    _queryController.value = TextEditingValue(
      text: query,
      selection: TextSelection.collapsed(offset: query.length),
    );
    setState(() {
      _dreamScope = true;
      _activeQuery = query;
    });
    if (_resultsController.hasClients) _resultsController.jumpTo(0);
  }

  void _enterGaiaScope(String query) {
    _queryDebounce?.cancel();
    _queryController.value = TextEditingValue(
      text: query,
      selection: TextSelection.collapsed(offset: query.length),
    );
    setState(() {
      _gaiaScope = true;
      _activeQuery = query;
    });
  }

  void _exitScope() {
    _queryDebounce?.cancel();
    _queryController.clear();
    setState(() {
      _dreamScope = false;
      _gaiaScope = false;
      _activeQuery = '';
    });
    if (_dreamResultsController.hasClients) _dreamResultsController.jumpTo(0);
    _queryFocusNode.requestFocus();
  }

  /// Escape and a Backspace on an empty query both leave the dream scope —
  /// the chip is the only thing left to delete at that point, so Backspace
  /// deleting it is what the field already looks like it would do.
  ///
  /// Escape is given up entirely while Vim is on. This callback is installed
  /// through `TagHighlightedTextField.onKeyEvent`, which lands in the focus
  /// node's slot — and [VimTextScope] deliberately sits *above* the field so
  /// that slot stays free, so claiming Escape here takes it before Vim ever
  /// sees it. That breaks the invariant Vim is written around: Escape leaves
  /// Insert and never leaves the field. Backspace is still taken, because the
  /// query is empty by then and Normal mode's `h` has nothing to move over;
  /// it and the chip's own button are the exits a Vim user is left with.
  KeyEventResult _handleQueryKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || !(_dreamScope || _gaiaScope)) {
      return KeyEventResult.ignored;
    }
    if ((event.logicalKey == LogicalKeyboardKey.escape && !_vimOwnsEscape) ||
        (event.logicalKey == LogicalKeyboardKey.backspace &&
            _queryController.text.isEmpty)) {
      _exitScope();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _onQueryChanged(String value) {
    if (!_dreamScope && !_gaiaScope) {
      final handoff = dreamSearchCommandQuery(value);
      if (handoff != null) {
        _enterDreamScope(handoff);
        return;
      }
      if (_gaiaSearchCommandPattern.hasMatch(value)) {
        _enterGaiaScope(value.substring(_gaiaSearchCommand.length).trimLeft());
        return;
      }
    }
    _queryDebounce?.cancel();
    _queryDebounce = Timer(_queryDebounceDelay, () {
      if (!mounted) return;
      setState(() => _activeQuery = _queryController.text);
      // One ScrollPosition is shared across every result set (the list is kept
      // alive under a constant PageStorageKey), so without this a deep offset
      // from a narrow result set survives into the next one — clearing the
      // query lands the user somewhere arbitrary in the full list instead of
      // at the best matches.
      final results = _dreamScope
          ? _dreamResultsController
          : _resultsController;
      if (results.hasClients) results.jumpTo(0);
    });
  }

  /// The app-scoped invalidator, so every journal entry provider is refreshed
  /// rather than the three this page used to name. `allJournalEntriesProvider`
  /// and `journalAllEntryIdsProvider` were missing, and both are keepAlive:
  /// `tagPoolProvider` folds over the former, so a `#tag` created here never
  /// entered the completion pool — including in this page's own query field —
  /// and the analytics page kept showing entries deleted from Search.
  void _invalidateEntryCaches() =>
      ref.read(journalEntryCacheInvalidatorProvider)();

  /// Drops the optimistic state the provider data has caught up with, then
  /// applies what's left.
  ///
  /// Neither collection used to be pruned and this page never unmounts — it is
  /// a shell branch root — so `_localUpdates` retained a full body per entry
  /// edited all session, and `_deletedIds` was a permanent hide-list: a delete
  /// undone by a pull or a trash restore stayed invisible in Search until the
  /// app restarted.
  List<JournalEntry> _mergeAndPrune(List<JournalEntry> entries) {
    final entryIndex = {for (final e in entries) e.id: e};
    final before = _localUpdates.length + _deletedIds.length;
    _localUpdates.removeWhere((id, local) {
      final live = entryIndex[id];
      return live == null ||
          live.version > local.version ||
          (live.version == local.version &&
              !live.updatedAt.isBefore(local.updatedAt));
    });
    // Retires the optimistic hide once the delete has actually landed — i.e.
    // once the provider itself stops returning the id.
    _deletedIds.removeWhere((id) => !entryIndex.containsKey(id));
    if (_localUpdates.length + _deletedIds.length != before) _localRevision++;

    // Every survivor of the prune is strictly newer than the row beside it, so
    // the merge is just a lookup.
    return [
      for (final e in entries)
        if (!_deletedIds.contains(e.id)) _localUpdates[e.id] ?? e,
    ];
  }

  /// [_mergeAndPrune] for the dream scope.
  ///
  /// No revision counter beside it: nothing here is cached against the merged
  /// list, so a change only has to reach the next build — which the setState
  /// that mutated either collection already does.
  List<DreamEntry> _mergeAndPruneDreams(List<DreamEntry> entries) {
    final entryIndex = {for (final e in entries) e.id: e};
    _dreamUpdates.removeWhere((id, local) {
      final live = entryIndex[id];
      return live == null ||
          live.version > local.version ||
          (live.version == local.version &&
              !live.updatedAt.isBefore(local.updatedAt));
    });
    _deletedDreamIds.removeWhere((id) => !entryIndex.containsKey(id));

    return [
      for (final e in entries)
        if (!_deletedDreamIds.contains(e.id)) _dreamUpdates[e.id] ?? e,
    ];
  }

  /// [dreamSearchCorpus] for every dream in [merged], from [_dreamFolded]
  /// where the row is unchanged.
  Map<String, String> _dreamFoldedText(List<DreamEntry> merged) {
    final next = <String, (DreamEntry, String)>{};
    for (final dream in merged) {
      final cached = _dreamFolded[dream.id];
      next[dream.id] = cached != null && identical(cached.$1, dream)
          ? cached
          : (dream, dreamSearchCorpus(dream));
    }
    _dreamFolded = next;
    return {for (final e in next.entries) e.key: e.value.$2};
  }

  Map<String, String> _foldedText(
    List<JournalEntry> source,
    List<JournalEntry> merged,
  ) {
    if (identical(_haystackEntries, source) &&
        _haystackRevision == _localRevision) {
      return _haystack;
    }
    _haystack
      ..clear()
      ..addEntries(
        merged.map((e) => MapEntry(e.id, SearchService.foldEntry(e))),
      );
    _haystackEntries = source;
    _haystackRevision = _localRevision;
    return _haystack;
  }

  void _reportActionFailure(
    Object error,
    StackTrace stackTrace,
    String what,
    String message,
  ) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stackTrace,
        library: 'SearchPage',
        context: ErrorDescription(what),
      ),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _deleteEntry(JournalEntry entry) async {
    // Captured while this widget is certainly mounted: the toast that offers
    // the undo outlives the row it deleted, and a `WidgetRef` would not.
    final container = ProviderScope.containerOf(context, listen: false);
    final overlay = Overlay.of(context, rootOverlay: true);

    final confirmed = await showConfirmDialog(
      context,
      title: 'Delete entry?',
      message: 'This entry will be moved to trash.',
    );
    if (!confirmed || !mounted) return;
    final JournalEntryDeletion? deletion;
    try {
      // Shared with the Journal page, which deletes the same rows — see
      // [softDeleteJournalEntry]. It settles and cancels this entry's pending
      // save itself, so an in-flight one can no longer land after the tombstone
      // and republish the entry as live; waiting on the upload here did the
      // same job, but hung whenever the server was unreachable.
      deletion = await softDeleteJournalEntry(container, entry.id);
    } catch (error, stackTrace) {
      // Never hide a row that still exists: the confirm dialog has already
      // closed, and leaving the row in place with nothing said reads as "the
      // delete was rejected".
      _reportActionFailure(
        error,
        stackTrace,
        'while deleting entry from Search',
        'Could not delete entry.',
      );
      return;
    }
    if (!mounted) return;
    setState(() {
      _deletedIds.add(entry.id);
      _localUpdates.remove(entry.id);
      _localRevision++;
    });
    _invalidateEntryCaches();
    if (deletion == null) return;
    showSoftDeleteUndoToast(
      overlay: overlay,
      message: deletedMessage(entry.title, fallback: 'entry'),
      restore: () => _undoEntryDelete(container, deletion!),
    );
  }

  /// Brings back an entry the toast's Undo was pressed for.
  ///
  /// The database restore is only half of it: this page hides a deleted row
  /// through [_deletedIds] rather than waiting on a provider refresh, and that
  /// hide would outlive the restore — leaving the entry back on disk but still
  /// missing from the results.
  Future<void> _undoEntryDelete(
    ProviderContainer container,
    JournalEntryDeletion deletion,
  ) async {
    // In a `finally` because the hide has to go however the restore ended —
    // otherwise a throw part-way through leaves the entry back on disk and
    // still missing from the results. Cleared unconditionally the list
    // re-derives either way: back if the write landed, still gone if it did
    // not.
    try {
      await restoreJournalEntry(container, deletion);
    } finally {
      if (mounted) {
        setState(() {
          _deletedIds.remove(deletion.entry.id);
          _localRevision++;
        });
        _invalidateEntryCaches();
      }
    }
  }

  Future<void> _changeEntryJournal(
    JournalEntry entry,
    List<Journal> journals,
  ) async {
    final targetJournalId = await showMoveToJournalDialog(
      context,
      journals: journals,
      currentJournalId: entry.journalId,
    );
    if (targetJournalId == null ||
        targetJournalId == entry.journalId ||
        !mounted) {
      return;
    }
    // Through the coordinator rather than a bare read-modify-write: it
    // serialises writes per document, and outside that queue this interleaved
    // freely with an in-flight save for the same entry — the save had already
    // re-read its baseline, so its write carried the old journalId and the
    // move was silently lost at a version that then looked authoritative.
    // Easy to hit, since the dialog's Save and Enter both fire the save and
    // pop immediately.
    final coordinator = ref.read(journalWriteCoordinatorProvider);
    JournalEntry? moved;
    try {
      await coordinator.saveEntry(
        entryId: entry.id,
        bumpVersion: true,
        applyDelta: (base) =>
            base.copyWith(journalId: targetJournalId, bumpVersion: false),
        onSuccess: (saved) => moved = saved,
      );
    } catch (error, stackTrace) {
      _reportActionFailure(
        error,
        stackTrace,
        'while moving an entry to another journal from Search',
        'Could not move entry.',
      );
      return;
    }
    final saved = moved;
    if (saved == null || !mounted) return;
    ref.read(remoteSyncServiceProvider).pushJournalEntryNow(saved);
    setState(() {
      _localUpdates[saved.id] = saved;
      _localRevision++;
    });
    _invalidateEntryCaches();
  }

  /// [_deleteEntry] for a dream.
  ///
  /// Written out here rather than shared with the Dream Journal page's own
  /// delete: that one is bound up with the page's selection, its pending "New
  /// dream" row and its editor flushes, none of which exist here. What is
  /// shared is the part that has to be exact — soft-delete, re-read, push the
  /// tombstone the delete actually produced.
  Future<void> _deleteDream(DreamEntry entry) async {
    // Captured while this widget is certainly mounted: the toast that offers
    // the undo outlives the row it deleted, and a `WidgetRef` would not.
    final container = ProviderScope.containerOf(context, listen: false);
    final overlay = Overlay.of(context, rootOverlay: true);

    final confirmed = await showConfirmDialog(
      context,
      title: 'Delete dream?',
      message: 'This dream will be moved to trash.',
    );
    if (!confirmed || !mounted) return;

    final repository = container.read(dreamRepositoryProvider);
    final DreamEntry snapshot;
    try {
      // Read off disk rather than taken from `entry`: the list this came from
      // lags an in-flight save, and restoring from a stale snapshot would
      // quietly roll the last edit back with the undo.
      snapshot = await repository.getEntry(entry.id) ?? entry;
      await repository.softDeleteEntry(entry.id);
      // The row the delete produced, not one rebuilt from the list's
      // snapshot — see the note on the Dream Journal page's delete: a
      // tombstone pushed at a version Firestore has already passed loses the
      // next pull and the dream comes back everywhere.
      final tombstone = await repository.getEntry(entry.id);
      if (tombstone != null) {
        container.read(remoteSyncServiceProvider).pushDreamEntryNow(tombstone);
      }
    } catch (error, stackTrace) {
      _reportActionFailure(
        error,
        stackTrace,
        'while deleting a dream from Search',
        'Could not delete dream.',
      );
      return;
    }
    // After the delete and outside its `try`, as `softDeleteJournalEntry`
    // does: the dream going must not depend on its images.
    final mediaDeletedAt = await container
        .read(mediaServiceProvider)
        .removeReferencesForOwner(FirestoreCollections.dreamEntries, entry.id);
    if (!mounted) return;
    setState(() {
      _deletedDreamIds.add(entry.id);
      _dreamUpdates.remove(entry.id);
    });
    container.invalidate(allDreamEntriesProvider);

    showSoftDeleteUndoToast(
      overlay: overlay,
      message: deletedMessage(snapshot.title, fallback: 'dream'),
      restore: () => _undoDreamDelete(container, snapshot, mediaDeletedAt),
    );
  }

  /// Brings back a dream the toast's Undo was pressed for.
  ///
  /// Rebuilt field by field rather than `copyWith`'d, because `copyWith` reads
  /// `deletedAt ?? this.deletedAt` and so cannot clear a tombstone.
  Future<void> _undoDreamDelete(
    ProviderContainer container,
    DreamEntry snapshot,
    DateTime? mediaDeletedAt,
  ) async {
    final repository = container.read(dreamRepositoryProvider);
    // Resolved against disk rather than the snapshot: an eight-second offer is
    // long enough for a pull to land a newer revision, and a restore written
    // under it loses the next pull and deletes the dream again.
    final current = await repository.getEntry(snapshot.id);
    abortIfAlreadyRestored(
      found: current != null,
      deletedAt: current?.deletedAt,
    );
    final restored = DreamEntry(
      id: snapshot.id,
      createdAt: snapshot.createdAt,
      updatedAt: utcNow(),
      version: restoreVersionFrom(
        preDeleteVersion: snapshot.version,
        currentVersion: current?.version,
      ),
      title: snapshot.title,
      body: snapshot.body,
      notes: snapshot.notes,
      entryDate: snapshot.entryDate,
      utcOffsetMinutes: snapshot.utcOffsetMinutes,
      tags: snapshot.tags,
    );
    try {
      await repository.upsertEntry(restored);
      container.read(remoteSyncServiceProvider).pushDreamEntryNow(restored);
      if (mediaDeletedAt != null) {
        await container
            .read(mediaServiceProvider)
            .restoreReferencesForOwner(
              FirestoreCollections.dreamEntries,
              restored.id,
              mediaDeletedAt,
            );
      }
    } finally {
      // In a `finally` because the hide has to go however the restore ended:
      // the results re-derive either way — back if the write landed, still
      // gone if it did not.
      container.invalidate(allDreamEntriesProvider);
      if (mounted) {
        setState(() => _deletedDreamIds.remove(restored.id));
      }
    }
  }

  Future<void> _showDreamStatistics(DreamEntry entry) async {
    final wordCount = ref.read(analyticsServiceProvider).countWords(entry.body);
    await showVoyagerDialog<void>(
      context: context,
      builder: (context) =>
          DreamStatisticsDialog(entry: entry, wordCount: wordCount),
    );
  }

  /// Both providers this page reads are `keepAlive`, so a failed future is
  /// cached and nothing in the page can re-request it — a transient database
  /// lock at startup left the search tab showing a raw exception string until
  /// the app was restarted.
  Widget _loadFailure(String message, VoidCallback onRetry) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(message),
          TextButton(onPressed: onRetry, child: const Text('Retry')),
        ],
      ),
    );
  }

  /// The results, with how many there are while a query filters them — or,
  /// when there are none, a line saying why instead of a blank page that
  /// looks the same as loading or broken (BUG-087).
  Widget _resultsOrMessage(
    ThemeData theme, {
    required int count,
    required String noMatches,
    required String nothingYet,
    required Widget Function() list,
  }) {
    final query = _activeQuery.trim();
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.6);
    if (count == 0) {
      // Cut, or a pasted 5,000-character word filled the page (BUG-621).
      final echoed = query.characters.length > _echoedQueryLength
          ? '${query.characters.take(_echoedQueryLength)}\u2026'
          : query;
      return Padding(
        padding: const EdgeInsets.only(top: 24),
        child: Align(
          alignment: Alignment.topCenter,
          child: Text(
            query.isEmpty ? nothingYet : '$noMatches \u201c$echoed\u201d',
            style: theme.textTheme.bodyMedium?.copyWith(color: muted),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    // Always under the Column, the count or not: moving the list in and out
    // of it as a query is typed or cleared would remount it.
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          // Not when the keyboard leaves the results only a strip, as in
          // landscape, where the line overflowed it (BUG-624).
          if (query.isNotEmpty && constraints.maxHeight >= 64)
            Padding(
              padding: const EdgeInsets.only(right: 16, bottom: 4),
              child: Text(
                count == 1 ? '1 match' : '$count matches',
                style: theme.textTheme.labelSmall?.copyWith(color: muted),
              ),
            ),
          Expanded(child: list()),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final entriesAsync = ref.watch(
      journalListEntriesProvider(allJournalEntriesScope),
    );
    final journalsAsync = ref.watch(journalsProvider.settled);
    final search = ref.watch(searchServiceProvider);
    final theme = Theme.of(context);
    final settings = ref.watch(settingsProvider.settled).valueOrNull;
    final accentColor = Color(
      settings?.accentColor ?? theme.colorScheme.primary.toARGB32(),
    );
    final scopeChip = _dreamScope || _gaiaScope
        ? _ScopeChip(
            label: _dreamScope ? 'Dream journals' : 'Gaia chats',
            icon: _dreamScope
                ? PhosphorIconsRegular.moon
                : PhosphorIconsRegular.sparkle,
            accentColor: accentColor,
            onRemove: _exitScope,
          )
        : null;
    final chipAbove = context.isCompactWidth;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          // On a phone the chip beside the field cut its hint to "Search
          // drea…", so it sits above the field there (BUG-620). The field keeps
          // its place in the tree either way, and with it its focus.
          if (scopeChip != null && chipAbove) ...[
            Align(alignment: Alignment.centerLeft, child: scopeChip),
            const SizedBox(height: 8),
          ],
          // The chip takes its height from the field beside it rather than
          // from its own contents, so the two line up top and bottom.
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (scopeChip != null && !chipAbove) ...[
                  scopeChip,
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: TagHighlightedTextField(
                    controller: _queryController,
                    focusNode: _queryFocusNode,
                    // Completion follows the scope: the field filters journal
                    // entries (see SearchService.searchEntries) or dreams (see
                    // filterDreamEntries), and each has its own tag pool.
                    tagScope: _dreamScope ? TagScope.dream : TagScope.journal,
                    onKeyEvent: _handleQueryKey,
                    cursorColor: accentColor,
                    // The keyboard's search key rather than its ✓ (BUG-616).
                    textInputAction: TextInputAction.search,
                    hintText: _dreamScope
                        ? 'Search dreams or #tag'
                        : _gaiaScope
                        ? 'Search Gaia chats'
                        : 'Search keywords or #tag',
                    onChanged: _onQueryChanged,
                    decoration: const InputDecoration(
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: _dreamScope
                ? _dreamResults(theme, accentColor)
                : _gaiaScope
                ? _gaiaResults(theme)
                : entriesAsync.when(
                    skipLoadingOnReload: true,
                    data: (entries) => journalsAsync.when(
                      skipLoadingOnReload: true,
                      data: (journals) {
                        final mergedEntries = _mergeAndPrune(entries);
                        final parsedQuery = _parseSearchQuery(_activeQuery);
                        final results = search.searchEntries(
                          entries: mergedEntries,
                          query: parsedQuery.keywords,
                          tagFilter: parsedQuery.tags.isEmpty
                              ? null
                              : parsedQuery.tags,
                          foldedText: _foldedText(entries, mergedEntries),
                        );
                        final keywords = parsedQuery.keywords
                            .split(RegExp(r'\s+'))
                            .where((k) => k.isNotEmpty)
                            .toList();
                        return _resultsOrMessage(
                          theme,
                          count: results.length,
                          noMatches: 'No entries match',
                          nothingYet:
                              'No journal entries yet. Entries you write '
                              'will show up here.',
                          list: () => KeepAliveScrollList(
                            storageKey: ShellPageStorageKeys.searchResults,
                            controller: _resultsController,
                            itemCount: results.length,
                            itemBuilder: (_, i) {
                              final entry = results[i];
                              final bodyStyle = theme.textTheme.bodyMedium!;
                              // Results show stored prose, so the markers render the
                              // same way they do in the editor (§10).
                              final emphasisTheme = ProseEmphasisTheme.of(
                                theme.colorScheme,
                                theme.colorScheme.primary,
                              );
                              final shown = _snippetAndDate(
                                context,
                                snippet: searchHighlightedText(
                                  searchSnippet(
                                    entry.body,
                                    keywords: keywords,
                                    fold: true,
                                  ),
                                  style: bodyStyle,
                                  keywords: keywords,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  emphasisTheme: emphasisTheme,
                                  brightness: theme.brightness,
                                  fold: true,
                                ),
                                date: entry.entryDate,
                              );
                              return ContextMenuRegion(
                                items: [
                                  ContextMenuItem(
                                    label: 'Statistics',
                                    icon: PhosphorIconsRegular.chartBar,
                                    onTap: () =>
                                        showJournalEntryStatisticsDialog(
                                          context,
                                          ref,
                                          entry,
                                        ),
                                  ),
                                  ContextMenuItem(
                                    label: 'Change Journal',
                                    icon: PhosphorIconsRegular.folder,
                                    onTap: () => unawaited(
                                      _changeEntryJournal(entry, journals),
                                    ),
                                  ),
                                  ContextMenuItem(
                                    label: 'Delete',
                                    icon: PhosphorIconsRegular.trash,
                                    isDestructive: true,
                                    onTap: () => unawaited(_deleteEntry(entry)),
                                  ),
                                ],
                                child: ListTile(
                                  title: searchHighlightedText(
                                    entry.title.isEmpty
                                        ? 'Untitled'
                                        : entry.title,
                                    style: bodyStyle.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                                    keywords: keywords,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    emphasisTheme: emphasisTheme,
                                    brightness: theme.brightness,
                                    fold: true,
                                  ),
                                  subtitle: shown.subtitle,
                                  trailing: shown.trailing,
                                  onTap: () async {
                                    _dropHiddenKeyboardFocus();
                                    await showVoyagerDialog<void>(
                                      context: context,
                                      builder: (context) => _SearchEntryDialog(
                                        entry: entry,
                                        journals: journals,
                                        onSaved: (updatedEntry) {
                                          if (mounted) {
                                            setState(() {
                                              _localUpdates[updatedEntry.id] =
                                                  updatedEntry;
                                              _localRevision++;
                                            });
                                            _invalidateEntryCaches();
                                          }
                                        },
                                      ),
                                    );
                                  },
                                ),
                              );
                            },
                          ),
                        );
                      },
                      loading: () =>
                          const Center(child: CircularProgressIndicator()),
                      error: (e, _) => _loadFailure(
                        'Could not load journals.',
                        () => ref.invalidate(journalsProvider),
                      ),
                    ),
                    loading: () =>
                        const Center(child: CircularProgressIndicator()),
                    error: (e, _) => _loadFailure(
                      'Could not load entries.',
                      () => ref.invalidate(
                        journalListEntriesProvider(allJournalEntriesScope),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  /// A result's snippet with its date beside it, or under it once large text
  /// would leave the snippet a word a line beside the date (BUG-617). On a
  /// phone it always goes under: beside, it took a third of the width from
  /// the snippet.
  ({Widget subtitle, Widget? trailing}) _snippetAndDate(
    BuildContext context, {
    required Widget snippet,
    required DateTime date,
  }) {
    final theme = Theme.of(context);
    final dateText = Text(
      DateFormat.yMMMd().format(date.toLocal()),
      style: theme.textTheme.labelSmall?.copyWith(
        color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
      ),
    );
    if (!context.isCompactWidth &&
        MediaQuery.textScalerOf(context).scale(10) <= 13) {
      return (subtitle: snippet, trailing: dateText);
    }
    return (
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [snippet, dateText],
      ),
      trailing: null,
    );
  }

  /// On the phone, a query field whose keyboard the user put away gives up
  /// focus before a result opens: closing it hands focus back, and with it
  /// the keyboard over the results (BUG-618).
  void _dropHiddenKeyboardFocus() {
    if (isAndroid && View.of(context).viewInsets.bottom == 0) {
      _queryFocusNode.unfocus();
    }
  }

  /// The results list for the Gaia scope: messages whose text matches, newest
  /// first, from the index each device keeps (GAIA_HLD.md §17, BUG-615).
  Widget _gaiaResults(ThemeData theme) {
    final query = _activeQuery.trim();
    final hitsAsync = query.isEmpty
        ? const AsyncData(<GaiaSearchHit>[])
        : ref.watch(gaiaMessageSearchProvider(query));
    final titles = {
      for (final chat in ref.watch(gaiaChatsProvider).valueOrNull ?? const [])
        chat.id: chat.title,
    };
    final bodyStyle = theme.textTheme.bodyMedium!;
    final lit = bodyStyle.copyWith(
      color: theme.colorScheme.primary,
      fontWeight: FontWeight.w600,
    );
    return hitsAsync.when(
      skipLoadingOnReload: true,
      data: (hits) => _resultsOrMessage(
        theme,
        count: hits.length,
        noMatches: 'No Gaia messages match',
        nothingYet: 'Type to search the messages in your Gaia chats.',
        // Its own Material: the page transition that opens a chat puts a
        // ColoredBox between the tiles and the shell's.
        list: () => Material(
          type: MaterialType.transparency,
          child: ListView.builder(
            itemCount: hits.length,
            itemBuilder: (context, i) {
              final hit = hits[i];
              return ListTile(
                title: Text(
                  titles[hit.chatId] ?? 'Chat',
                  style: bodyStyle.copyWith(fontWeight: FontWeight.w600),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text.rich(
                  TextSpan(children: _gaiaSnippetSpans(hit, lit)),
                  style: bodyStyle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () async {
                  _dropHiddenKeyboardFocus();
                  _backFromChat = true;
                  await Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => GaiaRemoteChatPage(chatId: hit.chatId),
                    ),
                  );
                  // Past the frame that shows the page again.
                  WidgetsBinding.instance.addPostFrameCallback(
                    (_) => _backFromChat = false,
                  );
                },
              );
            },
          ),
        ),
      ),
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => _loadFailure(
        'Could not search Gaia chats.',
        () => ref.invalidate(gaiaMessageSearchProvider(query)),
      ),
    );
  }

  /// The results list for the dream scope.
  ///
  /// Watched here rather than beside the journal providers in [build] so a
  /// user who never types [dreamSearchCommand] never pays for reading every
  /// dream row off disk.
  Widget _dreamResults(ThemeData theme, Color accentColor) {
    final dreamsAsync = ref.watch(allDreamEntriesProvider.settled);
    return dreamsAsync.when(
      skipLoadingOnReload: true,
      data: (dreams) {
        final merged = _mergeAndPruneDreams(
          sortDreamEntriesNewestFirst(dreams),
        );
        final parsedQuery = _parseSearchQuery(_activeQuery);
        final results = filterDreamEntries(
          entries: merged,
          query: parsedQuery.keywords,
          tagFilter: parsedQuery.tags.isEmpty ? null : parsedQuery.tags,
          foldedText: _dreamFoldedText(merged),
        );
        final keywords = parsedQuery.keywords
            .split(RegExp(r'\s+'))
            .where((k) => k.isNotEmpty)
            .toList();
        final bodyStyle = theme.textTheme.bodyMedium!;
        final emphasisTheme = ProseEmphasisTheme.of(
          theme.colorScheme,
          theme.colorScheme.primary,
        );
        return _resultsOrMessage(
          theme,
          count: results.length,
          noMatches: 'No dreams match',
          nothingYet: 'No dreams yet. Dreams you record will show up here.',
          list: () => KeepAliveScrollList(
            storageKey: ShellPageStorageKeys.searchDreamResults,
            controller: _dreamResultsController,
            itemCount: results.length,
            itemBuilder: (_, i) {
              final entry = results[i];
              final shown = _snippetAndDate(
                context,
                snippet: searchHighlightedText(
                  searchSnippet(entry.body, keywords: keywords, fold: true),
                  style: bodyStyle,
                  keywords: keywords,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  emphasisTheme: emphasisTheme,
                  brightness: theme.brightness,
                  fold: true,
                ),
                date: entry.entryDate,
              );
              return ContextMenuRegion(
                items: [
                  ContextMenuItem(
                    label: 'Statistics',
                    icon: PhosphorIconsRegular.chartBar,
                    onTap: () => unawaited(_showDreamStatistics(entry)),
                  ),
                  ContextMenuItem(
                    label: 'Delete',
                    icon: PhosphorIconsRegular.trash,
                    isDestructive: true,
                    onTap: () => unawaited(_deleteDream(entry)),
                  ),
                ],
                child: ListTile(
                  title: searchHighlightedText(
                    entry.title.isEmpty ? 'Untitled' : entry.title,
                    style: bodyStyle.copyWith(fontWeight: FontWeight.w600),
                    keywords: keywords,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    emphasisTheme: emphasisTheme,
                    brightness: theme.brightness,
                    fold: true,
                  ),
                  subtitle: shown.subtitle,
                  trailing: shown.trailing,
                  onTap: () async {
                    _dropHiddenKeyboardFocus();
                    await showVoyagerDialog<void>(
                      context: context,
                      builder: (context) => _SearchDreamDialog(
                        entry: entry,
                        accentColor: accentColor,
                        onSaved: (updated) {
                          if (!mounted) return;
                          setState(() => _dreamUpdates[updated.id] = updated);
                          ref.invalidate(allDreamEntriesProvider);
                        },
                      ),
                    );
                  },
                ),
              );
            },
          ),
        );
      },
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => _loadFailure(
        'Could not load dreams.',
        () => ref.invalidate(allDreamEntriesProvider),
      ),
    );
  }
}

/// The scope indicator the query field grows when [dreamSearchCommand] or
/// [_gaiaSearchCommand] is typed: the command itself leaves the field, and
/// this stands in its place until it is removed.
class _ScopeChip extends StatelessWidget {
  const _ScopeChip({
    required this.label,
    required this.icon,
    required this.accentColor,
    required this.onRemove,
  });

  final String label;
  final IconData icon;
  final Color accentColor;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fill = accentColor.withValues(alpha: 0.14);
    // Measured against the chip's own tint over the page (BUG-094).
    final ink = themedLabelInk(
      theme,
      accentColor,
      background: Color.alphaBlend(fill, theme.scaffoldBackgroundColor),
    );
    return Container(
      padding: const EdgeInsets.only(left: 10, right: 4),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(VoyagerTheme.fieldRadius),
        border: Border.all(color: accentColor.withValues(alpha: 0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: ink),
          const SizedBox(width: 6),
          Text(label, style: theme.textTheme.labelMedium?.copyWith(color: ink)),
          IconButton(
            tooltip: 'Search journal entries',
            iconSize: 14,
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            padding: EdgeInsets.zero,
            color: ink,
            onPressed: onRemove,
            icon: const Icon(PhosphorIconsRegular.x),
          ),
        ],
      ),
    );
  }
}

/// The query-field command that switches Search to Gaia's chat messages,
/// matched like [dreamSearchCommand]: at a word boundary, case-sensitive.
const _gaiaSearchCommand = '/gaia';
final _gaiaSearchCommandPattern = RegExp('^$_gaiaSearchCommand(\$| )');

/// How much of a query the "No entries match" line echoes (BUG-621).
const _echoedQueryLength = 40;

/// [hit]'s snippet as plain text, its matched terms in [lit], as Gaia's own
/// search draws it.
List<TextSpan> _gaiaSnippetSpans(GaiaSearchHit hit, TextStyle lit) => [
  for (final (i, piece) in gaiaPlainSnippet(
    hit.snippet,
    inCode: hit.inCode,
  ).split(GaiaSearchHit.start).indexed)
    if (i == 0)
      TextSpan(text: piece)
    else if (piece.split(GaiaSearchHit.end) case [
      final term,
      ...final rest,
    ]) ...[
      TextSpan(text: term, style: lit),
      TextSpan(text: rest.join()),
    ],
];

/// Splits a raw query into its `#tag` filters and its plain keywords.
///
/// Every `#token` filters, not just the first. The single-tag version dropped
/// later ones into `keywords`, where `#urgent` was matched as literal body
/// text — which happened to work for inline tags, failed for any tag that
/// reached `tags` by another route (an import, a remote merge), and put spurious
/// keyword highlighting on the `#urgent` literal.
({List<String> tags, String keywords}) _parseSearchQuery(String rawQuery) {
  final parts = rawQuery.trim().split(RegExp(r'\s+'));
  final tags = <String>[];
  final keywords = <String>[];
  for (final part in parts) {
    if (part.isEmpty) continue;
    if (part.startsWith('#') && part.length > 1) {
      tags.add(part.substring(1));
    } else {
      keywords.add(part);
    }
  }
  return (tags: tags, keywords: keywords.join(' '));
}

/// The width the entry dialog's Mood / weather / date row needs on one line,
/// at text scale 1 (BUG-612).
const double _searchDialogMetadataRowMinWidth = 480;

/// The height a Search dialog has, between the system bars and the keyboard.
double _searchDialogRoom(BuildContext context) =>
    MediaQuery.sizeOf(context).height -
    MediaQuery.viewInsetsOf(context).bottom -
    MediaQuery.paddingOf(context).vertical;

/// Whether a Search dialog has too little height for its title and roomy
/// paddings: landscape on a phone with the keyboard up left the fields no
/// room at all (BUG-613).
bool _searchDialogIsShort(BuildContext context) =>
    _searchDialogRoom(context) < 360;

/// Whether a Search dialog is too short to pin its buttons as well: with the
/// keyboard up in landscape they left the fields a strip a few pixels high
/// (BUG-613). They end the scrolling content instead.
bool _searchDialogIsCramped(BuildContext context) =>
    _searchDialogRoom(context) < 200;

/// A Search dialog, clear of the system bars and the keyboard. The keyboard's
/// inset is applied here, at once: [Dialog] eases it in over 100 ms, after
/// the field being typed in has scrolled its caret into view, and in
/// landscape the dialog then shrank past the caret (BUG-613).
Widget _searchDialogFrame(BuildContext context, {required Widget dialog}) =>
    SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: MediaQuery.removeViewInsets(
          context: context,
          removeBottom: true,
          child: dialog,
        ),
      ),
    );

const _shortDialogContentPadding = EdgeInsets.fromLTRB(24, 12, 24, 8);
const _shortDialogActionsPadding = EdgeInsets.fromLTRB(24, 0, 24, 12);

/// How long typing in a Search dialog pauses before it is autosaved.
const _searchDialogAutosaveDelay = Duration(milliseconds: 1500);

/// List editing for a Search dialog's multi-line field, as on the Journal and
/// Dreams pages: Enter continues a list, Tab indents, Backspace on a bare
/// marker removes it. [onEdited] runs after every edit.
class _ListField {
  _ListField(this.controller, {required this.onEdited})
    : _lastText = controller.text;

  final TextEditingController controller;
  final VoidCallback onEdited;
  String _lastText;

  void onChanged(String _) {
    applyListEditing(controller: controller, previousText: _lastText);
    _lastText = controller.text;
    onEdited();
  }

  /// The half [onChanged] can't see: neither key changes the text on its
  /// own. Without it Tab fell through to focus traversal, and Backspace behind
  /// a bare marker deleted one character of it instead of the marker.
  KeyEventResult onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.tab) {
      final outdent = HardwareKeyboard.instance.isShiftPressed;
      // A snippet trigger or tabstop at the caret takes Tab first
      // (SNIPPET.md §4.5); the key goes on up to the snippet layer.
      if (!VimTextScope.snippetWantsTab(node.context) &&
          handleListTab(controller: controller, outdent: outdent)) {
        onChanged(controller.text);
        return KeyEventResult.handled;
      }
    }
    if (event.logicalKey == LogicalKeyboardKey.backspace &&
        handleListBackspace(controller: controller)) {
      onChanged(controller.text);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }
}

/// What both Search dialogs share around saving: the queue their saves run
/// in, and the autosave.
///
/// The autosave writes locally once typing pauses, so a crash or kill loses
/// at most the last moment of it; publishing waits for the dialog to close
/// (see [SearchEntrySaveHelper.saveEntry] for why).
mixin _SearchDialogSaving<T extends StatefulWidget> on State<T> {
  /// Serialises the dialog's local saves.
  Future<void> _saveChain = Future<void>.value();

  /// Serialises its publishes. A publish wipes and re-seeds the remote
  /// operation log, which two overlapping calls must never interleave. Apart
  /// from [_saveChain], as a publish lasts as long as its upload and typing
  /// must reach the disk meanwhile (BUG-796).
  Future<void> _publishChain = Future<void>.value();

  Timer? _autosaveTimer;

  /// Whether an autosave wrote locally and nothing has published since.
  bool _publishOwed = false;

  /// The save count the dialog's row was last saved at: a publish finding a
  /// later one sends the newer row, not the dialog's.
  int _savesSeen = 0;

  /// Resolved up front: the save that finds the entry deleted may run after
  /// the dialog has closed.
  late final OverlayState _toastOverlay;

  @override
  void initState() {
    super.initState();
    _toastOverlay = Overlay.of(context, rootOverlay: true);
  }

  Future<void> _save({bool publish = true});

  /// Says a save was dropped: the [noun] was deleted while the dialog had it
  /// open, most often on another device, and saves into a deleted row are
  /// dropped (BUG-246). Without this, everything typed was lost without a
  /// word.
  void _reportDeleted(String noun) {
    showVoyagerToastIn(
      _toastOverlay,
      message: 'This $noun was deleted, so the edit was not saved.',
      icon: PhosphorIconsRegular.warning,
    );
  }

  void _scheduleAutosave() {
    _autosaveTimer?.cancel();
    _autosaveTimer = Timer(_searchDialogAutosaveDelay, () {
      if (mounted) unawaited(_save(publish: false));
    });
  }

  /// Queues [link] behind the dialog's earlier saves. A failure is reported
  /// as saving [what], after [onError], and the queue keeps moving.
  void _enqueueSave(
    String what,
    Future<void> Function() link, {
    VoidCallback? onError,
  }) {
    _saveChain = _saveChain.then((_) => link()).catchError((
      Object error,
      StackTrace stackTrace,
    ) {
      onError?.call();
      _reportSaveError(what, error, stackTrace);
    });
  }

  /// Queues [link] behind the dialog's earlier publishes and the local saves
  /// queued so far.
  void _enqueuePublish(String what, Future<void> Function() link) {
    final saves = _saveChain;
    _publishChain = _publishChain
        .then((_) => saves)
        .then((_) => link())
        .catchError(
          (Object error, StackTrace stackTrace) =>
              _reportSaveError(what, error, stackTrace),
        );
  }

  void _reportSaveError(String what, Object error, StackTrace stackTrace) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stackTrace,
        library: 'SearchPage',
        context: ErrorDescription('while saving $what from Search'),
      ),
    );
  }
}

class _SearchEntryDialog extends ConsumerStatefulWidget {
  const _SearchEntryDialog({
    required this.entry,
    required this.journals,
    required this.onSaved,
  });

  final JournalEntry entry;
  final List<Journal> journals;
  final void Function(JournalEntry) onSaved;

  @override
  ConsumerState<_SearchEntryDialog> createState() => _SearchEntryDialogState();
}

class _SearchEntryDialogState extends ConsumerState<_SearchEntryDialog>
    with _SearchDialogSaving<_SearchEntryDialog> {
  /// Whether the corner fan is showing images, so the body needs room to
  /// scroll its last line out from under it.
  bool _fanHasImages = false;

  late final TextEditingController _titleController;
  late final TextEditingController _bodyController;
  late final FocusNode _titleFocusNode;
  late final FocusNode _bodyFocusNode;
  late JournalEntry _entry;
  late int? _mood;
  late String _weatherIcon;

  /// What the last save published (or, until then, what the entry was opened
  /// with). [_isDirty] is the difference between it and the live buffer.
  late _EntryBaseline _baseline;

  late final Future<void> Function() _lifecycleFlushCallback;

  /// The entry as the dialog opened it, which Cancel puts back.
  late final JournalEntry _opened;

  /// Set by Cancel, so the save it makes can clear a mood or weather the
  /// entry never had instead of writing the defaults the controls show.
  bool _revertingToOpened = false;

  late final _ListField _body;

  @override
  void initState() {
    super.initState();
    _lifecycleFlushCallback = _lifecycleFlush;
    PendingFlushRegistry.instance.register(_lifecycleFlushCallback);
    _entry = widget.entry;
    _opened = widget.entry;
    _titleController = TextEditingController(text: _entry.title);
    _bodyController = TextEditingController(text: _entry.body);
    _body = _ListField(_bodyController, onEdited: _scheduleAutosave);

    _titleFocusNode = FocusNode();
    _titleFocusNode.onKeyEvent = (node, event) {
      if (event is! KeyDownEvent) return KeyEventResult.ignored;
      if (event.logicalKey == LogicalKeyboardKey.tab &&
          !HardwareKeyboard.instance.isShiftPressed) {
        _bodyFocusNode.requestFocus();
        return KeyEventResult.handled;
      }
      // Enter commits from the title too, not just the body — Tab is what
      // moves between the two fields.
      if (event.logicalKey == LogicalKeyboardKey.enter &&
          !HardwareKeyboard.instance.isShiftPressed) {
        _saveAndClose();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    };

    // _body.onKey is installed by TagHighlightedTextField (see its
    // onKeyEvent param) rather than assigned here: the tag completion popup
    // owns focusNode.onKeyEvent so it can take Enter while it's open, and
    // chains through to this handler otherwise.
    _bodyFocusNode = FocusNode();

    _mood = _entry.mood ?? kDefaultMood;
    _weatherIcon = _entry.weatherIcon ?? 'sunny';
    // The *coerced* values are the baseline, not `_entry.mood` /
    // `_entry.weatherIcon`. These defaults exist so the slider and the icon
    // have something to show for the rows that predate them (see
    // JournalEntry.mood); treating the coercion itself as an edit is what made
    // merely viewing an entry stamp mood 5 and weather 'sunny' onto it. They
    // still ride along once something else is genuinely edited, which is the
    // only time this dialog writes at all.
    _baseline = _EntryBaseline(
      title: _entry.title,
      body: _entry.body,
      mood: _mood,
      weatherIcon: _weatherIcon,
      entryDate: _entry.entryDate,
      journalId: _entry.journalId,
    );
  }

  /// Whether the live buffer differs from what was last persisted.
  ///
  /// Trimmed the same way [_save] trims before writing, so a trailing newline
  /// the save would drop never counts as an edit.
  bool get _isDirty {
    final b = _baseline;
    return _titleController.text.trim() != b.title.trim() ||
        _bodyController.text.trimRight() != b.body.trimRight() ||
        _mood != b.mood ||
        _weatherIcon != b.weatherIcon ||
        _entry.entryDate != b.entryDate ||
        _entry.journalId != b.journalId;
  }

  JournalWriteCoordinator? _coordinator;
  RemoteSyncService? _remoteSync;
  JournalRepository? _journalRepository;

  bool _isDatePickerOpen = false;

  @override
  void dispose() {
    PendingFlushRegistry.instance.unregister(_lifecycleFlushCallback);
    _autosaveTimer?.cancel();
    // Was `if (!_isSaved)`, a flag set on the first line of _save and never
    // reset. It conflated "a save has ever run" with "the buffer is
    // persisted", so any lifecycle flush — alt-tabbing away on desktop is one,
    // a shell branch change is another — latched it, and every edit made
    // afterwards was silently dropped by Close and Escape alike. Dirtiness is
    // the real question, and _save answers it again on its own first line so
    // an unconditional close can't queue a duplicate write either. Called
    // even when clean: an autosave may still owe its publish.
    unawaited(_save());
    _titleController.dispose();
    _bodyController.dispose();
    _titleFocusNode.dispose();
    _bodyFocusNode.dispose();
    super.dispose();
  }

  Journal? get _journal {
    for (final journal in widget.journals) {
      if (journal.id == _entry.journalId) return journal;
    }
    return null;
  }

  Color get _accentColor => Color(
    _journal?.colorValue ?? Theme.of(context).colorScheme.primary.toARGB32(),
  );

  /// Persists the buffer if it differs from [_baseline] and, unless
  /// [publish] is false (the autosave), publishes it — or, with nothing new to
  /// write, publishes what an earlier autosave left owed.
  ///
  /// Saving unconditionally was not free: it bumped `version`, restamped
  /// `updatedAt` and re-uploaded a document nothing had changed, and every one
  /// of those uploads deleted the entry's entire remote operation log and
  /// re-seeded it. Since the dialog is barrier-dismissible, a mis-tap was
  /// enough to do all of that to an untouched entry.
  @override
  Future<void> _save({bool publish = true}) {
    // Cached references, so nothing calls ref.read() during dispose().
    final helper = SearchEntrySaveHelper(
      coordinator: _coordinator ?? ref.read(journalWriteCoordinatorProvider),
      remoteSync: _remoteSync ?? ref.read(remoteSyncServiceProvider),
      journalRepository:
          _journalRepository ?? ref.read(journalRepositoryProvider),
    );
    final what = 'entry ${_entry.id}';

    void publishOwed() => _enqueuePublish(what, () async {
      if (!_publishOwed) return;
      _publishOwed = false;
      final published = await helper.publishEntry(
        _entry,
        savesSeen: _savesSeen,
        onDeleted: () => _reportDeleted('entry'),
      );
      // Not over a save made while it uploaded, which is newer.
      if (published != null && published.version >= _entry.version) {
        _adopt(published);
      }
    });

    if (!_isDirty) {
      if (!publish) return _saveChain;
      publishOwed();
      return _publishChain;
    }

    // Read synchronously, before anything is awaited, so the snapshot and the
    // dirty flag can't disagree with each other.
    final title = _titleController.text.trim();
    final body = _bodyController.text.trimRight();
    final snapshot = _EntryBaseline(
      title: title,
      body: body,
      mood: _mood,
      weatherIcon: _weatherIcon,
      entryDate: _entry.entryDate,
      journalId: _entry.journalId,
    );
    // The baseline moves now rather than when the write lands: dispose runs
    // immediately after the `unawaited(_save())` that Save and Enter fire, and
    // it has to see a clean buffer instead of queueing the same text twice.
    // Anything typed after this point makes the dialog dirty again and earns
    // its own save.
    final previous = _baseline;
    _baseline = snapshot;
    // What reaches disk: the shown values, except that Cancel puts back a
    // mood or weather the entry never had as empty.
    final mood = _revertingToOpened && _opened.mood == null
        ? null
        : snapshot.mood;
    final weatherIcon = _revertingToOpened && _opened.weatherIcon == null
        ? null
        : snapshot.weatherIcon;

    var deleted = false;
    _enqueueSave(
      what,
      () async {
        // Re-read rather than closing over `_entry`: an earlier link in the
        // chain may have replaced it with the row it published.
        final saved = await helper.saveEntry(
          baseline: _entry,
          title: snapshot.title,
          body: snapshot.body,
          mood: mood,
          weatherIcon: weatherIcon,
          journalId: snapshot.journalId,
          entryDate: snapshot.entryDate,
          publishFollows: publish,
          onDeleted: () {
            deleted = true;
            _reportDeleted('entry');
          },
        );
        if (saved == null) {
          // Nothing reached disk. Re-arm so a later close retries instead of
          // dropping the edit on the floor — unless the user has typed since,
          // in which case a newer snapshot already owns the baseline.
          if (identical(_baseline, snapshot)) _baseline = previous;
          // An autosave that landed earlier was never shown (see [_adopt]);
          // show it now rather than leave the list behind the disk.
          if (publish && _publishOwed) widget.onSaved(_entry);
          // Nothing left to publish, and it has been reported.
          if (deleted) _publishOwed = false;
          return;
        }
        _publishOwed = true;
        _savesSeen = saved.saves;
        _adopt(saved.entry, notify: publish);
      },
      // SearchEntrySaveHelper already reports what it caught, so this only
      // ever sees something it re-threw.
      onError: () {
        if (identical(_baseline, snapshot)) _baseline = previous;
      },
    );
    if (!publish) return _saveChain;
    publishOwed();
    return _publishChain;
  }

  /// Takes in the row a save wrote. Set even after the dialog has closed: the
  /// publish that closing queues reads it.
  ///
  /// An autosave passes [notify] false. The row changes nothing this dialog
  /// shows, and handing it to [_SearchEntryDialog.onSaved] rebuilt the whole
  /// results list behind the dialog and reloaded every journal entry provider
  /// app-wide on each pause in typing — the Journal page's autosave avoids the
  /// same refetch for the same reason. The publish on close reports the row.
  void _adopt(JournalEntry row, {bool notify = true}) {
    _entry = row;
    if (!notify) return;
    if (mounted) setState(() {});
    widget.onSaved(row);
  }

  Future<void> _lifecycleFlush() => _save();

  /// Closes first, then saves: the popup disappearing is the user's
  /// confirmation that Enter landed, so it must not wait on the write.
  void _saveAndClose() {
    _autosaveTimer?.cancel();
    unawaited(_save());
    if (mounted) Navigator.pop(context);
  }

  /// Puts the entry back as it was when the dialog opened, writing the
  /// original over anything autosaved meanwhile, then closes.
  void _cancelAndClose() {
    _revertingToOpened = true;
    _titleController.text = _opened.title;
    _bodyController.text = _opened.body;
    _mood = _opened.mood ?? kDefaultMood;
    _weatherIcon = _opened.weatherIcon ?? 'sunny';
    _entry = _entry.copyWith(
      entryDate: _opened.entryDate,
      utcOffsetMinutes: _opened.utcOffsetMinutes,
      journalId: _opened.journalId,
      bumpVersion: false,
    );
    _saveAndClose();
  }

  Future<void> _changeEntryDateAndTime(BuildContext buttonContext) async {
    final journal = widget.journals.cast<Journal?>().firstWhere(
      (j) => j?.id == _entry.journalId,
      orElse: () => null,
    );
    final accentColor = Color(
      journal?.colorValue ?? Theme.of(context).colorScheme.primary.toARGB32(),
    );

    setState(() => _isDatePickerOpen = true);
    final pickedDt = (await showContextualPopover<DateTimePick>(
      context: context,
      buttonContext: buttonContext,
      width: kDateTimeSelectorPopoverSize.width,
      height: kDateTimeSelectorPopoverSize.height,
      accentColor: accentColor,
      builder: (ctx) => DateTimeSelectorPopover(
        initialDateTime: _entry.entryDate.toLocal(),
        accentColor: accentColor,
      ),
    ))?.dateTime;
    if (mounted) setState(() => _isDatePickerOpen = false);
    if (pickedDt == null) return;

    // Show it immediately, then let _save notice the difference. No version
    // bump here: this copy has not been written anywhere, and claiming a
    // version the disk doesn't have would outrank the row it came from.
    final updatedImmediate = _entry.copyWith(
      entryDate: pickedDt.toUtc(),
      bumpVersion: false,
    );
    if (mounted) {
      setState(() => _entry = updatedImmediate);
      widget.onSaved(updatedImmediate);
    }
    // Through _save so this joins the same per-dialog queue as everything
    // else: two overlapping full-text overwrites of one entry would otherwise
    // race each other's operation-log reseed.
    await _save();
  }

  Future<void> _moveToJournal(String journalId) async {
    if (journalId == _entry.journalId) return;
    if (mounted) {
      setState(
        () =>
            _entry = _entry.copyWith(journalId: journalId, bumpVersion: false),
      );
    }
    await _save();
  }

  @override
  Widget build(BuildContext context) {
    _coordinator = ref.watch(journalWriteCoordinatorProvider);
    _remoteSync = ref.watch(remoteSyncServiceProvider);
    _journalRepository = ref.watch(journalRepositoryProvider);

    final dialogWidth = math.min(920.0, MediaQuery.sizeOf(context).width - 48);
    final short = _searchDialogIsShort(context);
    final cramped = _searchDialogIsCramped(context);
    final buttons = [
      GlassButton(onPressed: _cancelAndClose, label: 'Cancel', dense: true),
      GlassButton(
        onPressed: _saveAndClose,
        label: 'Save',
        color: _accentColor,
        dense: true,
      ),
    ];

    final dialog = EnterToSubmitScope(
      onSubmit: () async {
        if (context.mounted) Navigator.pop(context);
      },
      // Escape keeps the edit, as a click outside does. The route installs its
      // own DismissIntent action for the same key; this one sits below it, so
      // the lookup that starts at the focused field finds it first.
      child: Actions(
        actions: <Type, Action<Intent>>{
          DismissIntent: CallbackAction<DismissIntent>(
            onInvoke: (_) {
              _saveAndClose();
              return null;
            },
          ),
        },
        child: _searchDialogFrame(
          context,
          dialog: AlertDialog(
            insetPadding: EdgeInsets.symmetric(
              horizontal: 24,
              vertical: short ? 8 : 24,
            ),
            title: short ? null : const Text('Journal entry'),
            contentPadding: short ? _shortDialogContentPadding : null,
            actionsPadding: short ? _shortDialogActionsPadding : null,
            content: SizedBox(
              width: dialogWidth,
              child: VoyagerScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Stack(
                      clipBehavior: Clip.none,
                      children: [
                        LabeledTextField(
                          label: 'Title',
                          controller: _titleController,
                          focusNode: _titleFocusNode,
                          textInputAction: TextInputAction.done,
                          accentColor: _accentColor,
                          contentPadding: const EdgeInsets.fromLTRB(
                            16,
                            16,
                            40,
                            16,
                          ),
                          onChanged: (_) => _scheduleAutosave(),
                          onSubmitted: (_) => _saveAndClose(),
                        ),
                        Positioned(
                          top: 0,
                          right: 10,
                          child: JournalTitleCornerFlag(
                            colorValue: _accentColor.toARGB32(),
                            onSelected: _moveToJournal,
                            selectedValue: _entry.journalId,
                            items: [
                              for (final journal in widget.journals)
                                ScopeSwitcherItem<String>(
                                  value: journal.id,
                                  label: journal.name,
                                  color: Color(
                                    journal.colorValue ??
                                        _accentColor.toARGB32(),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    // At phone width the row overflowed, squeezing the slider
                    // to its thumb and cutting the date: the slider takes a line
                    // of its own there, as on the Journal page (BUG-612, 617).
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final mood = <Widget>[
                          Text('Mood', style: TextStyle(color: _accentColor)),
                          const SizedBox(width: 12),
                          Expanded(
                            child: MoodGradientSlider(
                              value: _mood,
                              accent: _accentColor,
                              onChanged: (value) {
                                setState(() => _mood = value);
                                _scheduleAutosave();
                              },
                            ),
                          ),
                        ];
                        List<Widget> controls({required bool fitDate}) => [
                          PopupMenuButton<VoyagerMenuCatalogEntry>(
                            tooltip: 'Weather',
                            icon: Icon(
                              weatherIconData(_weatherIcon),
                              color: _accentColor,
                            ),
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 40,
                              minHeight: 40,
                            ),
                            // The theme's edge is the app accent;
                            // this menu belongs to the journal.
                            shape: VoyagerMenuTheme.shape(_accentColor),
                            onSelected: (entry) {
                              setState(
                                () => _weatherIcon = entry.weatherIconValue!,
                              );
                              _scheduleAutosave();
                            },
                            itemBuilder: (context) => buildCatalogMenu(
                              context,
                              from: weatherMenuEntries,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                                vertical: 14,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            flex: fitDate ? 1 : 0,
                            child: Builder(
                              builder: (ctx) {
                                final label =
                                    '${DateFormat.yMMMd().format(_entry.entryDate.toLocal())} at ${formatTime12Hour(_entry.entryDate.toLocal())}';
                                return SelectorPill(
                                  dense: false,
                                  ellipsize: fitDate,
                                  isActive: _isDatePickerOpen,
                                  label: label,
                                  accentColor: _accentColor,
                                  onTap: () => _changeEntryDateAndTime(ctx),
                                );
                              },
                            ),
                          ),
                        ];
                        if (constraints.maxWidth <
                            MediaQuery.textScalerOf(context)
                                .scale(_searchDialogMetadataRowMinWidth)) {
                          return Column(
                            children: [
                              Row(children: mood),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: controls(fitDate: true),
                              ),
                            ],
                          );
                        }
                        return Row(
                          children: [
                            ...mood,
                            const SizedBox(width: 12),
                            ...controls(fitDate: false),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 480,
                      child: _withImages(
                        TagHighlightedTextField(
                          controller: _bodyController,
                          focusNode: _bodyFocusNode,
                          tagScope: TagScope.journal,
                          onKeyEvent: _body.onKey,
                          onChanged: _body.onChanged,
                          cursorColor: _accentColor,
                          expands: true,
                          // Lifts the last line clear of the image fan.
                          scrollPastEnd: _fanHasImages
                              ? MediaFanStack.tallest + 8
                              : 0,
                          hintText: 'Start writing...',
                          decoration: const InputDecoration(
                            filled: false,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                          ),
                        ),
                      ),
                    ),
                    if (cramped) ...[
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        spacing: 8,
                        children: buttons,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: cramped ? null : buttons,
          ),
        ),
      ),
    );
    // Save, not the Close that unfocused Enter maps to above: the chord is an
    // explicit commit wherever the focus is.
    return CtrlEnterToSubmitScope(onSubmit: _saveAndClose, child: dialog);
  }

  /// Wraps the dialog's writing area in this entry's images.
  ///
  /// The same three pieces the journal body carries (see `_withImages` in
  /// journal_page.dart): the entry owns the images as reference rows, the
  /// corner fan is where they are seen, and paste and drop are what puts them
  /// there. An entry opened from search is the same entry, so it behaves the
  /// same way here — otherwise the same picture could be attached on one page
  /// and not the other.
  Widget _withImages(Widget field) {
    return MediaPasteScope(
      collection: FirestoreCollections.journalEntries,
      documentId: _entry.id,
      // The body is image-capable, so a clipboard holding both a screenshot
      // and its caption pastes both rather than dropping the picture.
      fieldTakesBoth: true,
      child: MediaDropTarget(
        collection: FirestoreCollections.journalEntries,
        documentId: _entry.id,
        child: Stack(
          children: [
            Positioned.fill(child: field),
            // Floating over the text rather than reserving a band under it:
            // Flutter cannot wrap a paragraph around a corner, so the only
            // alternative would be padding the full width of the field,
            // images or not.
            Positioned(
              right: 8,
              bottom: 8,
              child: MediaFanStack(
                collection: FirestoreCollections.journalEntries,
                documentId: _entry.id,
                accentColor: _accentColor,
                onHasImages: (has) {
                  if (has != _fanHasImages) {
                    setState(() => _fanHasImages = has);
                  }
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// What [_SearchEntryDialogState] last persisted, for the dirty check.
///
/// A class rather than a record so a snapshot can be compared by identity: a
/// failed save only re-arms the baseline it set itself, leaving a newer one
/// from a keystroke that landed meanwhile alone.
class _EntryBaseline {
  const _EntryBaseline({
    required this.title,
    required this.body,
    required this.mood,
    required this.weatherIcon,
    required this.entryDate,
    required this.journalId,
  });

  final String title;
  final String body;
  final int? mood;
  final String weatherIcon;
  final DateTime entryDate;
  final String journalId;
}

/// [_SearchEntryDialog] for a dream: the same popup editor, without the
/// journal, mood and weather rows a dream does not have, and with the
/// Dream Journal page's corner scratchpad so the dream's notes are editable
/// from here too.
class _SearchDreamDialog extends ConsumerStatefulWidget {
  const _SearchDreamDialog({
    required this.entry,
    required this.accentColor,
    required this.onSaved,
  });

  final DreamEntry entry;
  final Color accentColor;
  final void Function(DreamEntry) onSaved;

  @override
  ConsumerState<_SearchDreamDialog> createState() => _SearchDreamDialogState();
}

class _SearchDreamDialogState extends ConsumerState<_SearchDreamDialog>
    with _SearchDialogSaving<_SearchDreamDialog> {
  /// Whether the corner fan is showing images, so the body needs room to
  /// scroll its last line out from under it.
  bool _fanHasImages = false;

  late final TextEditingController _titleController;
  late final TextEditingController _bodyController;
  late final TextEditingController _notesController;
  late final FocusNode _titleFocusNode;
  late final FocusNode _bodyFocusNode;
  late final FocusNode _notesFocusNode;
  late DreamEntry _entry;

  /// What the last save published (or, until then, what the dream was opened
  /// with). [_isDirty] is the difference between it and the live buffer.
  late _DreamBaseline _baseline;

  late final Future<void> Function() _lifecycleFlushCallback;

  DreamWriteCoordinator? _coordinator;
  RemoteSyncService? _remoteSync;
  DreamRepository? _dreamRepository;

  bool _isDatePickerOpen = false;

  /// The dream as the dialog opened it, which Cancel puts back.
  late final DreamEntry _opened;

  late final _ListField _body;

  /// The corner scratchpad, which continues lists as it does on the Dream
  /// Journal page.
  late final _ListField _notes;

  @override
  void initState() {
    super.initState();
    _lifecycleFlushCallback = _lifecycleFlush;
    PendingFlushRegistry.instance.register(_lifecycleFlushCallback);
    _entry = widget.entry;
    _opened = widget.entry;
    _titleController = TextEditingController(text: _entry.title);
    _bodyController = TextEditingController(text: _entry.body);
    _notesController = TextEditingController(text: _entry.notes ?? '');
    _body = _ListField(_bodyController, onEdited: _scheduleAutosave);
    _notes = _ListField(_notesController, onEdited: _scheduleAutosave);

    _titleFocusNode = FocusNode();
    _titleFocusNode.onKeyEvent = (node, event) {
      if (event is! KeyDownEvent) return KeyEventResult.ignored;
      if (event.logicalKey == LogicalKeyboardKey.tab &&
          !HardwareKeyboard.instance.isShiftPressed) {
        _bodyFocusNode.requestFocus();
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.enter &&
          !HardwareKeyboard.instance.isShiftPressed) {
        _saveAndClose();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    };

    // Installed by TagHighlightedTextField rather than assigned here — see
    // the note in [_SearchEntryDialogState.initState].
    _bodyFocusNode = FocusNode();
    // The scratchpad has no completion popup to share the slot with, so this
    // one is assigned directly, exactly as the Dream Journal page does it.
    _notesFocusNode = FocusNode();
    _notesFocusNode.onKeyEvent = _notes.onKey;

    _baseline = _DreamBaseline(
      title: _entry.title,
      body: _entry.body,
      notes: _notesController.text,
      entryDate: _entry.entryDate,
    );
  }

  @override
  void dispose() {
    PendingFlushRegistry.instance.unregister(_lifecycleFlushCallback);
    _autosaveTimer?.cancel();
    // Even when clean: an autosave may still owe its publish.
    unawaited(_save());
    _titleController.dispose();
    _bodyController.dispose();
    _notesController.dispose();
    _titleFocusNode.dispose();
    _bodyFocusNode.dispose();
    _notesFocusNode.dispose();
    super.dispose();
  }

  /// Whether the live buffer differs from what was last persisted, trimmed the
  /// same way [_save] trims before writing.
  bool get _isDirty {
    final b = _baseline;
    return _titleController.text.trim() != b.title.trim() ||
        _bodyController.text.trimRight() != b.body.trimRight() ||
        _notesController.text.trimRight() != b.notes.trimRight() ||
        _entry.entryDate != b.entryDate;
  }

  /// Persists the buffer if it differs from [_baseline], and publishes it
  /// unless [publish] is false.
  ///
  /// The same shape as [_SearchEntryDialogState._save], including why the
  /// baseline moves before the write lands, why a failed write re-arms it and
  /// how a clean save publishes what an autosave left owed.
  @override
  Future<void> _save({bool publish = true}) {
    // Cached references, so nothing calls ref.read() during dispose().
    final helper = SearchDreamSaveHelper(
      coordinator: _coordinator ?? ref.read(dreamWriteCoordinatorProvider),
      remoteSync: _remoteSync ?? ref.read(remoteSyncServiceProvider),
      dreamRepository: _dreamRepository ?? ref.read(dreamRepositoryProvider),
    );
    final what = 'dream ${_entry.id}';

    void publishOwed() => _enqueuePublish(what, () async {
      if (!_publishOwed) return;
      _publishOwed = false;
      final published = await helper.publishEntry(
        _entry,
        savesSeen: _savesSeen,
        onDeleted: () => _reportDeleted('dream'),
      );
      // Not over a save made while it uploaded, which is newer.
      if (published != null && published.version >= _entry.version) {
        _adopt(published);
      }
    });

    if (!_isDirty) {
      if (!publish) return _saveChain;
      publishOwed();
      return _publishChain;
    }

    // Read synchronously, before anything is awaited, so the snapshot and the
    // dirty flag can't disagree with each other.
    final title = _titleController.text.trim();
    final body = _bodyController.text.trimRight();
    final notes = _notesController.text.trimRight();
    final snapshot = _DreamBaseline(
      title: title,
      body: body,
      notes: notes,
      entryDate: _entry.entryDate,
    );
    final previous = _baseline;
    _baseline = snapshot;

    var deleted = false;
    _enqueueSave(
      what,
      () async {
        final saved = await helper.saveEntry(
          // Re-read rather than closing over a captured row: an earlier link
          // in the chain may have replaced it with the one it published.
          baseline: _entry,
          title: snapshot.title,
          body: snapshot.body,
          notes: snapshot.notes,
          entryDate: snapshot.entryDate,
          publishFollows: publish,
          onDeleted: () {
            deleted = true;
            _reportDeleted('dream');
          },
        );
        if (saved == null) {
          // Nothing reached disk. Re-arm so a later close retries instead of
          // dropping the edit — unless the user has typed since, in which
          // case a newer snapshot already owns the baseline.
          if (identical(_baseline, snapshot)) _baseline = previous;
          if (publish && _publishOwed) widget.onSaved(_entry);
          // Nothing left to publish, and it has been reported.
          if (deleted) _publishOwed = false;
          return;
        }
        _publishOwed = true;
        _savesSeen = saved.saves;
        _adopt(saved.entry, notify: publish);
      },
      onError: () {
        if (identical(_baseline, snapshot)) _baseline = previous;
      },
    );
    if (!publish) return _saveChain;
    publishOwed();
    return _publishChain;
  }

  /// As [_SearchEntryDialogState._adopt].
  void _adopt(DreamEntry row, {bool notify = true}) {
    _entry = row;
    if (!notify) return;
    if (mounted) setState(() {});
    widget.onSaved(row);
  }

  Future<void> _lifecycleFlush() => _save();

  /// Closes first, then saves: the popup disappearing is the user's
  /// confirmation that Enter landed, so it must not wait on the write.
  void _saveAndClose() {
    _autosaveTimer?.cancel();
    unawaited(_save());
    if (mounted) Navigator.pop(context);
  }

  /// Puts the dream back as it was when the dialog opened, writing the
  /// original over anything autosaved meanwhile, then closes.
  void _cancelAndClose() {
    _titleController.text = _opened.title;
    _bodyController.text = _opened.body;
    _notesController.text = _opened.notes ?? '';
    _entry = _entry.copyWith(
      entryDate: _opened.entryDate,
      utcOffsetMinutes: _opened.utcOffsetMinutes,
      bumpVersion: false,
    );
    _saveAndClose();
  }

  Future<void> _changeEntryDateAndTime(BuildContext buttonContext) async {
    setState(() => _isDatePickerOpen = true);
    final pickedDt = (await showContextualPopover<DateTimePick>(
      context: context,
      buttonContext: buttonContext,
      width: kDateTimeSelectorPopoverSize.width,
      height: kDateTimeSelectorPopoverSize.height,
      accentColor: widget.accentColor,
      builder: (ctx) => DateTimeSelectorPopover(
        initialDateTime: _entry.entryDate.toLocal(),
        accentColor: widget.accentColor,
      ),
    ))?.dateTime;
    if (mounted) setState(() => _isDatePickerOpen = false);
    if (pickedDt == null) return;

    // Shown immediately, then left for _save to notice. No version bump here:
    // this copy has not been written anywhere, and claiming a version the disk
    // doesn't have would outrank the row it came from.
    final updatedImmediate = _entry.copyWith(
      entryDate: pickedDt.toUtc(),
      bumpVersion: false,
    );
    if (mounted) {
      setState(() => _entry = updatedImmediate);
      widget.onSaved(updatedImmediate);
    }
    // Through _save so this joins the same per-dialog queue as everything
    // else.
    await _save();
  }

  @override
  Widget build(BuildContext context) {
    _coordinator = ref.watch(dreamWriteCoordinatorProvider);
    _remoteSync = ref.watch(remoteSyncServiceProvider);
    _dreamRepository = ref.watch(dreamRepositoryProvider);

    final accent = widget.accentColor;
    final dialogWidth = math.min(920.0, MediaQuery.sizeOf(context).width - 48);
    final short = _searchDialogIsShort(context);
    final cramped = _searchDialogIsCramped(context);
    final buttons = [
      GlassButton(onPressed: _cancelAndClose, label: 'Cancel', dense: true),
      GlassButton(
        onPressed: _saveAndClose,
        label: 'Save',
        color: accent,
        dense: true,
      ),
    ];

    final dialog = EnterToSubmitScope(
      onSubmit: () async {
        if (context.mounted) Navigator.pop(context);
      },
      // Escape keeps the edit — see the journal dialog.
      child: Actions(
        actions: <Type, Action<Intent>>{
          DismissIntent: CallbackAction<DismissIntent>(
            onInvoke: (_) {
              _saveAndClose();
              return null;
            },
          ),
        },
        child: _searchDialogFrame(
          context,
          dialog: AlertDialog(
            insetPadding: EdgeInsets.symmetric(
              horizontal: 24,
              vertical: short ? 8 : 24,
            ),
            title: short ? null : const Text('Dream'),
            contentPadding: short ? _shortDialogContentPadding : null,
            actionsPadding: short ? _shortDialogActionsPadding : null,
            content: SizedBox(
              width: dialogWidth,
              child: VoyagerScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    LabeledTextField(
                      label: 'Title',
                      controller: _titleController,
                      focusNode: _titleFocusNode,
                      textInputAction: TextInputAction.done,
                      accentColor: accent,
                      onChanged: (_) => _scheduleAutosave(),
                      onSubmitted: (_) => _saveAndClose(),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        // Shrinks at large text rather than overflowing.
                        Flexible(
                          child: Builder(
                            builder: (ctx) {
                              final local = _entry.entryDate.toLocal();
                              return SelectorPill(
                                dense: false,
                                ellipsize: true,
                                isActive: _isDatePickerOpen,
                                label:
                                    '${DateFormat.yMMMd().format(local)}'
                                    ' at ${formatTime12Hour(local)}',
                                accentColor: accent,
                                onTap: () => _changeEntryDateAndTime(ctx),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 480,
                      // The scratchpad floats over the body the way it does on
                      // the Dream Journal page — [DreamStickyNote] is a
                      // [Positioned], so it needs this Stack to sit in.
                      child: Stack(
                        children: [
                          // The same images the Dream Journal page shows for
                          // this dream, attached the same way.
                          Positioned.fill(
                            child: MediaPasteScope(
                              collection: FirestoreCollections.dreamEntries,
                              documentId: _entry.id,
                              fieldTakesBoth: true,
                              child: MediaDropTarget(
                                collection: FirestoreCollections.dreamEntries,
                                documentId: _entry.id,
                                child: TagHighlightedTextField(
                                  controller: _bodyController,
                                  focusNode: _bodyFocusNode,
                                  tagScope: TagScope.dream,
                                  onKeyEvent: _body.onKey,
                                  onChanged: _body.onChanged,
                                  cursorColor: accent,
                                  expands: true,
                                  // Lifts the last line clear of the image fan
                                  // and the sticky note.
                                  scrollPastEnd: _fanHasImages
                                      ? MediaFanStack.tallest +
                                            DreamStickyNote.edgeInset
                                      : DreamStickyNote.collapsedReach,
                                  hintText: 'Describe your dream...',
                                  decoration: const InputDecoration(
                                    filled: false,
                                    border: InputBorder.none,
                                    enabledBorder: InputBorder.none,
                                    focusedBorder: InputBorder.none,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            right: DreamStickyNote.besideInset,
                            bottom: DreamStickyNote.edgeInset,
                            child: MediaFanStack(
                              collection: FirestoreCollections.dreamEntries,
                              documentId: _entry.id,
                              accentColor: accent,
                              onHasImages: (has) {
                                if (has != _fanHasImages) {
                                  setState(() => _fanHasImages = has);
                                }
                              },
                            ),
                          ),
                          DreamStickyNote(
                            controller: _notesController,
                            focusNode: _notesFocusNode,
                            accentColor: accent,
                            onChanged: _notes.onChanged,
                          ),
                        ],
                      ),
                    ),
                    if (cramped) ...[
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        spacing: 8,
                        children: buttons,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: cramped ? null : buttons,
          ),
        ),
      ),
    );
    // Save, not the Close that unfocused Enter maps to above: the chord is an
    // explicit commit wherever the focus is.
    return CtrlEnterToSubmitScope(onSubmit: _saveAndClose, child: dialog);
  }
}

/// What [_SearchDreamDialogState] last persisted, for the dirty check. A class
/// for the same identity-comparison reason as [_EntryBaseline].
class _DreamBaseline {
  const _DreamBaseline({
    required this.title,
    required this.body,
    required this.notes,
    required this.entryDate,
  });

  final String title;
  final String body;
  final String notes;
  final DateTime entryDate;
}
