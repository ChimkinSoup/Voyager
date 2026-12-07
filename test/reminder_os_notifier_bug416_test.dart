import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/core/reminders/reminder_os_notifier.dart';

/// BUG-416: on Android, rescheduling cancelled every pending alarm first, so
/// a reminder falling due with the app alive (which is itself what changes
/// the plan) was cancelled before the OS, which delivers alarms inside a
/// window of minutes on some phones, had posted it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');
  const zoneChannel = MethodChannel('voyager/timezone');

  late List<MethodCall> calls;
  late List<Map<String, Object?>> pending;

  setUp(() {
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    calls = [];
    pending = [];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'initialize' => true,
        'pendingNotificationRequests' => pending,
        'canScheduleExactNotifications' => true,
        _ => null,
      };
    });
    messenger.setMockMethodCallHandler(
      zoneChannel,
      (call) async => 'America/Toronto',
    );
  });

  tearDown(() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(zoneChannel, null);
  });

  int idOf(String sourceKey) {
    var hash = 0;
    for (final unit in sourceKey.codeUnits) {
      hash = (hash * 31 + unit) & 0x7fffffff;
    }
    return hash;
  }

  int secondIdOf(String sourceKey) => idOf(sourceKey) ^ 0x40000000;

  Map<String, Object?> alarm(
    String sourceKey,
    DateTime fireAt, {
    bool second = false,
  }) => {
    'id': second ? secondIdOf(sourceKey) : idOf(sourceKey),
    'title': sourceKey,
    'body': null,
    'payload': '$sourceKey#${fireAt.millisecondsSinceEpoch}',
  };

  List<int> scheduledIds() => [
    for (final call in calls)
      if (call.method == 'zonedSchedule')
        (call.arguments as Map)['id'] as int,
  ];

  List<Object?> cancelled() => [
    for (final call in calls)
      if (call.method == 'cancel') (call.arguments as Map)['id'],
  ];

  test('an alarm that has just fallen due is neither cancelled nor replaced '
      'by its next one, which goes under its second id', () async {
    final now = DateTime.now();
    pending = [
      // Due a minute ago, still waiting on the OS.
      alarm('rule:daily', now.subtract(const Duration(minutes: 1))),
      // A once-rule due 30 s ago: dropped from the plan, still waiting.
      alarm('rule:once', now.subtract(const Duration(seconds: 30))),
      // Still to come, but removed from the plan (switched off).
      alarm('rule:off', now.add(const Duration(hours: 1))),
    ];
    final os = LocalNotificationsReminderOsNotifier();
    await os.schedule([
      PlannedReminderAlert(
        sourceKey: 'rule:daily',
        title: 'Daily',
        fireAt: now.add(const Duration(days: 1)),
      ),
      PlannedReminderAlert(
        sourceKey: 'rule:later',
        title: 'Later',
        fireAt: now.add(const Duration(hours: 2)),
      ),
    ]);

    expect(calls.map((c) => c.method), isNot(contains('cancelAllPendingNotifications')));
    expect(cancelled(), [idOf('rule:off')]);
    // Set now, not left to a retry that dies with the app.
    expect(scheduledIds(), [secondIdOf('rule:daily'), idOf('rule:later')]);
    final payloads = [
      for (final call in calls)
        if (call.method == 'zonedSchedule') (call.arguments as Map)['payload'],
    ];
    expect(payloads[0], startsWith('rule:daily#'));
    expect(payloads[1], startsWith('rule:later#'));
  });

  test('on a device set to UTC, an instant is scheduled under a zone name '
      'its wall-clock alerts never have', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(zoneChannel, (call) async => 'Etc/UTC');
    final now = DateTime.now();
    final os = LocalNotificationsReminderOsNotifier();
    await os.schedule([
      PlannedReminderAlert(
        sourceKey: 'rule:wall',
        title: 'Wall',
        // Days ahead: its local time is read in the mocked UTC zone.
        fireAt: now.add(const Duration(days: 2)),
        wallClock: true,
      ),
      PlannedReminderAlert(
        sourceKey: 'todo:instant',
        title: 'Instant',
        fireAt: now.add(const Duration(days: 3)),
      ),
    ]);
    final zones = [
      for (final call in calls)
        if (call.method == 'zonedSchedule')
          (call.arguments as Map)['timeZoneName'],
    ];
    // VoyagerTimeZoneChangedReceiver moves the first and skips the second.
    expect(zones, ['Etc/UTC', 'Etc/Universal']);
  });

  test('once the waiting alarm is gone, the next one moves back to the first '
      'id', () async {
    final now = DateTime.now();
    pending = [
      alarm('rule:daily', now.add(const Duration(days: 1)), second: true),
    ];
    final os = LocalNotificationsReminderOsNotifier();
    await os.schedule([
      PlannedReminderAlert(
        sourceKey: 'rule:daily',
        title: 'Daily',
        fireAt: now.add(const Duration(days: 1)),
      ),
    ]);

    expect(cancelled(), [secondIdOf('rule:daily')]);
    expect(scheduledIds(), [idOf('rule:daily')]);
  });

  test('dismissing a source cancels both its ids', () async {
    final os = LocalNotificationsReminderOsNotifier();
    await os.dismiss('rule:daily');
    expect(cancelled(), [idOf('rule:daily'), secondIdOf('rule:daily')]);
  });

  test('an alarm long past its time, or set by an older build, is replaced',
      () async {
    final now = DateTime.now();
    pending = [
      alarm('rule:daily', now.subtract(const Duration(hours: 1))),
      {'id': idOf('rule:old'), 'title': 'Old', 'body': null, 'payload': 'rule:old'},
    ];
    final os = LocalNotificationsReminderOsNotifier();
    await os.schedule([
      PlannedReminderAlert(
        sourceKey: 'rule:daily',
        title: 'Daily',
        fireAt: now.add(const Duration(days: 1)),
      ),
    ]);

    expect(cancelled(), [idOf('rule:old')]);
    expect(scheduledIds(), [idOf('rule:daily')]);
  });

  test('BUG-417: the next run learns which alarms fired with the app closed',
      () async {
    final dir = await Directory.systemTemp.createTemp('voyager_alarms');
    addTearDown(() => dir.delete(recursive: true));
    final record = File('${dir.path}/reminder_alarms.json');
    Future<File> recordFile() async => record;
    final now = DateTime.now();
    PlannedReminderAlert planned(String key, Duration from) =>
        PlannedReminderAlert(
          sourceKey: key,
          title: key,
          fireAt: now.add(from),
          occurrenceKey: '$key@occ',
        );

    final first = LocalNotificationsReminderOsNotifier(
      alarmRecord: recordFile,
    );
    await first.schedule([
      planned('rule:fired', const Duration(seconds: 2)),
      planned('rule:moved', const Duration(seconds: 2)),
      planned('rule:later', const Duration(hours: 1)),
      planned('rule:acked', const Duration(seconds: 2)),
    ]);
    await first.dismiss('rule:acked');
    // Timezone data takes a moment to load, hence the margin above.
    await Future<void>.delayed(const Duration(milliseconds: 2100));

    // The OS still holds the one a timezone change moved, and the later one.
    pending = [
      for (final call in calls)
        if (call.method == 'zonedSchedule' &&
            ['rule:moved', 'rule:later'].contains(
              ((call.arguments as Map)['payload'] as String).split('#').first,
            ))
          {
            'id': (call.arguments as Map)['id'],
            'title': '',
            'body': null,
            'payload': (call.arguments as Map)['payload'],
          },
    ];
    final next = LocalNotificationsReminderOsNotifier(alarmRecord: recordFile);
    final fired = await next.firedAlerts();
    expect(fired.map((a) => a.sourceKey), ['rule:fired']);
    expect(fired.single.occurrenceKey, 'rule:fired@occ');
  });

  test('a tap on an alarm reports its source key without the instant',
      () async {
    final os = LocalNotificationsReminderOsNotifier();
    calls.clear();
    pending = [];
    await os.schedule(const []);
    final taps = <String>[];
    os.taps.listen(taps.add);
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(
            const MethodCall('didReceiveNotificationResponse', {
              'notificationId': 1,
              'notificationResponseType': 0,
              'payload': 'rule:daily#1795729500000',
            }),
          ),
          (_) {},
        );
    await pumpEventQueue();
    expect(taps, ['rule:daily']);
  });
}
