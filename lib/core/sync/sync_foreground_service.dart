import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:intl/intl.dart';

/// One running sync, as [SyncForegroundService] counts it.
class SyncForegroundJob {
  SyncForegroundJob._(this._service);

  final SyncForegroundService _service;
  var _done = 0;
  var _total = 0;
  var _ended = false;

  void report(int done, int total) {
    if (done == _done && total == _total) return;
    _done = done;
    _total = total;
    _service._sinceProgress = 0;
  }

  void end() {
    _ended = true;
    _service._dropFinished();
  }
}

/// Keeps a sync going on Android after the user leaves the app, behind a
/// notification that counts its items.
///
/// Android cuts a backgrounded app's network within seconds and freezes its
/// process about a minute later, which stopped a 300-edit upload halfway. A
/// foreground service exempts the process from both. It starts only when the
/// app is left with a sync running: on screen nothing needs it, and Android
/// allows the start for a few seconds after the app was visible.
class SyncForegroundService with WidgetsBindingObserver {
  @visibleForTesting
  SyncForegroundService();

  static final instance = SyncForegroundService();

  static const _notificationId = 0x53594e43;
  static const _tick = Duration(seconds: 1);

  /// Android ends the app if a service is stopped before it has put up its
  /// notification, so a sync that ends right after the start waits this out.
  static const _minTicks = 5;

  /// A sync that counts nothing for this long is stuck, most likely offline,
  /// and gives the service up. Reading every operation log, the longest step
  /// that counts nothing, has taken 2 minutes.
  static const _stallTicks = 5 * 60;

  static const _appChannel = MethodChannel('voyager/background');
  static final _count = NumberFormat.decimalPattern();

  final _android = AndroidFlutterLocalNotificationsPlugin();

  /// The running syncs, and those that ended while another still runs, so the
  /// notification's count never drops.
  final _jobs = <SyncForegroundJob>[];
  Timer? _timer;
  var _attached = false;
  var _starting = false;
  var _ticks = 0;
  var _sinceProgress = 0;
  String? _shown;

  bool get _syncing => _jobs.any((job) => !job._ended);

  /// Starts watching the app's lifecycle. Android only; until then [begin]
  /// only counts.
  void attach() {
    if (_attached) return;
    _attached = true;
    WidgetsBinding.instance.addObserver(this);
  }

  SyncForegroundJob begin() {
    final job = SyncForegroundJob._(this);
    _jobs.add(job);
    _sinceProgress = 0;
    if (_attached) _startIfHidden(WidgetsBinding.instance.lifecycleState);
    return job;
  }

  /// For Back at the app's root, which closes the app and any sync with it:
  /// while one runs, sends the app to the background instead. Returns whether
  /// it did.
  bool keepAliveOnBack() {
    if (!_attached || (!_syncing && _timer == null)) return false;
    unawaited(_appChannel.invokeMethod<void>('moveToBack'));
    return true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      _startIfHidden(state);

  void _startIfHidden(AppLifecycleState? state) {
    if (state != AppLifecycleState.hidden &&
        state != AppLifecycleState.paused) {
      return;
    }
    if (_syncing && _timer == null && !_starting) unawaited(_start());
  }

  Future<void> _start() async {
    _starting = true;
    _ticks = 0;
    _sinceProgress = 0;
    final body = _shown = _body;
    try {
      await _android.startForegroundService(
        id: _notificationId,
        title: _title,
        body: body,
        notificationDetails: _details,
        // Not restarted by the OS: without the app there is no sync.
        startType: AndroidServiceStartType.startNotSticky,
        foregroundServiceTypes: {
          AndroidServiceForegroundType.foregroundServiceTypeDataSync,
        },
      );
      _timer = Timer.periodic(_tick, (_) => _onTick());
    } catch (error) {
      // Refused: the app was left too long ago. The sync goes on for as long
      // as Android lets it, and resumes when the app is opened.
      debugPrint('[sync] no foreground service: $error');
    } finally {
      _starting = false;
      _dropFinished();
    }
  }

  void _onTick() {
    _ticks++;
    _sinceProgress++;
    if ((!_syncing && _ticks >= _minTicks) || _sinceProgress >= _stallTicks) {
      _timer?.cancel();
      _timer = null;
      _dropFinished();
      unawaited(_android.stopForegroundService());
      return;
    }
    final body = _body;
    if (!_syncing || body == _shown) return;
    _shown = body;
    unawaited(
      _android.show(
        id: _notificationId,
        title: _title,
        body: body,
        notificationDetails: _details,
      ),
    );
  }

  void _dropFinished() {
    if (!_syncing && _timer == null && !_starting) _jobs.clear();
  }

  int get _done => _jobs.fold(0, (sum, job) => sum + job._done);
  int get _total => _jobs.fold(0, (sum, job) => sum + job._total);

  static const _title = 'Syncing with the cloud';

  String? get _body => _total == 0
      ? null
      : '${_count.format(_done)} of ${_count.format(_total)} items';

  AndroidNotificationDetails get _details => AndroidNotificationDetails(
    'sync',
    'Sync progress',
    channelDescription: 'Shown while a sync finishes in the background',
    icon: 'ic_stat_voyager',
    importance: Importance.low,
    priority: Priority.low,
    category: AndroidNotificationCategory.progress,
    ongoing: true,
    autoCancel: false,
    onlyAlertOnce: true,
    showWhen: false,
    showProgress: true,
    maxProgress: _total,
    progress: _done,
    indeterminate: _total == 0,
  );
}
