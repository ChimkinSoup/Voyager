import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:voyager/core/platform/platform_info.dart';
import 'package:voyager/core/widgets/voyager_toast.dart';

/// Shows the startup pull's progress, once it has run long enough to be
/// worth watching.
///
/// A normal launch pulls in a second or two and never raises it. A restore
/// onto an empty device resolves every document's operation log and takes
/// minutes (BUG-002), and without this the app just looks half-empty while it
/// fills in. The weekly full pull can run long enough to raise it too, and is
/// worded as a sync, not a restore: nothing on the device was missing.
///
/// On a phone the toast covers the status strip and the top of the page, so
/// there it says its piece and then shrinks to a thin bar along the top edge
/// until the pull ends (BUG-787).
class PullProgressToast {
  PullProgressToast(
    this._overlay, {
    required this.restoring,
    Duration delay = const Duration(seconds: 3),
  }) {
    _timer = Timer(delay, _onDelay);
  }

  /// Resolved when the toast is due rather than up front: at launch the
  /// router's navigator may not be built yet.
  final OverlayState? Function() _overlay;

  /// True only when this device has never synced and the pull is filling it
  /// from scratch; a device catching up says it is syncing instead.
  final bool restoring;

  late final Timer _timer;
  VoyagerToast? _toast;

  /// How long a phone shows the toast before the bar takes over.
  static const _phoneToastTime = Duration(seconds: 4);
  Timer? _shrinkTimer;
  OverlayEntry? _bar;

  /// Whether the delay has passed, so the toast shows as soon as there is
  /// something to count.
  var _due = false;
  var _done = 0;
  var _total = 0;

  static final _count = NumberFormat.decimalPattern();

  /// Matches [RemoteSyncService.pullAll]'s `onProgress`.
  void report(int done, int total) {
    _done = done;
    _total = total;
    if (_toast == null && _due) {
      _show();
    } else {
      _toast?.update(message: _progressMessage);
      _bar?.markNeedsBuild();
    }
  }

  /// Turns the spinner into a tick, if the toast is showing at all.
  void complete() {
    _timer.cancel();
    _due = false;
    final message =
        '${restoring ? 'Restored' : 'Synced'} ${_count.format(_done)} items';
    const dwell = Duration(seconds: 4);
    if (_removeBar()) {
      final overlay = _overlay();
      if (overlay == null || !overlay.mounted) return;
      showVoyagerToastIn(
        overlay,
        message: message,
        icon: PhosphorIconsRegular.check,
        dwell: dwell,
        origin: 'Sync',
      );
      return;
    }
    _toast?.update(
      message: message,
      icon: PhosphorIconsRegular.check,
      dwell: dwell,
    );
  }

  /// A failed pull reports itself elsewhere; a count that stopped partway
  /// would only claim it is still going.
  void cancel() {
    _timer.cancel();
    _due = false;
    _removeBar();
    _toast?.dismiss();
  }

  void _shrinkToBar() {
    final overlay = _overlay();
    if (overlay == null || !overlay.mounted) return;
    _toast?.dismiss();
    overlay.insert(
      _bar = OverlayEntry(
        builder: (context) => Positioned(
          top: MediaQuery.paddingOf(context).top,
          left: 0,
          right: 0,
          child: IgnorePointer(
            child: LinearProgressIndicator(
              value: _total == 0 ? null : _done / _total,
              minHeight: 3,
              // The default track is close to the accent in some themes.
              backgroundColor: Theme.of(
                context,
              ).colorScheme.primary.withValues(alpha: 0.2),
              semanticsLabel: _progressMessage,
            ),
          ),
        ),
      ),
    );
  }

  /// Whether the bar had taken over from the toast.
  bool _removeBar() {
    _shrinkTimer?.cancel();
    final bar = _bar;
    if (bar == null) return false;
    _bar = null;
    bar.remove();
    bar.dispose();
    return true;
  }

  void _onDelay() {
    _due = true;
    _show();
  }

  /// A catch-up with nothing to apply stays silent however long it runs:
  /// listing every collection alone can pass the delay (68 empty listings
  /// took 3 s on Windows). A restore always has something coming.
  void _show() {
    if (!restoring && _done >= _total) return;
    final overlay = _overlay();
    if (overlay == null || !overlay.mounted) return;
    _toast = showVoyagerToastIn(
      overlay,
      message: _progressMessage,
      // Background work: the page the user happens to be on had no part in it.
      origin: 'Sync',
    );
    if (isAndroid) _shrinkTimer = Timer(_phoneToastTime, _shrinkToBar);
  }

  String get _progressMessage {
    final action = restoring
        ? 'Restoring from the cloud'
        : 'Syncing with the cloud';
    return _total == 0
        ? '$action…'
        : '$action · ${_count.format(_done)} of '
              '${_count.format(_total)} items';
  }
}
