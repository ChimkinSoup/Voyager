import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/theme/palette_color.dart';
import 'package:voyager/core/utils/ids.dart';
import 'package:voyager/core/widgets/color_picker_field.dart';
import 'package:voyager/core/widgets/ctrl_enter_to_submit_scope.dart';
import 'package:voyager/core/widgets/glass_button.dart';
import 'package:voyager/core/widgets/glass_surface.dart';
import 'package:voyager/core/widgets/voyager_text_field.dart';
import 'package:voyager/domain/models/finance_models.dart';
import 'package:voyager/domain/repositories/repositories.dart';
import 'package:voyager/core/layout/touch_target.dart';
import 'package:voyager/core/widgets/voyager_scroll_view.dart';
import 'package:voyager/features/finance/finance_soft_delete.dart';

/// Opens the add / edit category modal — a named, colored grouping of tags.
Future<void> showCategoryModal(
  BuildContext context,
  WidgetRef ref, {
  FinanceCategory? existing,
}) async {
  // Captured out here, not inside the sheet: the sheet builds its own
  // ProviderScope, and that container is disposed the moment the sheet is
  // dismissed — which can happen while a save is still in flight, when the
  // invalidate still has to land.
  final container = ProviderScope.containerOf(context, listen: false);
  await showVoyagerModal<void>(
    context: context,
    builder: (ctx) => withVoyagerModalHandle(
      ProviderScope(
        parent: container,
        child: _CategoryModal(container: container, existing: existing),
      ),
    ),
  );
}

class _CategoryModal extends ConsumerStatefulWidget {
  const _CategoryModal({required this.container, this.existing});

  /// The app-level container, which outlives this sheet. See
  /// [showCategoryModal].
  final ProviderContainer container;

  final FinanceCategory? existing;

  @override
  ConsumerState<_CategoryModal> createState() => _CategoryModalState();
}

class _CategoryModalState extends ConsumerState<_CategoryModal> {
  late final TextEditingController _nameController;
  late Set<String> _selectedTags;
  late int _colorValue;
  bool _saving = false;

  /// Set when a write throws, so the sheet says what went wrong instead of
  /// silently sitting there with Save disabled forever.
  String? _saveError;

  /// Why the last tag clicked wasn't added, shown under the chips.
  String? _tagWarning;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.existing?.name ?? '');
    _selectedTags = {...?widget.existing?.tags};
    _colorValue = widget.existing?.colorValue ?? 0xFF7C9EFF;
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  bool get _canSave => _nameController.text.trim().isNotEmpty && !_saving;

  /// Every tag on a live transaction, plus whatever is already selected.
  ///
  /// Not `tagColors.keys`: a color row outlives the transactions that made it
  /// — nothing purges one when the last transaction carrying that tag is
  /// deleted — so folding them in here offered tags that no longer exist
  /// anywhere in the ledger. The selected set stays in because a category
  /// being edited must not silently drop a tag that is simply unused today.
  List<String> _knownTags() {
    final transactions =
        ref.watch(transactionsProvider.settled).valueOrNull ?? const [];
    final tags = <String>{
      for (final t in transactions) ...t.tags,
      ..._selectedTags,
    };
    final sorted = tags.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return sorted;
  }

  /// Selects or clears [tag]. A tag can be in one category only: in two, the
  /// breakdown filed it under whichever name sorted first, so a rename moved
  /// money between categories (BUG-118). Adding one that another category
  /// holds (ignoring case, as categories match) is refused with a warning.
  void _toggleTag(String tag, bool selected, List<FinanceCategory> others) {
    final owner = selected ? categoryForTags([tag], others) : null;
    setState(() {
      _tagWarning = owner == null ? null : _takenMessage(tag, owner);
      if (owner != null) return;
      if (selected) {
        _selectedTags.add(tag);
      } else {
        _selectedTags.remove(tag);
      }
    });
  }

  String _takenMessage(String tag, FinanceCategory owner) =>
      '#$tag is already in "${owner.name}". A tag can be in one category '
      'only.';

  /// The first tag added in this sheet that another live category on disk
  /// already holds, with its owner. Checked at save as well as on the chip:
  /// the chip checks a list that may not have loaded yet, or may be a frame
  /// stale. Tags the category held before the sheet opened are left alone,
  /// so a pair shared from before the rule existed doesn't block a rename.
  Future<(String, FinanceCategory)?> _takenOnDisk(
    FinanceRepository repo,
  ) async {
    final others = [
      for (final c in await repo.listCategories())
        if (c.id != widget.existing?.id) c,
    ];
    final before = {...?widget.existing?.tags};
    for (final tag in _selectedTags.difference(before)) {
      final owner = categoryForTags([tag], others);
      if (owner != null) return (tag, owner);
    }
    return null;
  }

  Future<void> _save() async {
    if (!_canSave) return;
    setState(() {
      _saving = true;
      _saveError = null;
    });
    final now = utcNow();
    final existing = widget.existing;
    // Read before the first await: `ref` throws once this sheet is disposed.
    final repo = ref.read(financeRepositoryProvider);
    final container = widget.container;

    try {
      if (await _takenOnDisk(repo) case (final tag, final owner)?) {
        if (!mounted) return;
        setState(() {
          _saving = false;
          _tagWarning = _takenMessage(tag, owner);
        });
        return;
      }
      // Re-read rather than trusting [existing] — see the goal sheet.
      final onDisk = existing == null
          ? null
          : (await repo.listCategories(
              includeDeleted: true,
            )).where((c) => c.id == existing.id).firstOrNull;
      final base = onDisk ?? existing;
      // Editing, only the fields changed in this sheet are applied over the
      // row as it is now, as the goal sheet does (BUG-233).
      T pick<T>(bool edited, T mine, T Function(FinanceCategory c) disk) =>
          existing == null || onDisk == null || edited ? mine : disk(onDisk);
      await repo.upsertCategory(
        FinanceCategory(
          id: existing?.id ?? newId(),
          createdAt: base?.createdAt ?? now,
          updatedAt: now,
          version: base == null ? 0 : base.version + 1,
          deletedAt: base?.deletedAt,
          name: pick(
            _nameController.text.trim() != existing?.name,
            _nameController.text.trim(),
            (c) => c.name,
          ),
          colorValue: pick(
            _colorValue != existing?.colorValue,
            _colorValue,
            (c) => c.colorValue,
          ),
          tags: pick(
            !setEquals(_selectedTags, {...?existing?.tags}),
            _selectedTags.toList()..sort(),
            (c) => c.tags,
          ),
        ),
      );
      // Through the container, not `ref`: the invalidate has to land even
      // when the sheet was dismissed mid-write.
      container.invalidate(financeCategoriesProvider);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveError = 'Could not save: $e';
      });
    }
  }

  Future<void> _delete() async {
    final existing = widget.existing;
    // _saving also guards the delete: the icon is only disabled by it, so two
    // taps inside the await window would otherwise write two tombstones and
    // burn two version numbers on one logical delete.
    if (existing == null || _saving) return;
    setState(() {
      _saving = true;
      _saveError = null;
    });
    // The root overlay, resolved before the sheet closes: the undo offer has
    // to outlive the sheet that raised it, as the budget sheet's does.
    final overlay = Overlay.of(context, rootOverlay: true);
    final deleted = await deleteCategoryWithUndo(
      overlay: overlay,
      container: widget.container,
      repo: ref.read(financeRepositoryProvider),
      category: existing,
    );
    if (!mounted) return;
    if (!deleted) {
      // The helper has already said so in its own toast.
      setState(() => _saving = false);
      return;
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = paletteColor(_colorValue, context);
    final tags = _knownTags();
    final others = [
      for (final c
          in ref.watch(financeCategoriesProvider.settled).valueOrNull ??
              const <FinanceCategory>[])
        if (c.id != widget.existing?.id) c,
    ];
    final viewInsets = MediaQuery.of(context).viewInsets.bottom;

    final sheet = Padding(
      padding: EdgeInsets.only(bottom: viewInsets),
      child: VoyagerScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text(
                    widget.existing == null ? 'New category' : 'Edit category',
                    style: theme.textTheme.titleMedium,
                  ),
                  const Spacer(),
                  if (widget.existing != null)
                    IconButton(
                      onPressed: _saving ? null : _delete,
                      icon: Icon(
                        PhosphorIconsRegular.trash,
                        size: 18,
                        color: theme.colorScheme.error,
                      ),
                      tooltip: 'Delete',
                      padding: EdgeInsets.zero,
                      constraints: kMinTouchTarget,
                    ),
                  IconButton(
                    onPressed: Navigator.of(context).pop,
                    icon: const Icon(PhosphorIconsRegular.x, size: 18),
                    tooltip: 'Close',
                    padding: EdgeInsets.zero,
                    constraints: kMinTouchTarget,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              // Focused when editing too: with nothing focused, Ctrl+Enter
              // and typing went nowhere (BUG-117).
              VoyagerTextField(
                controller: _nameController,
                autofocus: true,
                accentColor: accent,
                decoration: const InputDecoration(
                  labelText: 'Category name',
                  hintText: 'Eating out',
                ),
                onSubmitted: (_) => _save(),
              ),
              const SizedBox(height: 18),
              Text('Tags in this category', style: theme.textTheme.labelMedium),
              const SizedBox(height: 8),
              if (tags.isEmpty)
                Text(
                  'No tags yet — tag a transaction first, then group them here.',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                )
              else
                // The chips and swatches sit inside the fields' tap region:
                // a click on one used to unfocus the name field, after which
                // Ctrl+Enter no longer saved (BUG-117).
                TextFieldTapRegion(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final tag in tags)
                        FilterChip(
                          label: Text(
                            '#$tag',
                            style: const TextStyle(fontSize: 12),
                          ),
                          selected: _selectedTags.contains(tag),
                          visualDensity: VisualDensity.compact,
                          selectedColor: accent.withValues(alpha: 0.22),
                          checkmarkColor: accent,
                          onSelected: (selected) =>
                              _toggleTag(tag, selected, others),
                        ),
                    ],
                  ),
                ),
              if (_tagWarning != null) ...[
                const SizedBox(height: 8),
                Text(
                  _tagWarning!,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
              const SizedBox(height: 18),
              TextFieldTapRegion(
                child: ColorPickerField(
                  label: 'Color',
                  value: _colorValue,
                  onChanged: (c) => setState(() => _colorValue = c),
                  swatchRadius: 16,
                ),
              ),
              if (_saveError != null) ...[
                const SizedBox(height: 16),
                Text(
                  _saveError!,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
              const SizedBox(height: 24),
              // The button is the only thing the typed name drives. Watching
              // it here rather than rebuilding the whole sheet per keystroke
              // also spares the sheet's GlassSurface a window-sized re-blur
              // for every character.
              ListenableBuilder(
                listenable: _nameController,
                builder: (context, _) => GlassButton(
                  onPressed: _canSave ? _save : null,
                  label: widget.existing == null ? 'Add' : 'Save',
                  color: accent,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return CtrlEnterToSubmitScope(onSubmit: _save, child: sheet);
  }
}
