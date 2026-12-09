import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:path/path.dart' as p;
import 'package:timezone/data/latest_10y.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;
import 'package:voyager/core/platform/app_data_directory.dart';
import 'package:voyager/core/platform/platform_info.dart';

/// One OS alert a reminder source wants, keyed by its source key.
class PlannedReminderAlert {
  const PlannedReminderAlert({
    required this.sourceKey,
    required this.title,
    required this.fireAt,
    this.body,
    this.occurrenceKey,
    this.wallClock = false,
  });

  final String sourceKey;
  final String title;
  final String? body;
  final DateTime fireAt;

  /// The occurrence a scheduled reminder alarm raises
  /// (`ReminderEvaluation.nextKey`).
  final String? occurrenceKey;

  /// Whether [fireAt] is a time of day the source names (a scheduled rule, a
  /// date-only bell, a photo series), which follows the device to a new
  /// timezone. False for an instant (a timed to-do or event, a snooze's end),
  /// which stays put through one (BUG-469).
  final bool wallClock;
}

enum ReminderPermission { granted, denied, unsupported }

/// The platform's notification tray, as far as reminders need it
/// (`SCHEDULED_REMINDERS_HLD.md` §5.2). Best effort everywhere: a failure here
/// never stops the in-app sticky, which is the delivery that always works.
///
/// The two platforms this app ships on want opposite things. Android can hand
/// the OS an alarm that fires with the app killed, so it [schedule]s. Windows
/// keeps the process alive in the tray, and an alert raised from there at the
/// moment a reminder falls due is one an acknowledgement on another device can
/// still stop — so it [showNow]s instead.
abstract class ReminderOsNotifier {
  /// Whether [showNow] raises anything. False where alerts are scheduled
  /// ahead instead.
  bool get raisesDueAlertsInApp;

  /// Source keys of notifications the user clicked while the app was running.
  Stream<String> get taps;

  /// Replaces every pending scheduled alert with [alerts].
  Future<void> schedule(List<PlannedReminderAlert> alerts);

  /// Raises [alert] now. Returns whether anything was shown.
  Future<bool> showNow(PlannedReminderAlert alert);

  /// Takes a shown alert for [sourceKey] back out of the tray, where the
  /// platform allows it.
  Future<void> dismiss(String sourceKey);

  /// The source key of the notification that launched the app, if any.
  Future<String?> launchSourceKey();

  Future<ReminderPermission> permission();

  /// Asks for permission where the platform prompts for it. Android shows its
  /// dialog at most twice per install, so repeat calls do not nag.
  Future<void> requestPermission();

  Future<void> openSystemSettings();

  /// Whether alerts are scheduled to the minute. False on Android 12+ until
  /// the user allows "Alarms & reminders", when the OS may deliver them a few
  /// minutes late (BUG-418). True where nothing is scheduled ahead.
  Future<bool> exactAlarmsAllowed();

  /// Opens the system page that allows exact alarms.
  Future<void> openExactAlarmSettings();

  /// Rings the end of a workout rest at [at], for a rest left running with
  /// the app in the background, where its own sound can't play (BUG-727).
  /// Android only. Apart from [schedule], which leaves it alone.
  Future<void> scheduleRestEnd(DateTime at);

  /// Takes back a [scheduleRestEnd], pending or already shown.
  Future<void> cancelRestEnd();

  /// Alarms a run before this one handed the OS that have fired since — with
  /// the app closed, so no sticky recorded them (BUG-417). Each carries its
  /// [PlannedReminderAlert.occurrenceKey] and the instant it was set for.
  Future<List<PlannedReminderAlert>> firedAlerts();
}

ReminderOsNotifier createReminderOsNotifier() {
  if (kIsWeb || Platform.environment.containsKey('FLUTTER_TEST')) {
    return const NoopReminderOsNotifier();
  }
  if (isAndroid || isWindows) return LocalNotificationsReminderOsNotifier();
  return const NoopReminderOsNotifier();
}

/// Platforms with nothing to call — and tests.
class NoopReminderOsNotifier implements ReminderOsNotifier {
  const NoopReminderOsNotifier();

  @override
  bool get raisesDueAlertsInApp => false;

  @override
  Stream<String> get taps => const Stream.empty();

  @override
  Future<void> schedule(List<PlannedReminderAlert> alerts) async {}

  @override
  Future<bool> showNow(PlannedReminderAlert alert) async => false;

  @override
  Future<void> dismiss(String sourceKey) async {}

  @override
  Future<String?> launchSourceKey() async => null;

  @override
  Future<ReminderPermission> permission() async =>
      ReminderPermission.unsupported;

  @override
  Future<void> requestPermission() async {}

  @override
  Future<void> openSystemSettings() async {}

  @override
  Future<bool> exactAlarmsAllowed() async => true;

  @override
  Future<void> openExactAlarmSettings() async {}

  @override
  Future<List<PlannedReminderAlert>> firedAlerts() async => const [];

  @override
  Future<void> scheduleRestEnd(DateTime at) async {}

  @override
  Future<void> cancelRestEnd() async {}
}

class LocalNotificationsReminderOsNotifier implements ReminderOsNotifier {
  /// Starts initializing straight away: every other call waits on it, so none
  /// can reach the plugin before it is set up.
  ///
  /// [alarmRecord] is the file the alarms handed to the OS are kept in, for
  /// [firedAlerts]; a test passes its own.
  LocalNotificationsReminderOsNotifier({Future<File> Function()? alarmRecord})
    : _alarmRecordFile =
          alarmRecord ??
          (() async => File(
            p.join((await appDataDirectory()).path, 'reminder_alarms.json'),
          )) {
    _ready = _initialize();
  }

  final Future<File> Function() _alarmRecordFile;

  /// The alarms handed to the OS and not yet known to be gone, by id, as
  /// `{payload, occurrenceKey}`. Mirrored to [_alarmRecordFile] so the next run
  /// can tell which fired while the app was closed.
  final _alarmRecord = <int, Map<String, Object?>>{};
  Future<void> _recordWrite = Future.value();
  List<PlannedReminderAlert> _fired = const [];

  final _plugin = FlutterLocalNotificationsPlugin();
  final _taps = StreamController<String>.broadcast();
  late final Future<bool> _ready;

  static const _channelId = 'reminders';
  static const _channelName = 'Reminders';

  @override
  bool get raisesDueAlertsInApp => isWindows;

  @override
  Stream<String> get taps => _taps.stream;

  Future<bool> _initialize() async {
    try {
      final icon = p.join(
        p.dirname(Platform.resolvedExecutable),
        'data',
        'flutter_assets',
        'assets',
        'app_icon.ico',
      );
      await _plugin.initialize(
        settings: InitializationSettings(
          android: const AndroidInitializationSettings('ic_stat_voyager'),
          windows: WindowsInitializationSettings(
            appName: 'Voyager',
            appUserModelId: 'Voyager.App',
            guid: '5f88cee6-688c-4ff4-9fd6-e21045569f9f',
            iconPath: isWindows && File(icon).existsSync() ? icon : null,
          ),
        ),
        onDidReceiveNotificationResponse: (response) {
          final payload = response.payload;
          if (payload != null &&
              payload.isNotEmpty &&
              payload != _restEndPayload) {
            _taps.add(_sourceKeyOf(payload));
          }
        },
      );
      if (isAndroid) await _readAlarmRecord();
      return true;
    } catch (error, stackTrace) {
      _report(error, stackTrace, 'initializing reminder notifications');
      return false;
    }
  }

  Future<bool> get _isReady => _ready;

  /// Loads the last run's alarm record and works out which of its alarms
  /// fired: due by now and no longer pending with the OS. Runs before any
  /// [schedule], which rewrites the record.
  Future<void> _readAlarmRecord() async {
    try {
      final file = await _alarmRecordFile();
      if (!await file.exists()) return;
      final entries = jsonDecode(await file.readAsString()) as List<Object?>;
      final pending = {
        for (final request in await _plugin.pendingNotificationRequests())
          request.payload: request.id,
      };
      final now = DateTime.now();
      final fired = <PlannedReminderAlert>[];
      for (final entry in entries.cast<Map<String, Object?>>()) {
        final payload = entry['payload'] as String;
        final fireAt = _fireAtOf(payload);
        if (fireAt == null) continue;
        if (pending[payload] case final id?) {
          _alarmRecord[id] = entry;
        } else if (!fireAt.isAfter(now)) {
          fired.add(
            PlannedReminderAlert(
              sourceKey: _sourceKeyOf(payload),
              title: '',
              fireAt: fireAt,
              occurrenceKey: entry['occurrenceKey'] as String?,
            ),
          );
        }
      }
      _fired = fired;
    } catch (error, stackTrace) {
      _report(error, stackTrace, 'reading the reminder alarm record');
    }
  }

  void _saveAlarmRecord() {
    final json = jsonEncode(_alarmRecord.values.toList());
    _recordWrite = _recordWrite.then((_) async {
      try {
        await (await _alarmRecordFile()).writeAsString(json);
      } catch (error, stackTrace) {
        _report(error, stackTrace, 'saving the reminder alarm record');
      }
    });
  }

  @override
  Future<List<PlannedReminderAlert>> firedAlerts() async {
    await _isReady;
    return _fired;
  }

  AndroidFlutterLocalNotificationsPlugin? get _android => _plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();

  NotificationDetails get _details => const NotificationDetails(
    android: AndroidNotificationDetails(
      _channelId,
      _channelName,
      channelDescription: 'Scheduled reminders and reminder bells',
      importance: Importance.high,
      priority: Priority.high,
      category: AndroidNotificationCategory.reminder,
    ),
    windows: WindowsNotificationDetails(),
  );

  /// A stable 31-bit id per source, so rescheduling a source replaces its
  /// alert rather than adding another.
  static int _idFor(String sourceKey) {
    var hash = 0;
    for (final unit in sourceKey.codeUnits) {
      hash = (hash * 31 + unit) & 0x7fffffff;
    }
    return hash;
  }

  /// A source's second alarm id, for its next alarm while one under the
  /// first still waits on the OS.
  static int _secondIdFor(String sourceKey) => _idFor(sourceKey) ^ 0x40000000;

  /// A scheduled alarm's payload: the source key, then the instant it is set
  /// for (`rule:abc#1795729500000`), so a later [schedule] can tell an alarm
  /// still to come from one that has fallen due and waits on the OS.
  static String _payloadFor(PlannedReminderAlert alert) =>
      '${alert.sourceKey}#${alert.fireAt.millisecondsSinceEpoch}';

  static String _sourceKeyOf(String payload) {
    final mark = payload.lastIndexOf('#');
    return mark < 0 ? payload : payload.substring(0, mark);
  }

  static DateTime? _fireAtOf(String? payload) {
    final mark = payload?.lastIndexOf('#') ?? -1;
    if (mark < 0) return null;
    final ms = int.tryParse(payload!.substring(mark + 1));
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  /// How long an alarm that has fallen due is left to the OS. OxygenOS puts
  /// a window of up to 8 minutes on every alarm, exact ones included.
  static const _deliveryGrace = Duration(minutes: 15);

  Future<void> _scheduling = Future.value();
  Timer? _retry;

  @override
  Future<void> schedule(List<PlannedReminderAlert> alerts) =>
      // One at a time: each reads what is pending before it changes it.
      _scheduling = _scheduling.then((_) => _schedule(alerts));

  Future<void> _schedule(List<PlannedReminderAlert> alerts) async {
    _retry?.cancel();
    if (!isAndroid || !await _isReady) return;
    try {
      final android = _android;
      final now = DateTime.now();
      // An alarm whose time has come may still be waiting on the OS, which
      // can deliver it minutes late. Cancelled, or replaced by its source's
      // next alarm under the same id, it never posts — and a reminder falling
      // due is itself what changes the plan, so cancelling every alarm here
      // dropped each one that fell due with the app alive (BUG-416). Those are
      // left alone, and their sources' next alarms go under a second id.
      final waiting = <int>{};
      final others = <int>{};
      for (final request in await _plugin.pendingNotificationRequests()) {
        if (request.payload == _restEndPayload) continue;
        final fireAt = _fireAtOf(request.payload);
        if (fireAt != null &&
            !fireAt.isAfter(now) &&
            now.difference(fireAt) < _deliveryGrace) {
          waiting.add(request.id);
        } else {
          others.add(request.id);
        }
      }
      // Null while both of the source's ids wait on the OS.
      int? idFor(PlannedReminderAlert alert) {
        for (final id in [
          _idFor(alert.sourceKey),
          _secondIdFor(alert.sourceKey),
        ]) {
          if (!waiting.contains(id)) return id;
        }
        return null;
      }

      final planned = {
        for (final alert in alerts)
          if (alert.fireAt.isAfter(now)) ?idFor(alert),
      };
      for (final id in others.difference(planned)) {
        await _plugin.cancel(id: id);
      }
      // What stays pending: the alarms waiting on the OS, and those set below.
      _alarmRecord.removeWhere((id, _) => !waiting.contains(id));
      final exact = await android?.canScheduleExactNotifications() ?? false;
      final zone = await _localZone();
      var deferred = false;
      for (final alert in alerts) {
        if (!alert.fireAt.isAfter(now)) continue;
        final id = idFor(alert);
        if (id == null) {
          deferred = true;
          continue;
        }
        final wall = alert.fireAt.toLocal();
        await _plugin.zonedSchedule(
          id: id,
          // A wall-clock alert as a time in this device's zone, which the
          // plugin keeps beside each alarm: a timezone change while the app is
          // closed moves it to the same time in the new zone (see
          // VoyagerTimeZoneChangedReceiver), as the app does when it runs. An
          // instant goes in UTC, which the receiver leaves alone, as it does
          // any alert where the zone isn't known (BUG-469).
          scheduledDate: zone == null || !alert.wallClock
              ? tz.TZDateTime.from(alert.fireAt.toUtc(), _instantZone)
              : tz.TZDateTime(
                  zone,
                  wall.year,
                  wall.month,
                  wall.day,
                  wall.hour,
                  wall.minute,
                  wall.second,
                ),
          notificationDetails: _details,
          androidScheduleMode: exact
              ? AndroidScheduleMode.exactAllowWhileIdle
              : AndroidScheduleMode.inexactAllowWhileIdle,
          title: alert.title,
          body: alert.body,
          payload: _payloadFor(alert),
        );
        _alarmRecord[id] = {
          'payload': _payloadFor(alert),
          'occurrenceKey': alert.occurrenceKey,
        };
      }
      _saveAlarmRecord();
      if (deferred) {
        _retry = Timer(
          const Duration(minutes: 1),
          () => unawaited(schedule(alerts)),
        );
      }
    } catch (error, stackTrace) {
      _report(error, stackTrace, 'scheduling reminder notifications');
    }
  }

  /// UTC under a name no device gives as its own zone, so the receiver tells
  /// an instant from a wall-clock alert even on a device set to UTC. Made
  /// here, as latest_10y has no such alias; only its name reaches Android.
  static final _instantZone = tz.Location('Etc/Universal', [], [], [
    tz.TimeZone.UTC,
  ]);

  static const _timezoneChannel = MethodChannel('voyager/timezone');
  var _timeZonesLoaded = false;

  /// This device's zone (MainActivity's `voyager/timezone`), or null when
  /// the name is one the timezone database doesn't hold.
  Future<tz.Location?> _localZone() async {
    try {
      if (!_timeZonesLoaded) {
        tz_data.initializeTimeZones();
        _timeZonesLoaded = true;
      }
      final name = await _timezoneChannel.invokeMethod<String>('localZone');
      return name == null ? null : tz.getLocation(name);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> showNow(PlannedReminderAlert alert) async {
    if (!raisesDueAlertsInApp || !await _isReady) return false;
    try {
      await _plugin.show(
        id: _idFor(alert.sourceKey),
        title: alert.title,
        body: alert.body,
        notificationDetails: _details,
        payload: alert.sourceKey,
      );
      return true;
    } catch (error, stackTrace) {
      _report(error, stackTrace, 'showing a reminder notification');
      return false;
    }
  }

  @override
  Future<void> dismiss(String sourceKey) async {
    // An unpackaged Windows app cannot reach toasts it already showed.
    if (!isAndroid || !await _isReady) return;
    try {
      var recorded = false;
      for (final id in [_idFor(sourceKey), _secondIdFor(sourceKey)]) {
        await _plugin.cancel(id: id);
        // Cancelled, not fired.
        recorded = _alarmRecord.remove(id) != null || recorded;
      }
      if (recorded) _saveAlarmRecord();
    } catch (error, stackTrace) {
      _report(error, stackTrace, 'dismissing a reminder notification');
    }
  }

  @override
  Future<String?> launchSourceKey() async {
    if (!await _isReady) return null;
    try {
      final details = await _plugin.getNotificationAppLaunchDetails();
      if (details?.didNotificationLaunchApp != true) return null;
      final payload = details?.notificationResponse?.payload;
      return payload == null || payload == _restEndPayload
          ? null
          : _sourceKeyOf(payload);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<ReminderPermission> permission() async {
    if (!isAndroid) {
      return isWindows
          ? ReminderPermission.granted
          : ReminderPermission.unsupported;
    }
    if (!await _isReady) return ReminderPermission.unsupported;
    final enabled = await _android?.areNotificationsEnabled();
    return enabled == false
        ? ReminderPermission.denied
        : ReminderPermission.granted;
  }

  @override
  Future<void> requestPermission() async {
    if (!isAndroid || !await _isReady) return;
    try {
      await _android?.requestNotificationsPermission();
    } catch (error, stackTrace) {
      _report(error, stackTrace, 'requesting notification permission');
    }
  }

  @override
  Future<void> openSystemSettings() async {
    if (!await _isReady) return;
    try {
      await _plugin.openAppNotificationSettings();
    } catch (error, stackTrace) {
      _report(error, stackTrace, 'opening notification settings');
    }
  }

  @override
  Future<bool> exactAlarmsAllowed() async {
    if (!isAndroid || !await _isReady) return true;
    try {
      return await _android?.canScheduleExactNotifications() ?? true;
    } catch (_) {
      return true;
    }
  }

  @override
  Future<void> openExactAlarmSettings() async {
    if (!isAndroid || !await _isReady) return;
    try {
      await _android?.requestExactAlarmsPermission();
    } catch (error, stackTrace) {
      _report(error, stackTrace, 'opening exact alarm settings');
    }
  }

  /// Not a source key: [schedule] skips it, and no reminder is focused by it.
  static const _restEndPayload = 'workout-rest-end';
  static final _restEndId = _idFor(_restEndPayload);

  @override
  Future<void> scheduleRestEnd(DateTime at) async {
    if (!isAndroid || !await _isReady) return;
    try {
      final exact = await _android?.canScheduleExactNotifications() ?? false;
      await _plugin.zonedSchedule(
        id: _restEndId,
        scheduledDate: tz.TZDateTime.from(at.toUtc(), _instantZone),
        // An alarm clock, not an exact alarm: OxygenOS put a 16 s window on
        // the exact one, rung 16.7 s after a 30 s rest had ended.
        androidScheduleMode: exact
            ? AndroidScheduleMode.alarmClock
            : AndroidScheduleMode.inexactAllowWhileIdle,
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            'workout_rest',
            'Rest timer',
            channelDescription: 'The end of a rest between sets',
            importance: Importance.high,
            priority: Priority.high,
            category: AndroidNotificationCategory.alarm,
          ),
        ),
        title: 'Rest over',
        body: 'Time for your next set',
        payload: _restEndPayload,
      );
    } catch (error, stackTrace) {
      _report(error, stackTrace, 'scheduling the rest timer notification');
    }
  }

  @override
  Future<void> cancelRestEnd() async {
    if (!isAndroid || !await _isReady) return;
    try {
      await _plugin.cancel(id: _restEndId);
    } catch (error, stackTrace) {
      _report(error, stackTrace, 'cancelling the rest timer notification');
    }
  }

  void _report(Object error, StackTrace stackTrace, String context) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stackTrace,
        library: 'ReminderOsNotifier',
        context: ErrorDescription('while $context'),
      ),
    );
  }
}
