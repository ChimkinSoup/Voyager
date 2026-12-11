// Mobile fix pass BUG-755 to BUG-761 (OnePlus 12R audit M19 and the
// BUG-722 fix pass): Gaia's chat rows on a phone, and a chat's composer
// palette and app bar.

import 'dart:io';

import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/data/database/app_database.dart';
import 'package:voyager/data/remote/in_memory_sync.dart';
import 'package:voyager/data/repositories/drift_repositories.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/domain/models/settings_models.dart';
import 'package:voyager/features/gaia/page/gaia_page.dart';
import 'package:voyager/features/gaia/page/gaia_providers.dart';
import 'package:voyager/features/gaia/page/gaia_remote_chat.dart';
import 'package:voyager/features/gaia/remote/gaia_device_keys.dart';
import 'package:voyager/features/gaia/remote/gaia_remote.dart';
import 'package:voyager/features/gaia/remote/gaia_remote_client.dart';

import 'fakes/fake_weather_api_client.dart';
import 'narrow_window_harness.dart';

final android = TargetPlatformVariant.only(TargetPlatform.android);

void main() {
  testWidgets('BUG-757: a chat row keeps its actions in one menu at 361 dp', (
    tester,
  ) async {
    await loadRealFonts(tester);
    tester.view.physicalSize = const Size(361, 794);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    final now = DateTime.now().toUtc();
    await DriftGaiaRepository(db).upsertChat(
      GaiaChat(
        id: 'chat-1',
        createdAt: now,
        updatedAt: now,
        version: 1,
        title: 'Sleep Commands and Their Effects',
        lastMessageAt: now,
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          syncRepositoryProvider.overrideWithValue(InMemorySyncRepository()),
          weatherApiClientProvider.overrideWithValue(FakeWeatherApiClient()),
        ],
        child: MaterialApp(
          theme: VoyagerTheme.forMode(AppThemeMode.dark),
          home: const Scaffold(body: GaiaPage()),
        ),
      ),
    );
    await settle(tester);
    expect(find.byTooltip('Pin'), findsNothing);
    expect(find.byTooltip('Delete'), findsNothing);
    // Ten letters of it were shown beside four icons.
    expect(
      tester.getSize(find.text('Sleep Commands and Their Effects')).width,
      greaterThan(220),
    );
    await tester.tap(find.byTooltip('Chat actions'));
    await settle(tester);
    for (final action in [
      'Pin',
      'Archive',
      'Delete',
      'Move to a new project…',
    ]) {
      expect(find.text(action), findsOneWidget);
    }
    await tester.tap(find.text('Pin'));
    await settle(tester);
    expect((await DriftGaiaRepository(db).getChat('chat-1'))!.pinned, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  }, variant: android);

  testWidgets('BUG-755: the phone composer offers tiers and commands on /', (
    tester,
  ) async {
    final db = await _pairedChat(tester, (_) => const GaiaRemoteChatPage(
      chatId: 'new-chat',
    ));
    await tester.runAsync(() async {
      final repo = DriftGaiaRepository(db);
      final settings = await repo.getSettings();
      await repo.upsertSettings(
        settings.copyWith(
          commands: [
            const GaiaCommand(
              name: 'review',
              template: 'Review this',
              description: 'Review the change',
            ),
          ],
        ),
      );
    });
    await settle(tester);
    final composer = find.byType(EditableText);
    await tester.enterText(composer, '/');
    await settle(tester);
    for (final item in ['/quick', '/standard', '/deep', '/review']) {
      expect(find.text(item), findsOneWidget);
    }
    // Gaia's own commands act on the desktop's composer.
    expect(find.text('/new'), findsNothing);

    await tester.tap(find.text('/deep'));
    await settle(tester);
    expect(tester.widget<EditableText>(composer).controller.text, isEmpty);
    expect(find.text('Deep'), findsOneWidget);

    await tester.enterText(composer, '/rev');
    await settle(tester);
    await tester.tap(find.text('/review'));
    await settle(tester);
    expect(tester.widget<EditableText>(composer).controller.text, '/review ');
    expect(find.text('/review'), findsNothing);
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-756: a chat opened, or shown again, clears its '
      'notification', (tester) async {
    final notifications = _RecordingNotifications();
    FlutterLocalNotificationsPlatform.instance = notifications;
    await _pairedChat(
      tester,
      (_) => const GaiaRemoteChatPage(chatId: 'chat-9'),
    );
    // The Cloud Function tags a reply's push with its chat, and FCM posts
    // it as id 0.
    expect(notifications.cancelled, [(0, 'chat-9')]);

    final binding = tester.binding;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(notifications.cancelled, [(0, 'chat-9'), (0, 'chat-9')]);
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-756: a chat in a hidden shell branch keeps its '
      'notification when the app is shown again', (tester) async {
    final notifications = _RecordingNotifications();
    FlutterLocalNotificationsPlatform.instance = notifications;
    // The shell turns a hidden branch's tickers off.
    await _pairedChat(
      tester,
      (_) => const TickerMode(
        enabled: false,
        child: GaiaRemoteChatPage(chatId: 'chat-9'),
      ),
    );
    final binding = tester.binding;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    // Only the clear from opening it.
    expect(notifications.cancelled, [(0, 'chat-9')]);
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-758: in the phone shell the chat app bar leaves the status '
      'bar to the strip', (tester) async {
    tester.view.padding = const FakeViewPadding(top: 33);
    // As the Gaia page pushes it: in its branch, under the shell's strip.
    await _pairedChat(
      tester,
      (_) => Navigator(
        onGenerateRoute: (_) => MaterialPageRoute<void>(
          builder: (_) => const GaiaRemoteChatPage(chatId: 'new-chat'),
        ),
      ),
    );
    expect(tester.getSize(find.byType(AppBar)).height, 56);
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-758: pushed over the shell, as a push opens it, the chat '
      'app bar takes the status bar', (tester) async {
    tester.view.padding = const FakeViewPadding(top: 33);
    await _pairedChat(
      tester,
      (_) => const GaiaRemoteChatPage(chatId: 'new-chat'),
    );
    expect(tester.getSize(find.byType(AppBar)).height, 56 + 33);
    await _unmount(tester);
  }, variant: android);
}

/// A phone at 361 dp, paired with the online desktop "Desk", showing what
/// [home] builds as the app's home.
Future<AppDatabase> _pairedChat(
  WidgetTester tester,
  WidgetBuilder home,
) async {
  await loadRealFonts(tester);
  tester.view.physicalSize = const Size(361, 794);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final db = AppDatabase.inMemory();
  addTearDown(db.close);
  final dir = (await tester.runAsync(
    () => Directory.systemTemp.createTemp('gaia_key'),
  ))!;
  addTearDown(() => dir.delete(recursive: true));
  final key = (await tester.runAsync(
    () => GaiaDeviceKey.load(file: File('${dir.path}/key.json')),
  ))!;
  final client = GaiaRemoteClient(
    firestore: FakeFirebaseFirestore(),
    uid: 'user',
    deviceId: 'phone',
    key: key,
  );
  final now = DateTime.now().millisecondsSinceEpoch;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        syncRepositoryProvider.overrideWithValue(InMemorySyncRepository()),
        weatherApiClientProvider.overrideWithValue(FakeWeatherApiClient()),
        gaiaRemoteClientProvider.overrideWith((ref) async => client),
        gaiaBeaconsProvider.overrideWith(
          (ref) => Stream.value([
            GaiaBeacon(deviceId: 'desk', name: 'Desk', heartbeatAt: now),
          ]),
        ),
        gaiaDevicesProvider.overrideWith(
          (ref) => Stream.value([
            GaiaDevice(
              deviceId: 'phone',
              name: 'Phone',
              publicKey: key.publicKey,
              platform: 'android',
              trustedBy: {'desk': now},
            ),
          ]),
        ),
        gaiaLiveProvider.overrideWith((ref, chatId) => Stream.value(null)),
      ],
      child: MaterialApp(
        theme: VoyagerTheme.forMode(AppThemeMode.dark),
        home: Builder(builder: home),
      ),
    ),
  );
  await settle(tester);
  return db;
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 31));
}

class _RecordingNotifications extends AndroidFlutterLocalNotificationsPlugin {
  final cancelled = <(int, String?)>[];

  @override
  Future<void> cancel({required int id, String? tag}) async =>
      cancelled.add((id, tag));
}
