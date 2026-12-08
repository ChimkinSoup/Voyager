// Mobile fix pass BUG-709 to BUG-716 (OnePlus 12R audit M15, M16): Jobs touch
// targets, and Study on a phone — the card menu by touch, the session header,
// Back through folders, the selection bar, a long deck name, a large font and
// the workbench's toolbar buttons; and the library at a large font (BUG-720,
// BUG-721).

import 'dart:ui' show PointerDeviceKind;

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/session_resume/session_checkpoint_store.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/utils/ids.dart';
import 'package:voyager/core/widgets/voyager_text_field.dart';
import 'package:voyager/data/database/app_database.dart';
import 'package:voyager/data/remote/in_memory_sync.dart';
import 'package:voyager/data/repositories/drift_repositories.dart';
import 'package:voyager/domain/models/job_experience_snippet.dart';
import 'package:voyager/domain/models/job_models.dart';
import 'package:voyager/domain/models/study_models.dart';
import 'package:voyager/features/jobs/jobs_page.dart';
import 'package:voyager/features/jobs/jobs_table.dart';
import 'package:voyager/features/jobs/jobs_track_draft_store.dart';
import 'package:voyager/features/shell/shell_back_interceptor.dart';
import 'package:voyager/features/study/study_deck_workbench_page.dart';
import 'package:voyager/features/study/study_page.dart';
import 'package:voyager/features/study/study_providers.dart';
import 'package:voyager/features/study/study_session_page.dart';

import 'fakes/fake_weather_api_client.dart';
import 'narrow_window_harness.dart' show loadRealFonts;

final android = TargetPlatformVariant.only(TargetPlatform.android);

/// The OnePlus 12R in portrait.
const _phone = Size(361, 794);

final _now = DateTime.utc(2026, 12, 7);

Future<void> _phoneView(WidgetTester tester, {double textScale = 1}) async {
  await loadRealFonts(tester);
  tester.view.physicalSize = _phone;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void _expectTouchTarget(WidgetTester tester, Finder finder) {
  final size = tester.getSize(finder);
  expect(size.width, greaterThanOrEqualTo(48), reason: '$finder width');
  expect(size.height, greaterThanOrEqualTo(48), reason: '$finder height');
}

// ---------------------------------------------------------------------------
// Jobs
// ---------------------------------------------------------------------------

Future<void> _pumpJobs(WidgetTester tester) async {
  await _phoneView(tester);
  final db = AppDatabase.inMemory();
  addTearDown(db.close);
  final repo = DriftJobRepository(db);
  await repo.ensureSeeded();
  final now = utcNow();
  await repo.upsertApplication(
    JobApplication(
      id: newId(),
      company: 'Globex QA',
      title: 'Senior Engineer (Backend)',
      status: 'Applied',
      dateApplied: DateTime(2026, 12, 6),
      seasonIds: const [],
      createdAt: now,
      updatedAt: now,
    ),
  );
  await repo.ensureCompany('Globex QA');
  final settingsRepo = DriftSettingsRepository(db);
  await settingsRepo.applyJobExperienceSnippetEdit(const [], [
    for (var i = 1; i <= 4; i++)
      JobExperienceSnippet(
        id: 'e$i',
        // A short first name, so one chip fits beside the caret.
        name: i == 1 ? 'Globex' : 'Globex - Engineering Intern $i',
        description: 'Did things',
      ),
  ]);

  final container = ProviderContainer(
    overrides: [
      databaseProvider.overrideWithValue(db),
      syncRepositoryProvider.overrideWithValue(InMemorySyncRepository()),
      weatherApiClientProvider.overrideWithValue(FakeWeatherApiClient()),
      jobsTrackDraftStoreProvider.overrideWithValue(
        MemoryJobsTrackDraftStore(),
      ),
    ],
  );
  addTearDown(container.dispose);
  await container.read(settingsProvider.future);
  await container.read(jobApplicationsProvider.future);
  await container.read(jobStagesProvider.future);
  await container.read(jobCompaniesProvider.future);
  await container.read(jobCategoriesProvider.future);
  await container.read(jobSeasonsProvider.future);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(theme: VoyagerTheme.dark(), home: const JobsPage()),
    ),
  );
  await tester.pumpAndSettle();
}

// ---------------------------------------------------------------------------
// Study
// ---------------------------------------------------------------------------

Future<ProviderContainer> _studyContainer() async {
  final db = AppDatabase.inMemory();
  addTearDown(db.close);
  final container = ProviderContainer(
    overrides: [
      databaseProvider.overrideWithValue(db),
      syncRepositoryProvider.overrideWithValue(InMemorySyncRepository()),
      weatherApiClientProvider.overrideWithValue(FakeWeatherApiClient()),
      sessionCheckpointStoreProvider.overrideWithValue(
        MemorySessionCheckpointStore(),
      ),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

StudyCard _card(String id, String deckId) => StudyCard(
  id: id,
  createdAt: _now,
  updatedAt: _now,
  deckId: deckId,
  frontText: 'Front $id',
  backText: 'Back $id',
  dueAt: _now,
);

/// A deck named [name] holding [cards] cards, all due.
Future<ProviderContainer> _seedDeck({
  String name = 'M16 Deck',
  int cards = 3,
}) async {
  final container = await _studyContainer();
  final repo = container.read(studyRepositoryProvider);
  await repo.upsertDeck(
    StudyDeck(id: 'deck', name: name, createdAt: _now, updatedAt: _now),
  );
  for (var i = 0; i < cards; i++) {
    await repo.upsertCard(_card('c$i', 'deck'));
  }
  return container;
}

Future<void> _pumpStudy(
  WidgetTester tester,
  ProviderContainer container,
  Widget home,
) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: VoyagerTheme.dark(),
        home: Scaffold(body: home),
      ),
    ),
  );
  await _settle(tester);
}

Widget _workbench() => StudyDeckWorkbenchPage(
  deckId: 'deck',
  folderStack: const [],
  onBack: () {},
  onJumpToRoot: () {},
  onJumpToFolder: (_) {},
  onOpenDeck: (_) {},
);

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  testWidgets('BUG-709: on a phone the Jobs controls are 48 dp', (
    tester,
  ) async {
    await _pumpJobs(tester);
    expect(tester.takeException(), isNull);
    _expectTouchTarget(tester, find.byTooltip('Columns'));
    _expectTouchTarget(
      tester,
      find.byTooltip('Manage stages, categories and seasons'),
    );
    // However many chips fit, then the overflow caret.
    final experiences = find.byWidgetPredicate(
      (w) =>
          w is Tooltip &&
          (w.message!.startsWith('Copy Globex') ||
              w.message == 'More experiences' ||
              w.message == 'Copy an experience'),
    );
    expect(experiences, findsAtLeastNWidgets(2));
    for (final experience in experiences.evaluate()) {
      _expectTouchTarget(tester, find.byWidget(experience.widget));
    }
    expect(
      tester.getSize(find.byType(JobsTableRow)).height,
      greaterThanOrEqualTo(48),
    );
    // The status capsule's tap area, not its painted capsule.
    _expectTouchTarget(
      tester,
      find
          .ancestor(
            of: find.descendant(
              of: find.byType(JobsTableRow),
              matching: find.text('Applied'),
            ),
            matching: find.byType(InkWell),
          )
          .first,
    );

    await tester.tap(
      find.descendant(
        of: find.byType(JobsTableRow),
        matching: find.text('Globex QA'),
      ),
    );
    await tester.pumpAndSettle();
    _expectTouchTarget(tester, find.byTooltip('Close'));
  }, variant: android);

  testWidgets('BUG-710: a touch long-press on a card tile opens its menu, '
      'with Select in it; a mouse long-press still selects', (tester) async {
    await _phoneView(tester);
    final container = await _seedDeck();
    await _pumpStudy(tester, container, _workbench());

    await tester.longPress(find.text('Front c0'));
    await tester.pumpAndSettle();
    expect(find.text('Edit…'), findsOneWidget);
    expect(find.text('Reverse'), findsOneWidget);
    expect(container.read(studyMultiSelectEnabledProvider), isFalse);

    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();
    expect(container.read(studyMultiSelectEnabledProvider), isTrue);
    expect(container.read(studySelectedCardIdsProvider), {'c0'});

    await tester.longPress(
      find.text('Front c1'),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(find.text('Edit…'), findsNothing);
    expect(container.read(studySelectedCardIdsProvider), {'c0', 'c1'});
  }, variant: android);

  for (final scale in [1.0, 2.0]) {
    testWidgets('BUG-711: the session header keeps undo and redo on a phone '
        'with 3-digit counts at text scale $scale', (tester) async {
      await _phoneView(tester, textScale: scale);
      final container = await _seedDeck(cards: 505);
      await _pumpStudy(
        tester,
        container,
        StudySessionPage(cardIds: {for (var i = 0; i < 505; i++) 'c$i'}),
      );
      expect(find.textContaining('505'), findsOneWidget);
      expect(tester.takeException(), isNull);
      for (final tip in ['Previous card (U)', 'Redo (R)']) {
        expect(
          tester.getRect(find.byTooltip(tip)).right,
          lessThanOrEqualTo(_phone.width),
        );
      }
    }, variant: android);
  }

  testWidgets('BUG-712: Back goes deck → folder → parent → Root, then leaves '
      'Study', (tester) async {
    await _phoneView(tester);
    final container = await _studyContainer();
    final repo = container.read(studyRepositoryProvider);
    await repo.upsertFolder(
      StudyFolder(
        id: 'bio',
        name: 'M16 Biology',
        createdAt: _now,
        updatedAt: _now,
      ),
    );
    await repo.upsertFolder(
      StudyFolder(
        id: 'cells',
        name: 'M16 Cells',
        parentFolderId: 'bio',
        createdAt: _now,
        updatedAt: _now,
      ),
    );
    await repo.upsertDeck(
      StudyDeck(
        id: 'deck',
        name: 'M16 Deck',
        parentFolderId: 'cells',
        createdAt: _now,
        updatedAt: _now,
      ),
    );
    await _pumpStudy(tester, container, const StudyPage());
    container.read(studyBreadcrumbStackProvider.notifier).state = [
      'bio',
      'cells',
    ];
    await _settle(tester);
    await tester.tap(find.text('M16 Deck'));
    await _settle(tester);
    expect(find.byType(StudyDeckWorkbenchPage), findsOneWidget);

    expect(ShellBackInterceptors.instance.handle(), isTrue);
    await _settle(tester);
    expect(find.byType(StudyDeckWorkbenchPage), findsNothing);
    expect(container.read(studyBreadcrumbStackProvider), ['bio', 'cells']);

    expect(ShellBackInterceptors.instance.handle(), isTrue);
    await _settle(tester);
    expect(container.read(studyBreadcrumbStackProvider), ['bio']);

    expect(ShellBackInterceptors.instance.handle(), isTrue);
    await _settle(tester);
    expect(container.read(studyBreadcrumbStackProvider), isEmpty);

    expect(ShellBackInterceptors.instance.handle(), isFalse);
  }, variant: android);

  testWidgets('BUG-713: the selection bar fits a phone, with 48 dp buttons', (
    tester,
  ) async {
    await _phoneView(tester);
    final container = await _seedDeck();
    container.read(studyMultiSelectEnabledProvider.notifier).state = true;
    container.read(studySelectedCardIdsProvider.notifier).state = {'c0'};
    await _pumpStudy(tester, container, _workbench());
    expect(tester.takeException(), isNull);
    expect(find.text('1 selected'), findsOneWidget);
    for (final tip in ['Move', 'Duplicate', 'Delete']) {
      final button = find.byTooltip(tip);
      expect(tester.getRect(button).right, lessThanOrEqualTo(_phone.width));
      _expectTouchTarget(tester, button);
    }
  }, variant: android);

  testWidgets('BUG-714: a long deck name is capped and leaves the controls on '
      'screen', (tester) async {
    await _phoneView(tester);
    final name = 'M16 long 細胞の名前 🧬🔬 خلية ${'L' * 270}';
    final container = await _seedDeck(name: name);
    await _pumpStudy(tester, container, _workbench());
    expect(tester.takeException(), isNull);
    final title = find.byWidgetPredicate(
      (w) => w is Text && w.data == name && w.maxLines == 2,
    );
    expect(title, findsOneWidget);
    expect(tester.getRect(find.text('Add card')).bottom, lessThan(400));
    expect(
      tester.getRect(find.text('Front c0')).bottom,
      lessThan(_phone.height),
    );
  }, variant: android);

  for (final scale in [1.0, 1.3, 2.0]) {
    testWidgets('BUG-715: at text scale $scale the search field keeps its '
        'width, Study and Cram scale alike, and the due count is whole', (
      tester,
    ) async {
      await _phoneView(tester, textScale: scale);
      final container = await _seedDeck(cards: 501);
      final repo = container.read(studyRepositoryProvider);
      await repo.upsertDeck(
        StudyDeck(
          id: 'linked',
          name: 'Linked',
          createdAt: _now,
          updatedAt: _now,
        ),
      );
      for (var i = 0; i < 3; i++) {
        await repo.upsertCard(_card('l$i', 'linked'));
      }
      await repo.upsertDeckLink(
        StudyDeckLink(
          id: 'link',
          createdAt: _now,
          updatedAt: _now,
          parentDeckId: 'deck',
          childDeckId: 'linked',
        ),
      );
      await _pumpStudy(tester, container, _workbench());
      expect(tester.takeException(), isNull);
      // The linked tile's count on one line, all of it.
      final linkedCount = tester.renderObject<RenderParagraph>(
        find.text('3 cards · 3 due'),
      );
      expect(
        linkedCount.size.width,
        greaterThanOrEqualTo(
          linkedCount.getMaxIntrinsicWidth(double.infinity) - 0.5,
        ),
      );
      expect(
        tester.getSize(find.byType(VoyagerTextField)).width,
        greaterThan(250),
      );
      // getRect, not getSize: a label scaled down to fit is smaller on screen
      // than its own layout says.
      final study = tester
          .getRect(find.textContaining(RegExp(r'^Study \d+ due$')))
          .height;
      final cram = tester.getRect(find.text('Cram')).height;
      expect(study, moreOrLessEquals(cram, epsilon: 0.5));
      // The header scrolls away with the cards, so a tall one can't leave the
      // grid less than a tile.
      expect(
        find.descendant(
          of: find.byType(CustomScrollView),
          matching: find.text('Cram'),
        ),
        findsOneWidget,
      );
      final count = find.text('0').first;
      final slot = find.ancestor(of: count, matching: find.byType(SizedBox));
      expect(
        tester.getSize(count).height,
        lessThanOrEqualTo(tester.getSize(slot.first).height),
      );
    }, variant: android);
  }

  testWidgets('BUG-716: the workbench toolbar buttons are 48 dp on a phone', (
    tester,
  ) async {
    await _phoneView(tester);
    final container = await _seedDeck();
    await _pumpStudy(tester, container, _workbench());
    for (final tip in ['Import cards', 'Select cards', 'Link deck…']) {
      _expectTouchTarget(tester, find.byTooltip(tip));
    }
  }, variant: android);
  for (final scale in [1.0, 1.3, 2.0]) {
    testWidgets('BUG-720: at text scale $scale the library tiles fit their '
        'names', (tester) async {
      await _phoneView(tester, textScale: scale);
      final container = await _studyContainer();
      final repo = container.read(studyRepositoryProvider);
      await repo.upsertFolder(
        StudyFolder(
          id: 'bio',
          name: 'M16 Biology',
          createdAt: _now,
          updatedAt: _now,
        ),
      );
      await repo.upsertDeck(
        StudyDeck(
          id: 'deck',
          name: 'M16 Root deck',
          createdAt: _now,
          updatedAt: _now,
        ),
      );
      for (var i = 0; i < 3; i++) {
        await repo.upsertCard(_card('c$i', 'deck'));
      }
      await _pumpStudy(tester, container, const StudyPage());
      expect(tester.takeException(), isNull);
      // Each name drawn inside its tile (a long one ends in an ellipsis).
      for (final name in ['M16 Biology', 'M16 Root deck']) {
        final text = tester.getRect(find.text(name));
        final tile = tester.getRect(
          find
              .ancestor(of: find.text(name), matching: find.byType(Padding))
              .first,
        );
        expect(text.bottom, lessThanOrEqualTo(tile.bottom), reason: name);
      }
      final tile = tester.getSize(
        find
            .ancestor(
              of: find.text('M16 Biology'),
              matching: find.byType(Padding),
            )
            .first,
      );
      if (scale == 1.0) {
        // Unchanged at the normal size: the grid's 1.15 aspect.
        expect(tile.width / tile.height, closeTo(1.15, 0.01));
      }
    }, variant: android);
  }

  testWidgets('BUG-721: at text scale 2.0 the empty library\'s buttons fit', (
    tester,
  ) async {
    await _phoneView(tester, textScale: 2.0);
    final container = await _studyContainer();
    await _pumpStudy(tester, container, const StudyPage());
    expect(tester.takeException(), isNull);
    for (final label in ['New folder', 'New deck']) {
      final rect = tester.getRect(find.text(label));
      expect(rect.left, greaterThanOrEqualTo(0), reason: label);
      expect(rect.right, lessThanOrEqualTo(_phone.width), reason: label);
    }
  }, variant: android);
}
