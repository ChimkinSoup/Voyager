// Regressions from the Mobile M23 fix pass (qa/BUGS.md, BUG-794 to BUG-797).

import 'dart:async';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/core/sync/firestore_collections.dart';
import 'package:voyager/core/sync/pending_flush_registry.dart';
import 'package:voyager/core/widgets/tag_highlighted_text_field.dart';
import 'package:voyager/data/database/app_database.dart';
import 'package:voyager/data/remote/in_memory_sync.dart';
import 'package:voyager/data/repositories/drift_repositories.dart';
import 'package:voyager/domain/models/journal_models.dart';

import 'support/journal_page_harness.dart' as journal;
import 'support/search_page_harness.dart';

/// A server whose operation-log wipe, the first step of a publish, waits.
class _HeldWipe extends InMemorySyncRepository {
  final gate = Completer<void>();
  var wipes = 0;

  @override
  Future<int> deleteOperationsForDocument(String documentId) async {
    wipes++;
    await gate.future;
    return super.deleteOperationsForDocument(documentId);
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

Future<JournalEntry> _stored(AppDatabase db) async =>
    (await DriftJournalRepository(db).getEntry('e'))!;

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  group('BUG-795: the Journal page behind another page', () {
    Future<AppDatabase> pumpWithSearchEdit(WidgetTester tester) async {
      final db = await journal.pumpJournalPage(
        tester,
        seedEntries: (now) => [_entry(journal.journalHarnessId, now)],
      );
      await tester.tap(find.text('Entry title').first);
      await settle(tester);
      expect(_bodyText(tester), 'before');
      // Search's autosave: a newer row the page is deliberately not told of.
      await DriftJournalRepository(
        db,
      ).upsertEntry((await _stored(db)).copyWith(body: 'typed in Search'));
      return db;
    }

    testWidgets('leaves a body saved elsewhere alone when the app is left', (
      tester,
    ) async {
      final db = await pumpWithSearchEdit(tester);
      await tester.runAsync(PendingFlushRegistry.instance.flushAll);
      await settle(tester);
      expect((await _stored(db)).body, 'typed in Search');
      await journal.disposeJournalPage(tester);
      expect((await _stored(db)).body, 'typed in Search');
    });

    testWidgets('takes that body in when its own title edit saves', (
      tester,
    ) async {
      final db = await pumpWithSearchEdit(tester);
      await tester.enterText(
        find.widgetWithText(TextField, 'Entry title').first,
        'New title',
      );
      await settle(tester, frames: 30);
      expect((await _stored(db)).title, 'New title');
      expect((await _stored(db)).body, 'typed in Search');
      expect(_bodyText(tester), 'typed in Search');
      await journal.disposeJournalPage(tester);
      expect((await _stored(db)).body, 'typed in Search');
    });

    testWidgets('still saves a body typed there and then changed back', (
      tester,
    ) async {
      final db = await journal.pumpJournalPage(
        tester,
        seedEntries: (now) => [_entry(journal.journalHarnessId, now)],
      );
      await tester.tap(find.text('Entry title').first);
      await settle(tester);
      await tester.enterText(_body(), 'before and after');
      await settle(tester, frames: 20);
      expect((await _stored(db)).body, 'before and after');
      await tester.enterText(_body(), 'before');
      await settle(tester, frames: 20);
      expect((await _stored(db)).body, 'before');
      await journal.disposeJournalPage(tester);
    });
  });

  testWidgets("BUG-796: text typed during Search's upload is saved at once, "
      'and the upload does not undo it', (tester) async {
    final remote = _HeldWipe();
    final db = await pumpSearchPage(
      tester,
      remote: remote,
      entries: (now) => [_entry(searchHarnessJournalId, now)],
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
    // Home: the flush publishes, and the server doesn't answer.
    unawaited(PendingFlushRegistry.instance.flushAll());
    await settle(tester);
    expect(remote.wipes, 1);
    expect((await _stored(db)).body, 'first');

    await tester.enterText(body, 'first second');
    await settle(tester, frames: 40);
    expect((await _stored(db)).body, 'first second');

    remote.gate.complete();
    await settle(tester, frames: 20);
    expect((await _stored(db)).body, 'first second');

    await tester.tap(find.text('Save'));
    await settle(tester, frames: 20);
    final stored = await _stored(db);
    final uploaded = await remote.getDocument(
      FirestoreCollections.journalEntries,
      'e',
    );
    expect(stored.body, 'first second');
    expect(uploaded!['body'], 'first second');
    expect(uploaded['version'], stored.version);
    await disposeSearchPage(tester);
  });
}

Finder _body() => find.descendant(
  of: find.byType(TagHighlightedTextField),
  matching: find.byType(EditableText),
);

String _bodyText(WidgetTester tester) =>
    tester.widget<EditableText>(_body().first).controller.text;
