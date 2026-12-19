// Enter on an empty name in the shared "New journal / list / calendar" dialog
// said "Title cannot be empty" under a field labelled "Name", and left keyboard
// focus nowhere; the custom quotes dialog dropped focus the same way on a
// rejected quote (BUG-050).

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/widgets/create_name_color_dialog.dart';
import 'package:voyager/core/widgets/palette_color_picker.dart';
import 'package:voyager/data/database/app_database.dart';
import 'package:voyager/data/remote/in_memory_sync.dart';
import 'package:voyager/data/repositories/drift_repositories.dart';
import 'package:voyager/domain/models/settings_models.dart';
import 'package:voyager/features/settings/custom_quotes_dialog.dart';

Future<void> _open(WidgetTester tester) async {
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

Widget _launcher(void Function(BuildContext) show) => MaterialApp(
  home: Scaffold(
    body: Builder(
      builder: (context) =>
          TextButton(onPressed: () => show(context), child: const Text('open')),
    ),
  ),
);

bool _fieldHasFocus(WidgetTester tester) {
  final editable = tester.widget<EditableText>(find.byType(EditableText));
  return editable.focusNode.hasPrimaryFocus;
}

void main() {
  testWidgets(
    'an empty name is rejected as a name and keeps the field focused',
    (tester) async {
      await tester.pumpWidget(
        _launcher(
          (context) => showCreateNameColorDialog(
            context,
            title: 'New journal',
            palette: const [0xFF3366FF, 0xFFFF6633],
            initialColor: 0xFF3366FF,
          ),
        ),
      );
      await _open(tester);
      expect(_fieldHasFocus(tester), isTrue);

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(find.text('Name cannot be empty'), findsOneWidget);
      expect(find.text('Title cannot be empty'), findsNothing);
      expect(_fieldHasFocus(tester), isTrue);

      // What's typed next lands in the field.
      tester.testTextInput.enterText('Alpha');
      await tester.pumpAndSettle();
      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('Name cannot be empty'), findsNothing);
    },
  );

  testWidgets(
    'BUG-179: a colour click keeps the caret in Name, so Enter creates',
    (tester) async {
      ({String name, int color})? created;
      await tester.pumpWidget(
        _launcher((context) async {
          created = await showCreateNameColorDialog(
            context,
            title: 'New category',
            palette: const [0xFF3366FF, 0xFFFF6633],
            initialColor: 0xFF3366FF,
          );
        }),
      );
      await _open(tester);
      tester.testTextInput.enterText('Fintech');
      await tester.pumpAndSettle();

      await tester.tap(
        find
            .descendant(
              of: find.byType(ColorPaletteGrid),
              matching: find.byType(InkWell),
            )
            .last,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(_fieldHasFocus(tester), isTrue);

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(created, (name: 'Fintech', color: 0xFFFF6633));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('a rejected custom quote keeps the field focused', (
    tester,
  ) async {
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          bundledQuotesProvider.overrideWith(
            (ref) async => const [Quote(id: 'b1', text: 'Bundled quote')],
          ),
        ],
        child: _launcher(showCustomQuotesDialog),
      ),
    );
    await _open(tester);

    // Empty, then a duplicate of a bundled quote.
    for (final (text, error) in [
      ('', 'Write a quote first.'),
      ('bundled QUOTE', 'That quote is already in the pool.'),
    ]) {
      final field = find.byType(EditableText).first;
      await tester.tap(field);
      await tester.pump();
      tester.testTextInput.enterText(text);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      expect(find.text(error), findsOneWidget);
      expect(
        tester.widget<EditableText>(field).focusNode.hasPrimaryFocus,
        isTrue,
      );
    }
  });

  testWidgets('a saved quote shows its new text at once, never the old', (
    tester,
  ) async {
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    final now = DateTime.utc(2026);
    await DriftSettingsRepository(db).upsertCustomQuote(
      CustomQuote(id: 'q1', text: 'Old words', createdAt: now, updatedAt: now),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          syncRepositoryProvider.overrideWithValue(InMemorySyncRepository()),
          bundledQuotesProvider.overrideWith((ref) async => const []),
        ],
        child: _launcher(showCustomQuotesDialog),
      ),
    );
    await _open(tester);
    await tester.tap(find.text('Old words'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText).last, 'New words');
    await tester.tap(find.byTooltip('Save quote'));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.text('Old words'), findsNothing, reason: 'frame $i');
      expect(find.text('New words'), findsOneWidget, reason: 'frame $i');
    }
    await tester.pumpAndSettle();
    expect(find.byType(EditableText), findsOneWidget);
  });

  testWidgets("saving a quote leaves another's editor open", (tester) async {
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    final now = DateTime.utc(2026);
    final repo = _HeldQuotes(db);
    for (final (id, text) in [('q1', 'First'), ('q2', 'Second')]) {
      await repo.upsertCustomQuote(
        CustomQuote(id: id, text: text, createdAt: now, updatedAt: now),
      );
    }
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          settingsRepositoryProvider.overrideWithValue(repo),
          syncRepositoryProvider.overrideWithValue(InMemorySyncRepository()),
          bundledQuotesProvider.overrideWith((ref) async => const []),
        ],
        child: _launcher(showCustomQuotesDialog),
      ),
    );
    await _open(tester);
    await tester.tap(find.text('First'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText).last, 'First, edited');
    final held = repo.held = Completer<void>();
    await tester.tap(find.byTooltip('Save quote'));
    await tester.pump();
    await tester.tap(find.text('Second'));
    await tester.pump();
    await tester.enterText(find.byType(EditableText).last, 'Second, typed');
    held.complete();
    await tester.pumpAndSettle();
    expect(find.text('First, edited'), findsOneWidget);
    expect(
      tester
          .widget<EditableText>(find.byType(EditableText).last)
          .controller
          .text,
      'Second, typed',
    );
  });
}

/// Its quotes are read only once [held] completes.
class _HeldQuotes extends DriftSettingsRepository {
  _HeldQuotes(super.db);

  Completer<void>? held;

  @override
  Future<List<CustomQuote>> getCustomQuotes({
    bool includeDeleted = false,
  }) async {
    await held?.future;
    return super.getCustomQuotes(includeDeleted: includeDeleted);
  }
}
