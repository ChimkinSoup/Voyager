# Gaia Code Audit

**Date:** 2026-12-22 · **Code audited:** the working tree on `main` at `39dad8f6`, uncommitted changes included

## Summary

**164 distinct findings: 1 critical, 18 major, 132 minor, 13 cosmetic.** 150 were traced through the code from trigger to effect; 14 are hypotheses that need a run, and say so. **None were reproduced in the running app.** No code was changed.

- **Severity:** critical = data loss, a security hole or an unapproved action. Major = a feature fails, misleads or loses content in realistic use. Minor = an edge case, or recoverable. Cosmetic = looks only.
- **Tests:** the Gaia suite passes (2,685 passed, 31 skipped), so none of these is caught by an existing test.
- **Analyzer:** `flutter analyze lib/features/gaia` gives one warning, a Future returned without `await` inside a `try`, at `lib/features/gaia/remote/gaia_beacon_service.dart:446`. If that write fails, the `catch` below it doesn't run.
- **IDs:** GA-NNN are this report's own. Nothing was added to `qa/BUGS.md`.

### Critical and major findings

| ID | Severity | Finding | Main location |
|---|---|---|---|
| [GA-001](#ga-001) | critical | Synced chat and queue documents can turn on a chat's Auto and drain and start a prompt on the desktop, with no signed command from a paired phone | `lib/core/sync/firestore_document_mapper.dart:4458` |
| [GA-002](#ga-002) | major | A permission card for a file edit shows only the file's path, not the change, and hides a shell command's working directory; a command over 2,000 characters is cut with only a '…' | `companion/gaia_card_view.dart:679` |
| [GA-003](#ga-003) | major | The approval card for opening a file by path names only the file, not its folder | `host/gaia_os_control.dart:909` |
| [GA-007](#ga-007) | major | Answering a question card after its wait ran out clears whatever is in the composer when the reply ends, in whichever chat is then in view | `companion/gaia_app.dart:9905` |
| [GA-008](#ga-008) | major | Closing an Ask Gaia or source chat can leave the chat behind it blank until something reloads it | `companion/gaia_controller.dart:2943` |
| [GA-009](#ga-009) | major | A turn Claude starts itself (a background task reporting back) is dropped unseen when its chat's messages have been evicted because another chat is in view | `companion/gaia_controller.dart:4132` |
| [GA-023](#ga-023) | major | Abort misses a turn whose agent process is still starting (Codex and Claude Code): the prompt is sent and the agent runs after Gaia says it is aborted | `adapters/codex/codex_app_server.dart:1531` |
| [GA-031](#ga-031) | major | Gaia's reads cut long notes, journal entries and reminders with only an ellipsis, so an accepted Gaia edit to one drops everything past the cut | `host/gaia_voyager_reads.dart:127` |
| [GA-040](#ga-040) | major | In a memory review, clicking a decision button while editing the text drops what was typed and decides the stored text | `companion/gaia_memory_review.dart:821` |
| [GA-054](#ga-054) | major | Abort pressed between items, or a run resumed while Gaia is aborted, doesn't end the run: each remaining item is marked failed without being tried | `companion/gaia_controller.dart:12393` |
| [GA-079](#ga-079) | major | With a site on the 'Never read' list, a summon or the selection hotkey still reads and attaches it when the browser's address couldn't be read in time | `host/gaia_host.dart:738` |
| [GA-080](#ga-080) | major | Entries on the 'Never read' list silently never match when typed as a full URL, with www., or as an exe name ending in .exe | `host/gaia_window_context.dart:665` |
| [GA-091](#ga-091) | major | After a desktop crash mid-reply with a permission or proposal card open, the phone's chat sends every typed message as a rejection of the dead card, and the text is lost | `page/gaia_remote_chat.dart:325` |
| [GA-092](#ga-092) | major | On a phone with no signal, Send clears the composer and shows nothing until the connection returns | `page/gaia_remote_chat.dart:234` |
| [GA-093](#ga-093) | major | 'Delete forever' on a chat leaves its summary, chapter titles, side-question quotes and draft text in the cloud and in local databases | `lib/features/trash/trash_kinds.dart:788` |
| [GA-108](#ga-108) | major | A long paste is handed to another agent, a fork by handoff or a side question by handoff as just "[pasted text 1]", without the pasted text | `companion/gaia_handoff.dart:11` |
| [GA-109](#ga-109) | major | Text sent after /new ("/new how do I...") goes to Claude Code as its own /new, a session clear that Gaia means to block | `adapters/claude_code/claude_code_runner.dart:139` |
| [GA-118](#ga-118) | major | Ctrl+Q queues a long paste as the literal text '[pasted text 1]', without the pasted content | `companion/gaia_app.dart:8312` |
| [GA-134](#ga-134) | major | The pairing check on the Status tab follows the device's live record, so "They match" can trust a key whose code was never compared | `companion/settings/gaia_status_tab.dart:155` |

Paths in this table are relative to `lib/features/gaia/` unless they start with `lib/`.

### Patterns worth fixing together

1. **Trust in synced data.** Synced documents can change what the desktop is allowed to do or whom it trusts: [GA-001](#ga-001), [GA-134](#ga-134).
2. **Approval cards that leave out what matters.** [GA-002](#ga-002), [GA-003](#ga-003), and on the phone [GA-036](#ga-036).
3. **Abort and Stop miss work that isn't streaming yet.** Each path checks once, then awaits: [GA-023](#ga-023), [GA-054](#ga-054), [GA-014](#ga-014), [GA-029](#ga-029), [GA-071](#ga-071).
4. **Typed or pasted text lost around an await, or stored as its placeholder.** [GA-007](#ga-007), [GA-118](#ga-118), [GA-108](#ga-108), [GA-040](#ga-040), [GA-015](#ga-015), [GA-047](#ga-047), [GA-138](#ga-138).
5. **Shortened or old text written back over newer or longer text.** [GA-031](#ga-031), [GA-041](#ga-041).
6. **The "Never read" list fails open.** [GA-079](#ga-079), [GA-080](#ga-080).
7. **Hotkeys with no clash check outside the Change dialog.** [GA-136](#ga-136), [GA-141](#ga-141), [GA-126](#ga-126), [GA-127](#ga-127), [GA-107](#ga-107), [GA-137](#ga-137).
8. **Fixed on one of desktop and phone, not the other.** [GA-140](#ga-140), [GA-039](#ga-039), [GA-152](#ga-152).
9. **Text cut by code unit.** One shared helper fixes every site in [GA-148](#ga-148).

### Batch plan

All 164 findings in 24 batches, one batch per chat: the serious ones first (batches 1–6 hold every critical and major), then by area. Related findings share a batch, so the numbers aren't in order.

For each finding:

1. Read its full entry, the **Caveat** included, then confirm the bug is still in the current code. Line numbers drift as fixes land, so go by function name and cause.
2. **Hypothesis** means reproduce it before changing anything. **Needs Juno's decision** means ask first.
3. Fix it, with a regression test where practical.
4. Tick its box. If it's skipped or turns out wrong, tick it and add why at the end of its line.

#### Batch 1: Trust in synced data, and approval cards

- [x] [GA-001](#ga-001) (critical, **needs Juno's decision**): Synced chat and queue documents can turn on a chat's Auto and drain and start a prompt on the desktop, with no signed command from a paired phone **Decided 2026-12-23:** drain sends only prompts signed by this desktop or a device paired with it, and a device never takes its own grants from a synced copy.
- [x] [GA-134](#ga-134) (major): The pairing check on the Status tab follows the device's live record, so "They match" can trust a key whose code was never compared
- [x] [GA-002](#ga-002) (major): A permission card for a file edit shows only the file's path, not the change, and hides a shell command's working directory; a command over 2,000 characters is cut with only a '…'
- [x] [GA-003](#ga-003) (major): The approval card for opening a file by path names only the file, not its folder
- [x] [GA-036](#ga-036) (minor): On the phone, a change past the first 200 characters of a long text shows the same text before and after, so it is approved unseen
- [x] [GA-005](#ga-005) (minor): Accepting a proposal from the phone saves the desktop's unsaved edits instead of what the phone showed
- [x] [GA-004](#ga-004) (minor): A folder whose name has `&`, `^` or `%NAME%` reaches cmd unprotected, so --add-dir is wrong and, with `&`, later arguments are lost and the rest of the name is run as a command

#### Batch 2: Lost drafts, pastes and edits

- [ ] [GA-007](#ga-007) (major): Answering a question card after its wait ran out clears whatever is in the composer when the reply ends, in whichever chat is then in view
- [ ] [GA-118](#ga-118) (major): Ctrl+Q queues a long paste as the literal text '[pasted text 1]', without the pasted content
- [ ] [GA-108](#ga-108) (major): A long paste is handed to another agent, a fork by handoff or a side question by handoff as just "[pasted text 1]", without the pasted text
- [ ] [GA-040](#ga-040) (major): In a memory review, clicking a decision button while editing the text drops what was typed and decides the stored text
- [ ] [GA-110](#ga-110) (minor): A message sent with only files or only quotes is left out of every handoff and catch-up
- [ ] [GA-015](#ga-015) (minor): /queue-pop! picked with other text in the draft while a reply runs (or Gaia refuses the send) loses the queued prompt
- [ ] [GA-047](#ga-047) (minor): A memory being edited in the list loses the typed text when a memory is added or removed above it
- [ ] [GA-138](#ga-138) (minor): Unsaved text in the settings panel is thrown away without warning when the tab changes or the panel closes

#### Batch 3: Abort and Stop

- [ ] [GA-023](#ga-023) (major): Abort misses a turn whose agent process is still starting (Codex and Claude Code): the prompt is sent and the agent runs after Gaia says it is aborted
- [ ] [GA-054](#ga-054) (major): Abort pressed between items, or a run resumed while Gaia is aborted, doesn't end the run: each remaining item is marked failed without being tried
- [ ] [GA-014](#ga-014) (minor): Stop or Abort pressed while a lost session is being rebuilt is ignored, and the agent run starts anyway
- [ ] [GA-029](#ga-029) (minor): Stopping /compact on Codex before its turn id is known doesn't stop the compaction
- [ ] [GA-071](#ga-071) (minor): Esc or Abort pressed while a click step is still looking its control up can be followed by that click
- [ ] [GA-055](#ga-055) (minor): 'I submitted it' clicked while Gaia is aborted marks the item submitted but files no Jobs tracker entry, and can't be repeated
- [ ] [GA-132](#ga-132) (minor): Accepting a sweep suggestion or a topic-move card still changes memories while Gaia is aborted, unlike the other memory decisions

#### Batch 4: Privacy: the "Never read" list and Delete forever

- [ ] [GA-079](#ga-079) (major): With a site on the 'Never read' list, a summon or the selection hotkey still reads and attaches it when the browser's address couldn't be read in time
- [ ] [GA-080](#ga-080) (major): Entries on the 'Never read' list silently never match when typed as a full URL, with www., or as an exe name ending in .exe
- [ ] [GA-083](#ga-083) (minor): An error while reading the address or selection is not caught, so the selection hotkey does nothing and pick-up mode's pill stays up
- [ ] [GA-006](#ga-006) (minor): Pressing the selection hotkey on a secure note being edited in Voyager puts its decrypted text in a Gaia draft
- [ ] [GA-093](#ga-093) (major): 'Delete forever' on a chat leaves its summary, chapter titles, side-question quotes and draft text in the cloud and in local databases

#### Batch 5: Remaining majors: overwritten text, background replies, blank chats, /new

- [ ] [GA-031](#ga-031) (major): Gaia's reads cut long notes, journal entries and reminders with only an ellipsis, so an accepted Gaia edit to one drops everything past the cut
- [ ] [GA-041](#ga-041) (minor): Applying an older revision card, even one that only changes topics, silently puts the memory's text back to what it was when the card was offered
- [ ] [GA-009](#ga-009) (major): A turn Claude starts itself (a background task reporting back) is dropped unseen when its chat's messages have been evicted because another chat is in view
- [ ] [GA-020](#ga-020) (minor): A turn Claude starts itself that ends with an unanswered question card is announced as done, not as a question
- [ ] [GA-017](#ga-017) (minor): After switching agents, a background report from the old Claude session makes Claude skip the turns it missed
- [ ] [GA-008](#ga-008) (major): Closing an Ask Gaia or source chat can leave the chat behind it blank until something reloads it
- [ ] [GA-109](#ga-109) (major): Text sent after /new ("/new how do I...") goes to Claude Code as its own /new, a session clear that Gaia means to block

#### Batch 6: Phone chat and remote commands

- [ ] [GA-091](#ga-091) (major): After a desktop crash mid-reply with a permission or proposal card open, the phone's chat sends every typed message as a rejection of the dead card, and the text is lost
- [ ] [GA-092](#ga-092) (major): On a phone with no signal, Send clears the composer and shows nothing until the connection returns
- [ ] [GA-094](#ga-094) (minor): A card raised while the phone's signal was gone does not appear in the open chat once the phone reconnects
- [ ] [GA-095](#ga-095) (minor): Two chat pages open on one phone take turns at the single watch document, so the visible chat's live reply freezes for up to 30 s at a time
- [ ] [GA-096](#ga-096) (minor): A message or button press sent to a desktop that has just died is never reported, and the message is lost if the app closes
- [ ] [GA-097](#ga-097) (minor): A command the desktop could not check or claim because of a network blip is not tried again until another command arrives
- [ ] [GA-098](#ga-098) (minor): Saving a queued prompt that was sent while its edit dialog was open brings it back as waiting
- [ ] [GA-099](#ga-099) (minor): Pressing Deny on the phone sends the composer's draft as the reason but leaves the draft in the box

#### Batch 7: Hotkeys

- [ ] [GA-136](#ga-136) (minor): Resetting a Gaia key to its default can give two keys the same combo
- [ ] [GA-141](#ga-141) (minor, **hypothesis**): After two Gaia keys end up with the same combo, changing them back can crash Voyager
- [ ] [GA-126](#ga-126) (minor): A Gaia hotkey that another app already holds is recorded as registered and stays dead with no notice or retry
- [ ] [GA-127](#ga-127) (minor): A Gaia key rebound to a later key's old default combo stops working after every restart of Voyager
- [ ] [GA-107](#ga-107) (minor): Send or Settings can be rebound to Ctrl+C, Ctrl+A, Ctrl+X, Ctrl+Z or Ctrl+0 with no warning, taking over that key inside Gaia
- [ ] [GA-137](#ga-137) (minor): The Send key can be set to a plain letter, digit or Space, which then can't be typed in the composer

#### Batch 8: Phone and desktop showing different things

- [ ] [GA-039](#ga-039) (minor): A multi-select question on the phone says 'Pick any, then Enter', but the phone has no such key and shows no Answer button
- [ ] [GA-140](#ga-140) (minor): The desktop Status tab lists stale desktops in arbitrary order with no way to remove them
- [ ] [GA-152](#ga-152) (minor): The phone shows and lays out a long paste in full where the desktop shows a card
- [ ] [GA-149](#ga-149) (minor): In the Light theme on the phone, Gaia's uncoloured buttons (Allow, Save, Save all, Show all) are pale grey on cream and hard to see
- [ ] [GA-150](#ga-150) (minor): In the Light theme on the phone, code blocks in Gaia replies are mid-grey, so comments and the copy icon vanish and strings and names are hard to read
- [ ] [GA-154](#ga-154) (cosmetic): Card hints start with a stray "or" when no key hint precedes them
- [ ] [GA-105](#ga-105) (minor): On the phone, long-pressing a reply never offers Copy link, Copy section, Copy table, Copy code or Copy LaTeX

#### Batch 9: Chats, sending and drafts

- [ ] [GA-010](#ga-010) (minor): Undo after Edit & resend brings back the old draft's image and paste tokens without their contents
- [ ] [GA-011](#ga-011) (minor, **hypothesis**): A second region capture taken while the first crop is still rendering loses its overlay to the small floater
- [ ] [GA-012](#ga-012) (minor): A synced draft image can be left out of a send, or dropped from the draft, while its file is being copied in
- [ ] [GA-013](#ga-013) (minor): A message sent while a stopped one is still being taken back goes to whichever chat is open when the wait ends
- [ ] [GA-016](#ga-016) (minor): In drain mode, a queued user command that expands to nothing is popped and re-queued without end
- [ ] [GA-018](#ga-018) (minor, **hypothesis**): If a resumed session compacts and the turn is then stopped or fails, or the agent began the turn itself, Gaia still records the session as knowing the project and memories
- [ ] [GA-019](#ga-019) (minor): Stopping a CLI command such as /compact before it shows anything removes the window chip meant for the next message
- [ ] [GA-021](#ga-021) (minor): A reply finishing on another device after a rewind stays hidden for good if something was already sent in the rewind's auto-fork
- [ ] [GA-022](#ga-022) (minor): Ask Gaia chats are counted as 'chats started' in the stats, though the design says they aren't

#### Batch 10: Agent engines: Claude Code and Codex

- [ ] [GA-024](#ga-024) (minor): A stopped message that was taken back returns to the agent's memory after the chat switches to another account that already has a session, then back
- [ ] [GA-025](#ga-025) (minor): A blocked Claude Code command sent as the first message of a forked chat discards the native fork and goes to the model as text
- [ ] [GA-026](#ga-026) (minor, **hypothesis**): A message sent right after stopping a Codex turn can be ended by the old turn's late turn/completed
- [ ] [GA-027](#ga-027) (minor): One short Codex request finishing kills the app-server under another request still using it
- [ ] [GA-028](#ga-028) (minor, **hypothesis**): Resuming a Codex thread can count its previous model call's tokens again in the token stats
- [ ] [GA-030](#ga-030) (minor): Taking back a stopped Codex message hangs for good if the app-server dies while it waits, blocking that chat's next send

#### Batch 11: Tasks, calendar and proposals

- [ ] [GA-032](#ga-032) (minor): Moving a task to another list through Gaia leaves its subtasks in the old list, where deleting that list with its tasks trashes them
- [ ] [GA-033](#ga-033) (minor): Any Gaia edit to an undated open task, even its title or notes, moves it to the top of the undated tasks and loses its manual position
- [ ] [GA-034](#ga-034) (minor): Rescheduling a repeating task through Gaia leaves its repeat anchor on the old date, so the next tick returns to the old pattern
- [ ] [GA-035](#ga-035) (minor): Accepting or undoing a Gaia proposal doesn't check that the target list still exists, so a task can be saved into a deleted list and show nowhere
- [ ] [GA-037](#ga-037) (minor): voyager_calendar prints a timed event that spans days with only its start and end clock times on every day, so Gaia misreads when the user is busy
- [ ] [GA-038](#ga-038) (minor): Ticking or un-ticking a task through Gaia never updates the synced completion log
- [ ] [GA-129](#ga-129) (minor): Undoing an accepted proposal while its reply is still streaming loses the 'undone' mark

#### Batch 12: Memories: engine and cards

- [ ] [GA-042](#ga-042) (minor): /remember that corrects a project's own memory from that project's chat says 'Updated (global memory)'
- [ ] [GA-043](#ga-043) (minor): A memory corrected after a chat has recalled it is not given to that chat's session again, so the agent can go on using the old fact
- [ ] [GA-044](#ga-044) (minor): Topics changed on an 'Update this?' card are silently dropped when Update is pressed
- [ ] [GA-045](#ga-045) (minor): Unarchiving a pinned memory can take the pins past their 2,000-character budget
- [ ] [GA-046](#ga-046) (minor): The first memory sweep scores every memory against every other on the main app's UI thread, freezing Voyager for seconds with a few hundred memories
- [ ] [GA-048](#ga-048) (minor): A memory left unsorted while a sort is running gets a filing suggestion again when the answer arrives, and Accept all files it

#### Batch 13: Memories: review deck and topics

- [ ] [GA-049](#ga-049) (minor): R in a review applies Gaia's original rewrite and ignores the user's edits on the revision card
- [ ] [GA-050](#ga-050) (minor): A memory Gaia proposes during a review can be inserted before cards already decided, shifting their results to the wrong cards
- [ ] [GA-051](#ga-051) (minor): In the Unsorted review, filing a card with its + Topic chip marks it "Decided elsewhere", uncounted and not undoable
- [ ] [GA-052](#ga-052) (minor): Esc while a card's source chat is showing ends the whole review instead of closing that chat
- [ ] [GA-053](#ga-053) (minor): Switching to another window while naming a topic saves the half-typed name

#### Batch 14: Routines: running and resuming

- [ ] [GA-056](#ga-056) (minor): The Google account set for one run on the launch card is lost after a restart, so the remaining items use the routine's own account
- [ ] [GA-057](#ga-057) (minor): Deleting a routine whose run is unfinished leaves the run paused or running for good after a restart
- [ ] [GA-060](#ga-060) (minor): Pausing or ending a run in the seconds after an item was reported submitted records it as 'Needs you' instead of submitted
- [ ] [GA-061](#ga-061) (minor): Pressing End run again while a run is finishing makes the next run end the moment it starts
- [ ] [GA-064](#ga-064) (minor, **hypothesis**): An item parked for 'context too large' is likely to be parked again as soon as it is retried or resumed
- [ ] [GA-065](#ga-065) (minor, **hypothesis**): A new_questions value sent as text instead of a list would break the run's card and stop its summary
- [ ] [GA-070](#ga-070) (cosmetic): A finished run reopened by Retry shows the time since its first start as its running time

#### Batch 15: Routines: setup and the launch card

- [ ] [GA-062](#ga-062) (minor): Opening the launch card again in the same chat keeps the previous card's Google account, links and imported tabs
- [ ] [GA-063](#ga-063) (minor): Links and tabs on the launch card are lost when you look at another chat
- [ ] [GA-066](#ga-066) (minor): A link with a non-UTF-8 percent code in its query (caf%E9) breaks the launch card, and one in the Jobs tracker turns off the tracker's duplicate check
- [ ] [GA-067](#ga-067) (minor): Saving a new routine shows 'Another routine has that name' while it saves, and leaves Save blocked if the write fails
- [ ] [GA-068](#ga-068) (minor): A duplicate ticked to run anyway always stops at Submit, and the card doesn't say so
- [ ] [GA-058](#ga-058) (minor): A new routine's setup interview can silently fail to start and is never offered again
- [ ] [GA-059](#ga-059) (minor): A routine material that isn't UTF-8 is given to the agent as '(missing)' though the file is there
- [ ] [GA-069](#ga-069) (minor): In the Routines tab, 'Answer these' forgets it is working when the pointer leaves the row, so a second click can open a second chat

#### Batch 16: Computer control

- [ ] [GA-072](#ga-072) (minor): os_pick's read-back accepts any value that contains the option's letters, so a pick of "Male" that didn't take over "Female" passes as done
- [ ] [GA-073](#ga-073) (minor): os_pick picks a loosely matched option correctly, then picks it again and reports failure, because the read-back looks for the requested wording
- [ ] [GA-074](#ga-074) (minor): When Windows can't open a file, link or Store app, os_open misses the failure, waits 10 s, and says it couldn't tell which window opened or returns one the app already had
- [ ] [GA-075](#ga-075) (minor): os_open always fails on a web address ending in .exe, and suggests administrator rights as the reason
- [ ] [GA-076](#ga-076) (minor): os_open can't open an app by name when two Start menu entries have exactly that name, and its advice can't be followed
- [ ] [GA-077](#ga-077) (minor): Waiting for a dialog's text to go ends in "That window didn't answer in time" when the dialog closes
- [ ] [GA-078](#ga-078) (minor): In Auto, when a file dialog Gaia finishes closes behind the window the user is working in, Gaia is left pinned to the closed dialog

#### Batch 17: Captures, images and tab import

- [ ] [GA-081](#ga-081) (minor): A blur drawn over a redaction brings the hidden content back, blurred
- [ ] [GA-086](#ga-086) (minor): Opening an image that is still uploading shows it cropped to a square, captioned 1 × 1, and copies or saves it as a mislabelled JPEG
- [ ] [GA-087](#ga-087) (minor): In a chat with many images, the lightbox's filmstrip never scrolls to the picture showing
- [ ] [GA-088](#ga-088) (minor): Opening the lightbox decodes every image in the chat at full size at once
- [ ] [GA-089](#ga-089) (minor): The annotation editor spins forever on an image it can't decode
- [ ] [GA-090](#ga-090) (cosmetic): Zooming the lightbox out with the button or - key after panning leaves the picture off to one side
- [ ] [GA-082](#ga-082) (minor, **hypothesis**): A selection copied by Ctrl+C that arrives late replaces the user's clipboard, which is never put back
- [ ] [GA-084](#ga-084) (minor): Importing open tabs that takes over a minute returns nothing, while the abandoned read goes on switching the user's browser tabs
- [ ] [GA-085](#ga-085) (minor, **hypothesis**): Import open tabs may also select tabs inside the web page showing, not only the browser's own tabs

#### Batch 18: Side questions and commands

- [ ] [GA-111](#ga-111) (minor): "/routine &lt;name>" entered while the chat is replying stops the reply instead of opening the launch card
- [ ] [GA-112](#ga-112) (minor): Mid-reply, the composer button is Stop for "/stash &lt;text>" and other built-ins that Enter would run
- [ ] [GA-113](#ga-113) (minor): Moving to another side question opens its answer part-way down, at the scroll offset of the last one
- [ ] [GA-114](#ga-114) (minor): A side question asked mid-reply is not told of the quotes, files or image captions on the message being answered
- [ ] [GA-115](#ga-115) (minor): In a new chat, /btw does nothing visible, and "/btw &lt;question>" is refused with the question cleared from the draft
- [ ] [GA-116](#ga-116) (minor): A "|" inside the last named argument cuts the text there, and the rest is dropped without a word
- [ ] [GA-117](#ga-117) (cosmetic): A side question that was aborted or interrupted shows no word of why it ended

#### Batch 19: Composer, markdown and search

- [ ] [GA-102](#ga-102) (minor): In Gaia's search, a mouse resting over the results takes the highlight from the keyboard, so arrow keys snap back and Enter can open the wrong chat
- [ ] [GA-103](#ga-103) (minor): Copying several lines from the long-paste preview joins them with no line breaks
- [ ] [GA-104](#ga-104) (minor): A code fence on a list item's own line, or a one-line ```code```, makes a later unlabelled code block split and render as headings and text
- [ ] [GA-106](#ga-106) (minor): Copying a reply's selection as Markdown drops backslash escapes, so literal markers can turn into formatting in Obsidian
- [ ] [GA-122](#ga-122) (minor): Typing or pasting while the usage-limit, aborted or draining card stands in for the composer goes into the hidden draft

#### Batch 20: Companion window and sidebar

- [ ] [GA-119](#ga-119) (minor): Deleting a project shows "Deleted …, it can be restored from the trash" even when the main app failed to delete it
- [ ] [GA-120](#ga-120) (minor): After Ctrl+clicking a chat twice and then opening another chat, a sidebar Shift+click ranges from the unpicked chat instead of the open one
- [ ] [GA-121](#ga-121) (minor): "New project…" from a chat's Move to project menu can start naming the project off screen, with nothing scrolling to it, and dragging stays off until the name is ended
- [ ] [GA-124](#ga-124) (cosmetic): Opening a temporary chat from search unfolds Archived instead of the section the chat then appears in
- [ ] [GA-123](#ga-123) (minor, **hypothesis**): Cancelling a region capture while its overlay is still coming up leaves the hidden window recorded as showing the overlay
- [ ] [GA-125](#ga-125) (cosmetic): The 'moved to another account' divider counts replies that never started, so it can show for a move that didn't happen and miss one that did

#### Batch 21: Main-app host, power and settings

- [ ] [GA-128](#ga-128) (minor): If the companion dies while a chat is using the screen, the 'Gaia is in control' border stays up with nothing running
- [ ] [GA-130](#ga-130) (minor, **hypothesis**): Deleting or restoring a single chat bypasses the store's write queue, so an overlapping save can undo the delete
- [ ] [GA-131](#ga-131) (minor): Clicking the 'Going to sleep' or 'Shutting down in 30 s' notification opens Gaia on a chat that doesn't exist
- [ ] [GA-133](#ga-133) (cosmetic): An ampersand in a chat title is dropped from the tray menu's Stop item
- [ ] [GA-100](#ga-100) (minor): On Windows, opening a Gaia result from Voyager's Search shows the phone's chat page, which tells the desktop to 'Pair this phone'
- [ ] [GA-101](#ga-101) (minor, **hypothesis**): If the Windows power plan changes while beacon mode is on, the first plan's lid action is left at 'Do nothing'
- [ ] [GA-135](#ga-135) (minor): An account's name or alias field on the Setup tab loses the caret position whenever anything in Gaia updates
- [ ] [GA-139](#ga-139) (minor): A failed queue reorder or Drain switch snaps back without a word and can undo other changes on screen

#### Batch 22: Menus, notch and visuals

- [ ] [GA-142](#ga-142) (minor): At any Gaia zoom other than 100%, right-click menus, header menus and dropdown lists open away from the cursor or field they belong to
- [ ] [GA-143](#ga-143) (minor): A proposal card's dropdown stops opening on click once its menu has been closed by another context menu or a dismiss
- [ ] [GA-144](#ga-144) (minor): Gaia's menus don't scroll, so entries past the window's height can't be seen or clicked
- [ ] [GA-145](#ga-145) (minor): The aurora on text fields and hovered shells keeps moving when the system asks for reduced motion
- [ ] [GA-146](#ga-146) (minor): A notch reopened on the same trigger while still closing doesn't take the keyboard focus
- [ ] [GA-147](#ga-147) (cosmetic): Zoomed in or out, the reply orb's flight to the next message starts from the wrong place

#### Batch 23: Wording and UI consistency

- [ ] [GA-148](#ga-148) (minor): Text cut at a fixed length can split an emoji, and Flutter then draws the whole text as one replacement character (chat titles, toasts, tool details, quote previews, long-paste preview)
- [ ] [GA-151](#ga-151) (minor): In the settings panel, Tab can focus Remove and Delete buttons that are invisible until hover, and Enter then acts on them
- [ ] [GA-153](#ga-153) (minor, **needs Juno's decision**): In the quit prompt, Cancel stops Gaia's runs and Voyager still quits, and nothing on the prompt says so
- [ ] [GA-155](#ga-155) (cosmetic): For a turned-down device, the text says to "Remove the request" but the button is called "Decline"
- [ ] [GA-156](#ga-156) (cosmetic): Counts of one read "1 actions", "The first 1 are not kept" and "1 need you"
- [ ] [GA-157](#ga-157) (cosmetic): The desktop Gaia page always says Ctrl+, opens settings, even after that key is changed
- [ ] [GA-158](#ga-158) (cosmetic): Gaia mixes 24-hour and 12-hour times
- [ ] [GA-159](#ga-159) (cosmetic): The same action is spelled "Re-arm" in some places and "Rearm" in others

#### Batch 24: Native Windows runner

- [ ] [GA-160](#ga-160) (minor): A display change while the border shows its closing message leaves the border on screen, and Revoke access doesn't clear it
- [ ] [GA-161](#ga-161) (minor, **hypothesis**): Dropping a tool shim at the moment it connects can crash the companion, because the connection is announced before its threads are stored
- [ ] [GA-162](#ga-162) (minor): GaiaPipe::Close can miss waking its writer thread and hang Voyager's platform thread
- [ ] [GA-163](#ga-163) (minor, **hypothesis**): StartCompanion reports success for a companion that is alive but disconnected, so nothing reconnects it
- [ ] [GA-164](#ga-164) (minor): After Win+L or Ctrl+Alt+Del in an Auto session, tapping a modifier alone isn't noticed as the user stepping in

## How it was done, and its limits

- 23 agents audited in parallel: 20 on slices of the code, 3 across all of it (UI consistency, design docs against behaviour, safety and approvals). 13 other agents then tried to refute each finding from the code.
- That second pass refuted 1 of 180 findings and lowered the severity of many. A refutation rate that low can mean lenient checking, so the code behind most of the majors was read once more before this was written. **Reproduce a minor before fixing it.**
- Two severities were settled by judgement where the checks disagreed: [GA-023](#ga-023) and [GA-079](#ga-079) are kept at major.
- Where a **Caveat** disagrees with the text above it, the caveat is the later and better-checked one.
- **Not covered:** nothing was tried live, on Windows or the phone. Animation and painting were only read. The debug galleries (studies, showcases, samples) were skipped. Of the design docs, forking, rewind, temp, chapters, history, projects, stats and native commands were compared with the code; `GAIA_HLD.md` and `GAIA_SETTINGS_HLD.md` only in part; the autonomy, routines, side-question and memory-topics docs only where a finding needed them.
- **Dropped:** the report that the routine launch card sticks on "Reading tabs…" if a tab import fails (`gaia_routine_card.dart:69`). Losing the connection makes the companion exit, so no stuck card is left.

## Findings by area

| Area | Critical | Major | Minor | Cosmetic |
|---|---|---|---|---|
| Safety and approvals | 1 | 2 | 3 | – |
| Chats, sending and drafts | – | 3 | 13 | – |
| Agent engines (Claude Code, Codex) | – | 1 | 7 | – |
| Reading and changing Voyager data | – | 1 | 8 | – |
| Memories | – | 1 | 13 | – |
| Routines | – | 1 | 15 | 1 |
| Computer control (os_ tools) | – | – | 8 | – |
| Window context, captures and images | – | 2 | 9 | 1 |
| Phone page, remote and sync | – | 3 | 8 | – |
| Composer, markdown and search | – | – | 6 | – |
| Side questions, handoffs and commands | – | 2 | 7 | 1 |
| Companion window and sidebar | – | 1 | 5 | 2 |
| Main-app host and hotkeys | – | – | 7 | 1 |
| Settings, status and keys | – | 1 | 7 | – |
| Menus, notch and visuals | – | – | 5 | 1 |
| UI consistency | – | – | 6 | 6 |
| Native Windows runner | – | – | 5 | – |

### Safety and approvals

<a id="ga-001"></a>
#### GA-001 · Critical · Synced chat and queue documents can turn on a chat's Auto and drain and start a prompt on the desktop, with no signed command from a paired phone

- **Where:** `lib/core/sync/firestore_document_mapper.dart:4458`, `lib/core/sync/firestore_document_mapper.dart:4463`, `lib/domain/models/gaia_models.dart:555`, `lib/features/gaia/companion/gaia_controller.dart:4015`, `lib/features/gaia/companion/gaia_controller.dart:9032`, `lib/features/gaia/companion/gaia_controller.dart:9300`, `lib/features/gaia/host/gaia_chat_store.dart:607`, `lib/features/gaia/host/gaia_host.dart:1932`, `lib/features/gaia/page/gaia_queue_tab.dart:103`, `lib/features/gaia/page/gaia_remote_chat.dart:252`
- **When:** Any client signed in to the same account that is not paired (an unpaired or revoked phone, or a stolen session) changes a chat's `drain` and its `grants` entry for the desktop's device id, and adds a queued prompt for that chat. The desktop only has to be online and not aborted.
- **Effect:** The prompt runs on the desktop, and in Auto its OS actions and CLI permission prompts raise no card. Pairing, signing, revoking and the replay log are all sidestepped. A future-dated grant also survives Abort's revoke.
- **Cause:** mergeGaiaChatFromRemote takes `drain` from the remote and merges `grants` by newest `at` for every key, this device's own included. GaiaChatStore.isAuto/canControl/canSeeScreen then trust grants[deviceId]. A synced queue change reaches _loadQueue, which calls _drainIdle, then _drainNext, which pops and sends the item with no check of who wrote it. revokeGrants stamps utcNow(), so a remote entry with a later `at` wins the merge again.
- **Caveat:** The drain-and-queue half needs no custom client: the phone app's Queue tab switch and offline composer write both without a pairing check. Only the forged grant needs a modified client; without it, the prompt runs under whatever permission the chat already has on the desktop. While the desktop is aborted nothing runs; a future-dated grant matters after Re-arm.
- **Suggested fix:** Never take this device's own grants entry from a remote copy, as project folders do. For drained prompts, require a signature from a trusted key on items this device didn't write, or keep `drain` as a per-device local setting.

<a id="ga-002"></a>
#### GA-002 · Major · A permission card for a file edit shows only the file's path, not the change, and hides a shell command's working directory; a command over 2,000 characters is cut with only a '…'

- **Where:** `lib/features/gaia/companion/gaia_card_view.dart:679`, `lib/features/gaia/companion/gaia_card_view.dart:112`, `lib/features/gaia/companion/gaia_card_view.dart:157`, `lib/features/gaia/companion/gaia_chat_tools.dart:746`, `lib/features/gaia/companion/gaia_chat_tools.dart:813`, `lib/features/gaia/adapters/codex/codex_app_server.dart:762`, `lib/features/gaia/adapters/codex/codex_app_server.dart:773`
- **When:** In an Ask chat, Claude Code asks to Edit or Write a file, Codex raises a file-change or shell approval, or a shell command is longer than 2,000 characters.
- **Effect:** The user allows a change they can't see. The card says 'Allow Edit?' and a path; the diff, new text or file content is stored in the card but never drawn. Codex's working directory is hidden the same way. A command's end past 2,000 characters is replaced by a bare '…'. The phone draws the same card.
- **Cause:** gaiaPermissionDetail returns the first of command/file_path/notebook_path/url/path and ignores every other key of the input. Codex's Edit passes both `path` and `diff`, and Shell passes `command` and `cwd`, so only the first of each shows. gaiaTrimmedInput cuts each text at 2,000 characters before the card is made, and nothing marks the card as incomplete.
- **Caveat:** The '…' does mark a cut command, though nothing explains it. The detail box is limited to 8 lines and is a SelectableText, so longer text is reached by scrolling. The CLI's own description is also shown when it sends one.
- **Suggested fix:** Show the diff or new content under the path (scrollable or behind 'Show change'), show cwd, and say plainly when the command or content was cut.

<a id="ga-003"></a>
#### GA-003 · Major · The approval card for opening a file by path names only the file, not its folder

- **Where:** `lib/features/gaia/host/gaia_os_control.dart:909`, `lib/features/gaia/host/gaia_os_control.dart:4833`, `lib/features/gaia/host/gaia_os_control.dart:4874`
- **When:** In an Ask chat the agent, perhaps steered by text on a page, calls os_open with a full path to a program or script, such as one in Downloads named like a known app.
- **Effect:** The card reads 'Control setup.exe?' and 'Open setup.exe', the same wherever the file is. The user can't tell a program in Downloads or Temp from an installed one before allowing it to launch.
- **Cause:** _openStep makes the step with p.windows.basename(target) as its shown target and keeps the full path only in `file`. The label, window and app on the card all come from that basename. A shortcut's real target isn't shown either.
- **Suggested fix:** Use the full path (and a shortcut's resolved target) in the card's label, keeping the basename for the window note.

<a id="ga-004"></a>
#### GA-004 · Minor · A folder whose name has `&`, `^` or `%NAME%` reaches cmd unprotected, so --add-dir is wrong and, with `&`, later arguments are lost and the rest of the name is run as a command

- **Where:** `lib/features/gaia/adapters/claude_code/claude_code_runner.dart:1231`, `lib/features/gaia/adapters/claude_code/claude_code_runner.dart:1268`, `lib/features/gaia/companion/gaia_controller.dart:12642`
- **When:** Attach a file from, or set a project folder to, an existing folder whose name has a cmd metacharacter and no space, such as C:\R&D, then send on Claude Code.
- **Effect:** Claude Code gets the wrong --add-dir and loses the arguments after it, so the turn fails or runs on a fresh session, and cmd tries to run the rest of the name as a command.
- **Cause:** _runDirectories passes attached files' folders and the project folder as --add-dir. The runner starts them through `cmd /c claude …`. Dart quotes an argument only when it has whitespace or a quote, so such a name reaches cmd bare, and cmd acts on the metacharacters. `%NAME%` is expanded even inside quotes.
- **Caveat:** Quoting is now checked by running it, not only inferred. `%NAME%` breaks only when NAME is a defined variable. Sessions arguments (--resume) come after --add-dir, so they are what `&` drops.
- **Suggested fix:** Resolve the claude executable and start it without cmd when it is an .exe; for a .cmd shim, quote and escape every path for cmd, or refuse a folder that can't be passed safely.

<a id="ga-005"></a>
#### GA-005 · Minor · Accepting a proposal from the phone saves the desktop's unsaved edits instead of what the phone showed

- **Where:** `lib/features/gaia/companion/gaia_controller.dart:11587`, `lib/features/gaia/companion/gaia_controller.dart:2194`, `lib/features/gaia/companion/gaia_controller.dart:2209`
- **When:** Change a field in a proposal card on the desktop without accepting it, then accept the same card from the phone.
- **Effect:** The half-finished desktop edit is written to Voyager, though the phone showed the original proposal. If the edit is invalid, the phone's accept is refused with a problem it can't see.
- **Cause:** _remoteAnswer calls acceptProposal(card), which commits proposalFields(card): the desktop's _proposalEdits entry when there is one, otherwise the proposed fields.
- **Suggested fix:** Have the remote path commit card.proposal!.fields, ignoring _proposalEdits.

<a id="ga-006"></a>
#### GA-006 · Minor · Pressing the selection hotkey on a secure note being edited in Voyager puts its decrypted text in a Gaia draft

- **Where:** `lib/features/gaia/host/gaia_host.dart:905`, `lib/features/gaia/host/gaia_host.dart:921`, `lib/features/gaia/host/gaia_host.dart:722`, `lib/features/notifications/notification_inbox_popover.dart:1431`
- **When:** Unlock the vault, select text in a secure note in Voyager's own window, and press the selection hotkey.
- **Effect:** Decrypted text is quoted into a Gaia draft and, once sent, into a synced chat.
- **Cause:** _readSelection and _sendContext skip only the companion's own window and excluded apps. Neither checks for Voyager's window with the vault unlocked, so the UI Automation read or the Ctrl+C fallback goes ahead.
- **Caveat:** Not run live: which of the two reads returns the text is unchecked, but no code refuses it. It reaches a synced chat only if the user sends the draft.
- **Suggested fix:** Add the vaultOpen() check from _sendPointedControl to both functions, before and after the read.

### Chats, sending and drafts

<a id="ga-007"></a>
#### GA-007 · Major · Answering a question card after its wait ran out clears whatever is in the composer when the reply ends, in whichever chat is then in view

- **Where:** `lib/features/gaia/companion/gaia_app.dart:9905`, `lib/features/gaia/companion/gaia_app.dart:9913`, `lib/features/gaia/companion/gaia_app.dart:9915`, `lib/features/gaia/companion/gaia_controller.dart:2121`, `lib/features/gaia/companion/gaia_controller.dart:2140`, `lib/features/gaia/companion/gaia_controller.dart:10698`
- **When:** A question card is still open but no tool call waits on it (the hold ran out, Codex stopped waiting after about 30 s, or Gaia restarted). Answer it on the desktop by option click, Enter or the send key. While the new reply streams, type the next message, in that chat or another one. The reply ends.
- **Effect:** The typed answer stays in the composer for the whole reply. When the reply ends, the composer is cleared, taking the message typed meanwhile and its long pastes, even if another chat's draft is in view. The cleared text is then what gets saved. Undo may bring the text back, but not the pastes.
- **Cause:** For a card no longer waiting, answerCard awaits send(reply), and send only completes once the run has ended (it awaits runner.send). _answerQuestion runs draft.clear() and takeDraftPastes after `await answerCard(...)`, on the one draft controller every chat shares. The phone's path was made to settle when the reply gets under way (comment at 2143), but the desktop path still waits for the end.
- **Caveat:** The clear is an ordinary undo step (send resets the undo history, this path doesn't), so Ctrl+Z can normally bring the text back while that chat is in view; long pastes are gone. An answer attempted while the turn is still running is refused, so this needs the turn to be over.
- **Suggested fix:** Return once the reply is under way (pass a `started` completer, or don't await send), or take the draft before awaiting and give it back if answerCard returns false.

<a id="ga-008"></a>
#### GA-008 · Major · Closing an Ask Gaia or source chat can leave the chat behind it blank until something reloads it

- **Where:** `lib/features/gaia/companion/gaia_controller.dart:2943`, `lib/features/gaia/companion/gaia_controller.dart:2948`, `lib/features/gaia/companion/gaia_controller.dart:4011`, `lib/features/gaia/companion/gaia_controller.dart:4132`, `lib/features/gaia/companion/gaia_controller.dart:4147`
- **When:** Open a chat, open the settings panel's memory review, press / to Ask Gaia about a memory and send a message (or show a source chat while anything saves). Then close it with Esc or close the panel.
- **Effect:** The chat that was open comes back with no messages. It stays blank until the next `changed` event, a send in it, or picking it again in the sidebar. Its messages are still stored.
- **Cause:** While the Ask Gaia chat is current, each save makes the host send `changed`, and _refresh drops _messages for every chat that is neither running nor current, which includes _askReturn. closeAsk then calls _viewChat(_askReturn) and notifies, but never _load. _viewChat doesn't load either; selectChat, askAbout and showSource each do it themselves.
- **Caveat:** A chat still running when Ask Gaia opened keeps its messages. Nothing is lost: any later 'changed' event, a send in it, or picking the chat again reloads it.
- **Suggested fix:** In closeAsk, load the returned chat when _messages lacks it, as selectChat does, or keep _askReturn's messages in _refresh.

<a id="ga-009"></a>
#### GA-009 · Major · A turn Claude starts itself (a background task reporting back) is dropped unseen when its chat's messages have been evicted because another chat is in view

- **Where:** `lib/features/gaia/companion/gaia_controller.dart:4132`, `lib/features/gaia/companion/gaia_controller.dart:4015`, `lib/features/gaia/companion/gaia_controller.dart:11975`, `lib/features/gaia/companion/gaia_controller.dart:11977`, `lib/features/gaia/companion/gaia_controller.dart:12013`, `lib/features/gaia/companion/gaia_controller.dart:12062`, `lib/features/gaia/adapters/claude_code/claude_code_runner.dart:1586`
- **When:** In chat A, ask Claude to start a background task and report back. Once its reply ends, switch to chat B (or a new chat) and do anything that writes to the store, such as sending a message there. The background task then finishes.
- **Effect:** The report never appears in chat A: no message, no toast, nothing saved, though the CLI session has it, so the agent later refers to things the user never saw. If that turn asks for permission or asks a question, no card or toast is shown, so the call waits until its hold runs out.
- **Cause:** _refresh (run on every 'changed' event) removes _messages for every chat that is neither running nor in view. _ownTurn's shown() returns null when _messages[chatId] is null, and onEvent returns there on every event: no reply is made, _running isn't set, _persist isn't called and _reportCard (below that return) isn't reached. end() then returns at `current == null`. Nothing loads the chat's messages first.
- **Caveat:** Opening the chat while the turn still runs loads its messages, and the next event then shows the reply with everything the builder has so far; the loss is total only if the user doesn't. In Auto the turn's tool calls also run with nothing shown.
- **Suggested fix:** Load the chat's messages when an own turn begins and none are held, buffering its events until they arrive; or keep chats with live background tasks out of the eviction.

<a id="ga-010"></a>
#### GA-010 · Minor · Undo after Edit & resend brings back the old draft's image and paste tokens without their contents

- **Where:** `lib/features/gaia/companion/gaia_controller.dart:1527`, `lib/features/gaia/companion/gaia_controller.dart:1534`, `lib/features/gaia/companion/gaia_controller.dart:1535`, `lib/features/gaia/companion/gaia_controller.dart:1552`
- **When:** With an image or a long paste in the draft, choose Edit & resend on an earlier message, confirm Replace, then press Ctrl+Z and send.
- **Effect:** The old text returns with `[image 1]` or `[pasted text 1]` in it, but the image file was deleted and the paste dropped, so the message goes out naming things it doesn't carry. Separately, an old draft's image still syncing from another device joins the edited message when it arrives, and blocks sending until then.
- **Cause:** editMessage deletes the draft's image files and clears draftPastes, then sets draft.value, which the undo history records as a step. It doesn't call draftUndo.reset(). It also leaves _arriving, _unfetched and _unnamedImages as they were.
- **Caveat:** The dialog does say the old draft and its attachments are lost, so only the undo that half-restores it is wrong. If the edited message has a paste with the same label, the old token would resolve to that paste instead.
- **Suggested fix:** Call draftUndo.reset() at the end of editMessage, and clear the draft's _arriving, _unfetched and _unnamedImages entries.

<a id="ga-011"></a>
#### GA-011 · Minor · A second region capture taken while the first crop is still rendering loses its overlay to the small floater

- **Status:** hypothesis, needs a run to settle
- **Where:** `lib/features/gaia/companion/gaia_controller.dart:485`, `lib/features/gaia/companion/gaia_controller.dart:495`, `lib/features/gaia/companion/gaia_controller.dart:513`, `lib/features/gaia/companion/gaia_controller.dart:519`, `lib/features/gaia/companion/gaia_controller.dart:527`, `lib/features/gaia/companion/gaia_controller.dart:529`
- **When:** Finish a region crop, then press the region capture hotkey again before Gaia is back on screen, while the crop is being rendered, written and copied.
- **Effect:** The second crop's overlay is replaced by the small floater, and the mode Gaia was in before the first crop is forgotten. The second capture stays pending unseen, so the next Gaia hotkey only cancels it.
- **Cause:** finishCrop sets cropping to null and hides the window before awaiting the render, attach and clipboard. _onCapture then sees no crop in progress and _window.shown null, so it sets _beforeCrop to null and shows the new overlay. The first finishCrop resumes, reads the overwritten _beforeCrop, falls back to small and calls _show(small) without checking that a new crop has begun.
- **Suggested fix:** Take _beforeCrop into a local before the first await, and skip the final _show when `cropping` is set again.

<a id="ga-012"></a>
#### GA-012 · Minor · A synced draft image can be left out of a send, or dropped from the draft, while its file is being copied in

- **Where:** `lib/features/gaia/companion/gaia_controller.dart:1446`, `lib/features/gaia/companion/gaia_controller.dart:1452`, `lib/features/gaia/companion/gaia_controller.dart:1459`, `lib/features/gaia/companion/gaia_controller.dart:1474`, `lib/features/gaia/companion/gaia_controller.dart:1171`
- **When:** A draft with an image arrives from another device. Send it in the moment between the file reaching this device and its copy (and, if annotated, its re-render) finishing. Or the copy or render fails, for example on a full disk.
- **Effect:** The message goes out with its `[image N]` token but without the image, and no 'Images still syncing' toast. If the copy or render fails, the image disappears from the draft and the next save drops it from the synced draft too.
- **Cause:** _fetchDraftImage removes the record from _arriving before awaiting the copy and render. Until they finish the image is in neither _arriving, _unfetched nor draftImages, so readyToSend sees nothing to wait for and _keptDraft leaves it out. An exception there is uncaught, so the record is never put in _unfetched.
- **Caveat:** The send race is very short for an unedited image; the longer window is an annotated one's re-render. The failure case needs a full disk or an unreadable file.
- **Suggested fix:** Keep the record in _arriving until the image is in the draft, rechecking it is still wanted after the awaits, and move it to _unfetched if the copy or render throws.

<a id="ga-013"></a>
#### GA-013 · Minor · A message sent while a stopped one is still being taken back goes to whichever chat is open when the wait ends

- **Where:** `lib/features/gaia/companion/gaia_controller.dart:9656`, `lib/features/gaia/companion/gaia_controller.dart:9660`, `lib/features/gaia/companion/gaia_controller.dart:9665`, `lib/features/gaia/companion/gaia_controller.dart:9688`, `lib/features/gaia/companion/gaia_controller.dart:9697`, `lib/features/gaia/companion/gaia_controller.dart:9699`, `lib/features/gaia/companion/gaia_controller.dart:9741`, `lib/features/gaia/companion/gaia_controller.dart:9753`
- **When:** In chat A with an existing Claude session, stop a reply before it shows anything, type a new message and send it while the stopped message is still being taken back, then click chat B or New chat. A shorter window exists when A's messages are still loading.
- **Effect:** The message is added to chat B (or starts a new chat) and runs there with B's history, project and screen/control grants. If B is already running, a second run starts in it. Quotes, window and control chips attached in A are left behind, and B's are taken instead.
- **Cause:** send() fixes targetId before awaiting _load / _takingBack[id], and checks _running against targetId, but afterwards takes `chat` from currentChat, which is read again. windowContext, draftControl and draftQuotes are read after the waits too. The composer was already cleared, and the question isn't shown until after the waits, so switching away is natural.
- **Caveat:** Why this severity: it needs a stop before anything showed, a retyped send within the take-back, and a chat switch in the same short window.
- **Suggested fix:** Read the chat, quotes and contexts once at the start of send() and use targetId throughout, including in _giveBack.

<a id="ga-014"></a>
#### GA-014 · Minor · Stop or Abort pressed while a lost session is being rebuilt is ignored, and the agent run starts anyway

- **Where:** `lib/features/gaia/companion/gaia_controller.dart:10736`, `lib/features/gaia/companion/gaia_controller.dart:10747`, `lib/features/gaia/companion/gaia_controller.dart:10752`, `lib/features/gaia/companion/gaia_controller.dart:10756`, `lib/features/gaia/companion/gaia_controller.dart:10672`, `lib/features/gaia/companion/gaia_controller.dart:10712`, `lib/features/gaia/adapters/claude_code/claude_code_runner.dart:459`
- **When:** Send in a chat whose CLI session can't be found (its session file is gone, or a fork's first turn failed), then press Stop or Abort while the chat is being handed over to a new session: recall, image captions and a summary of a long chat.
- **Effect:** The run starts after the stop. After Stop the reply streams on and ends as complete unless Stop is pressed again. After Abort a CLI process runs although Gaia says it is aborted; Gaia's own tools and permission prompts refuse, but the model turn still runs and uses quota.
- **Cause:** The first attempt checks `aborted || _stopping` after handedOver(). The retry checks only _stopping, before `await handedOver()` and `await newSessionPrompt()`, and nothing after them. No process is live then, so runner.stop / killAll have nothing to kill, and the runner's _send clears _stoppedStarting as it begins. The first attempt has the same gap, much shorter, across its own newSessionPrompt() at line 10712.
- **Caveat:** Why this severity: it needs a missing session (or failed fork) and a stop in the rebuild; a second Stop works, and Gaia's own tools and permission prompts refuse while aborted. The wait is long only when there is a transcript to summarise or caption.
- **Suggested fix:** Compute the prompt and instructions first, then repeat the `aborted || _stopping` check just before each runner.send.

<a id="ga-015"></a>
#### GA-015 · Minor · /queue-pop! picked with other text in the draft while a reply runs (or Gaia refuses the send) loses the queued prompt

- **Where:** `lib/features/gaia/companion/gaia_controller.dart:9072`, `lib/features/gaia/companion/gaia_controller.dart:9083`, `lib/features/gaia/companion/gaia_controller.dart:9697`, `lib/features/gaia/companion/gaia_controller.dart:11437`, `lib/features/gaia/companion/gaia_app.dart:7481`, `lib/features/gaia/host/gaia_chat_store.dart:718`
- **When:** With a prompt queued and a reply running, have some text in the composer and pick /queue-pop! from the palette. (Typing in the draft while the pop is under way does the same.)
- **Effect:** The queued prompt disappears: it isn't sent, isn't in the composer and is no longer in the queue. No message says so.
- **Cause:** popQueue first pops the item, which the store marks consumed, then calls send(). The chat is running, so send() calls _giveBack with the text, and _giveBack restores text only when the draft is empty. _pick in gaia_app.dart cuts only the command, leaving the rest of the draft.
- **Caveat:** Why this severity: it needs an explicit send-now during a running reply with other text in the draft, and loses one prompt.
- **Suggested fix:** Refuse the pop while the chat is running or Gaia is aborted, or put the item back at the front when the send doesn't start, as _sendPopped does.

<a id="ga-016"></a>
#### GA-016 · Minor · In drain mode, a queued user command that expands to nothing is popped and re-queued without end

- **Where:** `lib/features/gaia/companion/gaia_controller.dart:9374`, `lib/features/gaia/companion/gaia_controller.dart:9381`, `lib/features/gaia/companion/gaia_controller.dart:9032`, `lib/features/gaia/companion/gaia_controller.dart:9331`, `lib/features/gaia/companion/gaia_controller.dart:9654`, `lib/features/gaia/companion/gaia_commands.dart:360`, `lib/features/gaia/host/gaia_chat_store.dart:705`
- **When:** Turn drain mode on in an idle chat and queue a user command whose template comes out empty, e.g. one that is only $CLIPBOARD with no text on the clipboard, or only $ARGUMENTS with none given.
- **Effect:** The queue cycles until drain is turned off or Gaia is aborted. Each pass marks one queue row consumed and writes a new one, so rows pile up in the database, and prompts behind it never go. Sent from the composer instead, the same command just vanishes with no message.
- **Cause:** send() returns notStarted('There is nothing to send.') for the empty expansion. _sendPopped checks only that the raw item.text isn't empty and enqueues it at the front, then calls _loadQueue, which calls _drainIdle, then _drainNext. The chat's last reply is still clean and the lease is free, so it pops the same prompt again.
- **Suggested fix:** Treat an empty expansion as final: drop the item with a note, or pause the chat's drain, rather than re-queue it. Give the text back for a composer send.

<a id="ga-017"></a>
#### GA-017 · Minor · After switching agents, a background report from the old Claude session makes Claude skip the turns it missed

- **Where:** `lib/features/gaia/companion/gaia_controller.dart:11979`, `lib/features/gaia/companion/gaia_controller.dart:12220`, `lib/features/gaia/companion/gaia_controller.dart:12228`, `lib/features/gaia/companion/gaia_handoff.dart:28`
- **When:** Leave a background task running in a Claude chat, switch the chat to a Codex tier and exchange some messages, let the Claude task report back, then switch back to Claude and send.
- **Effect:** Claude isn't told the Codex turns, so it answers without that part of the chat. The background report is also labelled with Codex's model and account.
- **Cause:** _ownTurnHeard sets the session's lastSeq to the new reply's seq without checking for turns between the old lastSeq and that reply. The next hand-over sends only messages after lastSeq. shown() takes model, adapter and account from the chat's last assistant message, not from the session that began the turn.
- **Suggested fix:** Move lastSeq on only when the session had everything before the reply, and label the reply from the session's own adapter and account.

<a id="ga-018"></a>
#### GA-018 · Minor · If a resumed session compacts and the turn is then stopped or fails, or the agent began the turn itself, Gaia still records the session as knowing the project and memories

- **Status:** hypothesis, needs a run to settle
- **Where:** `lib/features/gaia/companion/gaia_controller.dart:10776`, `lib/features/gaia/companion/gaia_controller.dart:10870`, `lib/features/gaia/companion/gaia_controller.dart:10875`, `lib/features/gaia/companion/gaia_controller.dart:12226`, `lib/features/gaia/adapters/claude_code/claude_code_runner.dart:821`
- **When:** In a long project chat, a turn auto-compacts and is then stopped, or its process dies, before it finishes. The same follows when the compaction happens in a turn Claude started itself.
- **Effect:** Later turns run without the project block and the recalled memories, while Gaia believes the session still has them.
- **Cause:** A finished turn clears toldProject, toldFolder and toldRecalled when result.compacted. The catch branch does so only when `session == null`, so a resumed session's stored record keeps the old project and recalled ids and the next hand-over skips them. For a turn Claude began itself, the runner doesn't pass `compacted` in its GaiaTurnResult, and _ownTurnHeard copies the old values.
- **Caveat:** The stale record is certain; the statement that later turns run without the project and memories is not.
- **Suggested fix:** In the catch branch, also record a resumed session with those fields cleared (lastSeq unchanged) when the turn compacted, and pass `compacted` through for turns the agent began itself.

<a id="ga-019"></a>
#### GA-019 · Minor · Stopping a CLI command such as /compact before it shows anything removes the window chip meant for the next message

- **Where:** `lib/features/gaia/companion/gaia_controller.dart:9741`, `lib/features/gaia/companion/gaia_controller.dart:9755`, `lib/features/gaia/companion/gaia_controller.dart:9938`, `lib/features/gaia/companion/gaia_controller.dart:10996`, `lib/features/gaia/companion/gaia_controller.dart:9743`, `GAIA_NATIVE_COMMANDS.md:124`
- **When:** With a window chip on the composer, send /compact in a chat with a session, then stop it before anything shows.
- **Effect:** The command comes back to the composer, but the window chip is gone, so the next message goes without that context.
- **Cause:** For a CLI command send() sets its local `context` to null and deliberately leaves windowContext in place. undo() then always assigns `windowContext = context`, which is null.
- **Suggested fix:** In undo(), leave windowContext alone when the send was a CLI command.

<a id="ga-020"></a>
#### GA-020 · Minor · A turn Claude starts itself that ends with an unanswered question card is announced as done, not as a question

- **Where:** `lib/features/gaia/companion/gaia_controller.dart:12097`, `lib/features/gaia/companion/gaia_controller.dart:10841`, `lib/features/gaia/companion/gaia_chat_tools.dart:380`
- **When:** A turn begun by a background task asks a question with a card, the wait for an answer runs out, and the turn finishes with text that doesn't end in a question.
- **Effect:** The toast and the phone's notification say it is done, although a question is still open for the user.
- **Cause:** The normal run sets needsInput when the text ends with a question or an open question card remains. _ownTurn's end() has only the text check, though it keeps the question card open in the same way.
- **Caveat:** Rare: the question must go unanswered for the whole hold of an hour first.
- **Suggested fix:** Use the same open-question check as the normal run.

<a id="ga-021"></a>
#### GA-021 · Minor · A reply finishing on another device after a rewind stays hidden for good if something was already sent in the rewind's auto-fork

- **Where:** `lib/features/gaia/companion/gaia_controller.dart:5902`, `lib/features/gaia/companion/gaia_controller.dart:5909`, `lib/features/gaia/companion/gaia_controller.dart:5929`, `lib/features/gaia/companion/gaia_controller.dart:6045`, `lib/features/gaia/companion/gaia_controller.dart:9847`, `lib/features/gaia/companion/gaia_controller.dart:6725`, `lib/domain/models/gaia_models.dart:668`, `GAIA_REWIND_HLD.md:171`
- **When:** Device B is answering the chat's last prompt. On device A, rewind the chat to an earlier message, open the '(before rewind)' auto-fork, and send a message there before B's reply has synced as finished.
- **Effect:** B's finished reply shows in neither chat: the original hides it and the auto-fork never gets it. The row still exists in the database but no UI path reaches it.
- **Cause:** The rewind range ends at the pending reply's seq (last prompt's seq + 1, or the streaming reply's own seq). The auto-fork's copies leave out the unfinished reply, and it doesn't inherit the new range, so nextSeq gives the next prompt sent in it exactly that seq. _moveLateReplies treats any auto-fork message with seq >= rewind.to as proof that the late reply was moved, adds the rewind to _settledRewinds and never moves it. _load in the original filters the reply out as rewound.
- **Caveat:** Why this severity: it needs a second device mid-reply, a rewind here, and a send in the auto-fork before that reply has synced as finished. The row stays in the database, but nothing in the companion shows it.
- **Suggested fix:** Settle on the late reply itself (a message whose origin is in the range, or no unfinished message left in it), and reserve the pending seq in the auto-fork so the moved copy doesn't collide with the new prompt.

<a id="ga-022"></a>
#### GA-022 · Minor · Ask Gaia chats are counted as 'chats started' in the stats, though the design says they aren't

- **Where:** `lib/features/gaia/companion/gaia_controller.dart:10262`, `lib/features/gaia/companion/gaia_controller.dart:3912`, `lib/features/gaia/companion/gaia_controller.dart:9700`, `GAIA_STATS_HLD.md:65`
- **When:** Open Ask Gaia on a memory in the settings panel and send the first question.
- **Effect:** The lifetime 'chats started' number goes up by one for each Ask Gaia chat.
- **Cause:** An Ask Gaia chat has an id but no saved chat until its first send, so isNew is true. _noteSent is called with isNew and only a routine check for own prompts; the 'about' value that marks an Ask Gaia send isn't consulted, and _noteSent sends the chat count whenever isNew is true.
- **Suggested fix:** Pass isNew: isNew && about == null to _noteSent.

### Agent engines (Claude Code, Codex)

<a id="ga-023"></a>
#### GA-023 · Major · Abort misses a turn whose agent process is still starting (Codex and Claude Code): the prompt is sent and the agent runs after Gaia says it is aborted

- **Where:** `lib/features/gaia/adapters/codex/codex_app_server.dart:1531`, `lib/features/gaia/adapters/codex/codex_app_server.dart:1777`, `lib/features/gaia/adapters/codex/codex_app_server.dart:1138`, `lib/features/gaia/adapters/codex/codex_app_server.dart:1151`, `lib/features/gaia/adapters/codex/codex_app_server.dart:1398`, `lib/features/gaia/companion/gaia_controller.dart:10672`, `lib/features/gaia/companion/gaia_controller.dart:10698`, `lib/features/gaia/companion/gaia_controller.dart:10554`, `lib/features/gaia/companion/gaia_controller.dart:12393`, `lib/features/gaia/adapters/codex/codex_app_server.dart:1152`, `lib/features/gaia/adapters/claude_code/claude_code_runner.dart:1163`, `lib/features/gaia/adapters/claude_code/claude_code_runner.dart:458`, `lib/features/gaia/adapters/claude_code/claude_code_runner.dart:566`, `lib/features/gaia/companion/gaia_controller.dart:10712`, `lib/features/gaia/companion/gaia_controller.dart:12419`, `lib/features/gaia/companion/gaia_controller.dart:12378`, `lib/features/gaia/adapters/codex/codex_runner.dart:269`
- **When:** With no app-server running (first Codex message, or over 10 minutes idle), send a message on a Codex tier and press Ctrl+Alt+Backspace within the second or so the server takes to start and initialize (also while the login is copied in, or while the controller awaits newSessionPrompt() as an argument of runner.send). 'Cancel' in drain mode uses the same killAll.
- **Effect:** The kill switch leaves an agent running: the prompt goes to Codex, tokens are spent, and Codex's own auto-allowed commands can run. The reply marked aborted goes back to streaming and settles as an ordinary reply. Gaia's tools and permission prompts refuse while aborted, but if the user re-arms before it ends the turn has them again. GAIA_HLD.md 15.7 says every Gaia-spawned process tree is killed.
- **Cause:** CodexAppServerRunner._start only assigns _process after initialize() returns (line 1398). killAll kills just _process and clears _threads/_stopped; it neither marks chats in _opening/_sending as stopped nor waits for or kills _starting. CodexAccountRunners.killAll likewise ignores its own _opening. _send then resumes from _starting, finds _stoppedOpening empty at line 1151 and sends the turn. The controller checks `aborted` only before calling runner.send (10672), and its onEvent keeps applying events because `ended` is false. On the Claude Code side, ClaudeCodeRunner.killAll kills only the processes in _live; a chat still in _starting is never added to _stoppedStarting, the only thing checked before the prompt is written.
- **Caveat:** The gap lasts only as long as the process start, and Gaia's own tools and permission prompts refuse while aborted, so what runs on is the model turn and whatever commands the CLI allows without asking. claude_utility_runner.dart:125 already handles this case and is the pattern to copy. The drain's Cancel uses the same killAll.
- **Suggested fix:** In killAll, mark every chat in _opening/_sending stopped (as stop does), and await then kill a server still starting; do the same for CodexAccountRunners._opening.

<a id="ga-024"></a>
#### GA-024 · Minor · A stopped message that was taken back returns to the agent's memory after the chat switches to another account that already has a session, then back

- **Where:** `lib/features/gaia/adapters/claude_code/claude_code_runner.dart:465`, `lib/features/gaia/adapters/claude_code/claude_code_runner.dart:911`, `lib/features/gaia/adapters/claude_code/claude_code_runner.dart:545`, `lib/features/gaia/companion/gaia_controller.dart:10312`
- **When:** A chat has Claude sessions on accounts A and B. On A, stop a message before anything shows, so it goes back to the composer. Switch to B and send, then switch back to A and send.
- **Effect:** Session A resumes with the withdrawn message still in it, so the agent can act on or refer to something the user took back. No notice is shown.
- **Cause:** takeBack only records a pending cut, one per chat id; the next process resuming that session is meant to make it. The send on B arrives with B's session id, so _send sees cut.sessionId != sessionId and deletes the cut from memory and disk as 'moved on to another session'. A's session is still stored under A's key in agentSessions, and the later send on A resumes it with a plain --resume and no cut.
- **Suggested fix:** Key pending cuts by session id (or chat and session), and drop one only when it is made or its session is forgotten.

<a id="ga-025"></a>
#### GA-025 · Minor · A blocked Claude Code command sent as the first message of a forked chat discards the native fork and goes to the model as text

- **Where:** `lib/features/gaia/adapters/claude_code/claude_code_runner.dart:315`, `lib/features/gaia/companion/gaia_controller.dart:10729`, `lib/features/gaia/companion/gaia_controller.dart:10735`, `lib/features/gaia/companion/gaia_controller.dart:10741`, `lib/features/gaia/companion/gaia_controller.dart:10752`
- **When:** Fork a Claude Code chat with no project, screen access or window context attached, and send a blocked command such as /clear or /init as the fork's first message.
- **Effect:** Instead of the refusal with its reason, the command goes to the model behind a transcript of the chat. The fork record is dropped, so the fork continues from a handed-over transcript rather than the source's real session.
- **Cause:** The runner refuses with isError true and sessionFound left at its default of true, having emitted no events. The controller reads a fork's first turn that errors with nothing shown, and is not a limit or login error, as a cut that could not be used: it drops the fork and sends again. handedOver() now puts the handoff transcript first, so the text no longer starts with '/', claudeBlockedCommandIn finds nothing, and it is sent.
- **Caveat:** /clear and /reset are a wrong example at the desktop composer: they are aliases of Gaia's /new (gaia_commands.dart) and never reach the runner. /init, /model and the like do, but the composer first holds an unknown /word back once (gaia_app.dart:8109), so it takes a second Enter; a message sent from the phone doesn't go through that check.
- **Suggested fix:** Refuse blocked commands in the controller before a run starts, or flag the result as refused so the fork retry skips it.

<a id="ga-026"></a>
#### GA-026 · Minor · A message sent right after stopping a Codex turn can be ended by the old turn's late turn/completed

- **Status:** hypothesis, needs a run to settle
- **Where:** `lib/features/gaia/adapters/codex/codex_app_server.dart:401`, `lib/features/gaia/adapters/codex/codex_app_server.dart:366`, `lib/features/gaia/adapters/codex/codex_app_server.dart:549`, `lib/features/gaia/adapters/codex/codex_app_server.dart:666`, `lib/features/gaia/adapters/codex/codex_app_server.dart:690`
- **When:** Stop a Codex reply that has already shown something (so no take-back is awaited), then send again in that chat before Codex has reported the interrupted turn ended. Only the gap between turn/interrupt and turn/completed is needed; it is longest when Codex is slow to wind a turn down.
- **Effect:** The new message fails with 'Codex interrupted the turn' although Codex carries on answering it; the rest of that answer is dropped, and its approval requests are declined because no turn is registered. Late deltas or items of the old turn can also show in the new reply.
- **Cause:** stop() removes the _Turn and fails it at once, without waiting for `ended`. The next send registers a new _Turn under the same thread id (367). _notification looks turns up by threadId only and never compares params.turnId / turn.id with turn.turnId, so the old turn's `interrupted` completion removes and fails the new one (677-693).
- **Suggested fix:** Ignore notifications whose turn id isn't the registered turn's, or have send wait (bounded) for the stopped turn's `ended` first.

<a id="ga-027"></a>
#### GA-027 · Minor · One short Codex request finishing kills the app-server under another request still using it

- **Where:** `lib/features/gaia/adapters/codex/codex_app_server.dart:1276`, `lib/features/gaia/adapters/codex/codex_app_server.dart:1284`, `lib/features/gaia/adapters/codex/codex_app_server.dart:1291`, `lib/features/gaia/adapters/codex/codex_app_server.dart:1227`, `lib/features/gaia/adapters/codex/codex_app_server.dart:1255`, `lib/features/gaia/companion/gaia_controller.dart:3075`, `lib/features/gaia/companion/gaia_controller.dart:1789`, `lib/features/gaia/companion/gaia_controller.dart:8900`
- **When:** No Codex turn in the last 10 minutes, so no server is running. While the usage poll (at startup, then every 10 minutes) has started one for its read, type '/' in a Codex chat (skills list), or fork, rewind or ask a side question (forkCut).
- **Effect:** Whichever finishes second fails with 'Codex exited'. For a fork the cut comes back null, so the chat is silently handed over as text instead of forked natively; for commands, /compact and the skills are missing for a minute; for usage, a first read shows 'Offline' until the next read.
- **Cause:** _request decides it owns the server from `wasRunning`, sampled before awaiting, and its finally kills the process when no turn is in _sending. Other _request calls sharing that process (through _starting, or finding it already running) are not counted, so failAll errors their pending requests.
- **Suggested fix:** Count in-flight _request uses and kill only when the last ends with no turn running.

<a id="ga-028"></a>
#### GA-028 · Minor · Resuming a Codex thread can count its previous model call's tokens again in the token stats

- **Status:** hypothesis, needs a run to settle
- **Where:** `lib/features/gaia/adapters/codex/codex_app_server.dart:364`, `lib/features/gaia/adapters/codex/codex_app_server.dart:368`, `lib/features/gaia/adapters/codex/codex_app_server.dart:636`, `test/fixtures/gaia/codex_app_server/resume.jsonl:6`
- **When:** Continue a Codex chat after its app-server has gone (10 minutes idle, Gaia restarted, or GAIA.md edited), so the turn starts with thread/resume.
- **Effect:** Lifetime token stats, and a routine's token cap when an item chat resumes, are inflated by the last call of the previous turn: about 19,900 tokens in the recorded fixture, once per resume.
- **Cause:** Codex replays thread/tokenUsage/updated right after the thread/resume response, carrying the previous turn's id and its `last` usage. send sets _counted[thread] as soon as the resume future completes, so when the replay arrives in a later stdout read the handler passes `last` to gaiaTokensUsed as a new call. The comment there says each call sends one; the replay is the exception.
- **Suggested fix:** Count only when params.turnId is the running turn's, or when `total` has grown.

<a id="ga-029"></a>
#### GA-029 · Minor · Stopping /compact on Codex before its turn id is known doesn't stop the compaction

- **Where:** `lib/features/gaia/adapters/codex/codex_app_server.dart:371`, `lib/features/gaia/adapters/codex/codex_app_server.dart:373`, `lib/features/gaia/adapters/codex/codex_app_server.dart:396`, `lib/features/gaia/adapters/codex/codex_app_server.dart:473`, `lib/features/gaia/adapters/codex/codex_app_server.dart:664`, `lib/features/gaia/adapters/codex/codex_app_server.dart:423`, `lib/features/gaia/adapters/codex/codex_app_server.dart:1181`
- **When:** Send /compact in a Codex chat whose thread isn't loaded, and press Stop while the thread is being resumed (or just after, before turn/started arrives).
- **Effect:** The chat says stopped, but Codex compacts the thread anyway. The take-back waits up to 10 s and then reports 'Codex never said which turn it was.' A message sent meanwhile can take on the compaction's turn id and be ended, empty, by its completion.
- **Cause:** For compact, the id comes only from turn/started, whose handler looks in _turns. stop() has already removed the turn, so turnId stays null; _interrupt does nothing without one, and the 'Stopped while it was starting' call at 396 has none either. A stop during the resume is applied in onThread (1181), after which client.send still sends thread/compact/start.
- **Caveat:** While a take-back is pending, a new send waits for it (gaia_controller.dart:9663), so a message can meet the compaction's completion only if no take-back was started or the compaction outlasts its 10 s wait.
- **Suggested fix:** Don't send the request if the turn was stopped in onThread, and on turn/started for a stopped turn in _stoppedTurns record its id and interrupt it.

<a id="ga-030"></a>
#### GA-030 · Minor · Taking back a stopped Codex message hangs for good if the app-server dies while it waits, blocking that chat's next send

- **Where:** `lib/features/gaia/adapters/codex/codex_app_server.dart:416`, `lib/features/gaia/adapters/codex/codex_app_server.dart:425`, `lib/features/gaia/adapters/codex/codex_app_server.dart:484`, `lib/features/gaia/adapters/codex/codex_app_server.dart:889`, `lib/features/gaia/adapters/codex/codex_app_server.dart:1795`, `lib/features/gaia/companion/gaia_controller.dart:10965`, `lib/features/gaia/companion/gaia_controller.dart:9665`, `lib/features/gaia/companion/gaia_controller.dart:6682`
- **When:** In an existing Codex chat, stop a reply before anything shows, and have the server die before it reports the turn ended: Abort straight after Stop, or a Codex crash.
- **Effect:** The message never returns to the composer, and every later send in that chat waits forever on the take-back until Gaia is restarted.
- **Cause:** failAll fails _turns and _pending but not the `ended` completers in _stoppedTurns, so revert waits its 10 s and then calls _request('thread/revert') on a dead client. _write is a no-op once the process has exited, and _request adds a completer to _pending after failAll has run, so nothing ever completes it. The controller's _takingBack entry then never completes, and send awaits it.
- **Caveat:** Two further effects: _persist(reply) at gaia_controller.dart:10999 is after the take-back, so the stopped status isn't saved by that path, and the wait at 6682 for stopped chats' take-backs hangs too.
- **Suggested fix:** Have failAll complete the stopped turns and close the client, so _request on a dead client throws at once.

### Reading and changing Voyager data

<a id="ga-031"></a>
#### GA-031 · Major · Gaia's reads cut long notes, journal entries and reminders with only an ellipsis, so an accepted Gaia edit to one drops everything past the cut

- **Where:** `lib/features/gaia/host/gaia_voyager_reads.dart:127`, `lib/features/gaia/host/gaia_voyager_reads.dart:166`, `lib/features/gaia/host/gaia_voyager_reads.dart:222`, `lib/features/gaia/host/gaia_voyager_reads.dart:365`, `lib/features/gaia/host/gaia_voyager_reads.dart:429`, `lib/features/gaia/tools/gaia_mcp.dart:325`, `lib/features/gaia/host/gaia_executor.dart:304`, `lib/features/gaia/host/gaia_executor.dart:597`, `lib/features/gaia/host/gaia_executor.dart:656`, `lib/features/gaia/companion/gaia_proposal_card.dart:308`
- **When:** Ask Gaia to add a line to a task whose notes pass 500 characters, an event whose notes pass 300, a journal entry over 4,000 or a quick reminder over 2,000; it reads the row, proposes the changed text, and you press Save.
- **Effect:** The saved text is the cut version plus the new line; the tail of the entry or notes is gone. The card warns of nothing: its "Was:" line shows only the first 200 characters. Recoverable only through the action log's Undo, and only until the row changes again.
- **Cause:** _clip cuts body/notes/reminder text and appends '…' with no statement that it was cut. propose_* replaces the whole field (the tool text even says 'include everything it should keep'), and no voyager_* tool takes an id or offset, so the agent cannot obtain the rest. The executor writes the field as given.
- **Suggested fix:** Return full text when a single row is read (add an id argument) and mark cuts explicitly ("cut, N more characters"); or refuse/flag a proposed body or notes when the stored text was longer than what the read gives.

<a id="ga-032"></a>
#### GA-032 · Minor · Moving a task to another list through Gaia leaves its subtasks in the old list, where deleting that list with its tasks trashes them

- **Where:** `lib/features/gaia/host/gaia_executor.dart:357`, `lib/features/gaia/host/gaia_executor.dart:367`, `lib/features/gaia/host/gaia_executor.dart:389`, `lib/features/gaia/host/gaia_executor.dart:202`, `lib/features/gaia/host/gaia_app_writes.dart:22`, `lib/features/todo/todo_list_actions.dart:486`, `lib/features/gaia/host/gaia_voyager_reads.dart:85`
- **When:** Have Gaia change the list of a task with subtasks (or pick another list in the card's editor) and Save; the action log's Undo of such a move has the same gap. Later delete the old list and choose "Delete all tasks".
- **Effect:** The subtasks keep the old listId. The delete dialog counts them, and "Delete all tasks" sends the moved task's subtasks to the trash although the task lives in another list.
- **Cause:** _applyTodo sets listId on the task only; _placed returns just the task and re-keyed siblings, and GaiaAppWrites.saveTasks upserts those rows. Every page's list move goes through saveTaskListMove, which also re-lists the subtasks (its comment says every move must, BUG-066).
- **Caveat:** Why this severity: it needs a later list deletion and the subtasks go to the recoverable trash. qa/BUGS.md rated the same defect on the pages (BUG-066) Major. Missed effect: Gaia cannot read the stranded subtasks.
- **Already logged:** BUG-066 (same defect fixed on the pages; the Gaia path was missed)
- **Suggested fix:** When listId changes, include the task's subtasks with the new listId in the write, on commit and undo, ideally via saveTaskListMove.

<a id="ga-033"></a>
#### GA-033 · Minor · Any Gaia edit to an undated open task, even its title or notes, moves it to the top of the undated tasks and loses its manual position

- **Where:** `lib/features/gaia/host/gaia_executor.dart:357`, `lib/features/gaia/host/gaia_executor.dart:202`, `lib/features/gaia/host/gaia_executor.dart:389`, `lib/domain/todo/todo_task_sorting.dart:141`, `lib/domain/todo/todo_task_sorting.dart:334`
- **When:** Drag undated tasks into an order, then accept a Gaia change to the title or notes of one lower down.
- **Effect:** The task jumps to the top of the undated run. Undo restores the fields but places it at the top again, not where it was. Dated tasks are likewise re-sorted by due date over a manual order.
- **Cause:** _commitTodo and undo always run _placed, i.e. applyTaskPlacement, which treats the task as newly inserted: buildUnstarredOrderSnapToTop puts an undated one first.
- **Suggested fix:** Run placement only for a new task or when list, due, starred or completed changed; otherwise save the row as it is.

<a id="ga-034"></a>
#### GA-034 · Minor · Rescheduling a repeating task through Gaia leaves its repeat anchor on the old date, so the next tick returns to the old pattern

- **Where:** `lib/features/gaia/host/gaia_executor.dart:363`, `lib/domain/services/recurrence_engine.dart:296`, `lib/features/todo/todo_edit_panel.dart:619`, `lib/domain/todo/todo_recurring_completion.dart:77`, `lib/domain/models/todo_models.dart:176`
- **When:** A task repeats monthly on the 5th. Have Gaia move its due date to the 20th, accept, then tick it off. Or have Gaia clear the due date and set a new one later.
- **Effect:** The next due date is the 5th of the next month rather than the 20th; the same reschedule made in the app gives the 20th. After a cleared date the old pattern comes back with the new one.
- **Cause:** _applyTodo changes dueDate and dueDateSetAt but never recurrenceAnchor. The edit panel, the row menu and the calendar all set it with rescheduledRecurrenceAnchor, whose comment warns that a stale anchor revives the old pattern.
- **Caveat:** The cleared-date case returns to the old pattern only if the new date is also set through Gaia; setting it in the app re-anchors.
- **Suggested fix:** When due changed, set recurrenceAnchor (or clear it) from rescheduledRecurrenceAnchor, and put the old one back on undo.

<a id="ga-035"></a>
#### GA-035 · Minor · Accepting or undoing a Gaia proposal doesn't check that the target list still exists, so a task can be saved into a deleted list and show nowhere

- **Where:** `lib/features/gaia/host/gaia_executor.dart:156`, `lib/features/gaia/host/gaia_executor.dart:168`, `lib/features/gaia/host/gaia_executor.dart:202`, `lib/features/gaia/host/gaia_executor.dart:345`, `lib/app/providers.dart:1396`
- **When:** Leave a new-task card open (it waits up to an hour), delete its list, then Save. Or let Gaia move a task from list A to B, delete A, then press Undo in the action log.
- **Effect:** The card says "Saved" (or the undo succeeds), but the task shows in no list and not in All tasks; it is not in the trash as a deleted task either.
- **Cause:** commit validates the list against the choices captured at prepare, and undo writes before['list'] without looking it up. Both save a live row whose listId names a deleted list, and allTodoTasksProvider walks live lists only. Events and journal entries have the same missing check.
- **Caveat:** Not a permanent loss: the row stays live, so restoring the list from the trash shows it again. Events and journal entries have the same missing check, but their display was not traced.
- **Suggested fix:** In commit and undo, look the container up again and refuse with a clear message (or fall back to the default) when it's gone.

<a id="ga-036"></a>
#### GA-036 · Minor · On the phone, a change past the first 200 characters of a long text shows the same text before and after, so it is approved unseen

- **Where:** `lib/features/gaia/companion/gaia_proposal_card.dart:59`, `lib/features/gaia/companion/gaia_proposal_card.dart:235`, `lib/features/gaia/companion/gaia_proposal_card.dart:280`, `lib/features/gaia/page/gaia_remote_chat.dart:1000`
- **When:** From a paired phone, ask Gaia to append to a journal entry or notes longer than 200 characters, and look at the card.
- **Effect:** The card reads "Entry: &lt;first 200>… → &lt;same first 200>…" with Save enabled; the added or removed text appears nowhere and the card can't be expanded. A new long entry likewise shows only its first 200 characters.
- **Cause:** With no onEdit the card uses _summary, which clips both the old and the new value to their first 200 characters. The phone never passes onEdit.
- **Suggested fix:** On an open card show the full new value (scrollable), or clip around where the two differ.

<a id="ga-037"></a>
#### GA-037 · Minor · voyager_calendar prints a timed event that spans days with only its start and end clock times on every day, so Gaia misreads when the user is busy

- **Where:** `lib/features/gaia/host/gaia_voyager_reads.dart:152`, `lib/features/gaia/host/gaia_voyager_reads.dart:164`, `lib/features/gaia/host/gaia_voyager_reads.dart:181`
- **When:** Have an event from Friday 18:00 to Sunday 20:00 and ask Gaia what you're doing on Saturday, or whether Saturday morning is free.
- **Effect:** Gaia is given "18:00–20:00" on Friday, Saturday and Sunday, so it reports a two-hour event each evening and Saturday morning as free. An overnight event reads "22:00–06:00" on both days.
- **Cause:** The loop prints the event on every day it covers, but _eventTime formats only HH:mm of the anchor's start and end, with no dates and no mark for a continuing day.
- **Suggested fix:** For an event whose end is on another day, print dates with the times, or "from 18:00", "all day (continues)" and "until 20:00" by day.

<a id="ga-038"></a>
#### GA-038 · Minor · Ticking or un-ticking a task through Gaia never updates the synced completion log

- **Where:** `lib/features/gaia/host/gaia_executor.dart:358`, `lib/features/gaia/host/gaia_executor.dart:202`, `lib/features/gaia/host/gaia_app_writes.dart:22`, `lib/domain/todo/todo_recurring_completion.dart:130`
- **When:** Accept a Gaia proposal that marks a task done or not done, or undo one.
- **Effect:** No todo_task_completions row is written for the tick, and an un-tick leaves the old row counted. Nothing in the app shows this log today, only sync, backup and trash use it, so the cost is a wrong history for any later use.
- **Cause:** The commit saves the task row alone; recordTodoCompletionChange, documented as called once per user action, is called by the to-do page, edit panel and calendar but not by GaiaAppWrites.saveTasks.
- **Suggested fix:** Call recordTodoCompletionChange with the row before and after when completed changed.

<a id="ga-039"></a>
#### GA-039 · Minor · A multi-select question on the phone says 'Pick any, then Enter', but the phone has no such key and shows no Answer button

- **Where:** `lib/features/gaia/companion/gaia_card_view.dart:198`, `lib/features/gaia/companion/gaia_card_view.dart:226`, `lib/features/gaia/page/gaia_remote_chat.dart:350`, `lib/features/gaia/page/gaia_remote_chat.dart:1000`, `lib/features/gaia/companion/gaia_card_view.dart:199`, `lib/features/gaia/companion/gaia_card_view.dart:228`, `lib/features/gaia/page/gaia_remote_chat.dart:490`
- **When:** Have Gaia ask a multi-select question and answer it from the phone.
- **Effect:** Options highlight, and the hint names a key that doesn't exist there. The only way to answer is the composer's Send with an empty field, which nothing says.
- **Cause:** The touch wording from the BUG-750 fix sits after the multiSelect test, so it covers single-select only; and the phone passes no onAnswer, so the Answer button isn't built.
- **Caveat:** Why this severity: the hint misleads and the only way to answer (Send with an empty box) is not shown.
- **Already logged:** BUG-750 (fix covers single-select only)
- **Suggested fix:** Pass onAnswer on the phone so the Answer button shows, and word the touch hint "Pick any, then Answer".

### Memories

<a id="ga-040"></a>
#### GA-040 · Major · In a memory review, clicking a decision button while editing the text drops what was typed and decides the stored text

- **Where:** `lib/features/gaia/companion/gaia_memory_review.dart:821`, `lib/features/gaia/companion/gaia_memory_review.dart:808`, `lib/features/gaia/companion/gaia_memory_review.dart:2155`, `lib/features/gaia/companion/gaia_memory_review.dart:626`, `lib/features/gaia/companion/gaia_memory_review.dart:1274`
- **When:** Memories tab > Review. Press E (or click the text), change it, then click Remember, Update, Archive or another button with the mouse instead of pressing Enter first.
- **Effect:** The memory is remembered with its old wording and no message. The typed text survives only in the hidden editor: pressing ← to the card shows the field again with text that was never saved. A click on empty space mid-edit also saves nothing and leaves the deck's keys off, because the page tap ignores clicks while _editing is set.
- **Cause:** The review's edit is saved only by _editFocus's Enter handler (_endEdit(save: true)); there is no focus-loss handler. button() runs the action directly and never calls _endEdit, so _remember/_decideMemory await _saving (null) and read _now(), the stored text. _editing stays set.
- **Caveat:** Affects Remember, Keep both, Update and Remember and pin materially; for Decline, Archive or Delete the lost wording matters less. The memory can be edited again afterwards and Ctrl+Z works, so it is not permanent beyond the typed text.
- **Suggested fix:** End an open edit with save: true (and await it) before any decision, and on focus loss, as the list card does.

<a id="ga-041"></a>
#### GA-041 · Minor · Applying an older revision card, even one that only changes topics, silently puts the memory's text back to what it was when the card was offered

- **Where:** `lib/features/gaia/host/gaia_host.dart:2227`, `lib/features/gaia/host/gaia_memories.dart:1337`, `lib/features/gaia/host/gaia_memories.dart:507`, `lib/features/gaia/companion/gaia_controller.dart:2645`, `lib/features/gaia/companion/gaia_memory_card.dart:395`, `lib/features/gaia/companion/gaia_memory_card.dart:583`
- **When:** Ask Gaia offers a topics-only change (memory_revise with addTopics/removeTopics) on a memory. Before applying it, change the memory's text: apply a second memory_revise card that rewrites it, or edit it in the Memories tab. Then press Apply on the first, topics-only card.
- **Effect:** The topics change, and the memory's text silently returns to the old wording. The newer text is lost, with no warning and no Undo for a card applied with the mouse. The same happens with a stale rewrite card: it overwrites newer text while showing an outdated 'was'.
- **Cause:** For a topics-only offer reviseOffer sets text = memory.text, and the part stores that snapshot. The card's Apply always sends _text.text (the snapshot), controller.reviseMemory always sends 'text', and the host's reviseMemory always calls _editMemory(store, memoryId, text) before reviseTopics. GaiaMemories.edit compares it only with the current text, sees a difference and writes the snapshot. Nothing compares the memory with the card's 'was'.
- **Caveat:** Why this severity: it needs the text changed while an older card is still open and then applied, and what is lost is one short sentence that can be retyped.
- **Suggested fix:** Send the text only when the card changes it (text != was), and refuse or warn when the stored text no longer equals the card's 'was'.

<a id="ga-042"></a>
#### GA-042 · Minor · /remember that corrects a project's own memory from that project's chat says 'Updated (global memory)'

- **Where:** `lib/features/gaia/host/gaia_host.dart:2610`, `lib/features/gaia/host/gaia_memories.dart:1469`, `lib/features/gaia/companion/gaia_controller.dart:9471`
- **When:** In a project chat, /remember a fact (it's filed in the project's topic), then /remember a correction to it that the save check reads as 'replaces'.
- **Effect:** The toast says 'Updated (global memory)' though the memory is in this project's topic. The other way round, correcting a project's memory from a chat outside it gets no '(project memory)' note.
- **Cause:** The host works out 'elsewhere' from updated.projectId != project, but save() no longer writes a memory's own projectId (its doc says so, and the GaiaMemory it builds has none): membership is now the project's topic in topicIds. So projectId is null for every memory made by a current build; in a project chat null != project, giving 'global', and in a chat with no project null == null, giving nothing.
- **Suggested fix:** Compare topicIds with gaiaProjectTopicId(project) (and with any live project's topic) instead of projectId.

<a id="ga-043"></a>
#### GA-043 · Minor · A memory corrected after a chat has recalled it is not given to that chat's session again, so the agent can go on using the old fact

- **Where:** `lib/features/gaia/host/gaia_memories.dart:278`, `lib/features/gaia/host/gaia_memories.dart:131`, `lib/features/gaia/companion/gaia_controller.dart:10457`
- **When:** A chat recalls 'I live in Toronto'. Then /remember I moved to Vancouver (or Update on the inbox card, or an edit in the Memories tab), and go on in the same chat.
- **Effect:** The session still holds the old text in its &lt;gaia_memories> block and isn't given the new one until a compaction or a new session, so answers can go on using the fact the user just corrected.
- **Cause:** rewrite, update and edit keep the memory's id. The session's 'recalled' list holds ids only, and recall() leaves out every candidate whose id is in it, whatever its text is now. /remember returns from send without giving the text to the agent. When a correction was saved as a new memory, its new id could still be recalled.
- **Suggested fix:** Keep a text hash or updatedAt with each recalled id, and allow a memory whose text changed to be recalled again.

<a id="ga-044"></a>
#### GA-044 · Minor · Topics changed on an 'Update this?' card are silently dropped when Update is pressed

- **Where:** `lib/features/gaia/companion/gaia_memory_card.dart:281`, `lib/features/gaia/companion/gaia_controller.dart:2544`, `lib/features/gaia/companion/gaia_controller.dart:2566`, `lib/features/gaia/host/gaia_memories.dart:162`
- **When:** A memory_propose correction shows an 'Update this?' card in the chat. Add a topic with + Topic, remove one, or take the offered new topic, then press Update.
- **Effect:** The memory's text is updated but the topic changes the user made on the card aren't applied, and nothing says so.
- **Cause:** The card shows the topic editor whenever filing is known, for updates too. updateMemoryCard sends only the text (editMemory, then updateMemory) and then removes _topicEdits and _newTopicEdits. GaiaMemories.update copies only the proposal's text into the old memory. The edits only count for Keep both.
- **Suggested fix:** Apply the card's topic edits to the updated memory, or show on the card that topics apply only to Keep both.

<a id="ga-045"></a>
#### GA-045 · Minor · Unarchiving a pinned memory can take the pins past their 2,000-character budget

- **Where:** `lib/features/gaia/host/gaia_memories.dart:1387`, `lib/features/gaia/host/gaia_memories.dart:1380`, `lib/features/gaia/host/gaia_memories.dart:319`
- **When:** With pins near the budget, archive a pinned memory, pin others in the room that frees, then unarchive the first.
- **Effect:** Every new session's system prompt carries more pinned text than the budget allows, and no message says so.
- **Cause:** archive keeps pinned = true, and _pinFits counts only active pins, so the archived one's characters are freed. unarchive checks for a duplicate but not the budget, and gaiaMemoryPrompt lists every active pin with no cap.
- **Suggested fix:** Call _pinFits in unarchive for a pinned memory, or unpin it with a note when it doesn't fit.

<a id="ga-046"></a>
#### GA-046 · Minor · The first memory sweep scores every memory against every other on the main app's UI thread, freezing Voyager for seconds with a few hundred memories

- **Where:** `lib/features/gaia/host/gaia_memories.dart:2517`, `lib/features/gaia/host/gaia_memories.dart:2534`, `lib/features/gaia/host/gaia_memories.dart:2928`, `lib/features/gaia/host/gaia_host.dart:2439`
- **When:** Tidy memories weekly is on (or Sweep now) with a few hundred memories, on the first sweep or after many changed.
- **Effect:** The main Voyager window stops responding while the sweep plan is worked out. The time grows with the square of the number of memories.
- **Cause:** gaiaSweepGroups calls gaiaRecallCandidates once for each changed memory in each topic, and again for each split part. Each call splits every active memory's text, tags and topic paths into words again with a Unicode regex and recounts the frequencies. It's all synchronous, in the main instance's sweepPlan request.
- **Caveat:** A compiled build is no faster than the timings above. Weekly tidying is off by default (GAIA_MEMORY_TOPICS_HLD.md §30.1), so this affects only those who turn it on or use the debug menu's Sweep now.
- **Suggested fix:** Split and count the memories once and reuse that for every query, or run the plan in an isolate.

<a id="ga-047"></a>
#### GA-047 · Minor · A memory being edited in the list loses the typed text when a memory is added or removed above it

- **Where:** `lib/features/gaia/companion/settings/gaia_memories_tab.dart:565`, `lib/features/gaia/companion/settings/gaia_memories_tab.dart:551`, `lib/features/gaia/companion/settings/gaia_memories_tab.dart:1900`, `lib/features/gaia/companion/settings/gaia_memories_tab.dart:481`
- **When:** Edit a remembered memory in place while another becomes active above it: one kept automatically by the curator, one synced from the phone, or one remembered from a chat card in a floater. The same reset happens to a card running Suggest topics when you archive or delete a card above it.
- **Effect:** The editor closes and the typed text and tags are gone, unsaved and with no message. For Suggest topics, the spinner disappears, the button is enabled again while the call still runs, and its 'No topic' answer is never shown.
- **Cause:** cards() uses SliverList.builder with keyed children but no findChildIndexCallback. When indexes shift, SliverMultiBoxAdaptorElement.performRebuild gets null from findIndexByKey, keeps each element at its old index, and the differing key makes updateChild replace it. _MemoryCardState is disposed; dispose frees the controllers without saving. The Remembered list is newest first, so any new active memory shifts every card.
- **Suggested fix:** Pass findChildIndexCallback mapping each ValueKey to its index in cards().

<a id="ga-048"></a>
#### GA-048 · Minor · A memory left unsorted while a sort is running gets a filing suggestion again when the answer arrives, and Accept all files it

- **Where:** `lib/features/gaia/companion/gaia_controller.dart:4696`, `lib/features/gaia/companion/gaia_controller.dart:4724`, `lib/features/gaia/companion/gaia_controller.dart:4776`, `lib/features/gaia/companion/gaia_controller.dart:4812`, `lib/features/gaia/companion/settings/gaia_memories_tab.dart:545`, `lib/features/gaia/companion/settings/gaia_memories_tab.dart:795`
- **When:** Unsorted > Review these. While a card says 'Finding a topic…', press Backspace (Leave unsorted). The utility model's answer for that batch then includes a topic for it. End the review.
- **Effect:** The memory shows 'Suggested: …' with Accept / Leave unsorted again although the user just declined that, and 'Accept all (n)' counts it and files it.
- **Cause:** sortMemories filters leftUnsorted only when it starts. When a batch answers it merges every placement into memorySorted without checking the list again. leaveUnsorted had already removed the (then missing) placement, and _keepSorted drops only memories that are no longer in Unsorted, so this one stays.
- **Caveat:** The window is only while the utility call for that memory's batch is in flight; Accept all still needs a click, and the filing can be undone by removing the topic.
- **Suggested fix:** When a batch answers, and in _keepSorted, skip ids in memoryList.leftUnsorted.

<a id="ga-049"></a>
#### GA-049 · Minor · R in a review applies Gaia's original rewrite and ignores the user's edits on the revision card

- **Where:** `lib/features/gaia/companion/gaia_memory_review.dart:1218`, `lib/features/gaia/companion/gaia_controller.dart:2638`, `lib/features/gaia/companion/gaia_controller.dart:2645`, `lib/features/gaia/companion/gaia_controller.dart:2795`, `lib/features/gaia/companion/gaia_memory_card.dart:402`
- **When:** In a review with an Ask Gaia chat, edit the offered text on Gaia's open revision card, press Esc to return to the deck, then press R.
- **Effect:** The memory takes Gaia's wording as first offered, not the edited text on screen. The card is then recorded as applied with the original wording. Ctrl+Z restores the memory and the card as offered, so the edit has to be typed again.
- **Cause:** _applyRevision calls reviseMemory without text, so it falls back to revision.text. The card reports edits through editRevision into _revisionEdits, but only applyOpenRevision (the send keybind) reads that map.
- **Caveat:** Esc inside the revision card's own field does not return to the deck: only the composer's Esc does that (gaia_app.dart:7639-7648), and the deck's key handler ignores keys without primary focus (gaia_memory_review.dart:1331). The user gets back by clicking the deck page or pressing Esc in the composer; then R behaves as reported.
- **Suggested fix:** Use the text from _revisionEdits for R, falling back to the offer; keep the documented rule for chips.

<a id="ga-050"></a>
#### GA-050 · Minor · A memory Gaia proposes during a review can be inserted before cards already decided, shifting their results to the wrong cards

- **Where:** `lib/features/gaia/companion/gaia_memory_review.dart:256`, `lib/features/gaia/companion/gaia_memory_review.dart:264`, `lib/features/gaia/companion/gaia_memory_review.dart:213`, `lib/features/gaia/companion/gaia_memory_review.dart:441`, `lib/features/gaia/companion/gaia_controller.dart:11734`
- **When:** Inbox review with new memories and suggestions. Decide or skip some suggestions past the divider, press ← back to the divider or before it, and have an Ask Gaia chat propose a memory then (its reply can also arrive late, after going back).
- **Effect:** Results move up one place: the divider or a suggestion takes another card's 'Merged' / 'Skipped' label, a skipped suggestion can be asked again, a decided one reads 'Decided elsewhere', and Ctrl+Z puts the wrong card in front.
- **Cause:** outcomes and _Decision.index are keyed by position. addProposal inserts at the divider whenever index &lt;= divider, assuming nothing after it is decided, but back() moves index below the divider without clearing later outcomes. The insert shifts items and nothing re-keys outcomes or _decisions.
- **Caveat:** Needs going back across the divider plus a proposal at that moment, so rare. Stored memories are not harmed; undo still reverts the right data because each undo closure carries its own ids, only the card shown and the labels are wrong.
- **Suggested fix:** Insert only when no outcome or decision has an index at or past the divider; otherwise append.

<a id="ga-051"></a>
#### GA-051 · Minor · In the Unsorted review, filing a card with its + Topic chip marks it "Decided elsewhere", uncounted and not undoable

- **Where:** `lib/features/gaia/companion/gaia_memory_review.dart:1770`, `lib/features/gaia/companion/gaia_memory_review.dart:2006`, `lib/features/gaia/companion/gaia_memory_review.dart:2026`, `lib/features/gaia/companion/gaia_memory_review.dart:2039`, `lib/features/gaia/companion/gaia_memory_review.dart:331`, `lib/features/gaia/companion/gaia_memory_review.dart:1619`
- **When:** Unsorted > Review these. On a card, click the '+ Topic' chip (rather than the Choose… button) and pick a topic, or click an offered new-topic chip.
- **Effect:** The card changes to 'Decided elsewhere' although the user just decided it there. The end summary leaves it out, and Ctrl+Z undoes the previous card's decision instead of this one.
- **Cause:** _chips shows on Unsorted cards too, and its actions write directly (_editTopics or write()) without _review.decide. Once the memory has a topic, card() returns done with no outcome, which is labelled 'Decided elsewhere'. The T key and Choose… go through _choose, which does record a decision.
- **Caveat:** The filing itself is saved correctly; the card stays in front with a Next button.
- **Suggested fix:** On the unsorted deck, route + Topic to _choose and record the offered-topic chip as filed.

<a id="ga-052"></a>
#### GA-052 · Minor · Esc while a card's source chat is showing ends the whole review instead of closing that chat

- **Where:** `lib/features/gaia/companion/gaia_memory_review.dart:1027`, `lib/features/gaia/companion/gaia_memory_review.dart:1514`, `lib/features/gaia/companion/gaia_memory_review.dart:1535`, `lib/features/gaia/companion/gaia_controller.dart:2943`
- **When:** In a review, click a card's 'from &lt;chat>' line so its source chat opens, then press Esc with the keys on the deck.
- **Effect:** The review closes and returns to the list, losing the place in the deck, the summary and the undo history. With an Ask Gaia chat in the same spot, Esc closes only the chat.
- **Cause:** _onKey's Esc branch checks only _controller.asking. While a source chat shows, asking is null and showingSource is set, so it calls endReview. The key hint also uses asking alone, so it does say 'Esc stop'.
- **Caveat:** Decisions already made are kept; what is lost is the place in the deck, the summary and the undo history. The key hint does honestly say "Esc stop".
- **Suggested fix:** On Esc, if showingSource is set, clear review.sourceOf and close the chat first; make the hint match.

<a id="ga-053"></a>
#### GA-053 · Minor · Switching to another window while naming a topic saves the half-typed name

- **Where:** `lib/features/gaia/companion/settings/gaia_memories_tab.dart:1526`, `lib/features/gaia/companion/settings/gaia_memories_tab.dart:1023`, `lib/features/gaia/companion/settings/gaia_memories_tab.dart:670`, `lib/features/gaia/companion/settings/gaia_memories_tab.dart:984`
- **When:** Memories tab > + Topic (or Rename / F2). Type part of a name, then Alt+Tab to another app, for example to copy the rest.
- **Effect:** A topic with the partial name is created, or the topic is renamed to it. For a project's topic the project is renamed too. Coming back, the field is gone.
- **Cause:** _NameField commits on any loss of focus. When the window loses OS focus, Flutter's View moves focus to the root scope, so hasFocus turns false and _finish(text) runs the same path as a click away.
- **Caveat:** Windows sending the focus event is supported by GAIA_SETTINGS_HLD.md. Whether a project is renamed the same way was not traced. Recoverable by renaming again.
- **Suggested fix:** Ignore the focus loss when the view itself lost focus, and commit only when focus moves within the window.

### Routines

<a id="ga-054"></a>
#### GA-054 · Major · Abort pressed between items, or a run resumed while Gaia is aborted, doesn't end the run: each remaining item is marked failed without being tried

- **Where:** `lib/features/gaia/companion/gaia_controller.dart:12393`, `lib/features/gaia/companion/gaia_controller.dart:9686`, `lib/features/gaia/companion/gaia_controller.dart:10128`, `lib/features/gaia/companion/gaia_controller.dart:7969`, `lib/features/gaia/companion/gaia_routine_runner.dart:473`, `lib/features/gaia/companion/gaia_routine_runner.dart:486`, `lib/features/gaia/companion/gaia_routine_runner.dart:334`, `lib/features/gaia/companion/gaia_routines.dart:917`
- **When:** Run a routine with several links and press Abort when no item reply is streaming: in the 2 s gap between items, while plan usage or materials are read, or while an item's send is still starting. Or press Resume run, Retry, or a handoff's Resume in the side panel while Gaia is still aborted. A similar burn can happen if Gaia is draining for an update while another chat is still running.
- **Effect:** One after another the untried links turn to 'failed: ended without reporting', the run finishes as done and its summary says so. Each link then needs its own Retry. During an attended handoff, Abort leaves the run live and waiting.
- **Cause:** _abort never tells routineRunner anything; the runner ends a run only when an item's turn comes back with status aborted. With no streaming reply there is no such status. The loop starts the next item, send() refuses it at the aborted/draining check (or undoes it at line 10128) and returns, so _sendItem returns null. _turn treats null as an ordinary end: gate.result with no outcome is failed 'ended without reporting'. Nothing sets _endAfter or _pauseAfter, so the loop goes on to the next item.
- **Caveat:** The window during a normal run is narrow (gap, usage/material reads, send start-up); Resume while aborted and an open handoff are the easier triggers. During a streaming item Abort does end the run. The drain variant needs another chat still running.
- **Suggested fix:** End the run from _abort whatever it is doing, refuse start/resume/retry while aborted or draining, and treat a null result from sendItem as 'not started': put the item back to waiting and pause.

<a id="ga-055"></a>
#### GA-055 · Minor · 'I submitted it' clicked while Gaia is aborted marks the item submitted but files no Jobs tracker entry, and can't be repeated

- **Where:** `lib/features/gaia/companion/gaia_controller.dart:6955`, `lib/features/gaia/companion/gaia_controller.dart:6957`, `lib/features/gaia/companion/gaia_controller.dart:6913`, `lib/features/gaia/host/gaia_host.dart:1676`, `lib/features/gaia/companion/gaia_routine_runner.dart:598`
- **When:** A run leaves an item ready to submit and Gaia is aborted. Submit the form yourself, then click 'I submitted it' in the side panel before rearming.
- **Effect:** A toast says 'Not added to the Jobs tracker: Gaia is aborted.' The item now counts as submitted and its button is gone, so after rearming the entry must be typed in by hand. Any other failure of the write ends the same way.
- **Cause:** markRoutineSubmitted first saves the item as submitted through submittedByYou, then calls _routineJob. The host refuses routineJob while aborted, and _routineJob only shows a toast. submittedByYou accepts only ready items, so a second try does nothing.
- **Suggested fix:** Write the tracker entry before marking the item submitted, or put the item back to ready when the write fails.

<a id="ga-056"></a>
#### GA-056 · Minor · The Google account set for one run on the launch card is lost after a restart, so the remaining items use the routine's own account

- **Where:** `lib/features/gaia/companion/gaia_controller.dart:7859`, `lib/features/gaia/companion/gaia_controller.dart:7873`, `lib/features/gaia/companion/gaia_controller.dart:7445`, `lib/features/gaia/companion/gaia_controller.dart:7450`, `lib/features/gaia/companion/gaia_controller.dart:7307`, `lib/features/gaia/companion/gaia_routine_runner.dart:574`
- **When:** On the launch card change the Google account for this run and start it. Restart Voyager or Gaia mid-run, then press Resume run. Retrying an item of a finished run whose item chat is gone does the same.
- **Effect:** The remaining items' prompts name the routine's saved Google account, or none, so 'Sign in with Google' uses the wrong account on those applications or stops to ask. Nothing says the choice was dropped.
- **Cause:** startRoutine puts the edited account only on an in-memory copy of the routine given to routineRunner.start. The GaiaRoutineRun it builds doesn't hold it. After a restart loadRoutines adopts the run with the stored routine, and retryRoutineItem passes the stored routine too; gaiaItemPrompt reads routine.googleAccount.
- **Suggested fix:** Keep the run's Google account on GaiaRoutineRun and apply it when adopting or retrying.

<a id="ga-057"></a>
#### GA-057 · Minor · Deleting a routine whose run is unfinished leaves the run paused or running for good after a restart

- **Where:** `lib/features/gaia/companion/gaia_controller.dart:7445`, `lib/features/gaia/companion/gaia_controller.dart:7446`, `lib/features/gaia/companion/settings/gaia_routines_tab.dart:125`, `lib/features/gaia/companion/gaia_controller.dart:7308`
- **When:** Pause a run (or leave it running), delete its routine in the Routines tab, then restart Voyager.
- **Effect:** The Runs list shows 'A routine ... paused' or 'running' for good. The run can't be resumed or ended, its parked items refuse a note or Retry with 'Its routine is gone.', and no summary is ever posted.
- **Cause:** Delete has no check for a live run. At start-up loadRoutines looks the routine up among those not deleted and skips the run when it's missing, so the run is neither adopted, nor paused by gaiaRestartedRun, nor ended. Resume and End act only on routineRunner.run.
- **Suggested fix:** When the routine is gone, save the run as ended at start-up; or refuse to delete, or end the run, while one is unfinished.

<a id="ga-058"></a>
#### GA-058 · Minor · A new routine's setup interview can silently fail to start and is never offered again

- **Where:** `lib/features/gaia/companion/gaia_controller.dart:7472`, `lib/features/gaia/companion/gaia_controller.dart:7483`, `lib/features/gaia/companion/gaia_controller.dart:9686`, `lib/features/gaia/companion/gaia_controller.dart:9696`
- **When:** Add a routine in the settings panel while Gaia is aborted, or while it is closing for an update.
- **Effect:** The routine is saved and the editor closes as if all went well, but no interview chat opens and no reason is given. Later saves aren't new, so the interview is never offered again and answers.md is not filled in by it.
- **Cause:** saveRoutine sends the interview as a remote message. send() completes started with the reason and returns without a toast for remote sends. saveRoutine only opens the chat when the reason is null and drops it otherwise. It also lacks the catchError its sibling _sendRemote has, so if send throws, started never completes and the editor stays open.
- **Caveat:** Materials can still be filled in by hand, so the loss is the guided interview only.
- **Suggested fix:** Use _sendRemote, show the reason in a toast, and offer the interview again from the routine's row.

<a id="ga-059"></a>
#### GA-059 · Minor · A routine material that isn't UTF-8 is given to the agent as '(missing)' though the file is there

- **Where:** `lib/features/gaia/companion/gaia_controller.dart:8000`, `lib/features/gaia/companion/gaia_controller.dart:8001`, `lib/features/gaia/companion/gaia_controller.dart:7853`, `lib/features/gaia/companion/gaia_controller.dart:7027`
- **When:** Have profile.md or answers.md saved as UTF-16 or ANSI with accented characters, and start a run.
- **Effect:** The run starts normally, but each item is told the material is missing, so items come back as needing you. An unreadable answers.md also counts as empty when working out which questions are unanswered.
- **Cause:** startRoutine only checks that the files exist. _routineMaterials reads them with readAsString, which reports a decoding failure as a FileSystemException, and that catch returns '(missing)' for every such error without logging it.
- **Caveat:** Dart's behaviour here was checked by running it in a scratch script.
- **Suggested fix:** Try reading the materials in startRoutine and refuse with the file's name when one can't be read as text.

<a id="ga-060"></a>
#### GA-060 · Minor · Pausing or ending a run in the seconds after an item was reported submitted records it as 'Needs you' instead of submitted

- **Where:** `lib/features/gaia/companion/gaia_routine_runner.dart:183`, `lib/features/gaia/companion/gaia_routine_runner.dart:203`, `lib/features/gaia/companion/gaia_routine_runner.dart:474`, `lib/features/gaia/companion/gaia_routine_runner.dart:480`, `lib/features/gaia/companion/gaia_routines.dart:917`, `lib/features/gaia/companion/gaia_routine_runner.dart:502`, `lib/features/gaia/companion/gaia_routines.dart:118`
- **When:** A 'Submit when sure' routine. The agent calls report_outcome with submitted, then spends another call closing the tab (Ctrl+W) and ends its turn. During those seconds press Pause or End run (or Abort, or close Gaia).
- **Effect:** The item is parked as 'Needs you: stopped by you'. No Jobs tracker entry is filed, the summary says it wasn't submitted, and the link no longer counts as a duplicate. Its Retry can send the same application a second time.
- **Cause:** The gate stays set until sendItem returns. pause() and end() do gate.stopped ??= needsYou without checking gate.finished, as do the aborted and interrupted branches in _turn. GaiaRoutineGate.result returns stopped before outcome, so _turn writes needsYou and skips submittedItem. gaiaSubmittedUrls counts only items whose status is submitted, so the duplicate check passes on a retry.
- **Caveat:** Why this severity: it needs a stop inside a few-second window per item. A retry goes on in the same chat, where the agent has its own earlier submit in context, so a second application is possible rather than expected; the missing tracker entry and wrong status are certain.
- **Suggested fix:** Set gate.stopped only when !gate.finished in all four places.

<a id="ga-061"></a>
#### GA-061 · Minor · Pressing End run again while a run is finishing makes the next run end the moment it starts

- **Where:** `lib/features/gaia/companion/gaia_routine_runner.dart:206`, `lib/features/gaia/companion/gaia_routine_runner.dart:298`, `lib/features/gaia/companion/gaia_routine_runner.dart:215`, `lib/features/gaia/companion/gaia_routine_runner.dart:313`, `lib/features/gaia/companion/gaia_routine_runner.dart:134`, `lib/features/gaia/companion/gaia_routine_runner.dart:629`
- **When:** Press End run, then press it again while the run still shows as running (ending first reads plan usage, a network read if the last was over a minute ago). Or press End while the last item is done and that same final read is under way. Then start another run or Retry a finished one.
- **Effect:** The next run is ended at once as 'ended by you' with every item not run. The one after works. The sibling case: Pause pressed while a plan-line pause reads usage makes the next Resume pause again at once.
- **Cause:** With no gate and _looping true, end() sets _endAfter and waits for the loop. If the loop is already past its _endAfter check (in _endNow, _pauseNow or the done branch), it returns without clearing it. end() then calls _endNow, which either returns because run is null or ends the run, and neither clears _endAfter. start(), adopt() and retry() don't reset it, so the next _loop reads it on its first pass. _pauseAfter leaks the same way out of _pauseNow, which clears it before awaiting the usage read.
- **Caveat:** Why this severity: a second press while the item is still being stopped is harmless (the flag is consumed), and _routinePlan reuses a reading under a minute old, so the window is short unless a usage read is under way. The next run is lost once and has to be started again.
- **Suggested fix:** Clear _endAfter and _pauseAfter in start(), when retry reopens a run, and at the end of _endNow and _pauseNow.

<a id="ga-062"></a>
#### GA-062 · Minor · Opening the launch card again in the same chat keeps the previous card's Google account, links and imported tabs

- **Where:** `lib/features/gaia/companion/gaia_app.dart:8840`, `lib/features/gaia/companion/gaia_routine_card.dart:32`, `lib/features/gaia/companion/gaia_routine_card.dart:33`, `lib/features/gaia/companion/gaia_routine_card.dart:42`, `lib/features/gaia/companion/gaia_controller.dart:7518`, `lib/features/gaia/companion/gaia_controller.dart:7859`
- **When:** In an existing chat type /routine A, then /routine B without closing the card. Or start a run from an existing chat, let it finish, then type /routine B in the same chat.
- **Effect:** Card B shows A's Google account and the old links and tabs. Started as shown, B's items sign in with A's account and A's postings are run again (only submitted ones are marked as duplicates).
- **Cause:** openRoutineLaunch swaps controller.routineLaunch without passing through null. GaiaRoutineCard is built with no key, so its State is reused: _google is a late final filled from the first routine, and _links, _tabs, _mode and _error carry over. startRoutine treats an account that differs from B's as the user's override.
- **Caveat:** Why this severity: the stale links and account are visible and editable on the card before Start, links already submitted show as unticked duplicates, and the wrong account needs two routines with different accounts.
- **Suggested fix:** Key the card by routine id and launch, so each launch gets fresh state.

<a id="ga-063"></a>
#### GA-063 · Minor · Links and tabs on the launch card are lost when you look at another chat

- **Where:** `lib/features/gaia/companion/gaia_app.dart:8817`, `lib/features/gaia/companion/gaia_app.dart:8833`, `lib/features/gaia/companion/gaia_routine_card.dart:32`, `lib/features/gaia/companion/gaia_routine_card.dart:42`, `lib/features/gaia/companion/gaia_controller.dart:6825`
- **When:** Open /routine, paste links or import tabs, select another chat, then come back.
- **Effect:** The card is still there but empty: links, ticks, mode and account edits are gone, and the tabs have to be imported again.
- **Cause:** The card is shown only while routineLaunch.chatId equals currentChatId. Leaving the chat unmounts it and disposes the text controllers and _tabs, which live only in its State, while controller.routineLaunch survives and brings back a fresh card.
- **Suggested fix:** Keep the launch draft on the controller beside routineLaunch.

<a id="ga-064"></a>
#### GA-064 · Minor · An item parked for 'context too large' is likely to be parked again as soon as it is retried or resumed

- **Status:** hypothesis, needs a run to settle
- **Where:** `lib/features/gaia/companion/gaia_routine_runner.dart:352`, `lib/features/gaia/companion/gaia_routine_runner.dart:419`, `lib/features/gaia/companion/gaia_routine_runner.dart:271`, `lib/features/gaia/companion/gaia_routines.dart:954`, `lib/features/gaia/companion/gaia_controller.dart:10571`
- **When:** An item reaches its context ceiling and is parked. Press Retry, or Resume in an attended run.
- **Effect:** The item stops again with the same reason at its first context report, so Retry never gets anywhere. In an attended run it goes straight back to 'Your turn'.
- **Cause:** A retry or handoff goes on in the item's own chat, whose session still holds the oversized context. The new GaiaRoutineGate has the same contextCeiling, and context() parks on tokens >= ceiling.
- **Caveat:** Rare at default settings; most likely with a lowered budget or Haiku's 180k ceiling.
- **Suggested fix:** For this stop reason start the retry in a new item chat, with the notes and the posting.

<a id="ga-065"></a>
#### GA-065 · Minor · A new_questions value sent as text instead of a list would break the run's card and stop its summary

- **Status:** hypothesis, needs a run to settle
- **Where:** `lib/features/gaia/companion/gaia_routines.dart:1440`, `lib/features/gaia/companion/gaia_routines.dart:522`, `lib/features/gaia/companion/gaia_routines.dart:469`, `lib/features/gaia/companion/gaia_routine_card.dart:381`, `lib/features/gaia/companion/settings/gaia_routines_tab.dart:161`, `lib/features/gaia/companion/gaia_controller.dart:6998`
- **When:** The agent's report_outcome passes new_questions as a string, such as one question or a JSON-encoded array.
- **Effect:** The run card (once the run isn't running) and the Routines tab's list throw while building, and no summary is posted. The bad value is saved on the run, so it stays broken after a restart.
- **Cause:** report_outcome stores its arguments unchecked. gaiaRunQuestions and gaiaNoteQuestion cast with 'as List?', which throws a TypeError on a String. _postRunSummary calls gaiaRunQuestions first, in an unawaited future.
- **Caveat:** A wrongly typed 'fields' is already refused by the submit check (gaia_routines.dart:319).
- **Suggested fix:** Check or coerce new_questions and fields to lists when the report is recorded, and read them with 'is List'.

<a id="ga-066"></a>
#### GA-066 · Minor · A link with a non-UTF-8 percent code in its query (caf%E9) breaks the launch card, and one in the Jobs tracker turns off the tracker's duplicate check

- **Where:** `lib/features/gaia/companion/gaia_routines.dart:75`, `lib/features/gaia/companion/gaia_routine_card.dart:193`, `lib/features/gaia/companion/gaia_controller.dart:6885`, `lib/features/gaia/companion/gaia_controller.dart:6887`
- **When:** Paste a link whose query has a Latin-1 escape, for example ?q=caf%E9&id=1. Or have such a link on any Jobs tracker entry.
- **Effect:** Pasted: the card's build throws, so it shows an error instead of the form. In the tracker: tracked links aren't loaded, so jobs already applied to aren't marked as duplicates, with only a debug log line.
- **Cause:** gaiaNormalizeUrl guards parsing with Uri.tryParse but then reads uri.queryParametersAll, which decodes as UTF-8 and throws a FormatException. _launch calls it through gaiaDuplicateUrls in build. loadJobTracker's catch-all abandons trackedUrls.
- **Caveat:** Only the query matters: caf%E9 in the path parses fine. Stages and seasons are assigned first, so they still load. Such links are uncommon.
- **Suggested fix:** Catch the decode error in gaiaNormalizeUrl and compare the raw query instead.

<a id="ga-067"></a>
#### GA-067 · Minor · Saving a new routine shows 'Another routine has that name' while it saves, and leaves Save blocked if the write fails

- **Where:** `lib/features/gaia/companion/gaia_controller.dart:7462`, `lib/features/gaia/companion/gaia_controller.dart:7468`, `lib/features/gaia/companion/settings/gaia_routines_tab.dart:401`, `lib/features/gaia/companion/settings/gaia_routines_tab.dart:38`
- **When:** In the Routines tab fill in a new routine and press Save while the main app is disconnected or refuses the write.
- **Effect:** A toast says it couldn't be saved, but Save stays disabled with a wrong error until the routine is renamed or the list is read again. The same red error also shows during a normal save until the setup interview starts.
- **Cause:** saveRoutine adds the routine to the local list and notifies before awaiting putRoutine, and doesn't take it back on failure. The editor's _was is null, so its duplicate-name check matches the routine it just tried to save. A delete that fails also leaves the row gone until the next read.
- **Caveat:** A lost pipe connection doesn't trigger this, as the companion exits then (gaia_controller.dart:3050-3052). It needs the write itself to be refused, which is rare.
- **Suggested fix:** Update the local list after the write succeeds, or restore it on failure.

<a id="ga-068"></a>
#### GA-068 · Minor · A duplicate ticked to run anyway always stops at Submit, and the card doesn't say so

- **Where:** `lib/features/gaia/companion/gaia_routine_card.dart:93`, `lib/features/gaia/companion/gaia_routines.dart:1372`, `lib/features/gaia/companion/gaia_routines.dart:339`, `lib/features/gaia/companion/gaia_controller.dart:6857`
- **When:** With 'Submit when sure', paste a link already in the Jobs tracker or submitted in an earlier run, tick its Duplicate box and Start.
- **Effect:** The item runs through the whole form, then always stops as 'Ready' because the application 'was already submitted'. The card gives no hint of that, so the time and tokens go on an item the user must submit by hand.
- **Cause:** The tick only keeps the link in the list. The run item doesn't record the override, and routine_submit_check tests isDuplicate(itemUrl) against the same submitted and tracked links.
- **Caveat:** Applies only to 'Submit when sure' routines and to links already submitted or tracked. A duplicate within the pasted list isn't refused unless the first copy was submitted.
- **Suggested fix:** Record the override on the item and skip only its own-address check, or say on the card that it will stop at Submit.

<a id="ga-069"></a>
#### GA-069 · Minor · In the Routines tab, 'Answer these' forgets it is working when the pointer leaves the row, so a second click can open a second chat

- **Where:** `lib/features/gaia/companion/settings/gaia_routines_tab.dart:282`, `lib/features/gaia/companion/settings/gaia_routines_tab.dart:162`, `lib/features/gaia/companion/gaia_routine_panel.dart:467`, `lib/features/gaia/companion/gaia_routine_panel.dart:470`, `lib/features/gaia/companion/gaia_controller.dart:7048`
- **When:** Hover a run's row, click Answer these, move the pointer off while it says 'Checking the answer bank…', come back and click again.
- **Effect:** The button looks unused, a second identical questions chat can be made, and a message such as 'The answer bank answers them already.' is never seen.
- **Cause:** _Row builds its trailing widget only while hovered. Leaving disposes GaiaAnswerThese with its _busy and _error, while answerRoutineQuestions keeps running with no guard of its own.
- **Suggested fix:** Keep the trailing widget mounted and only hide it, or guard by run id in the controller.

<a id="ga-070"></a>
#### GA-070 · Cosmetic · A finished run reopened by Retry shows the time since its first start as its running time

- **Where:** `lib/features/gaia/companion/gaia_routine_panel.dart:98`, `lib/features/gaia/companion/gaia_routine_panel.dart:116`, `lib/features/gaia/companion/gaia_routine_runner.dart:575`
- **When:** Retry an item the day after its run finished, and look at the side panel.
- **Effect:** The panel says something like '9 of 10 · running · 1450 min'.
- **Cause:** The panel shows now minus startedAt while endedAt is null. retry() clears endedAt but keeps the original startedAt, so idle hours count.
- **Suggested fix:** Track active time, or hide the minutes on a reopened run.

### Computer control (os_ tools)

<a id="ga-071"></a>
#### GA-071 · Minor · Esc or Abort pressed while a click step is still looking its control up can be followed by that click

- **Where:** `lib/features/gaia/host/gaia_os_control.dart:4017`, `lib/features/gaia/host/gaia_os_control.dart:1594`, `lib/features/gaia/host/gaia_os_control.dart:1631`, `lib/features/gaia/host/gaia_os_control.dart:1643`, `lib/features/gaia/host/gaia_os_control.dart:2412`, `lib/features/gaia/host/gaia_os_control.dart:2877`, `lib/features/gaia/host/gaia_os_control.dart:4128`
- **When:** Ask mode: approve a named click on a control UI Automation has no pattern for, or a click on a web page's list option, and press Esc or Stop during the lookup. Or during any os_pick, stop while it is hit-testing the option it found. Each lookup is a cross-process call that may take up to 8 s.
- **Effect:** The click (or the option pick) lands after the user stopped Gaia. The result then says it stopped.
- **Cause:** stop() only sets _Active._stopped; something must call throwIfStopped before sending. _click checks only that the window is in front, and _send checks nothing. Paths with awaits and then no check: (a) _step: _inSelectList/_hiddenOption/_callDirect, then _waitForModifiers (which checks only while a modifier is held), _uncovered (its fast path has no check), then _click; _flashStep's check is skipped because flashed is already true. (b) _option: listItems, _onScreen (fast path has no check), _coverAt, _hiddenOption, then _click at 2877. (c) _pick's second round goes from _pickedAt/_shownOver straight to _click at 2412.
- **Caveat:** Clicking Stop in Gaia's own window normally puts Gaia in front, and _inFront (3388) then blocks the click, so the exposed routes are mainly Esc in the target window and the Abort hotkey. A direct call that gives no answer returns true at 3231-3237 and sends no click, so not every slow lookup leads to one. In Auto, _sessionTarget (1614) checks after _callDirect, leaving only the _uncovered part for a click, plus the os_pick paths.
- **Suggested fix:** Call active.throwIfStopped() in _click and _scroll just before the synchronous send (or in _send itself, leaving _releaseHeld's direct backend sends alone).

<a id="ga-072"></a>
#### GA-072 · Minor · os_pick's read-back accepts any value that contains the option's letters, so a pick of "Male" that didn't take over "Female" passes as done

- **Where:** `lib/features/gaia/host/gaia_os_control.dart:2593`
- **When:** A dropdown already holds "Female" (autofilled or a saved draft), os_pick asks for "Male", and the click on the option doesn't take. The same with "No" over "Not specified" or "None".
- **Effect:** The step reports success with no retry and no note, and the form keeps the wrong answer.
- **Cause:** After the click, held.toLowerCase().contains(option.toLowerCase()) returns at once. "female" contains "male". The retry and the "holds ... after picking twice" stop below it are never reached.
- **Caveat:** It doesn't apply to a box that was typed into, whose old text was replaced by the typed option.
- **Suggested fix:** Compare with the picked option's name first, and otherwise require the option at a word start, as gaiaOptionsWith does.

<a id="ga-073"></a>
#### GA-073 · Minor · os_pick picks a loosely matched option correctly, then picks it again and reports failure, because the read-back looks for the requested wording

- **Where:** `lib/features/gaia/host/gaia_os_control.dart:2593`, `lib/features/gaia/host/gaia_os_control.dart:2596`, `lib/features/gaia/host/gaia_os_control.dart:2603`, `lib/features/gaia/host/gaia_os_control.dart:5006`
- **When:** A native select or button dropdown lists "JavaScript" and os_pick asks for "JavaScript (Programming Language)"; or the field shows an undecoded entity such as "Bachelor&#039;s Degree" for "Bachelor's Degree".
- **Effect:** The right option is chosen, then the list is opened and picked again, and the step stops with "holds JavaScript after picking JavaScript (Programming Language) twice". Later steps of the same os_steps call are dropped.
- **Cause:** gaiaBestOption deliberately accepts names without the option's qualifier, without brackets, or with entities decoded. _pick then tests the raw held text for the raw requested option and never compares it with picked, the name it actually clicked. The loop runs out and throws.
- **Caveat:** The HTML-entity variant holds only if the field itself shows the undecoded text after the pick. BUG-496's live fixture pick passed, so that variant is conditional.
- **Already logged:** BUG-557 (fix incomplete outside chip boxes)
- **Suggested fix:** Accept held when it contains the picked option's name (state suffix removed), with entities decoded on both sides.

<a id="ga-074"></a>
#### GA-074 · Minor · When Windows can't open a file, link or Store app, os_open misses the failure, waits 10 s, and says it couldn't tell which window opened or returns one the app already had

- **Where:** `lib/features/gaia/host/gaia_os_control.dart:5733`, `lib/features/gaia/host/gaia_os_control.dart:5632`, `lib/features/gaia/host/gaia_os_control.dart:3690`, `lib/features/gaia/host/gaia_os_control.dart:3731`, `lib/features/gaia/host/gaia_os_control.dart:3747`
- **When:** os_open a file type or URL scheme with no handler, or have the user decline the UAC prompt of something opened through the shell, when GetLastError reads 0 after the call.
- **Effect:** No "Windows couldn't open" message. After 10 s the agent hears that it couldn't tell which window opened, or, if the expected app already has a window, that window is brought up and reported as the result.
- **Cause:** _shellOpen returns error: GetLastError() when ShellExecuteEx fails. launch() treats error 0 as success, giving pid 0. _launch then polls until its limit and returns any existing window that ours() accepts.
- **Caveat:** Not only possible: by that test, the first lookup makes it the normal result for a failed shell open. A path that doesn't exist is refused earlier (900), so it takes a missing handler, a declined UAC prompt or a similar failure.
- **Suggested fix:** Return -1 when GetLastError is 0, as _createProcess does.

<a id="ga-075"></a>
#### GA-075 · Minor · os_open always fails on a web address ending in .exe, and suggests administrator rights as the reason

- **Where:** `lib/features/gaia/host/gaia_os_control.dart:5618`, `lib/features/gaia/host/gaia_os_control.dart:5626`, `lib/features/gaia/host/gaia_os_control.dart:980`, `lib/features/gaia/host/gaia_os_control.dart:890`
- **When:** os_open with a URL such as https://example.com/setup.exe.
- **Effect:** "Windows wouldn't start https://... If it needs administrator rights, Gaia never opens anything as administrator", though nothing needed them; the browser never opens.
- **Cause:** _openStep passes the URL through as file. launch() decides by file.endsWith('.exe') alone, so the URL goes to CreateProcess as a path and fails. _openerOf has the same order: it tests .exe before testing for a URL, so it takes "setup" for the app and never looks up the browser.
- **Suggested fix:** Test _isUrl first in both places. If such links should be refused, say so plainly.

<a id="ga-076"></a>
#### GA-076 · Minor · os_open can't open an app by name when two Start menu entries have exactly that name, and its advice can't be followed

- **Where:** `lib/features/gaia/host/gaia_os_control.dart:922`, `lib/features/gaia/host/gaia_os_control.dart:939`
- **When:** Two Start entries with the same name and different IDs, such as a per-user and an all-users install, then os_open with that name.
- **Effect:** The refusal reads '2 apps match "X": "X", "X". Pass the one you mean.', which can't be done by name; the agent has to find a full path another way.
- **Cause:** found holds both exact matches, and the message lists only app.name, with nothing to tell them apart and no ID the tool would accept.
- **Suggested fix:** Take the first when the targets are the same, and otherwise list each one's target path.

<a id="ga-077"></a>
#### GA-077 · Minor · Waiting for a dialog's text to go ends in "That window didn't answer in time" when the dialog closes

- **Where:** `lib/features/gaia/host/gaia_os_reads.dart:315`, `lib/features/gaia/host/gaia_os_reads.dart:325`, `lib/features/gaia/host/gaia_os_reads.dart:273`, `lib/features/gaia/host/gaia_window_context.dart:1835`
- **When:** os_read_screen with gone (or until) while the window being read is a dialog or progress window that closes when it finishes.
- **Effect:** The wait that just succeeded is reported as a stuck window, with advice to try again shortly.
- **Cause:** _waitUntil keeps the window it started with. Once that window is destroyed, gaiaScanWindow's elementFromHandle fails and it returns null, and shows() turns every null into the _stuck message. It never checks whether the window still exists, though _describe is available.
- **Caveat:** Even if the wait itself were satisfied, the read that follows it (264-273) would give the same message for a closed window, so a fix has to cover both.
- **Suggested fix:** On a null scan, check _describe(window.hwnd): if it is gone, answer that the window closed, which satisfies gone.

<a id="ga-078"></a>
#### GA-078 · Minor · In Auto, when a file dialog Gaia finishes closes behind the window the user is working in, Gaia is left pinned to the closed dialog

- **Where:** `lib/features/gaia/host/gaia_os_control.dart:544`, `lib/features/gaia/host/gaia_os_control.dart:629`, `lib/features/gaia/host/gaia_os_control.dart:3069`, `lib/features/gaia/host/gaia_os_control.dart:1552`, `lib/features/gaia/host/gaia_os_control.dart:469`
- **When:** Auto chat pinned to a browser's file dialog; the user is working in another window when os_upload runs, or any adopted dialog is closed by a direct call. More steps follow.
- **Effect:** The upload succeeds, but the next step stops with "The window closed.", or the next call is refused until the agent uses os_focus.
- **Cause:** os_upload counts as a direct step, so it doesn't need the front. When the dialog closes, _look re-pins only on a change of the window in front, and the user's own window stays there. _adoptBehind looks only for new windows, and the dialog's owner is not new. The pin therefore stays on the closed dialog.
- **Caveat:** The refusal of the next call is at 469-476, and a direct step in the same call stops at 1549. os_upload also returns at 1553 before _watchApp (1577), so the known set is the one from the step that opened the dialog. Its automatic read_after fails too and is left out silently (gaia_chat_tools.dart _withRead).
- **Suggested fix:** Remember the owner when a dialog is adopted, and go back to it when the dialog closes after a Gaia step.

### Window context, captures and images

<a id="ga-079"></a>
#### GA-079 · Major · With a site on the 'Never read' list, a summon or the selection hotkey still reads and attaches it when the browser's address couldn't be read in time

- **Where:** `lib/features/gaia/host/gaia_host.dart:738`, `lib/features/gaia/host/gaia_host.dart:739`, `lib/features/gaia/host/gaia_host.dart:919`, `lib/features/gaia/host/gaia_host.dart:921`, `lib/features/gaia/host/gaia_host.dart:800`, `lib/features/gaia/host/gaia_os_reads.dart:198`, `lib/features/gaia/host/gaia_window_context.dart:3223`, `lib/features/gaia/host/gaia_window_context.dart:3234`, `lib/features/gaia/host/gaia_window_context.dart:3235`
- **When:** Put a site such as rbc.com on the Never read list, be on it in a browser, and summon Gaia or press E (Ctrl+Alt+Q) when the address read returns null: UI Automation takes over 250 ms (a cold accessibility tree, a busy browser), or an earlier read is still stuck so _uiaReading is true.
- **Effect:** The excluded page's window title is attached to the draft as context, and with E its selected text is copied and quoted into the chat. GAIA_HLD.md says 'never from an excluded app or site' and 'An excluded window sends neither context nor selection'.
- **Cause:** gaiaReadUia answers (url: null, selection: null) on timeout or while busy. gaiaContextExcluded with a null url can only match by app or exe, so excluded(uia.url) is false. _readSelection then falls through to _copySelection (a synthetic Ctrl+C, the normal path in Chrome, which the HLD notes exposes no TextPattern), and _sendContext sends the app and title. No branch treats 'browser, address unknown, a site is excluded' as a refusal.
- **Caveat:** How often the time limit is missed is unmeasured. The chip and the quote do show in the draft and can be removed before sending. On a plain summon only the app and title are attached. A null address also happens without a timeout, whenever no address bar is found outside the page.
- **Suggested fix:** In _readSelection and _sendContext, when the window is a browser, its url is null and any exclusion has a dot, send null as for an excluded window.

<a id="ga-080"></a>
#### GA-080 · Major · Entries on the 'Never read' list silently never match when typed as a full URL, with www., or as an exe name ending in .exe

- **Where:** `lib/features/gaia/host/gaia_window_context.dart:665`, `lib/features/gaia/host/gaia_window_context.dart:675`, `lib/features/gaia/host/gaia_window_context.dart:676`, `lib/features/gaia/host/gaia_window_context.dart:117`, `lib/features/gaia/companion/settings/gaia_settings_tab.dart:103`, `lib/features/gaia/companion/settings/gaia_settings_tab.dart:113`, `lib/features/gaia/host/gaia_window_context.dart:673`, `lib/features/gaia/companion/settings/gaia_settings_tab.dart:115`
- **When:** In Gaia settings, Context, Never read, enter 'https://rbc.com/' (pasted from the address bar), 'rbc.com/login', or 'notepad.exe'. For 'www.rbc.com', be on a page whose address Chrome shows as rbc.com.
- **Effect:** The user believes the app or site is excluded, but Gaia keeps describing it, quoting selections from it and letting the os_* tools read and act on it. Nothing says the entry has no effect.
- **Cause:** The settings field saves each trimmed line as it is. gaiaContextExcluded compares the raw lower-cased entry with the exe name, which _describeWindow stores without .exe; with the app description; and with the bare host parsed from the address. A scheme, path or .exe suffix can never equal any of those, and host.endsWith('.www.rbc.com') is false for rbc.com.
- **Caveat:** The settings note does give 'a site like rbc.com' as the form to use. An entry with a dot still makes browsers whose address can't be read be refused by os_* and /this, but not ones whose address is read. The www. case depends on Chrome's displayed address and wasn't run.
- **Suggested fix:** Normalise each entry when matching: strip .exe, and for one with a scheme, slash or leading www. compare its parsed host.

<a id="ga-081"></a>
#### GA-081 · Minor · A blur drawn over a redaction brings the hidden content back, blurred

- **Where:** `lib/features/gaia/companion/gaia_image_render.dart:143`, `lib/features/gaia/companion/gaia_image_render.dart:158`, `lib/features/gaia/companion/gaia_image_render.dart:161`
- **When:** In the image editor, redact an area, then drag a Blur box that overlaps it, and send.
- **Effect:** The black box is replaced, where they overlap, by a blurred copy of the original pixels, so redacted content is sent legibly if it is large enough. Pen marks, arrows and highlights under a blur vanish the same way.
- **Cause:** gaiaPaintMarks paints marks in the order drawn. The blur case draws the untouched original image through a blur filter, clipped to its box, over everything painted so far, rather than blurring what is on the canvas. gaiaRenderPng uses the same function for the image that is sent.
- **Suggested fix:** Paint redactions after all other marks, or all blurs first.

<a id="ga-082"></a>
#### GA-082 · Minor · A selection copied by Ctrl+C that arrives late replaces the user's clipboard, which is never put back

- **Status:** hypothesis, needs a run to settle
- **Where:** `lib/features/gaia/host/gaia_selection.dart:33`, `lib/features/gaia/host/gaia_selection.dart:37`, `lib/features/gaia/host/gaia_selection.dart:39`, `lib/features/gaia/host/gaia_selection.dart:175`
- **When:** Press E in an app where UI Automation gives no selection and that takes over 500 ms to handle Ctrl+C (a large selection, or a busy app). Or the app still holds the clipboard open about 30 ms after its first change, for longer than the retries.
- **Effect:** What the user had copied is lost, replaced by the selection, and Gaia quotes nothing.
- **Cause:** gaiaCopySelection saves the clipboard, sends Ctrl+C and polls the sequence number for 500 ms. If it is unchanged it returns null and drops the saved copy, but the keystroke is still queued in the app and changes the clipboard afterwards. In the second case the sequence number already moved at EmptyClipboard; after 30 ms _readText and gaiaRestoreClipboard each retry opening for about 50 ms, and a failed restore only prints a debug line.
- **Caveat:** The restore's retries are 5 x 10 ms (lines 205-211).
- **Suggested fix:** Keep watching for the late change for a few seconds and restore then; retry a failed restore.

<a id="ga-083"></a>
#### GA-083 · Minor · An error while reading the address or selection is not caught, so the selection hotkey does nothing and pick-up mode's pill stays up

- **Where:** `lib/features/gaia/host/gaia_window_context.dart:3240`, `lib/features/gaia/host/gaia_window_context.dart:3249`, `lib/features/gaia/host/gaia_window_context.dart:3322`, `lib/features/gaia/host/gaia_window_context.dart:3573`, `lib/features/gaia/host/gaia_window_context.dart:1065`, `lib/features/gaia/host/gaia_host.dart:738`, `lib/features/gaia/host/gaia_host.dart:896`, `lib/features/gaia/host/gaia_host.dart:918`
- **When:** Summon Gaia, or press E or F, as the browser tab, window or focused control being read goes away, so a UI Automation property getter fails.
- **Effect:** On a summon no context is sent, so the companion keeps the previous summon's window and selection. On E nothing happens. On the second F the host has disarmed pick-up but the companion is never told, so Gaia stays hidden behind the 'selecting' pill until its button is clicked.
- **Cause:** _readUia has a finally but no catch. The win32 package's getters (currentIsPassword at 3322, the array length at 3573) throw WindowsException on a failed call. gaiaReadUia catches only TimeoutException, so it rethrows into _sendContext or _readSelection, which have no try either; the later _sendOrLaunch calls never run.
- **Caveat:** The pill's button isn't the only way out: F twice more re-arms and reads again. _inDocument's currentControlType (3505) is a third throwing getter.
- **Suggested fix:** Catch WindowsException in _readUia and return nulls, as gaiaReadAddress does.

<a id="ga-084"></a>
#### GA-084 · Minor · Importing open tabs that takes over a minute returns nothing, while the abandoned read goes on switching the user's browser tabs

- **Where:** `lib/features/gaia/host/gaia_window_context.dart:3356`, `lib/features/gaia/host/gaia_window_context.dart:3360`, `lib/features/gaia/host/gaia_window_context.dart:3364`, `lib/features/gaia/host/gaia_window_context.dart:3452`, `lib/features/gaia/host/gaia_window_context.dart:3456`
- **When:** A routine's launch card, Import open tabs, with enough tabs in one window to pass a minute. Each takes at least 100 ms, and a full second when its address equals the last one shown or doesn't change.
- **Effect:** The card lists no tabs from that window, with no message, though many were read. The browser keeps flipping through tabs. Importing again starts a second reader that fights the first, and the tab each puts back may be wrong.
- **Cause:** The timeout yields an empty list but does not stop Isolate.run. The finally then removes hwnd from _screenWorking although the isolate is still running, so the guard no longer blocks another read or an os_* read of that window. Addresses gathered so far are only returned at the end.
- **Caveat:** If no other window gave tabs the card does show a message, the misleading 'No open tabs found.' (gaia_routine_card.dart:227); only with tabs from other windows is the omission silent.
- **Suggested fix:** Release the guard when the isolate completes, give the worker its own deadline, and return what it has after reselecting the first tab.

<a id="ga-085"></a>
#### GA-085 · Minor · Import open tabs may also select tabs inside the web page showing, not only the browser's own tabs

- **Status:** hypothesis, needs a run to settle
- **Where:** `lib/features/gaia/host/gaia_window_context.dart:3393`, `lib/features/gaia/host/gaia_window_context.dart:3409`, `lib/features/gaia/host/gaia_window_context.dart:3418`, `lib/features/gaia/host/gaia_window_context.dart:3452`
- **When:** Import open tabs while a browser window shows a page with ARIA tabs (role=tab), such as a job posting split into tabs.
- **Effect:** The page's own tabs are switched and left changed, and each adds about a second to the import.
- **Cause:** findAll asks for every TabItem under the window with TreeScope_Descendants. Chromium exposes a page's role=tab elements as TabItem too. Nothing leaves out those inside a Document, so each gets SelectionItem.select(). The address does not change, so the loop waits the full second and skips it.
- **Suggested fix:** Skip TabItems for which _inDocument is true.

<a id="ga-086"></a>
#### GA-086 · Minor · Opening an image that is still uploading shows it cropped to a square, captioned 1 × 1, and copies or saves it as a mislabelled JPEG

- **Where:** `lib/features/gaia/companion/gaia_lightbox.dart:72`, `lib/features/gaia/companion/gaia_lightbox.dart:87`, `lib/features/gaia/companion/gaia_lightbox.dart:100`, `lib/features/gaia/companion/gaia_lightbox.dart:225`, `lib/features/gaia/companion/gaia_lightbox.dart:239`, `lib/features/gaia/companion/gaia_controller.dart:9856`
- **When:** Send a message with an image and click its thumbnail while it is still uploading.
- **Effect:** The lightbox shows a square crop of the picture and '1 × 1' until it is closed, even after the upload ends. Copy puts PNG, BMP or WebP bytes on the clipboard as JPEG, and Save suggests a .jpg name for them.
- **Cause:** The message shown during upload has GaiaImagePart with width 0 and height 0. _ChatPicture.size clamps those to 1 by 1, so the frame is square and BoxFit.cover crops. The open lightbox keeps that part. Draft files are named .img, so MediaImageFormat.fromPath is null, and _copy and _save fall back to JPEG.
- **Caveat:** The wrong copy and save format lasts only during the upload. The square crop and caption persist until the lightbox closes.
- **Suggested fix:** Take the size from the decoded image when it is 0, and sniff the format as gaia_app.dart does.

<a id="ga-087"></a>
#### GA-087 · Minor · In a chat with many images, the lightbox's filmstrip never scrolls to the picture showing

- **Where:** `lib/features/gaia/companion/gaia_lightbox.dart:525`, `lib/features/gaia/companion/gaia_lightbox.dart:531`, `lib/features/gaia/companion/gaia_lightbox.dart:184`, `lib/features/gaia/companion/gaia_app.dart:4137`
- **When:** Open a recent image in a chat with more images than fit across the window (66 px each), or step past the last visible thumbnail with the arrows.
- **Effect:** The strip stays on the chat's oldest pictures and the outlined current one is out of sight. With a plain mouse wheel or a mouse drag the strip does not move, so later thumbnails can't easily be reached.
- **Cause:** The strip is a horizontal SingleChildScrollView with no controller. Neither opening nor _go scrolls to the picked thumbnail. Flutter's default desktop behaviour scrolls a horizontal view only with Shift and the wheel or a trackpad, and does not drag with a mouse.
- **Suggested fix:** Give the strip a controller and call Scrollable.ensureVisible on the picked thumbnail on open and in _go.

<a id="ga-088"></a>
#### GA-088 · Minor · Opening the lightbox decodes every image in the chat at full size at once

- **Where:** `lib/features/gaia/companion/gaia_lightbox.dart:77`, `lib/features/gaia/companion/gaia_lightbox.dart:85`, `lib/features/gaia/companion/gaia_lightbox.dart:536`, `lib/features/gaia/companion/gaia_lightbox.dart:613`, `lib/features/gaia/companion/gaia_app.dart:4138`
- **When:** Click any image in a chat holding dozens of screenshots.
- **Effect:** A burst of file reads and decodes, and high memory use for as long as the lightbox is open: a 2048 × 1280 image is about 10 MB decoded, so 40 of them are about 400 MB, for thumbnails of 60 × 42.
- **Cause:** The filmstrip builds all its thumbnails eagerly in a Row. Each one lays the picture out at its full size inside a FittedBox and uses the full-size MediaAssetImage provider with no ResizeImage. Mounted images are held live whatever the image cache's limit.
- **Suggested fix:** Give filmstrip thumbnails a ResizeImage provider and build them lazily.

<a id="ga-089"></a>
#### GA-089 · Minor · The annotation editor spins forever on an image it can't decode

- **Where:** `lib/features/gaia/companion/gaia_image_editor.dart:103`, `lib/features/gaia/companion/gaia_image_editor.dart:360`, `lib/features/gaia/companion/gaia_controller.dart:409`
- **When:** Attach a damaged file named .png, .jpg or .webp, which joins the draft with a broken-image thumbnail, and click it. The same happens if the draft's file has gone.
- **Effect:** The editor shows its spinner with no message. Cancel still closes it.
- **Cause:** initState calls gaiaDecodeImage(...).then(...) with no error handler, so a decode or read failure goes unhandled, _image stays null and build keeps showing GaiaSpinner.
- **Suggested fix:** On an error, close the editor or show that the image can't be opened.

<a id="ga-090"></a>
#### GA-090 · Cosmetic · Zooming the lightbox out with the button or - key after panning leaves the picture off to one side

- **Where:** `lib/features/gaia/companion/gaia_lightbox.dart:167`, `lib/features/gaia/companion/gaia_lightbox.dart:176`, `lib/features/gaia/companion/gaia_lightbox.dart:450`
- **When:** Zoom in several steps, drag to a corner, then press - or Zoom out repeatedly.
- **Effect:** The picture drifts off centre with empty space on one side, and jumps back to the middle only at 100%.
- **Cause:** _zoomBy scales about the viewer's centre and writes the matrix straight to the TransformationController. InteractiveViewer applies its boundary only to its own gestures, so nothing pulls the view back inside. From the corner at 8x, one step out already shows a sixth of the viewer beyond the picture's area.
- **Suggested fix:** Clamp the target's translation to 0 and viewport × (1 - scale) before animating.

### Phone page, remote and sync

<a id="ga-091"></a>
#### GA-091 · Major · After a desktop crash mid-reply with a permission or proposal card open, the phone's chat sends every typed message as a rejection of the dead card, and the text is lost

- **Where:** `lib/features/gaia/page/gaia_remote_chat.dart:325`, `lib/features/gaia/page/gaia_remote_chat.dart:229`, `lib/features/gaia/remote/gaia_beacon_service.dart:652`, `lib/features/gaia/remote/gaia_beacon_service.dart:659`, `lib/features/gaia/remote/gaia_beacon_service.dart:184`, `lib/features/gaia/companion/gaia_controller.dart:11561`, `lib/features/gaia/companion/gaia_controller.dart:2159`
- **When:** Phone watches a reply that is waiting on a permission or proposal card. The desktop's Voyager is killed (crash, power loss, forced restart), or its delete of gaia_live times out (2 s) on quit. Desktop comes back and marks the reply interrupted; the user opens the chat on the phone and types a message.
- **Effect:** The composer reads 'Why not? (sends Deny)' with no card in sight. The typed message is sent as a rejection of the dead card: it settles as done, no reply starts, and the text is gone. It repeats for every message in that chat until a new run started elsewhere rewrites and deletes the live document.
- **Cause:** gaia_live/{chatId} is deleted only by _endLive/_stop, and only for chats in the in-memory _live map. After a crash that map is empty, so nothing deletes the old document. On the phone _LiveReply is hidden once the reply has a non-streaming status, but openCard is read first from live.cards with no such check. _submit then sends type 'answer' with decision reject; on the desktop rejectCard's cards.decide returns false for the dead permission and nothing is thrown, so the command settles as done.
- **Caveat:** The transcript does draw the dead card with its buttons when the reply was saved with it and is the last message (gaia_remote_chat.dart:516, 1000). It is out of sight only if the card never reached the phone's copy or later messages follow.
- **Suggested fix:** Ignore live when its messageId is a finished message or no online beacon runs the chat; have the beacon delete its own leftover gaia_live documents on start.

<a id="ga-092"></a>
#### GA-092 · Major · On a phone with no signal, Send clears the composer and shows nothing until the connection returns

- **Where:** `lib/features/gaia/page/gaia_remote_chat.dart:234`, `lib/features/gaia/page/gaia_remote_chat.dart:170`, `lib/features/gaia/page/gaia_remote_chat.dart:193`, `lib/features/gaia/remote/gaia_remote_client.dart:76`
- **When:** Phone loses its connection while a desktop's last heartbeat is under 5 minutes old. Type a message in a chat and press Send.
- **Effect:** The text disappears with no bubble and no error. Users type it again, and both copies run when the phone reconnects within 10 minutes. After 10 minutes the desktop refuses it; if the chat was closed by then nobody is told.
- **Cause:** _submit clears the composer first. _send awaits client.send, which awaits Firestore's set(); that future completes only on server acknowledgement. The _Sent entry that draws the 'Sending to…' bubble is added after the await, so nothing is shown while offline, and catch never fires.
- **Caveat:** Rests on Firestore's documented offline-write behaviour; not run.
- **Suggested fix:** Add the pending bubble before awaiting the write, or treat an unacknowledged write as offline.

<a id="ga-093"></a>
#### GA-093 · Major · 'Delete forever' on a chat leaves its summary, chapter titles, side-question quotes and draft text in the cloud and in local databases

- **Where:** `lib/features/trash/trash_kinds.dart:788`, `lib/features/trash/trash_kinds.dart:790`, `lib/features/trash/trash_kinds.dart:801`, `lib/features/trash/trash_kinds.dart:868`, `lib/features/trash/trash_service.dart:280`, `lib/features/gaia/host/gaia_chat_store.dart:879`, `lib/core/sync/firestore_document_mapper.dart:4393`, `lib/core/sync/firestore_document_mapper.dart:4579`
- **When:** Have a chat with a project summary, a pinned chapter, a side question with a quote, or an unsent draft. Delete it, then choose Delete forever or Empty trash.
- **Effect:** The trash says it is gone, but text from the conversation stays in Firestore for good, and in each device's database for the retention period.
- **Cause:** erase() blanks only the fields in TrashKind.wipe. Chats list only title (not summary), messages only parts and error (not chapter), side questions only question, answer and error (not quotes). Drafts have no TrashKind and are not in the chat's erasedWith; deleting a chat only tombstones its draft with the text kept.
- **Caveat:** A privacy failure, not a security hole: the data stays in the user's own account. 'For the retention period' is wrong for the erased rows: soft_delete_policy.dart:10-13 never expires an erased row, so that text stays on each device too; only the draft's tombstone follows the ordinary 30-day purge locally.
- **Suggested fix:** Add summary, chapter and quotes to the wipe lists, and erase the chat's draft with it.

<a id="ga-094"></a>
#### GA-094 · Minor · A card raised while the phone's signal was gone does not appear in the open chat once the phone reconnects

- **Where:** `lib/features/gaia/remote/gaia_beacon_service.dart:503`, `lib/features/gaia/remote/gaia_beacon_service.dart:514`, `lib/features/gaia/remote/gaia_beacon_service.dart:539`, `lib/features/gaia/remote/gaia_beacon_service.dart:547`
- **When:** Phone has a running chat open and loses signal for over 60 s, so its watch lapses. The run raises a permission or question card meanwhile, then waits. The phone reconnects with the chat still open and renews its watch.
- **Effect:** The push says Gaia is asking, but the open chat shows the old text and no card, so the tool call keeps waiting. Leaving the chat and opening it again brings the card.
- **Cause:** onMessage writes live text only if _isWatched, false once expiresAt has passed, so the card is not written. The lapsed watch document still exists, so its chat stays a key of _watched. On renewal _onWatchers builds `was` from those keys, finds the chat in it and skips the catch-up write. No further save arrives while the card waits.
- **Caveat:** Why this severity: needs over 60 s without signal with the page open and a card raised in that time, and leaving and reopening the chat recovers it. Tapping the push alone may not, since it renews the same document without deleting it.
- **Suggested fix:** Build `was` from chats whose watch had not expired, or drop expired entries in notifyLapsedWatchers.

<a id="ga-095"></a>
#### GA-095 · Minor · Two chat pages open on one phone take turns at the single watch document, so the visible chat's live reply freezes for up to 30 s at a time

- **Where:** `lib/features/gaia/remote/gaia_remote_client.dart:120`, `lib/features/gaia/remote/gaia_remote_client.dart:133`, `lib/features/gaia/page/gaia_remote_chat.dart:90`, `lib/features/gaia/page/gaia_remote_chat.dart:116`, `lib/app/voyager_app.dart:342`, `lib/features/gaia/remote/gaia_beacon_service.dart:502`
- **When:** Leave chat A open on the Gaia page, then open chat B from a push notification (pushed on the root navigator over it), or from Search's /gaia results. Watch B's reply stream.
- **Effect:** B's live text stops whenever A renews and starts again when B renews; cards in B can arrive late and push even though B is on screen. Closing B also deletes the document, so A gets no live text until its next renewal.
- **Cause:** Every GaiaRemoteChatPage starts its own 30 s timer writing gaia_watch/{deviceId}, one document per device holding one chatId, replaced whole. The page underneath is never told to stop. Each A renewal removes B from the beacon's _watched, and the dispose callback deletes the document whoever wrote it last.
- **Caveat:** Why this severity: the run and the final reply are unaffected, and live text and cards catch up at the visible page's next renewal, within 30 s.
- **Suggested fix:** Watch only while the page is the current, visible route, or key watch documents by device and chat.

<a id="ga-096"></a>
#### GA-096 · Minor · A message or button press sent to a desktop that has just died is never reported, and the message is lost if the app closes

- **Where:** `lib/features/gaia/remote/gaia_remote_client.dart:104`, `lib/features/gaia/page/gaia_remote_chat.dart:72`, `lib/features/gaia/page/gaia_status_tab.dart:95`, `lib/features/gaia/remote/gaia_beacon_service.dart:421`
- **When:** The desktop crashes or sleeps. Within 5 minutes the phone still shows it online: send a chat message, or press Abort or Sleep on the Status tab. Close the app, or wait more than 10 minutes for the desktop to come back.
- **Effect:** The bubble stays at 'Sending to…' and vanishes when the page closes; the prompt is later refused as too late with nothing following it. Abort and power buttons show no progress and no failure at all.
- **Cause:** Unsettled commands are followed only in memory: _sent belongs to the page state and sendAndSettle awaits firstWhere with no timeout. After an app restart nothing reads this phone's gaia_commands, so the text is never offered back and the rejected document is never deleted.
- **Caveat:** BUG-760 (qa/BUGS.md:7587) accepts the 5-minute window for crashes and sleep, so only the missing report and lost text count. While the page stays open the rejection does show.
- **Already logged:** BUG-760
- **Suggested fix:** Time out unclaimed commands on the phone, put the prompt back or in the chat's queue, and resume following pending commands at start.

<a id="ga-097"></a>
#### GA-097 · Minor · A command the desktop could not check or claim because of a network blip is not tried again until another command arrives

- **Where:** `lib/features/gaia/remote/gaia_beacon_service.dart:453`, `lib/features/gaia/remote/gaia_beacon_service.dart:473`, `lib/features/gaia/remote/gaia_beacon_service.dart:143`, `lib/features/gaia/remote/gaia_beacon_service.dart:365`
- **When:** A phone command reaches the desktop's listener, but the server read of gaia_revoked or the claim transaction fails (brief connection loss, unavailable, timeout).
- **Effect:** The phone stays on 'Sending to…' though the desktop is online. If the user sends again, the new snapshot re-delivers the old command too, so the prompt runs twice when both are under 10 minutes old.
- **Cause:** Both catch blocks only remove the id from _seen and return. The next attempt needs a new snapshot, but the query's result has not changed, so none is sent; there is no timer or retry.
- **Caveat:** A restart or sign-in also re-delivers it. How often the server read fails just after the listener delivered is not measured; expected to be rare.
- **Suggested fix:** Retry the command after a short delay while it is still fresh.

<a id="ga-098"></a>
#### GA-098 · Minor · Saving a queued prompt that was sent while its edit dialog was open brings it back as waiting

- **Where:** `lib/features/gaia/page/gaia_queue_tab.dart:203`, `lib/features/gaia/page/gaia_queue_tab.dart:75`, `lib/features/gaia/host/gaia_chat_store.dart:724`, `lib/core/sync/firestore_document_mapper.dart:4521`
- **When:** On the phone's Queue tab open Edit on a prompt of a chat with drain on. While the dialog is open the desktop sends that prompt and the change syncs. Press Save.
- **Effect:** The sent prompt is listed as queued again on the phone and stays there; Send next then says nothing is queued. The edit silently does nothing. A desktop that had not yet synced the sent mark can send the prompt a second time.
- **Cause:** _edit upserts item.copyWith(text: …) from the item captured when the row was built, whose consumedAt is null. That overwrites the local consumedAt and uploads null with a newer updatedAt. Desktops that knew it was sent keep their mark, but the phone and the cloud copy no longer have it.
- **Caveat:** The Delete button (line 155) writes from the captured item too, harmlessly. A second send needs a desktop that never saw the mark, which is rare.
- **Suggested fix:** Re-read the item before writing and stop if it is consumed or deleted, as changeQueued does.

<a id="ga-099"></a>
#### GA-099 · Minor · Pressing Deny on the phone sends the composer's draft as the reason but leaves the draft in the box

- **Where:** `lib/features/gaia/page/gaia_remote_chat.dart:364`, `lib/features/gaia/page/gaia_remote_chat.dart:229`, `lib/features/gaia/page/gaia_remote_chat.dart:346`
- **When:** On the phone, with text typed in the composer, tap Deny or Turn down on an open card.
- **Effect:** The draft, which may have been meant as the next message, goes to the agent as the reason and is still in the composer, so the next Send sends the same text again as a prompt.
- **Cause:** onReject passes _composer.text.trim() to _answer but never clears the composer. The two sibling paths, _submit and the single-select tap in onPick, both clear it.
- **Suggested fix:** Clear the composer when its text is sent as the reason, or send no reason from the button.

<a id="ga-100"></a>
#### GA-100 · Minor · On Windows, opening a Gaia result from Voyager's Search shows the phone's chat page, which tells the desktop to 'Pair this phone'

- **Where:** `lib/features/search/search_page.dart:1051`, `lib/features/gaia/page/gaia_remote_chat.dart:578`, `lib/features/gaia/page/gaia_providers.dart:268`
- **When:** On the desktop, signed in with Gaia running, type /gaia and a word in Search, then click a result.
- **Effect:** A read-only copy of the chat opens in the main window. In place of a composer it says to pair 'this phone' with this same computer on the Gaia page's Status tab, which the desktop Gaia page no longer has. The chat cannot be continued there.
- **Cause:** The result's onTap always pushes GaiaRemoteChatPage with no platform check. That page needs a paired device record for this deviceId, which a desktop never has, so it takes the not-paired branch.
- **Caveat:** Signed out it says 'Sign in to chat with Gaia from here.' instead. The transcript itself is readable.
- **Suggested fix:** On Windows call GaiaHost.instance.openChat(hit.chatId, btwId: hit.btwId).

<a id="ga-101"></a>
#### GA-101 · Minor · If the Windows power plan changes while beacon mode is on, the first plan's lid action is left at 'Do nothing'

- **Status:** hypothesis, needs a run to settle
- **Where:** `lib/features/gaia/remote/gaia_power.dart:120`, `lib/features/gaia/remote/gaia_power.dart:148`, `lib/features/gaia/remote/gaia_power.dart:189`, `lib/features/gaia/remote/gaia_power.dart:199`
- **When:** Turn beacon mode on, switch power plan (by hand or by a laptop maker's performance tool), then turn beacon mode off or quit Voyager.
- **Effect:** Closing the lid while plugged in no longer sleeps the laptop on the original plan, permanently. While the new plan is active, beacon mode does not hold the lid open, and the restore overwrites that plan's own lid setting.
- **Cause:** Reading, setting and restoring all use SCHEME_CURRENT, and only the old index is saved, not which plan it came from. The restore therefore writes to whichever plan is active then, and the saved value is cleared.
- **Suggested fix:** Save the active scheme's GUID with the lid value and restore to that GUID.

### Composer, markdown and search

<a id="ga-102"></a>
#### GA-102 · Minor · In Gaia's search, a mouse resting over the results takes the highlight from the keyboard, so arrow keys snap back and Enter can open the wrong chat

- **Where:** `lib/features/gaia/companion/gaia_search.dart:342`, `lib/features/gaia/companion/gaia_search.dart:225`, `lib/features/gaia/companion/gaia_search.dart:116`, `lib/features/gaia/companion/gaia_search.dart:215`
- **When:** Leave the mouse near the middle of the Gaia window and press Ctrl+F. (a) Press Enter, or type a query whose message hits appear under the cursor and press Enter. (b) With more results than fit, hold Down past the bottom of the list.
- **Effect:** (a) Enter opens the row under the idle mouse instead of the first result. (b) Each time the list scrolls to follow the keyboard, the highlight jumps back to the row now under the mouse, so Down can't get past the fold while the mouse is over the list.
- **Cause:** Each row's MouseRegion.onEnter sets _highlight. Flutter re-runs mouse hit tests after every frame, so onEnter also fires when a row is built under, or scrolled under, a mouse that hasn't moved. _move() scrolls the list with ensureVisible, which causes exactly that. Nothing separates a real pointer move from the list moving.
- **Caveat:** Pointers are ignored during the 100 ms scroll, so holding Down can run on past the fold while keys repeat faster than the scroll ends; the highlight snaps back when the scroll settles (single presses, or on release). A row that stays under the cursor while the query changes isn't re-entered, so typing alone does not always move the highlight.
- **Suggested fix:** Take the highlight only from real pointer movement (onHover, with a changed global position), not from onEnter.

<a id="ga-103"></a>
#### GA-103 · Minor · Copying several lines from the long-paste preview joins them with no line breaks

- **Where:** `lib/features/gaia/companion/gaia_paste_card.dart:240`, `lib/features/gaia/companion/gaia_paste_card.dart:248`
- **When:** Click a [pasted text N] card, drag over two or more lines in the preview, press Ctrl+C or use the menu's Copy, and paste elsewhere.
- **Effect:** The lines come out as one run ('line oneline two'), which ruins copied code or logs. The dialog's own Copy button is fine. Ctrl+A is also likely to take only the rows built so far, as the list is lazy.
- **Cause:** The preview is a plain SelectionArea over one Text per line. Flutter's MultiSelectableSelectionContainerDelegate.getSelectedContent writes each selectable's text with no separator. GaiaMarkdown and GaiaSelectableLines use _LineSelection to fix this; the preview, the only other SelectionArea in Gaia, doesn't.
- **Suggested fix:** Join rows with line breaks as GaiaSelectableLines does, except between the 2,000-character pieces of one line. Check it works inside the list's own scrollable.

<a id="ga-104"></a>
#### GA-104 · Minor · A code fence on a list item's own line, or a one-line ```code```, makes a later unlabelled code block split and render as headings and text

- **Where:** `lib/features/gaia/companion/gaia_markdown.dart:460`, `lib/features/gaia/companion/gaia_markdown.dart:448`, `lib/features/gaia/companion/gaia_markdown.dart:429`
- **When:** A reply with '- ```bash', '  npm i', '  ```', then later a fence with no language whose code has a '# comment' or a blank line. A line that is just ```npm i``` before such a fence does the same.
- **Effect:** The later code block is cut apart: '# comment' shows as a big gold heading, code shows as prose, and the text after the block is swallowed into a code box. Its copy button copies the wrong text.
- **Cause:** _fenceOpen only matches a fence at the start of a line, so '- ```bash' isn't seen as opening one, and its closing '  ```' is taken as an opening. It also accepts an info string containing backticks, which CommonMark doesn't. The splitter is then inverted: the next bare ``` 'closes' the fence and the code after it is cut at headings and blank lines. A fence with a language in between puts it back in step.
- **Suggested fix:** Look for an opening fence after a list marker too, tracking its indent, and reject a backtick fence whose info string contains a backtick.

<a id="ga-105"></a>
#### GA-105 · Minor · On the phone, long-pressing a reply never offers Copy link, Copy section, Copy table, Copy code or Copy LaTeX

- **Where:** `lib/features/gaia/companion/gaia_markdown.dart:94`, `lib/features/gaia/companion/gaia_markdown.dart:360`, `lib/features/gaia/page/gaia_remote_chat.dart:959`
- **When:** Open a Gaia chat on Android and long-press a link, table, heading or equation in a reply.
- **Effect:** Only the platform's usual items appear. The actions the phone toolbar was written to show are never there.
- **Cause:** _findTarget clears the target and returns unless event.buttons is kSecondaryButton. A touch reports kPrimaryButton, so the target is always empty and target.actions is an empty list when _selectionMenu builds the Android toolbar from it.
- **Suggested fix:** Find the target for touch presses too.

<a id="ga-106"></a>
#### GA-106 · Minor · Copying a reply's selection as Markdown drops backslash escapes, so literal markers can turn into formatting in Obsidian

- **Where:** `lib/features/gaia/companion/gaia_markdown.dart:1036`, `lib/features/gaia/companion/gaia_markdown.dart:139`
- **When:** A reply contains escaped characters, such as 'use \*args and \*\*kwargs' or '\$5 and \$6'. Select it, copy, and paste into Obsidian.
- **Effect:** The pasted note shows italics or maths where the reply showed plain characters. Plain-text paste is right.
- **Cause:** The parser turns '\*' into a text node '*'. _inlineMarkdown writes text nodes back as they are, with no re-escaping, though it re-creates the markers around formatted nodes.
- **Caveat:** Some of the examples don't break: 'use *args and **kwargs' re-parses as plain text (checked by running it). Closed pairs such as \*args\* or \_\_init\_\_ do.
- **Suggested fix:** Escape characters that would be read as Markdown when writing text nodes, or keep the source of escaped ones.

<a id="ga-107"></a>
#### GA-107 · Minor · Send or Settings can be rebound to Ctrl+C, Ctrl+A, Ctrl+X, Ctrl+Z or Ctrl+0 with no warning, taking over that key inside Gaia

- **Where:** `lib/features/gaia/gaia_keybinds.dart:61`, `lib/features/gaia/gaia_keybinds.dart:97`, `lib/features/gaia/companion/settings/gaia_settings_tab.dart:909`, `lib/features/gaia/companion/gaia_app.dart:540`, `lib/features/gaia/companion/gaia_app.dart:8309`, `lib/features/gaia/companion/gaia_app.dart:218`
- **When:** Settings > Keys > Settings panel > Change, then press Ctrl+C (or Ctrl+0).
- **Effect:** The key is accepted. Ctrl+C in the composer then opens the settings panel instead of copying. Resetting the key puts it right.
- **Cause:** The clash check compares only with GaiaFixedKey and the panel tabs. GaiaFixedKey lists Ctrl+V but not the other text-editing keys, nor GaiaZoom's Ctrl+0. The settings binding sits nearer the text field than Flutter's default text shortcuts, so it should win.
- **Suggested fix:** Add the text-editing keys and Ctrl+0 to what the clash check refuses.

### Side questions, handoffs and commands

<a id="ga-108"></a>
#### GA-108 · Major · A long paste is handed to another agent, a fork by handoff or a side question by handoff as just "[pasted text 1]", without the pasted text

- **Where:** `lib/features/gaia/companion/gaia_handoff.dart:11`, `lib/features/gaia/companion/gaia_handoff.dart:126`, `lib/features/gaia/companion/gaia_handoff.dart:254`, `lib/features/gaia/companion/gaia_controller.dart:10511`, `lib/features/gaia/companion/gaia_controller.dart:8768`, `lib/features/gaia/companion/gaia_controller.dart:9727`, `lib/domain/models/gaia_models.dart:2700`
- **When:** Paste 10,000+ characters or 200+ lines (it becomes a paste card) and send it. Then have the chat continue in a session that has not seen that turn: a tier on the other CLI, another device, a fork by handoff, or a session that was not found. A /btw answered by handoff does the same.
- **Effect:** The new agent sees "User: see [pasted text 1]" and nothing says what the text was, so it answers without the log or document or says it cannot see it. The older-turn summary, the project chat summary and the memory curator read the same stripped text.
- **Cause:** 1) send() stores GaiaTextPart(shown), holding the token, and a separate GaiaPastePart holding the content. 2) GaiaMessage.text expands the tokens, but _said() in gaia_handoff.dart joins the raw GaiaTextPart.text instead. 3) gaiaHandoffPreamble and gaiaTranscriptText then append image, file, quote and memory parts, never paste parts. 4) gaiaSplitHandoff budgets on the unexpanded text too.
- **Caveat:** The stored paste is not lost; it is left out of the handoff. A side question on a native fork has it.
- **Suggested fix:** Run each text part through gaiaExpandPastes with the message's paste parts inside _said().

<a id="ga-109"></a>
#### GA-109 · Major · Text sent after /new ("/new how do I...") goes to Claude Code as its own /new, a session clear that Gaia means to block

- **Where:** `lib/features/gaia/adapters/claude_code/claude_code_runner.dart:139`, `lib/features/gaia/adapters/claude_code/claude_code_runner.dart:175`, `lib/features/gaia/companion/gaia_commands.dart:609`, `lib/features/gaia/companion/gaia_commands.dart:861`, `lib/features/gaia/companion/gaia_controller.dart:9595`, `lib/features/gaia/companion/gaia_controller.dart:10386`
- **When:** In an existing Claude Code chat, type "/new" with text after it and press Enter, with screen and control off and nothing ahead of the prompt (no window context, quote, project preamble or recalled memory).
- **Effect:** No new chat opens. The CLI runs its /clear alias, so the text is not answered and the CLI conversation is reset under the chat. Later turns may have lost the chat context, depending on which session id Gaia then resumes.
- **Cause:** 1) gaiaBuiltinIn matches a built-in only when it is the whole draft, so "/new text" is not run. 2) gaiaUnknownCommand returns null because "new" is a Gaia name, so there is no warning. 3) The native lookup leaves "new" out, as a Gaia name, so it goes as an ordinary prompt. 4) With no preamble the message starts with "/new". 5) kClaudeBlockedCommands has clear and reset but not new, so claudeBlockedCommandIn lets it through.
- **Caveat:** What the CLI does is taken from the HLD's recorded result, not run here. Whether the chat's context is lost for good needs a run: gaia_controller.dart:10791 records the session id the result event names; if that is the old one, only the live process has lost its context.
- **Suggested fix:** Add "new" to kClaudeBlockedCommands, and have the composer open a new chat with the text, or hold the draft with a note.

<a id="ga-110"></a>
#### GA-110 · Minor · A message sent with only files or only quotes is left out of every handoff and catch-up

- **Where:** `lib/features/gaia/companion/gaia_handoff.dart:38`, `lib/features/gaia/companion/gaia_handoff.dart:136`, `lib/features/gaia/companion/gaia_controller.dart:9849`, `lib/features/gaia/companion/gaia_controller.dart:10490`
- **When:** Attach a file, or a quote chip, and send with no text. Then continue the chat in a session that did not see that turn (other CLI, other device, fork by handoff), or send again after that turn failed or was stopped.
- **Effect:** The new session never learns that a file was attached or what was quoted. It sees only the earlier agent's reply about it, or nothing at all.
- **Cause:** Such a message is stored with GaiaTextPart("") plus its file or quote parts. _said() returns an empty string for it, and gaiaUnseenTurns drops any message whose _said is empty, before gaiaHandoffPreamble can write its "Attached:" and quote lines.
- **Suggested fix:** Keep a message in gaiaUnseenTurns when it has file, quote or memory parts, even with no text.

<a id="ga-111"></a>
#### GA-111 · Minor · "/routine &lt;name>" entered while the chat is replying stops the reply instead of opening the launch card

- **Where:** `lib/features/gaia/companion/gaia_app.dart:8132`, `lib/features/gaia/companion/gaia_app.dart:8097`, `lib/features/gaia/companion/gaia_app.dart:8732`, `lib/features/gaia/companion/gaia_controller.dart:9598`
- **When:** While a reply streams in the chat in view, type /routine and a routine name, then press Enter.
- **Effect:** The running reply is stopped and no launch card opens; the text stays in the draft. "/routine" with no name works at the same moment.
- **Cause:** _submit handles /this, /stash, whole-draft built-ins, /remember, /queue and /btw before its mid-reply branch, but not gaiaRoutineText. It reaches "if (controller.currentRunning) return controller.stop(...)". gaiaRoutineText is read only in send(), which is not reached. The send button makes the same omission.
- **Suggested fix:** Handle gaiaRoutineText in _submit beside /btw, and add it to the send-button and _draftKey conditions.

<a id="ga-112"></a>
#### GA-112 · Minor · Mid-reply, the composer button is Stop for "/stash &lt;text>" and other built-ins that Enter would run

- **Where:** `lib/features/gaia/companion/gaia_app.dart:8732`, `lib/features/gaia/companion/gaia_app.dart:7222`, `lib/features/gaia/companion/gaia_app.dart:8061`, `lib/features/gaia/companion/gaia_app.dart:8074`
- **When:** While a reply streams, have "/stash some text" in the draft, or a whole-draft built-in with its palette closed (for example /drain brought back with Up), and click the button rather than pressing Enter.
- **Effect:** The click stops the reply and does not run the command.
- **Cause:** The button turns to Send only for gaiaBtwText, gaiaQueueText, gaiaRememberText and GaiaBuiltin.temp. _submit also takes gaiaStashRest and every gaiaBuiltinIn draft before the mid-reply stop. _draftKey lists the same four, so the composer would not rebuild for the others either.
- **Caveat:** The palette need not be closed: the button calls controller.stop directly, so clicking it with a built-in typed and its palette open stops the reply too.
- **Suggested fix:** Use one shared "runs mid-reply" test for the button, _draftKey and _submit.

<a id="ga-113"></a>
#### GA-113 · Minor · Moving to another side question opens its answer part-way down, at the scroll offset of the last one

- **Where:** `lib/features/gaia/companion/gaia_btw.dart:183`, `lib/features/gaia/companion/gaia_btw.dart:151`, `lib/features/gaia/companion/gaia_btw.dart:642`, `lib/features/gaia/companion/gaia_btw.dart:994`, `lib/features/gaia/companion/gaia_btw.dart:100`
- **When:** Have two finished side questions with answers taller than 420 px. Scroll one down, or watch it stream to its end, then press Up or Down or click the other row.
- **Effect:** The other answer shows from the middle or the end, with its question, which heads the card, scrolled out of view.
- **Cause:** _select and _open change _selected and set _following, but never move the _answer scroll controller. The SingleChildScrollView has no key per side question, so its position stays, and _FollowPosition corrects it only while the selected one is streaming. Flutter then just clamps the old offset to the new extent.
- **Suggested fix:** On a change of selection, jump _answer to 0, or to the end for one still streaming.

<a id="ga-114"></a>
#### GA-114 · Minor · A side question asked mid-reply is not told of the quotes, files or image captions on the message being answered

- **Where:** `lib/features/gaia/companion/gaia_handoff.dart:213`, `lib/features/gaia/companion/gaia_handoff.dart:226`, `lib/features/gaia/companion/gaia_controller.dart:8327`
- **When:** Send a message with a quote chip, file or image. While its reply streams and before any tool call has finished, ask "/btw what am I asking about?".
- **Effect:** The side question sees only the typed text, such as "explain this" or "[image 1]", or a blank "User:" line for a files-only message. It answers without knowing what was quoted or attached.
- **Cause:** The session is cut before the message being answered, so that message is told only through gaiaBtwPrompt, which writes asking.text. The transcript writers add image, file, quote and memory lines for each message; this branch adds none.
- **Caveat:** It is not only before the first finished tool call: per GAIA_BTW_HLD.md 5.1 Codex, and a turn on another account, are never cut inside the reply, so they hit it at any point mid-reply. The main call is at gaia_controller.dart:8327.
- **Suggested fix:** Render [asking] with the same per-message lines gaiaHandoffPreamble uses.

<a id="ga-115"></a>
#### GA-115 · Minor · In a new chat, /btw does nothing visible, and "/btw &lt;question>" is refused with the question cleared from the draft

- **Where:** `lib/features/gaia/companion/gaia_btw.dart:159`, `lib/features/gaia/companion/gaia_btw.dart:441`, `lib/features/gaia/companion/gaia_controller.dart:8184`, `lib/features/gaia/companion/gaia_controller.dart:8202`, `lib/features/gaia/companion/gaia_app.dart:8097`
- **When:** In a new, unsent chat, run /btw alone, or send "/btw some question".
- **Effect:** Alone, nothing opens and nothing is said. With a question, a "Nothing to ask about yet" note shows and the typed question is gone from the composer; Up brings it back from history.
- **Cause:** openBtws adds null; _open sets _openOn to currentChatId, which is null in a new chat, and build treats a null _openOn as closed. For a question, _submit clears the text before askBtw, whose no-chat branch only notes and returns.
- **Caveat:** The 8.2 text quoted is about a chat with no side questions, not an unsent chat.
- **Suggested fix:** Show the same note for /btw with no chat, and give the question back to the draft when askBtw refuses.

<a id="ga-116"></a>
#### GA-116 · Minor · A "|" inside the last named argument cuts the text there, and the rest is dropped without a word

- **Where:** `lib/features/gaia/companion/gaia_commands.dart:339`, `lib/features/gaia/companion/gaia_commands.dart:378`, `lib/features/gaia/companion/gaia_commands.dart:384`
- **When:** Make a command whose template is "Explain ${command}" and send "/explain ls | grep foo", or give the last named argument any text holding a |, such as a table row or a || b.
- **Effect:** The agent gets "Explain ls". The composer shows no hint or warning that " | grep foo" was left out.
- **Cause:** _gaiaCommandParts splits the arguments at every |, with no limit from the number of names. Parts past the last name are used only by $REST; if the template has no $REST they are never read.
- **Caveat:** The tests do cover one extra part without $REST: gaia_commands_test.dart:107 expects '/c x y | z' on '${a} $1 $2' to give 'x y $1 $2', dropping z, though it is there to check numbered arguments. A template using $ARGUMENTS keeps everything.
- **Suggested fix:** Without $REST, let the last named argument take everything after its break.

<a id="ga-117"></a>
#### GA-117 · Cosmetic · A side question that was aborted or interrupted shows no word of why it ended

- **Where:** `lib/features/gaia/companion/gaia_btw.dart:838`, `lib/features/gaia/companion/gaia_btw.dart:847`, `lib/features/gaia/companion/gaia_app.dart:6098`
- **When:** Abort Gaia, or have its companion restart, while a side question is being answered, then open that side question.
- **Effect:** The card shows the partial answer, or only the question, with a Retry button and nothing else, so a cut-off answer reads as a whole one.
- **Cause:** _status covers streaming, error, complete and cancelled; interrupted and aborted fall to "_ => null". A chat reply says "Interrupted" or "Aborted" for the same statuses.
- **Suggested fix:** Add both cases to _status with the wording chat replies use.

### Companion window and sidebar

<a id="ga-118"></a>
#### GA-118 · Major · Ctrl+Q queues a long paste as the literal text '[pasted text 1]', without the pasted content

- **Where:** `lib/features/gaia/companion/gaia_app.dart:8312`, `lib/features/gaia/companion/gaia_app.dart:8321`, `lib/features/gaia/companion/gaia_app.dart:8093`, `lib/features/gaia/companion/gaia_controller.dart:377`, `lib/features/gaia/companion/gaia_controller.dart:9048`
- **When:** Paste something long enough to collapse into a [pasted text N] card, then press Ctrl+Q (Queue the draft).
- **Effect:** The queued prompt holds only the token. When the queue sends it the agent gets '[pasted text 1]' with no content, and the Queue tab shows the same. Unlike /queue, Ctrl+Q also adds nothing to the Up history, so the prompt can't be recalled from there.
- **Cause:** The binding does `_text.clear(); controller.enqueue(text)` with the raw field text. /queue in _submit goes through `enqueue(takePastes(queued))`, which expands the tokens, and records the draft in the history. enqueue() sends the text to the host as it is, and _sendPopped later sends item.text with no pastes.
- **Caveat:** Ctrl+Q doesn't clear draftPastes, so Ctrl+Z straight after restores the draft with its paste. The loss sticks if the user doesn't notice before the queue sends.
- **Suggested fix:** Pass takePastes(text) and record the draft with its pastes, as the /queue branch does; ideally share that branch.

<a id="ga-119"></a>
#### GA-119 · Minor · Deleting a project shows "Deleted …, it can be restored from the trash" even when the main app failed to delete it

- **Where:** `lib/features/gaia/companion/gaia_app.dart:2484`, `lib/features/gaia/companion/gaia_app.dart:2486`, `lib/features/gaia/companion/gaia_controller.dart:6565`, `lib/features/gaia/companion/gaia_controller.dart:6591`, `lib/features/gaia/companion/gaia_controller.dart:12741`
- **When:** Delete a project from the sidebar while the pipe request fails (the main instance errors on it, or the connection drops).
- **Effect:** The project, and its chats when the box is ticked, vanish from the sidebar with a success toast, though nothing was deleted or put in the trash. They reappear unexplained at the next refresh.
- **Cause:** _deleteProject awaits controller.deleteProject and then always shows the done toast. deleteProject removes the project and chats from its lists at once, then sends through _request, which catches GaiaPipeException and only debugPrints it, so the caller never learns of the failure and the lists are not refreshed.
- **Caveat:** "Nothing was deleted" does not always hold: gaia_host.dart:1701 deletes in the store first, so an error in the later steps (border sync, media) reports a failure after the delete happened.
- **Suggested fix:** Have deleteProject use _pipe.request with the same catch, _refresh and rethrow as deleteChats, and show an error toast in _deleteProject.

<a id="ga-120"></a>
#### GA-120 · Minor · After Ctrl+clicking a chat twice and then opening another chat, a sidebar Shift+click ranges from the unpicked chat instead of the open one

- **Where:** `lib/features/gaia/companion/gaia_app.dart:2666`, `lib/features/gaia/companion/gaia_app.dart:2672`, `lib/features/gaia/companion/gaia_app.dart:2682`, `lib/features/gaia/companion/gaia_app.dart:2930`
- **When:** Ctrl+click chat X, Ctrl+click X again (nothing picked now), click chat Y to open it, then Shift+click chat Z.
- **Effect:** The range X to Z is picked rather than Y to Z, so chats the user did not mean are in the selection that Archive, Move or Delete then acts on. The count is shown, and a delete can be undone.
- **Cause:** Ctrl+click always sets _anchor, also when it unpicks. The plain-click branch clears the anchor only through _clearPicked, which it calls only if _picked is not empty. With nothing picked, the old _anchor survives opening another chat, and Shift+click prefers _anchor over currentChatId.
- **Caveat:** The faulty lines are 2666 (anchor set on unpick) and 2682; 2660 is only the method start.
- **Suggested fix:** On a plain click, clear _anchor whether or not anything is picked.

<a id="ga-121"></a>
#### GA-121 · Minor · "New project…" from a chat's Move to project menu can start naming the project off screen, with nothing scrolling to it, and dragging stays off until the name is ended

- **Where:** `lib/features/gaia/companion/gaia_app.dart:2308`, `lib/features/gaia/companion/gaia_app.dart:2319`, `lib/features/gaia/companion/gaia_app.dart:2022`, `lib/features/gaia/companion/gaia_app.dart:2204`, `lib/features/gaia/companion/gaia_app.dart:3053`, `lib/features/gaia/companion/gaia_app.dart:3064`
- **When:** With a sidebar list longer than the window, scroll down to an older chat, right-click it, then Move to project > New project….
- **Effect:** The chat disappears from where it was and no name field is seen: the project stays called "New project". Dragging chats and projects is off until the rename ends, and scrolling up to the new row later can take the focus from the composer into the name field.
- **Cause:** _newProject moves the chats and calls _startRename, which sets _renaming and requests focus a frame later but never scrolls to the row. The project ranks by its moved chat's last message or, at best, near the top of Projects, which sits above Chats. Rows are built lazily, so an off-screen row has no field for the focus node to attach to. _renaming stays set, and both lists enable dragging only while _renaming is null.
- **Caveat:** A row just outside the view but within the list's cache extent is built and focused, so this needs the row to be further away than that. The project is saved and keeps the chats; only its name is left as "New project".
- **Suggested fix:** Scroll the sidebar to the new project's row before asking for its focus, as _scrollTo does for chats.

<a id="ga-122"></a>
#### GA-122 · Minor · Typing or pasting while the usage-limit, aborted or draining card stands in for the composer goes into the hidden draft

- **Where:** `lib/features/gaia/companion/gaia_app.dart:9977`, `lib/features/gaia/companion/gaia_app.dart:9984`, `lib/features/gaia/companion/gaia_app.dart:7110`, `lib/features/gaia/companion/gaia_app.dart:7117`, `lib/features/gaia/companion/gaia_app.dart:554`, `lib/features/gaia/companion/gaia_app.dart:8223`
- **When:** With the '... is out of usage' card in place of the composer (it has the focus), type a few letters, or press Ctrl+V with an image on the clipboard.
- **Effect:** Nothing visible happens, but the characters (without the spaces, which are ignored there) or the image join the draft, and turn up in it when the card goes, possibly in the middle of a draft that was waiting.
- **Cause:** _typeToComposer relies on _composers[controller] being null while a card stands in, as its comment says ('none while a usage limit or Voyager quitting stands in for it'). But the cards are built inside _ComposerState._composerOrCard, so that State stays mounted and registered: _composers is set in initState and cleared only in dispose. The limit card's Focus passes letters on, the shell's FocusScope calls _typeToComposer, and typeIn/pasteIn edit the draft with no check of what's showing.
- **Caveat:** Nothing is lost: the text shows up in the draft once the card goes.
- **Suggested fix:** In _typeToComposer (or typeIn/pasteIn), return ignored unless composer._showing == 'composer'.

<a id="ga-123"></a>
#### GA-123 · Minor · Cancelling a region capture while its overlay is still coming up leaves the hidden window recorded as showing the overlay

- **Status:** hypothesis, needs a run to settle
- **Where:** `lib/features/gaia/companion/gaia_window.dart:349`, `lib/features/gaia/companion/gaia_window.dart:373`, `lib/features/gaia/companion/gaia_window.dart:376`, `lib/features/gaia/companion/gaia_window.dart:475`, `lib/features/gaia/companion/gaia_controller.dart:532`, `lib/features/gaia/companion/gaia_controller.dart:12304`
- **When:** With Gaia hidden, press the region capture hotkey and, within the few frames the overlay takes to appear, press Esc or another Gaia hotkey.
- **Effect:** Gaia stays hidden, but until it's next opened a permission or question card no longer brings it up (_attend takes the overlay as being on screen). A selection sent to Gaia in that state calls _show(overlay) and brings the chat up in the overlay's mode instead of the small floater.
- **Cause:** GaiaWindow.show awaits _paintedAt() once or twice after SetWindowPos. finishCrop(null) runs meanwhile and calls hide(), which hides and disables the window and sets shown = null. show() then resumes with no check that it was superseded: it may run layout() (layout = overlay again), uncloaks the window and sets shown = overlay.
- **Caveat:** _onCapture calls _window.show directly and sets cropping just before it. Esc is registered only once a listener fires, which from hidden is after the first paint wait, so Esc has a shorter window than a hotkey. The card's toast is still sent.
- **Suggested fix:** Give show()/hide() a generation counter and have show() stop after each await when it has been superseded.

<a id="ga-124"></a>
#### GA-124 · Cosmetic · Opening a temporary chat from search unfolds Archived instead of the section the chat then appears in

- **Where:** `lib/features/gaia/companion/gaia_app.dart:1929`, `lib/features/gaia/companion/gaia_app.dart:1932`, `lib/features/gaia/companion/gaia_app.dart:1947`, `lib/features/gaia/companion/gaia_search.dart:187`, `lib/domain/models/gaia_models.dart:1080`
- **When:** Search (Ctrl+F) for a temporary chat that is not the open one, with Archived folded, and pick it; worse with the Chats section, or its project, folded.
- **Effect:** Archived springs open although the chat isn't in it. If its real section or project is folded, that stays folded and the sidebar never shows the open chat.
- **Cause:** GaiaSearch._pick calls sidebar.revealChat before it selects the chat. _reveal works out the sections with inView set to the chat still open, so gaiaChatSections puts the picked temporary chat (stored as archived) under archived, and _reveal sets _archivedOpen. Selecting it then makes it inView, which lists it under Chats or its project.
- **Suggested fix:** Pass inView: chatId in _reveal, since the chat being revealed is about to be the one in view.

<a id="ga-125"></a>
#### GA-125 · Cosmetic · The 'moved to another account' divider counts replies that never started, so it can show for a move that didn't happen and miss one that did

- **Where:** `lib/features/gaia/companion/gaia_app.dart:5559`, `lib/features/gaia/companion/gaia_app.dart:5570`, `lib/features/gaia/companion/gaia_app.dart:5573`, `lib/features/gaia/companion/gaia_app.dart:5538`, `lib/features/gaia/companion/gaia_app.dart:4551`
- **When:** (a) In a chat on account A, switch to B, have the reply fail before any output (B signed out), switch back to A and send. (b) A Claude reply on A, a Codex reply that fails before any output, then a Claude reply on B.
- **Effect:** (a) A divider for B over the failed reply and another for A over the next, though the chat never ran on B. (b) No divider at all, though the chat moved from A to B.
- **Cause:** _switchedFrom skips replies that failed with no parts (neverStarted), both as the current reply and when looking back. _movedAccount has no such check: a failed reply counts as the current one and as the one before, and a failed reply on another adapter makes it return null, while _switchedFrom skips past that reply and returns null too.
- **Suggested fix:** Share neverStarted with _movedAccount and skip those replies the same way.

### Main-app host and hotkeys

<a id="ga-126"></a>
#### GA-126 · Minor · A Gaia hotkey that another app already holds is recorded as registered and stays dead with no notice or retry

- **Where:** `lib/features/gaia/host/gaia_host.dart:549`, `lib/features/gaia/host/gaia_host.dart:554`, `lib/features/gaia/host/gaia_host.dart:1323`, `lib/features/hotkeys/hotkey_service.dart:98`
- **When:** Another app owns one of Gaia's combos (e.g. Ctrl+Alt+S, or Ctrl+Alt+Backspace for Abort) when Voyager starts or when the key is rebound. Close that app later.
- **Effect:** The hotkey does nothing until Voyager restarts or the combo is changed, and Gaia's Keys section still shows it as set. For Abort this means the kill switch is silently missing.
- **Cause:** _applyHotkeys expects register() to throw for a combo Windows refuses, and only then leaves it out of _registered. hotkey_manager_windows 0.2.0 calls RegisterHotKey, ignores the result and always returns success. So the catch never runs, _registered[hotkey] is set, and later passes skip it because combo == registered. _holdResumeHotkey has the same pattern.
- **Caveat:** Why this severity: the identical Voyager defect, BUG-034, was logged as Minor. It needs a conflicting app, rebinding avoids it, and Abort can also be sent from a paired phone.
- **Already logged:** BUG-034 (fixed for Voyager hotkeys only)
- **Suggested fix:** Probe with RegisterHotKey as WindowsHotkeyService does, don't record a taken combo, retry on focus, and tell the companion so the Keys section can say so.

<a id="ga-127"></a>
#### GA-127 · Minor · A Gaia key rebound to a later key's old default combo stops working after every restart of Voyager

- **Where:** `lib/features/gaia/host/gaia_host.dart:44`, `lib/features/gaia/host/gaia_host.dart:378`, `lib/features/gaia/host/gaia_host.dart:507`, `lib/features/gaia/host/gaia_host.dart:534`, `lib/features/gaia/host/gaia_host.dart:544`, `lib/features/gaia/host/gaia_host.dart:550`
- **When:** Rebind Large floater to something else, then rebind Small floater to Ctrl+Alt+Shift+Space (Large's default, now free, so the panel allows it). It works. Restart Voyager. Any key earlier in the GaiaHotkey enum taking a later key's default does the same.
- **Effect:** After the restart the rebound hotkey does nothing, although the Keys section shows it. Nothing repairs it while that combo stays set.
- **Cause:** start() registers all the defaults, because _settings is GaiaSettings.initial() until attach(). The stored keybinds then arrive and are applied one key at a time in enum order. Small registers 'gaia:Ctrl+Alt+Shift+Space' while Large still holds that identifier: the plugin's map insert keeps Large's id and the Dart handler map is overwritten. Then Large's turn unregisters that same identifier, which releases the native hotkey and removes Small's handler. _registered[small] still says it is held.
- **Caveat:** Why this severity: needs one key given another's freed default. Choosing any other combo avoids it.
- **Suggested fix:** Unregister every changed key first, then register the new combos in a second pass; or don't register until the stored settings are read.

<a id="ga-128"></a>
#### GA-128 · Minor · If the companion dies while a chat is using the screen, the 'Gaia is in control' border stays up with nothing running

- **Where:** `lib/features/gaia/host/gaia_host.dart:1089`, `lib/features/gaia/host/gaia_host.dart:1094`, `lib/features/gaia/host/gaia_host.dart:1188`, `lib/features/gaia/host/gaia_host.dart:1220`, `lib/features/gaia/host/gaia_host.dart:1387`
- **When:** A chat with 'can control' on has planned an os_* action this turn, and the companion crashes or is killed from Task Manager (not by Abort, which revokes grants).
- **Effect:** The screen border keeps saying 'Gaia is in control: &lt;chat>' after the run is gone and after the companion has relaunched. It clears only when some later run starts, or the user presses the border's button and loses the grants.
- **Cause:** _screenTurns is pruned only in the 'runs' event handler. _onDisconnected sets runs.value to [] directly and never clears _screenTurns or calls _syncBorder. In an Auto session endTurn() does trigger _syncBorder, but the chat is still in _screenTurns, so it is labelled again. A new companion sends 'runs' only when a run starts or ends (all six _reportRuns call sites).
- **Caveat:** Why this severity: needs a companion crash mid-control, and it is a wrong indicator with no input being sent. It also clears when 'can control' is turned off for the chat, when the chat is deleted, or on Abort, not only by the two ways listed.
- **Suggested fix:** In _onDisconnected clear _screenTurns and call _syncBorder.

<a id="ga-129"></a>
#### GA-129 · Minor · Undoing an accepted proposal while its reply is still streaming loses the 'undone' mark

- **Where:** `lib/features/gaia/host/gaia_host.dart:3096`, `lib/features/gaia/host/gaia_chat_store.dart:1000`, `lib/domain/models/gaia_models.dart:2584`, `lib/features/gaia/companion/gaia_controller.dart:4406`, `lib/features/gaia/companion/gaia_controller.dart:12749`
- **When:** Accept a proposal card, and while the agent goes on with the same reply, press Undo for it in the Actions tab or on the Gaia page's action log.
- **Effect:** The item is taken back, but the card and the action log go back to showing it as saved, permanently. Pressing Undo again gives an error such as "It's gone already."
- **Cause:** undoProposal writes answer.undoneAt to the stored message. The companion's in-memory reply has no undoneAt, and it saves the whole message about once a second. _putMessage keeps the stored task ticks, memory, revision and topic-move cards, but not a proposal card's undoneAt, so the next save overwrites it.
- **Caveat:** The item itself stays undone; only the record is wrong.
- **Suggested fix:** In _putMessage carry the stored undoneAt over onto cards with the same id, as gaiaKeepMemoryCards does for the others.

<a id="ga-130"></a>
#### GA-130 · Minor · Deleting or restoring a single chat bypasses the store's write queue, so an overlapping save can undo the delete

- **Status:** hypothesis, needs a run to settle
- **Where:** `lib/features/gaia/host/gaia_chat_store.dart:751`, `lib/features/gaia/host/gaia_chat_store.dart:803`, `lib/features/gaia/host/gaia_host.dart:1719`, `lib/features/gaia/host/gaia_host.dart:1750`, `lib/data/repositories/drift_repositories.dart:9780`
- **When:** Stop a run (or let it end) and delete its chat from the sidebar menu at once, while the run's last chat write (session, title or summary) is being saved.
- **Effect:** The chat comes back in the list, but with its draft deleted and its images on the 30-day deletion clock.
- **Cause:** setSession, setTitle, setSummary and similar run through _serial and do getChat, then upsertChat of the whole row. deleteChat calls softDeleteChat directly. If it lands between those two steps, the live copy read earlier is written over the tombstone. _chatDeleted then still removes the draft and image references.
- **Suggested fix:** Wrap deleteChat and restoreChat in _serial.

<a id="ga-131"></a>
#### GA-131 · Minor · Clicking the 'Going to sleep' or 'Shutting down in 30 s' notification opens Gaia on a chat that doesn't exist

- **Where:** `lib/features/gaia/host/gaia_host.dart:2911`, `lib/app/voyager_app.dart:352`, `lib/features/gaia/host/gaia_host.dart:1021`, `lib/features/gaia/companion/gaia_controller.dart:5081`, `lib/features/gaia/companion/gaia_controller.dart:5332`
- **When:** Send Sleep or Shut down from a paired phone, then click the Windows notification on the desktop, for instance hoping to cancel.
- **Effect:** The Gaia window opens on an empty view for chat id '' instead of the last chat or a way to cancel, while the countdown continues. The view resets at the next chat refresh.
- **Cause:** The countdown toast is raised with chatId ''. Its source key becomes 'gaia:', _focusReminder matches the Gaia prefix and calls openChat(''), and the companion runs selectChat(''), which sets currentChatId to ''.
- **Caveat:** The toast's body does say "Cancel it from the tray icon", so the user is told how to cancel.
- **Suggested fix:** Use a separate source key for the power toast, or ignore an empty chat id; ideally make the click cancel the countdown.

<a id="ga-132"></a>
#### GA-132 · Minor · Accepting a sweep suggestion or a topic-move card still changes memories while Gaia is aborted, unlike the other memory decisions

- **Where:** `lib/features/gaia/host/gaia_host.dart:2478`, `lib/features/gaia/host/gaia_host.dart:2274`, `lib/features/gaia/host/gaia_host.dart:2143`, `lib/features/gaia/host/gaia_host.dart:2212`
- **When:** Press Abort, open the Memories tab or review, and accept a 'same' merge suggestion, or apply an open topic-move card.
- **Effect:** The active memory text or topic tree changes while Gaia says it is aborted. Accepting a memory, 'Update this?' or a rewrite in the same state is refused.
- **Cause:** remember, decideMemory, updateMemory and reviseMemory each check _aborted, with comments that a changed memory steers every later chat. decideSuggestion (whose merge writes new memory text) and moveTopicCard have no such check.
- **Caveat:** It is always the user's own click, and manual edits (editMemory, 2180) are also allowed while aborted, so the harm is inconsistency rather than an unapproved change. Topic moves change the tree, not memory text.
- **Suggested fix:** Add the same refusal to both accept paths, or document why they are exempt.

<a id="ga-133"></a>
#### GA-133 · Cosmetic · An ampersand in a chat title is dropped from the tray menu's Stop item

- **Where:** `lib/core/platform/app_tray.dart:76`
- **When:** Run a chat titled 'Q&A notes' and right-click the tray icon.
- **Effect:** The item reads 'Stop "QA notes"', possibly with the A underlined.
- **Cause:** The title goes unescaped into the label, and tray_manager passes it straight to AppendMenuW, where a single & marks a keyboard mnemonic.
- **Suggested fix:** Replace & with && in the title.

### Settings, status and keys

<a id="ga-134"></a>
#### GA-134 · Major · The pairing check on the Status tab follows the device's live record, so "They match" can trust a key whose code was never compared

- **Where:** `lib/features/gaia/companion/settings/gaia_status_tab.dart:155`, `lib/features/gaia/companion/settings/gaia_status_tab.dart:160`, `lib/features/gaia/companion/settings/gaia_status_tab.dart:165`, `lib/features/gaia/companion/settings/gaia_status_tab.dart:181`, `lib/features/gaia/companion/gaia_controller.dart:4452`, `lib/features/gaia/host/gaia_host.dart:2992`
- **When:** On the Gaia window's Status tab, click Pair on a waiting device and compare the code with the phone. Before clicking They match, the device's gaia_devices record is rewritten with another public key (same device id), by anything that can write to the account's Firestore. A status event arrives, then They match is clicked.
- **Effect:** The code in the open check changes silently to the new key's code and They match trusts that new key, so an unverified device can send this desktop messages. The user believes they verified the code they compared.
- **Cause:** The check stores only the device id (_pairing). _PairConfirm and onPair both take `device` from the current controller.status, which the status event replaces. pairDevice then sends the NEW publicKey, which equals what the host now holds, so the host's guard in _device ('asked again with a new code') passes. The guard only covers the time between the click and the request.
- **Caveat:** Exploiting it needs write access to the account's Firestore and a change in the seconds between comparing and clicking, and the displayed code changes visibly. That keeps it below critical.
- **Suggested fix:** Keep the GaiaDevice (or its publicKey) when Pair is clicked and use it for the code and the request; close the check with a note if the live key differs.

<a id="ga-135"></a>
#### GA-135 · Minor · An account's name or alias field on the Setup tab loses the caret position whenever anything in Gaia updates

- **Where:** `lib/features/gaia/companion/settings/gaia_setup_tab.dart:240`, `lib/features/gaia/companion/settings/gaia_setup_tab.dart:243`, `lib/features/gaia/companion/settings/gaia_setup_tab.dart:244`, `lib/features/gaia/companion/gaia_app.dart:227`
- **When:** Setup tab, click into an account's name (not yet changed) while a reply streams, usage is read or the login checks are still finishing, then type.
- **Effect:** The caret disappears and the typed text is expected to land at the start of the name instead of where the user clicked. It lasts until the text differs from the stored name.
- **Cause:** didUpdateWidget runs on every controller notification because the tab is rebuilt with it. When the text still equals the old label it assigns _label.text = widget.account.label even though nothing changed. Flutter's TextEditingController.text setter always resets the selection to offset -1, so the focused field ends up with no valid selection. The same happens to the alias.
- **Caveat:** The Windows engine code sets the caret to position 0. It stops once the text differs from the stored one.
- **Suggested fix:** Only assign when the stored value actually changed (widget.account.label != old.account.label).

<a id="ga-136"></a>
#### GA-136 · Minor · Resetting a Gaia key to its default can give two keys the same combo

- **Where:** `lib/features/gaia/companion/settings/gaia_settings_tab.dart:975`, `lib/features/gaia/companion/settings/gaia_settings_tab.dart:916`, `lib/features/gaia/host/gaia_host.dart:532`, `lib/features/gaia/gaia_keybinds.dart:140`, `lib/features/gaia/companion/settings/gaia_settings_tab.dart:918`, `lib/features/gaia/host/gaia_host.dart:534`, `lib/features/gaia/gaia_keybinds.dart:141`
- **When:** Settings tab, Keys: change Small floater from Ctrl+Alt+Space to another combo, give Ctrl+Alt+Space to Gaia window, then click Small floater's Reset. The same applies when Voyager's own hotkeys now hold the default.
- **Effect:** Both rows show the same combo, but only one global hotkey can own it, so the other action stops working with no message. For Send and Settings, one in-app shortcut shadows the other.
- **Cause:** _change checks the new combo against Gaia's other keys, the fixed keys and Voyager's hotkeys. The Reset button skips all of that and saves the map without the override, so gaiaComboFor returns the default another key already holds. _applyHotkeys then registers the same combo twice, under the same identifier ('gaia:&lt;combo>').
- **Caveat:** Dart's handler map, not only Windows, decides which of the two keys wins: the action you just reset silently takes the combo. A possible crash follows from this, see GA-141.
- **Suggested fix:** Run the same clash check for the default combo before resetting, with the same toast.

<a id="ga-137"></a>
#### GA-137 · Minor · The Send key can be set to a plain letter, digit or Space, which then can't be typed in the composer

- **Where:** `lib/features/gaia/companion/settings/gaia_settings_tab.dart:1046`, `lib/features/gaia/companion/settings/gaia_settings_tab.dart:1077`, `lib/features/gaia/companion/gaia_app.dart:8307`, `lib/features/gaia/companion/gaia_app.dart:10295`
- **When:** Settings tab, Keys, Send, then press a single letter such as K (or Shift+K, or Space). The overlay invites 'a letter, digit... with any modifiers'.
- **Effect:** It is accepted. Pressing that character in the composer then sends the draft instead of typing it, on every device the setting syncs to, until the key is changed back.
- **Cause:** _onKey refuses a combo with no Ctrl, Alt or Win only for global keys and for Settings. Send is let through for every key so that plain Enter works, with no separate check for characters.
- **Caveat:** Only the user can cause it, it is obvious at once, and Change or Reset fixes it.
- **Suggested fix:** For Send, allow no-modifier combos only for Enter and F-keys.

<a id="ga-138"></a>
#### GA-138 · Minor · Unsaved text in the settings panel is thrown away without warning when the tab changes or the panel closes

- **Where:** `lib/features/gaia/companion/settings/gaia_settings_tab.dart:253`, `lib/features/gaia/companion/gaia_settings_panel.dart:151`, `lib/features/gaia/companion/gaia_settings_panel.dart:169`, `lib/features/gaia/companion/settings/gaia_queue_tab.dart:172`
- **When:** Type a long edit into GAIA.md (or the router rubric, a command or an agent editor) and, without clicking Save, click another tab, press Ctrl+1 to Ctrl+7, or close the panel with x or Ctrl+comma. Coming back shows the old text. An in-place queue edit is likewise lost with Ctrl+number.
- **Effect:** Everything typed since the last Save is gone, with no prompt and no draft kept.
- **Cause:** The text lives only in the tab's State. The panel shows one tab in an AnimatedSwitcher keyed by the tab, so leaving it disposes the State and its controllers. Nothing asks whether a field is dirty. The queue row saves only on focus loss, which a keyboard tab change does not trigger before the row is disposed.
- **Caveat:** The queue-row part (Ctrl+number) follows from its dispose not saving, but whether focus leaves the field first, which would save it, was not run.
- **Suggested fix:** Keep dirty text on the controller for the session, or ask before leaving a tab with unsaved text.

<a id="ga-139"></a>
#### GA-139 · Minor · A failed queue reorder or Drain switch snaps back without a word and can undo other changes on screen

- **Where:** `lib/features/gaia/companion/gaia_controller.dart:9119`, `lib/features/gaia/companion/gaia_controller.dart:9131`, `lib/features/gaia/companion/gaia_controller.dart:9137`, `lib/features/gaia/companion/gaia_controller.dart:9147`, `lib/features/gaia/companion/settings/gaia_queue_tab.dart:97`, `lib/features/gaia/companion/settings/gaia_queue_tab.dart:121`
- **When:** On the Queue tab, drag a prompt or flip Drain while the main Voyager process can't save it (restarting, or its data not ready).
- **Effect:** The row or switch jumps back with no explanation. If a chat was added or renamed, or a prompt queued or edited, between the action and the failure, the list also goes back to its earlier copy until the next refresh.
- **Cause:** reorderQueued and setChatDrain catch the GaiaPipeException, write only a debugPrint, and restore the whole snapshot taken before the request (`queue = was`, `chats = was`). Anything the lists gained during the await is overwritten in memory.
- **Caveat:** Needs a failed save, which is rare; the overwritten lists are only in memory.
- **Suggested fix:** Restore only the one item's order or the one chat's drain flag, and rethrow so the tab can show the toast.

<a id="ga-140"></a>
#### GA-140 · Minor · The desktop Status tab lists stale desktops in arbitrary order with no way to remove them

- **Where:** `lib/features/gaia/companion/settings/gaia_status_tab.dart:100`, `lib/features/gaia/companion/settings/gaia_status_tab.dart:318`, `lib/features/gaia/page/gaia_status_tab.dart:42`, `lib/features/gaia/page/gaia_page.dart:79`, `lib/features/gaia/host/gaia_host.dart:2976`, `lib/features/gaia/remote/gaia_beacon_service.dart:119`, `lib/features/gaia/page/gaia_status_tab.dart:211`
- **When:** Use an account that has had Gaia on several installs or profiles, then open the Gaia window's settings panel, Status.
- **Effect:** Old offline desktops sit mixed with, or above, the online one and stay forever. On Windows the panel is the only Status page, so they can only be removed from a phone.
- **Cause:** BUG-751 was fixed only in the phone page, which sorts online first then by last seen and gives offline rows a Remove button calling forgetBeacon. The panel iterates status.beacons as the host sends it, in Firestore document order, and _BeaconRow has no action.
- **Caveat:** BUG-751 was reported for the phone, where it is fixed; this is the same gap left on desktop, not a failed fix.
- **Already logged:** BUG-751
- **Suggested fix:** Sort as the page does and add a Remove request for offline beacons other than this desktop.

<a id="ga-141"></a>
#### GA-141 · Minor · After two Gaia keys end up with the same combo, changing them back can crash Voyager

- **Status:** hypothesis, needs a run to settle
- **Where:** `lib/features/gaia/host/gaia_host.dart:541`, `lib/features/gaia/host/gaia_host.dart:544`, `lib/features/gaia/gaia_keybinds.dart:140`, `windows/CMakeLists.txt:43`
- **When:** Follow GA-136 so Small floater and Gaia window both hold Ctrl+Alt+Space, then change one of them to another combo, then change or clear the other.
- **Effect:** After the first change the other hotkey stops working though the settings still show it. On the second change the main Voyager process is expected to end, taking the app down.
- **Cause:** Both registrations share the identifier gaia:&lt;combo>. The first unregister erases the plugin's only entry for it, while _registered still lists the other key. The second unregister calls hotkey_id_map_.at(identifier) (hotkey_manager_windows_plugin.cpp:118), which throws out_of_range (or terminates, with _HAS_EXCEPTIONS=0) with nothing catching it in the plugin.
- **Suggested fix:** Prevent the duplicate (GA-136) and skip a combo another hotkey already registered in _applyHotkeys.

### Menus, notch and visuals

<a id="ga-142"></a>
#### GA-142 · Minor · At any Gaia zoom other than 100%, right-click menus, header menus and dropdown lists open away from the cursor or field they belong to

- **Where:** `lib/features/gaia/companion/gaia_menu.dart:274`, `lib/features/gaia/companion/gaia_menu.dart:283`, `lib/features/gaia/companion/gaia_menu.dart:88`, `lib/features/gaia/companion/gaia_menu.dart:103`, `lib/features/gaia/companion/gaia_controls.dart:242`, `lib/features/gaia/companion/gaia_memory_card.dart:128`, `lib/features/gaia/companion/gaia_app.dart:218`, `lib/features/gaia/companion/gaia_app.dart:1525`, `lib/features/gaia/companion/gaia_app.dart:1655`, `lib/features/gaia/companion/gaia_zoom.dart:209`, `lib/features/gaia/companion/settings/gaia_routines_tab.dart:476`, `lib/features/gaia/companion/settings/gaia_routines_tab.dart:524`, `lib/features/gaia/companion/settings/gaia_memories_tab.dart:2439`
- **When:** Press Ctrl+Plus (or Ctrl+Minus) once or more, then right-click a chat row, message or text field, click the chat title or project crumb, or open a proposal card's list/calendar field.
- **Effect:** The menu shows at the click point times the zoom: at 150% a click at (400,300) opens it at (600,450); at 50% it opens at (200,150). Clicks further right or down pin it to the window's edge. The zoom is saved, so it stays wrong in later sessions.
- **Cause:** GaiaZoom is in MaterialApp.builder, above the Navigator, and scales the whole Overlay with Transform.scale. Callers pass pointer globalPosition or box.localToGlobal(...), which are unscaled window coordinates. ContextMenuController puts GaiaMenu in that scaled Overlay, and GaiaMenu uses widget.anchor directly as Positioned left/top in the Overlay's own (unscaled) space, so the transform is applied to it again.
- **Caveat:** The same fault also covers the memory card, routines and Memories tab menus.
- **Suggested fix:** Convert the anchor in GaiaMenu with the overlay render box's globalToLocal before placing it, which covers every caller.

<a id="ga-143"></a>
#### GA-143 · Minor · A proposal card's dropdown stops opening on click once its menu has been closed by another context menu or a dismiss

- **Where:** `lib/features/gaia/companion/gaia_controls.dart:230`, `lib/features/gaia/companion/gaia_controls.dart:233`, `lib/features/gaia/companion/gaia_controls.dart:281`, `lib/features/gaia/companion/gaia_menu.dart:251`, `lib/features/gaia/companion/gaia_app.dart:133`, `lib/features/gaia/companion/gaia_app.dart:300`
- **When:** Open the List/Calendar/Journal field on a proposal card. While its menu is open, right-click a text field or message (the new menu arrives before the 150 ms fade-out ends), or start a screen capture, or have the settings panel open or close.
- **Effect:** The field stays lit with its arrow up and ignores every later click until the card is rebuilt from scratch. Enter or Space on the focused field still opens it and clears the state.
- **Cause:** _menu is cleared only in close(), passed as GaiaMenu.onClose. ContextMenuController.removeAny (called by any other controller's show, by _Popups.dismiss and by the panel listener) takes the overlay entry out directly. GaiaMenu then either never ran _close, or its whenCompleteOrCancel callback finds !mounted, so onClose isn't called. The field's controller has no onRemove, so _menu stays non-null, _wasOpen is true on every pointer down and _open returns at once.
- **Suggested fix:** Give the controller an onRemove that clears _menu, or use _menu?.isShown for _wasOpen and the lit state.

<a id="ga-144"></a>
#### GA-144 · Minor · Gaia's menus don't scroll, so entries past the window's height can't be seen or clicked

- **Where:** `lib/features/gaia/companion/gaia_menu.dart:289`, `lib/features/gaia/companion/gaia_menu.dart:344`, `lib/features/gaia/companion/gaia_button.dart:287`, `lib/features/gaia/companion/gaia_memory_card.dart:126`, `lib/features/gaia/companion/gaia_app.dart:1528`, `lib/features/gaia/companion/gaia_controls.dart:246`, `lib/features/gaia/companion/gaia_menu.dart:288`, `lib/features/gaia/companion/gaia_app.dart:2336`
- **When:** Have more projects, memory topics or lists than fit: about 20 in the default 720 px high small floater, about 10 at the 360 px minimum height, fewer when zoomed in. Then open the project crumb, a memory card's + Topic menu, or a proposal's dropdown.
- **Effect:** The menu fills the window's height and its last rows are cut off, with no way to scroll to them. The mouse can't pick those projects or topics; the arrow keys move onto rows that aren't visible. Debug builds report a RenderFlex overflow.
- **Cause:** GaiaMenu caps its size with BoxConstraints.loose(area), but its rows are a plain Column with no scroll view, inside a ring that clips. The callers above list every project, topic or choice without a limit.
- **Caveat:** The row counts (about 20 and 10) are estimates; the project menu also holds up to four more entries, so slightly fewer projects fit.
- **Suggested fix:** Put the rows in a SingleChildScrollView as GaiaPalette does, and bring the focused row into view.

<a id="ga-145"></a>
#### GA-145 · Minor · The aurora on text fields and hovered shells keeps moving when the system asks for reduced motion

- **Where:** `lib/features/gaia/companion/gaia_aurora_edge.dart:115`, `lib/features/gaia/companion/gaia_aurora_edge.dart:173`, `lib/features/gaia/companion/gaia_button.dart:379`
- **When:** Turn off animation effects in Windows, then focus Gaia's composer or any Gaia text field, or hover a menu, notch or toast.
- **Effect:** The coloured lights drift round the edge 30 times a second for as long as the field has focus, while the rest of Gaia (sky, starfield, orb, spinner, tier glyphs) holds still. It also keeps repainting the window.
- **Cause:** _syncSpin runs the clock on _lit, the test flag and TickerMode, and GaiaAuroraLine._sync on t > 0 and TickerMode. Neither reads MediaQuery.disableAnimations. The clock is a Timer.periodic, so Flutter's own shortening of AnimationControllers under reduced motion doesn't reach it.
- **Suggested fix:** Add !MediaQuery.disableAnimationsOf(context) to both run conditions; the edge still lights, standing still, as it already does in tests.

<a id="ga-146"></a>
#### GA-146 · Minor · A notch reopened on the same trigger while still closing doesn't take the keyboard focus

- **Where:** `lib/features/gaia/companion/gaia_notch.dart:296`, `lib/features/gaia/companion/gaia_notch.dart:322`, `lib/features/gaia/companion/gaia_notch.dart:495`, `lib/features/gaia/companion/gaia_notch.dart:531`, `lib/features/gaia/companion/gaia_notch.dart:536`, `lib/features/gaia/companion/gaia_notch.dart:1135`
- **When:** Open the tier picker (or the composer's +), pick an option or close it, and click the same trigger again within the 400 ms closing morph.
- **Effect:** The options show, but the arrows, Enter and Esc go to whatever had the focus before, usually the composer: Enter can send the draft instead of picking a tier. A mouse pick or a click outside still works.
- **Cause:** The bar is clickable while closing (IgnorePointer ignores only while open), so _openItem runs with _shown still set. _Options is keyed by the shown index and keeps its state through the reopen. Focus is only ever moved into the options by the rows' autofocus, and Flutter's Focus applies autofocus once per attachment (_didAutofocus), so lifting ExcludeFocus doesn't focus a row again.
- **Caveat:** Only for the same trigger: opening a different item changes the key, so its options are built afresh and do take the focus.
- **Suggested fix:** Request focus on the item's selected row in _openItem after the frame, or key _Options by a counter raised at each opening.

<a id="ga-147"></a>
#### GA-147 · Cosmetic · Zoomed in or out, the reply orb's flight to the next message starts from the wrong place

- **Where:** `lib/features/gaia/companion/gaia_orb.dart:269`, `lib/features/gaia/companion/gaia_orb.dart:278`, `lib/features/gaia/companion/gaia_orb.dart:290`, `lib/features/gaia/companion/gaia_app.dart:218`
- **When:** Set Gaia's zoom to anything but 100% and send another message in a chat, so the last reply's glyph flies to the new reply.
- **Effect:** The orb jumps before it flies: at 150% it starts half as far again beyond where it was, and at 50% halfway along.
- **Cause:** _RenderFlight takes the distance between two localToGlobal positions, in window pixels, and adds it to the paint offset, which is in the orb's own space. GaiaZoom's Transform.scale then scales that distance again. _track also adds the local _lag to a global position.
- **Suggested fix:** Convert the old global position with globalToLocal and use that as the offset, and track the painted point as localToGlobal(_lag).

### UI consistency

<a id="ga-148"></a>
#### GA-148 · Minor · Text cut at a fixed length can split an emoji, and Flutter then draws the whole text as one replacement character (chat titles, toasts, tool details, quote previews, long-paste preview)

- **Where:** `lib/features/gaia/companion/gaia_controller.dart:8566`, `lib/features/gaia/companion/gaia_controller.dart:12286`, `lib/features/gaia/companion/gaia_controller.dart:12671`, `lib/features/gaia/companion/gaia_controller.dart:12807`, `lib/features/gaia/companion/gaia_app.dart:9128`, `lib/features/gaia/companion/gaia_app.dart:9132`, `lib/features/gaia/companion/gaia_app.dart:8594`, `lib/features/gaia/adapters/gaia_agent_runner.dart:198`, `lib/features/gaia/adapters/gaia_agent_runner.dart:151`, `lib/features/gaia/utility/gaia_utility.dart:971`, `lib/features/gaia/utility/gaia_utility.dart:850`, `lib/features/gaia/companion/gaia_activity_chip.dart:179`, `lib/features/gaia/companion/gaia_paste_card.dart:140`, `lib/features/gaia/companion/gaia_paste_card.dart:141`
- **When:** A side question whose first line is over 120 characters with an emoji across the 120th, or a chat, routine or item title over 60 with one across the 60th.
- **Effect:** The toast's body, or the title until the chat list is read again, shows only the replacement character, and an ArgumentError goes to the log.
- **Cause:** substring counts UTF-16 units and can leave half of a surrogate pair; Flutter's text painting rejects such a string and substitutes the replacement character for the whole span.
- **Caveat:** When the Gaia window isn't visible the toast goes through the pipe as an OS notification (12348) instead, whose rendering wasn't checked.
- **Suggested fix:** One shared clip helper that cuts on whole characters, used at every cited site. tools/gaia_proposals.dart _firstLine already guards against this.

<a id="ga-149"></a>
#### GA-149 · Minor · In the Light theme on the phone, Gaia's uncoloured buttons (Allow, Save, Save all, Show all) are pale grey on cream and hard to see

- **Where:** `lib/features/gaia/companion/gaia_button.dart:101`, `lib/features/gaia/companion/gaia_button.dart:106`, `lib/features/gaia/companion/gaia_card_view.dart:238`, `lib/features/gaia/companion/gaia_proposal_card.dart:188`, `lib/features/gaia/companion/gaia_activity_chip.dart:550`
- **When:** On the phone, set Voyager to Light and open a Gaia chat with an open permission or proposal card.
- **Effect:** Allow / Save / Save all are pale grey on near-white (computed contrast about 1.4:1), while Deny / Turn down, in the error colour, stays clear.
- **Cause:** GaiaButton was made for the dark-only companion: at rest its text is GaiaInk.dim (#D4D4D4) or GaiaInk.muted and its fill white at 5%, with no look at Theme.brightness. The phone page, which follows Voyager's theme, reuses it through GaiaCardView, GaiaProposalCard and the activity chip.
- **Caveat:** The verifying pass computed about 1.25:1 for Allow on the card over the light scaffold.
- **Suggested fix:** Take the resting text and fill from the colour scheme when the theme is light.

<a id="ga-150"></a>
#### GA-150 · Minor · In the Light theme on the phone, code blocks in Gaia replies are mid-grey, so comments and the copy icon vanish and strings and names are hard to read

- **Where:** `lib/features/gaia/companion/gaia_markdown.dart:2896`, `lib/features/gaia/companion/gaia_markdown.dart:2913`, `lib/features/gaia/companion/gaia_markdown.dart:2935`
- **When:** On the phone in Light, open a chat whose reply has a fenced code block.
- **Effect:** The block is mid-grey: comments about 1.0:1, strings 1.3:1, names 1.5:1, keywords 2.4:1. The copy icon is the same grey as the block, so it can't be seen.
- **Cause:** In light the palette is atomOneLight, but its near-white background is still blended with black at 35% (a step meant to darken the dark palette), giving about #A3A3A3. GaiaButton's icon is GaiaInk.muted, #A3A3A3.
- **Caveat:** Not all the text is unreadable: uncoloured code (#383A42) is about 4.5:1.
- **Suggested fix:** Blend the 35% black only for the dark palette, and theme the copy button.

<a id="ga-151"></a>
#### GA-151 · Minor · In the settings panel, Tab can focus Remove and Delete buttons that are invisible until hover, and Enter then acts on them

- **Where:** `lib/features/gaia/companion/settings/gaia_settings_tab.dart:1240`, `lib/features/gaia/companion/settings/gaia_queue_tab.dart:318`, `lib/features/gaia/companion/settings/gaia_setup_tab.dart:326`, `lib/features/gaia/companion/settings/gaia_memories_tab.dart:2598`
- **When:** In the settings panel press Tab through agents, commands, queued prompts or accounts without the mouse over a row, then Enter.
- **Effect:** Focus goes to controls that can't be seen; Enter can remove an agent or command or delete a queued prompt.
- **Cause:** The actions are hidden by opacity 0 and IgnorePointer, which stop the mouse but not focus. Their visibility depends on hover, not on focus inside.
- **Caveat:** For memories, the actions are built only once the row has been hovered (_everHovered, gaia_memories_tab.dart:2598-2609), so untouched rows are not affected.
- **Suggested fix:** Show the actions while one has focus, as the sidebar does.

<a id="ga-152"></a>
#### GA-152 · Minor · The phone shows and lays out a long paste in full where the desktop shows a card

- **Where:** `lib/features/gaia/page/gaia_remote_chat.dart:925`, `lib/domain/models/gaia_models.dart:2700`, `lib/features/gaia/companion/gaia_attachments.dart:60`
- **When:** Send a prompt with a paste of 10,000+ characters or 200+ lines on the desktop, then open the chat on the phone.
- **Effect:** The whole paste fills the user's bubble, to be scrolled past, and is laid out as one SelectableText; the desktop shows a token and a card.
- **Cause:** The bubble uses message.text, which expands pastes, rather than shownText, whose comment says it is for the bubble. The page never renders GaiaPastePart.
- **Caveat:** The long bubble is traced; how slowly it lays out on a phone was not measured.
- **Suggested fix:** Use shownText and GaiaPasteCard.

<a id="ga-153"></a>
#### GA-153 · Minor · In the quit prompt, Cancel stops Gaia's runs and Voyager still quits, and nothing on the prompt says so

- **Where:** `lib/features/gaia/companion/gaia_app.dart:10359`, `lib/features/gaia/companion/gaia_app.dart:10369`, `lib/features/gaia/companion/gaia_controller.dart:12375`, `lib/app/voyager_app.dart:447`
- **When:** Quit Voyager from the tray while a Gaia run is going, then press Cancel to call off the quit.
- **Effect:** The runs are killed and Voyager closes. The first prompt, "Gaia has 1 run in progress", doesn't mention quitting, and nothing offers to stay.
- **Cause:** cancelDrain kills all runs; _settleDrain then sends drained, drain() returns and _quit goes on to destroy the window. In Gaia's dialogs Cancel means back out.
- **Caveat:** The HLD describes the prompt for updates; voyager_app.dart:448-449 says it is for quitting too. The lack of a way to stay is a design limit, not a broken feature.
- **Suggested fix:** Label it "Stop runs and quit", and consider a "Don't quit".

<a id="ga-154"></a>
#### GA-154 · Cosmetic · Card hints start with a stray "or" when no key hint precedes them

- **Where:** `lib/features/gaia/companion/gaia_card_view.dart:206`, `lib/features/gaia/companion/gaia_card_view.dart:212`, `lib/features/gaia/companion/gaia_proposal_card.dart:160`
- **When:** Open a permission or proposal card on the phone, or a question with no options anywhere.
- **Effect:** "or type why not", "or type what to change", "or type an answer" stand as the start of the line.
- **Cause:** The parts are joined with a separator, but the first is left out when sendKey is null or options is empty; the next is always worded "or …".
- **Suggested fix:** Drop "or" when it is the first part.

<a id="ga-155"></a>
#### GA-155 · Cosmetic · For a turned-down device, the text says to "Remove the request" but the button is called "Decline"

- **Where:** `lib/features/gaia/companion/settings/gaia_status_tab.dart:397`, `lib/features/gaia/companion/settings/gaia_status_tab.dart:422`, `lib/features/gaia/companion/settings/gaia_status_tab.dart:150`
- **When:** Status tab on the desktop, with a device whose key this desktop refused.
- **Effect:** The only button's tooltip is Decline (and its failure "Couldn't decline"), though the device was already declined and the text says Remove.
- **Cause:** Tooltip and error test only device.revoked, not refused.
- **Suggested fix:** Use Remove for refused too.

<a id="ga-156"></a>
#### GA-156 · Cosmetic · Counts of one read "1 actions", "The first 1 are not kept" and "1 need you"

- **Where:** `lib/features/gaia/companion/settings/gaia_actions_tab.dart:102`, `lib/features/gaia/page/gaia_page.dart:770`, `lib/features/gaia/companion/gaia_card_view.dart:595`, `lib/features/gaia/companion/settings/gaia_routines_tab.dart:214`
- **When:** An auto run of one action; an action list one over its limit; a routine run with one item waiting on the user.
- **Effect:** Ungrammatical copy; the same card says "1 action" correctly.
- **Cause:** Fixed plural strings; gaia_card_view.dart:569 handles the singular.
- **Caveat:** '1 need you' is asserted by gaia_routines_test.dart:237, so that part has a test to change. The label itself is at gaia_routines_tab.dart:214.
- **Suggested fix:** Handle one in each.

<a id="ga-157"></a>
#### GA-157 · Cosmetic · The desktop Gaia page always says Ctrl+, opens settings, even after that key is changed

- **Where:** `lib/features/gaia/page/gaia_page.dart:232`, `lib/features/gaia/gaia_keybinds.dart:10`
- **When:** Rebind Settings panel in Gaia's Keys, then open the Gaia page in Voyager.
- **Effect:** It names a shortcut that no longer works.
- **Cause:** The combo is a literal; GaiaKeybind.settings is rebindable.
- **Suggested fix:** Show the current combo, or none.

<a id="ga-158"></a>
#### GA-158 · Cosmetic · Gaia mixes 24-hour and 12-hour times

- **Where:** `lib/features/gaia/companion/settings/gaia_actions_tab.dart:87`, `lib/features/gaia/companion/settings/gaia_routines_tab.dart:175`, `lib/features/gaia/page/gaia_page.dart:780`, `lib/features/gaia/page/gaia_page.dart:812`, `lib/features/gaia/tools/gaia_proposals.dart:90`, `lib/features/gaia/page/gaia_page.dart:2472`, `lib/features/gaia/remote/gaia_remote.dart:487`, `lib/features/gaia/companion/gaia_app.dart:6850`, `lib/features/gaia/usage/gaia_usage_limits.dart:55`
- **When:** Compare a chat row or message time with the action log, a routine run or a proposal card.
- **Effect:** The same moment reads 3:05 PM in one place and 15:05 in another.
- **Cause:** Some sites use DateFormat add_Hm / HH:mm, others jm.
- **Caveat:** The proposal label's 24-hour form is written in its doc comment (gaia_proposals.dart:85), so that one was chosen; nothing explains the mix.
- **Suggested fix:** Use one format.

<a id="ga-159"></a>
#### GA-159 · Cosmetic · The same action is spelled "Re-arm" in some places and "Rearm" in others

- **Where:** `lib/features/gaia/companion/gaia_app.dart:10421`, `lib/features/gaia/companion/gaia_app.dart:10395`, `lib/features/gaia/companion/gaia_controller.dart:4231`, `lib/features/gaia/companion/gaia_controller.dart:8209`, `lib/features/gaia/host/gaia_host.dart:2094`, `lib/features/gaia/host/gaia_host.dart:2892`, `lib/features/gaia/page/gaia_status_tab.dart:168`
- **When:** Abort Gaia, then try a side question, a capture key and the phone's Status tab.
- **Effect:** "Rearm to ask." sits above a button labelled "Re-arm".
- **Cause:** Separate literals.
- **Caveat:** Tests assert 'Gaia is aborted. Rearm to save memories.', so those would change with it.
- **Suggested fix:** Pick one spelling.

### Native Windows runner

<a id="ga-160"></a>
#### GA-160 · Minor · A display change while the border shows its closing message leaves the border on screen, and Revoke access doesn't clear it

- **Where:** `windows/runner/gaia_control_border.cpp:1762`, `windows/runner/gaia_control_border.cpp:1769`, `windows/runner/gaia_control_border.cpp:1450`, `windows/runner/gaia_control_border.cpp:1411`, `windows/runner/gaia_control_border.cpp:1428`, `lib/features/gaia/host/gaia_host.dart:1269`, `lib/features/gaia/host/gaia_host.dart:1282`
- **When:** A turn that used the screen ends with the grant still on, and within about 2.65 s the display changes: a resolution change, a monitor plugged in or out, or a full screen game that Gaia closed restoring the desktop resolution.
- **Effect:** The glowing frame and the "Gaia's done" or "Stopped" notch stay over every monitor until another turn uses the screen or Voyager restarts. Pressing Revoke access revokes the grants but the border still stays.
- **Cause:** Finish() sets finishing_ and starts kFinishTimer on the notch window. WM_DISPLAYCHANGE posts WM_APP, which calls Rebuild(). Rebuild() calls Hide(), which clears finishing_ and destroys the notch along with its timer, then builds new windows at full strength. Nothing restarts the finish. On the Dart side _syncBorder recorded _borderLabel = null when it sent the finish, so every later sync with no label, including the one after Revoke, returns early at line 1282 and never sends a hide.
- **Suggested fix:** In the WM_APP handler, when finishing_ was set, either Hide() or rebuild and restore finishing_, finish_start_ and the timer.

<a id="ga-161"></a>
#### GA-161 · Minor · Dropping a tool shim at the moment it connects can crash the companion, because the connection is announced before its threads are stored

- **Status:** hypothesis, needs a run to settle
- **Where:** `windows/runner/gaia_tool_pipe.cpp:194`, `windows/runner/gaia_tool_pipe.cpp:195`, `windows/runner/gaia_tool_pipe.cpp:299`, `lib/features/gaia/tools/gaia_tool_pipe.dart:59`
- **When:** A --gaia-mcp shim connects that no bound run started, for example as its Codex exec turn is being stopped and unbound, and Dart's drop reaches the runner before the acceptor thread has assigned both reader and writer.
- **Effect:** The companion process terminates, ending every run in progress; the main instance relaunches it.
- **Cause:** The acceptor calls Push(kConnected) and only then assigns connection->reader and connection->writer. Dart answers an unknown shim with 'drop' at once. Drop() can then see joinable() false, skip the joins, and close the pipe and stop handles. The acceptor goes on to start both threads on closed handles; when they return and the last shared_ptr goes, ~Connection destroys joinable std::threads, which calls std::terminate. The thread members are also read and written on two threads with no lock.
- **Suggested fix:** Start both threads before Push(kConnected), under a lock that Drop also takes, or have the reader thread push kConnected itself.

<a id="ga-162"></a>
#### GA-162 · Minor · GaiaPipe::Close can miss waking its writer thread and hang Voyager's platform thread

- **Where:** `windows/runner/gaia_pipe.cpp:313`, `windows/runner/gaia_pipe.cpp:316`, `windows/runner/gaia_pipe.cpp:465`, `windows/runner/gaia_tool_pipe.cpp:131`, `lib/features/gaia/host/gaia_host.dart:583`
- **When:** Close() runs, on quit or at the start of a companion relaunch, in the instant the writer thread has checked its wait condition and found nothing to do but isn't asleep yet, such as just after a frame was sent.
- **Effect:** Voyager freezes. On quit the process stays alive holding the single-instance mutex, so it can't be started again until it is killed.
- **Cause:** The writer waits on wake_writer_ with a condition that reads the stop_ event. Close() calls SetEvent(stop_) and notify_one() without holding mutex_. If both land between the condition's check and the wait, the notification is lost, nothing else notifies, and writer_.join() never returns.
- **Caveat:** At a relaunch the writer has normally been asleep for seconds, so quit just after a frame was sent is the realistic case.
- **Suggested fix:** Set stop_ under mutex_ in Close(), as the tool pipe does.

<a id="ga-163"></a>
#### GA-163 · Minor · StartCompanion reports success for a companion that is alive but disconnected, so nothing reconnects it

- **Status:** hypothesis, needs a run to settle
- **Where:** `windows/runner/gaia_pipe.cpp:177`, `windows/runner/gaia_pipe.cpp:451`, `lib/features/gaia/host/gaia_host.dart:1049`, `lib/features/gaia/host/gaia_host.dart:1067`, `lib/features/gaia/host/gaia_host.dart:3012`
- **When:** Either the user opens a chat or panel in the moment between the companion's pipe closing and its process ending, or the companion sends a frame over 64 MB, which makes the main instance stop reading while the companion lives on.
- **Effect:** In the first case that request is held and Gaia doesn't come back until the user asks again. In the second, Gaia stays unreachable until its process is killed or Voyager restarts.
- **Cause:** The early return tests only that the process is running and stop_ is set. stop_ stays set after a disconnect, until Close(). With connected_ false it pushes no event and returns the PID, so _launch() sees a nonzero PID and schedules no retry, and _sendOrLaunch has already cancelled the pending _relaunch timer. After an oversized frame ReadLoop just breaks and leaves the pipe handle open, so the companion isn't told either.
- **Caveat:** _companionUp (gaia_host.dart:3010), used for remote requests, cancels the timer in the same way and then gives up after 30 s.
- **Suggested fix:** Keep a flag for a finished reader; when it is set, close the pipe and relaunch, ending the old process if it is still running.

<a id="ga-164"></a>
#### GA-164 · Minor · After Win+L or Ctrl+Alt+Del in an Auto session, tapping a modifier alone isn't noticed as the user stepping in

- **Where:** `windows/runner/gaia_user_input.cpp:63`, `windows/runner/gaia_user_input.cpp:67`, `windows/runner/gaia_user_input.cpp:161`, `windows/runner/gaia_user_input.cpp:187`, `lib/features/gaia/host/gaia_os_control.dart:517`
- **When:** During an Auto session the user locks the PC with Win+L, unlocks it, then taps Alt alone in the window Gaia is working in.
- **Effect:** The tap isn't counted, so Gaia carries on in that window instead of stopping. This goes on for every lone modifier tap until the key that was held at the lock is pressed and released again, and that tap is missed too. Ordinary keys and clicks still count.
- **Cause:** g_modifier_tap keeps the first modifier down until its key up. On Win+L the Win key goes up on the lock screen, where the hook doesn't see it, so state.vk stays VK_LWIN with other = true. Any other modifier then fails vk == state.vk and is never a tap. KeyboardProc corrects this same missed key up for g_switch_keys.win, with a comment naming Win+L, but not for g_modifier_tap.
- **Suggested fix:** In KeyboardProc, clear g_modifier_tap when its key is no longer down by GetAsyncKeyState, before handling the event.
