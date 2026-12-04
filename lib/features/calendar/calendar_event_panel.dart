import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/text/list_text_editing.dart';
import 'package:voyager/core/vim/vim_text_scope.dart';
import 'package:voyager/core/theme/palette_color.dart';
import 'package:voyager/core/theme/voyager_menu_theme.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/widgets/color_picker_field.dart';
import 'package:voyager/core/widgets/contextual_popover.dart';
import 'package:voyager/core/widgets/ctrl_enter_to_submit_scope.dart';
import 'package:voyager/core/widgets/date_selector_popover.dart';
import 'package:voyager/core/widgets/enter_to_submit_scope.dart';
import 'package:voyager/core/widgets/glass_button.dart';
import 'package:voyager/core/widgets/journal_color_flag.dart';
import 'package:voyager/core/widgets/scope_switcher.dart';
import 'package:voyager/core/widgets/labeled_text_field.dart';
import 'package:voyager/core/widgets/repeat_selector_popover.dart';
import 'package:voyager/core/widgets/selector_pill.dart';
import 'package:voyager/core/widgets/time_selector_popovers.dart';
import 'package:voyager/domain/models/calendar_models.dart';
import 'package:voyager/core/layout/touch_target.dart';
import 'package:voyager/core/platform/platform_info.dart';
import 'package:voyager/core/widgets/voyager_scroll_view.dart';
import 'package:voyager/core/reminders/reminder_engine.dart';
import 'package:voyager/core/utils/ids.dart';
import 'package:voyager/domain/models/reminder_models.dart';
import 'package:voyager/domain/services/calendar_recurrence.dart';
import 'package:voyager/features/calendar/calendar_edit_draft.dart';
import 'package:voyager/features/hotkeys/quick_capture.dart';
import 'package:voyager/features/notifications/reminder_bell_button.dart';

/// Geometry of the floating close ✕ and the gap the form leaves under it.
///
/// The ✕ is absolutely positioned over the form, so its tap target has to be
/// budgeted for by hand — nothing lays out around it. [_kCloseButtonClearance]
/// is the top spacer inside the form's own 14px padding, sized so row 1 begins
/// [_kCloseButtonGap] below the bottom of the ✕'s target and neither the
/// hitboxes nor the hover highlights of the two ever meet.
const double _kCloseButtonTop = 4;
const double _kCloseButtonSize = 32;
const double _kCloseButtonGap = 4;
const double _kPanelPaddingTop = 14;
const double _kCloseButtonClearance =
    _kCloseButtonTop + _kCloseButtonSize + _kCloseButtonGap - _kPanelPaddingTop;

/// Inline event add/edit panel for the calendar sidebar (no dialog).
class CalendarEventPanel extends ConsumerStatefulWidget {
  const CalendarEventPanel({
    super.key,
    this.event,
    required this.initialDate,
    required this.calendars,
    required this.initialCalendarId,
    required this.onSave,
    required this.onCancel,
    this.focusTitleOnOpen = false,
    this.initialIsFullDay = true,
    this.onToggleDone,
    this.leading,
    this.draft,
    this.onDraft,
    this.onBackgrounded,
  });

  final CalendarEvent? event;
  final DateTime initialDate;
  final List<Calendar> calendars;
  final String initialCalendarId;
  final ValueChanged<Map<String, dynamic>> onSave;
  final VoidCallback onCancel;
  final bool focusTitleOnOpen;

  /// Marks the open occurrence done or not done, straight away rather than on
  /// save. Null for a new event, which has nothing to mark yet.
  final Future<void> Function()? onToggleDone;

  /// All-day setting for a *new* event; ignored when [event] is non-null.
  ///
  /// The entry point states the intent rather than the panel guessing it: a tap
  /// on a week-view time slot picked a specific half hour, so defaulting that
  /// to all-day would throw away the only thing the tap said.
  final bool initialIsFullDay;

  /// The calendar hotkey floater's icon, drawn opposite the close ✕ with a
  /// "New event" label, in the headroom the ✕ already takes. Null in the
  /// popover.
  final Widget? leading;

  /// Unsaved fields to start a *new* event from; ignored when [event] is
  /// non-null.
  final CalendarEventDraft? draft;

  /// Receives the unsaved fields as they change and when the panel closes
  /// without a save (null when its title and notes are both empty), and null
  /// after a save or an explicit cancel. A panel given one holds
  /// [calendarCaptureDraftProvider]'s draft, and takes up what the hotkey
  /// floater writes there while the popover waits behind it.
  final ValueChanged<CalendarEventDraft?>? onDraft;

  /// Given the same payload as [onSave] when the app leaves the screen with a
  /// valid title typed, while the panel stays open: Android may kill the app
  /// before it comes back (BUG-610).
  final ValueChanged<Map<String, dynamic>>? onBackgrounded;

  @override
  ConsumerState<CalendarEventPanel> createState() => CalendarEventPanelState();
}

/// The new event a [CalendarEventPanel]'s save payload describes, as both the
/// calendar page and the calendar hotkey floater create it.
CalendarEvent newCalendarEventFromPanel(Map<String, dynamic> result) {
  final now = utcNow();
  return CalendarEvent(
    // The panel names the new event, so a bell set on it lands on this row.
    id: result['id'] as String,
    calendarId: result['calendarId'] as String,
    title: result['title'] as String,
    start: result['start'] as DateTime,
    end: result['end'] as DateTime,
    isFullDay: result['isFullDay'] as bool,
    colorValue: result['colorValue'] as int,
    notes: result['notes'] as String,
    recurrence: result['recurrence'] as RecurrenceRule? ?? RecurrenceRule.none,
    createdAt: now,
    updatedAt: now,
  );
}

/// A new event's unsaved fields, as [CalendarEventPanel.onDraft] hands them
/// back.
class CalendarEventDraft {
  const CalendarEventDraft({
    required this.title,
    required this.notes,
    required this.isFullDay,
    required this.start,
    required this.end,
    required this.colorValue,
    required this.recurrence,
    required this.calendarId,
    required this.calendarIdBasis,
    required this.reminderOffset,
    required this.createdOn,
  });

  final String title;
  final String notes;
  final bool isFullDay;
  final DateTime start;
  final DateTime end;
  final int colorValue;
  final RecurrenceRule recurrence;
  final String calendarId;

  /// The panel's [CalendarEventPanel.initialCalendarId] when the draft was
  /// written: [calendarId] only stands while that is still the default.
  final String calendarIdBasis;
  final int? reminderOffset;

  /// The day the draft was written: [start] and [end] only stand that day.
  final DateTime createdOn;
}

class CalendarEventPanelState extends ConsumerState<CalendarEventPanel> {
  late final TextEditingController _titleController;
  late final TextEditingController _notesController;
  late final FocusNode _titleFocusNode;
  late final FocusNode _notesFocusNode;
  var _lastNotesText = '';
  late bool _isFullDay;
  late DateTime _start;
  late DateTime _end;
  late int _colorValue;
  late RecurrenceRule _recurrence;
  late String _calendarId;
  String? _titleError;
  bool _isDatePopoverOpen = false;
  bool _isTimePopoverOpen = false;
  bool _isRepeatPopoverOpen = false;
  bool _isReminderPopoverOpen = false;

  /// The event's id — made up front for a new event, so its bell can be
  /// written against the row the page is about to create.
  late final String _eventId;

  /// The bell as it will be saved; null is off. Committed with the rest of the
  /// form, so discarding the panel discards a bell change too.
  int? _reminderOffset;

  /// Whether the open occurrence is done; null for a new event.
  bool? _isDone;
  bool _intentionalDiscard = false;
  bool _closingAfterSave = false;
  late final FocusNode _allDayFocusNode;
  AppLifecycleListener? _lifecycle;
  bool _savedInBackground = false;

  /// An existing event's fields as opened, encoded, to tell an edit from
  /// none when the app is hidden; null for a new event or off Android.
  String? _editBaseline;

  /// Whether [calendarEditDraftProvider] holds this panel's edits.
  bool _holdsEditDraft = false;
  late final ProviderContainer _container;

  @override
  void initState() {
    super.initState();
    _container = ProviderScope.containerOf(context, listen: false);
    final e = widget.event;
    if (widget.onBackgrounded != null) {
      _lifecycle = AppLifecycleListener(onHide: _saveInBackground);
    } else if (e != null && isAndroid) {
      _lifecycle = AppLifecycleListener(onHide: _keepEditDraft);
    }
    final draft = e == null ? widget.draft : null;
    _eventId = e?.id ?? newId();
    _reminderOffset = draft != null
        ? draft.reminderOffset
        : entityReminderOffset(
            ref.read(entityRemindersProvider).valueOrNull ?? const [],
            ReminderSourceKind.calendarEvent,
            _eventId,
          );
    _titleController = TextEditingController(
      text: e?.title ?? draft?.title ?? '',
    );
    _notesController = TextEditingController(
      text: e?.notes ?? draft?.notes ?? '',
    );
    _lastNotesText = _notesController.text;
    // Tab walks the three controls that are always on screen: title → notes →
    // all-day. The time pill used to sit between title and notes, but it only
    // exists once all-day is switched off, so tabbing through it landed on
    // nothing for a default new event.
    _titleFocusNode = FocusNode();
    _titleFocusNode.onKeyEvent = (node, event) {
      if (event is! KeyDownEvent) return KeyEventResult.ignored;
      if (event.logicalKey == LogicalKeyboardKey.tab &&
          !HardwareKeyboard.instance.isShiftPressed) {
        _notesFocusNode.requestFocus();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    };
    _allDayFocusNode = FocusNode();
    // Enter on the focused all-day button toggles it. The panel's
    // [EnterToSubmitScope] sits above this node and would otherwise swallow
    // the key and save the event instead. Ctrl+Enter is not ours: it is the
    // save chord wherever the focus is, including on this button.
    _allDayFocusNode.onKeyEvent = (node, event) {
      if (event is! KeyDownEvent) return KeyEventResult.ignored;
      if (event.logicalKey == LogicalKeyboardKey.enter &&
          !isSubmitChord(event)) {
        _toggleFullDay();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    };
    _notesFocusNode = FocusNode();
    // Notes is the last text field: Enter saves, Shift+Enter inserts a newline.
    _notesFocusNode.onKeyEvent = (node, event) {
      if (event is! KeyDownEvent) return KeyEventResult.ignored;
      if (event.logicalKey == LogicalKeyboardKey.tab) {
        final outdent = HardwareKeyboard.instance.isShiftPressed;
        // A snippet trigger or tabstop at the caret takes Tab first
        // (SNIPPET.md §4.5); the key goes on up to the snippet layer.
        if (!VimTextScope.snippetWantsTab(node.context) &&
            handleListTab(controller: _notesController, outdent: outdent)) {
          // Keep _lastNotesText in sync for the next keystroke's diff.
          _handleNotesChanged(_notesController.text);
          return KeyEventResult.handled;
        }
        // Not on a list line, so there's nothing to indent — Tab moves on to
        // the all-day button instead.
        if (!outdent) {
          _allDayFocusNode.requestFocus();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      }
      if (event.logicalKey == LogicalKeyboardKey.backspace) {
        if (handleListBackspace(controller: _notesController)) {
          _handleNotesChanged(_notesController.text);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      }
      if (event.logicalKey == LogicalKeyboardKey.enter &&
          !HardwareKeyboard.instance.isShiftPressed) {
        if (isOnListLine(_notesController)) {
          // Let the newline through so list-continuation/clean-exit (wired
          // via onChanged) handles it, instead of submitting.
          return KeyEventResult.ignored;
        }
        _submit();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    };
    _loadFields(e);
    if (draft != null) _loadDraftFields(draft);
    if (e != null && isAndroid) _restoreEditDraft(e);
    _isDone = _doneState(e);
    _scheduleTitleFocusIfNeeded();
    if (widget.onDraft != null) {
      _titleController.addListener(_publishDraft);
      _notesController.addListener(_publishDraft);
    }
  }

  void _loadFields(CalendarEvent? e) {
    _isFullDay = e?.isFullDay ?? widget.initialIsFullDay;
    _start =
        e?.start.toLocal() ??
        DateTime(
          widget.initialDate.year,
          widget.initialDate.month,
          widget.initialDate.day,
          widget.initialDate.hour,
          widget.initialDate.minute,
        );
    _end = e?.end.toLocal() ?? _start.add(const Duration(hours: 1));
    _calendarId = e?.calendarId ?? widget.initialCalendarId;
    _colorValue = e?.colorValue ?? _defaultEventColor(_calendarId);
    _recurrence = e?.recurrence ?? RecurrenceRule.none;
  }

  /// Takes up the edits a killed process left unsaved for this occurrence
  /// (BUG-623), unless the event was saved since.
  void _restoreEditDraft(CalendarEvent e) {
    _editBaseline = jsonEncode(_editDraft().toJson());
    final held = ref.read(calendarEditDraftProvider);
    if (held == null ||
        held.eventId != e.id ||
        !held.occurrenceStart.isAtSameMomentAs(e.start) ||
        !held.baseUpdatedAt.isAtSameMomentAs(e.updatedAt)) {
      return;
    }
    _holdsEditDraft = true;
    _titleController.text = held.title;
    _notesController.text = held.notes;
    _lastNotesText = held.notes;
    _isFullDay = held.isFullDay;
    _start = held.start;
    _end = held.end;
    _colorValue = held.colorValue;
    _recurrence = held.recurrence;
    _calendarId = held.calendarId;
    _reminderOffset = held.reminderOffset;
  }

  CalendarEditDraft _editDraft() => CalendarEditDraft(
    eventId: _eventId,
    occurrenceStart: widget.event!.start,
    baseUpdatedAt: widget.event!.updatedAt,
    title: _titleController.text,
    notes: _notesController.text,
    isFullDay: _isFullDay,
    start: _start,
    end: _end,
    colorValue: _colorValue,
    recurrence: _recurrence,
    calendarId: _calendarId,
    reminderOffset: _reminderOffset,
  );

  /// Writes the unsaved edits down when the app is hidden: Android may kill
  /// it before it comes back, and only this panel held them (BUG-623).
  void _keepEditDraft() {
    if (_closingAfterSave || _intentionalDiscard) return;
    final draft = _editDraft();
    final edited = jsonEncode(draft.toJson()) != _editBaseline;
    if (!edited && !_holdsEditDraft) return;
    _holdsEditDraft = edited;
    storeCalendarEditDraft(_container, edited ? draft : null);
  }

  void _loadDraftFields(CalendarEventDraft draft) {
    if (draft.createdOn == DateUtils.dateOnly(DateTime.now())) {
      _isFullDay = draft.isFullDay;
      _start = draft.start;
      _end = draft.end;
      // Its rule is anchored to the start it was written with.
      _recurrence = draft.recurrence;
    }
    // An empty list is one not loaded yet, which the basis alone answers.
    if (draft.calendarIdBasis == widget.initialCalendarId &&
        (widget.calendars.isEmpty ||
            widget.calendars.any((c) => c.id == draft.calendarId))) {
      _calendarId = draft.calendarId;
      _colorValue = draft.colorValue;
    }
  }

  /// Set while [_takeDraft] fills the panel in, which is no edit to publish:
  /// the fields it has not reached yet would go out stale.
  var _takingDraft = false;

  /// This panel's writes on their way to the provider, whose store is deferred
  /// by a microtask; they come back through [_takeDraft] with nothing to take.
  var _ownWrites = 0;

  void _publishDraft() {
    if (_takingDraft) return;
    _ownWrites++;
    widget.onDraft?.call(unsavedDraft());
    scheduleMicrotask(() => _ownWrites--);
  }

  /// Whether the fields came from a draft the floater left, rather than being
  /// started here: see [_handleDismissPop].
  late var _holdsFloaterDraft = widget.draft != null;

  /// Every change to the panel's fields goes through here or a controller.
  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _publishDraft();
  }

  /// Takes up the shared draft as it was last written. A field that already
  /// says the same is left as typed, caret included.
  void _takeDraft(CalendarEventDraft? draft) {
    if (_ownWrites > 0 || _closingAfterSave || _intentionalDiscard) return;
    if (draft != null) _holdsFloaterDraft = true;
    void fill(TextEditingController field, String text) {
      if (field.text == text) return;
      field.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    }

    _takingDraft = true;
    setState(() {
      fill(_titleController, draft?.title ?? '');
      fill(_notesController, draft?.notes ?? '');
      _lastNotesText = _notesController.text;
      _reminderOffset = draft?.reminderOffset;
      _loadFields(null);
      if (draft != null) _loadDraftFields(draft);
      _titleError = null;
    });
    _takingDraft = false;
    ContextualPopoverAccent.update(context, Color(_colorValue));
  }

  /// An all-day event starts at midnight, so switching it to timed would
  /// show 12:00 AM; start it at noon instead, keeping its length.
  void _toggleFullDay() {
    setState(() {
      _isFullDay = !_isFullDay;
      if (!_isFullDay && _start.hour == 0 && _start.minute == 0) {
        const noon = Duration(hours: 12);
        _start = _start.add(noon);
        _end = _end.add(noon);
      }
    });
  }

  /// [event] is the occurrence view the page opened, so its start is the
  /// occurrence's own day.
  bool? _doneState(CalendarEvent? event) =>
      event == null ? null : calendarEventDoneOn(event, event.start);

  Future<void> _toggleDone() async {
    await widget.onToggleDone!();
    final fresh = await ref.read(calendarRepositoryProvider).getEvent(_eventId);
    if (!mounted || fresh == null) return;
    setState(() => _isDone = calendarEventDoneOn(fresh, widget.event!.start));
  }

  /// Default color for a new event: the color of the calendar it's being
  /// created in, falling back to the accent color if that calendar has none.
  int _defaultEventColor(String calendarId) {
    final calendar = widget.calendars
        .where((c) => c.id == calendarId)
        .firstOrNull;
    return defaultEventColorFor(
      calendar,
      accentColor: ref.read(settingsProvider).valueOrNull?.accentColor,
    );
  }

  void _scheduleTitleFocusIfNeeded() {
    if (!widget.focusTitleOnOpen) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _titleFocusNode.requestFocus();
    });
  }

  @override
  void didUpdateWidget(covariant CalendarEventPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A new day alone doesn't replace what was typed into a new event, such
    // as the calendar floater's draft when it is rebuilt past midnight.
    if (oldWidget.event?.id != widget.event?.id ||
        (oldWidget.initialDate != widget.initialDate &&
            (widget.event != null || _isBlank))) {
      final e = widget.event;
      _titleController.text = e?.title ?? '';
      _notesController.text = e?.notes ?? '';
      _lastNotesText = _notesController.text;
      _loadFields(e);
      _isDone = _doneState(e);
      _titleError = null;
    }
    if (widget.focusTitleOnOpen && !oldWidget.focusTitleOnOpen) {
      _scheduleTitleFocusIfNeeded();
    }
  }

  @override
  void dispose() {
    widget.onDraft?.call(unsavedDraft());
    // Saved or dropped now, either way. Deferred: no provider may change
    // while the tree is being torn down.
    if (_holdsEditDraft) {
      final container = _container;
      scheduleMicrotask(() => storeCalendarEditDraft(container, null));
    }
    _lifecycle?.dispose();
    _titleController.dispose();
    _notesController.dispose();
    _titleFocusNode.dispose();
    _notesFocusNode.dispose();
    _allDayFocusNode.dispose();
    super.dispose();
  }

  void _handleNotesChanged(String value) {
    applyListEditing(
      controller: _notesController,
      previousText: _lastNotesText,
    );
    _lastNotesText = _notesController.text;
  }

  Map<String, dynamic> _buildPayload(String title) => {
    'title': title,
    'notes': _notesController.text.trim(),
    'isFullDay': _isFullDay,
    'start': _start,
    'end': _end,
    'colorValue': _colorValue,
    'recurrence': _recurrence,
    'calendarId': _calendarId,
    'id': _eventId,
  };

  bool get _isBlank =>
      _titleController.text.trim().isEmpty &&
      _notesController.text.trim().isEmpty;

  /// What [CalendarEventPanel.onDraft] would be handed if the panel closed
  /// now.
  CalendarEventDraft? unsavedDraft() {
    if (_closingAfterSave || _intentionalDiscard || _isBlank) return null;
    return CalendarEventDraft(
      title: _titleController.text,
      notes: _notesController.text,
      isFullDay: _isFullDay,
      start: _start,
      end: _end,
      colorValue: _colorValue,
      recurrence: _recurrence,
      calendarId: _calendarId,
      calendarIdBasis: widget.initialCalendarId,
      reminderOffset: _reminderOffset,
      createdOn: DateUtils.dateOnly(DateTime.now()),
    );
  }

  /// Returns true when the form is valid and [onSave] was called.
  bool _trySave({bool showValidationErrors = true}) {
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      if (showValidationErrors) {
        setState(() => _titleError = 'Title cannot be empty');
        _titleFocusNode.requestFocus();
      }
      return false;
    }
    _closingAfterSave = true;
    unawaited(_saveReminder());
    widget.onSave(_buildPayload(title));
    return true;
  }

  void _saveInBackground() {
    final title = _titleController.text.trim();
    if (title.isEmpty || _closingAfterSave || _intentionalDiscard) return;
    _savedInBackground = true;
    unawaited(_saveReminder(askPermission: false));
    widget.onBackgrounded!(_buildPayload(title));
  }

  Future<void> _saveReminder({bool askPermission = true}) async {
    // Captured first: saving closes the panel.
    final container = ProviderScope.containerOf(context, listen: false);
    final offset = _reminderOffset;
    final changed = await setEntityReminder(
      container.read(reminderRepositoryProvider),
      kind: ReminderSourceKind.calendarEvent,
      entityId: _eventId,
      offsetMinutes: offset,
    );
    // Written in the background already, but not yet asked about.
    if (!changed && !(askPermission && _savedInBackground)) return;
    container.invalidate(entityRemindersProvider);
    if (offset != null && askPermission) {
      unawaited(container.read(reminderOsNotifierProvider).requestPermission());
    }
  }

  void _submit() {
    // The submit scope wraps the whole panel, so Enter fires here even while a
    // sub-popover is open — and onSave's Navigator.pop() would then pop the
    // sub-popover instead of the panel, leaving _closingAfterSave latched and
    // every later edit silently discarded on dismissal.
    if (_isDatePopoverOpen ||
        _isTimePopoverOpen ||
        _isRepeatPopoverOpen ||
        _isReminderPopoverOpen) {
      return;
    }
    _trySave();
  }

  void _discard() {
    _intentionalDiscard = true;
    widget.onCancel();
  }

  void _handleDismissPop() {
    if (_intentionalDiscard || _closingAfterSave) {
      Navigator.of(context).pop();
      return;
    }

    // Clicking outside the popup saves valid edits; invalid forms are discarded,
    // but for what a floater left here, which goes back to it.
    if (!_trySave(showValidationErrors: false)) {
      _intentionalDiscard = !_holdsFloaterDraft;
      Navigator.of(context).pop();
    }
  }

  int _calendarFlagColor(Calendar calendar) =>
      calendar.colorValue ?? Theme.of(context).colorScheme.primary.toARGB32();

  Future<void> _openTimePopover(BuildContext buttonContext) async {
    _dropTouchFocus();
    setState(() => _isTimePopoverOpen = true);
    final result = await showContextualPopover<DateTimeRange>(
      context: context,
      buttonContext: buttonContext,
      width: 360, // Wider to fit two spinners
      accentColor: paletteColor(_colorValue, context),
      builder: (ctx) => TimeRangePopover(
        initialStart: _start,
        initialEnd: _end,
        onChanged: (DateTimeRange range) {
          setState(() {
            _start = range.start;
            _end = range.end;
          });
        },
      ),
    );
    if (!mounted) return;
    setState(() => _isTimePopoverOpen = false);
    if (result != null) {
      setState(() {
        _start = result.start;
        _end = result.end;
      });
    }
    _refocusAfterPopover();
  }

  Future<void> _openRepeatPopover(BuildContext buttonContext) async {
    _dropTouchFocus();
    setState(() => _isRepeatPopoverOpen = true);
    final rule = await showContextualPopover<RecurrenceRule>(
      context: context,
      buttonContext: buttonContext,
      width: kRepeatPopoverWidth,
      accentColor: paletteColor(_colorValue, context),
      builder: (ctx) => RepeatSelectorPopover(
        initialRule: _recurrence,
        anchor: _start,
        accentColor: paletteColor(_colorValue, context),
      ),
    );
    if (!mounted) return;
    setState(() {
      _isRepeatPopoverOpen = false;
      if (rule != null) _recurrence = rule;
    });
    _refocusAfterPopover();
  }

  /// Hands focus back to the Title once a picker closes. Unfocusing instead
  /// parked it on the panel's route scope, above every key handler in the
  /// panel, so Ctrl+Enter and typing went nowhere. In the Title, Enter still
  /// saves (its onSubmitted) and Ctrl+Enter reaches [CtrlEnterToSubmitScope].
  ///
  /// The caret then goes to the end of it: a desktop single-line field selects
  /// all of its text when focused from outside, so the next keystroke would
  /// replace the title.
  ///
  /// Desktop only: on a touch device focusing the Title would raise the soft
  /// keyboard after every pick, and there is no Ctrl+Enter to keep working.
  void _refocusAfterPopover() {
    if (!_hasHardwareKeyboard) {
      FocusManager.instance.primaryFocus?.unfocus();
      return;
    }
    _titleFocusNode.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_titleFocusNode.hasFocus) return;
      _titleController.selection = TextSelection.collapsed(
        offset: _titleController.text.length,
      );
    });
  }

  bool get _hasHardwareKeyboard => switch (defaultTargetPlatform) {
    TargetPlatform.windows ||
    TargetPlatform.macOS ||
    TargetPlatform.linux => true,
    _ => false,
  };

  /// Run before a popover opens: closing one hands focus back to the field that
  /// had it, which on a touch device brings the keyboard up again (BUG-606).
  void _dropTouchFocus() {
    if (!_hasHardwareKeyboard) FocusManager.instance.primaryFocus?.unfocus();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.onDraft != null) {
      ref.listen(calendarCaptureDraftProvider, (_, draft) => _takeDraft(draft));
    }
    final accent = paletteColor(_colorValue, context);
    final baseTheme = Theme.of(context);
    final eventTheme = baseTheme.copyWith(
      colorScheme: baseTheme.colorScheme.copyWith(
        primary: accent,
        onPrimary: onColorLabel(accent),
      ),
      popupMenuTheme: VoyagerMenuTheme.popupMenuTheme(
        textTheme: baseTheme.textTheme,
        onSurface: baseTheme.colorScheme.onSurface,
        accentColor: accent,
        color: baseTheme.popupMenuTheme.color,
      ),
      menuTheme: VoyagerMenuTheme.menuTheme(
        accentColor: accent,
        color: baseTheme.popupMenuTheme.color,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return accent;
          return null;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return accent.withValues(alpha: 0.45);
          }
          return null;
        }),
      ),
      inputDecorationTheme: baseTheme.inputDecorationTheme.copyWith(
        floatingLabelStyle: baseTheme.textTheme.labelLarge?.copyWith(
          color: accent,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(VoyagerTheme.fieldRadius),
          borderSide: BorderSide(
            color: accent.withValues(alpha: 0.95),
            width: 1.8,
          ),
        ),
      ),
    );
    final panel = Padding(
      padding: const EdgeInsets.fromLTRB(14, _kPanelPaddingTop, 14, 14),
      child: Theme(
        data: eventTheme,
        child: EnterToSubmitScope(
          onSubmit: _submit,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Headroom for the close ✕ that floats over this column's
              // top-right (see the Stack below). It has to clear the ✕'s tap
              // target, not just its glyph: the all-day toggle at the end of
              // row 1 is a full 48px target, so anything the ✕ reaches into
              // is a region where the two overlap and the ✕ — painted last —
              // silently wins the click.
              const SizedBox(height: _kCloseButtonClearance),
              // ── Row 1: title + all-day icon ───────────────────────────
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        LabeledTextField(
                          label: 'Title',
                          controller: _titleController,
                          focusNode: _titleFocusNode,
                          textInputAction: TextInputAction.done,
                          accentColor: accent,
                          dense: true,
                          contentPadding: const EdgeInsets.fromLTRB(
                            15,
                            15,
                            40,
                            15,
                          ),
                          onSubmitted: (_) => _submit(),
                          onChanged: (_) {
                            if (_titleError != null) {
                              setState(() => _titleError = null);
                            }
                          },
                        ),
                        if (widget.calendars.isNotEmpty)
                          Positioned(
                            top: 0,
                            right: 10,
                            child: JournalTitleCornerFlag(
                              colorValue:
                                  widget.calendars
                                      .cast<Calendar?>()
                                      .firstWhere(
                                        (c) => c?.id == _calendarId,
                                        orElse: () => null,
                                      )
                                      ?.colorValue ??
                                  accent.toARGB32(),
                              onSelected: (v) =>
                                  setState(() => _calendarId = v),
                              tooltip: 'Move to calendar',
                              selectedValue: _calendarId,
                              items: [
                                for (final calendar in widget.calendars)
                                  ScopeSwitcherItem<String>(
                                    value: calendar.id,
                                    label: calendar.name,
                                    color: Color(_calendarFlagColor(calendar)),
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Transform.translate(
                    offset: const Offset(2, 0),
                    child: IconButton(
                      focusNode: _allDayFocusNode,
                      onPressed: _toggleFullDay,
                      tooltip: _isFullDay ? 'All day (on)' : 'All day (off)',
                      padding: EdgeInsets.zero,
                      constraints: kMinTouchTarget,
                      icon: Icon(
                        PhosphorIconsRegular.clockCountdown,
                        size: 18,
                        color: _isFullDay
                            ? accent
                            : baseTheme.colorScheme.onSurface.withValues(
                                alpha: 0.35,
                              ),
                      ),
                    ),
                  ),
                ],
              ),
              if (_titleError != null) ...[
                const SizedBox(height: 4),
                Text(
                  _titleError!,
                  style: TextStyle(
                    color: baseTheme.colorScheme.error,
                    fontSize: 12,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              // ── Row 2: date/time pills + repeat ───────────────────────
              //
              // The pills scroll and the repeat button does not. A multi-day
              // event with a time range ("Mar 30 → Apr 2", "10:00 AM →
              // 11:00 AM") is the widest this row ever gets; letting the
              // repeat button share the scroll view would push it off the
              // right edge exactly when it is hardest to reach, so it is
              // pinned outside and the pills scroll under it instead.
              Row(
                children: [
                  Expanded(
                    child: VoyagerScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Builder(
                            builder: (buttonContext) {
                              final isMultiDay =
                                  _start.year != _end.year ||
                                  _start.month != _end.month ||
                                  _start.day != _end.day;
                              final dateFormat = isMultiDay
                                  ? DateFormat('MMM d')
                                  : DateFormat('EEE, MMM d');
                              final label = isMultiDay
                                  ? '${dateFormat.format(_start)} → ${dateFormat.format(_end)}'
                                  : dateFormat.format(_start);
                              return SelectorPill(
                                dense: true,
                                ellipsize: false,
                                isActive: _isDatePopoverOpen,
                                label: label,
                                accentColor: accent,
                                onTap: () async {
                                  _dropTouchFocus();
                                  setState(() => _isDatePopoverOpen = true);
                                  final dateRange =
                                      await showContextualPopover<
                                        DateTimeRange
                                      >(
                                        context: context,
                                        buttonContext: buttonContext,
                                        width: kDateSelectorPopoverSize.width,
                                        height: kDateSelectorPopoverSize.height,
                                        accentColor: accent,
                                        builder: (ctx) => DateSelectorPopover(
                                          initialStartDate: _start,
                                          initialEndDate: _end,
                                          accentColor: accent,
                                        ),
                                      );
                                  if (!mounted) return;
                                  setState(() => _isDatePopoverOpen = false);
                                  if (dateRange != null) {
                                    setState(() {
                                      final duration = _end.difference(_start);
                                      _start = DateTime(
                                        dateRange.start.year,
                                        dateRange.start.month,
                                        dateRange.start.day,
                                        _start.hour,
                                        _start.minute,
                                      );
                                      var end = DateTime(
                                        dateRange.end.year,
                                        dateRange.end.month,
                                        dateRange.end.day,
                                        _end.hour,
                                        _end.minute,
                                      );
                                      // Collapsing a multi-day range onto one
                                      // day carries both wall clocks onto that
                                      // date, which can put the end before the
                                      // start (Mar 1 14:00 → Mar 3 09:00,
                                      // re-pointed at Mar 5, reads 14:00 →
                                      // 09:00). Nothing downstream rejects
                                      // that, so re-derive from the duration.
                                      if (!end.isAfter(_start)) {
                                        end = _start.add(
                                          duration > Duration.zero
                                              ? duration
                                              : const Duration(hours: 1),
                                        );
                                      }
                                      _end = end;
                                    });
                                  }
                                },
                              );
                            },
                          ),
                          if (!_isFullDay) ...[
                            const SizedBox(width: 6),
                            Builder(
                              builder: (buttonContext) => SelectorPill(
                                dense: true,
                                ellipsize: false,
                                isActive: _isTimePopoverOpen,
                                accentColor: accent,
                                onTap: () => _openTimePopover(buttonContext),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      TimeOfDay.fromDateTime(
                                        _start,
                                      ).format(context),
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelMedium
                                          ?.copyWith(
                                            color: Theme.of(
                                              context,
                                            ).colorScheme.onSurface,
                                            fontWeight: FontWeight.w500,
                                          ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 2,
                                      ),
                                      child: Icon(
                                        Icons.arrow_forward,
                                        size: 10,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSurface
                                            .withValues(alpha: 0.5),
                                      ),
                                    ),
                                    Text(
                                      TimeOfDay.fromDateTime(
                                        _end,
                                      ).format(context),
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelMedium
                                          ?.copyWith(
                                            color: Theme.of(
                                              context,
                                            ).colorScheme.onSurface,
                                            fontWeight: FontWeight.w500,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  // Hidden for a detached occurrence: it is one occurrence of
                  // its parent series, not a series of its own, and giving it a
                  // rule of its own makes it render on days the parent's
                  // exception list does not cover.
                  if (widget.event?.isRecurrenceOverride != true)
                    Builder(
                      builder: (buttonContext) => RepeatIconButton(
                        rule: _recurrence,
                        anchor: _start,
                        accentColor: accent,
                        isOpen: _isRepeatPopoverOpen,
                        onPressed: () => _openRepeatPopover(buttonContext),
                      ),
                    ),
                  ReminderBellButton(
                    offsetMinutes: _reminderOffset,
                    accentColor: accent,
                    onOpenChanged: (open) {
                      if (open) _dropTouchFocus();
                      setState(() => _isReminderPopoverOpen = open);
                    },
                    onChanged: (minutes) =>
                        setState(() => _reminderOffset = minutes),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              // ── Row 3: notes ─────────────────────────────────────────
              LabeledTextField(
                label: 'Notes',
                controller: _notesController,
                focusNode: _notesFocusNode,
                maxLines: 3,
                keyboardType: TextInputType.multiline,
                textInputAction: TextInputAction.newline,
                accentColor: accent,
                onChanged: _handleNotesChanged,
              ),
              // ── Row 4: color swatches (no label) ─────────────────────
              ColorPickerField(
                label: '',
                value: _colorValue,
                swatchRadius: 14,
                maxHeight: paletteViewportHeight(
                  14,
                  visibleRows: 2,
                  clipPartialNextRow: true,
                ),
                onChanged: (value) {
                  setState(() => _colorValue = value);
                  ContextualPopoverAccent.update(context, Color(value));
                },
              ),
              const SizedBox(height: 10),
              // ── Row 5: cancel / save ──────────────────────────────────
              //
              // Stretched to one height: the done button is icon-only, and an
              // icon runs a pixel shorter than a line of label text.
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    GlassButton(
                      onPressed: _discard,
                      label: 'Cancel',
                      dense: true,
                    ),
                    const Spacer(),
                    // Here rather than with the repeat and bell in row 2: a
                    // multi-day timed event already fills that row, and this
                    // row is empty between its two buttons.
                    if (_isDone != null && widget.onToggleDone != null) ...[
                      GlassButton(
                        onPressed: _toggleDone,
                        tooltip: _isDone! ? 'Mark as not done' : 'Mark as done',
                        dense: true,
                        icon: Icon(
                          _isDone!
                              ? PhosphorIconsFill.checkCircle
                              : PhosphorIconsRegular.checkCircle,
                        ),
                        iconColor: _isDone! ? accent : null,
                      ),
                      const SizedBox(width: 8),
                    ],
                    GlassButton(onPressed: _submit, label: 'Save', dense: true),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );

    final content = Stack(
      clipBehavior: Clip.none,
      children: [
        CtrlEnterToSubmitScope(onSubmit: _submit, child: panel),
        if (widget.leading case final leading?)
          Positioned(
            top: _kCloseButtonTop,
            left: 14,
            height: _kCloseButtonSize,
            child: Row(
              children: [
                leading,
                const SizedBox(width: 8),
                Text('New event', style: baseTheme.textTheme.titleSmall),
              ],
            ),
          ),
        Positioned(
          top: _kCloseButtonTop,
          right: 6,
          child: IconButton(
            onPressed: _discard,
            icon: const Icon(Icons.close, size: 16),
            tooltip: 'Close',
            padding: EdgeInsets.zero,
            // Deliberately smaller than [kMinTouchTarget]: this button floats
            // over the top of the form rather than sitting in a row of its
            // own, so every pixel it claims is a pixel taken off the control
            // beneath it. 32 still leaves 8px of slop around the 16px glyph.
            //
            // `constraints` alone would not have shrunk it: IconButton's
            // default padded tap target wraps the whole thing back out to 48
            // whatever the constraints say, which is where the ✕'s reach into
            // the all-day toggle came from in the first place.
            style: IconButton.styleFrom(
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            constraints: const BoxConstraints.tightFor(
              width: _kCloseButtonSize,
              height: _kCloseButtonSize,
            ),
          ),
        ),
      ],
    );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _handleDismissPop();
      },
      child: content,
    );
  }
}
