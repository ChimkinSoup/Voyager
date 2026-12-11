import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/dev/dev_flags.dart';
import 'package:voyager/core/layout/touch_target.dart';
import 'package:voyager/core/layout/window_size_class.dart';
import 'package:voyager/core/motion/motion.dart';
import 'package:voyager/core/platform/platform_info.dart';
import 'package:voyager/core/soft_delete/soft_delete_toast.dart';
import 'package:voyager/core/text/prose_text_span.dart';
import 'package:voyager/core/text/styled_runs.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/utils/ids.dart';
import 'package:voyager/core/widgets/context_menu.dart';
import 'package:voyager/core/widgets/glass_button.dart';
import 'package:voyager/core/widgets/keep_alive_scroll.dart';
import 'package:voyager/core/widgets/prose_highlight_underlay.dart';
import 'package:voyager/core/widgets/tag_chip.dart';
import 'package:voyager/domain/models/enums.dart';
import 'package:voyager/domain/models/finance_models.dart';
import 'package:voyager/domain/services/finance_origins.dart';
import 'package:voyager/features/finance/finance_analytics_view.dart';
import 'package:voyager/features/finance/finance_bill_radar.dart';
import 'package:voyager/features/finance/finance_budget_panel.dart';
import 'package:voyager/features/finance/finance_goals_view.dart';
import 'package:voyager/features/finance/finance_net_flow_hero.dart';
import 'package:voyager/features/finance/finance_search.dart';
import 'package:voyager/features/finance/finance_transaction_modal.dart';
import 'package:voyager/features/finance/finance_ui_prefs.dart';
import 'package:voyager/features/hotkeys/quick_capture.dart';
import 'package:voyager/features/shell/shell_page_storage_keys.dart';
import 'package:voyager/features/todo/todo_list_search_bar.dart';

/// Screen width at/above which the dashboard splits into ledger (left 60%) and
/// insights sidebar (right 40%).
const double _kSplitBreakpoint = 880;

class FinancePage extends ConsumerWidget {
  const FinancePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The new-transaction sheet, holding the same session draft as the
    // floater.
    void openNewTransaction() {
      final container = ProviderScope.containerOf(context, listen: false);
      showFinanceTransactionModal(
        context,
        ref,
        draft: ref.read(financeCaptureDraftProvider),
        onDraft: (draft) => storeFinanceCaptureDraft(container, draft),
      );
    }

    // The finance hotkey's in-app path.
    ref.listen<QuickCaptureRequest?>(quickCaptureRequestProvider, (_, request) {
      if (request?.kind != QuickCaptureKind.finance) return;
      openNewTransaction();
    });
    final transactionsAsync = ref.watch(transactionsProvider.settled);
    final tagColorsAsync = ref.watch(tagColorsProvider.settled);
    final tagColors = tagColorsAsync.valueOrNull ?? const <String, int>{};

    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: GlassButton(
        tooltip: 'Log transaction',
        onPressed: openNewTransaction,
        icon: const Icon(PhosphorIconsRegular.plus),
        // Smaller on a phone, where it sat over a third of a card.
        width: context.isCompactWidth ? 44 : 56,
        height: context.isCompactWidth ? 44 : 56,
        borderRadius: BorderRadius.circular(context.isCompactWidth ? 22 : 28),
        elevation: 3,
      ),
      body: transactionsAsync.when(
        data: (transactions) =>
            _FinanceView(transactions: transactions, tagColors: tagColors),
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) =>
            _LedgerError(onRetry: () => ref.invalidate(transactionsProvider)),
      ),
    );
  }
}

class _FinanceView extends ConsumerStatefulWidget {
  const _FinanceView({required this.transactions, required this.tagColors});

  final List<FinancialTransaction> transactions;
  final Map<String, int> tagColors;

  @override
  ConsumerState<_FinanceView> createState() => _FinanceViewState();
}

/// Everything that affects what a `_TransactionRow` renders. Used to decide
/// whether a cached row widget instance (see `_FinanceViewState._rowFor`)
/// can be reused as-is.
typedef _TxnRowSignature = ({
  TransactionType type,
  int amountCents,
  String? origin,
  String? note,
  String tagsKey,
  Map<String, int> tagColors,
  // occurredAt and updatedAt aren't rendered by the row, but the cached
  // widget holds the whole FinancialTransaction and hands it to the edit
  // modal on tap. Without them a date-only edit keeps serving the pre-edit
  // model, so re-saving reverts the date and re-uses the stale version.
  // updatedAt is bumped by every repository write, so it covers version,
  // deletedAt and any field added later.
  DateTime occurredAt,
  DateTime updatedAt,
});

/// A day-group header in the flattened ledger entry list (see
/// `_FinanceViewState._ledgerEntries`).
class _LedgerDayHeader {
  const _LedgerDayHeader({required this.day, required this.netCents});
  final DateTime day;
  final int netCents;
}

/// Heads the future-dated day groups at the top of the ledger — transactions
/// no total counts yet (see [settledTransactions]).
class _LedgerUpcomingHeader {
  const _LedgerUpcomingHeader();
}

/// Marks the gap after a day group in the flattened ledger entry list.
class _LedgerSpacer {
  const _LedgerSpacer();
}

/// Stands in for the rows of a day a ledger jump landed on that has none.
class _LedgerEmptyDay {
  const _LedgerEmptyDay();
}

/// The flattened ledger plus the position of every transaction in it, built
/// once per build by `_FinanceViewState._ledgerModel`.
class _LedgerModel {
  const _LedgerModel({this.entries = const [], this.indexById = const {}});

  final List<Object> entries;
  final Map<String, int> indexById;
}

const _ledgerSpacer = _LedgerSpacer();
const _ledgerEmptyDay = _LedgerEmptyDay();
const _ledgerUpcomingHeader = _LedgerUpcomingHeader();

class _FinanceViewState extends ConsumerState<_FinanceView> {
  // Reuses the same _TransactionRow widget instance across rebuilds for
  // transactions whose _TxnRowSignature hasn't changed, so Flutter's element
  // reconciliation skips rebuilding them entirely — a single delete/edit
  // invalidates transactionsProvider wholesale (see _TransactionRow's
  // _delete below), which would otherwise reconstruct, and thus rebuild,
  // every mounted row, not just the one that changed. Keyed by transaction
  // id; pruned to the ids actually present at the end of every build.
  final _rowWidgetCache = <String, _TransactionRow>{};
  final _rowSignatureCache = <String, _TxnRowSignature>{};

  // Ledger jumps (from the hero's expanded view). Only one of the two
  // scrollers is attached at a time, depending on the split breakpoint.
  final _wideScroll = ScrollController();
  final _narrowScroll = ScrollController();

  /// The Bill Radar and Budgets panels above the narrow ledger, measured to
  /// scroll past them — see [_scrollToLedgerStart].
  final _panelsKey = GlobalKey();
  final _headerKeys = <DateTime, GlobalKey>{};
  _LedgerModel _ledger = const _LedgerModel();

  /// The day the last jump landed on, when it has no rows — see
  /// [_ledgerModel]. Cleared by the next jump or by leaving the Ledger tab.
  DateTime? _emptyJumpDay;

  /// Bumped per jump so a slow search gives way to a newer request.
  var _jumpGeneration = 0;

  /// Whether the narrow layout's Net flow card has slid away above the
  /// tabs, while the page scrolls down (BUG-651).
  var _heroAway = false;

  /// Slides the card away as the tab's content is scrolled down, and back as
  /// it is scrolled up.
  bool _onUserScroll(UserScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    final away = switch (notification.direction) {
      ScrollDirection.reverse => true,
      ScrollDirection.forward => false,
      ScrollDirection.idle => _heroAway,
    };
    if (away != _heroAway) setState(() => _heroAway = away);
    return false;
  }

  // The Ctrl+F search bar. [_searchTokens] is the query as the tokens every
  // shown transaction has to match; the raw text lives in the controller.
  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();
  var _searchOpen = false;
  var _searchTokens = const <String>[];
  Timer? _searchDebounce;
  // Same delay as the To-Do search bar: a burst of keystrokes costs one filter
  // pass over the ledger, not one per character.
  static const _searchDebounceDelay = Duration(milliseconds: 150);

  /// Keeps the transaction draft on disk while the app is in the background
  /// on Android, which may end the process there (BUG-653).
  AppLifecycleListener? _lifecycle;

  /// Whether this process has taken up the draft file yet. Once only: a
  /// later remount would bring back a draft saved since.
  static var _draftFileRead = false;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleSearchShortcut);
    _searchFocusNode.onKeyEvent = _handleSearchKey;
    if (isAndroid) {
      _lifecycle = AppLifecycleListener(
        onHide: () => unawaited(
          saveFinanceCaptureDraftFile(ref.read(financeCaptureDraftProvider)),
        ),
      );
      if (!_draftFileRead) {
        _draftFileRead = true;
        unawaited(_readDraftFile());
      }
    }
  }

  Future<void> _readDraftFile() async {
    final draft = await loadFinanceCaptureDraftFile();
    if (draft == null || !mounted) return;
    final current = ref.read(financeCaptureDraftProvider.notifier);
    current.state ??= draft;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Every shell branch stays mounted, so leaving the page is a TickerMode
    // flip rather than a dispose. The filter goes with the page, as on To-Do.
    if (!TickerMode.valuesOf(context).enabled && _searchOpen) {
      _resetSearch();
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleSearchShortcut);
    _lifecycle?.dispose();
    _searchDebounce?.cancel();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _wideScroll.dispose();
    _narrowScroll.dispose();
    super.dispose();
  }

  /// Ctrl+F / Cmd+F, from anywhere on the page. A [HardwareKeyboard] handler
  /// for the same reason as the To-Do page's: it has to fire whatever holds
  /// focus, including nothing.
  bool _handleSearchShortcut(KeyEvent event) {
    if (!mounted) return false;
    if (event is! KeyDownEvent) return false;
    if (event.logicalKey != LogicalKeyboardKey.keyF) return false;
    final keyboard = HardwareKeyboard.instance;
    if (!keyboard.isControlPressed && !keyboard.isMetaPressed) return false;
    // Only while this branch is the visible one and nothing is open over it.
    if (!TickerMode.getValuesNotifier(context).value.enabled) return false;
    if (Navigator.maybeOf(context, rootNavigator: true)?.canPop() ?? false) {
      return false;
    }
    _openSearch();
    return true;
  }

  KeyEventResult _handleSearchKey(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      _closeSearch();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Opens the bar on the Ledger tab - the only one it filters - or, when it
  /// is already up, selects the query so the next keystroke replaces it.
  void _openSearch() {
    ref
        .read(financeUiPrefsProvider.notifier)
        .setViewMode(FinanceViewMode.ledger);
    setState(() {
      _searchOpen = true;
      // A jump's placeholder day isn't a match, so it doesn't belong among
      // the results.
      _emptyJumpDay = null;
    });
    _searchController.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _searchController.text.length,
    );
    _searchFocusNode.requestFocus();
  }

  void _closeSearch() {
    if (!_searchOpen) return;
    setState(_resetSearch);
  }

  /// Clears every trace of the filter. Callers outside a build wrap this in
  /// [setState]; [didChangeDependencies] calls it bare.
  void _resetSearch() {
    _searchDebounce?.cancel();
    _searchDebounce = null;
    _searchOpen = false;
    _searchTokens = const [];
    if (_searchController.text.isNotEmpty) {
      // Deferred: clearing notifies the field's listeners, and this can run
      // from didChangeDependencies, where that is a build-phase setState.
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchController.clear();
      });
    }
    if (_searchFocusNode.hasFocus) _searchFocusNode.unfocus();
  }

  void _onSearchChanged(String _) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(_searchDebounceDelay, () {
      if (!mounted) return;
      setState(
        () => _searchTokens = financeSearchTokens(_searchController.text),
      );
      _scrollSearchToTop();
    });
  }

  /// Results start from the newest match, wherever the ledger was scrolled
  /// when the search began.
  void _scrollSearchToTop() {
    if (_searchTokens.isEmpty) return;
    final controller = _ledgerScroll;
    if (controller == null) return;
    final position = controller.position;
    if (position.pixels <= 0) return;
    position.animateTo(
      0,
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
    );
  }

  void _jumpToDay(DateTime day, {Future<void>? ready}) {
    // A jump asks for a day, which the search may be hiding.
    _closeSearch();
    final hasRows = widget.transactions.any(
      (t) =>
          t.occurredAt.year == day.year &&
          t.occurredAt.month == day.month &&
          t.occurredAt.day == day.day,
    );
    setState(() => _emptyJumpDay = hasRows ? null : day);
    _scrollToDay(day, ++_jumpGeneration, ready: ready);
  }

  /// Scrolls the narrow ledger past the panels above it, to its first row.
  /// A filter applied from a budget or the breakdown landed with the panels
  /// filling the screen and the matching rows below the fold, so it looked as
  /// if nothing had happened (BUG-645). The wide layout has no panels above.
  Future<void> _scrollToLedgerStart() async {
    // Frames for the Ledger tab to switch in and the filtered rows to build.
    for (var attempt = 0; attempt < 40; attempt++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || _wideScroll.hasClients) return;
      if (!_narrowScroll.hasClients) continue;
      final panels = _panelsKey.currentContext?.findRenderObject();
      if (panels is! RenderBox || !panels.hasSize) continue;
      final position = _narrowScroll.position;
      // The panels' top padding and the gap under them.
      final target = (4 + panels.size.height + 24).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      if (VoyagerMotion.reduced(context)) {
        position.jumpTo(target);
      } else {
        await position.animateTo(
          target,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOutCubic,
        );
      }
      return;
    }
  }

  /// The ledger's scroller, whichever of the two is attached.
  ScrollController? get _ledgerScroll => _wideScroll.hasClients
      ? _wideScroll
      : _narrowScroll.hasClients
      ? _narrowScroll
      : null;

  /// Slides the ledger until [day]'s header is at the top of it.
  ///
  /// The target is found once the slide is due, after [ready] (the view
  /// closing): searching while the view shrank stalled its animation, and a
  /// target found then went stale if the ledger changed under the view.
  Future<void> _scrollToDay(
    DateTime day,
    int generation, {
    Future<void>? ready,
  }) async {
    if (ready != null) await ready;
    // A frame for the placeholder day to be built, and more while the Ledger
    // tab is still switching in and has no scroller yet.
    for (var attempt = 0; attempt < 40; attempt++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || generation != _jumpGeneration) return;
      final controller = _ledgerScroll;
      if (controller == null) continue;
      final position = controller.position;
      final target = _offsetOfDay(day, position);
      if (target == null) return;
      if (VoyagerMotion.reduced(context)) {
        position.jumpTo(target);
        return;
      }
      // 300ms for a hop within a screen or so, a little more for each
      // doubling of the distance beyond that, and never more than 900ms.
      final screens =
          (target - position.pixels).abs() /
          math.max(position.viewportDimension, 1);
      final ms = (300 + 120 * math.log(1 + screens) / math.ln2).clamp(300, 900);
      await position.animateTo(
        target,
        duration: Duration(milliseconds: ms.round()),
        curve: Curves.easeInOutCubic,
      );
      await _settleOnDay(day, generation, position, target);
      return;
    }
  }

  /// Finishes a slide to [day] on the ledger as it is now laid out.
  ///
  /// The ledger's extent is only an estimate until its rows are built, so a
  /// long slide can stop at an end that has since moved, and rows can change
  /// under it. Near the day its header is built, so each pass here is short.
  /// A slide the user broke off (by scrolling) is left where they took it.
  Future<void> _settleOnDay(
    DateTime day,
    int generation,
    ScrollPosition position,
    double aimedAt,
  ) async {
    for (var pass = 0; pass < 4; pass++) {
      if (!mounted || generation != _jumpGeneration) return;
      if (_ledgerScroll?.position != position) return;
      final atEnd =
          position.pixels >= position.maxScrollExtent - 1 ||
          position.pixels <= position.minScrollExtent + 1;
      if ((position.pixels - aimedAt).abs() >= 1 && !atEnd) return;
      final target = _offsetOfDay(day, position);
      if (target == null || (target - position.pixels).abs() < 1) return;
      aimedAt = target;
      await position.animateTo(
        target,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
      );
    }
  }

  /// The scroll offset that puts [day]'s header at the top of the ledger, or
  /// null when the day isn't in it. Leaves the ledger where it was.
  ///
  /// The ledger is a lazy sliver of rows with different heights, so there is
  /// no offset to compute up front. Instead this bisects: jump, lay out, see
  /// whether the headers now built are newer or older than [day], and halve
  /// the range until the header itself is built. Each step lays the ledger
  /// out by hand, with no frame painted between steps, so the search never
  /// shows: painted, it read as the ledger lurching about behind the view.
  double? _offsetOfDay(DateTime day, ScrollPosition position) {
    // What a frame does short of painting: lay out (building the rows the
    // sliver asks for), then unmount the rows it dropped, so a header's key
    // only answers while the header is in the ledger.
    void layOut() {
      RendererBinding.instance.rootPipelineOwner.flushLayout();
      WidgetsBinding.instance.buildOwner!.finalizeTree();
    }

    bool isBuilt(GlobalKey key) => key.currentContext != null;

    final start = position.pixels;
    double? lower;
    double? upper;
    try {
      for (var attempt = 0; attempt < 40; attempt++) {
        final key = _headerKeys[day];
        if (key != null && isBuilt(key)) {
          final header = key.currentContext!.findRenderObject()!;
          final offset = RenderAbstractViewport.of(
            header,
          ).getOffsetToReveal(header, 0).offset;
          return offset.clamp(
            position.minScrollExtent,
            position.maxScrollExtent,
          );
        }

        final built = [
          for (final entry in _headerKeys.entries)
            if (isBuilt(entry.value)) entry.key,
        ];
        // Newest day first, so a target older than everything built lies
        // further down.
        if (built.isNotEmpty && built.every((d) => d.isAfter(day))) {
          lower = position.pixels;
        } else if (built.isNotEmpty && built.every((d) => d.isBefore(day))) {
          upper = position.pixels;
        } else if (built.isNotEmpty) {
          // Built on both sides but not itself: it isn't in the ledger.
          return null;
        }

        final double next;
        if (lower == null && upper == null) {
          final index = _ledger.entries.indexWhere(
            (e) => e is _LedgerDayHeader && e.day == day,
          );
          if (index < 0) return null;
          next = position.maxScrollExtent * index / _ledger.entries.length;
        } else {
          final lo = lower ?? position.minScrollExtent;
          final hi = upper ?? position.maxScrollExtent;
          next = (lo + hi) / 2;
        }
        final clamped = next.clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        );
        if ((clamped - position.pixels).abs() < 1) return null;
        position.jumpTo(clamped);
        layOut();
      }
      return null;
    } finally {
      if (position.pixels != start) {
        position.jumpTo(start);
        layOut();
      }
    }
  }

  _TransactionRow _rowFor(
    FinancialTransaction transaction,
    Map<String, int> tagColors,
  ) {
    final signature = (
      type: transaction.type,
      amountCents: transaction.amountCents,
      origin: transaction.origin,
      note: transaction.note,
      // transaction.tags is a fresh List instance on every fetch even when
      // unchanged, and a record's == on a List field is reference identity
      // — comparing it directly would defeat the cache for every tagged
      // row. The separator keeps ["ab"] and ["a", "b"] from colliding.
      tagsKey: transaction.tags.join(String.fromCharCode(0)),
      tagColors: tagColors,
      occurredAt: transaction.occurredAt,
      updatedAt: transaction.updatedAt,
    );
    final cached = _rowWidgetCache[transaction.id];
    if (cached != null && _rowSignatureCache[transaction.id] == signature) {
      return cached;
    }
    final row = _TransactionRow(
      key: ValueKey(transaction.id),
      transaction: transaction,
      tagColors: tagColors,
    );
    _rowWidgetCache[transaction.id] = row;
    _rowSignatureCache[transaction.id] = signature;
    return row;
  }

  /// Flattens the day-grouped ledger into an index a sliver can build
  /// lazily: a header, that day's transactions, then a spacer, newest day
  /// first. Days after today sit under one Upcoming header, so a post-dated
  /// row topping the feed reads as scheduled rather than as the latest
  /// spend. [_LedgerModel.indexById] records where each transaction landed so
  /// `findChildIndexCallback` can look a row up without scanning.
  ///
  /// [emptyDay] is a day a ledger jump landed on that holds no rows: it gets a
  /// header and a "no transactions" line in its date slot, so the jump shows
  /// the day it was asked for rather than a neighbour.
  _LedgerModel _ledgerModel(
    List<FinancialTransaction> transactions,
    DateTime now, {
    DateTime? emptyDay,
  }) {
    if (transactions.isEmpty) return const _LedgerModel();
    final groups = <DateTime, List<FinancialTransaction>>{};
    for (final t in transactions) {
      final day = DateTime(
        t.occurredAt.year,
        t.occurredAt.month,
        t.occurredAt.day,
      );
      groups.putIfAbsent(day, () => []).add(t);
    }
    if (emptyDay != null) groups.putIfAbsent(emptyDay, () => []);
    final days = groups.keys.toList()..sort((a, b) => b.compareTo(a));

    final today = DateTime(now.year, now.month, now.day);
    final entries = <Object>[];
    final indexById = <String, int>{};
    // Days sort newest first, so any future ones lead the list.
    if (days.first.isAfter(today)) entries.add(_ledgerUpcomingHeader);
    for (final day in days) {
      final dayTransactions = groups[day]!;
      final dayNet = dayTransactions.fold<int>(
        0,
        (sum, t) => sum + t.signedCents,
      );
      entries.add(_LedgerDayHeader(day: day, netCents: dayNet));
      if (dayTransactions.isEmpty) entries.add(_ledgerEmptyDay);
      for (final t in dayTransactions) {
        indexById[t.id] = entries.length;
        entries.add(t);
      }
      entries.add(_ledgerSpacer);
    }
    return _LedgerModel(entries: entries, indexById: indexById);
  }

  Widget _ledgerEntryAt(
    List<Object> entries,
    Map<String, int> tagColors,
    int index,
  ) {
    final entry = entries[index];
    if (entry is _LedgerDayHeader) {
      // Keyed so a ledger jump can find the header once it is built.
      return KeyedSubtree(
        key: _headerKeys.putIfAbsent(entry.day, GlobalKey.new),
        child: _DayHeader(day: entry.day, netCents: entry.netCents),
      );
    }
    if (entry is _LedgerSpacer) {
      return const SizedBox(height: 12);
    }
    if (entry is _LedgerEmptyDay) {
      return const _EmptyDayRow();
    }
    if (entry is _LedgerUpcomingHeader) {
      return const _UpcomingHeader();
    }
    return _rowFor(entry as FinancialTransaction, tagColors);
  }

  /// The ledger as a lazily-built sliver, or the empty state as a single
  /// sliver item when there are no transactions.
  Widget _ledgerSliver(
    _LedgerModel ledger,
    Map<String, int> tagColors, {
    FinanceLedgerFilter? filter,
  }) {
    final entries = ledger.entries;
    if (entries.isEmpty) {
      return SliverToBoxAdapter(
        child: _EmptyLedger(
          filter: filter,
          searching: _searchTokens.isNotEmpty,
        ),
      );
    }
    return SliverList(
      delegate: SliverChildBuilderDelegate(
        (context, index) => _ledgerEntryAt(entries, tagColors, index),
        childCount: entries.length,
        // A transaction added/removed anywhere shifts every entry after it
        // to a new index. Without this, the framework can't match a
        // `_TransactionRow`'s ValueKey back to its old Element when that
        // happens, so it destroys and recreates every shifted row instead of
        // reusing `_rowFor`'s cached widget — same issue as todo's row list.
        // The framework asks once per keyed child it is relocating, so this
        // has to be a map read: scanning `entries` here would make a single
        // rebuild quadratic in the size of the ledger.
        findChildIndexCallback: (key) =>
            key is ValueKey<String> ? ledger.indexById[key.value] : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final transactions = widget.transactions;
    final tagColors = widget.tagColors;
    final liveIds = {for (final t in transactions) t.id};
    _rowWidgetCache.removeWhere((id, _) => !liveIds.contains(id));
    _rowSignatureCache.removeWhere((id, _) => !liveIds.contains(id));

    final mode = ref.watch(
      financeUiPrefsProvider.select((prefs) => prefs.viewMode),
    );
    final ledgerFilter = ref.watch(financeLedgerFilterProvider);
    // Only a category filter needs them; watching them otherwise rebuilt the
    // whole ledger on every category edit.
    final categories = ledgerFilter?.kind == FinanceLedgerFilterKind.category
        ? ref.watch(financeCategoriesProvider.settled).valueOrNull ??
              const <FinanceCategory>[]
        : const <FinanceCategory>[];
    // The page stays mounted, so rebuild when the day turns over to move the
    // TODAY / YESTERDAY headers and the hero's month-to-date.
    ref.watch(todayProvider(0));
    final now = DateTime.now();

    ref.listen<FinanceLedgerFilter?>(financeLedgerFilterProvider, (_, filter) {
      if (filter != null) unawaited(_scrollToLedgerStart());
    });
    ref.listen<FinanceLedgerJump?>(financeLedgerJumpProvider, (_, jump) {
      if (jump != null) _jumpToDay(jump.day, ready: jump.ready);
    });
    // The placeholder header a jump left behind belongs to that visit to the
    // ledger, not to the ledger.
    ref.listen<FinanceViewMode>(
      financeUiPrefsProvider.select((prefs) => prefs.viewMode),
      (_, next) {
        if (next != FinanceViewMode.ledger && _emptyJumpDay != null) {
          setState(() => _emptyJumpDay = null);
        }
        // The search only filters the ledger, so it doesn't outlive it.
        if (next != FinanceViewMode.ledger) _closeSearch();
        // Each tab opens with the card in view.
        if (_heroAway) setState(() => _heroAway = false);
      },
    );

    // Grouped once here rather than inside the LayoutBuilder below: it
    // doesn't depend on the constraints, and the builder re-runs on every
    // layout pass — every frame of a window-resize drag.
    //
    // The filter narrows the ledger only. The hero above it keeps reading the
    // whole month: it answers "how am I doing", which a filter applied to one
    // tag would turn into a different and much less useful number without
    // saying so.
    //
    // The search narrows it the same way, on top of any filter.
    final searchTokens = _searchTokens;
    final filtered = ledgerFilter == null && searchTokens.isEmpty
        ? transactions
        : transactions
              .where(
                (t) =>
                    (ledgerFilter == null ||
                        ledgerFilter.matches(t, categories)) &&
                    financeTransactionMatches(t, searchTokens),
              )
              .toList();
    final ledger = _ledgerModel(filtered, now, emptyDay: _emptyJumpDay);
    _ledger = ledger;
    final ledgerDays = {
      for (final entry in ledger.entries)
        if (entry is _LedgerDayHeader) entry.day,
    };
    _headerKeys.removeWhere((day, _) => !ledgerDays.contains(day));

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= _kSplitBreakpoint;
        final horizontal = wide
            ? 20.0
            : context.isCompactWidth
            ? 8.0
            : 16.0;

        // On a phone the card and the tabs took over a third of the screen
        // in portrait and most of it in landscape (BUG-651). There the card
        // slides away while the page scrolls down and comes back on the way
        // up, and a page too short for it gets the one-line card, as does
        // large text, where the full card alone took a third of the screen
        // (BUG-655). With the keyboard up in landscape not even the tabs fit,
        // so nothing above the tab's content is drawn.
        final squeezed =
            !wide &&
            (constraints.maxHeight < 480 ||
                MediaQuery.textScalerOf(context).scale(10) > 13);
        final headerFits = constraints.maxHeight >= 160;
        final hero = FinanceNetFlowHero(
          transactions: transactions,
          compact: squeezed,
        );
        final heroAway = !wide && _heroAway;
        final header = Padding(
          padding: EdgeInsets.fromLTRB(
            horizontal,
            squeezed || context.isCompactWidth ? 8 : 20,
            horizontal,
            8,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              ClipRect(
                child: AnimatedAlign(
                  alignment: Alignment.bottomCenter,
                  heightFactor: heroAway ? 0 : 1,
                  duration: VoyagerMotion.reduced(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  child: Padding(
                    padding: EdgeInsets.only(bottom: squeezed ? 8 : 12),
                    child: hero,
                  ),
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  // Without icons on a phone, and shrinking, so the search
                  // button fits beside them (BUG-646). Scaled down rather than
                  // wrapped when even that is too wide: a label broke
                  // mid-word as "Analytic/s" (BUG-657).
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: SegmentedButton<FinanceViewMode>(
                        showSelectedIcon: false,
                        style: SegmentedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          visualDensity: VisualDensity.compact,
                        ),
                        segments: [
                          ButtonSegment(
                            value: FinanceViewMode.ledger,
                            icon: isAndroid
                                ? null
                                : const Icon(
                                    PhosphorIconsRegular.receipt,
                                    size: 15,
                                  ),
                            label: const Text('Ledger'),
                          ),
                          ButtonSegment(
                            value: FinanceViewMode.analytics,
                            icon: isAndroid
                                ? null
                                : const Icon(
                                    PhosphorIconsRegular.chartLine,
                                    size: 15,
                                  ),
                            label: const Text('Analytics'),
                          ),
                          ButtonSegment(
                            value: FinanceViewMode.goals,
                            icon: isAndroid
                                ? null
                                : const Icon(
                                    PhosphorIconsRegular.flag,
                                    size: 15,
                                  ),
                            label: const Text('Goals'),
                          ),
                        ],
                        selected: {mode},
                        onSelectionChanged: (set) {
                          if (set.isNotEmpty) {
                            ref
                                .read(financeUiPrefsProvider.notifier)
                                .setViewMode(set.first);
                          }
                        },
                      ),
                    ),
                  ),
                  // Ctrl+F is no way in on a phone (BUG-646), as on To-Do
                  // (BUG-453).
                  if (isAndroid)
                    IconButton(
                      tooltip: 'Search the ledger',
                      iconSize: 18,
                      constraints: kMinTouchTarget,
                      onPressed: _openSearch,
                      icon: const Icon(PhosphorIconsRegular.magnifyingGlass),
                    ),
                ],
              ),
            ],
          ),
        );

        final Widget ledgerBody;
        if (wide) {
          ledgerBody = Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 6,
                child: KeepAliveCustomScrollView(
                  storageKey: ShellPageStorageKeys.financeLedgerWide,
                  controller: _wideScroll,
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 12, 96),
                      sliver: _ledgerSliver(
                        ledger,
                        tagColors,
                        filter: ledgerFilter,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const Expanded(flex: 4, child: _InsightsSidebar()),
            ],
          );
        } else {
          ledgerBody = KeepAliveCustomScrollView(
            storageKey: ShellPageStorageKeys.financeLedgerNarrow,
            controller: _narrowScroll,
            // The panels go above the ledger: below it, a long ledger put
            // them out of reach (BUG-121).
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(horizontal, 4, horizontal, 0),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    key: _panelsKey,
                    children: const [
                      BillRadarPanel(),
                      SizedBox(height: 12),
                      BudgetPanel(),
                    ],
                  ),
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 24)),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(horizontal, 0, horizontal, 96),
                sliver: _ledgerSliver(ledger, tagColors, filter: ledgerFilter),
              ),
            ],
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (headerFits) header,
            Expanded(
              child: NotificationListener<UserScrollNotification>(
                onNotification: _onUserScroll,
                child: VoyagerCrossfadeIndex(
                  index: mode.index,
                  children: [
                    KeyedSubtree(
                      key: ValueKey(wide ? 'ledger-wide' : 'ledger-narrow'),
                      // The filter chip and the search bar live in the ledger's
                      // own page rather than the shared header: both are opened
                      // on the way into the ledger, and a header that grew by
                      // one as the tab switched shoved the analytics fading out
                      // beneath it down the screen.
                      //
                      // Always a Column, so opening or closing either only adds
                      // or drops a row above the ledger instead of rebuilding
                      // the ledger's scroll view under a new parent.
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Keyed, so clearing the chip while the search is open
                          // can't hand the chip's row to the search bar and
                          // rebuild its field from scratch.
                          if (ledgerFilter != null)
                            Padding(
                              key: const ValueKey('ledger-filter-chip'),
                              padding: EdgeInsets.fromLTRB(
                                horizontal,
                                0,
                                horizontal,
                                8,
                              ),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: _LedgerFilterChip(
                                  filter: ledgerFilter,
                                  onClear: () =>
                                      ref
                                              .read(
                                                financeLedgerFilterProvider
                                                    .notifier,
                                              )
                                              .state =
                                          null,
                                ),
                              ),
                            ),
                          if (_searchOpen)
                            Padding(
                              key: const ValueKey('ledger-search'),
                              padding: EdgeInsets.fromLTRB(
                                horizontal,
                                0,
                                horizontal,
                                8,
                              ),
                              child: TodoListSearchBar(
                                controller: _searchController,
                                focusNode: _searchFocusNode,
                                accentColor: Theme.of(
                                  context,
                                ).colorScheme.primary,
                                matchCount: filtered.length,
                                showMatchCount: searchTokens.isNotEmpty,
                                hintText: 'Search store, note, #tag or amount',
                                onChanged: _onSearchChanged,
                                onClose: _closeSearch,
                              ),
                            ),
                          Expanded(
                            key: const ValueKey('ledger-body'),
                            child: ledgerBody,
                          ),
                        ],
                      ),
                    ),
                    const FinanceAnalyticsView(),
                    const FinanceGoalsView(),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Ledger feed — reverse-chronological transactions grouped by day
//
// Built lazily via _FinanceViewState._ledgerSliver/_ledgerEntries above,
// which flattens the day-grouping this comment used to describe into an
// indexable list a SliverList can build on demand instead of constructing a
// row for every transaction ever logged on every rebuild.
// ---------------------------------------------------------------------------

class _DayHeader extends StatelessWidget {
  const _DayHeader({required this.day, required this.netCents});

  final DateTime day;
  final int netCents;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 6),
      child: Row(
        children: [
          Text(
            _label(day),
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: theme.colorScheme.onSurfaceVariant,
              letterSpacing: 0.4,
            ),
          ),
          const Spacer(),
          Text(
            formatCents(netCents, signed: true),
            style: theme.textTheme.labelMedium?.copyWith(
              color: netCents >= 0
                  ? kIncomeGreen
                  : theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  String _label(DateTime day) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (day == today) return 'TODAY';
    // Calendar-day arithmetic, not a Duration: subtracting 24h from the
    // midnight after a DST transition lands at 23:00 or 01:00, which never
    // equals the day key and drops the label.
    if (day == DateTime(today.year, today.month, today.day - 1)) {
      return 'YESTERDAY';
    }
    if (day == DateTime(today.year, today.month, today.day + 1)) {
      return 'TOMORROW';
    }
    return DateFormat('EEEE, MMM d').format(day).toUpperCase();
  }
}

/// The body of a day a ledger jump landed on that has no transactions.
class _EmptyDayRow extends StatelessWidget {
  const _EmptyDayRow();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      child: Text(
        'No transactions',
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
        ),
      ),
    );
  }
}

class _UpcomingHeader extends StatelessWidget {
  const _UpcomingHeader();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = themedLabelInk(theme, theme.colorScheme.primary);
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 2),
      child: Row(
        children: [
          Icon(PhosphorIconsRegular.clock, size: 14, color: accent),
          const SizedBox(width: 6),
          Text(
            'UPCOMING',
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: accent,
              letterSpacing: 0.4,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Not counted until its date',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TransactionRow extends ConsumerWidget {
  const _TransactionRow({
    super.key,
    required this.transaction,
    required this.tagColors,
  });

  final FinancialTransaction transaction;
  final Map<String, int> tagColors;

  // Counts how many _TransactionRow builds land in the same frame, to check
  // whether the row cache (see _FinanceViewState._rowFor) is actually
  // holding — mirrors _TaskRowState's counter in todo_page.dart.
  static var _rowBuildsThisFrame = 0;
  static var _rowBuildFlushScheduled = false;

  static void _noteRowBuild() {
    if (!DevFlags.verboseSync) return;
    _rowBuildsThisFrame++;
    if (_rowBuildFlushScheduled) return;
    _rowBuildFlushScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      debugPrint(
        '[jank] _TransactionRow builds this frame: $_rowBuildsThisFrame',
      );
      _rowBuildsThisFrame = 0;
      _rowBuildFlushScheduled = false;
    });
  }

  /// Soft-deletes the row and offers an undo.
  ///
  /// Everything the continuation needs is captured up front: a sync tick can
  /// invalidate the ledger and unmount this row while the write is still in
  /// flight, and `ref` throws once that happens — the invalidate would be
  /// skipped and the ledger left showing the deleted entry.
  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final repo = ref.read(financeRepositoryProvider);
    final container = ProviderScope.containerOf(ref.context, listen: false);
    final overlay = Overlay.of(context, rootOverlay: true);
    final snapshot = transaction;

    await softDeleteWithUndo(
      overlay: overlay,
      message: deletedMessage(
        // Origin and note as the row titles them, minus the Expense/Deposit
        // fallback: an untitled row reads better as "Deleted transaction".
        [
          trimToNull(snapshot.origin),
          trimToNull(snapshot.note),
        ].nonNulls.join(' - '),
        fallback: 'transaction',
        prose: true,
      ),
      delete: () async {
        await repo.softDeleteTransaction(snapshot.id);
        container.invalidate(transactionsProvider);
        if (snapshot.roomEventId != null) {
          container.invalidate(assetRoomEventsProvider);
        }
        if (snapshot.subscriptionId != null) {
          await unsettleSubscriptionPayment(repo, snapshot);
          container.invalidate(subscriptionsProvider);
        }
      },
      restore: () async {
        // Rebuilt rather than copyWith'd: copyWith reads
        // `deletedAt ?? this.deletedAt`, so it cannot clear a tombstone.
        //
        // The version is resolved against disk rather than against the
        // snapshot — see [restoreVersionFrom].
        final current = await repo.getTransaction(snapshot.id);
        abortIfAlreadyRestored(
          found: current != null,
          deletedAt: current?.deletedAt,
        );
        await repo.upsertTransaction(
          FinancialTransaction(
            id: snapshot.id,
            createdAt: snapshot.createdAt,
            updatedAt: utcNow(),
            version: restoreVersionFrom(
              preDeleteVersion: snapshot.version,
              currentVersion: current?.version,
            ),
            type: snapshot.type,
            amountCents: snapshot.amountCents,
            occurredAt: snapshot.occurredAt,
            utcOffsetMinutes: snapshot.utcOffsetMinutes,
            origin: snapshot.origin,
            note: snapshot.note,
            tags: snapshot.tags,
            roomEventId: snapshot.roomEventId,
            subscriptionId: snapshot.subscriptionId,
            settlesDueDate: snapshot.settlesDueDate,
            paidThroughBefore: snapshot.paidThroughBefore,
          ),
        );
        // The delete took the paired room event with it; bring it back too.
        final roomEventId = snapshot.roomEventId;
        if (roomEventId != null) {
          await repo.restoreAssetRoomEvent(roomEventId);
          container.invalidate(assetRoomEventsProvider);
        }
        if (snapshot.subscriptionId != null) {
          await resettleSubscriptionPayment(repo, snapshot);
          container.invalidate(subscriptionsProvider);
        }
        container.invalidate(transactionsProvider);
      },
    );
  }

  /// Flips an expense to a deposit or back, clearing its origin and leaving
  /// everything else alone.
  ///
  /// The stored amount is a magnitude and the sign lives in [type] (see
  /// [FinancialTransaction.signedCents]), so nothing about the money has to be
  /// recomputed. The origin goes for the same reason the sheet's type switch
  /// clears it: a store is not a source.
  Future<void> _convert(WidgetRef ref) async {
    final repo = ref.read(financeRepositoryProvider);
    // See _delete: the container outlives this row, `ref` doesn't.
    final container = ProviderScope.containerOf(ref.context, listen: false);
    final flipped = transaction.type == TransactionType.expense
        ? TransactionType.deposit
        : TransactionType.expense;
    await repo.upsertTransaction(
      transaction.copyWith(
        type: flipped,
        clearOrigin: true,
        updatedAt: utcNow(),
        version: transaction.version + 1,
      ),
    );
    container.invalidate(transactionsProvider);
  }

  /// Files the same transaction again under today's date.
  ///
  /// Today at the current time, not today at the original's time: the ledger
  /// orders a day's transactions by [FinancialTransaction.occurredAt], so
  /// carrying the old clock time over would drop the copy into the middle of
  /// today's group rather than at the end of it.
  Future<void> _duplicate(WidgetRef ref) async {
    final repo = ref.read(financeRepositoryProvider);
    // See _delete: the container outlives this row, `ref` doesn't.
    final container = ProviderScope.containerOf(ref.context, listen: false);
    final now = utcNow();
    await repo.upsertTransaction(
      FinancialTransaction(
        id: newId(),
        createdAt: now,
        updatedAt: now,
        type: transaction.type,
        amountCents: transaction.amountCents,
        occurredAt: DateTime.now(),
        origin: transaction.origin,
        note: transaction.note,
        tags: transaction.tags,
      ),
    );
    container.invalidate(transactionsProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    _noteRowBuild();
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final isDeposit = transaction.type == TransactionType.deposit;
    // Darkened in Light: the raw accent is too pale on cream (BUG-114).
    final amountColor = isDeposit
        ? kIncomeGreen
        : themedLabelInk(theme, accent);

    return ContextMenuRegion(
      // Built on right-click rather than eagerly: the ledger rebuilds
      // wholesale whenever a transaction changes, and these entries are only
      // ever looked at by the row actually being clicked.
      itemsBuilder: () => [
        // Not for a contribution or withdrawal: converting would flip what
        // the room thinks happened, and a duplicate would be cash with no
        // room event behind it.
        if (transaction.roomEventId == null) ...[
          ContextMenuItem(
            label: isDeposit ? 'Convert to expense' : 'Convert to deposit',
            icon: PhosphorIconsRegular.arrowsLeftRight,
            onTap: () => _convert(ref),
          ),
          ContextMenuItem(
            label: 'Duplicate',
            icon: PhosphorIconsRegular.copy,
            onTap: () => _duplicate(ref),
          ),
        ],
        ContextMenuItem(
          label: 'Delete',
          icon: PhosphorIconsRegular.trash,
          isDestructive: true,
          onTap: () => _delete(context, ref),
        ),
      ],
      // The row's own ink surface. Without one the hover highlight is painted
      // into whichever [Material] is furthest up the tree — the page's, which
      // sits outside the ledger's viewport and so is not clipped by it. A row
      // half-scrolled under the Ledger/Analytics/Goals bar had its grey wash
      // drawn across that bar. Transparent, so nothing else about the row
      // changes.
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          // No long-press of its own: on touch the region's long press opens
          // the menu above, Convert and Duplicate included. This one deleted
          // the row at once and kept that menu from opening (BUG-643).
          onTap: () =>
              showFinanceTransactionModal(context, ref, existing: transaction),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: amountColor.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    isDeposit
                        ? PhosphorIconsRegular.arrowDownLeft
                        : PhosphorIconsRegular.arrowUpRight,
                    size: 16,
                    color: amountColor,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      LedgerTitleText(
                        title: ledgerTransactionTitle(
                          transaction.origin,
                          transaction.note,
                          transaction.type,
                        ),
                      ),
                      if (transaction.tags.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 4,
                          runSpacing: 4,
                          children: [
                            for (final tag in transaction.tags)
                              TagChip(tag: tag, colorValue: tagColors[tag]),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  formatCents(transaction.signedCents, signed: true),
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: amountColor,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A ledger row's one-line title: the origin a step larger and bold, then
/// ` - ` and the note in the row's regular style. With no origin it is just
/// the note (or the Expense/Deposit fallback), unemphasised.
///
/// The note is drawn as prose, the way the editors draw it: `**floss**` reads
/// as a bold word with its markers collapsed. The origin stays literal.
class LedgerTitleText extends StatelessWidget {
  const LedgerTitleText({super.key, required this.title});

  final LedgerTitle title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final base =
        theme.textTheme.bodyMedium ?? DefaultTextStyle.of(context).style;
    final origin = title.origin;
    final detail = title.detail;
    final emphasis = ProseEmphasisTheme.of(scheme, scheme.primary);
    final ranges = detail == null
        ? const <StyledRange>[]
        : proseReadRanges(detail, emphasis);
    final text = Text.rich(
      TextSpan(
        style: base,
        children: [
          if (origin != null)
            TextSpan(
              text: origin,
              style: theme.textTheme.bodyLarge?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          if (detail != null) ...[
            if (origin != null) const TextSpan(text: ' - '),
            buildStyledRuns(detail, base, ranges),
          ],
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    if (ranges.isEmpty) return text;
    // `==highlight==` comes back marked, not filled — see [kProseHighlightMark].
    return ProseHighlightUnderlay(color: emphasis.highlightColor!, child: text);
  }
}

/// The whole page's failure state. A refetch is the only recovery a load
/// error has here, so it needs to be reachable without restarting the app.
class _LedgerError extends StatelessWidget {
  const _LedgerError({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            PhosphorIconsRegular.warningCircle,
            size: 40,
            color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.4),
          ),
          const SizedBox(height: 12),
          Text(
            'Could not load your ledger.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          TextButton(onPressed: onRetry, child: const Text('Retry')),
        ],
      ),
    );
  }
}

/// What the ledger is narrowed to, with the only way back out.
///
/// Always on screen while the filter stands: a ledger quietly missing most of
/// its rows is a bug report waiting to happen, so the reason it looks that way
/// has to be visible from the same place the rows aren't. The whole chip is
/// the clear target — no separate ✕.
class _LedgerFilterChip extends StatelessWidget {
  const _LedgerFilterChip({required this.filter, required this.onClear});

  final FinanceLedgerFilter filter;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(VoyagerTheme.fieldRadius),
        onTap: onClear,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Text(
            filter.description.replaceRange(
              0,
              1,
              filter.description[0].toUpperCase(),
            ),
            style: theme.textTheme.labelMedium?.copyWith(color: accent),
          ),
        ),
      ),
    );
  }
}

class _EmptyLedger extends StatelessWidget {
  const _EmptyLedger({this.filter, this.searching = false});

  /// What the ledger is filtered to, so an empty result says which question
  /// came back with nothing rather than claiming the ledger is bare.
  final FinanceLedgerFilter? filter;

  /// Whether the Ctrl+F search is narrowing the ledger.
  final bool searching;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final filter = this.filter;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            PhosphorIconsRegular.receipt,
            size: 40,
            color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.4),
          ),
          const SizedBox(height: 12),
          Text(
            searching
                ? 'No transactions match your search.'
                : filter != null
                ? 'No ${filter.description}.'
                : 'No transactions yet.\nTap + to log your first one.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Insights sidebar — placeholder panels for later phases
// ---------------------------------------------------------------------------

class _InsightsSidebar extends StatelessWidget {
  const _InsightsSidebar();

  @override
  Widget build(BuildContext context) {
    return ListView(
      // Keyed so the sidebar keeps its offset: it is rebuilt from scratch on
      // every tab switch and every crossing of the split breakpoint, and
      // without a key that resets a long subscription list to the top.
      key: ShellPageStorageKeys.financeInsights,
      padding: const EdgeInsets.fromLTRB(12, 4, 20, 96),
      children: const [BillRadarPanel(), SizedBox(height: 12), BudgetPanel()],
    );
  }
}
