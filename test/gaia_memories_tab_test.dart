import 'dart:async';

import 'package:flutter/gestures.dart'
    show PointerDeviceKind, PointerScrollEvent, kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAnimatedOpacity;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/features/gaia/companion/gaia_app.dart';
import 'package:voyager/features/gaia/companion/gaia_controller.dart';
import 'package:voyager/features/gaia/companion/gaia_settings_panel.dart';
import 'package:voyager/features/gaia/companion/gaia_spinner.dart';
import 'package:voyager/features/gaia/companion/gaia_window.dart';
import 'package:voyager/features/gaia/companion/settings/gaia_memories_tab.dart';
import 'package:voyager/features/gaia/gaia_pipe.dart';
import 'package:voyager/features/gaia/host/gaia_memories.dart';
import 'package:voyager/features/gaia/utility/gaia_utility.dart';

import 'fakes/gaia_fakes.dart';

/// The settings panel's Memories tab (GAIA_SETTINGS_HLD.md Phase 4): topics
/// browsed by breadcrumb and chips in one scroll, cards edited in place,
/// topic actions, drag, the inbox and Sort these, and the recall and inbox
/// chips opening it with no round trip to Voyager.
void main() {
  final at = DateTime.utc(2026, 11, 23);

  GaiaChat chat(String id, String title) => GaiaChat(
    id: id,
    title: title,
    createdAt: at,
    updatedAt: at,
    lastMessageAt: at,
    tier: GaiaTier.standard,
  );

  GaiaMemoryTopic topic(
    String id,
    String name, {
    String? parentId,
    String? projectId,
  }) => GaiaMemoryTopic(
    id: id,
    name: name,
    parentId: parentId,
    projectId: projectId,
    createdAt: at,
    updatedAt: at,
  );

  GaiaMemory memory(
    String id,
    String text, {
    GaiaMemoryStatus status = GaiaMemoryStatus.active,
    List<String> topicIds = const [],
    bool pinned = false,
    String? sourceChatId,
    List<String> tags = const [],
    GaiaSuggestedTopic? suggestedTopic,
  }) => GaiaMemory(
    id: id,
    createdAt: at,
    updatedAt: at,
    text: text,
    status: status,
    topicIds: topicIds,
    pinned: pinned,
    sourceChatId: sourceChatId,
    tags: tags,
    suggestedTopic: suggestedTopic,
  );

  late List<(String, Map<String, Object?>)> requests;
  late List<GaiaMemory> memories;
  late List<GaiaMemoryTopic> topics;
  late List<GaiaMergeSuggestion> merges;
  late List<GaiaPinSuggestion> pins;
  late List<GaiaMemorySuggestion> suggestions;
  late Set<String> left;

  /// Requests the main instance refuses, by method, with what it says.
  late Map<String, String> refuse;

  /// The `memories` answer waits for this, when set.
  Future<void>? memoriesHeld;
  late FakeGaiaPipe main;
  TestGesture? hovering;

  List<Map<String, Object?>> sent(String method) => [
    for (final (m, params) in requests)
      if (m == method) params,
  ];

  Future<GaiaController> pump(
    WidgetTester tester, {
    GaiaUtility? utility,
    GaiaSettings? settings,
  }) async {
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('window_manager'),
      (call) async => false,
    );
    requests = [];
    refuse = {};
    memoriesHeld = null;
    topics = [
      topic('t1', 'School'),
      topic('t2', 'CS246', parentId: 't1'),
      topic('t3', 'Food'),
      topic('tp', 'Trip', projectId: 'p1'),
    ];
    memories = [
      memory(
        'm1',
        'Assignment 3 is due Friday',
        topicIds: ['t2'],
        sourceChatId: 'c1',
        tags: ['school'],
      ),
      memory('m2', 'I like green tea', topicIds: ['t3'], pinned: true),
      memory('m3', 'I prefer metric units'),
      memory(
        'm4',
        'Old locker code 1234',
        status: GaiaMemoryStatus.archived,
        topicIds: ['t1'],
      ),
      memory(
        'm5',
        'I like naps',
        status: GaiaMemoryStatus.proposed,
        sourceChatId: 'c2',
      ),
      memory('m6', 'Pack sunscreen', topicIds: ['tp']),
    ];
    merges = [];
    pins = [];
    suggestions = [];
    left = {};
    late FakeGaiaPipe companion;
    main = FakeGaiaPipe.main()
      ..onLaunch = (end, _) {
        companion = end;
      }
      ..onRequest = (method, params) async {
        requests.add((method, params));
        if (refuse[method] case final why?) throw GaiaPipeException(why);
        switch (method) {
          case 'hello':
            return {
              'aborted': false,
              'accent': 0xFF7C9EFF,
              'deviceId': 'laptop',
              'settings': (settings ?? GaiaSettings.initial()).toJson(),
              'inbox': 120,
            };
          case 'chats':
            return [
              chat('c1', 'Parser').toJson(),
              chat('c2', 'Errands').toJson(),
            ];
          case 'messages':
          case 'drafts':
          case 'btws':
          case 'queue':
            return <Object?>[];
          case 'memories':
            if (memoriesHeld case final held?) await held;
            return gaiaMemoryListToJson((
              memories: memories,
              topics: topics,
              projects: {'p1'},
              pins: pins,
              merges: merges,
              suggestions: suggestions,
              leftUnsorted: left,
            ));
          case 'memoryTopics':
            return gaiaTopicLinesToJson(gaiaTopicLines(GaiaTopicTree(topics)));
          case 'newTopic':
            final made = topic(
              'new',
              params['name']! as String,
              parentId: params['parentId'] as String?,
            );
            topics = [...topics, made];
            return made.id;
          case 'decideMemory':
            return {
              'id': params['memoryId'],
              'state': 'accepted',
              'text': params['text'],
            };
          case 'placedMemory':
            return gaiaMemoryFilingToJson((topics: const [], suggested: null));
          case 'decideSuggestion':
            suggestions = [
              for (final s in suggestions)
                if (s.id != params['id']) s,
            ];
            return {
              'memories': [gaiaMemoryToJson(memories.first)],
              'topics': <Object?>[],
              'suggestion': {
                'id': params['id'],
                'kind': 'same',
                'memoryIds': ['m2', 'm3'],
                'madeAt': at.toIso8601String(),
              },
            };
          case 'updateMemory':
            final proposal = memories.singleWhere(
              (memory) => memory.id == params['memoryId'],
            );
            return [
              for (final memory in memories)
                if (memory.id == proposal.replacesId) gaiaMemoryToJson(memory),
              gaiaMemoryToJson(proposal),
            ];
        }
        return null;
      };
    await main.startCompanion();
    final controller = GaiaController(
      pipe: companion,
      window: FakeGaiaWindow(),
      runners: {kGaiaClaudeCodeAdapter: FakeClaudeRunner()},
      cliVersions: {kGaiaClaudeCodeAdapter: () async => (2, 1, 310)},
      exit: (_) {},
      utility: utility,
      panel: GaiaSettingsPanel()..tab = GaiaPanelTab.memories,
    );
    await tester.runAsync(() async {
      await controller.start();
      await controller.openWindow();
      await controller.selectChat('c1');
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpWidget(GaiaApp(controller: controller));
    await tester.pump(const Duration(seconds: 1));
    return controller;
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> open(WidgetTester tester, GaiaController controller) async {
    await tester.runAsync(() => controller.openPanel());
    await settle(tester);
  }

  Finder inTab(Finder finder) =>
      find.descendant(of: find.byType(GaiaMemoriesTab), matching: finder);

  /// A topic's chip in the strip.
  Finder chip(String id) => inTab(find.byKey(ValueKey(id)));

  /// A mouse over [finder], so a card shows its hover actions: one mouse
  /// for the test.
  Future<TestGesture> hover(WidgetTester tester, Finder finder) async {
    var mouse = hovering;
    if (mouse == null) {
      mouse = hovering = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
      );
      await mouse.addPointer(location: Offset.zero);
      addTearDown(() {
        hovering = null;
        return mouse!.removePointer();
      });
    }
    await mouse.moveTo(tester.getCenter(finder));
    await tester.pump(const Duration(milliseconds: 300));
    return mouse;
  }

  Future<void> rightClick(WidgetTester tester, Finder finder) async {
    final mouse = await tester.startGesture(
      tester.getCenter(finder),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await mouse.up();
    // The rows grow in one after another.
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('one scroll: breadcrumb and chips browse topics without a '
      'tree, and the memories narrow to the topic in view', (tester) async {
    final controller = await pump(tester);
    await open(tester, controller);
    expect(sent('memories'), isNotEmpty);
    // One vertical scroll in the tab: nothing scrolls on its own.
    expect(
      inTab(
        find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        ),
      ),
      findsOneWidget,
    );
    expect(inTab(find.text('All memories')), findsOneWidget);
    // Root chips with what they hold, Unsorted, and + Topic.
    expect(chip('t1'), findsOneWidget);
    expect(chip('t3'), findsOneWidget);
    expect(inTab(find.text('Unsorted')), findsOneWidget);
    expect(inTab(find.text('+ Topic')), findsWidgets);
    expect(chip('t2'), findsNothing);
    // The inbox across every topic, pinned, remembered, archived folded.
    expect(inTab(find.text('Inbox (1)')), findsOneWidget);
    expect(inTab(find.text('Pinned (1)')), findsOneWidget);
    expect(inTab(find.text('Remembered (3)')), findsOneWidget);
    expect(inTab(find.text('Archived (1)')), findsOneWidget);
    expect(inTab(find.text('Old locker code 1234')), findsNothing);
    await tester.tap(inTab(find.text('Archived (1)')));
    await tester.pump();
    expect(inTab(find.text('Old locker code 1234')), findsOneWidget);

    await tester.tap(chip('t1'));
    await tester.pump();
    // School › its subtopic's memory, and the archived one in School.
    expect(chip('t2'), findsOneWidget);
    expect(inTab(find.text('Assignment 3 is due Friday')), findsOneWidget);
    expect(inTab(find.text('I like green tea')), findsNothing);
    // The inbox folds in a topic, so its own memories aren't buried.
    expect(inTab(find.text('Inbox (1)')), findsOneWidget);
    expect(inTab(find.text('I like naps')), findsNothing);
    await tester.tap(inTab(find.text('Inbox (1)')));
    await tester.pump();
    expect(inTab(find.text('I like naps')), findsOneWidget);
    // Without its subtopics, only School's own.
    await tester.tap(inTab(find.text('Include subtopics')));
    await tester.pump();
    expect(inTab(find.text('Assignment 3 is due Friday')), findsNothing);
    await tester.tap(inTab(find.text('Include subtopics')));
    await tester.pump();

    await tester.tap(chip('t2'));
    await tester.pump();
    expect(inTab(find.text('School')), findsOneWidget); // the crumb
    await tester.tap(inTab(find.text('School')));
    await tester.pump();
    await tester.tap(inTab(find.text('All memories')));
    await tester.pump();
    await tester.tap(inTab(find.text('Unsorted')));
    await tester.pump();
    expect(inTab(find.text('I prefer metric units')), findsOneWidget);
    expect(inTab(find.text('Pack sunscreen')), findsNothing);
  });

  testWidgets('an "Update this?" row strikes the old text through; Update '
      'shows a toast whose Undo puts both back; Keep both is offered', (
    tester,
  ) async {
    final controller = await pump(tester);
    memories = [
      ...memories,
      memory(
        'u1',
        'I prefer imperial units',
        status: GaiaMemoryStatus.proposed,
      ).copyWith(replacesId: 'm3'),
    ];
    await open(tester, controller);
    expect(
      tester
          .widgetList<Text>(inTab(find.text('I prefer metric units')))
          .where(
            (text) => text.style?.decoration == TextDecoration.lineThrough,
          ),
      hasLength(1),
    );
    await hover(tester, inTab(find.text('I prefer imperial units')));
    expect(inTab(find.byTooltip('Keep both')), findsOneWidget);
    await tester.tap(inTab(find.byTooltip('Update')));
    await settle(tester);
    expect(sent('updateMemory').single['memoryId'], 'u1');
    expect(find.text('Updated'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await settle(tester);
    expect(
      [
        for (final json in sent('revertMemories').single['memories']! as List)
          (json! as Map)['id'],
      ],
      ['m3', 'u1'],
    );
  });

  testWidgets('search filters memories, tags and topic names, and the chips', (
    tester,
  ) async {
    final controller = await pump(tester);
    await open(tester, controller);
    await tester.enterText(inTab(find.byType(EditableText)).first, 'tea');
    await tester.pump();
    expect(inTab(find.text('I like green tea')), findsOneWidget);
    expect(inTab(find.text('Pack sunscreen')), findsNothing);
    expect(chip('t1'), findsNothing);
    expect(chip('t3'), findsOneWidget);
    await tester.enterText(inTab(find.byType(EditableText)).first, 'school');
    await tester.pump();
    // By tag, and by topic name.
    expect(inTab(find.text('Assignment 3 is due Friday')), findsOneWidget);
    expect(chip('t1'), findsOneWidget);
  });

  testWidgets("Ctrl+F is the tab's search, not Gaia's; Esc clears it, lets "
      'go of it, then closes the panel; F2 renames the topic in view', (
    tester,
  ) async {
    final controller = await pump(tester);
    await open(tester, controller);
    Future<void> ctrl(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump(const Duration(milliseconds: 300));
    }

    await ctrl(LogicalKeyboardKey.keyF);
    final search = tester.state<EditableTextState>(
      inTab(find.byType(EditableText)).first,
    );
    expect(search.widget.focusNode.hasFocus, isTrue);
    await tester.enterText(inTab(find.byType(EditableText)).first, 'tea');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(search.widget.controller.text, isEmpty);
    expect(controller.panel.open, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(search.widget.focusNode.hasFocus, isFalse);
    expect(controller.panel.open, isTrue);

    await tester.tap(chip('t3'));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.f2);
    await tester.pump();
    await tester.enterText(inTab(find.byType(EditableText)).at(1), 'Cooking');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(sent('renameTopic').single, {'topicId': 't3', 'name': 'Cooking'});

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(controller.panel.open, isFalse);
  });

  testWidgets('a card edits in place: Enter saves text and tags, Esc cancels', (
    tester,
  ) async {
    final controller = await pump(tester);
    await open(tester, controller);
    await tester.tap(inTab(find.text('I prefer metric units')));
    await tester.pump();
    final fields = inTab(find.byType(EditableText));
    // The search, then the text and its tags.
    await tester.enterText(fields.at(1), 'I prefer metric units, always');
    await tester.enterText(fields.at(2), 'units, Measure');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(sent('editMemory').single, {
      'memoryId': 'm3',
      'text': 'I prefer metric units, always',
      'tags': ['units', ' Measure'],
    });

    await tester.tap(inTab(find.text('Pack sunscreen')));
    await tester.pump();
    await tester.enterText(inTab(find.byType(EditableText)).at(1), 'nope');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(sent('editMemory'), hasLength(1));
    expect(controller.panel.open, isTrue);

    // A refusal says why.
    refuse['editMemory'] = 'Already remembered: I like green tea';
    await tester.tap(inTab(find.text('Pack sunscreen')));
    await tester.pump();
    await tester.enterText(inTab(find.byType(EditableText)).at(1), 'tea');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(find.text('Already remembered: I like green tea'), findsOneWidget);
  });

  testWidgets('an edit and a rename show at once, and go back if refused', (
    tester,
  ) async {
    final controller = await pump(tester);
    await open(tester, controller);
    var asked = Completer<void>();
    final answer = main.onRequest!;
    main.onRequest = (method, params) async {
      if (method == 'editMemory' || method == 'renameTopic') await asked.future;
      return answer(method, params);
    };
    refuse['editMemory'] = refuse['renameTopic'] = 'No';
    Future<void> shows(Finder finder) async {
      for (var i = 0; i < 40 && finder.evaluate().isEmpty; i++) {
        await settle(tester);
      }
      expect(finder, findsOneWidget);
    }

    await tester.tap(inTab(find.text('I prefer metric units')));
    await tester.pump();
    await tester.enterText(inTab(find.byType(EditableText)).at(1), 'Metric');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(inTab(find.text('I prefer metric units')), findsNothing);
    expect(inTab(find.text('Metric')), findsOneWidget);
    asked.complete();
    await shows(inTab(find.text('I prefer metric units')));

    asked = Completer();
    Finder named(String name) =>
        find.descendant(of: chip('t3'), matching: find.text(name));
    await rightClick(tester, chip('t3'));
    await tester.tap(find.text('Rename'));
    await tester.pump();
    await tester.enterText(inTab(find.byType(EditableText)).at(1), 'Cooking');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(named('Cooking'), findsOneWidget);
    asked.complete();
    await shows(named('Food'));
  });

  testWidgets('two edits refused at once both go back', (tester) async {
    final controller = await pump(tester);
    await open(tester, controller);
    final answer = main.onRequest!;
    final asked = Completer<void>();
    // The pipe is down: the tab can't be read again either.
    main.onRequest = (method, params) async {
      if (method == 'editMemory') await asked.future;
      if (method == 'editMemory' || method == 'memories') {
        throw GaiaPipeException('No');
      }
      return answer(method, params);
    };
    final edits = [
      for (final (id, text) in [('m2', 'Tea'), ('m3', 'Metric')])
        expectLater(
          controller.writeMemories('editMemory', {
            'memoryId': id,
            'text': text,
          }),
          throwsA(isA<GaiaPipeException>()),
        ),
    ];
    String text(String id) =>
        controller.memoryList!.memories.firstWhere((m) => m.id == id).text;
    expect((text('m2'), text('m3')), ('Tea', 'Metric'));
    asked.complete();
    await tester.runAsync(() => Future.wait(edits));
    await settle(tester);
    expect(
      (text('m2'), text('m3')),
      ('I like green tea', 'I prefer metric units'),
    );
  });

  testWidgets("a card's topics: a click takes one out, + Topic adds one from "
      'the picker or makes a new one', (tester) async {
    final controller = await pump(tester);
    await open(tester, controller);
    await tester.tap(inTab(find.text('School › CS246')));
    await settle(tester);
    expect(sent('removeMemoryTopic').single, {
      'memoryId': 'm1',
      'topicId': 't2',
    });

    // + Topic on Pack sunscreen's card: the picker, by path.
    final plus = inTab(find.text('+ Topic'));
    // The strip's + Topic is first; the cards' follow in list order.
    await tester.tap(plus.last);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Topics'), findsWidgets);
    await tester.enterText(find.byType(EditableText).last, 'foo');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(sent('addMemoryTopic').single, {'memoryId': 'm1', 'topicId': 't3'});

    await tester.tap(plus.last);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byType(EditableText).last, 'Exams');
    await tester.pump();
    expect(find.text('New topic: Exams'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(sent('newTopic').single, {'name': 'Exams'});
    expect(sent('addMemoryTopic').last['topicId'], 'new');

    // The topics it's in are there, ticked: a path can start from one, and
    // picking one takes it out.
    requests.clear();
    await tester.tap(plus.last);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(
      find.byType(EditableText).last,
      'School › CS246>Labs',
    );
    await tester.pump();
    expect(find.text('New topic: School › CS246 › Labs'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(sent('newTopic').single, {'name': 'Labs', 'parentId': 't2'});

    await tester.tap(plus.last);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byType(EditableText).last, 'School › CS246');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(sent('removeMemoryTopic').single, {
      'memoryId': 'm1',
      'topicId': 't2',
    });
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('hover actions: Remember, Archive, pin with its refusal, and '
      'Delete with a toast that undoes', (tester) async {
    final controller = await pump(tester);
    await open(tester, controller);
    await hover(tester, inTab(find.text('I like naps')));
    await tester.tap(inTab(find.byTooltip('Remember')));
    await settle(tester);
    expect(sent('decideMemory').single, {
      'memoryId': 'm5',
      'accept': true,
      'text': 'I like naps',
    });

    await hover(tester, inTab(find.text('Pack sunscreen')));
    await tester.tap(inTab(find.byTooltip('Archive')).hitTestable());
    await settle(tester);
    expect(sent('archiveMemory').single, {'memoryId': 'm6'});

    refuse['pinMemory'] = 'Pinned memories are over the budget.';
    await hover(tester, inTab(find.text('Pack sunscreen')));
    await tester.tap(inTab(find.byTooltip('Pin to every chat')).hitTestable());
    await settle(tester);
    expect(find.text('Pinned memories are over the budget.'), findsOneWidget);

    await hover(tester, inTab(find.text('Pack sunscreen')));
    await tester.tap(inTab(find.byTooltip('Delete')).hitTestable());
    await settle(tester);
    expect(sent('deleteMemory').single, {'memoryId': 'm6'});
    expect(find.text('Click to undo.'), findsOneWidget);
    await tester.tap(find.text('Click to undo.'));
    await settle(tester);
    expect(sent('undeleteMemory').single, {'memoryId': 'm6'});
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets("a topic chip's menu: rename in place, move under, merge "
      "into and delete, confirmed; a project's topic can't be merged away or "
      'deleted', (tester) async {
    final controller = await pump(tester);
    await open(tester, controller);
    await rightClick(tester, chip('t3'));
    await tester.tap(find.text('Rename'));
    await tester.pump();
    await tester.enterText(inTab(find.byType(EditableText)).at(1), 'Cooking');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(sent('renameTopic').single, {'topicId': 't3', 'name': 'Cooking'});

    await rightClick(tester, chip('t3'));
    await tester.tap(find.text('Move under…'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Top level'), findsOneWidget);
    await tester.tap(find.text('School').last);
    await settle(tester);
    expect(sent('moveTopic').single, {'topicId': 't3', 'parentId': 't1'});

    await rightClick(tester, chip('t3'));
    await tester.tap(find.text('Merge into…'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('School › CS246').last);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Merge "Food" into "School › CS246"?'), findsOneWidget);
    await tester.tap(find.text('Merge'));
    await settle(tester);
    expect(sent('mergeTopic').single, {'topicId': 't3', 'intoId': 't2'});
    // It shows the topic merged into, as the page does.
    expect(inTab(find.text('CS246')), findsOneWidget);
    await tester.tap(inTab(find.text('All memories')));
    await tester.pump();

    await rightClick(tester, chip('t1'));
    await tester.tap(find.text('Delete'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.textContaining('Its subtopics move up to the top level'),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(sent('deleteTopic'), isEmpty);

    await rightClick(tester, chip('tp'));
    expect(find.text('Merge into…'), findsNothing);
    expect(find.text('Delete'), findsNothing);
    expect(
      find.textContaining("A project's topic", findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets('+ Topic in the strip names a new topic under the one in view', (
    tester,
  ) async {
    final controller = await pump(tester);
    await open(tester, controller);
    await tester.tap(chip('t1'));
    await tester.pump();
    await tester.tap(inTab(find.text('+ Subtopic')));
    await tester.pump();
    await tester.enterText(inTab(find.byType(EditableText)).at(1), 'Exams');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(sent('newTopic').single, {'name': 'Exams', 'parentId': 't1'});
  });

  testWidgets('a card dragged onto a chip moves there, from the topics in '
      'view; with Ctrl it is added', (tester) async {
    final controller = await pump(tester);
    await open(tester, controller);
    await tester.tap(chip('t1'));
    await tester.pump();

    Future<void> drag({bool ctrl = false}) async {
      final mouse = await tester.startGesture(
        tester.getCenter(inTab(find.text('Assignment 3 is due Friday'))),
        kind: PointerDeviceKind.mouse,
      );
      await mouse.moveBy(const Offset(0, 30));
      await tester.pump();
      await mouse.moveTo(tester.getCenter(chip('t2')));
      await tester.pump();
      if (ctrl) await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await mouse.up();
      if (ctrl) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle(tester);
    }

    await drag();
    expect(sent('moveMemory').single, {
      'memoryId': 'm1',
      'topicId': 't2',
      'within': unorderedEquals(['t1', 't2']),
    });
    await drag(ctrl: true);
    expect(sent('addMemoryTopic').single, {'memoryId': 'm1', 'topicId': 't2'});
  });

  testWidgets('pin and merge suggestions in the inbox', (tester) async {
    final controller = await pump(tester);
    pins = [(memory: memories[2], why: 'recalled in 8 of 10 chats')];
    merges = [(from: topics[2], into: topics[0], why: 'they share 3 memories')];
    await open(tester, controller);
    expect(inTab(find.text('Inbox (3)')), findsOneWidget);
    expect(inTab(find.text('Merge "Food" into "School"?')), findsOneWidget);
    await tester.tap(inTab(find.text('Keep both')));
    await settle(tester);
    expect(sent('keepApart').single, {'topicId': 't3', 'intoId': 't1'});
    await tester.tap(inTab(find.text('Merge')));
    await settle(tester);
    expect(sent('mergeTopic').single, {'topicId': 't3', 'intoId': 't1'});
    expect(
      inTab(find.text('Pin this? recalled in 8 of 10 chats.')),
      findsOneWidget,
    );
    await tester.tap(inTab(find.text('Not now')));
    await settle(tester);
    expect(sent('pinLater').single, {'memoryId': 'm3'});
    await tester.tap(inTab(find.text('Pin')));
    await settle(tester);
    expect(sent('pinMemory').single, {'memoryId': 'm3', 'pinned': true});
  });

  testWidgets("the inbox lists in the Inbox deck's order: proposed oldest "
      'first, then pin and merge suggestions', (tester) async {
    final controller = await pump(tester);
    memories = [
      ...memories,
      memory('m7', 'I like long walks', status: GaiaMemoryStatus.proposed),
    ];
    pins = [(memory: memories[2], why: 'recalled in 8 of 10 chats')];
    merges = [(from: topics[2], into: topics[0], why: 'they share 3 memories')];
    await open(tester, controller);
    final tops = [
      for (final text in [
        'I like naps',
        'I like long walks',
        'Pin this? recalled in 8 of 10 chats.',
        'Merge "Food" into "School"?',
      ])
        tester.getTopLeft(inTab(find.text(text))).dy,
    ];
    expect(tops, [...tops]..sort());
  });

  testWidgets("Unsorted's Sort these shows where each would go, and Accept "
      'files it', (tester) async {
    final runner = FakeUtilityRunner(
      (job) => job.startsWith('File each fact')
          ? '[{"n": 1, "topics": ["t3"], "new": null, "tags": ["si"]}]'
          : '{"topics": [], "new": null, "tags": []}',
    );
    final controller = await pump(tester, utility: GaiaUtility(runner));
    await open(tester, controller);
    await tester.tap(inTab(find.text('Unsorted')));
    await tester.pump();
    await tester.tap(inTab(find.text('Sort these')));
    await settle(tester);
    expect(inTab(find.text('Suggested:')), findsOneWidget);
    expect(inTab(find.text('Food')), findsOneWidget);
    await tester.tap(inTab(find.text('Accept')));
    await settle(tester);
    expect(sent('placedMemory').single, {
      'memoryId': 'm3',
      'placement': {
        'topicIds': ['t3'],
        'suggested': null,
        'tags': ['si'],
      },
    });
    expect(inTab(find.text('Suggested:')), findsNothing);
  });

  testWidgets("the sweep's suggestions in the inbox (GAIA_MEMORY_TOPICS_HLD.md "
      "§27.4): Same thing's merged text edited, then Merge with a toast "
      'whose Undo puts it back; Keep apart', (tester) async {
    final controller = await pump(tester);
    GaiaMemorySuggestion card(String id, GaiaSuggestionKind kind) => (
      id: id,
      kind: kind,
      memoryIds: kind == GaiaSuggestionKind.topicRename
          ? const []
          : ['m2', 'm3'],
      topicIds: kind == GaiaSuggestionKind.topicRename ? ['t3'] : const [],
      text: kind == GaiaSuggestionKind.topicRename ? 'Meals' : 'One fact',
      why: 'They say one thing',
      placement: null,
      madeAt: at,
    );
    suggestions = [
      card('s1', GaiaSuggestionKind.same),
      card('s2', GaiaSuggestionKind.topicRename),
    ];
    await open(tester, controller);
    expect(inTab(find.text('Inbox (3)')), findsOneWidget);
    expect(find.text('1 in the inbox · 2 suggestions'), findsOneWidget);
    expect(inTab(find.text('Same thing?')), findsOneWidget);
    expect(inTab(find.text('Rename "Food" to "Meals"?')), findsOneWidget);
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('sweep s1')),
        matching: find.byType(EditableText),
      ),
      'One fact, edited',
    );
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('sweep s1')),
        matching: find.text('Merge'),
      ),
    );
    await settle(tester);
    expect(sent('decideSuggestion').single, {
      'id': 's1',
      'accept': true,
      'text': 'One fact, edited',
    });
    expect(find.text('Merged'), findsOneWidget);
    // Said as done, not asked.
    expect(find.text('Same thing'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await settle(tester);
    expect(sent('revertMemories'), hasLength(1));
    expect(
      sent('restoreSuggestion').single['suggestion'],
      containsPair('id', 's1'),
    );

    await tester.tap(inTab(find.text('Keep')));
    await settle(tester);
    expect(sent('decideSuggestion').last, {'id': 's2'});
  });

  testWidgets("Sort these' row offers Leave unsorted, not Skip: remembered, "
      'and undone from its toast', (tester) async {
    final runner = FakeUtilityRunner(
      (job) => '[{"n": 1, "topics": ["t3"], "new": null, "tags": []}]',
    );
    final controller = await pump(tester, utility: GaiaUtility(runner));
    await open(tester, controller);
    await tester.tap(inTab(find.text('Unsorted')));
    await tester.pump();
    await tester.tap(inTab(find.text('Sort these')));
    await settle(tester);
    expect(inTab(find.text('Skip')), findsNothing);
    await tester.tap(inTab(find.text('Leave unsorted')));
    await settle(tester);
    expect(sent('leaveUnsorted').single, {'memoryId': 'm3'});
    expect(inTab(find.text('Suggested:')), findsNothing);
    await tester.tap(find.text('Undo'));
    await settle(tester);
    expect(sent('undoLeaveUnsorted').single, {'memoryId': 'm3'});
    expect(inTab(find.text('Suggested:')), findsOneWidget);
  });

  testWidgets('Tidy memories weekly is on at first, and saved when turned '
      'off', (tester) async {
    final controller = await pump(tester);
    await open(tester, controller);
    final tile = find.ancestor(
      of: find.text('Tidy memories weekly'),
      matching: find.byType(GaiaPanelSwitch),
    );
    expect(tester.widget<GaiaPanelSwitch>(tile).value, isTrue);
    await tester.tap(inTab(find.text('Tidy memories weekly')));
    await settle(tester);
    expect(
      sent('putSettings').single['changes'] ?? sent('putSettings').single,
      {'tidyMemories': false},
    );
  });

  testWidgets('Tidy memories weekly turned on is saved with this device', (
    tester,
  ) async {
    final controller = await pump(
      tester,
      settings: GaiaSettings.initial().copyWith(tidyMemories: false),
    );
    await open(tester, controller);
    final tile = find.ancestor(
      of: find.text('Tidy memories weekly'),
      matching: find.byType(GaiaPanelSwitch),
    );
    expect(tester.widget<GaiaPanelSwitch>(tile).value, isFalse);
    await tester.tap(inTab(find.text('Tidy memories weekly')));
    await settle(tester);
    expect(
      sent('putSettings').single['changes'] ?? sent('putSettings').single,
      {'tidyMemories': true, 'tidyMemoriesDevice': 'laptop'},
    );
  });

  testWidgets("Sort these leaves out Unsorted's archived memories while "
      'they are folded away', (tester) async {
    final runner = FakeUtilityRunner((_) => '[]');
    final controller = await pump(tester, utility: GaiaUtility(runner));
    memories = [
      ...memories,
      memory('a1', 'An archived stray', status: GaiaMemoryStatus.archived),
    ];
    await open(tester, controller);
    await tester.tap(inTab(find.text('Unsorted')));
    await tester.pump();
    await tester.tap(inTab(find.text('Sort these')));
    await settle(tester);
    final sorting = [
      for (final (i, job) in runner.jobs.indexed)
        if (job.startsWith('File each fact')) runner.inputs[i],
    ];
    expect(sorting, isNotEmpty);
    expect(
      sorting.any((input) => input.contains('I prefer metric units')),
      isTrue,
    );
    expect(
      sorting.any((input) => input.contains('An archived stray')),
      isFalse,
    );
  });

  testWidgets('a recall chip opens Memories with that memory shown, from a '
      'floater too, with nothing asked of Voyager', (tester) async {
    final controller = await pump(tester);
    await tester.runAsync(() => controller.onHotkey('small'));
    await tester.pump();
    expect(controller.layout, isNot(GaiaMode.window));
    await tester.runAsync(() => controller.openMemory('m4'));
    await settle(tester);
    expect(controller.layout, GaiaMode.window);
    expect(controller.panel.open, isTrue);
    expect(controller.panel.tab, GaiaPanelTab.memories);
    // Archived, so its section is opened for it.
    expect(inTab(find.text('Old locker code 1234')), findsOneWidget);
    expect(sent('openMemory'), isEmpty);
    expect(controller.revealMemoryId, isNull);
  });

  testWidgets('a revealed memory far down the list is scrolled to, though '
      'cards are built only as they scroll in', (tester) async {
    final controller = await pump(tester);
    memories = [
      memory('old', 'The oldest thing I told Gaia'),
      for (var i = 0; i < 300; i++) memory('f$i', 'Filler memory number $i'),
    ];
    await open(tester, controller);
    // Newest first: the oldest is last, and not built.
    expect(inTab(find.text('The oldest thing I told Gaia')), findsNothing);
    await tester.runAsync(() => controller.openMemory('old'));
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await settle(tester);
    expect(
      inTab(find.text('The oldest thing I told Gaia')).hitTestable(),
      findsOneWidget,
    );
  });

  testWidgets('a reveal far down glides into place: the jumps that find '
      'its card stay hidden', (tester) async {
    final controller = await pump(tester);
    memories = [
      memory('old', 'The oldest thing I told Gaia'),
      for (var i = 0; i < 300; i++) memory('f$i', 'Filler memory number $i'),
    ];
    await open(tester, controller);
    await tester.runAsync(() async => controller.closePanel());
    await settle(tester);
    await tester.runAsync(() => controller.openMemory('old'));
    final fade = inTab(find.byType(AnimatedOpacity)).first;
    double? last;
    var shownFrames = 0;
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final shown =
          tester.renderObject<RenderAnimatedOpacity>(fade).opacity.value > 0;
      final position = tester
          .state<ScrollableState>(inTab(find.byType(Scrollable)).first)
          .position;
      if (!shown) {
        expect(shownFrames, 0, reason: 'hidden again after showing');
        continue;
      }
      shownFrames++;
      if (last != null) {
        final step = position.pixels - last;
        expect(step, greaterThanOrEqualTo(0));
        expect(step, lessThan(position.viewportDimension / 2));
      }
      last = position.pixels;
    }
    expect(shownFrames, greaterThan(20));
    expect(
      inTab(find.text('The oldest thing I told Gaia')).hitTestable(),
      findsOneWidget,
    );
  });

  testWidgets('a reveal lands on its memory wherever it is in the list, '
      'among cards of every height and section', (tester) async {
    final controller = await pump(tester);
    memories = [
      for (var i = 0; i < 127; i++)
        memory(
          'k$i',
          'Memory $i ${List.filled(1 + (i * 7) % 23, 'word').join(' ')}',
          status: i % 17 == 3
              ? GaiaMemoryStatus.proposed
              : i % 13 == 5
              ? GaiaMemoryStatus.archived
              : GaiaMemoryStatus.active,
          pinned: i % 29 == 7,
          topicIds: [if (i.isEven) 't2', if (i % 3 == 0) 't3'],
          tags: [if (i % 4 == 0) 'tag$i'],
          sourceChatId: i.isOdd ? 'c1' : null,
        ),
    ];
    await open(tester, controller);
    for (final id in ['k0', 'k3', 'k5', 'k20', 'k60', 'k64', 'k90', 'k126']) {
      await tester.runAsync(() async => controller.closePanel());
      await settle(tester);
      await tester.runAsync(() => controller.openMemory(id));
      for (var i = 0; i < 100; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      await settle(tester);
      final text = memories.singleWhere((memory) => memory.id == id).text;
      expect(
        inTab(find.text(text)).hitTestable(),
        findsOneWidget,
        reason: '$id not in view',
      );
    }
  });

  testWidgets('the inbox chip opens Memories at its inbox, from inside a '
      'topic with a search typed', (tester) async {
    final controller = await pump(tester);
    await open(tester, controller);
    await tester.tap(chip('t1'));
    await tester.pump();
    await tester.enterText(inTab(find.byType(EditableText)).first, 'zzz');
    await tester.pump();
    await tester.runAsync(() async => controller.closePanel());
    await settle(tester);
    await tester.runAsync(() => controller.putSettings({'memoryAlertAt': 100}));
    await tester.pump();
    await tester.tap(find.text('120 memories to review'));
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(controller.panel.open, isTrue);
    expect(controller.panel.tab, GaiaPanelTab.memories);
    // All memories, no search, the inbox open.
    expect(inTab(find.text('zzz')), findsNothing);
    expect(chip('t1'), findsOneWidget);
    expect(inTab(find.text('I like naps')), findsOneWidget);
  });

  testWidgets('a recall chip clears a typed search to show its memory', (
    tester,
  ) async {
    final controller = await pump(tester);
    await open(tester, controller);
    await tester.enterText(inTab(find.byType(EditableText)).first, 'zzz');
    await tester.pump();
    await tester.runAsync(() => controller.openMemory('m6'));
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(inTab(find.text('Pack sunscreen')), findsOneWidget);
  });

  testWidgets('a recall chip shows a memory remembered since the tab last '
      'read its list', (tester) async {
    final controller = await pump(tester);
    await open(tester, controller);
    await tester.runAsync(() async => controller.closePanel());
    await settle(tester);
    memories = [...memories, memory('fresh', 'Remembered just now')];
    // A frame builds before the list is read again, as across the real pipe.
    final held = Completer<void>();
    memoriesHeld = held.future;
    await tester.runAsync(() => controller.openMemory('fresh'));
    await tester.pump();
    held.complete();
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('Not found'), findsNothing);
    expect(inTab(find.text('Remembered just now')), findsOneWidget);
  });

  testWidgets('a recall chip for a memory the tab already has shows it at '
      'once, and reads the list again behind it', (tester) async {
    final controller = await pump(tester);
    await open(tester, controller);
    await tester.runAsync(() async => controller.closePanel());
    await settle(tester);
    final reads = sent('memories').length;
    final held = Completer<void>();
    memoriesHeld = held.future;
    await tester.runAsync(() => controller.openMemory('m6'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(inTab(find.text('Pack sunscreen')), findsOneWidget);
    expect(sent('memories'), hasLength(reads + 1));
    held.complete();
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(inTab(find.text('Pack sunscreen')), findsOneWidget);
  });

  testWidgets('the memories event reads it again only while it shows', (
    tester,
  ) async {
    final controller = await pump(tester);
    await open(tester, controller);
    final before = sent('memories').length;
    main.notify('memories');
    await settle(tester);
    expect(sent('memories').length, before + 1);
    await tester.runAsync(
      () async => controller.showPanelTab(GaiaPanelTab.queue),
    );
    await settle(tester);
    main.notify('memories');
    await settle(tester);
    expect(sent('memories').length, before + 1);
  });

  testWidgets('Pinned and Remembered fold; at the bottom of a long '
      'Remembered its heading is still in view, and folding it goes back up '
      'to it', (tester) async {
    final controller = await pump(tester);
    memories = [
      ...memories,
      for (var i = 0; i < 60; i++) memory('k$i', 'Long list fact $i'),
    ];
    await open(tester, controller);
    expect(inTab(find.text('I like green tea')), findsOneWidget);
    await tester.tap(inTab(find.text('Pinned (1)')));
    await tester.pump();
    expect(inTab(find.text('I like green tea')), findsNothing);
    await tester.tap(inTab(find.text('Pinned (1)')));
    await tester.pump();
    expect(inTab(find.text('I like green tea')), findsOneWidget);

    final position = tester
        .state<ScrollableState>(
          inTab(
            find.byWidgetPredicate(
              (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
            ),
          ),
        )
        .position;
    position.jumpTo(position.maxScrollExtent);
    await tester.pump();
    final heading = inTab(find.text('Remembered (63)')).hitTestable();
    expect(heading, findsOneWidget);
    final top = tester.getRect(find.byType(GaiaMemoriesTab)).top;
    expect(tester.getTopLeft(heading).dy, lessThan(top + 60));
    expect(inTab(find.text('Long list fact 0')), findsOneWidget);

    await tester.tap(heading);
    await tester.pump();
    await tester.pump();
    expect(inTab(find.text('Long list fact 0')), findsNothing);
    expect(inTab(find.text('Pack sunscreen')), findsNothing);
    expect(heading, findsOneWidget);
    expect(inTab(find.text('Archived (1)')).hitTestable(), findsOneWidget);
    await tester.tap(heading);
    await tester.pump();
    expect(inTab(find.text('Long list fact 59')), findsOneWidget);
  });

  testWidgets('cards the wheel scrolls under a still cursor take no hover '
      'until it settles, then the one under it does', (tester) async {
    final controller = await pump(tester);
    memories = [
      ...memories,
      for (var i = 0; i < 60; i++) memory('k$i', 'Long list fact $i'),
    ];
    await open(tester, controller);
    await hover(tester, inTab(find.text('Long list fact 57')));
    final at = tester.getCenter(inTab(find.text('Long list fact 57')));
    final actions = inTab(find.byTooltip('Archive'));
    expect(actions, findsOneWidget);
    for (var i = 0; i < 6; i++) {
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: at,
          scrollDelta: const Offset(0, 100),
          kind: PointerDeviceKind.mouse,
        ),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    // Only the card hovered before it scrolled has built its actions.
    expect(actions, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 300));
    expect(actions.hitTestable(), findsOneWidget);
  });

  testWidgets('a remembered memory with a topic offered has a dot on its '
      'icon; Suggest topics shows a spinner while it asks', (tester) async {
    final controller = await pump(
      tester,
      utility: GaiaUtility(
        FakeUtilityRunner((job) => '{"topics": [], "new": null, "tags": []}'),
      ),
    );
    memories = [
      for (final m in memories)
        m.id == 'm6'
            ? m.copyWith(suggestedTopic: (name: 'Beach', parentId: null))
            : m,
    ];
    await open(tester, controller);
    Finder dot(String id) => find.descendant(
      of: inTab(find.byKey(ValueKey(id))),
      matching: find.byWidgetPredicate(
        (w) =>
            w is Container &&
            w.decoration is BoxDecoration &&
            (w.decoration! as BoxDecoration).shape == BoxShape.circle,
      ),
    );
    expect(dot('m6'), findsOneWidget);
    expect(dot('m3'), findsNothing);
    expect(dot('m1'), findsNothing);

    final asked = Completer<void>();
    final answer = main.onRequest!;
    main.onRequest = (method, params) async {
      if (method == 'memoryTopics') await asked.future;
      return answer(method, params);
    };
    await hover(tester, inTab(find.text('I prefer metric units')));
    await tester.tap(inTab(find.byTooltip('Suggest topics')));
    await tester.pump();
    expect(inTab(find.text('Suggesting topics…')), findsOneWidget);
    expect(
      find.descendant(
        of: inTab(find.byKey(const ValueKey('m3'))),
        matching: find.byType(GaiaSpinner),
      ),
      findsOneWidget,
    );
    asked.complete();
    await settle(tester);
    await settle(tester);
    expect(inTab(find.text('Suggesting topics…')), findsNothing);
  });
}
