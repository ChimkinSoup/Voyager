// Mobile fix pass BUG-762 to BUG-768 (OnePlus 12R, M18 fix pass and the M19
// rerun): the Gaia page's memories, queue and chat list on a phone, and
// Gaia's own commands typed in a chat there. BUG-762/763 are in
// photo_series_page_test.dart.

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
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

final _at = DateTime.utc(2026, 12, 9, 12);

GaiaMemory _memory(
  String id,
  String text, {
  List<String> topicIds = const [],
}) => GaiaMemory(
  id: id,
  text: text,
  status: GaiaMemoryStatus.active,
  topicIds: topicIds,
  createdAt: _at,
  updatedAt: _at,
  version: 1,
);

GaiaMemoryTopic _topic(String id, String name) => GaiaMemoryTopic(
  id: id,
  name: name,
  createdAt: _at,
  updatedAt: _at,
  version: 1,
);

void main() {
  testWidgets('BUG-764: a memory revealed at launch is scrolled to once the '
      'topics load too', (tester) async {
    await loadRealFonts(tester);
    tester.view.physicalSize = const Size(361, 794);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    final repository = DriftGaiaRepository(db);
    await tester.runAsync(
      () => repository.upsertMemoryTopics(const [], [
        for (var i = 0; i < 80; i++)
          _memory('m$i', 'Memory number $i', topicIds: ['t']),
      ]),
    );
    // The topics arrive after the memories, as on a launch: each row then
    // gains its topic chip.
    final topics = StreamController<List<GaiaMemoryTopic>>();
    addTearDown(topics.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          gaiaRepositoryProvider.overrideWithValue(repository),
          gaiaRevealMemoryProvider.overrideWith((ref) => 'm0'),
          gaiaMemoryTopicsProvider.overrideWith((ref) => topics.stream),
        ],
        child: MaterialApp(
          theme: VoyagerTheme.light(),
          home: const Scaffold(body: GaiaPage()),
        ),
      ),
    );
    await settle(tester);
    topics.add([_topic('t', 'Pets')]);
    await settle(tester);
    expect(find.text('Pets'), findsWidgets);
    final shown = tester.getRect(find.text('Memory number 0'));
    expect(shown.top, greaterThanOrEqualTo(0));
    expect(shown.bottom, lessThanOrEqualTo(794));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets("BUG-765: on a phone a memory row's actions are one menu, and "
      'its text takes the row', (tester) async {
    final db = await _gaiaPage(
      tester,
      seed: (repository) async {
        await repository.upsertMemory(
          _memory('m1', 'Biscuit is scared of thunderstorms and hides'),
        );
      },
    );
    await tester.tap(find.textContaining(RegExp(r'^Memories')));
    await settle(tester);
    expect(find.byTooltip('Archive'), findsNothing);
    expect(
      tester
          .getSize(find.text('Biscuit is scared of thunderstorms and hides'))
          .width,
      greaterThan(200),
    );
    await tester.tap(find.byTooltip('Memory actions'));
    await settle(tester);
    for (final action in ['Pin to every chat', 'Archive', 'Delete']) {
      expect(find.text(action), findsOneWidget);
    }
    await tester.tap(find.text('Archive'));
    await settle(tester);
    expect(
      (await tester.runAsync(
        () => DriftGaiaRepository(db).getMemory('m1'),
      ))!.status,
      GaiaMemoryStatus.archived,
    );
    await _unmount(tester);
  }, variant: android);

  testWidgets("BUG-766: Gaia's own commands typed on the phone aren't sent "
      'as prompts', (tester) async {
    await _pairedChat(tester);
    final composer = find.byType(EditableText);
    String draft() => tester.widget<EditableText>(composer).controller.text;
    for (final text in [
      '/btw what is two plus two',
      '/remember I like kiwis',
    ]) {
      await tester.enterText(composer, text);
      await settle(tester);
      await tester.tap(find.byTooltip('Send'));
      await settle(tester);
      expect(draft(), text);
      expect(find.textContaining('works in Gaia on your desktop'), findsOne);
      ScaffoldMessenger.of(tester.element(composer)).removeCurrentSnackBar();
      await settle(tester);
    }
    // A user's word that only starts like one goes.
    await tester.enterText(composer, '/btwx hello');
    await settle(tester);
    await tester.tap(find.byTooltip('Send'));
    await settle(tester);
    expect(draft(), isEmpty);
    await _unmount(tester);
  }, variant: android);

  testWidgets("BUG-767 (not reproduced): a queued prompt's handle reorders "
      "on a phone, with Android's 8 dp touch slop", (tester) async {
    // Android's 8 dp, which the page's scroll takes.
    tester.view.gestureSettings = const ui.GestureSettings(
      physicalTouchSlop: 8,
    );
    addTearDown(tester.view.resetGestureSettings);
    late DriftGaiaRepository repository;
    await _gaiaPage(
      tester,
      height: 500,
      seed: (repo) async {
        repository = repo;
        await repo.upsertChat(
          GaiaChat(
            id: 'chat-1',
            createdAt: _at,
            updatedAt: _at,
            version: 1,
            title: 'Queue chat',
            lastMessageAt: _at,
          ),
        );
        for (final (i, word) in ['one', 'two', 'three'].indexed) {
          await repo.upsertQueueItem(
            GaiaQueueItem(
              id: 'q$i',
              chatId: 'chat-1',
              text: 'QA queue $word',
              order: i.toDouble(),
              createdAt: _at,
              updatedAt: _at,
              version: 1,
            ),
          );
        }
      },
    );
    await tester.ensureVisible(find.text('Queue'));
    await settle(tester);
    await tester.tap(find.text('Queue'));
    await settle(tester);
    final handle = find.descendant(
      of: find.ancestor(
        of: find.text('QA queue three'),
        matching: find.byType(ListTile),
      ),
      matching: find.byIcon(PhosphorIconsRegular.dotsSixVertical),
    );
    final top = tester.getCenter(find.text('QA queue one')).dy;
    final gesture = await tester.startGesture(tester.getCenter(handle));
    final distance = tester.getCenter(handle).dy - top + 20;
    for (var moved = 0.0; moved < distance; moved += 2) {
      await gesture.moveBy(const Offset(0, -2));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await settle(tester);
    final queue = (await tester.runAsync(repository.listQueue))!
      ..sort((a, b) => a.order.compareTo(b.order));
    expect(
      [for (final item in queue) item.text],
      ['QA queue three', 'QA queue one', 'QA queue two'],
    );
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-768: at font 2.0 New project and New chat stay whole', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _gaiaPage(tester);
    expect(tester.takeException(), isNull);
    expect(tester.getRect(find.text('New chat')).right, lessThanOrEqualTo(361));
    await _unmount(tester);
  }, variant: android);
}

/// The Gaia page on a 361 dp phone, after [seed] writes to its repository.
Future<AppDatabase> _gaiaPage(
  WidgetTester tester, {
  double height = 794,
  Future<void> Function(DriftGaiaRepository repository)? seed,
}) async {
  await loadRealFonts(tester);
  tester.view.physicalSize = Size(361, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final db = AppDatabase.inMemory();
  addTearDown(db.close);
  if (seed != null) await tester.runAsync(() => seed(DriftGaiaRepository(db)));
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
  return db;
}

/// A new chat on a 361 dp phone, paired with the online desktop "Desk".
Future<void> _pairedChat(WidgetTester tester) async {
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
        home: const GaiaRemoteChatPage(chatId: 'new-chat'),
      ),
    ),
  );
  await settle(tester);
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 31));
}
