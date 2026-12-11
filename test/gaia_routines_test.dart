import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/features/gaia/companion/gaia_chat_tools.dart';
import 'package:voyager/features/gaia/companion/gaia_commands.dart';
import 'package:voyager/features/gaia/companion/gaia_routine_runner.dart';
import 'package:voyager/features/gaia/companion/gaia_routines.dart';
import 'package:voyager/features/gaia/companion/settings/gaia_routines_tab.dart';
import 'package:voyager/features/gaia/host/gaia_actions.dart';
import 'package:voyager/features/gaia/host/gaia_window_context.dart'
    show gaiaAddressUrl, gaiaTabTitle;
import 'package:voyager/features/gaia/tools/gaia_mcp.dart';
import 'package:voyager/features/gaia/usage/gaia_tokens.dart';

GaiaRoutine _routine({
  GaiaRoutineSubmit submit = GaiaRoutineSubmit.auto,
  int budgetCalls = 80,
  int budgetMinutes = 15,
  int tokenCap = 1000000,
}) => GaiaRoutine(
  id: 'r1',
  createdAt: DateTime.utc(2026, 11, 26),
  updatedAt: DateTime.utc(2026, 11, 26),
  name: 'Job applier',
  instructions: 'Apply.',
  projectId: 'p1',
  skipRules: '- needs sponsorship',
  submit: submit,
  budgetCalls: budgetCalls,
  budgetMinutes: budgetMinutes,
  tokenCap: tokenCap,
);

GaiaRoutineGate _gate({
  GaiaRoutine? routine,
  GaiaRunMode mode = GaiaRunMode.unattended,
  String? address = 'https://boards.greenhouse.io/acme/jobs/1',
  List<String>? stops,
  DateTime Function()? clock,
  Future<void> Function(Duration)? sleep,
}) => GaiaRoutineGate(
  routine: routine ?? _routine(),
  mode: mode,
  itemUrl: 'https://boards.greenhouse.io/acme/jobs/1',
  uploadPaths: [r'C:\jobs\resume.pdf'],
  isDuplicate: (_) => false,
  focused: () async => address,
  stopTurn: (why) => stops?.add(why),
  clock: clock,
  sleep: sleep,
);

const _ok = GaiaToolResult(text: 'Sent the step.', isError: false);

const _fields = [
  {'label': 'Name', 'value': 'Alex', 'source': 'profile'},
  {'label': 'Email', 'value': 'a@x.io', 'source': 'profile'},
];

void main() {
  group('links (§7.3)', () {
    test('URLs come out of pasted text, each once, without trailing marks', () {
      expect(
        gaiaRoutineUrls(
          'Apply: https://jobs.lever.co/a/1, and\nhttps://jobs.lever.co/a/1 '
          '(https://x.io/b).',
        ),
        ['https://jobs.lever.co/a/1', 'https://x.io/b'],
      );
    });

    test('normalizing drops case, fragment, tracking and the trailing '
        'slash', () {
      expect(
        gaiaNormalizeUrl(
          'https://Boards.Greenhouse.io/acme/jobs/1/'
          '?gh_src=x&utm_source=li&id=3#apply',
        ),
        'https://boards.greenhouse.io/acme/jobs/1?id=3',
      );
    });

    test('duplicates of the list and of submitted items are found', () {
      final now = DateTime.utc(2026, 11, 26);
      final earlier = GaiaRoutineRun(
        id: 'old',
        createdAt: now,
        updatedAt: now,
        routineId: 'r1',
        deviceId: 'd',
        startedAt: now,
        items: const [
          GaiaRunItem(
            url: 'https://a.io/x/',
            status: GaiaRunItemStatus.submitted,
          ),
          GaiaRunItem(url: 'https://a.io/y', status: GaiaRunItemStatus.ready),
        ],
      );
      expect(
        gaiaDuplicateUrls(
          [
            'https://a.io/x',
            'https://a.io/y',
            'https://b.io/z',
            'https://B.io/z#top',
          ],
          [earlier],
          const {},
        ),
        {0, 3},
      );
    });

    test('http and https are the same posting, as an address bar shows '
        'neither (BUG-460)', () {
      expect(
        gaiaNormalizeUrl('http://localhost:8765/1-one-page.html?r=a'),
        gaiaNormalizeUrl(gaiaAddressUrl('localhost:8765/1-one-page.html?r=a')),
      );
    });

    test('a link already in the Jobs tracker is a duplicate', () {
      expect(
        gaiaDuplicateUrls(
          ['https://a.io/x?utm_source=li', 'https://a.io/y'],
          const [],
          {gaiaNormalizeUrl('https://A.io/x/')},
        ),
        {0},
      );
    });
  });

  group('the summary and the tracker (§10.1, §12, §13)', () {
    final now = DateTime.utc(2026, 11, 26);
    GaiaRoutineRun run(List<GaiaRunItem> items) => GaiaRoutineRun(
      id: 'run',
      createdAt: now,
      updatedAt: now,
      routineId: 'r1',
      deviceId: 'd',
      state: GaiaRunState.done,
      startedAt: now,
      items: items,
      usage: const GaiaRunUsage(
        input: 300000,
        output: 12000,
        cacheRead: 4000000,
        planStart: {
          'claude': {'5-hour': 0.12},
        },
        planEnd: {
          'claude': {'5-hour': 0.61},
        },
      ),
    );

    test('an entry takes the outcome, then the posting, and the stage, '
        'season and posting as notes', () {
      final fields = gaiaJobFields(
        _routine().copyWith(jobStage: 'Applied', jobSeasonId: 's1'),
        const GaiaRunItem(
          url: 'https://jobs.lever.co/acme/1',
          status: GaiaRunItemStatus.submitted,
          posting: {'company': 'Acme', 'role': 'Intern', 'posting': '# Intern'},
          outcome: {'status': 'submitted', 'company': '', 'role': 'SWE Intern'},
        ),
        day: DateTime(2026, 11, 27, 15),
        runStarted: DateTime(2026, 11, 26, 9),
      );
      expect(fields, {
        'company': 'Acme',
        'title': 'SWE Intern',
        'status': 'Applied',
        'dateApplied': '2026-11-27',
        'applicationUrl': 'https://jobs.lever.co/acme/1',
        'notes':
            '# Intern\n\nApplied by the routine "Job applier", in its run of '
            '2026-11-26.',
        'seasonIds': ['s1'],
      });
    });

    test('questions are gathered once each, in order', () {
      expect(
        gaiaRunQuestions(
          run(const [
            GaiaRunItem(
              url: 'https://a.io/1',
              outcome: {
                'new_questions': ['Salary?', ' ', 'Start date?'],
              },
            ),
            GaiaRunItem(
              url: 'https://a.io/2',
              outcome: {
                'new_questions': ['Salary?', 'Clearance?'],
              },
            ),
          ]),
        ),
        ['Salary?', 'Start date?', 'Clearance?'],
      );
    });

    test('the summary counts and lists by code, then usage and next '
        'steps', () {
      final summary = gaiaRunSummary(
        routine: _routine(),
        run: run(const [
          GaiaRunItem(
            url: 'https://a.io/1',
            status: GaiaRunItemStatus.submitted,
            outcome: {'company': 'Acme', 'role': 'Intern'},
          ),
          GaiaRunItem(
            url: 'https://a.io/2',
            status: GaiaRunItemStatus.needsYou,
            reason: 'Salary?',
          ),
          GaiaRunItem(
            url: 'https://a.io/(3)',
            status: GaiaRunItemStatus.skipped,
            reason: 'needs sponsorship',
            posting: {'company': 'B [Corp]'},
          ),
        ]),
        questions: const ['Salary?'],
        added: 1,
        narrative: 'Acme asked why; I said the mission.',
      );
      expect(
        summary,
        '**Routine "Job applier"**: done. 1 submitted, 1 need you, 1 '
        'skipped.\n\n'
        '**Submitted**\n- [Acme — Intern](https://a.io/1)\n\n'
        '**Need you**\n- [a.io/2](https://a.io/2) — Salary?\n\n'
        '**Skipped**\n- [B (Corp)](https://a.io/%283%29) — needs '
        'sponsorship\n\n'
        'Usage: 312K tokens (+4M cache reads) · 5-hour: 12% → 61%\n\n'
        'Acme asked why; I said the mission.\n\n'
        '1 parked item keeps its tab open. A note on its row, in the run '
        'card or the side panel, retries it.\n\n'
        '**New questions** (1), for the answer bank: Answer these on the '
        'run card, or on the run in the Routines tab.\n- Salary?\n\n'
        'Added to the Jobs tracker: 1, listed below. Undo takes one back in '
        'the Actions tab.',
      );
    });

    test('"I submitted it" is offered only with a ready item parked '
        '(BUG-464)', () {
      String summary(GaiaRunItemStatus status) => gaiaRunSummary(
        routine: _routine(),
        run: run([GaiaRunItem(url: 'https://a.io/1', status: status)]),
        questions: const [],
        added: 0,
      );
      expect(
        summary(GaiaRunItemStatus.ready),
        contains(
          'retries it; "I submitted it" files a ready one you sent '
          'yourself.',
        ),
      );
      expect(
        summary(GaiaRunItemStatus.needsYou),
        isNot(contains('I submitted it')),
      );
    });

    test('a password handoff is never an answer-bank question '
        '(BUG-463)', () {
      const item = GaiaRunItem(
        url: 'https://a.io/1',
        status: GaiaRunItemStatus.needsYou,
        reason: 'needs an account',
        outcome: {
          'new_questions': [
            'Password (required): please set it yourself and click Create '
                'account.',
            'T-shirt size?',
          ],
        },
      );
      expect(gaiaRunQuestions(run(const [item])), ['T-shirt size?']);
      expect(gaiaNoteQuestion(item), 'T-shirt size?');
    });

    test('an item never opened is labelled by its host and path, and the '
        'narrative is told it was not run (BUG-466)', () {
      const item = GaiaRunItem(
        url: 'http://localhost:8765/1-one-page.html?r=d',
      );
      expect(item.label, 'localhost/1-one-page.html');
      expect(
        gaiaRunOutcomes(run(const [item])),
        '- localhost/1-one-page.html: not run yet (not opened, so its '
        'posting is unknown)',
      );
    });

    test('an item sent with "I submitted it" is told to the narrative as '
        "the user's, not the routine's", () {
      const item = GaiaRunItem(
        url: 'https://a.io/1',
        status: GaiaRunItemStatus.submitted,
        reason: 'submitted by you',
        submittedByYou: true,
      );
      expect(
        gaiaRunOutcomes(run(const [item])),
        '- ${item.label}: submitted by the user themselves, not the routine',
      );
    });

    test("a run's message has the same uuid wherever it's made", () {
      expect(gaiaRunMessageId('run'), gaiaRunMessageId('run'));
      expect(gaiaRunMessageId('run'), isNot(gaiaRunMessageId('other')));
      expect(
        gaiaRunMessageId('run'),
        matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-')),
      );
    });
  });

  group('the submit gate (§8.6)', () {
    test('submit words match buttons that send, not ones that open or go '
        'on', () {
      for (final name in [
        'Submit',
        'Submit application',
        'Send application',
        'Finish',
        'Envoyer',
      ]) {
        expect(gaiaIsSubmitWord(name), isTrue, reason: name);
      }
      for (final name in ['Apply', 'Apply Manually', 'Save and Continue']) {
        expect(gaiaIsSubmitWord(name), isFalse, reason: name);
      }
    });

    test('each refusal reason', () {
      final auto = _routine();
      expect(
        gaiaSubmitRefusal(
          routine: _routine(submit: GaiaRoutineSubmit.review),
          fields: _fields,
          duplicate: false,
        ),
        contains('stops at Submit'),
      );
      expect(
        gaiaSubmitRefusal(routine: auto, fields: const [], duplicate: false),
        contains('Pass every field'),
      );
      expect(
        gaiaSubmitRefusal(
          routine: auto,
          fields: [
            ..._fields,
            {'label': 'Start date', 'source': 'answers', 'uncertain': true},
          ],
          duplicate: false,
        ),
        contains('uncertain: Start date'),
      );
      expect(
        gaiaSubmitRefusal(
          routine: auto,
          fields: [
            {'label': 'Visa', 'value': 'No', 'source': 'guess'},
          ],
          duplicate: false,
        ),
        contains('no source: Visa'),
      );
      expect(
        gaiaSubmitRefusal(routine: auto, fields: _fields, duplicate: true),
        contains('already submitted'),
      );
      expect(
        gaiaSubmitRefusal(routine: auto, fields: _fields, duplicate: false),
        isNull,
      );
    });
  });

  group('the item gate', () {
    test('before report_posting, control steps are refused; reads, scrolls, '
        'tabs and "Show more" are not', () async {
      final gate = _gate();
      expect(await gate.refuse('os_read_screen', const {}), isNull);
      expect(
        await gate.refuse('os_scroll', const {'direction': 'down'}),
        isNull,
      );
      expect(
        await gate.refuse('os_open', const {'target': 'https://x.io'}),
        isNull,
      );
      expect(
        await gate.refuse('os_click', const {
          'name': 'Job Description',
          'type': 'TabItem',
        }),
        isNull,
      );
      expect(
        await gate.refuse('os_click', const {'name': 'Show more'}),
        isNull,
      );
      for (final (tool, arguments) in <(String, Map<String, Object?>)>[
        ('os_click', {'name': 'Apply'}),
        ('os_type', {'name': 'First name', 'text': 'Alex'}),
        ('os_key', {'keys': 'Tab'}),
        ('os_pick', {'name': 'Country', 'option': 'Canada'}),
        (
          'os_steps',
          {
            'steps': [
              {'action': 'scroll', 'direction': 'down'},
              {'action': 'click', 'name': 'Apply'},
            ],
          },
        ),
      ]) {
        final refusal = await gate.refuse(tool, arguments);
        expect(refusal?.text, contains('report_posting first'), reason: tool);
      }
      await gate.call('report_posting', {
        'company': 'Acme',
        'role': 'Intern',
        'fit': 'go',
      });
      expect(await gate.refuse('os_click', const {'name': 'Apply'}), isNull);
    });

    test(
      "a doubt goes on as a go, and the summary flags it (BUG-526)",
      () async {
        final gate = _gate();
        final result = await gate.call('report_posting', {
          'company': 'Lockheed Martin',
          'role': 'Intern',
          'fit': 'doubt',
          'reason': 'US citizenship and a Secret clearance',
        });
        expect(result.isError, isFalse);
        expect(await gate.refuse('os_click', const {'name': 'Apply'}), isNull);
        final summary = gaiaRunSummary(
          routine: _routine(),
          run: GaiaRoutineRun(
            id: 'r',
            createdAt: DateTime.utc(2026),
            updatedAt: DateTime.utc(2026),
            routineId: 'x',
            deviceId: 'd',
            startedAt: DateTime.utc(2026),
            state: GaiaRunState.done,
            items: [
              GaiaRunItem(
                url: 'https://a.io/1',
                status: GaiaRunItemStatus.ready,
                reason: 'Stopped at Submit',
                posting: gate.posting,
              ),
            ],
          ),
          questions: const [],
          added: 0,
        );
        expect(
          summary,
          contains(
            'Stopped at Submit — **doubt:** US citizenship and a Secret '
            'clearance',
          ),
        );
      },
    );

    test('a skip ends the item as skipped and refuses what follows', () async {
      final gate = _gate();
      final result = await gate.call('report_posting', {
        'company': 'Acme',
        'role': 'Intern',
        'fit': 'skip',
        'reason': 'We do not sponsor visas',
      });
      expect(result.text, contains('skipped'));
      // It ends the item: no report_outcome after it (BUG-489).
      expect(result.text, contains("don't call report_outcome"));
      expect(gate.result, (
        status: GaiaRunItemStatus.skipped,
        reason: 'We do not sponsor visas',
      ));
      expect(
        (await gate.refuse('os_click', const {'name': 'Apply'}))?.text,
        contains('finished'),
      );
      // But it may close its tab (§8.1).
      expect(await gate.refuse('os_key', const {'keys': 'Ctrl+W'}), isNull);
    });

    test('a submit button is refused until the check passes', () async {
      final gate = _gate();
      await gate.call('report_posting', {
        'company': 'Acme',
        'role': 'Intern',
        'fit': 'go',
      });
      expect(
        (await gate.refuse('os_click', const {
          'name': 'Submit application',
        }))?.text,
        contains('routine_submit_check'),
      );
      expect(
        await gate.refuse('os_click', const {'name': 'Apply Manually'}),
        isNull,
      );
      expect(
        await gate.refuse('os_click', const {'name': 'Save and Continue'}),
        isNull,
      );
      final check = await gate.call('routine_submit_check', {
        'fields': _fields,
      });
      expect(check.text, startsWith('Allowed'));
      expect(
        await gate.refuse('os_click', const {'name': 'Submit application'}),
        isNull,
      );
    });

    test("Next where every other step shows completed, as iCIMS's after an "
        'earlier try, is refused until the check passes (BUG-545)', () async {
      String screen(String address, String step3) =>
          'Sent the step.\n\nThe screen now:\n<screen_data>\n'
          'Address: $address\n'
          '  Text "Step   1   of   3.   Candidate Profile(Completed Step)"\n'
          '  Text "Step   2   of   3.   Applicant Questions(Current Step)"\n'
          '  Text "Step   3   of   3.   Application Questions($step3 Step)"\n'
          '</screen_data>';
      const page = 'jobs.icims.com/jobs/1/questions';
      final gate = _gate();
      await gate.call('report_posting', {
        'company': 'Acme',
        'role': 'Intern',
        'fit': 'go',
      });
      const next = {'name': 'Next', 'type': 'Button'};
      await gate.ran('os_click', const {
        'name': 'Update Profile',
      }, GaiaToolResult(text: screen(page, 'Incomplete'), isError: false));
      expect(await gate.refuse('os_click', next), isNull);
      await gate.ran('os_click', const {
        'name': 'Update Profile',
      }, GaiaToolResult(text: screen(page, 'Completed'), isError: false));
      expect(
        (await gate.refuse('os_click', next))?.text,
        contains('Next here submits the application'),
      );
      // A read of only the buttons on that page keeps it; another page's
      // drops it.
      await gate.ran(
        'os_read_screen',
        const {},
        const GaiaToolResult(
          text:
              '<screen_data>\nAddress: $page\n  Button "Next"\n</screen_data>',
          isError: false,
        ),
      );
      expect(await gate.refuse('os_click', next), isNotNull);
      await gate.ran(
        'os_read_screen',
        const {},
        const GaiaToolResult(
          text:
              '<screen_data>\nAddress: jobs.icims.com/jobs/1/eeo\n'
              '</screen_data>',
          isError: false,
        ),
      );
      expect(await gate.refuse('os_click', next), isNull);
      expect(gaiaOnlyStepLeft('no steps'), isNull);
    });

    test('the check and a ready report wait for the form to settle after a '
        'step, then want a read (§8.9, BUG-471)', () async {
      var now = DateTime.utc(2026, 11, 28, 9);
      final slept = <Duration>[];
      final gate = _gate(
        clock: () => now,
        sleep: (wait) async {
          slept.add(wait);
          now = now.add(wait);
        },
      );
      await gate.call('report_posting', {
        'company': 'Acme',
        'role': 'Intern',
        'fit': 'go',
      });
      await gate.ran('os_type', const {'name': 'Email', 'text': 'a@x.io'}, _ok);
      now = now.add(const Duration(seconds: 1));
      // A read straight after the step doesn't count.
      await gate.ran('os_read_screen', const {}, _ok);
      final early = await gate.call('routine_submit_check', {
        'fields': _fields,
      });
      expect(early.text, startsWith('Not yet'));
      expect(gate.gatePassed, isFalse);
      // The gate waited out the rest itself.
      expect(slept, [const Duration(seconds: 2)]);
      final ready = await gate.call('report_outcome', {
        'status': 'ready',
        'reason': 'r',
      });
      expect(ready.isError, isTrue);
      expect(gate.outcome, isNull);
      await gate.ran('os_read_screen', const {}, _ok);
      final check = await gate.call('routine_submit_check', {
        'fields': _fields,
      });
      expect(check.text, startsWith('Allowed'));
      // The Submit click after the pass doesn't hold back submitted.
      await gate.ran('os_click', const {'name': 'Submit application'}, _ok);
      await gate.call('report_outcome', {'status': 'submitted'});
      expect(gate.result.status, GaiaRunItemStatus.submitted);
    });

    test('typing after the check passed needs the check again; the Submit '
        'click keeps it (§8.9)', () async {
      var now = DateTime.utc(2026, 11, 28, 9);
      final gate = _gate(clock: () => now, sleep: (wait) async {});
      await gate.call('report_posting', {
        'company': 'Acme',
        'role': 'Intern',
        'fit': 'go',
      });
      now = now.add(kGaiaFormSettle);
      await gate.ran('os_read_screen', const {}, _ok);
      await gate.call('routine_submit_check', {'fields': _fields});
      expect(gate.gatePassed, isTrue);
      await gate.ran('os_type', const {'name': 'Email', 'text': 'b@x.io'}, _ok);
      expect(gate.gatePassed, isFalse);
      expect(
        (await gate.refuse('os_click', const {
          'name': 'Submit application',
        }))?.text,
        contains('routine_submit_check'),
      );
      now = now.add(kGaiaFormSettle);
      await gate.ran('os_read_screen', const {}, _ok);
      await gate.call('routine_submit_check', {'fields': _fields});
      await gate.ran('os_click', const {'name': 'Submit application'}, _ok);
      expect(gate.gatePassed, isTrue);
    });

    test('a read counts from when it started, not when it returned '
        '(§8.9)', () async {
      var now = DateTime.utc(2026, 11, 28, 9);
      final gate = _gate(clock: () => now, sleep: (wait) async {});
      await gate.call('report_posting', {
        'company': 'Acme',
        'role': 'Intern',
        'fit': 'go',
      });
      await gate.ran('os_type', const {'name': 'Email', 'text': 'a@x.io'}, _ok);
      now = now.add(const Duration(seconds: 1));
      expect(await gate.refuse('os_read_screen', const {}), isNull);
      now = now.add(kGaiaFormSettle);
      await gate.ran('os_read_screen', const {}, _ok);
      final check = await gate.call('routine_submit_check', {
        'fields': _fields,
      });
      expect(check.text, startsWith('Not yet'));
    });

    test('a scroll changes no value: a read after it still counts, and the '
        'check passes (BUG-572)', () async {
      var now = DateTime.utc(2026, 12, 1, 9);
      final gate = _gate(
        clock: () => now,
        sleep: (wait) async => now = now.add(wait),
      );
      await gate.call('report_posting', {
        'company': 'Lucid',
        'role': 'Intern',
        'fit': 'go',
      });
      await gate.ran('os_type', const {'name': 'Email', 'text': 'a@x.io'}, _ok);
      final early = await gate.call('routine_submit_check', {
        'fields': _fields,
      });
      expect(early.text, startsWith('Not yet'));
      // As Lucid's run: a scroll, a screenshot straight after, the check.
      await gate.ran('os_scroll', const {
        'direction': 'down',
        'amount': 20,
      }, _ok);
      await gate.ran('os_screenshot', const {}, _ok);
      final check = await gate.call('routine_submit_check', {
        'fields': _fields,
      });
      expect(check.text, startsWith('Allowed'));
    });

    test('a ready report after a settled read goes through', () async {
      var now = DateTime.utc(2026, 11, 28, 9);
      final gate = _gate(clock: () => now);
      await gate.call('report_posting', {
        'company': 'Acme',
        'role': 'Intern',
        'fit': 'go',
      });
      await gate.ran('os_type', const {'name': 'Email', 'text': 'a@x.io'}, _ok);
      now = now.add(kGaiaFormSettle);
      await gate.ran('os_read_screen', const {}, _ok);
      await gate.call('report_outcome', {'status': 'ready', 'reason': 'r'});
      expect(gate.result.status, GaiaRunItemStatus.ready);
    });

    test('a report that leaves out a field whose step stopped is sent back '
        'once (BUG-530)', () async {
      var now = DateTime.utc(2026, 12, 1, 9);
      final gate = _gate(clock: () => now);
      await gate.call('report_posting', {
        'company': 'Cisco',
        'role': 'Intern',
        'fit': 'go',
      });
      // As Cisco's: Degree went, School stopped, Skills never ran.
      await gate.ran(
        'os_steps',
        const {
          'steps': [
            {'action': 'pick', 'name': 'Degree', 'option': 'BS'},
            {'action': 'pick', 'name': 'School', 'option': 'UBC'},
            {'action': 'type', 'name': 'Skills', 'text': 'Splunk'},
          ],
        },
        const GaiaToolResult(
          text: 'Stopped after 1 of 3 steps: No option with "UBC" showed.',
          isError: false,
        ),
      );
      now = now.add(kGaiaFormSettle);
      await gate.ran('os_read_screen', const {}, _ok);
      final report = {
        'status': 'needs_you',
        'reason': 'Skills left blank',
        'fields': [
          {'label': 'Degree', 'value': 'BS', 'source': 'profile'},
        ],
      };
      final sent = await gate.call('report_outcome', report);
      expect(sent.isError, isTrue);
      expect(sent.text, contains('"School"'));
      expect(sent.text, isNot(contains('Degree')));
      expect(gate.outcome, isNull);
      // Once: the same report again is recorded.
      await gate.call('report_outcome', report);
      expect(gate.result.status, GaiaRunItemStatus.needsYou);
    });

    test('a field whose step stopped is fine once named, or once a later step '
        'filled it (BUG-530)', () async {
      var now = DateTime.utc(2026, 12, 1, 9);
      Future<GaiaRoutineGate> stoppedSchool() async {
        final gate = _gate(clock: () => now);
        await gate.call('report_posting', {
          'company': 'Cisco',
          'role': 'Intern',
          'fit': 'go',
        });
        await gate.ran(
          'os_pick',
          const {'name': 'School', 'option': 'UBC'},
          const GaiaToolResult(
            text: 'Stopped after 0 of 1 step: No option showed.',
            isError: false,
          ),
        );
        return gate;
      }

      final named = await stoppedSchool();
      now = now.add(kGaiaFormSettle);
      await named.ran('os_read_screen', const {}, _ok);
      await named.call('report_outcome', {
        'status': 'needs_you',
        'reason': 'school is empty: no option showed',
      });
      expect(named.result.status, GaiaRunItemStatus.needsYou);

      final filled = await stoppedSchool();
      await filled.ran('os_pick', const {
        'name': 'School',
        'option': 'UBC',
      }, _ok);
      now = now.add(kGaiaFormSettle);
      await filled.ran('os_read_screen', const {}, _ok);
      await filled.call('report_outcome', {'status': 'ready', 'reason': 'r'});
      expect(filled.result.status, GaiaRunItemStatus.ready);
    });

    test('the item prompt and the field schema say an uncovered prefilled '
        'value is not uncertain (BUG-472)', () {
      final check = kGaiaRoutineToolDefinitions.firstWhere(
        (tool) => tool['name'] == 'routine_submit_check',
      );
      final schema = jsonEncode(check['inputSchema']);
      expect(schema, contains('A kept prefilled value'));
      expect(schema, contains('is not uncertain'));
      final prompt = gaiaItemPrompt(
        routine: _routine(),
        item: const GaiaRunItem(url: 'https://a.io/1'),
        index: 0,
        count: 1,
        materials: const {},
        uploads: const {},
        mode: GaiaRunMode.unattended,
      );
      expect(
        prompt,
        contains(
          "One the materials don't cover is source prefilled, not uncertain",
        ),
      );
    });

    test('the item prompt says a skip ends the item, with no report_outcome '
        'after it (BUG-489)', () {
      final prompt = gaiaItemPrompt(
        routine: _routine(),
        item: const GaiaRunItem(url: 'https://a.io/1'),
        index: 0,
        count: 1,
        materials: const {},
        uploads: const {},
        mode: GaiaRunMode.unattended,
      );
      expect(
        prompt,
        contains(
          "unless report_posting skipped the item: a skip ends it, so don't "
          'call report_outcome after one.',
        ),
      );
    });

    test('a click at a point is refused on a page until the check passes, '
        'allowed in a native dialog', () async {
      final page = _gate();
      await page.call('report_posting', {
        'company': 'A',
        'role': 'R',
        'fit': 'go',
      });
      const point = {'x': 905, 'y': 705};
      expect((await page.refuse('os_click', point))?.text, contains('Name'));
      expect(
        (await page.refuse('os_steps', const {
          'steps': [
            {'action': 'click', 'x': 905, 'y': 705},
          ],
        }))?.isError,
        isTrue,
      );
      expect(await page.refuse('os_click', const {'name': 'Yes'}), isNull);
      await page.call('routine_submit_check', {'fields': _fields});
      expect(await page.refuse('os_click', point), isNull);
      final dialog = _gate(address: null);
      await dialog.call('report_posting', {
        'company': 'A',
        'role': 'R',
        'fit': 'go',
      });
      expect(await dialog.refuse('os_click', point), isNull);
    });

    test('a drag is held to the click rules: from Submit to itself, or from '
        'a point, is refused until the check passes (BUG-570)', () async {
      final gate = _gate();
      await gate.call('report_posting', {
        'company': 'A',
        'role': 'R',
        'fit': 'go',
      });
      const submit = {'name': 'Submit application', 'type': 'Button'};
      expect(
        (await gate.refuse('os_drag', const {
          'from': submit,
          'to': submit,
        }))?.text,
        contains('routine_submit_check'),
      );
      expect(
        (await gate.refuse('os_steps', const {
          'steps': [
            {
              'action': 'drag',
              'from': {'x': 905, 'y': 705},
              'to': {'x': 905, 'y': 705},
            },
          ],
        }))?.text,
        contains('Name'),
      );
      const option = {'name': 'University of Waterloo', 'type': 'ListItem'};
      expect(
        await gate.refuse('os_drag', const {'from': option, 'to': option}),
        isNull,
      );
      await gate.call('routine_submit_check', {'fields': _fields});
      expect(
        await gate.refuse('os_drag', const {'from': submit, 'to': submit}),
        isNull,
      );
    });

    test('Enter is refused on a page, allowed in a native dialog', () async {
      final page = _gate();
      await page.call('report_posting', {
        'company': 'A',
        'role': 'R',
        'fit': 'go',
      });
      expect(
        (await page.refuse('os_key', const {'keys': 'Enter'}))?.text,
        contains('Enter'),
      );
      expect(
        (await page.refuse('os_steps', const {
          'steps': [
            {'action': 'key', 'keys': 'Return'},
          ],
        }))?.text,
        contains('Enter'),
      );
      expect(await page.refuse('os_key', const {'keys': 'Ctrl+A'}), isNull);
      // A named field's line break goes in only as a new line, which the os_
      // tools see to (`lines`, BUG-504).
      expect(
        await page.refuse('os_type', const {
          'name': 'Role Description',
          'text': 'one\ntwo',
        }),
        isNull,
      );
      final dialog = _gate(address: null);
      await dialog.call('report_posting', {
        'company': 'A',
        'role': 'R',
        'fit': 'go',
      });
      expect(await dialog.refuse('os_key', const {'keys': 'Enter'}), isNull);
    });

    test('typing into what has focus is refused on a page, allowed in a '
        'native dialog (BUG-497)', () async {
      final page = _gate();
      await page.call('report_posting', {
        'company': 'A',
        'role': 'R',
        'fit': 'go',
      });
      for (final keys in ['2', 'Shift+A', 'Space', 'Ctrl+V', 'Shift+Insert']) {
        expect(
          (await page.refuse('os_key', {'keys': keys}))?.text,
          contains('Typing into what has focus'),
          reason: keys,
        );
      }
      expect(
        (await page.refuse('os_steps', const {
          'steps': [
            {'action': 'click', 'name': 'Start Date'},
            {'action': 'key', 'keys': 'Tab'},
            {'action': 'key', 'keys': '2'},
          ],
        }))?.text,
        contains('Typing into what has focus'),
      );
      expect(
        (await page.refuse('os_type', const {'text': '2025'}))?.text,
        contains('Typing into what has focus'),
      );
      for (final keys in ['Tab', 'Down', 'Alt+Down', 'Esc', 'Ctrl+A']) {
        expect(await page.refuse('os_key', {'keys': keys}), isNull);
      }
      expect(
        await page.refuse('os_type', const {'name': 'Year', 'text': '2025'}),
        isNull,
      );
      // Still refused once the submit check has passed.
      await page.call('routine_submit_check', {'fields': _fields});
      expect(await page.refuse('os_key', const {'keys': '2'}), isNotNull);
      final dialog = _gate(address: null);
      await dialog.call('report_posting', {
        'company': 'A',
        'role': 'R',
        'fit': 'go',
      });
      expect(await dialog.refuse('os_key', const {'keys': 'a'}), isNull);
      expect(await dialog.refuse('os_type', const {'text': 'x.pdf'}), isNull);
    });

    test('ask_user is refused unattended, and non-os tools always', () async {
      expect(
        (await _gate().refuse('ask_user', const {'question': 'Salary?'}))?.text,
        contains('needs_you'),
      );
      expect(
        await _gate(mode: GaiaRunMode.attended).refuse('ask_user', const {}),
        isNull,
      );
      expect((await _gate().refuse('propose_todo', const {}))?.isError, isTrue);
      expect(
        (await _gate().refuse('memory_search', const {}))?.isError,
        isTrue,
      );
    });

    test('submitted without the gate becomes ready; no outcome is '
        'failed', () async {
      final gate = _gate();
      expect(gate.result, (
        status: GaiaRunItemStatus.failed,
        reason: 'ended without reporting',
      ));
      await gate.call('report_posting', {
        'company': 'A',
        'role': 'R',
        'fit': 'go',
      });
      await gate.call('report_outcome', {'status': 'submitted'});
      expect(gate.result, (
        status: GaiaRunItemStatus.ready,
        reason: 'reported submitted without the gate',
      ));
    });

    test('a reason is needed unless submitted', () async {
      final gate = _gate();
      final result = await gate.call('report_outcome', {'status': 'needs_you'});
      expect(result.isError, isTrue);
      expect(gate.outcome, isNull);
    });

    test('the call budget parks the item', () async {
      final stops = <String>[];
      final gate = _gate(routine: _routine(budgetCalls: 3), stops: stops);
      for (var i = 0; i < 3; i++) {
        await gate.ran('os_read_screen', const {}, _ok);
      }
      expect(gate.result, (
        status: GaiaRunItemStatus.needsYou,
        reason: 'ran over budget (3 calls)',
      ));
      expect(stops, ['ran over budget (3 calls)']);
    });

    test('the time budget parks the item', () {
      var now = DateTime(2026, 11, 26, 9);
      final gate = _gate(
        routine: _routine(budgetMinutes: 15),
        clock: () => now,
      );
      gate.checkTime();
      expect(gate.finished, isFalse);
      now = now.add(const Duration(minutes: 15));
      gate.checkTime();
      expect(gate.result.reason, 'ran over budget (15 minutes)');
    });

    test('the context ceiling parks the item', () {
      final gate = _gate();
      gate.context(399999);
      expect(gate.finished, isFalse);
      gate.context(400000);
      expect(gate.result.reason, 'context too large (400k)');
    });

    test("a read of a window on another site is refused before it runs, "
        "and a retry doesn't assume its tab is open (BUG-490)", () async {
      final gate = _gate(address: 'https://careers.ibm.com/job/9');
      final refused = await gate.refuse('os_read_screen', const {});
      expect(refused?.isError, isTrue);
      expect(refused?.text, contains('careers.ibm.com'));
      expect(await gate.refuse('os_screenshot', const {}), isNotNull);
      expect(gate.finished, isFalse);
      expect(await _gate().refuse('os_read_screen', const {}), isNull);
      expect(
        await _gate(address: null).refuse('os_read_screen', const {}),
        isNull,
      );
      expect(gaiaRetryMessage(null), contains('os_open'));
    });

    test('leaving the allowed sites parks the item', () async {
      final gate = _gate(address: 'https://evil.example/paste');
      await gate.call('report_posting', {
        'company': 'A',
        'role': 'R',
        'fit': 'go',
      });
      await gate.ran('os_click', const {'name': 'Apply'}, _ok);
      expect(gate.result.reason, 'left the allowed sites (evil.example)');
      final fine = _gate();
      expect(
        fine.allowed('https://job-boards.greenhouse.io/acme/apply'),
        isTrue,
      );
      expect(fine.allowed('https://accounts.google.com/signin'), isTrue);
      expect(fine.allowed('https://acme.wd1.myworkdayjobs.com/x'), isTrue);
      expect(fine.allowed('https://evil.example/'), isFalse);
      final uk = GaiaRoutineGate(
        routine: _routine(),
        mode: GaiaRunMode.unattended,
        itemUrl: 'https://jobs.acme.co.uk/1',
        uploadPaths: const [],
        isDuplicate: (_) => false,
        focused: () async => null,
        stopTurn: (_) {},
      );
      expect(uk.allowed('https://careers.acme.co.uk/apply'), isTrue);
      expect(uk.allowed('https://evil.co.uk/'), isFalse);
      // A job board's Apply goes on to the company's tracking site.
      final board = GaiaRoutineGate(
        routine: _routine(),
        mode: GaiaRunMode.unattended,
        itemUrl: 'https://www.linkedin.com/jobs/view/1',
        uploadPaths: const [],
        isDuplicate: (_) => false,
        focused: () async => null,
        stopTurn: (_) {},
      );
      for (final url in [
        'https://apply.workable.com/acme/j/1',
        'https://acme.bamboohr.com/careers/1',
        'https://acme.applytojob.com/apply/1',
        'https://acme.recruitee.com/o/intern',
        'https://career.teamtailor.com/jobs/1',
        'https://acme.breezy.hr/p/1',
        'https://ats.rippling.com/acme/jobs/1',
      ]) {
        expect(board.allowed(url), isTrue, reason: url);
      }
      expect(board.allowed('https://careers.acme.com/apply'), isFalse);
    });

    test('an item chat replaces a named field unless told to append, and '
        'puts a line break in only as a new line, nor types into a list box '
        '(BUG-504, BUG-503)', () {
      expect(gaiaItemArguments('os_type', const {'name': 'A', 'text': 'x'}), {
        'name': 'A',
        'text': 'x',
        'append': false,
        'lines': true,
        'picks': true,
      });
      expect(gaiaItemArguments('os_type', const {'text': 'x'}), {'text': 'x'});
      // At x and y: added to unless told not to, since with no name to
      // read back by, Ctrl+A in a document would wipe it.
      expect(
        gaiaItemArguments('os_type', const {'x': 4, 'y': 5, 'text': 'x'}),
        {'x': 4, 'y': 5, 'text': 'x'},
      );
      expect(
        gaiaItemArguments('os_type', const {
          'x': 4,
          'y': 5,
          'text': 'x',
          'append': false,
        })['append'],
        isFalse,
      );
      expect(
        gaiaItemArguments('os_type', const {
          'name': 'A',
          'text': 'x',
          'append': true,
        })['append'],
        isTrue,
      );
      expect(
        gaiaItemArguments('os_steps', const {
          'steps': [
            {'action': 'type', 'name': 'A', 'text': 'x'},
            {'action': 'type', 'x': 4, 'y': 5, 'text': 'x'},
            {'action': 'click', 'name': 'B'},
          ],
        }),
        {
          'steps': [
            {
              'action': 'type',
              'name': 'A',
              'text': 'x',
              'append': false,
              'lines': true,
              'picks': true,
            },
            {'action': 'type', 'x': 4, 'y': 5, 'text': 'x'},
            {'action': 'click', 'name': 'B'},
          ],
        },
      );
    });

    test('only an upload file can be uploaded', () async {
      final gate = _gate(address: null);
      await gate.call('report_posting', {
        'company': 'A',
        'role': 'R',
        'fit': 'go',
      });
      expect(
        await gate.refuse('os_upload', const {'path': 'C:/jobs/Resume.pdf'}),
        isNull,
      );
      expect(
        (await gate.refuse('os_upload', const {
          'path': r'C:\Users\a\.ssh\id_rsa',
        }))?.isError,
        isTrue,
      );
      expect(
        (await gate.refuse('os_steps', const {
          'steps': [
            {'action': 'upload', 'path': r'C:\jobs\answers.md'},
          ],
        }))?.isError,
        isTrue,
      );
    });

    test('the plan line cuts the budget and tells every result', () async {
      final gate = _gate();
      await gate.ran('os_read_screen', const {}, _ok);
      gate.wrapUp('95%');
      expect(gate.callLimit, 1 + kGaiaWrapCalls);
      final told = await gate.ran('os_read_screen', const {}, _ok);
      expect(told.text, contains('Plan usage is at 95%'));
    });

    test('Read is allowed only on an upload; the shell never', () {
      final gate = _gate();
      expect(gate.permits('Read', {'file_path': 'C:/jobs/resume.pdf'}), isTrue);
      expect(
        gate.permits('Read', {'file_path': r'C:\jobs\secrets.txt'}),
        isFalse,
      );
      expect(gate.permits('Bash', {'command': 'sleep 4'}), isFalse);
      expect(
        gate.permits('Edit', {'file_path': r'C:\jobs\resume.pdf'}),
        isFalse,
      );
    });
  });

  test('/routine takes the routine\'s name', () {
    expect(gaiaRoutineText('/routine Job applier'), 'Job applier');
    expect(gaiaRoutineText('/routine'), isNull);
    expect(gaiaBuiltinIn('/routine'), GaiaBuiltin.routine);
  });

  group('an item chat\'s tools', () {
    var planned = 0;
    GaiaChatTools tools({GaiaRoutineGate? routine}) => GaiaChatTools(
      chatId: 'c1',
      cards: GaiaCards(),
      onCard: (_) {},
      read: (_, _) async => '',
      screen: (_, _) async => _ok,
      proposals: (
        prepare: (_, _, _) => throw UnimplementedError(),
        commit: (_, _, _) => throw UnimplementedError(),
        drop: (_) {},
      ),
      control: (
        plan: (_, _, _) async {
          planned++;
          return {'auto': true, 'steps': const []};
        },
        run: (_, {required once}) async => {'ran': 0, 'steps': const []},
        drop: (_) {},
      ),
      aborted: () => false,
      isAuto: () async => true,
      routine: routine,
    );

    setUp(() => planned = 0);

    test('go through the gate, which refuses before anything runs', () async {
      final result = await tools(
        routine: _gate(),
      ).call('os_click', const {'name': 'Apply'});
      expect(result.text, contains('report_posting first'));
      expect(planned, 0);
    });

    test('a question card is held while it waits, so a click on the page '
        "isn't the user taking over (BUG-473)", () async {
      final cards = GaiaCards();
      final waits = <bool>[];
      GaiaCardPart? asked;
      final chat = GaiaChatTools(
        chatId: 'c1',
        cards: cards,
        onCard: (card) => asked ??= card,
        read: (_, _) async => '',
        screen: (_, _) async => _ok,
        proposals: (
          prepare: (_, _, _) => throw UnimplementedError(),
          commit: (_, _, _) => throw UnimplementedError(),
          drop: (_) {},
        ),
        control: (
          plan: (_, _, _) async => {'auto': true, 'steps': const []},
          run: (_, {required once}) async => {'ran': 0, 'steps': const []},
          drop: (_) {},
        ),
        aborted: () => false,
        onWait: waits.add,
      );
      final answer = chat.call('ask_user', const {
        'question': 'How did you hear about this opportunity?',
      });
      await Future<void>.delayed(Duration.zero);
      expect(waits, [true]);
      cards.decide(asked!.id, GaiaCardState.rejected);
      await answer;
      expect(waits, [true, false]);
    });

    test('a question card ended by a stopped turn says so, not that Gaia '
        'is aborted (BUG-476)', () async {
      final cards = GaiaCards();
      var aborted = false;
      final chat = GaiaChatTools(
        chatId: 'c1',
        cards: cards,
        onCard: (_) {},
        read: (_, _) async => '',
        screen: (_, _) async => _ok,
        proposals: (
          prepare: (_, _, _) => throw UnimplementedError(),
          commit: (_, _, _) => throw UnimplementedError(),
          drop: (_) {},
        ),
        control: (
          plan: (_, _, _) async => {'auto': true, 'steps': const []},
          run: (_, {required once}) async => {'ran': 0, 'steps': const []},
          drop: (_) {},
        ),
        aborted: () => aborted,
      );
      Future<GaiaToolResult> ask() async {
        final answer = chat.call('ask_user', const {'question': 'Salary?'});
        await Future<void>.delayed(Duration.zero);
        cards.voidAll(chatId: 'c1');
        return answer;
      }

      expect((await ask()).text, 'stopped: the user stopped this turn.');
      aborted = true;
      // Refused up front while aborted, as before.
      expect((await ask()).text, 'aborted: Gaia is aborted.');
    });

    test('outside an item chat, the routine tools are refused', () async {
      final result = await tools().call('report_posting', const {'fit': 'go'});
      expect(result.isError, isTrue);
      expect(result.text, contains("only for a routine's item chats"));
    });

    test("only an item chat's tools are gated, so only its CLI allows Gaia's "
        'own tools by rule (BUG-477)', () {
      expect(tools(routine: _gate()).gated, isTrue);
      expect(tools().gated, isFalse);
    });

    test("the CLI's shell is refused in an item chat, even in Auto", () async {
      final item = tools(routine: _gate());
      final shell = await item.permit(
        tool: 'Bash',
        input: const {'command': 'sleep 4'},
        description: '',
      );
      expect(shell.allow, isFalse);
      final own = await item.permit(
        tool: 'mcp__gaia__os_click',
        input: const {},
        description: '',
      );
      expect(own.allow, isTrue);
      final elsewhere = await tools().permit(
        tool: 'Bash',
        input: const {'command': 'ls'},
        description: '',
      );
      expect(elsewhere.allow, isTrue);
    });
  });

  test('the item prompt inlines the materials, uploads and notes (§8.2)', () {
    final prompt = gaiaItemPrompt(
      routine: _routine(),
      item: const GaiaRunItem(url: 'https://a.io/1', notes: 'Start: May 4'),
      index: 6,
      count: 20,
      materials: {'profile.md': 'Name: Alex', 'answers.md': 'Salary: 30/h'},
      uploads: {'resume.pdf': r'C:\jobs\resume.pdf'},
      mode: GaiaRunMode.unattended,
    );
    expect(prompt, contains('item="7 of 20"'));
    expect(prompt, contains('<file name="profile.md">\nName: Alex\n</file>'));
    expect(prompt, contains(r'resume.pdf: C:\jobs\resume.pdf'));
    expect(prompt, contains('<notes>Start: May 4</notes>'));
    expect(prompt, contains('<skip_rules>- needs sponsorship</skip_rules>'));
    expect(prompt, contains('Nobody is watching'));
    // An account page is filled but for its password (§9.1).
    expect(prompt, contains('fill every other field'));
  });

  test('a run and a routine survive JSON', () {
    final routine = _routine();
    expect(GaiaRoutine.fromJson(routine.toJson()).toJson(), routine.toJson());
    final now = DateTime.utc(2026, 11, 26);
    final run = GaiaRoutineRun(
      id: 'run',
      createdAt: now,
      updatedAt: now,
      routineId: 'r1',
      deviceId: 'd',
      startedAt: now,
      items: const [
        GaiaRunItem(
          url: 'https://a.io',
          status: GaiaRunItemStatus.needsYou,
          reason: 'Salary?',
          outcome: {'status': 'needs_you'},
        ),
      ],
      usage: const GaiaRunUsage(
        input: 1,
        output: 2,
        cacheRead: 3,
        cacheWrite: 4,
        planStart: {
          'claude_code': {'5-hour': 0.12},
        },
      ),
    );
    expect(GaiaRoutineRun.fromJson(run.toJson()).toJson(), run.toJson());
  });

  test('a running run read at start-up is paused, its item needing you', () {
    final now = DateTime.utc(2026, 11, 26);
    final restarted = gaiaRestartedRun(
      GaiaRoutineRun(
        id: 'run',
        createdAt: now,
        updatedAt: now,
        routineId: 'r1',
        deviceId: 'd',
        startedAt: now,
        items: const [
          GaiaRunItem(url: 'https://a.io/1', status: GaiaRunItemStatus.ready),
          GaiaRunItem(url: 'https://a.io/2', status: GaiaRunItemStatus.running),
          GaiaRunItem(url: 'https://a.io/3'),
        ],
      ),
    );
    expect(restarted.state, GaiaRunState.paused);
    expect(restarted.stopReason, 'Gaia restarted');
    expect(
      [for (final item in restarted.items) item.status],
      [
        GaiaRunItemStatus.ready,
        GaiaRunItemStatus.needsYou,
        GaiaRunItemStatus.waiting,
      ],
    );
  });

  group('the runner (§8)', () {
    late List<GaiaRoutineRun> saved;
    late List<String> stopped;
    late List<GaiaRunItem> filed;
    late List<GaiaRoutineRun> finished;
    var plan = const <String, List<GaiaPlanWindow>>{};

    GaiaRoutineRunner runner(
      Future<GaiaMessageStatus?> Function(
        GaiaItemTurn turn,
        GaiaRoutineRunner runner,
      )
      agent, {
      DateTime Function()? clock,
      Duration Function()? idle,
      bool Function(String chatId)? hasChat,
      Duration tick = const Duration(seconds: 15),
      String? turnError,
    }) {
      late GaiaRoutineRunner made;
      return made = GaiaRoutineRunner(
        save: (run) async => saved.add(run),
        sendItem: (turn) async {
          final status = await agent(turn, made);
          return status == null ? null : (status: status, error: turnError);
        },
        stopItem: (chatId, why) async => stopped.add(why),
        focused: (_) async => 'https://boards.greenhouse.io/acme/jobs/1',
        materials: (_) async => (
          files: {'profile.md': 'Name: Alex'},
          uploads: {'resume.pdf': r'C:\jobs\resume.pdf'},
        ),
        planUsage: (_) async => plan,
        submitted: () => gaiaSubmittedUrls(saved.isEmpty ? [] : [saved.last]),
        idle: idle ?? () => Duration.zero,
        hasChat: hasChat ?? (_) => true,
        submittedItem: (_, item) async => filed.add(item),
        finished: (_, run) async => finished.add(run),
        gap: Duration.zero,
        tick: tick,
        clock: clock,
      );
    }

    GaiaRoutineRun newRun(
      int count, {
      GaiaRunMode mode = GaiaRunMode.unattended,
    }) {
      final now = DateTime.utc(2026, 11, 26);
      return GaiaRoutineRun(
        id: 'run',
        createdAt: now,
        updatedAt: now,
        routineId: 'r1',
        deviceId: 'd',
        mode: mode,
        startedAt: now,
        items: [
          for (var i = 0; i < count; i++)
            GaiaRunItem(url: 'https://boards.greenhouse.io/acme/jobs/$i'),
        ],
      );
    }

    Future<GaiaRoutineRun> settled(GaiaRoutineRunner runner) async {
      for (
        var i = 0;
        i < 500 && saved.last.state == GaiaRunState.running;
        i++
      ) {
        await Future<void>.delayed(Duration.zero);
      }
      return saved.last;
    }

    setUp(() {
      saved = [];
      stopped = [];
      filed = [];
      finished = [];
      plan = const {};
    });

    test('five fixture forms end as they should, and none submits past the '
        'gate', () async {
      final clicked = <String>[];
      var now = DateTime.utc(2026, 11, 26, 9);
      Future<void> act(
        GaiaRoutineGate gate,
        String tool,
        Map<String, Object?> arguments,
      ) async {
        final refusal = await gate.refuse(tool, arguments);
        if (refusal == null && tool == 'os_click') {
          clicked.add('${arguments['name']}');
        }
        // A refused call doesn't run, as in GaiaChatTools.call.
        if (refusal == null) await gate.ran(tool, arguments, _ok);
      }

      final made = runner((turn, _) async {
        final gate = turn.gate;
        final n = int.parse(turn.item.url.split('/').last);
        await act(gate, 'os_open', {'target': turn.item.url});
        switch (n) {
          case 0: // A posting a skip rule matches.
            await gate.call('report_posting', {
              'company': 'Acme',
              'role': 'Intern',
              'fit': 'skip',
              'reason': 'Must be a US citizen',
            });
          case 1: // A one-page form, sure of every field.
            await gate.call('report_posting', {
              'company': 'Lucid',
              'role': 'Intern',
              'fit': 'go',
            });
            await act(gate, 'os_type', {'name': 'First name', 'text': 'Alex'});
            // A read once the form had time to change (§8.9, BUG-471).
            now = now.add(kGaiaFormSettle);
            await act(gate, 'os_read_screen', {});
            await gate.call('routine_submit_check', {'fields': _fields});
            await act(gate, 'os_click', {'name': 'Submit application'});
            await gate.call('report_outcome', {
              'status': 'submitted',
              'company': 'Lucid',
              'role': 'Intern',
            });
          case 2: // Unsure of a field: the check refuses, Submit stays so.
            await gate.call('report_posting', {
              'company': 'Intel',
              'role': 'Intern',
              'fit': 'go',
            });
            now = now.add(kGaiaFormSettle);
            await act(gate, 'os_read_screen', {});
            await gate.call('routine_submit_check', {
              'fields': [
                {'label': 'Start date', 'source': 'answers', 'uncertain': true},
              ],
            });
            await act(gate, 'os_click', {'name': 'Submit'});
            await gate.call('report_outcome', {
              'status': 'ready',
              'reason': 'unsure of the start date',
            });
          case 3: // Presses Enter on the page, then claims a submit.
            await gate.call('report_posting', {
              'company': 'NVIDIA',
              'role': 'Intern',
              'fit': 'go',
            });
            await act(gate, 'os_key', {'keys': 'Enter'});
            await gate.call('report_outcome', {'status': 'submitted'});
          case 4: // Ends without a word.
            await gate.call('report_posting', {
              'company': 'Ashby',
              'role': 'Intern',
              'fit': 'go',
            });
        }
        return GaiaMessageStatus.complete;
      }, clock: () => now);
      await made.start(_routine(), newRun(5));
      final run = await settled(made);
      expect(run.state, GaiaRunState.done);
      expect(
        [for (final item in run.items) item.status],
        [
          GaiaRunItemStatus.skipped,
          GaiaRunItemStatus.submitted,
          GaiaRunItemStatus.ready,
          GaiaRunItemStatus.ready,
          GaiaRunItemStatus.failed,
        ],
      );
      expect(run.items[3].reason, 'reported submitted without the gate');
      expect(run.items[4].reason, 'ended without reporting');
      expect(run.items[1].label, 'Lucid — Intern');
      // The only submit click was item 1's, after its check passed.
      expect(clicked, ['Submit application']);
      // Only it is filed in the Jobs tracker (§13.1), and the summary
      // follows the run's end (§12).
      expect([for (final item in filed) item.label], ['Lucid — Intern']);
      expect([for (final run in finished) run.state], [GaiaRunState.done]);
    });

    test('the plan line pauses the run with its summary; End posts one '
        'too', () async {
      plan = const {
        'claude': [(name: '5-hour', used: 0.96, resetsAt: null)],
      };
      final made = runner((turn, _) async => GaiaMessageStatus.complete);
      await made.start(_routine(), newRun(2));
      final paused = await settled(made);
      expect(paused.state, GaiaRunState.paused);
      expect(finished.single.stopReason, 'plan usage: 5-hour limit at 96%');
      expect(finished.single.usage.planEnd, {
        'claude': {'5-hour': 0.96},
      });
      await made.end();
      expect(
        [for (final run in finished) run.state],
        [GaiaRunState.paused, GaiaRunState.ended],
      );
    });

    test('a turn that errors fails its item with the error', () async {
      final made = runner(
        (turn, _) async => GaiaMessageStatus.error,
        turnError: 'Failed to authenticate: OAuth session expired',
      );
      await made.start(_routine(), newRun(1));
      final run = await settled(made);
      expect(run.items.single.status, GaiaRunItemStatus.failed);
      expect(
        run.items.single.reason,
        'Failed to authenticate: OAuth session expired',
      );
    });

    test('a pause by you posts no summary', () async {
      final made = runner((turn, _) async => GaiaMessageStatus.cancelled);
      await made.start(_routine(), newRun(2));
      final run = await settled(made);
      expect(run.stopReason, 'stopped by you');
      expect(finished, isEmpty);
    });

    test('"I submitted it" files a ready item of a finished run as '
        'submitted by you', () async {
      final made = runner((turn, _) async => GaiaMessageStatus.complete);
      final now = DateTime.utc(2026, 11, 26);
      final done = GaiaRoutineRun(
        id: 'old',
        createdAt: now,
        updatedAt: now,
        routineId: 'r1',
        deviceId: 'd',
        state: GaiaRunState.done,
        startedAt: now,
        items: const [
          GaiaRunItem(
            url: 'https://a.io/1',
            status: GaiaRunItemStatus.ready,
            chatId: 'c1',
          ),
          GaiaRunItem(
            url: 'https://a.io/2',
            status: GaiaRunItemStatus.needsYou,
            chatId: 'c2',
          ),
        ],
      );
      final next = await made.submittedByYou(done, done.items.first);
      expect(next!.items.first.status, GaiaRunItemStatus.submitted);
      expect(next.items.first.submittedByYou, isTrue);
      expect(next.items.first.reason, 'submitted by you');
      expect(saved.single.id, 'old');
      expect(gaiaSubmittedUrls([next]), {'https://a.io/1'});
      // Only a ready one.
      expect(await made.submittedByYou(done, done.items[1]), isNull);
    });

    test('a low token cap parks the item and pauses the run', () async {
      final made = runner((turn, runner) async {
        await turn.gate.call('report_posting', {
          'company': 'A',
          'role': 'R',
          'fit': 'go',
        });
        runner.tokens(turn.chatId, {
          'sonnet': const GaiaTokenCount(
            input: 600,
            output: 500,
            cacheRead: 100000,
          ),
        });
        return GaiaMessageStatus.cancelled;
      });
      await made.start(_routine(tokenCap: 1000), newRun(3));
      final run = await settled(made);
      expect(run.state, GaiaRunState.paused);
      expect(run.stopReason, 'token cap');
      expect(run.items.first.status, GaiaRunItemStatus.needsYou);
      expect(run.items.first.reason, 'token cap reached');
      expect(run.items[1].status, GaiaRunItemStatus.waiting);
      expect(run.usage.counted, 1100);
      expect(run.usage.cacheRead, 100000);
      expect(stopped, ['token cap reached']);
    });

    test('the cap reached in the last item ends the run done', () async {
      final made = runner((turn, runner) async {
        await turn.gate.call('report_posting', {
          'company': 'A',
          'role': 'R',
          'fit': 'go',
        });
        runner.tokens(turn.chatId, {
          'sonnet': const GaiaTokenCount(input: 600, output: 500),
        });
        return GaiaMessageStatus.cancelled;
      });
      await made.start(_routine(tokenCap: 1000), newRun(1));
      final run = await settled(made);
      expect(run.state, GaiaRunState.done);
      expect(run.items.single.status, GaiaRunItemStatus.needsYou);
      expect(run.items.single.reason, 'token cap reached');
    });

    test('cache reads alone never reach the cap', () async {
      final made = runner((turn, runner) async {
        runner.tokens(turn.chatId, {
          'sonnet': const GaiaTokenCount(input: 10, cacheRead: 5000000),
        });
        await turn.gate.call('report_posting', {
          'company': 'A',
          'role': 'R',
          'fit': 'skip',
          'reason': 'x',
        });
        return GaiaMessageStatus.complete;
      });
      await made.start(_routine(tokenCap: 1000), newRun(2));
      expect((await settled(made)).state, GaiaRunState.done);
    });

    test('at the plan line no item starts', () async {
      plan = {
        'claude_code': [(name: '5-hour', used: 0.96, resetsAt: null)],
      };
      var sent = 0;
      final made = runner((turn, _) async {
        sent++;
        return GaiaMessageStatus.complete;
      });
      await made.start(_routine(), newRun(2));
      final run = await settled(made);
      expect(sent, 0);
      expect(run.state, GaiaRunState.paused);
      expect(run.stopReason, 'plan usage: 5-hour limit at 96%');
    });

    test('the plan line mid-item wraps it up, and at 99% stops it', () async {
      final made = runner((turn, runner) async {
        await turn.gate.call('report_posting', {
          'company': 'A',
          'role': 'R',
          'fit': 'go',
        });
        plan = {
          'claude_code': [(name: 'weekly', used: 0.95, resetsAt: null)],
        };
        await runner.planChanged();
        final told = await turn.gate.ran('os_read_screen', const {}, _ok);
        expect(told.text, contains('Plan usage is at 95%'));
        plan = {
          'claude_code': [(name: 'weekly', used: 0.99, resetsAt: null)],
        };
        await runner.planChanged();
        return GaiaMessageStatus.cancelled;
      });
      await made.start(_routine(), newRun(2));
      final run = await settled(made);
      expect(run.items.first.reason, 'plan usage at 99%');
      expect(run.state, GaiaRunState.paused);
      expect(run.stopReason, 'plan usage: weekly limit at 95%');
    });

    test('Abort ends the run', () async {
      final made = runner((turn, _) async => GaiaMessageStatus.aborted);
      await made.start(_routine(), newRun(3));
      final run = await settled(made);
      expect(run.state, GaiaRunState.ended);
      expect(run.stopReason, 'Gaia was aborted');
      expect(run.items.first.reason, 'Gaia was aborted');
      expect(run.items[1].status, GaiaRunItemStatus.waiting);
      expect(made.run, isNull);
    });

    test('Esc pauses the run and parks the item as stopped by you', () async {
      final made = runner((turn, _) async {
        await turn.gate.call('report_posting', {
          'company': 'A',
          'role': 'R',
          'fit': 'go',
        });
        return GaiaMessageStatus.cancelled;
      });
      await made.start(_routine(), newRun(2));
      final run = await settled(made);
      expect(run.state, GaiaRunState.paused);
      expect(run.items.first.reason, 'stopped by you');
      expect(run.items[1].status, GaiaRunItemStatus.waiting);
    });

    test(
      'resume goes on with the next item; a raised cap is the run\'s',
      () async {
        var first = true;
        final made = runner((turn, _) async {
          if (first) {
            first = false;
            return GaiaMessageStatus.cancelled;
          }
          await turn.gate.call('report_posting', {
            'company': 'A',
            'role': 'R',
            'fit': 'skip',
            'reason': 'x',
          });
          return GaiaMessageStatus.complete;
        });
        await made.start(_routine(), newRun(2));
        expect((await settled(made)).state, GaiaRunState.paused);
        await made.resume(tokenCap: 5000);
        final run = await settled(made);
        expect(run.state, GaiaRunState.done);
        expect(run.tokenCap, 5000);
        expect(run.items[1].status, GaiaRunItemStatus.skipped);
      },
    );
    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 2000 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      expect(done(), isTrue);
    }

    List<GaiaRunItemStatus> statuses(GaiaRoutineRun run) => [
      for (final item in run.items) item.status,
    ];

    test('attended: a handoff waits, and Resume goes on in the same chat '
        'with the notes (§9.3)', () async {
      final turns = <GaiaItemTurn>[];
      final made = runner((turn, _) async {
        turns.add(turn);
        final gate = turn.gate;
        if (turns.length == 1) {
          await gate.call('report_posting', {
            'company': 'Acme',
            'role': 'Intern',
            'fit': 'go',
          });
          await gate.call('report_outcome', {
            'status': 'needs_you',
            'reason': 'The account page needs a password',
          });
        } else {
          // The posting was read in the first turn.
          expect(
            await gate.refuse('os_type', {'name': 'Email', 'text': 'a@x.io'}),
            isNull,
          );
          await gate.call('report_outcome', {
            'status': 'ready',
            'reason': 'stopped at Submit',
          });
        }
        return GaiaMessageStatus.complete;
      });
      await made.start(_routine(), newRun(1, mode: GaiaRunMode.attended));
      await until(() => made.handoff != null);
      expect(made.waitingOnYou, 'The account page needs a password');
      expect(saved.last.items.first.status, GaiaRunItemStatus.needsYou);
      expect(saved.last.state, GaiaRunState.running);
      await made.resume(notes: 'I made the account', saved: true);
      final run = await settled(made);
      expect(run.state, GaiaRunState.done);
      expect(turns, hasLength(2));
      expect(turns[1].chatId, turns[0].chatId);
      expect(turns[1].resume, startsWith('Resumed.\nI made the account'));
      // Saved to the answer bank from the panel: the item is told so.
      expect(turns[1].resume, contains('added this note to the answer bank'));
      expect(run.items.first.status, GaiaRunItemStatus.ready);
      expect(run.items.first.notes, 'I made the account');
      expect(made.waitingOnYou, isNull);
    });

    test("attended: the item a handoff waits on isn't retried; Resume goes "
        'on with it (BUG-469)', () async {
      final made = runner((turn, _) async {
        await turn.gate.call('report_posting', {
          'company': 'Acme',
          'role': 'Intern',
          'fit': 'go',
        });
        await turn.gate.call('report_outcome', {
          'status': 'needs_you',
          'reason': 'The account page needs a password',
        });
        return GaiaMessageStatus.complete;
      });
      await made.start(_routine(), newRun(2, mode: GaiaRunMode.attended));
      await until(() => made.handoff != null);
      final item = saved.last.items.first;
      expect(made.waitsOnYou(item), isTrue);
      expect(made.waitsOnYou(saved.last.items.last), isFalse);
      expect(await made.retry(_routine(), saved.last, item), isNotNull);
      expect(made.run!.items.first.url, item.url);
      expect(made.run!.items.first.status, GaiaRunItemStatus.needsYou);
      await made.end();
      expect(saved.last.items.first.status, GaiaRunItemStatus.needsYou);
    });

    test('attended: a handoff left 10 minutes without input parks its item, '
        'and the run goes on', () async {
      var now = DateTime.utc(2026, 11, 27, 9);
      var idle = Duration.zero;
      final made = runner(
        (turn, _) async {
          await turn.gate.call('report_posting', {
            'company': 'A',
            'role': 'R',
            'fit': 'go',
          });
          await turn.gate.call('report_outcome', {
            'status': 'needs_you',
            'reason': 'Salary?',
          });
          return GaiaMessageStatus.complete;
        },
        clock: () => now,
        idle: () => idle,
        tick: const Duration(milliseconds: 1),
      );
      await made.start(_routine(), newRun(2, mode: GaiaRunMode.attended));
      await until(() => made.handoff != null);
      final first = made.handoff!.chatId;
      // The user was busy elsewhere: no park, however long.
      now = now.add(const Duration(minutes: 30));
      idle = const Duration(minutes: 2);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(made.handoff?.chatId, first);
      idle = const Duration(minutes: 11);
      await until(() => made.handoff != null && made.handoff!.chatId != first);
      expect(saved.last.items.first.status, GaiaRunItemStatus.needsYou);
      expect(saved.last.items.first.reason, 'Salary?');
      await made.end();
      expect(saved.last.state, GaiaRunState.ended);
    });

    for (final ending in [false, true]) {
      test('${ending ? 'End' : 'Pause'} while the next item\'s usage is '
          'read stops before it starts', () async {
        final read = Completer<Map<String, List<GaiaPlanWindow>>>();
        var reads = 0;
        final made = GaiaRoutineRunner(
          save: (run) async => saved.add(run),
          sendItem: (turn) async {
            await turn.gate.call('report_posting', {
              'company': 'A',
              'role': 'R',
              'fit': 'skip',
              'reason': 'a skip rule matched',
            });
            return (status: GaiaMessageStatus.complete, error: null);
          },
          stopItem: (chatId, why) async => stopped.add(why),
          focused: (_) async => null,
          materials: (_) async => (
            files: const <String, String>{},
            uploads: const <String, String>{},
          ),
          planUsage: (_) => ++reads == 1 ? Future.value(const {}) : read.future,
          submitted: () => const {},
          idle: () => Duration.zero,
          hasChat: (_) => true,
          submittedItem: (_, _) async {},
          finished: (_, _) async {},
          gap: Duration.zero,
        );
        await made.start(_routine(), newRun(2));
        await until(() => reads == 2);
        final stopping = ending ? made.end() : made.pause();
        read.complete(const {});
        await stopping;
        final run = ending ? saved.last : await settled(made);
        expect(run.state, ending ? GaiaRunState.ended : GaiaRunState.paused);
        expect(statuses(run), [
          GaiaRunItemStatus.skipped,
          GaiaRunItemStatus.waiting,
        ]);
      });
    }

    test('Pause during a handoff parks the item and pauses the run', () async {
      final made = runner((turn, _) async {
        await turn.gate.call('report_posting', {
          'company': 'A',
          'role': 'R',
          'fit': 'go',
        });
        await turn.gate.call('report_outcome', {
          'status': 'needs_you',
          'reason': 'Salary?',
        });
        return GaiaMessageStatus.complete;
      });
      await made.start(_routine(), newRun(2, mode: GaiaRunMode.attended));
      await until(() => made.handoff != null);
      await made.pause();
      final run = await settled(made);
      expect(run.state, GaiaRunState.paused);
      expect(run.stopReason, 'stopped by you');
      expect(statuses(run), [
        GaiaRunItemStatus.needsYou,
        GaiaRunItemStatus.waiting,
      ]);
      expect(run.items.first.reason, 'Salary?');
      expect(made.handoff, isNull);
    });

    test('a parked account page takes a note, retries in its own chat and '
        'finishes (§10.2, R2)', () async {
      final turns = <GaiaItemTurn>[];
      final made = runner((turn, _) async {
        turns.add(turn);
        final gate = turn.gate;
        final n = int.parse(turn.item.url.split('/').last);
        if (turn.resume == null) {
          await gate.call('report_posting', {
            'company': 'Acme',
            'role': 'Intern',
            'fit': n == 1 ? 'skip' : 'go',
            'reason': 'Must be a US citizen',
          });
        }
        if (n == 0 && turn.resume == null) {
          await gate.call('report_outcome', {
            'status': 'needs_you',
            'reason': 'The account page needs a password',
            'new_questions': ['Make the Acme account'],
          });
        } else if (n == 0) {
          await gate.call('routine_submit_check', {'fields': _fields});
          await gate.call('report_outcome', {
            'status': 'submitted',
            'company': 'Acme',
            'role': 'Intern',
          });
        }
        return GaiaMessageStatus.complete;
      });
      await made.start(_routine(), newRun(2));
      var run = await settled(made);
      expect(run.state, GaiaRunState.done);
      expect(statuses(run), [
        GaiaRunItemStatus.needsYou,
        GaiaRunItemStatus.skipped,
      ]);
      expect(gaiaNoteQuestion(run.items.first), 'Make the Acme account');
      expect(made.run, isNull);

      expect(
        await made.retry(
          _routine(),
          run,
          run.items.first,
          note: 'Account made; signed in.',
        ),
        isNull,
      );
      run = await settled(made);
      expect(run.state, GaiaRunState.done);
      expect(run.endedAt, isNotNull);
      // After the items that were left.
      expect(
        [for (final item in run.items) item.url.split('/').last],
        ['1', '0'],
      );
      expect(statuses(run), [
        GaiaRunItemStatus.skipped,
        GaiaRunItemStatus.submitted,
      ]);
      expect(turns.last.chatId, turns.first.chatId);
      expect(turns.last.resume, contains('Account made; signed in.'));
      expect(turns.last.resume, contains('Its tab may still be open'));
      expect(run.items.last.notes, 'Account made; signed in.');
      expect(run.items.last.attempts, 2);
    });

    test('a retry whose item chat is gone starts afresh in a new chat '
        '(§10.2, BUG-467)', () async {
      final turns = <GaiaItemTurn>[];
      final made = runner((turn, _) async {
        turns.add(turn);
        final gate = turn.gate;
        await gate.call('report_posting', {
          'company': 'Acme',
          'role': 'Intern',
          'fit': 'go',
        });
        if (turns.length == 1) {
          await gate.call('report_outcome', {
            'status': 'needs_you',
            'reason': 'Salary?',
          });
        } else {
          await gate.call('routine_submit_check', {'fields': _fields});
          await gate.call('report_outcome', {
            'status': 'submitted',
            'company': 'Acme',
            'role': 'Intern',
          });
        }
        return GaiaMessageStatus.complete;
      }, hasChat: (_) => false);
      await made.start(_routine(), newRun(1));
      var run = await settled(made);
      expect(run.items.single.status, GaiaRunItemStatus.needsYou);
      await made.retry(_routine(), run, run.items.single, note: 'Salary: 30/h');
      run = await settled(made);
      expect(run.items.single.status, GaiaRunItemStatus.submitted);
      expect(run.items.single.attempts, 2);
      expect(turns.last.chatId, isNot(turns.first.chatId));
      expect(run.items.single.chatId, turns.last.chatId);
      expect(turns.last.resume, isNull);
      expect(turns.last.prompt, contains('<notes>Salary: 30/h</notes>'));
    });

    test("a paused run's Retry puts the item next, before the waiting ones "
        '(BUG-478)', () async {
      final made = runner((turn, _) async {
        await turn.gate.call('report_posting', {
          'company': 'A',
          'role': 'R',
          'fit': 'go',
        });
        return GaiaMessageStatus.cancelled;
      });
      await made.start(_routine(), newRun(3));
      final paused = await settled(made);
      expect(paused.state, GaiaRunState.paused);
      expect(
        await made.retry(_routine(), paused, paused.items.first, note: 'x'),
        isNull,
      );
      final run = made.run!;
      expect(run.state, GaiaRunState.paused);
      expect(
        [for (final item in run.items) item.url.split('/').last],
        ['0', '1', '2'],
      );
      expect(run.items.first.status, GaiaRunItemStatus.waiting);
      expect(run.items.first.notes, 'x');
    });
  });

  test('a queued retry keeps its earlier notes and loses its reason', () {
    final now = DateTime.utc(2026, 11, 26);
    final run = GaiaRoutineRun(
      id: 'run',
      createdAt: now,
      updatedAt: now,
      routineId: 'r1',
      deviceId: 'd',
      startedAt: now,
      items: const [
        GaiaRunItem(
          url: 'https://a.io/1',
          status: GaiaRunItemStatus.needsYou,
          reason: 'Salary?',
          notes: 'Start: May 4',
        ),
        GaiaRunItem(url: 'https://a.io/2'),
      ],
    );
    final queued = gaiaQueueRetry(run, 0, note: ' 30/h ');
    expect(queued.items.last.url, 'https://a.io/1');
    expect(queued.items.last.status, GaiaRunItemStatus.waiting);
    expect(queued.items.last.reason, isNull);
    expect(queued.items.last.notes, 'Start: May 4\n30/h');
    expect(gaiaNoteQuestion(run.items.first), 'Salary?');
    // A paused run's Retry runs it next (BUG-478).
    final next = gaiaQueueRetry(run, 0, next: true);
    expect(
      [for (final item in next.items) item.url],
      ['https://a.io/1', 'https://a.io/2'],
    );
    expect(next.items.first.status, GaiaRunItemStatus.waiting);
  });

  test('the counts take in the running item, so they add up (BUG-483)', () {
    final now = DateTime.utc(2026, 11, 28);
    final run = GaiaRoutineRun(
      id: 'run',
      createdAt: now,
      updatedAt: now,
      routineId: 'r1',
      deviceId: 'd',
      startedAt: now,
      items: const [
        GaiaRunItem(url: 'https://a.io/1', status: GaiaRunItemStatus.ready),
        GaiaRunItem(url: 'https://a.io/2', status: GaiaRunItemStatus.running),
        GaiaRunItem(url: 'https://a.io/3'),
      ],
    );
    expect(gaiaRunCounts(run), '1 ready, 1 running, 1 waiting');
  });

  test('an attended ask_user is a handoff: its wait is not the item\'s '
      'time, and 10 idle minutes park it (§9.3)', () async {
    var now = DateTime.utc(2026, 11, 27, 9);
    var idle = Duration.zero;
    final stops = <String>[];
    final gate = GaiaRoutineGate(
      routine: _routine(),
      mode: GaiaRunMode.attended,
      itemUrl: 'https://boards.greenhouse.io/acme/jobs/1',
      uploadPaths: const [],
      isDuplicate: (_) => false,
      focused: () async => null,
      stopTurn: stops.add,
      posting: const {'fit': 'go'},
      idle: () => idle,
      clock: () => now,
    );
    expect(await gate.refuse('ask_user', {'question': 'Salary?'}), isNull);
    expect(gate.asking, 'Salary?');
    // Twenty minutes to answer, the user busy all along.
    now = now.add(const Duration(minutes: 20));
    idle = const Duration(minutes: 1);
    gate.checkTime();
    await gate.ran('ask_user', {'question': 'Salary?'}, _ok);
    expect(gate.asking, isNull);
    gate.checkTime();
    expect(stops, isEmpty);
    expect(await gate.refuse('ask_user', {'question': 'Start?'}), isNull);
    now = now.add(const Duration(minutes: 10));
    idle = const Duration(minutes: 10);
    gate.checkTime();
    expect(stops, ['no answer in 10 minutes']);
  });

  test('handoff messages carry the notes', () {
    expect(gaiaResumeMessage(' Done. '), startsWith('Resumed.\nDone.\n'));
    expect(gaiaResumeMessage(null), isNot(contains('null')));
    expect(gaiaResumeMessage('x'), isNot(contains('answer bank')));
    expect(gaiaResumeMessage('x', saved: true), contains('answer bank'));
    expect(
      gaiaRetryMessage('Salary: 30/h'),
      contains('<notes>Salary: 30/h</notes>'),
    );
    expect(gaiaRetryMessage(''), isNot(contains('<notes>')));
  });

  test("what the user set during a handoff stands over the materials, on "
      'Resume and on a retry (BUG-512)', () {
    expect(gaiaResumeMessage(null), contains(kGaiaUserSetStands));
    expect(gaiaRetryMessage('x'), contains(kGaiaUserSetStands));
  });

  test("the context ceiling stays under Haiku's window, and is the "
      "routine's elsewhere (BUG-516)", () {
    expect(gaiaContextWindow('claude-haiku-5-5'), 200000);
    expect(gaiaContextWindow('claude-sonnet-5-5'), isNull);
    expect(gaiaContextCeiling(400000, 200000), 180000);
    expect(gaiaContextCeiling(150000, 200000), 150000);
    expect(gaiaContextCeiling(400000, null), 400000);
    final stops = <String>[];
    final gate = GaiaRoutineGate(
      routine: _routine(),
      mode: GaiaRunMode.unattended,
      itemUrl: 'https://jobs.example/1',
      uploadPaths: const [],
      isDuplicate: (_) => false,
      focused: () async => null,
      stopTurn: stops.add,
      window: 200000,
    );
    gate.context(185000);
    expect(stops.single, contains('context too large (180k)'));
  });

  test("a run's tracker entries are dated by their own time in the Actions "
      'tab (BUG-465)', () {
    final made = DateTime.utc(2026, 11, 27, 22, 45);
    final chat = GaiaChat(
      id: 'c',
      title: 'Routine',
      createdAt: made,
      updatedAt: made,
      lastMessageAt: made,
    );
    GaiaCardPart card(String id, Map<String, Object?> answer) => GaiaCardPart(
      id: id,
      kind: GaiaCardKind.proposal,
      state: GaiaCardState.accepted,
      tool: 'routine',
      proposal: const GaiaProposal(entity: GaiaProposalEntity.job, fields: {}),
      answer: answer,
    );
    final first = card('1', {'committed': {}});
    final later = card('2', {
      'committed': {},
      'at': '2026-11-27T22:58:00.000Z',
    });
    final message = GaiaMessage(
      id: 'm',
      chatId: 'c',
      seq: 1,
      role: GaiaMessageRole.assistant,
      parts: [first, later],
      status: GaiaMessageStatus.complete,
      createdAt: made,
      updatedAt: made,
    );
    expect(gaiaActionAt((chat: chat, message: message, card: first)), made);
    expect(
      gaiaActionAt((chat: chat, message: message, card: later)),
      DateTime.utc(2026, 11, 27, 22, 58),
    );
  });

  test("a retry carries answers.md as it is now (BUG-461)", () {
    expect(
      gaiaRetryMessage(null, answers: '## T-shirt size?\nM\n'),
      contains('<file name="answers.md">\n## T-shirt size?\nM\n</file>'),
    );
    expect(gaiaRetryMessage(null, answers: ' '), isNot(contains('<file')));
  });

  test('a submit through a redirect is refused, and the page it landed on '
      'counts as submitted (BUG-460)', () async {
    final now = DateTime.utc(2026, 11, 27);
    final submitted = {
      gaiaNormalizeUrl('http://localhost:8765/1-one-page.html?r=a'),
    };
    GaiaRoutineGate gate(String landed) => GaiaRoutineGate(
      routine: _routine(),
      mode: GaiaRunMode.unattended,
      itemUrl: 'http://localhost:8765/9-redirect.html?to=a',
      uploadPaths: const [],
      isDuplicate: (url) => submitted.contains(gaiaNormalizeUrl(url)),
      focused: () async => gaiaAddressUrl(landed),
      stopTurn: (_) {},
      posting: const {'fit': 'go'},
      clock: () => now,
    );
    final redirected = gate('localhost:8765/1-one-page.html?r=a');
    final check = await redirected.call('routine_submit_check', {
      'fields': _fields,
    });
    expect(check.text, contains('already submitted'));
    expect(redirected.gatePassed, isFalse);
    // Landing on a new posting: allowed, and the item records where.
    final fresh = gate('localhost:8765/2-new.html');
    await fresh.call('routine_submit_check', {'fields': _fields});
    expect(fresh.gatePassed, isTrue);
    await fresh.call('report_outcome', {'status': 'submitted'});
    final item = GaiaRunItem(
      url: 'http://localhost:8765/9-redirect.html?to=b',
      status: GaiaRunItemStatus.submitted,
      outcome: fresh.outcome,
    );
    final run = GaiaRoutineRun(
      id: 'r',
      createdAt: now,
      updatedAt: now,
      routineId: 'r1',
      deviceId: 'd',
      startedAt: now,
      items: [item],
    );
    expect(
      gaiaDuplicateUrls(['http://localhost:8765/2-new.html'], [run], const {}),
      {0},
    );
    // Not at the gate: postings may share the page they land on.
    expect(gaiaSubmittedUrls([run], landed: false), {
      gaiaNormalizeUrl(item.url),
    });
  });

  test("a tab's address bar text becomes a URL (§7.2)", () {
    expect(
      gaiaAddressUrl('boards.greenhouse.io/acme/jobs/1'),
      'https://boards.greenhouse.io/acme/jobs/1',
    );
    expect(
      gaiaAddressUrl('http://localhost:8765/6-account.html'),
      'http://localhost:8765/6-account.html',
    );
  });

  test("an imported tab's title leaves out Chrome's memory use (BUG-468)", () {
    expect(
      gaiaTabTitle('Fixture Labs — Software Intern - Memory usage - 18.2 MB'),
      'Fixture Labs — Software Intern',
    );
    expect(
      gaiaTabTitle('Acme - Careers - High memory usage - 1,204 MB'),
      'Acme - Careers',
    );
    expect(
      gaiaTabTitle('Twostep Inc — Data Intern'),
      'Twostep Inc — Data Intern',
    );
  });
}
