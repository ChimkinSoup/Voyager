// An entry or dream open in one place while another saves it: the older copy
// is never written back over the newer row, and what is typed while a save
// runs stays.

import 'dart:async';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/sync/firestore_collections.dart';
import 'package:voyager/core/sync/pending_flush_registry.dart';
import 'package:voyager/core/widgets/tag_highlighted_text_field.dart';
import 'package:voyager/data/database/app_database.dart';
import 'package:voyager/data/remote/in_memory_sync.dart';
import 'package:voyager/data/repositories/drift_repositories.dart';
import 'package:voyager/domain/models/dream_models.dart';
import 'package:voyager/domain/models/journal_models.dart';
import 'package:voyager/features/dream_journal/dream_journal_page.dart';
import 'package:voyager/features/search/search_page.dart';

import 'fakes/fake_weather_api_client.dart';
import 'support/journal_page_harness.dart' as journal;
import 'support/search_page_harness.dart';

/// A server whose operation-log wipe, the first step of a publish, waits.
class _HeldWipe extends InMemorySyncRepository {
  final gate = Completer<void>();

  @override
  Future<int> deleteOperationsForDocument(String documentId) async {
    await gate.future;
    return super.deleteOperationsForDocument(documentId);
  }
}

/// Entry writes wait on [hold] while it's set.
class _HeldJournals extends DriftJournalRepository {
  _HeldJournals(super.db);

  Completer<void>? hold;

  @override
  Future<void> upsertEntry(
    JournalEntry entry, {
    bool recordLocalActivity = true,
  }) async {
    await hold?.future;
    await super.upsertEntry(entry, recordLocalActivity: recordLocalActivity);
  }
}

JournalEntry _entry(String journalId, DateTime now) => JournalEntry(
  id: 'e',
  journalId: journalId,
  title: 'Entry title',
  body: 'before',
  entryDate: now,
  timestamp: now,
  createdAt: now,
  updatedAt: now,
  version: 3,
);

Finder _body() => find.descendant(
  of: find.byType(TagHighlightedTextField),
  matching: find.byType(EditableText),
);

String _bodyText(WidgetTester tester) =>
    tester.widget<EditableText>(_body().first).controller.text;

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  testWidgets("closing Search's dialog keeps an edit made on the Journal page "
      'while its publish waited', (tester) async {
    final remote = _HeldWipe();
    final db = await pumpSearchPage(
      tester,
      remote: remote,
      entries: (now) => [_entry(searchHarnessJournalId, now)],
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(SearchPage)),
    );
    await tester.tap(find.text('Entry title'));
    await settle(tester);
    final body = find
        .descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(EditableText),
        )
        .at(1);
    await tester.enterText(body, 'first');
    // A flush publishes, and the server doesn't answer.
    unawaited(PendingFlushRegistry.instance.flushAll());
    await settle(tester);
    await tester.enterText(body, 'first second');
    await tester.tap(find.text('Save'));
    await settle(tester, frames: 20);

    // Typed on the Journal page while the second publish waits its turn.
    unawaited(
      container
          .read(journalWriteCoordinatorProvider)
          .saveEntry(
            entryId: 'e',
            bumpVersion: true,
            applyDelta: (base) =>
                base.copyWith(body: 'on the Journal page', bumpVersion: false),
          ),
    );
    await settle(tester);
    remote.gate.complete();
    await settle(tester, frames: 30);

    final stored = await DriftJournalRepository(db).getEntry('e');
    final uploaded = await remote.getDocument(
      FirestoreCollections.journalEntries,
      'e',
    );
    expect(stored!.body, 'on the Journal page');
    expect(uploaded!['body'], 'on the Journal page');
    await disposeSearchPage(tester);
  });

  testWidgets('a body typed while a title save runs is kept', (tester) async {
    late _HeldJournals repo;
    final db = await journal.pumpJournalPage(
      tester,
      seedEntries: (now) => [_entry(journal.journalHarnessId, now)],
      extraOverrides: (db) => [
        journalRepositoryProvider.overrideWithValue(repo = _HeldJournals(db)),
      ],
    );
    await tester.tap(find.text('Entry title').first);
    await settle(tester);
    // Saved elsewhere, which the page isn't told of.
    final plain = DriftJournalRepository(db);
    await plain.upsertEntry(
      (await plain.getEntry('e'))!.copyWith(body: 'saved elsewhere'),
    );

    final hold = repo.hold = Completer<void>();
    await tester.enterText(
      find.widgetWithText(TextField, 'Entry title').first,
      'New title',
    );
    unawaited(PendingFlushRegistry.instance.flushAll());
    await settle(tester);
    await tester.enterText(_body(), 'before, and typed');
    await tester.pump();
    repo.hold = null;
    hold.complete();
    await settle(tester, frames: 30);

    expect(_bodyText(tester), 'before, and typed');
    final stored = (await plain.getEntry('e'))!;
    expect(stored.title, 'New title');
    expect(stored.body, 'before, and typed');
    await journal.disposeJournalPage(tester);
  });

  testWidgets("a dream's note save doesn't bring its old body back", (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    final repo = DriftDreamRepository(db);
    final now = DateTime.now().toUtc();
    await repo.upsertEntry(
      DreamEntry(
        id: 'd',
        title: 'Dream title',
        body: 'before',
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
    await settle(tester, frames: 12);
    await tester.tap(
      find.byIcon(Icons.sticky_note_2_outlined),
      kind: PointerDeviceKind.mouse,
    );
    await settle(tester);
    // Search's autosave: a newer row the page isn't told of.
    await repo.upsertEntry(
      (await repo.getEntry('d'))!
          .copyWith(title: 'Titled in Search', body: 'typed in Search'),
    );
    await tester.enterText(
      find.widgetWithText(
        TextField,
        'Jot a quick note to jog your memory later...',
      ),
      'a note',
    );
    await settle(tester, frames: 20);
    expect(find.text('Titled in Search'), findsWidgets);

    unawaited(PendingFlushRegistry.instance.flushAll());
    await settle(tester, frames: 20);
    final stored = (await repo.getEntry('d'))!;
    expect(stored.notes, 'a note');
    expect(stored.body, 'typed in Search');
    expect(stored.title, 'Titled in Search');
    await tester.pumpWidget(const SizedBox.shrink());
    await settle(tester, frames: 20);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
