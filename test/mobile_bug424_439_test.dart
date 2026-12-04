// Mobile fix pass BUG-424 … BUG-439 (OnePlus 12R audits M5/M6): the colour
// grid at phone width, the media fan's stale load, and the dream editor's
// sticky note and list on a phone.

import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/media/media_service.dart';
import 'package:voyager/core/media/widgets/media_fan_stack.dart';
import 'package:voyager/core/media/widgets/media_image.dart';
import 'package:voyager/core/sync/firestore_collections.dart';
import 'package:voyager/core/widgets/color_picker_field.dart';
import 'package:voyager/data/database/app_database.dart';
import 'package:voyager/data/remote/in_memory_sync.dart';
import 'package:voyager/data/repositories/drift_repositories.dart';
import 'package:voyager/data/services/media_file_store.dart';
import 'package:voyager/domain/models/dream_models.dart';
import 'package:voyager/domain/models/media_models.dart';
import 'package:voyager/domain/models/settings_models.dart';
import 'package:voyager/features/dream_journal/dream_journal_page.dart';
import 'package:voyager/features/shell/shell_back_interceptor.dart';

import 'fakes/fake_weather_api_client.dart';
import 'media_fan_stack_test.dart' show pngOf;

/// Holds the old document's reference lookup until [gate] completes, so its
/// load can land after the new document's.
class _GatedMediaService extends MediaService {
  _GatedMediaService({
    required super.repository,
    required super.fileStore,
    required super.readSettings,
  });

  final gate = Completer<void>();

  /// Off while the test attaches its image, which looks references up too.
  var holdOld = false;

  @override
  Future<List<MediaReference>> referencesFor(
    String collection,
    String documentId, {
    MediaFacet? facet,
  }) async {
    if (holdOld && documentId == 'old') await gate.future;
    return super.referencesFor(collection, documentId, facet: facet);
  }
}

const _bodyHint = 'Describe your dream... use #tags to mark themes';
const _noteHint = 'Jot a quick note to jog your memory later...';

Future<void> _pump(WidgetTester tester, {int frames = 8}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

String? _focusedFieldHint() => FocusManager.instance.primaryFocus?.context
    ?.findAncestorWidgetOfExactType<TextField>()
    ?.decoration
    ?.hintText;

Future<void> _pumpDreams(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final db = AppDatabase.inMemory();
  addTearDown(db.close);
  final now = DateTime.now().toUtc();
  await DriftDreamRepository(db).upsertEntry(
    DreamEntry(
      id: 'dream-0',
      title: 'A dream',
      body: 'I flew over the sea.',
      entryDate: now,
      createdAt: now,
      updatedAt: now,
    ),
  );
  final container = ProviderContainer(
    overrides: [
      databaseProvider.overrideWithValue(db),
      syncRepositoryProvider.overrideWithValue(InMemorySyncRepository()),
      weatherApiClientProvider.overrideWithValue(FakeWeatherApiClient()),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: DreamJournalPage())),
    ),
  );
  await _pump(tester, frames: 12);
}

Future<void> _disposePage(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await _pump(tester, frames: 20);
}

/// Phone portrait: opens the seeded dream's editor over the list.
Future<void> _openDreamOnPhone(WidgetTester tester) async {
  await _pumpDreams(tester, const Size(361, 794));
  await tester.tap(find.text('A dream'));
  await _pump(tester);
  expect(find.widgetWithText(TextField, _bodyHint), findsOneWidget);
}

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  final android = TargetPlatformVariant.only(TargetPlatform.android);

  group('BUG-425 colour grid at phone width', () {
    final palette = [for (var i = 0; i < 18; i++) 0xFF102030 + i * 0x0A0A00];

    Future<void> openPicker(WidgetTester tester, int current) async {
      tester.view.physicalSize = const Size(361, 794);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => pickColorFromPalette(
                  context,
                  palette: palette,
                  current: current,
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

    testWidgets('the swatches fill the width in three columns', (tester) async {
      await openPicker(tester, palette.first);
      final rows = <double, int>{};
      for (final element in find.byType(Ink).evaluate()) {
        final box = element.renderObject! as RenderBox;
        if (!box.hasSize || !box.attached) continue;
        final top = box.localToGlobal(Offset.zero).dy.roundToDouble();
        rows[top] = (rows[top] ?? 0) + 1;
      }
      expect(rows.values.first, 3, reason: 'was two big swatches and a gap');
    });

    testWidgets('a selection below the fold is scrolled into view', (
      tester,
    ) async {
      await openPicker(tester, palette.last);
      final check = find.byIcon(PhosphorIconsFill.checkFat);
      expect(check, findsOneWidget);
      final viewport = tester.getRect(
        find.ancestor(of: check, matching: find.byType(Scrollable)).first,
      );
      final swatch = tester.getRect(check);
      expect(
        viewport.top <= swatch.top && swatch.bottom <= viewport.bottom,
        isTrue,
        reason: 'swatch $swatch outside the grid viewport $viewport',
      );
    });
  });

  group('BUG-434', () {
    late Directory tempDir;
    late AppDatabase db;
    late MediaFileStore fileStore;
    late _GatedMediaService service;

    // Real file IO, so outside the widget test's fake async zone.
    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('voyager_fan434');
      db = AppDatabase.inMemory();
      fileStore = MediaFileStore(root: Directory('${tempDir.path}/media'));
      service = _GatedMediaService(
        repository: DriftMediaRepository(db),
        fileStore: fileStore,
        readSettings: () async => const AppSettings(),
      );
    });

    /// The database answers on real time, which a widget test's clock
    /// doesn't advance.
    Future<void> settleLoads(WidgetTester tester) async {
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 60));
      }
    }

    tearDown(() async {
      await db.close();
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    testWidgets('a stale load never shows the old document\'s images', (
      tester,
    ) async {
      await tester.runAsync(
        () => service.attachBytes(
          bytes: pngOf(1),
          collection: FirestoreCollections.dreamEntries,
          documentId: 'old',
        ),
      );

      service.holdOld = true;
      final documentId = ValueNotifier('old');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            mediaServiceProvider.overrideWith((ref) => service),
            mediaFileStoreProvider.overrideWithValue(fileStore),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: ValueListenableBuilder<String>(
                valueListenable: documentId,
                builder: (context, id, _) => MediaFanStack(
                  collection: FirestoreCollections.dreamEntries,
                  documentId: id,
                ),
              ),
            ),
          ),
        ),
      );
      // New dream: the editor moves to the new id while the old load waits.
      documentId.value = 'new';
      await settleLoads(tester);
      expect(find.byType(MediaImage), findsNothing);
      service.gate.complete();
      await settleLoads(tester);

      expect(find.byType(MediaImage), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await _pump(tester);
    });
  });

  group('dream editor on a phone', () {
    testWidgets('BUG-435 opening the note from the body moves the caret '
        'into the note', (tester) async {
      await _openDreamOnPhone(tester);
      await tester.tap(find.widgetWithText(TextField, _bodyHint));
      await _pump(tester);
      expect(_focusedFieldHint(), _bodyHint);

      await tester.tap(find.byIcon(Icons.sticky_note_2_outlined));
      await _pump(tester, frames: 12);
      expect(find.text('Dream notes'), findsOneWidget);
      expect(_focusedFieldHint(), _noteHint);
      await _disposePage(tester);
    }, variant: android);

    testWidgets('BUG-437 Back closes the open note before the editor', (
      tester,
    ) async {
      await _openDreamOnPhone(tester);
      await tester.tap(find.byIcon(Icons.sticky_note_2_outlined));
      await _pump(tester, frames: 12);
      expect(find.text('Dream notes'), findsOneWidget);

      expect(ShellBackInterceptors.instance.handle(), isTrue);
      await _pump(tester, frames: 12);
      expect(find.text('Dream notes'), findsNothing);
      expect(find.widgetWithText(TextField, _bodyHint), findsOneWidget);

      expect(ShellBackInterceptors.instance.handle(), isTrue);
      await _pump(tester, frames: 12);
      expect(find.widgetWithText(TextField, _bodyHint), findsNothing);
      await _disposePage(tester);
    }, variant: android);

    testWidgets('BUG-436 with little height the open note stays inside the '
        'editor', (tester) async {
      await _pumpDreams(tester, const Size(794, 150));
      await tester.tap(find.byIcon(Icons.sticky_note_2_outlined));
      await _pump(tester, frames: 12);
      final card = tester.getRect(
        find
            .ancestor(
              of: find.text('Dream notes'),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(card.top, greaterThanOrEqualTo(0));
      expect(card.bottom, lessThanOrEqualTo(150));
      await _disposePage(tester);
    }, variant: android);

    testWidgets('BUG-438 a landscape list with the keyboard up doesn\'t '
        'overflow', (tester) async {
      await _pumpDreams(tester, const Size(794, 120));
      expect(tester.takeException(), isNull);
      expect(find.text('A dream'), findsWidgets);
      await _disposePage(tester);
    }, variant: android);
  });
}
