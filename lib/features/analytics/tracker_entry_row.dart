import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/layout/touch_target.dart';
import 'package:voyager/core/theme/palette_color.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/utils/ids.dart';
import 'package:voyager/core/widgets/field_scroll_padding.dart';
import 'package:voyager/core/widgets/notification_urgency_dot.dart';
import 'package:voyager/core/widgets/voyager_dropdown_button.dart';
import 'package:voyager/domain/models/analytics_models.dart';
import 'package:voyager/domain/models/enums.dart';
import 'package:voyager/features/analytics/counter_controls.dart';

/// Sort comparator for trackers within a single group (starred, or one
/// cadence): manual [StatisticTracker.sortOrder] first, falling back to
/// creation order so freshly-created trackers — which all default to
/// sortOrder 0 — still land in a stable, sensible position.
int compareTrackerOrder(StatisticTracker a, StatisticTracker b) {
  if (a.sortOrder != b.sortOrder) return a.sortOrder.compareTo(b.sortOrder);
  return a.createdAt.compareTo(b.createdAt);
}

/// Like [ReorderableDelayedDragStartListener], but lifts into a drag after a
/// shorter hold. The framework default ([ReorderableDelayedDragStartListener],
/// via [DelayedMultiDragGestureRecognizer]) is [kLongPressTimeout] = 500 ms;
/// stat rows drag from a 200 ms hold so reordering feels quicker without
/// colliding with the plain tap that opens the detail popup. A mouse has to move
/// after the hold too, or a slow click would lift the row instead of clicking.
/// A finger lifts it at the end of the hold, before a long press can open the
/// row's menu.
class QuickDelayedDragStartListener extends ReorderableDragStartListener {
  const QuickDelayedDragStartListener({
    super.key,
    required super.child,
    required super.index,
    super.enabled,
  });

  @override
  MultiDragGestureRecognizer createRecognizer() {
    return _QuickDragGestureRecognizer(debugOwner: this);
  }
}

class _QuickDragGestureRecognizer extends DelayedMultiDragGestureRecognizer {
  _QuickDragGestureRecognizer({required super.debugOwner})
    : super(delay: const Duration(milliseconds: 200));

  @override
  MultiDragPointerState createNewPointerState(PointerDownEvent event) =>
      event.kind == PointerDeviceKind.mouse
      ? _HeldDragPointerState(
          event.position,
          delay,
          event.kind,
          gestureSettings,
        )
      : super.createNewPointerState(event);
}

/// Starts the drag once the pointer has been held for the delay and then moves.
class _HeldDragPointerState extends MultiDragPointerState {
  _HeldDragPointerState(
    super.initialPosition,
    Duration delay,
    super.kind,
    super.gestureSettings,
  ) {
    _hold = Timer(delay, () => _held = true);
  }

  late final Timer _hold;
  var _held = false;

  /// Set once the arena is won, which is at once when nothing else wants the
  /// pointer.
  GestureMultiDragStartCallback? _starter;

  @override
  void checkForResolutionAfterMove() {
    if (pendingDelta!.distance <= computeHitSlop(kind, gestureSettings)) return;
    if (!_held) {
      _hold.cancel();
      resolve(GestureDisposition.rejected);
    } else if (_starter case final starter?) {
      _starter = null;
      starter(initialPosition);
    } else {
      resolve(GestureDisposition.accepted);
    }
  }

  @override
  void accepted(GestureMultiDragStartCallback starter) {
    if (_held &&
        pendingDelta!.distance > computeHitSlop(kind, gestureSettings)) {
      starter(initialPosition);
    } else {
      _starter = starter;
    }
  }

  @override
  void dispose() {
    _hold.cancel();
    super.dispose();
  }
}

/// A single tracker's inline entry editor for [date] — name and a
/// type-specific input (integer/boolean/enum, colored to the tracker's own
/// accent), plus a trailing slot that shows either an urgency badge or a
/// brief "saved" checkmark flash after writing. Used embedded in the
/// notification popover's Analytics section.
///
/// Enum/boolean edits save immediately; integer edits are held locally
/// (see [TrackerEntryRowState.commit]) until the section's centralized Save
/// button commits them, since typing a number has no natural "done" moment
/// the way selecting a dropdown option or flipping a switch does.
/// Input rule for a tracker's number field: up to [kTrackerNumberMaxDigits]
/// whole digits and, when [decimal], two decimals, with a leading minus when
/// [signed]. Text typed or pasted at the end is trimmed to the part that fits
/// ("12.345" → "12.34"); an edit anywhere else that would break the rule is
/// rejected, leaving the field as it was. Trimming there kept only the
/// leading match, so a digit typed into the middle of a full field silently
/// pushed the last digit off the end.
TextInputFormatter trackerNumberFormatter({
  required bool signed,
  bool decimal = true,
}) {
  final rule = RegExp(
    '^${signed ? '-?' : ''}\\d{0,$kTrackerNumberMaxDigits}'
    '${decimal ? '(\\.\\d{0,2})?' : ''}',
  );
  return TextInputFormatter.withFunction((oldValue, newValue) {
    final text = newValue.text;
    final fit = rule.matchAsPrefix(text)![0]!;
    if (fit.length == text.length) return newValue;
    final caret = newValue.selection.isValid
        ? newValue.selection.end
        : text.length;
    if (caret != text.length) return oldValue;
    return TextEditingValue(
      text: fit,
      selection: TextSelection.collapsed(offset: fit.length),
    );
  });
}

class TrackerEntryRow extends ConsumerStatefulWidget {
  const TrackerEntryRow({
    super.key,
    required this.tracker,
    required this.date,
    this.onDirtyChanged,
    this.dragIndex,
    this.onOpen,
  });

  final StatisticTracker tracker;
  final DateTime date;

  /// Called on a tap on the row's name. A hold there still drags it.
  final VoidCallback? onOpen;

  /// This row's position in an enclosing reorderable list, which makes its
  /// name a press-and-hold drag handle. Only the name: the editor beside it
  /// keeps its own taps. Null when the row isn't reorderable.
  final int? dragIndex;

  /// Notified with `true` when this row has an unsaved integer edit pending,
  /// and `false` once it's saved (or reverted). Lets the section aggregate
  /// which rows the centralized Save button needs to commit.
  final ValueChanged<bool>? onDirtyChanged;

  @override
  ConsumerState<TrackerEntryRow> createState() => TrackerEntryRowState();
}

class TrackerEntryRowState extends ConsumerState<TrackerEntryRow> {
  static const _editorHeight = 32.0;
  static const _editorBorderRadius = VoyagerTheme.fieldRadius;
  // Fixed so the trailing badge/checkmark/empty states never change the
  // row's width — only what's centered inside this slot changes.
  static const _trailingSlotWidth = 18.0;

  /// The "0-10" range line under a capped integer field: the gap above it and
  /// its own line height. Read by [_buildEditor] to reserve the same strip
  /// *above* the field, so the editor's midline stays the field's midline —
  /// which is what the name beside it and the badge after it are centred on.
  /// Without the mirror a capped row hung its badge 4px below the box it
  /// belongs to while an uncapped one sat true, and a column of mixed
  /// trackers read as drifting further out of line the further down it went.
  static const _capLabelFontSize = 7.0;
  static const _capLabelGap = 1.0;
  static const _capLabelExtent = _capLabelGap + _capLabelFontSize;

  final _intController = TextEditingController();
  final _intFocusNode = FocusNode();
  String? _enumValue;

  /// Bumped when a stored value, not a pick here, changes [_enumValue].
  int _enumSyncs = 0;
  bool _saved = false;
  bool _dirty = false;
  TrackerValue? _existing;

  @override
  void initState() {
    super.initState();
    _intController.text = widget.tracker.defaultInt.toString();
    _intFocusNode.addListener(_handleIntFocusChange);
  }

  @override
  void didUpdateWidget(covariant TrackerEntryRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.date != widget.date) {
      if (_dirty) {
        _commitPendingForDateChange(_existing, _periodOf(oldWidget.date));
        widget.onDirtyChanged?.call(false);
      }
      setState(() {
        _saved = false;
        _dirty = false;
      });
    }
  }

  /// Flushes a pending integer edit for the date being navigated away from,
  /// so switching dates (or closing the popover) doesn't silently drop it.
  /// Written separately from [_saveValue] because that path targets
  /// `widget.date`, which has already moved on to the new date by the time
  /// this runs.
  Future<void> _commitPendingForDateChange(
    TrackerValue? existing,
    DateTime date,
  ) async {
    final raw = double.tryParse(_intController.text.trim());
    if (raw == null) return;
    final val = _clampInt(raw);
    final now = utcNow();
    final repo = ref.read(trackerRepositoryProvider);
    final id = existing?.id ?? trackerValueId(widget.tracker.id, date);
    // Read back from disk rather than trusting [existing]: `listValues`
    // filters tombstones out, so a period that was deleted arrives here with
    // a null `existing` while the row survives at a higher version. See
    // [_saveValue].
    final onDisk = await repo.getValue(id);
    final kept = otherTypeReadings(onDisk, widget.tracker.type);
    await repo.upsertValue(
      TrackerValue(
        id: id,
        trackerId: widget.tracker.id,
        periodStart: date,
        intValue: val,
        boolValue: kept.boolValue,
        enumValue: kept.enumValue,
        createdAt: onDisk?.createdAt ?? existing?.createdAt ?? now,
        updatedAt: now,
        version: (onDisk?.version ?? 0) + 1,
        deletedAt: null,
      ),
    );
    ref.invalidate(trackerValuesProvider(widget.tracker.id));
    ref.invalidate(pendingStatEntriesProvider);
  }

  @override
  void dispose() {
    _intFocusNode.removeListener(_handleIntFocusChange);
    _intFocusNode.dispose();
    _intController.dispose();
    super.dispose();
  }

  /// Saves this row's pending integer edit, if any. No-op for rows that
  /// aren't dirty (enum/boolean rows never are — they save on interaction).
  /// Called by the section's centralized Save button.
  Future<void> commit() async {
    if (!_dirty) return;
    await _saveInt(_existing);
  }

  /// Clamps whatever's typed to the tracker's valid range the moment focus
  /// leaves the field, so an out-of-range value never lingers on screen
  /// waiting for a save/Enter that may not come.
  ///
  /// While the field only shows the tracker's default (nothing recorded for
  /// the period yet), focusing it clears the text so a reading can be typed
  /// straight in; leaving it untouched puts back what's stored — a reading
  /// that arrived while it was cleared — or else the default.
  void _handleIntFocusChange() {
    if (_intFocusNode.hasFocus) {
      if (_existing == null && !_dirty) _intController.clear();
      return;
    }
    if (!_dirty && _intController.text.isEmpty) {
      _intController.text = formatTrackerNumber(
        _existing?.intValue ?? widget.tracker.defaultInt.toDouble(),
      );
      return;
    }
    final raw = double.tryParse(_intController.text.trim());
    if (raw == null) return;
    final clamped = formatTrackerNumber(_clampInt(raw));
    if (_intController.text != clamped) {
      _intController.text = clamped;
    }
  }

  /// The start of the period [date] falls in, which is the date this
  /// tracker's value for it is stored under: [date] itself for a daily
  /// tracker, else its week's Monday, its month's 1st or its year's Jan 1.
  DateTime _periodOf(DateTime date) => ref
      .read(periodicPromptServiceProvider)
      .trackerPeriodStartFor(date, widget.tracker.cadence);

  /// Ordered, not trusted — a tracker can carry a lower limit above its upper
  /// one and `num.clamp` throws on an inverted range, which this reaches from
  /// [_handleIntFocusChange] on plain focus loss. See [clampToTrackerRange].
  double _clampInt(double raw) => clampToTrackerRange(raw, widget.tracker);

  @override
  Widget build(BuildContext context) {
    if (widget.tracker.type == TrackerType.counter) {
      return _buildCounterRow(context);
    }
    final valuesAsync = ref.watch(
      trackerValuesProvider(widget.tracker.id).settled,
    );
    final theme = Theme.of(context);
    final accent = paletteColor(widget.tracker.colorValue, context);

    return valuesAsync.when(
      data: (values) {
        final period = _periodOf(widget.date);
        final existing = values.cast<TrackerValue?>().firstWhere(
          (v) =>
              v != null &&
              v.periodStart.year == period.year &&
              v.periodStart.month == period.month &&
              v.periodStart.day == period.day,
          orElse: () => null,
        );
        _existing = existing;

        // Sync the int/enum editors from persisted state once, unless we're
        // still showing the transient "saved" flash for a value we just
        // wrote, or the user has an unsaved integer edit pending.
        if (!_saved && !_dirty) {
          // Not while focused and cleared for typing (see
          // [_handleIntFocusChange]), or a rebuild would put the default back.
          if (widget.tracker.type == TrackerType.integer &&
              !(_intFocusNode.hasFocus && _intController.text.isEmpty)) {
            final val = formatTrackerNumber(
              existing?.intValue ?? widget.tracker.defaultInt.toDouble(),
            );
            if (_intController.text != val) {
              _intController.text = val;
              _intController.selection = TextSelection(
                baseOffset: 0,
                extentOffset: _intController.text.length,
              );
            }
          } else if (widget.tracker.type == TrackerType.enumType) {
            final val = existing?.enumValue ?? widget.tracker.defaultEnumOption;
            final synced = widget.tracker.enumOptions.contains(val)
                ? val
                : null;
            if (synced != _enumValue) {
              _enumValue = synced;
              _enumSyncs++;
            }
          }
        }

        final isToday = _isSameDate(widget.date, DateTime.now());
        final isUrgent = isToday && existing == null;

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(flex: 3, child: _buildName(theme)),
              const SizedBox(width: 10),
              Expanded(flex: 2, child: _buildEditor(existing, theme, accent)),
              const SizedBox(width: 6),
              // Trailing slot — urgency badge, saved checkmark, or empty.
              // Fixed width so switching between those states (e.g. on save)
              // never shifts the rest of the row.
              SizedBox(
                width: _trailingSlotWidth,
                height: _editorHeight,
                child: Center(
                  child: _saved
                      ? Icon(
                          PhosphorIconsRegular.checkCircle,
                          size: 16,
                          color: theme.colorScheme.primary,
                        )
                      : (isUrgent
                            ? NotificationUrgencyDot(
                                important: false,
                                accent: theme.colorScheme.primary,
                              )
                            : null),
                ),
              ),
            ],
          ),
        );
      },
      loading: () => const LinearProgressIndicator(),
      error: (e, _) => Text('$e'),
    );
  }

  /// `[−] total [+]` for [TrackerEntryRow.date]: the running total through
  /// that day, and each press saved at once rather than held for the
  /// section's Save — a counter has nothing typed to commit. Never urgent,
  /// since there's no value for a day to be missing.
  Widget _buildCounterRow(BuildContext context) {
    final theme = Theme.of(context);
    final adjustments =
        ref
            .watch(counterAdjustmentsProvider(widget.tracker.id).settled)
            .valueOrNull ??
        const <CounterAdjustment>[];
    final step = ref.watch(counterStepProvider);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      // The stepper starts where the other rows' editors do (their flex 2
      // of 5), but takes the room a longer total needs from the name rather
      // than overflowing the row (BUG-631).
      child: LayoutBuilder(
        builder: (context, constraints) {
          final editorColumn =
              (constraints.maxWidth - 10 - 6 - _trailingSlotWidth) * 2 / 5;
          return Row(
            children: [
              Expanded(child: _buildName(theme)),
              const SizedBox(width: 10),
              ConstrainedBox(
                constraints: BoxConstraints(minWidth: editorColumn),
                // Taller than the other editors: − and + need a fingertip's
                // 48 dp (BUG-635).
                child: SizedBox(
                  height: kMinTouchTarget.minHeight,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    widthFactor: 1,
                    child: CounterStepper(
                      value: counterTotalThrough(adjustments, widget.date),
                      color: paletteColor(widget.tracker.colorValue, context),
                      textStyle: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 13,
                      ),
                      iconSize: 12,
                      onStep: step == null
                          ? null
                          : (delta) =>
                                step(widget.tracker.id, widget.date, delta),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6 + _trailingSlotWidth),
            ],
          );
        },
      ),
    );
  }

  Widget _buildName(ThemeData theme) {
    final name = Text(
      widget.tracker.name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.bodySmall?.copyWith(
        fontSize: 10,
        fontWeight: FontWeight.w500,
      ),
    );
    final dragIndex = widget.dragIndex;
    final onOpen = widget.onOpen;
    if (dragIndex == null && onOpen == null) return name;
    // Filled out to the editor's height and painted (transparently) so the
    // whole cell takes the press, not just the glyphs.
    Widget cell = MouseRegion(
      cursor: onOpen != null
          ? SystemMouseCursors.click
          : SystemMouseCursors.grab,
      child: ColoredBox(
        color: Colors.transparent,
        child: SizedBox(
          height: _editorHeight,
          child: Align(alignment: Alignment.centerLeft, child: name),
        ),
      ),
    );
    if (onOpen != null) cell = GestureDetector(onTap: onOpen, child: cell);
    if (dragIndex == null) return cell;
    return QuickDelayedDragStartListener(index: dragIndex, child: cell);
  }

  Widget _buildEditor(TrackerValue? existing, ThemeData theme, Color accent) {
    switch (widget.tracker.type) {
      // Built by [_buildCounterRow] instead.
      case TrackerType.counter:
        return const SizedBox.shrink();
      case TrackerType.integer:
        final cap = widget.tracker.integerCap;
        final minVal = widget.tracker.defaultInt;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // See [_capLabelExtent]: the range line below is balanced above.
            if (cap != null) const SizedBox(height: _capLabelExtent),
            // Centred, not stretched: on desktop's compact density the field
            // draws only 24px of border, and handed the full slot it pins that
            // to the top — hanging its midline 4px above the name and badge.
            SizedBox(
              height: _editorHeight,
              child: Align(
                child: TextField(
                  controller: _intController,
                  focusNode: _intFocusNode,
                  autofocus: false,
                  keyboardType: const TextInputType.numberWithOptions(
                    signed: true,
                    decimal: true,
                  ),
                  inputFormatters: [trackerNumberFormatter(signed: true)],
                  textAlign: TextAlign.left,
                  textAlignVertical: TextAlignVertical.center,
                  scrollPadding: kVoyagerFieldScrollPadding,
                  style: theme.textTheme.bodySmall?.copyWith(fontSize: 10),
                  decoration: InputDecoration(
                    isDense: true,
                    isCollapsed: true,
                    filled: true,
                    fillColor:
                        theme.inputDecorationTheme.fillColor ??
                        theme.colorScheme.surface,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 9,
                    ),
                    border: _editorBorder(accent, width: 1.3),
                    enabledBorder: _editorBorder(accent, width: 1.3),
                    focusedBorder: _editorBorder(accent, width: 1.8),
                  ),
                  onChanged: (_) {
                    if (!_dirty) {
                      setState(() => _dirty = true);
                      widget.onDirtyChanged?.call(true);
                    }
                  },
                  onSubmitted: (_) => _saveInt(existing),
                ),
              ),
            ),
            if (cap != null) ...[
              const SizedBox(height: _capLabelGap),
              Text(
                '$minVal-$cap',
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: _capLabelFontSize,
                  height: 1,
                  color: theme.colorScheme.onSurfaceVariant.withValues(
                    alpha: 0.6,
                  ),
                ),
              ),
            ],
          ],
        );
      case TrackerType.boolean:
        return Align(
          alignment: Alignment.centerLeft,
          child: Semantics(
            container: true,
            label: widget.tracker.name,
            child: Switch(
              value: existing?.boolValue ?? widget.tracker.defaultBool,
              onChanged: (v) => _saveValue(existing, boolValue: v),
              activeColor: accent,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
        );
      case TrackerType.enumType:
        final options = widget.tracker.enumOptions;
        final selected = _enumValue;
        final optionStyle = theme.textTheme.bodySmall?.copyWith(fontSize: 10);
        return VoyagerDropdownButtonFormField<String>(
          // A [FormField] reads [initialValue] only when first built: keyed
          // so another date's value, or a synced one, shows rather than the
          // last one picked (BUG-630).
          key: ValueKey((_periodOf(widget.date), _enumSyncs)),
          initialValue: selected,
          showCaret: false,
          // An empty row is then as tall as a filled one.
          style: optionStyle,
          accentColor: accent,
          decoration: InputDecoration(
            isDense: true,
            isCollapsed: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 4,
              vertical: 9,
            ),
            border: _editorBorder(accent, width: 1.3),
            enabledBorder: _editorBorder(accent, width: 1.3),
          ),
          items: options
              .map(
                (o) => DropdownMenuItem(
                  value: o,
                  child: Text(o, style: optionStyle),
                ),
              )
              .toList(),
          onChanged: (v) {
            setState(() => _enumValue = v);
            _saveValue(existing, enumValue: v);
          },
        );
    }
  }

  /// A tracker-colored outline matching [_editorBorderRadius] — used at rest
  /// so the border itself carries the tracker's color, replacing the old
  /// standalone color dot.
  OutlineInputBorder _editorBorder(Color accent, {required double width}) {
    return OutlineInputBorder(
      borderRadius: BorderRadius.circular(_editorBorderRadius),
      borderSide: BorderSide(color: accent, width: width),
    );
  }

  bool _isSameDate(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  Future<void> _saveInt(TrackerValue? existing) async {
    // Enter on a field only cleared for typing (see [_handleIntFocusChange])
    // logs the default it was showing.
    final untouched =
        existing == null && !_dirty && _intController.text.isEmpty;
    final raw = untouched
        ? widget.tracker.defaultInt.toDouble()
        : double.tryParse(_intController.text.trim());
    if (raw == null) return;
    final val = _clampInt(raw);
    if (_intController.text != formatTrackerNumber(val)) {
      _intController.text = formatTrackerNumber(val);
    }
    await _saveValue(existing, intValue: val);
  }

  Future<void> _saveValue(
    TrackerValue? current, {
    double? intValue,
    bool? boolValue,
    String? enumValue,
  }) async {
    final now = utcNow();
    final repo = ref.read(trackerRepositoryProvider);
    final period = _periodOf(widget.date);
    final id = current?.id ?? trackerValueId(widget.tracker.id, period);
    // Read back from disk, not from [current]: `listValues` filters
    // soft-deleted rows out, so re-entering a value on a deleted period sees
    // a null `current` even though the row still exists at a higher version.
    // `trackerValueId` is deterministic, so this writes that *same* row — at
    // version 0, which let the remote tombstone outrank the fresh local value
    // and delete it again on the next pull with nothing to explain why.
    final onDisk = await repo.getValue(id);
    // A reading logged under another type is hidden, not discarded: it comes
    // back if the tracker's type is switched back.
    final kept = otherTypeReadings(onDisk, widget.tracker.type);
    await repo.upsertValue(
      TrackerValue(
        id: id,
        trackerId: widget.tracker.id,
        periodStart: period,
        intValue: intValue ?? kept.intValue,
        boolValue: boolValue ?? kept.boolValue,
        enumValue: enumValue ?? kept.enumValue,
        createdAt: onDisk?.createdAt ?? current?.createdAt ?? now,
        updatedAt: now,
        // A write is a new revision of whatever is already there.
        version: (onDisk?.version ?? 0) + 1,
        // Re-entering a value on a deleted period lifts the tombstone.
        deletedAt: null,
      ),
    );
    ref.invalidate(trackerValuesProvider(widget.tracker.id));
    ref.invalidate(pendingStatEntriesProvider);
    if (_dirty) {
      _dirty = false;
      widget.onDirtyChanged?.call(false);
    }
    if (mounted) setState(() => _saved = true);
    // Reset saved indicator after 2s
    await Future<void>.delayed(const Duration(seconds: 2));
    if (mounted) setState(() => _saved = false);
  }
}
