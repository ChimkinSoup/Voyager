// Mobile fix pass BUG-769 to BUG-773 (OnePlus 12R, the M19 rerun and M20):
// the Gaia chat composer at a large font, the Trash dialog and stacked dialog
// buttons on a phone, holding an Undo toast by touch, and the blank entry a
// journal delete leaves behind its Undo.

import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/soft_delete/soft_delete_toast.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/utils/ids.dart';
import 'package:voyager/core/widgets/glass_button.dart';
import 'package:voyager/core/widgets/voyager_dialog.dart';
import 'package:voyager/data/database/app_database.dart';
import 'package:voyager/data/remote/in_memory_sync.dart';
import 'package:voyager/data/repositories/drift_repositories.dart';
import 'package:voyager/domain/models/dream_models.dart';
import 'package:voyager/domain/models/journal_models.dart';
import 'package:voyager/domain/models/settings_models.dart';
import 'package:voyager/features/gaia/page/gaia_providers.dart';
import 'package:voyager/features/gaia/page/gaia_remote_chat.dart';
import 'package:voyager/features/gaia/remote/gaia_device_keys.dart';
import 'package:voyager/features/gaia/remote/gaia_remote.dart';
import 'package:voyager/features/gaia/remote/gaia_remote_client.dart';
import 'package:voyager/features/trash/trash_dialog.dart';

import 'fakes/fake_weather_api_client.dart';
import 'narrow_window_harness.dart';
import 'support/journal_page_harness.dart';

final android = TargetPlatformVariant.only(TargetPlatform.android);

void _phone(WidgetTester tester, {double textScale = 1}) {
  tester.view.physicalSize = const Size(361, 794);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

Future<void> _pairedChat(WidgetTester tester) async {
  await loadRealFonts(tester);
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

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  testWidgets('BUG-769: at font size 2 the chat composer keeps most of the '
      'width, with the tier above it', (tester) async {
    _phone(tester, textScale: 2);
    await _pairedChat(tester);
    final field = tester.getRect(find.byType(EditableText));
    expect(field.width, greaterThan(220));
    expect(
      tester.getRect(find.byTooltip('Tier')).bottom,
      lessThanOrEqualTo(field.top),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 31));
  }, variant: android);

  testWidgets('BUG-770: on a phone Trash takes the screen, its chips are one '
      'row, and at font size 2 nothing runs under Close', (tester) async {
    _phone(tester, textScale: 2);
    // The status and gesture bars, as on the phone.
    tester.view.padding = const FakeViewPadding(top: 40, bottom: 24);
    addTearDown(tester.view.resetPadding);
    await loadRealFonts(tester);
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    final created = DateTime.utc(2026, 9, 1);
    await tester.runAsync(() async {
      final journals = DriftJournalRepository(db);
      await journals.upsertJournal(
        Journal(id: 'j', name: 'Work', createdAt: created, updatedAt: created),
      );
      for (var i = 0; i < 6; i++) {
        await journals.upsertEntry(
          JournalEntry(
            id: 'e$i',
            journalId: 'j',
            title: 'Entry $i',
            body: '',
            entryDate: created,
            createdAt: created,
            updatedAt: created,
          ),
        );
        await journals.softDeleteEntry('e$i');
      }
      await DriftDreamRepository(db).upsertEntry(
        DreamEntry(
          id: 'd',
          title: 'Flying',
          body: 'Over the sea',
          entryDate: created,
          createdAt: created,
          updatedAt: created,
          deletedAt: utcNow(),
        ),
      );
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          syncRepositoryProvider.overrideWithValue(InMemorySyncRepository()),
        ],
        child: MaterialApp(
          theme: VoyagerTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showTrashDialog(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
    // One row of chips.
    expect(
      tester.getRect(find.text('All')).center.dy,
      moreOrLessEquals(tester.getRect(find.text('Journal')).center.dy),
    );
    // The dialog runs nearly the full height, and the rows end above Close.
    final dialog = tester.getRect(
      find
          .descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(dialog.height, greaterThan(640));
    expect(dialog.width, greaterThan(330));
    final close = tester.getRect(find.widgetWithText(GlassButton, 'Close'));
    final list = tester.getRect(find.byType(ListView));
    expect(list.bottom, lessThanOrEqualTo(close.top));
    expect(find.byType(ListTile).hitTestable(), findsAtLeastNWidgets(2));
    // No blank band between the chips and the first row.
    expect(
      tester.getRect(find.byType(ListTile).first).top -
          tester.getRect(find.text('All')).bottom,
      lessThan(24),
    );
  }, variant: android);

  Future<void> openFourButtonDialog(WidgetTester tester) async {
    _phone(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showVoyagerDialog<void>(
                context: context,
                builder: (_) => AlertDialog(
                  title: const Text('Delete event?'),
                  actions: [
                    for (final label in [
                      'Cancel',
                      'This event only',
                      'This and all future events',
                      'All events',
                    ])
                      GlassButton(onPressed: () {}, label: label, dense: true),
                  ],
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('BUG-771: stacked dialog buttons on a phone are 48 dp targets '
      'with room between them', (tester) async {
    await openFourButtonDialog(tester);
    final buttons = find.byType(GlassButton);
    final rects = [
      for (final e in buttons.evaluate())
        tester.getRect(find.byWidget(e.widget)),
    ];
    expect(rects, hasLength(4));
    for (final rect in rects) {
      expect(rect.height, greaterThanOrEqualTo(48));
    }
    // Stacked, so one under another; each tap lands on its own button.
    rects.sort((a, b) => a.top.compareTo(b.top));
    for (var i = 1; i < rects.length; i++) {
      expect(rects[i].top, greaterThanOrEqualTo(rects[i - 1].bottom));
    }
    // The glass itself stays its size, so there is a visible gap.
    final glass = tester.getRect(
      find.descendant(
        of: find.widgetWithText(GlassButton, 'All events'),
        matching: find.byType(AnimatedContainer),
      ),
    );
    expect(glass.height, lessThan(40));
  }, variant: android);

  testWidgets('BUG-771: on desktop the dialog buttons keep their size', (
    tester,
  ) async {
    await openFourButtonDialog(tester);
    expect(
      tester.getSize(find.widgetWithText(GlassButton, 'All events')).height,
      lessThan(40),
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('BUG-772: a finger held on the Undo toast keeps it up', (
    tester,
  ) async {
    late OverlayState overlay;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            overlay = Overlay.of(context, rootOverlay: true);
            return const Scaffold(body: SizedBox.shrink());
          },
        ),
      ),
    );
    showSoftDeleteUndoToast(
      overlay: overlay,
      message: 'Deleted task',
      restore: () async {},
    );
    await tester.pumpAndSettle();
    final hold = await tester.startGesture(
      tester.getCenter(find.text('Deleted task')),
    );
    await tester.pump(const Duration(seconds: 12));
    await tester.pumpAndSettle();
    expect(find.text('Deleted task'), findsOneWidget);
    await hold.up();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Deleted task'), findsNothing);
  }, variant: android);

  testWidgets('BUG-772: lifting one of two fingers keeps the toast held', (
    tester,
  ) async {
    late OverlayState overlay;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            overlay = Overlay.of(context, rootOverlay: true);
            return const Scaffold(body: SizedBox.shrink());
          },
        ),
      ),
    );
    showSoftDeleteUndoToast(
      overlay: overlay,
      message: 'Deleted task',
      restore: () async {},
    );
    await tester.pumpAndSettle();
    final center = tester.getCenter(find.text('Deleted task'));
    final first = await tester.startGesture(center, pointer: 1);
    final second = await tester.startGesture(center, pointer: 2);
    await first.up();
    await tester.pump(const Duration(seconds: 12));
    await tester.pumpAndSettle();
    expect(find.text('Deleted task'), findsOneWidget);
    await second.up();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Deleted task'), findsNothing);
  }, variant: android);

  testWidgets("BUG-773: Undo of a journal's last entry takes away the blank "
      'entry the delete opened', (tester) async {
    final db = await pumpJournalPage(tester);
    final repo = DriftJournalRepository(db);
    Future<List<JournalEntry>> live() async => (await tester.runAsync(
      () => repo.listEntries(journalId: journalHarnessId),
    ))!;

    await tester.tap(find.byTooltip('Delete entry'));
    await settle(tester);
    await tester.tap(find.widgetWithText(GlassButton, 'Delete'));
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await settle(tester);
    }
    final afterDelete = await live();
    expect(afterDelete.map((e) => e.title), ['']);

    await tester.tap(find.text('Undo'));
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await settle(tester);
    }
    expect((await live()).map((e) => e.title), ['Seeded entry']);
    expect(find.text('Untitled'), findsNothing);

    await disposeJournalPage(tester);
  });

  testWidgets('BUG-773: a blank entry typed into before Undo stays', (
    tester,
  ) async {
    final db = await pumpJournalPage(tester);
    final repo = DriftJournalRepository(db);
    Future<List<JournalEntry>> live() async => (await tester.runAsync(
      () => repo.listEntries(journalId: journalHarnessId),
    ))!;

    await tester.tap(find.byTooltip('Delete entry'));
    await settle(tester);
    await tester.tap(find.widgetWithText(GlassButton, 'Delete'));
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await settle(tester);
    }
    final blankId = (await live()).single.id;
    await tester.runAsync(() async {
      final blank = (await repo.getEntry(blankId))!;
      await repo.upsertEntry(blank.copyWith(title: 'Kept'));
    });

    await tester.tap(find.text('Undo'));
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await settle(tester);
    }
    expect(
      (await live()).map((e) => e.title),
      unorderedEquals(['Seeded entry', 'Kept']),
    );

    await disposeJournalPage(tester);
  });
}
