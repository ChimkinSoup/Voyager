import 'dart:async';
import 'dart:math' show max;
import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart'
    show ValueListenable, listEquals, precisionErrorTolerance;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/layout/window_size_class.dart';
import 'package:voyager/core/platform/platform_info.dart';
import 'package:voyager/core/sound/app_sounds.dart';
import 'package:voyager/core/constants/calendar_constants.dart';
import 'package:voyager/core/dev/dev_flags.dart';
import 'package:voyager/core/theme/palette_color.dart';
import 'package:voyager/core/utils/calendar_days.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/utils/ids.dart';
import 'package:voyager/core/widgets/color_picker_field.dart';
import 'package:voyager/core/soft_delete/soft_delete_toast.dart';
import 'package:voyager/core/widgets/confirm_dialog.dart';
import 'package:voyager/domain/services/calendar_recurrence.dart';
import 'package:voyager/domain/todo/todo_recurring_completion.dart';
import 'package:voyager/domain/services/recurrence_engine.dart';
import 'package:voyager/domain/todo/todo_task_sorting.dart';
import 'package:voyager/domain/services/calendar_recurrence_editing.dart';
import 'package:voyager/core/widgets/context_menu.dart';
import 'package:voyager/core/widgets/glass_button.dart';
import 'package:voyager/core/widgets/scope_switcher.dart';
import 'package:voyager/core/widgets/voyager_scroll_view.dart';
import 'package:voyager/core/widgets/voyager_toast.dart';
import 'package:voyager/domain/models/calendar_models.dart';
import 'package:voyager/domain/models/enums.dart';
import 'package:voyager/domain/models/settings_models.dart';
import 'package:voyager/domain/models/todo_models.dart';
import 'package:voyager/core/widgets/contextual_popover.dart';
import 'package:voyager/features/calendar/calendar_edit_draft.dart';
import 'package:voyager/features/calendar/calendar_event_panel.dart';
import 'package:voyager/features/calendar/calendar_grid.dart';
import 'package:voyager/features/calendar/calendar_keyboard_shortcuts.dart';
import 'package:voyager/features/calendar/calendar_day_grid.dart';
import 'package:voyager/features/calendar/calendar_event_delete.dart';
import 'package:voyager/features/calendar/calendar_event_done.dart';
import 'package:voyager/features/calendar/calendar_import_dialog.dart';
import 'package:voyager/features/calendar/calendar_list_actions.dart';
import 'package:voyager/features/calendar/calendar_manage_sheet.dart';
import 'package:voyager/features/calendar/calendar_todo_panel.dart';
import 'package:voyager/features/calendar/calendar_week_morph_entries.dart';
import 'package:voyager/features/hotkeys/quick_capture.dart';
import 'package:voyager/features/shell/reveal_request.dart';
import 'package:voyager/features/shell/shell_page_transition.dart';
import 'package:voyager/features/todo/todo_list_actions.dart';

/// Width of the toolbar slot the calendar scope switcher sits in.
///
/// The switcher has no right edge to lean on the way Journal's and
/// Todo's headers do — it sits inline between Go-to-today and the
/// toolbar's [Spacer]. A constant slot is what keeps the Manage gear at
/// the same x whichever calendar is open, at the cost of a gap after
/// short names. 'All calendars' measures 93px in the trigger's own
/// style, so the whole closed trigger is ~125px; the rest is headroom
/// for user-named calendars. Anything longer ellipsises in place.
const double _calendarScopeSlotWidth = 170;

/// The phone toolbar's icon buttons: a 36 box, a little under the compact
/// density's 40, so the picker, its two icons and today's date share a line.
/// Under the 48 of BUG-656 / BUG-439 by choice: a smaller target for one row.
const _compactToolbarIcon = BoxConstraints.tightFor(width: 36, height: 36);

/// The largest text the toolbar's fixed-height controls hold.
const double _maxToolbarTextScale = 1.3;

/// Shared [DateFormat] instance — avoids repeated allocation on every build.
final _mmmmFormat = DateFormat.MMMM();
final _todayFormat = DateFormat.MMMEd();

/// What `.when(skipLoadingOnReload: true)` would draw from [value], as a value
/// that holds still while a reload is in flight.
///
/// Watched through a select, the page rebuilds when the fresh value lands but
/// not also when the reload starts — and a rebuild here is every grid cell.
AsyncValue<T> _heldThroughReload<T>(AsyncValue<T> value) =>
    value.isLoading && value.hasValue && !value.hasError
    ? AsyncData(value.requireValue)
    : value;

/// The part of the calendar list the page draws — each calendar's id, name and
/// colour, in order.
///
/// Watched through a select, so a write that changes none of those (an "Also
/// show" edit in the manage dialog) does not rebuild the page and, with it,
/// every grid cell.
class _DrawnCalendars {
  const _DrawnCalendars(this.calendars);

  final List<Calendar> calendars;

  List<(String, String, int?)> get _drawn => [
    for (final calendar in calendars)
      (calendar.id, calendar.name, calendar.colorValue),
  ];

  @override
  bool operator ==(Object other) =>
      other is _DrawnCalendars && listEquals(other._drawn, _drawn);

  @override
  int get hashCode => Object.hashAll(_drawn);
}

enum _CalendarSidebarKind { none, event, todo }

/// Whether an event editor has been built yet this run — for real, or by
/// [_EventPanelWarmup].
bool _eventPanelBuilt = false;

class CalendarPage extends ConsumerStatefulWidget {
  const CalendarPage({super.key});

  @override
  ConsumerState<CalendarPage> createState() => _CalendarPageState();
}

class _CalendarPageState extends ConsumerState<CalendarPage>
    with TickerProviderStateMixin {
  CalendarViewMode _mode = CalendarViewMode.month;
  DateTime _focused = DateTime.now();
  DateTime? _dayViewDate;

  /// Selected calendar to view; `null` means every calendar is shown (the
  /// "all calendars" toggle is on). Starts on the built-in calendar until the
  /// saved view is restored.
  String? _selectedCalendarId = legacyCalendarId;

  /// Last specific (non-null) calendar selected. Restored when the "all
  /// calendars" toggle is turned back off, and used as the calendar
  /// dropdown's displayed selection while all calendars are showing.
  String _lastSpecificCalendarId = legacyCalendarId;

  /// Whether the saved calendar view has been restored yet. Settings may still
  /// be loading when [initState] runs, so the first build that has them gets a
  /// second chance at it — see [_applySavedCalendarPreferences].
  bool _appliedSavedCalendarView = false;

  /// The default calendar the saved view was applied with, and whether the
  /// user has picked a view here since — see [_followChangedDefaultCalendar].
  String? _appliedDefaultCalendarId;
  bool _userChoseView = false;

  _CalendarSidebarKind _sidebarKind = _CalendarSidebarKind.none;
  CalendarEvent? _sidebarEvent;

  /// The day the open event panel was launched from.
  ///
  /// A recurring event is one row shown on many days; this is what the save
  /// path resolves the edited occurrence from, so "this event only" splits off
  /// the instance the user actually clicked.
  DateTime? _sidebarOccurrenceDay;

  /// The event or to-do editor open over the page, if any: inside its route,
  /// so [_closeOpenPopup] can close it.
  BuildContext? _popupContext;

  /// Counts editors opened, so one closing doesn't reset the sidebar state of
  /// another opened since.
  int _popupGeneration = 0;

  /// The latest event editor's save, which [_closeOpenPopup] waits out.
  Future<void>? _eventSave;

  /// Last pointer-down position (global screen coordinates).
  /// Used to anchor day/slot-tap popups near the cursor.
  Offset? _lastPointerDown;

  /// Coordinates multi-day animation sync and records the tapped event
  /// widget's global rect for popup anchoring.
  final _eventTapState = CalendarEventTapState();

  final _calendarAreaKey = GlobalKey();

  /// The toolbar's "Add event" button, which the calendar hotkey's new event
  /// is anchored to as well.
  final _addEventButtonKey = GlobalKey();

  late final AnimationController _zoomController;
  late final ScrollController _weekTimelineScrollController;
  double _weekTimelineScrollOffset = calendarWeekDefaultScrollOffset();
  Matrix4Tween? _yearMatrixTween;
  bool _isZooming = false;
  // true when the animation is playing in the month→year direction.
  bool _morphReverse = false;

  // Morph state — populated just before the animation starts.
  List<Rect>? _morphSourceRects;
  List<Rect>? _morphDestRects;
  DateTime? _morphMonth;
  // Tile bounds (area-local) and area size captured at tap time — used to
  // position the morphing card background and month title overlay.
  Rect? _morphTileRect;
  Size? _morphAreaSize;
  // Snapshot taken at animation start so provider rebuilds don't interrupt ticks.
  List<CalendarEvent>? _morphEvents;
  List<CalendarDayIndicator>? _morphIndicators;
  List<CalendarTodoMarker>? _morphTodos;
  List<CalendarEvent> _latestEvents = const [];
  List<CalendarDayIndicator> _latestIndicators = const [];
  List<CalendarTodoMarker> _latestTodos = const [];
  int _morphGeneration = 0;
  AnimationStatusListener? _morphStatusListener;

  // Pre-computed morph geometry — populated on the first [LayoutBuilder] pass
  // (year or month view) and refreshed on resize. All tap handlers read from
  // here; no render-object measurement at animation time.
  CalendarLayoutCache? _layoutCache;

  /// Where the year grid is scrolled to, on a screen too small to show all
  /// twelve months; 0 wherever they fit.
  double _yearScrollOffset = 0;

  /// Scrolls the whole page where the calendar can't get its minimum height.
  final _pageScrollController = ScrollController();

  // Month ↔ week morph state.
  late final AnimationController _weekMorphController;

  bool _isWeekMorphing = false;
  bool _weekMorphForward = true;
  int _weekMorphWeekRow = 0;
  DateTime? _weekMorphAnchor;
  DateTime? _lastViewedMonth;
  DateTime? _lastViewedWeekStart;
  int _weekMorphGeneration = 0;
  AnimationStatusListener? _weekMorphStatusListener;
  List<CalendarEvent>? _weekMorphEvents;
  List<CalendarDayIndicator>? _weekMorphIndicators;
  List<CalendarTodoMarker>? _weekMorphTodos;
  // Set for the build that hands a month→week morph off to the live week
  // view, whose entries the morph already brought on screen — so they don't
  // fade in a second time.
  bool _skipWeekEntryFade = false;

  // Wide enough for the widest row 2 can get — a multi-day date range, a time
  // range, and the pinned repeat and bell buttons — without the pills having
  // to scroll. Guarded by recurrence_panel_layout_test.dart.
  static const _eventPopupWidth = 384.0;
  static const _baseZoomDuration = Duration(milliseconds: 600);
  static const _baseWeekMorphDuration = Duration(milliseconds: 600);
  static const _baseChainedMorphDuration = Duration(milliseconds: 400);
  static const _calendarAnimationSlowFactor = 10;

  Duration get _zoomDuration => _scaledMorphDuration(_baseZoomDuration);
  Duration get _weekMorphDuration =>
      _scaledMorphDuration(_baseWeekMorphDuration);
  Duration get _chainedMorphDuration =>
      _scaledMorphDuration(_baseChainedMorphDuration);

  Duration _scaledMorphDuration(Duration base) {
    if (!ref.read(devSettingsProvider).slowCalendarAnimations) return base;
    return Duration(
      milliseconds: base.inMilliseconds * _calendarAnimationSlowFactor,
    );
  }

  void _syncMorphAnimationDurations() {
    _zoomController.duration = _zoomDuration;
    _weekMorphController.duration = _weekMorphDuration;
  }

  bool _isChainedWeekToYear = false;
  bool _isChainedYearToWeek = false;

  /// Whether this branch is the one on screen — see the todo markers read in
  /// [build]. Listened to rather than read with [TickerMode.valuesOf], which
  /// would rebuild the whole page, grid included, every time the branch is
  /// switched to or away from.
  ValueListenable<TickerModeData>? _tickerMode;

  /// The todo markers changed while this branch was off screen.
  bool _todoMarkersStale = false;

  void _onTickerModeChanged() {
    if (_tickerMode!.value.enabled && _todoMarkersStale) {
      _todoMarkersStale = false;
      setState(() {});
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tickerMode = TickerMode.getValuesNotifier(context);
    if (tickerMode != _tickerMode) {
      _tickerMode?.removeListener(_onTickerModeChanged);
      _tickerMode = tickerMode..addListener(_onTickerModeChanged);
    }
  }

  @override
  void initState() {
    super.initState();
    _zoomController = AnimationController(vsync: this, duration: _zoomDuration);
    _weekMorphController = AnimationController(
      vsync: this,
      duration: _weekMorphDuration,
    );
    final maxWeekScroll = calendarWeekTimelineScrollContentHeight();
    _weekTimelineScrollOffset = calendarWeekDefaultScrollOffset().clamp(
      0.0,
      maxWeekScroll,
    );
    _weekTimelineScrollController = ScrollController(
      initialScrollOffset: _weekTimelineScrollOffset,
    );
    _weekTimelineScrollController.addListener(_onWeekTimelineScrolled);
    final now = DateTime.now();
    _lastViewedMonth = DateTime(now.year, now.month, 1);
    _restoreSavedCalendarView(
      ref.read(settingsProvider).valueOrNull,
      ref.read(calendarsProvider).valueOrNull,
    );
    _ensureDefaultCalendar();
    // Edits a killed process left unsaved, ready for the event they belong
    // to (BUG-623).
    if (isAndroid) {
      unawaited(
        loadCalendarEditDraft(
          ProviderScope.containerOf(context, listen: false),
        ),
      );
    }
  }

  /// Reopens the default calendar if one is set, otherwise the calendar the
  /// page was last left on, all-calendars included.
  ///
  /// Both facts are restored, not one or the other: the all-view still needs
  /// the concrete calendar, since that is where a new event is filed.
  void _restoreSavedCalendarView(
    AppSettings? settings,
    List<Calendar>? calendars,
  ) {
    // Only the loaded calendars can say whether a saved id is still live.
    if (settings == null || calendars == null) return;
    final defaultId = settings.defaultCalendarId;
    if (defaultId != null) {
      // A deleted default keeps its id, so restoring the calendar from the
      // trash brings the setting back; until then the page opens as if there
      // were none.
      if (calendars.any((c) => c.id == defaultId)) {
        // A default replaces the whole "reopen where you left off" restore,
        // as the To-Do and Journal defaults do.
        _appliedSavedCalendarView = true;
        _appliedDefaultCalendarId = defaultId;
        _lastSpecificCalendarId = defaultId;
        _selectedCalendarId = defaultId;
        return;
      }
    }
    _appliedSavedCalendarView = true;
    final savedId = settings.lastViewedCalendarId;
    if (savedId != null) _lastSpecificCalendarId = savedId;
    // The saved calendar, or the built-in one it starts on, may since have
    // been deleted.
    if (calendars.isNotEmpty &&
        !calendars.any((c) => c.id == _lastSpecificCalendarId)) {
      _lastSpecificCalendarId =
          defaultCalendarIdFor(calendars, settings) ?? legacyCalendarId;
    }
    _selectedCalendarId = settings.calendarShowAllCalendars
        ? null
        : _lastSpecificCalendarId;
  }

  /// The [initState] restore, retried on the first build that actually has
  /// settings — `ref.read` returns null while the provider is still loading,
  /// which is the normal case on a cold start.
  void _applySavedCalendarPreferences(
    AppSettings? settings,
    List<Calendar>? calendars,
  ) {
    if (settings == null) return;
    final before = _selectedCalendarId;
    if (_appliedSavedCalendarView) {
      _followChangedDefaultCalendar(settings, calendars);
    } else {
      _restoreSavedCalendarView(settings, calendars);
    }
    // This build already watched the events of the calendar it started on.
    if (_selectedCalendarId != before) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    }
  }

  /// Opens into a default calendar that arrived after the saved view was
  /// applied — the pull of a cold sign-in, or another device setting one — as
  /// long as the user hasn't chosen a view here since (BUG-611).
  void _followChangedDefaultCalendar(
    AppSettings settings,
    List<Calendar>? calendars,
  ) {
    final defaultId = settings.defaultCalendarId;
    if (_userChoseView ||
        defaultId == null ||
        defaultId == _appliedDefaultCalendarId ||
        // The user is already working here.
        _sidebarKind != _CalendarSidebarKind.none ||
        _isZooming ||
        _isWeekMorphing) {
      return;
    }
    // The pull can write the setting before the calendar itself; wait for a
    // later build that has it.
    if (calendars == null || !calendars.any((c) => c.id == defaultId)) return;
    _appliedDefaultCalendarId = defaultId;
    _lastSpecificCalendarId = defaultId;
    _selectedCalendarId = defaultId;
  }

  Future<void> _persistCalendarView() async {
    final settingsRepo = ref.read(settingsRepositoryProvider);
    final settingsNotifier = ref.read(settingsProvider.notifier);
    final settings = await settingsRepo.getSettings();
    final showAll = _selectedCalendarId == null;
    if (settings.lastViewedCalendarId == _lastSpecificCalendarId &&
        settings.calendarShowAllCalendars == showAll) {
      return;
    }
    await settingsNotifier.saveSettings(
      settings.copyWith(
        lastViewedCalendarId: _lastSpecificCalendarId,
        calendarShowAllCalendars: showAll,
      ),
    );
  }

  /// Lazily creates the built-in calendar for fresh installs (schema
  /// migrations backfill it for existing databases, but a brand-new database
  /// never runs the migration ladder).
  ///
  /// Only when there is no calendar at all: making it next to the others
  /// would bring back a "Calendar" the user deleted.
  Future<void> _ensureDefaultCalendar() async {
    final repo = ref.read(calendarRepositoryProvider);
    final calendars = await repo.listCalendars();
    if (calendars.isNotEmpty) return;
    final now = utcNow();
    final settings =
        ref.read(settingsProvider).valueOrNull ?? const AppSettings();
    final defaultCalendar = Calendar(
      id: legacyCalendarId,
      name: 'Calendar',
      colorValue: settings.accentColor,
      createdAt: now,
      updatedAt: now,
    );
    // Not announced to sync: on a new device this runs before the startup
    // pull, and the upload would replace a default renamed elsewhere. The pull
    // still brings that one down (its version beats this v0), and an edit here
    // uploads it as usual.
    await repo.upsertCalendar(defaultCalendar, recordLocalActivity: false);
    if (mounted) ref.invalidate(calendarsProvider);
  }

  void _disposeMorphListener() {
    if (_morphStatusListener != null) {
      _zoomController.removeStatusListener(_morphStatusListener!);
      _morphStatusListener = null;
    }
  }

  /// Invalidates in-flight morph callbacks and resets the shared controller.
  int _prepareMorphSession() {
    _morphGeneration++;
    _disposeMorphListener();
    _zoomController
      ..stop()
      ..reset();
    return _morphGeneration;
  }

  void _abortMorphAnimation() {
    _isChainedWeekToYear = false;
    _isChainedYearToWeek = false;
    _weekMorphController.duration = _weekMorphDuration;
    _zoomController.duration = _zoomDuration;
    _prepareMorphSession();
    _prepareWeekMorphSession();
  }

  void _disposeWeekMorphListener() {
    if (_weekMorphStatusListener != null) {
      _weekMorphController.removeStatusListener(_weekMorphStatusListener!);
      _weekMorphStatusListener = null;
    }
  }

  int _prepareWeekMorphSession({bool resetValue = true}) {
    _weekMorphGeneration++;
    _disposeWeekMorphListener();
    _weekMorphController.stop();
    if (resetValue) {
      _weekMorphController.value = 0;
    }
    return _weekMorphGeneration;
  }

  void _clearWeekMorphCache() {
    _weekMorphEvents = null;
    _weekMorphIndicators = null;
    _weekMorphTodos = null;
    _weekMorphAnchor = null;
  }

  /// Month grid to restore when leaving week view.
  DateTime _monthTargetForWeekReturn(bool weekStartsMonday) {
    return calendarMonthTargetForWeekReturn(
      lastViewedMonth: _lastViewedMonth,
      focusedWeekDate: _focused,
      weekStartsMonday: weekStartsMonday,
    );
  }

  void _rememberViewedMonth(DateTime month) {
    _lastViewedMonth = DateTime(month.year, month.month, 1);
  }

  void _rememberViewedWeek(DateTime date, bool weekStartsMonday) {
    final start = _weekStart(date, weekStartsMonday);
    _lastViewedWeekStart = DateTime(start.year, start.month, start.day);
  }

  /// Month to open when zooming from year view via the segment control.
  DateTime _monthTargetForYear(int year) {
    final saved = _lastViewedMonth;
    if (saved != null && saved.year == year) {
      return saved;
    }
    final now = DateTime.now();
    if (year == now.year) {
      return DateTime(year, now.month, 1);
    }
    return DateTime(year, 1, 1);
  }

  void _startWeekMorphAnimation({
    required int generation,
    required bool reverse,
    required VoidCallback onComplete,
  }) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || generation != _weekMorphGeneration) return;

      _disposeWeekMorphListener();
      void onStatus(AnimationStatus status) {
        final done = reverse
            ? status == AnimationStatus.dismissed
            : status == AnimationStatus.completed;
        if (!done) return;
        if (generation != _weekMorphGeneration) return;
        _disposeWeekMorphListener();
        if (!mounted) return;
        onComplete();
      }

      _weekMorphStatusListener = onStatus;
      _weekMorphController.addStatusListener(_weekMorphStatusListener!);
      if (reverse) {
        _weekMorphController
          ..value = 1.0
          ..reverse(from: 1.0);
      } else {
        _weekMorphController.forward(from: 0);
      }
    });
  }

  void _clearMorphCache() {
    _morphSourceRects = null;
    _morphDestRects = null;
    _morphMonth = null;
    _morphTileRect = null;
    _morphAreaSize = null;
    _morphEvents = null;
    _morphIndicators = null;
    _morphTodos = null;
  }

  /// Recomputes [_layoutCache] when [areaSize] changes.
  ///
  /// Called from the calendar [LayoutBuilder] on the first layout pass (and on
  /// resize). Pure math — no widget mounting, no frame waits, no render-object
  /// reads. Safe to call synchronously from layout and tap handlers.
  void _refreshLayoutCache(Size areaSize) {
    if (_layoutCache?.areaSize == areaSize) return;

    final (compact, full) = _weekdayMorphStyles(context);
    final (yearName, monthTitle) = _titleMorphStyles(context);
    final weekdayStyle = calendarWeekdayLabelStyle(
      context,
      fontSize: calendarWeekWeekdayFontSize,
    );
    _layoutCache = CalendarLayoutCache.compute(
      areaSize: areaSize,
      yearTileNameStyle: yearName,
      compactWeekdayStyle: compact,
      fullTitleStyle: monthTitle,
      fullWeekdayStyle: full,
      weekWeekdayStyle: weekdayStyle,
    );
    // Year's toolbar can take a line more than Month's, so the area the zoom
    // out was scrolled for shrinks as it ends.
    if (_mode == CalendarViewMode.year) {
      _yearScrollOffset = _layoutCache!.yearScrollShowing(
        _monthTargetForYear(_focused.year).month,
        _yearScrollOffset,
      );
    }
  }

  void _startMorphAnimation({
    required int generation,
    required VoidCallback onComplete,
  }) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || generation != _morphGeneration) return;

      _disposeMorphListener();
      _morphStatusListener = (status) {
        if (status != AnimationStatus.completed) return;
        if (generation != _morphGeneration) return;
        _disposeMorphListener();
        if (!mounted) return;
        onComplete();
      };
      _zoomController.addStatusListener(_morphStatusListener!);
      _zoomController
        ..stop()
        ..reset()
        ..forward(from: 0);
    });
  }

  /// Cursor-based anchor rect for day/slot taps (global screen coordinates).
  Rect _cursorAnchorRect() {
    final p = _lastPointerDown;
    if (p != null) return Rect.fromCenter(center: p, width: 1, height: 1);
    return _calendarAreaCentreRect();
  }

  /// Opens the add/edit event popup.
  ///
  /// - For event taps: [anchorRect] is null; the popup is anchored to the
  ///   tapped widget's rect recorded in [_eventTapState].
  /// - For day/slot taps: [anchorRect] is null and [event] is null; the popup
  ///   uses the last cursor position.
  /// - For the toolbar "Add event" button: [anchorRect] is supplied explicitly.
  void _openEventSidebar({
    CalendarEvent? event,
    DateTime? day,
    bool focusTitle = true,
    Rect? anchorRect,
    bool timedByDefault = false,
    CalendarEventDraft? draft,
  }) {
    final Rect rect;
    if (anchorRect != null) {
      rect = anchorRect;
    } else if (event != null) {
      // Use the widget rect captured by CalendarInteractiveEventTap.
      rect = _eventTapState.tapAnchorRect ?? _cursorAnchorRect();
    } else {
      rect = _cursorAnchorRect();
    }
    setState(() {
      _sidebarKind = _CalendarSidebarKind.event;
      _sidebarEvent = event;
    });
    _showEventPopup(
      rect: rect,
      event: event,
      date: day ?? _focused,
      // On a phone focus means the keyboard, over an event opened to look at.
      focusTitle: focusTitle && (event == null || !isAndroid),
      timedByDefault: timedByDefault,
      draft: draft,
    );
  }

  Future<void> _showEventPopup({
    required Rect rect,
    CalendarEvent? event,
    required DateTime date,
    bool focusTitle = true,
    bool timedByDefault = false,
    CalendarEventDraft? draft,
  }) async {
    final occurrenceDay = event == null
        ? DateUtils.dateOnly(date)
        : (calendarOccurrenceStartOn(event, date) ??
              DateUtils.dateOnly(event.start.toLocal()));
    _sidebarOccurrenceDay = occurrenceDay;
    final generation = ++_popupGeneration;
    _eventPanelBuilt = true;
    final settings =
        ref.read(settingsProvider).valueOrNull ?? const AppSettings();
    final calendars = ref.read(calendarsProvider).valueOrNull ?? const [];
    final initialCalendarId =
        event?.calendarId ??
        _selectedCalendarId ??
        defaultCalendarIdFor(calendars, settings) ??
        legacyCalendarId;

    // Always pass an accent color so the popup gets a border.  For existing events use
    // the event color; for new events use the target calendar's color, so the
    // border matches the color the panel itself will default to.
    final accentColor = event != null
        ? paletteColor(event.colorValue, context)
        : Color(
            calendars
                    .where((c) => c.id == initialCalendarId)
                    .firstOrNull
                    ?.colorValue ??
                settings.accentColor,
          );

    // Captured now: the panel hands its draft back from dispose.
    final container = ProviderScope.containerOf(context, listen: false);
    // A new event shares the floater's draft, unless it opened blank beside
    // one left waiting, which its first keystroke would overwrite.
    final sharesDraft =
        event == null &&
        (draft != null || container.read(calendarCaptureDraftProvider) == null);
    // A new event written while the app was away, until it is saved for real.
    String? backgroundSavedId;
    await showContextualPopoverAt(
      context: context,
      targetRect: rect,
      width: _eventPopupWidth,
      accentColor: accentColor,
      builder: (ctx) => _popupContextFor(
        ctx,
        CalendarEventPanel(
          key: ValueKey(event?.id ?? 'new-${date.millisecondsSinceEpoch}'),
          // A repeating event is one row drawn on many days; the panel shows the
          // occurrence that was clicked rather than the series anchor, so opening
          // the March instance of a weekly event does not read "January".
          event: event == null ? null : occurrenceView(event, occurrenceDay),
          initialDate: date,
          calendars: calendars,
          initialCalendarId: initialCalendarId,
          focusTitleOnOpen: focusTitle,
          initialIsFullDay: !timedByDefault,
          draft: draft,
          onDraft: sharesDraft
              ? (d) => storeCalendarCaptureDraft(container, d)
              : null,
          onBackgrounded: event == null && isAndroid
              ? (data) {
                  backgroundSavedId = data['id'] as String;
                  unawaited(_writeNewEvent(container, data));
                }
              : null,
          onSave: (data) {
            backgroundSavedId = null;
            // Close popup first so the user sees immediate feedback, then
            // persist asynchronously.
            if (Navigator.of(ctx).canPop()) Navigator.of(ctx).pop();
            _eventSave = _saveSidebarEvent(data);
          },
          onCancel: () {
            if (Navigator.of(ctx).canPop()) Navigator.of(ctx).pop();
          },
          onToggleDone: event == null
              ? null
              : () => _toggleEventDone(event, occurrenceDay),
        ),
      ),
    );
    // Popup closed for any reason (save, cancel, barrier tap).
    if (mounted && generation == _popupGeneration) _resetSidebar();
    // Closed without a save: the copy written in the background goes too.
    if (backgroundSavedId case final id?) {
      await _newEventWrites;
      await container.read(calendarRepositoryProvider).softDeleteEvent(id);
      container.invalidate(calendarEventsProvider);
    }
  }

  /// The last [_writeNewEvent], which the next one waits for.
  Future<void> _newEventWrites = Future.value();

  /// Writes a new event from its panel's payload, over the row the panel
  /// already wrote if the app went to the background meanwhile (BUG-610).
  Future<void> _writeNewEvent(
    ProviderContainer container,
    Map<String, dynamic> data,
  ) {
    return _newEventWrites = _newEventWrites.catchError((_) {}).then((_) async {
      final repo = container.read(calendarRepositoryProvider);
      final row = newCalendarEventFromPanel(data);
      final written = await repo.getEvent(row.id);
      await repo.upsertEvent(
        written == null
            ? row
            : written.copyWith(
                calendarId: row.calendarId,
                title: row.title,
                start: row.start,
                end: row.end,
                isFullDay: row.isFullDay,
                colorValue: row.colorValue,
                notes: row.notes,
                recurrence: row.recurrence,
              ),
      );
      container.invalidate(calendarEventsProvider);
    });
  }

  /// Records [ctx] as the open editor's, for [_closeOpenPopup].
  ///
  /// Scrolls, for a panel taller than the room above a phone's keyboard
  /// (BUG-605).
  Widget _popupContextFor(BuildContext ctx, Widget panel) {
    _popupContext = ctx;
    return VoyagerScrollView(child: panel);
  }

  /// Closes the editor open over the page, if any, as a click outside it
  /// would: an event's valid edits are saved.
  ///
  /// Returns once that save is done, its repeating-event prompt answered
  /// included, so nothing it shows lands over the next editor.
  Future<void> _closeOpenPopup() async {
    final popup = _popupContext;
    if (popup == null || !popup.mounted) return;
    final route = ModalRoute.of(popup);
    // Already on its way out: popping down to it would never find it.
    if (route == null || !route.isActive) return;
    final navigator = Navigator.of(popup);
    // Down to the editor itself, past a picker open over it.
    navigator.popUntil((r) => r == route);
    final before = _eventSave;
    await navigator.maybePop();
    final save = _eventSave;
    if (save != null && !identical(save, before)) await save;
  }

  Future<void> _openTodoSidebar(CalendarTodoMarker marker) async {
    final rect = _cursorAnchorRect();
    final tasks = await ref.read(allTodoTasksProvider.future);
    final matches = tasks.where((t) => t.id == marker.taskId);
    if (matches.isEmpty || !mounted) return;
    final task = matches.first;
    setState(() {
      _sidebarKind = _CalendarSidebarKind.todo;
      _sidebarEvent = null;
      _sidebarOccurrenceDay = null;
    });
    final generation = ++_popupGeneration;
    await _showTodoPopup(task: task, rect: rect);
    if (mounted && generation == _popupGeneration) _resetSidebar();
  }

  /// Re-reads the task lists a write touched.
  ///
  /// [allTodoTasksProvider] is an aggregate over the per-list family and reuses
  /// its cache, so invalidating it alone re-runs its body against the *stale*
  /// per-list values. The family member the write actually landed in has to be
  /// invalidated too, or the calendar and the todo page both keep drawing the
  /// pre-edit row.
  void _invalidateTodoProviders(Set<String> listIds) {
    for (final listId in listIds) {
      ref.invalidate(todoTasksProvider(listId));
    }
    ref.invalidate(allTodoTasksProvider);
    ref.invalidate(calendarTodoMarkersProvider);
  }

  /// Persists a task edited from the calendar popup.
  ///
  /// Rescheduling or moving a task is subject to the same two invariants the
  /// todo feature maintains, so it routes through the same helpers: the frozen
  /// recurrence anchor moves only on a manual reschedule (see
  /// [rescheduledRecurrenceAnchor]), and [sortOrder] has to be rebuilt so the
  /// task lands in its list's chronological run rather than staying where it
  /// was.
  Future<void> _saveTodoTask({
    required TodoTask before,
    required TodoTask after,
  }) async {
    final repo = ref.read(todoRepositoryProvider);
    final remoteSync = ref.read(remoteSyncServiceProvider);

    final rescheduled = after.dueDate != before.dueDate;
    var next = after;
    if (rescheduled) {
      next = next.copyWith(
        recurrenceAnchor: rescheduledRecurrenceAnchor(
          rule: next.recurrence,
          newDue: next.dueDate,
        ),
        clearRecurrenceAnchor: next.dueDate == null,
      );
    }

    final listMoved = next.listId != before.listId;
    final List<TodoTask> writes;
    if (listMoved) {
      final destActive = activeTopLevelTasks(await repo.listTasks(next.listId));
      writes = applyTaskListMove(next, destActive).tasks;
    } else if (rescheduled) {
      final active = activeTopLevelTasks(await repo.listTasks(next.listId));
      writes = applyDueDateChange(
        next,
        active,
        dueDate: next.dueDate,
        clearDueDate: next.dueDate == null,
      ).tasks;
    } else {
      writes = [next];
    }

    // The completion log is kept against disk, not the popup's snapshot: the
    // task may have been ticked elsewhere while the popup was open.
    final onDisk = await repo.getTask(next.id) ?? before;
    final edited = writes.where((t) => t.id == next.id).firstOrNull;
    if (listMoved) {
      final moved = edited ?? next;
      await saveTaskListMove(
        repo,
        remoteSync,
        task: moved,
        writes: [
          for (final t in writes)
            if (t.id != next.id) t,
          moved,
        ],
      );
    } else {
      await repo.upsertTasksBatch(writes);
      // The edited row carries title/notes changes, so it goes up on its own
      // to keep its char-ops; the rest of the batch is sort-order shuffling
      // only.
      if (edited != null) {
        // Background: a throw here skipped the cascade push and the repeating
        // task's roll-forward below, both of which are already owed.
        remoteSync.pushTodoTaskInBackground(edited);
      }
      await remoteSync.pushTodoTasksBatch(
        writes.where((t) => t.id != next.id).toList(),
      );
    }
    await recordTodoCompletionChange(
      repo: repo,
      sync: remoteSync,
      before: onDisk,
      after: next,
    );

    // Ticking a repeating task here means the same thing it means on the
    // To-Do page and in the inbox: it moves on to its next occurrence rather
    // than being finished. Run after the edit is on disk, so the roll-forward
    // re-reads whatever title, notes and due date were saved with the tick.
    if (!before.completed && next.completed && next.repeats) {
      final outcome = await completeTodoTask(
        repo: repo,
        sync: remoteSync,
        taskId: next.id,
      );
      if (outcome != null) _invalidateTodoProviders({outcome.listId});
    }
    _invalidateTodoProviders({before.listId, next.listId});
  }

  Future<void> _showTodoPopup({
    required TodoTask task,
    required Rect rect,
  }) async {
    if (!mounted) return;
    final lists = ref.read(todoListsProvider).valueOrNull ?? const [];
    final listColors = {for (final list in lists) list.id: list.colorValue};
    await showContextualPopoverAt(
      context: context,
      targetRect: rect,
      width: _eventPopupWidth,
      builder: (ctx) => _popupContextFor(
        ctx,
        CalendarTodoPanel(
          key: ValueKey(task.id),
          task: task,
          lists: lists,
          listColors: listColors,
          focusTitleOnOpen: true,
          onSave: (updatedTask) async {
            if (Navigator.of(ctx).canPop()) Navigator.of(ctx).pop();
            await _saveTodoTask(before: task, after: updatedTask);
          },
          onCancel: () {
            if (Navigator.of(ctx).canPop()) Navigator.of(ctx).pop();
          },
        ),
      ),
    );
  }

  void _openWeekSlotSidebar(DateTime day, DateTime time) {
    // The tap picked a half hour in the timeline; a new event seeded from it
    // has to start out timed or that choice is discarded on save.
    _openEventSidebar(day: time, timedByDefault: true);
  }

  void _handleEntryTap(CalendarDayEntry entry) {
    if (entry.isTodo) {
      _openTodoSidebar(entry.todo!);
      return;
    }
    _openEventSidebar(event: entry.event, day: entry.day);
  }

  void _resetSidebar() {
    setState(() {
      _sidebarKind = _CalendarSidebarKind.none;
      _sidebarEvent = null;
      _sidebarOccurrenceDay = null;
    });
  }

  Future<void> _saveSidebarEvent(Map<String, dynamic> result) async {
    // Resets only while this save's editor is still the latest: one opened
    // since — by a reveal, while this was still writing — keeps its state.
    final generation = _popupGeneration;
    void resetSidebar() {
      if (mounted && generation == _popupGeneration) _resetSidebar();
    }

    final occurrenceDay = _sidebarOccurrenceDay;
    final container = ProviderScope.containerOf(context, listen: false);
    final repo = ref.read(calendarRepositoryProvider);
    // Re-read: the row may have been marked done from the open panel, and
    // rebuilding from the copy the panel opened with would undo that. A
    // toggle still being written is waited for, or the read would miss it.
    final opened = _sidebarEvent;
    await _doneToggles;
    final event = opened == null
        ? null
        : await repo.getEvent(opened.id) ?? opened;
    // Deleted on another device while the panel was open: saving onto the
    // deleted row would drop the edit without a word.
    if (event != null && event.isDeleted) {
      if (!mounted) return;
      showVoyagerToast(
        context,
        message:
            'This event was deleted on another device, so the edit '
            "wasn't saved",
      );
      resetSidebar();
      return;
    }
    // The panel was handed an occurrence view, so its start/end are expressed
    // at [occurrenceDay], not at the series anchor. The scope decides whether
    // they stay there or get mapped back.
    CalendarEvent? atOccurrence(CalendarEvent? e) => e == null
        ? null
        : occurrenceDay == null
        ? e
        : occurrenceView(e, occurrenceDay);
    // Only the fields changed in the panel are applied, over the row as it is
    // now: one another device changed while the panel was open keeps that
    // change instead of being reverted to the copy the panel opened with
    // (BUG-233).
    final base = atOccurrence(opened);
    final current = atOccurrence(event);
    T pick<T>(T mine, T Function(CalendarEvent e) field) =>
        base == null || current == null || !_sameValue(mine, field(base))
        ? mine
        : field(current);
    // Start, end and all-day move together: picked one by one, an end changed
    // here over a start another device moved could land before it.
    final timeFrom =
        base != null &&
            _sameValue(result['start'], base.start) &&
            _sameValue(result['end'], base.end) &&
            _sameValue(result['isFullDay'], base.isFullDay)
        ? current
        : null;
    // An existing row is rebuilt with copyWith, never with the constructor: it
    // is the only thing that bumps [version], and the constructor would reset
    // it to 0 — losing every later conflict adjudication for this event — as
    // well as silently dropping [deletedAt].
    final edited = event == null
        ? newCalendarEventFromPanel(result)
        : carryDoneAcrossRepeatChange(
            event,
            occurrenceDay ?? event.start,
            event.copyWith(
              calendarId: pick(
                result['calendarId'] as String? ?? event.calendarId,
                (e) => e.calendarId,
              ),
              title: pick(result['title'] as String, (e) => e.title),
              start: timeFrom?.start ?? result['start'] as DateTime,
              end: timeFrom?.end ?? result['end'] as DateTime,
              isFullDay: timeFrom?.isFullDay ?? result['isFullDay'] as bool,
              colorValue: pick(
                result['colorValue'] as int,
                (e) => e.colorValue,
              ),
              notes: pick(result['notes'] as String, (e) => e.notes),
              recurrence: pick(
                result['recurrence'] as RecurrenceRule? ?? RecurrenceRule.none,
                (e) => e.recurrence,
              ),
            ),
          );

    // Closing the popup by clicking away saves too, so without this an event
    // the user only opened to look at would be rewritten, re-pushed to
    // Firestore and re-dated on every glance — and a repeating one would pop
    // the scope prompt on top of that.
    if (event != null &&
        !_eventContentChanged(
          occurrenceDay == null ? event : occurrenceView(event, occurrenceDay),
          edited,
        )) {
      resetSidebar();
      return;
    }

    // One row, no prompt: a new event, a one-off, or a row that is already a
    // single detached occurrence.
    if (event == null ||
        !event.recurrence.repeats ||
        event.isRecurrenceOverride ||
        occurrenceDay == null) {
      if (event == null) {
        await _writeNewEvent(container, result);
      } else {
        await repo.upsertEvent(edited);
        ref.invalidate(calendarEventsProvider);
      }
      ref.read(appSoundsProvider).play(AppSound.saved);
      resetSidebar();
      return;
    }

    if (!mounted) return;
    final scope = await showRecurrenceScopeDialog(
      context,
      title: 'Change repeating event?',
      isDelete: false,
    );
    if (scope == null || !mounted) {
      resetSidebar();
      return;
    }

    final resolved = scope == RecurrenceEditScope.allEvents
        ? rebaseToAnchor(edited, event, occurrenceDay)
        : edited;
    final writes = editRecurringEvent(
      master: event,
      edited: resolved,
      occurrenceDate: occurrenceDay,
      scope: scope,
      newId: newId,
    );
    for (final row in writes.upserts) {
      await repo.upsertEvent(row);
    }
    for (final id in writes.softDeletes) {
      await repo.softDeleteEvent(id);
    }
    if (scope == RecurrenceEditScope.allEvents) {
      await _shiftOverridesOf(
        event,
        recurrenceRebaseShiftDays(edited, occurrenceDay),
      );
    }
    ref.invalidate(calendarEventsProvider);
    ref.read(appSoundsProvider).play(AppSound.saved);
    resetSidebar();
  }

  /// Slides every detached occurrence of [master] by [shiftDays].
  ///
  /// An override is pinned to a date in its parent's pattern, so moving the
  /// series with "all events" and leaving the overrides behind orphans each
  /// one: the master no longer excludes that day, and the series occurrence
  /// then draws on top of the override that was meant to replace it.
  Future<void> _shiftOverridesOf(CalendarEvent master, int shiftDays) async {
    if (shiftDays == 0) return;
    final repo = ref.read(calendarRepositoryProvider);
    for (final child in await repo.listEvents()) {
      final anchorDate = child.recurrenceDate;
      if (child.recurrenceParentId != master.id || anchorDate == null) continue;
      await repo.upsertEvent(
        child.copyWith(
          recurrenceDate: addDays(
            DateUtils.dateOnly(anchorDate.toLocal()),
            shiftDays,
          ),
          start: addDaysKeepingTime(child.start, shiftDays),
          end: addDaysKeepingTime(child.end, shiftDays),
        ),
      );
    }
  }

  /// Whether anything the user can type or pick differs between two events.
  ///
  /// Deliberately ignores [CalendarEvent.updatedAt] and [version]: [edited] is
  /// freshly minted on every save, so comparing those would report a change for
  /// an event nobody touched.
  // Instants, not `==`: a pulled event's times are UTC and the panel's local
  // (BUG-234), and `==` on DateTime also compares the zone flag.
  static bool _sameValue(Object? a, Object? b) =>
      a is DateTime && b is DateTime ? a.isAtSameMomentAs(b) : a == b;

  bool _eventContentChanged(CalendarEvent before, CalendarEvent after) =>
      before.title != after.title ||
      before.notes != after.notes ||
      !_sameValue(before.start, after.start) ||
      !_sameValue(before.end, after.end) ||
      before.isFullDay != after.isFullDay ||
      before.colorValue != after.colorValue ||
      before.calendarId != after.calendarId ||
      before.recurrence != after.recurrence;

  // ---------------------------------------------------------------------------
  // Right-click context menu for calendar entries (events + todos)
  // ---------------------------------------------------------------------------

  /// Builds the right-click menu shown on an event or todo in the week/month
  /// views. Events can change/reset colour and delete; todos (which take their
  /// colour from their parent list and have no per-task colour) only delete.
  List<ContextMenuItem> _buildEntryMenu(CalendarDayEntry entry) {
    if (entry.isTodo) {
      final marker = entry.todo!;
      return [
        ContextMenuItem(
          label: 'Delete',
          icon: PhosphorIconsRegular.trash,
          isDestructive: true,
          onTap: () => unawaited(_deleteTodoTask(marker)),
        ),
      ];
    }
    final event = entry.event!;
    final day = entry.day ?? _focused;
    final isDone = calendarEventDoneOn(event, day);
    return [
      ContextMenuItem(
        label: isDone ? 'Mark as not done' : 'Mark as done',
        icon: isDone
            ? PhosphorIconsRegular.circle
            : PhosphorIconsRegular.checkCircle,
        onTap: () => unawaited(_toggleEventDone(event, day)),
      ),
      ContextMenuItem(
        label: 'Change color',
        icon: PhosphorIconsRegular.palette,
        onTap: () => unawaited(_changeEventColor(event)),
      ),
      ContextMenuItem(
        label: 'Default color',
        icon: PhosphorIconsRegular.arrowCounterClockwise,
        onTap: () => unawaited(_resetEventColorToDefault(event)),
      ),
      ContextMenuItem(
        label: 'Delete',
        icon: PhosphorIconsRegular.trash,
        isDestructive: true,
        // [entry.day] and not the page's focused day: a repeating event is
        // one row drawn on many days, and the scope prompt resolves the
        // occurrence from whatever day it is handed. Without it every
        // "this event only" delete fell back to the series anchor and
        // dropped the first occurrence, whichever one was right-clicked.
        onTap: () => unawaited(_deleteEvent(event, day: entry.day)),
      ),
    ];
  }

  /// The colour an event reverts to on "Default color": its calendar's colour,
  /// falling back to the accent colour when that calendar has none.
  int _defaultColorForCalendar(String calendarId) {
    final calendars = ref.read(calendarsProvider).valueOrNull ?? const [];
    final settings = ref.read(settingsProvider).valueOrNull;
    final calendar = calendars.where((c) => c.id == calendarId).firstOrNull;
    return calendar?.colorValue ?? settings?.accentColor ?? 0xFF7C9EFF;
  }

  Future<void> _persistEventColor(CalendarEvent event, int colorValue) async {
    if (event.colorValue == colorValue) return;
    final updated = event.copyWith(colorValue: colorValue);
    await ref.read(calendarRepositoryProvider).upsertEvent(updated);
    ref.invalidate(calendarEventsProvider);
  }

  Future<void> _changeEventColor(CalendarEvent event) async {
    final palette = ref.read(colorPaletteProvider);
    final picked = await pickColorFromPalette(
      context,
      palette: palette,
      current: event.colorValue,
      title: 'Change color',
    );
    if (picked == null || !mounted) return;
    await _persistEventColor(event, picked);
  }

  Future<void> _resetEventColorToDefault(CalendarEvent event) async {
    await _persistEventColor(event, _defaultColorForCalendar(event.calendarId));
  }

  Future<void> _deleteEvent(CalendarEvent event, {DateTime? day}) async {
    // Captured while this widget is certainly mounted: the toast that offers
    // the undo outlives the row it deleted, and a `WidgetRef` would not.
    final container = ProviderScope.containerOf(context, listen: false);
    final overlay = Overlay.of(context, rootOverlay: true);
    await deleteCalendarEventInteractive(
      context: context,
      container: container,
      overlay: overlay,
      event: event,
      occurrenceDay: day ?? _focused,
      onConfirmed: () async => mounted,
    );
  }

  /// The latest done toggle, finished or not.
  ///
  /// Each toggle reads the row, flips it and writes it back, so two running at
  /// once — or a toggle and a save — would both read the same row and the
  /// second write would undo the first. Toggles queue behind this, and a save
  /// waits for it.
  Future<void> _doneToggles = Future.value();

  Future<void> _toggleEventDone(CalendarEvent event, DateTime day) {
    final container = ProviderScope.containerOf(context, listen: false);
    final toggle = _doneToggles.then(
      (_) => toggleCalendarEventDone(
        container: container,
        event: event,
        occurrenceDay: day,
      ),
    );
    // A toggle that failed must not hold up the ones queued after it.
    _doneToggles = toggle.catchError((Object _) {});
    return toggle;
  }

  Future<void> _deleteTodoTask(CalendarTodoMarker marker) async {
    // See [_deleteEvent] on why both are captured before the delete.
    final container = ProviderScope.containerOf(context, listen: false);
    final overlay = Overlay.of(context, rootOverlay: true);

    final title = marker.title?.trim();
    final confirmed = await showConfirmDialog(
      context,
      title: 'Delete task?',
      message: (title == null || title.isEmpty)
          ? 'This task will be moved to trash.'
          : '"$title" will be moved to trash.',
    );
    if (!confirmed || !mounted) return;
    final tasks = await ref.read(allTodoTasksProvider.future);
    final match = tasks.where((t) => t.id == marker.taskId).firstOrNull;
    if (match == null || !mounted) return;
    // Through the shared path rather than a lone `upsertTask` here: deleting a
    // task from the calendar has to take its subtasks and its images with it,
    // exactly as deleting it from the To-Do page does.
    final deletion = await softDeleteTaskWithSubtasks(container, match);
    if (!mounted) return;
    _invalidateTodoProviders({match.listId});

    showSoftDeleteUndoToast(
      overlay: overlay,
      message: deletedMessage(match.title, fallback: 'task'),
      restore: () async {
        await restoreTaskWithSubtasks(container, deletion);
        if (!mounted) return;
        _invalidateTodoProviders({match.listId});
      },
    );
  }

  Future<void> _openEditor({
    CalendarEvent? event,
    DateTime? day,
    Rect? anchorRect,
    CalendarEventDraft? draft,
  }) async {
    _openEventSidebar(
      event: event,
      day: day,
      anchorRect: anchorRect,
      draft: draft,
    );
  }

  /// The toolbar's "Add event", and the calendar hotkey's in-app path, which
  /// starts from the calendar floater's draft.
  void _addEvent({CalendarEventDraft? draft}) {
    final box =
        _addEventButtonKey.currentContext?.findRenderObject() as RenderBox?;
    _openEditor(
      draft: draft,
      day: _defaultNewEventDate(),
      // Not the cursor, which a hotkey press says nothing about.
      anchorRect: box == null
          ? _calendarAreaCentreRect()
          : box.localToGlobal(Offset.zero) & box.size,
    );
  }

  /// Date the toolbar's "Add event" button seeds a new event with.
  ///
  /// [_focused] is normalised per mode — the 1st in month view, January 1 in
  /// year view — so seeding straight from it silently dates a new event to a
  /// day the user never picked. Today is what they almost always mean, whenever
  /// it falls inside the period on screen.
  DateTime _defaultNewEventDate() {
    final now = DateTime.now();
    return switch (_mode) {
      CalendarViewMode.year =>
        _focused.year == now.year ? DateUtils.dateOnly(now) : _focused,
      CalendarViewMode.month =>
        _focused.year == now.year && _focused.month == now.month
            ? DateUtils.dateOnly(now)
            : _focused,
      CalendarViewMode.week => _focused,
    };
  }

  bool _isOnCurrentPeriod(bool weekStartsMonday) {
    final now = DateTime.now();
    if (_dayViewDate != null) {
      return calendarSameDay(_dayViewDate!, now);
    }
    return switch (_mode) {
      CalendarViewMode.week => calendarDateInWeek(
        now,
        _weekStart(_focused, weekStartsMonday),
      ),
      CalendarViewMode.month =>
        _focused.year == now.year && _focused.month == now.month,
      CalendarViewMode.year => _focused.year == now.year,
    };
  }

  String _goToTodayTooltip() {
    if (_dayViewDate != null) return 'Today';
    return switch (_mode) {
      CalendarViewMode.week => 'This week',
      CalendarViewMode.month => 'This month',
      CalendarViewMode.year => 'This year',
    };
  }

  void _goToToday({required bool weekStartsMonday}) {
    if (_isOnCurrentPeriod(weekStartsMonday)) return;
    _abortMorphAnimation();
    final now = DateTime.now();
    setState(() {
      _isZooming = false;
      _morphReverse = false;
      _clearMorphCache();
      _isWeekMorphing = false;
      _weekMorphForward = true;
      _clearWeekMorphCache();
      if (_dayViewDate != null) {
        _dayViewDate = DateTime(now.year, now.month, now.day);
        _focused = DateTime(now.year, now.month, 1);
        return;
      }
      _focused = switch (_mode) {
        CalendarViewMode.week => now,
        CalendarViewMode.month => DateTime(now.year, now.month, 1),
        CalendarViewMode.year => DateTime(now.year, 1, 1),
      };
      if (_mode == CalendarViewMode.month) {
        _rememberViewedMonth(_focused);
      } else if (_mode == CalendarViewMode.week) {
        _rememberViewedWeek(_focused, weekStartsMonday);
        // Today's month, not week-start month — a current week can begin in
        // the previous month without meaning we left this one.
        _rememberViewedMonth(DateTime(now.year, now.month, 1));
      }
    });
    if (_mode == CalendarViewMode.week) {
      _weekTimelineScrollOffset = calendarWeekDefaultScrollOffset();
      if (_weekTimelineScrollController.hasClients) {
        _weekTimelineScrollController.jumpTo(_weekTimelineScrollOffset);
      }
    }
  }

  /// Handles "Show in Calendar" from the notification popover: snaps the
  /// view to the event's month (switching to the all-view if the open
  /// calendar neither owns nor overlays it) and opens its edit sidebar.
  Future<void> _revealCalendarEvent(
    CalendarEvent event, {
    DateTime? day,
  }) async {
    // One editor at a time: one already open — revealed a moment ago, say —
    // is closed first, saving it against its own event before the state
    // below moves on to this one.
    await _closeOpenPopup();
    if (!mounted) return;
    // The occurrence the caller was looking at, not the series anchor: a
    // weekly event surfaced by the inbox for tonight must not open January.
    final target = day ?? event.start;
    final host = _selectedCalendarId;
    final shownHere =
        host == null ||
        host == event.calendarId ||
        visibleOverlayCalendarIds(
          host,
          ref.read(calendarsProvider).valueOrNull ?? const [],
        ).contains(event.calendarId);
    _abortMorphAnimation();
    setState(() {
      _isZooming = false;
      _morphReverse = false;
      _clearMorphCache();
      _isWeekMorphing = false;
      _weekMorphForward = true;
      _clearWeekMorphCache();
      _userChoseView = true;
      if (!shownHere) _selectedCalendarId = null;
      _dayViewDate = null;
      _mode = CalendarViewMode.month;
      _focused = DateTime(target.year, target.month, 1);
      _rememberViewedMonth(_focused);
      // Set here rather than by [_openEventSidebar] after the frame, whose
      // setState rebuilt the whole page a second time, in the frame after
      // this one, as the branch switch got under way.
      _sidebarKind = _CalendarSidebarKind.event;
      _sidebarEvent = event;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // Once the page has arrived: opened as it crossfades in, the popup
      // grows under the departing page's fade.
      await shellBranchSwitchSettled();
      if (!mounted) return;
      // Anchored explicitly: left to itself the popup would sit on
      // [_eventTapState]'s rect, which is whatever bar was last clicked.
      unawaited(
        _showEventPopup(
          rect:
              _eventBarRect(calendarEventTapKey(event, target)) ??
              _calendarAreaCentreRect(),
          event: event,
          date: target,
          focusTitle: false,
        ),
      );
    });
  }

  /// The on-screen rect of the grid bar drawn for [tapKey], or null when that
  /// occurrence is not drawn (hidden behind a cell's overflow, say).
  Rect? _eventBarRect(String tapKey) {
    Rect? found;
    void visit(Element element) {
      if (found != null) return;
      final widget = element.widget;
      if (widget is CalendarInteractiveEventTap && widget.eventId == tapKey) {
        final box = element.renderObject;
        if (box is RenderBox && box.attached && box.hasSize) {
          found = box.localToGlobal(Offset.zero) & box.size;
          return;
        }
      }
      element.visitChildren(visit);
    }

    _calendarAreaKey.currentContext?.visitChildElements(visit);
    return found;
  }

  Rect _calendarAreaCentreRect() {
    final box =
        _calendarAreaKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return const Rect.fromLTWH(200, 200, 1, 1);
    final centre =
        box.localToGlobal(Offset.zero) +
        Offset(box.size.width / 2, box.size.height / 2);
    return Rect.fromCenter(center: centre, width: 1, height: 1);
  }

  Widget _buildGoToTodayButton(bool weekStartsMonday) {
    final onCurrent = _isOnCurrentPeriod(weekStartsMonday);
    final enabled = !_isZooming && !_isWeekMorphing && !onCurrent;

    return ExcludeFocus(
      child: IconButton(
        onPressed: enabled
            ? () => _goToToday(weekStartsMonday: weekStartsMonday)
            : null,
        tooltip: _goToTodayTooltip(),
        visualDensity: VisualDensity.compact,
        constraints: context.isCompactWidth ? _compactToolbarIcon : null,
        icon: const Icon(PhosphorIconsRegular.clock),
      ),
    );
  }

  /// The toolbar's title: which calendar is open, and the way into Manage.
  ///
  /// The all-view used to be a second control beside the picker — an icon for
  /// the same scope decision the dropdown was already making. It is the first
  /// row of the popover now. Calendars carry no quiet count: a month grid
  /// already shows how full it is.
  Widget _buildCalendarSelector(
    BuildContext context,
    List<Calendar> calendars,
  ) {
    final primary = Theme.of(context).colorScheme.primary;
    final selected = _selectedCalendarId == null
        ? null
        : calendars.cast<Calendar?>().firstWhere(
            (c) => c?.id == _selectedCalendarId,
            orElse: () => null,
          );

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // A fixed slot, so the gear beside it does not slide around as
        // scopes of different name lengths are selected. Flexible so a
        // narrow phone narrows the slot rather than overflowing the row.
        Flexible(
          child: SizedBox(
            width: context.isCompactWidth ? 120 : _calendarScopeSlotWidth,
          child: Align(
            alignment: Alignment.centerLeft,
            child: ScopeSwitcher<String?>(
              // Null while the all-view is on, and the trigger names it
              // outright rather than sitting on whichever calendar happened
              // to be open before — which read as if that one calendar were
              // still the filter.
              selectedValue: _selectedCalendarId,
              accent: selected?.colorValue != null
                  ? paletteColor(selected!.colorValue!, context)
                  : primary,
              onSelected: _selectCalendarFromSwitcher,
              items: [
                const ScopeSwitcherItem<String?>(
                  value: null,
                  label: 'All calendars',
                  ),
                  for (final calendar in calendars)
                    ScopeSwitcherItem<String?>(
                      value: calendar.id,
                      label: calendar.name,
                      color: paletteColor(
                        calendar.colorValue ?? primary.toARGB32(),
                        context,
                      ),
                    ),
              ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        IconButton(
          tooltip: 'Manage calendars',
          iconSize: 18,
          visualDensity: VisualDensity.compact,
          constraints: context.isCompactWidth ? _compactToolbarIcon : null,
          onPressed: () => unawaited(_openCalendarManageSheet()),
          icon: const Icon(PhosphorIconsRegular.gear),
        ),
        IconButton(
          tooltip: 'Import events',
          iconSize: 18,
          visualDensity: VisualDensity.compact,
          constraints: context.isCompactWidth ? _compactToolbarIcon : null,
          onPressed: () => unawaited(
            showCalendarImportDialog(
              context,
              calendars: calendars,
              initialCalendarId: _selectedCalendarId ?? _lastSpecificCalendarId,
            ),
          ),
          icon: const Icon(PhosphorIconsRegular.downloadSimple),
        ),
      ],
    );
  }

  /// Points the page at [calendarId], or at the all-view when it is null.
  ///
  /// [_lastSpecificCalendarId] is kept across the all-view so leaving it — and
  /// filing a new event from inside it — has a calendar to fall back on.
  void _selectCalendarFromSwitcher(String? calendarId) {
    _userChoseView = true;
    setState(() {
      _selectedCalendarId = calendarId;
      if (calendarId != null) _lastSpecificCalendarId = calendarId;
    });
    unawaited(_persistCalendarView());
  }

  /// The gear beside the switcher: create, rename, recolour and delete
  /// calendars, all in one dialog rather than a menu nested in the picker.
  Future<void> _openCalendarManageSheet() async {
    // Setting a default there is for the next launch, not this view.
    _userChoseView = true;
    final createdId = await showCalendarManageSheet(context, ref);
    if (!mounted) return;
    final calendars = await ref.read(calendarsProvider.future);
    if (!mounted) return;
    if (createdId != null) {
      _selectCalendarFromSwitcher(createdId);
      return;
    }
    // A calendar may have been deleted out from under the page. The saved view
    // may name it too, so rewrite that rather than leave the next launch
    // restoring a dead id.
    final liveIds = {for (final calendar in calendars) calendar.id};
    if (liveIds.contains(_selectedCalendarId) &&
        liveIds.contains(_lastSpecificCalendarId)) {
      return;
    }
    setState(() {
      if (!liveIds.contains(_lastSpecificCalendarId)) {
        _lastSpecificCalendarId =
            defaultCalendarIdFor(
              calendars,
              ref.read(settingsProvider).valueOrNull,
            ) ??
            legacyCalendarId;
      }
      if (_selectedCalendarId != null &&
          !liveIds.contains(_selectedCalendarId)) {
        _selectedCalendarId = _lastSpecificCalendarId;
      }
    });
    unawaited(_persistCalendarView());
  }

  void _shiftFocus(int delta, {required bool weekStartsMonday}) {
    _abortMorphAnimation();
    setState(() {
      _isZooming = false;
      _morphReverse = false;
      _clearMorphCache();
      _isWeekMorphing = false;
      _weekMorphForward = true;
      _clearWeekMorphCache();
      final base = _dayViewDate ?? _focused;
      if (_dayViewDate != null) {
        // Field-based (not Duration) so this stays correct across DST
        // transitions.
        _dayViewDate = DateTime(base.year, base.month, base.day + delta);
        _focused = DateTime(_dayViewDate!.year, _dayViewDate!.month, 1);
        return;
      }
      _focused = switch (_mode) {
        CalendarViewMode.week => DateTime(
          _focused.year,
          _focused.month,
          _focused.day + 7 * delta,
        ),
        CalendarViewMode.month => DateTime(
          _focused.year,
          _focused.month + delta,
          1,
        ),
        CalendarViewMode.year => DateTime(_focused.year + delta, 1, 1),
      };
      if (_mode == CalendarViewMode.month) {
        _rememberViewedMonth(_focused);
      } else if (_mode == CalendarViewMode.week) {
        // Remember the week only — do not overwrite _lastViewedMonth with the
        // week-start month, or returning to month view jumps to August when
        // browsing a September week that begins in late August.
        _rememberViewedWeek(_focused, weekStartsMonday);
      }
    });
  }

  String _headerLabel(bool weekStartsMonday) => switch (_mode) {
    CalendarViewMode.week =>
      'Week of ${DateFormat.MMMd().format(_weekStart(_focused, weekStartsMonday))}',
    CalendarViewMode.month => DateFormat.yMMMM().format(_focused),
    CalendarViewMode.year => '${_focused.year}',
  };

  String _weekMorphHeaderLabel(bool weekStartsMonday) {
    final anchor = _weekMorphAnchor ?? _focused;
    return 'Week of ${DateFormat.MMMd().format(_weekStart(anchor, weekStartsMonday))}';
  }

  Widget _buildMorphFocusHeader(BuildContext context, bool weekStartsMonday) {
    final titleStyle = Theme.of(context).textTheme.titleMedium;
    return AnimatedBuilder(
      animation: _weekMorphController,
      builder: (context, _) {
        final t = Curves.easeInOutCubic.transform(_weekMorphController.value);
        // t=0 month, t=1 week — week header visible at week end, hidden at month end.
        final opacity = t.clamp(0.0, 1.0);
        if (opacity <= 0) return const SizedBox.shrink();
        return Opacity(
          opacity: opacity,
          child: IgnorePointer(
            child: _buildFocusHeaderControls(
              weekStartsMonday: weekStartsMonday,
              label: Text(
                _weekMorphHeaderLabel(weekStartsMonday),
                style: titleStyle,
              ),
            ),
          ),
        );
      },
    );
  }

  void _onWeekTimelineScrolled() {
    _weekTimelineScrollOffset = calendarWeekEffectiveScrollOffset(
      _weekTimelineScrollController,
      _weekTimelineScrollOffset,
    );
  }

  void _captureWeekTimelineScrollOffset() {
    _onWeekTimelineScrolled();
  }

  @override
  void dispose() {
    _tickerMode?.removeListener(_onTickerModeChanged);
    _disposeMorphListener();
    _disposeWeekMorphListener();
    _weekTimelineScrollController.removeListener(_onWeekTimelineScrolled);
    _zoomController.dispose();
    _weekMorphController.dispose();
    _weekTimelineScrollController.dispose();
    _pageScrollController.dispose();
    _eventTapState.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Animation helpers
  // ---------------------------------------------------------------------------

  (TextStyle compact, TextStyle full) _weekdayMorphStyles(
    BuildContext context, {
    Color? accentColor,
  }) => _calendarWeekdayMorphStyles(context, accentColor: accentColor);

  (TextStyle yearMonth, TextStyle monthTitle) _titleMorphStyles(
    BuildContext context, {
    Color? accentColor,
  }) => _calendarTitleMorphStyles(context, accentColor: accentColor);

  int _weekRowForDate(DateTime month, DateTime day, bool weekStartsMonday) {
    final dates = monthGridDates(month, weekStartsMonday: weekStartsMonday);
    final idx = dates.indexWhere((d) => calendarSameDay(d, day));
    if (idx < 0) return 0;
    return idx ~/ 7;
  }

  /// Day inside [visibleMonth]'s grid used to pick the morph week row.
  ///
  /// Follows the same week target as [_weekFocusAfterMonthToWeek] so the
  /// animation and the post-morph focus stay aligned.
  DateTime _weekMorphAnchorDate(DateTime visibleMonth, bool weekStartsMonday) {
    final weekStart = _weekFocusAfterMonthToWeek(
      visibleMonth,
      weekStartsMonday,
    );
    final dates = monthGridDates(
      visibleMonth,
      weekStartsMonday: weekStartsMonday,
    );
    for (var i = 0; i < 7; i++) {
      final day = DateTime(weekStart.year, weekStart.month, weekStart.day + i);
      if (dates.any((d) => calendarSameDay(d, day))) return day;
    }
    return weekStart;
  }

  /// Week to show after month→week.
  DateTime _weekFocusAfterMonthToWeek(
    DateTime visibleMonth,
    bool weekStartsMonday,
  ) {
    return calendarWeekFocusAfterMonthToWeek(
      visibleMonth: visibleMonth,
      weekStartsMonday: weekStartsMonday,
      lastViewedWeekStart: _lastViewedWeekStart,
    );
  }

  /// Today's week only, and only when it intersects the visible month.
  DateTime? _highlightedWeekStart(bool weekStartsMonday) {
    if (_mode != CalendarViewMode.month) return null;
    final visibleMonth = DateTime(_focused.year, _focused.month, 1);
    return calendarCurrentWeekHighlightStart(
      visibleMonth: visibleMonth,
      weekStartsMonday: weekStartsMonday,
    );
  }

  void _onMonthToWeek(bool weekStartsMonday) {
    if (_isWeekMorphing ||
        _isZooming ||
        _isChainedWeekToYear ||
        _isChainedYearToWeek) {
      return;
    }

    final morphMonth = DateTime(_focused.year, _focused.month, 1);
    final started = _beginMonthToWeekMorph(
      weekStartsMonday: weekStartsMonday,
      morphMonth: morphMonth,
      onComplete: () {
        if (!mounted) return;
        final weekStart = _weekFocusAfterMonthToWeek(
          morphMonth,
          weekStartsMonday,
        );
        setState(() {
          _isWeekMorphing = false;
          _weekMorphForward = true;
          _clearWeekMorphCache();
          _mode = CalendarViewMode.week;
          _focused = weekStart;
          _rememberViewedWeek(weekStart, weekStartsMonday);
          _weekMorphController.duration = _weekMorphDuration;
          _skipWeekEntryFade = true;
        });
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _skipWeekEntryFade = false,
        );
      },
    );

    if (!started) return;
  }

  /// Month → week zoom-in. Returns false when morph state could not be started.
  bool _beginMonthToWeekMorph({
    required bool weekStartsMonday,
    required DateTime morphMonth,
    Duration? duration,
    required VoidCallback onComplete,
  }) {
    if (_isWeekMorphing || _isZooming) return false;

    final cache = _layoutCache;
    if (cache == null) return false;

    _captureWeekTimelineScrollOffset();
    final anchor = _weekMorphAnchorDate(morphMonth, weekStartsMonday);
    final weekRow = _weekRowForDate(morphMonth, anchor, weekStartsMonday);
    final generation = _prepareWeekMorphSession();

    if (duration != null) {
      _weekMorphController.duration = duration;
    }

    setState(() {
      _isWeekMorphing = true;
      _weekMorphForward = true;
      _weekMorphWeekRow = weekRow;
      _weekMorphAnchor = anchor;
      _rememberViewedMonth(morphMonth);
      _weekMorphEvents = List<CalendarEvent>.from(_latestEvents);
      _weekMorphIndicators = List<CalendarDayIndicator>.from(_latestIndicators);
      _weekMorphTodos = List<CalendarTodoMarker>.from(_latestTodos);
    });

    _startWeekMorphAnimation(
      generation: generation,
      reverse: false,
      onComplete: onComplete,
    );
    return true;
  }

  void _onWeekToMonth(bool weekStartsMonday) {
    if (_isWeekMorphing ||
        _isZooming ||
        _isChainedWeekToYear ||
        _isChainedYearToWeek) {
      return;
    }

    final cache = _layoutCache;
    if (cache == null) {
      _rememberViewedWeek(_focused, weekStartsMonday);
      setState(() {
        _mode = CalendarViewMode.month;
        _focused = _monthTargetForWeekReturn(weekStartsMonday);
      });
      return;
    }

    _beginWeekToMonthMorph(
      weekStartsMonday: weekStartsMonday,
      onComplete: (morphMonth) {
        if (!mounted) return;
        setState(() {
          _isWeekMorphing = false;
          _weekMorphForward = true;
          _clearWeekMorphCache();
          _mode = CalendarViewMode.month;
          _focused = morphMonth;
          _rememberViewedMonth(morphMonth);
          _weekMorphController.duration = _weekMorphDuration;
        });
      },
    );
  }

  /// Week → month phase. Returns false when morph state could not be started.
  bool _beginWeekToMonthMorph({
    required bool weekStartsMonday,
    Duration? duration,
    required void Function(DateTime morphMonth) onComplete,
  }) {
    if (_isWeekMorphing || _isZooming) return false;

    final cache = _layoutCache;
    if (cache == null) return false;

    final morphMonth = _monthTargetForWeekReturn(weekStartsMonday);
    _rememberViewedWeek(_focused, weekStartsMonday);
    _captureWeekTimelineScrollOffset();
    final anchor = _focused;
    final weekRow = _weekRowForDate(morphMonth, anchor, weekStartsMonday);
    final generation = _prepareWeekMorphSession(resetValue: false);

    if (duration != null) {
      _weekMorphController.duration = duration;
    }

    // Set to 1.0 before setState so the very first build frame renders at
    // the week-view end of the animation — prevents a one-frame flash of the
    // month-view state.
    _weekMorphController.value = 1.0;

    setState(() {
      _isWeekMorphing = true;
      _weekMorphForward = false;
      _weekMorphWeekRow = weekRow;
      _weekMorphAnchor = anchor;
      _weekMorphEvents = List<CalendarEvent>.from(_latestEvents);
      _weekMorphIndicators = List<CalendarDayIndicator>.from(_latestIndicators);
      _weekMorphTodos = List<CalendarTodoMarker>.from(_latestTodos);
    });

    _startWeekMorphAnimation(
      generation: generation,
      reverse: true,
      onComplete: () => onComplete(morphMonth),
    );
    return true;
  }

  void _onWeekToYear(bool weekStartsMonday) {
    if (_isWeekMorphing ||
        _isZooming ||
        _isChainedWeekToYear ||
        _isChainedYearToWeek) {
      return;
    }

    final cache = _layoutCache;
    if (cache == null) {
      _rememberViewedWeek(_focused, weekStartsMonday);
      _immediatelySwitchToYear();
      return;
    }

    _isChainedWeekToYear = true;

    final started = _beginWeekToMonthMorph(
      weekStartsMonday: weekStartsMonday,
      duration: _chainedMorphDuration,
      onComplete: (morphMonth) {
        if (!mounted || !_isChainedWeekToYear) return;
        _handoffChainedWeekToYearMorph(morphMonth);
      },
    );

    if (!started) {
      _isChainedWeekToYear = false;
      _weekMorphController.duration = _weekMorphDuration;
      _immediatelySwitchToYear();
    }
  }

  void _handoffChainedWeekToYearMorph(DateTime morphMonth) {
    if (!mounted || !_isChainedWeekToYear) return;

    final cache = _layoutCache;
    if (cache == null) {
      _isChainedWeekToYear = false;
      _weekMorphController.duration = _weekMorphDuration;
      _immediatelySwitchToYear();
      return;
    }

    _yearScrollOffset = cache.yearScrollShowing(
      morphMonth.month,
      _yearScrollOffset,
    );
    final (bounds: morphTileRect, cells: destRects, zoom: zoomMatrix) = cache
        .yearTile(morphMonth.month, _yearScrollOffset);
    final sourceRects = cache.destRects;
    final areaSize = cache.areaSize;

    _yearMatrixTween = Matrix4Tween(begin: zoomMatrix, end: Matrix4.identity());

    final generation = _prepareMorphSession();
    _zoomController.duration = _chainedMorphDuration;

    setState(() {
      _isWeekMorphing = false;
      _weekMorphForward = true;
      _clearWeekMorphCache();
      _focused = morphMonth;
      _rememberViewedMonth(morphMonth);
      _mode = CalendarViewMode.month;
      _isZooming = true;
      _morphReverse = true;
      _morphSourceRects = sourceRects;
      _morphDestRects = destRects;
      _morphMonth = morphMonth;
      _morphTileRect = morphTileRect;
      _morphAreaSize = areaSize;
      _morphEvents = List<CalendarEvent>.from(_latestEvents);
      _morphIndicators = List<CalendarDayIndicator>.from(_latestIndicators);
      _morphTodos = List<CalendarTodoMarker>.from(_latestTodos);
    });

    _startMorphAnimation(
      generation: generation,
      onComplete: () {
        if (!mounted) return;
        setState(() {
          _isChainedWeekToYear = false;
          _isZooming = false;
          _morphReverse = false;
          _mode = CalendarViewMode.year;
          _focused = DateTime(morphMonth.year, 1, 1);
          _clearMorphCache();
          _weekMorphController.duration = _weekMorphDuration;
          _zoomController.duration = _zoomDuration;
        });
      },
    );
  }

  void _onYearToWeek(bool weekStartsMonday) {
    if (_isWeekMorphing ||
        _isZooming ||
        _isChainedWeekToYear ||
        _isChainedYearToWeek) {
      return;
    }

    final cache = _layoutCache;
    final targetMonth = _monthTargetForYear(_focused.year);
    if (cache == null) {
      _immediatelySwitchToWeek(weekStartsMonday, targetMonth);
      return;
    }

    _isChainedYearToWeek = true;

    final started = _beginYearToMonthMorph(
      month: targetMonth,
      duration: _chainedMorphDuration,
      onComplete: () {
        if (!mounted || !_isChainedYearToWeek) return;
        _handoffChainedYearToWeekMorph(weekStartsMonday, targetMonth);
      },
    );

    if (!started) {
      _isChainedYearToWeek = false;
      _zoomController.duration = _zoomDuration;
      _immediatelySwitchToWeek(weekStartsMonday, targetMonth);
    }
  }

  void _handoffChainedYearToWeekMorph(
    bool weekStartsMonday,
    DateTime morphMonth,
  ) {
    if (!mounted || !_isChainedYearToWeek) return;

    setState(() {
      _isZooming = false;
      _morphReverse = false;
      _clearMorphCache();
      _focused = morphMonth;
      _rememberViewedMonth(morphMonth);
    });

    final started = _beginMonthToWeekMorph(
      weekStartsMonday: weekStartsMonday,
      morphMonth: morphMonth,
      duration: _chainedMorphDuration,
      onComplete: () {
        if (!mounted) return;
        final weekStart = _weekFocusAfterMonthToWeek(
          morphMonth,
          weekStartsMonday,
        );
        setState(() {
          _isChainedYearToWeek = false;
          _isWeekMorphing = false;
          _weekMorphForward = true;
          _clearWeekMorphCache();
          _mode = CalendarViewMode.week;
          _focused = weekStart;
          _rememberViewedWeek(weekStart, weekStartsMonday);
          _weekMorphController.duration = _weekMorphDuration;
          _zoomController.duration = _zoomDuration;
          _skipWeekEntryFade = true;
        });
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _skipWeekEntryFade = false,
        );
      },
    );

    if (!started) {
      _isChainedYearToWeek = false;
      _weekMorphController.duration = _weekMorphDuration;
      _zoomController.duration = _zoomDuration;
      _immediatelySwitchToWeek(weekStartsMonday, morphMonth);
    }
  }

  void _onYearToMonth() {
    _onMonthTapped(_monthTargetForYear(_focused.year));
  }

  void _onMonthTapped(DateTime month) {
    if (_isZooming ||
        _isWeekMorphing ||
        _isChainedWeekToYear ||
        _isChainedYearToWeek) {
      return;
    }

    if (_layoutCache == null) return;

    _beginYearToMonthMorph(
      month: month,
      onComplete: () {
        if (!mounted) return;
        setState(() {
          _isZooming = false;
          _clearMorphCache();
          _zoomController.duration = _zoomDuration;
        });
      },
    );
  }

  /// Year → month zoom-in. Returns false when morph state could not be started.
  bool _beginYearToMonthMorph({
    required DateTime month,
    Duration? duration,
    required VoidCallback onComplete,
  }) {
    if (_isZooming || _isWeekMorphing) return false;

    final cache = _layoutCache;
    if (cache == null) return false;

    final morphMonth = DateTime(month.year, month.month, 1);
    final (bounds: morphTileRect, cells: sourceRects, zoom: zoomMatrixEnd) =
        cache.yearTile(morphMonth.month, _yearScrollOffset);
    final destRects = cache.destRects;
    final areaSize = cache.areaSize;

    _yearMatrixTween = Matrix4Tween(
      begin: Matrix4.identity(),
      end: zoomMatrixEnd,
    );

    final generation = _prepareMorphSession();

    if (duration != null) {
      _zoomController.duration = duration;
    }

    setState(() {
      _focused = morphMonth;
      _rememberViewedMonth(morphMonth);
      _dayViewDate = null;
      _mode = CalendarViewMode.month;
      _isZooming = true;
      _morphReverse = false;
      _morphSourceRects = sourceRects;
      _morphDestRects = destRects;
      _morphMonth = morphMonth;
      _morphTileRect = morphTileRect;
      _morphAreaSize = areaSize;
      _morphEvents = List<CalendarEvent>.from(_latestEvents);
      _morphIndicators = List<CalendarDayIndicator>.from(_latestIndicators);
      _morphTodos = List<CalendarTodoMarker>.from(_latestTodos);
    });

    _startMorphAnimation(generation: generation, onComplete: onComplete);
    return true;
  }

  void _onViewModeSelectionChanged(
    Set<CalendarViewMode> selection, {
    required bool weekStartsMonday,
  }) {
    final next = selection.first;

    if (_dayViewDate != null) {
      _abortMorphAnimation();
      setState(() {
        _dayViewDate = null;
        _mode = next;
        if (next == CalendarViewMode.year) {
          _focused = DateTime(_focused.year, 1, 1);
        } else if (next == CalendarViewMode.month) {
          _focused = DateTime(_focused.year, _focused.month, 1);
        } else {
          _focused = _weekStart(_focused, weekStartsMonday);
        }
      });
      return;
    }

    if (next == CalendarViewMode.week &&
        _mode == CalendarViewMode.month &&
        !_isZooming &&
        !_isWeekMorphing &&
        _dayViewDate == null) {
      _onMonthToWeek(weekStartsMonday);
      return;
    }

    if (next == CalendarViewMode.month &&
        _mode == CalendarViewMode.week &&
        !_isZooming &&
        !_isWeekMorphing &&
        _dayViewDate == null) {
      _onWeekToMonth(weekStartsMonday);
      return;
    }

    // Trigger the forward zoom animation when switching year → month.
    if (next == CalendarViewMode.month &&
        _mode == CalendarViewMode.year &&
        !_isZooming &&
        !_isWeekMorphing &&
        _dayViewDate == null) {
      _onYearToMonth();
      return;
    }

    // Trigger the reverse zoom animation when switching month → year.
    if (next == CalendarViewMode.year &&
        _mode == CalendarViewMode.month &&
        !_isZooming &&
        !_isWeekMorphing &&
        !_isChainedWeekToYear &&
        !_isChainedYearToWeek &&
        _dayViewDate == null) {
      _onReverseToYear();
      return;
    }

    // Chained week → month (400 ms) → year (400 ms).
    if (next == CalendarViewMode.year &&
        _mode == CalendarViewMode.week &&
        !_isZooming &&
        !_isWeekMorphing &&
        !_isChainedWeekToYear &&
        !_isChainedYearToWeek &&
        _dayViewDate == null) {
      _onWeekToYear(weekStartsMonday);
      return;
    }

    // Chained year → month (400 ms) → week (400 ms).
    if (next == CalendarViewMode.week &&
        _mode == CalendarViewMode.year &&
        !_isZooming &&
        !_isWeekMorphing &&
        !_isChainedWeekToYear &&
        !_isChainedYearToWeek &&
        _dayViewDate == null) {
      _onYearToWeek(weekStartsMonday);
      return;
    }

    _abortMorphAnimation();
    setState(() {
      _isZooming = false;
      _morphReverse = false;
      _clearMorphCache();
      _isWeekMorphing = false;
      _weekMorphForward = true;
      _clearWeekMorphCache();
      if (_dayViewDate != null) {
        _dayViewDate = null;
      }
      if (_mode == CalendarViewMode.week) {
        _rememberViewedWeek(_focused, weekStartsMonday);
      }
      final previousMode = _mode;
      _mode = next;
      if (next == CalendarViewMode.year) {
        _focused = DateTime(_focused.year, 1, 1);
      } else if (next == CalendarViewMode.month) {
        // previousMode, not _mode: _mode is already `next` by this line, so the
        // week arm never fired and every switch landed on January when the
        // focused week and _lastViewedMonth sat in different years.
        _focused = previousMode == CalendarViewMode.week
            ? _monthTargetForWeekReturn(weekStartsMonday)
            : _monthTargetForYear(_focused.year);
      }
    });
  }

  /// Starts the reverse zoom animation (month → year).
  ///
  /// Mirrors [_onMonthTapped] with source/dest roles swapped:
  ///   source (t=0) = full month-view cell positions ([CalendarLayoutCache.destRects])
  ///   dest   (t=1) = year-tile cell positions ([CalendarLayoutCache.tileSourceRects])
  /// The [Matrix4Tween] runs from zoomed-in → identity so the year grid flies
  /// back in rather than out.
  void _onReverseToYear() {
    if (_isZooming || _isWeekMorphing) return;

    final morphMonth = DateTime(_focused.year, _focused.month, 1);
    _rememberViewedMonth(morphMonth);
    if (_layoutCache == null) {
      _immediatelySwitchToYear();
      return;
    }

    _beginMonthToYearMorph(
      morphMonth: morphMonth,
      onComplete: () {
        if (!mounted) return;
        setState(() {
          _isZooming = false;
          _morphReverse = false;
          _mode = CalendarViewMode.year;
          _focused = DateTime(morphMonth.year, 1, 1);
          _clearMorphCache();
          _zoomController.duration = _zoomDuration;
        });
      },
    );
  }

  /// Month → year zoom-out. Returns false when morph state could not be started.
  bool _beginMonthToYearMorph({
    required DateTime morphMonth,
    Duration? duration,
    required VoidCallback onComplete,
  }) {
    if (_isZooming) return false;

    final cache = _layoutCache;
    if (cache == null) return false;

    _yearScrollOffset = cache.yearScrollShowing(
      morphMonth.month,
      _yearScrollOffset,
    );
    final (bounds: morphTileRect, cells: destRects, zoom: zoomMatrix) = cache
        .yearTile(morphMonth.month, _yearScrollOffset);
    final sourceRects = cache.destRects;
    final areaSize = cache.areaSize;

    _yearMatrixTween = Matrix4Tween(begin: zoomMatrix, end: Matrix4.identity());

    final generation = _prepareMorphSession();

    if (duration != null) {
      _zoomController.duration = duration;
    }

    setState(() {
      _isZooming = true;
      _morphReverse = true;
      _morphSourceRects = sourceRects;
      _morphDestRects = destRects;
      _morphMonth = morphMonth;
      _morphTileRect = morphTileRect;
      _morphAreaSize = areaSize;
      _morphEvents = List<CalendarEvent>.from(_latestEvents);
      _morphIndicators = List<CalendarDayIndicator>.from(_latestIndicators);
      _morphTodos = List<CalendarTodoMarker>.from(_latestTodos);
      _focused = morphMonth;
    });

    _startMorphAnimation(generation: generation, onComplete: onComplete);
    return true;
  }

  /// Falls back to an immediate view switch when measurement is unavailable.
  void _immediatelySwitchToYear() {
    if (_mode == CalendarViewMode.month) {
      _rememberViewedMonth(_focused);
    }
    setState(() {
      _isZooming = false;
      _morphReverse = false;
      _clearMorphCache();
      _mode = CalendarViewMode.year;
      _focused = DateTime(_focused.year, 1, 1);
      _dayViewDate = null;
    });
  }

  void _immediatelySwitchToWeek(bool weekStartsMonday, DateTime morphMonth) {
    final weekStart = _weekFocusAfterMonthToWeek(morphMonth, weekStartsMonday);
    setState(() {
      _isZooming = false;
      _isWeekMorphing = false;
      _morphReverse = false;
      _clearMorphCache();
      _clearWeekMorphCache();
      _mode = CalendarViewMode.week;
      _focused = weekStart;
      _rememberViewedMonth(morphMonth);
      _rememberViewedWeek(weekStart, weekStartsMonday);
      _dayViewDate = null;
    });
  }

  void _instantSwitchToMonthView(bool weekStartsMonday) {
    _abortMorphAnimation();
    final fromYear = _mode == CalendarViewMode.year;
    setState(() {
      _isZooming = false;
      _morphReverse = false;
      _clearMorphCache();
      _isWeekMorphing = false;
      _weekMorphForward = true;
      _clearWeekMorphCache();
      _mode = CalendarViewMode.month;
      _focused = fromYear
          ? _monthTargetForYear(_focused.year)
          : _monthTargetForWeekReturn(weekStartsMonday);
      if (fromYear) {
        _rememberViewedMonth(_focused);
      }
      _dayViewDate = null;
    });
  }

  void _instantSwitchToYearView() {
    _abortMorphAnimation();
    _immediatelySwitchToYear();
  }

  void _instantSwitchToWeekView(bool weekStartsMonday) {
    _abortMorphAnimation();
    final morphMonth = _mode == CalendarViewMode.year
        ? _monthTargetForYear(_focused.year)
        : DateTime(_focused.year, _focused.month, 1);
    _immediatelySwitchToWeek(weekStartsMonday, morphMonth);
  }

  // ---------------------------------------------------------------------------
  // Header / toolbar
  // ---------------------------------------------------------------------------

  Widget _buildFocusHeaderControls({
    required bool weekStartsMonday,
    required Widget label,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ExcludeFocus(
          child: IconButton(
            onPressed: () =>
                _shiftFocus(-1, weekStartsMonday: weekStartsMonday),
            visualDensity: VisualDensity.compact,
            icon: const Icon(PhosphorIconsRegular.caretLeft),
            tooltip: 'Previous',
          ),
        ),
        label,
        ExcludeFocus(
          child: IconButton(
            onPressed: () => _shiftFocus(1, weekStartsMonday: weekStartsMonday),
            visualDensity: VisualDensity.compact,
            icon: const Icon(PhosphorIconsRegular.caretRight),
            tooltip: 'Next',
          ),
        ),
      ],
    );
  }

  Widget _buildViewModeSelector(bool weekStartsMonday, {Color? accentColor}) {
    final onSelectionChanged = (Set<CalendarViewMode> selection) =>
        _onViewModeSelectionChanged(
          selection,
          weekStartsMonday: weekStartsMonday,
        );
    final interactive = !_isZooming && !_isWeekMorphing;

    if (_isWeekMorphing) {
      return AnimatedBuilder(
        animation: _weekMorphController,
        builder: (context, _) {
          final t = Curves.easeInOutCubic.transform(_weekMorphController.value);
          return _ViewModeSegmentedControl(
            weekSelect: t,
            monthSelect: 1.0 - t,
            yearSelect: 0.0,
            onSelectionChanged: onSelectionChanged,
            interactive: interactive,
            accentColor: accentColor,
          );
        },
      );
    }

    if (_isZooming) {
      return AnimatedBuilder(
        animation: _zoomController,
        builder: (context, _) {
          final t = Curves.easeInOutCubic.transform(_zoomController.value);
          if (_morphReverse) {
            return _ViewModeSegmentedControl(
              weekSelect: 0.0,
              monthSelect: 1.0 - t,
              yearSelect: t,
              onSelectionChanged: onSelectionChanged,
              interactive: interactive,
              accentColor: accentColor,
            );
          }
          return _ViewModeSegmentedControl(
            weekSelect: 0.0,
            monthSelect: t,
            yearSelect: 1.0 - t,
            onSelectionChanged: onSelectionChanged,
            interactive: interactive,
            accentColor: accentColor,
          );
        },
      );
    }

    return _ViewModeSegmentedControl(
      weekSelect: _dayViewDate != null
          ? 0.0
          : (_mode == CalendarViewMode.week ? 1.0 : 0.0),
      monthSelect: _dayViewDate != null
          ? 0.0
          : (_mode == CalendarViewMode.month ? 1.0 : 0.0),
      yearSelect: _dayViewDate != null
          ? 0.0
          : (_mode == CalendarViewMode.year ? 1.0 : 0.0),
      onSelectionChanged: onSelectionChanged,
      interactive: interactive,
      accentColor: accentColor,
    );
  }

  Widget _buildFocusHeader(BuildContext context, bool weekStartsMonday) {
    final titleStyle = Theme.of(context).textTheme.titleMedium;
    return _buildFocusHeaderControls(
      weekStartsMonday: weekStartsMonday,
      label: Text(_headerLabel(weekStartsMonday), style: titleStyle),
    );
  }

  // ---------------------------------------------------------------------------
  // Calendar area
  // ---------------------------------------------------------------------------

  /// Days to mark as worked out, refreshed in [build] and read by every
  /// `_calendarGrid` call. Held as a field rather than threaded through as a
  /// parameter because `_calendarGrid` is invoked from a dozen places in this
  /// file (including mid-morph overlays), and every one of them wants the
  /// same value.
  Set<DateTime> _workoutDays = const {};

  Widget _calendarGrid({
    required List<CalendarEvent> events,
    required List<CalendarDayIndicator> indicators,
    required List<CalendarTodoMarker> todoMarkers,
    required bool showTodoIcons,
    required bool weekStartsMonday,
    required CalendarViewMode mode,
    required DateTime focused,
    DateTime? hiddenMonth,
    int? hiddenWeekRow,
    bool showMonthChrome = true,
    bool monthNavigation = false,
    DateTime? highlightedWeekStart,
    double weekHighlightOpacity = 1,
    bool weekEntryFadeEnabled = true,
    Color? accentColor,
  }) {
    final editingEventId = _sidebarKind == _CalendarSidebarKind.event
        ? _sidebarEvent?.id
        : null;
    return CalendarGrid(
      mode: mode,
      focused: focused,
      accentColor: accentColor,
      events: events,
      indicators: indicators,
      todoMarkers: mode == CalendarViewMode.year ? const [] : todoMarkers,
      // Never in the year view: its cells are a few pixels tall and the spec
      // asks for the marker only on month and week.
      workoutDays: mode == CalendarViewMode.year ? const {} : _workoutDays,
      showTodoIcons: mode == CalendarViewMode.year ? false : showTodoIcons,
      weekStartsMonday: weekStartsMonday,
      onDayTap: (day) => _openEventSidebar(day: day),
      onMonthTap: _onMonthTapped,
      onEventTap: (event, day) => _openEventSidebar(event: event, day: day),
      onTodoTap: _openTodoSidebar,
      onWeekSlotTap: _openWeekSlotSidebar,
      onEntryTap: _handleEntryTap,
      entryMenuBuilder: mode == CalendarViewMode.year ? null : _buildEntryMenu,
      editingEventId: editingEventId,
      hiddenMonth: hiddenMonth,
      hiddenWeekRow: hiddenWeekRow,
      showMonthChrome: showMonthChrome,
      onPreviousMonth: monthNavigation
          ? () => _shiftFocus(-1, weekStartsMonday: weekStartsMonday)
          : null,
      onNextMonth: monthNavigation
          ? () => _shiftFocus(1, weekStartsMonday: weekStartsMonday)
          : null,
      weekTimelineScrollController: _weekTimelineScrollController,
      highlightedWeekStart: highlightedWeekStart,
      weekHighlightOpacity: weekHighlightOpacity,
      weekEntryFadeEnabled: weekEntryFadeEnabled,
      yearScrollOffset: _yearScrollOffset,
      onYearScrolled: (offset) => _yearScrollOffset = offset,
    );
  }

  /// Carries a drag past the end of the year grid on to the page, which has no
  /// other bare spot to drag when the grid fills a short screen.
  bool _scrollPageOnOverscroll(OverscrollNotification notification) {
    if (notification.metrics.axis == Axis.vertical &&
        _pageScrollController.hasClients) {
      final position = _pageScrollController.position;
      position.jumpTo(
        (position.pixels + notification.overscroll).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
    }
    return false;
  }

  /// Inactive month rows (5 of 6) for the week morph — no card, no chrome.
  Widget _buildInactiveMonthRows({
    required BuildContext context,
    required List<CalendarEvent> events,
    required List<CalendarDayIndicator> indicators,
    required List<CalendarTodoMarker> todoMarkers,
    required bool weekStartsMonday,
    required DateTime morphMonth,
    required int hiddenWeekRow,
    required TextStyle monthTitleStyle,
    required TextStyle monthWeekdayStyle,
    Color? accentColor,
  }) {
    final chromeSpacer =
        MonthTitleHeader.preferredHeight(monthTitleStyle) +
        MonthTitleHeader.titleGap +
        WeekdayHeaderRow.totalHeight(monthWeekdayStyle);

    return RepaintBoundary(
      child: Padding(
        padding: const EdgeInsets.all(MonthTitleHeader.cardPadding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(height: chromeSpacer),
            Expanded(
              child: MonthDayGrid(
                month: morphMonth,
                events: events,
                indicators: indicators,
                todoMarkers: todoMarkers,
                workoutDays: _workoutDays,
                showTodoIcons: true,
                weekStartsMonday: weekStartsMonday,
                style: MonthDayCellStyle.full,
                hiddenWeekRow: hiddenWeekRow,
                highlightedWeekStart: calendarCurrentWeekHighlightStart(
                  visibleMonth: morphMonth,
                  weekStartsMonday: weekStartsMonday,
                ),
                accentColor: accentColor,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Month view uses a stable [Stack] so the live grid survives morph handoff.
  Widget _buildMonthCalendarStack({
    required Widget monthGrid,
    Widget? morphOverlay,
  }) {
    final morphing = morphOverlay != null;
    return Stack(
      fit: StackFit.expand,
      children: [
        Visibility(
          visible: !morphing,
          maintainState: true,
          maintainAnimation: true,
          maintainSize: true,
          child: IgnorePointer(ignoring: morphing, child: monthGrid),
        ),
        ?morphOverlay,
      ],
    );
  }

  Widget _buildMainCalendar({
    required List<CalendarEvent> events,
    required List<CalendarDayIndicator> indicators,
    required List<CalendarTodoMarker> todoMarkers,
    required bool weekStartsMonday,
    Color? accentColor,
  }) {
    final activeEvents = _weekMorphEvents ?? _morphEvents ?? events;
    final activeIndicators =
        _weekMorphIndicators ?? _morphIndicators ?? indicators;
    final activeTodos = _weekMorphTodos ?? _morphTodos ?? todoMarkers;
    final showTodoIcons = !_isZooming && !_isWeekMorphing;

    if (_dayViewDate != null) {
      return DayHourGrid(
        day: _dayViewDate!,
        events: events,
        todoMarkers: todoMarkers,
        onHourTap: (hour) => _openEditor(day: hour),
        onDayChanged: (day) => setState(() {
          _dayViewDate = day;
          _focused = DateTime(day.year, day.month, 1);
        }),
      );
    }

    if (_isWeekMorphing && _layoutCache != null && _weekMorphAnchor != null) {
      final cache = _layoutCache!;
      final morphMonth = _weekMorphForward
          ? DateTime(_focused.year, _focused.month, 1)
          : _monthTargetForWeekReturn(weekStartsMonday);
      final weekRow = _weekMorphWeekRow;
      final anchor = _weekMorphAnchor!;
      final monthRowRects = cache.monthCellRects.sublist(
        weekRow * 7,
        weekRow * 7 + 7,
      );
      final monthTitleStyle = _titleMorphStyles(
        context,
        accentColor: accentColor,
      ).$2;
      final monthWeekdayStyle = calendarWeekdayLabelStyle(
        context,
        accentColor: accentColor,
      );
      final weekWeekdayStyle = calendarWeekdayLabelStyle(
        context,
        fontSize: calendarWeekWeekdayFontSize,
        accentColor: accentColor,
      );

      final chained = _isChainedWeekToYear || _isChainedYearToWeek;
      final morphEvents = chained ? const <CalendarEvent>[] : activeEvents;
      final morphIndicators = chained
          ? const <CalendarDayIndicator>[]
          : activeIndicators;
      final morphTodos = chained ? const <CalendarTodoMarker>[] : activeTodos;
      final weekStartAnchor = _weekStart(anchor, weekStartsMonday);
      final weekDates = List.generate(
        7,
        (i) => DateTime(
          weekStartAnchor.year,
          weekStartAnchor.month,
          weekStartAnchor.day + i,
        ),
      );
      final weekAllDayShelfHeight = calendarWeekAllDayShelfHeightFor(
        events: activeEvents,
        weekDays: weekDates,
      );
      final weekColumnRects = CalendarLayoutCache.weekColumnRectsFor(
        areaSize: cache.areaSize,
        weekdayStyle: weekWeekdayStyle,
        allDayShelfHeight: weekAllDayShelfHeight,
      );

      final morphLayer = _MonthWeekMorphLayer(
        key: ValueKey(_weekMorphGeneration),
        controller: _weekMorphController,
        morphMonth: morphMonth,
        weekRow: weekRow,
        monthRowRects: monthRowRects,
        weekColumnRects: weekColumnRects,
        monthCardRect: cache.monthCardRect,
        weekAreaRect: cache.weekAreaRect,
        monthWeekdayHeaderY: cache.monthWeekdayHeaderY,
        weekWeekdayHeaderY: cache.weekWeekdayHeaderY,
        areaSize: cache.areaSize,
        weekStartsMonday: weekStartsMonday,
        monthWeekdayStyle: monthWeekdayStyle,
        weekWeekdayStyle: weekWeekdayStyle,
        monthTitleStyle: monthTitleStyle,
        events: morphEvents,
        indicators: morphIndicators,
        todoMarkers: morphTodos,
        // The chained morph's month cells are bare, but its entries still
        // travel to and from the week view, fading at the month end.
        entryEvents: activeEvents,
        entryTodos: activeTodos,
        entriesFadeAtMonth: chained,
        inactiveMonthRows: _buildInactiveMonthRows(
          context: context,
          events: morphEvents,
          indicators: morphIndicators,
          todoMarkers: morphTodos,
          weekStartsMonday: weekStartsMonday,
          morphMonth: morphMonth,
          hiddenWeekRow: weekRow,
          monthTitleStyle: monthTitleStyle,
          monthWeekdayStyle: monthWeekdayStyle,
          accentColor: accentColor,
        ),
        weekTimelineScrollController: _weekTimelineScrollController,
        weekTimelineScrollOffset: _weekTimelineScrollOffset,
        weekMorphForward: _weekMorphForward,
        workoutDays: _workoutDays,
        accentColor: accentColor,
      );

      if (!_weekMorphForward) {
        // week→month: morph layer behind, live grid on top fading out.
        //
        // The live grid is built directly (not via _calendarGrid) so we can:
        //  • entryFadeEnabled: false — events start at full opacity, preventing
        //    a blank-panel flash caused by a fresh state's entry-fade at 0.
        //  • showWeekdayHeader: false — the morph layer owns the single sliding
        //    weekday header for both directions; hiding it here eliminates the
        //    duplicate-header artifact without any crossfade gymnastics.
        final reverseLiveGrid = Card(
          margin: EdgeInsets.zero,
          color: Colors.transparent,
          shadowColor: Colors.transparent,
          elevation: 0,
          shape: const RoundedRectangleBorder(side: BorderSide.none),
          child: CalendarWeekTimeline(
            weekStart: _weekStart(anchor, weekStartsMonday),
            events: activeEvents,
            todoMarkers: activeTodos,
            weekStartsMonday: weekStartsMonday,
            initialScrollOffset: _weekTimelineScrollOffset,
            showWeekdayHeader: false,
            showDayDateLabels: false,
            // The morph row's cells carry today's fill into the month row;
            // painting it here too would double it and leave a copy behind.
            showTodayHighlight: false,
            // The morph layer carries the entries.
            showEntries: false,
            entryFadeEnabled: false,
            interactive: false,
            weekdayAccentColor: accentColor,
            onEventTap: (_, _) {},
            onTodoTap: (_) {},
            onSlotTap: (_, _) {},
          ),
        );

        // Live grid behind, morph layer above. The morph panel starts
        // transparent (panelOpacity = monthFade = 0 at t=1) so the live grid
        // shows through. As the animation progresses the panel fades in and
        // the live grid fades out. The morph layer's weekday header sits above
        // the live grid from frame 0, so it's always visible — no duplication
        // because the live grid has showWeekdayHeader: false.
        return Stack(
          fit: StackFit.expand,
          children: [
            AnimatedBuilder(
              animation: _weekMorphController,
              child: IgnorePointer(child: reverseLiveGrid),
              builder: (context, child) {
                final opacity = Curves.easeInOut.transform(
                  _weekMorphController.value.clamp(0.0, 1.0),
                );
                return Opacity(opacity: opacity, child: child);
              },
            ),
            morphLayer,
          ],
        );
      }

      final liveWeekGrid = _calendarGrid(
        events: activeEvents,
        indicators: activeIndicators,
        todoMarkers: activeTodos,
        showTodoIcons: false,
        weekStartsMonday: weekStartsMonday,
        mode: CalendarViewMode.week,
        focused: _weekFocusAfterMonthToWeek(morphMonth, weekStartsMonday),
        weekEntryFadeEnabled: false,
        accentColor: accentColor,
      );

      // month→week: keep the week grid alive behind the morph so the
      // ScrollController is never detached — prevents a scroll jump on handoff.
      return Stack(
        fit: StackFit.expand,
        children: [
          Visibility(
            visible: false,
            maintainState: true,
            maintainSize: true,
            maintainAnimation: true,
            child: IgnorePointer(child: liveWeekGrid),
          ),
          morphLayer,
        ],
      );
    }

    if (_isZooming &&
        _yearMatrixTween != null &&
        _morphSourceRects != null &&
        _morphDestRects != null &&
        _morphMonth != null &&
        _morphTileRect != null &&
        _morphAreaSize != null) {
      final morphMonth = _morphMonth!;
      final sourceRects = _morphSourceRects!;
      final yearTween = _yearMatrixTween!;
      final controller = _zoomController;
      final tileRect = _morphTileRect!;
      final areaSize = _morphAreaSize!;

      final (compactWeekdayStyle, fullWeekdayStyle) = _weekdayMorphStyles(
        context,
        accentColor: accentColor,
      );
      final (yearMonthNameStyle, monthTitleStyleForMorph) = _titleMorphStyles(
        context,
        accentColor: accentColor,
      );

      final morphLayer = _MorphAnimationLayer(
        key: ValueKey(_morphGeneration),
        controller: controller,
        yearTween: yearTween,
        sourceRects: sourceRects,
        destRects: _morphDestRects!,
        morphReverse: _morphReverse,
        tileRect: tileRect,
        areaSize: areaSize,
        morphMonth: morphMonth,
        dates: monthGridDates(morphMonth, weekStartsMonday: weekStartsMonday),
        weekStartsMonday: weekStartsMonday,
        compactWeekdayStyle: compactWeekdayStyle,
        fullWeekdayStyle: fullWeekdayStyle,
        yearMonthNameStyle: yearMonthNameStyle,
        monthTitleStyle: monthTitleStyleForMorph,
        chainedYearWeekTransition: _isChainedWeekToYear || _isChainedYearToWeek,
        accentColor: accentColor,
        yearGrid: _calendarGrid(
          events: activeEvents,
          indicators: activeIndicators,
          todoMarkers: activeTodos,
          showTodoIcons: false,
          weekStartsMonday: weekStartsMonday,
          mode: CalendarViewMode.year,
          focused: DateTime(morphMonth.year, 1, 1),
          hiddenMonth: morphMonth,
          accentColor: accentColor,
        ),
        events: activeEvents,
        indicators: activeIndicators,
        todoMarkers: activeTodos,
        workoutDays: _workoutDays,
        highlightedWeekStart: calendarCurrentWeekHighlightStart(
          visibleMonth: morphMonth,
          weekStartsMonday: weekStartsMonday,
        ),
        monthMorphEventMetrics: _layoutCache!.monthMorphEventMetrics,
      );

      if (!_morphReverse) {
        return _buildMonthCalendarStack(
          monthGrid: _calendarGrid(
            events: activeEvents,
            indicators: activeIndicators,
            todoMarkers: activeTodos,
            showTodoIcons: false,
            weekStartsMonday: weekStartsMonday,
            mode: CalendarViewMode.month,
            focused: morphMonth,
            monthNavigation: true,
            highlightedWeekStart: _highlightedWeekStart(weekStartsMonday),
            accentColor: accentColor,
          ),
          morphOverlay: morphLayer,
        );
      }

      return morphLayer;
    }

    return _calendarGrid(
      events: activeEvents,
      indicators: activeIndicators,
      todoMarkers: activeTodos,
      showTodoIcons: showTodoIcons,
      weekStartsMonday: weekStartsMonday,
      mode: _mode,
      focused: _mode == CalendarViewMode.year
          ? DateTime(_focused.year, 1, 1)
          : _focused,
      monthNavigation: _mode == CalendarViewMode.month,
      highlightedWeekStart: _highlightedWeekStart(weekStartsMonday),
      weekEntryFadeEnabled: !_skipWeekEntryFade,
      accentColor: accentColor,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (DevFlags.verboseSync) {
      final active = TickerMode.valuesOf(context).enabled;
      debugPrint(
        '[jank] CalendarPage.build() ran (preloaded shell branch, '
        'active=$active)',
      );
      ref.listen(calendarViewEventsProvider(_selectedCalendarId), (_, _) {
        debugPrint('[jank] CalendarPage: calendarViewEventsProvider changed');
      });
      ref.listen(calendarsProvider, (_, _) {
        debugPrint('[jank] CalendarPage: calendarsProvider changed');
      });
      ref.listen(settingsProvider, (_, _) {
        debugPrint('[jank] CalendarPage: settingsProvider changed');
      });
      ref.listen(calendarTodoMarkersProvider, (_, _) {
        debugPrint('[jank] CalendarPage: calendarTodoMarkersProvider changed');
      });
    }
    ref.listen<bool>(
      devSettingsProvider.select((s) => s.slowCalendarAnimations),
      (previous, next) {
        _syncMorphAnimationDurations();
      },
    );
    // Handles "Show in Calendar" from the notification popover.
    ref.listen<RevealRequest?>(revealRequestProvider, (previous, next) {
      if (next == null || next.type != RevealTargetType.event) return;
      final event = next.event!;
      ref.read(revealRequestProvider.notifier).state = null;
      unawaited(_revealCalendarEvent(event, day: next.day));
    });
    // The calendar hotkey's in-app path.
    ref.listen<QuickCaptureRequest?>(quickCaptureRequestProvider, (_, request) {
      if (request?.kind != QuickCaptureKind.calendar) return;
      _addEvent(draft: ref.read(calendarCaptureDraftProvider));
    });
    // The page stays mounted, and its cells read the clock only on build, so
    // rebuild when the day turns over to move the "today" marker.
    final today = ref.watch(todayProvider(0));

    // Editing the open calendar's overlay list, or any event write, reloads
    // these; keep drawing the old set meanwhile, and rebuild once, when the
    // new set lands.
    final eventsAsync = ref.watch(
      calendarViewEventsProvider(
        _selectedCalendarId,
      ).select(_heldThroughReload),
    );
    // This page is preloaded at app startup (see _preloadedShellPaths in
    // app_router.dart) and stays mounted in every other branch too — so an
    // unconditional watch here means every todo completion invalidating
    // allTodoTasksProvider (which calendarTodoMarkersProvider derives from)
    // rebuilds this whole page's grid off-screen, on whatever tab the user
    // is actually looking at. ShellBranchContainer already wraps the
    // inactive branches in TickerMode(enabled: false), so that's the signal
    // used here too: a change while offstage is only noted, and picked up
    // once this branch is active again — and only if there was one.
    ref.listen(calendarTodoMarkersProvider, (_, _) {
      if (_tickerMode?.value.enabled ?? true) {
        setState(() {});
      } else {
        _todoMarkersStale = true;
      }
    });
    final todosAsync = ref.read(calendarTodoMarkersProvider);
    final calendars = ref
        .watch(
          calendarsProvider.select(
            (async) => _DrawnCalendars(async.valueOrNull ?? const []),
          ),
        )
        .calendars;
    final settings =
        ref.watch(settingsProvider.settled).value ?? const AppSettings();
    _applySavedCalendarPreferences(
      ref.watch(settingsProvider.settled).valueOrNull,
      ref.read(calendarsProvider).valueOrNull,
    );
    // After the frame: no provider can change during a build.
    if (_appliedSavedCalendarView &&
        _selectedCalendarId != ref.read(calendarPageSelectionProvider)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref.read(calendarPageSelectionProvider.notifier).state =
            _selectedCalendarId;
      });
    }
    final weekStartsMonday = settings.weekStartsOnMonday;
    _workoutDays = settings.showWorkoutsOnCalendar
        ? (ref.watch(workoutDaysProvider.settled).valueOrNull ?? const {})
        : const {};

    final selectedCalendar = _selectedCalendarId == null
        ? null
        : calendars.cast<Calendar?>().firstWhere(
            (c) => c?.id == _selectedCalendarId,
            orElse: () => null,
          );
    final calendarAccentColor = selectedCalendar?.colorValue != null
        ? paletteColor(selectedCalendar!.colorValue!, context)
        : null;

    const indicators = <CalendarDayIndicator>[];

    // Groups rather than one Row: when a narrow window cannot hold them on one
    // line (a half-screen snap), the right-hand ones drop to lines of their
    // own instead of overflowing.
    final compact = context.isCompactWidth;
    // Stays put whichever period is on screen, so paging
    // ahead still shows where "now" is.
    // A faint accent wash at the toolbar controls' height and
    // corner radius, so it reads as one of them.
    final todayChip = Container(
      height: compact ? 30 : 34,
      padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 14),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.12),
        border: Border.all(
          color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.35),
        ),
        borderRadius: BorderRadius.circular(VoyagerTheme.fieldRadius),
      ),
      // Hugs the text; an aligned Container would take the
      // whole toolbar width.
      child: Center(
        widthFactor: 1,
        child: Text(
          _todayFormat.format(today),
          style:
              (compact
                      ? Theme.of(context).textTheme.labelMedium
                      : Theme.of(context).textTheme.titleSmall)
                  ?.copyWith(
                    fontWeight: FontWeight.w600,
                    // Darkened in light like Add event's label
                    // (BUG-214).
                    color: themedLabelInk(
                      Theme.of(context),
                      Theme.of(context).colorScheme.primary,
                    ),
                  ),
        ),
      ),
    );
    final periodHeader = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (ref.watch(devSettingsProvider).showCalendarInstantViewSwitch) ...[
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Instant Switch:',
                style: TextStyle(fontSize: 10, color: Colors.grey),
              ),
              const SizedBox(width: 4),
              GlassButton(
                onPressed: () => _instantSwitchToWeekView(weekStartsMonday),
                label: 'W',
                dense: true,
              ),
              const SizedBox(width: 4),
              GlassButton(
                onPressed: () => _instantSwitchToMonthView(weekStartsMonday),
                label: 'M',
                dense: true,
              ),
              const SizedBox(width: 4),
              GlassButton(
                onPressed: _instantSwitchToYearView,
                label: 'Y',
                dense: true,
              ),
            ],
          ),
          const SizedBox(width: 8),
        ],
        if (_isWeekMorphing)
          _buildMorphFocusHeader(context, weekStartsMonday)
        else if (_mode != CalendarViewMode.month && _dayViewDate == null)
          _buildFocusHeader(context, weekStartsMonday),
        // Off a phone, where the header is centred on a line of its own.
        if (!compact) const SizedBox(width: 8),
      ],
    );
    // Outlined in the view selector's style rather than a
    // filled plate, so it sits with the rest of the
    // toolbar; tinted like the selected calendar.
    final addEvent = Builder(
      key: _addEventButtonKey,
      builder: (_) {
        final style = OutlinedButton.styleFrom(
          // Light darkens a pale tint to read on cream
          // (BUG-214).
          foregroundColor: themedLabelInk(
            Theme.of(context),
            calendarAccentColor ?? Theme.of(context).colorScheme.primary,
            ),
          elevation: 0,
          // The view selector's height.
          fixedSize: const Size.fromHeight(34),
          visualDensity: VisualDensity.compact,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(VoyagerTheme.fieldRadius),
          ),
        );
        return ExcludeFocus(
          // Just the "+" on a phone, where the label cost the toolbar
          // a line of its own.
          child: compact
              ? OutlinedButton(
                  style: style.copyWith(
                    fixedSize: const WidgetStatePropertyAll(Size.square(34)),
                    minimumSize: const WidgetStatePropertyAll(Size.square(34)),
                    padding: const WidgetStatePropertyAll(EdgeInsets.zero),
                  ),
                  onPressed: _addEvent,
                  child: const Icon(
                    PhosphorIconsRegular.plus,
                    size: 18,
                    semanticLabel: 'Add event',
                  ),
                )
              : OutlinedButton.icon(
                  style: style,
                  onPressed: _addEvent,
                  icon: const Icon(PhosphorIconsRegular.plus, size: 16),
                  label: const Text('Add event'),
                ),
        );
      },
    );
    final showPeriodHeader =
        _isWeekMorphing ||
        (_mode != CalendarViewMode.month && _dayViewDate == null) ||
        ref.watch(devSettingsProvider).showCalendarInstantViewSwitch;
    // On a phone, two lines in place of three or four: the view switch with
    // Add event, then the calendar picker with today's date. The week and
    // year headers take a third only in those views.
    final Widget toolbar = compact
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Add event drops below the view switch rather than
              // overflowing when a narrow phone can't hold both (BUG-390).
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                runSpacing: 6,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildViewModeSelector(
                        weekStartsMonday,
                        accentColor: calendarAccentColor,
                      ),
                      _buildGoToTodayButton(weekStartsMonday),
                    ],
                  ),
                  addEvent,
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Flexible(child: _buildCalendarSelector(context, calendars)),
                  const SizedBox(width: 8),
                  todayChip,
                ],
              ),
              if (showPeriodHeader) ...[
                const SizedBox(height: 6),
                Center(child: periodHeader),
              ],
            ],
          )
        : _CalendarToolbar(
            children: [
              // A Wrap, so in a narrow window the calendar picker drops
              // below the view switch instead of overflowing (BUG-390).
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _buildViewModeSelector(
                    weekStartsMonday,
                    accentColor: calendarAccentColor,
                  ),
                  _buildGoToTodayButton(weekStartsMonday),
            const SizedBox(width: 8),
                  _buildCalendarSelector(context, calendars),
          ],
              ),
              todayChip,
              periodHeader,
              addEvent,
      ],
    );
    final area = eventsAsync.when(
      data: (events) {
        final rawTodos = todosAsync.valueOrNull ?? const <CalendarTodoMarker>[];
        final showTodos =
            _selectedCalendarId == null ||
            _selectedCalendarId == defaultCalendarIdFor(calendars, settings);
        final todos = showTodos ? rawTodos : const <CalendarTodoMarker>[];
        final calendarEvents = _isWeekMorphing && _weekMorphEvents != null
            ? _weekMorphEvents!
            : _isZooming && _morphEvents != null
            ? _morphEvents!
            : events;
        if (!_isZooming && !_isWeekMorphing) {
          _latestEvents = events;
          _latestIndicators = indicators;
          _latestTodos = todos;
        }
        return CalendarEventTapScope(
          tapState: _eventTapState,
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (event) {
              _lastPointerDown = event.position;
            },
            child: NotificationListener<OverscrollNotification>(
              onNotification: _scrollPageOnOverscroll,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  _refreshLayoutCache(constraints.biggest);
                  return KeyedSubtree(
                    key: _calendarAreaKey,
                    child: _buildMainCalendar(
                      events: calendarEvents,
                      indicators: indicators,
                      todoMarkers: todos,
                      weekStartsMonday: weekStartsMonday,
                      accentColor: calendarAccentColor,
                    ),
                  );
                },
              ),
            ),
          ),
        );
      },
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('$e')),
    );

    // A phone's grid reaches nearly to the screen edges: the card inside it
    // already has its own padding.
    final gridPadding = compact
        ? const EdgeInsets.fromLTRB(4, 0, 4, 8)
        : const EdgeInsets.fromLTRB(16, 0, 16, 16);
    return CalendarKeyboardShortcuts(
      navigateLeftKey: settings.calendarNavigateLeftKey,
      navigateRightKey: settings.calendarNavigateRightKey,
      onNavigate: (delta) =>
          _shiftFocus(delta, weekStartsMonday: weekStartsMonday),
      child: Stack(
        children: [
          const Positioned(left: 0, top: 0, child: _EventPanelWarmup()),
          // The calendar fills what the toolbar leaves, down to a minimum:
          // below that (landscape, a small phone) the page scrolls (BUG-608).
          CustomScrollView(
            controller: _pageScrollController,
            slivers: [
              SliverPadding(
                padding: compact
                    ? const EdgeInsets.fromLTRB(8, 4, 8, 8)
                    : const EdgeInsets.all(16),
                sliver: SliverToBoxAdapter(
                  // The controls are a fixed 34px tall.
                  child: MediaQuery.withClampedTextScaling(
                    maxScaleFactor: _maxToolbarTextScale,
                    child: toolbar,
                  ),
                ),
              ),
              SliverLayoutBuilder(
                builder: (context, constraints) {
                  // Short by a rounding error, so a page that fits never has
                  // an extent to scroll.
                  final room =
                      constraints.viewportMainAxisExtent -
                      constraints.precedingScrollExtent -
                      gridPadding.bottom -
                      precisionErrorTolerance;
                  return SliverPadding(
                    padding: gridPadding,
                    sliver: SliverToBoxAdapter(
                      child: SizedBox(
                        height: max(calendarMinAreaHeight, room),
                        child: ScrollConfiguration(
                          // Clamped, not bouncing, where the page scrolls too:
                          // only then is a drag past the end reported, for
                          // [_scrollPageOnOverscroll].
                          behavior: ScrollConfiguration.of(context).copyWith(
                            physics: room < calendarMinAreaHeight
                                ? const ClampingScrollPhysics()
                                : null,
                          ),
                          // Cells, labels and the view morphs are laid out from
                          // text measured at its own size, in cells with no
                          // room for a larger one (BUG-609).
                          child: MediaQuery.withNoTextScaling(child: area),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// Shared style helpers (used by _CalendarPageState and CalendarMorphWarmup)
// =============================================================================

(TextStyle compact, TextStyle full) _calendarWeekdayMorphStyles(
  BuildContext context, {
  Color? accentColor,
}) {
  final full = calendarWeekdayLabelStyle(context, accentColor: accentColor);
  final compact = calendarWeekdayLabelStyle(
    context,
    fontSize: MonthDayCellStyle.compact.fontSize,
    accentColor: accentColor,
  ).copyWith(inherit: false);
  return (compact, full);
}

(TextStyle yearMonth, TextStyle monthTitle) _calendarTitleMorphStyles(
  BuildContext context, {
  Color? accentColor,
}) {
  final color = calendarTitleAccentColor(context, accentColor: accentColor);
  final yearMonth = MonthTitleHeader.yearTileMonthNameStyle(
    context,
    titleColor: accentColor,
  );
  final monthTitle = Theme.of(context).textTheme.titleSmall!.copyWith(
    fontSize: MonthTitleHeader.titleFontSizeFor(context),
    color: color,
  );
  return (yearMonth, monthTitle);
}

/// Analytically computes 42 source [Rect]s for a year-tile given its geometry.
List<Rect> _calendarWarmupSourceRects(
  Rect tileRect,
  TextStyle yearTitleStyle,
  TextStyle compactWeekdayStyle,
) {
  const tilePadding = 6.0;
  final titleHeight = MonthTitleHeader.measureTitleText(
    yearTitleStyle,
    'June',
  ).height;
  final weekdayHeight = WeekdayHeaderRow.totalHeight(
    compactWeekdayStyle,
    useSingleLetterLabels: true,
  );
  final gridLeft = tileRect.left + tilePadding;
  final gridTop =
      tileRect.top +
      tilePadding +
      titleHeight +
      MonthTitleHeader.titleGap +
      weekdayHeight;
  final gridW = tileRect.width - tilePadding * 2;
  final gridH = tileRect.height - (gridTop - tileRect.top) - tilePadding;
  final cellW = gridW / 7;
  final cellH = gridH / 6;
  return List.generate(
    42,
    (i) => Rect.fromLTWH(
      gridLeft + (i % 7) * cellW,
      gridTop + (i ~/ 7) * cellH,
      cellW,
      cellH,
    ),
  );
}

// =============================================================================
// CalendarLayoutCache — pre-computed morph geometry, zero render-object reads
// =============================================================================

/// Analytically pre-computes all geometry needed for the year↔month morph
/// animations so that neither the forward nor the reverse path needs to
/// measure any render objects at tap time.
///
/// All coordinates are in calendar-area-local space.  The cache is keyed on
/// [areaSize]; call [compute] again whenever the area resizes.
class CalendarLayoutCache {
  const CalendarLayoutCache._({
    required this.areaSize,
    required this.tileBounds,
    required this.tileSourceRects,
    required this.yearMaxScroll,
    required this.destRects,
    required this.monthCellRects,
    required this.weekColumnRects,
    required this.monthCardRect,
    required this.weekAreaRect,
    required this.monthWeekdayHeaderY,
    required this.weekWeekdayHeaderY,
    required this.monthMorphEventMetrics,
  });

  /// The area size this cache was built for.
  final Size areaSize;

  /// Outer bounding [Rect] of each of the 12 year-grid tiles (index = month−1).
  final List<Rect> tileBounds;

  /// 42 source-cell [Rect]s inside each tile's [MonthDayGrid] (index = month−1).
  final List<List<Rect>> tileSourceRects;

  /// How far the year grid scrolls: 0 where all twelve tiles fit the area.
  final double yearMaxScroll;

  /// Where [month]'s tile and its cells are with the year grid scrolled to
  /// [scroll], and the zoom that takes the tile to the full area.
  ({Rect bounds, List<Rect> cells, Matrix4 zoom}) yearTile(
    int month,
    double scroll,
  ) {
    final shift = Offset(0, -scroll.clamp(0.0, yearMaxScroll));
    final bounds = tileBounds[month - 1].shift(shift);
    return (
      bounds: bounds,
      cells: [for (final cell in tileSourceRects[month - 1]) cell.shift(shift)],
      zoom: _zoomMatrixForTile(bounds, areaSize),
    );
  }

  /// [current] if it shows all of [month]'s tile, else an offset that centres
  /// it.
  double yearScrollShowing(int month, double current) {
    final tile = tileBounds[month - 1];
    final offset = current.clamp(0.0, yearMaxScroll);
    if (tile.top >= offset && tile.bottom <= offset + areaSize.height) {
      return offset;
    }
    return (tile.center.dy - areaSize.height / 2).clamp(0.0, yearMaxScroll);
  }

  /// 42 destination-cell [Rect]s for the full-screen month view.
  final List<Rect> destRects;

  /// Same as [destRects] — every day cell in the month grid.
  final List<Rect> monthCellRects;

  /// Seven column [Rect]s for the week view day area.
  final List<Rect> weekColumnRects;

  /// Bounding box of the month view [Card] (area-local).
  final Rect monthCardRect;

  /// Flat bounding box of the week view (area-local).
  final Rect weekAreaRect;

  /// Top [Y] of the weekday label row in month view (area-local).
  final double monthWeekdayHeaderY;

  /// Top [Y] of the weekday label row in week view (area-local).
  final double weekWeekdayHeaderY;

  /// Frozen event-bar metrics indexed by event count (0…5) for month→year morph.
  final List<MorphDayEventFrozenMetrics> monthMorphEventMetrics;

  MorphDayEventFrozenMetrics morphEventMetricsFor(int eventCount) =>
      monthMorphEventMetrics[eventCount.clamp(
        0,
        MorphDayEventStack.maxMonthEvents,
      )];

  /// Gap below weekday labels in week view — must match [calendarWeekHeaderGap].
  static const weekHeaderGap = calendarWeekHeaderGap;

  /// Builds the cache from [areaSize] and resolved text styles.
  ///
  /// Pure math — no widget mounting, no frame waits, no render-object reads.
  factory CalendarLayoutCache.compute({
    required Size areaSize,
    required TextStyle yearTileNameStyle,
    required TextStyle compactWeekdayStyle,
    required TextStyle fullTitleStyle,
    required TextStyle fullWeekdayStyle,
    required TextStyle weekWeekdayStyle,
  }) {
    final year = CalendarYearGridLayout.compute(
      areaSize,
      monthNameStyle: yearTileNameStyle,
      weekdayStyle: compactWeekdayStyle,
    );

    final tileBounds = <Rect>[];
    final tileSourceRects = <List<Rect>>[];

    for (var i = 0; i < 12; i++) {
      final tileRect = year.tileRect(i);
      tileBounds.add(tileRect);
      tileSourceRects.add(
        _calendarWarmupSourceRects(
          tileRect,
          yearTileNameStyle,
          compactWeekdayStyle,
        ),
      );
    }

    final destRects = MonthTitleHeader.dayCellRects(
      areaSize,
      fullTitleStyle,
      weekdayLabelStyle: fullWeekdayStyle,
    );

    final weekColumnRects = _weekColumnRects(areaSize, weekWeekdayStyle);
    final monthWeekdayHeaderY = MonthTitleHeader.weekdayHeaderY(fullTitleStyle);
    final monthCardRect = Rect.fromLTWH(0, 0, areaSize.width, areaSize.height);
    final weekAreaRect = monthCardRect;
    final monthMorphEventMetrics = calendarMorphEventFrozenMetrics(
      monthCellOuterHeight: destRects.first.height,
    );

    return CalendarLayoutCache._(
      areaSize: areaSize,
      tileBounds: tileBounds,
      tileSourceRects: tileSourceRects,
      yearMaxScroll: year.maxScroll,
      destRects: destRects,
      monthCellRects: destRects,
      weekColumnRects: weekColumnRects,
      monthCardRect: monthCardRect,
      weekAreaRect: weekAreaRect,
      monthWeekdayHeaderY: monthWeekdayHeaderY,
      weekWeekdayHeaderY: calendarWeekHeaderTopPadding,
      monthMorphEventMetrics: monthMorphEventMetrics,
    );
  }

  static List<Rect> _weekColumnRects(
    Size areaSize,
    TextStyle weekdayStyle, {
    double? allDayShelfHeight,
  }) {
    return CalendarWeekLayoutMetrics.compute(
      areaSize: areaSize,
      weekdayStyle: weekdayStyle,
      allDayShelfHeight: allDayShelfHeight,
    ).dayColumnRects;
  }

  /// Week column [Rect]s for month↔week morph — pass the live all-day shelf
  /// height so the animation lands on the same geometry as [CalendarWeekTimeline].
  static List<Rect> weekColumnRectsFor({
    required Size areaSize,
    required TextStyle weekdayStyle,
    required double allDayShelfHeight,
  }) => _weekColumnRects(
    areaSize,
    weekdayStyle,
    allDayShelfHeight: allDayShelfHeight,
  );

  static Matrix4 _zoomMatrixForTile(Rect tileRect, Size areaSize) {
    final sx = areaSize.width / tileRect.width;
    final sy = areaSize.height / tileRect.height;
    return Matrix4.identity()
      ..translateByDouble(-tileRect.left * sx, -tileRect.top * sy, 0, 1)
      ..scaleByDouble(sx, sy, 1, 1);
  }
}

// =============================================================================
// CalendarMorphWarmup — placed in AppShell so GPU shaders compile at login
// =============================================================================

/// Renders the calendar morph stack for seven frames immediately after login
/// so the GPU rasteriser compiles all shaders before the user first opens the
/// calendar.  Uses [Opacity] (not [Offstage]) so painting actually occurs.
///
/// Steps 0-2 render with [morphReverse]=false at t = 0.05, 0.20, 0.35.
/// Steps 3-6 render with [morphReverse]=true at t = 0.05, 0.20, 0.35, 0.0.
class CalendarMorphWarmup extends StatefulWidget {
  const CalendarMorphWarmup({super.key});

  @override
  State<CalendarMorphWarmup> createState() => _CalendarMorphWarmupState();
}

class _CalendarMorphWarmupState extends State<CalendarMorphWarmup>
    with SingleTickerProviderStateMixin {
  static const _areaSize = Size(900, 700);
  static const _tileRect = Rect.fromLTWH(16, 120, 200, 148);

  static const _forwardT = [0.05, 0.20, 0.35];
  static const _reverseT = [0.05, 0.20, 0.35, 0.0];

  late final AnimationController _controller;
  bool _done = false;

  // 3 forward paint frames + 4 reverse paint frames.
  int _step = 0;
  bool _morphReverse = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    );
    if (DevFlags.disableCache) {
      _done = true;
      return;
    }
    _controller.value = _forwardT.first;
    WidgetsBinding.instance.addPostFrameCallback(_advanceWarmup);
  }

  void _advanceWarmup(Duration _) {
    if (!mounted || DevFlags.disableCache) return;
    if (_step >= _forwardT.length + _reverseT.length) {
      setState(() => _done = true);
      return;
    }
    if (_step == _forwardT.length) {
      setState(() => _morphReverse = true);
    }
    _controller.value = _step < _forwardT.length
        ? _forwardT[_step]
        : _reverseT[_step - _forwardT.length];
    setState(() {});
    _step++;
    WidgetsBinding.instance.addPostFrameCallback(_advanceWarmup);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  static Matrix4 _zoomMatrix(Rect tileRect, Size areaSize) {
    final sx = areaSize.width / tileRect.width;
    final sy = areaSize.height / tileRect.height;
    return Matrix4.identity()
      ..translateByDouble(-tileRect.left * sx, -tileRect.top * sy, 0, 1)
      ..scaleByDouble(sx, sy, 1, 1);
  }

  @override
  Widget build(BuildContext context) {
    if (_done || DevFlags.disableCache) return const SizedBox.shrink();

    final (compact, full) = _calendarWeekdayMorphStyles(context);
    final (yearName, monthTitle) = _calendarTitleMorphStyles(context);
    final morphMonth = DateTime(DateTime.now().year, 6, 1);
    final dates = monthGridDates(morphMonth, weekStartsMonday: true);
    final sourceRects = _calendarWarmupSourceRects(
      _tileRect,
      yearName,
      compact,
    );
    final destRects = MonthTitleHeader.dayCellRects(
      _areaSize,
      monthTitle,
      weekdayLabelStyle: full,
    );
    final monthMorphEventMetrics = calendarMorphEventFrozenMetrics(
      monthCellOuterHeight: destRects.first.height,
    );

    // For the reverse frames the tween must run zoomed→identity so the GPU
    // compiles the inverted matrix interpolation code path.
    final yearTween = _morphReverse
        ? Matrix4Tween(
            begin: _zoomMatrix(_tileRect, _areaSize),
            end: Matrix4.identity(),
          )
        : Matrix4Tween(
            begin: Matrix4.identity(),
            end: _zoomMatrix(_tileRect, _areaSize),
          );

    // SizedBox.shrink + OverflowBox renders the warmup widget at its real size
    // while occupying zero layout space.  Opacity > 0 ensures actual painting
    // so Skia/Impeller pipeline shaders are compiled on this frame.
    return SizedBox.shrink(
      child: OverflowBox(
        alignment: Alignment.topLeft,
        maxWidth: _areaSize.width,
        maxHeight: _areaSize.height,
        child: IgnorePointer(
          child: Opacity(
            opacity: 1 / 255,
            child: _MorphAnimationLayer(
              // ValueKey forces a full rebuild when morphReverse flips so that
              // _MorphAnimationLayerState.initState re-runs with the new flag.
              key: ValueKey(_morphReverse),
              controller: _controller,
              yearTween: yearTween,
              sourceRects: sourceRects,
              destRects: destRects,
              morphReverse: _morphReverse,
              tileRect: _tileRect,
              areaSize: _areaSize,
              morphMonth: morphMonth,
              dates: dates,
              weekStartsMonday: true,
              compactWeekdayStyle: compact,
              fullWeekdayStyle: full,
              yearMonthNameStyle: yearName,
              monthTitleStyle: monthTitle,
              chainedYearWeekTransition: false,
              yearGrid: CalendarGrid(
                mode: CalendarViewMode.year,
                focused: DateTime(morphMonth.year, 1, 1),
                events: const [],
                indicators: const [],
                weekStartsMonday: true,
                onDayTap: (_) {},
                onMonthTap: (_) {},
                hiddenMonth: _morphReverse ? morphMonth : null,
              ),
              events: const [],
              todoMarkers: const [],
              monthMorphEventMetrics: monthMorphEventMetrics,
            ),
          ),
        ),
      ),
    );
  }
}

// =============================================================================
// Morph animation primitives
// =============================================================================

/// Provides morph progress to descendant [_MorphCell]s.
///
/// [t] drives layout (source → dest rects). [styleT] drives visuals: 0 = compact
/// year tile, 1 = full month view (inverted during month→year reverse).
class _MorphProgress extends InheritedWidget {
  const _MorphProgress({
    required this.t,
    required this.styleT,
    required this.morphReverse,
    required this.dividerColor,
    required this.adjacentColor,
    required this.monthMorphEventMetrics,
    required this.chainedYearWeekTransition,
    required this.yearEventDotsOpacity,
    required this.monthNumbersAtStart,
    this.accentColor,
    required super.child,
  });

  final double t;
  final double styleT;
  final bool morphReverse;

  /// Pre-computed once per frame so the 42 [_MorphCell]s don't each call
  /// [Theme.of] / allocate a new [Color] on every animation tick.
  final Color dividerColor;
  final Color adjacentColor;

  /// Event-bar metrics indexed by event count — from [CalendarLayoutCache].
  final List<MorphDayEventFrozenMetrics> monthMorphEventMetrics;

  /// True during the year zoom leg of a chained week↔year transition.
  final bool chainedYearWeekTransition;

  /// Fades year-tile event dots in/out during chained week↔year zoom.
  final double yearEventDotsOpacity;

  /// Whether the month end's cells are [calendarMonthCellIsNarrow].
  final bool monthNumbersAtStart;

  /// Selected calendar's color; falls back to the theme accent when null.
  final Color? accentColor;

  static _MorphProgress of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_MorphProgress>()!;

  @override
  bool updateShouldNotify(_MorphProgress old) =>
      old.t != t ||
      old.styleT != styleT ||
      old.morphReverse != morphReverse ||
      old.chainedYearWeekTransition != chainedYearWeekTransition ||
      old.yearEventDotsOpacity != yearEventDotsOpacity ||
      old.accentColor != accentColor;
}

/// Bifurcated morph stack — isolated from parent rebuilds during the animation.
class _MorphAnimationLayer extends StatefulWidget {
  const _MorphAnimationLayer({
    super.key,
    required this.controller,
    required this.yearTween,
    required this.sourceRects,
    required this.destRects,
    required this.morphReverse,
    required this.tileRect,
    required this.areaSize,
    required this.morphMonth,
    required this.dates,
    required this.weekStartsMonday,
    required this.compactWeekdayStyle,
    required this.fullWeekdayStyle,
    required this.yearMonthNameStyle,
    required this.monthTitleStyle,
    required this.yearGrid,
    required this.events,
    required this.todoMarkers,
    required this.monthMorphEventMetrics,
    this.indicators = const [],
    this.workoutDays = const {},
    this.highlightedWeekStart,
    this.chainedYearWeekTransition = false,
    this.accentColor,
  });

  final AnimationController controller;
  final Matrix4Tween yearTween;
  final List<Rect> sourceRects;
  final List<Rect> destRects;
  final bool morphReverse;
  final Rect tileRect;
  final Size areaSize;
  final DateTime morphMonth;
  final List<DateTime> dates;
  final bool weekStartsMonday;
  final TextStyle compactWeekdayStyle;
  final TextStyle fullWeekdayStyle;
  final TextStyle yearMonthNameStyle;
  final TextStyle monthTitleStyle;
  final Widget yearGrid;

  /// Selected calendar's color, threaded to the "today" circle during the
  /// morph. Falls back to the theme accent when null.
  final Color? accentColor;
  final List<CalendarEvent> events;
  final List<CalendarDayIndicator> indicators;
  final List<CalendarTodoMarker> todoMarkers;
  final List<MorphDayEventFrozenMetrics> monthMorphEventMetrics;
  final bool chainedYearWeekTransition;

  /// Days whose workout marker grows in (or out) with the month styling.
  final Set<DateTime> workoutDays;

  /// Today's week, when the month view highlights it. Year tiles never do, so
  /// the highlight fades with styleT.
  final DateTime? highlightedWeekStart;

  @override
  State<_MorphAnimationLayer> createState() => _MorphAnimationLayerState();
}

class _MorphAnimationLayerState extends State<_MorphAnimationLayer> {
  late final List<Widget> _cellChildren;
  late final Widget _yearGridChild;
  late final Matrix4 _yearMatrixBegin;
  late final Matrix4 _yearMatrixEnd;

  /// Mutated in-place each frame — no [Matrix4] allocation during the morph.
  final _yearTransform = Matrix4.identity();
  late final Rect _fullAreaRect;
  late final Rect _sourceTitleRect;
  late final Rect _destTitleRect;
  late final Rect _sourceWeekdayRect;
  late final Rect _destWeekdayRect;
  late final List<WeekdayMorphMetrics> _weekdayMetrics;
  late final String _monthName;
  late final double _navCenterYBegin;
  late final double _navCenterYEnd;
  late final bool _monthNumbersAtStart;

  @override
  void initState() {
    super.initState();
    _yearGridChild = widget.yearGrid;
    _yearMatrixBegin = Matrix4.copy(widget.yearTween.begin!);
    _yearMatrixEnd = Matrix4.copy(widget.yearTween.end!);
    _fullAreaRect = Rect.fromLTWH(
      0,
      0,
      widget.areaSize.width,
      widget.areaSize.height,
    );

    final tileCellRects = widget.morphReverse
        ? widget.destRects
        : widget.sourceRects;
    final monthCellRects = widget.morphReverse
        ? widget.sourceRects
        : widget.destRects;

    _monthNumbersAtStart = calendarMonthCellIsNarrow(
      calendarMonthCellLayoutWidth(monthCellRects.first.width),
    );

    _sourceWeekdayRect = MorphWeekdayHeader.rowRectFromDayCells(
      tileCellRects,
      widget.compactWeekdayStyle,
      useSingleLetterLabels: true,
    );
    _destWeekdayRect = MorphWeekdayHeader.rowRectFromDayCells(
      monthCellRects,
      widget.fullWeekdayStyle,
    );

    _monthName = _mmmmFormat.format(widget.morphMonth);

    final yearTitleSize = MonthTitleHeader.measureTitleText(
      widget.yearMonthNameStyle,
      MonthTitleHeader.heightReferenceText,
    );
    final tileHeaderTop = widget.tileRect.top + 6;
    _sourceTitleRect = Rect.fromLTWH(
      widget.tileRect.left + 6,
      tileHeaderTop,
      widget.tileRect.width - 12,
      yearTitleSize.height,
    );
    _destTitleRect = Rect.fromLTWH(
      MonthTitleHeader.cardPadding,
      MonthTitleHeader.cardPadding,
      widget.areaSize.width - MonthTitleHeader.cardPadding * 2,
      MonthTitleHeader.preferredHeight(widget.monthTitleStyle),
    );

    _weekdayMetrics = WeekdayMorphMetrics.columnsFor(
      weekStartsMonday: widget.weekStartsMonday,
      compactStyle: widget.compactWeekdayStyle,
      fullStyle: widget.fullWeekdayStyle,
    );

    _navCenterYBegin = MonthTitleHeader.textVisualCenterDy(
      widget.yearMonthNameStyle,
      _monthName,
    );
    _navCenterYEnd = MonthTitleHeader.textVisualCenterDy(
      widget.monthTitleStyle,
      _monthName,
    );

    final packedWeeks = List.generate(6, (row) {
      return calendarPackWeekEvents(
        widget.dates.sublist(row * 7, row * 7 + 7),
        widget.events,
      );
    });

    // The month end's cell, which the grid hands over to: titles follow its
    // "+N" cut-off, not the zoom's own.
    final shown = calendarMonthCellsShownEvents(
      [for (final week in packedWeeks) ...week],
      dates: widget.dates,
      indicators: widget.indicators,
      cellHeight: calendarMonthCellLayoutHeight(monthCellRects.first.height),
    );
    _cellChildren = [
      for (var i = 0; i < 42; i++)
        LayoutId(
          id: i,
          child: _MorphCell(
            key: ValueKey(widget.dates[i]),
            date: widget.dates[i],
            month: widget.morphMonth,
            events: packedWeeks[i ~/ 7][i % 7],
            isFirstColumn: i % 7 == 0,
            previousDayShown: i == 0 ? null : shown[i - 1],
            todoMarkers: calendarTodoMarkersForDay(
              widget.todoMarkers,
              widget.dates[i],
            ),
            hasWorkout: widget.workoutDays.contains(
              DateUtils.dateOnly(widget.dates[i].toLocal()),
            ),
            weekHighlightAlpha: calendarFocusedWeekHighlightAlpha(
              date: widget.dates[i],
              month: widget.morphMonth,
              weekStart: widget.highlightedWeekStart,
            ),
          ),
        ),
    ];
  }

  void _applyYearTransform(double t) {
    final out = _yearTransform.storage;
    final a = _yearMatrixBegin.storage;
    final b = _yearMatrixEnd.storage;
    for (var i = 0; i < 16; i++) {
      out[i] = a[i] + (b[i] - a[i]) * t;
    }
  }

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: IgnorePointer(
        child: AnimatedBuilder(
          animation: widget.controller,
          child: _yearGridChild,
          builder: (context, yearGridChild) {
            final t = Curves.easeInOutCubic.transform(widget.controller.value);
            final yearEventDotsOpacity = widget.chainedYearWeekTransition
                ? (widget.morphReverse ? t : (1.0 - t))
                : 1.0;
            final bgRect = widget.morphReverse
                ? Rect.lerp(_fullAreaRect, widget.tileRect, t)!
                : Rect.lerp(widget.tileRect, _fullAreaRect, t)!;
            final titleRect = widget.morphReverse
                ? Rect.lerp(_destTitleRect, _sourceTitleRect, t)!
                : Rect.lerp(_sourceTitleRect, _destTitleRect, t)!;
            final navOpacity = widget.morphReverse ? 1.0 - t : t;
            final navSpread = navOpacity;
            final styleT = widget.morphReverse ? 1.0 - t : t;
            _applyYearTransform(t);

            final weekdayRect = widget.morphReverse
                ? Rect.lerp(_destWeekdayRect, _sourceWeekdayRect, t)!
                : Rect.lerp(_sourceWeekdayRect, _destWeekdayRect, t)!;

            return _MorphProgress(
              t: t,
              styleT: styleT,
              morphReverse: widget.morphReverse,
              dividerColor: Theme.of(context).dividerColor,
              adjacentColor: calendarAdjacentMonthColor(context),
              monthMorphEventMetrics: widget.monthMorphEventMetrics,
              chainedYearWeekTransition: widget.chainedYearWeekTransition,
              yearEventDotsOpacity: yearEventDotsOpacity,
              monthNumbersAtStart: _monthNumbersAtStart,
              accentColor: widget.accentColor,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Transform(
                    transform: _yearTransform,
                    child: widget.chainedYearWeekTransition
                        ? CalendarMorphYearDotsOpacity(
                            opacity: yearEventDotsOpacity,
                            child: yearGridChild!,
                          )
                        : yearGridChild!,
                  ),
                  Positioned(
                    left: bgRect.left,
                    top: bgRect.top,
                    width: bgRect.width,
                    height: bgRect.height,
                    child: Card(
                      margin: EdgeInsets.zero,
                      color: Colors.transparent,
                      shadowColor: Colors.transparent,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(18),
                        side: BorderSide(
                          color: Color.lerp(
                            Colors.transparent,
                            Theme.of(context).dividerColor,
                            widget.morphReverse ? t : (1.0 - t),
                          )!,
                        ),
                      ),
                      child: const SizedBox.expand(),
                    ),
                  ),
                  CustomMultiChildLayout(
                    delegate: _MorphLayoutDelegate(
                      sourceRects: widget.sourceRects,
                      destRects: widget.destRects,
                      t: t,
                    ),
                    children: _cellChildren,
                  ),
                  Positioned(
                    left: titleRect.left,
                    top: titleRect.top,
                    width: titleRect.width,
                    height: titleRect.height,
                    child: MorphMonthTitle(
                      month: widget.morphMonth,
                      monthName: _monthName,
                      styleT: styleT,
                      yearTitleStyle: widget.yearMonthNameStyle,
                      monthTitleStyle: widget.monthTitleStyle,
                      navOpacity: navOpacity,
                      navSpread: navSpread,
                      navCenterY: lerpDouble(
                        _navCenterYBegin,
                        _navCenterYEnd,
                        styleT,
                      ),
                    ),
                  ),
                  Positioned(
                    left: weekdayRect.left,
                    top: weekdayRect.top,
                    width: weekdayRect.width,
                    height: weekdayRect.height,
                    child: MorphWeekdayHeader(
                      columns: _weekdayMetrics,
                      styleT: styleT,
                      compactStyle: widget.compactWeekdayStyle,
                      fullStyle: widget.fullWeekdayStyle,
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Positions 42 children by lerping their bounds from [sourceRects] →
/// [destRects] as [t] goes from 0 → 1.
class _MorphLayoutDelegate extends MultiChildLayoutDelegate {
  _MorphLayoutDelegate({
    required this.sourceRects,
    required this.destRects,
    required this.t,
  });

  final List<Rect> sourceRects;
  final List<Rect> destRects;
  final double t;

  @override
  void performLayout(Size size) {
    final count = sourceRects.length;
    for (var i = 0; i < count; i++) {
      final rect = Rect.lerp(sourceRects[i], destRects[i], t)!;
      layoutChild(i, BoxConstraints.tight(rect.size));
      positionChild(i, rect.topLeft);
    }
  }

  @override
  bool shouldRelayout(_MorphLayoutDelegate old) => old.t != t;
}

/// A single calendar day cell that morphs between the compact year-tile style
/// (styleT = 0) and the full month-view style (styleT = 1).
///
/// Layout position/size uses animation [t] via [_MorphLayoutDelegate].
/// Visual properties use [styleT] from [_MorphProgress] so month→year reverse
/// starts at full-month styling and ends at compact year styling.
class _MorphCell extends StatelessWidget {
  const _MorphCell({
    super.key,
    required this.date,
    required this.month,
    required this.events,
    required this.isFirstColumn,
    required this.previousDayShown,
    required this.todoMarkers,
    required this.hasWorkout,
    required this.weekHighlightAlpha,
  });

  final DateTime date;
  final DateTime month;
  final List<CalendarEvent?> events;
  final bool isFirstColumn;
  final List<CalendarEvent?>? previousDayShown;
  final List<CalendarTodoMarker> todoMarkers;
  final bool hasWorkout;

  /// The month view's current-week fill for this cell, scaled by styleT.
  final double weekHighlightAlpha;

  static const _compactFontSize = 7.0;
  static const _fullFontSize = 15.0;

  static double _dayFontSize(double styleT) =>
      lerpDouble(_compactFontSize, _fullFontSize, styleT)!;

  /// Matches [CalendarDayNumber] diameter: fontSize + (compact ? 5 : 8).
  static double _dayLayoutDiameter(double fontSize) =>
      fontSize + (fontSize <= 9 ? 5 : 8);

  /// Year-tile day vertical alignment — matches [CalendarDayCell] compact column.
  static Alignment _yearDayAlignment({
    required double cellHeight,
    required double daySize,
    required bool hasEvents,
  }) {
    if (!hasEvents) return Alignment.center;
    const gap = 1.0;
    const dotHeight = 2.0;
    final blockHeight = daySize + gap + dotHeight;
    final blockTop = (cellHeight - blockHeight) / 2;
    final dayCenterY = blockTop + daySize / 2;
    final alignY = ((dayCenterY / cellHeight) * 2 - 1).clamp(-1.0, 1.0);
    return Alignment(0, alignY);
  }

  // Cell margin (creates the gap between adjacent cells).
  static const _compactCellMargin = 0.0; // compact.cellMargin.top
  static const _fullCellMargin = 1.0; // full.cellMargin.top
  // Cell padding (inset inside the border, before the day number).
  static final _compactCellPadding = MonthDayCellStyle.compact.cellPadding;
  static final _fullCellPadding = MonthDayCellStyle.full.cellPadding;

  Widget? _morphTodoOverlay({
    required _MorphProgress progress,
    required double styleT,
    required bool inMonth,
  }) {
    if (todoMarkers.isEmpty) {
      return null;
    }
    final iconProgress = calendarMorphTodoIconProgress(
      morphReverse: progress.morphReverse,
      styleT: styleT,
    );
    if (iconProgress <= 0) return null;
    return Positioned(
      right: 0,
      bottom: 0,
      child: Opacity(
        opacity:
            iconProgress * (inMonth ? 1.0 : calendarAdjacentMonthEventOpacity),
        child: Transform.scale(
          scale: iconProgress,
          alignment: Alignment.bottomRight,
          child: CalendarDayTodoIcons(markers: todoMarkers),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final progress = _MorphProgress.of(context);
    final styleT = progress.styleT;
    // styleT 0 = compact year tile, 1 = full month cell.
    final dayFontSize = _dayFontSize(styleT);
    final cellMargin =
        _compactCellMargin + (_fullCellMargin - _compactCellMargin) * styleT;

    final borderRadius =
        MonthDayCellStyle.compact.borderRadius +
        (MonthDayCellStyle.full.borderRadius -
                MonthDayCellStyle.compact.borderRadius) *
            styleT;

    final inMonth = date.month == month.month;
    final adjacentFade = inMonth ? 1.0 : calendarAdjacentMonthEventOpacity;
    final compactBorderAlpha = MonthDayCellStyle.compact.borderOpacity;
    final fullBorderAlpha = inMonth
        ? MonthDayCellStyle.full.borderOpacity
        : calendarAdjacentMonthBorderOpacity;
    // Colors computed once per frame by the AnimatedBuilder and threaded down
    // via _MorphProgress — avoids 42× Theme.of lookups on every animation tick.
    final fullBorderColor = inMonth
        ? progress.dividerColor
        : progress.adjacentColor;
    final borderAlpha =
        compactBorderAlpha + (fullBorderAlpha - compactBorderAlpha) * styleT;
    final highlightAlpha = weekHighlightAlpha * styleT;

    return Container(
      margin: EdgeInsets.all(cellMargin),
      decoration: BoxDecoration(
        color: highlightAlpha > 0
            ? (progress.accentColor ?? Theme.of(context).colorScheme.primary)
                  .withValues(alpha: highlightAlpha.clamp(0.0, 1.0))
            : null,
        border: Border.all(
          color: fullBorderColor.withValues(alpha: borderAlpha.clamp(0.0, 1.0)),
        ),
        borderRadius: BorderRadius.circular(borderRadius),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: Padding(
          padding: EdgeInsets.lerp(
            _compactCellPadding,
            _fullCellPadding,
            styleT,
          )!,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final dayLayoutSize = _dayLayoutDiameter(
                dayFontSize,
              ).clamp(0.0, constraints.maxHeight);
              final chained = progress.chainedYearWeekTransition;
              final dotsOpacity =
                  (chained ? progress.yearEventDotsOpacity : 1.0) *
                  adjacentFade;
              final showEvents = events.isNotEmpty;
              final actualEventCount = events.where((e) => e != null).length;
              final yearDotsSettled = MorphDayEventStack.yearDotsSettled(
                morphReverse: progress.morphReverse,
                eventCount: actualEventCount,
                styleT: styleT,
              );
              final layoutDayLayoutSize = _dayLayoutDiameter(
                _fullFontSize,
              ).clamp(0.0, constraints.maxHeight);
              final compactDaySize = _dayLayoutDiameter(
                MonthDayCellStyle.compact.fontSize,
              ).clamp(0.0, constraints.maxHeight);

              final yearAlignment = _yearDayAlignment(
                cellHeight: constraints.maxHeight,
                daySize: yearDotsSettled ? compactDaySize : dayLayoutSize,
                hasEvents: showEvents,
              );

              final cellAlignment = Alignment.lerp(
                yearAlignment,
                progress.monthNumbersAtStart
                    ? Alignment.topLeft
                    : Alignment.topCenter,
                styleT,
              )!;

              if (yearDotsSettled) {
                final todoOverlay = chained
                    ? null
                    : _morphTodoOverlay(
                        progress: progress,
                        styleT: styleT,
                        inMonth: inMonth,
                      );
                return Stack(
                  clipBehavior: Clip.hardEdge,
                  children: [
                    Align(
                      alignment: yearAlignment,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CalendarDayNumber(
                              date: date,
                              month: month,
                              fontSize: MonthDayCellStyle.compact.fontSize,
                              mutedWhenAdjacent: !inMonth,
                              accentColor: progress.accentColor,
                            ),
                            if (events.isNotEmpty) ...[
                              const SizedBox(height: 1),
                              Opacity(
                                opacity: dotsOpacity.clamp(0.0, 1.0),
                                child: CalendarDayEventDots(
                                  events: events
                                      .where((e) => e != null)
                                      .cast<CalendarEvent>()
                                      .toList(),
                                  dotSize:
                                      MonthDayCellStyle.compact.eventDotSize,
                                  maxDots:
                                      MonthDayCellStyle.compact.maxEventLines,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    ?todoOverlay,
                  ],
                );
              }

              final todoOverlay = chained
                  ? null
                  : _morphTodoOverlay(
                      progress: progress,
                      styleT: styleT,
                      inMonth: inMonth,
                    );

              return Stack(
                clipBehavior: Clip.none,
                children: [
                  Align(
                    alignment: cellAlignment,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: CalendarDayNumber(
                        date: date,
                        month: month,
                        fontSize: dayFontSize,
                        mutedWhenAdjacent: !inMonth,
                        accentColor: progress.accentColor,
                        // Year tiles have no marker: grow its width and opacity
                        // with styleT so the number slides aside instead of
                        // jumping when the month grid takes over.
                        leading: hasWorkout && styleT > 0
                            ? Align(
                                widthFactor: styleT,
                                heightFactor: 1,
                                child: Opacity(
                                  opacity:
                                      styleT.clamp(0.0, 1.0) * adjacentFade,
                                  child: CalendarWorkoutIcon(
                                    fontSize: dayFontSize,
                                    color: progress.accentColor,
                                  ),
                                ),
                              )
                            : null,
                      ),
                    ),
                  ),
                  if (showEvents)
                    Positioned.fill(
                      child: MorphDayEventStack(
                        events: events,
                        date: date,
                        isFirstColumn: isFirstColumn,
                        previousDayShown: previousDayShown,
                        // During a chained week↔year transition styleT rises
                        // from 0→1, which would grow year dots into bars while
                        // they fade out. Clamping to 0 keeps them as settled
                        // year dots; opacity (dotsOpacity) handles the fade.
                        styleT: chained ? 0.0 : styleT,
                        maxWidth: constraints.maxWidth,
                        cellHeight: constraints.maxHeight,
                        dayLayoutSize: dayLayoutSize,
                        layoutDayLayoutSize: layoutDayLayoutSize,
                        morphReverse: progress.morphReverse,
                        opacity: dotsOpacity,
                        frozenMetrics:
                            progress.monthMorphEventMetrics[events.length.clamp(
                              0,
                              MorphDayEventStack.maxMonthEvents,
                            )],
                      ),
                    ),
                  ?todoOverlay,
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

// =============================================================================
// View-mode segmented control
// =============================================================================

class _ViewModeSegmentedControl extends StatelessWidget {
  const _ViewModeSegmentedControl({
    required this.weekSelect,
    required this.monthSelect,
    required this.yearSelect,
    required this.onSelectionChanged,
    this.interactive = true,
    this.accentColor,
  });

  final double weekSelect;
  final double monthSelect;
  final double yearSelect;
  final ValueChanged<Set<CalendarViewMode>> onSelectionChanged;
  final bool interactive;

  /// Selected calendar's color, applied to the active tab. Falls back to the
  /// theme accent when null.
  final Color? accentColor;

  static const _labels = ['Week', 'Month', 'Year'];

  double _selectFor(CalendarViewMode mode) {
    return switch (mode) {
      CalendarViewMode.week => weekSelect,
      CalendarViewMode.month => monthSelect,
      CalendarViewMode.year => yearSelect,
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final buttonStyle = SegmentedButton.styleFrom(
      visualDensity: VisualDensity.compact,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ).merge(theme.segmentedButtonTheme.style);
    final side =
        buttonStyle.side?.resolve(const {}) ??
        BorderSide(color: colorScheme.outline);
    // 34px tall, the calendar toolbar's height: 24px of label + 5px each side.
    final padding =
        buttonStyle.padding?.resolve(const {}) ??
        const EdgeInsets.symmetric(horizontal: 12, vertical: 5);
    final minSize =
        buttonStyle.minimumSize?.resolve(const {}) ?? const Size(48, 34);
    final textStyle =
        buttonStyle.textStyle?.resolve(const {}) ?? theme.textTheme.labelLarge;
    const outerRadius = Radius.circular(VoyagerTheme.fieldRadius);

    final selectedBackground = accentColor ?? colorScheme.primary;
    const unselectedBackground = Colors.transparent;
    final selectedForeground = accentColor != null
        ? onColorLabel(selectedBackground)
        : colorScheme.onPrimary;
    final unselectedForeground = colorScheme.onSurface;

    Widget segment(int index, CalendarViewMode mode) {
      final selectProgress = _selectFor(mode).clamp(0.0, 1.0);
      final background = Color.lerp(
        unselectedBackground,
        selectedBackground,
        selectProgress,
      )!;
      final foreground = Color.lerp(
        unselectedForeground,
        selectedForeground,
        selectProgress,
      )!;

      BorderRadius borderRadius;
      if (index == 0) {
        borderRadius = const BorderRadius.horizontal(left: outerRadius);
      } else if (index == _labels.length - 1) {
        borderRadius = const BorderRadius.horizontal(right: outerRadius);
      } else {
        borderRadius = BorderRadius.zero;
      }

      final child = DecoratedBox(
        decoration: BoxDecoration(
          color: background,
          borderRadius: borderRadius,
        ),
        child: Padding(
          padding: padding,
          // The row stretches each segment to the control's height; a bare
          // Text would take all of it and paint its line at the top.
          child: Center(
            widthFactor: 1,
            child: Text(
              _labels[index],
              style: textStyle?.copyWith(color: foreground),
            ),
          ),
        ),
      );

      if (!interactive) {
        return child;
      }

      return InkWell(
        onTap: () => onSelectionChanged({mode}),
        borderRadius: borderRadius,
        splashFactory: NoSplash.splashFactory,
        canRequestFocus: false,
        child: child,
      );
    }

    final row = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var index = 0; index < _labels.length; index++)
          segment(index, CalendarViewMode.values[index]),
      ],
    );

    final control = SizedBox(
      height: minSize.height,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: Border.fromBorderSide(side),
          borderRadius: BorderRadius.circular(outerRadius.x),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(outerRadius.x),
          child: row,
        ),
      ),
    );

    if (!interactive) {
      return IgnorePointer(child: control);
    }

    return control;
  }
}

// =============================================================================
// Month ↔ week morph
// =============================================================================

/// Visual progress for month↔week morph cells (0 = month, 1 = week).
class _WeekMorphProgress extends InheritedWidget {
  const _WeekMorphProgress({
    required this.t,
    required this.monthEntryOpacity,
    this.accentColor,
    required super.child,
  });

  final double t;
  final double monthEntryOpacity;
  final Color? accentColor;

  static _WeekMorphProgress of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_WeekMorphProgress>()!;

  @override
  bool updateShouldNotify(_WeekMorphProgress old) =>
      old.t != t ||
      old.monthEntryOpacity != monthEntryOpacity ||
      old.accentColor != accentColor;
}

class _MonthWeekMorphLayer extends StatefulWidget {
  const _MonthWeekMorphLayer({
    super.key,
    required this.controller,
    required this.morphMonth,
    required this.weekRow,
    required this.monthRowRects,
    required this.weekColumnRects,
    required this.monthCardRect,
    required this.weekAreaRect,
    required this.monthWeekdayHeaderY,
    required this.weekWeekdayHeaderY,
    required this.areaSize,
    required this.weekStartsMonday,
    required this.monthWeekdayStyle,
    required this.weekWeekdayStyle,
    required this.monthTitleStyle,
    required this.events,
    required this.indicators,
    required this.todoMarkers,
    required this.entryEvents,
    required this.entryTodos,
    required this.entriesFadeAtMonth,
    required this.inactiveMonthRows,
    required this.weekTimelineScrollController,
    required this.weekTimelineScrollOffset,
    required this.weekMorphForward,
    this.workoutDays = const {},
    this.accentColor,
  });

  final AnimationController controller;
  final DateTime morphMonth;
  final int weekRow;
  final List<Rect> monthRowRects;
  final List<Rect> weekColumnRects;
  final Rect monthCardRect;
  final Rect weekAreaRect;
  final double monthWeekdayHeaderY;
  final double weekWeekdayHeaderY;
  final Size areaSize;
  final bool weekStartsMonday;
  final TextStyle monthWeekdayStyle;
  final TextStyle weekWeekdayStyle;
  final TextStyle monthTitleStyle;
  final List<CalendarEvent> events;
  final List<CalendarDayIndicator> indicators;
  final List<CalendarTodoMarker> todoMarkers;

  /// What the entries layer morphs — [events] and [todoMarkers] except in
  /// the chained week↔year morph.
  final List<CalendarEvent> entryEvents;
  final List<CalendarTodoMarker> entryTodos;
  final bool entriesFadeAtMonth;
  final Widget inactiveMonthRows;
  final ScrollController weekTimelineScrollController;
  final double weekTimelineScrollOffset;
  final bool weekMorphForward;
  final Set<DateTime> workoutDays;

  /// Selected calendar's color, threaded to the "today" circle and
  /// focused-week highlight during the morph. Falls back to the theme accent.
  final Color? accentColor;

  @override
  State<_MonthWeekMorphLayer> createState() => _MonthWeekMorphLayerState();
}

class _MonthWeekMorphLayerState extends State<_MonthWeekMorphLayer> {
  late final List<Widget> _cellChildren;
  late final List<DateTime> _weekDates;
  late final List<List<CalendarEvent?>> _packedWeekEvents;
  late final String _monthTitleLabel;
  late final double _monthTitleHeight;
  late final Widget _inactiveMonthChild;
  late final double _frozenEntryLayoutHeight;
  late final List<CalendarWeekMorphEntry> _morphEntries;

  @override
  void initState() {
    super.initState();
    final dates = monthGridDates(
      widget.morphMonth,
      weekStartsMonday: widget.weekStartsMonday,
    );
    _weekDates = dates.sublist(widget.weekRow * 7, widget.weekRow * 7 + 7);
    _packedWeekEvents = calendarPackWeekEvents(_weekDates, widget.events);
    _monthTitleLabel = _mmmmFormat.format(widget.morphMonth);
    _monthTitleHeight = MonthTitleHeader.preferredHeight(
      widget.monthTitleStyle,
    );
    _inactiveMonthChild = widget.inactiveMonthRows;
    _frozenEntryLayoutHeight = calendarMorphMonthInnerCellHeight(
      widget.monthRowRects.first.height,
    );
    _morphEntries = calendarWeekMorphEntries(
      weekDates: _weekDates,
      month: widget.morphMonth,
      events: widget.entryEvents,
      todoMarkers: widget.entryTodos,
      indicators: widget.indicators,
      monthRowRects: widget.monthRowRects,
      weekColumnRects: widget.weekColumnRects,
    );

    // Today's week, as the month view highlights it — not the anchor week, or
    // week→month from another week lights the wrong row until the handoff.
    final highlightedWeekStart = calendarCurrentWeekHighlightStart(
      visibleMonth: widget.morphMonth,
      weekStartsMonday: widget.weekStartsMonday,
    );
    _cellChildren = [
      for (var i = 0; i < 7; i++)
        LayoutId(
          id: i,
          child: _MonthWeekMorphCell(
            key: ValueKey(_weekDates[i]),
            date: _weekDates[i],
            month: widget.morphMonth,
            packedEvents: _packedWeekEvents[i],
            indicators: widget.indicators,
            todoMarkers: widget.todoMarkers,
            frozenEntryLayoutHeight: _frozenEntryLayoutHeight,
            highlightedWeekStart: highlightedWeekStart,
            hasWorkout: widget.workoutDays.contains(
              DateUtils.dateOnly(_weekDates[i].toLocal()),
            ),
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: IgnorePointer(
        child: AnimatedBuilder(
          animation: widget.controller,
          child: _inactiveMonthChild,
          builder: (context, inactiveMonthChild) {
            final t = Curves.easeInOutCubic.transform(widget.controller.value);
            final monthFade = (1.0 - t).clamp(0.0, 1.0);
            final headerY = lerpDouble(
              widget.monthWeekdayHeaderY,
              widget.weekWeekdayHeaderY,
              t,
            )!;
            final weekdayLabelHeight = max(
              WeekdayHeaderRow.labelHeight(widget.monthWeekdayStyle),
              WeekdayHeaderRow.labelHeight(widget.weekWeekdayStyle),
            );
            final divider = Theme.of(context).dividerColor;
            final morphBorderRects = calendarWeekMorphBorderedDayColumnRects(
              monthRowRects: widget.monthRowRects,
              weekColumnRects: widget.weekColumnRects,
              t: t,
            );
            final morphBorderRadius = calendarWeekMorphBorderRadius(t);
            final weekChromeOpacity = Curves.easeInOut.transform(
              t.clamp(0.0, 1.0),
            );
            final monthEntryOpacity = (1.0 - t).clamp(0.0, 1.0);
            // week→month: borders and hour lines are provided by the live grid
            // underneath (which fades out), so the morph layer doesn't double-paint.
            final morphBorderOpacity = widget.weekMorphForward
                ? t.clamp(0.0, 1.0)
                : 0.0;
            final hourLineOpacity = widget.weekMorphForward
                ? weekChromeOpacity
                : 0.0;
            final weekdayLabelStyle = TextStyle.lerp(
              widget.monthWeekdayStyle,
              widget.weekWeekdayStyle,
              t,
            )!;
            final dayAreaTop = Rect.lerp(
              widget.monthRowRects.first,
              widget.weekColumnRects.first,
              t,
            )!.top;
            final onSurfaceVariant = Theme.of(
              context,
            ).colorScheme.onSurfaceVariant;
            final hourClipRects = morphBorderRects
                .map(
                  (rect) => rect.shift(
                    Offset(-MonthTitleHeader.cardPadding, -dayAreaTop),
                  ),
                )
                .toList();
            final hourGridTopInset = morphBorderRects.first.top - dayAreaTop;

            return _WeekMorphProgress(
              t: t,
              monthEntryOpacity: monthEntryOpacity,
              accentColor: widget.accentColor,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // Panel background.
                  // month→week: always opaque (month card is the canvas).
                  // week→month: fades in with monthFade so the live grid on
                  //   top crossfades cleanly into the month card appearance.
                  Positioned.fromRect(
                    rect: widget.monthCardRect,
                    child: Opacity(
                      opacity: widget.weekMorphForward ? 1.0 : monthFade,
                      child: Card(
                        margin: EdgeInsets.zero,
                        color: Colors.transparent,
                        shadowColor: Colors.transparent,
                        elevation: 0,
                        shape: const RoundedRectangleBorder(
                          side: BorderSide.none,
                        ),
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ),
                  // Inactive month rows fade out during month→week morph.
                  Opacity(opacity: monthFade, child: inactiveMonthChild!),
                  // Month title fades out beneath morph cells as they expand upward.
                  Positioned(
                    left: MonthTitleHeader.cardPadding,
                    right: MonthTitleHeader.cardPadding,
                    top: MonthTitleHeader.cardPadding,
                    height: _monthTitleHeight,
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: Opacity(
                        opacity: monthFade,
                        child: Text(
                          _monthTitleLabel,
                          style: widget.monthTitleStyle,
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          textHeightBehavior:
                              MonthTitleHeader.titleTextHeightBehavior,
                        ),
                      ),
                    ),
                  ),
                  // Morphing active week row (painted over fading month title).
                  CustomMultiChildLayout(
                    delegate: _MorphLayoutDelegate(
                      sourceRects: widget.monthRowRects,
                      destRects: widget.weekColumnRects,
                      t: t,
                    ),
                    children: _cellChildren,
                  ),
                  // Shared border painter — same stroke as the live week view.
                  Positioned.fill(
                    child: IgnorePointer(
                      child: Opacity(
                        opacity: morphBorderOpacity,
                        child: CustomPaint(
                          painter: CalendarWeekDayColumnBorderPainter(
                            borderedRects: morphBorderRects,
                            color: divider,
                            borderRadius: morphBorderRadius,
                          ),
                        ),
                      ),
                    ),
                  ),
                  // Events travel between their month pills and their week
                  // blocks; todos fade in and out at their week bars. Both
                  // directions — the week→month live grid behind draws none.
                  Positioned.fill(
                    child: CalendarWeekMorphEntriesLayer(
                      entries: _morphEntries,
                      t: t,
                      scrollOffset: calendarWeekEffectiveScrollOffset(
                        widget.weekTimelineScrollController,
                        widget.weekTimelineScrollOffset,
                      ),
                      monthRowRects: widget.monthRowRects,
                      weekColumnRects: widget.weekColumnRects,
                      fadeAtMonth: widget.entriesFadeAtMonth,
                    ),
                  ),
                  // Hour lines fade in during month→week only.
                  Positioned(
                    left: MonthTitleHeader.cardPadding,
                    right: MonthTitleHeader.cardPadding,
                    top: dayAreaTop,
                    bottom: 0,
                    child: IgnorePointer(
                      child: AnimatedBuilder(
                        animation: widget.weekTimelineScrollController,
                        builder: (context, _) {
                          final scrollOffset =
                              calendarWeekEffectiveScrollOffset(
                                widget.weekTimelineScrollController,
                                widget.weekTimelineScrollOffset,
                              );
                          return CustomPaint(
                            painter: CalendarWeekTimeGridPainter(
                              scrollOffset: scrollOffset,
                              allDayShelfHeight: hourGridTopInset,
                              borderedClipRects: hourClipRects,
                              borderRadius: morphBorderRadius,
                              lineColor: divider.withValues(alpha: 0.45),
                              labelColor: onSurfaceVariant,
                              labelHaloColor: calendarWeekPageBackground(
                                context,
                              ),
                              hourLabelBuilder: calendarWeekHourLabel,
                              lineOpacity: hourLineOpacity,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  // Weekday header slides between month and week Y for both
                  // directions. The live grid's own weekday header is hidden
                  // (`showWeekdayHeader: false`) during week→month so this is
                  // the single owner of the header label throughout the morph.
                  Positioned(
                    left: MonthTitleHeader.cardPadding,
                    right: MonthTitleHeader.cardPadding,
                    top: headerY,
                    height: weekdayLabelHeight,
                    child: WeekdayHeaderRow(
                      weekStartsMonday: widget.weekStartsMonday,
                      labelStyle: weekdayLabelStyle,
                    ),
                  ),
                  // Date labels fade in/out at the bottom during month↔week morph.
                  Positioned(
                    left: MonthTitleHeader.cardPadding,
                    right: MonthTitleHeader.cardPadding,
                    top: calendarWeekDayDateLabelRowTopInArea(
                      widget.areaSize,
                      widget.weekWeekdayStyle,
                    ),
                    height: calendarWeekDayDateLabelRowHeight(
                      widget.weekWeekdayStyle,
                    ),
                    child: Opacity(
                      opacity: t.clamp(0.0, 1.0),
                      child: Row(
                        children: [
                          for (final date in _weekDates)
                            Expanded(
                              child: Center(
                                child: CalendarWeekDayDateLabel(
                                  date: date,
                                  accentColor: widget.accentColor,
                                  hasWorkout: widget.workoutDays.contains(
                                    DateUtils.dateOnly(date.toLocal()),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _MonthWeekMorphCell extends StatelessWidget {
  const _MonthWeekMorphCell({
    super.key,
    required this.date,
    required this.month,
    required this.packedEvents,
    required this.indicators,
    required this.todoMarkers,
    required this.frozenEntryLayoutHeight,
    required this.highlightedWeekStart,
    required this.hasWorkout,
  });

  final DateTime date;
  final DateTime month;
  final List<CalendarEvent?> packedEvents;
  final List<CalendarDayIndicator> indicators;
  final List<CalendarTodoMarker> todoMarkers;
  final double frozenEntryLayoutHeight;
  final DateTime? highlightedWeekStart;
  final bool hasWorkout;

  @override
  Widget build(BuildContext context) {
    final t = _WeekMorphProgress.of(context).t;
    final monthStyle = MonthDayCellStyle.full;

    final fontSize = lerpDouble(monthStyle.fontSize, 13, t)!;
    final borderRadius =
        monthStyle.borderRadius + (12 - monthStyle.borderRadius) * t;
    final cellMargin = lerpDouble(monthStyle.cellMargin.top, 1, t)!;
    final cellPadding = EdgeInsets.lerp(
      monthStyle.cellPadding,
      const EdgeInsets.all(4),
      t,
    )!;

    final inMonth = date.month == month.month;
    final baseBorderAlpha = inMonth
        ? monthStyle.borderOpacity
        : lerpDouble(
            calendarAdjacentMonthBorderOpacity,
            monthStyle.borderOpacity,
            Curves.easeOutCubic.transform(t),
          )!;
    // Cell borders fade out as the shared morph border painter takes over.
    final borderAlpha = (1.0 - t) * baseBorderAlpha;

    final dayEvents = packedEvents;
    final dayIndicators = indicators
        .where((i) => calendarSameDay(i.day, date))
        .take(3)
        .toList();
    final dayTodos = calendarTodoMarkersForDay(todoMarkers, date);

    final progress = _WeekMorphProgress.of(context);
    // Month fill → week fill: the rest of the week fades out, but today lerps
    // into the week view's column fill so it never drops out mid-morph.
    final weekHighlightAlpha = lerpDouble(
      calendarFocusedWeekHighlightAlpha(
        date: date,
        month: month,
        weekStart: highlightedWeekStart,
      ),
      calendarIsToday(date) ? calendarWeekTodayHighlightOpacity : 0.0,
      t,
    )!;

    return CalendarDayCell(
      date: date,
      month: month,
      events: dayEvents,
      indicators: dayIndicators,
      todoMarkers: dayTodos,
      showTodoIcons: dayTodos.isNotEmpty,
      hasWorkout: hasWorkout,
      // The morph layer's entry overlay carries the event bars.
      hideEntries: true,
      entryOpacity: progress.monthEntryOpacity,
      dayNumberOpacity: (1.0 - t).clamp(0.0, 1.0),
      frozenEntryLayoutHeight: frozenEntryLayoutHeight,
      weekHighlightAlpha: weekHighlightAlpha,
      accentColor: progress.accentColor,
      adjacentTextT: inMonth ? null : t,
      adjacentBorderT: inMonth ? null : Curves.easeOutCubic.transform(t),
      style: MonthDayCellStyle(
        fontSize: fontSize,
        borderRadius: borderRadius,
        cellPadding: cellPadding,
        cellMargin: EdgeInsets.all(cellMargin),
        maxEventLines: monthStyle.maxEventLines,
        dotSize: monthStyle.dotSize,
        eventFontSize: monthStyle.eventFontSize,
        borderOpacity: borderAlpha,
      ),
    );
  }
}

// =============================================================================
// Utilities
// =============================================================================

DateTime _weekStart(DateTime focused, bool weekStartsMonday) =>
    calendarWeekStart(focused, weekStartsMonday);

/// Builds an event editor once, offstage, a while after startup, so the first
/// real one doesn't also pay for building its code paths cold. That first open
/// usually comes from the inbox, landing in the middle of the branch switch,
/// and it cost ~180ms more than any later open in a debug build.
///
/// Its own widget, so the build it asks for is its own and not the page's.
class _EventPanelWarmup extends ConsumerStatefulWidget {
  const _EventPanelWarmup();

  @override
  ConsumerState<_EventPanelWarmup> createState() => _EventPanelWarmupState();
}

class _EventPanelWarmupState extends ConsumerState<_EventPanelWarmup> {
  /// After the shell's startup warm-up of every branch, so the two don't
  /// share frames.
  static const _delay = Duration(seconds: 8);

  Timer? _timer;
  bool _building = false;

  @override
  void initState() {
    super.initState();
    if (!_eventPanelBuilt && !DevFlags.disableCache) {
      _timer = Timer(_delay, _build);
    }
  }

  void _build() {
    if (!mounted || _eventPanelBuilt) return;
    _eventPanelBuilt = true;
    setState(() => _building = true);
    // One frame builds and lays it out; that is all there is to warm.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _building = false);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_building) return const SizedBox.shrink();
    return Offstage(
      child: SizedBox(
        width: _CalendarPageState._eventPopupWidth,
        height: 600,
        child: Material(
          type: MaterialType.transparency,
          child: CalendarEventPanel(
            initialDate: DateTime.now(),
            calendars: ref.read(calendarsProvider).valueOrNull ?? const [],
            initialCalendarId: legacyCalendarId,
            onSave: (_) {},
            onCancel: () {},
          ),
        ),
      ),
    );
  }
}

/// The toolbar: the left-hand group, today's date centred on the page, and the
/// right-hand pair of period switcher and "Add event", in that order.
///
/// Centred on the page rather than in the gap between the groups, which are
/// far from the same width — a [Wrap] would leave the date well off centre.
/// Where the centre would overlap a group, the date slides along the gap
/// instead. When a narrow window has no gap wide enough, the right-hand pair
/// drops to a second line — one line each where a phone is too narrow for both
/// (BUG-602) — with the date beside it, or below it when even that does not
/// fit.
class _CalendarToolbar extends MultiChildRenderObjectWidget {
  const _CalendarToolbar({required super.children})
    : assert(children.length == 4);

  @override
  _RenderCalendarToolbar createRenderObject(BuildContext context) =>
      _RenderCalendarToolbar();
}

class _CalendarToolbarParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderCalendarToolbar extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _CalendarToolbarParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _CalendarToolbarParentData> {
  static const _gap = 16.0;
  static const _runSpacing = 8.0;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _CalendarToolbarParentData) {
      child.parentData = _CalendarToolbarParentData();
    }
  }

  @override
  void performLayout() {
    final width = constraints.maxWidth;
    final [left, date, period, add] = getChildrenAsList();
    for (final child in [left, date, period, add]) {
      child.layout(BoxConstraints(maxWidth: width), parentUsesSize: true);
    }
    final dateX = (width - date.size.width) / 2;

    // Each line's children centred on its tallest.
    var y = 0.0;
    void line(List<(RenderBox, double)> placed) {
      final height = placed.map((p) => p.$1.size.height).reduce(max);
      for (final (child, x) in placed) {
        (child.parentData! as _CalendarToolbarParentData).offset = Offset(
          x,
          y + (height - child.size.height) / 2,
        );
      }
      y += height + _runSpacing;
    }

    final rightWidth = period.size.width + add.size.width;
    final rightX = width - rightWidth;
    // Nudged off centre into the gap before the toolbar gives up a line.
    final gapStart = left.size.width + _gap;
    final gapEnd = rightX - _gap - date.size.width;
    if (gapStart <= gapEnd) {
      line([
        (left, 0),
        (date, dateX.clamp(gapStart, gapEnd)),
        (period, rightX),
        (add, rightX + period.size.width),
      ]);
    } else {
      line([(left, 0)]);
      final List<(RenderBox, double)> last;
      if (rightWidth <= width) {
        last = [(period, 0), (add, period.size.width)];
      } else {
        line([(period, 0)]);
        last = [(add, 0)];
      }
      final (end, endX) = last.last;
      final dateStart = endX + end.size.width + _gap;
      if (dateStart + date.size.width <= width) {
        line([...last, (date, max(dateX, dateStart))]);
      } else {
        line(last);
        line([(date, dateX)]);
      }
    }
    size = constraints.constrain(Size(width, y - _runSpacing));
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
