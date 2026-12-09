// Mobile fix pass BUG-612 to BUG-623 (OnePlus 12R audit M9 and the BUG-601
// fix pass): Search and its dialogs on a phone, Gaia in Search, the Gaia
// page's search box, the shell's bar and rail, and an event's unsaved edits
// across process death.

import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/constants/calendar_constants.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/utils/ids.dart';
import 'package:voyager/core/widgets/mood_gradient_slider.dart';
import 'package:voyager/data/database/app_database.dart';
import 'package:voyager/data/remote/firebase_auth_repository.dart';
import 'package:voyager/data/remote/in_memory_sync.dart';
import 'package:voyager/data/repositories/drift_repositories.dart';
import 'package:voyager/domain/models/calendar_models.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/domain/models/journal_models.dart';
import 'package:voyager/domain/models/settings_models.dart';
import 'package:voyager/features/calendar/calendar_edit_draft.dart';
import 'package:voyager/features/calendar/calendar_event_panel.dart';
import 'package:voyager/features/gaia/page/gaia_page.dart';
import 'package:voyager/features/search/search_page.dart';
import 'package:voyager/features/shell/app_shell.dart';
import 'package:voyager/features/shell/shell_bottom_nav.dart';
import 'package:voyager/features/shell/shell_destinations.dart';

import 'fakes/fake_weather_api_client.dart';
import 'narrow_window_harness.dart';

const _phone = Size(361, 794);
const _journalId = 'qa-journal';
const _body = 'common word right here and more';

final android = TargetPlatformVariant.only(TargetPlatform.android);

/// The Search page at [size] with one entry, "Bulk 299", and a Gaia chat whose
/// messages hold "zebragaia".
Future<(AppDatabase, ProviderContainer)> _pumpSearch(
  WidgetTester tester, {
  Size size = _phone,
  double textScale = 1,
}) async {
  await loadRealFonts(tester);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final db = AppDatabase.inMemory();
  final now = DateTime.now().toUtc();
  final journals = DriftJournalRepository(db);
  await journals.upsertJournal(
    Journal(
      id: _journalId,
      name: 'Search QA',
      colorValue: 0xFF3366FF,
      createdAt: now,
      updatedAt: now,
    ),
  );
  final date = DateTime(2025, 6, 12, 22, 15).toUtc();
  await journals.upsertEntry(
    JournalEntry(
      id: 'bulk-299',
      journalId: _journalId,
      title: 'Bulk 299',
      body: _body,
      entryDate: date,
      timestamp: date,
      createdAt: now,
      updatedAt: now,
    ),
  );
  final gaia = DriftGaiaRepository(db);
  final chat = GaiaChat(
    id: 'gaia-chat',
    createdAt: now,
    updatedAt: now,
    version: 1,
    title: 'Striped chat',
    lastMessageAt: now,
  );
  await gaia.upsertChat(chat);
  await gaia.upsertMessage(
    GaiaMessage(
      id: 'gaia-m0',
      createdAt: now,
      updatedAt: now,
      version: 1,
      chatId: chat.id,
      seq: 0,
      role: GaiaMessageRole.user,
      parts: const [GaiaTextPart('tell me about zebragaia stripes')],
      status: GaiaMessageStatus.complete,
    ),
  );
  final container = ProviderContainer(
    overrides: [
      databaseProvider.overrideWithValue(db),
      syncRepositoryProvider.overrideWithValue(InMemorySyncRepository()),
      weatherApiClientProvider.overrideWithValue(FakeWeatherApiClient()),
      // For a Gaia chat opened from the results.
      authRepositoryProvider.overrideWithValue(InMemoryAuthRepository()),
    ],
  );
  addTearDown(() async {
    container.dispose();
    await db.close();
  });
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: VoyagerTheme.forMode(AppThemeMode.dark),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: const Scaffold(body: SearchPage()),
      ),
    ),
  );
  await settle(tester);
  return (db, container);
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 5));
}

Finder get _query => find.byType(EditableText).first;

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(_query, text);
  await settle(tester);
}

Future<void> _openBulk(WidgetTester tester) async {
  await _type(tester, 'commonword');
  await _type(tester, 'common');
  await tester.tap(find.text('Bulk 299'));
  await settle(tester);
  await settle(tester);
}

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  for (final (name, size, scale) in [
    ('361 dp', _phone, 1.0),
    ('360×640', const Size(360, 640), 1.0),
    ('text at 2.0', _phone, 2.0),
  ]) {
    testWidgets('BUG-612/617: the entry dialog fits a phone: $name', (
      tester,
    ) async {
      late double slider;
      final overflows = await collectOverflows(() async {
        await _pumpSearch(tester, size: size, textScale: scale);
        await _openBulk(tester);
        slider = tester.getSize(find.byType(MoodGradientSlider)).width;
        await _unmount(tester);
      });
      expect(overflows, isEmpty);
      expect(slider, greaterThan(150));
    }, variant: android);
  }

  testWidgets('BUG-613: in landscape the field being typed in stays in view', (
    tester,
  ) async {
    // The OnePlus 12R's: Gboard and the status bar, in dp.
    const keyboard = 217.0;
    const statusBar = 40.0;
    final overflows = await collectOverflows(() async {
      await _pumpSearch(tester, size: const Size(794, 361));
      tester.view.padding = const FakeViewPadding(top: statusBar);
      tester.view.viewPadding = const FakeViewPadding(top: statusBar);
      await _openBulk(tester);
      final body = find.byWidgetPredicate(
        (w) => w is EditableText && w.controller.text == _body,
      );
      await tester.tap(body);
      await settle(tester);
      tester.view.viewInsets = const FakeViewPadding(bottom: keyboard);
      await settle(tester);
      await settle(tester);
      // The caret is inside the part of the dialog's content that shows.
      final editable = tester.state<EditableTextState>(body).renderEditable;
      final caret = MatrixUtils.transformRect(
        editable.getTransformTo(null),
        editable.getLocalRectForCaret(editable.selection!.extent),
      );
      final shown = tester.getRect(
        find.ancestor(of: body, matching: find.byType(Scrollable)).first,
      );
      expect(shown.contains(caret.center), isTrue, reason: '$caret in $shown');
      expect(caret.bottom, lessThan(361 - keyboard));
      expect(find.text('Save'), findsOneWidget);
      await _unmount(tester);
    });
    expect(overflows, isEmpty);
  }, variant: android);

  testWidgets('BUG-615: /gaia searches Gaia chat messages', (tester) async {
    await _pumpSearch(tester);
    await _type(tester, '/gaia zebragaia');
    expect(find.text('Gaia chats'), findsOneWidget);
    expect(find.text('Striped chat'), findsOneWidget);
    expect(find.text('Bulk 299'), findsNothing);
    await _type(tester, 'nothinglikethis');
    expect(find.textContaining('No Gaia messages match'), findsOneWidget);
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-615: back from a Gaia result, a put-away keyboard stays '
      'away', (tester) async {
    await _pumpSearch(tester);
    await _type(tester, '/gaia zebragaia');
    tester.view.viewInsets = FakeViewPadding.zero;
    await settle(tester);
    await tester.tap(find.text('Striped chat'));
    await settle(tester);
    tester.state<NavigatorState>(find.byType(Navigator).last).pop();
    await settle(tester);
    await settle(tester);
    expect(tester.widget<EditableText>(_query).focusNode.hasFocus, isFalse);
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-616: the query field asks for the search key', (
    tester,
  ) async {
    await _pumpSearch(tester);
    expect(
      tester.widget<EditableText>(_query).textInputAction,
      TextInputAction.search,
    );
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-617: at font 2.0 a result\'s date sits under its snippet', (
    tester,
  ) async {
    await _pumpSearch(tester, textScale: 2);
    await _type(tester, 'common');
    // Beside the snippet it took the right half of the row.
    final date = tester.getRect(find.text('Jun 12, 2025'));
    expect(date.left, lessThan(_phone.width / 4));
    expect(
      date.top,
      greaterThan(tester.getBottomLeft(find.text('Bulk 299')).dy),
    );
    await _unmount(tester);
  }, variant: android);

  for (final keyboardUp in [false, true]) {
    testWidgets(
      keyboardUp
          ? 'BUG-618: a keyboard that was up comes back after a result'
          : 'BUG-618: a keyboard put away stays away after a result',
      (tester) async {
        await _pumpSearch(tester);
        await _type(tester, 'common');
        tester.view.viewInsets = FakeViewPadding(bottom: keyboardUp ? 300 : 0);
        await settle(tester);
        await tester.tap(find.text('Bulk 299'));
        await settle(tester);
        await tester.tap(find.text('Cancel'));
        await settle(tester);
        await settle(tester);
        expect(
          tester.widget<EditableText>(_query).focusNode.hasFocus,
          keyboardUp,
        );
        await _unmount(tester);
      },
      variant: android,
    );
  }

  testWidgets('BUG-620: the dream scope\'s hint fits at 361 dp', (
    tester,
  ) async {
    await _pumpSearch(tester);
    await _type(tester, '/dream');
    final hint = tester.renderObject<RenderParagraph>(
      find.text('Search dreams or #tag'),
    );
    expect(hint.didExceedMaxLines, isFalse);
    expect(
      tester.getBottomLeft(find.text('Dream journals')).dy,
      lessThan(tester.getTopLeft(find.text('Search dreams or #tag')).dy),
    );
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-621: a long query is cut in the empty state', (
    tester,
  ) async {
    await _pumpSearch(tester);
    await _type(tester, 'zq' * 2500);
    final message = tester.widget<Text>(
      find.textContaining('No entries match'),
    );
    expect(message.data!.length, lessThan(80));
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-619: the Gaia page\'s search box takes the width', (
    tester,
  ) async {
    await loadRealFonts(tester);
    tester.view.physicalSize = const Size(361, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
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
    final box = find.ancestor(
      of: find.text('Search chats'),
      matching: find.byType(TextField),
    );
    expect(tester.getSize(box).width, greaterThan(300));
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-753: the Gaia page builds only the chats in view', (
    tester,
  ) async {
    await loadRealFonts(tester);
    tester.view.physicalSize = _phone;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    final gaia = DriftGaiaRepository(db);
    final now = DateTime.now().toUtc();
    for (var i = 0; i < 300; i++) {
      final at = now.subtract(Duration(minutes: i));
      await gaia.upsertChat(
        GaiaChat(
          id: 'chat-$i',
          createdAt: at,
          updatedAt: at,
          version: 1,
          title: 'QA chat $i',
          lastMessageAt: at,
        ),
      );
    }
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
    // All 300 rows were built (and rebuilt on every key typed into the
    // search), which on the phone ran past Android's 5 s for a key.
    expect(find.text('QA chat 0'), findsOneWidget);
    expect(find.byTooltip('Archive').evaluate().length, lessThan(40));
    final search = find.ancestor(
      of: find.text('Search chats'),
      matching: find.byType(TextField),
    );
    await tester.enterText(search, 'QA chat 2');
    await settle(tester);
    expect(
      find.byWidgetPredicate((w) => w is Text && w.data == 'QA chat 2'),
      findsOneWidget,
    );
    expect(find.text('QA chat 1'), findsNothing);
    expect(find.byTooltip('Archive').evaluate().length, lessThan(40));
    await _unmount(tester);
  }, variant: android);

  testWidgets('BUG-614: a tap under a bar item, by its label, still counts', (
    tester,
  ) async {
    tester.view.physicalSize = _phone;
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(bottom: 16);
    tester.view.viewPadding = const FakeViewPadding(bottom: 16);
    addTearDown(tester.view.reset);
    final picked = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          bottomNavigationBar: ShellBottomNav(
            selectedIndex: 0,
            accent: Colors.blue,
            onDestinationSelected: picked.add,
            orderedDestinations: getVisibleDestinations(const AppSettings()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final second = getVisibleDestinations(const AppSettings())[1];
    final label = tester.getCenter(find.text(second.dest.label));
    // Below the 56 dp item: its margin and the inset under it.
    for (final dy in [_phone.height - 14, _phone.height - 4]) {
      await tester.tapAt(Offset(label.dx, dy));
      await tester.pumpAndSettle();
    }
    expect(picked, [second.originalIndex, second.originalIndex]);
  });

  testWidgets('BUG-622: the rail fits landscape at font scale 2.0', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(794, 361);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    final overflows = await collectOverflows(() async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            authRepositoryProvider.overrideWithValue(InMemoryAuthRepository()),
            syncRepositoryProvider.overrideWithValue(InMemorySyncRepository()),
            weatherApiClientProvider.overrideWithValue(FakeWeatherApiClient()),
            settingsProvider.overrideWith(_AllPages.new),
          ],
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: AppShell(child: _FakeNavigationShell()),
          ),
        ),
      );
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });
    expect(overflows, isEmpty);
  }, variant: android);

  testWidgets(
    'BUG-623: unsaved edits to an event survive the process, and go on Cancel',
    (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final dir = Directory.systemTemp.createTempSync('bug623');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/calendar_edit_draft.json');
      final start = DateTime(2026, 12, 3, 9);
      final event = CalendarEvent(
        id: 'ev',
        createdAt: utcNow(),
        updatedAt: DateTime.utc(2026, 12, 1),
        calendarId: legacyCalendarId,
        title: 'Original',
        start: start,
        end: start.add(const Duration(hours: 1)),
        isFullDay: false,
      );

      /// A fresh process: a new container that reads the file back.
      Future<ProviderContainer> launch() async {
        final db = AppDatabase.inMemory();
        addTearDown(db.close);
        final container = ProviderContainer(
          overrides: [
            databaseProvider.overrideWithValue(db),
            // Made on first read, in the real-time zone that reads it.
            calendarEditDraftFileProvider.overrideWith((ref) async => file),
          ],
        );
        addTearDown(container.dispose);
        // Read from disk first: the widget test can't kill the old panel
        // without disposing it, which clears the draft.
        await tester.runAsync(() => loadCalendarEditDraft(container));
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              home: Scaffold(
                body: CalendarEventPanel(
                  key: UniqueKey(),
                  event: event,
                  initialDate: start,
                  calendars: const [],
                  initialCalendarId: legacyCalendarId,
                  onSave: (_) {},
                  onCancel: () {},
                ),
              ),
            ),
          ),
        );
        await settle(tester);
        return container;
      }

      Finder title() => find.byType(EditableText).first;

      await launch();
      await tester.enterText(title(), 'Edited title');
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      expect(file.existsSync(), isTrue);
      // Back in front, or no frame is drawn.
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }

      // The next launch, a fresh container, shows the edit.
      final second = await launch();
      expect(
        tester.widget<EditableText>(title()).controller.text,
        'Edited title',
      );

      // Cancel drops it for good.
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(second.read(calendarEditDraftProvider), isNull);
      expect(file.existsSync(), isFalse);
      await launch();
      expect(tester.widget<EditableText>(title()).controller.text, 'Original');
    },
    variant: android,
  );
}

class _FakeNavigationShell extends Fake implements StatefulNavigationShell {
  @override
  Key? get key => null;

  @override
  int get currentIndex => 0;

  @override
  void goBranch(int index, {bool initialLocation = false}) {}

  @override
  StatefulElement createElement() => StatefulElement(this);

  @override
  State<StatefulNavigationShell> createState() => _FakeNavigationShellState();

  @override
  String toString({DiagnosticLevel minLevel = DiagnosticLevel.info}) =>
      '_FakeNavigationShell';
}

class _FakeNavigationShellState extends State<StatefulNavigationShell> {
  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// Every destination in the rail: the longest list it lays out.
class _AllPages extends SettingsNotifier {
  @override
  Future<AppSettings> build() async => AppSettings(
    navPageOrder: shellDestinations.map((d) => d.path).toList(),
    hiddenNavPages: const [],
  );
}
