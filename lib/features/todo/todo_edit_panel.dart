import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui show BoxWidthStyle;

import 'package:flutter/material.dart';
import 'package:voyager/core/text/merge_aware_undo.dart';
import 'package:voyager/core/vim/vim_enabled_scope.dart';
import 'package:voyager/core/vim/vim_text_overlay.dart';
import 'package:voyager/core/vim/vim_text_scope.dart';
import 'package:flutter/services.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/dev/todo_sort_debug_logger.dart';
import 'package:voyager/core/media/widgets/media_gallery_strip.dart';
import 'package:voyager/core/media/widgets/media_paste_scope.dart';
import 'package:voyager/core/layout/touch_target.dart';
import 'package:voyager/core/platform/platform_info.dart';
import 'package:voyager/core/sync/firestore_collections.dart';
import 'package:voyager/core/sync/pending_text_merge.dart';
import 'package:voyager/core/sync/remote_sync_service.dart';
import 'package:voyager/core/sync/pending_flush_registry.dart';
import 'package:voyager/core/text/list_text_editing.dart';
import 'package:voyager/core/utils/ids.dart';
import 'package:voyager/core/utils/time_format.dart';
import 'package:voyager/domain/todo/todo_recurring_completion.dart';
import 'package:voyager/domain/todo/todo_task_sorting.dart';
import 'package:voyager/core/soft_delete/soft_delete_toast.dart';
import 'package:voyager/core/widgets/context_menu.dart';
import 'package:voyager/core/widgets/contextual_popover.dart';
import 'package:voyager/core/widgets/datetime_selector_popover.dart';
import 'package:voyager/core/widgets/selector_pill.dart';
import 'package:voyager/core/widgets/journal_color_flag.dart';
import 'package:voyager/core/widgets/scope_switcher.dart';
import 'package:voyager/core/widgets/enter_to_submit_scope.dart';
import 'package:voyager/core/widgets/field_scroll_padding.dart';
import 'package:voyager/core/widgets/labeled_text_field.dart';
import 'package:voyager/core/widgets/repeat_selector_popover.dart';
import 'package:voyager/core/reminders/reminder_engine.dart';
import 'package:voyager/domain/models/reminder_models.dart';
import 'package:voyager/features/notifications/reminder_bell_button.dart';
import 'package:voyager/domain/models/recurrence_rule.dart';
import 'package:voyager/core/widgets/clamp_to_target_bounds.dart';
import 'package:voyager/core/widgets/glass_button.dart';
import 'package:voyager/domain/models/todo_models.dart';
import 'package:voyager/domain/services/recurrence_engine.dart';
import 'package:voyager/features/analytics/tracker_entry_row.dart'
    show QuickDelayedDragStartListener;
import 'package:voyager/features/todo/todo_list_actions.dart';
import 'package:voyager/features/todo/todo_subtask_draft_store.dart';
import 'package:voyager/core/widgets/scroll_offset_isolate.dart';
import 'package:voyager/core/widgets/tag_highlighted_text_field.dart';
import 'package:voyager/core/widgets/voyager_checkbox.dart';
import 'package:voyager/features/shell/shell_back_interceptor.dart';

/// The metric every field in this panel takes, matching the one the Jobs and
/// Rankings editors share (`jobsFieldContentPadding`). Not imported from jobs:
/// a shared number is not worth a feature-to-feature dependency.
const _fieldContentPadding = EdgeInsets.symmetric(horizontal: 14, vertical: 14);

class TodoEditPanel extends ConsumerStatefulWidget {
  const TodoEditPanel({
    super.key,
    required this.task,
    required this.onClose,
    required this.onChanged,
    required this.onToggleCompleted,
    this.onTaskOptimistic,
    this.onSortBatchApplied,
    this.listColor,
    this.lists = const [],
  });

  final TodoTask task;
  final VoidCallback onClose;
  final VoidCallback onChanged;

  /// Ticks the task off (or back on) through the page's own completion path,
  /// so the panel's checkbox and the row's are the same action.
  final ValueChanged<bool> onToggleCompleted;
  final ValueChanged<TodoTask>? onTaskOptimistic;
  final ValueChanged<TodoSortBatch>? onSortBatchApplied;
  final int? listColor;
  final List<TodoListModel> lists;

  @override
  ConsumerState<TodoEditPanel> createState() => _TodoEditPanelState();
}

class _TodoEditPanelState extends ConsumerState<TodoEditPanel> {
  static const _saveDebounce = Duration(milliseconds: 400);

  late final TextEditingController _titleController;
  late final TextEditingController _notesController;

  /// Undo that leaves another device's merged-in notes alone (BUG-237).
  late final MergeAwareUndoController _notesUndo;
  late final TextEditingController _subtaskController;
  late final FocusNode _titleFocusNode;
  late final FocusNode _notesFocusNode;
  late final FocusNode _subtaskFocusNode;
  late final TodoSubtaskDraftStore _subtaskDrafts;

  /// The task whose draft the add-subtask field is holding, or null while
  /// that draft is still loading — so neither the hand-off's clear() nor the
  /// load filling the field is saved over the wrong task's draft.
  String? _subtaskDraftTaskId;
  final GlobalKey _subtaskListKey = GlobalKey();
  DateTime? _dueDate;
  bool _dueHasTime = false;
  late RecurrenceRule _recurrence;
  bool _isRepeatPickerOpen = false;
  List<TodoTask> _subtasks = [];
  RemoteSyncService? _remoteSync;
  PendingTextMergeListener? _pendingTextMergeListener;
  late String _lastNonEmptyTitle;
  Timer? _titleSaveTimer;
  Timer? _notesSaveTimer;
  final _restoreFence = RestoreFence();
  var _lastNotesText = '';

  late final Future<void> Function() _lifecycleFlushCallback;
  // Captured up front so a pending text edit can still be flushed from
  // dispose(), where `ref` is already off limits. Same pattern as
  // _TodoPageState's completion queue.
  late final ProviderContainer _container;

  /// Lets Android Back close the panel, with its edits saved, before it
  /// leaves the page (BUG-448).
  late final VoidCallback _removeBackInterceptor;

  bool _handleSystemBack() {
    if (!mounted) return false;
    // The page stays mounted while other sections show.
    if (!TickerMode.getValuesNotifier(context).value.enabled) return false;
    unawaited(_close());
    return true;
  }

  @override
  void initState() {
    super.initState();
    _container = ProviderScope.containerOf(context, listen: false);
    _removeBackInterceptor = ShellBackInterceptors.instance.register(
      _handleSystemBack,
    );
    _lifecycleFlushCallback = _lifecycleFlush;
    PendingFlushRegistry.instance.register(_lifecycleFlushCallback);
    _lastNonEmptyTitle = widget.task.title;
    _titleController = TextEditingController(text: widget.task.title);
    _notesController = TextEditingController(text: widget.task.notes ?? '');
    _notesUndo = MergeAwareUndoController(_notesController);
    _lastNotesText = _notesController.text;
    _titleFocusNode = FocusNode();
    _titleFocusNode.onKeyEvent = _handleTitleKey;
    _notesFocusNode = FocusNode();
    _notesFocusNode.addListener(_handleNotesFocusChanged);
    _notesFocusNode.onKeyEvent = _handleNotesKey;
    _subtaskController = TextEditingController();
    _subtaskController.addListener(_saveSubtaskDraft);
    _subtaskFocusNode = FocusNode();
    _subtaskFocusNode.onKeyEvent = _handleSubtaskKey;
    _subtaskDrafts = ref.read(todoSubtaskDraftStoreProvider);
    _loadSubtaskDraft();
    _dueDate = widget.task.dueDate;
    _dueHasTime = widget.task.dueHasTime;
    _recurrence = widget.task.recurrence;
    _loadSubtasks();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _remoteSync = ref.read(remoteSyncServiceProvider);
      _registerPendingNotesListener(widget.task.id);
      _setNotesEditingFlag(_notesFocusNode.hasFocus);
      _beginEditingSession(_remoteSync!);
    });
  }

  /// Preloads the remote character-op chain for this task's notes. Best effort:
  /// if it never lands (offline, permission denied) the notes field still edits
  /// against a locally seeded session, so this must never gate the UI.
  void _beginEditingSession(RemoteSyncService remoteSync) {
    unawaited(
      remoteSync
          .prepareEditingSession(
            collection: FirestoreCollections.todoTasks,
            documentId: widget.task.id,
            initialText: _notesController.text,
          )
          .catchError((Object error) {
            debugPrint('Todo notes editing session failed to prepare: $error');
          }),
    );
  }

  bool _isDatePickerOpen = false;

  @override
  void didUpdateWidget(covariant TodoEditPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.task.id != widget.task.id) {
      _handOffFrom(oldWidget.task);
      _lastNonEmptyTitle = widget.task.title;
      _titleController.text = widget.task.title;
      _notesController.text = widget.task.notes ?? '';
      _notesUndo.reset();
      _lastNotesText = _notesController.text;
      _dueDate = widget.task.dueDate;
      _dueHasTime = widget.task.dueHasTime;
      _recurrence = widget.task.recurrence;
      // Cleared, not left to the query below: until it resolves the panel
      // would otherwise still be listing the previous task's subtasks, and
      // the draft in the add-subtask field belongs to that task too. It's
      // already saved under that task; this one's is loaded in its place.
      _subtasks = const [];
      _subtaskDraftTaskId = null;
      _subtaskController.clear();
      _loadSubtasks();
      _loadSubtaskDraft();
      _registerPendingNotesListener(widget.task.id);
      _setNotesEditingFlag(_notesFocusNode.hasFocus);
      _beginEditingSession(ref.read(remoteSyncServiceProvider));
    } else if (oldWidget.task.dueDate != widget.task.dueDate ||
        oldWidget.task.dueHasTime != widget.task.dueHasTime) {
      // Same task, but its due date changed externally (e.g. via the row's
      // right-click menu while this panel is open). Sync the locally-held
      // _dueDate so the pill updates instantly instead of only after the user
      // reselects the task.
      _dueDate = widget.task.dueDate;
      _dueHasTime = widget.task.dueHasTime;
      _recurrence = widget.task.recurrence;
    }
  }

  /// Everything [dispose] does for the task the panel is leaving, when it is
  /// being pointed at another one instead of going away.
  ///
  /// The page used to key this widget on the task id, so every hand-off
  /// destroyed the State and built a new one — a full unmount and remount of
  /// the panel, fresh controllers, and a Firestore flush plus a new editing
  /// session, per step. Walking search matches with Enter does that at the
  /// keyboard's repeat rate, which is what made the walk stutter.
  void _handOffFrom(TodoTask from) {
    // The debounced timers save through widget.task.id, which is already the
    // new task by the time they would fire, so pending text has to be flushed
    // here against the id it was typed for. Same reasoning as dispose().
    final hasPendingText =
        (_titleSaveTimer?.isActive ?? false) ||
        (_notesSaveTimer?.isActive ?? false);
    _titleSaveTimer?.cancel();
    _notesSaveTimer?.cancel();
    final notesAtHandOff = _notesController.text;
    if (hasPendingText) {
      unawaited(
        _savePendingText(
          taskId: from.id,
          title: _titleController.text.trim(),
          notes: notesAtHandOff.trim(),
        ),
      );
    }
    _unregisterPendingNotesListener(from.id);
    final remoteSync = _remoteSync;
    if (remoteSync == null) return;
    remoteSync.setDocumentEditing(
      collection: FirestoreCollections.todoTasks,
      documentId: from.id,
      isEditing: false,
    );
    // Unlike dispose(), the merge result is dropped rather than written back
    // to the notes field: that field is showing the *new* task now.
    unawaited(
      remoteSync
          .applyPendingTodoTaskNotesMerge(
            taskId: from.id,
            currentLocalNotes: notesAtHandOff,
          )
          .then(
            (_) => remoteSync.flushDocument(
              FirestoreCollections.todoTasks,
              from.id,
            ),
          ),
    );
  }

  void _registerPendingNotesListener(String taskId) {
    final RemoteSyncService remoteSync =
        _remoteSync ?? ref.read(remoteSyncServiceProvider);
    _remoteSync = remoteSync;
    _pendingTextMergeListener ??= _handlePendingNotesMerge;
    remoteSync.addPendingTextMergeListener(
      collection: FirestoreCollections.todoTasks,
      documentId: taskId,
      listener: _pendingTextMergeListener!,
    );
  }

  void _unregisterPendingNotesListener(String taskId) {
    final remoteSync = _remoteSync;
    if (remoteSync == null || _pendingTextMergeListener == null) return;
    remoteSync.removePendingTextMergeListener(
      collection: FirestoreCollections.todoTasks,
      documentId: taskId,
      listener: _pendingTextMergeListener!,
    );
  }

  void _setNotesEditingFlag(bool isEditing) {
    final remoteSync = _remoteSync;
    if (remoteSync == null) return;
    remoteSync.setDocumentEditing(
      collection: FirestoreCollections.todoTasks,
      documentId: widget.task.id,
      isEditing: isEditing,
    );
  }

  void _handleNotesFocusChanged() {
    if (!mounted) return;
    _setNotesEditingFlag(_notesFocusNode.hasFocus);
    if (!_notesFocusNode.hasFocus) {
      unawaited(_applyPendingNotesMerge());
    }
  }

  bool _handlePendingNotesMerge(PendingTextMergeEvent event) {
    if (!mounted || widget.task.id != event.documentId) return false;

    final value = event.mergedInto(_notesController.value);
    if (value == null) return false;

    _notesUndo.applyRemote(
      value,
      previousRemoteText: event.previousRemoteText,
      remoteText: event.remoteText,
    );
    // The next keystroke is diffed from [_lastNotesText]. Left at the
    // pre-merge text, that diff carried the remote change back up as this
    // device's own edit.
    _lastNotesText = value.text;
    if (!event.alreadySaved) _scheduleNotesSave(value.text);
    return true;
  }

  Future<void> _applyPendingNotesMerge() async {
    final remoteSync = _remoteSync;
    if (remoteSync == null) return;
    final taskId = widget.task.id;
    final merged = await remoteSync.applyPendingTodoTaskNotesMerge(
      taskId: taskId,
      currentLocalNotes: _notesController.text,
    );
    // Selecting another task blurs the notes, which starts this, and points
    // the panel at that task before it completes: the merged text belongs to
    // the task it was started for, never to the field now (BUG-236).
    if (merged != null && mounted && widget.task.id == taskId) {
      final before = _notesController.text;
      final text = merged.notes ?? '';
      _notesUndo.applyRemote(
        TextEditingValue(text: text),
        previousRemoteText: before,
        remoteText: text,
      );
      _lastNotesText = _notesController.text;
    }
  }

  Future<void> _loadSubtasks() async {
    final taskId = widget.task.id;
    final subtasks = await ref
        .read(todoRepositoryProvider)
        .listSubtasks(taskId);
    // A reload can be under way as the panel moves to another task.
    if (mounted && widget.task.id == taskId) {
      setState(() => _subtasks = subtasks);
    }
  }

  Future<void> _loadSubtaskDraft() async {
    final taskId = widget.task.id;
    final draft = await _subtaskDrafts.load(taskId);
    if (!mounted || widget.task.id != taskId) return;
    // Anything typed while the load was in flight wins over the stored draft.
    if (_subtaskController.text.isEmpty && draft != null) {
      _subtaskController.text = draft;
    }
    _subtaskDraftTaskId = taskId;
    _saveSubtaskDraft();
  }

  void _saveSubtaskDraft() {
    final taskId = _subtaskDraftTaskId;
    if (taskId == null) return;
    _subtaskDrafts.save(taskId, _subtaskController.text);
  }

  @override
  void dispose() {
    _removeBackInterceptor();
    PendingFlushRegistry.instance.unregister(_lifecycleFlushCallback);
    // Flush, don't drop. Title and notes are debounced by _saveDebounce, and
    // _close() is only one of the ways this panel goes away: the page also
    // calls _closeEditPanel() when the list dropdown changes, when a list is
    // created or deleted, and when the task is deleted. Those start the 270ms
    // reverse animation and unmount this State at the end of it — under the
    // 400ms debounce — so cancelling here lost the edit outright. Typing a
    // title and immediately switching lists lost it every time.
    //
    // PendingFlushRegistry doesn't cover this: it only fires on app/window
    // lifecycle, and the shell keeps every page mounted, so nothing else runs.
    final hasPendingText =
        (_titleSaveTimer?.isActive ?? false) ||
        (_notesSaveTimer?.isActive ?? false);
    _titleSaveTimer?.cancel();
    _notesSaveTimer?.cancel();
    if (hasPendingText) {
      // Snapshot now — the controllers are disposed further down this method.
      unawaited(
        _savePendingText(
          taskId: widget.task.id,
          title: _titleController.text.trim(),
          notes: _notesController.text.trim(),
        ),
      );
    }
    _unregisterPendingNotesListener(widget.task.id);
    _setNotesEditingFlag(false);
    _notesFocusNode.removeListener(_handleNotesFocusChanged);
    final remoteSync = _remoteSync;
    if (remoteSync != null) {
      unawaited(
        _applyPendingNotesMerge().then((_) async {
          await remoteSync.flushDocument(
            FirestoreCollections.todoTasks,
            widget.task.id,
          );
        }),
      );
    }
    _titleController.dispose();
    _notesUndo.dispose();
    _notesController.dispose();
    _titleFocusNode.dispose();
    _notesFocusNode.dispose();
    _subtaskController.dispose();
    _subtaskFocusNode.dispose();
    super.dispose();
  }

  Color get _listAccentColor {
    final theme = Theme.of(context);
    return widget.listColor == null
        ? theme.colorScheme.primary
        : Color(widget.listColor!);
  }

  KeyEventResult _handleTitleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.tab &&
        !HardwareKeyboard.instance.isShiftPressed) {
      _notesFocusNode.requestFocus();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _handleNotesChanged(String value) {
    applyListEditing(
      controller: _notesController,
      previousText: _lastNotesText,
    );
    final updated = _notesController.text;
    final notes = updated.trim();
    widget.onTaskOptimistic?.call(
      notes.isEmpty
          ? widget.task.copyWith(clearNotes: true)
          : widget.task.copyWith(notes: notes),
    );
    ref
        .read(remoteSyncServiceProvider)
        .recordTodoNotesChange(
          taskId: widget.task.id,
          before: _lastNotesText,
          after: updated,
        );
    _lastNotesText = updated;
    _scheduleNotesSave(updated);
  }

  KeyEventResult _handleNotesKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.tab) {
      final outdent = HardwareKeyboard.instance.isShiftPressed;
      // A snippet trigger or tabstop at the caret takes Tab first
      // (SNIPPET.md §4.5); the key goes on up to the snippet layer.
      if (!VimTextScope.snippetWantsTab(node.context) &&
          handleListTab(controller: _notesController, outdent: outdent)) {
        // Tab/Backspace mutate the controller directly, bypassing
        // TextField.onChanged — route through the same handler typing uses
        // so the edit gets saved and the CRDT character-op session (which
        // assumes `before` always matches its actual current text) doesn't
        // silently desync.
        _handleNotesChanged(_notesController.text);
        return KeyEventResult.handled;
      }
      if (!outdent) {
        _subtaskFocusNode.requestFocus();
        return KeyEventResult.handled;
      }
      // Nothing left to outdent. Swallow it rather than letting default
      // traversal run — backwards from here is whatever widget happens to sit
      // above the field, so Shift+Tab would kick the caret out of the notes
      // and onto the "Reset due date" button mid-edit.
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.backspace) {
      if (handleListBackspace(controller: _notesController)) {
        _handleNotesChanged(_notesController.text);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (event.logicalKey != LogicalKeyboardKey.enter) {
      return KeyEventResult.ignored;
    }
    if (HardwareKeyboard.instance.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    if (isOnListLine(_notesController)) {
      // Let the newline through so list-continuation/clean-exit (wired via
      // onChanged) handles it, instead of closing the panel.
      return KeyEventResult.ignored;
    }
    unawaited(_close());
    return KeyEventResult.handled;
  }

  KeyEventResult _handleSubtaskKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.enter &&
        !HardwareKeyboard.instance.isShiftPressed) {
      _addSubtask();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _lifecycleFlush() async {
    await _save();
  }

  Future<void> _save({
    String? title,
    String? notes,
    DateTime? dueDate,
    bool? dueHasTime,
    RecurrenceRule? recurrence,
    bool clearDueDate = false,
    String? listId,
    bool reorderDueDate = false,
    // _close() passes false: the parent already re-invalidates the task
    // list itself once the close animation's dismissed status fires (see
    // TodoPage's _panelController status listener), so onChanged here would
    // just be a second, redundant full-list invalidation — one that, unlike
    // the deferred one, lands while the close animation is still playing
    // and competes with it for frame budget.
    bool notifyChanged = true,
  }) async {
    // The fields hold the task as it was before a restore; see [RestoreFence].
    if (_restoreFence.isStale) return;
    // Everything `_save` needs is read before the first await. _close() calls
    // this with unawaited() while starting a 270ms animation that ends in this
    // State being disposed, and _applyPendingNotesMerge is a network-backed
    // merge — slowest on exactly the offline/slow connections where it is most
    // likely to outlive the close. Afterwards `ref` would throw and the
    // controllers would be disposed.
    final repo = ref.read(todoRepositoryProvider);
    final remoteSync = ref.read(remoteSyncServiceProvider);
    final rawTitle = title ?? _titleController.text.trim();
    final rawNotes = notes ?? _notesController.text.trim();
    await _applyPendingNotesMerge();
    // The merge above may have rewritten the notes field; prefer its result
    // when this State is still alive to read it.
    final notesText =
        notes ?? (mounted ? _notesController.text.trim() : rawNotes);
    var titleText = rawTitle;
    if (titleText.isEmpty) {
      titleText = _lastNonEmptyTitle;
      if (mounted) _titleController.text = titleText;
    }

    // Rebase on the stored row rather than the page's snapshot. widget.task
    // can be arbitrarily stale — the page skips rebuilding the panel when a
    // change isn't sort-relevant — so a full-document write built from it
    // reverts whatever else landed while the panel was open.
    final stored = await repo.getTask(widget.task.id);
    // A missing row means the task was hard-deleted; writing would resurrect it.
    if (stored == null) return;
    if (_closeIfDeleted(stored)) return;

    final effectiveDue = clearDueDate ? null : (dueDate ?? _dueDate);
    final effectiveHasTime = clearDueDate ? false : (dueHasTime ?? _dueHasTime);
    // Against the stored row too: the move put an optimistic copy carrying
    // the destination into the page, and by the time the read above returns
    // the page may already have handed that copy to this panel as
    // widget.task, which would make the move look like no change (BUG-227).
    final listMoved = listId != null && listId != stored.listId;
    final dueSortChanged =
        !widget.task.isSubtask &&
        (reorderDueDate || clearDueDate || effectiveDue != widget.task.dueDate);

    final effectiveRule = recurrence ?? _recurrence;
    // A manual reschedule re-anchors; an incidental save (a rename, a repeat
    // change) leaves the frozen anchor where it is. The reschedule half of that
    // policy is shared with the row's context menu — see
    // [rescheduledRecurrenceAnchor] for why the anchor may not simply follow
    // the due date.
    final rescheduled = dueDate != null || clearDueDate;
    final anchor = rescheduled
        ? rescheduledRecurrenceAnchor(rule: effectiveRule, newDue: effectiveDue)
        : (effectiveRule.repeats
              ? (stored.recurrenceAnchor ?? effectiveDue)
              : null);

    final baseUpdate = stored.copyWith(
      title: titleText,
      listId: listId,
      notes: notesText.isEmpty ? null : notesText,
      clearNotes: notesText.isEmpty,
      dueDate: effectiveDue,
      dueHasTime: effectiveHasTime,
      clearDueDate: clearDueDate,
      recurrence: effectiveRule,
      recurrenceAnchor: anchor,
      clearRecurrenceAnchor: anchor == null,
    );

    if (listMoved) {
      final sourceListId = stored.listId;
      final destSiblings = await repo.listTasks(listId);
      final destActive = activeTopLevelTasks(destSiblings);
      final batch = applyTaskListMove(baseUpdate, destActive);
      final savedTask = batch.tasks
          .firstWhere((t) => t.id == widget.task.id, orElse: () => baseUpdate)
          .copyWith(
            title: baseUpdate.title,
            listId: baseUpdate.listId,
            notes: baseUpdate.notes,
            clearNotes: baseUpdate.notes == null,
            dueDate: baseUpdate.dueDate,
            dueHasTime: baseUpdate.dueHasTime,
            clearDueDate: clearDueDate,
            dueDateSetAt: baseUpdate.dueDateSetAt,
            clearDueDateSetAt: clearDueDate,
          );
      await saveTaskListMove(
        repo,
        remoteSync,
        task: savedTask,
        writes: [
          for (final task in batch.tasks)
            if (task.id != widget.task.id) task,
          savedTask,
        ],
      );
      ref.invalidate(todoTasksProvider);
      ref.invalidate(todoTasksProvider(sourceListId));
      ref.invalidate(todoTasksProvider(listId));
      ref.invalidate(allTodoTasksProvider);
      widget.onTaskOptimistic?.call(savedTask);
      widget.onSortBatchApplied?.call(batch);
      logTodoSortDebug(
        ref.read(todoSortDebugLoggerProvider),
        'LIST_MOVE',
        task: savedTask,
        details: 'from $sourceListId to $listId',
      );
    } else if (dueSortChanged) {
      final siblings = await repo.listTasks(widget.task.listId);
      final active = activeTopLevelTasks(siblings);
      final batch = applyDueDateChange(
        widget.task,
        active,
        dueDate: effectiveDue,
        clearDueDate: clearDueDate,
        dueHasTime: effectiveHasTime,
      );
      TodoTask? savedTask;
      for (final task in batch.tasks) {
        final toSave = task.id == widget.task.id
            ? task.copyWith(
                title: baseUpdate.title,
                listId: baseUpdate.listId,
                notes: baseUpdate.notes,
                clearNotes: baseUpdate.notes == null,
              )
            : task;
        if (toSave.id == widget.task.id) {
          savedTask = toSave;
        }
        await repo.upsertTask(toSave);
        remoteSync.pushTodoTaskInBackground(toSave);
      }
      widget.onSortBatchApplied?.call(batch);
      logTodoSortDebug(
        ref.read(todoSortDebugLoggerProvider),
        clearDueDate ? 'DUE_DATE_CLEARED' : 'DUE_DATE_CHANGED',
        task: savedTask ?? baseUpdate,
        details: _dueDateChangeDetails(
          previous: widget.task,
          next: savedTask ?? baseUpdate,
          clearDueDate: clearDueDate,
        ),
      );
    } else {
      // _close() calls _save() with no arguments on every close, including
      // ones where nothing was actually edited (just opening a task to look
      // at it) — without this check that unconditionally cost a local DB
      // write plus a Firestore push, right as the close animation started
      // playing, on every single close.
      final unchanged =
          titleText == widget.task.title &&
          (notesText.isEmpty
              ? widget.task.notes == null
              : notesText == widget.task.notes) &&
          effectiveDue == widget.task.dueDate &&
          // Against the stored row: the instant is unchanged, so only the
          // flag says this is an edit, and widget.task may already be the
          // optimistic copy carrying it (as in BUG-227).
          effectiveHasTime == stored.dueHasTime &&
          effectiveRule == widget.task.recurrence &&
          anchor == widget.task.recurrenceAnchor;
      if (!unchanged) {
        await repo.upsertTask(baseUpdate);
        unawaited(
          remoteSync.flushDocument(
            FirestoreCollections.todoTasks,
            widget.task.id,
          ),
        );
        remoteSync.pushTodoTaskInBackground(baseUpdate);
      }
    }
    if (notifyChanged) widget.onChanged();
  }

  /// Closes the panel when [stored] — the row a save just read — has been
  /// deleted since it opened, on another device or in the trash. The save is
  /// dropped either way: written, the panel's title and notes went into the
  /// trashed row, or back into one erased for good (BUG-245, BUG-248).
  ///
  /// Read after an await, [stored] may be a task the panel has since left:
  /// its save is dropped, but the panel stays open on the task it now shows.
  bool _closeIfDeleted(TodoTask stored) {
    if (stored.deletedAt == null) return false;
    if (mounted && stored.id == widget.task.id) widget.onClose();
    return true;
  }

  Future<void> _close() async {
    if (mounted) widget.onClose();
    // _save() writes both fields from the live controllers, so the debounced
    // timers have nothing left to contribute — retiring them here keeps
    // dispose() from issuing a second, redundant write for the same text.
    _titleSaveTimer?.cancel();
    _notesSaveTimer?.cancel();
    unawaited(_save(notifyChanged: false));
  }

  /// Writes debounced title/notes text that never made it to its timer.
  ///
  /// Reads through [_container] rather than `ref`, and re-reads the row before
  /// writing so this only ever changes the two fields it owns — a full-document
  /// write built from [widget.task] would undo anything else that landed while
  /// the panel was open.
  Future<void> _savePendingText({
    required String taskId,
    required String title,
    required String notes,
  }) async {
    if (_restoreFence.isStale) return;
    final latest = await _container
        .read(todoRepositoryProvider)
        .getTask(taskId);
    if (latest == null) return;
    final updated = latest.copyWith(
      title: title.isEmpty ? _lastNonEmptyTitle : title,
      notes: notes.isEmpty ? null : notes,
      clearNotes: notes.isEmpty,
    );
    await _container
        .read(remoteSyncServiceProvider)
        .saveTodoTaskThenScheduleUpload(updated);
  }

  void _scheduleTitleSave(String value) {
    _titleSaveTimer?.cancel();
    _titleSaveTimer = Timer(_saveDebounce, () {
      if (!mounted) return;
      unawaited(_onTitleChanged(value));
    });
  }

  void _scheduleNotesSave(String value) {
    _notesSaveTimer?.cancel();
    _notesSaveTimer = Timer(_saveDebounce, () {
      if (!mounted) return;
      unawaited(_onNotesChanged(value));
    });
  }

  Future<void> _onNotesChanged(String value) async {
    final remoteSync = ref.read(remoteSyncServiceProvider);
    final repo = ref.read(todoRepositoryProvider);
    final notes = value.trim();
    // One indexed lookup by primary key. This used to walk every list and
    // linear-scan its tasks — a query per list plus a scan, every 400ms while
    // the user types, to fetch a single row.
    final baseline = await repo.getTask(widget.task.id);
    if (baseline == null || _closeIfDeleted(baseline)) return;

    final updated = baseline.copyWith(
      notes: notes.isEmpty ? null : notes,
      clearNotes: notes.isEmpty,
      bumpVersion: false,
    );
    await remoteSync.saveTodoTaskThenScheduleUpload(updated);
  }

  Future<void> _onTitleChanged(String value) async {
    final title = value.trim();
    if (title.isNotEmpty) {
      _lastNonEmptyTitle = title;
    }
    if (title.isEmpty) return;
    // Re-read rather than building a full-document write from widget.task.
    // Notes are saved through _taskOverrides, and onTaskOptimistic's non-sort
    // branch deliberately skips setState when nothing sort-relevant changed —
    // so widget.task can hold pre-edit notes indefinitely, and writing it back
    // reverted notes the user had typed moments earlier.
    final latest = await ref
        .read(todoRepositoryProvider)
        .getTask(widget.task.id);
    if (latest == null || _closeIfDeleted(latest)) return;
    await ref
        .read(remoteSyncServiceProvider)
        .saveTodoTaskThenScheduleUpload(latest.copyWith(title: title));
  }

  Future<void> _onTitleSubmitted(String value) async {
    if (mounted) _notesFocusNode.requestFocus();
    final title = value.trim();
    if (title.isEmpty) return;
    _titleSaveTimer?.cancel();
    final updated = widget.task.copyWith(title: title);
    widget.onTaskOptimistic?.call(updated);
    unawaited(_save(title: title));
  }

  Future<void> _moveToList(String listId) async {
    if (listId == widget.task.listId) return;
    final updated = widget.task.copyWith(listId: listId);
    widget.onTaskOptimistic?.call(updated);
    unawaited(_save(listId: listId));
  }

  Future<void> _openRepeatPicker(BuildContext buttonContext) async {
    setState(() => _isRepeatPickerOpen = true);
    final rule = await showContextualPopover<RecurrenceRule>(
      context: context,
      buttonContext: buttonContext,
      width: kRepeatPopoverWidth,
      accentColor: _listAccentColor,
      builder: (ctx) => RepeatSelectorPopover(
        initialRule: _recurrence,
        anchor: (_dueDate ?? DateTime.now()).toLocal(),
        accentColor: _listAccentColor,
      ),
    );
    if (!mounted) return;
    setState(() {
      _isRepeatPickerOpen = false;
      if (rule != null) _recurrence = rule;
    });
    if (rule != null) {
      widget.onTaskOptimistic?.call(widget.task.copyWith(recurrence: rule));
      unawaited(_save(recurrence: rule));
    }
  }

  /// Sets the task's reminder bell, which saves at once like every other
  /// control on this panel.
  Future<void> _setReminder(int? offsetMinutes) async {
    // Captured first: the panel may close while the write runs.
    final container = ProviderScope.containerOf(context, listen: false);
    final changed = await setEntityReminder(
      container.read(reminderRepositoryProvider),
      kind: ReminderSourceKind.todo,
      entityId: widget.task.id,
      offsetMinutes: offsetMinutes,
    );
    if (!changed) return;
    container.invalidate(entityRemindersProvider);
    if (offsetMinutes != null) {
      unawaited(container.read(reminderOsNotifierProvider).requestPermission());
    }
  }

  Future<void> _clearDueDate() async {
    final hadDueDate = widget.task.dueDate != null;
    setState(() {
      _dueDate = null;
      _dueHasTime = false;
    });
    widget.onTaskOptimistic?.call(widget.task.copyWith(clearDueDate: true));
    unawaited(_save(clearDueDate: true, reorderDueDate: hadDueDate));
  }

  Future<void> _addSubtask() async {
    final title = _subtaskController.text.trim();
    if (title.isEmpty) {
      _subtaskFocusNode.requestFocus();
      return;
    }
    _subtaskController.clear();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _subtaskFocusNode.requestFocus();
    });

    final minSortOrder = _subtasks.isEmpty
        ? 0
        : _subtasks.map((e) => e.sortOrder).reduce(math.min);

    final now = utcNow();
    final subtask = TodoTask(
      id: newId(),
      listId: widget.task.listId,
      parentTaskId: widget.task.id,
      title: title,
      sortOrder: minSortOrder - 1,
      createdAt: now,
      updatedAt: now,
    );
    // Written now, not behind a delay and a `mounted` check: the field is
    // already cleared, so closing the panel inside that window dropped the
    // subtask the user had just typed. Only the list update needs the panel.
    setState(() => _subtasks = [subtask, ..._subtasks]);
    final repo = ref.read(todoRepositoryProvider);
    final remoteSync = ref.read(remoteSyncServiceProvider);
    await repo.upsertTask(subtask);
    remoteSync.pushTodoTaskInBackground(subtask);
    if (mounted) widget.onChanged();
  }

  /// Applies [change] to [subtask] as it is on disk now, not as this panel
  /// loaded it: the list is read once on open, so a row built from it undid
  /// whatever another device or the page changed since, and a tombstone built
  /// from a stale version lost to the newer copy and came back.
  ///
  /// Returns the written row, or null when the subtask no longer exists.
  Future<TodoTask?> _writeSubtask(
    TodoTask subtask,
    TodoTask Function(TodoTask current) change,
  ) async {
    final repo = ref.read(todoRepositoryProvider);
    final remoteSync = ref.read(remoteSyncServiceProvider);
    final current = await repo.getTask(subtask.id);
    if (current == null) return null;
    final updated = change(current);
    await repo.upsertTask(updated);
    remoteSync.pushTodoTaskInBackground(updated);
    return updated;
  }

  Future<void> _toggleSubtask(TodoTask subtask, bool completed) async {
    setState(() {
      final index = _subtasks.indexWhere((s) => s.id == subtask.id);
      if (index != -1) {
        _subtasks[index] = subtask.copyWith(completed: completed);
      }
    });
    final repo = ref.read(todoRepositoryProvider);
    final remoteSync = ref.read(remoteSyncServiceProvider);
    TodoTask? before;
    final written = await _writeSubtask(subtask, (current) {
      before = current;
      return current.copyWith(completed: completed);
    });
    if (written == null) return;
    await recordTodoCompletionChange(
      repo: repo,
      sync: remoteSync,
      before: before!,
      after: written,
    );
    if (mounted) widget.onChanged();
  }

  Future<void> _renameSubtask(TodoTask subtask, String title) async {
    final trimmed = title.trim();
    if (trimmed.isEmpty || trimmed == subtask.title) return;
    setState(() {
      final index = _subtasks.indexWhere((s) => s.id == subtask.id);
      if (index != -1) _subtasks[index] = subtask.copyWith(title: title);
    });
    final written = await _writeSubtask(
      subtask,
      (current) => current.copyWith(title: title),
    );
    if (written != null && mounted) widget.onChanged();
  }

  Future<void> _deleteSubtask(TodoTask subtask) async {
    // Captured while this widget is certainly mounted: the toast that offers
    // the undo outlives the row it deleted, and a `WidgetRef` would not.
    final container = ProviderScope.containerOf(context, listen: false);
    final overlay = Overlay.of(context, rootOverlay: true);

    setState(() {
      _subtasks.removeWhere((s) => s.id == subtask.id);
    });
    final deleted = await _writeSubtask(
      subtask,
      (current) => current.copyWith(deletedAt: utcNow()),
    );
    if (deleted == null) return;
    if (mounted) widget.onChanged();

    // No confirm dialog on a subtask — it is a one-line row, and asking twice
    // costs more than the delete does. The undo is what makes that safe.
    showSoftDeleteUndoToast(
      overlay: overlay,
      message: deletedMessage(subtask.title, fallback: 'subtask'),
      restore: () => _undoSubtaskDelete(container, deleted),
    );
  }

  /// Brings back a subtask the toast's Undo was pressed for.
  ///
  /// The panel keeps its own [_subtasks] list rather than re-reading on every
  /// change, so the row has to be put back into it at the position it held —
  /// [_subtasks] is ordered by `sortOrder`, and appending would move the
  /// restored row to the bottom of a list the user did not reorder.
  ///
  /// Rebuilt field by field rather than `copyWith`'d, because `copyWith` reads
  /// `deletedAt ?? this.deletedAt` and so cannot clear a tombstone.
  Future<void> _undoSubtaskDelete(
    ProviderContainer container,
    TodoTask subtask,
  ) async {
    final repo = container.read(todoRepositoryProvider);
    // The version is resolved against disk rather than against the snapshot —
    // see [restoreVersionFrom].
    final current = await repo.getTask(subtask.id);
    abortIfAlreadyRestored(
      found: current != null,
      deletedAt: current?.deletedAt,
    );
    final restored = TodoTask(
      id: subtask.id,
      createdAt: subtask.createdAt,
      updatedAt: utcNow(),
      version: restoreVersionFrom(
        preDeleteVersion: subtask.version,
        currentVersion: current?.version,
      ),
      listId: subtask.listId,
      title: subtask.title,
      notes: subtask.notes,
      dueDate: subtask.dueDate,
      dueHasTime: subtask.dueHasTime,
      completed: subtask.completed,
      completedAt: subtask.completedAt,
      completedUtcOffsetMinutes: subtask.completedUtcOffsetMinutes,
      starred: subtask.starred,
      sortOrder: subtask.sortOrder,
      dueDateSetAt: subtask.dueDateSetAt,
      parentTaskId: subtask.parentTaskId,
      recurrence: subtask.recurrence,
      recurrenceAnchor: subtask.recurrenceAnchor,
      origin: subtask.origin,
    );
    await repo.upsertTask(restored);
    container
        .read(remoteSyncServiceProvider)
        .pushTodoTaskInBackground(restored);
    // Unconditional, and through the container: the panel is closed by the
    // user in the ordinary course of things, and closing it is the likeliest
    // thing to happen during an eight-second undo window. These providers are
    // `keepAlive`, so an invalidation skipped on `mounted` never happens at
    // all — the subtask stays on disk and off screen indefinitely.
    invalidateTodoTaskProvidersIn(container, {restored.listId});
    if (!mounted) return;
    setState(() {
      _subtasks
        ..add(restored)
        ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    });
    widget.onChanged();
  }

  void _reorderSubtasks(int oldIndex, int newIndex) {
    // onReorderItem already adjusts newIndex for the removed item at oldIndex,
    // so no manual correction is needed here (unlike the old onReorder API).
    if (oldIndex == newIndex) return;

    final subtasks = List<TodoTask>.from(_subtasks);
    final item = subtasks.removeAt(oldIndex);
    subtasks.insert(newIndex, item);

    final updates = <TodoTask>[];
    for (int i = 0; i < subtasks.length; i++) {
      if (subtasks[i].sortOrder != i) {
        updates.add(subtasks[i]);
        subtasks[i] = subtasks[i].copyWith(sortOrder: i);
      }
    }

    setState(() => _subtasks = subtasks);

    // Yield to the event loop so the UI updates immediately before we do
    // potentially blocking database operations.
    unawaited(
      Future.delayed(Duration.zero, () async {
        for (final task in updates) {
          final order = subtasks.indexWhere((s) => s.id == task.id);
          await _writeSubtask(
            task,
            (current) => current.copyWith(sortOrder: order),
          );
        }
        if (mounted) widget.onChanged();
      }),
    );
  }

  Future<void> _promoteSubtask(TodoTask subtask) async {
    final repo = ref.read(todoRepositoryProvider);
    final remoteSync = ref.read(remoteSyncServiceProvider);
    final now = utcNow();
    final task = TodoTask(
      id: newId(),
      listId: widget.task.listId,
      title: subtask.title,
      completed: subtask.completed,
      completedAt: subtask.completedAt,
      completedUtcOffsetMinutes: subtask.completedUtcOffsetMinutes,
      createdAt: now,
      updatedAt: now,
    );
    final siblings = await repo.listTasks(widget.task.listId);
    final active = activeTopLevelTasks(siblings);
    final batch = applyNewUndatedTask(task, active);
    for (final updated in batch.tasks) {
      await repo.upsertTask(updated);
      remoteSync.pushTodoTaskInBackground(updated);
    }
    // The tick moves to the new task, which is what an un-tick of it will
    // look for. A tick from before the log existed has nothing to move.
    final onDisk = await repo.getTask(subtask.id);
    if (onDisk != null && onDisk.completed && onDisk.completedAt != null) {
      await recordTodoCompletionChange(
        repo: repo,
        sync: remoteSync,
        before: onDisk,
        after: onDisk.copyWith(completed: false),
      );
      await recordTodoCompletionChange(
        repo: repo,
        sync: remoteSync,
        before: task.copyWith(completed: false),
        after: task,
      );
    }
    await _deleteSubtask(subtask);
    widget.onChanged();
    final placed = batch.tasks.firstWhere((t) => t.id == task.id);
    logTodoSortDebug(
      ref.read(todoSortDebugLoggerProvider),
      'PROMOTE_SUBTASK',
      task: placed,
      details:
          'promoted subtask "${subtask.title}" (${subtask.id}) '
          'from parent ${widget.task.id} (${widget.task.title})',
    );
  }

  String _dueDateChangeDetails({
    required TodoTask previous,
    required TodoTask next,
    required bool clearDueDate,
  }) {
    if (clearDueDate) {
      final was = previous.dueDate?.toUtc().toIso8601String() ?? 'null';
      return 'cleared due date (was $was), sortOrder: ${previous.sortOrder} → ${next.sortOrder}';
    }
    final before = previous.dueDate?.toUtc().toIso8601String() ?? 'null';
    final after = next.dueDate?.toUtc().toIso8601String() ?? 'null';
    return 'due date: $before → $after, sortOrder: ${previous.sortOrder} → ${next.sortOrder}';
  }

  int _listFlagColor(TodoListModel list) =>
      list.colorValue ?? Theme.of(context).colorScheme.primary.toARGB32();

  @override
  Widget build(BuildContext context) {
    _remoteSync = ref.read(remoteSyncServiceProvider);
    // The list is otherwise read once per task: subtasks another device adds
    // never showed here (BUG-251).
    ref.listen<int>(remoteTodoTasksEpochProvider, (_, _) => _loadSubtasks());
    final theme = Theme.of(context);
    final listColor = _listAccentColor;
    return EnterToSubmitScope(
      onSubmit: () => unawaited(_close()),
      // Wraps the whole panel, not just the strip below: an image on the
      // clipboard has no other target here, so Ctrl+V anywhere in the editor
      // — including from the title or notes field, which have nothing to
      // paste from an image-only clipboard — attaches it.
      child: MediaPasteScope(
        collection: FirestoreCollections.todoTasks,
        documentId: widget.task.id,
        child: Container(
          width: double.infinity,
          // No fill of its own, and a hairline instead of a divider: the panel
          // is a column of the same page the list is on, and a surface behind
          // it made the two read as separate screens. Same chrome as the Jobs
          // and Rankings editors.
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(
                color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
              ),
            ),
          ),
          child: _PanelColumn(
            // The fields and the subtasks scroll as one column. The fields
            // had a scroll view of their own capped at 60% of the panel, and
            // on a short panel, the keyboard up, that hid the image strip and
            // "Add subtask" under the subtask rows (BUG-449).
            body: _buildSubtaskList(
              listColor,
              // The top inset clears the title's floating label, which rides
              // half its own height above the field and would otherwise be
              // clipped by the viewport.
              header: Padding(
                padding: const EdgeInsets.only(top: 12, bottom: 16),
                child: _buildFields(theme, listColor),
              ),
            ),
            footer: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Divider(height: 24),
                  Text(
                    'Created ${DateFormat.yMMMd().add_jm().format(widget.task.createdAt.toLocal())}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The space above a control [height] tall that centres it on the title
  /// field's first line: the field's 14 of top padding, then half a line of
  /// its dense body text (line height ~1.0).
  double _onTitleFirstLine(BuildContext context, double height) {
    final fontSize = Theme.of(context).textTheme.bodyMedium?.fontSize ?? 14;
    final line = MediaQuery.textScalerOf(context).scale(fontSize) * 1.05;
    return math.max(0, 14 + line / 2 - height / 2);
  }

  /// Everything above the subtask list, in one scrollable column.
  Widget _buildFields(ThemeData theme, Color listColor) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The checkbox sits on the title's own row. Ticking the task off
        // without leaving the editor is routed through the page rather than
        // saved here, so it is the same action the row's own checkbox is —
        // including the deferred write and, on a repeating task, the roll
        // forward to the next occurrence. The box is scaled up slightly and
        // centred on the title's first line, with the same 16px gap either
        // side; it and Close stay up there when a long title wraps.
        Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.only(top: _onTitleFirstLine(context, 24)),
                child: SizedBox.square(
                dimension: 24,
                child: FittedBox(
                  child: VoyagerCheckbox(
                    value: widget.task.completed,
                    semanticLabel: widget.task.title,
                    accentColor: listColor,
                    onChanged: widget.onToggleCompleted,
                    padding: EdgeInsets.zero,
                  ),
                ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    LabeledTextField(
                      label: 'Title',
                      controller: _titleController,
                      focusNode: _titleFocusNode,
                      textInputAction: TextInputAction.next,
                      onSubmitted: _onTitleSubmitted,
                      softWrap: true,
                      onChanged: _scheduleTitleSave,
                      accentColor: listColor,
                      dense: true,
                      allowShortHeight: true,
                      // The shared metric, except on the right, where the list flag
                      // is pinned to the field's corner and the title has to stop
                      // short of it.
                      contentPadding: EdgeInsets.fromLTRB(
                        14,
                        14,
                        widget.lists.isEmpty ? 14 : 40,
                        14,
                      ),
                    ),
                    if (widget.lists.isNotEmpty)
                      Positioned(
                        top: 0,
                        right: 10,
                        child: JournalTitleCornerFlag(
                          tooltip: 'Move to list',
                          colorValue:
                              widget.listColor ??
                              theme.colorScheme.primary.toARGB32(),
                          onSelected: _moveToList,
                          selectedValue: widget.task.listId,
                          items: [
                            for (final list in widget.lists)
                              ScopeSwitcherItem<String>(
                                value: list.id,
                                label: list.name,
                                color: Color(_listFlagColor(list)),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              // Close rides on the title's row and scrolls away with it: a bar
              // of its own held nothing else, and stayed over the fields as
              // they scrolled under it.
              const SizedBox(width: 4),
              Padding(
                // A phone's 48 and a desktop's compact 40.
                padding: EdgeInsets.only(
                  top: _onTitleFirstLine(context, isAndroid ? 48 : 40),
                ),
                child: IconButton(
                onPressed: () => unawaited(_close()),
                tooltip: 'Close',
                iconSize: 16,
                // A fingertip's 48 on a phone (BUG-457). There Android Back
                // (_handleSystemBack, BUG-448) is the always-available way back
                // to the list; Close sits on the title row and scrolls with it.
                visualDensity: isAndroid ? null : VisualDensity.compact,
                constraints: isAndroid ? kMinTouchTarget : null,
                icon: const Icon(PhosphorIconsRegular.x),
                ),
              ),
            ],
          ),
        const SizedBox(height: 16),
        // The pill and the repeat toggle group on the left; "Reset due
        // date" is pushed to the right edge, so it reads as the row's
        // escape hatch rather than as a third setting.
        _DueDateRow(
          // On a phone, either way up, the panel is too narrow for both:
          // beside Reset, the date was cut to "Sat,…" (BUG-450).
          stackWhenNarrow: isAndroid,
          controls: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Builder(
                  builder: (context) {
                    final localDue = _dueDate?.toLocal();
                    final hasTime = localDue != null && _dueHasTime;
                    final label = localDue == null
                        ? 'Set date & time'
                        : DateFormat('EEE, MMM d').format(_dueDate!.toLocal()) +
                              (hasTime
                                  ? ' at ${formatTime12Hour(_dueDate!.toLocal())}'
                                  : '');

                    return SelectorPill(
                      dense: false,
                      isActive: _isDatePickerOpen,
                      label: label,
                      accentColor: listColor,
                      onTap: () async {
                        setState(() => _isDatePickerOpen = true);

                        final initialDt = _dueDate != null && hasTime
                            ? _dueDate!.toLocal()
                            : (_dueDate != null
                                  ? _dueDate!.toLocal().copyWith(
                                      hour: 12,
                                      minute: 0,
                                    ) // default time 12:00 PM if none
                                  : DateTime.now().toLocal());

                        final picked =
                            await showContextualPopover<DateTimePick>(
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

                        if (mounted) {
                          setState(() => _isDatePickerOpen = false);
                        }

                        if (picked != null) {
                          final newDue = picked.dateTime.toUtc();
                          final previousDue = widget.task.dueDate;
                          setState(() {
                            _dueDate = newDue;
                            _dueHasTime = picked.hasTime;
                          });
                          widget.onTaskOptimistic?.call(
                            widget.task.copyWith(
                              dueDate: newDue,
                              dueHasTime: picked.hasTime,
                              dueDateSetAt: utcNow(),
                            ),
                          );
                          unawaited(
                            _save(
                              dueDate: newDue,
                              dueHasTime: picked.hasTime,
                              reorderDueDate: previousDue != newDue,
                            ),
                          );
                        }
                      },
                    );
                  },
                ),
              ),
              const SizedBox(width: 4),
              Builder(
                builder: (buttonContext) => RepeatIconButton(
                  rule: _recurrence,
                  anchor: (_dueDate ?? DateTime.now()).toLocal(),
                  accentColor: listColor,
                  isOpen: _isRepeatPickerOpen,
                  // A repeat is measured from the due date, so
                  // without one there is nothing to repeat. The rule
                  // itself is left alone: clearing a due date parks
                  // the repeat rather than throwing it away, and
                  // setting a due date again lights it back up.
                  enabled: _dueDate != null,
                  disabledTooltip: 'Set a due date to repeat',
                  onPressed: () => _openRepeatPicker(buttonContext),
                ),
              ),
              ReminderBellButton(
                offsetMinutes: entityReminderOffset(
                  ref.watch(entityRemindersProvider.settled).valueOrNull ??
                      const [],
                  ReminderSourceKind.todo,
                  widget.task.id,
                ),
                accentColor: listColor,
                // A reminder counts back from the due date, so without
                // one there is nothing to count from.
                enabled: _dueDate != null,
                disabledTooltip: 'Set a due date to add a reminder',
                onChanged: (minutes) => unawaited(_setReminder(minutes)),
              ),
            ],
          ),
          reset: _dueDate == null
              ? null
              : GlassButton(
                  dense: true,
                  onPressed: _clearDueDate,
                  label: 'Reset due date',
                  color: listColor,
                ),
        ),
        const SizedBox(height: 16),
        SizedBox(
          height: 120,
          child: Listener(
            onPointerDown: (_) => _setNotesEditingFlag(true),
            child: TagHighlightedTextField(
              label: 'Notes',
              controller: _notesController,
              undoController: _notesUndo,
              focusNode: _notesFocusNode,
              expands: true,
              maxLines: null,
              keyboardType: TextInputType.multiline,
              accentColor: listColor,
              style: theme.textTheme.bodySmall,
              contentPadding: _fieldContentPadding,
              onChanged: _handleNotesChanged,
            ),
          ),
        ),
        const SizedBox(height: 16),
        // Main tasks only — the design gives subtasks and notes no
        // images, so the strip is not offered on the subtask rows below.
        MediaGalleryStrip(
          collection: FirestoreCollections.todoTasks,
          documentId: widget.task.id,
          accentColor: listColor,
          emptyLabel: 'No images yet',
        ),
        const SizedBox(height: 16),
        // Stretch grows the field to the phone's 48 button. The "+" is as tall
        // as the field's first line and stays there as the text wraps.
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: LabeledTextField(
                  label: '',
                  showLabel: false,
                  hintText: 'Add subtask',
                  controller: _subtaskController,
                  focusNode: _subtaskFocusNode,
                  accentColor: listColor,
                  dense: true,
                  contentPadding: _fieldContentPadding,
                  onSubmitted: (_) => _addSubtask(),
                  softWrap: true,
                ),
              ),
              const SizedBox(width: 8),
              Align(
                alignment: Alignment.topCenter,
                child: GlassButton(
                  dense: true,
                  // A fingertip's 48 on a phone (BUG-457); the row grows to it.
                  width: isAndroid ? 48 : null,
                  height: isAndroid ? 48 : _oneLineFieldHeight(context),
                  onPressed: _addSubtask,
                  color: listColor,
                  icon: const Icon(PhosphorIconsRegular.plus),
                  tooltip: 'Add subtask',
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// The height of the "Add subtask" field with one line in it: a dense
  /// [LabeledTextField]'s text has a line height of 1.0.
  double _oneLineFieldHeight(BuildContext context) {
    final theme = Theme.of(context);
    return MediaQuery.textScalerOf(
          context,
        ).scale(theme.textTheme.bodyMedium!.fontSize!) +
        _fieldContentPadding.vertical +
        theme.visualDensity.baseSizeAdjustment.dy;
  }

  Widget _buildSubtaskList(Color listColor, {required Widget header}) {
    // The panel holds other scrollables that share one page-storage slot
    // with this list — see [ScrollOffsetIsolate].
    return ScrollOffsetIsolate(
      child: ReorderableListView(
        key: _subtaskListKey,
        header: header,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        cacheExtent: 10000.0,
        buildDefaultDragHandles: false,
        proxyDecorator: (child, index, animation) {
          return ClampToTargetBounds(
            targetKey: _subtaskListKey,
            child: Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(14),
              clipBehavior: Clip.antiAlias,
              child: child,
            ),
          );
        },
        onReorderItem: _reorderSubtasks,
        children: [
          for (var i = 0; i < _subtasks.length; i++)
            _SubtaskRow(
              key: ValueKey(_subtasks[i].id),
              index: i,
              subtask: _subtasks[i],
              listColor: listColor,
              onToggle: (completed) => _toggleSubtask(_subtasks[i], completed),
              onRename: (title) => _renameSubtask(_subtasks[i], title),
              onDelete: () => _deleteSubtask(_subtasks[i]),
              onPromote: () => _promoteSubtask(_subtasks[i]),
              onSubmitRename: () {
                _subtaskFocusNode.requestFocus();
              },
            ),
        ],
      ),
    );
  }
}

/// The panel's scrolling body and the "Created" line under it.
///
/// A landscape phone with the keyboard up leaves the panel too little height
/// for the footer alone, which overflowed (BUG-455): below [_fullHeight] the
/// footer gives up its room. The two are built by the panel and only placed
/// here.
class _PanelColumn extends StatelessWidget {
  const _PanelColumn({required this.body, required this.footer});

  final Widget body;
  final Widget footer;

  static const _fullHeight = 240.0;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: body),
          if (constraints.maxHeight >= _fullHeight) footer,
        ],
      ),
    );
  }
}

/// The due date's controls and its "Reset due date" button, the button at the
/// row's right edge. With [stackWhenNarrow], the button goes under the
/// controls when the two don't fit side by side.
class _DueDateRow extends StatelessWidget {
  const _DueDateRow({
    required this.stackWhenNarrow,
    required this.controls,
    required this.reset,
  });

  final bool stackWhenNarrow;
  final Widget controls;
  final Widget? reset;

  @override
  Widget build(BuildContext context) {
    final reset = this.reset;
    if (stackWhenNarrow) {
      return OverflowBar(
        spacing: 8,
        overflowSpacing: 8,
        alignment: MainAxisAlignment.spaceBetween,
        children: [controls, ?reset],
      );
    }
    return Row(
      children: [
        Expanded(child: controls),
        if (reset != null) ...[const SizedBox(width: 8), reset],
      ],
    );
  }
}

/// The subtask row's text inset, shared by the box you type in and the line
/// you read — see the [Padding] in `_SubtaskRowState.build` for why the two
/// cannot both use it raw.
const EdgeInsets _kSubtaskContentPadding = EdgeInsets.symmetric(
  vertical: 12,
  horizontal: 12,
);

class _SubtaskRow extends StatefulWidget {
  const _SubtaskRow({
    super.key,
    required this.index,
    required this.subtask,
    required this.onToggle,
    required this.onRename,
    required this.onDelete,
    required this.onPromote,
    required this.onSubmitRename,
    required this.listColor,
  });

  /// The row's place in the reorderable list.
  final int index;
  final TodoTask subtask;
  final ValueChanged<bool> onToggle;
  final ValueChanged<String> onRename;
  final VoidCallback onDelete;
  final VoidCallback onPromote;
  final VoidCallback onSubmitRename;
  final Color listColor;

  @override
  State<_SubtaskRow> createState() => _SubtaskRowState();
}

class _SubtaskRowState extends State<_SubtaskRow>
    with SingleTickerProviderStateMixin {
  final _menuKey = GlobalKey<ContextMenuRegionState>();
  final _moreKey = GlobalKey();
  late final AnimationController _controller;
  late final Animation<double> _strikeProgress;
  late final TextEditingController _editController;
  late final FocusNode _editFocusNode;
  var _displayCompleted = false;
  var _editing = false;

  @override
  void initState() {
    super.initState();
    _displayCompleted = widget.subtask.completed;
    _editController = TextEditingController(text: widget.subtask.title);
    _editFocusNode = FocusNode();
    _editFocusNode.addListener(_handleEditFocusChanged);
    _editFocusNode.onKeyEvent = _handleEditKey;
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );
    _strikeProgress = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.2, 1.0, curve: Curves.easeOut),
    );
    if (widget.subtask.completed) _controller.value = 1.0;
  }

  @override
  void didUpdateWidget(covariant _SubtaskRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_editing) return;
    if (oldWidget.subtask.title != widget.subtask.title) {
      _editController.text = widget.subtask.title;
    }
    if (oldWidget.subtask.completed != widget.subtask.completed) {
      if (widget.subtask.completed != _displayCompleted) {
        _displayCompleted = widget.subtask.completed;
        _controller.value = widget.subtask.completed ? 1.0 : 0.0;
      }
    }
  }

  @override
  void dispose() {
    _editFocusNode.removeListener(_handleEditFocusChanged);
    _editFocusNode.dispose();
    _editController.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _handleEditFocusChanged() {
    if (!_editFocusNode.hasFocus && _editing) {
      _finishEditing();
    }
  }

  KeyEventResult _handleEditKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.enter &&
        !HardwareKeyboard.instance.isShiftPressed) {
      _finishEditing(focusNext: true);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _startEditing() {
    setState(() {
      _editing = true;
      _editController.text = widget.subtask.title;
      _editController.selection = TextSelection.collapsed(
        offset: widget.subtask.title.length,
      );
    });
    _editFocusNode.requestFocus();
  }

  void _finishEditing({bool focusNext = false}) {
    if (!_editing) return;
    setState(() => _editing = false);
    _editFocusNode.unfocus();
    if (focusNext) widget.onSubmitRename();
    // In the same frame the field closes, or the row shows its old title.
    widget.onRename(_editController.text);
  }

  void _handleToggle(bool? value) {
    if (value == null) return;
    if (value == _displayCompleted) return;

    setState(() {
      _displayCompleted = value;
    });
    widget.onToggle(value);

    if (value) {
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  List<ContextMenuItem> _menuItems() => [
    ContextMenuItem(
      label: 'Promote to task',
      icon: PhosphorIconsRegular.arrowLineUp,
      onTap: widget.onPromote,
    ),
    ContextMenuItem(
      label: 'Delete subtask',
      icon: PhosphorIconsRegular.trash,
      isDestructive: true,
      onTap: widget.onDelete,
    ),
  ];

  /// Opens the row's context menu from the "⋮" button, so the button and a
  /// right-click reach the same menu instead of two lookalikes.
  void _openMenu() {
    final box = _moreKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    _menuKey.currentState?.openMenuAt(
      box.localToGlobal(box.size.centerLeft(Offset.zero)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final strikeColor = Theme.of(
      context,
    ).colorScheme.onSurface.withValues(alpha: 0.55);
    final textStyle = Theme.of(context).textTheme.bodyMedium?.copyWith(
      color: _displayCompleted ? strikeColor : null,
    );
    // The strut EditableText builds for itself when it is handed none, so the
    // line box is the same height in both states and the row does not resize
    // either.
    final strutStyle = textStyle == null
        ? null
        : StrutStyle.fromTextStyle(textStyle, forceStrutHeight: true);

    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          const SizedBox(width: 8),
          // The task rows' own box, not Material's: hovering an unchecked one
          // shows a faint preview check and it draws no grey hit target
          // around itself. Ticking a subtask is not a completion in its own
          // right, so it keeps the confetti off.
          VoyagerCheckbox(
            value: _displayCompleted,
            semanticLabel: widget.subtask.title,
            accentColor: widget.listColor,
            celebrateOnComplete: false,
            onChanged: _handleToggle,
          ),
          Expanded(
            child: Builder(
              builder: (context) {
                final hoverColor = Theme.of(
                  context,
                ).colorScheme.onSurface.withValues(alpha: 0.06);
                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    if (_editing)
                      VimTextScope(
                        enabled: VimEnabledScope.of(context) && vimSuitsField(),
                        controller: _editController,
                        multiline: false,
                        builder: (context, vim) {
                          final theme = Theme.of(context);
                          final fieldStyle = textStyle ?? const TextStyle();
                          const contentPadding = _kSubtaskContentPadding;
                          return VimOverlayHost(
                            session: vim.session,
                            snippetSession: vim.snippetSession,
                            overlayPaintsSelection: vim.overlayPaintsSelection,
                            controller: _editController,
                            focusNode: _editFocusNode,
                            style: fieldStyle,
                            accentColor: theme.colorScheme.primary,
                            overlayPadding: vimOverlayPadding(
                              contentPadding: contentPadding,
                              density: theme.visualDensity,
                              cursorWidth: vim.overlayCaretWidth,
                              outlineGap: true,
                              outlineCenter: true,
                            ),
                            child: TextField(
                              contextMenuBuilder:
                                  (context, editableTextState) =>
                                      const SizedBox.shrink(),
                              controller: _editController,
                              focusNode: _editFocusNode,
                              autofocus: true,
                              style: fieldStyle,
                              cursorColor: vim.overlayCaretColor(
                                theme.colorScheme.primary,
                              ),
                              cursorWidth: vim.overlayCaretWidth,
                              undoController: vim.undoController,
                              textInputAction: TextInputAction.done,
                              // Wraps a long subtask, but stays one line of
                              // text: Enter still submits, and a paste can't
                              // break it in two.
                              maxLines: null,
                              // The default runs a wrapped line's highlight
                              // out to the field's edge, past its text.
                              selectionWidthStyle: ui.BoxWidthStyle.tight,
                              keyboardType: TextInputType.text,
                              inputFormatters: [
                                FilteringTextInputFormatter.singleLineFormatter,
                              ],
                              scrollPadding: kVoyagerFieldScrollPadding,
                              scrollPhysics: const VoyagerFieldScrollPhysics(),
                              decoration: const InputDecoration(
                                isDense: true,
                                contentPadding: contentPadding,
                                border: InputBorder.none,
                              ),
                              onSubmitted: (_) =>
                                  _finishEditing(focusNext: true),
                            ),
                          );
                        },
                      )
                    else
                      Material(
                        color: Colors.transparent,
                        child: InkWell(
                          onTap: _startEditing,
                          borderRadius: BorderRadius.circular(14),
                          hoverColor: hoverColor,
                          child: Padding(
                            // The field's geometry, not the raw content
                            // padding: an InputDecorator insets its text by a
                            // 4px input gap on each side and by half the
                            // platform's density offset above it, so a plain
                            // Padding of the same numbers put this line 4px
                            // left of and 4px below the box that replaces it —
                            // the jump on every click into a subtask.
                            padding: vimOverlayPadding(
                              contentPadding: _kSubtaskContentPadding,
                              density: Theme.of(context).visualDensity,
                              outlineGap: true,
                              outlineCenter: true,
                            ),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              // Painted on the Text itself, so the strike
                              // shares its exact box and line metrics rather
                              // than guessing at where the padding and the
                              // centring put the words.
                              child: AnimatedBuilder(
                                animation: _strikeProgress,
                                builder: (context, child) => CustomPaint(
                                  foregroundPainter: _displayCompleted
                                      ? _MultilineStrikePainter(
                                          text: widget.subtask.title,
                                          style: textStyle ?? const TextStyle(),
                                          strutStyle: strutStyle,
                                          progress: _strikeProgress.value.clamp(
                                            0.0,
                                            1.0,
                                          ),
                                          color: strikeColor,
                                          textDirection: Directionality.of(
                                            context,
                                          ),
                                        )
                                      : null,
                                  child: child,
                                ),
                                child: Text(
                                  widget.subtask.title,
                                  style: textStyle,
                                  strutStyle: strutStyle,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
          IconButton(
            key: _moreKey,
            onPressed: _openMenu,
            padding: EdgeInsets.zero,
            tooltip: 'More actions',
            icon: Icon(
              PhosphorIconsBold.dotsThreeVertical,
              size: 18,
              color: Theme.of(
                context,
              ).colorScheme.onSurface.withValues(alpha: 0.72),
            ),
          ),
        ],
      ),
    );

    // A row lifts when the pointer moves after a hold, so a slow click still
    // opens it for editing.
    // On a touch screen the hold is a full long press, as on the task rows: a
    // swipe over the subtasks has to scroll the panel (BUG-600). While the
    // text is being edited, a press belongs to the text box.
    return (isAndroid
        ? ReorderableDelayedDragStartListener.new
        : QuickDelayedDragStartListener.new)(
      index: widget.index,
      enabled: !_editing,
      child: ContextMenuRegion(
        key: _menuKey,
        itemsBuilder: _menuItems,
        child: row,
      ),
    );
  }
}

class _MultilineStrikePainter extends CustomPainter {
  _MultilineStrikePainter({
    required this.text,
    required this.style,
    required this.strutStyle,
    required this.progress,
    required this.color,
    required this.textDirection,
  });

  final String text;
  final TextStyle style;
  final StrutStyle? strutStyle;
  final double progress;
  final Color color;
  final TextDirection textDirection;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0) return;

    // The font's own line-through, with the glyphs themselves transparent:
    // it lands where the task rows' strike does, through the middle of the
    // lowercase letters, which no offset computed from the line box can.
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: style.copyWith(
          color: Colors.transparent,
          decoration: TextDecoration.lineThrough,
          decorationColor: color,
        ),
      ),
      strutStyle: strutStyle,
      textDirection: textDirection,
      maxLines: null,
    )..layout(maxWidth: size.width);

    final metrics = painter.computeLineMetrics();
    if (metrics.isEmpty) return;

    final totalLength = metrics.fold<double>(
      0,
      (sum, line) => sum + line.width,
    );
    var remaining = totalLength * progress;

    for (final line in metrics) {
      if (remaining <= 0) break;
      final drawWidth = remaining < line.width ? remaining : line.width;
      canvas
        ..save()
        ..clipRect(
          Rect.fromLTWH(
            line.left,
            line.baseline - line.ascent,
            drawWidth,
            line.height,
          ),
        );
      painter.paint(canvas, Offset.zero);
      canvas.restore();
      remaining -= line.width;
    }
  }

  @override
  bool shouldRepaint(covariant _MultilineStrikePainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.text != text ||
        oldDelegate.color != color;
  }
}
