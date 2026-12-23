import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/layout/touch_target.dart';
import 'package:voyager/core/layout/window_size_class.dart';
import 'package:voyager/core/theme/palette_color.dart';
import 'package:voyager/core/utils/ids.dart';
import 'package:voyager/core/widgets/confirm_dialog.dart';
import 'package:voyager/core/widgets/ctrl_enter_to_submit_scope.dart';
import 'package:voyager/core/widgets/glass_button.dart';
import 'package:voyager/core/widgets/labeled_text_field.dart';
import 'package:voyager/core/widgets/prompt_name_dialog.dart';
import 'package:voyager/core/widgets/selector_pill.dart';
import 'package:voyager/core/widgets/voyager_checkbox.dart';
import 'package:voyager/core/widgets/voyager_dialog.dart';
import 'package:voyager/core/widgets/voyager_popup_menu_item.dart';
import 'package:voyager/core/widgets/voyager_scroll_view.dart';
import 'package:voyager/domain/models/ranking_models.dart';
import 'package:voyager/domain/rankings/ranking_queries.dart';
import 'package:voyager/features/rankings/rankings_actions.dart';
import 'package:voyager/features/rankings/rankings_category_dialog.dart';
import 'package:voyager/features/rankings/rankings_icons.dart';
import 'package:voyager/features/rankings/rankings_providers.dart';
import 'package:voyager/core/widgets/scroll_offset_isolate.dart';
import 'package:voyager/features/trash/trash_dialog.dart';
import 'package:voyager/features/trash/trash_kinds.dart';

/// Everything the page configures: the categories themselves, their scales and
/// switches, and their two field templates.
///
/// One sheet rather than a settings page because all of it is per-category —
/// there is no app-level rankings setting to put anywhere else.
/// [initialCategoryId] is the category the page is showing, so the sheet opens
/// on the one being looked at rather than always on the first in the list.
Future<void> showRankingsManageSheet(
  BuildContext context,
  WidgetRef ref, {
  String? initialCategoryId,
}) async {
  // Captured before the dialog: removing the last category inside it swaps the
  // widget [ref] belongs to for the empty state, and that ref throws on Done.
  final container = ProviderScope.containerOf(ref.context, listen: false);
  await showVoyagerDialog<void>(
    context: context,
    builder: (context) =>
        _RankingsManageDialog(initialCategoryId: initialCategoryId),
  );
  invalidateRankingProvidersIn(container);
}

enum _ManageTab { settings, parentTemplate, childTemplate }

class _RankingsManageDialog extends ConsumerStatefulWidget {
  const _RankingsManageDialog({this.initialCategoryId});

  final String? initialCategoryId;

  @override
  ConsumerState<_RankingsManageDialog> createState() =>
      _RankingsManageDialogState();
}

class _RankingsManageDialogState extends ConsumerState<_RankingsManageDialog> {
  late String? _selectedId = widget.initialCategoryId;
  var _tab = _ManageTab.settings;

  /// On a phone the list and the settings take turns (BUG-689): whether the
  /// settings are the one showing.
  var _paneShowing = false;

  RankingsActions get _actions => RankingsActions(ref);

  @override
  Widget build(BuildContext context) {
    final categories =
        ref.watch(rankingCategoriesProvider.settled).valueOrNull ??
        const <RankingCategory>[];
    final selected =
        categories
            .where((category) => category.id == _selectedId)
            .firstOrNull ??
        categories.firstOrNull;

    // Two panes side by side left the settings a sliver on a phone; there the
    // list opens a category's settings in its place, and Back returns.
    final compact = context.isCompactWidth;
    final paneShowing = compact && _paneShowing && selected != null;
    final list = _CategoryList(
      categories: categories,
      selectedId: selected?.id,
      onSelect: (id) => setState(() {
        _selectedId = id;
        _paneShowing = true;
      }),
      onCreate: _createCategory,
      onReorder: _actions.reorderCategories,
    );
    final pane = selected == null
        ? const Center(child: Text('No categories yet.'))
        : _CategoryPane(
            category: selected,
            tab: _tab,
            onTab: (tab) => setState(() => _tab = tab),
          );

    final dialog = AlertDialog(
      title: const Text('Manage rankings'),
      insetPadding: compact
          ? const EdgeInsets.symmetric(horizontal: 12, vertical: 24)
          : null,
      contentPadding: compact ? const EdgeInsets.fromLTRB(12, 16, 12, 8) : null,
      content: SizedBox(
        width: 720,
        height: 460,
        child: !compact
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(width: 200, child: list),
                  const VerticalDivider(width: 1),
                  Expanded(child: pane),
                ],
              )
            : paneShowing
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _PaneBackRow(
                    category: selected,
                    onBack: () => setState(() => _paneShowing = false),
                  ),
                  const Divider(height: 1),
                  Expanded(child: pane),
                ],
              )
            : list,
      ),
      actions: [
        GlassButton(
          dense: true,
          onPressed: () =>
              showTrashDialog(context, feature: TrashFeature.rankings),
          icon: const Icon(PhosphorIconsRegular.trash),
          label: 'Recently deleted',
        ),
        GlassButton(
          onPressed: () => Navigator.pop(context),
          label: 'Done',
          dense: true,
        ),
      ],
    );
    return PopScope(
      canPop: !paneShowing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _paneShowing = false);
      },
      child: CtrlEnterToSubmitScope(
        onSubmit: () => Navigator.pop(context),
        child: dialog,
      ),
    );
  }

  Future<void> _createCategory() async {
    final categories =
        ref.read(rankingCategoriesProvider).valueOrNull ??
        const <RankingCategory>[];
    final result = await showRankingCategoryDialog(context);
    if (result == null) return;
    final created = await _actions.createCategory(
      name: result.name,
      colorValue: result.color,
      iconKey: result.iconKey,
      sortOrder: rankingNextCategorySortOrder(categories),
    );
    if (mounted) setState(() => _selectedId = created.id);
  }
}

/// The way back from a category's settings to the list, on a phone.
class _PaneBackRow extends StatelessWidget {
  const _PaneBackRow({required this.category, required this.onBack});

  final RankingCategory category;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        IconButton(
          tooltip: 'All categories',
          constraints: kMinTouchTarget,
          onPressed: onBack,
          icon: const Icon(PhosphorIconsRegular.arrowLeft, size: 18),
        ),
        Icon(
          rankingCategoryIcon(category.iconKey),
          size: 18,
          color: paletteColor(category.colorValue, context),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            category.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall,
          ),
        ),
      ],
    );
  }
}

/// The categories, in the order the picker offers them (§2.2).
///
/// Reordering lives here and nowhere else now: it is a thing you do once, when
/// a list stops being the one you open first, and it was costing the page a
/// whole tier of chrome to keep a drag handle within reach every day.
class _CategoryList extends StatelessWidget {
  const _CategoryList({
    required this.categories,
    required this.selectedId,
    required this.onSelect,
    required this.onCreate,
    required this.onReorder,
  });

  final List<RankingCategory> categories;
  final String? selectedId;
  final ValueChanged<String> onSelect;
  final VoidCallback onCreate;
  final ValueChanged<List<String>> onReorder;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          // One dialog route holds this list and both right-hand panes, so
          // swapping panes would otherwise hand a remounted scrollable this
          // list's saved offset — see [ScrollOffsetIsolate].
          child: ScrollOffsetIsolate(
            child: ReorderableListView.builder(
              buildDefaultDragHandles: false,
              itemCount: categories.length,
              // onReorderItem, not onReorder: it already adjusts newIndex for
              // the removed row, which the deprecated callback leaves to the
              // caller to get right.
              onReorderItem: (oldIndex, newIndex) {
                final ids = [for (final c in categories) c.id];
                ids.insert(newIndex, ids.removeAt(oldIndex));
                onReorder(ids);
              },
              itemBuilder: (context, index) {
                final category = categories[index];
                final selected = category.id == selectedId;
                return ReorderableDelayedDragStartListener(
                  key: ValueKey(category.id),
                  index: index,
                  child: ListTile(
                    dense: true,
                    selected: selected,
                    selectedTileColor: Color(
                      category.colorValue,
                    ).withValues(alpha: 0.12),
                    leading: Icon(
                      rankingCategoryIcon(category.iconKey),
                      size: 18,
                      color: paletteColor(category.colorValue, context),
                    ),
                    title: Text(
                      category.name,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium,
                    ),
                    subtitle: category.isArchived
                        ? Text('Archived', style: theme.textTheme.labelSmall)
                        : null,
                    onTap: () => onSelect(category.id),
                  ),
                );
              },
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: GlassButton(
              dense: true,
              onPressed: onCreate,
              icon: const Icon(PhosphorIconsRegular.plus, size: 13),
              label: 'New category',
            ),
          ),
        ),
      ],
    );
  }
}

class _CategoryPane extends ConsumerWidget {
  const _CategoryPane({
    required this.category,
    required this.tab,
    required this.onTab,
  });

  final RankingCategory category;
  final _ManageTab tab;
  final ValueChanged<_ManageTab> onTab;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: SegmentedButton<_ManageTab>(
            showSelectedIcon: false,
            style: SegmentedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
            ),
            segments: [
              const ButtonSegment(
                value: _ManageTab.settings,
                label: Text('Settings'),
              ),
              const ButtonSegment(
                value: _ManageTab.parentTemplate,
                label: Text('Entry fields'),
              ),
              ButtonSegment(
                value: _ManageTab.childTemplate,
                label: Text('${category.childUnitLabel} fields'),
                enabled: category.childUnitsEnabled,
              ),
            ],
            selected: {tab},
            onSelectionChanged: (selection) => onTab(selection.first),
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: switch (tab) {
            _ManageTab.settings => _CategorySettings(category: category),
            _ManageTab.parentTemplate => _TemplateEditor(
              key: ValueKey('${category.id}-parent'),
              category: category,
              isParentTemplate: true,
            ),
            _ManageTab.childTemplate => _TemplateEditor(
              key: ValueKey('${category.id}-child'),
              category: category,
              isParentTemplate: false,
            ),
          },
        ),
      ],
    );
  }
}

class _CategorySettings extends ConsumerWidget {
  const _CategorySettings({required this.category});

  final RankingCategory category;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final actions = RankingsActions(ref);
    final accent = paletteColor(category.colorValue, context);
    final rescaling = ref.watch(rankingRescalesInFlightProvider);

    // Remounted by both the tab switch and picking another category, into
    // a route whose one page-storage slot the other panes also write —
    // see [ScrollOffsetIsolate].
    return ScrollOffsetIsolate(
      child: VoyagerScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    category.name,
                    style: theme.textTheme.titleSmall,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                GlassButton(
                  dense: true,
                  color: accent,
                  onPressed: () async {
                    final result = await showRankingCategoryDialog(
                      context,
                      title: 'Edit category',
                      submitLabel: 'Save',
                      initialName: category.name,
                      initialColor: category.colorValue,
                      initialIconKey: category.iconKey,
                    );
                    if (result == null) return;
                    await actions.patchCategory(
                      category.id,
                      (stored) => stored.copyWith(
                        name: result.name,
                        colorValue: result.color,
                        iconKey: result.iconKey,
                      ),
                    );
                  },
                  icon: const Icon(PhosphorIconsRegular.pencilSimple, size: 13),
                  label: 'Name, colour, icon',
                ),
              ],
            ),
            const SizedBox(height: 8),
            _Toggle(
              label: 'Child units',
              help: 'Episodes under a show, dishes at a restaurant.',
              value: category.childUnitsEnabled,
              accent: accent,
              onChanged: (value) => actions.patchCategory(
                category.id,
                (stored) => stored.copyWith(childUnitsEnabled: value),
              ),
            ),
            if (category.childUnitsEnabled) ...[
              const SizedBox(height: 8),
              // Keyed by category: unkeyed, picking another category reused the
              // field's controller, still holding the previous category's label
              // — and Enter wrote it onto this one.
              _UnitLabelField(
                key: ValueKey('unit-label-${category.id}'),
                category: category,
              ),
              _Toggle(
                label: 'Track progress',
                help:
                    'Mark the ${category.childUnitLabel.toLowerCase()} you '
                    'stopped in, and how far in.',
                value: category.progressEnabled,
                accent: accent,
                onChanged: (value) => actions.patchCategory(
                  category.id,
                  (stored) => stored.copyWith(progressEnabled: value),
                ),
              ),
              _Toggle(
                label:
                    'Count repeats of '
                    '${category.childUnitLabel.toLowerCase()}s',
                help:
                    'How many times you have had each '
                    '${category.childUnitLabel.toLowerCase()}.',
                value: category.childCountEnabled,
                accent: accent,
                onChanged: (value) => actions.patchCategory(
                  category.id,
                  (stored) => stored.copyWith(childCountEnabled: value),
                ),
              ),
            ],
            const Divider(height: 24),
            _Toggle(
              label: 'Images on entries',
              value: category.imagesOnParent,
              accent: accent,
              onChanged: (value) => actions.patchCategory(
                category.id,
                (stored) => stored.copyWith(imagesOnParent: value),
              ),
            ),
            if (category.childUnitsEnabled)
              _Toggle(
                label: 'Images on ${category.childUnitLabel.toLowerCase()}s',
                value: category.imagesOnChild,
                accent: accent,
                onChanged: (value) => actions.patchCategory(
                  category.id,
                  (stored) => stored.copyWith(imagesOnChild: value),
                ),
              ),
            _Toggle(
              label: 'Count repeats',
              help: 'How many times you have watched, visited or had an entry.',
              value: category.parentCountEnabled,
              accent: accent,
              onChanged: (value) => actions.patchCategory(
                category.id,
                (stored) => stored.copyWith(parentCountEnabled: value),
              ),
            ),
            _Toggle(
              label: 'Locations',
              help: 'Pin entries to places and show them on a map.',
              value: category.locationEnabled,
              accent: accent,
              onChanged: (value) => actions.patchCategory(
                category.id,
                (stored) => stored.copyWith(locationEnabled: value),
              ),
            ),
            const Divider(height: 24),
            _ScaleRow(
              label: 'Entry scale',
              scoreMax: category.parentScoreMax,
              accent: accent,
              busy: rescaling.contains(rankingRescaleKey(category.id)),
              onChanged: (value) => _rescaleOverall(
                context,
                ref,
                category,
                isParent: true,
                scoreMax: value,
              ),
            ),
            _PrecisionRow(
              label: 'Entry step',
              help: 'Inherited by every entry field that has not opted out.',
              precision: category.parentScorePrecision,
              accent: accent,
              onChanged: (value) => _changeOverallPrecision(
                context,
                ref,
                category,
                isParent: true,
                precision: value,
              ),
            ),
            if (category.childUnitsEnabled) ...[
              const SizedBox(height: 8),
              _ScaleRow(
                label: '${category.childUnitLabel} scale',
                scoreMax: category.childScoreMax,
                accent: accent,
                busy: rescaling.contains(
                  rankingRescaleKey(category.id, isParent: false),
                ),
                onChanged: (value) => _rescaleOverall(
                  context,
                  ref,
                  category,
                  isParent: false,
                  scoreMax: value,
                ),
              ),
              _PrecisionRow(
                label: '${category.childUnitLabel} step',
                precision: category.childScorePrecision,
                accent: accent,
                onChanged: (value) => _changeOverallPrecision(
                  context,
                  ref,
                  category,
                  isParent: false,
                  precision: value,
                ),
              ),
            ],
            const Divider(height: 24),
            Row(
              children: [
                GlassButton(
                  dense: true,
                  onPressed: () => actions.setCategoryArchived(
                    category.id,
                    archived: !category.isArchived,
                  ),
                  icon: Icon(
                    category.isArchived
                        ? PhosphorIconsRegular.arrowCounterClockwise
                        : PhosphorIconsRegular.archive,
                    size: 13,
                  ),
                  label: category.isArchived ? 'Unarchive' : 'Archive',
                ),
                const Spacer(),
                GlassButton(
                  dense: true,
                  color: theme.colorScheme.error,
                  onPressed: () async {
                    final entries = await ref
                        .read(rankingRepositoryProvider)
                        .listParents(category.id);
                    if (!context.mounted) return;
                    await confirmDeleteRankingCategory(
                      context,
                      ref,
                      category,
                      entryCount: entries.length,
                    );
                  },
                  icon: const Icon(PhosphorIconsRegular.trash, size: 13),
                  label: 'Delete',
                ),
              ],
            ),
            if (category.isArchived)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Archived categories are hidden from the picker and open '
                  'read-only.',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The child-unit label gets its own field because it renames things all over
/// the page — the list's section header, the row's count, the fields tab.
class _UnitLabelField extends ConsumerStatefulWidget {
  const _UnitLabelField({super.key, required this.category});

  final RankingCategory category;

  @override
  ConsumerState<_UnitLabelField> createState() => _UnitLabelFieldState();
}

class _UnitLabelFieldState extends ConsumerState<_UnitLabelField> {
  late final TextEditingController _controller;
  final _focusNode = FocusNode();

  /// Resolved up front so the commit in [dispose] — switching tab or closing
  /// the sheet with the box still focused — doesn't touch a dead [ref].
  late final RankingsActions _actions;

  /// The label last written from here, so Enter followed by the blur it
  /// causes saves once rather than twice.
  late String _committed;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.category.childUnitLabel);
    _committed = widget.category.childUnitLabel;
    _actions = RankingsActions(ref);
    _focusNode.addListener(() {
      if (!_focusNode.hasFocus) _commit(_controller.text);
    });
  }

  /// A stored label that moves — another device renaming it — is the new
  /// baseline, so the one typed here can be written over it again.
  @override
  void didUpdateWidget(_UnitLabelField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.category.childUnitLabel != oldWidget.category.childUnitLabel) {
      _committed = widget.category.childUnitLabel;
    }
  }

  @override
  void dispose() {
    _commit(_controller.text);
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final field = LabeledTextField(
      label: 'Unit name',
      controller: _controller,
      focusNode: _focusNode,
      dense: true,
      // Taller than the dense default: this box sits alone under a toggle
      // rather than in a stack of compact fields, and 8px of vertical padding
      // reads as a slot rather than a field.
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      accentColor: paletteColor(widget.category.colorValue, context),
      onSubmitted: _commit,
      onChanged: (_) {},
    );
    // Ctrl+Enter is Done, flushed: commits here rather than waiting on the
    // unmount, so the save starts before the route pops. Nearer than the
    // dialog's own scope, so it wins while the box has focus.
    return CtrlEnterToSubmitScope(
      onSubmit: () {
        _commit(_controller.text);
        Navigator.pop(context);
      },
      child: field,
    );
  }

  void _commit(String value) {
    final label = value.trim();
    if (label.isEmpty ||
        label == widget.category.childUnitLabel ||
        label == _committed) {
      return;
    }
    _committed = label;
    _actions.patchCategory(
      widget.category.id,
      (stored) => stored.copyWith(childUnitLabel: label),
    );
  }
}

class _Toggle extends StatelessWidget {
  const _Toggle({
    required this.label,
    required this.value,
    required this.accent,
    required this.onChanged,
    this.help,
  });

  final String label;
  final String? help;
  final bool value;
  final Color accent;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return MergeSemantics(
      child: InkWell(
        onTap: () => onChanged(!value),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            children: [
              VoyagerCheckbox(
                value: value,
                onChanged: onChanged,
                accentColor: accent,
                celebrateOnComplete: false,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: theme.textTheme.bodyMedium),
                    if (help != null)
                      Text(
                        help!,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ScaleRow extends StatelessWidget {
  const _ScaleRow({
    required this.label,
    required this.scoreMax,
    required this.accent,
    required this.onChanged,
    this.busy = false,
  });

  final String label;
  final int scoreMax;
  final Color accent;
  final ValueChanged<int> onChanged;

  /// A rescale of this scale is running; the pills do nothing until it lands.
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(child: Text(label, style: theme.textTheme.bodyMedium)),
          for (final option in rankingScoreMaxOptions) ...[
            SelectorPill(
              label: 'out of $option',
              dense: true,
              accentColor: accent,
              fillWhenActive: true,
              isActive: scoreMax == option,
              onTap: busy ? () {} : () => onChanged(option),
            ),
            const SizedBox(width: 6),
          ],
        ],
      ),
    );
  }
}

/// Add, rename, reorder, rescale, remove — and the orphan list that removing
/// feeds, which is the only way a field's stored values come back (§7.3).
class _TemplateEditor extends ConsumerWidget {
  const _TemplateEditor({
    super.key,
    required this.category,
    required this.isParentTemplate,
  });

  final RankingCategory category;
  final bool isParentTemplate;

  List<RankingTemplateField> get _all =>
      isParentTemplate ? category.parentTemplate : category.childTemplate;

  List<RankingTemplateField> get _active => [
    for (final field in _all)
      if (!field.isRemoved) field,
  ];

  List<RankingTemplateField> get _orphans => [
    for (final field in _all)
      if (field.isRemoved) field,
  ];

  /// The template is always written whole — active fields in their new order,
  /// then the orphans — so `sortOrder` is renumbered from the list itself and
  /// a removed field can never take a position in it.
  ///
  /// [edit] is handed the stored template's active fields rather than these —
  /// see [RankingsActions.saveTemplate].
  Future<void> _write(
    WidgetRef ref,
    List<RankingTemplateField> Function(List<RankingTemplateField> active) edit,
  ) => RankingsActions(ref).saveTemplate(
    category.id,
    isParentTemplate: isParentTemplate,
    edit: (stored) => [
      ...edit([
        for (final field in stored)
          if (!field.isRemoved) field,
      ]),
      for (final field in stored)
        if (field.isRemoved) field,
    ],
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final accent = paletteColor(category.colorValue, context);
    final active = _active;
    final orphans = _orphans;
    final rescaling = ref.watch(rankingRescalesInFlightProvider);
    final overallPrecision = isParentTemplate
        ? category.parentScorePrecision
        : category.childScorePrecision;
    final inheritLabel = isParentTemplate
        ? 'Same as overall'
        : 'Same as child overall';

    // One of the three panes the tab switch mounts one at a time, each
    // keyless — see [ScrollOffsetIsolate].
    return ScrollOffsetIsolate(
      child: VoyagerScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Fields step in ${_precisionSentence(overallPrecision)} unless '
              'they opt out of the overall score.',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            if (active.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'No fields. Entries still have an overall score and notes.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              )
            else
              // Mounted only once a field exists, into a pane that may already be
              // scrolled — see [ScrollOffsetIsolate].
              ScrollOffsetIsolate(
                child: ReorderableListView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  buildDefaultDragHandles: false,
                  itemCount: active.length,
                  onReorderItem: (oldIndex, newIndex) {
                    final order = [for (final field in active) field.id];
                    order.insert(newIndex, order.removeAt(oldIndex));
                    // By id, onto the stored fields: one added since this list
                    // was drawn keeps its place at the end.
                    _write(
                      ref,
                      (stored) => [
                        for (final id in order)
                          ...stored.where((field) => field.id == id),
                        ...stored.where((field) => !order.contains(field.id)),
                      ],
                    );
                  },
                  itemBuilder: (context, index) => _FieldRow(
                    key: ValueKey(active[index].id),
                    index: index,
                    field: active[index],
                    accent: accent,
                    overallPrecision: overallPrecision,
                    inheritLabel: inheritLabel,
                    onPrecision: (inherit, precision) => _changeFieldPrecision(
                      context,
                      ref,
                      category,
                      active[index],
                      isParentTemplate: isParentTemplate,
                      inherit: inherit,
                      precision: precision,
                    ),
                    onRename: (label) => _write(
                      ref,
                      (stored) => [
                        for (final field in stored)
                          if (field.id == active[index].id)
                            field.copyWith(label: label)
                          else
                            field,
                      ],
                    ),
                    onToggleNotes: () => _write(
                      ref,
                      (stored) => [
                        for (final field in stored)
                          if (field.id == active[index].id)
                            field.copyWith(notesEnabled: !field.notesEnabled)
                          else
                            field,
                      ],
                    ),
                    rescaling: rescaling.contains(
                      rankingRescaleKey(category.id, fieldId: active[index].id),
                    ),
                    onRescale: (scoreMax) =>
                        _rescale(context, ref, active[index], scoreMax),
                    // Removed rather than dropped: the field leaves the active
                    // list and joins the orphans, which is what keeps the values
                    // entries already hold restorable.
                    onRemove: () => RankingsActions(ref).saveTemplate(
                      category.id,
                      isParentTemplate: isParentTemplate,
                      edit: (stored) => [
                        for (final field in stored)
                          if (field.id != active[index].id) field,
                        for (final field in stored)
                          if (field.id == active[index].id)
                            field.isRemoved
                                ? field
                                : field.copyWith(removedAt: utcNow()),
                      ],
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: GlassButton(
                dense: true,
                color: accent,
                onPressed: () async {
                  final label = await showPromptNameDialog(
                    context,
                    title: 'New field',
                    label: 'Field name',
                  );
                  if (label == null || label.trim().isEmpty) return;
                  await _write(
                    ref,
                    (stored) => [
                      ...stored,
                      RankingTemplateField(
                        id: newId(),
                        label: label.trim(),
                        sortOrder: stored.length,
                        scoreMax: isParentTemplate
                            ? category.parentScoreMax
                            : category.childScoreMax,
                      ),
                    ],
                  );
                },
                icon: const Icon(PhosphorIconsRegular.plus, size: 13),
                label: 'Add field',
              ),
            ),
            if (orphans.isNotEmpty) ...[
              const Divider(height: 24),
              Text('Removed fields', style: theme.textTheme.labelMedium),
              const SizedBox(height: 2),
              Text(
                'Their scores and notes are still on the entries. Restore one to '
                'show it again.',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
              for (final orphan in orphans)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          orphan.label,
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                      GlassButton(
                        dense: true,
                        onPressed: () => RankingsActions(ref).saveTemplate(
                          category.id,
                          isParentTemplate: isParentTemplate,
                          edit: (stored) => [
                            for (final field in stored)
                              if (!field.isRemoved) field,
                            for (final field in stored)
                              if (field.id == orphan.id && field.isRemoved)
                                field.copyWith(clearRemovedAt: true),
                            for (final field in stored)
                              if (field.isRemoved && field.id != orphan.id)
                                field,
                          ],
                        ),
                        label: 'Restore',
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _rescale(
    BuildContext context,
    WidgetRef ref,
    RankingTemplateField field,
    int scoreMax,
  ) async {
    if (field.scoreMax == scoreMax) return;
    final confirmed = await showConfirmDialog(
      context,
      title: 'Rescale "${field.label}"?',
      message: scoreMax < field.scoreMax
          ? 'Every score already recorded for this field will be halved and '
                'rounded to the nearest step. This cannot be undone exactly.'
          : 'Every score already recorded for this field will be doubled onto '
                'the new scale.',
      confirmLabel: 'Rescale',
    );
    if (!confirmed || !context.mounted) return;
    await _runRescale(
      ref,
      rankingRescaleKey(category.id, fieldId: field.id),
      (actions) => actions.rescaleTemplateField(
        category.id,
        field.id,
        scoreMax: scoreMax,
        isParentTemplate: isParentTemplate,
      ),
    );
  }
}

/// Moves an entry's or a unit's overall score onto the other scale, carrying
/// every stored score with it — the same warning and the same one-transaction
/// rewrite a template field gets.
Future<void> _rescaleOverall(
  BuildContext context,
  WidgetRef ref,
  RankingCategory category, {
  required bool isParent,
  required int scoreMax,
}) async {
  final fromMax = isParent ? category.parentScoreMax : category.childScoreMax;
  if (fromMax == scoreMax) return;
  final whose = isParent ? 'entry' : category.childUnitLabel.toLowerCase();
  final confirmed = await showConfirmDialog(
    context,
    title: 'Rescale ${isParent ? 'entry' : category.childUnitLabel} scores?',
    message: scoreMax < fromMax
        ? 'Every $whose overall score already recorded will be halved and '
              'rounded to the nearest step. This cannot be undone exactly.'
        : 'Every $whose overall score already recorded will be doubled onto '
              'the new scale.',
    confirmLabel: 'Rescale',
  );
  if (!confirmed || !context.mounted) return;
  final container = ProviderScope.containerOf(context, listen: false);
  await _runRescale(
    ref,
    rankingRescaleKey(category.id, isParent: isParent),
    (actions) => actions.rescaleOverall(
      category.id,
      scoreMax: scoreMax,
      isParent: isParent,
    ),
  );
  // A range narrowed on the old scale means something else on the new one.
  if (isParent &&
      container.read(rankingActiveCategoryProvider)?.id == category.id) {
    final filters = container.read(rankingFiltersProvider);
    if (filters.hasScoreRange) {
      container.read(rankingFiltersProvider.notifier).state = filters.copyWith(
        clearScoreMin: true,
        clearScoreMax: true,
      );
    }
  }
}

/// Runs [rescale] unless the same one is already running, and holds its key
/// in [rankingRescalesInFlightProvider] until it lands so the pills that start
/// it stay inert meanwhile.
Future<void> _runRescale(
  WidgetRef ref,
  String key,
  Future<void> Function(RankingsActions actions) rescale,
) async {
  // Off the container: the pane that started this may be remounted by a tab
  // switch before it finishes.
  final container = ProviderScope.containerOf(ref.context, listen: false);
  final inFlight = container.read(rankingRescalesInFlightProvider.notifier);
  if (inFlight.state.contains(key)) return;
  inFlight.state = {...inFlight.state, key};
  try {
    await rescale(RankingsActions.detached(container));
  } finally {
    inFlight.state = {...inFlight.state}..remove(key);
  }
}

class _FieldRow extends StatelessWidget {
  const _FieldRow({
    super.key,
    required this.index,
    required this.field,
    required this.accent,
    required this.overallPrecision,
    required this.inheritLabel,
    required this.onPrecision,
    required this.onRename,
    required this.onToggleNotes,
    required this.onRescale,
    required this.onRemove,
    this.rescaling = false,
  });

  final int index;

  /// This field's rescale is running; its scale pills do nothing until then.
  final bool rescaling;
  final RankingTemplateField field;
  final Color accent;

  /// What the field falls back to while it inherits, so the row can show the
  /// step it is actually on rather than the word "inherited".
  final RankingScorePrecision overallPrecision;

  /// "Same as overall" on a parent template, "Same as child overall" on a
  /// child one — the field itself has only the one flag (§3.2).
  final String inheritLabel;

  /// `(inherit, precision)`; [precision] is only read when inherit is false.
  final void Function(bool inherit, RankingScorePrecision? precision)
  onPrecision;

  final ValueChanged<String> onRename;
  final VoidCallback onToggleNotes;
  final ValueChanged<int> onRescale;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          ReorderableDragStartListener(
            index: index,
            child: Icon(
              PhosphorIconsRegular.dotsSixVertical,
              size: 14,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.35),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              field.label,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium,
            ),
          ),
          for (final option in rankingScoreMaxOptions) ...[
            SelectorPill(
              label: '$option',
              dense: true,
              accentColor: accent,
              fillWhenActive: true,
              isActive: field.scoreMax == option,
              onTap: rescaling ? () {} : () => onRescale(option),
            ),
            const SizedBox(width: 4),
          ],
          _FieldPrecisionButton(
            field: field,
            accent: accent,
            overallPrecision: overallPrecision,
            inheritLabel: inheritLabel,
            onPrecision: onPrecision,
          ),
          IconButton(
            onPressed: onToggleNotes,
            tooltip: field.notesEnabled ? 'Hide notes' : 'Show notes',
            iconSize: 14,
            visualDensity: VisualDensity.compact,
            color: field.notesEnabled ? accent : null,
            icon: const Icon(PhosphorIconsRegular.notePencil),
          ),
          IconButton(
            onPressed: () async {
              final label = await showPromptNameDialog(
                context,
                title: 'Rename field',
                initial: field.label,
                label: 'Field name',
              );
              if (label == null || label.trim().isEmpty) return;
              onRename(label.trim());
            },
            tooltip: 'Rename',
            iconSize: 14,
            visualDensity: VisualDensity.compact,
            icon: const Icon(PhosphorIconsRegular.pencilSimple),
          ),
          IconButton(
            onPressed: onRemove,
            tooltip: 'Remove from template',
            iconSize: 14,
            visualDensity: VisualDensity.compact,
            icon: const Icon(PhosphorIconsRegular.minus),
          ),
        ],
      ),
    );
  }
}

/// The step a surface's scores move on, as three pills.
class _PrecisionRow extends StatelessWidget {
  const _PrecisionRow({
    required this.label,
    required this.precision,
    required this.accent,
    required this.onChanged,
    this.help,
  });

  final String label;
  final String? help;
  final RankingScorePrecision precision;
  final Color accent;
  final ValueChanged<RankingScorePrecision> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: theme.textTheme.bodyMedium),
                if (help != null)
                  Text(
                    help!,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          for (final option in RankingScorePrecision.values) ...[
            SelectorPill(
              label: option.label,
              dense: true,
              accentColor: accent,
              fillWhenActive: true,
              isActive: precision == option,
              onTap: () => onChanged(option),
            ),
            const SizedBox(width: 6),
          ],
        ],
      ),
    );
  }
}

/// One template field's step: a checkbox that follows the overall, and the
/// three modes it can hold instead.
///
/// A menu rather than four more pills on the row: a field row already carries
/// its scale, its notes switch, a rename and a remove, and the step is the
/// thing on it that is almost always left alone.
class _FieldPrecisionButton extends StatelessWidget {
  const _FieldPrecisionButton({
    required this.field,
    required this.accent,
    required this.overallPrecision,
    required this.inheritLabel,
    required this.onPrecision,
  });

  final RankingTemplateField field;
  final Color accent;
  final RankingScorePrecision overallPrecision;
  final String inheritLabel;
  final void Function(bool inherit, RankingScorePrecision? precision)
  onPrecision;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final effective = rankingFieldPrecision(
      field,
      overallPrecision: overallPrecision,
    );
    return Tooltip(
      message: 'Step',
      child: InkWell(
        onTap: () => _openMenu(context),
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Text(
            effective.label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: field.inheritPrecision
                  ? theme.colorScheme.onSurfaceVariant
                  : accent,
              fontWeight: field.inheritPrecision ? null : FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }

  /// Opens the steps as a Voyager menu rather than a Material popup, which
  /// draws its own unthemed card.
  ///
  /// Entries are keyed by `inherit` as well as the precision: "same as
  /// overall" is not one of the three modes, it is the absence of a choice
  /// between them — and a bare null would be indistinguishable from the menu
  /// being dismissed.
  Future<void> _openMenu(BuildContext context) async {
    final button = context.findRenderObject() as RenderBox?;
    if (button == null) return;
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    final topLeft = button.localToGlobal(Offset.zero, ancestor: overlay);
    final buttonRect = topLeft & button.size;

    final entries =
        voyagerSelectMenuEntries<
          ({bool inherit, RankingScorePrecision? precision})
        >(
          context: context,
          items: [
            (value: (inherit: true, precision: null), label: inheritLabel),
            for (final option in RankingScorePrecision.values)
              (value: (inherit: false, precision: option), label: option.label),
          ],
          selected: field.inheritPrecision
              ? (inherit: true, precision: null)
              : (inherit: false, precision: field.scorePrecision),
        );
    final picked =
        await showVoyagerMenu<
          ({bool inherit, RankingScorePrecision? precision})
        >(
          context: context,
          position: RelativeRect.fromRect(
            Rect.fromLTWH(
              buttonRect.left,
              buttonRect.bottom,
              buttonRect.width,
              0,
            ),
            Offset.zero & overlay.size,
          ),
          accentColor: accent,
          items: [entries.first, const PopupMenuDivider(), ...entries.skip(1)],
        );
    if (picked != null) onPrecision(picked.inherit, picked.precision);
  }
}

String _precisionSentence(RankingScorePrecision precision) =>
    switch (precision) {
      RankingScorePrecision.integers => 'whole points',
      RankingScorePrecision.half => 'halves',
      RankingScorePrecision.tenths => 'tenths',
    };

/// Moves an overall score onto a new step, warning first when scores already
/// stored would have to be re-rounded to fit (§8.1).
///
/// The count covers the overall and every field inheriting from it, which is
/// why it is one warning rather than one per surface.
Future<void> _changeOverallPrecision(
  BuildContext context,
  WidgetRef ref,
  RankingCategory category, {
  required bool isParent,
  required RankingScorePrecision precision,
}) async {
  final current = isParent
      ? category.parentScorePrecision
      : category.childScorePrecision;
  if (current == precision) return;
  final next = isParent
      ? category.copyWith(parentScorePrecision: precision)
      : category.copyWith(childScorePrecision: precision);
  if (!await _confirmReround(context, ref, next, previous: category)) return;
  await RankingsActions(
    ref,
  ).setOverallPrecision(category, isParent: isParent, precision: precision);
}

/// The same warning for one field opting in or out of the overall's step.
Future<void> _changeFieldPrecision(
  BuildContext context,
  WidgetRef ref,
  RankingCategory category,
  RankingTemplateField field, {
  required bool isParentTemplate,
  required bool inherit,
  required RankingScorePrecision? precision,
}) async {
  final updated = field.copyWith(
    inheritPrecision: inherit,
    scorePrecision: precision,
    clearScorePrecision: inherit,
  );
  if (updated.inheritPrecision == field.inheritPrecision &&
      updated.scorePrecision == field.scorePrecision) {
    return;
  }
  final template = [
    for (final existing
        in isParentTemplate ? category.parentTemplate : category.childTemplate)
      if (existing.id == field.id) updated else existing,
  ];
  final next = isParentTemplate
      ? category.copyWith(parentTemplate: template)
      : category.copyWith(childTemplate: template);
  if (!await _confirmReround(context, ref, next, previous: category)) return;
  await RankingsActions(ref).setFieldPrecision(
    category,
    field,
    isParentTemplate: isParentTemplate,
    inherit: inherit,
    precision: precision,
  );
}

/// True when the change may go ahead: either nothing stored has to move, or
/// the user said so.
Future<bool> _confirmReround(
  BuildContext context,
  WidgetRef ref,
  RankingCategory next, {
  required RankingCategory previous,
}) async {
  final affected = await RankingsActions(
    ref,
  ).countScoresOffStep(next, previous: previous);
  if (affected == 0) return true;
  if (!context.mounted) return false;
  return showConfirmDialog(
    context,
    title: 'Re-round $affected ${affected == 1 ? 'score' : 'scores'}?',
    message:
        'Scores that do not sit on the new step will be rounded to the '
        'nearest one it allows. This cannot be undone exactly.',
    confirmLabel: 'Change step',
  );
}
