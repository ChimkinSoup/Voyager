// Mobile fix pass BUG-698 to BUG-708 (OnePlus 12R audit M14, M15): the
// Rankings map in landscape, and Jobs on a phone — the table, Manage, the
// header, Back and Add over the panel, and the Track form's pickers, paste,
// company list and banner — and the name prompt in landscape.

import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:vector_map_tiles/vector_map_tiles.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/utils/ids.dart';
import 'package:voyager/core/widgets/date_selector_popover.dart';
import 'package:voyager/core/widgets/notched_field_border.dart';
import 'package:voyager/core/widgets/prompt_name_dialog.dart';
import 'package:voyager/core/widgets/suggestion_list.dart';
import 'package:voyager/data/database/app_database.dart';
import 'package:voyager/data/remote/geoapify_client.dart';
import 'package:voyager/data/remote/in_memory_sync.dart';
import 'package:voyager/data/repositories/drift_repositories.dart';
import 'package:voyager/domain/models/job_models.dart';
import 'package:voyager/domain/models/ranking_models.dart';
import 'package:voyager/domain/models/settings_models.dart';
import 'package:voyager/features/jobs/jobs_charts.dart';
import 'package:voyager/features/jobs/jobs_edit_panel.dart';
import 'package:voyager/features/jobs/jobs_page.dart';
import 'package:voyager/features/jobs/jobs_providers.dart';
import 'package:voyager/features/jobs/jobs_table.dart';
import 'package:voyager/features/jobs/jobs_track_draft.dart';
import 'package:voyager/features/jobs/jobs_track_draft_store.dart';
import 'package:voyager/features/rankings/rankings_header.dart';
import 'package:voyager/features/rankings/rankings_map_view.dart';
import 'package:voyager/features/rankings/rankings_page.dart';
import 'package:voyager/features/rankings/rankings_providers.dart';
import 'package:voyager/features/shell/shell_back_interceptor.dart';

import 'fakes/fake_weather_api_client.dart';
import 'narrow_window_harness.dart' show loadRealFonts;

final android = TargetPlatformVariant.only(TargetPlatform.android);

/// The OnePlus 12R in portrait, and in landscape.
const _phone = Size(361, 794);
const _landscape = Size(794, 361);

/// What the mocked platform clipboard hands back.
String? _clipboard;

void _mockClipboard(WidgetTester tester) {
  _clipboard = null;
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.getData') {
        return _clipboard == null
            ? null
            : <String, dynamic>{'text': _clipboard};
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
}

// ---------------------------------------------------------------------------
// Rankings
// ---------------------------------------------------------------------------

class _BlankTiles extends VectorTileProvider {
  @override
  int get maximumZoom => 14;

  @override
  int get minimumZoom => 0;

  @override
  TileOffset get tileOffset => TileOffset.DEFAULT;

  @override
  Future<Uint8List> provide(TileIdentity tile) async => Uint8List(0);
}

Future<void> _pumpRankingsMap(WidgetTester tester, Size size) async {
  await loadRealFonts(tester);
  final cache = Directory.systemTemp.createTempSync('voyager_map_tiles');
  addTearDown(() => cache.deleteSync(recursive: true));
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('plugins.flutter.io/path_provider'),
    (call) async => cache.path,
  );
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final db = AppDatabase.inMemory();
  addTearDown(db.close);
  final repo = DriftRankingRepository(db);
  final now = DateTime.utc(2026, 12, 6);
  final category = RankingCategory(
    id: newId(),
    name: 'Restaurants',
    colorValue: 0xFF7C9EFF,
    locationEnabled: true,
    createdAt: now,
    updatedAt: now,
  );
  await repo.upsertCategory(category);
  final settingsRepo = DriftSettingsRepository(db);
  await settingsRepo.saveSettings(
    (await settingsRepo.getSettings()).copyWith(
      rankingsMapViewCategories: [category.id],
    ),
  );

  final container = ProviderContainer(
    overrides: [
      databaseProvider.overrideWithValue(db),
      syncRepositoryProvider.overrideWithValue(InMemorySyncRepository()),
      weatherApiClientProvider.overrideWithValue(FakeWeatherApiClient()),
      geoapifyClientProvider.overrideWithValue(
        GeoapifyClient(
          apiKey: 'test-key',
          httpClient: MockClient(
            (request) async => http.Response(
              jsonEncode({'results': <Object>[]}),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            ),
          ),
        ),
      ),
      rankingMapTileProviderProvider.overrideWithValue(_BlankTiles()),
    ],
  );
  addTearDown(container.dispose);
  await container.read(settingsProvider.future);
  await container.read(rankingCategoriesProvider.future);
  await container.read(rankingParentsProvider(category.id).future);
  await container.read(rankingChildrenByParentProvider(category.id).future);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: VoyagerTheme.forMode(AppThemeMode.dark),
        home: const RankingsPage(),
      ),
    ),
  );
  await tester.pump(const Duration(seconds: 12));
  await tester.pumpAndSettle();
}

// ---------------------------------------------------------------------------
// Jobs
// ---------------------------------------------------------------------------

Future<ProviderContainer> _pumpJobs(
  WidgetTester tester, {
  Size size = _phone,
  double textScale = 1,
  List<JobApplication> applications = const [],
  List<String> seasons = const [],
  List<JobExperienceSnippet> experiences = const [],
  AppSettings Function(AppSettings settings)? settings,
  JobsTrackDraft? draft,
}) async {
  await loadRealFonts(tester);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

  final db = AppDatabase.inMemory();
  addTearDown(db.close);
  final repo = DriftJobRepository(db);
  await repo.ensureSeeded();
  for (final application in applications) {
    await repo.upsertApplication(application);
    await repo.ensureCompany(application.company);
  }
  final now = utcNow();
  for (final (i, name) in seasons.indexed) {
    await repo.upsertSeason(
      JobSeason(
        id: newId(),
        name: name,
        sortOrder: i,
        createdAt: now,
        updatedAt: now,
      ),
    );
  }
  final settingsRepo = DriftSettingsRepository(db);
  if (settings != null) {
    await settingsRepo.saveSettings(settings(await settingsRepo.getSettings()));
  }
  await settingsRepo.applyJobExperienceSnippetEdit(const [], experiences);

  final container = ProviderContainer(
    overrides: [
      databaseProvider.overrideWithValue(db),
      syncRepositoryProvider.overrideWithValue(InMemorySyncRepository()),
      weatherApiClientProvider.overrideWithValue(FakeWeatherApiClient()),
      jobsTrackDraftStoreProvider.overrideWithValue(
        MemoryJobsTrackDraftStore()..draft = draft,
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
  return container;
}

JobApplication _globex() {
  final now = utcNow();
  return JobApplication(
    id: newId(),
    company: 'Globex QA',
    title: 'Senior Engineer (Backend)',
    status: 'Applied',
    dateApplied: DateTime(2026, 12, 6),
    notes: 'Notes for the row',
    seasonIds: const [],
    createdAt: now,
    updatedAt: now,
  );
}

/// Whether [finder]'s one [Text] shows all of itself on one line.
bool _showsWhole(WidgetTester tester, Finder finder) {
  final paragraph = tester.renderObject<RenderParagraph>(finder);
  return !paragraph.didExceedMaxLines &&
      paragraph.getMaxIntrinsicWidth(double.infinity) <=
          paragraph.size.width + 0.01;
}

Finder _inRow(String text) =>
    find.descendant(of: find.byType(JobsTableRow), matching: find.text(text));

Finder _field(String label) => find.descendant(
  of: find.byWidgetPredicate(
    (widget) => widget is NotchedFieldBorder && widget.label == label,
  ),
  matching: find.byType(TextField),
);

String _text(WidgetTester tester, String label) =>
    tester.widget<TextField>(_field(label).first).controller!.text;

bool _hasFocus(WidgetTester tester, String label) =>
    tester.widget<TextField>(_field(label).first).focusNode?.hasFocus ?? false;

Future<void> _openTrack(WidgetTester tester) async {
  await tester.tap(find.text('Add'));
  await tester.pumpAndSettle();
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  testWidgets('BUG-698: in a landscape phone window the stats band is one low '
      'row and the map gets most of the height', (tester) async {
    await _pumpRankingsMap(tester, _landscape);
    expect(tester.takeException(), isNull);
    expect(
      tester.getSize(find.byType(RankingsStatsBand)).height,
      lessThanOrEqualTo(44),
    );
    expect(
      tester.getSize(find.byType(RankingsMapView)).height,
      greaterThan(_landscape.height * 0.6),
    );
    expect(find.text('Restaurants'), findsWidgets);
    expect(find.byTooltip('Manage categories and templates'), findsOneWidget);
    await tester.pump(const Duration(seconds: 12));
    await tester.pumpAndSettle();
  });

  testWidgets('BUG-698: a tall window keeps the full stats band', (
    tester,
  ) async {
    await _pumpRankingsMap(tester, _phone);
    expect(
      tester.getSize(find.byType(RankingsStatsBand)).height,
      greaterThan(60),
    );
    await tester.pump(const Duration(seconds: 12));
    await tester.pumpAndSettle();
  });

  testWidgets('BUG-699: on a phone a row is company over title, with status '
      'and date applied on screen beside them', (tester) async {
    await _pumpJobs(tester, applications: [_globex()]);
    expect(tester.takeException(), isNull);
    expect(find.byType(JobsTableHeader), findsNothing);
    expect(_showsWhole(tester, _inRow('Globex QA')), isTrue);
    expect(_showsWhole(tester, _inRow('Senior Engineer (Backend)')), isTrue);
    final company = tester.getRect(_inRow('Globex QA'));
    expect(
      tester.getRect(_inRow('Senior Engineer (Backend)')).top,
      greaterThanOrEqualTo(company.bottom),
    );
    final row = tester.getRect(find.byType(JobsTableRow));
    for (final finder in [
      find.descendant(
        of: find.byType(JobsTableRow),
        matching: find.textContaining(RegExp(r'\d{4}$')),
      ),
    ]) {
      expect(_showsWhole(tester, finder), isTrue);
      expect(tester.getRect(finder).right, lessThanOrEqualTo(row.right));
    }
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is SingleChildScrollView &&
            widget.scrollDirection == Axis.horizontal,
      ),
      findsNothing,
    );
  }, variant: android);

  testWidgets('BUG-699: a wide window still fits the table without scrolling', (
    tester,
  ) async {
    await _pumpJobs(
      tester,
      size: const Size(1400, 900),
      applications: [_globex()],
    );
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is SingleChildScrollView &&
            widget.scrollDirection == Axis.horizontal,
      ),
      findsNothing,
    );
  });

  testWidgets('BUG-700: Manage jobs on a phone reads its stage and season '
      'names, with the row actions in one menu', (tester) async {
    await _pumpJobs(tester, seasons: ['Fall 2026']);
    await tester.tap(find.byTooltip('Manage stages, categories and seasons'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final tab in ['Stages', 'Categories', 'Seasons']) {
      expect(_showsWhole(tester, find.text(tab)), isTrue, reason: tab);
    }
    expect(_showsWhole(tester, find.text('Applied')), isTrue);
    expect(tester.getSize(find.text('Applied')).height, lessThan(30));

    // Android Back closes the row menu, not the dialog under it.
    await tester.tap(find.byTooltip('More').first);
    await tester.pumpAndSettle();
    expect(find.text('Rename'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Rename'), findsNothing);
    expect(find.text('Manage jobs'), findsOneWidget);

    await tester.tap(find.byTooltip('More').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    expect(find.text('Rename stage'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Seasons'));
    await tester.pumpAndSettle();
    expect(_showsWhole(tester, find.text('Fall 2026')), isTrue);
  }, variant: android);

  for (final scale in [1.0, 1.3, 2.0]) {
    testWidgets('BUG-701, BUG-707: the Jobs header fits a phone at text scale '
        '$scale with profile links and an experience, and the experience '
        'menu opens', (tester) async {
      await _pumpJobs(
        tester,
        textScale: scale,
        applications: [_globex()],
        settings: (settings) => settings.copyWith(
          jobProfileLinkedInUrl: 'https://linkedin.com/in/qa',
          jobProfileGitHubUrl: 'https://github.com/qa',
        ),
        experiences: const [
          JobExperienceSnippet(
            id: 'e1',
            name: 'Globex - SWE Intern',
            description: 'Did things',
          ),
        ],
      );
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(JobsSparkline)).width, greaterThan(40));
      // The table's status pill keeps its label.
      expect(_showsWhole(tester, _inRow('Applied')), isTrue);

      final experience =
          find.byTooltip('Copy Globex - SWE Intern').evaluate().isNotEmpty
          ? find.byTooltip('Copy Globex - SWE Intern')
          : find.byTooltip('Copy an experience');
      final rect = tester.getRect(experience);
      expect(rect.right, lessThanOrEqualTo(_phone.width));
      await tester.tap(experience);
      await tester.pumpAndSettle();
      // Either the chip copied it, or the menu lists it.
      expect(
        find.text('Globex - SWE Intern copied').evaluate().isNotEmpty ||
            find.text('Globex - SWE Intern').evaluate().isNotEmpty,
        isTrue,
      );
    }, variant: android);
  }

  testWidgets('BUG-702 and BUG-703: on a phone the open panel hides Add, and '
      'Back closes it before leaving the page', (tester) async {
    final container = await _pumpJobs(tester, applications: [_globex()]);
    expect(find.text('Add'), findsOneWidget);
    await tester.tap(_inRow('Globex QA'));
    await tester.pumpAndSettle();
    expect(find.byType(JobsEditPanel), findsOneWidget);
    expect(find.text('Add'), findsNothing);

    expect(ShellBackInterceptors.instance.handle(), isTrue);
    await tester.pumpAndSettle();
    expect(container.read(jobSelectedApplicationProvider), isNull);
    expect(find.byType(JobsEditPanel), findsNothing);
    expect(find.text('Add'), findsOneWidget);
    // Nothing left to close: Back goes on to leave the page.
    expect(ShellBackInterceptors.instance.handle(), isFalse);
  }, variant: android);

  testWidgets('BUG-704: picking a date on a phone leaves the keyboard down', (
    tester,
  ) async {
    _mockClipboard(tester);
    await _pumpJobs(tester);
    await _openTrack(tester);
    expect(_hasFocus(tester, 'Company'), isTrue);

    await tester.tap(find.byIcon(PhosphorIconsRegular.calendarBlank));
    await tester.pumpAndSettle();
    final popover = find.byType(DateSelectorPopover);
    expect(popover, findsOneWidget);
    Navigator.of(tester.element(popover)).pop(DateTime(2026, 12, 1));
    await tester.pumpAndSettle();

    expect(find.text('Dec 1, 2026'), findsOneWidget);
    expect(_hasFocus(tester, 'Company'), isFalse);
    expect(tester.testTextInput.isVisible, isFalse);
  }, variant: android);

  testWidgets('BUG-705: a clipboard paste the keyboard types into an empty URL '
      'box is split like a paste', (tester) async {
    _mockClipboard(tester);
    await _pumpJobs(tester);
    await _openTrack(tester);
    _clipboard = '[Backend Eng](https://example.com/m15/md)';

    await tester.tap(_field('Application URL'));
    await tester.pumpAndSettle();
    await tester.enterText(_field('Application URL'), _clipboard!);
    await tester.pumpAndSettle();

    expect(_text(tester, 'Application URL'), 'https://example.com/m15/md');
    expect(_text(tester, 'Role title'), 'Backend Eng');
  }, variant: android);

  testWidgets('BUG-705: typed text that is not the clipboard is left alone', (
    tester,
  ) async {
    _mockClipboard(tester);
    await _pumpJobs(tester);
    await _openTrack(tester);
    _clipboard = '[Backend Eng](https://example.com/m15/md)';

    await tester.tap(_field('Role title'));
    await tester.pumpAndSettle();
    await tester.enterText(_field('Role title'), 'Senior https://x.dev/1');
    await tester.pumpAndSettle();

    expect(_text(tester, 'Role title'), 'Senior https://x.dev/1');
    expect(_text(tester, 'Application URL'), isEmpty);
  }, variant: android);

  testWidgets('BUG-706: lowering the keyboard closes the company list, and a '
      'failed Save shows its message above the list', (tester) async {
    _mockClipboard(tester);
    await _pumpJobs(tester, applications: [_globex()]);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await _openTrack(tester);
    expect(find.byType(SuggestionList<JobCompany>), findsOneWidget);

    // Back on Android: the keyboard goes, the field keeps its focus.
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    expect(_hasFocus(tester, 'Company'), isTrue);
    expect(find.byType(SuggestionList<JobCompany>), findsNothing);

    // Up again (the field tapped): the list comes back.
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(find.byType(SuggestionList<JobCompany>), findsOneWidget);

    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    // Save from another field, so the failed Save hands focus back to
    // Company and its list opens again.
    await tester.tap(_field('Role title'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final message = find.text('A company is required');
    expect(message, findsOneWidget);
    final list = find.byType(SuggestionList<JobCompany>);
    expect(list, findsOneWidget);
    expect(
      tester.getRect(list).top,
      greaterThanOrEqualTo(tester.getRect(message).bottom),
    );
  }, variant: android);

  testWidgets('BUG-707: the draft banner keeps its message readable at text '
      'scale 2 on a phone', (tester) async {
    _mockClipboard(tester);
    await _pumpJobs(
      tester,
      textScale: 2,
      draft: JobsTrackDraft(
        company: 'Tesla',
        title: 'SWE Intern',
        savedAt: utcNow(),
      ),
    );
    await _openTrack(tester);
    expect(tester.takeException(), isNull);
    final message = find.text('Picked up where you left off');
    expect(tester.getSize(message).width, greaterThan(150));
    expect(find.text('Start over'), findsOneWidget);
  }, variant: android);

  testWidgets('BUG-708: with the keyboard up in landscape the name prompt '
      'shows its field', (tester) async {
    await loadRealFonts(tester);
    tester.view.physicalSize = _landscape;
    tester.view.devicePixelRatio = 1.0;
    tester.view.viewInsets = const FakeViewPadding(bottom: 235);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: VoyagerTheme.dark(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showPromptNameDialog(
              context,
              title: 'Rename stage',
              initial: 'Applied',
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final field = tester.getRect(find.byType(EditableText));
    expect(field.top, greaterThanOrEqualTo(0));
    expect(field.bottom, lessThanOrEqualTo(_landscape.height - 235));
    expect(find.text('OK'), findsOneWidget);
  }, variant: android);

  testWidgets('BUG-708: Manage jobs under its Rename prompt does not overflow '
      'with the keyboard up in landscape', (tester) async {
    await _pumpJobs(tester, size: _landscape);
    await tester.tap(find.byTooltip('Manage stages, categories and seasons'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Rename').first);
    await tester.pumpAndSettle();
    // The Jobs page itself also runs out of room above a landscape keyboard;
    // only the Manage dialog's own layout is under test here.
    final manageErrors = <String>[];
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      final text = details.toString();
      if (text.contains('jobs_manage_sheet.dart')) manageErrors.add(text);
    };
    tester.view.viewInsets = const FakeViewPadding(bottom: 235);
    await tester.pumpAndSettle();
    FlutterError.onError = previous;
    expect(manageErrors, isEmpty);
    expect(find.text('Rename stage'), findsOneWidget);
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  }, variant: android);

  testWidgets('BUG-717: the Jobs page scrolls rather than overflows under a '
      'landscape keyboard, and its search field keeps focus', (tester) async {
    await _pumpJobs(tester, size: _landscape);
    final search = find.byType(TextField).first;
    await tester.showKeyboard(search);
    tester.view.viewInsets = const FakeViewPadding(bottom: 235);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      tester.widget<TextField>(search).focusNode?.hasFocus ??
          tester
              .state<EditableTextState>(
                find.descendant(
                  of: search,
                  matching: find.byType(EditableText),
                ),
              )
              .widget
              .focusNode
              .hasFocus,
      isTrue,
    );
    final field = tester.getRect(search);
    expect(field.top, greaterThanOrEqualTo(0));
    expect(field.bottom, lessThanOrEqualTo(_landscape.height - 235));
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }, variant: android);

  testWidgets('BUG-718: Manage jobs in landscape shows several stages, and '
      'its own keyboard does not overflow it', (tester) async {
    await _pumpJobs(tester, size: _landscape);
    tester.view.padding = const FakeViewPadding(top: 40); // the OnePlus 12R's
    await tester.tap(find.byTooltip('Manage stages, categories and seasons'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final dialogSurface = find
        .descendant(of: find.byType(Dialog), matching: find.byType(Material))
        .first;
    // Clear of the status bar.
    expect(tester.getRect(dialogSurface).top, greaterThanOrEqualTo(40 + 8));
    // The tabs share the title's row.
    expect(
      tester.getCenter(find.text('Stages')).dy,
      closeTo(tester.getCenter(find.text('Manage jobs')).dy, 4),
    );
    // More than one and a half stage rows (under one before the fix), under
    // the status bar.
    expect(
      tester.getSize(find.byType(ReorderableListView)).height,
      greaterThan(
        1.5 *
            tester
                .getSize(
                  find
                      .descendant(
                        of: find.byType(ReorderableListView),
                        matching: find.byType(ListTile),
                      )
                      .first,
                )
                .height,
      ),
    );

    await tester.tap(find.text('Categories'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New category'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText).last, 'Big tech');
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Big tech'));
    await tester.pumpAndSettle();
    final filter = find.widgetWithText(TextField, 'Search companies to add…');
    await tester.tap(filter);
    await tester.pump();
    // Risen over frames as on a phone: the field is revealed as the dialog's
    // inset animation follows (a keyboard appearing at once outruns it).
    for (var i = 1; i <= 15; i++) {
      tester.view.viewInsets = FakeViewPadding(bottom: 235.0 * i / 15);
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final field = tester.getRect(filter);
    expect(field.top, greaterThanOrEqualTo(0));
    expect(field.bottom, lessThanOrEqualTo(_landscape.height - 235));
    // With the keyboard up the status bar margin goes: the dialog has about
    // 126 dp, and with the margin the field was clipped on the phone.
    expect(tester.getRect(dialogSurface).top, lessThan(40));
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
  }, variant: android);
}
