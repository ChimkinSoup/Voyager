// Schema 169 adds Gaia's chats, messages and settings, and the FTS5 table
// its search reads; 170 moves each search row to its message's rowid; 171
// adds Phase 2's tiers and agents; 172 the utility model and router; 173
// each reply's context size; 174 slash commands; 175 rebound keys; 176
// the Claude config folder, and the utility model off Gemini; 177 the
// focused-window context settings; 178 the drafts table; 180 the default
// tier; 181 memories and the curator fields. The
// database is rewound to look like a schema-168 one and
// reopened, so the real `onUpgrade` path runs — the shape
// `leetcode_cheat_sheet_migration_test.dart` uses.

import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/core/constants/hotkey_defaults.dart';
import 'package:voyager/data/database/app_database.dart';
import 'package:voyager/data/repositories/drift_repositories.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/domain/models/settings_models.dart';

void main() {
  late Directory dir;
  late File file;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('voyager_gaia_migration_test');
    file = File('${dir.path}/voyager.sqlite');
  });

  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  final now = DateTime.utc(2026, 10, 24, 12);

  test('168→169 adds the Gaia tables and keeps what was there', () async {
    final seed = AppDatabase(NativeDatabase(file));
    await DriftSettingsRepository(seed).upsertFlaggedWord(
      FlaggedWord(word: 'teh', createdAt: now, updatedAt: now),
    );
    await seed.close();

    final rewind = AppDatabase(NativeDatabase(file));
    for (final table in [
      'gaia_chats_table',
      'gaia_messages_table',
      'gaia_settings_table',
      'gaia_message_search',
    ]) {
      await rewind.customStatement('DROP TABLE IF EXISTS $table');
    }
    await rewind.customStatement('PRAGMA user_version = 168');
    await rewind.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    expect(
      (await DriftSettingsRepository(
        upgraded,
      ).getFlaggedWordRecords()).single.word,
      'teh',
    );

    final repo = DriftGaiaRepository(upgraded);
    await repo.upsertChat(
      GaiaChat(
        id: 'c1',
        title: 'Hi',
        createdAt: now,
        updatedAt: now,
        lastMessageAt: now,
      ),
    );
    await repo.upsertMessage(
      GaiaMessage(
        id: 'm1',
        chatId: 'c1',
        seq: 0,
        role: GaiaMessageRole.user,
        parts: const [GaiaTextPart('searchable words')],
        status: GaiaMessageStatus.complete,
        createdAt: now,
        updatedAt: now,
      ),
    );
    await repo.upsertSettings(
      GaiaSettings.initial().copyWith(gaiaMd: 'Be brief.'),
    );
    expect(await repo.searchChatIds('searchab'), {'c1'});
    expect((await repo.getSettings()).gaiaMd, 'Be brief.');
  });

  test('169→170 moves search rows to their message rowids', () async {
    GaiaMessage message(String text) => GaiaMessage(
      id: 'm1',
      chatId: 'c1',
      seq: 0,
      role: GaiaMessageRole.user,
      parts: [GaiaTextPart(text)],
      status: GaiaMessageStatus.complete,
      createdAt: now,
      updatedAt: now,
    );

    final seed = AppDatabase(NativeDatabase(file));
    final seedRepo = DriftGaiaRepository(seed);
    await seedRepo.upsertChat(
      GaiaChat(
        id: 'c1',
        title: 'Hi',
        createdAt: now,
        updatedAt: now,
        lastMessageAt: now,
      ),
    );
    await seedRepo.upsertMessage(message('old words'));
    // As schema 169 left them: rowids of their own, and a row whose message
    // is gone.
    await seed.customStatement('DELETE FROM gaia_message_search');
    await seed.customStatement(
      'INSERT INTO gaia_message_search (rowid, body, message_id, chat_id) '
      "VALUES (900, 'old words', 'm1', 'c1'), (901, 'orphan', 'gone', 'c1')",
    );
    await seed.customStatement('PRAGMA user_version = 169');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftGaiaRepository(upgraded);
    expect(await repo.searchChatIds('old'), {'c1'});
    expect(await repo.searchChatIds('orphan'), isEmpty);

    // An edit now replaces the renumbered row rather than adding beside it.
    await repo.upsertMessage(message('new words').copyWith(version: 2));
    expect(await repo.searchChatIds('old'), isEmpty);
    expect(await repo.searchChatIds('new'), {'c1'});
    expect(
      await upgraded.select(upgraded.gaiaMessageSearch).get(),
      hasLength(1),
    );
  });

  test(
    '170→171 adds tiers and agents, with defaults for what was there',
    () async {
      final seed = AppDatabase(NativeDatabase(file));
      final seedRepo = DriftGaiaRepository(seed);
      await seedRepo.upsertChat(
        GaiaChat(
          id: 'c1',
          title: 'Hi',
          createdAt: now,
          updatedAt: now,
          lastMessageAt: now,
        ),
      );
      await seedRepo.upsertSettings(
        GaiaSettings.initial().copyWith(gaiaMd: 'Be brief.'),
      );
      for (final (table, column) in [
        ('gaia_chats_table', 'tier'),
        ('gaia_messages_table', 'adapter'),
        ('gaia_settings_table', 'agents_json'),
        ('gaia_settings_table', 'tiers_json'),
        ('gaia_settings_table', 'last_tier'),
      ]) {
        await seed.customStatement('ALTER TABLE $table DROP COLUMN $column');
      }
      await seed.customStatement('PRAGMA user_version = 170');
      await seed.close();

      final upgraded = AppDatabase(NativeDatabase(file));
      addTearDown(upgraded.close);
      final repo = DriftGaiaRepository(upgraded);
      final settings = await repo.getSettings();
      expect(settings.gaiaMd, 'Be brief.');
      expect(settings.agentFor(GaiaTier.deep)?.model, 'claude-opus-5-5');
      expect(settings.lastTier, GaiaTier.standard);
      final chat = (await repo.getChat('c1'))!;
      expect(chat.tier, isNull);

      await repo.upsertChat(chat.copyWith(tier: GaiaTier.quick));
      expect((await repo.getChat('c1'))!.tier, GaiaTier.quick);
      await repo.upsertSettings(
        settings.copyWith(
          agents: [
            ...settings.agents,
            const GaiaAgent(
              id: 'sol',
              label: 'GPT-6.1 Sol',
              adapter: kGaiaCodexAdapter,
              model: 'gpt-6.1-sol',
            ),
          ],
          tiers: {...settings.tiers, GaiaTier.deep: 'sol'},
          lastTier: GaiaTier.deep,
        ),
      );
      final saved = await repo.getSettings();
      expect(saved.agentFor(GaiaTier.deep)?.adapter, kGaiaCodexAdapter);
      expect(saved.lastTier, GaiaTier.deep);
    },
  );

  test('171→172 adds the utility model settings', () async {
    final seed = AppDatabase(NativeDatabase(file));
    await DriftGaiaRepository(
      seed,
    ).upsertSettings(GaiaSettings.initial().copyWith(gaiaMd: 'Be brief.'));
    for (final column in ['utility_model', 'auto_route', 'router_rubric']) {
      await seed.customStatement(
        'ALTER TABLE gaia_settings_table DROP COLUMN $column',
      );
    }
    await seed.customStatement('PRAGMA user_version = 171');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftGaiaRepository(upgraded);
    final settings = await repo.getSettings();
    expect(settings.gaiaMd, 'Be brief.');
    expect(settings.utilityModel, kGaiaDefaultUtilityModel);
    expect(settings.autoRoute, isTrue);
    expect(settings.routerRubric, isEmpty);

    await repo.upsertSettings(
      settings.copyWith(autoRoute: false, routerRubric: 'r'),
    );
    final saved = await repo.getSettings();
    expect(saved.autoRoute, isFalse);
    expect(saved.routerRubric, 'r');
  });

  test('179→180 adds the default tier', () async {
    final seed = AppDatabase(NativeDatabase(file));
    await DriftGaiaRepository(
      seed,
    ).upsertSettings(GaiaSettings.initial().copyWith(gaiaMd: 'Be brief.'));
    await seed.customStatement(
      'ALTER TABLE gaia_settings_table DROP COLUMN default_tier',
    );
    await seed.customStatement('PRAGMA user_version = 179');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftGaiaRepository(upgraded);
    final settings = await repo.getSettings();
    expect(settings.gaiaMd, 'Be brief.');
    expect(settings.defaultTier, isNull);

    await repo.upsertSettings(settings.copyWith(defaultTier: GaiaTier.quick));
    expect((await repo.getSettings()).defaultTier, GaiaTier.quick);
    await repo.upsertSettings(
      (await repo.getSettings()).copyWith(clearDefaultTier: true),
    );
    expect((await repo.getSettings()).defaultTier, isNull);
  });

  test('180→181 adds memories and the curator fields', () async {
    final seed = AppDatabase(NativeDatabase(file));
    final seedRepo = DriftGaiaRepository(seed);
    await seedRepo.upsertSettings(GaiaSettings.initial());
    final at = DateTime.utc(2026, 10, 30);
    await seedRepo.upsertChat(
      GaiaChat(
        id: 'c1',
        title: 'Kept',
        createdAt: at,
        updatedAt: at,
        lastMessageAt: at,
      ),
    );
    await seed.customStatement('DROP TABLE gaia_memories_table');
    await seed.customStatement(
      'ALTER TABLE gaia_chats_table DROP COLUMN curated_seq',
    );
    await seed.customStatement(
      'ALTER TABLE gaia_settings_table DROP COLUMN auto_accept_curator',
    );
    await seed.customStatement('PRAGMA user_version = 180');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftGaiaRepository(upgraded);
    final chat = (await repo.getChat('c1'))!;
    expect(chat.title, 'Kept');
    expect(chat.curatedSeq, -1);
    expect((await repo.getSettings()).autoAcceptCurator, isFalse);
    expect(await repo.listMemories(), isEmpty);
    await repo.upsertMemory(
      GaiaMemory(id: 'm1', text: 'Fact', createdAt: at, updatedAt: at),
    );
    expect((await repo.getMemory('m1'))!.text, 'Fact');
  });

  test(
    '182→183 adds accounts, leaving old chats and settings working',
    () async {
      final seed = AppDatabase(NativeDatabase(file));
      final seedRepo = DriftGaiaRepository(seed);
      final at = DateTime.utc(2026, 11, 1);
      await seedRepo.upsertSettings(
        (await seedRepo.getSettings()).copyWith(claudeConfigDir: r'C:\c1'),
      );
      await seedRepo.upsertChat(
        GaiaChat(
          id: 'c1',
          title: 'Kept',
          createdAt: at,
          updatedAt: at,
          lastMessageAt: at,
          agentSessions: const {
            'laptop/claude_code': GaiaAgentSession(sessionId: 's1', lastSeq: 1),
          },
        ),
      );
      await seed.customStatement(
        'ALTER TABLE gaia_settings_table DROP COLUMN accounts_json',
      );
      await seed.customStatement(
        'ALTER TABLE gaia_settings_table DROP COLUMN current_accounts_json',
      );
      await seed.customStatement(
        'ALTER TABLE gaia_messages_table DROP COLUMN account',
      );
      await seed.customStatement('PRAGMA user_version = 182');
      await seed.close();

      final upgraded = AppDatabase(NativeDatabase(file));
      addTearDown(upgraded.close);
      final repo = DriftGaiaRepository(upgraded);
      final settings = await repo.getSettings();
      expect(settings.accounts, isEmpty);
      expect(settings.accountsFor(kGaiaClaudeCodeAdapter).single.dir, r'C:\c1');
      final chat = (await repo.getChat('c1'))!;
      // The key from before accounts is the default account's.
      expect(chat.sessionOn('laptop'), 's1');
      expect(chat.sessionOn('laptop', account: 'b'), isNull);

      const b = GaiaAccount(
        id: 'b',
        label: 'B',
        adapter: kGaiaClaudeCodeAdapter,
        dir: r'C:\c2',
      );
      await repo.upsertSettings(
        settings.copyWith(
          accounts: [b],
          currentAccounts: {kGaiaClaudeCodeAdapter: 'b'},
        ),
      );
      final saved = await repo.getSettings();
      expect(saved.accountsFor(kGaiaClaudeCodeAdapter), [b]);
      expect(saved.currentAccount(kGaiaClaudeCodeAdapter), b);
      await repo.upsertMessage(
        GaiaMessage(
          id: 'm1',
          chatId: 'c1',
          seq: 1,
          role: GaiaMessageRole.assistant,
          parts: const [],
          status: GaiaMessageStatus.complete,
          createdAt: at,
          updatedAt: at,
          account: 'b',
        ),
      );
      expect((await repo.listMessages('c1')).single.account, 'b');
    },
  );

  test('181→182 adds the queue and drain mode', () async {
    final seed = AppDatabase(NativeDatabase(file));
    final seedRepo = DriftGaiaRepository(seed);
    final at = DateTime.utc(2026, 10, 31);
    await seedRepo.upsertChat(
      GaiaChat(
        id: 'c1',
        title: 'Kept',
        createdAt: at,
        updatedAt: at,
        lastMessageAt: at,
      ),
    );
    await seed.customStatement('DROP TABLE gaia_queue_table');
    await seed.customStatement(
      'ALTER TABLE gaia_chats_table DROP COLUMN drain',
    );
    await seed.customStatement('PRAGMA user_version = 181');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftGaiaRepository(upgraded);
    final chat = (await repo.getChat('c1'))!;
    expect(chat.title, 'Kept');
    expect(chat.drain, isFalse);
    await repo.upsertChat(chat.copyWith(drain: true));
    expect((await repo.getChat('c1'))!.drain, isTrue);
    expect(await repo.listQueue(), isEmpty);
    await repo.upsertQueueItem(
      GaiaQueueItem(
        id: 'q1',
        chatId: 'c1',
        text: 'Next',
        order: 1,
        createdAt: at,
        updatedAt: at,
      ),
    );
    expect((await repo.listQueue()).single.text, 'Next');
  });

  test("213→214 adds a queued prompt's signature, none in old rows", () async {
    final seed = AppDatabase(NativeDatabase(file));
    final at = DateTime.utc(2026, 12, 22);
    final item = GaiaQueueItem(
      id: 'q1',
      chatId: 'c1',
      text: 'Next',
      order: 1,
      createdAt: at,
      updatedAt: at,
    );
    await DriftGaiaRepository(seed).upsertQueueItem(item);
    for (final column in ['signer', 'signature']) {
      await seed.customStatement(
        'ALTER TABLE gaia_queue_table DROP COLUMN $column',
      );
    }
    await seed.customStatement('PRAGMA user_version = 213');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftGaiaRepository(upgraded);
    final old = (await repo.listQueue()).single;
    expect((old.text, old.signer, old.signature), ('Next', null, null));
    await repo.upsertQueueItem(old.signed('phone', 'sig'));
    final signed = (await repo.listQueue()).single;
    expect((signed.signer, signed.signature), ('phone', 'sig'));
  });

  test('175→176 adds the Claude config folder and moves off Gemini', () async {
    final seed = AppDatabase(NativeDatabase(file));
    await DriftGaiaRepository(seed).upsertSettings(GaiaSettings.initial());
    await seed.customStatement(
      'ALTER TABLE gaia_settings_table DROP COLUMN claude_config_dir',
    );
    await seed.customStatement(
      "UPDATE gaia_settings_table SET utility_model = 'gemini-3.6-flash'",
    );
    await seed.customStatement('PRAGMA user_version = 175');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftGaiaRepository(upgraded);
    final settings = await repo.getSettings();
    expect(settings.claudeConfigDir, isEmpty);
    expect(settings.utilityModel, 'claude-haiku-5-5');

    await repo.upsertSettings(
      settings.copyWith(claudeConfigDir: r'C:\Users\me\.claude-1'),
    );
    expect(
      (await repo.getSettings()).claudeConfigDir,
      r'C:\Users\me\.claude-1',
    );
  });

  test('183→184 adds the split side setting', () async {
    final seed = AppDatabase(NativeDatabase(file));
    await DriftGaiaRepository(seed).upsertSettings(GaiaSettings.initial());
    await seed.customStatement(
      'ALTER TABLE gaia_settings_table DROP COLUMN split_gaia_right',
    );
    await seed.customStatement('PRAGMA user_version = 183');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftGaiaRepository(upgraded);
    final settings = await repo.getSettings();
    expect(settings.splitGaiaRight, isFalse);

    await repo.upsertSettings(settings.copyWith(splitGaiaRight: true));
    expect((await repo.getSettings()).splitGaiaRight, isTrue);
  });

  test('184→185 adds grants, off in old chats', () async {
    final seed = AppDatabase(NativeDatabase(file));
    await DriftGaiaRepository(seed).upsertChat(
      GaiaChat(
        id: 'c1',
        title: 'Old',
        createdAt: now,
        updatedAt: now,
        lastMessageAt: now,
      ),
    );
    await seed.customStatement(
      'ALTER TABLE gaia_chats_table DROP COLUMN grants_json',
    );
    await seed.customStatement('PRAGMA user_version = 184');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftGaiaRepository(upgraded);
    final chat = (await repo.getChat('c1'))!;
    expect(chat.grants, isEmpty);

    await repo.upsertChat(
      chat.copyWith(grants: {'laptop': GaiaGrant(seeScreen: true, at: now)}),
    );
    expect((await repo.getChat('c1'))!.grants['laptop']!.seeScreen, isTrue);
  });

  test('177→178 adds the drafts table', () async {
    final seed = AppDatabase(NativeDatabase(file));
    await DriftGaiaRepository(seed).upsertSettings(GaiaSettings.initial());
    await seed.customStatement('DROP TABLE gaia_drafts_table');
    await seed.customStatement('PRAGMA user_version = 177');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftGaiaRepository(upgraded);
    expect(await repo.listDrafts(), isEmpty);
    await repo.upsertDraft(
      GaiaDraft(id: 'c1', text: 'Half typed', createdAt: now, updatedAt: now),
    );
    expect((await repo.getDraft('c1'))!.text, 'Half typed');
  });

  test('176→177 adds the window context settings', () async {
    final seed = AppDatabase(NativeDatabase(file));
    await DriftGaiaRepository(seed).upsertSettings(GaiaSettings.initial());
    for (final column in ['window_context', 'context_exclusions_json']) {
      await seed.customStatement(
        'ALTER TABLE gaia_settings_table DROP COLUMN $column',
      );
    }
    await seed.customStatement('PRAGMA user_version = 176');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftGaiaRepository(upgraded);
    final settings = await repo.getSettings();
    expect(settings.windowContext, isTrue);
    expect(settings.contextExclusions, kGaiaDefaultContextExclusions);

    await repo.upsertSettings(
      settings.copyWith(windowContext: false, contextExclusions: ['rbc.com']),
    );
    final saved = await repo.getSettings();
    expect(saved.windowContext, isFalse);
    expect(saved.contextExclusions, ['rbc.com']);
  });

  test("172→173 adds a reply's context size", () async {
    final seed = AppDatabase(NativeDatabase(file));
    final seedRepo = DriftGaiaRepository(seed);
    await seedRepo.upsertChat(
      GaiaChat(
        id: 'c1',
        title: 'Hi',
        createdAt: now,
        updatedAt: now,
        lastMessageAt: now,
      ),
    );
    final message = GaiaMessage(
      id: 'm1',
      chatId: 'c1',
      seq: 1,
      role: GaiaMessageRole.assistant,
      parts: const [GaiaTextPart('hello')],
      status: GaiaMessageStatus.complete,
      createdAt: now,
      updatedAt: now,
    );
    await seedRepo.upsertMessage(message);
    await seed.customStatement(
      'ALTER TABLE gaia_messages_table DROP COLUMN context_tokens',
    );
    await seed.customStatement('PRAGMA user_version = 172');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftGaiaRepository(upgraded);
    expect((await repo.getMessage('m1'))!.contextTokens, isNull);
    await repo.upsertMessage(message.copyWith(contextTokens: 1234));
    expect((await repo.getMessage('m1'))!.contextTokens, 1234);
  });

  test("185→186 adds a reply's context window", () async {
    final seed = AppDatabase(NativeDatabase(file));
    final seedRepo = DriftGaiaRepository(seed);
    await seedRepo.upsertChat(
      GaiaChat(
        id: 'c1',
        title: 'Hi',
        createdAt: now,
        updatedAt: now,
        lastMessageAt: now,
      ),
    );
    final message = GaiaMessage(
      id: 'm1',
      chatId: 'c1',
      seq: 1,
      role: GaiaMessageRole.assistant,
      parts: const [GaiaTextPart('hello')],
      status: GaiaMessageStatus.complete,
      createdAt: now,
      updatedAt: now,
      contextTokens: 1234,
    );
    await seedRepo.upsertMessage(message);
    await seed.customStatement(
      'ALTER TABLE gaia_messages_table DROP COLUMN context_window',
    );
    await seed.customStatement('PRAGMA user_version = 185');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftGaiaRepository(upgraded);
    expect((await repo.getMessage('m1'))!.contextTokens, 1234);
    expect((await repo.getMessage('m1'))!.contextWindow, isNull);
    await repo.upsertMessage(message.copyWith(contextWindow: 200000));
    expect((await repo.getMessage('m1'))!.contextWindow, 200000);
  });

  test(
    "186→187 adds a fork's record and a copy's origin, none in old rows",
    () async {
      final seed = AppDatabase(NativeDatabase(file));
      final seedRepo = DriftGaiaRepository(seed);
      final chat = GaiaChat(
        id: 'c1',
        title: 'Hi',
        createdAt: now,
        updatedAt: now,
        lastMessageAt: now,
      );
      await seedRepo.upsertChat(chat);
      final message = GaiaMessage(
        id: 'm1',
        chatId: 'c1',
        seq: 0,
        role: GaiaMessageRole.user,
        parts: const [GaiaTextPart('hello')],
        status: GaiaMessageStatus.complete,
        createdAt: now,
        updatedAt: now,
      );
      await seedRepo.upsertMessage(message);
      await seed.customStatement(
        'ALTER TABLE gaia_chats_table DROP COLUMN fork_json',
      );
      await seed.customStatement(
        'ALTER TABLE gaia_messages_table DROP COLUMN origin',
      );
      await seed.customStatement('PRAGMA user_version = 186');
      await seed.close();

      final upgraded = AppDatabase(NativeDatabase(file));
      addTearDown(upgraded.close);
      final repo = DriftGaiaRepository(upgraded);
      expect((await repo.getChat('c1'))!.fork, isNull);
      expect((await repo.getMessage('m1'))!.origin, isNull);
      const record = GaiaForkRecord(
        sessionKey: 'laptop/claude-code',
        sourceSessionId: 's1',
        keepAt: 'e1',
        lastSeq: 3,
        pinned: ['p1'],
      );
      await repo.upsertChat(chat.copyWith(fork: record));
      final forked = (await repo.getChat('c1'))!.fork!;
      expect(forked.toJson(), record.toJson());
      await repo.upsertChat(
        chat.copyWith(fork: record).copyWith(clearFork: true),
      );
      expect((await repo.getChat('c1'))!.fork, isNull);
      await repo.upsertMessage(
        GaiaMessage.fromJson({...message.toJson(), 'origin': 'm0'}),
      );
      expect((await repo.getMessage('m1'))!.origin, 'm0');
    },
  );

  test('187→188 adds the chat a fork is under, none in old rows', () async {
    final seed = AppDatabase(NativeDatabase(file));
    GaiaChat chat({String? forkOf}) => GaiaChat(
      id: 'c1',
      title: 'Hi',
      createdAt: now,
      updatedAt: now,
      lastMessageAt: now,
      forkOf: forkOf,
    );
    await DriftGaiaRepository(seed).upsertChat(chat());
    await seed.customStatement(
      'ALTER TABLE gaia_chats_table DROP COLUMN fork_of',
    );
    await seed.customStatement('PRAGMA user_version = 187');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftGaiaRepository(upgraded);
    expect((await repo.getChat('c1'))!.forkOf, isNull);
    await repo.upsertChat(chat(forkOf: 'c0'));
    expect((await repo.getChat('c1'))!.forkOf, 'c0');
  });

  test('188→189 adds what rewinds dropped, none in old rows', () async {
    final seed = AppDatabase(NativeDatabase(file));
    GaiaChat chat({List<GaiaRewind> rewinds = const []}) => GaiaChat(
      id: 'c1',
      title: 'Hi',
      createdAt: now,
      updatedAt: now,
      lastMessageAt: now,
      rewinds: rewinds,
    );
    await DriftGaiaRepository(seed).upsertChat(chat());
    await seed.customStatement(
      'ALTER TABLE gaia_chats_table DROP COLUMN rewinds_json',
    );
    await seed.customStatement('PRAGMA user_version = 188');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftGaiaRepository(upgraded);
    expect((await repo.getChat('c1'))!.rewinds, isEmpty);
    const rewind = GaiaRewind(from: 2, to: 5, forkId: 'f', by: 'laptop');
    await repo.upsertChat(chat(rewinds: [rewind]));
    expect((await repo.getChat('c1'))!.rewinds, [rewind]);
  });

  test('189→190 adds chapters, none in old rows', () async {
    final seed = AppDatabase(NativeDatabase(file));
    final seedRepo = DriftGaiaRepository(seed);
    await seedRepo.upsertChat(
      GaiaChat(
        id: 'c1',
        title: 'Hi',
        createdAt: now,
        updatedAt: now,
        lastMessageAt: now,
      ),
    );
    final message = GaiaMessage(
      id: 'm1',
      chatId: 'c1',
      seq: 0,
      role: GaiaMessageRole.user,
      parts: const [GaiaTextPart('hello')],
      status: GaiaMessageStatus.complete,
      createdAt: now,
      updatedAt: now,
    );
    await seedRepo.upsertMessage(message);
    await seed.customStatement(
      'ALTER TABLE gaia_messages_table DROP COLUMN chapter',
    );
    await seed.customStatement('PRAGMA user_version = 189');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftGaiaRepository(upgraded);
    expect((await repo.getMessage('m1'))!.chapter, isNull);
    await repo.upsertMessage(message.copyWith(chapter: 'Greetings'));
    expect((await repo.getMessage('m1'))!.chapter, 'Greetings');
  });

  test('190→191 adds side questions and their search', () async {
    final seed = AppDatabase(NativeDatabase(file));
    await DriftGaiaRepository(seed).upsertChat(
      GaiaChat(
        id: 'c1',
        title: 'Hi',
        createdAt: now,
        updatedAt: now,
        lastMessageAt: now,
      ),
    );
    await seed.customStatement('DROP TABLE gaia_btw_table');
    await seed.customStatement('DROP TABLE gaia_btw_search');
    await seed.customStatement('PRAGMA user_version = 190');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftGaiaRepository(upgraded);
    expect(await repo.listBtws(), isEmpty);
    await repo.upsertBtw(
      GaiaBtw(
        id: 'b1',
        chatId: 'c1',
        question: 'Why lexers?',
        answer: 'To split it up.',
        status: GaiaMessageStatus.complete,
        anchorSeq: -1,
        deviceId: 'laptop',
        createdAt: now,
        updatedAt: now,
      ),
    );
    expect((await repo.listBtws(chatId: 'c1')).single.question, 'Why lexers?');
    expect((await repo.searchMessages('lexers')).single.btwId, 'b1');
  });

  test("191→192 adds a side question's session, none in old rows", () async {
    final btw = GaiaBtw(
      id: 'b1',
      chatId: 'c1',
      question: 'Why lexers?',
      status: GaiaMessageStatus.complete,
      anchorSeq: -1,
      deviceId: 'laptop',
      createdAt: now,
      updatedAt: now,
    );
    final seed = AppDatabase(NativeDatabase(file));
    await DriftGaiaRepository(seed).upsertBtw(btw);
    await seed.customStatement(
      'ALTER TABLE gaia_btw_table DROP COLUMN session_json',
    );
    await seed.customStatement('PRAGMA user_version = 191');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftGaiaRepository(upgraded);
    expect((await repo.getBtw('b1'))!.session, isNull);
    await repo.upsertBtw(
      btw.copyWith(
        session: const GaiaBtwSession(sessionKey: 'k', sessionId: 's1'),
      ),
    );
    expect((await repo.getBtw('b1'))!.session?.sessionId, 's1');
  });

  test("210→211 adds a side question's quotes, none in old rows", () async {
    final btw = GaiaBtw(
      id: 'b1',
      chatId: 'c1',
      question: 'Why lexers?',
      status: GaiaMessageStatus.complete,
      anchorSeq: -1,
      deviceId: 'laptop',
      createdAt: now,
      updatedAt: now,
    );
    final seed = AppDatabase(NativeDatabase(file));
    await DriftGaiaRepository(seed).upsertBtw(btw);
    await seed.customStatement(
      'ALTER TABLE gaia_btw_table DROP COLUMN quotes_json',
    );
    await seed.customStatement('PRAGMA user_version = 210');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftGaiaRepository(upgraded);
    expect((await repo.getBtw('b1'))!.quotes, isEmpty);
    await repo.upsertBtw(
      GaiaBtw.fromJson({
        ...btw.toJson(),
        'quotes': [
          const GaiaQuotePart(role: GaiaMessageRole.user, text: 'q').toJson(),
        ],
      }),
    );
    expect((await repo.getBtw('b1'))!.quotes.single.text, 'q');
  });

  test('192→193 adds projects, and no chat is in one', () async {
    final seed = AppDatabase(NativeDatabase(file));
    await DriftGaiaRepository(seed).upsertChat(
      GaiaChat(
        id: 'c1',
        title: 'Plans',
        createdAt: now,
        updatedAt: now,
        lastMessageAt: now,
      ),
    );
    await seed.customStatement('DROP TABLE gaia_projects_table');
    await seed.customStatement(
      'ALTER TABLE gaia_chats_table DROP COLUMN project_id',
    );
    await seed.customStatement('PRAGMA user_version = 192');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftGaiaRepository(upgraded);
    final chat = (await repo.getChat('c1'))!;
    expect(chat.projectId, isNull);
    await repo.upsertProject(
      GaiaProject(id: 'p1', name: 'Trip', createdAt: now, updatedAt: now),
    );
    await repo.upsertChat(chat.copyWith(projectId: 'p1'));
    expect((await repo.getChat('c1'))!.projectId, 'p1');
    expect((await repo.listProjects()).single.name, 'Trip');
  });

  test('193→194 adds chat summaries, none at first', () async {
    final seed = AppDatabase(NativeDatabase(file));
    await DriftGaiaRepository(seed).upsertChat(
      GaiaChat(
        id: 'c1',
        title: 'Plans',
        createdAt: now,
        updatedAt: now,
        lastMessageAt: now,
      ),
    );
    await seed.customStatement(
      'ALTER TABLE gaia_chats_table DROP COLUMN summary',
    );
    await seed.customStatement(
      'ALTER TABLE gaia_chats_table DROP COLUMN summarized_seq',
    );
    await seed.customStatement('PRAGMA user_version = 193');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftGaiaRepository(upgraded);
    final chat = (await repo.getChat('c1'))!;
    expect(chat.summary, isNull);
    expect(chat.summarizedSeq, -1);
    await repo.upsertChat(
      chat.copyWith(summary: 'Planning a trip.', summarizedSeq: 3),
    );
    final saved = (await repo.getChat('c1'))!;
    expect(saved.summary, 'Planning a trip.');
    expect(saved.summarizedSeq, 3);
  });

  test('194→195 adds project folders, none at first', () async {
    final seed = AppDatabase(NativeDatabase(file));
    await DriftGaiaRepository(seed).upsertProject(
      GaiaProject(id: 'p1', name: 'Trip', createdAt: now, updatedAt: now),
    );
    await seed.customStatement(
      'ALTER TABLE gaia_projects_table DROP COLUMN folders_json',
    );
    await seed.customStatement('PRAGMA user_version = 194');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftGaiaRepository(upgraded);
    final project = (await repo.getProject('p1'))!;
    expect(project.folders, isEmpty);
    await repo.upsertProject(project.copyWith(folders: {'desk': 'D:/Trip'}));
    expect((await repo.getProject('p1'))!.folders, {'desk': 'D:/Trip'});
  });

  test('195→196 adds project memories, every old one global', () async {
    final seed = AppDatabase(NativeDatabase(file));
    await DriftGaiaRepository(seed).upsertMemory(
      GaiaMemory(id: 'm1', text: 'Likes tea', createdAt: now, updatedAt: now),
    );
    await seed.customStatement(
      'ALTER TABLE gaia_memories_table DROP COLUMN project_id',
    );
    await seed.customStatement('PRAGMA user_version = 195');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftGaiaRepository(upgraded);
    final memory = (await repo.getMemory('m1'))!;
    expect(memory.text, 'Likes tea');
    expect(memory.projectId, isNull);
    await repo.upsertMemory(memory.copyWith(projectId: 'p1'));
    expect((await repo.getMemory('m1'))!.projectId, 'p1');
  });

  test(
    '196→197 adds sidebar order to chats and projects, none at first',
    () async {
      final seed = AppDatabase(NativeDatabase(file));
      final seedRepo = DriftGaiaRepository(seed);
      await seedRepo.upsertChat(
        GaiaChat(
          id: 'c1',
          title: 'Plans',
          createdAt: now,
          updatedAt: now,
          lastMessageAt: now,
        ),
      );
      await seedRepo.upsertProject(
        GaiaProject(id: 'p1', name: 'Trip', createdAt: now, updatedAt: now),
      );
      for (final table in ['gaia_chats_table', 'gaia_projects_table']) {
        for (final column in ['list_order', 'ordered_at']) {
          await seed.customStatement('ALTER TABLE $table DROP COLUMN $column');
        }
      }
      await seed.customStatement('PRAGMA user_version = 196');
      await seed.close();

      final upgraded = AppDatabase(NativeDatabase(file));
      addTearDown(upgraded.close);
      final repo = DriftGaiaRepository(upgraded);
      final chat = (await repo.getChat('c1'))!;
      final project = (await repo.getProject('p1'))!;
      expect(chat.order, isNull);
      expect(project.order, isNull);
      await repo.upsertChat(chat.copyWith(order: 5, orderedAt: now));
      await repo.upsertProject(project.copyWith(order: 7, orderedAt: now));
      expect((await repo.getChat('c1'))!.order, 5);
      expect((await repo.getChat('c1'))!.orderedAt, now);
      expect((await repo.getProject('p1'))!.order, 7);
    },
  );

  test('202→203 adds the inbox alert, at 100 at first', () async {
    final seed = AppDatabase(NativeDatabase(file));
    await DriftGaiaRepository(seed).upsertSettings(GaiaSettings.initial());
    await seed.customStatement(
      'ALTER TABLE gaia_settings_table DROP COLUMN memory_alert_at',
    );
    await seed.customStatement('PRAGMA user_version = 202');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftGaiaRepository(upgraded);
    final settings = await repo.getSettings();
    expect(settings.memoryAlertAt, 100);

    await repo.upsertSettings(settings.copyWith(memoryAlertAt: 3));
    expect((await repo.getSettings()).memoryAlertAt, 3);
  });

  test('203→204 adds temporary chats, none at first', () async {
    final seed = AppDatabase(NativeDatabase(file));
    await DriftGaiaRepository(seed).upsertChat(
      GaiaChat(
        id: 'c1',
        title: 'Plans',
        createdAt: now,
        updatedAt: now,
        lastMessageAt: now,
      ),
    );
    await seed.customStatement(
      'ALTER TABLE gaia_chats_table DROP COLUMN temporary_at',
    );
    await seed.customStatement('PRAGMA user_version = 203');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftGaiaRepository(upgraded);
    final chat = (await repo.getChat('c1'))!;
    expect(chat.temporaryAt, isNull);
    await repo.upsertChat(chat.copyWith(temporaryAt: now));
    expect((await repo.getChat('c1'))!.temporaryAt, now);
  });

  test('197→198 adds your name, none at first', () async {
    final seed = AppDatabase(NativeDatabase(file));
    await DriftGaiaRepository(seed).upsertSettings(GaiaSettings.initial());
    await seed.customStatement(
      'ALTER TABLE gaia_settings_table DROP COLUMN user_name',
    );
    await seed.customStatement('PRAGMA user_version = 197');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftGaiaRepository(upgraded);
    final settings = await repo.getSettings();
    expect(settings.userName, '');

    await repo.upsertSettings(settings.copyWith(userName: 'Juno'));
    expect((await repo.getSettings()).userName, 'Juno');
  });

  test('198→199 adds the quick-note hotkey, at its default', () async {
    final seed = AppDatabase(NativeDatabase(file));
    final seedRepo = DriftSettingsRepository(seed);
    await seedRepo.saveSettings(await seedRepo.getSettings());
    await seed.customStatement(
      'ALTER TABLE settings_table DROP COLUMN note_hotkey',
    );
    await seed.customStatement('PRAGMA user_version = 198');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftSettingsRepository(upgraded);
    final settings = await repo.getSettings();
    expect(settings.noteHotkey, defaultNoteHotkey);

    await repo.saveSettings(settings.copyWith(noteHotkey: 'Ctrl+Alt+K'));
    expect((await repo.getSettings()).noteHotkey, 'Ctrl+Alt+K');
  });

  test('199→200 adds archiving to chats, none at first', () async {
    final seed = AppDatabase(NativeDatabase(file));
    await DriftGaiaRepository(seed).upsertChat(
      GaiaChat(
        id: 'c1',
        title: 'Plans',
        createdAt: now,
        updatedAt: now,
        lastMessageAt: now,
      ),
    );
    await seed.customStatement(
      'ALTER TABLE gaia_chats_table DROP COLUMN archived_at',
    );
    await seed.customStatement('PRAGMA user_version = 199');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftGaiaRepository(upgraded);
    final chat = (await repo.getChat('c1'))!;
    expect(chat.archivedAt, isNull);
    await repo.upsertChat(chat.copyWith(archivedAt: now));
    expect((await repo.getChat('c1'))!.archivedAt, now);
  });

  test('200→201 adds memory topics and recall history, every old memory '
      'Unsorted and unpinned', () async {
    final seed = AppDatabase(NativeDatabase(file));
    await DriftGaiaRepository(seed).upsertMemory(
      GaiaMemory(
        id: 'm1',
        text: 'Likes tea',
        projectId: 'p1',
        createdAt: now,
        updatedAt: now,
      ),
    );
    await seed.customStatement('DROP TABLE gaia_memory_topics_table');
    await seed.customStatement('DROP TABLE gaia_recall_history_table');
    for (final column in ['topic_ids_json', 'pinned', 'suggested_topic_json']) {
      await seed.customStatement(
        'ALTER TABLE gaia_memories_table DROP COLUMN $column',
      );
    }
    await seed.customStatement('PRAGMA user_version = 200');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftGaiaRepository(upgraded);
    final memory = (await repo.getMemory('m1'))!;
    expect(memory.text, 'Likes tea');
    expect(memory.projectId, 'p1');
    expect(memory.topicIds, isEmpty);
    expect(memory.pinned, isFalse);
    expect(memory.suggestedTopic, isNull);
    expect(await repo.listMemoryTopics(), isEmpty);
    await repo.upsertMemoryTopic(
      GaiaMemoryTopic(
        id: 'project-p1',
        name: 'Trip',
        projectId: 'p1',
        createdAt: now,
        updatedAt: now,
      ),
    );
    await repo.upsertMemory(memory.copyWith(topicIds: ['project-p1']));
    expect((await repo.getMemory('m1'))!.topicIds, ['project-p1']);
    expect((await repo.listMemoryTopics()).single.name, 'Trip');
    await upgraded.customStatement(
      "INSERT INTO gaia_recall_history_table (memory_id, chat_id, recalled_at) "
      "VALUES ('m1', 'c1', 0)",
    );
  });

  test('201→202 adds memory suggestion hints, none at first', () async {
    final seed = AppDatabase(NativeDatabase(file));
    await DriftGaiaRepository(
      seed,
    ).recordRecall('c1', ['m1'], DateTime.utc(2026, 11, 17));
    await seed.customStatement('DROP TABLE gaia_memory_hints_table');
    await seed.customStatement('PRAGMA user_version = 201');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftGaiaRepository(upgraded);
    expect(await repo.listMemoryHints(), isEmpty);
    expect((await repo.watchRecallHistory().first).single.memoryId, 'm1');
    await repo.putMemoryHint((
      kind: GaiaMemoryHintKind.pinLater,
      subject: 'm1',
      until: DateTime.utc(2026, 12, 17),
    ));
    expect(
      (await repo.listMemoryHints()).single.until,
      DateTime.utc(2026, 12, 17),
    );
  });

  test('205→206 adds the sweep suggestions and Tidy memories weekly, none '
      'and off at first', () async {
    final seed = AppDatabase(NativeDatabase(file));
    await DriftGaiaRepository(
      seed,
    ).upsertSettings(GaiaSettings.initial().copyWith(gaiaMd: 'Be brief.'));
    await seed.customStatement('DROP TABLE gaia_memory_suggestions_table');
    await seed.customStatement(
      'ALTER TABLE gaia_settings_table DROP COLUMN tidy_memories',
    );
    await seed.customStatement('PRAGMA user_version = 205');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftGaiaRepository(upgraded);
    final settings = await repo.getSettings();
    expect(settings.gaiaMd, 'Be brief.');
    expect(settings.tidyMemories, isFalse);
    await repo.upsertSettings(settings.copyWith(tidyMemories: true));
    expect((await repo.getSettings()).tidyMemories, isTrue);
    expect(await repo.listMemorySuggestions(), isEmpty);
    await repo.putMemorySuggestions([
      (
        id: 's1',
        kind: GaiaSuggestionKind.same,
        memoryIds: ['a', 'b'],
        topicIds: const [],
        text: 'One',
        why: 'Same',
        placement: null,
        madeAt: DateTime.utc(2026, 11, 25),
      ),
    ]);
    final stored = (await repo.listMemorySuggestions()).single;
    expect(stored.memoryIds, ['a', 'b']);
    expect(stored.madeAt, DateTime.utc(2026, 11, 25));
    await repo.deleteMemorySuggestions(['s1']);
    expect(await repo.listMemorySuggestions(), isEmpty);
  });

  test('206→207 adds the device that sweeps, none at first', () async {
    final seed = AppDatabase(NativeDatabase(file));
    await DriftGaiaRepository(seed).upsertSettings(
      GaiaSettings.initial().copyWith(gaiaMd: 'Be brief.', tidyMemories: true),
    );
    await seed.customStatement(
      'ALTER TABLE gaia_settings_table DROP COLUMN tidy_memories_device',
    );
    await seed.customStatement('PRAGMA user_version = 206');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftGaiaRepository(upgraded);
    final settings = await repo.getSettings();
    expect(settings.tidyMemories, isTrue);
    expect(settings.tidyMemoriesDevice, '');
    await repo.upsertSettings(settings.copyWith(tidyMemoriesDevice: 'pc-1'));
    expect((await repo.getSettings()).tidyMemoriesDevice, 'pc-1');
  });

  test('207→208 adds routines and their runs, none at first', () async {
    final seed = AppDatabase(NativeDatabase(file));
    await DriftGaiaRepository(seed).upsertSettings(GaiaSettings.initial());
    await seed.customStatement('DROP TABLE gaia_routines_table');
    await seed.customStatement('DROP TABLE gaia_runs_table');
    await seed.customStatement('PRAGMA user_version = 207');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftGaiaRepository(upgraded);
    expect(await repo.listRoutines(), isEmpty);
    expect(await repo.listRuns(), isEmpty);
    final now = DateTime.utc(2026, 11, 26);
    await repo.upsertRoutine(
      GaiaRoutine(
        id: 'r1',
        name: 'Job applier',
        instructions: 'Apply.',
        projectId: 'p1',
        createdAt: now,
        updatedAt: now,
      ),
    );
    expect((await repo.getRoutine('r1'))?.name, 'Job applier');
  });

  test('173→174 adds slash commands, none at first', () async {
    final seed = AppDatabase(NativeDatabase(file));
    await DriftGaiaRepository(
      seed,
    ).upsertSettings(GaiaSettings.initial().copyWith(gaiaMd: 'Be brief.'));
    await seed.customStatement(
      'ALTER TABLE gaia_settings_table DROP COLUMN commands_json',
    );
    await seed.customStatement('PRAGMA user_version = 173');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftGaiaRepository(upgraded);
    final settings = await repo.getSettings();
    expect(settings.gaiaMd, 'Be brief.');
    expect(settings.commands, isEmpty);

    await repo.upsertSettings(
      settings.copyWith(
        commands: [const GaiaCommand(name: 'fix', template: 'Fix: x')],
      ),
    );
    expect((await repo.getSettings()).commands.single.template, 'Fix: x');
  });

  test('174→175 adds rebound keys, none at first', () async {
    final seed = AppDatabase(NativeDatabase(file));
    await DriftGaiaRepository(
      seed,
    ).upsertSettings(GaiaSettings.initial().copyWith(gaiaMd: 'Be brief.'));
    await seed.customStatement(
      'ALTER TABLE gaia_settings_table DROP COLUMN keybinds_json',
    );
    await seed.customStatement('PRAGMA user_version = 174');
    await seed.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    final repo = DriftGaiaRepository(upgraded);
    final settings = await repo.getSettings();
    expect(settings.gaiaMd, 'Be brief.');
    expect(settings.keybinds, isEmpty);

    await repo.upsertSettings(
      settings.copyWith(keybinds: {'window': 'Ctrl+Alt+G'}),
    );
    expect((await repo.getSettings()).keybinds, {'window': 'Ctrl+Alt+G'});
  });
}
