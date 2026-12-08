import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/layout/window_size_class.dart';
import 'package:voyager/core/theme/palette_color.dart';
import 'package:voyager/core/widgets/context_menu.dart';
import 'package:voyager/core/widgets/edit_side_panel_host.dart';
import 'package:voyager/core/widgets/glass_button.dart';
import 'package:voyager/core/widgets/prompt_name_dialog.dart';
import 'package:voyager/core/widgets/selector_pill.dart';
import 'package:voyager/core/widgets/voyager_scroll_view.dart';
import 'package:voyager/domain/models/ranking_models.dart';
import 'package:voyager/domain/models/settings_models.dart';
import 'package:voyager/domain/rankings/ranking_queries.dart';
import 'package:voyager/features/rankings/rankings_actions.dart';
import 'package:voyager/features/rankings/rankings_category_dialog.dart';
import 'package:voyager/features/rankings/rankings_edit_panel.dart';
import 'package:voyager/features/rankings/rankings_gallery.dart';
import 'package:voyager/features/rankings/rankings_header.dart';
import 'package:voyager/features/rankings/rankings_icons.dart';
import 'package:voyager/features/rankings/rankings_manage_sheet.dart';
import 'package:voyager/features/rankings/rankings_map_view.dart';
import 'package:voyager/features/rankings/rankings_location_preview.dart';
import 'package:voyager/features/rankings/rankings_providers.dart';
import 'package:voyager/features/rankings/rankings_row.dart';
import 'package:voyager/features/sync/sync_conflict_banner.dart';
import 'package:voyager/core/widgets/scroll_offset_isolate.dart';

/// Room the map leaves at its bottom-right for the floating Add button: its
/// width and the 16 it is inset by, and a little over.
const _addButtonClearance = 120.0;

/// A window this short (a phone in landscape) gets the low stats band, which
/// left the map a strip (BUG-698).
bool _isShortWindow(BuildContext context) =>
    MediaQuery.sizeOf(context).height < 480;

/// Whether [category] is showing its map rather than its list.
bool _showsMap(RankingCategory category, AppSettings? settings) =>
    category.locationEnabled &&
    (settings?.rankingsMapViewCategories.contains(category.id) ?? false);

/// Personal ranking lists: categories of entries, split into what has a score
/// and what does not.
///
/// The split is the page's whole shape. An entry with an overall score is
/// ranked and sorts against every other ranked entry; one without is still
/// being queued or worked through, and sorts by the rules that suit that. No
/// row is ever in both, and nothing stores which section a row is in.
class RankingsPage extends ConsumerStatefulWidget {
  const RankingsPage({super.key});

  @override
  ConsumerState<RankingsPage> createState() => _RankingsPageState();
}

class _RankingsPageState extends ConsumerState<RankingsPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _panelController;
  late final Animation<double> _panelAnimation;
  final _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _panelController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    );
    _panelAnimation = CurvedAnimation(
      parent: _panelController,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
  }

  @override
  void dispose() {
    _panelController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _openPanel(String id) {
    ref.read(rankingSelectedParentProvider.notifier).state = id;
    _panelController.forward();
  }

  void _closePanel() {
    _panelController.reverse().then((_) {
      if (!mounted) return;
      ref.read(rankingSelectedParentProvider.notifier).state = null;
    });
  }

  Future<void> _persistLastViewedCategory(String categoryId) async {
    final settingsRepo = ref.read(settingsRepositoryProvider);
    final settingsNotifier = ref.read(settingsProvider.notifier);
    final settings = await settingsRepo.getSettings();
    if (settings.lastViewedRankingCategoryId == categoryId) return;
    await settingsNotifier.saveSettings(
      settings.copyWith(lastViewedRankingCategoryId: categoryId),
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

  /// Switching categories takes the editor with it: the entry it was open on
  /// is not in the new list, so the panel would collapse to nothing while the
  /// list beside it stayed narrowed around a panel that is no longer there.
  /// Snapped rather than animated — the whole list is being replaced under it.
  void _dropPanelOnCategoryChange() {
    if (ref.read(rankingSelectedParentProvider) == null &&
        _panelController.value == 0) {
      return;
    }
    ref.read(rankingSelectedParentProvider.notifier).state = null;
    _panelController.value = 0;
  }

  /// Everything that narrows or arranges one category's list belongs to that
  /// category, and goes when it does.
  ///
  /// Carried across, a tag filter emptied the next category with no box left
  /// to untick, a score range out of 10 handed a 5-point slider values past
  /// its max, and a field sort hid every unit's drag handle.
  void _resetOnCategoryChange() {
    ref.read(rankingFiltersProvider.notifier).state = RankingFilters.none;
    ref.read(rankingSearchQueryProvider.notifier).state = '';
    _searchController.clear();
    ref.read(rankingChildSortProvider.notifier).state = (
      sort: RankingChildSort.saved,
      fieldId: null,
    );
    _dropPanelOnCategoryChange();
  }

  @override
  Widget build(BuildContext context) {
    // The resolved category rather than the selection: archiving or deleting
    // the first category changes what is shown while the selection stays null.
    // Deferred, because a provider written during build throws.
    ref.listen<String?>(rankingActiveCategoryProvider.select((c) => c?.id), (
      previous,
      next,
    ) {
      if (previous == next) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _resetOnCategoryChange();
      });
    });
    ref.listen<String?>(rankingSelectedCategoryProvider, (_, next) {
      if (next != null) unawaited(_persistLastViewedCategory(next));
    });
    final categoriesAsync = ref.watch(rankingCategoriesProvider.settled);
    final categories = categoriesAsync.valueOrNull ?? const <RankingCategory>[];
    final active = [
      for (final category in categories)
        if (!category.isArchived) category,
    ];

    // Null selection means "the last one this device was on, else the first",
    // so a cold open lands somewhere without writing a choice the user did not
    // make.
    final selectedId =
        ref.watch(rankingSelectedCategoryProvider) ??
        ref.watch(settingsProvider).valueOrNull?.lastViewedRankingCategoryId;
    final locationCategories = rankingLocationCategories(categories);
    final allCategories =
        selectedId == rankingAllCategoriesId && locationCategories.isNotEmpty;
    final category = allCategories
        ? null
        : categories.where((c) => c.id == selectedId).firstOrNull ??
              active.firstOrNull;

    // The map is inset as a rounded card; the Add button floats inside its
    // corner rather than straddling it.
    final mapView =
        category != null &&
        _showsMap(category, ref.watch(settingsProvider).valueOrNull);
    // On a phone the open panel is the whole view, and the button sat over
    // its fields (BUG-692).
    final panelCoversPage =
        context.isCompactWidth &&
        ref.watch(rankingSelectedParentProvider) != null;

    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton:
          category == null || category.isArchived || panelCoversPage
          ? null
          : Padding(
              padding: mapView
                  ? const EdgeInsets.only(right: 16, bottom: 12)
                  : EdgeInsets.zero,
              child: GlassButton(
                tooltip: 'Add an entry',
                label: 'Add',
                icon: const Icon(PhosphorIconsRegular.plus),
                onPressed: () => _createParent(category),
              ),
            ),
      body: SafeArea(
        child: categoriesAsync.when(
          skipLoadingOnReload: true,
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) => Center(child: Text('$error')),
          data: (_) => Column(
            children: [
              const SyncConflictBanner(),
              if (allCategories)
                Expanded(
                  child: _AllCategoriesBody(
                    categories: active,
                    locationCategories: locationCategories,
                    searchController: _searchController,
                    panelAnimation: _panelAnimation,
                    storedPanelWidth: ref
                        .watch(settingsProvider)
                        .valueOrNull
                        ?.editSidePanelWidth,
                    onPanelWidthCommitted: (width) =>
                        unawaited(_persistEditSidePanelWidth(width)),
                    onOpenPanel: _openPanel,
                    onClosePanel: _closePanel,
                  ),
                )
              else if (category == null)
                Expanded(
                  child: _EmptyState(
                    icon: PhosphorIconsRegular.star,
                    title: 'No categories yet',
                    message:
                        'A category is one kind of thing you rank — shows, '
                        'restaurants, anything with a list.',
                    actionLabel: 'Create a category',
                    onAction: _createCategory,
                  ),
                )
              else
                Expanded(
                  child: _CategoryBody(
                    category: category,
                    categories: active,
                    offerAllCategories: locationCategories.isNotEmpty,
                    searchController: _searchController,
                    panelAnimation: _panelAnimation,
                    storedPanelWidth: ref
                        .watch(settingsProvider)
                        .valueOrNull
                        ?.editSidePanelWidth,
                    onPanelWidthCommitted: (width) =>
                        unawaited(_persistEditSidePanelWidth(width)),
                    onOpenPanel: _openPanel,
                    onClosePanel: _closePanel,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _createCategory() async {
    final categories =
        ref.read(rankingCategoriesProvider).valueOrNull ??
        const <RankingCategory>[];
    final result = await showRankingCategoryDialog(context);
    if (result == null) return;
    final created = await RankingsActions(ref).createCategory(
      name: result.name,
      colorValue: result.color,
      iconKey: result.iconKey,
      sortOrder: rankingNextCategorySortOrder(categories),
    );
    if (!mounted) return;
    ref.read(rankingSelectedCategoryProvider.notifier).state = created.id;
  }

  Future<void> _createParent(RankingCategory category) async {
    final title = await showPromptNameDialog(
      context,
      title: 'New entry',
      label: 'Title',
    );
    if (title == null || title.trim().isEmpty) return;
    final parents = await ref.read(rankingParentsProvider(category.id).future);
    final created = await RankingsActions(ref).createParent(
      categoryId: category.id,
      title: title,
      queueSortOrder: rankingNextQueueSortOrder(parents),
    );
    if (!mounted) return;
    _openPanel(created.id);
  }
}

/// One category's chrome, its two sections, and the editor panel beside them.
class _CategoryBody extends ConsumerWidget {
  const _CategoryBody({
    required this.category,
    required this.categories,
    required this.offerAllCategories,
    required this.searchController,
    required this.panelAnimation,
    required this.storedPanelWidth,
    required this.onPanelWidthCommitted,
    required this.onOpenPanel,
    required this.onClosePanel,
  });

  final RankingCategory category;
  final List<RankingCategory> categories;
  final bool offerAllCategories;
  final TextEditingController searchController;
  final Animation<double> panelAnimation;
  final double? storedPanelWidth;
  final ValueChanged<double?> onPanelWidthCommitted;
  final ValueChanged<String> onOpenPanel;
  final VoidCallback onClosePanel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The open entry left the list — deleted from its row menu, or by a sync
    // pull — and took the panel's only close button with it, leaving the list
    // narrowed beside a blank column. Only a settled read counts: a new entry's
    // panel opens before the reload that carries the entry has landed.
    ref.listen(rankingParentsProvider(category.id), (_, next) {
      final selectedId = ref.read(rankingSelectedParentProvider);
      if (selectedId == null || next.isLoading || !next.hasValue) return;
      if (next.requireValue.any((parent) => parent.id == selectedId)) return;
      WidgetsBinding.instance.addPostFrameCallback((_) => onClosePanel());
    });
    // The lists alone, not the load state around them: a refresh first
    // announces itself carrying the old list, and watching the whole value
    // rebuilt every row for that, then again a frame later for the new one.
    final loadedParents = ref.watch(
      rankingParentsProvider(
        category.id,
      ).select((parents) => parents.valueOrNull),
    );
    final parents = loadedParents ?? const <RankingParent>[];
    final childrenByParent =
        ref.watch(
          rankingChildrenByParentProvider(
            category.id,
          ).select((children) => children.valueOrNull),
        ) ??
        const <String, List<RankingChild>>{};
    final withImages =
        ref.watch(rankingDocumentIdsWithImagesProvider.settled).valueOrNull ??
        const <String>{};
    final query = ref.watch(rankingSearchQueryProvider);
    final filters = ref.watch(rankingFiltersProvider);
    final selectedParentId = ref.watch(rankingSelectedParentProvider);
    final settings = ref.watch(settingsProvider.settled).valueOrNull;

    // The pool the band's numbers are measured against: the search box and the
    // filter popover, but *not* the chips (§5.2). A chip that counted itself
    // would read zero the moment it was switched on.
    final pool = filterRankingParents(
      parents,
      childrenByParent: childrenByParent,
      query: query,
      filters: filters.withoutStatuses(),
      documentIdsWithImages: withImages,
      searchLocations: category.locationEnabled,
    );
    final stats = rankingCategoryStats(pool);

    final unranked = filterUnrankedByStatus(
      sortUnrankedParents(pool),
      filters.statuses,
    );
    final ranked = sortRankedParents(
      pool,
      sortMode: category.sortMode,
      sortFieldId: category.sortFieldId,
      ascending: category.sortAscending,
    );
    // A constrained score range says nothing about an entry that has no score
    // at all, so the queue steps out of the answer entirely rather than
    // sitting under a heading that half applies to it (§5.1).
    final showQueue = !filters.hasScoreRange && unranked.isNotEmpty;

    final collapsedIds =
        settings?.rankingsCollapsedQueueCategories ?? const <String>[];
    final queueCollapsed = collapsedIds.contains(category.id);
    final mapView = _showsMap(category, settings);

    return Column(
      children: [
        RankingsStatsBand(
          category: category,
          categories: categories,
          offerAllCategories: offerAllCategories,
          stats: stats,
          activeStatuses: filters.statuses,
          onStatusTapped: (status) {
            final next = {...filters.statuses};
            if (!next.remove(status)) next.add(status);
            ref.read(rankingFiltersProvider.notifier).state = filters.copyWith(
              statuses: next,
            );
          },
          onSelectCategory: (id) =>
              ref.read(rankingSelectedCategoryProvider.notifier).state = id,
          onManage: () => showRankingsManageSheet(
            context,
            ref,
            initialCategoryId: category.id,
          ),
          slim: _isShortWindow(context),
        ),
        RankingsToolbar(
          category: category,
          searchController: searchController,
          onQueryChanged: (value) =>
              ref.read(rankingSearchQueryProvider.notifier).state = value,
          filters: filters,
          onFiltersChanged: (value) =>
              ref.read(rankingFiltersProvider.notifier).state = value,
          onSortChanged: (mode, fieldId, ascending) =>
              RankingsActions(ref).saveCategory(
                category.copyWith(
                  sortMode: mode,
                  sortFieldId: fieldId,
                  clearSortFieldId: fieldId == null,
                  sortAscending: ascending,
                ),
              ),
          tags: rankingTags(parents),
          isMapView: mapView,
          onViewChanged: category.locationEnabled
              ? (map) => _setMapView(ref, settings, map)
              : null,
        ),
        if (category.isArchived) const _ArchivedBanner(),
        Expanded(
          child: EditSidePanelHost(
            animation: panelAnimation,
            listMinWidth: EditSidePanelMetrics.rankingsListMinWidth,
            storedWidth: storedPanelWidth,
            onWidthCommitted: onPanelWidthCommitted,
            list: mapView
                ? RankingsMapView(
                    // Per category, so each mounts a map of its own. It opens
                    // where the last was left, not fitted to its pins: the
                    // viewport is the device's, shared across categories.
                    key: ValueKey('rankings-map-${category.id}'),
                    entries: [
                      for (final parent in rankingMapEntries(pool, filters))
                        (parent: parent, category: category),
                    ],
                    scope: [
                      for (final parent in parents)
                        (parent: parent, category: category),
                    ],
                    createIn: category.isArchived ? const [] : [category],
                    selectedParentId: selectedParentId,
                    onOpen: onOpenPanel,
                    onShowList: () => _setMapView(ref, settings, false),
                    loading: loadedParents == null,
                    cornerButtonClearance: category.isArchived
                        ? 0
                        : _addButtonClearance,
                  )
                : parents.isEmpty
                ? _EmptyState(
                    icon: PhosphorIconsRegular.listPlus,
                    title: 'Nothing in ${category.name} yet',
                    message:
                        'Add something you mean to get to. It waits in '
                        'the queue until you give it a score.',
                  )
                : ranked.isEmpty && !showQueue
                ? const _EmptyState(
                    icon: PhosphorIconsRegular.magnifyingGlass,
                    title: 'Nothing matches',
                    message: 'Try a different search, or clear the filters.',
                  )
                : _Sections(
                    category: category,
                    unranked: unranked,
                    ranked: ranked,
                    showQueue: showQueue,
                    queueCollapsed: queueCollapsed,
                    onToggleQueue: () =>
                        _toggleQueue(ref, settings, collapsedIds),
                    childrenByParent: childrenByParent,
                    selectedId: selectedParentId,
                    onOpen: onOpenPanel,
                  ),
            panel: _panel(
              selectedParentId,
              parents,
              childrenByParent,
              mapShowing: mapView,
              // The map opens where the preview was, the panel still open.
              onShowOnMap: (location) {
                ref.read(rankingMapViewportProvider.notifier).state = (
                  latitude: location.latitude,
                  longitude: location.longitude,
                  zoom: RankingLocationPreview.zoom,
                );
                _setMapView(ref, settings, true);
              },
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _setMapView(
    WidgetRef ref,
    AppSettings? settings,
    bool map,
  ) async {
    if (settings == null) return;
    final current = settings.rankingsMapViewCategories;
    if (map == current.contains(category.id)) return;
    await ref
        .read(settingsProvider.notifier)
        .saveSettings(
          settings.copyWith(
            rankingsMapViewCategories: _toggled(current, category.id),
          ),
        );
  }

  Widget? _panel(
    String? selectedParentId,
    List<RankingParent> parents,
    Map<String, List<RankingChild>> childrenByParent, {
    required bool mapShowing,
    required ValueChanged<RankingLocation> onShowOnMap,
  }) {
    final selected = parents
        .where((parent) => parent.id == selectedParentId)
        .firstOrNull;
    if (selected == null) return null;
    return RankingsEditPanel(
      key: ValueKey(selected.id),
      parent: selected,
      category: category,
      children: childrenByParent[selected.id] ?? const <RankingChild>[],
      tagSuggestions: rankingTagSuggestions(parents),
      readOnly: category.isArchived,
      mapShowing: mapShowing,
      onShowOnMap: onShowOnMap,
      onClose: onClosePanel,
    );
  }

  Future<void> _toggleQueue(
    WidgetRef ref,
    AppSettings? settings,
    List<String> collapsedIds,
  ) async {
    if (settings == null) return;
    await ref
        .read(settingsProvider.notifier)
        .saveSettings(
          settings.copyWith(
            rankingsCollapsedQueueCategories: _toggled(
              collapsedIds,
              category.id,
            ),
          ),
        );
  }
}

/// [ids] with [id] taken out if it was there and added if it was not.
List<String> _toggled(List<String> ids, String id) {
  final next = [...ids];
  if (!next.remove(id)) next.add(id);
  return next;
}

/// Every location-enabled category on one map, each switched on or off by its
/// chip. Map-only: there is no cross-category list, no shared score scale to
/// filter or average by, and no sort.
class _AllCategoriesBody extends ConsumerWidget {
  const _AllCategoriesBody({
    required this.categories,
    required this.locationCategories,
    required this.searchController,
    required this.panelAnimation,
    required this.storedPanelWidth,
    required this.onPanelWidthCommitted,
    required this.onOpenPanel,
    required this.onClosePanel,
  });

  /// The switcher's categories — every active one, mapped or not.
  final List<RankingCategory> categories;
  final List<RankingCategory> locationCategories;
  final TextEditingController searchController;
  final Animation<double> panelAnimation;
  final double? storedPanelWidth;
  final ValueChanged<double?> onPanelWidthCommitted;
  final ValueChanged<String> onOpenPanel;
  final VoidCallback onClosePanel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider.settled).valueOrNull;
    final hidden = settings?.rankingsMapHiddenCategories ?? const <String>[];
    final visible = [
      for (final category in locationCategories)
        if (!hidden.contains(category.id)) category,
    ];
    final query = ref.watch(rankingSearchQueryProvider);
    final filters = ref.watch(rankingFiltersProvider);
    final selectedParentId = ref.watch(rankingSelectedParentProvider);
    final withImages =
        ref.watch(rankingDocumentIdsWithImagesProvider.settled).valueOrNull ??
        const <String>{};

    // The open entry left the map — deleted, or its category switched off.
    // Only once every visible category has settled, for the reason the
    // single-category body gives.
    for (final category in visible) {
      ref.listen(rankingParentsProvider(category.id), (_, _) {
        final selectedId = ref.read(rankingSelectedParentProvider);
        if (selectedId == null) return;
        for (final other in visible) {
          final parents = ref.read(rankingParentsProvider(other.id));
          if (parents.isLoading || !parents.hasValue) return;
          if (parents.requireValue.any((p) => p.id == selectedId)) return;
        }
        WidgetsBinding.instance.addPostFrameCallback((_) => onClosePanel());
      });
    }
    // Or its category left the map — archived, or its Locations turned off —
    // which no parents provider announces.
    ref.listen(rankingCategoriesProvider, (_, next) {
      final selectedId = ref.read(rankingSelectedParentProvider);
      final categories = next.valueOrNull;
      if (selectedId == null || categories == null) return;
      final staying = {
        for (final category in rankingLocationCategories(categories))
          category.id,
      };
      for (final category in visible) {
        if (staying.contains(category.id)) continue;
        final parents = ref
            .read(rankingParentsProvider(category.id))
            .valueOrNull;
        if (parents != null && parents.any((p) => p.id == selectedId)) {
          WidgetsBinding.instance.addPostFrameCallback((_) => onClosePanel());
        }
      }
    });

    final scope = <RankingMapEntry>[];
    final entries = <RankingMapEntry>[];
    final pool = <RankingParent>[];
    final childrenByParent = <String, List<RankingChild>>{};
    var loading = false;
    for (final category in visible) {
      final loadedParents = ref.watch(
        rankingParentsProvider(category.id).select((p) => p.valueOrNull),
      );
      if (loadedParents == null) loading = true;
      final parents = loadedParents ?? const <RankingParent>[];
      final children =
          ref.watch(
            rankingChildrenByParentProvider(
              category.id,
            ).select((c) => c.valueOrNull),
          ) ??
          const <String, List<RankingChild>>{};
      childrenByParent.addAll(children);
      final categoryPool = filterRankingParents(
        parents,
        childrenByParent: children,
        query: query,
        filters: filters.withoutStatuses(),
        documentIdsWithImages: withImages,
      );
      pool.addAll(categoryPool);
      for (final parent in parents) {
        scope.add((parent: parent, category: category));
      }
      for (final parent in rankingMapEntries(categoryPool, filters)) {
        entries.add((parent: parent, category: category));
      }
    }
    final selected = scope
        .where((entry) => entry.parent.id == selectedParentId)
        .firstOrNull;

    Future<void> toggle(RankingCategory category) async {
      if (settings == null) return;
      final hiding = !hidden.contains(category.id);
      if (hiding && selected?.category.id == category.id) onClosePanel();
      await ref
          .read(settingsProvider.notifier)
          .saveSettings(
            settings.copyWith(
              rankingsMapHiddenCategories: _toggled(hidden, category.id),
            ),
          );
    }

    return Column(
      children: [
        RankingsStatsBand(
          category: null,
          categories: categories,
          offerAllCategories: true,
          stats: rankingCategoryStats(pool),
          activeStatuses: filters.statuses,
          onStatusTapped: (status) {
            final next = {...filters.statuses};
            if (!next.remove(status)) next.add(status);
            ref.read(rankingFiltersProvider.notifier).state = filters.copyWith(
              statuses: next,
            );
          },
          onSelectCategory: (id) =>
              ref.read(rankingSelectedCategoryProvider.notifier).state = id,
          onManage: () => showRankingsManageSheet(context, ref),
          slim: _isShortWindow(context),
        ),
        RankingsToolbar(
          category: null,
          searchController: searchController,
          onQueryChanged: (value) =>
              ref.read(rankingSearchQueryProvider.notifier).state = value,
          filters: filters,
          onFiltersChanged: (value) =>
              ref.read(rankingFiltersProvider.notifier).state = value,
          onSortChanged: (_, _, _) {},
          // The union of the visible categories' tags; one shared by two of
          // them matches in both.
          tags: rankingTags(scope.map((entry) => entry.parent)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final category in locationCategories)
                  SelectorPill(
                    label: category.name,
                    icon: rankingCategoryIcon(category.iconKey),
                    dense: true,
                    accentColor: paletteColor(category.colorValue, context),
                    isActive: !hidden.contains(category.id),
                    fillWhenActive: true,
                    onTap: () => toggle(category),
                  ),
              ],
            ),
          ),
        ),
        Expanded(
          child: EditSidePanelHost(
            animation: panelAnimation,
            listMinWidth: EditSidePanelMetrics.rankingsListMinWidth,
            storedWidth: storedPanelWidth,
            onWidthCommitted: onPanelWidthCommitted,
            list: RankingsMapView(
              key: const ValueKey('rankings-map-all'),
              entries: entries,
              scope: scope,
              createIn: visible,
              selectedParentId: selectedParentId,
              onOpen: onOpenPanel,
              loading: loading,
            ),
            panel: selected == null
                ? null
                : RankingsEditPanel(
                    key: ValueKey(selected.parent.id),
                    parent: selected.parent,
                    category: selected.category,
                    children:
                        childrenByParent[selected.parent.id] ??
                        const <RankingChild>[],
                    tagSuggestions: rankingTagSuggestions([
                      for (final entry in scope)
                        if (entry.category.id == selected.category.id)
                          entry.parent,
                    ]),
                    mapShowing: true,
                    onClose: onClosePanel,
                  ),
          ),
        ),
      ],
    );
  }
}

class _Sections extends StatefulWidget {
  const _Sections({
    required this.category,
    required this.unranked,
    required this.ranked,
    required this.showQueue,
    required this.queueCollapsed,
    required this.onToggleQueue,
    required this.childrenByParent,
    required this.selectedId,
    required this.onOpen,
  });

  final RankingCategory category;
  final List<RankingParent> unranked;
  final List<RankingParent> ranked;
  final bool showQueue;
  final bool queueCollapsed;
  final VoidCallback onToggleQueue;
  final Map<String, List<RankingChild>> childrenByParent;
  final String? selectedId;
  final ValueChanged<String> onOpen;

  @override
  State<_Sections> createState() => _SectionsState();
}

class _SectionsState extends State<_Sections> {
  /// The row last built for each entry, handed back as the same object while
  /// nothing it was built from has changed.
  ///
  /// Flutter skips an element whose new widget is the very one it already
  /// has, and nothing short of that stops a rebuild. An edit re-reads the
  /// whole list, so every entry arrives as a new object; without this, adding
  /// one tag rebuilt every row on the page.
  final _rows = <String, _Row>{};

  _Row _row(RankingParent parent, {int? rank, bool showRankSlot = false}) {
    final children =
        widget.childrenByParent[parent.id] ?? const <RankingChild>[];
    final isSelected = parent.id == widget.selectedId;
    final cached = _rows[parent.id];
    if (cached != null &&
        identical(cached.category, widget.category) &&
        identical(cached.children, children) &&
        cached.isSelected == isSelected &&
        cached.rank == rank &&
        cached.showRankSlot == showRankSlot &&
        cached.onOpen == widget.onOpen &&
        rankingParentsMatch(cached.parent, parent)) {
      return cached;
    }
    return _rows[parent.id] = _Row(
      key: ValueKey(parent.id),
      parent: parent,
      category: widget.category,
      children: children,
      isSelected: isSelected,
      onOpen: widget.onOpen,
      rank: rank,
      showRankSlot: showRankSlot,
    );
  }

  @override
  Widget build(BuildContext context) {
    final category = widget.category;
    final unranked = widget.unranked;
    final ranked = widget.ranked;
    final showQueue = widget.showQueue;
    final queueCollapsed = widget.queueCollapsed;
    final live = {
      for (final parent in unranked) parent.id,
      for (final parent in ranked) parent.id,
    };
    _rows.removeWhere((id, _) => !live.contains(id));

    // Ranks are a fact about the score order, so they only mean anything while
    // the list is *in* score order (§6.3).
    final showRanks = category.sortMode == RankingSortMode.overallScore;
    final ranks = showRanks
        ? rankingDisplayRanks(ranked)
        : List<int?>.filled(ranked.length, null);

    // One saved offset per category, rather than one shared by all of them.
    // The key changing across a category switch is what does the work: it
    // remounts the scroll view, so the new position restores from this
    // category's own slot instead of inheriting the pixels the previous
    // category happened to be sitting at (which a shorter list then clamps to
    // its bottom, losing both places). Any scrollable nested under here is now
    // a descendant of a [PageStorageKey] and needs a [ScrollOffsetIsolate] —
    // see `_UnrankedList`.
    return VoyagerScrollView(
      key: PageStorageKey<String>('rankings-sections-${category.id}'),
      padding: const EdgeInsets.only(bottom: 96),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showQueue) ...[
            _SectionHeader(
              label: 'Queue',
              count: unranked.length,
              collapsed: queueCollapsed,
              onToggleCollapsed: widget.onToggleQueue,
            ),
            if (!queueCollapsed)
              _UnrankedList(
                category: category,
                parents: unranked,
                rowFor: _row,
              ),
          ],
          if (ranked.isNotEmpty) ...[
            _SectionHeader(label: 'Ranked', count: ranked.length),
            for (var i = 0; i < ranked.length; i++)
              _row(ranked[i], rank: ranks[i], showRankSlot: showRanks),
          ] else if (showQueue && !queueCollapsed)
            Padding(
              padding: const EdgeInsets.fromLTRB(26, 26, 26, 8),
              child: Text(
                'Nothing ranked yet. Give an entry an overall score and it '
                'moves down here.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The unranked section, drag-reorderable across its queued rows only.
///
/// In-progress and starred rows are ordered by rules of their own, so they get
/// no handle: dragging one would move it to a position the list is not
/// keeping, and it would spring back on the next rebuild.
class _UnrankedList extends ConsumerWidget {
  const _UnrankedList({
    required this.category,
    required this.parents,
    required this.rowFor,
  });

  final RankingCategory category;
  final List<RankingParent> parents;

  /// [_SectionsState._row], so a queued row is reused the same way a ranked
  /// one is.
  final Widget Function(RankingParent parent) rowFor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Nested in the page scroll view, so it must not share its saved
    // offset — see [ScrollOffsetIsolate].
    return ScrollOffsetIsolate(
      child: ReorderableListView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        buildDefaultDragHandles: false,
        itemCount: parents.length,
        onReorderItem: (oldIndex, newIndex) {
          final queuedIds = rankingQueueOrderAfterDrag(
            parents,
            oldIndex,
            newIndex,
          );
          if (queuedIds == null) return;
          RankingsActions(ref).reorderQueue(queuedIds);
        },
        itemBuilder: (context, index) {
          final parent = parents[index];
          final row = rowFor(parent);
          return rankingIsQueueDraggable(parent) && !category.isArchived
              ? ReorderableDelayedDragStartListener(
                  key: ValueKey(parent.id),
                  index: index,
                  child: row,
                )
              : KeyedSubtree(key: ValueKey(parent.id), child: row);
        },
      ),
    );
  }
}

class _Row extends ConsumerWidget {
  const _Row({
    super.key,
    required this.parent,
    required this.category,
    required this.children,
    required this.isSelected,
    required this.onOpen,
    this.rank,
    this.showRankSlot = false,
  });

  final RankingParent parent;
  final RankingCategory category;

  /// This entry's own list, not the category's map: [_SectionsState._row]
  /// compares it by identity, and the map is replaced whenever any entry's
  /// children are re-read.
  final List<RankingChild> children;
  final bool isSelected;
  final ValueChanged<String> onOpen;
  final int? rank;
  final bool showRankSlot;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Selected down to this entry, and to a draft that says something the
    // stored entry does not, so the panel's edits rebuild this row and no
    // other — and a save the row has already caught up with rebuilds nothing.
    final draft = ref.watch(
      rankingPanelDraftProvider.select(
        (d) =>
            d != null &&
                d.id == parent.id &&
                (d.title != parent.title || d.score != parent.overallScore)
            ? d
            : null,
      ),
    );
    return RankingsRow(
      parent: draft == null
          ? parent
          : parent.copyWith(
              title: draft.title,
              overallScore: draft.score,
              clearOverallScore: draft.score == null,
              bumpVersion: false,
              touch: false,
            ),
      category: category,
      children: children,
      isSelected: isSelected,
      readOnly: category.isArchived,
      rank: rank,
      showRankSlot: showRankSlot,
      onTap: () => onOpen(parent.id),
      onToggleStar: () => RankingsActions(ref).toggleStar(parent.id),
      onScoreChanged: (score) =>
          RankingsActions(ref).setOverallScore(parent.id, score),
      onIncrementCount: () => RankingsActions(
        ref,
      ).adjustCount(parent.id, parentId: parent.id, delta: 1),
      // Set, never toggled (§6.4): re-clicking the active tag leaves the
      // filter alone rather than dropping it out from under the pointer.
      onTagTapped: (tag) {
        final filters = ref.read(rankingFiltersProvider);
        if (filters.tag == tag) return;
        ref.read(rankingFiltersProvider.notifier).state = filters.copyWith(
          tag: tag,
        );
      },
      menuItems: () => _menuItems(context, ref, children),
    );
  }

  /// The row's context menu (§7.3). Everything that only makes sense on one
  /// side of the split is absent on the other, and an archived category keeps
  /// nothing but the way into the pictures.
  List<ContextMenuItem> _menuItems(
    BuildContext context,
    WidgetRef ref,
    List<RankingChild> children,
  ) {
    final actions = RankingsActions(ref);
    final readOnly = category.isArchived;
    final hasImages =
        category.imagesOnParent ||
        (category.imagesOnChild && children.isNotEmpty);
    // Unknown until the set first loads; left clickable then, where the
    // gallery's own "no images" notice still covers an empty entry.
    final withImages = ref
        .read(rankingDocumentIdsWithImagesProvider.settled)
        .valueOrNull;
    final galleryEmpty =
        withImages != null &&
        !withImages.contains(parent.id) &&
        !children.any((child) => withImages.contains(child.id));

    return [
      if (!readOnly)
        ContextMenuItem(
          label: parent.starred ? 'Unpin' : 'Pin to top',
          icon: parent.starred
              ? PhosphorIconsFill.star
              : PhosphorIconsRegular.star,
          onTap: () => actions.toggleStar(parent.id),
        ),
      if (!readOnly && !parent.isRanked)
        ContextMenuItem(
          label: 'Status',
          icon: PhosphorIconsRegular.circleDashed,
          children: [
            for (final status in RankingStatus.values)
              ContextMenuItem(
                label: status == RankingStatus.inProgress
                    ? 'In progress'
                    : 'Queued',
                trailing: parent.status == status
                    ? const Icon(PhosphorIconsRegular.check, size: 13)
                    : null,
                onTap: () => actions.setStatus(parent.id, status),
              ),
          ],
        ),
      if (!readOnly && parent.isRanked)
        ContextMenuItem(
          label: 'Clear score',
          icon: PhosphorIconsRegular.eraser,
          onTap: () => actions.setOverallScore(parent.id, null),
        ),
      if (hasImages)
        ContextMenuItem(
          label: 'Open gallery',
          icon: PhosphorIconsRegular.images,
          enabled: !galleryEmpty,
          onTap: () => showRankingsEntryGallery(
            context,
            ref,
            parent: parent,
            children: children,
          ),
        ),
      if (!readOnly)
        ContextMenuItem(
          label: 'Delete',
          icon: PhosphorIconsRegular.trash,
          isDestructive: true,
          onTap: () => confirmDeleteRankingParent(
            context,
            ref,
            parent,
            childCount: children.length,
            childUnitLabel: category.childUnitLabel,
          ),
        ),
    ];
  }
}

/// A section heading (§6.4): sentence case, muted, and — for the queue — the
/// chevron that folds it away.
class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.label,
    required this.count,
    this.collapsed,
    this.onToggleCollapsed,
  });

  final String label;
  final int count;

  /// Null on a section that does not collapse, which is what leaves the
  /// chevron off it entirely.
  final bool? collapsed;
  final VoidCallback? onToggleCollapsed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;

    final heading = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: theme.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w600,
            color: muted,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          '($count)',
          style: theme.textTheme.labelSmall?.copyWith(
            color: muted.withValues(alpha: 0.7),
          ),
        ),
        // After the count, not before the label: a chevron in front of the
        // queue would indent its heading past 'Ranked', which has none.
        if (collapsed != null) ...[
          const SizedBox(width: 4),
          AnimatedRotation(
            turns: collapsed! ? -0.25 : 0,
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOut,
            child: Icon(PhosphorIconsRegular.caretDown, size: 12, color: muted),
          ),
        ],
      ],
    );

    return Padding(
      // Roomier above than below, so the gap between the queue block and the
      // ranked one reads as a break rather than as more list (§6.4).
      //
      // The tappable heading carries its own 4px of hover padding, taken back
      // out of the left inset here so its label starts on the same pixel as a
      // plain heading's.
      padding: EdgeInsets.fromLTRB(
        onToggleCollapsed == null ? 26 : 22,
        22,
        26,
        6,
      ),
      child: Align(
        alignment: Alignment.centerLeft,
        child: onToggleCollapsed == null
            ? heading
            : Material(
                type: MaterialType.transparency,
                child: InkWell(
                  onTap: onToggleCollapsed,
                  borderRadius: BorderRadius.circular(6),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 2,
                    ),
                    child: heading,
                  ),
                ),
              ),
      ),
    );
  }
}

class _ArchivedBanner extends StatelessWidget {
  const _ArchivedBanner();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
      child: Text(
        'Archived — read only. Unarchive it in Manage categories to edit.',
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 32,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.35),
            ),
            const SizedBox(height: 12),
            Text(title, style: theme.textTheme.titleSmall),
            const SizedBox(height: 6),
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 16),
              GlassButton(onPressed: onAction, label: actionLabel, dense: true),
            ],
          ],
        ),
      ),
    );
  }
}
