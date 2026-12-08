# Gaia — Morning Briefing (HLD)

Status: **design, not built** (2026-12-07). Nothing here is checked yet; §14 lists what Phase 0
has to prove before building on it.

## 1. Summary

Every morning, a **briefing** is waiting in Gaia: the news since the last one, picked and
written to the user's own instructions ("Ignore sports, focus on tech"). It's written in the
cloud before the PC is on, so it's there when Voyager starts.

It runs on the **user's own Claude subscription**, not an API key. Each user keeps a **private
GitHub repo** made from a Voyager template. A GitHub Actions workflow in that repo wakes every
hour, asks Voyager's backend whether a briefing is due, and if so runs the real `claude` CLI
headless with the user's `claude setup-token` token. Voyager's backend (Firebase) holds the
settings and stores the result; Gaia shows it.

The pieces:

1. **The backend** (§5): one HTTPS Cloud Function, `briefingApi`, authorised by a per-user
   **briefing key**, plus a callable to make and revoke keys. It decides when a run is due,
   hands the run its settings and context, and stores the reading and the run's status.
2. **The template repo** (§6): a workflow and a few small Node scripts. It gets the user's
   settings, picks which Claude account to run on (§7), collects news from feeds (§8.1), runs
   Claude (§8.2), checks what it wrote (§8.4) and uploads it.
3. **The reading** (§9): structured stories, each with a **quick, standard and long** version,
   sources, tags and follow links.
4. **Gaia** (§10): a Briefing tab in settings with a setup guide, the reading view, the status
   card that explains failures (§11), Run now, More/Less like this, Follow, and Ask about this
   story.
5. **Push and phone** (§10.6): a notification when the briefing is ready, and the reading on the
   Android app.

## 2. Goals and non-goals

Goals:
- The briefing is there when the user sits down, with no click, as long as the PC was off.
- Any Voyager user can set it up with their own repo and subscription. Voyager pays nothing per
  briefing beyond Firebase's free tier.
- Every failure is explained in words the user can act on. An expired token says it's the token,
  names the secret to replace and links to it.
- A missed hour is retried once; a missed day is covered by the next briefing.
- The prompt stays small as the user reacts to stories and follows events (§12.1, §12.2).
- Links in a briefing are real: every one was in the feeds or on a page Claude opened (§8.4).

Non-goals (v1):
- API-key runs. The design keeps the Claude step in one script, so a key-based runner could be
  added later, but v1 is subscription-only.
- Codex. It has no documented way to run on a ChatGPT login in CI (§15).
- Running the briefing on Voyager's own servers or on the user's PC as the normal path. The PC is
  only used when the user presses Run now (§10.4).
- Audio or read-aloud.
- Full article text in Voyager. A briefing keeps summaries and links, not copies.

## 3. Glossary

| Term | Meaning |
|---|---|
| Briefing | One day's reading, stored at `users/{uid}/gaia_briefings/{date}`. |
| Run | One workflow run that claimed a briefing (§5.3). |
| Try | One attempt at writing the briefing. Two per day (§5.5). |
| Briefing key | A random secret made in Gaia, stored in the user's repo. Identifies the user to `briefingApi`. |
| Account | One Claude subscription, given to the repo as one `setup-token` token. One or two per repo (§7). |
| Candidate | A news item the feed step found: title, outlet, time, snippet, URL. |
| Follow | An event the user follows (§12.2), with a short "story so far". |

## 4. The flow

```
GitHub (user's private repo)                        Firebase                         Gaia
──────────────────────────                          ────────                         ────
hourly cron ─► claim ──────────────────────────────► due? lease? ──► settings,
                                                     context ◄──────── prefs, follows
  not due ◄── exit (≈1 min)
  due:
  pick account (§7) ─ preflight each token
  collect feeds (§8.1) ─► candidates.json
  claude -p … (§8.2) ─► reading.json
  check (§8.4)
  upload ───────────────────────────────────────────► store reading ──► gaia_notify ──► phone push
  status (always) ──────────────────────────────────► store status ──────────────────► status card
                                                                         Voyager start ─► reading
```

## 5. The backend

### 5.1 Briefing keys

- **Making one:** Gaia calls the callable `briefingCreateKey` (signed in). It makes 32 random
  bytes, stores `briefing_keys/{sha256}` = `{uid, createdAt, revokedAt: null}` and returns the
  key once. Gaia shows it with a Copy button and, if `gh` is there, offers to set the secret
  (§10.1). Making a new key revokes the old one.
- **Revoking:** `briefingRevokeKey` sets `revokedAt`. The next run gets `key_revoked` (§11).
- `briefing_keys` is top-level, so no client rule matches it and clients can't read it.
- **Limits per key:** 30 claims an hour, 6 uploads a day, a reading under 256 KB, a status under
  4 KB. Over the limit is a 429 with a reason the workflow reports in its log.

### 5.2 `briefingApi` (HTTPS, `onRequest`)

Every call carries `Authorization: Bearer <briefing key>` and the workflow's version.

| Route | Does |
|---|---|
| `POST /claim` | §5.3. Returns `{due: false, why}` or `{due: true, runId, settings, context}`. `force: true` skips the time checks (Run now). |
| `POST /status` | Records how a run ended (§11). Always called, success or not. |
| `POST /reading` | Stores a checked reading (§9) for the run's date, then writes a `gaia_notify` document (§10.6). |

### 5.3 When a run is due

A claim is due when all of these hold, in the user's time zone:

- the briefing is on and today isn't a day off;
- it's at or after the user's hour, and before the cut-off (the hour + 4 h);
- today has no stored briefing;
- today has used fewer than **2 tries** (§5.5);
- no other run holds the lease.

A due claim takes a **40-minute lease**. Only an attempt at writing counts as a try: a run that
GitHub never started, or one that stopped before Claude ran, doesn't use one up. After two failed
tries the day is given up and the user is told (§11.3). The next day starts again with two tries.

**The window covers the gap.** Each briefing covers the news since the last stored briefing, at
most 72 hours. A skipped day isn't lost: the next briefing covers both days.

### 5.4 Firestore

| Path | Written by | Holds |
|---|---|---|
| `briefing_keys/{hash}` | functions | §5.1 |
| `briefing_dispatch/{uid}` | functions | the encrypted GitHub token, repo name, last dispatch (§5.5) |
| `users/{uid}/gaia_briefing/settings` | Gaia | §10.2 |
| `users/{uid}/gaia_briefing/state` | functions | lease, tries today, dispatches today, last success, last status, accounts seen (§7.3), workflow version |
| `users/{uid}/gaia_briefings/{date}` | functions | the reading (§9) |
| `users/{uid}/gaia_briefing_reactions/{storyId}` | Gaia | `{tags, reaction: more\|less, at}` |
| `users/{uid}/gaia_briefing_follows/{id}` | Gaia, functions | §12.2 |

`firestore.rules`: `gaia_briefings` gets a read-only rule like `weather`, and `gaia_briefing`
allows the client to write only the `settings` document. These are read and written directly,
like the weather, not through Voyager's synced tables.

### 5.5 Starting runs and retrying

GitHub's `schedule` trigger can start late or not at all, and it can't be run more often than
hourly without passing the free minutes (each check bills at least one minute). So runs are
started two ways:

1. **Dispatch from the backend (optional, recommended).** The user gives Voyager a
   **fine-grained GitHub token** scoped to their briefing repo only, with *Actions: read and
   write* (§10.1 step 5). It's stored encrypted in `briefing_dispatch/{uid}` (top-level,
   server-only). A scheduled function, `briefingTick`, runs every 5 minutes (one Cloud Scheduler
   job for all users) and calls GitHub's `workflow_dispatch` API for each user who is due and has
   no run going. A dispatched run usually starts within a minute or two, at the user's hour
   rather than up to an hour late.
2. **The hourly cron**, kept as the fallback. Without the token it's the only trigger; with it,
   it catches anything the backend missed. A claim that isn't due exits in about a minute.

**Noticing a run that went wrong**, with the dispatch token:

| What happened | Noticed when | Then |
|---|---|---|
| A dispatch never started a run | no claim 10 min after the dispatch | dispatch again (no try used) |
| A run claimed and died silently (runner lost, cancelled) | its lease runs out with no status | marked `lost`, counts as a try, dispatch again if a try is left |
| A run failed with a reason (§11.1) | its status | dispatch the second try at once, unless the reason can't be fixed by retrying |

Without the token, the second try waits for the next hourly cron.

**Retrying inside a run.** Most failures are retried by the run itself, straight away, without
waiting for a new run:

- `timeout`, `bad_output`, `unknown`: the second try runs in the same job with a fresh Claude
  session (and the other account, if there is one). A real run takes about 5–15 minutes, so two
  tries fit in one job under the 45-minute limit.
- `token_expired`, `token_invalid`, `usage_limit`: switch to the other account if there is one
  (no try used, §7.2). Otherwise give up for the day straight away: waiting doesn't fix an
  expired token, and a 5-hour limit won't reset within the window.
- `no_news`: one retry after 10 minutes, in the same job (feeds are sometimes briefly down).

At most 6 dispatches a day per user, whatever happens.

## 6. The template repo

A public template, `voyager-briefing-template`. The user makes a **private** copy with "Use this
template" (or `gh repo create --template`, §10.1).

Secrets:

| Secret | Holds |
|---|---|
| `VOYAGER_BRIEFING_KEY` | the briefing key |
| `VOYAGER_BRIEFING_URL` | `briefingApi`'s URL (filled in by the setup guide) |
| `CLAUDE_TOKEN_1` | the first account's `claude setup-token` token |
| `CLAUDE_TOKEN_2` | optional, a second account (§7) |

`.github/workflows/briefing.yml`:

- `on: schedule: cron: '7 * * * *'` (off the hour, when GitHub is less busy) and
  `workflow_dispatch` with a `force` input for Run now.
- `concurrency: briefing` so two runs never overlap, `timeout-minutes: 45`.
- Steps: claim → (stop unless due) → install Claude Code → pick account → collect → write →
  check → upload, with the second try in the same job (§5.5). A final `if: always()` step posts
  the status.

The repo keeps no prompt and no feed list of its own: both come from the claim (§8.3), so most
changes reach every user without them touching their copy. The workflow sends its version with
every call; a copy too old for the backend gets `{due: false, why: "update_needed"}`, and Gaia
tells the user how to update (§11).

**Cost:** about one billed minute per hourly check (≈720 a month) plus 5–10 for each real run.
Private repos get 2,000 free minutes a month.

## 7. Two subscriptions

### 7.1 Choosing

With `CLAUDE_TOKEN_2` set, each run checks both accounts and uses the one with **more room
left**: the lower weekly use, unless that one's 5-hour window is above 80%.

How a run reads an account's use, in order (Phase 0 settles which work, §14):

1. **Preflight turn.** `claude -p "Reply OK" --output-format stream-json --verbose` with that
   account's token. This also proves the token works (§11.1). Its `rate_limit_event` carries the
   five-hour and weekly use, the same event Gaia reads in `claude_code_events.dart`, but not
   every turn has one.
2. **The usage endpoint** Gaia already reads, `GET api.anthropic.com/api/oauth/usage`
   (`claude_oauth_usage.dart`). It's undocumented, and a `setup-token` token may not be allowed
   to read it.
3. **Neither:** alternate by day.

### 7.2 Failing over

The other account is tried in the same run, without counting a second run, when the first one's
preflight or write fails with `token_expired`, `token_invalid` or `usage_limit`. If one account
fails and the other succeeds, the run succeeds; Gaia still shows a warning card for the failed
account (§11) so it's fixed before it matters.

### 7.3 Labels

Each token gets a label in settings ("Personal", "Work") and the run reports usage by slot
(`1`/`2`). The briefing's footer says which account wrote it.

## 8. Writing a briefing

### 8.1 Collecting (no Claude)

`collect.mjs` fetches, in parallel with a 10-second timeout each:

- **Default feeds:** a short built-in list of broad sources (world, business, tech, science),
  kept in the backend and sent with the claim.
- **Topic searches:** a Google News RSS search
  (`news.google.com/rss/search?q=…&hl=…&gl=…`) for each of the user's topics (§10.2) and each
  follow's queries (§12.2).
- **The user's own feeds.**

It keeps items published since the window's start (§5.3), drops duplicates (same URL, or titles
that are almost the same), caps them at 250, and writes `candidates.json`. A feed that fails is
listed in the status as a warning, not an error. Zero candidates at all is `no_news` (§11).

### 8.2 The Claude run

In a fresh working folder holding `candidates.json` and `context.json` (§8.3):

```
claude -p "$(cat prompt.md)" --model <sonnet|opus> \
  --output-format stream-json --verbose \
  --allowedTools "Read,Write,WebFetch,WebSearch"
```

Claude:

1. Reads the candidates and picks and groups stories by the user's instructions, preferences
   (§12.1) and story count.
2. **Searches the open web** for what the feeds missed: the topics in the user's instructions,
   each follow without a candidate (§12.2), and big stories covered by only one source. It's
   allowed up to 15 searches.
3. Opens the articles it needs with WebFetch (up to 25) for the standard and long versions.
4. Writes `reading.json` (§9).

No `Bash`, `Edit` or MCP tools. Articles are untrusted text, and with these tools a page that
contains instructions can't run commands or read the secrets.

The run is killed after 20 minutes (`timeout`), reported as `timeout`.

### 8.3 What Claude gets

`prompt.md` comes from the backend (versioned there), filled with:

- the user's instructions, topics, story count and language;
- **preferences** (§12.1): at most 10 "more" and 10 "less" tags;
- **follows** (§12.2): each one's title, story so far (≤ 120 words) and queries;
- **recent headlines**: the last 3 briefings' headlines and tags, one line each, to skip
  repeats and mark updates;
- **memories** (§13), if turned on: at most 1,500 characters.

Together these stay under about 4,000 tokens however long the user has used it.

### 8.4 Checking

`check.mjs` runs before upload:

- `reading.json` matches the schema (§9) and the size limit.
- **Every link** is in `candidates.json`, or was in a WebSearch result or a WebFetch call in the
  run's stream-json. Any other link is removed; a story left with no source is dropped and
  counted in the status.
- At least one story. Otherwise `bad_output` (§11).

`briefingApi` checks the schema and size again.

## 9. The reading

```
{
  date, windowStart, windowEnd, account: "1", model,
  intro: "2–3 sentence overview of the day",
  sections: [{ name, stories: [{
    id,                                 // stable within the briefing
    headline,
    tags: ["ai", "nvidia"],             // 1–3, lower case, for §12.1
    quick:    "1–2 sentences",
    standard: "one paragraph, ~80–120 words",
    long:     "background and detail, ~300–450 words",
    sources: [{ outlet, title, url }],  // 1–4
    followId?, isUpdate?                // §12.2
  }]}],
  follows: [{ id, news: true|false, storyId?, soFar, resolved? }],
  warnings: []                          // e.g. feeds that failed
}
```

**Why three versions of every story and not long ones on demand:** they come from one run that
already read the articles. Writing a long version later would mean another Claude call with the
sources fetched again. Ten stories at all three lengths is about 8,000 words, well within one run.

## 10. Gaia

### 10.1 Setup guide (Settings → Briefing)

Each step ticks itself off when Gaia sees it done:

1. **Make your repo.** With `gh` signed in: one button runs `gh repo create <name> --private
   --template …`. Without it: a link to "Use this template", and the name typed back in.
2. **Add your Claude account.** Tells the user to run `claude setup-token` in a terminal (it opens
   a browser) and gives a box to paste the token into. Gaia sets the secret with
   `gh secret set CLAUDE_TOKEN_1` and doesn't keep the token. Without `gh`: a link to the repo's
   secrets page and the exact name to use. Records the date for the expiry warning (§11.2).
   An **Add a second account** link repeats this for `CLAUDE_TOKEN_2`.
3. **Connect to Voyager.** Makes the briefing key (§5.1) and sets `VOYAGER_BRIEFING_KEY` and
   `VOYAGER_BRIEFING_URL` the same way.
4. **Test run.** Run now (§10.4) and wait for the status.
5. **Start on time (optional, recommended).** Links to GitHub's new fine-grained token page with
   the steps: only the briefing repo, *Actions: read and write*, an expiry date. The user pastes
   the token; Gaia sends it to `briefingSetDispatch` (callable), which checks it can dispatch the
   workflow and stores it (§5.5). Explains in one line: without it, runs start up to an hour late
   and a failed try waits an hour.

A setup check warns if the repo is public: Actions logs would show what the briefing read.

### 10.2 Settings

Stored in `gaia_briefing/settings`:

- on/off, the hour, time zone (from the PC, editable), days off;
- **instructions** (free text, up to 2,000 characters);
- **topics** (chips, used for feed searches);
- own feeds (URLs, checked when added);
- story count (5–20, default 10) and the **default view**: quick, standard or long;
- model: Sonnet (default) or Opus;
- account labels (§7.3);
- **Use my memories** (§13), off by default.

Changes apply to the next claim.

### 10.3 The reading view

- A **Briefing** entry at the top of Gaia's sidebar, with a dot when today's is unread. Past
  briefings are listed under it by date.
- The intro, then sections of story cards. A **Quick · Standard · Long** switch at the top sets
  every card; each card has its own switch, so one story can be opened long while the rest stay
  quick.
- Each card: headline, the chosen version, sources as links, tags, and **More like this**, **Less
  like this**, **Follow**, **Ask about this**.
- Followed stories carry a follow mark and "Update" when `isUpdate`. A **Followed** strip at the
  end lists every follow: "news today" (jumps to the story) or "no news".
- The footer: covered period, account, model, warnings.

### 10.4 Run now

Shown on the status card after a failure, in settings, and on the empty "not here yet" view.
With `gh`: `gh workflow run briefing.yml -f force=true` on the user's repo, then Gaia watches
the state document. Without `gh`: opens the repo's Actions page. A forced run doesn't count
against the day's two runs and replaces today's briefing if there is one (after a confirm).

### 10.5 Ask about this

Opens a normal Gaia chat, on the user's local CLI, with the story's long version and source
links as its first message's context, and the composer focused. Desktop only in v1.

### 10.6 Push and phone

- On upload, `briefingApi` writes a `gaia_notify` document (kind `briefing`, title "Your
  briefing is ready", the intro's first sentence). The existing `gaiaNotify` function sends it
  to the user's paired phones. A setting turns it off.
- A failed day (§11.3) sends one push too.
- The Android app gets a Briefing screen reading the same documents: the same cards, switches and
  More/Less/Follow buttons; no Ask about this.

## 11. Status and errors

### 11.1 What a run reports

| Reason | Detected by | Gaia says | Fix offered |
|---|---|---|---|
| `token_expired` / `token_invalid` | preflight fails with an auth error (exact text from Phase 0) | "Your Claude token for **Personal** has expired. Run `claude setup-token` and replace the `CLAUDE_TOKEN_1` secret." | Replace token (§10.1 step 2) |
| `usage_limit` | the run's error text, or the preflight's usage | "**Personal** hit its usage limit. Next try at 7:07." | Run now later |
| `timeout` | `timeout` exit | "Writing took over 20 minutes and was stopped." | Run now |
| `no_news` | zero candidates | "None of the news feeds answered." + the feeds that failed | Check feeds |
| `bad_output` | §8.4 | "Claude's briefing didn't pass the checks." + the check that failed | Run now |
| `key_revoked` / `key_unknown` | `briefingApi` 401 | Shown from Firestore state, since the run can't report it: "Your repo's Voyager key was replaced." | Set the key again |
| `update_needed` | claim | "Your briefing repo is out of date." + how to update | Link |
| `unknown` | anything else | The last 20 lines of output, collapsed | Run now, open the run's log |
| `lost` | the lease ran out with no status (§5.5) | "This morning's run stopped without reporting. GitHub may have cancelled it." | Run now, open the run's log |
| `dispatch_failed` | GitHub refused a dispatch (401/403/404) | "Voyager can't start your briefing: the GitHub token was refused or has expired." | Replace the token (§10.1 step 5) |

Each status carries the run's URL on GitHub, so the card can open its log.

### 11.2 What Gaia notices itself

- **No run reported.** The user's hour + 2 h has passed, no status today, and it isn't a day
  off: "This morning's run didn't report in. GitHub may have skipped it, or the workflow is
  turned off." Offers Run now and the Actions page.
- **Token near expiry.** 14 days before a year from the token's recorded date: "Your Claude token
  for **Personal** expires around Jan 3. Replace it before then." The date is an estimate; the
  preflight is what really knows.

### 11.3 A failed day

After the second failed try, the state says `gaveUp`. Gaia shows the error card with Run now, and
sends one push (§10.6). Nothing else runs that day; the next day's tries start fresh, and that
briefing covers the missed day (§5.3).

## 12. Keeping the prompt small

### 12.1 More / Less like this

A reaction stores the story's tags, not the story. At claim time the backend scores every tag
from the last 90 days of reactions: +1 for More, −1 for Less, with a reaction's weight halving
every 30 days. It sends Claude:

- the **25 strongest "more" and 25 strongest "less" tags**, each with its strength
  (`strong` or `mild`), for example `ai (strong), formula-1 (mild)`;
- **the tag list**: the 150 most-used tag names, which Claude is told to reuse rather than make
  new ones, so "ai" doesn't drift into "artificial-intelligence" and split the scores.

Both come to about 800 tokens. Tags aren't kept forever in the prompt: the half-life lets old
tastes fade, and a tag scored near zero drops out. Sending every tag ever seen would grow
without end, and a long flat list gives Claude no way to tell what matters; the strength label
does. A reaction can be undone from the card. A **Preferences** list in settings shows the
scored tags and lets the user remove one or pin it (a pinned tag is always sent as strong).

### 12.2 Follow

Following a story makes `gaia_briefing_follows/{id}`:
`{name, soFar, queries: [2–3 search terms], createdAt, lastNewsAt, resolvedAt?}`.

**Naming.** Gaia's utility model (`gaia_utility.dart`, on the user's own CLI) gets the story's
headline and standard version and returns a short name for the event ("Company A buys Company B")
and 2–3 search queries, in one call. The follow is saved at once under the headline and updated
when the call returns, so Follow never waits on it. The user can rename it. `soFar` starts as
the story's standard version.

Each run:

1. **Searches for it:** its queries go into the feed searches (§8.1). If no candidate matches,
   Claude does one web search for it (§8.2).
2. **Writes about it only if there's news.** A follow with news gets a story marked with its id
   and `isUpdate`, always included even past the story count. A follow without news gets only
   "no news" in the Followed strip, so the user can see it was checked.
3. **Updates the story so far.** Claude rewrites `soFar` (≤ 120 words) with the day's news, and
   the backend saves it. This is what keeps follows small: the next run sees a short summary,
   not every past article.
4. **Notices an end.** When the event is over (the deal closed or was called off), Claude sets
   `resolved`, and Gaia asks "This looks finished. Stop following?" After 30 days without news,
   Gaia asks the same.

**Unfollowing.** From the story card (Follow becomes Following, click to stop), from its row
in the Followed strip (§10.3), or from a **Following** list in settings that also renames. It
deletes the follow, with the usual undo toast. A resolved or quiet follow (step 4) is only
unfollowed when the user says yes.

At most 10 follows at once.

**Why not always write about a follow:** on days without news Claude would have to pad with old
facts. Searching every day and reporting "no news" keeps the promise that nothing is missed
without filling the briefing with repeats.

## 13. Memories (off by default)

With **Use my memories** on, Gaia (the main instance, which holds memories) writes a digest into
the settings: the user's pinned memories and those in the topics the user ticks (for example
Hobbies, Work), cut to 1,500 characters. It's rebuilt when those memories change. The setting
says plainly that this text is stored in Voyager's cloud and sent to Claude on the user's account
every morning. Turning it off deletes the digest.

## 14. Phase 0: what to prove first

In a scratch private repo, before building anything else:

1. `claude setup-token`'s token works in GitHub Actions for a headless `claude -p` run with
   WebFetch and WebSearch.
2. The exact error output and exit code with (a) an invalid token and (b) a revoked one, for the
   `token_*` reasons. An expired one can't be made on demand; revoked stands in for it.
3. Whether a preflight turn gets a `rate_limit_event`, and whether
   `api/oauth/usage` accepts a `setup-token` token (§7.1).
4. The `usage_limit` error text, if it can be seen safely (otherwise matched from Gaia's
   existing limit handling).
5. How long a real run takes, how much of the 5-hour window it uses, and how often GitHub starts
   the hourly cron late or not at all over a week.
6. How soon a `workflow_dispatch` from the backend starts a run (§5.5).
7. That WebSearch and WebFetch URLs can be read from stream-json for §8.4.

If 1 fails, the design needs an API key instead, and Juno decides before going on.

## 15. Notes and risks

- **Two accounts:** Juno confirmed (2026-12-07) this is within Anthropic's terms.
- **The dispatch token** (§5.5) can start and cancel runs on one repo and read its logs, nothing
  else. It can't read the repo's secrets. It's encrypted at rest and never sent to the client;
  revoking it in Gaia deletes it, and GitHub expires fine-grained tokens on the date the user
  picks, so Gaia warns before that date like it does for the Claude token (§11.2).
- **Codex:** OpenAI's GitHub Action takes an API key; copying a ChatGPT login file into CI is
  discouraged. Out of scope.
- **Google News RSS** is free but unofficial and its links are redirects. If it gets blocked
  from GitHub's runners, topic searches fall back to Claude's web search.
- **The backend pays for every user.** Firebase costs for one claim an hour and one briefing a
  day are within the free tier for many users; the limits in §5.1 stop a broken or hostile repo
  from costing more.
- **GitHub disables scheduled workflows** after 60 days without activity in public repos. The
  repo is private, but Phase 0 should confirm this doesn't apply.

## 16. Phases

| Phase | Scope |
|---|---|
| 0 | §14 spike. |
| 1 | Backend: keys, `briefingApi` claim/status/reading, due rules and lease, tries and in-run retry, rules, state. `briefingTick` and dispatch (§5.5). Template repo with one account: collect, write, check, upload, status. A hand-made settings document. |
| 2 | Gaia: setup guide, settings, reading view with the three versions, status card and §11.2, Run now. |
| 3 | Two accounts (§7). More/Less like this (§12.1). Follow (§12.2). Ask about this (§10.5). |
| 4 | Push and the Android Briefing screen (§10.6). Memories (§13). |

## 17. Files likely touched

- `functions/src/briefing.ts` (new), `functions/src/index.ts` (export), `functions/package.json`
- `firestore.rules`
- `lib/features/gaia/companion/settings/gaia_briefing_tab.dart` (new)
- `lib/features/gaia/companion/gaia_briefing.dart` (new: reading view and cards)
- `lib/features/gaia/companion/gaia_sidebar.dart` (entry)
- `lib/features/gaia/host/gaia_memories.dart` (digest)
- the Android Briefing screen (new)
- a new repo: `voyager-briefing-template`
