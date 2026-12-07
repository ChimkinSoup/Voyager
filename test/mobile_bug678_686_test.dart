// Mobile fix pass BUG-678 to BUG-686 (OnePlus 12R audit M13): LeetCode's
// scratch pad, cheat sheet, page and deck at a large font, the landscape study
// card, and the Track form on a phone.

import 'dart:async';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/session_resume/session_checkpoint_store.dart';
import 'package:voyager/core/session_resume/session_resume_toast.dart';
import 'package:voyager/core/sync/remote_sync_service.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/widgets/glass_button.dart';
import 'package:voyager/core/widgets/selector_pill.dart';
import 'package:voyager/data/database/app_database.dart';
import 'package:voyager/data/remote/in_memory_sync.dart';
import 'package:voyager/domain/models/enums.dart';
import 'package:voyager/domain/models/leetcode_models.dart';
import 'package:voyager/domain/models/settings_models.dart';
import 'package:voyager/domain/repositories/repositories.dart';
import 'package:voyager/features/leetcode/leetcode_cheat_sheet.dart';
import 'package:voyager/features/leetcode/leetcode_code_controller.dart';
import 'package:voyager/features/leetcode/leetcode_code_field.dart';
import 'package:voyager/features/leetcode/leetcode_difficulty_chip.dart';
import 'package:voyager/features/leetcode/leetcode_flashcard.dart';
import 'package:voyager/features/leetcode/leetcode_page.dart';
import 'package:voyager/features/leetcode/leetcode_review_deck.dart';
import 'package:voyager/features/leetcode/leetcode_scratch_pad.dart';
import 'package:voyager/features/leetcode/leetcode_session_page.dart';
import 'package:voyager/features/leetcode/leetcode_track_draft_store.dart';
import 'package:voyager/features/leetcode/leetcode_track_modal.dart';

import 'fakes/fake_weather_api_client.dart';
import 'fakes/input_order_random.dart';
import 'narrow_window_harness.dart';

final android = TargetPlatformVariant.only(TargetPlatform.android);

final _now = DateTime.utc(2026, 12, 4, 12);

LeetCodeProblem _problem(String id, String title, {String? code}) =>
    LeetCodeProblem(
      id: id,
      createdAt: _now,
      updatedAt: _now,
      title: title,
      questionFrontendId: id,
      difficulty: LeetCodeDifficulty.easy,
      description: 'Seed description $id',
      tags: const ['array', 'hash-table'],
      solutions: [LeetCodeSolution(algorithm: 'An approach', code: code ?? '')],
      solvedAt: _now,
    );

class _FixedSettings extends SettingsNotifier {
  _FixedSettings(this.settings);

  final AppSettings settings;

  @override
  Future<AppSettings> build() async => settings;
}

class _StubLeetCodeRepository implements LeetCodeRepository {
  _StubLeetCodeRepository(this.problems);

  final List<LeetCodeProblem> problems;

  @override
  Future<List<LeetCodeProblem>> listProblems({
    bool includeDeleted = false,
  }) async => problems;

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoopRemoteSync implements RemoteSyncService {
  @override
  noSuchMethod(Invocation invocation) => null;
}

void _phone(WidgetTester tester, [Size size = const Size(361, 794)]) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void _textScale(WidgetTester tester, double scale) {
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

/// A Study session pushed over a blank page, scratch pad on.
Future<void> _openSession(WidgetTester tester, Size size) async {
  await loadRealFonts(tester);
  _phone(tester, size);
  final navigator = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        leetCodeRepositoryProvider.overrideWithValue(
          _StubLeetCodeRepository([_problem('1', 'Two Sum')]),
        ),
        remoteSyncServiceProvider.overrideWithValue(_NoopRemoteSync()),
        sessionCheckpointStoreProvider.overrideWithValue(
          MemorySessionCheckpointStore(),
        ),
        settingsProvider.overrideWith(
          () => _FixedSettings(
            const AppSettings(leetCodeEnableScratchCode: true),
          ),
        ),
        noSessionShuffle,
      ],
      child: MaterialApp(
        navigatorKey: navigator,
        theme: VoyagerTheme.forMode(AppThemeMode.dark),
        home: const Scaffold(body: Text('Deck')),
      ),
    ),
  );
  unawaited(
    navigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const LeetCodeSessionPage(problemIds: {'1'}),
      ),
    ),
  );
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

/// The scratch pad's fullscreen editor on a phone, opened from a button.
Future<LeetCodeCodeController> _openScratchEditor(
  WidgetTester tester, {
  String text = 'class Solution:\n    pass',
  String? solution,
  VoidCallback? onClear,
}) async {
  await loadRealFonts(tester);
  _phone(tester);
  final controller = LeetCodeCodeController(text: text);
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        settingsProvider.overrideWith(
          () => _FixedSettings(const AppSettings()),
        ),
      ],
      child: MaterialApp(
        theme: VoyagerTheme.forMode(AppThemeMode.dark),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => openLeetCodeScratchOverlay(
                  context,
                  problem: _problem('1', 'Two Sum', code: solution),
                  controller: controller,
                  anchorRect: const Rect.fromLTWH(20, 400, 320, 120),
                  language: 'python',
                  onCodeChanged: (_) {},
                  onLanguageChanged: (_) {},
                  onClear: onClear ?? () {},
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return controller;
}

/// A phone-sized page with a button that opens a new Track sheet.
Future<void> _openTrackSheet(WidgetTester tester) async {
  await loadRealFonts(tester);
  _phone(tester);
  tester.view.padding = const FakeViewPadding(top: 45);
  final db = AppDatabase.inMemory();
  addTearDown(db.close);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        syncRepositoryProvider.overrideWithValue(InMemorySyncRepository()),
        remoteSyncServiceProvider.overrideWithValue(_NoopRemoteSync()),
        leetCodeTrackDraftStoreProvider.overrideWithValue(
          MemoryLeetCodeTrackDraftStore(),
        ),
        settingsProvider.overrideWith(
          () => _FixedSettings(const AppSettings()),
        ),
      ],
      child: MaterialApp(
        theme: VoyagerTheme.forMode(AppThemeMode.dark),
        home: Scaffold(
          body: Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () => showLeetCodeTrackModal(context, ref),
              child: const Text('track'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('track'));
  await tester.pumpAndSettle();
}

List<Override> _pageOverrides(AppDatabase db) => [
  databaseProvider.overrideWithValue(db),
  syncRepositoryProvider.overrideWithValue(InMemorySyncRepository()),
  weatherApiClientProvider.overrideWithValue(FakeWeatherApiClient()),
  leetCodeRepositoryProvider.overrideWithValue(
    _StubLeetCodeRepository([
      _problem('106', 'Valid Palindrome'),
      _problem('112', 'M13 seed 12'),
      LeetCodeProblem(
        id: '113',
        createdAt: _now,
        updatedAt: _now,
        title:
            'M13 long 長い名前 🚀 abcdefghij abcdefghijabcdefghijabcdefghij '
            'abcdefghijabcdefghij',
        questionFrontendId: '113',
        difficulty: LeetCodeDifficulty.medium,
        tags: const ['array'],
        solvedAt: _now,
      ),
    ]),
  ),
  settingsProvider.overrideWith(() => _FixedSettings(const AppSettings())),
];

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  testWidgets('BUG-678: the scratch pad shows under the card on a phone', (
    tester,
  ) async {
    await _openSession(tester, const Size(361, 700));
    expect(find.text('Expand').hitTestable(), findsOneWidget);
    expect(tester.getRect(find.text('Expand')).bottom, lessThan(700));
  }, variant: android);

  testWidgets('BUG-678: a short session area keeps the card full height', (
    tester,
  ) async {
    await _openSession(tester, const Size(640, 361));
    final card = tester.getRect(find.byType(LeetCodeFlashcard));
    final grading = tester.getRect(find.text('Good'));
    // Nothing between the card and the grading row but the gap.
    expect(grading.top - card.bottom, lessThan(80));
  }, variant: android);

  testWidgets('BUG-679: the expanded editor\'s buttons are 48 dp and on '
      'screen', (tester) async {
    await _openScratchEditor(tester);
    expect(tester.takeException(), isNull);
    final buttons = find.byType(GlassButton);
    expect(buttons.evaluate().length, 7);
    for (var i = 0; i < 7; i++) {
      final rect = tester.getRect(buttons.at(i));
      // The overlay's open transform leaves a hair under 48.
      expect(rect.height, greaterThanOrEqualTo(47.9));
      expect(rect.width, greaterThanOrEqualTo(47.9));
      expect(rect.right, lessThanOrEqualTo(361));
    }
    // Sized to their labels, so they share rows rather than each taking one.
    expect(
      tester.getCenter(find.text('Copy')).dy,
      tester.getCenter(find.text('Open')).dy,
    );
  }, variant: android);

  testWidgets('BUG-680: Compare stacks its panes on a phone and a long line '
      'scrolls sideways', (tester) async {
    const long = 'def solve(self, nums: List[int], target: int) -> int:';
    await _openScratchEditor(tester, text: long, solution: 'print(12)');
    await tester.tap(find.text('Compare'));
    await tester.pumpAndSettle();
    final mine = tester.getRect(find.text('Your scratch'));
    final saved = tester.getRect(find.text('Saved solution'));
    expect(saved.top, greaterThan(mine.bottom));
    final before = tester.getRect(find.text(long)).left;
    await tester.drag(find.text(long), const Offset(-200, 0));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text(long)).left, lessThan(before - 100));
  }, variant: android);

  testWidgets('BUG-681: Clear offers an Undo that puts the code back', (
    tester,
  ) async {
    late LeetCodeCodeController controller;
    controller = await _openScratchEditor(
      tester,
      text: 'x = 1',
      onClear: () => controller.fullText = 'class Solution:',
    );
    await tester.tap(find.text('Clear'));
    await tester.pump();
    expect(controller.fullText, 'class Solution:');
    expect(find.text('Scratch pad cleared'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(controller.fullText, 'x = 1');
  }, variant: android);

  testWidgets('BUG-682: the cheat sheet header keeps Edit and Close on a '
      'phone', (tester) async {
    await loadRealFonts(tester);
    _phone(tester);
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: _pageOverrides(db),
        child: MaterialApp(
          theme: VoyagerTheme.forMode(AppThemeMode.dark),
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () => openLeetCodeCheatSheet(context, ref),
                child: const Text('open sheet'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open sheet'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final tip in ['Add and change entries', 'Close the cheat sheet']) {
      final rect = tester.getRect(find.byTooltip(tip));
      expect(rect.right, lessThanOrEqualTo(361), reason: tip);
    }
    expect(
      tester.getRect(find.text('Search every tab')).right,
      lessThanOrEqualTo(361),
    );
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    expect(find.text('Done'), findsOneWidget);
  }, variant: android);

  testWidgets('BUG-683: at the normal font the page switch keeps its size', (
    tester,
  ) async {
    await loadRealFonts(tester);
    _phone(tester);
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: _pageOverrides(db),
        child: MaterialApp(
          theme: VoyagerTheme.forMode(AppThemeMode.dark),
          home: const LeetCodePage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final label = find.text('Review Deck');
    // Drawn at its laid-out size: no FittedBox scaling it down.
    expect(
      tester.getRect(label).height,
      moreOrLessEquals(tester.getSize(label).height, epsilon: 0.01),
    );
  }, variant: android);

  for (final scale in [1.3, 2.0]) {
    testWidgets('BUG-683: the LeetCode page header and deck fit at text scale '
        '$scale', (tester) async {
      await loadRealFonts(tester);
      _phone(tester);
      _textScale(tester, scale);
      final db = AppDatabase.inMemory();
      addTearDown(db.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: _pageOverrides(db),
          child: MaterialApp(
            theme: VoyagerTheme.forMode(AppThemeMode.dark),
            home: const LeetCodePage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Review Deck'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(LeetCodeReviewDeck), findsOneWidget);
      // The tags strip at the foot of a tile holds its chip whole.
      final chip = find.text('#array').first;
      final strip = find
          .ancestor(of: chip, matching: find.byType(SizedBox))
          .first;
      expect(
        tester.getSize(chip).height,
        lessThanOrEqualTo(tester.getSize(strip).height),
      );
      expect(
        tester
            .getRect(find.byTooltip('What Study and Cram show on the card'))
            .right,
        lessThanOrEqualTo(361),
      );
      // Titles break between words, not inside one.
      final title = find.text('Valid Palindrome');
      await tester.scrollUntilVisible(
        title,
        200,
        scrollable: find.descendant(
          of: find.byType(GridView),
          matching: find.byType(Scrollable),
        ),
      );
      final paragraph = tester.renderObject<RenderParagraph>(title);
      final palindrome = TextPainter(
        text: TextSpan(text: 'Palindrome', style: paragraph.text.style),
        textDirection: TextDirection.ltr,
        textScaler: paragraph.textScaler,
      )..layout();
      expect(palindrome.width, lessThanOrEqualTo(paragraph.size.width));
      palindrome.dispose();
    }, variant: android);
  }

  for (final scale in [1.0, 2.0]) {
    testWidgets('BUG-683: the resume toast keeps whole words at text scale '
        '$scale', (tester) async {
      await loadRealFonts(tester);
      _phone(tester);
      _textScale(tester, scale);
      await tester.pumpWidget(
        MaterialApp(
          theme: VoyagerTheme.forMode(AppThemeMode.dark),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => showSessionResumeToast(
                    context,
                    remaining: 19,
                    onStartOver: () {},
                  ),
                  child: const Text('show'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('show'));
      await tester.pump(const Duration(milliseconds: 400));
      final message = find.textContaining('Resuming');
      final paragraph = tester.renderObject<RenderParagraph>(message);
      for (final word in ['Resuming', 'previous', 'session']) {
        final painter = TextPainter(
          text: TextSpan(text: word, style: paragraph.text.style),
          textDirection: TextDirection.ltr,
          textScaler: paragraph.textScaler,
        )..layout();
        expect(painter.width, lessThanOrEqualTo(paragraph.size.width));
        painter.dispose();
      }
      final button = tester.getRect(find.text('Start over'));
      final text = tester.getRect(message);
      if (scale == 1.0) {
        // Still beside the message when it fits.
        expect(button.left, greaterThan(text.right));
      } else {
        expect(button.top, greaterThanOrEqualTo(text.bottom));
      }
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
    }, variant: android);
  }

  testWidgets('BUG-684: a short card scrolls as one, so its title can be '
      'read whole', (tester) async {
    await loadRealFonts(tester);
    _phone(tester, const Size(700, 361));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsProvider.overrideWith(
            () => _FixedSettings(const AppSettings()),
          ),
        ],
        child: MaterialApp(
          theme: VoyagerTheme.forMode(AppThemeMode.dark),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 600,
                height: 156,
                child: LeetCodeFlashcard(
                  problem: _problem('112', 'M13 seed 12'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // The chip, title and tags share one scroll view.
    final scroll = find.ancestor(
      of: find.byType(LeetCodeDifficultyChip),
      matching: find.byType(Scrollable),
    );
    expect(scroll, findsOneWidget);
    expect(
      find.descendant(of: scroll, matching: find.text('112 M13 seed 12')),
      findsOneWidget,
    );
    await tester.drag(scroll, const Offset(0, -40));
    await tester.pumpAndSettle();
    final title = tester.getRect(find.text('112 M13 seed 12'));
    final viewport = tester.getRect(scroll);
    expect(title.top, greaterThanOrEqualTo(viewport.top));
    expect(title.bottom, lessThanOrEqualTo(viewport.bottom));
  }, variant: android);

  testWidgets('BUG-685: Save with no name scrolls to the name and raises the '
      'keyboard', (tester) async {
    await _openTrackSheet(tester);
    final save = find.text('Save');
    await tester.scrollUntilVisible(
      save,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('Problem name').hitTestable(), findsNothing);
    tester.testTextInput.log.clear();
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(
      find.text('A problem name is required').hitTestable(),
      findsOneWidget,
    );
    expect(
      tester.testTextInput.log.map((call) => call.method),
      contains('TextInput.show'),
    );
  }, variant: android);

  testWidgets('BUG-686: the language pills wrap clear of Strip on a phone', (
    tester,
  ) async {
    await loadRealFonts(tester);
    _phone(tester);
    final controller = LeetCodeCodeController(text: '');
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: VoyagerTheme.forMode(AppThemeMode.dark),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(20),
            child: LeetCodeCodeInput(
              controller: controller,
              language: 'python',
              onLanguageChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    final strip = tester.getRect(find.text('Strip'));
    final pills = find.byType(SelectorPill);
    expect(pills.evaluate().length, 8);
    for (var i = 0; i < 8; i++) {
      final pill = tester.getRect(pills.at(i));
      expect(pill.right, lessThanOrEqualTo(341));
      expect(pill.overlaps(strip), isFalse);
      expect(pill.width, lessThan(150));
    }
    expect(
      tester
          .getRect(
            find.ancestor(
              of: find.text('Strip'),
              matching: find.byType(GlassButton),
            ),
          )
          .width,
      lessThan(150),
    );
    for (final label in ['C++', 'javascript', 'typescript', 'C#']) {
      expect(find.text(label).hitTestable(), findsOneWidget, reason: label);
    }
  }, variant: android);
}
