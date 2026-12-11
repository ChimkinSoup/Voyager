import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/features/gaia/tools/gaia_mcp.dart';
import 'package:voyager/features/gaia/tools/gaia_proposals.dart';

/// The job applier's instructions, a template the user edits
/// (GAIA_ROUTINES_HLD.md §6).
const kGaiaJobApplierInstructions =
    '''Apply to the job posting at the item's URL.

1. Open the URL with os_open, then read the posting in full (open its tabs or
   "Show more" if it's split) and call report_posting. If a skip rule matches,
   stop there.
2. Find the application: an Apply button, or the form on the page.
3. Read the whole form once with os_read_screen offscreen. Fill every field
   the materials answer first. Then, if a required question can't be answered
   from them, report needs_you with every such question on the page.
4. Fill by name, and upload the resume where asked.
5. Call routine_submit_check before clicking Submit. If it allows the submit,
   submit; otherwise leave the form filled at the Submit button.
6. End with report_outcome, unless report_posting skipped the item: a skip
   ends it.''';

/// The default skip rule (§5.1): only what a posting explicitly states.
const kGaiaDefaultSkipRules =
    '''- The posting explicitly states a requirement the profile can't meet, such as
  "we do not sponsor visas", "must be authorized to work without sponsorship
  now or in the future", a security clearance, more years of experience than
  the profile has, "must reside in <place> without relocating" or "must be
  enrolled at <institution>". A posting that says nothing on a point is a go:
  silence about sponsorship is not a refusal.''';

/// The setup interview's first message (§6): an ordinary chat in the
/// routine's project that fills `answers.md`.
String gaiaSetupInterviewPrompt(GaiaRoutine routine) =>
    '''This chat sets up the routine "${routine.name}", which applies to jobs from the materials in this project's folder (${routine.materials.join(', ')}). Interview me to write answers.md, the answer bank job applications are filled from.

Ask me 15 to 25 questions, a few at a time, with ask_user where it helps:
- Why this kind of role, a challenge I overcame, a project I'm proud of, what I'm looking for.
- Salary expectations (per country or currency), sponsorship and work authorization, start date, relocation and preferred locations.
- EEO and demographic choices, or "decline", and pronouns.
- My education's start and end dates, year of study and GPA.
- Questions forms ask that aren't about me as a candidate: age 18 or over; conflicts of interest (ties to the company or its auditors, non-competes, patents, outside work, government or military service); US immigration details (J-1 or J-2, I-140, current status); what to pick when my internship length isn't offered; a full street address and postal code; my phone's type (mobile or home); whether I'd need housing.
- Whether you may opt in to keeping my application on file, and whether you may tick terms, consent and attestation boxes and sign self-identification forms with my name and the date.

Then:
- Offer anything relevant you remember about me as an answer-bank entry, one at a time, and add it only if I say yes.
- Write my answers to answers.md in the project folder, in my words, under each question.
- Suggest turning off Chrome's address popup (Settings, Autofill and passwords, Addresses) in the Chrome profile the routine will use.''';

/// The URLs in pasted text, one per line or mixed with words, in order and
/// each once (§7.1).
List<String> gaiaRoutineUrls(String text) => [
  ...{
    for (final match in RegExp(r'https?://[^\s<>"]+').allMatches(text))
      match.group(0)!.replaceFirst(RegExp(r'[.,;:!?)\]]+$'), ''),
  },
];

/// Tracking parameters [gaiaNormalizeUrl] drops (§7.3).
const _tracking = {'gh_src', 'source', 'ref', 'lever-origin'};

/// [url] as duplicates are compared (§7.3): lower-case host, `http` as
/// `https` (Chrome's address bar shows neither), no fragment, no tracking
/// parameters, no trailing slash.
String gaiaNormalizeUrl(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || !uri.hasScheme) return url.trim();
  final query = {
    for (final MapEntry(:key, :value) in uri.queryParametersAll.entries)
      if (!key.startsWith('utm_') && !_tracking.contains(key)) key: value,
  };
  var path = uri.path;
  while (path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  final scheme = uri.scheme.toLowerCase();
  return Uri(
    scheme: scheme == 'http' ? 'https' : scheme,
    host: uri.host.toLowerCase(),
    port: uri.hasPort ? uri.port : null,
    path: path,
    queryParameters: query.isEmpty ? null : query,
  ).toString();
}

/// The places in [urls] that are duplicates (§7.3): of an earlier one in the
/// list, of an item submitted in an earlier run, or of a Jobs tracker
/// entry's link, [tracked] normalized.
Set<int> gaiaDuplicateUrls(
  List<String> urls,
  Iterable<GaiaRoutineRun> runs,
  Set<String> tracked,
) {
  final submitted = {...gaiaSubmittedUrls(runs), ...tracked};
  final seen = <String>{};
  return {
    for (final (i, url) in urls.indexed)
      if (!seen.add(gaiaNormalizeUrl(url)) ||
          submitted.contains(gaiaNormalizeUrl(url)))
        i,
  };
}

/// The normalized URLs of every item [runs] submitted, or the user did, and
/// with [landed] of the pages they redirected to.
Set<String> gaiaSubmittedUrls(
  Iterable<GaiaRoutineRun> runs, {
  bool landed = true,
}) => {
  for (final run in runs)
    for (final item in run.items)
      if (item.status == GaiaRunItemStatus.submitted || item.submittedByYou)
        for (final url in [
          item.url,
          if (landed) ?item.outcome?['landed'] as String?,
        ])
          gaiaNormalizeUrl(url),
};

/// Item [index] (from 0) of [count]'s prompt (§8.2), the [materials] read
/// from the project folder by name and inlined, and the [uploads]' absolute
/// paths.
String gaiaItemPrompt({
  required GaiaRoutine routine,
  required GaiaRunItem item,
  required int index,
  required int count,
  required Map<String, String> materials,
  required Map<String, String> uploads,
  required GaiaRunMode mode,
}) {
  String attribute(String value) =>
      const HtmlEscape(HtmlEscapeMode.attribute).convert(value);
  return [
    '<routine name="${attribute(routine.name)}" item="${index + 1} of $count">',
    routine.instructions.trim(),
    '',
    '<skip_rules>${routine.skipRules.trim()}</skip_rules>',
    '<materials>',
    for (final MapEntry(:key, :value) in materials.entries)
      '<file name="${attribute(key)}">\n${value.trim()}\n</file>',
    '</materials>',
    '<uploads>',
    for (final MapEntry(:key, :value) in uploads.entries) '$key: $value',
    '</uploads>',
    if (item.notes case final notes? when notes.trim().isNotEmpty)
      '<notes>${notes.trim()}</notes>',
    if (routine.googleAccount case final account? when account.isNotEmpty)
      '<google_account>$account</google_account>',
    '<item url="${attribute(item.url)}"/>',
    '',
    'Rules:',
    "- Open the item's URL with os_open, then read the posting and call "
        'report_posting before any other click or typing. If it says skip, '
        'stop: the item ends skipped.',
    '- Use only facts from the materials and notes. A value may follow from '
        'them (not authorized to work in the US, so not a US citizen). Picking '
        'the nearest option when none matches is a guess, and a required '
        "question you'd have to guess: leave it, fill every other field on the "
        'page, then report needs_you once with every such question on it, so '
        'the user is asked once, not question by question.',
    '- Terms, consent and attestation boxes, and signatures: only as '
        'answers.md says. Otherwise needs_you.',
    '- Prefilled values, a site\'s autofill too: compare each with the '
        'materials (every employer, title, date, city and phone country) and '
        'correct one they contradict, as an employer named with a city after '
        'it ("PlayStation Waterloo, ON" for PlayStation): type it as the '
        'materials have it. Keep them otherwise. '
        "One the materials don't cover is source prefilled, not uncertain: "
        'mark it uncertain only if it looks wrong. That includes boxes the '
        'site ticked, as "Save my answers": leave them. Never clear a required '
        'field. Uploads replace any attached file.',
    '- ready means the form is as it should be at Submit. A field the '
        "materials answer that you couldn't fill, or an upload that failed, "
        'makes it needs_you, each named in reason. Report each field as you '
        'last read it, not as you meant it to be, and name any value that '
        'differs from the materials.',
    '- After the form opens, wait for it to stop changing, then read it. '
        'Recheck every dropdown and typeahead value before reporting.',
    '- Typeaheads (type, then pick from a list): use os_pick. In a file '
        'dialog, use os_upload with a path from <uploads>.',
    "- If a named step fails, read the screen again. Don't switch to "
        'coordinates or to typing "into what has focus". A field with no '
        "name you can't fill by name is left for the user: report it as "
        'uncertain.',
    '- To wait for a page, use os_read_screen with until. There is no shell.',
    '- Open-ended questions: write from answers.md and projects.md, in the '
        'style of answers.md.',
    '- Optional fields: fill them when the materials answer them, as for a '
        "required field. Leave blank only what the materials don't cover.",
    '- Always name the field you type into.',
    '- Read the whole form once with os_read_screen offscreen before filling.',
    '- Sign in with Google only as the account in <google_account>. Never '
        'type a password or a one-time code, and never create an account with '
        'a password yourself. On such a page, fill every other field from the '
        'materials (the email, a name), then report needs_you. When this item '
        'is retried or resumed after that, the user has typed the password: '
        "press the page's Next or Create account button and read what "
        'happens. An error there means the password is missing or refused: '
        'report needs_you again.',
    '- Before clicking Submit, call routine_submit_check. The same before '
        'Next or Continue when every other step of the form shows completed, '
        'as from an earlier try: that Next submits it.',
    if (mode == GaiaRunMode.unattended)
      "- Nobody is watching: don't ask the user anything. Report needs_you "
          'with your questions instead.',
    '- End with report_outcome. Always, unless report_posting skipped the '
        "item: a skip ends it, so don't call report_outcome after one.",
    '</routine>',
  ].join('\n');
}

// FRAGILE(routines): submit buttons' names are each site's own words. Bare
// "Apply" and "Save and Continue" aren't here: they open a form or go to its
// next page (§8.6, §3.4).
final _submitWords = RegExp(
  r'^(submit( my)?( application)?|send( my)?( application)?|finish|'
  r'complete( my)? application|envoyer( ma candidature)?|soumettre|'
  r'enviar( solicitud| candidatura)?|absenden|invia( candidatura)?|'
  r'verzenden|indienen)\b',
  caseSensitive: false,
);

/// Whether a button named [name] would submit an application (§8.6).
bool gaiaIsSubmitWord(String name) => _submitWords.hasMatch(name.trim());

final _nextWords = RegExp(
  r'^(next|continue|save (and|&) continue)\b',
  caseSensitive: false,
);

// FRAGILE(routines): iCIMS's step list, "Step 2 of 4. Applicant
// Questions(Current Step)".
final _stepStatus = RegExp(
  r'Step\s+(\d+)\s+of\s+(\d+)\.[^\n(]*\((Current|Completed|Incomplete) Step\)',
  caseSensitive: false,
);

/// Whether [screen], a read, shows a form's step list with every step
/// completed but the current one, where Next submits (BUG-545); null when it
/// shows no step list.
bool? gaiaOnlyStepLeft(String screen) {
  final status = <int, String>{};
  var total = 0;
  for (final match in _stepStatus.allMatches(screen)) {
    status[int.parse(match[1]!)] = match[3]!.toLowerCase();
    total = int.parse(match[2]!);
  }
  if (status.isEmpty) return null;
  return total > 1 &&
      status.length == total &&
      status.values.where((s) => s == 'current').length == 1 &&
      status.values.every((s) => s == 'current' || s == 'completed');
}

/// A control a click may reach before `report_posting` (§8.3, §3.7): one
/// that shows more of the posting.
final _showMore = RegExp(
  r'show more|read more|see more|view more|more details|see full|'
  r'full description|job description|^description$',
  caseSensitive: false,
);

/// Whether a click step only reads more of the posting: a tab, or a "Show
/// more".
bool _readsPosting(Map<String, Object?> step) =>
    '${step['type']}'.toLowerCase() == 'tabitem' ||
    _showMore.hasMatch('${step['name'] ?? ''}');

/// Whether [keys] (an `os_key` chord) types text into what has focus: a
/// printable key, alone or with Shift, Space, or a paste (BUG-497). Ctrl+S
/// or Ctrl+W don't.
bool _typesIntoFocus(Object? keys) {
  if (keys is! String) return false;
  final chord = keys
      .split('+')
      .map((part) => part.trim().toLowerCase())
      .toList();
  // "Shift++" is the plus key.
  if (chord.length > 2 && chord.last.isEmpty) {
    chord
      ..removeLast()
      ..last = '+';
  }
  final main = chord.last;
  final modifiers = chord.take(chord.length - 1).toSet();
  if (main == 'v' && modifiers.any((m) => m == 'ctrl' || m == 'control')) {
    return true;
  }
  if (main == 'insert' && modifiers.contains('shift')) return true;
  final plain = modifiers.every((m) => m == 'shift');
  return plain && (main.length == 1 || main == 'space');
}

/// Whether [keys] (an `os_key` chord) sends Enter or Return.
bool _sendsEnter(Object? keys) =>
    keys is String &&
    keys.split('+').any((key) {
      final name = key.trim().toLowerCase();
      return name == 'enter' || name == 'return';
    });

/// Why `routine_submit_check` refuses a submit (§8.6), or null when it's
/// allowed. A field counts as required unless it says it isn't.
String? gaiaSubmitRefusal({
  required GaiaRoutine routine,
  required Object? fields,
  required bool duplicate,
}) {
  if (routine.submit != GaiaRoutineSubmit.auto) {
    return 'This routine stops at Submit.';
  }
  if (fields is! List || fields.isEmpty) {
    return 'Pass every field you filled, with its source.';
  }
  final uncertain = [
    for (final field in fields)
      if (field is Map && field['uncertain'] == true) '${field['label']}',
  ];
  if (uncertain.isNotEmpty) {
    return 'Some fields are uncertain: ${uncertain.join('; ')}.';
  }
  final unsourced = [
    for (final field in fields)
      if (field is Map &&
          field['required'] != false &&
          !_sources.contains(field['source']))
        '${field['label']}',
  ];
  if (unsourced.isNotEmpty) {
    return 'Some required fields have no source: ${unsourced.join('; ')}.';
  }
  if (duplicate) return 'This application was already submitted.';
  return null;
}

const _sources = {'profile', 'answers', 'written', 'notes', 'prefilled'};

/// One plan window as the runner watches it: its name ("5-hour"), the share
/// used and when it resets.
typedef GaiaPlanWindow = ({String name, double used, DateTime? resetsAt});

/// The fullest plan window of [usage] at or past [line], with its account
/// (§8.8.2); null when none is.
({String account, GaiaPlanWindow window})? gaiaPlanLine(
  Map<String, List<GaiaPlanWindow>> usage,
  double line,
) {
  ({String account, GaiaPlanWindow window})? fullest;
  for (final MapEntry(key: account, value: windows) in usage.entries) {
    for (final window in windows) {
      if (window.used >= line &&
          (fullest == null || window.used > fullest.window.used)) {
        fullest = (account: account, window: window);
      }
    }
  }
  return fullest;
}

/// Past this, the current item stops at once (§8.8.2).
const kGaiaPlanStop = 0.99;

/// Calls the current item gets once the plan line is reached (§8.8.2).
const kGaiaWrapCalls = 15;

/// How long an attended handoff waits with no input from the user before
/// its item is parked (§9.3).
const kGaiaHandoffIdle = Duration(minutes: 10);

/// How long a form gets to stop changing after a step before the submit
/// check or a ready report: a site's autofill can land seconds after the
/// email is typed (§8.9).
const kGaiaFormSettle = Duration(seconds: 3);

/// The colour of a handoff waiting on the user (§9.3, §11.1): the screen
/// edge's and the side panel's header, as 0xRRGGBB.
const kGaiaHandoffColor = 0x40E0D0;

/// What an attended handoff's Resume sends the item chat (§9.3), saying
/// when [saved] that the notes are in the answer bank already: the model
/// otherwise reaches for memory_propose, refused in an item chat, and tells
/// the user they weren't saved.
String gaiaResumeMessage(String? notes, {bool saved = false}) => [
  'Resumed.',
  if (notes case final notes? when notes.trim().isNotEmpty) notes.trim(),
  if (saved)
    'Gaia has added this note to the answer bank (answers.md) for later '
        'applications: nothing more to save.',
  '',
  'Read the page again, then carry on with this item. End with '
      'report_outcome.',
  kGaiaUserSetStands,
].join('\n');

/// What resumes and retries tell an item about the page the user had while
/// it waited (BUG-512): their values win over the materials.
const kGaiaUserSetStands =
    'What the user set on the page while the item waited on them stands: '
    "don't change it, even where the materials say otherwise. Name any such "
    'difference in your report instead.';

/// What a retry of a parked item sends its item chat (§10.2): its tab may
/// still be open, with the form as far as it got, or may have been closed
/// since (BUG-490). [answers] is `answers.md` as it is now, which **Answer
/// these** may have added to since the item's first prompt.
String gaiaRetryMessage(String? notes, {String? answers}) => [
  "Retry this item. Its tab may still be open from the last try: if "
      "os_focused_window shows the item's site, read the page and carry on "
      "from where it stopped. Otherwise open the item's URL again with "
      "os_open; don't look for the tab in other windows.",
  if (answers case final answers? when answers.trim().isNotEmpty)
    'answers.md as it is now, which may answer what stopped it before:\n'
        '<file name="answers.md">\n${answers.trim()}\n</file>',
  if (notes case final notes? when notes.trim().isNotEmpty)
    '<notes>${notes.trim()}</notes>',
  kGaiaUserSetStands,
  'End with report_outcome.',
].join('\n');

/// [run] with item [index] back in the queue (§10.2): waiting, after the
/// items still waiting, or before them when [next] (a paused run's Retry,
/// BUG-478), with [note] added to its notes.
GaiaRoutineRun gaiaQueueRetry(
  GaiaRoutineRun run,
  int index, {
  String? note,
  bool next = false,
}) {
  final item = run.items[index];
  final added = note?.trim() ?? '';
  final notes = [
    if (item.notes case final kept? when kept.trim().isNotEmpty) kept.trim(),
    if (added.isNotEmpty) added,
  ].join('\n');
  final rest = [...run.items.take(index), ...run.items.skip(index + 1)];
  final waiting = rest.indexWhere(
    (kept) => kept.status == GaiaRunItemStatus.waiting,
  );
  return run.copyWith(
    items: rest
      ..insert(
        next && waiting >= 0 ? waiting : rest.length,
        item.copyWith(
          status: GaiaRunItemStatus.waiting,
          clearReason: true,
          notes: notes.isEmpty ? null : notes,
        ),
      ),
  );
}

/// Whether [item] is parked, for a note and a retry (§10.2).
bool gaiaItemParked(GaiaRunItem item) =>
    item.status == GaiaRunItemStatus.needsYou ||
    item.status == GaiaRunItemStatus.ready ||
    item.status == GaiaRunItemStatus.failed;

/// What a note on [item] answers, as it goes under in `answers.md` (§10.2):
/// its unanswered questions, or its reason.
String gaiaNoteQuestion(GaiaRunItem item) {
  final asked = [
    for (final question in item.outcome?['new_questions'] as List? ?? const [])
      if ('$question'.trim().isNotEmpty && !_handoff.hasMatch('$question'))
        '$question'.trim(),
  ];
  return asked.isNotEmpty ? asked.join(' ') : (item.reason ?? item.label);
}

/// The Jobs tracker entry submitted [item] of [routine]'s run started at
/// [runStarted] files (§13.1), as a job proposal's fields, sent on [day]:
/// the posting as its notes, then a line naming the run.
Map<String, Object?> gaiaJobFields(
  GaiaRoutine routine,
  GaiaRunItem item, {
  required DateTime day,
  required DateTime runStarted,
}) {
  // The outcome's, or the posting's when it left one out.
  String text(String key) => [
    '${item.outcome?[key] ?? ''}'.trim(),
    '${item.posting?[key] ?? ''}'.trim(),
  ].firstWhere((value) => value.isNotEmpty, orElse: () => '');
  final company = text('company');
  final posting = '${item.posting?['posting'] ?? ''}'.trim();
  return {
    'company': company.isEmpty
        ? Uri.tryParse(item.url)?.host ?? item.url
        : company,
    'title': text('role'),
    'status': routine.jobStage,
    'dateApplied': gaiaFormatWhen(day, hasTime: false),
    'applicationUrl': item.url,
    'notes': [
      if (posting.isNotEmpty) posting,
      'Applied by the routine "${routine.name}", in its run of '
          '${gaiaFormatWhen(runStarted.toLocal(), hasTime: false)}.',
    ].join('\n\n'),
    if (routine.jobSeasonId case final season?) 'seasonIds': [season],
  };
}

/// The id of [runId]'s message in its launch chat (§12, §13.1): where its
/// tracker entries are logged, with their Undo, and its summary goes. A
/// uuid, as a message's id is, the same on every device.
String gaiaRunMessageId(String runId) =>
    const Uuid().v5(Namespace.url.value, 'voyager:routine-run:$runId');

/// The questions [run]'s items met that the materials didn't answer
/// (§10.1), each once, in order. A password or code is a handoff (§9.1),
/// never the answer bank's.
List<String> gaiaRunQuestions(GaiaRoutineRun run) => [
  ...{
    for (final item in run.items)
      for (final question
          in item.outcome?['new_questions'] as List? ?? const [])
        if ('$question'.trim().isNotEmpty && !_handoff.hasMatch('$question'))
          '$question'.trim(),
  },
];

// FRAGILE(routines): a handoff's wording is the agent's own; report_outcome
// asks it to leave these out of new_questions, and this catches the rest.
final _handoff = RegExp(
  r'\b(password|passcode|one-time code|verification code|security code|'
  r'2fa|otp)\b',
  caseSensitive: false,
);

/// [run]'s items for the utility model's narrative (§12): how each ended,
/// and what was written for its open-ended questions. One not run was never
/// opened, so its label is only its link. One the user sent with "I
/// submitted it" is said to be theirs, or the narrative credits the routine.
String gaiaRunOutcomes(GaiaRoutineRun run) => [
  for (final item in run.items)
    [
      item.submittedByYou
          ? '- ${item.label}: submitted by the user themselves, not the routine'
          : '- ${item.label}: '
                '${item.status == GaiaRunItemStatus.waiting ? 'not run yet (not opened, so its posting is unknown)' : item.status.name}'
                '${(item.reason ?? '').isEmpty ? '' : ' (${item.reason})'}',
      for (final field in item.outcome?['fields'] as List? ?? const [])
        if (field is Map && field['source'] == 'written')
          '  - "${field['label']}": ${field['value']}',
    ].join('\n'),
].join('\n');

/// The summary posted in [run]'s launch chat (§12): its counts and lists made
/// here from the items, its usage, the utility model's [narrative], and next
/// steps: the parked tabs, the [questions] to answer, and the [added]
/// tracker entries, whose cards follow it with their Undo.
String gaiaRunSummary({
  required GaiaRoutine routine,
  required GaiaRoutineRun run,
  required List<String> questions,
  required int added,
  String? narrative,
}) {
  const groups = [
    (GaiaRunItemStatus.submitted, 'Submitted', 'submitted'),
    (GaiaRunItemStatus.ready, 'Ready to submit', 'ready to submit'),
    (GaiaRunItemStatus.needsYou, 'Need you', 'need you'),
    (GaiaRunItemStatus.skipped, 'Skipped', 'skipped'),
    (GaiaRunItemStatus.failed, 'Failed', 'failed'),
    (GaiaRunItemStatus.waiting, 'Not run', 'not run'),
  ];
  List<GaiaRunItem> of(GaiaRunItemStatus status) =>
      run.items.where((item) => item.status == status).toList();
  // A link's text and address as Markdown takes them.
  String link(GaiaRunItem item) =>
      '[${item.label.replaceAll('[', '(').replaceAll(']', ')')}]'
      '(${item.url.replaceAll('(', '%28').replaceAll(')', '%29')})';
  String percent(double? share) =>
      share == null ? '?' : '${(share * 100).round()}%';
  final tokens = NumberFormat.compact();
  final state = switch (run.state) {
    GaiaRunState.done => 'done',
    GaiaRunState.ended => 'ended',
    GaiaRunState.paused => 'paused',
    GaiaRunState.running => 'running',
  };
  final parked = run.items.where(gaiaItemParked).length;
  final ready = of(GaiaRunItemStatus.ready).isNotEmpty;
  final accounts = run.usage.planStart.length;
  return [
    '**Routine "${routine.name}"**: $state'
        '${run.stopReason == null || run.state == GaiaRunState.done ? '' : ' (${run.stopReason})'}. '
        '${[for (final (status, _, counted) in groups)
          if (of(status).isNotEmpty) '${of(status).length} $counted'].join(', ')}.',
    for (final (status, heading, _) in groups)
      if (of(status).isNotEmpty)
        [
          '**$heading**',
          for (final item in of(status))
            '- ${link(item)}'
                '${(item.reason ?? '').isEmpty ? '' : ' — ${item.reason}'}'
                // A requirement the materials contradict (BUG-526).
                '${item.posting?['fit'] == 'doubt' ? ' — **doubt:** ${item.posting?['reason'] ?? 'a stated requirement'}' : ''}',
        ].join('\n'),
    [
      'Usage: ${tokens.format(run.usage.counted)} tokens '
          '(+${tokens.format(run.usage.cacheRead)} cache reads)',
      for (final MapEntry(key: account, value: start)
          in run.usage.planStart.entries)
        for (final MapEntry(key: window, value: used) in start.entries)
          '${accounts > 1 ? '$account ' : ''}$window: ${percent(used)} → '
              '${percent(run.usage.planEnd[account]?[window])}',
    ].join(' · '),
    if (narrative case final narrative? when narrative.trim().isNotEmpty)
      narrative.trim(),
    if (parked > 0)
      '$parked parked ${parked == 1 ? 'item keeps its' : 'items keep their'} '
          'tab open. A note on its row, in the run card or the side panel, '
          'retries it${ready ? '; "I submitted it" files a ready one you sent '
                    'yourself' : ''}.',
    if (questions.isNotEmpty)
      [
        '**New questions** (${questions.length}), for the answer bank: '
            'Answer these on the run card, or on the run in the Routines tab.',
        for (final question in questions) '- $question',
      ].join('\n'),
    if (added > 0)
      'Added to the Jobs tracker: $added, listed below. Undo takes one back '
          'in the Actions tab.',
  ].join('\n\n');
}

/// The first message of the chat **Answer these** opens in [routine]'s
/// project (§10.1): it asks [questions], then appends the answers to
/// `answers.md`.
String gaiaAnswerPrompt(GaiaRoutine routine, List<String> questions) =>
    '''The routine "${routine.name}" met these questions that answers.md in this project's folder doesn't answer yet:

${questions.map((question) => '- $question').join('\n')}

Ask me them a few at a time, with ask_user where it helps. Then append my answers to answers.md, in my words, each under its question as a "## " heading, leaving what's there as it is.''';

/// The tools only item chats are offered (§8.3, §8.4, §8.6).
const kGaiaRoutineToolDefinitions = <Map<String, Object?>>[
  {
    'name': 'report_posting',
    'description':
        "Only in a routine's item chat. Report what the job posting says, "
        'before any click or typing on '
        'the page other than opening it and reading it. fit is skip when a '
        'skip rule matches what the posting explicitly states; a posting '
        'silent on a point is a go. fit is doubt when no skip rule matches '
        'but the posting explicitly states a requirement the materials '
        'contradict (a citizenship, clearance, degree, language or location '
        'they show you lack): the item goes on, flagged for the user, with '
        'that requirement in reason. A skip ends the item.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'company': {'type': 'string'},
        'role': {'type': 'string'},
        'location': {
          'type': 'string',
          'description': 'As the posting states it, or "Not stated".',
        },
        'dates': {'type': 'string'},
        'authorization': {'type': 'string'},
        'requirements': {'type': 'string'},
        'fit': {
          'type': 'string',
          'enum': ['go', 'doubt', 'skip'],
        },
        'reason': {
          'type': 'string',
          'description':
              'The skip rule that matched, the requirement behind a doubt, or '
              'the main doubt on a go.',
        },
        'posting': {
          'type': 'string',
          'description':
              "The posting's text as Markdown, at most 12000 characters.",
        },
      },
      'required': ['company', 'role', 'fit'],
    },
  },
  {
    'name': 'routine_submit_check',
    'description':
        "Only in a routine's item chat. Ask whether this application may be "
        'submitted, before clicking '
        'Submit. Pass every field you filled. The answer is allowed, or why '
        'not: then report ready with the form filled at the Submit button.',
    'inputSchema': {
      'type': 'object',
      'properties': {'fields': _fields},
      'required': ['fields'],
    },
  },
  {
    'name': 'report_outcome',
    'description':
        "Only in a routine's item chat. Report how the item ended. Always "
        'the last call, unless report_posting skipped the item. submitted only '
        'after routine_submit_check allowed it and the submit went through. '
        'ready only with every field the materials answer filled and every '
        'upload taken; otherwise needs_you, naming what is left. fields are '
        'as last read on the page.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'status': {
          'type': 'string',
          'enum': ['submitted', 'ready', 'needs_you', 'skipped', 'failed'],
        },
        'reason': {
          'type': 'string',
          'description': 'One line. Required unless submitted.',
        },
        'company': {'type': 'string'},
        'role': {'type': 'string'},
        'fields': _fields,
        'new_questions': {
          'type': 'array',
          'items': {'type': 'string'},
          'description':
              "Questions about you as a candidate the materials didn't "
              'answer, for the answer bank. Not a password, a one-time code '
              'or another step only the user can take: put that in reason.',
        },
      },
      'required': ['status'],
    },
  },
];

const _fields = <String, Object?>{
  'type': 'array',
  'items': {
    'type': 'object',
    'properties': {
      'label': {'type': 'string'},
      'value': {'type': 'string'},
      'source': {
        'type': 'string',
        'enum': ['profile', 'answers', 'written', 'notes', 'prefilled'],
        'description': 'prefilled: kept as the site filled it.',
      },
      'uncertain': {
        'type': 'boolean',
        'description':
            'True only for a value you doubt: a guess, or a prefilled value '
            "that looks wrong. A kept prefilled value the materials don't "
            'cover is not uncertain.',
      },
      'required': {'type': 'boolean'},
    },
    'required': ['label', 'source'],
  },
};

bool isGaiaRoutineTool(String name) =>
    kGaiaRoutineToolDefinitions.any((tool) => tool['name'] == name);

/// How an item ended, or why it stopped.
typedef GaiaItemEnd = ({GaiaRunItemStatus status, String reason});

/// [arguments] of an item chat's [tool] with `os_type` into a named field
/// replacing its text unless the step says append (GAIA_ROUTINES_HLD.md
/// §15.5); one at x and y, and other chats, add to it by default. A line
/// break in it is a new line, never Enter (`lines`, BUG-504), and a box that
/// takes a choice from a list isn't typed into (`picks`, BUG-503).
Map<String, Object?> gaiaItemArguments(
  String tool,
  Map<String, Object?> arguments,
) {
  Map<String, Object?> replacing(Map<String, Object?> step) =>
      step['name'] == null
      // One at x and y adds unless told not to: with no name to read back,
      // Ctrl+A in a document would wipe it.
      ? step
      : {
          ...step,
          if (!step.containsKey('append')) 'append': false,
          'lines': true,
          'picks': true,
        };
  return switch (tool) {
    'os_type' => replacing(arguments),
    'os_steps' => {
      ...arguments,
      'steps': [
        for (final step in arguments['steps'] as List? ?? const [])
          step is Map && step['action'] == 'type'
              ? replacing(step.cast<String, Object?>())
              : step,
      ],
    },
    _ => arguments,
  };
}

/// The context ceiling for an item turn (§8.5): the routine's [budget], or
/// 90% of the tier model's [window] when that's lower, so the ceiling parks
/// the item before the window fills (BUG-516).
int gaiaContextCeiling(int budget, int? window) =>
    window == null ? budget : math.min(budget, window * 9 ~/ 10);

/// The context window of a Claude [model], when it's known to be smaller
/// than routine work needs: Haiku's 200k (BUG-516). Null otherwise.
int? gaiaContextWindow(String? model) =>
    model != null && model.contains('haiku') ? 200000 : null;

/// One item turn's gate (GAIA_ROUTINES_HLD.md §8.3 to §8.6, §14): what the
/// agent may do, and how it ended. [focused] reads the window the os_ tools
/// work on: its address, null off a browser page. [stopTurn] stops the turn,
/// as Stop does.
class GaiaRoutineGate {
  GaiaRoutineGate({
    required this.routine,
    required this.mode,
    required this.itemUrl,
    required this.uploadPaths,
    required this.isDuplicate,
    required this.focused,
    required this.stopTurn,
    this.posting,
    int? window,
    Duration Function()? idle,
    DateTime Function()? clock,
    Future<void> Function(Duration)? sleep,
  }) : _clock = clock ?? DateTime.now,
       _idle = idle ?? (() => Duration.zero),
       _sleep = sleep ?? Future<void>.delayed,
       callLimit = routine.budgetCalls,
       contextCeiling = gaiaContextCeiling(routine.budgetContext, window) {
    startedAt = _clock();
  }

  /// The most context the turn may hold (§8.5): the routine's, under the
  /// tier model's window.
  final int contextCeiling;

  final GaiaRoutine routine;
  final GaiaRunMode mode;
  final String itemUrl;
  final List<String> uploadPaths;
  final bool Function(String url) isDuplicate;
  final Future<String?> Function() focused;
  final void Function(String why) stopTurn;
  final DateTime Function() _clock;
  final Future<void> Function(Duration) _sleep;

  /// When the last control step ended, and whether a read has come since
  /// that the form had [kGaiaFormSettle] to change before (§8.9). [_waited]
  /// is set once the gate has waited that out itself.
  DateTime? _changedAt;
  bool _settled = true;
  bool _waited = false;

  /// When the read in flight started, which is when it saw the form.
  DateTime? _readAt;

  /// How long since the user's last input anywhere (§9.3).
  final Duration Function() _idle;

  /// When the item's minutes started, moved on by the time an `ask_user`
  /// waited on the user.
  late DateTime startedAt;

  /// Carried over when the turn goes on from an earlier one's (§9.3,
  /// §10.2), whose posting was already read.
  Map<String, Object?>? posting;

  /// An attended `ask_user`'s question while it waits on the user, a
  /// handoff (§9.1), and since when.
  String? asking;
  DateTime? _askedAt;

  /// Called when [asking] changes.
  void Function()? changed;
  Map<String, Object?>? outcome;

  /// Set once `routine_submit_check` allowed the submit, with the page it
  /// was asked on, which a redirect may have made another posting's.
  bool gatePassed = false;
  String? _landed;

  /// The address of the last read that showed every step of its form
  /// completed but the current one, where Next submits (BUG-545).
  String? _lastStepAt;

  /// Fields, by the name a step gave them, whose last type or pick step
  /// stopped, and whether a report that left them out was sent back once
  /// (BUG-530).
  final _stoppedFields = <String>{};
  var _askedStopped = false;

  /// Tool calls so far, and the most the item may make: the budget, or
  /// fewer once the plan line is reached (§8.8.2).
  int calls = 0;
  int callLimit;

  /// Appended to each tool result while the run wraps up (§8.8.2).
  String? notice;

  /// Why the gate stopped the turn, which parks the item.
  GaiaItemEnd? stopped;

  bool get finished => outcome != null || stopped != null;

  /// How the item ended: a stop, its outcome, or "ended without reporting"
  /// (§8.1).
  GaiaItemEnd get result {
    if (stopped case final stop?) return stop;
    final reported = outcome;
    if (reported == null) {
      return (
        status: GaiaRunItemStatus.failed,
        reason: 'ended without reporting',
      );
    }
    final status = switch (reported['status']) {
      'submitted' => GaiaRunItemStatus.submitted,
      'ready' => GaiaRunItemStatus.ready,
      'skipped' => GaiaRunItemStatus.skipped,
      'failed' => GaiaRunItemStatus.failed,
      _ => GaiaRunItemStatus.needsYou,
    };
    return (status: status, reason: '${reported['reason'] ?? ''}'.trim());
  }

  /// Stops the turn and parks the item as needing you with [why].
  void park(String why) {
    if (finished) return;
    stopped = (status: GaiaRunItemStatus.needsYou, reason: why);
    stopTurn(why);
  }

  /// The plan line was reached in [window]: the item gets [kGaiaWrapCalls]
  /// more calls and is told so (§8.8.2).
  void wrapUp(String window) {
    if (notice != null) return;
    callLimit = calls + kGaiaWrapCalls;
    notice =
        'Plan usage is at $window. Finish this item in at most '
        '$kGaiaWrapCalls more tool calls, or stop where it is and report '
        'needs_you with how far you got.';
  }

  /// The context the turn holds now (§8.5).
  void context(int tokens) {
    if (tokens >= contextCeiling) {
      park('context too large (${contextCeiling ~/ 1000}k)');
    }
  }

  /// Parks the item once its minutes are up (§8.5), or an `ask_user` the
  /// user left 10 minutes without input (§9.3); called on a timer.
  void checkTime() {
    if (_askedAt case final asked?) {
      if (_clock().difference(asked) >= kGaiaHandoffIdle &&
          _idle() >= kGaiaHandoffIdle) {
        park('no answer in ${kGaiaHandoffIdle.inMinutes} minutes');
      }
      return;
    }
    if (_clock().difference(startedAt).inMinutes >= routine.budgetMinutes) {
      park('ran over budget (${routine.budgetMinutes} minutes)');
    }
  }

  static const _finished = GaiaToolResult(
    text: 'This item is finished. End your turn now.',
    isError: true,
  );

  /// Whether the item ended submitted or skipped, which closes its tab
  /// (§8.1); the others keep theirs open.
  bool get _closing =>
      stopped == null &&
      const {'submitted', 'skipped'}.contains(outcome?['status']);

  /// The one call a finished item may make: closing its tab.
  bool _closesTab(String tool, Map<String, Object?> arguments) =>
      _closing &&
      tool == 'os_key' &&
      '${arguments['keys']}'.replaceAll(' ', '').toLowerCase() == 'ctrl+w';

  String get _next => _closing
      ? 'Close the tab with os_key Ctrl+W, then end your turn.'
      : 'Leave the tab open and end your turn now.';

  static const _reads = {'os_read_screen', 'os_screenshot'};

  /// The steps [tool]'s call takes, each with its action.
  static List<Map<String, Object?>> _stepsOf(
    String tool,
    Map<String, Object?> arguments,
  ) => tool == 'os_steps'
      ? [
          for (final step in arguments['steps'] as List? ?? const [])
            if (step is Map) step.cast<String, Object?>(),
        ]
      : [
          {...arguments, 'action': tool.substring(3)},
        ];

  /// What [step] presses on: a click's control, or each end of a drag.
  static List<Map<String, Object?>> _pressed(Map<String, Object?> step) =>
      switch (step['action']) {
        'click' => [step],
        'drag' => [
          for (final end in [step['from'], step['to']])
            if (end is Map) end.cast<String, Object?>() else const {},
        ],
        _ => const [],
      };

  /// A refusal for Gaia's [tool], or null when it may run; asked before
  /// every call but the routine's own tools'.
  Future<GaiaToolResult?> refuse(
    String tool,
    Map<String, Object?> arguments,
  ) async {
    if (finished) return _closesTab(tool, arguments) ? null : _finished;
    if (_reads.contains(tool)) _readAt = _clock();
    if (tool == 'ask_user') {
      if (mode == GaiaRunMode.unattended) {
        return const GaiaToolResult(
          text:
              'Nobody is watching this run. Report needs_you with your '
              'questions instead.',
          isError: true,
        );
      }
      // A handoff: it waits with the edge lit (§9.1, §9.3).
      asking = '${arguments['question'] ?? ''}'.trim();
      _askedAt = _clock();
      changed?.call();
      return null;
    }
    // Only the os_ tools: no Voyager writes, memories or project reads.
    if (!tool.startsWith('os_')) {
      return GaiaToolResult(text: "Item chats can't use $tool.", isError: true);
    }
    // Before the read, not after: a window in front may be the user's own,
    // on another site, and its page would be in the item's context
    // (BUG-490).
    if (_reads.contains(tool)) {
      final url = await focused();
      if (url != null && !allowed(url)) {
        return GaiaToolResult(
          text:
              'The window the os_ tools work on is on '
              '${Uri.tryParse(url)?.host ?? url}, outside this item\'s sites, '
              "so it isn't read. Open the item's URL with os_open.",
          isError: true,
        );
      }
    }
    if (!isGaiaOsControl(tool, arguments)) return null;
    final steps = _stepsOf(tool, arguments);
    // Only the routine's own upload files may leave the machine (§14).
    if (steps.any(
      (step) => step['action'] == 'upload' && !_isUpload(step['path']),
    )) {
      return const GaiaToolResult(
        text: 'Only a file from <uploads> can be uploaded.',
        isError: true,
      );
    }
    if (posting == null &&
        !steps.every(
          (step) => switch (step['action']) {
            'open' || 'scroll' || 'focus' || 'window' => true,
            'click' => _readsPosting(step),
            _ => false,
          },
        )) {
      return const GaiaToolResult(
        text:
            'Call report_posting first. Until then only opening the posting, '
            "scrolling, and clicking its tabs or \"Show more\" are allowed.",
        isError: true,
      );
    }
    // Typing into whatever has focus, with no field named, goes wherever a
    // Tab left it, unchecked (BUG-497). Off a page, as in the Open dialog,
    // it's allowed.
    if (steps.any(
          (step) =>
              (step['action'] == 'type' && step['name'] == null) ||
              (step['action'] == 'key' && _typesIntoFocus(step['keys'])),
        ) &&
        await focused() != null) {
      return const GaiaToolResult(
        text:
            'Typing into what has focus on a web page is refused: name the '
            'field with os_type or os_pick. A field with no name to use is '
            'left for the user: report it as uncertain.',
        isError: true,
      );
    }
    if (gatePassed) return null;
    // A drag presses on its ends as a click does: one from a control to
    // itself is a click on it (BUG-570).
    final pressed = [for (final step in steps) ..._pressed(step)];
    if (pressed.any((end) => gaiaIsSubmitWord('${end['name'] ?? ''}'))) {
      return const GaiaToolResult(
        text:
            'That button looks like it submits the application. Call '
            'routine_submit_check first.',
        isError: true,
      );
    }
    if (_lastStepAt != null &&
        pressed.any(
          (end) => _nextWords.hasMatch('${end['name'] ?? ''}'.trim()),
        )) {
      return const GaiaToolResult(
        text:
            'Every other step of this form shows completed, so Next here '
            'submits the application. Call routine_submit_check first.',
        isError: true,
      );
    }
    // A click at a point could be on Submit, which only a name tells.
    final unnamed = pressed.any((end) => end['name'] == null);
    // Enter in a form field submits the form as the button does (§3.5); a
    // native window such as the Open dialog has no address, and takes it.
    // A line break typed into a named field is never Enter: gaiaItemArguments
    // has it put in only where it's a new line (BUG-504).
    final enters = steps.any(
      (step) => step['action'] == 'key' && _sendsEnter(step['keys']),
    );
    if (!unnamed && !enters) return null;
    if (await focused() == null) return null;
    if (unnamed) {
      return const GaiaToolResult(
        text:
            'A click at a point on a web page could be the submit button, so '
            'it is refused until routine_submit_check allows the submit. Name '
            'the control, by its label if it has no name.',
        isError: true,
      );
    }
    return const GaiaToolResult(
      text:
          'Enter on a web page can submit the form, so it is refused until '
          'routine_submit_check allows the submit. For a search field that '
          'runs on Enter, use os_pick.',
      isError: true,
    );
  }

  /// [result] of Gaia's [tool] once it ran: counted against the budget, its
  /// window checked against the allowed sites (§14), and the plan notice
  /// added.
  Future<GaiaToolResult> ran(
    String tool,
    Map<String, Object?> arguments,
    GaiaToolResult result,
  ) async {
    calls++;
    // The wait on the user isn't the item's time (§8.5).
    if (tool == 'ask_user' && _askedAt != null) {
      startedAt = startedAt.add(_clock().difference(_askedAt!));
      asking = null;
      _askedAt = null;
      changed?.call();
    }
    final readAt = _readAt ?? _clock();
    _readAt = null;
    // A read with no step list keeps what the last showed on the same page,
    // as one of only the buttons.
    if (result.text.contains('<screen_data>')) {
      final address = RegExp(
        r'^Address: (.*)$',
        multiLine: true,
      ).firstMatch(result.text)?[1];
      switch (gaiaOnlyStepLeft(result.text)) {
        case true:
          _lastStepAt = address ?? '';
        case false:
          _lastStepAt = null;
        case null:
          if (address != _lastStepAt) _lastStepAt = null;
      }
    }
    // A scroll changes no value: the settle goes on (BUG-572).
    final scrolled = _stepsOf(
      tool,
      arguments,
    ).every((step) => step['action'] == 'scroll');
    if (isGaiaOsControl(tool, arguments) && scrolled) {
      _noteStoppedFields(tool, arguments, result.text);
    } else if (isGaiaOsControl(tool, arguments)) {
      _noteStoppedFields(tool, arguments, result.text);
      _changedAt = _clock();
      _settled = false;
      _waited = false;
      // A value changed after the check isn't one it allowed (§8.9): the
      // Submit click, or a confirmation's, keeps the pass.
      if (_stepsOf(tool, arguments).any(
        (step) => const {'type', 'pick', 'upload'}.contains(step['action']),
      )) {
        gatePassed = false;
      }
    } else if (_reads.contains(tool) &&
        (_waited ||
            (_changedAt != null &&
                readAt.difference(_changedAt!) >= kGaiaFormSettle))) {
      _settled = true;
    }
    if (isGaiaOsControl(tool, arguments) && !finished) {
      final url = await focused();
      if (url != null && !allowed(url)) {
        park('left the allowed sites (${Uri.tryParse(url)?.host ?? url})');
      }
    }
    if (calls >= callLimit && !finished) {
      park(
        notice != null
            ? 'plan usage reached its line while it ran'
            : 'ran over budget (${routine.budgetCalls} calls)',
      );
    }
    if (notice == null) return result;
    return GaiaToolResult(
      text: '${result.text}\n\n$notice',
      isError: result.isError,
      image: result.image,
      mimeType: result.mimeType,
    );
  }

  /// Keeps [_stoppedFields] from [tool]'s [text]: a type or pick step that
  /// ran fills its field; the one a call stopped at didn't (BUG-530).
  void _noteStoppedFields(
    String tool,
    Map<String, Object?> arguments,
    String text,
  ) {
    final steps = _stepsOf(tool, arguments);
    final ran = switch (RegExp(r'^Stopped after (\d+) of ').firstMatch(text)) {
      final stop? => int.parse(stop[1]!),
      _ => text.startsWith('Sent') ? steps.length : null,
    };
    if (ran == null) return;
    for (final (index, step) in steps.indexed) {
      final name = '${step['name'] ?? ''}'.trim();
      if (name.isEmpty || !const {'type', 'pick'}.contains(step['action'])) {
        continue;
      }
      if (index < ran) _stoppedFields.remove(name);
      if (index == ran) _stoppedFields.add(name);
    }
  }

  /// Of [_stoppedFields], those [report] doesn't name in its reason or
  /// fields.
  List<String> _unnamedStopped(Map<String, Object?> report) {
    final named = [
      '${report['reason'] ?? ''}',
      for (final field in report['fields'] as List? ?? const [])
        if (field is Map) '${field['label'] ?? ''}',
    ].join('\n').toLowerCase();
    return [
      for (final name in _stoppedFields)
        if (!named.contains(name.toLowerCase())) name,
    ];
  }

  /// Whether [url] is on the item's own site, or one of the routine's
  /// domains (§14).
  bool allowed(String url) {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    final own = Uri.tryParse(itemUrl)?.host.toLowerCase() ?? '';
    bool under(String domain) {
      final d = domain.trim().toLowerCase();
      return d.isNotEmpty && (host == d || host.endsWith('.$d'));
    }

    return host.isEmpty || under(_site(own)) || routine.domains.any(under);
  }

  /// [host]'s site, its last two labels: jobs.acme.com allows
  /// careers.acme.com. Under a country's second level it's three, so
  /// jobs.acme.co.uk allows careers.acme.co.uk but not other.co.uk.
  static String _site(String host) {
    final labels = host.split('.');
    final keep =
        labels.length > 2 &&
            labels.last.length == 2 &&
            const {
              'ac',
              'co',
              'com',
              'edu',
              'gov',
              'ne',
              'net',
              'or',
              'org',
            }.contains(labels[labels.length - 2])
        ? 3
        : 2;
    return labels.length <= keep
        ? host
        : labels.sublist(labels.length - keep).join('.');
  }

  /// A call to one of [kGaiaRoutineToolDefinitions].
  Future<GaiaToolResult> call(
    String tool,
    Map<String, Object?> arguments,
  ) async {
    if (finished) return _finished;
    switch (tool) {
      case 'report_posting':
        final fit = arguments['fit'];
        if (fit != 'go' && fit != 'doubt' && fit != 'skip') {
          return const GaiaToolResult(
            text: 'fit is go, doubt or skip.',
            isError: true,
          );
        }
        final text = arguments['posting'];
        posting = {
          ...arguments,
          if (text is String && text.length > 12000)
            'posting': text.substring(0, 12000),
        };
        if (fit == 'skip') {
          outcome = {
            'status': 'skipped',
            'reason': arguments['reason'] ?? 'a skip rule matched',
            'company': ?arguments['company'],
            'role': ?arguments['role'],
          };
          return GaiaToolResult(
            text:
                "The item is skipped, which ends it: don't call "
                'report_outcome. $_next',
            isError: false,
          );
        }
        return const GaiaToolResult(
          text: 'Recorded. Go on with the application.',
          isError: false,
        );
      case 'routine_submit_check':
        if (!_settled) {
          await _settle();
          gatePassed = false;
          return const GaiaToolResult(
            text:
                'Not yet: a form can still change for a moment after typing, '
                'as when a site fills fields from a saved profile. Read it now '
                'with os_read_screen, fix any value that differs from your '
                'fields, then call routine_submit_check again.',
            isError: false,
          );
        }
        final url = await focused();
        final why = gaiaSubmitRefusal(
          routine: routine,
          fields: arguments['fields'],
          duplicate: isDuplicate(itemUrl) || (url != null && isDuplicate(url)),
        );
        gatePassed = why == null;
        _landed = url;
        return GaiaToolResult(
          text: why == null
              ? 'Allowed: submit it, then report_outcome submitted.'
              : 'Not allowed: $why Leave the form filled and report ready.',
          isError: false,
        );
      case 'report_outcome':
        final status = arguments['status'];
        if (status is! String ||
            !const {
              'submitted',
              'ready',
              'needs_you',
              'skipped',
              'failed',
            }.contains(status)) {
          return const GaiaToolResult(
            text: 'status is submitted, ready, needs_you, skipped or failed.',
            isError: true,
          );
        }
        if (status != 'submitted' &&
            '${arguments['reason'] ?? ''}'.trim().isEmpty) {
          return const GaiaToolResult(
            text: 'Give a one-line reason.',
            isError: true,
          );
        }
        if (status == 'ready' && !_settled) {
          await _settle();
          return const GaiaToolResult(
            text:
                'Read the form once more with os_read_screen first: it can '
                'still change for a moment after typing. Fix any value that '
                'changed, then report again.',
            isError: true,
          );
        }
        // A field whose step stopped and that the report leaves out, as
        // Cisco's School: sent back once, to read and name it (BUG-530).
        if ((status == 'ready' || status == 'needs_you') && !_askedStopped) {
          final unnamed = _unnamedStopped(arguments);
          if (unnamed.isNotEmpty) {
            _askedStopped = true;
            return GaiaToolResult(
              text:
                  'Not recorded: a step into ${unnamed.map(jsonEncode).join(', ')} '
                  "stopped, nothing filled it after, and this report doesn't "
                  'name it. Read the form. Name each one still empty in reason, '
                  'with what stopped it as the step said; one the materials '
                  'answer makes it needs_you. If it holds its value now, report '
                  'again as it is.',
              isError: true,
            );
          }
        }
        // Only through the gate (§8.4). The page it landed on counts as
        // submitted too (§7.3).
        outcome = status == 'submitted' && !gatePassed
            ? {
                ...arguments,
                'status': 'ready',
                'reason': 'reported submitted without the gate',
              }
            : {
                for (final MapEntry(:key, :value) in arguments.entries)
                  if (key != 'landed') key: value,
                if (status == 'submitted') 'landed': ?_landed,
              };
        return GaiaToolResult(text: 'Recorded. $_next', isError: false);
    }
    return GaiaToolResult(text: 'Unknown tool: $tool', isError: true);
  }

  /// Waits out what's left of [kGaiaFormSettle] since the last step, so the
  /// next read sees the form settled.
  Future<void> _settle() async {
    final left = kGaiaFormSettle - _clock().difference(_changedAt ?? _clock());
    if (left > Duration.zero) await _sleep(left);
    _waited = true;
  }

  /// Whether the CLI's own [tool] may run (§14): no shell, file edits or web
  /// tools; `Read` only on an upload.
  bool permits(String tool, Map<String, Object?> input) =>
      tool == 'Read' && _isUpload(input['file_path']);

  /// Whether [path] is one of [uploadPaths].
  bool _isUpload(Object? path) {
    String key(Object? path) =>
        '${path ?? ''}'.replaceAll('/', r'\').toLowerCase();
    return uploadPaths.any((upload) => key(upload) == key(path));
  }
}
