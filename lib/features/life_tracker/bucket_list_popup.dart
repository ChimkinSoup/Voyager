import 'dart:async';

import 'package:flutter/material.dart';
import 'package:voyager/core/text/prose_editing_controller.dart';
import 'package:voyager/core/text/newline_normalization.dart';
import 'package:voyager/core/text/prose_text_span.dart';
import 'package:voyager/core/vim/vim_enabled_scope.dart';
import 'package:voyager/core/vim/vim_text_overlay.dart';
import 'package:voyager/core/vim/vim_text_scope.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/layout/touch_target.dart';
import 'package:voyager/core/platform/platform_info.dart';
import 'package:voyager/core/sound/app_sounds.dart';
import 'package:voyager/core/soft_delete/soft_delete_toast.dart';
import 'package:voyager/core/utils/ids.dart';
import 'package:voyager/core/widgets/ctrl_enter_to_submit_scope.dart';
import 'package:voyager/core/widgets/field_scroll_padding.dart';
import 'package:voyager/core/widgets/glass_button.dart';
import 'package:voyager/core/widgets/voyager_dialog.dart';
import 'package:voyager/core/widgets/voyager_prose_text.dart';
import 'package:voyager/domain/models/life_tracker_models.dart';

/// Height one bucket list row occupies (a note pushes it taller, nothing makes
/// it shorter). The empty-state placeholder is pinned to the same number so the
/// popup doesn't visibly shrink the moment the first item replaces it.
const _kRowMinHeight = 48.0;

/// Height of a row's title line — the shared box the completion circle, the
/// title and the delete button are each centred in.
///
/// Sized to give the rename field room above and below its text: at zero
/// content padding the field was exactly one line tall, so selecting the first
/// character drew a highlight flush with the field's edges and spilling past
/// its rounded corners. 30 with 5px of padding still left the highlight
/// touching top and bottom; this and [_kTitleEditorPadding] are set together,
/// and the field's line box has to stay comfortably inside this height.
const _kTitleLineHeight = 36.0;

/// Padding inside the rename field. Horizontal as well as vertical, so a
/// selection that starts at the first character has somewhere to sit rather
/// than bleeding over the field's left edge.
const _kTitleEditorPadding = EdgeInsets.symmetric(horizontal: 6, vertical: 8);

/// How far a row's 48 dp tap targets reach into the popup's side padding, so
/// the 20 dp circle can take a fingertip without the title moving (BUG-669).
/// The rest of the popup's content is inset by it again.
const _kRowBleed = 14.0;

/// What was typed in the add field and not added, kept for the next time the
/// list opens: closing it used to drop the text (BUG-667).
final _addDraftProvider = StateProvider<String>((_) => '');

/// Popup content for the swing's bubble: a bucket list that behaves like a
/// to-do list but with hollow-circle completions, no due dates or subtasks,
/// and an optional background note once a task is marked off.
class BucketListPopup extends ConsumerStatefulWidget {
  const BucketListPopup({super.key, required this.accentColor});

  final Color accentColor;

  @override
  ConsumerState<BucketListPopup> createState() => _BucketListPopupState();
}

class _BucketListPopupState extends ConsumerState<BucketListPopup> {
  final _newItemController = TextEditingController();
  final _newItemFocusNode = FocusNode();
  final _editController = TextEditingController();
  final _editFocusNode = FocusNode();

  /// Id of the item whose title is currently being edited in place, if any.
  String? _editingId;

  /// Renames not yet read back, by item id: each shows in its row meanwhile,
  /// in place of the old title the provider still has.
  final _pendingTitles = <String, String>{};

  /// Set while an add is in flight — see [_addItem].
  bool _adding = false;

  final _contentKey = GlobalKey();
  final _listController = ScrollController();

  /// The item just added, until the list shows it. See [_revealLast].
  String? _revealId;

  /// Whether the list is kept at its end as its size changes, from an add
  /// until the user scrolls it. See [_revealLast].
  bool _pinnedToEnd = false;

  /// Saves an open rename when the app is hidden on Android, which may end
  /// the process there: Home doesn't take focus from the field, so nothing
  /// else saves it (BUG-667).
  AppLifecycleListener? _lifecycle;

  @override
  void initState() {
    super.initState();
    final draft = ref.read(_addDraftProvider.notifier);
    _newItemController.text = draft.state;
    _newItemController.addListener(() => draft.state = _newItemController.text);
    if (isAndroid) {
      _lifecycle = AppLifecycleListener(
        onHide: () => unawaited(_saveOpenEdit()),
      );
    }
    // Clicking away from an open editor commits it, the same as pressing
    // Enter would — an abandoned edit that silently reverts reads as data loss.
    _editFocusNode.addListener(() {
      if (!_editFocusNode.hasFocus && _editingId != null) {
        unawaited(_commitEdit());
      }
    });
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    _listController.dispose();
    _newItemController.dispose();
    _newItemFocusNode.dispose();
    _editController.dispose();
    _editFocusNode.dispose();
    super.dispose();
  }

  Future<void> _addItem() async {
    if (_adding) return;
    final title = _newItemController.text.trim();
    if (title.isEmpty) {
      // onSubmitted has already taken focus off the field; give it back, as
      // an accepted add does below (BUG-136).
      _newItemFocusNode.requestFocus();
      return;
    }
    // Clear the field before the await, not after: onSubmitted fires on every
    // Enter and the add button calls the same method, so a second press while
    // the write is still in flight would otherwise read the same text again
    // and add the item twice.
    _adding = true;
    _newItemController.clear();
    final id = newId();
    try {
      final now = utcNow();
      await ref
          .read(bucketListRepositoryProvider)
          .upsertItem(
            BucketListItem(
              id: id,
              title: title,
              sortOrder: DateTime.now().millisecondsSinceEpoch,
              createdAt: now,
              updatedAt: now,
            ),
          );
    } finally {
      _adding = false;
    }
    // The popup is barrier-dismissible, so clicking the paper behind it while
    // the write is in flight disposes all of this — ref included, which
    // asserts on use after disposal.
    if (!mounted) return;
    // Submitting a TextField hands focus back to the surrounding scope, which
    // ends the run of "type, Enter, type, Enter" that adding several items in
    // one sitting is made of.
    _newItemFocusNode.requestFocus();
    _revealId = id;
    ref.invalidate(bucketListItemsProvider);
  }

  /// Scrolls to the end of the list, where the item just added is: it is in
  /// the order items were added. Left where it was, the new row was below
  /// the fold (BUG-670).
  ///
  /// And keeps it there as the list's size changes, until the user scrolls
  /// it: the lazy list only estimates the rows it hasn't built, so the end
  /// moves as they are built, and on a phone the keyboard drops and comes
  /// back up after an add, shrinking the list under the new row.
  void _revealLast() {
    _pinnedToEnd = true;
    _keepAtEnd();
  }

  void _keepAtEnd() {
    if (!mounted || !_pinnedToEnd || !_listController.hasClients) return;
    final position = _listController.position;
    if (position.pixels < position.maxScrollExtent) {
      position.jumpTo(position.maxScrollExtent);
    }
  }

  bool _onListNotification(Notification notification) {
    if (notification is UserScrollNotification) _pinnedToEnd = false;
    if (notification is ScrollMetricsNotification && _pinnedToEnd) {
      // Not mid layout, which is where the notification comes from.
      WidgetsBinding.instance.addPostFrameCallback((_) => _keepAtEnd());
    }
    return false;
  }

  Future<void> _startEdit(BucketListItem item) async {
    if (_editingId == item.id) return;
    // Commit whatever editor is already open first. The controller is shared
    // by every row, so assigning the new title below overwrites the in-flight
    // text — and by the time the focus listener fires, _editingId already
    // points at this row and _commitEdit has nothing left to save.
    if (_editingId != null) await _commitEdit();
    if (!mounted) return;
    setState(() {
      _editingId = item.id;
      _editController.text = item.title;
      _editController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: item.title.length,
      );
    });
    _editFocusNode.requestFocus();
  }

  Future<void> _commitEdit() async {
    final id = _editingId;
    if (id == null) return;
    final title = _editController.text.trim();
    final items = ref.read(bucketListItemsProvider).valueOrNull;
    final item = items?.where((i) => i.id == id).firstOrNull;
    // An empty title would leave a blank row with no way back into it, so
    // treat clearing the field as "no change" rather than as a rename.
    final renamed =
        item != null &&
        title.isNotEmpty &&
        title != (_pendingTitles[id] ?? item.title);
    setState(() {
      _editingId = null;
      if (renamed) _pendingTitles[id] = title;
    });
    if (!renamed) return;

    try {
      await ref
          .read(bucketListRepositoryProvider)
          .upsertItem(item.copyWith(title: title, updatedAt: utcNow()));
      if (!mounted) return;
      ref.invalidate(bucketListItemsProvider);
      await ref.read(bucketListItemsProvider.future);
    } finally {
      // Unless renamed again meanwhile.
      if (mounted && _pendingTitles[id] == title) {
        setState(() => _pendingTitles.remove(id));
      }
    }
  }

  void _cancelEdit() => setState(() => _editingId = null);

  /// Writes the open rename without closing its editor.
  Future<void> _saveOpenEdit() async {
    final id = _editingId;
    if (id == null) return;
    final title = _editController.text.trim();
    final repo = ref.read(bucketListRepositoryProvider);
    final item = await repo.getItem(id);
    if (item == null || item.deletedAt != null) return;
    if (title.isEmpty || title == item.title) return;
    await repo.upsertItem(item.copyWith(title: title, updatedAt: utcNow()));
    if (mounted) ref.invalidate(bucketListItemsProvider);
  }

  Future<void> _toggle(BucketListItem item) async {
    final repo = ref.read(bucketListRepositoryProvider);
    final wasCompleted = item.completed;
    String? note;
    if (!wasCompleted) {
      final answer = await _promptForNote(context, item.note);
      if (!mounted) return;
      // Dismissed (Back, Esc): nothing is completed, rather than completing
      // it and dropping whatever was typed (BUG-664).
      if (answer == null) return;
      note = answer.note;
    }
    // Re-read rather than writing back the row this was called with: an
    // upsert writes every column, and the note dialog is modal only to the
    // user — a background pull can have landed a rename, or a tombstone, on
    // disk while it was open, and the pre-dialog snapshot would revert it.
    final current = await repo.getItem(item.id);
    if (current == null || current.deletedAt != null) {
      if (mounted) ref.invalidate(bucketListItemsProvider);
      return;
    }
    // Three outcomes, and an empty note is not the same as no answer:
    // null means the prompt was skipped, which leaves whatever
    // note a previous completion wrote alone; '' means the user saved the
    // field blank, which is how an old note is removed.
    await repo.upsertItem(
      wasCompleted
          ? current.copyWith(
              completed: false,
              clearCompletedAt: true,
              updatedAt: utcNow(),
            )
          : current.copyWith(
              completed: true,
              completedAt: utcNow(),
              note: note == null || note.isEmpty ? null : note,
              clearNote: note != null && note.isEmpty,
              updatedAt: utcNow(),
            ),
    );
    if (!mounted) return;
    ref.invalidate(bucketListItemsProvider);
    if (!wasCompleted) {
      ref.read(appSoundsProvider).play(AppSound.bucketListDone);
    }
  }

  /// Returns null when the prompt was dismissed, a null note when it was
  /// skipped, and the (trimmed) note otherwise — including the empty string,
  /// which [_toggle] reads as "remove the note this item already had".
  ///
  /// Not dismissed by a tap outside: a quick second tap on the circle closed
  /// it before it was seen (BUG-664).
  Future<({String? note})?> _promptForNote(
    BuildContext context,
    String? existing,
  ) {
    return showVoyagerDialog<({String? note})>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _BucketNoteDialog(initialNote: existing),
    );
  }

  Future<void> _deleteItem(BucketListItem item) async {
    // Captured before the write: deleting the item unmounts its row, and the
    // toast offering the undo has to outlive it.
    final container = ProviderScope.containerOf(context, listen: false);
    final overlay = Overlay.of(context, rootOverlay: true);

    if (_editingId == item.id) setState(() => _editingId = null);
    final repository = container.read(bucketListRepositoryProvider);
    await repository.deleteItem(item.id);
    container.invalidate(bucketListItemsProvider);

    // No confirm dialog on a bucket-list line — it is a one-line row, and
    // asking twice costs more than the delete does. The undo is what makes
    // that safe rather than a new dialog.
    showSoftDeleteUndoToast(
      overlay: overlay,
      message: deletedMessage(item.title, fallback: 'item'),
      restore: () async {
        // The version is resolved against disk rather than against the
        // snapshot — see [restoreVersionFrom].
        final current = await repository.getItem(item.id);
        abortIfAlreadyRestored(
          found: current != null,
          deletedAt: current?.deletedAt,
        );
        await repository.upsertItem(
          item.copyWith(
            clearDeletedAt: true,
            updatedAt: utcNow(),
            version: restoreVersionFrom(
              preDeleteVersion: item.version,
              currentVersion: current?.version,
            ),
          ),
        );
        container.invalidate(bucketListItemsProvider);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final itemsAsync = ref.watch(bucketListItemsProvider.settled);
    final theme = Theme.of(context);
    final items = itemsAsync.valueOrNull ?? const <BucketListItem>[];
    final done = items.where((i) => i.completed).length;

    // Too short for a list beside the add field (a phone in landscape with
    // the keyboard up): the whole popup scrolls instead, so the field being
    // typed in can stay in view (BUG-666).
    return LayoutBuilder(
      builder: (context, constraints) {
        final cramped = constraints.maxHeight < 240;
        // Keyed, so the switch as the keyboard rises keeps the field being
        // typed in: rebuilt, it lost focus and the keyboard closed again.
        final content = KeyedSubtree(
          key: _contentKey,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              18 - _kRowBleed,
              16,
              18 - _kRowBleed,
              14,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Wraps, so at a large font the count goes under the title
                // rather than running into it and off the edge (BUG-668).
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: _kRowBleed),
                  child: SizedBox(
                    width: double.infinity,
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 12,
                      children: [
                        Text('Bucket List', style: theme.textTheme.titleMedium),
                        if (items.isNotEmpty)
                          Text(
                            '$done of ${items.length} done',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: theme.colorScheme.onSurface.withValues(
                                alpha: 0.65,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Flexible(
                  flex: cramped ? 0 : 1,
                  child: itemsAsync.when(
                    data: (items) {
                      if (items.isEmpty) {
                        return Container(
                          height: _kRowMinHeight,
                          padding: const EdgeInsets.symmetric(
                            horizontal: _kRowBleed,
                          ),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              'Nothing here yet — add something worth doing.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurface.withValues(
                                  alpha: 0.6,
                                ),
                              ),
                            ),
                          ),
                        );
                      }
                      if (_revealId != null &&
                          items.any((i) => i.id == _revealId)) {
                        _revealId = null;
                        WidgetsBinding.instance.addPostFrameCallback(
                          (_) => _revealLast(),
                        );
                      }
                      return NotificationListener<Notification>(
                        onNotification: _onListNotification,
                        child: ListView.builder(
                          controller: _listController,
                          shrinkWrap: true,
                          // Not the status bar's inset from MediaQuery, which left a
                          // blank band above the first row on a phone (BUG-663).
                          padding: EdgeInsets.zero,
                          itemCount: items.length,
                          itemBuilder: (context, index) {
                            final stored = items[index];
                            final item = stored.copyWith(
                              title: _pendingTitles[stored.id],
                            );
                            return _BucketListRow(
                              item: item,
                              accentColor: widget.accentColor,
                              onToggle: () => _toggle(item),
                              onDelete: () => _deleteItem(item),
                              onEdit: () => unawaited(_startEdit(item)),
                              isEditing: _editingId == item.id,
                              editController: _editController,
                              editFocusNode: _editFocusNode,
                              onSubmitEdit: () => unawaited(_commitEdit()),
                              onCancelEdit: _cancelEdit,
                            );
                          },
                        ),
                      );
                    },
                    loading: () => const SizedBox(
                      height: _kRowMinHeight,
                      child: Center(child: CircularProgressIndicator()),
                    ),
                    error: (e, _) => Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: _kRowBleed,
                      ),
                      child: Text('Couldn\'t load bucket list: $e'),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    const SizedBox(width: _kRowBleed),
                    Expanded(
                      child: VimTextScope(
                        enabled: VimEnabledScope.of(context) && vimSuitsField(),
                        controller: _newItemController,
                        multiline: false,
                        builder: (context, vim) {
                          final textStyle =
                              theme.textTheme.bodyLarge ?? const TextStyle();
                          const hintText = 'Add something to your bucket list…';
                          return VimOverlayHost(
                            session: vim.session,
                            snippetSession: vim.snippetSession,
                            autocorrectSession: vim.autocorrectSession,
                            overlayPaintsSelection: vim.overlayPaintsSelection,
                            controller: _newItemController,
                            focusNode: _newItemFocusNode,
                            style: textStyle,
                            accentColor: theme.colorScheme.primary,
                            overlayPadding: vimOverlayPadding(
                              contentPadding: kM3OutlinedDenseContentPadding,
                              density: theme.visualDensity,
                              cursorWidth: vim.overlayCaretWidth,
                              outlineGap: true,
                              outlineCenter: true,
                            ),
                            hintText: hintText,
                            child: TextField(
                              controller: _newItemController,
                              focusNode: _newItemFocusNode,
                              // The popup's only text field, so typing on open
                              // lands in it (BUG-136). Not on a phone, where
                              // the keyboard it raised covered half the list
                              // every time it opened (BUG-671).
                              autofocus: !isAndroid,
                              style: textStyle,
                              cursorColor: vim.overlayCaretColor(
                                theme.colorScheme.primary,
                              ),
                              cursorWidth: vim.overlayCaretWidth,
                              undoController: vim.undoController,
                              scrollPadding: kVoyagerFieldScrollPadding,
                              scrollPhysics: const VoyagerFieldScrollPhysics(),
                              inputFormatters: [newlineFormatterFor(1)],
                              decoration: const InputDecoration(
                                hintText: hintText,
                                isDense: true,
                                contentPadding: kM3OutlinedDenseContentPadding,
                              ),
                              onSubmitted: (_) => _addItem(),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      icon: const Icon(Icons.add),
                      tooltip: 'Add item',
                      onPressed: _addItem,
                    ),
                    const SizedBox(width: _kRowBleed),
                  ],
                ),
              ],
            ),
          ),
        );
        return cramped ? SingleChildScrollView(child: content) : content;
      },
    );
  }
}

class _BucketListRow extends StatelessWidget {
  const _BucketListRow({
    required this.item,
    required this.accentColor,
    required this.onToggle,
    required this.onDelete,
    required this.onEdit,
    required this.isEditing,
    required this.editController,
    required this.editFocusNode,
    required this.onSubmitEdit,
    required this.onCancelEdit,
  });

  final BucketListItem item;
  final Color accentColor;
  final VoidCallback onToggle;
  final VoidCallback onDelete;
  final VoidCallback onEdit;
  final bool isEditing;
  final TextEditingController editController;
  final FocusNode editFocusNode;
  final VoidCallback onSubmitEdit;
  final VoidCallback onCancelEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final titleStyle = theme.textTheme.bodyMedium?.copyWith(
      decoration: item.completed ? TextDecoration.lineThrough : null,
      color: item.completed
          ? theme.colorScheme.onSurface.withValues(alpha: 0.5)
          : null,
    );

    // The circle's and the ✕'s targets are 48 dp, the row's full height, and
    // the title line is centred on them (BUG-669).
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: _kRowMinHeight),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Both the circle and the title line are centred on the same
          // axis, so they line up regardless of which of the two title
          // widgets is showing. The circle used to be nudged down by a
          // hardcoded 3px, which only ever matched the plain Text —
          // swapping in the taller editor pushed the title off it.
          SizedBox.square(
            dimension: kMinInteractiveDimension,
            child: Semantics(
              container: true,
              checked: item.completed,
              label: item.title,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onToggle,
                child: Center(
                  child: _HollowCheckCircle(
                    checked: item.completed,
                    color: accentColor,
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            // Tap anywhere in the row's text column to rename in place —
            // the whole width, and the note under the title too, not just
            // the glyphs. A short item like "Skydive" left almost the entire
            // row inert, with the only way in a click on eight characters.
            // The circle to the left still owns completion and the ✕ to the
            // right deletion, so nothing here competes with either.
            child: _TapToEdit(
              enabled: !isEditing,
              onTap: onEdit,
              child: Padding(
                padding: EdgeInsets.only(
                  top: (kMinInteractiveDimension - _kTitleLineHeight) / 2,
                  bottom: 2,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // A long title wraps and the row grows (BUG-140); the
                    // one-line editor keeps the fixed height.
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: _kTitleLineHeight,
                        maxHeight: isEditing
                            ? _kTitleLineHeight
                            : double.infinity,
                      ),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: isEditing
                            ? _TitleEditor(
                                controller: editController,
                                focusNode: editFocusNode,
                                style: titleStyle,
                                accentColor: accentColor,
                                onSubmit: onSubmitEdit,
                                onCancel: onCancelEdit,
                              )
                            // Inset by the editor's own padding so the text
                            // doesn't jump the moment the field swaps in, and
                            // a wrapped title's first line stays level with
                            // the circle.
                            : Padding(
                                padding: EdgeInsets.only(
                                  left: _kTitleEditorPadding.left,
                                  top: _kTitleEditorPadding.top,
                                  bottom: _kTitleEditorPadding.bottom,
                                ),
                                child: Text(item.title, style: titleStyle),
                              ),
                      ),
                    ),
                    if (item.note != null && item.note!.isNotEmpty)
                      Padding(
                        // Same left inset the title carries, so the note reads
                        // as hanging off it rather than as a second column. The
                        // title's inset is the rename editor's own horizontal
                        // padding (see above); without matching it here the
                        // note started a few pixels to the left of the words it
                        // belongs to.
                        padding: EdgeInsets.only(
                          top: 2,
                          left: _kTitleEditorPadding.left,
                        ),
                        child: VoyagerProseText(
                          item.note!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurface.withValues(
                              alpha: 0.55,
                            ),
                            fontStyle: FontStyle.italic,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          IconButton(
            iconSize: 18,
            padding: EdgeInsets.zero,
            constraints: kMinTouchTarget,
            icon: const Icon(Icons.close),
            tooltip: 'Delete',
            onPressed: onDelete,
          ),
        ],
      ),
    );
  }
}

/// Makes [child] and all the space it is laid out in open the rename editor,
/// and gets out of the way once it is open — a live tap target sitting over a
/// focused text field would steal the click that positions its caret.
class _TapToEdit extends StatelessWidget {
  const _TapToEdit({
    required this.enabled,
    required this.onTap,
    required this.child,
  });

  final bool enabled;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: child,
      ),
    );
  }
}

/// The in-place rename field. Enter commits, Escape backs out; losing focus
/// commits too (see the listener in [_BucketListPopupState.initState]).
class _TitleEditor extends StatelessWidget {
  const _TitleEditor({
    required this.controller,
    required this.focusNode,
    required this.style,
    required this.accentColor,
    required this.onSubmit,
    required this.onCancel,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final TextStyle? style;
  final Color accentColor;
  final VoidCallback onSubmit;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): onCancel},
      child: VimTextScope(
        enabled: VimEnabledScope.of(context) && vimSuitsField(),
        controller: controller,
        multiline: false,
        accentColor: accentColor,
        builder: (context, vim) {
          final textStyle =
              (style ??
                      Theme.of(context).textTheme.bodyMedium ??
                      const TextStyle())
                  .copyWith(decoration: TextDecoration.none);
          return VimOverlayHost(
            session: vim.session,
            snippetSession: vim.snippetSession,
            autocorrectSession: vim.autocorrectSession,
            overlayPaintsSelection: vim.overlayPaintsSelection,
            controller: controller,
            focusNode: focusNode,
            style: textStyle,
            accentColor: accentColor,
            overlayPadding: vimOverlayPadding(
              contentPadding: _kTitleEditorPadding,
              density: Theme.of(context).visualDensity,
              cursorWidth: vim.overlayCaretWidth,
              outlineGap: true,
              outlineCenter: true,
            ),
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              style: textStyle,
              cursorColor: vim.overlayCaretColor(accentColor),
              cursorWidth: vim.overlayCaretWidth,
              undoController: vim.undoController,
              scrollPadding: kVoyagerFieldScrollPadding,
              scrollPhysics: const VoyagerFieldScrollPhysics(),
              inputFormatters: [newlineFormatterFor(1)],
              decoration: const InputDecoration(
                isDense: true,
                border: InputBorder.none,
                contentPadding: _kTitleEditorPadding,
              ),
              onSubmitted: (_) => onSubmit(),
            ),
          );
        },
      ),
    );
  }
}

class _HollowCheckCircle extends StatelessWidget {
  const _HollowCheckCircle({required this.checked, required this.color});

  final bool checked;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: checked ? color.withValues(alpha: 0.18) : Colors.transparent,
        border: Border.all(color: color.withValues(alpha: 0.85), width: 2),
      ),
      child: checked ? Icon(Icons.check, size: 13, color: color) : null,
    );
  }
}

/// Owns controller/focus so Save cannot dispose them during dismiss animation.
class _BucketNoteDialog extends StatefulWidget {
  const _BucketNoteDialog({this.initialNote});

  /// The note a previous completion left, so completing again can correct it
  /// rather than start from blank (BUG-665).
  final String? initialNote;

  @override
  State<_BucketNoteDialog> createState() => _BucketNoteDialogState();
}

class _BucketNoteDialogState extends State<_BucketNoteDialog> {
  late final _controller = TextEditingController(text: widget.initialNote);
  final _focusNode = FocusNode();

  /// The note is a multiline prose body, so emphasis is always on. This field
  /// is a raw [TextField] rather than one of the shared widgets, so it does
  /// its own wrapping (EMPHASIS_FORMATTING.md §5.2).
  late final ProseEditingController _prose;

  @override
  void initState() {
    super.initState();
    // Eagerly, not lazily: a lazy `late final` would first *construct* the
    // wrapper inside dispose on a dialog that never got to build.
    _prose = ProseEditingController(source: _controller, focusNode: _focusNode);
  }

  @override
  void dispose() {
    // Before the focus node it listens to, and before the controller it wraps.
    _prose.dispose();
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _save() => Navigator.of(context).pop((note: _controller.text.trim()));

  @override
  Widget build(BuildContext context) {
    // As in Search's dialogs (BUG-613): in landscape with the keyboard up the
    // title and buttons left the field no height at all, so the note was
    // typed blind (BUG-666). With that little room the field takes what is
    // left and the buttons end the scrolling content.
    final media = MediaQuery.of(context);
    final room = media.size.height - media.padding.vertical;
    final short = room < 360;
    final cramped = room - media.viewInsets.bottom < 200;
    // 48 dp tall on a phone, where the dense buttons were 28 (BUG-669). A
    // width too: a height alone stretches a GlassButton across the dialog.
    final buttonWidth = isAndroid ? 96.0 : null;
    final buttonHeight = isAndroid ? kMinInteractiveDimension : null;
    final actions = <Widget>[
      GlassButton(
        dense: true,
        width: buttonWidth,
        height: buttonHeight,
        onPressed: () => Navigator.of(context).pop((note: null)),
        label: 'Skip',
      ),
      GlassButton(
        dense: true,
        width: buttonWidth,
        height: buttonHeight,
        onPressed: _save,
        label: 'Save',
      ),
    ];
    final dialog = AlertDialog(
      insetPadding: cramped
          ? const EdgeInsets.symmetric(horizontal: 24, vertical: 8)
          : null,
      title: short ? null : const Text('Add a note?'),
      // Always, not only once cramped: switching it as the keyboard rose
      // would rebuild the field and close the keyboard again.
      scrollable: true,
      contentPadding: cramped ? const EdgeInsets.fromLTRB(24, 12, 24, 8) : null,
      // Room to actually write in: the note is prose about how the thing
      // went, and the old four-line box in a shrink-wrapped dialog gave it
      // barely more space than the one-line title field it sits above.
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          SizedBox(
            width: 560,
            height: cramped
                ? (room - media.viewInsets.bottom - 44).clamp(48.0, 260.0)
                : 260,
            child: VimTextScope(
              enabled: VimEnabledScope.of(context) && vimSuitsField(),
              controller: _controller,
              multiline: true,
              proseEmphasis: true,
              builder: (context, vim) {
                final theme = Theme.of(context);
                final textStyle =
                    theme.textTheme.bodyLarge ?? const TextStyle();
                const hintText = 'How did it go? (optional)';
                final emphasisTheme = ProseEmphasisTheme.of(
                  theme.colorScheme,
                  theme.colorScheme.primary,
                );
                _prose.emphasis = emphasisTheme;
                return VimOverlayHost(
                  session: vim.session,
                  snippetSession: vim.snippetSession,
                  autocorrectSession: vim.autocorrectSession,
                  overlayPaintsSelection: vim.overlayPaintsSelection,
                  spanBuilder: _prose.overlaySpan,
                  highlightFill: emphasisTheme.highlightColor,
                  controller: _prose,
                  focusNode: _focusNode,
                  style: textStyle,
                  accentColor: theme.colorScheme.primary,
                  overlayPadding: vimOverlayPadding(
                    contentPadding: kM3OutlinedContentPadding,
                    density: theme.visualDensity,
                    cursorWidth: vim.overlayCaretWidth,
                    outlineGap: true,
                  ),
                  hintText: hintText,
                  fit: StackFit.expand,
                  child: TextField(
                    controller: _prose,
                    focusNode: _focusNode,
                    expands: true,
                    maxLines: null,
                    minLines: null,
                    textAlignVertical: TextAlignVertical.top,
                    keyboardType: TextInputType.multiline,
                    autofocus: true,
                    scrollPadding: kVoyagerFieldScrollPadding,
                    scrollPhysics: const VoyagerFieldScrollPhysics(),
                    // Clipped at the border by [VimOverlayHost] instead.
                    clipBehavior: Clip.none,
                    cursorColor: vim.overlayCaretColor(
                      theme.colorScheme.primary,
                    ),
                    cursorWidth: vim.overlayCaretWidth,
                    undoController: vim.undoController,
                    decoration: const InputDecoration(
                      hintText: hintText,
                      contentPadding: kM3OutlinedContentPadding,
                    ),
                  ),
                );
              },
            ),
          ),
          if (cramped) ...[
            const SizedBox(height: 12),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [actions[0], const SizedBox(width: 8), actions[1]],
            ),
          ],
        ],
      ),
      // Both glass, like every other dialog's action row. Skip was a
      // [TextButton], whose hover overlay reads as a blur smear on top of
      // the dialog's translucent surface rather than as a button lighting up.
      actions: cramped ? null : actions,
    );
    return CtrlEnterToSubmitScope(
      onSubmit: _save,
      // Esc cancels, as a tap outside no longer does.
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              Navigator.of(context).pop(),
        },
        // The keyboard's inset applied at once, as in Search's dialogs:
        // [Dialog] eases it in after the field has scrolled into view
        // (BUG-613).
        child: SafeArea(
          child: Padding(
            padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
            child: MediaQuery.removeViewInsets(
              context: context,
              removeBottom: true,
              child: dialog,
            ),
          ),
        ),
      ),
    );
  }
}
