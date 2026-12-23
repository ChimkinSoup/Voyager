import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/sync/firestore_document_mapper.dart';
import 'package:voyager/data/database/app_database.dart';
import 'package:voyager/data/repositories/drift_repositories.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/features/gaia/host/gaia_chat_store.dart';
import 'package:voyager/features/gaia/page/gaia_providers.dart';
import 'package:voyager/features/gaia/page/gaia_queue_tab.dart';
import 'package:voyager/features/gaia/remote/gaia_device_keys.dart';
import 'package:voyager/features/gaia/remote/gaia_remote.dart';

/// Drain mode sends only prompts this desktop or a device paired with it
/// signed (GA-001).
void main() {
  final at = DateTime.utc(2026, 12, 22);
  GaiaQueueItem item(String id, {String text = 'Hi'}) => GaiaQueueItem(
    id: id,
    chatId: 'c1',
    text: text,
    order: 0,
    createdAt: at,
    updatedAt: at,
    version: 1,
  );

  late AppDatabase db;
  late DriftGaiaRepository repository;
  setUp(() {
    db = AppDatabase.inMemory();
    repository = DriftGaiaRepository(db);
  });
  tearDown(() => db.close());

  group('the desktop', () {
    late GaiaDeviceKey desktop;
    late GaiaDeviceKey phone;
    late GaiaTrustStore trust;
    late GaiaChatStore store;

    setUp(() async {
      final dir = await Directory.systemTemp.createTemp('gaia_queue');
      addTearDown(() => dir.delete(recursive: true));
      desktop = await GaiaDeviceKey.generate();
      phone = await GaiaDeviceKey.generate();
      trust = await GaiaTrustStore.load(
        file: File(p.join(dir.path, 'trusted.json')),
      );
      store = GaiaChatStore(
        repository,
        deviceId: 'laptop',
        deviceKey: () async => desktop,
        trust: trust,
      );
      await repository.upsertChat(
        GaiaChat(
          id: 'c1',
          title: 'Chat',
          createdAt: at,
          updatedAt: at,
          lastMessageAt: at,
          drain: true,
        ),
      );
    });

    test('trusts its own, and signs an edit again', () async {
      final own = await store.enqueue('c1', 'mine');
      expect(await store.trustsQueued(own), isTrue);
      await store.changeQueued(own.id, order: 7);
      expect(
        await store.trustsQueued((await store.allQueued()).single),
        isTrue,
      );
      await store.changeQueued(own.id, text: 'mine, edited');
      final edited = (await store.allQueued()).single;
      expect(edited.text, 'mine, edited');
      expect(await store.trustsQueued(edited), isTrue);
    });

    test(
      "trusts a phone's only while it's paired, and only as signed",
      () async {
        final signed = await phone.signQueued(item('q1'), 'phone');
        expect(await store.trustsQueued(signed), isFalse, reason: 'not paired');
        await trust.trust('phone', phone.publicKey);
        expect(await store.trustsQueued(signed), isTrue);
        // As it comes back through Firestore.
        final synced = mergeGaiaQueueItemFromRemote(
          gaiaQueueItemToFirestore(signed),
          'q1',
        );
        expect(await store.trustsQueued(synced), isTrue);

        expect(
          await store.trustsQueued(signed.copyWith(text: 'something else')),
          isFalse,
        );
        expect(
          await store.trustsQueued(
            item('q2').signed('phone', signed.signature!),
          ),
          isFalse,
          reason: 'a copy under another id',
        );
        expect(
          await store.trustsQueued(
            await phone.signQueued(item('q3'), 'laptop'),
          ),
          isFalse,
          reason: "the phone's key under this desktop's name",
        );
        await trust.revoke(phone.publicKey);
        expect(await store.trustsQueued(signed), isFalse, reason: 'revoked');
      },
    );

    test("an older signed text put back isn't sent, after a restart either, "
        'however its signature is written', () async {
      final dir = await Directory.systemTemp.createTemp('gaia_replaced');
      addTearDown(() => dir.delete(recursive: true));
      final file = File(p.join(dir.path, 'replaced.log'));
      var log = await GaiaReplacedLog.load(file: file);
      final watched = DriftGaiaRepository(
        db,
        onQueueReplaced: (was) => log.add(was),
      );
      final store = GaiaChatStore(
        watched,
        deviceId: 'laptop',
        deviceKey: () async => desktop,
        replaced: () async => log,
        trust: trust,
      );
      final first = await store.enqueue('c1', 'first');
      await store.changeQueued(first.id, order: 3);
      expect(await store.trustsQueued(first), isTrue, reason: 'only moved');
      await store.changeQueued(first.id, text: 'second');
      final second = (await watched.getQueueItem(first.id))!;
      expect(await store.trustsQueued(second), isTrue);

      log = await GaiaReplacedLog.load(file: file);
      final back = mergeGaiaQueueItemFromRemote(
        {
          ...gaiaQueueItemToFirestore(first),
          'signature': first.signature!.replaceAll('+', '-'),
          'updatedAt': gaiaQueueItemToFirestore(second.copyWith())['updatedAt'],
          'version': second.version + 1,
        },
        first.id,
        local: second,
      );
      await watched.upsertQueueItem(back, recordLocalActivity: false);
      expect((await watched.getQueueItem(first.id))!.text, 'first');
      expect(await store.queuePop('c1', draining: true), isNull);
      expect((await store.queuePop('c1'))!.text, 'first', reason: 'by hand');
    });

    test("a deleted prompt written back to the account isn't sent", () async {
      final own = await store.enqueue('c1', 'thought better of it');
      await store.changeQueued(own.id, delete: true);
      final deleted = (await repository.getQueueItem(own.id))!;
      final merged = mergeGaiaQueueItemFromRemote(
        {...gaiaQueueItemToFirestore(own), 'version': deleted.version + 5},
        own.id,
        local: deleted,
      );
      expect(merged.deletedAt, isNotNull);
      await repository.upsertQueueItem(merged, recordLocalActivity: false);
      expect(await store.queuePop('c1', draining: true), isNull);
    });

    test('drain leaves an unsigned prompt; sent by hand, it goes', () async {
      await repository.upsertQueueItem(item('q1'));
      expect(await store.queuePop('c1', draining: true), isNull);
      expect((await store.queuePop('c1'))!.id, 'q1');
    });
  });

  GaiaDevice device(String id, {bool paired = true, int? revokedAt}) =>
      GaiaDevice(
        deviceId: id,
        name: id,
        publicKey: 'key',
        platform: 'android',
        trustedBy: {if (paired) 'laptop': 1},
        revokedAt: revokedAt,
      );

  test('the page knows where drain stops from the synced devices', () {
    bool stops(String? signer, List<GaiaDevice>? devices) => gaiaDrainStopsAt(
      signer == null ? item('q1') : item('q1').signed(signer, 'signature'),
      devices,
      phoneId: 'phone',
    );
    expect(stops(null, null), isTrue, reason: 'unsigned');
    expect(stops('phone', null), isFalse, reason: 'still loading');
    expect(stops('phone', [device('phone')]), isFalse);
    expect(stops('phone', [device('phone', paired: false)]), isTrue);
    expect(stops('phone', [device('phone', revokedAt: 1)]), isTrue);
    expect(stops('phone', []), isTrue, reason: 'this phone never paired');
    expect(stops('laptop', []), isFalse, reason: 'a desktop, not listed');
  });

  testWidgets("the page's Queue tab says where drain stops", (tester) async {
    final signed = item('q2', text: 'Signed').signed('phone', 'signature');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          gaiaChatsProvider.overrideWith(
            (ref) => Stream.value([
              GaiaChat(
                id: 'c1',
                title: 'Chat',
                createdAt: at,
                updatedAt: at,
                lastMessageAt: at,
              ),
            ]),
          ),
          gaiaQueueProvider.overrideWith(
            (ref) => Stream.value([
              signed,
              item('q1', text: 'Unsigned'),
              item('q3', text: 'Unsigned too'),
            ]),
          ),
          gaiaDevicesProvider.overrideWith(
            (ref) => Stream.value([device('phone')]),
          ),
          gaiaRemoteClientProvider.overrideWith((ref) async => null),
        ],
        child: const MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: GaiaQueueTab())),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final note = find.textContaining('Drain stops here');
    expect(note, findsOneWidget);
    expect(find.textContaining('tap Send next'), findsOneWidget);
    expect(
      find.ancestor(of: note, matching: find.byType(ListTile)),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.ancestor(of: note, matching: find.byType(ListTile)),
        matching: find.text('Unsigned'),
      ),
      findsOneWidget,
    );
  });

  testWidgets("an edit in the page's Queue tab is signed by its device", (
    tester,
  ) async {
    final key = (await tester.runAsync(GaiaDeviceKey.generate))!;
    await tester.runAsync(() async {
      final settings = DriftSettingsRepository(db);
      await settings.saveSettings(
        (await settings.getSettings()).copyWith(deviceId: 'phone'),
      );
      await repository.upsertQueueItem(
        GaiaQueueItem(
          id: 'q1',
          text: 'Hi',
          order: 0,
          createdAt: at,
          updatedAt: at,
        ),
      );
    });
    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          gaiaDeviceKeyProvider.overrideWith((ref) async => key),
          gaiaDevicesProvider.overrideWith((ref) => Stream.value(const [])),
          gaiaRemoteClientProvider.overrideWith((ref) async => null),
        ],
        child: const MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: GaiaQueueTab())),
        ),
      ),
    );
    await settle();
    await tester.tap(find.byTooltip('Edit'));
    await settle();
    await tester.enterText(find.byType(EditableText).last, 'Hi there');
    await tester.tap(find.text('Save'));
    await settle();
    final edited = (await tester.runAsync(repository.listQueue))!.single;
    expect(edited.text, 'Hi there');
    expect(edited.signer, 'phone');
    expect(await gaiaVerifyQueued(edited, key.publicKey), isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
