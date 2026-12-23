import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:voyager/core/platform/platform_info.dart';
import 'package:voyager/core/utils/time_format.dart';
import 'package:voyager/core/widgets/date_selector_popover.dart';
import 'package:voyager/core/widgets/time_entry_field.dart';
import 'package:voyager/core/widgets/time_text_input_formatter.dart';
import 'package:voyager/core/widgets/voyager_time_picker_spinner.dart';

/// The size to open [DateTimeSelectorPopover] at: tall enough for its
/// calendar half to fit all six week rows above the Done bar.
const kDateTimeSelectorPopoverSize = Size(500, 440);

/// The Done bar's height, under its 1px divider.
const double _doneBarHeight = 48;

/// What [DateTimeSelectorPopover] returns. [hasTime] is false only for an
/// optional time left unset, when [dateTime] is the day's local midnight; a
/// picked 12:00 AM has it true.
typedef DateTimePick = ({DateTime dateTime, bool hasTime});

class DateTimeSelectorPopover extends StatefulWidget {
  final DateTime initialDateTime;
  final Color? accentColor;
  final bool optionalTime;
  final bool initialHasTime;

  /// Set when shown inline rather than as a route: Done and Enter hand the
  /// pick here instead of popping.
  final ValueChanged<DateTimePick>? onSubmitted;

  /// Inline only: the pick as it stands after each change, so a host that
  /// closes the picker some other way can keep it, as a route's dismissal
  /// does.
  final ValueChanged<DateTimePick>? onChanged;

  /// Replaces the calendar's quick-pick chips; see
  /// [DateSelectorPopover.quickPickBuilder].
  final QuickPickBuilder? quickPickBuilder;

  /// Replaces the Done bar's text with a host's own button, centred in it.
  final Widget Function(VoidCallback onPressed)? doneBuilder;

  /// Whether closing the route without Done, by Esc or a click outside,
  /// still returns the pick. False makes it cancel.
  final bool keepOnDismiss;

  const DateTimeSelectorPopover({
    super.key,
    required this.initialDateTime,
    this.accentColor,
    this.optionalTime = false,
    this.initialHasTime = true,
    this.onSubmitted,
    this.onChanged,
    this.quickPickBuilder,
    this.doneBuilder,
    this.keepOnDismiss = true,
  });

  @override
  State<DateTimeSelectorPopover> createState() =>
      _DateTimeSelectorPopoverState();
}

class _DateTimeSelectorPopoverState extends State<DateTimeSelectorPopover> {
  late DateTime _currentDateTime;
  bool _timeSelected = true;
  bool _canPop = false;
  late final TextEditingController _timeController;
  late final FocusNode _timeFocus;
  late final FocusNode _mainFocus;
  bool _focusRequested = false;
  bool _selectAllNextTap = false;

  @override
  void initState() {
    super.initState();
    _currentDateTime = widget.initialDateTime;
    _timeSelected = !widget.optionalTime || widget.initialHasTime;

    if (widget.optionalTime && !widget.initialHasTime) {
      _currentDateTime = DateTime(
        _currentDateTime.year,
        _currentDateTime.month,
        _currentDateTime.day,
        12,
      );
    }

    _timeController = TextEditingController();
    _timeFocus = FocusNode();
    _mainFocus = FocusNode();

    _timeFocus.addListener(() {
      if (mounted) {
        setState(() {
          if (!_timeFocus.hasFocus) {
            _timeController.text = _timeSelected
                ? _formatTime(_currentDateTime)
                : '';
          } else {
            // When focusing, if time wasn't selected, select it now.
            if (!_timeSelected && widget.optionalTime) {
              _timeSelected = true;
              _changed();
            }
            _timeController.text = _formatTime(_currentDateTime);
            _selectAllNextTap = true;
            selectAllTimeText(_timeController);
          }
        });
      }
    });

    _timeController.addListener(_onTimeTextChanged);
  }

  bool _isInit = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_isInit) {
      _timeController.text = _timeSelected ? _formatTime(_currentDateTime) : '';
      _isInit = true;
    }

    if (!_focusRequested) {
      final route = ModalRoute.of(context);
      if (route != null) {
        void onAnimationStatusChanged(AnimationStatus status) {
          if (status == AnimationStatus.completed &&
              mounted &&
              !_focusRequested) {
            _focusRequested = true;
            route.animation!.removeStatusListener(onAnimationStatusChanged);
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                if (_focusTimeOnOpen) {
                  _timeFocus.requestFocus();
                  selectAllTimeText(_timeController);
                } else {
                  _mainFocus.requestFocus();
                }
              }
            });
          }
        }

        if (route.animation?.status == AnimationStatus.completed) {
          _focusRequested = true;
          // Deferred past the date grid's own first-frame focus grab, which
          // is queued after this one and would otherwise win.
          WidgetsBinding.instance.addPostFrameCallback((_) async {
            await Future<void>.value();
            if (mounted) {
              if (_focusTimeOnOpen) {
                _timeFocus.requestFocus();
                selectAllTimeText(_timeController);
              } else {
                _mainFocus.requestFocus();
              }
            }
          });
        } else {
          route.animation?.addStatusListener(onAnimationStatusChanged);
        }
      }
    }
  }

  /// Whether the time field takes focus as the picker opens, ready for
  /// typing. Not on a phone, where focus raises the soft keyboard over the
  /// calendar; the spinner and calendar are the touch controls there, and a
  /// tap on the field still focuses it (BUG-422).
  bool get _focusTimeOnOpen => _timeSelected && !isAndroid;

  @override
  void dispose() {
    _timeController.dispose();
    _timeFocus.dispose();
    _mainFocus.dispose();
    super.dispose();
  }

  String _formatTime(DateTime dt) {
    return TimeOfDay.fromDateTime(dt).format(context);
  }

  void _onTimeTextChanged() {
    if (!_timeFocus.hasFocus) return;
    final parsed = parseTimeQuery(_timeController.text, _currentDateTime);
    if (parsed != null && parsed != _currentDateTime) {
      setState(() {
        _currentDateTime = parsed;
      });
      _changed();
    }
  }

  /// The pick as Done would return it: the date alone while an optional time
  /// is unset.
  DateTimePick get _result => widget.optionalTime && !_timeSelected
      ? (
          dateTime: DateTime(
            _currentDateTime.year,
            _currentDateTime.month,
            _currentDateTime.day,
          ),
          hasTime: false,
        )
      : (dateTime: _currentDateTime, hasTime: true);

  void _changed() => widget.onChanged?.call(_result);

  void _submit() {
    if (!mounted) return;
    // Typing only moves the time while the text parses, so a half-typed or
    // invalid entry would otherwise save the last value that did. Read the
    // text as it stands: an empty optional time means no time, and anything
    // unreadable keeps the picker open with the time it would have saved.
    if (_timeFocus.hasFocus) {
      final text = _timeController.text.trim();
      if (text.isEmpty && widget.optionalTime) {
        _timeSelected = false;
      } else {
        final parsed = parseTimeQuery(text, _currentDateTime);
        if (parsed == null) {
          _timeController.text = _formatTime(_currentDateTime);
          selectAllTimeText(_timeController);
          return;
        }
        _currentDateTime = parsed;
      }
    }
    final onSubmitted = widget.onSubmitted;
    if (onSubmitted != null) {
      onSubmitted(_result);
      return;
    }
    setState(() => _canPop = true);
    Navigator.of(context).maybePop(_result);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = widget.accentColor ?? theme.colorScheme.primary;
    final activeNormalTextStyle = theme.textTheme.titleLarge?.copyWith(
      color: Color.lerp(
        accent,
        theme.colorScheme.onSurface,
        0.7,
      )?.withValues(alpha: 0.4),
    );
    final activeHighlightTextStyle = theme.textTheme.titleLarge?.copyWith(
      color: accent,
      fontWeight: FontWeight.bold,
    );
    final inactiveNormalTextStyle = theme.textTheme.titleLarge?.copyWith(
      color: theme.colorScheme.onSurface.withValues(alpha: 0.15),
    );
    final inactiveHighlightTextStyle = theme.textTheme.titleLarge?.copyWith(
      color: theme.colorScheme.onSurface.withValues(alpha: 0.3),
    );

    final picker = PopScope(
      canPop: _canPop || widget.onSubmitted != null || !widget.keepOnDismiss,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (mounted) {
          setState(() => _canPop = true);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) Navigator.of(context).pop(_result);
          });
        }
      },
      child: Focus(
        focusNode: _mainFocus,
        // Enter (and Ctrl+Enter) applies the picked date and time and closes,
        // from the time field too — [_submit] reads the field's text first.
        onKeyEvent: (node, event) {
          if (event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.enter) {
            _submit();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              // The calendar's rows are as tall as its columns are wide, and
              // [kDateTimeSelectorPopoverSize] is only tall enough for six of
              // them at its width: shown any wider, the calendar widens only
              // as far as the extra height fits its six rows, and the time
              // side takes the rest.
              child: LayoutBuilder(
                builder: (context, constraints) => Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: math.min(
                        (constraints.maxWidth - 1) * 3 / 5,
                        (kDateTimeSelectorPopoverSize.width - 1) * 3 / 5 +
                            // Above the standard size's, less the Done bar
                            // and its divider below this row.
                            math.max(
                                  0,
                                  constraints.maxHeight -
                                      (kDateTimeSelectorPopoverSize.height -
                                          _doneBarHeight -
                                          1),
                                ) *
                                7 /
                                6,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.only(top: 8.0),
                        child: DateSelectorPopover(
                          initialStartDate: _currentDateTime,
                          initialEndDate: _currentDateTime,
                          singleDateMode: true,
                          inlineMode: true,
                          quickPickBuilder: widget.quickPickBuilder,
                          onDateSelected: (newDate) {
                            setState(() {
                              _currentDateTime = DateTime(
                                newDate.year,
                                newDate.month,
                                newDate.day,
                                _currentDateTime.hour,
                                _currentDateTime.minute,
                              );
                            });
                            _changed();
                            _mainFocus.requestFocus();
                          },
                        ),
                      ),
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 16.0),
                        child: Stack(
                          children: [
                            Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                AnimatedOpacity(
                                  duration: const Duration(milliseconds: 150),
                                  opacity: _timeSelected ? 1.0 : 0.25,
                                  child: Listener(
                                    onPointerDown: (_) {
                                      if (_timeFocus.hasFocus) {
                                        _mainFocus.requestFocus();
                                      }
                                    },
                                    // The time side of a phone-width picker
                                    // is narrower than the three wheels: they
                                    // shrink to fit rather than cutting AM/PM
                                    // off (BUG-420).
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: VoyagerTimePickerSpinner(
                                        time: _currentDateTime,
                                        isActive: _timeSelected,
                                        normalTextStyle: _timeSelected
                                            ? activeNormalTextStyle
                                            : inactiveNormalTextStyle,
                                        highlightedTextStyle: _timeSelected
                                            ? activeHighlightTextStyle
                                            : inactiveHighlightTextStyle,
                                        spacing: 4,
                                        itemHeight: 40,
                                        onTimeChange: (newTime) {
                                          setState(() {
                                            if (!_timeSelected &&
                                                widget.optionalTime) {
                                              _timeSelected = true;
                                            }
                                            _currentDateTime = newTime;
                                            _timeController.text = _formatTime(
                                              _currentDateTime,
                                            );
                                          });
                                          _changed();
                                        },
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 16),
                                AnimatedOpacity(
                                  duration: const Duration(milliseconds: 150),
                                  opacity: _timeSelected ? 1.0 : 0.25,
                                  // Narrower insets on a phone-width picker,
                                  // where 32 each side left the field too
                                  // narrow for "12:00 AM" (BUG-422).
                                  child: LayoutBuilder(
                                    builder: (context, constraints) => Padding(
                                      padding: EdgeInsets.symmetric(
                                        horizontal:
                                            ((constraints.maxWidth - 120) / 2)
                                                .clamp(8.0, 32.0),
                                      ),
                                      child: TimeEntryField(
                                        active: _timeFocus.hasFocus,
                                        accent: accent,
                                        controller: _timeController,
                                        focusNode: _timeFocus,
                                        hintText: 'Time',
                                        onTap: () {
                                          // The tap that lands focus here selects
                                          // the whole time; a later tap places the
                                          // cursor instead of fighting the user.
                                          if (_selectAllNextTap) {
                                            selectAllTimeText(_timeController);
                                            _selectAllNextTap = false;
                                          }
                                        },
                                        selectAllPending: () =>
                                            _selectAllNextTap,
                                        onSubmitted: (_) => _submit(),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (widget.optionalTime && _timeSelected)
                              Positioned(
                                top: 8,
                                right: 8,
                                child: IconButton(
                                  icon: Icon(PhosphorIconsRegular.x, size: 16),
                                  tooltip: 'No time',
                                  onPressed: () {
                                    setState(() {
                                      _timeSelected = false;
                                      _timeController.text = '';
                                      if (_timeFocus.hasFocus) {
                                        _mainFocus.requestFocus();
                                      }
                                    });
                                    _changed();
                                  },
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
            if (widget.doneBuilder case final doneBuilder?)
              Container(
                height: _doneBarHeight,
                alignment: Alignment.center,
                child: doneBuilder(_submit),
              )
            else
              InkWell(
                onTap: _submit,
                child: Container(
                  height: _doneBarHeight,
                  alignment: Alignment.center,
                  child: Text(
                    'Done',
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: accent,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    // Text at its default size: the time side has no room for more (BUG-807).
    return MediaQuery.withClampedTextScaling(maxScaleFactor: 1, child: picker);
  }
}
