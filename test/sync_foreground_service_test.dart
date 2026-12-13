import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/core/sync/sync_foreground_service.dart';

void main() {
  late List<MethodCall> calls;
  late SyncForegroundService service;

  List<String> methods() => [for (final call in calls) call.method];

  Future<void> setUpService(WidgetTester tester) async {
    calls = [];
    for (final name in [
      'dexterous.com/flutter/local_notifications',
      'voyager/background',
    ]) {
      final channel = MethodChannel(name);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
    }
    service = SyncForegroundService()..attach();
    addTearDown(() {
      WidgetsBinding.instance.removeObserver(service);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
  }

  void leaveApp(WidgetTester tester) {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
  }

  testWidgets('a sync on screen, and leaving with none, start nothing', (
    tester,
  ) async {
    await setUpService(tester);
    service.begin()
      ..report(1, 2)
      ..end();
    leaveApp(tester);
    await tester.pump(const Duration(seconds: 10));
    expect(calls, isEmpty);
  });

  testWidgets('leaving mid-sync counts both syncs until the last one ends', (
    tester,
  ) async {
    await setUpService(tester);
    final pull = service.begin()..report(10, 1000);
    final drain = service.begin()..report(0, 200);
    leaveApp(tester);
    await tester.pump();
    expect(methods(), ['startForegroundService']);

    pull
      ..report(1000, 1000)
      ..end();
    await tester.pump(const Duration(seconds: 6));
    expect(methods(), ['startForegroundService', 'show']);
    expect((calls.last.arguments as Map)['body'], '1,000 of 1,200 items');

    drain.end();
    await tester.pump(const Duration(seconds: 1));
    expect(methods().last, 'stopForegroundService');
  });

  testWidgets('a sync ending right after the start still holds it 5 s', (
    tester,
  ) async {
    await setUpService(tester);
    final job = service.begin();
    leaveApp(tester);
    await tester.pump();
    job.end();
    await tester.pump(const Duration(seconds: 4));
    expect(methods(), ['startForegroundService']);
    await tester.pump(const Duration(seconds: 1));
    expect(methods(), ['startForegroundService', 'stopForegroundService']);
  });

  testWidgets('a stuck sync gives the service up', (tester) async {
    await setUpService(tester);
    service.begin().report(1, 5);
    leaveApp(tester);
    await tester.pump();
    await tester.pump(const Duration(minutes: 4, seconds: 59));
    expect(methods(), ['startForegroundService']);
    await tester.pump(const Duration(seconds: 1));
    expect(methods().last, 'stopForegroundService');
  });

  testWidgets('Back keeps the app alive only while a sync runs', (
    tester,
  ) async {
    await setUpService(tester);
    expect(service.keepAliveOnBack(), isFalse);
    final job = service.begin();
    expect(service.keepAliveOnBack(), isTrue);
    expect(methods(), ['moveToBack']);
    job.end();
    expect(service.keepAliveOnBack(), isFalse);
  });
}
