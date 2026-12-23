# Mobile Code Audit

**Date:** 2026-12-23 · **Code audited:** the working tree on `main` at `39dad8f6`, uncommitted changes included · **Target:** Voyager on Android (OnePlus 12R sizes: 361 dp wide in portrait, about 800 × 360 dp in landscape)

## Summary

**245 distinct findings: 0 critical, 29 major, 185 minor, 31 cosmetic.** 220 were traced through the code from trigger to effect; 25 are hypotheses that need a run, and say so. **None were reproduced on the phone.** No app code was changed.

- **Severity:** critical = data loss, a security hole or a crash in ordinary use. Major = a feature fails, misleads or loses content in realistic use. Minor = an edge case, or recoverable. Cosmetic = looks only.
- **Reach:** 128 affect only Android or phone layouts. The other 117 are in shared code, so the desktop has them too.
- **New only:** checked against `qa/BUGS.md` (BUG-001 to 816) and `GAIA_CODE_AUDIT.md`. Where a logged bug was fixed in one place and missed in another, the entry names it.
- **Analyzer:** `flutter analyze lib` gives no errors. The test suite was not run.
- **IDs:** MA-NNN are this report's own. Nothing was added to `qa/BUGS.md`.

### Major findings

Roughly in the order I would fix them.

| ID | Finding | Main location |
|---|---|---|
| [MA-001](#ma-001) | An edit to a task or a finance record made while a sync pull is running can be overwritten by the older cloud copy | `lib/core/sync/remote_sync_service.dart:4336` |
| [MA-036](#ma-036) | Editing a task's title and then its notes leaves the list showing the old title, and later actions on that row write the old title back | `lib/features/todo/todo_edit_panel.dart:468` |
| [MA-038](#ma-038) | A task panel left open while another device renames the task writes the old title back on Back or when the app is hidden | `lib/features/todo/todo_edit_panel.dart:223` |
| [MA-048](#ma-048) | The calendar to-do popup writes its old copy back on Back or tap-outside, undoing changes made on another device and even a deletion | `lib/features/calendar/calendar_todo_panel.dart:197` |
| [MA-096](#ma-096) | Finishing a cheat-sheet edit writes back stale text for every row on screen, undoing edits synced from another device | `lib/features/leetcode/leetcode_cheat_sheet.dart:284` |
| [MA-097](#ma-097) | The cheat sheet never reloads after a sync pull, account switch, backup restore or Trash restore | `lib/app/providers.dart:2008` |
| [MA-013](#ma-013) | A daily or weekly reminder rings once and then stops until Voyager is opened again, because only the next occurrence is ever handed to Android | `lib/core/reminders/reminder_engine.dart:485` |
| [MA-014](#ma-014) | Reminders made on the PC never show as notifications on a phone that hasn't been asked for the notification permission, and nothing in the app's normal flow says so | `lib/core/reminders/reminder_engine.dart:702` |
| [MA-046](#ma-046) | Editing one occurrence, or this and all future, of a repeating event that has a reminder drops the reminder from the edited part | `lib/domain/services/calendar_recurrence_editing.dart:119` |
| [MA-037](#ma-037) | Rescheduling a repeating task in the edit panel doesn't move its repeat, so completing it jumps back to the old day | `lib/features/todo/todo_edit_panel.dart:679` |
| [MA-047](#ma-047) | Moving a repeating event that uses chosen weekdays does not move it, and can bring deleted occurrences back | `lib/domain/services/recurrence_engine.dart:98` |
| [MA-140](#ma-140) | Completing a set of an exercise done out of order throws the wheels back to the first unfinished exercise, so the next "Complete set" logs the wrong lift | `lib/features/workout/workout_session_controller.dart:533` |
| [MA-142](#ma-142) | Swiping to scroll the plan picks up an exercise card instead, and letting go can move it to another day | `lib/features/workout/workout_day_column.dart:405` |
| [MA-066](#ma-066) | With the week set to start on Sunday, a weekly tracker's detail calendar shows every logged week as empty, and a value entered there shows nowhere else | `lib/features/analytics/analytics_page.dart:6461` |
| [MA-067](#ma-067) | Editing a tracker twice from its detail popup silently undoes the first edit | `lib/features/analytics/analytics_page.dart:5265` |
| [MA-177](#ma-177) | A message typed in a Gaia chat on the phone is thrown away when you leave the chat, with no warning and no draft | `lib/features/gaia/page/gaia_remote_chat.dart:71` |
| [MA-022](#ma-022) | On the phone the journal editor's Weather menu opens as a 36 dp square, so the weather can't be chosen | `lib/features/journal/journal_page.dart:3272` |
| [MA-160](#ma-160) | "Save as…" in the image viewer does nothing on Android | `lib/core/media/widgets/media_lightbox.dart:481` |
| [MA-159](#ma-159) | Lightbox "Copy image" reports success, but the clipboard points at a provider the app never declares | `lib/core/media/widgets/media_lightbox.dart:441` |
| [MA-196](#ma-196) | 'Save a copy' of an automatic backup loads the whole ZIP into memory, the crash path Export Backup was moved off | `lib/features/settings/backup_list_dialog.dart:231` |
| [MA-161](#ma-161) | **Hypothesis.** Vault auto-lock may not run while the phone sleeps | `lib/features/notifications/secure_vault_session.dart:27` |
| [MA-045](#ma-045) | In Week view, scrolling the hour grid with a finger that rests briefly on an empty slot opens a New event popup | `lib/features/calendar/calendar_week_timeline.dart:676` |
| [MA-099](#ma-099) | After typing in the scratch pad, hiding the keyboard with Back leaves grading and cram swipes dead | `lib/features/leetcode/leetcode_scratch_host.dart:112` |
| [MA-100](#ma-100) | A Study deck's due count and Study button don't update as cards come due, so it can say "Nothing due" while the Hub says 5 due | `lib/app/providers.dart:1680` |
| [MA-098](#ma-098) | Expanded scratch editor and cheat sheet ignore the soft keyboard, so the lower half of the code is typed blind | `lib/features/leetcode/leetcode_scratch_pad.dart:463-469` |
| [MA-141](#ma-141) | Form cues, and the lower set fields, are typed blind behind the keyboard in the exercise detail and workout history sheets | `lib/features/workout/exercise_detail_view.dart:226` |
| [MA-085](#ma-085) | Finance: the category manager sheet doesn't scroll, so with many categories (or three in landscape) the lower rows and New category can't be reached | `lib/features/finance/finance_analytics_view.dart:1604` |
| [MA-118](#ma-118) | Episodes and other child units cannot be reordered on a phone | `lib/features/rankings/rankings_child_list.dart:469` |
| [MA-119](#ma-119) | A queued Rankings entry cannot be deleted, moved to In progress or have its gallery opened on a phone | `lib/features/rankings/rankings_page.dart:991` |

### Patterns worth fixing together

1. **Old copies written back over newer data.** A panel, popup or pull keeps the row it started with and later saves it whole. The biggest risk here, because sync spreads the old value: [MA-001](#ma-001), [MA-036](#ma-036), [MA-038](#ma-038), [MA-048](#ma-048), [MA-096](#ma-096), [MA-067](#ma-067), [MA-205](#ma-205), [MA-024](#ma-024), [MA-093](#ma-093).
2. **Repeating items lose part of themselves when edited.** [MA-046](#ma-046), [MA-049](#ma-049), [MA-050](#ma-050), [MA-051](#ma-051), [MA-047](#ma-047), [MA-037](#ma-037).
3. **Reminders that don't ring.** [MA-013](#ma-013), [MA-014](#ma-014), [MA-018](#ma-018), [MA-153](#ma-153).
4. **Fixed in one place, missed in its sibling.** [MA-048](#ma-048), [MA-196](#ma-196), [MA-160](#ma-160), [MA-142](#ma-142), [MA-102](#ma-102), [MA-111](#ma-111), [MA-121](#ma-121), [MA-225](#ma-225), [MA-230](#ma-230), [MA-237](#ma-237), [MA-239](#ma-239), [MA-086](#ma-086), [MA-112](#ma-112), [MA-023](#ma-023), [MA-101](#ma-101).
5. **Landscape with the keyboard up leaves no room.** A shared scrolling dialog body would fix most of these: [MA-202](#ma-202), [MA-203](#ma-203), [MA-233](#ma-233), [MA-234](#ma-234), [MA-172](#ma-172), [MA-173](#ma-173), [MA-028](#ma-028), [MA-029](#ma-029), [MA-134](#ma-134), [MA-105](#ma-105), [MA-106](#ma-106), [MA-107](#ma-107), [MA-150](#ma-150), [MA-151](#ma-151), [MA-236](#ma-236), [MA-238](#ma-238), [MA-244](#ma-244), [MA-081](#ma-081), [MA-187](#ma-187), [MA-220](#ma-220).
6. **Fields typed blind behind the keyboard.** [MA-098](#ma-098), [MA-141](#ma-141), [MA-186](#ma-186), [MA-226](#ma-226).
7. **Back does the wrong thing.** It ignores the open layer: [MA-143](#ma-143), [MA-039](#ma-039), [MA-019](#ma-019). Or it drops typed text without asking: [MA-177](#ma-177), [MA-008](#ma-008), [MA-208](#ma-208), [MA-074](#ma-074), [MA-075](#ma-075), [MA-174](#ma-174).
8. **No touch route, because the control waits for a mouse or a key.** [MA-118](#ma-118), [MA-119](#ma-119), [MA-077](#ma-077), [MA-144](#ma-144), [MA-099](#ma-099), [MA-222](#ma-222).
9. **A swipe drags an item instead of scrolling.** [MA-142](#ma-142), [MA-163](#ma-163), [MA-206](#ma-206).
10. **Timers that may stop while the phone sleeps.** One phone test could settle several: [MA-161](#ma-161), [MA-162](#ma-162), [MA-146](#ma-146), [MA-217](#ma-217).
11. **Touch targets under 48 dp**, beyond those in BUG-809: [MA-155](#ma-155), [MA-131](#ma-131), [MA-245](#ma-245), [MA-188](#ma-188), [MA-192](#ma-192), [MA-059](#ma-059), [MA-175](#ma-175), [MA-207](#ma-207), [MA-094](#ma-094).
12. **Raw stored colours in the light theme.** [MA-043](#ma-043), [MA-044](#ma-044), [MA-065](#ma-065).

### Needs a decision from Juno

- [MA-241](#ma-241): should rolling the hour wheel past 12 move the date?
- [MA-243](#ma-243): should a tap outside a popover in the Jobs Track form also press what is under it on a phone? A code comment says this is deliberate for the seasons popover, for a mouse click.
- Not counted as a finding: a Gaia push that arrives while Voyager is in front shows nothing. `GAIA_HLD.md:2547` records this but doesn't say it was chosen.
- Not counted as a finding: "Hide completed tasks" doesn't apply to All tasks. `TODO_LIST_SEARCH_HLD.md:134` documents it; only the setting's wording leaves it out.

### Hypotheses, and what would settle them

| ID | Severity | Finding | Check |
|---|---|---|---|
| [MA-004](#ma-004) | minor | A restored job application can lose its status timeline when the pull applies the old deletion of its events | The missing check is certain; whether the loss happens depends on timing. Firestore overlays its own queued writes on what it lists, so the pull sees the old deletions only if the restore's upload is still held by the app's write gate or outbox. A sync test that applies a version N deletion over a version N+1 restored event would settle the first half. |
| [MA-005](#ma-005) | minor | A long addition made on one device can vanish from an entry when another device's short offline edit uploads after it | The guard's behaviour is read from the code; the upload-before-pull order was not confirmed. A two-client merger test with a short snapshot stamped after a long insert would settle it. |
| [MA-011](#ma-011) | minor | The read of every operation log still stops at a short page, the case the BUG-816 change guards against elsewhere | Narrow, and it rests on the SDK returning a short page rather than refilling it, as the _pages comment says. A test against the Firestore emulator with a pending delete would settle it. |
| [MA-016](#ma-016) | minor | In landscape on the phone, three due reminders with notes or long titles, or more than three, can run off the top of the screen, where the card a tapped notification asked for sits | Heights are estimated; three short reminders probably fit. |
| [MA-017](#ma-017) | minor | Tapping a reminder notification that launches Voyager doesn't highlight its card, and with more than three due the tapped reminder may not be shown at all | Depends on the tap being delivered before sign-in is restored, which the code order makes very likely (plugin init versus database open plus account admission). MOBILE_TEST_PLAN.md M4 lists cold notification taps as never run; one tap on the phone settles it. |
| [MA-018](#ma-018) | minor | Taking back the 'Alarms & reminders' permission silently drops every scheduled reminder until Voyager is next opened | Relies on documented Android behaviour. Check: appops set SCHEDULE_EXACT_ALARM deny (or the system switch), then dumpsys alarm. |
| [MA-028](#ma-028) | minor | In landscape the Edit quote and Browse quotes dialogs have no room left once the keyboard opens | Sizes are estimates from Material defaults; open both in landscape to confirm. |
| [MA-042](#ma-042) | minor | Trash in landscape at a large font may leave no room for its list | BUG-770 found landscape fine at font 1.0; large font there wasn't recorded. A screenshot or widget test at 800x360 and font 2.0 settles it. |
| [MA-134](#ma-134) | minor | In landscape with the keyboard up, the map's entry picker and the offline-area dialog have no room for their list or map | Height estimated, not measured. Same family as BUG-717, which covers the Jobs page. |
| [MA-136](#ma-136) | cosmetic | The Rankings search box is squeezed to about seven visible characters on a phone when the List and Map buttons show | Widths estimated from padding and typical text sizes. |
| [MA-137](#ma-137) | cosmetic | Field names in Manage rankings are cut to a few letters on a phone | Widths estimated, not measured. |
| [MA-146](#ma-146) | minor | After the screen was off during a rest, the workout's rest timer can end late and play its sound long after the rest was over | Depends on Dart timers not advancing in deep sleep. The BUG-727 fix added the notification but not this. |
| [MA-161](#ma-161) | major | Vault auto-lock may not run while the phone sleeps | Timer behaviour in deep sleep was not tested here. To settle it: unlock, unplug, screen off for over 30 minutes, reopen. |
| [MA-162](#ma-162) | minor | A copied secure note may stay on the clipboard well past 30 seconds if the phone is locked or the app is frozen | BUG-419 was checked with the app running. Settle it by copying, locking the phone for a few minutes, then reading the clipboard. |
| [MA-190](#ma-190) | minor | The cloud forecast record never drops old days, so after a year or so of daily use the weather forecast could stop updating | The missing cleanup is certain from the code. When it breaks is an estimate: about 8 periods a day of 6 indexed fields each would reach 40,000 index entries in roughly 14 months. Count the keys in the live document to check. |
| [MA-194](#ma-194) | cosmetic | Numbers in Gaia's numbered lists wrap onto two lines at a large system font size | Worked out from an assumed digit width of 0.6 em. A widget test with the real font at 1.5 and 2.0 would settle it. |
| [MA-198](#ma-198) | minor | Daily backup check loads every kept backup, photos included, fully into memory | Not measured. It depends on library size and the phone's free memory; small libraries are fine. |
| [MA-200](#ma-200) | minor | Exporting a backup over an existing, larger file can leave the old file's last bytes on the end, giving a ZIP that will not open | Depends on the document provider: some truncate anyway, and some save under a new name instead of overwriting. Settle by exporting over a larger dummy file on the phone and comparing sizes. |
| [MA-201](#ma-201) | minor | Moving to a new phone with Android's transfer or backup copies Voyager's device identity, so two phones can write journal text under the same operation ids | No backup or transfer was run, and a store with media over 25 MB may not be backed up to the cloud at all (media/ isn't excluded either); device transfer has no such cap. Check with adb shell bmgr backupnow and a restore, comparing the device id on the Dev page. |
| [MA-209](#ma-209) | minor | Dragging the petal or rest-length sliders saves the settings and rebuilds the app's pages on every step | Not measured. A frame-time capture during a drag would settle it. Cloud uploads go through a scheduler, so they are not one per step. |
| [MA-210](#ma-210) | minor | Copying a long Dev log on the phone probably does nothing, with no message | Copy a log of more than 1 MB on the phone to check that Android rejects it. The sync compare and journal logs share the pattern. |
| [MA-226](#ma-226) | minor | The # tag popup is placed without regard to the keyboard and is not re-placed when the page moves | The code path is traced, but how much is covered depends on where the sheet scrolls the field. Settle it by typing # in the finance Tags field on the phone with 5+ tags. Fields on shell pages are less affected, as the page body resizes above the keyboard. |
| [MA-241](#ma-241) | minor | Rolling the hour wheel past 12 moves the date by a day, and correcting AM/PM afterwards does not move it back | The code path is traced. What is uncertain is intent: moving into the next day may be wanted when crossing midnight. Juno's answer on that settles it. The date-and-time picker does show the new day on its calendar. |
| [MA-243](#ma-243) | minor | In the Jobs Track form, a tap outside an open status, date or seasons popover also presses what is under it on a phone | The tap-through is traced. Intent on a phone is not: a comment at jobs_track_modal.dart:952 says it is deliberate for seasons, so that Save lands in one click. That comment describes a mouse click. |
| [MA-244](#ma-244) | minor | The custom repeat editor does not scroll, so in landscape with the keyboard up its Done button is cut off | Heights are estimates. Opening it on the phone in landscape with the interval field focused settles it. Closing the keyboard brings Done back. |

### Batch plan

All 245 findings in 27 batches, one batch per chat: the serious ones first (batches 1–8 hold every major), then by area. Related findings share a batch, so the numbers aren't in order.

For each finding:

1. Read its full entry, the **Caveat** included, then confirm the bug is still in the current code. Line numbers drift as fixes land, so go by function name and cause.
2. **Hypothesis** means reproduce it before changing anything. **Needs Juno's decision** means ask first.
3. Fix it, with a regression test where practical.
4. Tick its box. If it's skipped or turns out wrong, tick it and add why at the end of its line.

#### Batch 1: Old copies written back over newer data

- [ ] [MA-001](#ma-001) (major): An edit to a task or a finance record made while a sync pull is running can be overwritten by the older cloud copy
- [ ] [MA-036](#ma-036) (major): Editing a task's title and then its notes leaves the list showing the old title, and later actions on that row write the old title back
- [ ] [MA-038](#ma-038) (major): A task panel left open while another device renames the task writes the old title back on Back or when the app is hidden
- [ ] [MA-048](#ma-048) (major): The calendar to-do popup writes its old copy back on Back or tap-outside, undoing changes made on another device and even a deletion
- [ ] [MA-096](#ma-096) (major): Finishing a cheat-sheet edit writes back stale text for every row on screen, undoing edits synced from another device
- [ ] [MA-097](#ma-097) (major): The cheat sheet never reloads after a sync pull, account switch, backup restore or Trash restore
- [ ] [MA-067](#ma-067) (major): Editing a tracker twice from its detail popup silently undoes the first edit
- [ ] [MA-205](#ma-205) (minor): Settings dialogs save the settings as they were when opened, undoing changes that synced in meanwhile
- [ ] [MA-023](#ma-023) (minor): Deleting an entry or dream just after closing it in Search can bring it back, because the publish still running writes the live copy over the deletion
- [ ] [MA-024](#ma-024) (minor): On the Dreams page, a title or sticky note changed on another device while a different field of that dream is being edited is not shown, and is then overwritten with the old text
- [ ] [MA-093](#ma-093) (minor): Saving the asset sheet brings back an asset deleted on another device while the sheet was open

#### Batch 2: Reminders that don't ring, and repeating items

- [ ] [MA-013](#ma-013) (major): A daily or weekly reminder rings once and then stops until Voyager is opened again, because only the next occurrence is ever handed to Android
- [ ] [MA-014](#ma-014) (major): Reminders made on the PC never show as notifications on a phone that hasn't been asked for the notification permission, and nothing in the app's normal flow says so
- [ ] [MA-046](#ma-046) (major): Editing one occurrence, or this and all future, of a repeating event that has a reminder drops the reminder from the edited part
- [ ] [MA-047](#ma-047) (major): Moving a repeating event that uses chosen weekdays does not move it, and can bring deleted occurrences back
- [ ] [MA-037](#ma-037) (major): Rescheduling a repeating task in the edit panel doesn't move its repeat, so completing it jumps back to the old day
- [ ] [MA-018](#ma-018) (minor, **hypothesis**): Taking back the 'Alarms & reminders' permission silently drops every scheduled reminder until Voyager is next opened
- [ ] [MA-153](#ma-153) (minor): A phone that received the "Rest timer" setting through sync is never asked for notification permission, so rests end silently in the background
- [ ] [MA-049](#ma-049) (minor): Changing the bell together with "This event only", or then cancelling the prompt, still changes the reminder for the whole series
- [ ] [MA-050](#ma-050) (minor): Moving a repeating event to another date with "This and all future" brings back occurrences that were deleted or edited separately
- [ ] [MA-051](#ma-051) (minor): After "This and all future", deleting the new series leaves its separately edited occurrences behind

#### Batch 3: Saving and copying images and backups, and the vault lock

- [ ] [MA-160](#ma-160) (major): "Save as…" in the image viewer does nothing on Android
- [ ] [MA-159](#ma-159) (major): Lightbox "Copy image" reports success, but the clipboard points at a provider the app never declares
- [ ] [MA-196](#ma-196) (major): 'Save a copy' of an automatic backup loads the whole ZIP into memory, the crash path Export Backup was moved off
- [ ] [MA-200](#ma-200) (minor, **hypothesis**): Exporting a backup over an existing, larger file can leave the old file's last bytes on the end, giving a ZIP that will not open
- [ ] [MA-198](#ma-198) (minor, **hypothesis**): Daily backup check loads every kept backup, photos included, fully into memory
- [ ] [MA-161](#ma-161) (major, **hypothesis**): Vault auto-lock may not run while the phone sleeps
- [ ] [MA-162](#ma-162) (minor, **hypothesis**): A copied secure note may stay on the clipboard well past 30 seconds if the phone is locked or the app is frozen
- [ ] [MA-166](#ma-166) (minor): Typing on the soft keyboard doesn't count as vault activity
- [ ] [MA-165](#ma-165) (minor): The check-in note dialog stays open and readable after the vault locks, then drops the edit

#### Batch 4: Workout: logging sets and editing the plan

- [ ] [MA-140](#ma-140) (major): Completing a set of an exercise done out of order throws the wheels back to the first unfinished exercise, so the next "Complete set" logs the wrong lift
- [ ] [MA-142](#ma-142) (major): Swiping to scroll the plan picks up an exercise card instead, and letting go can move it to another day
- [ ] [MA-141](#ma-141) (major): Form cues, and the lower set fields, are typed blind behind the keyboard in the exercise detail and workout history sheets
- [ ] [MA-147](#ma-147) (minor): A typed set count is ignored unless its small check or the keyboard Done key is pressed, and the field goes on showing the wrong number
- [ ] [MA-148](#ma-148) (minor): Unticking a completed set to correct it leaves the wheels on a different set, so the correction changes the wrong one
- [ ] [MA-149](#ma-149) (minor): A double tap on Complete set logs two sets
- [ ] [MA-154](#ma-154) (minor): In "Edit sets and drops", spinning weight and reps together can stop a wheel and put it back a step
- [ ] [MA-152](#ma-152) (minor): The keyboard's Next key closes the keyboard instead of moving from weight to reps
- [ ] [MA-156](#ma-156) (minor): "Skip exercise" and "Remove set" delete sets on one tap with no confirmation or undo
- [ ] [MA-145](#ma-145) (minor): Saving a workout exercise with an empty name does nothing and gives no message

#### Batch 5: Controls that don't work by touch

- [ ] [MA-022](#ma-022) (major): On the phone the journal editor's Weather menu opens as a 36 dp square, so the weather can't be chosen
- [ ] [MA-045](#ma-045) (major): In Week view, scrolling the hour grid with a finger that rests briefly on an empty slot opens a New event popup
- [ ] [MA-118](#ma-118) (major): Episodes and other child units cannot be reordered on a phone
- [ ] [MA-119](#ma-119) (major): A queued Rankings entry cannot be deleted, moved to In progress or have its gallery opened on a phone
- [ ] [MA-085](#ma-085) (major): Finance: the category manager sheet doesn't scroll, so with many categories (or three in landscape) the lower rows and New category can't be reached
- [ ] [MA-129](#ma-129) (minor): A long press on a row's score silently erases it, while a long press anywhere else on the row opens the menu
- [ ] [MA-076](#ma-076) (minor): Tapping a square of a built-in heatmap row (Journal Entries) does nothing on the phone
- [ ] [MA-077](#ma-077) (minor): A tracker's Statistics dialog can't be opened by touch, so Total, First logged and Last logged are unreachable on the phone
- [ ] [MA-144](#ma-144) (minor): Workout charts and the hourly weather chart show their values only on mouse hover

#### Batch 6: Study and LeetCode rounds

- [ ] [MA-098](#ma-098) (major): Expanded scratch editor and cheat sheet ignore the soft keyboard, so the lower half of the code is typed blind
- [ ] [MA-099](#ma-099) (major): After typing in the scratch pad, hiding the keyboard with Back leaves grading and cram swipes dead
- [ ] [MA-100](#ma-100) (major): A Study deck's due count and Study button don't update as cards come due, so it can say "Nothing due" while the Hub says 5 due
- [ ] [MA-102](#ma-102) (minor): A resumed LeetCode Study round serves problems already reviewed on another device and can undo newer ratings
- [ ] [MA-111](#ma-111) (minor): A LeetCode problem deleted during a round and brought back with Undo or from the Trash never returns to that round
- [ ] [MA-157](#ma-157) (minor): Leaving a Study, Cram or LeetCode session before its cards have loaded erases the saved round it was about to resume
- [ ] [MA-103](#ma-103) (minor): Resuming the Hub's Study round loses the Previous-card history for cards already graded
- [ ] [MA-104](#ma-104) (minor): Deleting a card from the editor during a Study session can show the next card answer-first, and Undo doesn't return it to the round
- [ ] [MA-110](#ma-110) (minor): One tap on "Remove solution" or "Remove example" in the Track form deletes the typed code with no Undo

#### Batch 7: Analytics: tracker values

- [ ] [MA-066](#ma-066) (major): With the week set to start on Sunday, a weekly tracker's detail calendar shows every logged week as empty, and a value entered there shows nowhere else
- [ ] [MA-068](#ma-068) (minor): Changing a sparkline tracker from daily to monthly lets one old daily reading pose as the month's value, and editing the month overwrites it
- [ ] [MA-069](#ma-069) (minor): A number typed in the inbox's Log stats is lost if the section is folded before Save
- [ ] [MA-070](#ma-070) (minor): A Dropdown tracker's options are wiped by editing it while it is temporarily another type
- [ ] [MA-071](#ma-071) (minor): Renaming a Dropdown tracker's option cuts its past entries loose: the statistics show 0 for the renamed option
- [ ] [MA-072](#ma-072) (minor): A sparkline ignores readings older than its window and draws a false 0 up to the first one inside it
- [ ] [MA-073](#ma-073) (minor): A tracker reordered on another device keeps its old place on the phone until the app restarts
- [ ] [MA-078](#ma-078) (minor): Clearing a logged number in the inbox and pressing Save does nothing, and the old number comes back
- [ ] [MA-079](#ma-079) (minor): The inbox accepts a negative number that Analytics can't: editing it in the popover wipes the field, and closing then deletes the reading
- [ ] [MA-080](#ma-080) (minor): Future days can be logged from a tracker's detail calendar, though the inbox and counters refuse them

#### Batch 8: Gaia chat on the phone

- [ ] [MA-177](#ma-177) (major): A message typed in a Gaia chat on the phone is thrown away when you leave the chat, with no warning and no draft
- [ ] [MA-178](#ma-178) (minor): A message the desktop refuses can't be copied, edited or sent again: it stays only as dead text in a faded bubble that disappears when you leave the chat
- [ ] [MA-179](#ma-179) (minor): Tapping Allow, Deny, Save or an answer on a card gives no sign it registered, and a second tap puts a red error under a request that went through
- [ ] [MA-180](#ma-180) (minor): Scrolled up in a Gaia chat on the phone, the text you are reading keeps sliding away while a reply streams
- [ ] [MA-181](#ma-181) (minor): A chat whose desktop crashed or lost power mid-reply shows as Running in the phone's chat list, with Delete turned off, until that desktop comes back
- [ ] [MA-182](#ma-182) (minor): After signing out on the phone, it can still show notifications with text from the old account's Gaia replies
- [ ] [MA-183](#ma-183) (minor): With no desktop online the phone composer's tier picker is dead: it always reads Auto, and picking a tier or /deep does nothing
- [ ] [MA-184](#ma-184) (minor): Tapping a recalled memory in a chat opened from Voyager's Search drops you back on the Search page and shows no memory
- [ ] [MA-185](#ma-185) (minor): Unsaved GAIA.md, name or router text on the phone's Gaia Settings tab is lost when you tap another Gaia tab
- [ ] [MA-189](#ma-189) (minor): Deleting a queued prompt, a slash command or an agent on the phone happens on one tap, with no undo or confirmation
- [ ] [MA-020](#ma-020) (minor): Tapping a Gaia push for a chat that is already open stacks a second copy of it, so Back returns to the same chat

#### Batch 9: Sync and conflicts

- [ ] [MA-002](#ma-002) (minor): Turning off "Use limit" on a Number tracker never reaches the user's other devices
- [ ] [MA-003](#ma-003) (minor): A task added offline to a list that another device deleted ends up live but not shown anywhere
- [ ] [MA-004](#ma-004) (minor, **hypothesis**): A restored job application can lose its status timeline when the pull applies the old deletion of its events
- [ ] [MA-005](#ma-005) (minor, **hypothesis**): A long addition made on one device can vanish from an entry when another device's short offline edit uploads after it
- [ ] [MA-006](#ma-006) (minor): Resolving a sync conflict without a connection spins for up to 45 seconds and then does nothing, with no message
- [ ] [MA-007](#ma-007) (minor): A conflict in a dream is never shown on the Dreams page, and elsewhere it is labelled a "Todo task"
- [ ] [MA-008](#ma-008) (minor): Text typed into the conflict dialog's manual merge is lost by a tap outside, Back, or a failed "Delete from Firestore"
- [ ] [MA-009](#ma-009) (minor): Settings changes and inbox notes made offline can stop syncing for good after a week without a connection
- [ ] [MA-011](#ma-011) (minor, **hypothesis**): The read of every operation log still stops at a short page, the case the BUG-816 change guards against elsewhere
- [ ] [MA-012](#ma-012) (cosmetic): On a phone the conflict dialog's two versions are squeezed into columns about 85 dp wide and padded with raw field names

#### Batch 10: Accounts, uploads, backup and saved settings

- [ ] [MA-010](#ma-010) (minor): After signing into another account, the previous account's unsaved transaction, note or event edit is still there
- [ ] [MA-164](#ma-164) (minor): Check-in photo uploads interrupted by leaving the app stay queued until some later trigger
- [ ] [MA-176](#ma-176) (minor): Images picked for journals, dreams and to-dos leave a plain copy in the app's cache
- [ ] [MA-197](#ma-197) (minor): Automatic backup never runs if every visit to the app is shorter than 30 seconds, and nothing says so
- [ ] [MA-201](#ma-201) (minor, **hypothesis**): Moving to a new phone with Android's transfer or backup copies Voyager's device identity, so two phones can write journal text under the same operation ids
- [ ] [MA-204](#ma-204) (minor): Pressing Back during a backup restore removes the guard that blocks input, and anything typed then is lost
- [ ] [MA-190](#ma-190) (minor, **hypothesis**): The cloud forecast record never drops old days, so after a year or so of daily use the weather forecast could stop updating
- [ ] [MA-199](#ma-199) (minor): The Autocorrect switch in Settings does nothing on a phone with an on-screen keyboard
- [ ] [MA-209](#ma-209) (minor, **hypothesis**): Dragging the petal or rest-length sliders saves the settings and rebuilds the app's pages on every step
- [ ] [MA-210](#ma-210) (minor, **hypothesis**): Copying a long Dev log on the phone probably does nothing, with no message

#### Batch 11: Reminder cards, notification taps, and clocks after sleep

- [ ] [MA-015](#ma-015) (minor): A due reminder card sits on top of the full-screen photo check-in camera and covers the ghost controls and the top of the shutter button
- [ ] [MA-016](#ma-016) (minor, **hypothesis**): In landscape on the phone, three due reminders with notes or long titles, or more than three, can run off the top of the screen, where the card a tapped notification asked for sits
- [ ] [MA-017](#ma-017) (minor, **hypothesis**): Tapping a reminder notification that launches Voyager doesn't highlight its card, and with more than three due the tapped reminder may not be shown at all
- [ ] [MA-019](#ma-019) (minor): Tapping a reminder, a photo series alert or a sticky's open action while a sheet or a pushed chat is open changes the page behind it, so the tap seems to do nothing
- [ ] [MA-021](#ma-021) (cosmetic): In the New reminder dialog the one-time date and time button overflows the dialog on a phone once the font size is raised slightly
- [ ] [MA-146](#ma-146) (minor, **hypothesis**): After the screen was off during a rest, the workout's rest timer can end late and play its sound long after the rest was over
- [ ] [MA-217](#ma-217) (minor): After the phone has slept, the clock and "today" can stay on the old time or day for up to a minute

#### Batch 12: Journal and dreams

- [ ] [MA-025](#ma-025) (minor): Moving an entry to another journal (or deleting it) from the phone editor silently swaps a different entry into the editor, and further typing goes into that one
- [ ] [MA-026](#ma-026) (minor): The weather fetched for a new entry is overwritten by the old cached weather
- [ ] [MA-027](#ma-027) (minor): Rotating from landscape to portrait while writing an entry or dream drops you back to the list
- [ ] [MA-030](#ma-030) (minor): After switching to an empty journal, the next entry opened on the phone pops the keyboard up in its Title
- [ ] [MA-031](#ma-031) (minor): A journal created in Manage journals isn't opened if you leave the dialog with Back or a tap outside
- [ ] [MA-032](#ma-032) (minor): Opening an On this day memory, or changing an entry's date, doesn't scroll the phone's list to that entry
- [ ] [MA-033](#ma-033) (minor): In landscape the On this day card runs off the bottom of the phone, cutting its page buttons
- [ ] [MA-034](#ma-034) (minor): Moving a journal's only entry away from the list menu leaves its mood and weather in the empty editor, and the next entry written there inherits them
- [ ] [MA-035](#ma-035) (cosmetic): The phone's journal editor shows an entry's date without the year

#### Batch 13: Back, Undo and discarded input

- [ ] [MA-039](#ma-039) (minor): Back leaves the page instead of closing an open search bar (Finance, To-Do) or Study multi-select
- [ ] [MA-143](#ma-143) (minor): System Back ignores the expanded live-workout panel and acts on the page hidden behind it
- [ ] [MA-055](#ma-055) (minor): Cancelling the "Change repeating event?" prompt throws away everything typed in the event panel
- [ ] [MA-074](#ma-074) (minor): Back throws away a value typed in the Analytics value popover, while a tap outside saves it
- [ ] [MA-075](#ma-075) (minor): Back or a tap beside the New tracker dialog discards everything typed, with no question
- [ ] [MA-174](#ma-174) (minor): Back or a tap outside discards alignment, note and series edits without asking
- [ ] [MA-208](#ma-208) (minor): Back throws away a half-written experience description without asking
- [ ] [MA-040](#ma-040) (minor): "Promote to task" shows a "Deleted" toast, and its Undo leaves both the task and the subtask
- [ ] [MA-041](#ma-041) (minor): Undoing a subtask delete after leaving its task doesn't show the subtask, or lists it under another task

#### Batch 14: Calendar events and popups

- [ ] [MA-052](#ma-052) (minor): An event that ends exactly at midnight is shown on two days and leaves the hour grid
- [ ] [MA-053](#ma-053) (minor): Opening a to-do from the calendar raises the keyboard over the popup, and it returns after picking a date or list
- [ ] [MA-054](#ma-054) (minor): Edits typed in the calendar to-do popup are lost if Android kills the app in the background
- [ ] [MA-056](#ma-056) (minor): If the open calendar is deleted on another device, the Calendar page stays on it, empty, and files new events in it
- [ ] [MA-057](#ma-057) (minor): Deleting or ticking an event inside the "+N" list leaves the old row there
- [ ] [MA-060](#ma-060) (minor): Turning off "All day" on an imported event makes it a 24-hour event from noon to 11:59 AM the next day
- [ ] [MA-061](#ma-061) (minor): After tapping "This week" late in the evening, a new all-day event covers two days
- [ ] [MA-062](#ma-062) (minor): Dismissing the Import dialog while it is importing hides the new events and the Undo message
- [ ] [MA-063](#ma-063) (cosmetic): Back-to-back events shorter than 18 minutes are drawn over each other in Week view
- [ ] [MA-064](#ma-064) (cosmetic): With workouts shown on the calendar, the Week view date label for today is wider than its column on a phone

#### Batch 15: Finance

- [ ] [MA-087](#ma-087) (minor): Contribute / Withdraw / Transfer: just tapping the New value field stops it following the amount, so a wrong asset value is saved
- [ ] [MA-091](#ma-091) (minor): Pasting an amount with a decimal comma multiplies it by 100
- [ ] [MA-088](#ma-088) (minor): Ledger search on the phone shows Bill Radar and Budgets instead of the matches
- [ ] [MA-089](#ma-089) (minor): Finance: the Net flow card can slide away and not come back on a short ledger
- [ ] [MA-090](#ma-090) (minor): "Income by Source" keeps showing last month after the month turns over
- [ ] [MA-092](#ma-092) (minor): The New subscription draft brings back an old First due date, and is lost if Android ends the app
- [ ] [MA-086](#ma-086) (minor): Edit category sheets open with the keyboard already up
- [ ] [MA-095](#ma-095) (cosmetic): A goal one day late reads "1 days overdue"

#### Batch 16: Jobs and Rankings lists and panels

- [ ] [MA-121](#ma-121) (minor): The last words typed in a Jobs application panel are lost when the panel closes or another row is opened right after typing
- [ ] [MA-120](#ma-120) (minor): The last application in the Jobs list stays under the Add button, so its status can't be tapped
- [ ] [MA-127](#ma-127) (minor): The unit editor's ten-star score runs off the right edge on a phone
- [ ] [MA-128](#ma-128) (minor): Android Back out of the score picker saves a score instead of cancelling
- [ ] [MA-130](#ma-130) (minor): Finishing a tag with the phone keyboard's Done key saves the half-typed text, not the highlighted suggestion, and closes the keyboard
- [ ] [MA-132](#ma-132) (minor): The unit calculator button replaces an entry's score with one tap, and nothing says what it does
- [ ] [MA-133](#ma-133) (minor): Clearing an entry's title in the Rankings panel looks accepted but the old title comes back
- [ ] [MA-135](#ma-135) (cosmetic): On a phone the Jobs Columns menu offers Season and Notes, but turning them on or off changes nothing
- [ ] [MA-136](#ma-136) (cosmetic, **hypothesis**): The Rankings search box is squeezed to about seven visible characters on a phone when the List and Map buttons show
- [ ] [MA-137](#ma-137) (cosmetic, **hypothesis**): Field names in Manage rankings are cut to a few letters on a phone

#### Batch 17: Rankings map and offline areas

- [ ] [MA-122](#ma-122) (minor): Pinch-zooming the Rankings map also rotates it, and there is no way to turn it back to north
- [ ] [MA-123](#ma-123) (minor): On a phone, tapping the location preview in an entry's panel opens the map behind the panel, so it looks as if nothing happened
- [ ] [MA-124](#ma-124) (minor): Back while an offline map area is downloading hides the dialog but the download carries on unseen
- [ ] [MA-125](#ma-125) (minor): One dropped connection during an offline map download throws away the whole area
- [ ] [MA-126](#ma-126) (minor): If one offline area's info file is damaged, the Offline maps tile says "Measuring…" forever and no downloaded area works
- [ ] [MA-134](#ma-134) (minor, **hypothesis**): In landscape with the keyboard up, the map's entry picker and the offline-area dialog have no room for their list or map
- [ ] [MA-138](#ma-138) (cosmetic): The Add location dialog tells phone users to "Click the map"
- [ ] [MA-139](#ma-139) (cosmetic): The map credit line is cut off on the left in the location and offline-area dialogs on a phone

#### Batch 18: Photos and swiping

- [ ] [MA-169](#ma-169) (minor): Skip during a capture puts the photo under the next angle
- [ ] [MA-170](#ma-170) (minor): A camera check-in taken before midnight is dated the next day if saved after it
- [ ] [MA-171](#ma-171) (minor): Gallery photos without JPEG EXIF are dated today
- [ ] [MA-167](#ma-167) (minor): Photo viewer's date, count and Close row sits under the status bar
- [ ] [MA-168](#ma-168) (minor): Switching angle while zoomed in blocks swiping in the photo viewer
- [ ] [MA-163](#ma-163) (minor): Image strip can't be swiped by its thumbnails; the swipe drags an image instead
- [ ] [MA-206](#ma-206) (minor): Swiping up from a colour swatch reorders the palette instead of scrolling the Appearance tab

#### Batch 19: Text entry and the soft keyboard

- [ ] [MA-223](#ma-223) (minor): Change-password fields offer "Add to dictionary" and spelling suggestions on the typed password
- [ ] [MA-224](#ma-224) (minor): Secure note and vault photo-note fields still offer "Add to dictionary", which writes a word of the secret in plaintext
- [ ] [MA-222](#ma-222) (minor): New text snippets do not expand on a phone by default, because the expand key is Tab and phone keyboards have none
- [ ] [MA-225](#ma-225) (minor): Finance Store/Source suggestions stay open after Back lowers the keyboard (BUG-706 fixed only in the Jobs company field)
- [ ] [MA-226](#ma-226) (minor, **hypothesis**): The # tag popup is placed without regard to the keyboard and is not re-placed when the page moves
- [ ] [MA-227](#ma-227) (minor): No text field asks for sentence capitals, so the soft keyboard never auto-capitalises
- [ ] [MA-228](#ma-228) (minor): Paste from the Android selection toolbar drops rich formatting that Ctrl+V keeps
- [ ] [MA-229](#ma-229) (minor): Enter just before a list item's text removes the bullet instead of adding an item above
- [ ] [MA-230](#ma-230) (minor): The keyboard's Done key submits half-filled forms: snippet Trigger and Current password (BUG-388 fixed only at login)
- [ ] [MA-231](#ma-231) (cosmetic): A long snippet trigger can run past its row in the Text snippets dialog on a phone

#### Batch 20: Time pickers and menus

- [ ] [MA-235](#ma-235) (minor): Typing a four-digit time without a colon stops at three digits, so 1230 becomes 1:23
- [ ] [MA-240](#ma-240) (minor): Time wheels do not carry on the first notch: 5:00 rolled back to :59 gives 5:59, and 11 PM rolled to 12 gives noon
- [ ] [MA-242](#ma-242) (minor): On a phone set to 24-hour time, a typed morning time can be saved as evening
- [ ] [MA-241](#ma-241) (minor, **hypothesis**, **needs Juno's decision**): Rolling the hour wheel past 12 moves the date by a day, and correcting AM/PM afterwards does not move it back
- [ ] [MA-239](#ma-239) (minor): The calendar event's time-range picker raises the keyboard when it opens and on spinner and duration taps (BUG-422 was fixed only in the other two pickers)
- [ ] [MA-237](#ma-237) (minor): A long-press menu opened while the soft keyboard is up can open behind the keyboard
- [ ] [MA-243](#ma-243) (minor, **hypothesis**, **needs Juno's decision**): In the Jobs Track form, a tap outside an open status, date or seasons popover also presses what is under it on a phone
- [ ] [MA-211](#ma-211) (cosmetic): Weekday pickers for repeats and reminders always start on Monday, even when the week is set to start on Sunday

#### Batch 21: Landscape: shared pickers, menus and dialogs

- [ ] [MA-236](#ma-236) (minor): Long-press menus with more rows than fit are clipped and cannot be scrolled (in landscape a to-do's Delete and Move are cut off)
- [ ] [MA-238](#ma-238) (minor): In landscape the shared date picker cuts off the last weeks of the month and does not scroll
- [ ] [MA-244](#ma-244) (minor, **hypothesis**): The custom repeat editor does not scroll, so in landscape with the keyboard up its Done button is cut off
- [ ] [MA-233](#ma-233) (minor): In landscape with the keyboard up, many more dialogs shrink to little more than their title and buttons, so text is typed blind
- [ ] [MA-234](#ma-234) (minor): In landscape with the keyboard up, the Study name sheet and the Workout name sheet lose their Save button
- [ ] [MA-232](#ma-232) (minor): With the phone's three-button navigation, the bottom of most bottom sheets sits under the system buttons
- [ ] [MA-202](#ma-202) (minor): In landscape with the keyboard up, the Settings dialogs collapse to a title and buttons, so text is typed blind
- [ ] [MA-203](#ma-203) (minor): In landscape, the Startup page and Experience snippets dialogs run past their bottom edge even without a keyboard
- [ ] [MA-028](#ma-028) (minor, **hypothesis**): In landscape the Edit quote and Browse quotes dialogs have no room left once the keyboard opens
- [ ] [MA-029](#ma-029) (minor): Statistics dialogs can't scroll: in landscape the lower rows run under the Close button, and a dream with a long note overflows even in portrait

#### Batch 22: Landscape: Study, LeetCode, Workout and Photos

- [ ] [MA-105](#ma-105) (minor): In landscape, the Study library, deck page and LeetCode Review Deck leave less than one row of cards visible
- [ ] [MA-106](#ma-106) (minor): Study flashcard sessions and both Cram pages are still too cramped in landscape
- [ ] [MA-107](#ma-107) (minor): The expanded LeetCode activity view has no room for its calendar in landscape
- [ ] [MA-150](#ma-150) (minor): In landscape, or with drops or large text, the live workout shrinks until its text and buttons are too small to use
- [ ] [MA-151](#ma-151) (minor): In landscape, the buttons of "Log past workout" and "Edit sets and drops" are pushed off the bottom of the sheet
- [ ] [MA-172](#ma-172) (minor): Check-in dialog and alignment editor don't fit in landscape
- [ ] [MA-173](#ma-173) (minor): Vault password dialogs don't scroll, so the landscape keyboard covers them

#### Batch 23: Landscape: Calendar, Analytics, Trash, Gaia and the shell

- [ ] [MA-058](#ma-058) (minor): In landscape, the "+N" event list and the day to-do list cut off long lists and cannot be scrolled
- [ ] [MA-081](#ma-081) (minor): In landscape with the keyboard up, Save, Cancel and Delete of the number value popover are still covered (BUG-638 was fixed for the New tracker dialog only)
- [ ] [MA-082](#ma-082) (minor): Rotating from landscape to portrait with a value popover open leaves it off the right edge of the screen
- [ ] [MA-042](#ma-042) (minor, **hypothesis**): Trash in landscape at a large font may leave no room for its list
- [ ] [MA-187](#ma-187) (minor): In landscape with the keyboard up, typing / in a Gaia chat opens a command list taller than the room left, pushing the message field out of view
- [ ] [MA-195](#ma-195) (cosmetic): In landscape, a Gaia chat opened from a notification runs its messages under the camera cutout
- [ ] [MA-216](#ma-216) (minor): In landscape, the navigation rail shows fewer than two pages at a time
- [ ] [MA-220](#ma-220) (minor): In landscape the forecast sheet leaves almost no height for the chart

#### Batch 24: Weather and offline messages

- [ ] [MA-215](#ma-215) (minor): A new weather location goes back to the old one if the first weather fetch fails
- [ ] [MA-218](#ma-218) (minor): When the forecast can't be fetched, the weather sheet shows a blank error box instead of its message and Retry button
- [ ] [MA-219](#ma-219) (minor): Offline, the weather sheet can ask the user to set a location they have already set
- [ ] [MA-109](#ma-109) (minor): LeetCode title search says "No matches" when the phone is offline
- [ ] [MA-221](#ma-221) (cosmetic): Rotating the phone makes a visible bottom message (SnackBar) disappear

#### Batch 25: Touch targets under 48 dp

- [ ] [MA-155](#ma-155) (minor): Many workout controls are still well below a 48 dp touch target
- [ ] [MA-131](#ma-131) (minor): Several Jobs and Rankings controls are still well under a fingertip's size
- [ ] [MA-245](#ma-245) (minor): Touch targets well under 48 dp in the shared repeat picker and list switcher, beyond those listed in BUG-809
- [ ] [MA-188](#ma-188) (minor): Allow and Deny on Gaia's cards are 28 dp tall and 8 dp apart on the phone, and a memory's topic × is about 16 dp
- [ ] [MA-192](#ma-192) (minor): The checkboxes in Gaia's task lists are only about 15 dp wide to tap
- [ ] [MA-059](#ma-059) (minor): Rows in the calendar "+N" and to-do lists and the "Clear due date" button are too small for a finger
- [ ] [MA-175](#ma-175) (minor): Playback scrubber is only 28 dp tall
- [ ] [MA-207](#ma-207) (minor): Image storage's delete buttons are 22 dp wide on 52 dp thumbnails, so a tap meant to open an image often asks to delete it
- [ ] [MA-094](#ma-094) (minor): The only way out of a ledger filter or a breakdown focus is a small text-height target

#### Batch 26: Narrow screens and large fonts

- [ ] [MA-186](#ma-186) (minor): The Add command dialog doesn't fit above the phone's keyboard, so its lower part overflows while you type
- [ ] [MA-191](#ma-191) (minor): Tables in Gaia's replies run off the side of the phone even when their text could wrap to fit
- [ ] [MA-108](#ma-108) (minor): The "Move" sheet for a deck or folder with a long name overflows and pushes Close off-screen
- [ ] [MA-084](#ma-084) (cosmetic): At a larger Android font size the counter popup's calendar numbers spill into the next week
- [ ] [MA-113](#ma-113) (cosmetic): The linked-deck sheet leaves almost no room for the deck's name on a phone
- [ ] [MA-114](#ma-114) (cosmetic): Cheat sheet runs under the status bar in portrait
- [ ] [MA-193](#ma-193) (cosmetic): On the phone a pinned memory looks like any other: the pin only shows inside its menu
- [ ] [MA-194](#ma-194) (cosmetic, **hypothesis**): Numbers in Gaia's numbered lists wrap onto two lines at a large system font size
- [ ] [MA-212](#ma-212) (cosmetic): The Custom quotes, Automatic backups and Image storage dialogs have an empty band above their first row on the phone

#### Batch 27: Wording, colours and small polish

- [ ] [MA-101](#ma-101) (minor): The two answer buttons in Study Cram and LeetCode Cram have no name for a screen reader
- [ ] [MA-083](#ma-083) (minor): Every option of a Dropdown tracker is drawn in the same shade, so its heatmap doesn't show which option was picked
- [ ] [MA-043](#ma-043) (cosmetic): Light theme: To-Do rows, the To-Do editor and the calendar task editor use the raw list colour
- [ ] [MA-044](#ma-044) (cosmetic): Light theme: Trash details draw amounts, stars, tag chips and the event dot in the raw stored colour
- [ ] [MA-065](#ma-065) (cosmetic): In the light theme, calendar and list colours are paler in some calendar dialogs than on the grid
- [ ] [MA-112](#ma-112) (cosmetic): Forking a linked deck, or duplicating several new cards, puts the copies in a scrambled order
- [ ] [MA-115](#ma-115) (cosmetic): LeetCode Cram says everything is mastered after the only problem is deleted
- [ ] [MA-116](#ma-116) (cosmetic): Changing the year in the LeetCode activity calendar leaves the old day's bubble up
- [ ] [MA-117](#ma-117) (cosmetic): Session buttons' long-press hints show keyboard shortcuts on the phone
- [ ] [MA-158](#ma-158) (cosmetic): Four workout sheets drag shut but show no grab handle
- [ ] [MA-213](#ma-213) (cosmetic): Settings on the phone offers keyboard shortcuts that can't be set there: calendar period keys and the four Study grade keys
- [ ] [MA-214](#ma-214) (cosmetic): Text on the phone still tells people to right-click, click and press Esc

## How it was done, and its limits

- **Swarm:** 19 agents each read one area or one cross-cutting theme. Four more covered gaps the first group reported. They logged 273 raw findings.
- **Second check:** 11 other agents tried to disprove every finding against the code. That removed 1 refuted finding, 2 already documented behaviours and 25 duplicates, and lowered several severities, including the only one first rated critical ([MA-096](#ma-096)).
- **Read by the coordinator too:** the code behind [MA-036](#ma-036), [MA-037](#ma-037), [MA-066](#ma-066), [MA-013](#ma-013), [MA-140](#ma-140), [MA-142](#ma-142), [MA-085](#ma-085), [MA-045](#ma-045), [MA-096](#ma-096), [MA-022](#ma-022).
- **Code reading only.** Sizes in dp are worked out from the code, a few with older QA screenshots. Confirm a bug on the phone before a costly fix.
- **Line numbers** match the tree at the time of writing. Gaia files were being edited during the audit, so go by the function name there.

**Not covered, or only partly:**

- The life tree's drawing and its performance (`weeping_cherry_canvas.dart`, `weeping_cherry_geometry.dart`).
- Performance and memory in general, including decoding several large photos at once.
- The vendored map and vector tile packages, beyond gestures and networking.
- Parts of `remote_sync_service.dart`: the push helpers, and the pulls for reminders and devices.
- Whether events, cards and ranking entries in a deleted container get stranded as tasks do in [MA-003](#ma-003).
- Empty states and large font sizes, page by page. Tablets were not looked at.
- Vim and Caps Lock code, which matter only with a hardware keyboard.
- Gaia's phone pages were read, but `GAIA_CODE_AUDIT.md` holds most of their findings.
- Windows-only code, on purpose.

## Findings by area

| Area | Major | Minor | Cosmetic |
|---|---|---|---|
| [Sync, conflicts and accounts](#sync-conflicts-and-accounts) | 1 | 10 | 1 |
| [Reminders and notifications](#reminders-and-notifications) | 2 | 6 | 1 |
| [Journal and Dream Journal](#journal-and-dream-journal) | 1 | 12 | 1 |
| [To-Do, Search and Trash](#to-do-search-and-trash) | 3 | 4 | 2 |
| [Calendar](#calendar) | 4 | 14 | 3 |
| [Analytics](#analytics) | 2 | 16 | 1 |
| [Finance](#finance) | 1 | 9 | 1 |
| [LeetCode and Study](#leetcode-and-study) | 5 | 11 | 6 |
| [Jobs and Rankings](#jobs-and-rankings) | 2 | 15 | 5 |
| [Workout](#workout) | 3 | 15 | 1 |
| [Photos, images and the secure vault](#photos-images-and-the-secure-vault) | 3 | 15 | – |
| [Gaia on the phone](#gaia-on-the-phone) | 1 | 15 | 3 |
| [Settings, backup and device transfer](#settings-backup-and-device-transfer) | 1 | 14 | 4 |
| [Shell, navigation and weather](#shell-navigation-and-weather) | – | 6 | 1 |
| [Text entry and the soft keyboard](#text-entry-and-the-soft-keyboard) | – | 9 | 1 |
| [Shared pickers, menus and dialogs](#shared-pickers-menus-and-dialogs) | – | 14 | – |

### Sync, conflicts and accounts

<a id="ma-001"></a>
#### MA-001 · Major · An edit to a task or a finance record made while a sync pull is running can be overwritten by the older cloud copy

- **Where:** `lib/core/sync/remote_sync_service.dart:4336` (pullTodoTasks, snapshot taken), `lib/core/sync/remote_sync_service.dart:4346` (stale row used as local), `lib/core/sync/remote_sync_service.dart:4504` (upsertTask of the merge), `lib/core/sync/remote_sync_service.dart:5112` (\_loadTaskIndex), `lib/core/sync/remote_sync_service.dart:7999` (pullTransactions), `lib/core/sync/remote_sync_service.dart:8023` (pullSubscriptions), `lib/core/sync/remote_sync_service.dart:8047` (pullBudgets), `lib/core/sync/remote_sync_service.dart:8071` (pullFinanceCategories), `lib/core/sync/remote_sync_service.dart:8095` (pullAssets), `lib/core/sync/remote_sync_service.dart:8119` (pullAssetValuations), `lib/core/sync/remote_sync_service.dart:8143` (pullSavingsGoals), `lib/core/sync/remote_sync_service.dart:8167` (pullGoalAllocations), `lib/core/sync/remote_sync_service.dart:8191` (pullContributionRooms), `lib/core/sync/remote_sync_service.dart:8215` (pullAssetRoomEvents), `lib/data/repositories/drift_repositories.dart:1537` (upsertTask, no version guard)
- **Affects:** phone and desktop
- **When:** Open Voyager, or reconnect after being offline, so a pull starts. While it runs, tick, edit or delete a task (or a transaction, budget, asset and so on) whose cloud document is in that pull: anything changed since this phone's last pull, by the PC or by this phone itself, or any finance record in the weekly full pull. Exact order: (1) the pull reads local task T at v5 into its map; (2) it lists the cloud, getting T at v5 (or the PC's v6); (3) the user ticks T, SQLite now holds v6 and an upload is queued; (4) the pull reaches T.
- **Effect:** At step 4 the cloud copy is compared with the map's v5, not the stored v6. An equal copy wins ties and a newer one wins outright, so the tick is written away. The task unticks, the edited text or amount goes back, or the deleted record reappears on this phone. If the upload got through, the cloud holds the edit and a later pull brings it back, unless the user edits the reverted copy first. If the upload failed and was left to the outbox, the outbox reads the reverted row, so the edit is lost.
- **Cause:** These eleven pulls read all local rows into a map before the network listing, then merge each document against that map and write the result with an unconditional upsert. No pending-upload or outbox check covers the gap: _pullCollection has none, and _repushWinningCopies reads the row after the overwrite. The live listener doesn't repair it either, because it skips this device's own upload as an echo. Task pulls started by the live listener look the row up by id and are fine; finance ones use the map too.
- **Caveat:** Found by reading, not reproduced. The window is longest for tasks, which also wait for operation logs (a full pull has taken 16 to 86 s, qa/BUGS.md:273); an ordinary launch pull should be much shorter, and a finance collection is one listing plus the apply loop. To settle it: a sync test that edits the row while listChangedDocuments is held.
- **Second check:** Read _pullCollection, _applyErasure, _repushWinningCopies, _consumeSelfEcho and the outbox end to end: nothing stops it. _pullCollection never consults pending_uploads, _pendingRemoteSaves or any dirty mark; the version/updatedAt comparison does run, but against the pre-edit row in the map; the drift upsert has no guard; _repushWinningCopies compares the already reverted row, so it sees no difference. The other pulls I read (entries, dreams, lists) look the row up inside apply.
- **Suggested fix:** Read the current row by id inside apply for these eleven pulls (getTask already exists), or re-read it just before the upsert and merge again if its version or updatedAt moved.

<a id="ma-002"></a>
#### MA-002 · Minor · Turning off "Use limit" on a Number tracker never reaches the user's other devices

- **Where:** `lib/core/sync/firestore_document_mapper.dart:3078` (mergeTrackerFromRemote, integerCap), `lib/core/sync/firestore_document_mapper.dart:3085` (mergeTrackerFromRemote, defaultEnumOption), `lib/features/analytics/analytics_page.dart:7831` (editor saves integerCap: null), `lib/features/analytics/analytics_page.dart:4496` (value clamped to the old limit)
- **Affects:** phone and desktop
- **When:** With a Number tracker that has a limit on both the phone and the PC, edit it on one device, switch the limit off and save. The same happens with a choice tracker when its default option is deleted.
- **Effect:** The other device keeps the old limit: it still shows the slider and clamps values to it. Editing the tracker there later uploads the old limit, which brings it back on the first device.
- **Cause:** The upload sends an explicit null, but the decode uses `data[...] ?? local?...`, so null reads as "keep mine". The new version is still adopted, so later pulls see nothing to fix. trackingStyle, two lines below, handles null correctly.
- **Second check:** trackerToFirestore writes integerCap: null and defaultEnumOption: null explicitly, and the decode's ?? falls back to the local value after the remote has won, while adopting its version. Not logged in BUGS.md.
- **Suggested fix:** Use data.containsKey('integerCap') to tell a missing key from an explicit null, and the same for defaultEnumOption.

<a id="ma-003"></a>
#### MA-003 · Minor · A task added offline to a list that another device deleted ends up live but not shown anywhere

- **Where:** `lib/core/sync/remote_sync_service.dart:4329` (pullTodoTasks, no revive step), `lib/core/sync/remote_sync_service.dart:4073` (\_reviveJournalOf, the journal-only fix), `lib/app/providers.dart:1396` (allTodoTasksProvider reads live lists only)
- **Affects:** phone and desktop
- **When:** Phone offline, add a task to list X. On the PC, delete list X. Reconnect the phone.
- **Effect:** The task syncs as live, but its list is deleted, so neither the list view, All tasks nor the calendar shows it, and reminders built from the same provider miss it. Restoring the list brings it back, but nothing tells the user it is there.
- **Cause:** BUG-278 fixed this for journals by reviving the journal when a live entry arrives. The task pull has no equivalent, and deleting a list only handles the tasks the deleting device knew about.
- **Caveat:** Not checked for events in a deleted calendar, cards in a deleted deck or entries in a deleted ranking category; their pulls should be looked at together with this one.
- **Second check:** pullTodoTasks has no counterpart to _reviveJournalOf, and allTodoTasksProvider (also behind the calendar and reminders) walks live lists only. BUG-278 fixed journals only. The task stays in the database and the list can be restored from Trash.
- **Suggested fix:** Do for lists what _reviveJournalOf does for journals: restore a deleted, not erased, list when a new live task arrives in it, or move the task to the fallback list.
- **Related:** BUG-278

<a id="ma-004"></a>
#### MA-004 · Minor · Hypothesis · A restored job application can lose its status timeline when the pull applies the old deletion of its events

- **Where:** `lib/core/sync/remote_sync_service.dart:3119` (pullJobStatusEvents merges without the local row), `lib/core/sync/firestore_document_mapper.dart:1999` (mergeJobStatusEventFromRemote, optional local), `lib/data/repositories/drift_repositories.dart:7581` (deleteApplication tombstones the events)
- **Affects:** phone and desktop
- **When:** Delete a job application while online, go offline, undo the delete or restore it from Trash, then reconnect so the pull applies the cloud's deleted events before the restore has uploaded.
- **Effect:** The application comes back but its status events are marked deleted again on this phone. If the queued upload then re-reads those rows, the timeline is deleted everywhere.
- **Likely cause:** The pull assumes status events are append-only and passes no local row, so the version check in the merge is skipped. Deleting and restoring an application does change them.
- **Caveat:** The missing check is certain; whether the loss happens depends on timing. Firestore overlays its own queued writes on what it lists, so the pull sees the old deletions only if the restore's upload is still held by the app's write gate or outbox. A sync test that applies a version N deletion over a version N+1 restored event would settle the first half.
- **Second check:** The missing local lookup is certain, and restoreApplication writes the events at a higher version that the merge never sees. The window is narrower than stated: once the restore's writes are handed to Firestore, its queries overlay them, so the old tombstones only come back while the write is held by the write gate or sits only in the outbox. Settle with a sync test applying a vN tombstone over a vN+1 restored event, then a real offline undo and reconnect.
- **Suggested fix:** Look up the local event by id and pass it as local, as the application pull does.

<a id="ma-005"></a>
#### MA-005 · Minor · Hypothesis · A long addition made on one device can vanish from an entry when another device's short offline edit uploads after it

- **Where:** `lib/domain/services/character_sequence_crdt_merger.dart:219` (\_pickBody), `lib/domain/services/character_sequence_crdt_merger.dart:105` (applyMergedPayload), `lib/core/sync/remote_sync_service.dart:4918` (\_textOwedByThisDevice)
- **Affects:** phone and desktop
- **When:** A short entry exists on both devices. Add a long passage on the PC, enough to more than double it. On the phone, offline and without that passage, type a few characters, then reconnect so the phone's upload goes out before its pull.
- **Effect:** Both devices resolve the entry to the phone's short text, and the long passage is missing from the page. Its characters are still in the operation log, and opening the entry in the editor should bring them back.
- **Likely cause:** _pickBody treats merged text more than twice as long, and over 32 characters longer, than the newest snapshot as a corrupted, doubled merge and returns the snapshot. A real concurrent addition looks the same.
- **Caveat:** The guard's behaviour is read from the code; the upload-before-pull order was not confirmed. A two-client merger test with a short snapshot stamped after a long insert would settle it.
- **Second check:** _pickBody does drop a merge over twice and 32 characters longer than the newest snapshot; the conflict detector doesn't catch it, and _textOwedByThisDevice finds nothing owed because the passage is in the log. Upload before pull is plausible, since Firestore sends queued writes on reconnect. Still needs a two-client merger test: short snapshot stamped after a long insert.
- **Suggested fix:** Detect doubling directly (for example the same text present twice from separate seeds) instead of by length, or skip the guard when the operations come from two clients editing on a shared base.
- **Related:** BUG-238

<a id="ma-006"></a>
#### MA-006 · Minor · Resolving a sync conflict without a connection spins for up to 45 seconds and then does nothing, with no message

- **Where:** `lib/features/sync/sync_conflict_banner.dart:115` (\_resolveConflict), `lib/features/sync/sync_conflict_banner.dart:126` (\_resolveAllConflicts), `lib/features/sync/sync_conflict_banner.dart:237` (Close disabled while resolving), `lib/core/sync/remote_sync_service.dart:723` (resolveConflictKeepLocal), `lib/core/sync/remote_sync_service.dart:760` (resolveConflictKeepRemote), `lib/core/sync/remote_sync_service.dart:814` (resolveConflictManualMerge)
- **Affects:** phone and desktop
- **When:** With a conflict showing, go offline (or on a stalled connection), open Resolve and tap Keep Local, Keep Remote or Use merged text.
- **Effect:** Every button, Close included, is disabled and a small spinner shows until the 45 s write timeout. Then the buttons come back, the conflict is still there, and nothing says why. If the write gate is already stopped it fails at once, so the tap looks ignored. Keep Remote and Use merged text have by then already replaced the local row, although the conflict still reads as open.
- **Cause:** The resolve methods await the upload and delete the conflict only afterwards. _resolveConflict and _resolveAllConflicts use try/finally with no catch, so the TimeoutException or SyncBackpressureException goes only to the error log. The upload calls _uploadJournalEntryNow directly rather than through _runRemoteSave, so the failure is not queued on the outbox either.
- **Caveat:** Firestore keeps the timed-out write in its own queue, so the chosen text can still land later while the conflict remains listed.
- **Second check:** No catch in _resolveConflict or _resolveAllConflicts, and the resolve methods call _upload...Now directly, so nothing is queued. The operation reads fall back to the cache offline, so the wait is the write gate's 45 s timeout. Only the Close button is disabled: Back and a tap outside still dismiss the dialog.
- **Suggested fix:** Catch the failure and say the conflict couldn't be resolved while offline, or save the choice locally and let the outbox send it. Leave Close enabled.
- **Related:** BUG-785

<a id="ma-007"></a>
#### MA-007 · Minor · A conflict in a dream is never shown on the Dreams page, and elsewhere it is labelled a "Todo task"

- **Where:** `lib/features/dream_journal/dream_journal_page.dart:131` (DreamJournalPage, no SyncConflictBanner), `lib/features/sync/sync_conflict_banner.dart:221` (isJournal), `lib/features/sync/sync_conflict_banner.dart:223` (textLabel), `lib/features/sync/sync_conflict_banner.dart:333` ('Todo task'), `lib/features/sync/sync_conflict_banner.dart:98` (\_refreshAfterResolve), `lib/core/sync/remote_sync_service.dart:4141` (pullDreamEntries quarantine)
- **Affects:** phone and desktop
- **When:** A dream entry is quarantined: its operation log is broken, its metadata collides, or an offline deletion in it meets another device's text when the outbox drains.
- **Effect:** Dreams shows no sign that the entry is held back. The banner appears only on Journal, To-Do and Rankings; its dialog calls the dream a "Todo task", its body "Notes", and the delete confirmation a "todo task document". After resolving, no dream provider is refreshed, so an already loaded Dreams page can keep the old text.
- **Cause:** The dialog treats every collection other than journal entries as a task. _refreshAfterResolve invalidates only journal and to-do providers, and only journal_page, todo_page and rankings_page build SyncConflictBanner.
- **Second check:** SyncConflictBanner is built only in the journal, rankings and to-do pages; labels branch on isJournal alone; _refreshAfterResolve invalidates no dream provider; pullDreamEntries does quarantine.
- **Suggested fix:** Add the banner to Dreams, label dream entries as such, and invalidate the dream providers after a resolve.

<a id="ma-008"></a>
#### MA-008 · Minor · Text typed into the conflict dialog's manual merge is lost by a tap outside, Back, or a failed "Delete from Firestore"

- **Where:** `lib/features/sync/sync_conflict_banner.dart:63` (showVoyagerDialog, barrier dismissible by default), `lib/features/sync/sync_conflict_banner.dart:91` (\_syncMergeController), `lib/features/sync/sync_conflict_banner.dart:112` (\_loadedConflictId = null), `lib/features/sync/sync_conflict_banner.dart:161` (delete failure returns normally)
- **Affects:** phone and desktop
- **When:** Edit the merge field, then tap the dimmed area to put the keyboard away or press Back once too often. Or, offline, tap "Delete from Firestore permanently" and confirm.
- **Effect:** The dialog closes with no question, and reopening it starts from the local text again. After a failed delete the dialog stays open, but the merge field resets to the local text.
- **Cause:** The dialog has no dirty check and its controller lives in the dialog's state. The delete handler catches its error and returns normally, so _resolveConflict still runs _refreshAfterResolve, which clears _loadedConflictId and rebuilds the controller.
- **Second check:** No PopScope or dirty check. The delete handler returns normally after a failure, so _refreshAfterResolve nulls _loadedConflictId and _syncMergeController rebuilds the field from conflict.localText.
- **Suggested fix:** Confirm before dismissing when the merge text has changed, and skip the refresh when the delete failed.
- **Related:** BUG-785

<a id="ma-009"></a>
#### MA-009 · Minor · Settings changes and inbox notes made offline can stop syncing for good after a week without a connection

- **Where:** `lib/core/sync/outbox_sync_worker.dart:1037` (\_handleUploadFailure), `lib/core/sync/outbox_sync_worker.dart:1055` (exempts only backpressure and TimeoutException), `lib/core/sync/outbox_sync_worker.dart:257` (parked rows left out of the drain), `lib/core/sync/outbox_sync_worker.dart:359` (settings by transaction), `lib/core/sync/outbox_sync_worker.dart:387` (notes by transaction), `lib/main.dart:249` (drain on every resume, connected or not)
- **Affects:** phone and desktop
- **When:** Change a setting or add a pinned or secure note offline, stay offline more than 7 days, and open or resume the app while still offline.
- **Effect:** The queued row is parked as "Gave up after 7 days of retries". When the phone reconnects it is not sent. The change stays on this phone until that setting or note is edited again; only the Dev page's outbox line shows it.
- **Cause:** Settings and notes upload by Firestore transaction, which offline ends in the plugin's 30 s deadline-exceeded (or unavailable) before the gate's 45 s TimeoutException. That is a FirebaseException, so the age cap applies. The weekly full pull re-queues only records the server already has an older copy of, so a note created offline is missed, and pullSettings re-queues nothing.
- **Caveat:** Happens only if nothing earlier in the drain has already timed out and stopped the gate. Past 30 days since the last full pull the catch-up pull holds the drain, so the exposed window is 7 to 30 days. DATA_INTEGRITY_AUDIT_REPORT.md P2-2 is the same problem, fixed for timeouts and gate refusals only.
- **Second check:** _handleUploadFailure exempts only SyncBackpressureException, TimeoutException and AbandonedWriteException. The Android plugin's TransactionStreamHandler turns its timeout into a FirebaseFirestoreException DEADLINE_EXCEEDED, before the gate's 45 s, and classifySyncFailure calls it transient, so the 7-day cap parks the row. Not run on a phone; P2-2 was fixed for timeouts and refusals only.
- **Suggested fix:** Don't age-park unavailable or deadline-exceeded, or re-queue parked rows once per launch as failed images are.
- **Related:** BUG-783

<a id="ma-010"></a>
#### MA-010 · Minor · After signing into another account, the previous account's unsaved transaction, note or event edit is still there

- **Where:** `lib/core/sync/local_account_store.dart:33` (\_accountEntries), `lib/features/hotkeys/quick_capture.dart:106` (finance\_capture\_draft.json), `lib/features/hotkeys/quick_capture.dart:86` (financeCaptureDraftProvider), `lib/features/hotkeys/quick_capture.dart:162` (noteCaptureDraftProvider), `lib/features/calendar/calendar_edit_draft.dart:87` (calendar\_edit\_draft.json), `lib/app/account_admission.dart:119` (in-memory state cleared on a switch), `lib/features/finance/finance_page.dart:58` (openNewTransaction)
- **Affects:** phone and desktop
- **When:** As account A, start a new transaction (or type in the Inbox's quick note) and leave it unsaved. Sign out, sign in as account B on the same phone, and open New transaction or the Inbox.
- **Effect:** B sees A's amount and text, and saving puts it in B's account, possibly pointing at a category or asset B doesn't have. It also survives a restart, because the transaction draft is written to disk when the app is hidden.
- **Cause:** The account wipe deletes a fixed list of files. finance_capture_draft.json and calendar_edit_draft.json, added later for Android process death, are not on it, and admitAccount doesn't reset the draft providers.
- **Caveat:** The calendar draft shows only when the same event id is opened, so for B it is mostly a leftover file with A's event text.
- **Second check:** _accountEntries lacks both files, and _admit resets neither the finance nor the note draft provider (reloadAllDataProvidersIn covers data only). The to-do, scheduled-reminder and new-event capture draft providers are likewise not reset there.
- **Suggested fix:** Add both files to _accountEntries and reset the capture-draft providers in admitAccount.
- **Related:** BUG-005, BUG-653, BUG-623

<a id="ma-011"></a>
#### MA-011 · Minor · Hypothesis · The read of every operation log still stops at a short page, the case the BUG-816 change guards against elsewhere

- **Where:** `lib/data/remote/firestore_sync_repository.dart:820` (listAllOperations), `lib/data/remote/firestore_sync_repository.dart:297` (\_pages comment), `lib/core/sync/remote_sync_service.dart:2303` (missing log read as empty)
- **Affects:** phone and desktop
- **When:** A full pull that needs 1,000 or more operation logs runs while operation deletes from a compaction or an erase are still waiting to be sent.
- **Effect:** The read ends early and the logs after that page count as empty, so those entries are taken from the stored document instead of their history. Text that reached only the log would be missing until a later pull.
- **Likely cause:** _pages was written to end at an empty page because a pending delete takes a document out of a page the server had filled. listAllOperations, changed in the same work, still breaks on page.docs.length < size.
- **Caveat:** Narrow, and it rests on the SDK returning a short page rather than refilling it, as the _pages comment says. A test against the Firestore emulator with a pending delete would settle it.
- **Second check:** listAllOperations still breaks on page.docs.length < size while _pages deliberately ends only on an empty page, and a log missing from the result is treated as empty. Whether a server read returns a short page with a delete pending needs a Firestore emulator (or device) test.
- **Suggested fix:** End at an empty page here too.
- **Related:** BUG-816

<a id="ma-012"></a>
#### MA-012 · Cosmetic · On a phone the conflict dialog's two versions are squeezed into columns about 85 dp wide and padded with raw field names

- **Where:** `lib/features/sync/sync_conflict_banner.dart:350` (Row of two \_DiffColumns), `lib/features/sync/sync_conflict_banner.dart:507` (\_DiffColumn)
- **Affects:** phone only
- **When:** Open Resolve on a phone in portrait (361 dp).
- **Effect:** Each side has room for roughly a dozen characters a line, and starts with lines such as "updatedAt: 2026-12-23T05:00:47.640Z" that wrap several times. Comparing two versions of a journal entry means scrolling through two very tall, thin strips.
- **Cause:** The Local/Remote Row has no compact layout: 361 dp less the default dialog insets (80), content padding (48), gap (16) and each column's padding and border (26) leaves about 83 dp of text width.
- **Caveat:** Width worked out from the default AlertDialog insets, which the theme doesn't override; not looked at on a device.
- **Second check:** The arithmetic holds: (361-80-48-16)/2-26 is about 83 dp. Lowered to cosmetic: everything is readable and scrolls, and BUG-785's phone pass recorded this dialog in portrait as fine.
- **Suggested fix:** Stack the two versions below about 600 dp and format or hide the raw metadata.
- **Related:** BUG-785

### Reminders and notifications

<a id="ma-013"></a>
#### MA-013 · Major · A daily or weekly reminder rings once and then stops until Voyager is opened again, because only the next occurrence is ever handed to Android

- **Where:** `lib/core/reminders/reminder_engine.dart:485` (\_syncScheduledAlerts), `lib/core/reminders/reminder_os_notifier.dart:397` (\_schedule), `lib/features/notifications/scheduled_reminders_section.dart:1114` (Daily / Weekly)
- **Affects:** phone only
- **When:** Make a daily 9 AM reminder, leave the app and let OxygenOS kill it (or swipe it away). On day 1 the notification posts; swipe it away or ignore it without opening Voyager. Wait for day 2.
- **Effect:** Nothing rings on day 2 or any later day until the app is opened. It should ring every day (SCHEDULED_REMINDERS_HLD.md section 13: at fire time targeted devices attempt the OS notification). Weekly rules, repeating calendar event bells and photo series reminders behave the same.
- **Cause:** _syncScheduledAlerts plans one alert per source, its evaluation.nextFireAt, and zonedSchedule is called without matchDateTimeComponents, so the plugin's receiver (scheduleNextNotification) just removes the fired alarm from its cache. The following alarm is only set by the Dart engine, which doesn't run once the process is gone.
- **Caveat:** When the process is only cached, the alarm broadcast may unfreeze it long enough for the engine's timer to set the next one, so the failure is certain only with the process dead. Check: am kill, let one occurrence fire, then look in dumpsys alarm for the next.
- **Second check:** One alert per source is planned and zonedSchedule gets no matchDateTimeComponents; the plugin's scheduleNextNotification then only removes the fired alarm. BUG-416 and BUG-470 set the next alarm only while the Dart engine is alive.
- **Suggested fix:** Schedule several upcoming occurrences per repeating source (within the 50-alarm cap), or use matchDateTimeComponents for daily/weekly rules.
- **Related:** BUG-416, BUG-470

<a id="ma-014"></a>
#### MA-014 · Major · Reminders made on the PC never show as notifications on a phone that hasn't been asked for the notification permission, and nothing in the app's normal flow says so

- **Where:** `lib/core/reminders/reminder_engine.dart:702` (reminderEngineProvider), `lib/features/notifications/scheduled_reminders_section.dart:1026` (\_save), `lib/features/settings/devices_section.dart:254` (\_NotificationPermissionTile)
- **Affects:** phone only
- **When:** Fresh install on the phone, sign in to an account whose reminders, bells or photo series were made on Windows. Don't create or edit a reminder on the phone. Let one fall due with the app closed.
- **Effect:** Alarms are scheduled and fire, but Android posts nothing. The only sign is a row in Settings, Devices. The phone should ask (once) when there is something to deliver.
- **Cause:** requestPermission is called only from local actions: saving a rule, turning a bell on, calendar import, saving a photo series, the rest timer switch (Gaia pairing asks too). The engine schedules alarms for synced sources without checking or requesting POST_NOTIFICATIONS. BUG-745 fixed one creation path only.
- **Caveat:** Any reminder saved on the phone brings the prompt up and ends the problem. Due reminders still show as cards when the app is opened.
- **Second check:** Every requestPermission call follows a local save (or Gaia pairing); the engine schedules synced sources without one. The HLD makes an inbox hint optional once permission is DENIED, but does not cover never having asked.
- **Suggested fix:** When the engine first has an alert to schedule and permission() is denied, ask once, or show the one-time inbox hint the HLD mentions (section 5.2).
- **Related:** BUG-745, BUG-418

<a id="ma-015"></a>
#### MA-015 · Minor · A due reminder card sits on top of the full-screen photo check-in camera and covers the ghost controls and the top of the shutter button

- **Where:** `lib/features/notifications/reminder_sticky_stack.dart:86` (covered), `lib/features/notifications/reminder_sticky_stack.dart:123` (Positioned), `lib/routing/popup_route_observer.dart:37` (PopupRoute check), `lib/features/photo_series/photo_capture_screen.dart:79` (showPhotoCaptureScreen)
- **Affects:** phone only
- **When:** Let a photo series reminder fall due, unlock the vault and start the check-in (or tap its notification with the vault open).
- **Effect:** The camera opens with that same reminder's card still over it, about 80 dp above the bottom: over the ghost opacity slider and Latest/Reference switch, the lower preview and the upper edge of the shutter. With several due reminders more of the preview is hidden. The cards should step aside as they do for dialogs.
- **Cause:** The stack sits above every navigator and hides only while popupRouteOpen is true, which counts PopupRoutes. The capture screen is a MaterialPageRoute on the root navigator, opened before any check-in dialog, so it isn't counted. The series stays due until the check-in is saved.
- **Caveat:** Geometry is computed from the code, not seen on the phone.
- **Second check:** PopupRouteObserver counts only PopupRoute; the capture screen is a root MaterialPageRoute pushed before the check-in dialog, and the stack sits above every navigator at padding.bottom + 80 in portrait. Overlap is from geometry, not seen.
- **Suggested fix:** Count full-screen root routes (at least the capture screen) as covering, or hide the stack while a check-in is open.
- **Related:** BUG-041

<a id="ma-016"></a>
#### MA-016 · Minor · Hypothesis · In landscape on the phone, three due reminders with notes or long titles, or more than three, can run off the top of the screen, where the card a tapped notification asked for sits

- **Where:** `lib/features/notifications/reminder_sticky_stack.dart:80` (ordered), `lib/features/notifications/reminder_sticky_stack.dart:123` (Positioned), `lib/features/notifications/reminder_sticky_stack.dart:20` (\_kMaxVisibleStickies)
- **Affects:** phone only
- **When:** Have three due reminders with notes or two-line titles, or four or more due, and hold the phone in landscape (about 360 dp tall).
- **Effect:** The stack runs off the top of the screen, so the first card's title, and often more, can't be seen or reached. That first card is the focused or oldest one. It should fit or scroll.
- **Likely cause:** The Column is Positioned by its bottom edge only and always shows up to three cards, whatever the height. Cards are roughly 95 to 110 dp plus an 8 dp gap, above a 16 dp margin and the navigation inset, so extra text lines or the +N badge push the top one off. The focused card is ordered first, at the top.
- **Caveat:** Heights are estimated; three short reminders probably fit.
- **Second check:** Nothing limits the stack by height, but the 48 dp button claim is wrong: GlassButton gives 48 dp only inside a dialog route at compact width. Cards are nearer 95 to 110 dp, so three plain ones roughly fit in 360 dp and the overflow needs notes, long titles or the +N badge. Check on the phone in landscape.
- **Suggested fix:** Limit the number of cards by available height, or cap the stack's height and scroll it, keeping the focused card in view.
- **Related:** BUG-041

<a id="ma-017"></a>
#### MA-017 · Minor · Hypothesis · Tapping a reminder notification that launches Voyager doesn't highlight its card, and with more than three due the tapped reminder may not be shown at all

- **Where:** `lib/app/voyager_app.dart:121` (launchSourceKey), `lib/app/voyager_app.dart:384` (\_focusReminder), `lib/core/reminders/reminder_engine.dart:702` (reminderEngineProvider), `lib/main.dart:425` (\_bootstrap)
- **Affects:** phone only
- **When:** With the app closed and four or more reminders due, tap the notification of one of the newer ones.
- **Effect:** The app opens with the three oldest cards and '+N more'; the tapped one isn't brought forward or outlined. With the app already running it works. The HLD (section 5.2) says the tap focuses that sticky.
- **Likely cause:** focus() stores the key inside the ReminderEngine instance. At cold start that is the placeholder engine: the provider watches deviceIdProvider and signedInProvider, which change once the database is read and the account is admitted, so a new engine replaces it and the focused key is lost.
- **Caveat:** Depends on the tap being delivered before sign-in is restored, which the code order makes very likely (plugin init versus database open plus account admission). MOBILE_TEST_PLAN.md M4 lists cold notification taps as never run; one tap on the phone settles it.
- **Second check:** focus() lives on the engine instance, and the provider rebuilds it when deviceId and signedIn resolve, so an early tap is lost. But launchSourceKey itself waits for plugin setup, the alarm record and a pending-alarm query, so the order is a race I could not settle by reading. One cold tap with four due reminders settles it.
- **Suggested fix:** Keep the pending focus key outside the engine (its own provider), or carry it over when the engine is rebuilt.

<a id="ma-018"></a>
#### MA-018 · Minor · Hypothesis · Taking back the 'Alarms & reminders' permission silently drops every scheduled reminder until Voyager is next opened

- **Where:** `android/app/src/main/AndroidManifest.xml:61` (ScheduledNotificationBootReceiver), `lib/core/reminders/reminder_os_notifier.dart:425` (\_schedule), `lib/core/reminders/reminder_engine.dart:561` (\_checkExactAlarms)
- **Affects:** phone only
- **When:** Allow exact timing in Settings, Devices, later turn it off in Android's settings, and don't open Voyager.
- **Effect:** No reminder fires, even after a reboot. They should fall back to inexact alarms, a few minutes late.
- **Likely cause:** Android cancels an app's exact alarms and stops the app when the permission is revoked. Nothing native sets them again as inexact, and the plugin's boot and update path (rescheduleNotifications) catches ExactAlarmPermissionException by deleting the reminder from its cache. The Dart side only reschedules when the app runs.
- **Caveat:** Relies on documented Android behaviour. Check: appops set SCHEDULE_EXACT_ALARM deny (or the system switch), then dumpsys alarm.
- **Second check:** The plugin does remove the cached alarm on ExactAlarmPermissionException in its reschedule path, and nothing native falls back to inexact. That Android cancels the alarms on revoke is platform behaviour not checked here; confirm with the system switch and dumpsys alarm.
- **Suggested fix:** In a small receiver (as for timezone changes), rewrite cached exact alarms to inexact when exact alarms aren't allowed, before rescheduling.
- **Related:** BUG-418

<a id="ma-019"></a>
#### MA-019 · Minor · Tapping a reminder, a photo series alert or a sticky's open action while a sheet or a pushed chat is open changes the page behind it, so the tap seems to do nothing

- **Where:** `lib/app/voyager_app.dart:387` (\_revealPhotoSeries), `lib/features/notifications/reminder_sticky_stack.dart:223` (\_open), `lib/core/widgets/glass_surface.dart:242` (showVoyagerSheet, useRootNavigator), `lib/app/voyager_app.dart:338` (\_openGaiaChat)
- **Affects:** phone only
- **When:** Open the transaction editor, or a Gaia chat from a push. Then tap a photo series notification, or open a To-Do or Calendar item from its reminder sticky.
- **Effect:** The page underneath switches and handles the reveal, but the sheet or chat stays on top, so the user sees no change until they close it.
- **Cause:** These handlers only call router.go(). Sheets, dialogs and the pushed Gaia chat are pageless routes on the root navigator above the shell page, which go() between shell branches keeps in place. closeOtherPhotoCheckIn handles only a photo check-in.
- **Caveat:** A plain task notification tap only brings its sticky forward, which is by design; the problem starts at the sticky's open action. Not run on the phone.
- **Second check:** _revealPhotoSeries and the sticky's _open only set a request and call router.go(). showVoyagerSheet uses the root navigator and the pushed Gaia chat is a pageless root route, so both stay on top. ReminderStickyStack is mounted in the app builder, above the Navigator, so it stays tappable over a sheet.
- **Suggested fix:** Before going, maybePop the root navigator down to the shell page, letting PopScope guards ask about unsaved input.

<a id="ma-020"></a>
#### MA-020 · Minor · Tapping a Gaia push for a chat that is already open stacks a second copy of it, so Back returns to the same chat

- **Where:** `lib/app/voyager_app.dart:338` (\_openGaiaChat), `lib/features/gaia/page/gaia_page.dart:2307` (\_open)
- **Affects:** phone only
- **When:** Open a chat on the Gaia page, go Home, then tap its push. Or tap pushes from the same chat several times without going back.
- **Effect:** Each tap adds another page for that chat. Back shows the same chat again, once per tap. A draft typed in the first copy is missing from the new one, because each page has its own composer.
- **Cause:** _openGaiaChat always pushes a new GaiaRemoteChatPage on the root navigator and never checks which chat is showing.
- **Caveat:** GA-095 in GAIA_CODE_AUDIT.md covers how two open chat pages fight over the watch document, not the stacking.
- **Second check:** _openGaiaChat pushes on the root navigator with no check of what is open, while GaiaPage._open pushes on the branch navigator, so the first copy stays underneath. GA-095 covers only the watch-document clash.
- **Suggested fix:** Do nothing if that chat is the visible page; otherwise replace or pop the earlier pushed chat before opening this one.
- **Related:** BUG-756, GA-095

<a id="ma-021"></a>
#### MA-021 · Cosmetic · In the New reminder dialog the one-time date and time button overflows the dialog on a phone once the font size is raised slightly

- **Where:** `lib/features/notifications/scheduled_reminders_section.dart:1131` (Row), `lib/core/widgets/selector_pill.dart:66` (Row)
- **Affects:** phone only
- **When:** Set Android's font size one or two steps up (about 1.15 or more), then Inbox, +, with Repeats on Once.
- **Effect:** The pill 'Wed, Dec 23 at 10:00 AM' runs past the dialog's right edge and is clipped. It should ellipsize or wrap.
- **Cause:** The SelectorPill is a non-flexible child of a Row, so it gets unbounded width and its own ellipsis never applies. A 361 dp screen leaves about 233 dp (40 dp dialog insets, 24 dp padding a side); measured with the app font at 14 px the label is 176 dp plus 38 dp of icon and padding, so it fits only up to a scale of about 1.1.
- **Caveat:** Assumes the label style's default 14 px size; not seen on the phone.
- **Second check:** The pill sits in a Row without Flexible for every kind of rule, so its inner Flexible and ellipsis see unbounded width. The scale at which it overflows is an estimate.
- **Suggested fix:** Wrap the pill in Flexible.
- **Related:** BUG-808

### Journal and Dream Journal

<a id="ma-022"></a>
#### MA-022 · Major · On the phone the journal editor's Weather menu opens as a 36 dp square, so the weather can't be chosen

- **Where:** `lib/features/journal/journal_page.dart:3272` (weather PopupMenuButton constraints), `lib/features/journal/journal_page.dart:117` (\_compactEditorIcon)
- **Affects:** phone only
- **When:** Portrait phone: open any journal entry and tap the weather icon beside the mood slider.
- **Effect:** The menu holding Sunny / Cloudy / Rain / Snow is laid out in a fixed 36x36 dp box, so its rows are clipped to a sliver of the first one. A tap inside can only hit whatever row shows, normally Sunny. It should open at its normal width with all four choices.
- **Cause:** PopupMenuButton.constraints sizes the MENU, not the button (Flutter popup_menu.dart:1507 'Optional size constraints for the menu', applied at :759-762). In compact the code passes BoxConstraints.tightFor(width: 36, height: 36), meant as a button size. The expanded branch passes only minimums (40x40), so landscape and desktop work. The tight value came in with commit 1190c33e (2026-12-11), after the M5 journal pass.
- **Caveat:** Traced through the framework source, not seen on the device; one tap confirms it.
- **Second check:** Flutter popup_menu.dart:759-761 lays the menu out in ConstrainedBox(constraints) and :1709 passes the button's constraints straight to showMenu; the button itself ignores them. journal_page.dart:3272 passes tightFor(36,36) in compact, so the menu is a 36 dp box. The content is a SingleChildScrollView, so other rows are only reachable by scrolling inside that sliver.
- **Suggested fix:** Drop the compact constraints from the menu and size the button another way (style, or a SizedBox around it). Search's dialog (search_page.dart:1942) has the same misuse, but with minimums only, so it is harmless.
- **Related:** BUG-428

<a id="ma-023"></a>
#### MA-023 · Minor · Deleting an entry or dream just after closing it in Search can bring it back, because the publish still running writes the live copy over the deletion

- **Where:** `lib/core/sync/remote_sync_service.dart:1182` (\_persistPublishedRevision), `lib/core/sync/remote_sync_service.dart:1292` (\_persistPublishedDreamRevision), `lib/core/sync/remote_sync_service.dart:1402` (localSaveCount), `lib/features/journal/journal_entry_delete.dart:64` (softDeleteJournalEntry), `lib/features/search/search_page.dart:567` (\_deleteDream), `lib/features/dream_journal/dream_journal_page.dart:852` (dream delete)
- **Affects:** phone and desktop
- **When:** On a slow connection: Search, open an entry, change its text, close the dialog, then delete that entry from the results (or its own page) and confirm while the upload is still running.
- **Effect:** The entry's row becomes live again, with a version and timestamp at least as new as the deletion, and is uploaded that way, so it reappears here and on other devices although the toast said it was deleted. A deletion should win over a publish that began before it.
- **Cause:** publishEntry checks deletedAt once, before forceOverwrite...Text starts. That method then waits for deleteOperationsForDocument (a server read plus batch deletes) and afterwards _persistPublishedRevision writes the row. The BUG-796 guard re-reads the stored row only when localSaveCount has changed, and that counter moves only in saveLocalThenScheduleUpload. Soft deletes write through the repository directly, so the count is unchanged and the old live `entry` is upserted with deletedAt null. A newer row written by a sync pull during the wipe is missed the same way.
- **Caveat:** Not reproduced. The window is the length of the operation-log wipe, so usually under a few seconds; longer on slow mobile data. To settle it: hold deleteOperationsForDocument in a test, soft-delete the entry, then release it.
- **Second check:** softDeleteJournalEntry / _deleteDream write through the repository, so localSaveCount stays put and _persistPublished...Revision upserts the pre-delete copy with a version bump. That equals the tombstone's version with a later updatedAt, so it also wins on other devices. Needs a delete inside the log wipe of a publish already running; the journal page's own delete has the same path.
- **Suggested fix:** In both _persist...Revision methods always read the stored row inside the chain, stop if it is deleted, and build on it whenever its version is newer than `entry`.
- **Related:** BUG-796, BUG-795

<a id="ma-024"></a>
#### MA-024 · Minor · On the Dreams page, a title or sticky note changed on another device while a different field of that dream is being edited is not shown, and is then overwritten with the old text

- **Where:** `lib/features/dream_journal/dream_journal_page.dart:700` (\_saveNotes onSuccess), `lib/features/dream_journal/dream_journal_page.dart:482` (\_persistEntryEdits onSuccess), `lib/features/dream_journal/dream_journal_page.dart:426` (titleEdited), `lib/features/dream_journal/dream_journal_page.dart:1117` (\_reconcileSelectedEntryFromProvider)
- **Affects:** phone and desktop
- **When:** Open a dream on the phone and type in its sticky note. Meanwhile rename the dream on the PC and let it sync. Pause so the note autosaves, then press Back or edit the body. Mirror case: type in the body while the PC changes the sticky note, then edit the note on the phone.
- **Effect:** First case: the phone keeps the old title on screen and its next flush writes it over the PC's rename. Mirror case: the phone keeps the old note on screen, and the next note edit replaces the PC's note. Each field not edited here should follow the stored row.
- **Cause:** The BUG-795 change decides what was edited by comparing the fields with _selectedEntry, and lets untouched title and body follow the row, but only in _persistEntryEdits. _saveNotes still sets _selectedEntry to the saved row (which carries the new title) without updating _titleController, so the next _persistEntryEdits sees title != entry.title and treats the old title as an edit. In the other direction _persistEntryEdits takes in the new row but never updates _notesController or _notesBaseText. _reconcileSelectedEntryFromProvider can't repair either: it skips while a field has focus, and afterwards _selectedEntry already equals the fresh row.
- **Caveat:** Needs two devices on the same dream at about the same time. The body is not affected: remote body text reaches the open editor through its merge listener.
- **Second check:** _saveNotes onSuccess adopts the whole row into _selectedEntry without touching _titleController, and the next _persistEntryEdits then reads the old title as an edit; _persistEntryEdits never refreshes _notesController/_notesBaseText. _reconcileSelectedEntryFromProvider returns early on focus and later sees fresh == current. Needs two devices on one dream.
- **Suggested fix:** Use one adopt step for every save on the page (body, notes, date) that moves each untouched field, the note and _notesBaseText included, to the saved row, as the Journal page's _adoptSavedEntry does.
- **Related:** BUG-795, BUG-240

<a id="ma-025"></a>
#### MA-025 · Minor · Moving an entry to another journal (or deleting it) from the phone editor silently swaps a different entry into the editor, and further typing goes into that one

- **Where:** `lib/features/journal/journal_page.dart:2490` (\_moveEntryToJournal), `lib/features/journal/journal_page.dart:2531`, `lib/features/journal/journal_page.dart:2272` (\_selectReplacementForRemovedEntry), `lib/features/journal/journal_page.dart:2226` (\_deleteEntry), `lib/features/dream_journal/dream_journal_page.dart:807` (\_deleteEntry), `lib/features/dream_journal/dream_journal_page.dart:1272` (auto-select)
- **Affects:** phone only
- **When:** Portrait phone, one journal in view (not All journals): open an entry, tap in the body and type, tap the bookmark flag, pick another journal, keep typing. Or tap the trash and confirm.
- **Effect:** The entry list is not on screen, so nothing says the open entry changed: the title and body are now those of the journal's newest remaining entry. After a move with the keyboard up, focus returns to the body and the next words are saved into that unrelated entry. The editor should stay on the moved entry, or go back to the list; after a delete it should go back to the list.
- **Cause:** Both paths apply the two-pane rule 'select the next row' and never touch _compactShowingEditor, so the phone's full-screen editor is re-bound to remaining.first. _moveEntryToJournal does not unfocus either, although _leaveIfDeletedElsewhere (journal_page.dart:2316-2318) does so for this very reason. The dream page clears its selection and build auto-selects sorted.first in the open editor.
- **Caveat:** That focus returns to the body after the popover rests on BUG-413's documented behaviour (a field with the keyboard up gets it back). The swap itself does not depend on it.
- **Second check:** Traced both paths: _moveEntryToJournal and _deleteEntry select remaining.first and never clear _compactShowingEditor; the dream page clears the selection and build auto-selects sorted.first in the open editor. Severity lowered: the swap is plainly visible, nothing is lost, and the sibling bugs BUG-246 and BUG-773 were logged Minor. With "All journals" showing, a move keeps the entry open but a delete still swaps.
- **Suggested fix:** In compact, set _compactShowingEditor = false (and unfocus) when the open entry leaves the list, or keep the moved entry open.
- **Related:** BUG-246, BUG-773, BUG-413

<a id="ma-026"></a>
#### MA-026 · Minor · The weather fetched for a new entry is overwritten by the old cached weather

- **Where:** `lib/features/journal/journal_page.dart:1139` (\_saveNewEntryDelta onSuccess), `lib/features/journal/journal_page.dart:1115` (\_finalizeNewEntry), `lib/features/journal/journal_page.dart:1718` (\_persistEntryEdits), `lib/features/journal/journal_page.dart:1587` (\_editedOr)
- **Affects:** phone and desktop
- **When:** With a weather location set and a stale cache (app opened after some hours, weather has changed), tap New entry straight away, write or just go Back.
- **Effect:** The entry is filed with the hours-old weather. The refreshed icon reaches the row for a moment, then the next autosave or the flush on Back writes the old one back and syncs it. The icon in the editor never changes either.
- **Cause:** When the refresh lands, _saveNewEntryDelta writes the new icon and sets _selectedEntry = finalized, but leaves _weatherIcon on the cached value. Every later save compares _weatherIcon with _selectedEntry.weatherIcon through _editedOr, sees a difference, and treats the stale cached icon as the user's own edit.
- **Caveat:** Only shows when the refreshed icon differs from the cached one.
- **Second check:** _saveNewEntryDelta sets _selectedEntry only; _persistEntryEdits then runs _editedOr(_weatherIcon, _selectedEntry.weatherIcon, base) and the stale cached icon wins. _reconcileSelectedEntryFromProvider does not repair it: it returns while the entry is pending, and afterwards compares _selectedEntry, not _weatherIcon.
- **Suggested fix:** In that onSuccess, move _weatherIcon to the new value when it still equals the previous _selectedEntry.weatherIcon, as _adoptSavedEntry does. That also keeps an icon the user picked during the refresh.
- **Related:** BUG-240

<a id="ma-027"></a>
#### MA-027 · Minor · Rotating from landscape to portrait while writing an entry or dream drops you back to the list

- **Where:** `lib/features/journal/journal_page.dart:1457` (\_revealCompactEditor), `lib/features/journal/journal_page.dart:2889` (showList/showEditor), `lib/features/dream_journal/dream_journal_page.dart:1387` (\_revealCompactEditor), `lib/features/dream_journal/dream_journal_page.dart:1305`
- **Affects:** phone only
- **When:** Hold the phone in landscape, open an entry (Journal) or a dream (Dream Journal) there, start typing, then turn the phone upright.
- **Effect:** The entry list replaces the editor and the keyboard closes; the entry has to be found and reopened, with the caret position lost. Portrait to landscape keeps the editor. It should stay on the entry being written.
- **Cause:** _revealCompactEditor returns early when the width is not compact, so opening an entry in landscape never sets _compactShowingEditor. After the rotation the compact layout reads that flag as false and builds only the list, disposing the editor.
- **Caveat:** Journal text survives through _entryBodyDrafts. The dream page has no draft map, so characters typed in the last 400 ms before the switch were not traced to the end.
- **Second check:** _revealCompactEditor returns early when not compact on both pages, and the compact build reads only _compactShowingEditor, so the editor is dropped on rotation. BUG-459 was the To-Do panel only.
- **Suggested fix:** Record the open in both layouts, or on a change to compact width set the flag when the title, body or note has focus.
- **Related:** BUG-459

<a id="ma-028"></a>
#### MA-028 · Minor · Hypothesis · In landscape the Edit quote and Browse quotes dialogs have no room left once the keyboard opens

- **Where:** `lib/features/journal/journal_page.dart:3742` (\_EditQuoteDialogState.build), `lib/features/journal/journal_page.dart:3606` (\_BrowseQuotesDialogState.build)
- **Affects:** phone only
- **When:** Landscape phone: open an entry, scroll to the quote, tap it. Then Browse quotes. Both fields autofocus, so the keyboard comes up by itself.
- **Effect:** The dialog collapses to its title and buttons (likely overflowing), so the quote being typed and the search results can't be seen. It should scroll or drop its chrome, as the fixed dialogs do.
- **Likely cause:** Both are plain AlertDialogs whose title and actions are pinned and whose content only gets what is left. At about 361 dp tall, less the 24 dp dialog insets and a roughly 200 dp keyboard, the title and button row alone use all of it. The same fault was fixed in Search (BUG-613), New tracker (BUG-638) and the name dialog (scrollable: true, BUG-708), but not here.
- **Caveat:** Sizes are estimates from Material defaults; open both in landscape to confirm.
- **Second check:** Both are plain AlertDialogs with a pinned title and actions and none of the short-window handling BUG-613/638/785 added elsewhere, so a collapse is very likely. Needs a landscape run on the phone with the keyboard up to see how much is left and whether it overflows.
- **Suggested fix:** Reuse one of those treatments, such as scrollable: true for Edit quote and the short-dialog frame for Browse quotes.
- **Related:** BUG-613, BUG-638, BUG-708

<a id="ma-029"></a>
#### MA-029 · Minor · Statistics dialogs can't scroll: in landscape the lower rows run under the Close button, and a dream with a long note overflows even in portrait

- **Where:** `lib/features/journal/journal_entry_actions.dart:57` (showJournalEntryStatisticsDialog), `lib/features/dream_journal/dream_journal_page.dart:2330` (DreamStatisticsDialog), `lib/features/dream_journal/dream_journal_page.dart:2340` (Notes line)
- **Affects:** phone and desktop
- **When:** Landscape phone: long-press an entry, Statistics. Or in either orientation: long-press a dream whose sticky note runs to a few hundred words, See statistics.
- **Effect:** The content is taller than the dialog, so the last rows (reading time, mood; for dreams the end of the note and Themes) are drawn past the content area and can't be reached. The dialog should scroll.
- **Cause:** Both put a bare Column in AlertDialog.content, which is only given the height left over and does not scroll. The journal one needs about 230 dp and gets about 150 dp at 361 dp tall. The dream one prints the whole note with no line limit.
- **Caveat:** Heights are worked out from Material's default dialog padding, not measured.
- **Second check:** Neither content Column scrolls, neither dialog sets scrollable: true, and the dream dialog prints the note without a line limit. The landscape heights are worked out, not measured.
- **Suggested fix:** Wrap the content in VoyagerScrollView, as the journal settings dialog does.

<a id="ma-030"></a>
#### MA-030 · Minor · After switching to an empty journal, the next entry opened on the phone pops the keyboard up in its Title

- **Where:** `lib/features/journal/journal_page.dart:1049` (\_createEntryOptimistic post-frame requestFocus), `lib/features/journal/journal_page.dart:330` (\_selectJournal)
- **Affects:** phone only
- **When:** Portrait phone: open and close an entry, pick an empty journal in the switcher (or create one), then switch back to a journal with entries and tap one to read it.
- **Effect:** The entry opens with the caret in Title and the keyboard covering half the screen. Rows normally open with the keyboard down.
- **Cause:** Selecting an empty journal creates a blank entry without showing the editor, then calls _titleFocusNode.requestFocus() while the Title field is not in the tree. A detached FocusNode stores the request (_requestFocusWhenReparented, focus_manager.dart:1187) and takes focus when next attached, which is whichever entry is opened later. Deleting a journal's last entry from the list arms it the same way.
- **Caveat:** The blank entry itself is BUG-053 (skipped). This may also be the unfixed On This Day path noted under BUG-413.
- **Second check:** _selectJournal creates the entry without _revealCompactEditor, and _createEntryOptimistic calls _titleFocusNode.requestFocus() post-frame. focus_manager.dart:1187-1190 stores the request while the node has no parent and replays it on the next attach. Having opened an entry earlier is not needed.
- **Suggested fix:** Request focus only when the editor is on screen (not compact, or _compactShowingEditor).
- **Related:** BUG-053, BUG-413

<a id="ma-031"></a>
#### MA-031 · Minor · A journal created in Manage journals isn't opened if you leave the dialog with Back or a tap outside

- **Where:** `lib/features/journal/journal_manage_sheet.dart:186` (Close pops \_createdJournalId), `lib/features/journal/journal_manage_sheet.dart:23` (showJournalManageSheet), `lib/features/journal/journal_page.dart:747` (\_openJournalManageSheet)
- **Affects:** phone and desktop
- **When:** Gear, New journal, name it, OK, then Android Back (or tap outside the dialog) instead of Close.
- **Effect:** The page stays on the old journal; with Close it opens the new one. Related: create a journal, delete it in the same dialog, then Close. The page still tries to open the deleted journal and files a blank Untitled entry in another one.
- **Cause:** Only the Close button returns _createdJournalId; Back and the barrier pop null. The id is also never cleared when that journal is deleted in the dialog, so _selectJournal runs with an id that has no live journal, finds it empty and calls _createEntry.
- **Second check:** Only Close pops _createdJournalId, and _deleteJournal never clears it. _selectJournal on the dead id finds no entries and calls _createEntry, which files the blank entry under a live journal through _journalIdForNewEntry.
- **Suggested fix:** Keep the created id outside the route result so every way out returns it, and clear it when that journal is deleted.
- **Related:** BUG-053

<a id="ma-032"></a>
#### MA-032 · Minor · Opening an On this day memory, or changing an entry's date, doesn't scroll the phone's list to that entry

- **Where:** `lib/features/journal/journal_page.dart:1400` (\_openMemory), `lib/features/journal/journal_page.dart:2738` (\_shouldScrollToSelected consumed), `lib/features/journal/journal_page.dart:2043` (\_scrollToSelectedEntry hasClients)
- **Affects:** phone only
- **When:** Portrait phone: tap the On this day card to open a memory from a year ago, then Back.
- **Effect:** The list is where it was, usually at the top, with the memory hundreds of rows down. ON_THIS_DAY_HLD.md 5.4 says opening scrolls the list to it, and that 5.5 compact width behaves the same.
- **Cause:** The editor covers the list first, so the list is not mounted when the scroll runs: build clears _shouldScrollToSelected, then _scrollToSelectedEntry returns because the controller has no clients. Nothing re-arms it when the list comes back.
- **Second check:** In compact the list is not built while the editor covers it: build clears _shouldScrollToSelected at :2746 and _scrollToSelectedEntry returns at :2043 with no clients. HLD 5.5 says "Same behaviour" for compact width.
- **Suggested fix:** In compact, keep the flag set until the list is on screen again.

<a id="ma-033"></a>
#### MA-033 · Minor · In landscape the On this day card runs off the bottom of the phone, cutting its page buttons

- **Where:** `lib/features/journal/on_this_day_overlay.dart:58` (\_cardHeight), `lib/features/journal/on_this_day_overlay.dart:34` (top), `lib/features/journal/on_this_day_overlay.dart:215` (Positioned)
- **Affects:** phone only
- **When:** Landscape phone, a journal with On this day on and more than one memory today.
- **Effect:** The previous/next buttons along the card's foot are partly or wholly cut off, and so is the age label at the foot of the tucked strip. The card should shrink to the height available.
- **Cause:** The card is always 300 dp tall and starts 72 dp down, so it ends at 372 dp. The page has at most 361 dp in landscape, less the system bars the shell's SafeArea takes. Width is clamped to the space; height isn't.
- **Caveat:** How much is lost depends on the landscape inset, not measured.
- **Second check:** top 72 + _cardHeight 300 = 372 dp with no height clamp in the LayoutBuilder, against at most 361 dp; the caller (journal_page.dart:3531) does not override top. In landscape the expanded layout always mounts the overlay.
- **Suggested fix:** Clamp the height to the constraints less top and a margin, as is done for width.
- **Related:** BUG-428

<a id="ma-034"></a>
#### MA-034 · Minor · Moving a journal's only entry away from the list menu leaves its mood and weather in the empty editor, and the next entry written there inherits them

- **Where:** `lib/features/journal/journal_page.dart:2430` (\_moveEntryItemToJournal), `lib/features/journal/journal_page.dart:1010` (\_createEntryOptimistic)
- **Affects:** phone and desktop
- **When:** Landscape phone (or desktop): a journal with one entry, mood 2 and Rain. Long-press it, Change Journal, pick another. Then type in the now empty editor.
- **Effect:** The empty editor still shows mood 2 and Rain, and the entry created from the typing is saved with them instead of the default mood and current weather.
- **Cause:** When nothing remains, this path clears the id, entry and title by hand but not _mood or _weatherIcon. Its siblings (_moveEntryToJournal, _selectReplacementForRemovedEntry) call _clearEntryFields, which exists for this. _fileUnfiledEdit then builds the new entry from the leftovers.
- **Caveat:** Not reachable in portrait, where an empty journal can't open the editor.
- **Second check:** _moveEntryItemToJournal:2430-2434 clears the id, entry and title only. _createEntryOptimistic(fromUnfiledEdit) then takes _mood and _weatherIcon from what is left on screen.
- **Suggested fix:** Call _clearEntryFields() in that branch.
- **Related:** BUG-003

<a id="ma-035"></a>
#### MA-035 · Cosmetic · The phone's journal editor shows an entry's date without the year

- **Where:** `lib/features/journal/journal_page.dart:3317` (date pill label), `lib/features/dream_journal/dream_journal_page.dart:1537` (dream date pill, for comparison)
- **Affects:** phone only
- **When:** Portrait phone: open an entry from an earlier year, for example through On this day.
- **Effect:** The pill reads just 'Dec 23', the same as an entry written today; the year appears only in the picker. The dream editor on the same phone shows the full date and time.
- **Cause:** In compact the label is DateFormat.MMMd(), whatever the year.
- **Caveat:** Dropping the time is deliberate per the comment; the missing year may be an oversight.
- **Second check:** Compact uses DateFormat.MMMd() whatever the year; the comment explains only the dropped time. The dream pill uses formatShortDate, which includes the year.
- **Suggested fix:** Add the year when it isn't the current one.

### To-Do, Search and Trash

<a id="ma-036"></a>
#### MA-036 · Major · Editing a task's title and then its notes leaves the list showing the old title, and later actions on that row write the old title back

- **Where:** `lib/features/todo/todo_edit_panel.dart:468` (\_handleNotesChanged), `lib/features/todo/todo_edit_panel.dart:797` (\_scheduleTitleSave), `lib/features/todo/todo_edit_panel.dart:831` (\_onTitleChanged), `lib/features/todo/todo_page.dart:2818` (onTaskOptimistic), `lib/features/todo/todo_page.dart:1938` (\_taskOverrideMatches), `lib/features/todo/todo_page.dart:1857` (\_tasksWithOverrides loop), `lib/features/todo/todo_page.dart:2055` (\_toggleStar), `lib/features/todo/todo_page.dart:1949` (\_persistSortBatch)
- **Affects:** phone and desktop
- **When:** Open a task, change the title, tap into Notes with a finger (not the keyboard's Next), type a note, press Back. Typing notes first and then the title does the same. Then star the row, or reopen the task and edit its notes.
- **Effect:** The row keeps the old title although the new one is saved. Starring, reordering or setting a due date from the row then writes the old title over the new one on disk and in the cloud. Reopening the task shows the old title too.
- **Cause:** Typing a title only schedules a database write and never tells the page. The first notes keystroke sends widget.task.copyWith(notes:), which still has the old title, and the page keeps it in _taskOverrides. An override is dropped only when its title equals the stored one, which now never happens, so it masks the saved row. Row actions upsert that masked copy whole.
- **Caveat:** Not run. A provider refresh (for example a live-sync echo) that rebuilds the panel with the new title between the title save and the first notes keystroke would avoid the title-first case. A widget test of the steps settles it.
- **Second check:** Traced: _scheduleTitleSave only writes the DB and invalidates nothing; _handleNotesChanged sends widget.task.copyWith(notes:) with the old title; _taskOverrideMatches compares titles, so the override outlives every reload; _toggleStar and the row date actions upsert that masked copy whole. The keyboard Next/Done path escapes because _onTitleSubmitted sends the new title optimistically.
- **Suggested fix:** Build the optimistic copy from the live title and notes fields, and send one on title edits too. Safer still, have row actions rebase on the stored row.
- **Related:** BUG-227, BUG-249

<a id="ma-037"></a>
#### MA-037 · Major · Rescheduling a repeating task in the edit panel doesn't move its repeat, so completing it jumps back to the old day

- **Where:** `lib/features/todo/todo_edit_panel.dart:679` (\_save, dueSortChanged branch), `lib/features/todo/todo_edit_panel.dart:620` (\_save, anchor), `lib/features/todo/todo_edit_panel.dart:1457` (due date picker), `lib/features/todo/todo_edit_panel.dart:910` (\_clearDueDate), `lib/features/todo/todo_page.dart:2794` (onTaskOptimistic), `lib/features/todo/todo_page.dart:2103` (\_withRescheduledAnchor), `lib/domain/todo/todo_recurring_completion.dart:77`
- **Affects:** phone and desktop
- **When:** A task repeating monthly on the 3rd: open it, change the due date to the 20th, then tick it.
- **Effect:** The next due date is the 3rd, not the 20th. The same change made from the row's menu gives the 20th. Clearing the date in the panel also leaves the old anchor behind.
- **Cause:** _save puts the new anchor in baseUpdate, but the due-date branch writes the row from applyDueDateChange(widget.task, ...) and copies only title, list and notes from baseUpdate. The anchor and recurrence are dropped. Closing the panel doesn't repair it, because the stored old anchor is kept.
- **Caveat:** GAIA_CODE_AUDIT.md reports the same symptom for Gaia's own write path and says the panel sets the anchor; the panel computes it but doesn't write it. Not run.
- **Second check:** Traced: _save computes the anchor into baseUpdate, but the dueSortChanged branch feeds widget.task to applyDueDateChange and copies only title, listId and notes; completeTodoTask then uses the stored anchor. The later _close() save keeps stored.recurrenceAnchor. The page's optimistic path (todo_page.dart:2794) does not re-anchor either.
- **Suggested fix:** Pass baseUpdate to applyDueDateChange, or copy recurrence and recurrenceAnchor onto the saved row. Apply _withRescheduledAnchor in the page's optimistic path as well.

<a id="ma-038"></a>
#### MA-038 · Major · A task panel left open while another device renames the task writes the old title back on Back or when the app is hidden

- **Where:** `lib/features/todo/todo_edit_panel.dart:223` (didUpdateWidget), `lib/features/todo/todo_edit_panel.dart:549` (\_lifecycleFlush), `lib/features/todo/todo_edit_panel.dart:580` (\_save), `lib/features/todo/todo_edit_panel.dart:722` (\_save, unchanged), `lib/features/todo/todo_edit_panel.dart:761` (\_close), `lib/features/todo/todo_page.dart:1139` (panel task resolution)
- **Affects:** phone and desktop
- **When:** Open a task on the phone. Rename it on the PC and let it sync. On the phone, press Back or Home without editing anything.
- **Effect:** The PC's new title is replaced by the old one on every device, with no message.
- **Cause:** For the same task id the panel takes over only an outside due-date change; the title field keeps its opening text. On close or app hide, _save compares that text with the refreshed widget.task.title, reads the difference as an edit and writes it.
- **Caveat:** BUG-233 fixed this for other sheets and noted the to-do panel as safe for starring and typing notes; closing or hiding the app wasn't covered. Two devices or a widget test would confirm it.
- **Second check:** Traced: didUpdateWidget for the same id takes over only the due date and rule; _close and the pending-flush callback both call _save, which reads the untouched controller, sees it differ from the refreshed widget.task.title and writes it over the stored row. BUG-233 checked only starring and typing notes with the panel open, and its fixes never touched this panel.
- **Suggested fix:** Track the title the panel opened with. If the field is untouched, take over the newer title and don't write it.
- **Related:** BUG-233

<a id="ma-039"></a>
#### MA-039 · Minor · Back leaves the page instead of closing an open search bar (Finance, To-Do) or Study multi-select

- **Where:** `lib/features/finance/finance_page.dart:294` (\_handleSearchKey), `lib/features/finance/finance_page.dart:322` (\_closeSearch), `lib/features/todo/todo_page.dart:594` (Escape handler), `lib/features/todo/todo_page.dart:637` (\_closeListSearch), `lib/features/study/study_page.dart:63` (\_handleSystemBack), `lib/features/shell/app_shell.dart:197` (\_handleSystemBack), `lib/features/todo/todo_page.dart:612` (\_openListSearch), `lib/features/todo/todo_page.dart:1047` (didChangeDependencies)
- **Affects:** phone only
- **When:** Open the ledger search in Finance or the list search in To-Do, hide the keyboard, then press Back. In Study, turn on multi-select in a deck, pick cards, then press Back.
- **Effect:** Finance and To-Do jump to the first section, which also clears the search, or leave the app if already there. Study closes the whole deck, and reopening it clears the selection.
- **Cause:** These modes close on Esc or their X button only. The pages register no Back handler for them; Study's handler goes straight to closing the deck.
- **Caveat:** Traced in code, not run.
- **Second check:** Finance registers no Back handler, To-Do has one only for its edit panel, and Study's goes straight to _closeDeck, with _openDeck clearing the selection. Correction: leaving the page resets both searches through TickerMode, so no filter is left behind.
- **Suggested fix:** Close the search or selection first from a ShellBackInterceptors handler, as the edit panels do.
- **Related:** BUG-392, BUG-712

<a id="ma-040"></a>
#### MA-040 · Minor · "Promote to task" shows a "Deleted" toast, and its Undo leaves both the task and the subtask

- **Where:** `lib/features/todo/todo_edit_panel.dart:1138` (\_promoteSubtask), `lib/features/todo/todo_edit_panel.dart:1014` (\_deleteSubtask), `lib/features/todo/todo_edit_panel.dart:1048` (\_undoSubtaskDelete)
- **Affects:** phone and desktop
- **When:** Open a task with a subtask, promote the subtask to a task, tap Undo on the toast.
- **Effect:** The toast says the subtask was deleted. Undo brings the subtask back but keeps the promoted task, so the item exists twice.
- **Cause:** Promotion calls the ordinary delete, including its toast, whose undo knows only about the subtask.
- **Second check:** _promoteSubtask ends in _deleteSubtask, whose toast says deleted and whose undo restores only the subtask; the promoted task has a new id and is left. No doc or bug calls this intended.
- **Suggested fix:** Split the tombstone write from the toast. Give promotion its own message, and an Undo that also removes the new task.

<a id="ma-041"></a>
#### MA-041 · Minor · Undoing a subtask delete after leaving its task doesn't show the subtask, or lists it under another task

- **Where:** `lib/features/todo/todo_edit_panel.dart:1048` (\_undoSubtaskDelete), `lib/features/todo/todo_edit_panel.dart:1094` (\_undoSubtaskDelete, mounted check), `lib/features/todo/todo_edit_panel.dart:369` (\_loadSubtasks), `lib/features/todo/todo_edit_panel.dart:1211` (build, remoteTodoTasksEpochProvider)
- **Affects:** phone and desktop
- **When:** Delete a subtask, press Back, reopen the task, then tap Undo. Or, where the list and panel are side by side, tap another task before Undo.
- **Effect:** In the first case the subtask is restored but missing from the open panel until it is reopened. In the second it appears in the other task's subtask list until that panel reloads.
- **Cause:** The undo edits the _subtasks of the State that did the delete. A newly opened panel isn't told, and a State reused for another task isn't checked against parentTaskId.
- **Caveat:** The stored data is right; only the display is wrong. The toast must still be up when the task is reopened.
- **Second check:** _undoSubtaskDelete invalidates list providers but never moves remoteTodoTasksEpochProvider, the only thing an open panel listens to; the mounted branch adds the row to _subtasks with no parentTaskId check although the State is reused across tasks.
- **Suggested fix:** Add the row only if restored.parentTaskId equals widget.task.id, and move remoteTodoTasksEpochProvider on so any open panel reloads.
- **Related:** BUG-251

<a id="ma-042"></a>
#### MA-042 · Minor · Hypothesis · Trash in landscape at a large font may leave no room for its list

- **Where:** `lib/features/trash/trash_dialog.dart:180` (compact), `lib/features/trash/trash_dialog.dart:234` (content height), `lib/features/trash/trash_dialog.dart:246` (chips Wrap)
- **Affects:** phone only
- **When:** Phone in landscape, Android font size near 2.0, deleted items from many features, open Trash.
- **Effect:** The filter chips would take most or all of the content height, leaving little or no list and possibly an overflow.
- **Likely cause:** The one-row chips and small margins from BUG-770 depend on width under 600 dp. Landscape is about 800 dp wide but only about 360 dp tall, so it keeps the wrapping chips and desktop margins.
- **Caveat:** BUG-770 found landscape fine at font 1.0; large font there wasn't recorded. A screenshot or widget test at 800x360 and font 2.0 settles it.
- **Second check:** compact is width-only (isCompactWidth), so landscape keeps the Wrap and default insets. By estimate about 150 dp of content is left at font 2.0, which two or three chip rows would fill. Needs a landscape phone or an 800x360 widget test at 2.0 with many deleted kinds.
- **Suggested fix:** Use the one-row chips and small margins when the height is short too.
- **Related:** BUG-770

<a id="ma-043"></a>
#### MA-043 · Cosmetic · Light theme: To-Do rows, the To-Do editor and the calendar task editor use the raw list colour

- **Where:** `lib/features/todo/todo_page.dart:4748` (row accent), `lib/features/todo/todo_page.dart:4599` (star), `lib/features/todo/todo_page.dart:4715` (\_openDatePicker), `lib/features/todo/todo_edit_panel.dart:455` (\_listAccentColor), `lib/features/calendar/calendar_todo_panel.dart:212` (accent), `lib/features/todo/todo_settings_dialog.dart:83` (accent)
- **Affects:** phone and desktop
- **When:** Light theme, a list with a pale palette colour such as #E5C890. Look at a starred or completed task, open its editor, open it from Calendar, or open the list settings.
- **Effect:** Stars, filled checkboxes, field accents, icons and switches are pale on cream. The same colour measured 1.42:1 in the To-Do header before BUG-071 was fixed.
- **Cause:** These sites use Color(listColor) directly. The header fix resolves the colour with paletteColor(), and these sites were missed.
- **Caveat:** Contrast at these sites was not measured. The todo_settings_dialog case was already suspected, unchecked, in the BUG-599 note.
- **Second check:** _listColorFor and listColors return the stored colour, and every listed site wraps it in Color(). Only the switcher (4042) and the manage sheet resolve it. BUG-599's note flagged todo_settings_dialog.dart as unchecked and unchanged.
- **Suggested fix:** Resolve the list colour with paletteColor(value, context) at each site.
- **Related:** BUG-071, BUG-599, BUG-811

<a id="ma-044"></a>
#### MA-044 · Cosmetic · Light theme: Trash details draw amounts, stars, tag chips and the event dot in the raw stored colour

- **Where:** `lib/features/trash/trash_item_detail.dart:521` (event dot), `lib/features/trash/trash_item_detail.dart:634` (\_ranking accent), `lib/features/trash/trash_item_detail.dart:678` (child ranking accent), `lib/features/trash/trash_item_detail.dart:806` (\_subscription amount), `lib/features/trash/trash_item_detail.dart:835` (category TagChip), `lib/features/trash/trash_item_detail.dart:847` (goal amount), `lib/features/trash/trash_item_detail.dart:881` (tracker option TagChip)
- **Affects:** phone and desktop
- **When:** Light theme, Settings → Trash, open a deleted subscription, goal, ranking or finance category that had a pale colour.
- **Effect:** The headline amount, stars or chip text are hard to read on cream.
- **Cause:** Color(x.colorValue) is used without paletteColor(). TagChip also draws the colour it is given as text, unresolved.
- **Caveat:** Contrast not measured here.
- **Second check:** All seven sites use Color(x.colorValue), and TagChip draws the given colour as text with no resolve.
- **Suggested fix:** Resolve with paletteColor(value, context) before use.
- **Related:** BUG-071, BUG-811

### Calendar

<a id="ma-045"></a>
#### MA-045 · Major · In Week view, scrolling the hour grid with a finger that rests briefly on an empty slot opens a New event popup

- **Where:** `lib/features/calendar/calendar_week_timeline.dart:676` (GestureDetector.onTapDown), `lib/features/calendar/calendar_week_timeline.dart:413` (\_handleBackgroundTap), `lib/features/calendar/calendar_page.dart:1012` (\_openWeekSlotSidebar)
- **Affects:** phone and desktop
- **When:** Calendar > Week. Put a finger on an empty part of the hour grid, hold about 0.1 s (or start the drag slowly), then scroll up or down.
- **Effect:** The New event popup opens at that slot, with the title focused so the keyboard comes up, although the user meant to scroll. A long press on empty space does the same.
- **Cause:** The slot handler is on onTapDown. TapGestureRecognizer fires onTapDown once its ~100 ms press deadline passes, even while the scroll drag is still competing for the gesture; the later cancel does not undo the popup.
- **Caveat:** A quick flick that passes the touch slop within 100 ms is unaffected.
- **Second check:** onTapDown at calendar_week_timeline.dart:676 calls onSlotTap directly; Flutter fires it at the 100 ms press deadline while the scroll drag is still competing, and nothing downstream waits for the tap to win. Recoverable (a blank panel is discarded), but it sits on the basic way of scrolling the week. Not run on the phone.
- **Suggested fix:** Use onTapUp (same localPosition), which only fires when the tap wins the arena.

<a id="ma-046"></a>
#### MA-046 · Major · Editing one occurrence, or this and all future, of a repeating event that has a reminder drops the reminder from the edited part

- **Where:** `lib/domain/services/calendar_recurrence_editing.dart:119` (editRecurringEvent, thisEvent), `lib/domain/services/calendar_recurrence_editing.dart:155` (editRecurringEvent, thisAndFuture), `lib/features/calendar/calendar_page.dart:1167` (\_saveSidebarEvent), `lib/core/reminders/reminder_engine.dart:248` (bell looked up by event id), `lib/features/calendar/calendar_event_panel.dart:607` (\_saveReminder), `lib/features/calendar/calendar_page.dart:1034` (\_saveSidebarEvent)
- **Affects:** phone and desktop
- **When:** Give a weekly event a bell. Open a later occurrence, change its time or title, save, and choose "This event only" or "This and all future events".
- **Effect:** The detached occurrence, or every future occurrence, never alerts again. Its panel shows the bell off. Nothing warns the user.
- **Cause:** The split-off row gets a new id. Reminders are EntityReminder rows keyed by event id, and the save path writes only calendar rows; the engine has no fallback to recurrenceParentId.
- **Caveat:** "All events", and "This and all future" from the very first occurrence, keep the same row and so keep the bell. Traced in code, not run.
- **Second check:** editRecurringEvent mints a new id for both the override and the tail, _saveSidebarEvent only upserts event rows, and the engine looks bells up strictly by events[bell.entityId]. The reminders HLD does not cover split rows. When the first occurrence is edited with "This and all future" the row keeps its id, so its bell survives.
- **Suggested fix:** After the split, copy the bell (as set in the panel) to the new row id with setEntityReminder.

<a id="ma-047"></a>
#### MA-047 · Major · Moving a repeating event that uses chosen weekdays does not move it, and can bring deleted occurrences back

- **Where:** `lib/domain/services/recurrence_engine.dart:98` (effectiveWeekdays), `lib/domain/services/calendar_recurrence_editing.dart:235` (rebaseToAnchor), `lib/features/calendar/calendar_event_panel.dart:964` (date pick), `lib/domain/services/recurrence_engine.dart:117` (weekly branch), `lib/domain/services/calendar_recurrence_editing.dart:157` (editRecurringEvent, thisAndFuture), `lib/core/widgets/repeat_selector_popover.dart:96` (\_saveCustom)
- **Affects:** phone and desktop
- **When:** Repeat > Custom > weekly on Tue and Thu. Delete one occurrence. Open a Tuesday occurrence, pick Wednesday as the date, save as "All events" (or "This and all future").
- **Effect:** The series still falls on Tuesday and Thursday, so nothing appears on the picked Wednesday, and the Tuesday that was edited can disappear (it now lies before the series start). Deleted occurrences come back, because their exceptions moved a day off the pattern, and done marks are lost the same way.
- **Cause:** A custom weekly rule stores explicit weekdays. A date change moves the anchor, exceptions and done marks but never the weekdays, and the new anchor weekday need not be in the rule.
- **Caveat:** Only when weekdays were toggled in the custom editor. The plain "Every week" preset follows the anchor and moves correctly.
- **Second check:** recurrenceStartsOnDay uses rule.weekdays whenever it is non-empty, the date pick changes only start/end, and rebaseToAnchor never touches the rule. The edited Tuesday also vanishes when it is the first day of the new anchor range, because days before the new anchor draw nothing.
- **Suggested fix:** When the date shift is not a whole number of weeks, rotate rule.weekdays by it, or tell the user the weekdays decide the days.

<a id="ma-048"></a>
#### MA-048 · Major · The calendar to-do popup writes its old copy back on Back or tap-outside, undoing changes made on another device and even a deletion

- **Where:** `lib/features/calendar/calendar_todo_panel.dart:197` (\_handleDismissPop), `lib/features/calendar/calendar_todo_panel.dart:173` (\_trySave), `lib/features/calendar/calendar_page.dart:893` (\_saveTodoTask), `lib/data/repositories/drift_repositories.dart:1580` (upsertTasksBatch)
- **Affects:** phone and desktop
- **When:** Open a task from the calendar and leave the popup up. On another device edit, complete or delete the task and let it sync. On the phone tap outside the popup without changing anything.
- **Effect:** On this phone the task goes back to its old title, notes, date and state, and a task deleted elsewhere becomes live again; that copy is then uploaded and can win on the other devices. With no other device involved, every look at a task still rewrites and uploads it.
- **Cause:** BUG-233 was fixed for the event panel only. This popup saves on every dismissal, builds the full row from widget.task, and _saveTodoTask reads the row on disk only for the completion log, with no changed check or deleted check.
- **Caveat:** The local write is traced. What the other devices end up with depends on version ties, which needs a two-device run.
- **Second check:** Traced: _trySave always calls onSave with widget.task.copyWith (version + 1, deletedAt null) and _saveTodoTask upserts it with no changed or deleted check; upsertTasksBatch and _uploadTodoTaskNow have none either. The BUG-233 and BUG-246 notes do not list this popup. The local revert is certain; which copy wins on other devices when versions tie was not settled.
- **Suggested fix:** Do as the event panel does: write nothing when unchanged, apply only changed fields over the row on disk, and drop the save if it is deleted.
- **Related:** BUG-233, BUG-246, BUG-248

<a id="ma-049"></a>
#### MA-049 · Minor · Changing the bell together with "This event only", or then cancelling the prompt, still changes the reminder for the whole series

- **Where:** `lib/features/calendar/calendar_event_panel.dart:607` (\_saveReminder), `lib/features/calendar/calendar_event_panel.dart:594` (\_trySave), `lib/features/calendar/calendar_page.dart:1159` (\_saveSidebarEvent, scope == null)
- **Affects:** phone and desktop
- **When:** Open one occurrence of a repeating event, turn the bell on or off and also edit the title, save, then choose "This event only" or Cancel.
- **Effect:** The whole series gains or loses the reminder, though the user limited the change to one event or cancelled it.
- **Cause:** _trySave writes the bell to the series row id before onSave runs, so it lands before, and independently of, the scope prompt.
- **Caveat:** A change to the bell alone shows no prompt and applies to the series; that may be intended.
- **Second check:** _trySave runs _saveReminder against _eventId (the series row) before onSave, and _saveSidebarEvent returns on a null scope without touching the bell.
- **Suggested fix:** Pass the offset in the save payload and write it after the scope is known, against the row or rows that scope produced.

<a id="ma-050"></a>
#### MA-050 · Minor · Moving a repeating event to another date with "This and all future" brings back occurrences that were deleted or edited separately

- **Where:** `lib/domain/services/calendar_recurrence_editing.dart:152` (editRecurringEvent, first-occurrence shortcut), `lib/domain/services/calendar_recurrence_editing.dart:172` (editRecurringEvent, tail recurrenceEndDate and exceptionDates), `lib/domain/services/calendar_recurrence_editing.dart:266` (rebaseToAnchor, the version that shifts them), `lib/features/calendar/calendar_page.dart:1180` (\_shiftOverridesOf only for allEvents), `lib/features/calendar/calendar_page.dart:1034` (\_saveSidebarEvent, only allEvents calls \_shiftOverridesOf)
- **Affects:** phone and desktop
- **When:** A weekly Tuesday event with a later occurrence deleted ("This event only") or edited on its own. Open an occurrence before that one, change the date to Wednesday, save as "This and all future events".
- **Effect:** The deleted week reappears on Wednesday. For a separately edited week, both the old edited copy (Tuesday) and a new occurrence (Wednesday) show. A series end date can also cut off the last moved occurrence.
- **Cause:** The tail copies exceptionDates and recurrenceEndDate unshifted, while its done marks are shifted by the same edit. rebaseToAnchor handles this for "All events", and _shiftOverridesOf runs only for that scope.
- **Caveat:** Applies when the edit moves the date; time-only edits are fine.
- **Second check:** Traced: the tail takes master.exceptionDates and recurrenceEndDate unshifted while done marks shift, and _shiftOverridesOf runs only for allEvents. The first-occurrence shortcut has the same gap, since rebaseToAnchor is only called for allEvents. Lowered from major: it needs a date move plus an earlier deleted or edited later occurrence, and the stray items can be deleted again.
- **Suggested fix:** Shift the tail exceptions and end date by recurrenceRebaseShiftDays, and shift later overrides while pointing them at the tail id.

<a id="ma-051"></a>
#### MA-051 · Minor · After "This and all future", deleting the new series leaves its separately edited occurrences behind

- **Where:** `lib/features/calendar/calendar_event_delete.dart:228` (\_orphanedOverrideIds), `lib/domain/services/calendar_recurrence_editing.dart:155` (editRecurringEvent, tail)
- **Affects:** phone and desktop
- **When:** Edit one future occurrence alone, later edit an earlier one with "This and all future", then delete the resulting series with "All events".
- **Effect:** The separately edited occurrence stays on the calendar as a stray event, and "All events" date moves skip it too. The other way round, deleting the older half with "All events" also deletes that edited occurrence from the newer half, leaving a gap.
- **Cause:** Overrides later than the split keep recurrenceParentId of the old series row; delete and move match on the tail id.
- **Second check:** No code re-parents overrides on a split; _orphanedOverrideIds and _shiftOverridesOf match on recurrenceParentId. The reverse also holds: deleting the old first half with "All events" removes the override belonging to the new half, whose exception date then leaves a gap.
- **Suggested fix:** When splitting, re-parent overrides whose recurrenceDate is on or after the split to the tail id.

<a id="ma-052"></a>
#### MA-052 · Minor · An event that ends exactly at midnight is shown on two days and leaves the hour grid

- **Where:** `lib/domain/services/calendar_recurrence.dart:61` (durationDays), `lib/features/calendar/calendar_todo_markers.dart:100` (calendarWeekAllDayShelfEvent), `lib/features/calendar/calendar_overlap_engine.dart:101` (\_overlapItemsForDay), `lib/features/calendar/calendar_grid.dart:296` (full-day split), `lib/features/calendar/calendar_event_panel.dart:331` (\_loadFields default end)
- **Affects:** phone and desktop
- **When:** Week view: tap the 11 PM slot and save. The default one-hour length ends it at 12:00 AM.
- **Effect:** The event is not drawn at 11 PM. It becomes a bar in the all-day shelf across both days, and Month and Year views mark the next day too.
- **Cause:** Day coverage compares the calendar dates of start and end, so an end at 00:00 counts as the next day although no time is spent in it.
- **Caveat:** Events that really run past midnight also go to the shelf; that looks intended.
- **Second check:** Traced: default end is start + 1 h, so 11 PM ends at 00:00 next day; durationDays becomes 1, the shelf test and overlap filter compare dates only. calendar_grid.dart:296 has the same test.
- **Suggested fix:** Treat an end at local midnight after the start as belonging to the previous day at all four sites, ideally through one shared helper.

<a id="ma-053"></a>
#### MA-053 · Minor · Opening a to-do from the calendar raises the keyboard over the popup, and it returns after picking a date or list

- **Where:** `lib/features/calendar/calendar_page.dart:999` (focusTitleOnOpen: true), `lib/features/calendar/calendar_todo_panel.dart:352` (date pill onTap), `lib/features/calendar/calendar_todo_panel.dart:423` (list pill onTap)
- **Affects:** phone only
- **When:** On the phone, tap a to-do marker in the calendar. Then tap the date pill and pick a day.
- **Effect:** Gboard opens at once for a task the user only wanted to look at, shrinking the popup, and returns after the picker closes.
- **Cause:** The event panel was fixed (no title focus for existing events on Android, focus dropped before pickers). The to-do popup still has both behaviours.
- **Caveat:** The keyboard returning after a pick follows from BUG-606 behaviour and was not run.
- **Second check:** _showTodoPopup passes focusTitleOnOpen: true with no platform check, and neither picker drops focus first, unlike _dropTouchFocus in the event panel. The BUG-605 and BUG-606 fixes name only the event panel. The keyboard returning after a pick was not run.
- **Suggested fix:** Pass focusTitleOnOpen: !isAndroid and unfocus on touch before opening each picker.
- **Related:** BUG-605, BUG-606

<a id="ma-054"></a>
#### MA-054 · Minor · Edits typed in the calendar to-do popup are lost if Android kills the app in the background

- **Where:** `lib/features/calendar/calendar_todo_panel.dart:63` (initState, no lifecycle listener), `lib/features/calendar/calendar_page.dart:981` (\_showTodoPopup)
- **Affects:** phone only
- **When:** Open a to-do from the calendar, type notes, press Home, and let Android reclaim the app.
- **Effect:** The typed changes are gone on return.
- **Cause:** The event panel keeps a draft on hide (BUG-610, BUG-623). The to-do popup saves only when it is dismissed.
- **Second check:** CalendarTodoPanel has no lifecycle listener and no draft, and saves only from dismissal or submit; the BUG-610 and BUG-623 fixes cover the event panel only.
- **Suggested fix:** Save the changed fields on AppLifecycleListener.onHide, or keep a draft as the event panel does.
- **Related:** BUG-610, BUG-623

<a id="ma-055"></a>
#### MA-055 · Minor · Cancelling the "Change repeating event?" prompt throws away everything typed in the event panel

- **Where:** `lib/features/calendar/calendar_page.dart:1159` (\_saveSidebarEvent), `lib/features/calendar/calendar_page.dart:772` (onSave pops the panel first)
- **Affects:** phone and desktop
- **When:** Open an occurrence of a repeating event, type notes, save or tap outside. When the prompt appears, press Back or tap beside it.
- **Effect:** The prompt closes, the panel is already gone, and the edits are lost with no message.
- **Cause:** The panel is popped before the prompt is shown, and a null scope returns without keeping the values.
- **Caveat:** Cancel may be meant to discard; Back and a tap outside are the surprising cases.
- **Second check:** onSave pops the panel, then _saveSidebarEvent returns on a null scope with only resetSidebar. On Android the edit draft is also cleared, in the panel's dispose. The dialog does have an explicit Cancel button, for which discarding may be meant.
- **Suggested fix:** Ask for the scope while the panel is still open and return to it on cancel, or reopen the panel with the edits.

<a id="ma-056"></a>
#### MA-056 · Minor · If the open calendar is deleted on another device, the Calendar page stays on it, empty, and files new events in it

- **Where:** `lib/features/calendar/calendar_page.dart:1727` (repair runs only after the manage sheet), `lib/features/calendar/calendar_page.dart:712` (initialCalendarId), `lib/features/calendar/calendar_page.dart:386` (\_applySavedCalendarPreferences)
- **Affects:** phone and desktop
- **When:** Phone on calendar "Work". Delete "Work" on the desktop and let it sync. On the phone, add an event.
- **Effect:** The page shows an empty grid with no selected calendar. The new event is stored under the deleted calendar id, so after a restart it shows only in the all-calendars view.
- **Cause:** A dead selection is replaced only in _openCalendarManageSheet and in the first restore after launch, not when calendarsProvider changes.
- **Second check:** No listener repairs _selectedCalendarId: the build falls back to a null selectedCalendar, _followChangedDefaultCalendar acts only on a changed default, and the only live-id check is after the manage sheet. initialCalendarId takes the dead id first. After a restart _restoreSavedCalendarView picks a live calendar.
- **Suggested fix:** Run the same live-id check when calendarsProvider updates.

<a id="ma-057"></a>
#### MA-057 · Minor · Deleting or ticking an event inside the "+N" list leaves the old row there

- **Where:** `lib/features/calendar/calendar_day_grid.dart:2358` (CalendarDayOverflowEventsPopover), `lib/features/calendar/calendar_day_grid.dart:2198` (showCalendarOverflowEventsPopover)
- **Affects:** phone and desktop
- **When:** Month view: tap "+N" on a busy day, long-press an event in the list, choose Delete or Mark as done.
- **Effect:** The row stays unchanged until the list is closed, so the action looks as if it failed. Tapping the row still opens the deleted event.
- **Cause:** The popover is a separate route drawing the list it was opened with. The to-do popover beside it was changed to watch its provider for this reason.
- **Second check:** CalendarDayOverflowEventsPopover is a StatelessWidget drawing the captured list, and no entry-menu action closes or rebuilds its route; the sibling to-do popover was fixed for exactly this. To-dos inside the "+N" list are stale too.
- **Suggested fix:** Watch the event provider and filter to the ids still present for that day, closing when empty, as CalendarDayTodoPopover does.

<a id="ma-058"></a>
#### MA-058 · Minor · In landscape, the "+N" event list and the day to-do list cut off long lists and cannot be scrolled

- **Where:** `lib/features/calendar/calendar_day_grid.dart:2383` (CalendarDayOverflowEventsPopover Column), `lib/features/calendar/calendar_day_grid.dart:2304` (CalendarDayTodoPopover Column), `lib/core/widgets/contextual_popover.dart:424` (maxHeight)
- **Affects:** phone and desktop
- **When:** Phone in landscape (about 360 dp high), a day with 12 or more events or to-dos in the list. Tap "+N" or the to-do badge.
- **Effect:** Rows past about the eleventh are clipped and cannot be reached.
- **Cause:** Rows are 28 dp apart in a plain Column, and the popover route caps the height at the viewport minus 16 dp without a scroll view.
- **Caveat:** Portrait holds about 27 rows, so it rarely shows there.
- **Second check:** Neither the Column, ContextualPopover nor its route adds a scroll view; at 360 dp the cap is 344 dp, so 16 + 28n overflows from 12 rows. Rare, since it needs 12 or more rows in one list.
- **Suggested fix:** Wrap the Column in VoyagerScrollView.

<a id="ma-059"></a>
#### MA-059 · Minor · Rows in the calendar "+N" and to-do lists and the "Clear due date" button are too small for a finger

- **Where:** `lib/features/calendar/calendar_day_grid.dart:2347` (\_PopoverTodoRow height 24), `lib/features/calendar/calendar_day_grid.dart:2411` (event row height 24), `lib/features/calendar/calendar_todo_panel.dart:394` (Clear due date, 24x24)
- **Affects:** phone only
- **When:** On the phone, open a "+N" list and tap one of several rows, or clear a due date in the to-do popup.
- **Effect:** Rows are 24 dp high and 28 dp apart, so the neighbouring row is easily opened. The clear button is 24 dp beside the date pill.
- **Cause:** Desktop sizes are used on touch. Elsewhere the app uses 48 dp targets on Android.
- **Second check:** Heights and the 24 dp tightFor constraint read as described, with no Android branch. BUG-656 covers Finance only.
- **Suggested fix:** Use taller rows on Android and kMinTouchTarget for the clear button.
- **Related:** BUG-656

<a id="ma-060"></a>
#### MA-060 · Minor · Turning off "All day" on an imported event makes it a 24-hour event from noon to 11:59 AM the next day

- **Where:** `lib/features/calendar/calendar_event_panel.dart:459` (\_toggleFullDay), `lib/domain/services/calendar_event_import.dart:212` (all-day end 23:59)
- **Affects:** phone and desktop
- **When:** Import an all-day event, open it, turn off All day and save.
- **Effect:** The time reads 12:00 PM to 11:59 AM on the next day. In Week view the event stays in the all-day shelf, now across two days.
- **Cause:** The toggle adds 12 hours to both ends. Events made in the app have a one-hour length, but imported ones end at 23:59.
- **Second check:** An all-day import gets start 00:00 and end 23:59, and _toggleFullDay adds 12 h to both, giving 12:00 PM to 11:59 AM next day.
- **Suggested fix:** When the length is about a full day, set noon to 1 PM on the first day.

<a id="ma-061"></a>
#### MA-061 · Minor · After tapping "This week" late in the evening, a new all-day event covers two days

- **Where:** `lib/features/calendar/calendar_page.dart:1438` (\_defaultNewEventDate, week mode), `lib/features/calendar/calendar_page.dart:1484` (\_goToToday sets \_focused = now), `lib/features/calendar/calendar_event_panel.dart:331` (\_loadFields)
- **Affects:** phone and desktop
- **When:** After 11 PM, in Week view, go to another week, tap "This week", then Add event and save with All day left on.
- **Effect:** The event is drawn on today and tomorrow. At any other hour the event keeps a hidden time of day and sorts below earlier timed events in Month view.
- **Cause:** Week mode returns _focused with its clock time, and the panel adds one hour to the start even for an all-day event.
- **Second check:** _goToToday stores DateTime.now() for week mode, _defaultNewEventDate returns it unchanged, and _loadFields keeps the hour and adds 1 h, so an 11 PM start crosses midnight. Paging or switching view resets _focused to a plain date, so it needs exactly this order. The Month sort claim holds too: calendar_day_grid.dart:157 sorts bars by start including the hour.
- **Suggested fix:** Return DateUtils.dateOnly(_focused) in week mode.

<a id="ma-062"></a>
#### MA-062 · Minor · Dismissing the Import dialog while it is importing hides the new events and the Undo message

- **Where:** `lib/features/calendar/calendar_import_dialog.dart:172` (\_import, ref.invalidate)
- **Affects:** phone and desktop
- **When:** Paste a large import, tap Import, and press Back, Cancel or outside the dialog before it finishes.
- **Effect:** The events are saved but do not appear until something else refreshes the calendar, and there is no "Imported N events" toast with Undo. A user may import them again.
- **Cause:** The widget ref is used after the awaits. Riverpod throws once the dialog is unmounted, which skips the refresh, the permission request and the toast. The container captured at line 120 is used only for undo.
- **Caveat:** How often this can be hit depends on how long a real import takes on the phone. Timing an import of 50 or more events would settle it.
- **Second check:** Settled by reading: riverpod 2.6.1 ref.invalidate throws StateError once the widget is unmounted, the dialog is dismissible and its Cancel stays enabled while importing, and line 172 has no mounted check. Only how easily a person hits the window is open: the writes are local SQLite, so it is short except for big imports.
- **Suggested fix:** Use container.invalidate and container.read there, or block dismissal while _importing.

<a id="ma-063"></a>
#### MA-063 · Cosmetic · Back-to-back events shorter than 18 minutes are drawn over each other in Week view

- **Where:** `lib/features/calendar/calendar_overlap_engine.dart:249` (layoutDayColumn height), `lib/features/calendar/calendar_overlap_engine.dart:109` (endMinutes)
- **Affects:** phone and desktop
- **When:** Two events, 9:00-9:05 and 9:05-9:10, in Week view.
- **Effect:** The second bar covers most of the first and its title.
- **Cause:** Bars have a minimum height of 18 px (18 minutes), but overlaps are decided from the real end times. To-dos already use their drawn height.
- **Second check:** 60 px per hour and an 18 px minimum height, while _overlapItemsForDay uses the real end for events; to-dos use taskMinutes.
- **Suggested fix:** Use max(end, start + taskMinutes) as the end when detecting overlaps.

<a id="ma-064"></a>
#### MA-064 · Cosmetic · With workouts shown on the calendar, the Week view date label for today is wider than its column on a phone

- **Where:** `lib/features/calendar/calendar_week_timeline.dart:145` (CalendarWeekDayDateLabel.withMarker), `lib/features/calendar/calendar_week_timeline.dart:714` (label cell)
- **Affects:** phone and desktop
- **When:** Turn on "Show workouts on calendar", complete a workout today, open Week view in portrait at 361 dp.
- **Effect:** The dumbbell and the date circle overflow the column and run into the next day (striped marker in debug builds).
- **Cause:** The icon (9.35), gap (2) and circle (text width + 10, about 47) sit in an unshrinkable Row about 58 dp wide, against a column of at most about 49 dp.
- **Caveat:** Measured from the font file, not seen on the phone. Longer dates on other workout days (about 48-50 dp) are borderline too.
- **Second check:** Settled by measuring the shipped Iosevka Aile Regular at 11 px: "Dec 23" is 36.9 dp, so icon + gap + circle is about 58 dp against a column of at most 49 dp, a 9-11 dp overflow at font scale 1. The BUG-733 fix covered only the month cell.
- **Suggested fix:** Put the marker above the label, or scale the pair down to the column.
- **Related:** BUG-733

<a id="ma-065"></a>
#### MA-065 · Cosmetic · In the light theme, calendar and list colours are paler in some calendar dialogs than on the grid

- **Where:** `lib/features/calendar/calendar_manage_sheet.dart:181` (leading dot), `lib/features/calendar/calendar_overlay_dialog.dart:88` (dot), `lib/features/calendar/calendar_event_panel.dart:866` (calendar flag menu), `lib/features/calendar/calendar_todo_panel.dart:212` (accent)
- **Affects:** phone and desktop
- **When:** Light theme. Open Manage calendars, the overlay dialog, a to-do popup, or the calendar menu in the event panel.
- **Effect:** The dots and accents use the pale dark-theme tint, while the same colour on the grid is the darker light-theme one.
- **Cause:** These sites build Color(value) directly instead of paletteColor(value, context).
- **Second check:** Confirmed for the manage sheet, overlay dialog, event-panel calendar menu and to-do popup accent. Dropped the two event-panel accent sites (event_panel 1112, page 723): that accent only tints a theme the panel overrides with paletteColor, and no border is drawn, so I found no visible effect.
- **Suggested fix:** Use paletteColor at these sites.
- **Related:** BUG-214

### Analytics

<a id="ma-066"></a>
#### MA-066 · Major · With the week set to start on Sunday, a weekly tracker's detail calendar shows every logged week as empty, and a value entered there shows nowhere else

- **Where:** `lib/features/analytics/analytics_page.dart:6461` (\_HeatmapWeekBlockState.\_weekStart), `lib/features/analytics/analytics_page.dart:6463` (\_findValue), `lib/features/analytics/analytics_page.dart:6497` (periodDate), `lib/features/analytics/analytics_page.dart:6238` (\_HeatmapMonthTile, monthGridDates), `lib/domain/services/periodic_prompt_service.dart:19` (kTrackerStorageWeekStartsMonday), `lib/features/settings/settings_page.dart:529` (Week starts on Monday)
- **Affects:** phone and desktop
- **When:** Settings > turn off 'Week starts on Monday'. Analytics > tap the name of a weekly Boolean, Dropdown or Number (heatmap) tracker that has logged weeks. Then tap a week in the calendar, enter a value and Save.
- **Effect:** All logged weeks are drawn as never logged. A value saved there is filed under the Sunday, so it shows in that calendar only: the grid row, the inbox and the bell still treat the week as unlogged.
- **Cause:** The block uses rowCells.first, the first column of the displayed week, as the storage key. With a Sunday-first calendar that is a Sunday, but every stored weekly value is keyed on Monday (trackerPeriodStartFor), so the index lookup misses. The popover then writes id and periodStart for the Sunday. The setting's own comment says it is display-only.
- **Caveat:** The stray Sunday row is moved to a Monday only when another device pulls it (remote_sync_service weekly re-anchoring); on this phone it stays orphaned.
- **Second check:** Traced _HeatmapWeekBlock: rowCells.first is a Sunday when weekStartsOnMonday is off, the index is keyed by exact day, and every other reader and writer uses trackerPeriodStartFor (Monday). Correction: a value saved there does show in that calendar; it is missing everywhere else.
- **Suggested fix:** Look up and save the block under the storage Monday that covers it (the row's Monday, or weeklyTrackerStorageAnchor(rowCells.first)), and label it with that date.

<a id="ma-067"></a>
#### MA-067 · Major · Editing a tracker twice from its detail popup silently undoes the first edit

- **Where:** `lib/features/analytics/analytics_page.dart:5265` (\_StatisticDetailPopup.tracker), `lib/features/analytics/analytics_page.dart:5363` (Edit tracker onPressed), `lib/features/analytics/analytics_page.dart:4803` (\_showStatisticDetail builder), `lib/features/analytics/analytics_page.dart:7854` (\_TrackerDialogState.\_submit version)
- **Affects:** phone and desktop
- **When:** Analytics > tap a tracker's name > pencil in the popup > rename it > Save. Without closing the popup, tap the pencil again and change only the colour > Save.
- **Effect:** After the first Save the popup still shows the old name and colour. The second dialog opens with the old name, and its Save writes that old name back, so the rename is lost. If the type or cadence was changed, the popup also keeps drawing and editing the old type's calendar.
- **Cause:** The popup holds the StatisticTracker it was opened with and never watches trackersProvider. The dialog rebuilds the whole tracker from that stale object, and upsertTracker writes every column. Both saves also carry the same version (old + 1), so sync decides between them by time only.
- **Second check:** The popup is given a fixed tracker object and passes it to _TrackerDialog on every pencil tap; _submit rebuilds all columns from it and upsertTracker writes them all with version old+1. Nothing re-reads by id. The second dialog does visibly open with the old values.
- **Suggested fix:** Resolve the tracker by id from trackersProvider in the popup's build, falling back to the passed one for built-in trackers, and pass that to the body and the dialog.

<a id="ma-068"></a>
#### MA-068 · Minor · Changing a sparkline tracker from daily to monthly lets one old daily reading pose as the month's value, and editing the month overwrites it

- **Where:** `lib/features/analytics/sparkline_touch.dart:142` (resolveSparklinePeriod), `lib/features/analytics/sparkline_touch.dart:86` (sparklinePeriodAnchorX), `lib/features/analytics/analytics_page.dart:4508` (\_MorphPopoverState.\_commit id), `lib/features/analytics/analytics_page.dart:4523` (periodStart), `lib/app/providers.dart:2496` (trackerValuesProvider)
- **Affects:** phone and desktop
- **When:** Have a daily Number tracker with display style Sparkline and several readings. Pencil > Cadence: weekly, monthly or yearly > Save. Tap the current period on its chart, type a value, Save.
- **Effect:** The editor opens prefilled with whichever daily reading of that month comes first. Saving replaces it and moves it to the 1st, so that day's reading is gone if the cadence is switched back. 'Entries logged', average and streaks in the popup also still count all the daily rows.
- **Cause:** trackerValuesProvider hides rows of another type but not rows off the current cadence. resolveSparklinePeriod matches any row whose date falls in the period, and _commit reuses that row's id with periodStart set to the period start. The heatmap calendars match the exact period start for this reason, and ANALYTICS_EXPLANATION.md lines 28 and 108 promise that a cadence switch can't overwrite daily entries.
- **Second check:** trackerValuesProvider filters by reading type only. resolveSparklinePeriod returns the first row whose date maps into the period, and _commit reuses its id with periodStart set to the period start. ANALYTICS_EXPLANATION.md line 28 promises the opposite; the month and year heatmap boxes match exactly.
- **Suggested fix:** Match only rows whose periodStart equals the period's canonical start, in the sparkline lookups and in the statistics sections.
- **Related:** BUG-100

<a id="ma-069"></a>
#### MA-069 · Minor · A number typed in the inbox's Log stats is lost if the section is folded before Save

- **Where:** `lib/features/notifications/notification_inbox_popover.dart:2953` (\_toggleExpanded), `lib/features/notifications/notification_inbox_popover.dart:3372` (\_SliverRevealState.build), `lib/features/notifications/notification_inbox_popover.dart:3111` (\_saveAll), `lib/features/analytics/tracker_entry_row.dart:276` (TrackerEntryRowState.dispose)
- **Affects:** phone and desktop
- **When:** Bell > Log stats > type a number for a tracker > tap the 'Log stats' header to fold the section. Open it again, or close the inbox.
- **Effect:** The typed number is gone with no message, and the reopened section has an enabled Save button with nothing to save. Every other exit (tap outside, Back, date change, tapping a tracker's name) saves it.
- **Cause:** Folding drops the section's body once the animation ends, which disposes the rows and their text controllers. _toggleExpanded does not call _saveAll, and the row's dispose does not commit. _dirtyTrackerIds keeps the id, so Save stays enabled.
- **Second check:** _toggleExpanded has no _saveAll call, _SliverReveal drops the body once closed, and the row's dispose doesn't commit. _dirtyTrackerIds keeps the id. All other exits call _saveAll.
- **Suggested fix:** Await _saveAll() before collapsing, as _setDate does.

<a id="ma-070"></a>
#### MA-070 · Minor · A Dropdown tracker's options are wiped by editing it while it is temporarily another type

- **Where:** `lib/features/analytics/analytics_page.dart:7053` (\_TrackerDialogState.initState), `lib/features/analytics/analytics_page.dart:7809` (\_submit enumOptions), `lib/features/analytics/analytics_page.dart:7836` (enumOptions), `lib/features/analytics/analytics_page.dart:7247` (type-change notice)
- **Affects:** phone and desktop
- **When:** Edit a Dropdown tracker, set Type to Number, Save. Edit it again (rename it, say) and Save. Then set Type back to Dropdown.
- **Effect:** The option list is empty and has to be retyped, although the dialog promised that the logged values 'come back if you switch the type back'. Until the options are typed identically, the values have no entries in the picker or the statistics.
- **Cause:** The option controllers are filled only when the stored type is enumType. On the second edit the type is integer, so _enumOptions is empty and _submit saves enumOptions: [].
- **Second check:** initState fills the option controllers only when the stored type is enumType, and _submit writes enumOptions unconditionally. The first save (Dropdown to Number) keeps the options; the second wipes them.
- **Suggested fix:** Load the option controllers from t.enumOptions whatever the type, or keep the tracker's own options when the type isn't Dropdown.

<a id="ma-071"></a>
#### MA-071 · Minor · Renaming a Dropdown tracker's option cuts its past entries loose: the statistics show 0 for the renamed option

- **Where:** `lib/features/analytics/analytics_page.dart:7553` (option text field), `lib/features/analytics/analytics_page.dart:7836` (\_submit enumOptions), `lib/features/analytics/analytics_page.dart:5028` (\_DetailStatisticsSection enum counts), `lib/features/analytics/analytics_page.dart:4375` (\_valueEditor initialValue), `lib/features/analytics/tracker_entry_row.dart:374` (enum sync)
- **Affects:** phone and desktop
- **When:** Log a few days with option 'Okay'. Pencil > correct the option to 'OK' > Save. Open the tracker's popup, or a logged day.
- **Effect:** The popup lists 'OK 0' and the old days appear under no option. Opening such a day shows an empty picker, and the inbox shows that day's row as blank. No warning is given.
- **Cause:** Values store the option's text (TrackerValue.enumValue), and options are plain strings with no id. Renaming one changes only the tracker's list. ANALYTICS_PAGE.md section 1 specifies enum ids.
- **Second check:** Values hold the option's text; _submit replaces only the tracker's list. The popup's per-option counts, the popover picker and the inbox sync all match by exact text. No warning exists.
- **Suggested fix:** When an existing option is renamed, rewrite the values that hold the old text in the same save, or give options stable ids.

<a id="ma-072"></a>
#### MA-072 · Minor · A sparkline ignores readings older than its window and draws a false 0 up to the first one inside it

- **Where:** `lib/domain/services/analytics_service.dart:117` (interpolateConsecutive dayMap), `lib/domain/services/analytics_service.dart:196` (leading days), `lib/features/analytics/analytics_page.dart:1241` (\_SparklineRow), `lib/features/analytics/analytics_page.dart:5855` (\_ConsecutiveCalendarChart)
- **Affects:** phone and desktop
- **When:** Have a daily Number tracker with display style Sparkline (e.g. weight) logged 40 days ago and again 10 days ago, with 'Fit axis to data' off. Look at its card, and press the chart before the 10-day reading.
- **Effect:** The first 20 days sit at 0 and then jump to the reading, and the bubble there says '0' in grey as an estimate. If every reading is older than the window, the chart is empty. The line should carry on from the earlier reading.
- **Cause:** Records before the window's start (diff < 0) are dropped, so the first in-window record is treated as the tracker's first ever, and the leading days fall into the 'series did not exist yet' branch that emits 0.
- **Second check:** interpolateConsecutive drops diff < 0 and emits 0 before the first in-window record (window is 30 periods on the card, 180 days in the popup). The code comment defends the 0 only for days before the tracker's first record ever, which isn't this case.
- **Suggested fix:** Keep the last record before the window as a known point with a negative x, so the leading days are interpolated from it.

<a id="ma-073"></a>
#### MA-073 · Minor · A tracker reordered on another device keeps its old place on the phone until the app restarts

- **Where:** `lib/features/analytics/analytics_page.dart:1935` (\_HeatmapBucketState.didUpdateWidget), `lib/features/analytics/analytics_page.dart:1027` (\_SparklineStackState.didUpdateWidget), `lib/features/analytics/analytics_page.dart:1974` (\_persist)
- **Affects:** phone and desktop
- **When:** Open Analytics on the phone. On the desktop, drag a tracker to another place in its group. Wait for sync and look at the phone, then drag another tracker on the phone.
- **Effect:** The phone keeps the old order although its database has the new one. The next drag on the phone writes the stale order back over the desktop's. The new order should appear live.
- **Cause:** With the same set of ids, both lists refresh the tracker objects but always keep the local _items order, to protect an in-flight reorder. Nothing drops that order once the write has landed, and the page stays mounted in the shell. This is BUG-249's fault, fixed in To-Do only.
- **Second check:** Both didUpdateWidget methods keep the local _items order whenever the id set is unchanged, with no check of _persistInFlight, so it happens even with no drag on the phone. The next drag's _persist compares the refreshed sortOrder with the stale index and writes the old order back.
- **Suggested fix:** Keep the local order only while _persistInFlight is running; otherwise sort the incoming list by compareTrackerOrder.
- **Related:** BUG-249

<a id="ma-074"></a>
#### MA-074 · Minor · Back throws away a value typed in the Analytics value popover, while a tap outside saves it

- **Where:** `lib/features/analytics/analytics_page.dart:3692` (\_showMorphPopover route), `lib/features/analytics/analytics_page.dart:4543` (\_dismiss), `lib/features/analytics/analytics_page.dart:4271` (DismissIntent)
- **Affects:** phone only
- **When:** Analytics > tap a Number square > type a value > Back (hides the keyboard) > Back. Or tap a Boolean square, flip the switch, press Back once.
- **Effect:** The popover closes and nothing is saved. A tap outside with the same edit saves it, as does Esc on desktop, and in the inbox Back saves too.
- **Cause:** The popover is a bare PageRouteBuilder with no PopScope, so system Back pops the route without going through _dismiss.
- **Second check:** analytics_page.dart has no PopScope at all, the popover is a plain PageRouteBuilder, and only tap-outside and DismissIntent reach _handleOutsideTap. ANALYTICS_EXPLANATION.md line 100 says dismissing autosaves.
- **Suggested fix:** Wrap the popover in a PopScope that routes a system pop through _handleOutsideTap.

<a id="ma-075"></a>
#### MA-075 · Minor · Back or a tap beside the New tracker dialog discards everything typed, with no question

- **Where:** `lib/features/analytics/analytics_page.dart:303` (\_createTracker), `lib/features/analytics/analytics_page.dart:4704` (\_editTracker), `lib/features/analytics/analytics_page.dart:7677` (\_TrackerDialogState.build), `lib/core/widgets/voyager_dialog.dart:15` (barrierDismissible default)
- **Affects:** phone and desktop
- **When:** Analytics > New tracker > type a name, pick Dropdown and add several options. Tap just outside the dialog, or press Back with the keyboard hidden.
- **Effect:** The dialog closes and the name and options are gone. Nothing asks first and no draft is kept.
- **Cause:** showVoyagerDialog is barrier-dismissible by default and _TrackerDialog has no PopScope or dirty check. The LeetCode track form and the study card editor had the same fault and now guard their edits.
- **Second check:** showVoyagerDialog is barrier-dismissible by default, _TrackerDialog has no PopScope or dirty check, and null is simply returned. The form is short, so little is lost.
- **Suggested fix:** Guard a changed dialog with a PopScope that asks before discarding.
- **Related:** BUG-144, BUG-186

<a id="ma-076"></a>
#### MA-076 · Minor · Tapping a square of a built-in heatmap row (Journal Entries) does nothing on the phone

- **Where:** `lib/features/analytics/analytics_page.dart:3564` (\_HoverEditPopoverState.\_handleTap), `lib/features/analytics/analytics_page.dart:3664` (build), `lib/features/analytics/analytics_page.dart:2351` (\_HeatmapRow cell)
- **Affects:** phone only
- **When:** Analytics > tap any square of the 'Journal Entries' row, or a day in the Entries, Dream Today or Workout Today popup's calendar.
- **Effect:** Nothing happens. The bubble with the date and 'Journaled / Not journaled' never appears, and the row's detail popup doesn't open either; only the gaps between squares open it.
- **Cause:** The bubble is shown only from MouseRegion.onEnter, which a finger never triggers. The square's GestureDetector still claims the tap, and _handleTap returns at once for a read-only tracker, so the tap doesn't reach the tile behind.
- **Second check:** readOnly is tracker.isDefault; _handleTap returns first, _show is only called from MouseRegion.onEnter, and the square's GestureDetector sits above the tile's tap layer. BUG-635 and BUG-672 did not cover it.
- **Suggested fix:** For a read-only square, show or hide the bubble on a touch tap, as BUG-672 did for the LeetCode calendar.
- **Related:** BUG-672, BUG-635

<a id="ma-077"></a>
#### MA-077 · Minor · A tracker's Statistics dialog can't be opened by touch, so Total, First logged and Last logged are unreachable on the phone

- **Where:** `lib/features/analytics/analytics_page.dart:4685` (\_statTileMenuItems), `lib/features/analytics/analytics_page.dart:930` (\_StatTileState.build), `lib/features/analytics/analytics_page.dart:5214` (\_TrackerStatisticsDialog), `lib/features/analytics/tracker_entry_row.dart:53` (\_QuickDragGestureRecognizer)
- **Affects:** phone only
- **When:** Analytics > long-press any sparkline tracker's name, or the name of a heatmap tracker in a group of two or more.
- **Effect:** The row lifts for reordering and the menu never opens. The detail popup doesn't show those three figures.
- **Cause:** The 200 ms hold-to-drag wins the pointer before the 500 ms long press that opens the menu. BUG-625 settled this by moving only Delete into the edit dialog; Statistics exists nowhere else. A heatmap row alone in its group has no drag, so its menu does open.
- **Second check:** The 200 ms delayed drag wins before the menu's 500 ms long press; _TrackerStatisticsDialog has only that menu as a caller. The BUG-625 entry says the detail popup shows the statistics, but Total, First logged and Last logged are not among its rows.
- **Suggested fix:** Add Total, First logged and Last logged to the detail popup's statistics section.
- **Related:** BUG-625

<a id="ma-078"></a>
#### MA-078 · Minor · Clearing a logged number in the inbox and pressing Save does nothing, and the old number comes back

- **Where:** `lib/features/analytics/tracker_entry_row.dart:663` (\_saveInt), `lib/features/analytics/tracker_entry_row.dart:246` (\_commitPendingForDateChange), `lib/features/analytics/analytics_page.dart:4479` (\_commit)
- **Affects:** phone and desktop
- **When:** Bell > Log stats > clear the number of a tracker already logged today > Save, or close the inbox.
- **Effect:** Save shows no tick and stays enabled, and the old value is back when the inbox is reopened. In the Analytics popover the same action removes the reading, so a wrong entry can't be removed from the inbox.
- **Cause:** _saveInt returns when the text doesn't parse, which includes an empty field, without deleting the row or clearing _dirty.
- **Second check:** _saveInt returns on unparsable text, including empty, without clearing _dirty or restoring the text; the popover's _commit deletes in the same case.
- **Suggested fix:** Treat an emptied field on a logged period as a delete, as the popover's _commit does, or restore the stored value and clear the dirty flag.

<a id="ma-079"></a>
#### MA-079 · Minor · The inbox accepts a negative number that Analytics can't: editing it in the popover wipes the field, and closing then deletes the reading

- **Where:** `lib/features/analytics/tracker_entry_row.dart:543` (trackerNumberFormatter signed: true), `lib/features/analytics/analytics_page.dart:4320` (trackerNumberFormatter signed: false), `lib/features/analytics/tracker_entry_row.dart:143` (formatter), `lib/features/analytics/analytics_page.dart:4479` (\_commit empty text)
- **Affects:** phone and desktop
- **When:** Bell > Log stats > enter -5 for a Number tracker without a limit > Save. Analytics > tap that day, put the caret after -5 and type 2, then tap outside.
- **Effect:** The field goes blank as soon as the digit is typed, and the tap outside removes the reading. A negative value can't be typed there at all.
- **Cause:** The two editors use different formatter rules. With signed: false the rule matches nothing at the start of '-52', so the formatter returns an empty string; _commit treats empty text on a logged day as a delete.
- **Second check:** With signed: false the rule matches zero characters at the start of '-52', and with the caret at the end the formatter returns empty text; _commit then deletes the reading. The popover opens with the whole value selected, so plain typing replaces it: the wipe needs the caret placed first.
- **Suggested fix:** Use the same sign rule in both editors. Allow negatives in the popover, or refuse them in the inbox.

<a id="ma-080"></a>
#### MA-080 · Minor · Future days can be logged from a tracker's detail calendar, though the inbox and counters refuse them

- **Where:** `lib/features/analytics/analytics_page.dart:6390` (\_HeatmapDayCellState.build), `lib/features/analytics/analytics_page.dart:6491` (\_HeatmapWeekBlockState.build), `lib/features/analytics/analytics_page.dart:6725` (\_MonthGridBoxState.build), `lib/features/analytics/analytics_page.dart:6933` (\_YearGridBoxState.build), `lib/features/notifications/notification_inbox_popover.dart:3009` (lastDate: now), `lib/features/analytics/analytics_page.dart:5759` (counter isFuture)
- **Affects:** phone and desktop
- **When:** Analytics > tap a daily heatmap tracker's name > tap a day later than today (cells are about 15 dp wide, so a slip is easy) > Save.
- **Effect:** The value is stored on a day that hasn't come. It doesn't show on the page's row until then, but it counts in the popup's entries, averages, streaks and 'Last logged'. Future cells look the same as empty past ones.
- **Cause:** None of the four calendar cells compares its date with today. Counter cells disable future days and the inbox date picker ends at today.
- **Second check:** None of the day, week, month or year cells compares its date with today, and _handleTap and _commit have no date check; the counter's cells do.
- **Suggested fix:** Fade cells whose period starts after today and don't open the editor for them.

<a id="ma-081"></a>
#### MA-081 · Minor · In landscape with the keyboard up, Save, Cancel and Delete of the number value popover are still covered (BUG-638 was fixed for the New tracker dialog only)

- **Where:** `lib/features/analytics/analytics_page.dart:3992` (\_MorphPopoverState.build lift), `lib/features/analytics/analytics_page.dart:4190` (\_buildEditorContent)
- **Affects:** phone only
- **When:** Landscape > Analytics > tap a square of any Number tracker; the keyboard opens by itself. With a limit set, the slider and range line make it worse.
- **Effect:** The card is moved up as far as the status bar and no further. It is taller than the room above the keyboard, so its button row stays partly or fully covered, and the card doesn't scroll. The keyboard's Done key still saves.
- **Cause:** lift is capped at cardRect.top - padding.top - 8, and the content is a plain Column. About 110 dp is free between the status bar and Gboard, against a card of about 145 dp without a limit and more with one.
- **Caveat:** Sizes measured from the audit screenshot m10-117, taken before BUG-640's lift was added; the lift adds only about 8 dp in that shot.
- **Second check:** Settled from qa/shots/m10-117-land-pop.png: the keyboard's top is at about 152 dp and the status bar ends at about 27 dp, while even the card without a limit is roughly 145 dp tall. The lift stops at 35 dp from the top, so it gains only about 8 dp there. BUG-638 was closed with a fix for the dialog only.
- **Suggested fix:** When the card is taller than the free room, limit its height and let it scroll, as the dialog does.
- **Related:** BUG-638, BUG-640

<a id="ma-082"></a>
#### MA-082 · Minor · Rotating from landscape to portrait with a value popover open leaves it off the right edge of the screen

- **Where:** `lib/features/analytics/analytics_page.dart:3891` (\_measure called once in initState), `lib/features/analytics/analytics_page.dart:3923` (\_measure left clamp), `lib/features/analytics/analytics_page.dart:4103` (Positioned left)
- **Affects:** phone only
- **When:** Landscape > Analytics > tap a square near the right edge > rotate to portrait.
- **Effect:** The card keeps its landscape x (up to about 480 dp) on a 361 dp screen, so it can't be seen. The screen looks frozen until a tap, which closes the hidden popover and saves any edit in it.
- **Cause:** _cardRect is computed from the screen size in one post-frame callback and never recomputed. build adjusts only the vertical lift.
- **Caveat:** Not run on a phone.
- **Second check:** _cardRect is set once by _measure, and build recomputes only the vertical lift, so the left position (up to about 480 dp) stays past a 361 dp screen. BUG-640's notes mention the opposite rotation only; its fix is vertical. Rotating back brings the card into view again.
- **Suggested fix:** Clamp the card's position against the current MediaQuery size in build, or measure again when the size changes.

<a id="ma-083"></a>
#### MA-083 · Minor · Every option of a Dropdown tracker is drawn in the same shade, so its heatmap doesn't show which option was picked

- **Where:** `lib/domain/services/analytics_service.dart:64` (heatmapIntensity enumType), `lib/features/analytics/analytics_page.dart:4616` (\_HeatmapSquareState.build)
- **Affects:** phone and desktop
- **When:** Create a Dropdown tracker with options Good, Okay and Bad, log different ones over a week, and look at its row or its calendar.
- **Effect:** All logged days look identical. A mouse can hover for the option name, but on the phone each square has to be opened in the editor to read it.
- **Cause:** heatmapIntensity returns 0.5 for any non-empty enum value. ANALYTICS_PAGE.md section 2B specifies a shade per option from its position in the list.
- **Caveat:** ANALYTICS_PAGE.md is the original design. If one shade is now intended, the document is what's out of date.
- **Second check:** heatmapIntensity returns 0.5 for every non-empty option and no caller uses the option's index. ANALYTICS_PAGE.md line 25 says the option's sort order sets its shade; no later note in the files checked drops that.
- **Suggested fix:** Derive the cell's shade from the option's index.

<a id="ma-084"></a>
#### MA-084 · Cosmetic · At a larger Android font size the counter popup's calendar numbers spill into the next week

- **Where:** `lib/features/analytics/analytics_page.dart:5469` (\_CounterDetailState.\_cellHeight), `lib/features/analytics/analytics_page.dart:5762` (\_dayCell)
- **Affects:** phone only
- **When:** Set Android's font size to Large (1.3). Analytics > tap a counter's name and look at a day that has a change.
- **Effect:** The day, change and total no longer fit their cell, and the total is drawn over the cell below.
- **Cause:** The cell is a fixed 52 dp, 49 inside its border. The three lines need about 46.5 dp at scale 1.0 (11 and 9 sp text at 1.5 line height), about 53 at 1.15 and about 60 at 1.3. BUG-639 capped other Analytics labels but not these.
- **Caveat:** Computed from the text theme, not seen on a device.
- **Second check:** labelSmall has a 1.5 line height (app_fonts leadingFor), so the three lines need 46.5 dp at scale 1. The margin lies outside the 52 dp, leaving 49 dp inside the border. CompactTextScaler leaves sizes under 12 alone and nothing clamps the scale here.
- **Suggested fix:** Clamp the text scale in the cells, or make their height follow the scaler.
- **Related:** BUG-639

### Finance

<a id="ma-085"></a>
#### MA-085 · Major · Finance: the category manager sheet doesn't scroll, so with many categories (or three in landscape) the lower rows and New category can't be reached

- **Where:** `lib/features/finance/finance_analytics_view.dart:1604` (\_CategoryManager.build), `lib/features/finance/finance_analytics_view.dart:1215` (\_showCategoryManager), `lib/core/widgets/glass_surface.dart:325` (withVoyagerModalHandle, no scroll view)
- **Affects:** phone and desktop
- **When:** Finance > Analytics > Manage categories with roughly nine or more categories in portrait, or about three in phone landscape (~360 dp tall); fewer at large font scale.
- **Effect:** The column overflows the bottom of the sheet. The last categories can't be opened for editing, and the New category button, which is the last child, is off the screen, so no more categories can be added.
- **Cause:** _CategoryManager is a plain min-size Column with one ListTile per category followed by the button. Neither it, withVoyagerModalHandle nor showVoyagerSheet wraps it in a scroll view.
- **Caveat:** The row counts are estimates from about 64 dp per dense two-line ListTile, not measured.
- **Second check:** No scroll view anywhere from showVoyagerSheet through withVoyagerModalHandle (Flexible only) to _CategoryManager's Column. By estimate it overflows from about 10 categories in portrait and 3 in landscape.
- **Suggested fix:** Put the category rows in a Flexible scroll view, with the header and New category outside it.

<a id="ma-086"></a>
#### MA-086 · Minor · Edit category sheets open with the keyboard already up

- **Where:** `lib/features/finance/finance_category_modal.dart:295` (autofocus: true), `lib/features/rankings/rankings_category_dialog.dart:107` (autofocus: true)
- **Affects:** phone only
- **When:** On the phone, open an existing finance category or rankings category to edit it.
- **Effect:** The keyboard opens at once and covers much of the sheet, even when only the colour, icon or tags are to be changed.
- **Cause:** BUG-654 stopped this for goals and contribution rooms (no autofocus when editing on Android); these sheets were not changed.
- **Caveat:** The asset sheet also focuses its value field when editing; BUG-654 left that as possibly intended.
- **Second check:** autofocus is unconditional in the finance and rankings category editors, while finance_goal_modal.dart:292 has the Android exception. BUG-654 says of the asset sheet's value field that it 'may be meant', so that one is better left out.
- **Suggested fix:** Autofocus only when creating, or when not on Android, as finance_goal_modal.dart:292 does.
- **Related:** BUG-654

<a id="ma-087"></a>
#### MA-087 · Minor · Contribute / Withdraw / Transfer: just tapping the New value field stops it following the amount, so a wrong asset value is saved

- **Where:** `lib/features/finance/finance_room_event_modal.dart:100` (\_TrackedValueField), `lib/features/finance/finance_room_event_modal.dart:111` (propose), `lib/features/finance/finance_room_event_modal.dart:419` (\_onChanged)
- **Affects:** phone and desktop
- **When:** Asset > Contribute. Type an amount, tap the new-value field without changing it, go back and correct the amount (300 to 3000), Save. Tapping the value field before typing the amount does the same.
- **Effect:** The value stays at the earlier proposal (previous + 300) while the ledger loses 3000. Save is enabled and nothing warns, so the asset's valuation and Net Worth are wrong by the difference.
- **Cause:** The controller listener sets edited = true on every notification. propose() writes through controller.text, which leaves the selection at -1, so on focus EditableText places the caret (_adjustedSelectionWhenFocused) and notifies with the text unchanged. propose() then returns early for good.
- **Caveat:** The New value field is visible above Save, so a careful user can notice. FINANCE_CONTRIBUTION_ROOM_HLD.md line 14 says the value tracks until the user types in it. Traced through framework source, not run.
- **Second check:** Framework source confirms it: controller.text leaves the selection invalid, and on focus EditableText sets a caret selection, which notifies the listener with _writing false, so edited becomes true. Downgraded: it needs the value field touched before a later amount change, the stale value is in view above Save, and the valuation can be corrected.
- **Suggested fix:** Set edited only when the text differs from the last proposed text.

<a id="ma-088"></a>
#### MA-088 · Minor · Ledger search on the phone shows Bill Radar and Budgets instead of the matches

- **Where:** `lib/features/finance/finance_page.dart:357` (\_scrollSearchToTop), `lib/features/finance/finance_page.dart:305` (\_openSearch), `lib/features/finance/finance_page.dart:947` (narrow ledger slivers), `lib/features/finance/finance_page.dart:387` (\_scrollToLedgerStart, only used for filters)
- **Affects:** phone only
- **When:** Finance > Ledger > search button > type a store that has matches.
- **Effect:** The bar says "4 matches" but the area above the keyboard is filled by the unfiltered Bill Radar and Budgets panels. The matching rows are below the fold. If the user had scrolled down to the ledger, typing scrolls them back up to the panels. Visible in qa/shots/fix646-search.png.
- **Cause:** _scrollSearchToTop animates to offset 0, which is the newest match only in the wide layout. In the narrow layout the panels come first. BUG-645 fixed this for filters only.
- **Caveat:** Also applies to a narrow desktop window.
- **Second check:** _scrollSearchToTop goes to offset 0, where the narrow layout has the panels; qa/shots/fix646-search.png shows '4 matches' over Bill Radar with no match in view. Scrolling down does reach the matches.
- **Suggested fix:** In the narrow layout use _scrollToLedgerStart for a search too, or leave the panels out while a search is active.
- **Related:** BUG-645, BUG-646, BUG-121

<a id="ma-089"></a>
#### MA-089 · Minor · Finance: the Net flow card can slide away and not come back on a short ledger

- **Where:** `lib/features/finance/finance_page.dart:197` (\_onUserScroll), `lib/features/finance/finance_page.dart:812` (heroAway), `lib/features/finance/finance_page.dart:942` (narrow ledger scroll view), `lib/app/voyager_app.dart:722` (getScrollPhysics)
- **Affects:** phone and desktop
- **When:** Phone ledger whose content is taller than the page by less than the card's height: few transactions, or a filter or search that leaves a few rows. Scroll down.
- **Effect:** The card collapses and the page grows until everything fits, after which the list no longer accepts a drag. The Net flow card, and the net-flow view it opens, stay hidden until the user switches tab or the content grows.
- **Cause:** The card returns only on a forward UserScrollNotification. The ledger's CustomScrollView has its own controller, so it doesn't get AlwaysScrollableScrollPhysics, and ScrollPhysics.shouldAcceptUserOffset is false once min and max extents are equal.
- **Caveat:** Needs the content height to fall in that window. Goals and Analytics aren't affected: their lists have no controller and always scroll. Traced, not run.
- **Second check:** The narrow scroll view has an explicit controller and no physics, so it isn't AlwaysScrollable; the app's Bouncing > RangeMaintaining physics refuses a drag at pixels 0 with equal extents. _heroAway is reset only by a forward scroll or a tab change. Needs the height window described, so a phone run would show how common it is.
- **Suggested fix:** Clear _heroAway when the scroll metrics show no extent, or give the narrow ledger AlwaysScrollableScrollPhysics.
- **Related:** BUG-651

<a id="ma-090"></a>
#### MA-090 · Minor · "Income by Source" keeps showing last month after the month turns over

- **Where:** `lib/features/finance/finance_analytics_view.dart:783` (early return for the income chart), `lib/features/finance/finance_analytics_view.dart:796` (todayProvider watched only after it), `lib/features/finance/finance_analytics_view.dart:1075` (\_incomeSourceChart)
- **Affects:** phone and desktop
- **When:** Leave the breakdown card on Income by Source, keep the app in memory overnight into the 1st, and resume.
- **Effect:** The chart keeps last month's income while the sibling cards have moved to the new month. It corrects when transactions change or the chart is switched.
- **Cause:** The income branch returns before ref.watch(todayProvider(0)), and _incomeSourceChart reads DateTime.now() without watching the day.
- **Second check:** The income branch returns before the todayProvider watch, and _incomeSourceChart reads DateTime.now() with no day watch. Any change to transactions, for example from a sync on resume, corrects it.
- **Suggested fix:** Move the todayProvider watch above the branch.

<a id="ma-091"></a>
#### MA-091 · Minor · Pasting an amount with a decimal comma multiplies it by 100

- **Where:** `lib/features/finance/finance_amount_formatter.dart:12` (\_paste), `lib/features/finance/finance_amount_formatter.dart:30` (formatEditUpdate)
- **Affects:** phone and desktop
- **When:** Copy "12,50" (with or without a euro sign) from a receipt or banking app and paste it into any finance Amount field.
- **Effect:** The field reads 1250 with no error and saves $1,250.00.
- **Cause:** The paste filter drops commas so that "$1,234.50" works. BUG-108's fix keeps and flags a typed comma, but a paste still removes it silently.
- **Caveat:** The 1250 is visible before saving. The app is dollar-only, so this matters mainly for amounts copied from comma-locale sources.
- **Second check:** _inserted is longer than one character, so the digits-and-dots filter runs and '12,50' becomes 1250. The class comment covers only thousands commas and typed commas, not this case.
- **Suggested fix:** In a paste, keep the comma when it is the only separator and is followed by one or two digits, so the existing error line shows.
- **Related:** BUG-108

<a id="ma-092"></a>
#### MA-092 · Minor · The New subscription draft brings back an old First due date, and is lost if Android ends the app

- **Where:** `lib/features/finance/finance_subscription_modal.dart:130` (initState), `lib/features/finance/finance_subscription_modal.dart:150` (dispose), `lib/features/finance/finance_subscription_modal.dart:68` (\_subscriptionDraftProvider)
- **Affects:** phone and desktop
- **When:** (a) New subscription, type a name, leave First due alone, press Back, reopen a day or more later. (b) Type a name, press Home, and let Android end the process.
- **Effect:** (a) First due shows the earlier day, not today, so saving without noticing creates a bill that is already due in the past. (b) The typed fields are gone.
- **Cause:** The draft stores dueDate even when it was never changed from today, and it lives in memory only. BUG-653 moved only the transaction draft to disk.
- **Caveat:** (b) is documented in the code as session memory only, so it may be an accepted limit.
- **Second check:** dispose stores _dueDate whether or not it was picked, and initState prefers it to today. The draft lives in a StateProvider only; BUG-653's disk copy covers the transaction draft alone.
- **Suggested fix:** Store the date only if it was picked. Save the draft to disk as the transaction one is.
- **Related:** BUG-652, BUG-653

<a id="ma-093"></a>
#### MA-093 · Minor · Saving the asset sheet brings back an asset deleted on another device while the sheet was open

- **Where:** `lib/features/finance/finance_asset_modal.dart:177` (\_save), `lib/features/finance/finance_asset_modal.dart:187` (upsertAsset)
- **Affects:** phone and desktop
- **When:** Open Update asset on the phone, delete that asset on the desktop, let it sync, then Save on the phone.
- **Effect:** The asset returns. The other finance edit sheets keep a row deleted meanwhile deleted.
- **Cause:** listAssets() leaves out deleted rows, so onDisk is null and the save falls back to the stale existing copy, written with deletedAt null and a version from before the delete.
- **Caveat:** The local return is traced. The sync merge wasn't, so whether it also returns on the other device isn't settled.
- **Second check:** listAssets() defaults to live rows, so onDisk is null for a tombstone and the row is written with no deletedAt. The goal and category sheets read with includeDeleted: true and carry deletedAt.
- **Suggested fix:** Re-read with deleted rows included and stop, or keep deletedAt, when the row is a tombstone.

<a id="ma-094"></a>
#### MA-094 · Minor · The only way out of a ledger filter or a breakdown focus is a small text-height target

- **Where:** `lib/features/finance/finance_page.dart:1552` (\_LedgerFilterChip), `lib/features/finance/finance_analytics_view.dart:1233` (\_BreakdownFilterText)
- **Affects:** phone only
- **When:** Open the ledger through View expenses, or tap a breakdown slice, then try to clear it.
- **Effect:** The chip is about 28 dp tall and the breakdown label about 24 dp, both plain accent-coloured text with no close icon, so they are easy to miss and don't look tappable.
- **Cause:** The padding is 6 dp and 3 dp around label text with no minimum size. BUG-656's pass raised other Finance targets to 48 dp but not these.
- **Caveat:** Having no separate close icon is deliberate per the code comments; the size is the finding. Heights are estimates from padding and text style.
- **Second check:** Padding and text style give about 29 dp and 23 dp with no minimum size. BUG-656's later note lists targets kept under 48 dp on purpose, and neither of these is among them.
- **Suggested fix:** Give both a 48 dp minimum height on Android, and consider a close icon.
- **Related:** BUG-656, BUG-644

<a id="ma-095"></a>
#### MA-095 · Cosmetic · A goal one day late reads "1 days overdue"

- **Where:** `lib/features/finance/finance_goals_view.dart:281` (\_milestoneLabel)
- **Affects:** phone and desktop
- **When:** Look at an unfinished goal the day after its target date.
- **Effect:** The card says "1 days overdue".
- **Cause:** The overdue branch has no singular form, though the upcoming branch handles one day.
- **Second check:** The days < 0 branch always prints 'days'; no singular case.
- **Suggested fix:** Use "1 day overdue" when days == -1.

### LeetCode and Study

<a id="ma-096"></a>
#### MA-096 · Major · Finishing a cheat-sheet edit writes back stale text for every row on screen, undoing edits synced from another device

- **Where:** `lib/features/leetcode/leetcode_cheat_sheet.dart:284` (\_flushPendingEdits), `lib/features/leetcode/leetcode_cheat_sheet.dart:697` (\_entryEditorFor), `lib/features/leetcode/leetcode_cheat_actions.dart:209` (saveEntry), `lib/app/providers.dart:2008,2060` (provider lists without leetCodeCheatSheetProvider)
- **Affects:** phone and desktop
- **When:** Open the cheat sheet on the phone once and close it. On the PC, change an entry (or rename a section) and let it sync. On the phone, with the app still alive, open the sheet, tap Edit, then Done (or switch tab, or close) without touching that entry. The same happens when the pull lands while Edit is open.
- **Effect:** The phone's old command, label, description, complexity or section name is saved over the newer one with a higher version and pushed, so the PC's edit is lost on every device, with no message.
- **Cause:** _flushPendingEdits saves every editor that exists, not only those with a pending change. Editors are created from the cached sheet and never refreshed, and saveEntry/renameSection compare that text with the row on disk, so an untouched but stale row counts as an edit. The cached sheet itself is never reloaded after a pull (see [MA-097](#ma-097)), which makes this easy to hit.
- **Caveat:** Traced in code, not run. Only rows whose editors were built (the edit list is lazy) are affected. Fixing [MA-097](#ma-097) closes the main route but not a pull that lands while Edit is open. BUG-814 makes editing hard in portrait, but Edit then Done alone triggers this.
- **Second check:** _flushPendingEdits walks every editor and passes all four fields; saveEntry only skips when they equal the row on disk, then bumps version and pushes, so a stale untouched row overwrites a newer one. Downgraded from critical: it needs the same entry edited on another device while this process holds a stale sheet or has Edit open.
- **Suggested fix:** Flush only editors whose text differs from the text they were opened with (or debouncer.isPending), save only the changed fields, and refresh untouched editors when the row changes.
- **Related:** BUG-814, BUG-279

<a id="ma-097"></a>
#### MA-097 · Major · The cheat sheet never reloads after a sync pull, account switch, backup restore or Trash restore

- **Where:** `lib/app/providers.dart:2008` (\_secondaryDataProviders), `lib/app/providers.dart:2060` (\_primaryDataProviders), `lib/features/leetcode/leetcode_cheat_providers.dart:54` (leetCodeCheatSheetProvider), `lib/app/account_admission.dart:135`, `lib/features/trash/trash_dialog.dart:56`, `lib/features/settings/backup_list_dialog.dart:148`
- **Affects:** phone and desktop
- **When:** Open the cheat sheet once, then change it on another device, restore a tab from Trash, restore a backup, or sign in to a different account, and open the sheet again without killing the app.
- **Effect:** The sheet shows the old content until some cheat-sheet write or a process restart. After an account switch it still shows the previous account's tabs and notes. On Android the process can live for days.
- **Cause:** leetCodeCheatSheetProvider is a keepAlive FutureProvider that only LeetCodeCheatActions invalidates. It is in none of the lists that invalidateAllDataProviders, invalidateProvidersForRemoteChange and reloadAllDataProvidersIn walk; no file outside features/leetcode names it.
- **Caveat:** Traced: leetCodeRepositoryProvider watches databaseProvider, but nothing in lib invalidates that provider on an account switch.
- **Second check:** Only leetcode_cheat_actions.dart:37 invalidates leetCodeCheatSheetProvider; it is absent from _primaryDataProviders and _secondaryDataProviders, so _allDataProviders (startup pull, live pull, account switch, Trash and backup restore) misses it. Nothing invalidates databaseProvider either.
- **Suggested fix:** Add leetCodeCheatSheetProvider to _primaryDataProviders (it can live in or be imported by providers.dart).
- **Related:** BUG-005, BUG-279

<a id="ma-098"></a>
#### MA-098 · Major · Expanded scratch editor and cheat sheet ignore the soft keyboard, so the lower half of the code is typed blind

- **Where:** `lib/features/leetcode/leetcode_scratch_pad.dart:463-469` (targetRect), `lib/features/leetcode/leetcode_cheat_sheet.dart:318-322` (inset), `lib/core/widgets/field_scroll_padding.dart:14`
- **Affects:** phone only
- **When:** Study with scratch code on, Expand, tap in the code and type past roughly ten lines; or rotate to landscape and type at all. In the cheat sheet: edit an entry near the bottom, or search and scroll to the last hits.
- **Effect:** The card keeps its full-screen size with the keyboard over it. The caret's line sits under the keyboard and the view does not scroll to it, because the editor's own viewport still thinks the line is visible. In landscape almost all of the editor is covered.
- **Cause:** Both are PageRouteBuilder overlays on the root navigator with no Scaffold; they size from MediaQuery.sizeOf and never read viewInsets (no viewInsets use exists in either file). Other sheets in the app pad by viewInsets themselves.
- **Caveat:** The line count where typing goes under the keyboard is estimated from the layout for 361x794 dp; the missing inset handling is certain.
- **Second check:** Neither overlay route nor voyager_app.dart reads viewInsets (in the LeetCode folder only the Track sheet does), there is no Scaffold, and MediaQuery.sizeOf does not shrink with the keyboard. The code field uses zero scroll padding inside its own full-height viewport. Not run on the phone.
- **Suggested fix:** Take viewInsets.bottom off the overlay's height (as the app's sheets do), and drop the toolbar to one row when little height is left.
- **Related:** BUG-674, BUG-679, BUG-814

<a id="ma-099"></a>
#### MA-099 · Major · After typing in the scratch pad, hiding the keyboard with Back leaves grading and cram swipes dead

- **Where:** `lib/features/leetcode/leetcode_scratch_host.dart:112` (scratchHasSessionInput), `lib/features/leetcode/leetcode_session_page.dart:581-584`, `lib/features/leetcode/leetcode_cram_page.dart:387,560,572`, `lib/features/leetcode/leetcode_scratch_pad.dart:198` (onEscape)
- **Affects:** phone only
- **When:** Study (or Cram) with scratch code on. Tap in the small pad under the card, type, put the keyboard away with Back or the hide key, tap the card to flip it, then tap a grade (or swipe in Cram).
- **Effect:** The grade buttons stay dim and the swipe does nothing, with no explanation. The card can't be graded until the field loses focus some other way, such as a long-press menu opening or leaving the session.
- **Cause:** scratchHasSessionInput is true while _padFocus.hasFocus. On Android hiding the keyboard keeps the field focused, and a touch outside a TextField does not unfocus it. The only deliberate exit is Escape (BUG-156), which a phone does not have.
- **Caveat:** The app's own popup_route_observer.dart:69-75 records that Back leaves a field focused (BUG-413), and unfocuses it only when a popup opens.
- **Second check:** No code in the session, code field or lib/core unfocuses the pad on a card tap or when the keyboard hides; popup_route_observer does it only when a popup opens. BUG-413 confirmed live that Back leaves a field focused. Long-pressing the card is a hidden workaround. Requires the scratch-code setting to be on.
- **Suggested fix:** Unfocus the pad when the keyboard goes away on Android or when the card is tapped, or count the pad as owning input only while the keyboard is up.
- **Related:** BUG-156, BUG-413, BUG-678

<a id="ma-100"></a>
#### MA-100 · Major · A Study deck's due count and Study button don't update as cards come due, so it can say "Nothing due" while the Hub says 5 due

- **Where:** `lib/app/providers.dart:1680` (studyDeckStatsProvider), `lib/app/providers.dart:1667` (studyStatsProvider), `lib/features/study/study_deck_workbench_page.dart:144,190,227`, `lib/features/study/study_page.dart:1125`, `lib/features/study/study_linked_deck.dart:52`
- **Affects:** phone and desktop
- **When:** Finish a deck in the evening, leave the app in the background, open it the next day when cards are due.
- **Effect:** The Hub's Study button shows the new count, but the deck tiles still show 0 due and the deck page shows "Nothing due" with Study disabled until an edit or sync pull reloads the data. "Reviewed today" also keeps yesterday's number.
- **Cause:** studyDeckStatsProvider and studyStatsProvider read the clock once when computed and stay cached. The Hub header watches minuteTickProvider (study_page.dart:597); these two do not. LeetCode got leetCodeClockProvider for the same problem in BUG-147.
- **Caveat:** A live sync pull of most collections hides it by reloading everything.
- **Second check:** Both providers read the clock once and are not autoDispose; only card edits, grading and pulls invalidate them, and didChangeAppLifecycleState does not. The Hub header watches minuteTickProvider and is right, so the Hub Study button is a way around it. BUG-147, the same fault in LeetCode, was logged Minor.
- **Suggested fix:** Watch minuteTickProvider in both, or recompute at the next due time or local midnight.
- **Related:** BUG-147

<a id="ma-101"></a>
#### MA-101 · Minor · The two answer buttons in Study Cram and LeetCode Cram have no name for a screen reader

- **Where:** `lib/features/study/study_cram_page.dart:700` (GlassButton, \_decide(false)), `lib/features/study/study_cram_page.dart:711` (GlassButton, \_decide(true)), `lib/features/leetcode/leetcode_cram_page.dart:645` (GlassButton, \_decide(false)), `lib/features/leetcode/leetcode_cram_page.dart:656` (GlassButton, \_decide(true))
- **Affects:** phone and desktop
- **When:** Turn TalkBack on, start a Cram round in Study or LeetCode, reveal a card and move to the round red and green arrow buttons.
- **Effect:** Both are announced only as an unnamed button, so missed and known can't be told apart. Each should say what it does.
- **Cause:** The BUG-802 fix makes existing tooltips readable and gave the other icon buttons a tooltip, but these four GlassButtons have only an icon: no label, tooltip or semanticLabel. They differ by arrow direction and colour alone.
- **Caveat:** Read from the code; the accessibility tree of a running Cram round was not checked.
- **Second check:** All four GlassButtons pass only an icon. GlassButton's Semantics has button/enabled but no label, and its name comes only from the tooltip or label, neither given.
- **Suggested fix:** Give each a tooltip naming the answer, which SilentTooltips keeps invisible but readable.
- **Related:** BUG-802, BUG-803

<a id="ma-102"></a>
#### MA-102 · Minor · A resumed LeetCode Study round serves problems already reviewed on another device and can undo newer ratings

- **Where:** `lib/features/leetcode/leetcode_session_page.dart:213` (\_hydrate, remaining), `lib/features/leetcode/leetcode_session_page.dart:390-397` (\_grade), `lib/features/leetcode/leetcode_review_deck.dart:132` (problemIds)
- **Affects:** phone and desktop
- **When:** Start a LeetCode Study round on the phone and leave it. Review the same problems on the PC. After sync, open Study on the phone.
- **Effect:** The round resumes with the problems already graded on the PC. Grading them again counts a second review and pushes the next date further out. Undo steps from before can also write the older rating over the newer one.
- **Cause:** _hydrate keeps every remaining id that still exists. The flashcard session drops cards that are no longer due and were graded elsewhere (study_session_page.dart:226-238 and 273), the BUG-192 fix; LeetCode's copy did not get it.
- **Second check:** LeetCode _hydrate has no due check and steps() keeps every step whose problem exists; the flashcard copy has gradedElsewhere for both. Downgraded: BUG-192, the same fault in flashcards, was Minor; the effect is one extra review, and overwriting a newer rating needs an explicit Undo.
- **Suggested fix:** Port the gradedElsewhere check to LeetCode's _hydrate, for the queue and the undo steps.
- **Related:** BUG-192

<a id="ma-103"></a>
#### MA-103 · Minor · Resuming the Hub's Study round loses the Previous-card history for cards already graded

- **Where:** `lib/features/study/study_page.dart:599-615` (dueIds passed to StudySessionPage), `lib/features/study/study_session_page.dart:214,273` (\_hydrate)
- **Affects:** phone and desktop
- **When:** Hub, Study, grade a few cards Good, leave, then tap Study on the Hub again and tap Previous card.
- **Effect:** Previous card is greyed out, so a misgrade made before leaving can no longer be undone. The same round opened from a deck keeps its history.
- **Cause:** The Hub passes only the ids due now. _hydrate drops every undo step whose card is not in widget.cardIds, and a card just graded Good is no longer due. SESSION_RESUME_HLD.md section 10's checks say undo still reverses the last grade after resuming.
- **Second check:** The Hub passes only the ids due now as cardIds, and _hydrate builds byId from widget.cardIds and drops steps outside it; the deck page passes effectiveIds (all cards). Contradicts SESSION_RESUME_HLD.md line 234. Cards graded Fail stay due and keep their step.
- **Suggested fix:** Resolve undo steps against all live cards rather than only widget.cardIds.
- **Related:** BUG-192

<a id="ma-104"></a>
#### MA-104 · Minor · Deleting a card from the editor during a Study session can show the next card answer-first, and Undo doesn't return it to the round

- **Where:** `lib/features/study/study_card_editor_modal.dart:238` (\_delete), `lib/features/study/study_session_page.dart:325-346,384,737`, `lib/features/study/study_cram_page.dart:319-346,803`
- **Affects:** phone and desktop
- **When:** In a Study or Cram session, flip a card, long-press, Edit, tap the editor's trash button.
- **Effect:** The next card comes up on its answer side (in Study with the grade buttons already live). Undo on the toast restores the card to the deck but not to the running round. A card removed by a sync pull while flipped does the same.
- **Cause:** The editor's delete bypasses the session's own delete handler, which resets the flip and passes onRestored. The queue sync only removes the card, and StudyFlipCard is not keyed by card (LeetCode's is).
- **Second check:** The editor delete calls softDeleteWithUndo without onRestored; _syncQueue then drops the card without touching _showingBack or the flip controller, and StudyFlipCard has no key, so its state carries over to the next card.
- **Suggested fix:** Key the flip card by card id and reset _showingBack when the head of the queue changes; give the editor's delete an onRestored.
- **Related:** BUG-197

<a id="ma-105"></a>
#### MA-105 · Minor · In landscape, the Study library, deck page and LeetCode Review Deck leave less than one row of cards visible

- **Where:** `lib/features/study/study_deck_workbench_page.dart:357-369`, `lib/features/study/study_page.dart:433-520,678` (\_fabClearance), `lib/features/leetcode/leetcode_review_deck.dart:99-180`
- **Affects:** phone only
- **When:** Rotate the phone and open a Study deck, the Study library, or the LeetCode Review Deck.
- **Effect:** The title, buttons and search stay pinned. On the deck page about 72 dp of the grid is left, half a tile, and it scrolls inside that strip.
- **Cause:** The scroll-away header added for BUG-715 applies only when the width is compact (<600 dp). Landscape is about 800 dp wide, so it gets the desktop layout.
- **Caveat:** Seen for the deck page in an existing QA screenshot. The Study library and LeetCode Review Deck are estimated from the layout.
- **Second check:** qa/shots/m16-land-wb.png (OnePlus, landscape) shows about 72 dp of the first tile row, about half a tile; the non-compact layout still pins the header. MOBILE_TEST_PLAN.md M16 lists one row in landscape as an unlogged lead. The library page and Review Deck use the same pinned layout but were not seen on the phone.
- **Suggested fix:** Use the scrolling header when the height is short too.
- **Related:** BUG-715

<a id="ma-106"></a>
#### MA-106 · Minor · Study flashcard sessions and both Cram pages are still too cramped in landscape

- **Where:** `lib/features/study/study_session_page.dart:697,768,814`, `lib/features/study/study_cram_page.dart:591,758`, `lib/features/leetcode/leetcode_cram_page.dart:523`
- **Affects:** phone only
- **When:** Rotate the phone during a flashcard Study session, flashcard Cram or LeetCode Cram.
- **Effect:** The flashcard face has about 64 dp for its text, so a longer card shows one or two lines at a time and must be scrolled. Short cards look fine.
- **Cause:** BUG-684 reduced the margins only in leetcode_session_page.dart (12 dp under 480 dp tall). These pages keep 24 dp margins, and flashcards add 36 dp padding inside the card.
- **Caveat:** Study measured from an existing QA screenshot; both Cram pages estimated. The M16 test pass judged landscape fine with one-line cards.
- **Second check:** qa/shots/m16-land-sess.png: the Study card is about 136 dp tall; less 72 dp of padding leaves about 64 dp for text. The M16 pass called session and Cram fine in landscape, but with one-line cards; longer text scrolls inside the face. BUG-684 already records LeetCode Cram as left unchanged.
- **Suggested fix:** Use the same short-screen margins here and reduce the face padding.
- **Related:** BUG-684

<a id="ma-107"></a>
#### MA-107 · Minor · The expanded LeetCode activity view has no room for its calendar in landscape

- **Where:** `lib/features/leetcode/leetcode_activity_card.dart:28,323-371`, `lib/features/leetcode/leetcode_activity_calendar.dart:168-194`
- **Affects:** phone only
- **When:** Rotate the phone, LeetCode Dashboard, tap the "Last 30 days" card.
- **Effect:** The year header overflows and the calendar is not visible; there is no way to scroll to it.
- **Cause:** The card's padding, title, legend and fixed 160 dp chart add up to about 285 dp, close to the whole card height (~270-290 dp in landscape). The calendar is the Expanded remainder, and its own year row needs 48 dp.
- **Caveat:** Worked out from the layout constants; not seen on the phone.
- **Second check:** Arithmetic holds: the card is at most 361 - 32 = 329 dp tall before system insets, its fixed content is at least 280 dp, and the calendar needs 56 dp before any grid, so it overflows with no scroll. BUG-649 is the same bug, seen live and fixed, in the Finance net-flow view.
- **Suggested fix:** Do what BUG-649 did in Finance: on a short screen keep the header and scroll the chart and calendar together.
- **Related:** BUG-649, BUG-673, BUG-674

<a id="ma-108"></a>
#### MA-108 · Minor · The "Move" sheet for a deck or folder with a long name overflows and pushes Close off-screen

- **Where:** `lib/features/study/study_move_destination_modal.dart:120-129`
- **Affects:** phone only
- **When:** Move a deck or folder whose name is longer than about 25 characters.
- **Effect:** The title runs past the right edge and the Close button is cut off or gone. The sheet can still be dismissed by swipe or Back.
- **Cause:** The title is a plain Text followed by a Spacer and the button, so it takes its full width on one line.
- **Second check:** Row of Text, Spacer and IconButton with no Flexible; the callers pass Move plus the quoted name (study_actions.dart:155 and 180). At about 9 dp a character the limit is roughly 23 characters of name.
- **Suggested fix:** Wrap it in Expanded with an ellipsis, as BUG-714 did for the deck page.
- **Related:** BUG-714

<a id="ma-109"></a>
#### MA-109 · Minor · LeetCode title search says "No matches" when the phone is offline

- **Where:** `lib/data/remote/leetcode_api_client.dart:152-159` (searchByTitle), `lib/features/leetcode/leetcode_search_popover.dart:125-128`
- **Affects:** phone and desktop
- **When:** With no connection (or while LeetCode is blocking requests), search for a problem by title.
- **Effect:** "No matches" appears for a problem that exists, so the user cannot tell that the search never ran.
- **Cause:** searchByTitle catches every error, tries a second request, catches that too, and returns an empty list.
- **Second check:** searchByTitle swallows both failures and returns an empty list; the popover renders No matches for any empty list.
- **Suggested fix:** Let a network failure through and show a "Couldn't reach LeetCode" message.

<a id="ma-110"></a>
#### MA-110 · Minor · One tap on "Remove solution" or "Remove example" in the Track form deletes the typed code with no Undo

- **Where:** `lib/features/leetcode/leetcode_track_modal.dart:634` (\_removeExample), `lib/features/leetcode/leetcode_track_modal.dart:653` (\_removeSolution), `lib/features/leetcode/leetcode_track_modal.dart:1509-1514`
- **Affects:** phone and desktop
- **When:** Track a problem with two solutions and tap the trash icon, which sits right beside Move down.
- **Effect:** The whole solution (code, notes, explanation) is gone at once. While adding a problem, the saved draft is updated too.
- **Cause:** Both handlers dispose the editors immediately, with no confirm or Undo. BUG-681 fixed the same thing for the scratch pad's Clear.
- **Caveat:** When editing an existing problem, closing without saving still recovers it.
- **Second check:** Both handlers remove and dispose at once, then mark the draft dirty; the trash button has no confirm. The solution button shows only with two or more solutions.
- **Suggested fix:** Offer an Undo toast, or confirm when the group is not empty.
- **Related:** BUG-681

<a id="ma-111"></a>
#### MA-111 · Minor · A LeetCode problem deleted during a round and brought back with Undo or from the Trash never returns to that round

- **Where:** `lib/features/leetcode/leetcode_session_page.dart:373` (\_deleteAndAdvance), `lib/features/leetcode/leetcode_session_page.dart:221` (\_hydrate), `lib/features/leetcode/leetcode_cram_page.dart:229` (\_hydrate), `lib/features/leetcode/leetcode_cram_page.dart:314` (\_syncProblems), `lib/features/leetcode/leetcode_cram_page.dart:474` (\_deleteCurrent), `lib/features/leetcode/leetcode_actions.dart:251` (deleteLeetCodeProblem)
- **Affects:** phone and desktop
- **When:** In a LeetCode Study or Cram round, delete the current problem and tap Undo, or restore it from the Trash and resume the round.
- **Effect:** The round goes on and can finish without the problem, which is still due (Study) or never drilled (Cram).
- **Cause:** The deleted id stays in _sourceIds, so a resume counts it as already seen, and nothing puts it back in the queue on Undo. BUG-197 fixed both for Study cards and Study Cram, not for the LeetCode pages.
- **Caveat:** The Undo case was followed in the code for Study; for Cram, _syncProblems only removes and never adds.
- **Second check:** _deleteAndAdvance leaves the id in _sourceIds and passes no onRestored; _hydrate counts sourceIds as known. Cram's _syncProblems only removes. BUG-197 fixed the Study pages only.
- **Suggested fix:** Drop the id from _sourceIds on delete, count as known only ids that still exist, and re-queue on Undo, as the two Study pages do.
- **Related:** BUG-197

<a id="ma-112"></a>
#### MA-112 · Cosmetic · Forking a linked deck, or duplicating several new cards, puts the copies in a scrambled order

- **Where:** `lib/features/study/study_deck_link_actions.dart:253` (fork: one timestamp for every copy), `lib/data/repositories/drift_repositories.dart:6541` (duplicateCards: one timestamp for every copy), `lib/domain/services/study_srs_engine.dart:126` (sortStudyCardsByMastery)
- **Affects:** phone and desktop
- **When:** Import an ordered list of cards into deck B, link B into deck A, then Fork the link. Or select several never-studied cards that were imported together and Duplicate them.
- **Effect:** A forked deck's cards appear in random order in the grid instead of the source deck's order. Duplicates of new cards can land out of order in the same way when the originals share a due time.
- **Cause:** Every copy gets the same created time, and forked copies also share a due time. The sort then ties on every key and falls back to the card's random id. BUG-190 fixed this in text import only, by spacing the timestamps a millisecond apart.
- **Caveat:** For Duplicate, copies keep the source's due time, so originals with different due times keep their order.
- **Second check:** Traced: fork stamps one createdAt and dueAt on all copies, duplicateCards one createdAt, and sortStudyCardsByMastery then falls to the random id. Imported cards share one dueAt, so duplicating new imported cards ties too. Downgraded: only the grid order is affected (review and cram shuffle anyway) and BUG-190, the same symptom, was logged Cosmetic.
- **Suggested fix:** Space the created times a millisecond apart in source order in both places, as study_import_text_modal.dart:118 does, and sort the sources first.
- **Related:** BUG-190

<a id="ma-113"></a>
#### MA-113 · Cosmetic · The linked-deck sheet leaves almost no room for the deck's name on a phone

- **Where:** `lib/features/study/study_linked_deck.dart:270` (header Row)
- **Affects:** phone only
- **When:** In portrait, open a deck that links another and tap the linked deck.
- **Effect:** By estimate, about 70 dp of a 361 dp screen is left for the title, so most deck names are cut to a few letters and the 'N cards / N due' line wraps.
- **Cause:** The name shares one row with the Study (or 'Nothing due'), Cram and Close buttons, and only the name can shrink.
- **Caveat:** Worked out from font metrics at 361 dp and font scale 1.0, not from a screenshot. Landscape has room.
- **Second check:** Computed with the app's own Iosevka Aile font and the real paddings: at 361 dp the title gets about 71 to 79 dp, while "Organic Chemistry" needs about 150 and "25 cards · 3 due" about 100. So the name is cut to roughly 8 characters and the count line wraps. Nothing overflows, since the text is in an Expanded.
- **Suggested fix:** On compact width, put Study and Cram on their own row under the name.

<a id="ma-114"></a>
#### MA-114 · Cosmetic · Cheat sheet runs under the status bar in portrait

- **Where:** `lib/features/leetcode/leetcode_cheat_sheet.dart:37,318-322`
- **Affects:** phone only
- **When:** Open the cheat sheet in portrait.
- **Effect:** The card's top edge is about 20 dp down, behind the clock and icons. The header buttons sit just below the status bar.
- **Cause:** The inset is 2.5% of the screen height and ignores the safe area. BUG-674 fixed the activity and detail cards only.
- **Second check:** The inset is 2.5% of 794 = 20 dp and no safe area is read; the status bar is about 40 dp. In qa/shots/fix682-cheat.png the header buttons start at about 38 dp, so mostly only the card top edge is covered.
- **Suggested fix:** Add MediaQuery.paddingOf to the inset. The expanded scratch editor (leetcode_scratch_pad.dart:465) has the same calculation at 4%.
- **Related:** BUG-674, BUG-682

<a id="ma-115"></a>
#### MA-115 · Cosmetic · LeetCode Cram says everything is mastered after the only problem is deleted

- **Where:** `lib/features/leetcode/leetcode_cram_page.dart:347` (\_complete)
- **Affects:** phone and desktop
- **When:** Cram a filter with one problem and delete it from the card menu.
- **Effect:** The completion screen appears although nothing was mastered.
- **Cause:** _complete is true whenever both working buckets are empty. Flashcard Cram also checks that there are cards left and has its own empty screen (study_cram_page.dart:358-365).
- **Second check:** _complete is true when both working buckets are empty and _problemsById is non-null, and the screen reads All problems mastered; Study Cram has _emptied and _CramEmpty.
- **Suggested fix:** Port the same check.

<a id="ma-116"></a>
#### MA-116 · Cosmetic · Changing the year in the LeetCode activity calendar leaves the old day's bubble up

- **Where:** `lib/features/leetcode/leetcode_activity_calendar.dart:177,188`
- **Affects:** phone only
- **When:** Expanded activity view: tap a day, then tap the previous-year or next-year arrow.
- **Effect:** The bubble for the old year's date stays on top of the new year's grid until another day is tapped.
- **Cause:** The arrows change only _year. A mouse clears the bubble by leaving the cell; the tap bubble added for BUG-672 has nothing to clear it.
- **Second check:** The arrows only setState _year; _hover is cleared only by _endHover (mouse exit) or a second tap on the same date, which is not in the new year grid.
- **Suggested fix:** Set _hover to null when the year changes.
- **Related:** BUG-672

<a id="ma-117"></a>
#### MA-117 · Cosmetic · Session buttons' long-press hints show keyboard shortcuts on the phone

- **Where:** `lib/features/study/study_history_controls.dart:21,26`, `lib/features/leetcode/leetcode_cheat_entry.dart:13`
- **Affects:** phone only
- **When:** Long-press Previous card, Redo or the cheat-sheet button.
- **Effect:** The hints read "Previous card (U)", "Redo (R)" and "Cheat sheet (Ctrl+Shift+C)".
- **Cause:** The tooltip strings are the same on every platform.
- **Second check:** The strings are constant and the tooltip theme sets no trigger mode, so Android shows them on long-press; they are also what a screen reader reads.
- **Suggested fix:** Leave the shortcut out on Android.

### Jobs and Rankings

<a id="ma-118"></a>
#### MA-118 · Major · Episodes and other child units cannot be reordered on a phone

- **Where:** `lib/features/rankings/rankings_child_list.dart:469` (drag handle), `lib/features/rankings/rankings_child_list.dart:436` (\_hovered)
- **Affects:** phone only
- **When:** Rankings, open an entry with units, leave the view on its saved (manual) order, and try to drag a unit.
- **Effect:** No drag handle ever appears, a long press opens the row menu, and the menu has no move command, so the manual order cannot be changed on a phone in either orientation.
- **Cause:** The ReorderableDragStartListener is only built when draggable && _hovered. _hovered comes from MouseRegion.onEnter, which touch never fires.
- **Caveat:** qa/MOBILE_TEST_PLAN.md lists unit reordering by long-press as an owed check; the code has no long-press drag for units. A connected mouse works.
- **Second check:** The handle needs draggable && _hovered, _hovered is set only by MouseRegion, buildDefaultDragHandles is false, and the row menu holds only bookmark/Clear score/Delete. M14 lists unit reorder as not run, so it isn't a logged bug.
- **Suggested fix:** On Android always build the handle, with a 48 dp hit area, or add Move up / Move down to the row menu.

<a id="ma-119"></a>
#### MA-119 · Major · A queued Rankings entry cannot be deleted, moved to In progress or have its gallery opened on a phone

- **Where:** `lib/features/rankings/rankings_page.dart:991` (queued row drag wrapper), `lib/core/widgets/context_menu.dart:234` (menu stands aside), `lib/features/rankings/rankings_page.dart:1102` (menu items), `lib/features/rankings/rankings_edit_panel.dart:728` (delete removed from the panel)
- **Affects:** phone only
- **When:** Rankings, add an entry (it starts as Queued), then long-press its row to delete it.
- **Effect:** The row lifts for dragging and no menu ever opens. The edit panel has no Delete or Status control either.
- **Cause:** Plain queued rows sit in a ReorderableDelayedDragStartListener, and ContextMenuRegion drops its touch long press under one. The panel's Delete was removed because it belonged to the row menu.
- **Caveat:** BUG-395's fix note records this gap but no bug was logged for it. Workaround: starring or scoring the entry, or an edit that moves it to In progress, stops the row being draggable, and then the menu opens.
- **Second check:** ContextMenuRegion returns the secondary-tap-only region under ReorderableDelayedDragStartListener, and the panel header has only Close. BUG-395's fix note states the gap but no bug tracks it. Tapping the row's star first makes the row undraggable, after which the menu (with Delete) opens.
- **Suggested fix:** Do as To-Do does since BUG-446: a long press released in place opens the menu, and moving after the lift drags. A Delete button in the panel on Android would also work.
- **Related:** BUG-395, BUG-446, BUG-625

<a id="ma-120"></a>
#### MA-120 · Minor · The last application in the Jobs list stays under the Add button, so its status can't be tapped

- **Where:** `lib/features/jobs/jobs_page.dart:129` (floatingActionButton), `lib/features/jobs/jobs_page.dart:276` (ListView.builder, no padding), `lib/features/jobs/jobs_table.dart:620` (status/date tap area)
- **Affects:** phone and desktop
- **When:** On the phone, open Jobs with more applications than fit on screen and scroll to the end.
- **Effect:** Add floats over the right end of the last row, where the status capsule and date are (up to 140 dp wide). The button and its 16 dp margin take about 60 dp and a row about 52 dp, so the capsule can't be read, and a tap on it opens the new-application form. The list can't scroll any further.
- **Cause:** The list has no bottom padding. The other pages with a floating button leave room for it: Finance and the LeetCode deck 96 dp, Rankings 96, Analytics 80, Study 64.
- **Caveat:** Only shows when the list is long enough to reach the bottom. The status can still be changed by opening the application.
- **Second check:** ListView.builder has no padding and neither the page's SafeArea nor the shell adds room for the button; only a selected row (compact) hides it. The stacked row's status area is the right-hand 140 dp, under the button.
- **Suggested fix:** Give the ListView about 80 to 96 dp of bottom padding while the button is shown.
- **Related:** BUG-703, BUG-709

<a id="ma-121"></a>
#### MA-121 · Minor · The last words typed in a Jobs application panel are lost when the panel closes or another row is opened right after typing

- **Where:** `lib/features/jobs/jobs_edit_panel.dart:156` (dispose), `lib/features/jobs/jobs_edit_panel.dart:211` (\_save), `lib/features/jobs/jobs_actions.dart:36` (JobsActions.\_read), `lib/features/rankings/rankings_edit_panel.dart:96` (\_actions, the fixed sibling), `lib/features/jobs/jobs_edit_panel.dart:65` (\_saveDebounce), `lib/features/jobs/jobs_page.dart:77` (\_closePanel)
- **Affects:** phone and desktop
- **When:** Type in Notes, Title, Company or URL, then within the 400 ms save delay tap X (portrait: within about 180 ms of the last key, as the closing animation takes 220 ms) or tap another application (landscape, or the ~41 dp of list left showing in portrait).
- **Effect:** The text typed since the last save is gone when the application is reopened. No message.
- **Cause:** dispose() calls _commit(), which reaches ref.read through JobsActions(ref). By then the element is unmounted, and Riverpod 2.6.1's ConsumerStatefulElement.read throws StateError. The call is unawaited, so the save fails silently.
- **Caveat:** Rankings had this bug and its comment describes it; Jobs was not changed. The window is short.
- **Second check:** The panel is keyed by application id, so both closing and switching rows go through dispose(); riverpod 2.6.1 _assertNotDisposed then throws in ref.read inside the unawaited _commit. The Rankings panel's comment describes the same failure. Window is at most 400 ms.
- **Suggested fix:** Resolve JobsActions.detached(ProviderScope.containerOf(context, listen: false)) in initState and use it in _save, as RankingsEditPanel does.

<a id="ma-122"></a>
#### MA-122 · Minor · Pinch-zooming the Rankings map also rotates it, and there is no way to turn it back to north

- **Where:** `lib/features/rankings/rankings_map_chrome.dart:895` (rankingsMapFlags), `lib/features/rankings/rankings_map_view.dart:963` (map buttons), `lib/features/rankings/rankings_map_view.dart:470` (\_fit), `lib/features/rankings/rankings_map_view.dart:700` (Marker without rotate), `lib/features/rankings/rankings_offline_maps_dialogs.dart:254` (default flags)
- **Affects:** phone only
- **When:** Pinch with two fingers on the Rankings map, the Add location map or the offline-area map. Fingers rarely stay perfectly parallel.
- **Effect:** The map ends up tilted by a few degrees or more, and pins with their scores tilt with it. Fit all pins, Show my location and the zoom buttons all keep the tilt.
- **Cause:** The flags include InteractiveFlag.rotate. flutter_map's enableMultiFingerGestureRace defaults to false, so its 20 degree rotation threshold is not applied and every pinch rotates. fitCamera and move keep the camera's rotation, and markers default to rotate: false.
- **Caveat:** Not run on the phone: M14 deferred two-finger gestures. Switching to List and back mounts a fresh, upright map.
- **Second check:** Read in third_party/flutter_map-8.3.2: the gesture race defaults to off, so _handleScaleMultiFingerUpdate rotates on any non-zero rotation; CameraFit and move go through withPosition, which keeps rotation. Two-finger gestures were deferred in M14, so never seen on the phone.
- **Suggested fix:** Remove InteractiveFlag.rotate from rankingsMapFlags and use those flags in the offline dialog too. Alternatively add a compass button, turn on the gesture race and set rotate: true on the markers.

<a id="ma-123"></a>
#### MA-123 · Minor · On a phone, tapping the location preview in an entry's panel opens the map behind the panel, so it looks as if nothing happened

- **Where:** `lib/features/rankings/rankings_page.dart:514` (onShowOnMap), `lib/features/rankings/rankings_locations_section.dart:144` (preview onTap), `lib/features/rankings/rankings_locations_section.dart:176` (row onTap), `lib/core/widgets/edit_side_panel_host.dart:162` (push or overlay)
- **Affects:** phone only
- **When:** Portrait phone, Rankings list, open an entry with a location, tap the small map in the panel. Then tap a location row.
- **Effect:** The page switches to map view under the panel, which covers all but about 41 dp of it. Later taps on the preview or a row pan that hidden map. In list view a location row ripples and does nothing at all.
- **Cause:** onShowOnMap leaves the panel open and assumes it sits beside the map. Below the push width the panel is an overlay 320 dp wide on a 361 dp screen. The row's onTap returns early unless a map is showing.
- **Second check:** At 361 dp the panel resolves to its 320 dp minimum and overlays (361-320 < 300). onShowOnMap only sets the viewport and map view, and the row's onTap returns early when no map shows. The dead row tap in list view also happens on desktop.
- **Suggested fix:** On a compact width close the panel when showing a location on the map, and let a row tap do the same as the preview.

<a id="ma-124"></a>
#### MA-124 · Minor · Back while an offline map area is downloading hides the dialog but the download carries on unseen

- **Where:** `lib/features/rankings/rankings_offline_maps_dialogs.dart:33` (showRankingOfflineDownloadDialog), `lib/features/rankings/rankings_offline_maps_dialogs.dart:388` (Cancel sets \_cancelled), `lib/features/rankings/rankings_offline_maps_dialogs.dart:102` (dispose)
- **Affects:** phone only
- **When:** Settings, Offline maps, Download an area, start a large download, then use the Back gesture.
- **Effect:** The dialog closes as if cancelled, but up to 5,000 tiles keep downloading over the current connection with no progress shown and no way to stop them. The area turns up in the list later, or a failure is never reported.
- **Cause:** Only the Cancel button sets _cancelled. The dialog blocks barrier taps but has no PopScope, and dispose does not cancel.
- **Caveat:** Esc on desktop probably does not do this, since the barrier is not dismissible.
- **Second check:** _cancelled is set only by the Cancel button; there is no PopScope, and a non-dismissible barrier doesn't block system Back. The notifier's download continues after dispose and its error is swallowed by the !mounted return. The Esc caveat looks wrong: Flutter's modal dismiss action is disabled when barrierDismissible is false.
- **Suggested fix:** Set _cancelled = true in dispose while a download is unfinished, or block Back with a PopScope while downloading.

<a id="ma-125"></a>
#### MA-125 · Minor · One dropped connection during an offline map download throws away the whole area

- **Where:** `lib/features/rankings/rankings_offline_maps.dart:232` (worker), `lib/features/rankings/rankings_offline_maps.dart:257` (folder deleted on failure), `third_party/vector_map_tiles-9.0.0-beta.9/lib/src/provider/network_vector_tile_provider.dart:42` (RetryClient)
- **Affects:** phone and desktop
- **When:** Download a large area (thousands of tiles) on a phone and lose signal briefly, or move from Wi-Fi to mobile data.
- **Effect:** "The download stopped partway" appears, every tile already fetched is deleted, and the next try starts from zero.
- **Cause:** The first tile exception sets failure, which stops all workers and deletes the folder. RetryClient's default whenError is false, so it retries HTTP 503 but not network errors.
- **Caveat:** Keeping nothing on failure is documented in the code; the problem is that a single tile error counts as failure. Whether Android also cuts the connections while the screen is off was not checked.
- **Second check:** http 1.6.0 _defaultWhenError returns false, the provider rethrows ClientException as a ProviderException without a status code, and the worker treats that as failure and deletes the folder. Discarding on failure is documented; no retry on a network error is the defect.
- **Suggested fix:** Retry a failed tile a few times with a short delay, and keep finished tiles so a second attempt resumes.

<a id="ma-126"></a>
#### MA-126 · Minor · If one offline area's info file is damaged, the Offline maps tile says "Measuring…" forever and no downloaded area works

- **Where:** `lib/features/rankings/rankings_offline_maps.dart:166` (build reads area.json), `lib/features/rankings/rankings_offline_maps.dart:270` (area.json written directly), `lib/features/rankings/rankings_offline_maps_dialogs.dart:410` (valueOrNull)
- **Affects:** phone and desktop
- **When:** The app is killed or storage fills up while area.json is being written at the end of a download.
- **Effect:** The list shows a spinner forever, none of the downloaded areas can be used offline, and nothing can be deleted from the app.
- **Cause:** build() decodes every area.json without a try, so one bad file puts the whole provider in an error state. The UI reads valueOrNull and treats the error as loading.
- **Caveat:** The write takes milliseconds, so this should be rare.
- **Second check:** Traced: an unparsable area.json throws out of build(), both UI sites read valueOrNull as loading, and download() also fails because it awaits future. A comment in tile() already anticipates a half-written file. Only the trigger (a kill within the short write) is rare; the state survives restarts.
- **Suggested fix:** Skip or delete a folder whose area.json does not parse, and write the file to a temporary name before renaming it.

<a id="ma-127"></a>
#### MA-127 · Minor · The unit editor's ten-star score runs off the right edge on a phone

- **Where:** `lib/features/rankings/rankings_child_list.dart:1078` (RankingOverallRow in the dialog), `lib/features/rankings/rankings_child_list.dart:1189` (AlertDialog), `lib/features/rankings/rankings_score_stars.dart:269` (row layout), `lib/features/rankings/rankings_field_editor.dart:139` (criterion row)
- **Affects:** phone only
- **When:** Portrait phone, a category whose unit scale is out of 10, tap a unit to edit it.
- **Effect:** The star strip overflows by about 37 dp, so the ninth and tenth stars are cut off. In the same dialog, a ten-point criterion's name is squeezed to a few letters.
- **Cause:** The dialog keeps the default 40 dp side insets and 24 dp padding, leaving 361 - 80 - 48 = 233 dp. The row needs 40 + 10 + 220 = 270 dp, and RankingStars is a fixed-width Row. The star size was chosen for the 320 dp panel only.
- **Caveat:** Worked out from the layout constants, not measured on the phone. Five-point scales fit.
- **Second check:** No insetPadding in the dialog or the theme, so content is 233 dp; 40+10 leaves 183 dp for a 220 dp fixed Row, a 37 dp overflow clipped by the scroll view. Applies only to unit scales of 10.
- **Suggested fix:** Use narrow insets on a compact width, as the Manage dialog does, or wrap the strip in a FittedBox with scaleDown.

<a id="ma-128"></a>
#### MA-128 · Minor · Android Back out of the score picker saves a score instead of cancelling

- **Where:** `lib/features/rankings/rankings_score_input.dart:416` (onPopInvokedWithResult), `lib/features/rankings/rankings_score_input.dart:370` (\_dismiss)
- **Affects:** phone only
- **When:** Tap the dash on an unscored entry by mistake, then use Back twice (the first lowers the number pad).
- **Effect:** The scale's midpoint is saved as the score and the entry moves from the queue to Ranked. For a scored entry, Back saves whatever the roller was nudged to.
- **Cause:** PopScope sends every blocked pop to _dismiss(), which commits. The comment says only the barrier reaches it, but Android Back does too. Cancel exists only on the Esc key.
- **Caveat:** Committing on an outside tap is by design (RANKINGS_SCORE_INPUT_HLD); Back is not mentioned there. On an unscored entry the eraser button does cancel.
- **Second check:** PopScope(canPop: false) sends a blocked system pop to _dismiss(), which commits when edited or unscored. The field autofocuses, so the first Back only lowers the number pad and the second one commits.
- **Suggested fix:** Treat a system Back as cancelled, for example by giving the barrier its own dismiss handler.

<a id="ma-129"></a>
#### MA-129 · Minor · A long press on a row's score silently erases it, while a long press anywhere else on the row opens the menu

- **Where:** `lib/features/rankings/rankings_score_input.dart:819` (onLongPress), `lib/features/rankings/rankings_row.dart:195` (row score), `lib/features/rankings/rankings_child_list.dart:531` (unit score)
- **Affects:** phone only
- **When:** Long-press a ranked entry to open its menu with the finger landing on the score.
- **Effect:** The score is cleared with no message and no Undo, and the entry drops out of Ranked.
- **Cause:** RankingScoreNumber takes the long press for itself and calls onChanged(null). The surrounding ContextMenuRegion uses the same gesture for the row menu.
- **Caveat:** Long-press to clear is intended (RANKINGS_SCORE_INPUT_HLD); that document does not discuss the clash with the touch row menu.
- **Second check:** The number's long-press recognizer is deeper than the row's and wins; onChanged(null) writes with no toast. Long-press clear is specified (RANKINGS_SCORE_INPUT_HLD 6.2, no confirm) and predates the touch menu, so this is a design clash. The target is only about 30 by 20 dp.
- **Suggested fix:** In list rows leave long press to the menu, which can already clear the score, or show an Undo toast after clearing.
- **Related:** BUG-395

<a id="ma-130"></a>
#### MA-130 · Minor · Finishing a tag with the phone keyboard's Done key saves the half-typed text, not the highlighted suggestion, and closes the keyboard

- **Where:** `lib/features/rankings/rankings_tags_field.dart:219` (Enter in \_handleKey), `lib/features/rankings/rankings_tags_field.dart:263` (TextField without onSubmitted), `lib/features/rankings/rankings_tags_field.dart:119` (\_handleFocusChanged)
- **Affects:** phone only
- **When:** In an entry's tag box type "th" with "thai" highlighted in the list, then press Done on Gboard.
- **Effect:** A new tag "th" is created next to the existing "thai", and the keyboard closes, so each further tag needs another tap on the box.
- **Cause:** Taking the highlighted suggestion is handled only for a hardware Enter key event. A soft keyboard sends an editor action instead; the field has no onSubmitted or onEditingComplete, so it loses focus and the blur handler commits the raw text.
- **Caveat:** Tapping a suggestion or typing a comma works.
- **Second check:** The TextField has no onSubmitted/onEditingComplete, so the IME action unfocuses it and _handleFocusChanged commits the raw text; the suggestion is taken only in the hardware-key handler, though _picked highlights it once text is typed.
- **Suggested fix:** Add onSubmitted with the same logic as Enter, and an empty onEditingComplete so focus stays in the box.

<a id="ma-131"></a>
#### MA-131 · Minor · Several Jobs and Rankings controls are still well under a fingertip's size

- **Where:** `lib/features/jobs/jobs_track_modal.dart:852` (Track form Close), `lib/features/jobs/jobs_track_modal.dart:1143` (clear clipboard fill), `lib/features/jobs/jobs_header.dart:679` (\_IncludeArchivedToggle), `lib/features/jobs/jobs_header.dart:418` (\_StatusOverflowChip), `lib/features/jobs/jobs_manage_sheet.dart:311` (stage drag handle), `lib/features/jobs/jobs_manage_sheet.dart:1044` (season drag handle), `lib/features/jobs/jobs_manage_sheet.dart:740` (category colour), `lib/features/rankings/rankings_edit_panel.dart:743` (panel Close), `lib/features/rankings/rankings_score_stars.dart:151` (row score number), `lib/features/rankings/rankings_locations_section.dart:316` (location drag handle), `lib/features/rankings/rankings_manage_sheet.dart:1222` (field drag handle)
- **Affects:** phone only
- **When:** Try to close a Rankings panel, rate from the list, toggle Include archived, or drag a stage, season, field or location on a phone.
- **Effect:** Taps miss or hit the neighbour: a near miss on a row's score opens the entry instead. The drag handles are 14 to 16 dp wide and are the only way to reorder those lists.
- **Cause:** BUG-709 and BUG-691 enlarged a listed set of controls. These siblings still use compact density or bare 14 to 18 dp icons.
- **Caveat:** Sizes read from the code, not measured.
- **Second check:** Spot-checked every cited site: compact IconButtons, bare 14-16 dp drag icons, an 18 dp colour dot, a toggle about 20 dp tall and a 30 dp wide score number. None has an Android branch; BUG-709 and BUG-691 did not cover them.
- **Suggested fix:** Give them kMinTouchTarget on Android, and put 48 dp padding around the drag handles.
- **Related:** BUG-709, BUG-691

<a id="ma-132"></a>
#### MA-132 · Minor · The unit calculator button replaces an entry's score with one tap, and nothing says what it does

- **Where:** `lib/features/rankings/rankings_child_list.dart:122` (calculator button), `lib/features/rankings/rankings_edit_panel.dart:663` (onAverageFromChildren), `lib/app/voyager_app.dart:557` (TooltipVisibility)
- **Affects:** phone and desktop
- **When:** Open a scored entry with scored units and tap the small calculator icon to see what it is.
- **Effect:** The hand-set overall score is overwritten by the units' average, and the old score is not offered back.
- **Cause:** The explanation exists only as a tooltip, and tooltips are hidden across the app. The code's own comment calls the tooltip "the whole point" because the button overwrites the score.
- **Caveat:** The overwrite itself is documented in RANKINGS.md.
- **Second check:** onAverageFromChildren saves straight over overallScore with no toast. TooltipVisibility(visible: false) is app-wide, so the missing explanation affects desktop too. The new score is visible at once in the panel.
- **Suggested fix:** Show an Undo toast with the old score, or label the button on Android.

<a id="ma-133"></a>
#### MA-133 · Minor · Clearing an entry's title in the Rankings panel looks accepted but the old title comes back

- **Where:** `lib/features/rankings/rankings_edit_panel.dart:288` (\_commitText), `lib/features/rankings/rankings_child_list.dart:846` (\_commitText, unit name)
- **Affects:** phone and desktop
- **When:** Empty the Title box of an entry, or the name box of a unit, and close it.
- **Effect:** The box stays blank with no message; on reopening, the old title is there.
- **Cause:** A blank value falls back to the stored one without telling the user. BUG-178 added a message for this in the Jobs panel only.
- **Second check:** Both _commitText functions keep the stored value, with no message or restore in either UI. Refusing a blank is deliberate, the silence is not. BUG-178 mentions the same Rankings pattern as a lead but fixed only Jobs.
- **Suggested fix:** Show the same inline message as the Jobs panel, or restore the old text when the field loses focus.
- **Related:** BUG-178

<a id="ma-134"></a>
#### MA-134 · Minor · Hypothesis · In landscape with the keyboard up, the map's entry picker and the offline-area dialog have no room for their list or map

- **Where:** `lib/features/rankings/rankings_map_view.dart:1273` (\_EntryPicker dialog), `lib/features/rankings/rankings_offline_maps_dialogs.dart:222` (\_DownloadDialog)
- **Affects:** phone only
- **When:** Landscape phone: long-press the map and choose to add the place to an existing entry, or open Download an area. Both focus a text field, so the keyboard opens straight away.
- **Effect:** The search results or the map shrink to nothing and the content likely overflows until the keyboard is closed.
- **Likely cause:** The dialogs use a Column that does not scroll. About 360 dp of height less the keyboard, insets, title and buttons leaves almost none for the content.
- **Caveat:** Height estimated, not measured. Same family as BUG-717, which covers the Jobs page.
- **Second check:** Both dialogs autofocus and use a non-scrolling Column; about 360 dp less a landscape keyboard, 48 dp insets, title and actions leaves roughly nothing for content. Settle by opening both in landscape with Gboard up.
- **Suggested fix:** Do not autofocus in a short window, and let the content scroll.
- **Related:** BUG-717

<a id="ma-135"></a>
#### MA-135 · Cosmetic · On a phone the Jobs Columns menu offers Season and Notes, but turning them on or off changes nothing

- **Where:** `lib/features/jobs/jobs_page.dart:694` (\_ColumnMenu), `lib/features/jobs/jobs_table.dart:557` (\_stackedRow)
- **Affects:** phone only
- **When:** Portrait phone, Jobs, Columns, tap Season or Notes.
- **Effect:** The checkbox changes and the list does not.
- **Cause:** The phone's stacked row draws only colour, company, title, status and date. The menu still lists every JobColumn.
- **Caveat:** The setting does apply in landscape, where the table is shown.
- **Second check:** _ColumnMenu lists JobColumn.values unconditionally, while _stackedRow (compact Android) reads only color, status and dateApplied plus company and title.
- **Suggested fix:** Leave out the columns the stacked row never shows while the page is compact.
- **Related:** BUG-699

<a id="ma-136"></a>
#### MA-136 · Cosmetic · Hypothesis · The Rankings search box is squeezed to about seven visible characters on a phone when the List and Map buttons show

- **Where:** `lib/features/rankings/rankings_header.dart:656` (RankingsToolbar)
- **Affects:** phone only
- **When:** Portrait phone, a category with Locations on, type a longer search.
- **Effect:** Only a few letters of the query are visible and the hint is cut to its first word or so.
- **Likely cause:** The search field and four pills share one 321 dp row. The pills and gaps take roughly 240 dp, leaving about 80 dp for the field, 32 dp of which is its icon.
- **Caveat:** Widths estimated from padding and typical text sizes.
- **Second check:** My estimate from SelectorPill's dense padding agrees: about 235 dp of pills and gaps out of 321, leaving about 85 dp less the 32 dp icon. The sort pill shows a custom field's whole name and is not flexible, so a long field name squeezes the box further and can overflow the row. Settle with a screenshot.
- **Suggested fix:** On a compact width put the search on its own line, or make the pills icon-only.
- **Related:** BUG-688, BUG-808

<a id="ma-137"></a>
#### MA-137 · Cosmetic · Hypothesis · Field names in Manage rankings are cut to a few letters on a phone

- **Where:** `lib/features/rankings/rankings_manage_sheet.dart:1220` (\_FieldRow)
- **Affects:** phone only
- **When:** Portrait phone, Manage rankings, a category, Entry fields, with a field named something like "Cinematography".
- **Effect:** The name is cut to roughly its first seven letters.
- **Likely cause:** One row holds a drag handle, two scale pills, the step button and three icon buttons, which take about 225 of the 281 dp available. BUG-689 widened the dialog but not this row, while Manage jobs moved its row buttons into a menu.
- **Caveat:** Widths estimated, not measured.
- **Second check:** The compact dialog gives 361-24-24 = 313 dp before the pane's own padding; the handle, two pills, step button and three compact icon buttons are fixed width, leaving very roughly 55-85 dp for the name. Settle with a screenshot of Entry fields.
- **Suggested fix:** On a compact width move Notes, Rename and Remove into a ContextMenuButton, as Manage jobs does.
- **Related:** BUG-689, BUG-700

<a id="ma-138"></a>
#### MA-138 · Cosmetic · The Add location dialog tells phone users to "Click the map"

- **Where:** `lib/features/rankings/rankings_location_dialog.dart:791` (hint text)
- **Affects:** phone only
- **When:** Open Add location on a phone before choosing a place.
- **Effect:** Desktop wording on a touch screen.
- **Cause:** The text is fixed.
- **Caveat:** Noted as an unlogged lead in qa/MOBILE_TEST_PLAN.md.
- **Second check:** The string is fixed at line 791 with no platform branch. MOBILE_TEST_PLAN M14 saw it on the phone and lists it as a lead, not logged.
- **Suggested fix:** Say "Tap the map to drop a pin." on Android.

<a id="ma-139"></a>
#### MA-139 · Cosmetic · The map credit line is cut off on the left in the location and offline-area dialogs on a phone

- **Where:** `lib/features/rankings/rankings_location_dialog.dart:773` (attribution), `lib/features/rankings/rankings_offline_maps_dialogs.dart:307` (attribution)
- **Affects:** phone only
- **When:** Open Add location or Download an area on a portrait phone.
- **Effect:** The start of "Powered by Geoapify" is missing from the required attribution.
- **Cause:** Positioned sets only right and bottom, so the text gets unbounded width and cannot wrap. The entry panel's preview sets left as well and wraps.
- **Caveat:** The cut was seen on the phone during M14 (a lead in qa/MOBILE_TEST_PLAN.md) but never logged.
- **Second check:** Positioned with only right and bottom gives the one-line credit unbounded width, wider than the roughly 233 dp map, and the ClipRRect cuts its left. M14 saw it on the phone in the dialogs (unlogged lead).
- **Suggested fix:** Set left too and align the text to the right, as rankings_location_preview.dart does for its corner.
- **Related:** BUG-697

### Workout

<a id="ma-140"></a>
#### MA-140 · Major · Completing a set of an exercise done out of order throws the wheels back to the first unfinished exercise, so the next "Complete set" logs the wrong lift

- **Where:** `lib/features/workout/workout_session_controller.dart:533` (completeCurrentSet), `lib/features/workout/workout_session_controller.dart:315` (\_firstIncompleteIndex), `lib/features/workout/active_workout_view.dart:760` (\_ExerciseStrip onTap)
- **Affects:** phone and desktop
- **When:** Start a workout with Bench, Row and Squat. The bench is taken, so tap Squat in the bottom strip and press Complete set for its first set.
- **Effect:** The view jumps to Bench, set 1. With the button in the same place, the next press after the next squat set marks a bench set done at bench numbers, unless the user notices and reselects Squat after every set. It should go to the next unfinished set of the exercise just lifted, then to the next one after it.
- **Cause:** After saving, the cursor is set to the first incomplete set in the whole session. The set-count shrink code (lines 610-634) already avoids exactly this ("pulled the wheels onto an earlier, skipped exercise").
- **Caveat:** Reordering the strip or skipping the earlier exercise avoids it, but neither is needed to jump ahead.
- **Second check:** Traced: the strip focuses the chosen exercise, then line 533 sets the cursor to the first incomplete set of the whole session. No guard, and no HLD text or test makes this the wanted order. The title does change to the other exercise, so a wrong log needs the user to miss that; the jump itself happens after every such set. skipExercise (line 687) and a refresh in which another device finished the current set (line 274) use the same rule.
- **Suggested fix:** Prefer the next unfinished set of the same placement, then the next unfinished one after it, and only then wrap to the start.
- **Related:** BUG-201

<a id="ma-141"></a>
#### MA-141 · Major · Form cues, and the lower set fields, are typed blind behind the keyboard in the exercise detail and workout history sheets

- **Where:** `lib/features/workout/exercise_detail_view.dart:226` (\_ExerciseDetailCardState.build), `lib/features/workout/exercise_detail_view.dart:312` (form cues field), `lib/features/workout/workout_history.dart:901` (\_SessionEditorState.build), `lib/core/widgets/glass_surface.dart:240` (showVoyagerSheet)
- **Affects:** phone only
- **When:** Workout, tap a planned card, scroll to Form cues and tap it. Or History, open a workout with several exercises and tap a weight near the bottom.
- **Effect:** The keyboard covers the bottom of the sheet, including the field, and the sheet cannot be scrolled any further to bring it up. The content should end above the keyboard.
- **Cause:** showModalBottomSheet does not avoid the keyboard. Every other form sheet pads its body by viewInsets.bottom; these two scroll views have only a fixed 24 dp padding. Voyager also sets field scroll padding to zero and only reveals the caret inside the sheet viewport, which extends behind the keyboard.
- **Caveat:** Read from code, not run on the phone.
- **Second check:** showVoyagerModal on Android is showVoyagerSheet, and neither it nor GlassSurface applies viewInsets; the only viewInsets uses in lib/features/workout are the picker, name modal, target and set editors. Form cues is the last item of the scroll body, with 24 dp below it, so its scroll end stays behind the keyboard. Closest logged bugs (BUG-724, BUG-728) were rated Minor because Back lowers the keyboard, but here the text can never be seen while typing.
- **Suggested fix:** Pad both scroll bodies by MediaQuery.viewInsetsOf(context).bottom, as workout_target_editor.dart does.
- **Related:** BUG-724, BUG-728

<a id="ma-142"></a>
#### MA-142 · Major · Swiping to scroll the plan picks up an exercise card instead, and letting go can move it to another day

- **Where:** `lib/features/workout/workout_day_column.dart:405` (\_PlanEntryCard Draggable), `lib/features/workout/workout_page.dart:674` (dayList), `lib/features/workout/workout_exercise_panel.dart:107` (dragAffinity)
- **Affects:** phone only
- **When:** Plan several exercises on a few days. On the phone, swipe up or down on the Week or Split list with the finger starting on a card.
- **Effect:** The card lifts and the list stays put. Released over another card or day, it is moved there, with no undo. Only headers and gaps scroll. In landscape the vertical exercise library has the same problem.
- **Cause:** The card is an immediate Draggable with no affinity inside a vertical ListView. Its recognizer accepts at the same touch slop as the scroll and is deeper in the tree, so it wins. BUG-725 fixed this for the horizontal library strip only; the vertical rail gets dragAffinity null.
- **Caveat:** Not run on the phone; BUG-725 confirmed the same recognizer contest there for the strip. A card let go in a gap of its own day stays put, so only a drop on another card, another day, or below the last card moves it.
- **Second check:** Draggable has no affinity, so _ImmediatePointerState accepts at total distance over touch slop and its deeper listener gets the event before the list; phone evidence in BUG-725 for the identical card. movePlanEntryBefore / movePlanEntry write at once with no undo. A card let go in a gap or header of its own day stays put.
- **Suggested fix:** On touch, start the plan-card drag from a handle or after a hold, reconciled with the long-press menu; give the vertical library rail a horizontal affinity.
- **Related:** BUG-725, BUG-723, BUG-203

<a id="ma-143"></a>
#### MA-143 · Minor · System Back ignores the expanded live-workout panel and acts on the page hidden behind it

- **Where:** `lib/features/workout/workout_overlay.dart:114` (WorkoutOverlay.build), `lib/features/workout/active_workout_view.dart:283` (minimise button), `lib/features/shell/app_shell.dart:192` (\_handleSystemBack), `lib/features/workout/workout_session_controller.dart:402` (collapse)
- **Affects:** phone only
- **When:** Start a workout on the phone so its panel is expanded, then press or swipe Back.
- **Effect:** The panel stays up. Back instead closes an editor or deck on the hidden page, or switches the hidden page to the first section; if already on the first section it leaves the app.
- **Cause:** The panel is a widget in the AppShell Stack, not a route, and it registers no ShellBackInterceptors handler. Only the minimise button calls controller.collapse(). Other in-place surfaces (To-Do, Jobs and Rankings panels, Journal, Dream Journal, Study) do register one.
- **Caveat:** The workout itself is not lost; the island returns with the same session. Traced in code, not run.
- **Second check:** The panel is a Positioned in the shell Stack with no Back handler, so _handleSystemBack falls through to goBranch or SystemNavigator.pop. Lowered to minor: the workout is kept, and the same fault in To-Do, Rankings and Jobs (BUG-448, BUG-693, BUG-702) was logged Minor each time.
- **Suggested fix:** Register an interceptor that collapses the panel when state.expanded is true. It must run before page interceptors, which are consulted last-registered first.
- **Related:** BUG-392, BUG-693, BUG-731

<a id="ma-144"></a>
#### MA-144 · Minor · Workout charts and the hourly weather chart show their values only on mouse hover

- **Where:** `lib/features/workout/exercise_detail_view.dart:687` (weight sparkline onHover), `lib/features/workout/exercise_detail_view.dart:933` (volume heatmap onEnter), `lib/features/shell/weather_forecast_chart.dart:316` (hourly tooltip onHover), `lib/features/shell/weather_forecast_chart.dart:255` (lineTouchData disabled)
- **Affects:** phone only
- **When:** On the phone, open an exercise and tap the weight chart or a volume square; or open the forecast sheet and tap the hourly chart.
- **Effect:** Nothing appears, so a point's weight, a day's volume or an hour's values cannot be read.
- **Cause:** The readouts are driven by MouseRegion with no tap or drag handler beside it.
- **Caveat:** Traced in code, not run.
- **Second check:** All three readouts are MouseRegion only, with no tap or drag handler. BUG-672 fixed the same fault in the LeetCode calendar. Includes [MA-144](#ma-144).
- **Suggested fix:** Add tap or drag handling on touch that sets the same hover state.
- **Related:** BUG-672

<a id="ma-145"></a>
#### MA-145 · Minor · Saving a workout exercise with an empty name does nothing and gives no message

- **Where:** `lib/features/workout/workout_name_modal.dart:52` (\_submit)
- **Affects:** phone and desktop
- **When:** Workout → new or rename exercise, clear the name, tap Save.
- **Effect:** The sheet stays open with no explanation.
- **Cause:** _submit returns silently on an empty name; the Study name sheet shows "Name cannot be empty".
- **Second check:** _submit returns silently on an empty name. On submit from the keyboard the field also loses focus, as BUG-185 described for the Study twin, which was fixed.
- **Suggested fix:** Show the same inline error.
- **Related:** BUG-185

<a id="ma-146"></a>
#### MA-146 · Minor · Hypothesis · After the screen was off during a rest, the workout's rest timer can end late and play its sound long after the rest was over

- **Where:** `lib/features/workout/workout_session_controller.dart:764` (startRest), `lib/features/workout/workout_overlay.dart:50` (\_lifecycle), `lib/features/workout/workout_island.dart:43` (\_lifecycle)
- **Affects:** phone only
- **When:** Complete a set with a 2 minute rest, turn the screen off after a few seconds, and come back after the rest-over notification.
- **Effect:** The rest is still held as running although its end time has passed, and the end sound plays later, by up to the time that was left when the phone went to sleep.
- **Likely cause:** The rest ends only through a one-shot Timer. On return the overlay only cancels the notification; nothing compares restEndsAt with the clock.
- **Caveat:** Depends on Dart timers not advancing in deep sleep. The BUG-727 fix added the notification but not this.
- **Second check:** The rest ends only through the one-shot Timer, and onShow only cancels the notification. How late the sound plays depends on deep sleep, so it needs a phone run.
- **Suggested fix:** On show, clear the rest silently if restEndsAt has passed, otherwise restart the timer with the time left.
- **Related:** BUG-727

<a id="ma-147"></a>
#### MA-147 · Minor · A typed set count is ignored unless its small check or the keyboard Done key is pressed, and the field goes on showing the wrong number

- **Where:** `lib/features/workout/active_workout_view.dart:505` (\_SetCountFieldState.\_submit), `lib/features/workout/active_workout_view.dart:489` (didUpdateWidget), `lib/features/workout/workout_session_controller.dart:562` (setCurrentExerciseSetCount)
- **Affects:** phone and desktop
- **When:** In a live workout type 5 over 3 in Sets, then press Complete set or tap elsewhere. Also: with all 3 sets done, type 1 and press Done.
- **Effect:** The field reads 5 while the title still says "Set 2 of 3". In the second case it reads 1 with 3 sets left. The field should apply on leaving it, and return to the real count when a change is refused.
- **Cause:** Only onSubmitted and the check button call _submit; there is no focus-loss handler. The text is reset only when the count changes, so an unchanged, refused or already-at-20 count leaves the typed text.
- **Second check:** Only onSubmitted and the check call _submit, and didUpdateWidget rewrites the text only when count changes; setCurrentExerciseSetCount returns or removes nothing in the refused cases, so the typed text stays. BUG-201 logs the silent 20-set clamp and 0/empty revert as unchanged, but not this stale text.
- **Suggested fix:** Apply on focus loss, and always rewrite the field to the actual count after submitting.
- **Related:** BUG-201

<a id="ma-148"></a>
#### MA-148 · Minor · Unticking a completed set to correct it leaves the wheels on a different set, so the correction changes the wrong one

- **Where:** `lib/features/workout/workout_session_controller.dart:545` (uncompleteSet), `lib/features/workout/active_workout_view.dart:575` (\_SetRow onTap)
- **Affects:** phone and desktop
- **When:** Complete set 1, then tap its chip to fix the weight and turn the wheel.
- **Effect:** Set 1 becomes unfinished, but the wheels still belong to set 2, which takes the new weight. After the last set of the workout, unticking an earlier one also leaves Complete set greyed out. The tapped set should become current.
- **Cause:** uncompleteSet clears the completion but does not move the cursor; a second tap on the chip is needed to focus it.
- **Caveat:** The outlined chip and "Set n of m" do show which set is current.
- **Second check:** uncompleteSet replaces the log and never touches cursor; the chip calls only that for a completed set. A second tap on the chip does focus it, and the accent outline shows the real current set, so it is recoverable.
- **Suggested fix:** Focus the set in uncompleteSet, or let the first tap only focus it and make unticking a separate action.
- **Related:** BUG-201

<a id="ma-149"></a>
#### MA-149 · Minor · A double tap on Complete set logs two sets

- **Where:** `lib/features/workout/workout_session_controller.dart:522` (completeCurrentSet), `lib/features/workout/active_workout_view.dart:232` (Complete set button)
- **Affects:** phone and desktop
- **When:** Double-tap Complete set in a live workout.
- **Effect:** The first tap finishes the set and moves on within a database write; the second, some 150 ms later, finishes the next set too, at its planned numbers. One press should log one set.
- **Cause:** The completed check only stops a second tap on the same set. After the short write the cursor has moved and the button, unmoved on screen, is enabled for the next set. There is no guard interval.
- **Caveat:** The write time was not measured; it needs to finish between the two taps, which is usual for a one-row write.
- **Second check:** GlassButton has no debounce and the onPressed closure reads state at call time; the completed check blocks a second press only until the one-row write ends and the cursor moves. The network push is not awaited, so nothing else delays it. Needs the write to finish between the taps, which was not timed.
- **Suggested fix:** Ignore presses for a moment (around half a second) after a completion.

<a id="ma-150"></a>
#### MA-150 · Minor · In landscape, or with drops or large text, the live workout shrinks until its text and buttons are too small to use

- **Where:** `lib/features/workout/active_workout_view.dart:127` (FittedBox around the body), `lib/features/workout/workout_overlay.dart:228` (\_ExpandingPanel constraints)
- **Affects:** phone only
- **When:** Start a workout and rotate the phone. Or in portrait add three drops to a set, or set the system font to 2.0.
- **Effect:** Everything below the header is scaled down as one picture. In landscape about 250 dp is left for some 600 dp of content, so wheels, chips and Complete set are under half size, with roughly 20 dp targets. Larger system text makes the whole panel smaller instead of more readable.
- **Cause:** The body never scrolls. FittedBox(scaleDown) shrinks it to the space left after the wheels drop to three rows, with no lower limit.
- **Caveat:** Sizes are estimated from the layout, not measured. Shrinking is deliberate in the code, but its comment considers short windows, not a 360 dp tall phone.
- **Second check:** FittedBox(scaleDown) with no floor; in landscape the panel gets about 320 dp less a header of about 60, against roughly 560-600 dp of content with three-row wheels, so a scale near 0.45. The code comment shows shrinking was chosen on purpose, but nothing limits it. Not logged for the workout panel (BUG-732 is the planner page).
- **Suggested fix:** Put a floor under the scale and scroll below it, or use two columns in short windows.
- **Related:** BUG-732

<a id="ma-151"></a>
#### MA-151 · Minor · In landscape, the buttons of "Log past workout" and "Edit sets and drops" are pushed off the bottom of the sheet

- **Where:** `lib/features/workout/workout_history.dart:470` (\_LogPastWorkoutState.build), `lib/features/workout/workout_prescription_editor.dart:250` (\_ExercisePrescriptionEditorState.build)
- **Affects:** phone only
- **When:** Hold the phone in landscape. Open Workout, History, Log past workout; or long-press a planned card and choose Edit sets and drops.
- **Effect:** In "Edit sets and drops" the column is about 90 dp taller than the sheet and cannot scroll, so the set list, Cancel and Save are cut off and an edit cannot be saved without rotating. In "Log past workout" Create is partly cut with a weekly plan, and pushed off entirely when a split's day pills or the plan text wrap to more lines.
- **Cause:** Both bodies are plain Columns in a height-capped sheet (0.9 and 0.85 of about 360 dp). The set editor has a five-row, 220 dp wheel plus titles and buttons outside its only flexible part. The target editor scrolls since BUG-724; these do not.
- **Caveat:** Heights are added up from the code, not seen on the phone.
- **Second check:** Neither body scrolls. The set editor's fixed parts add up to about 390 dp inside a 306 dp cap, so its button row is fully cut. Log past workout is about 360 dp in a 324 dp cap: with a weekly plan Create is only partly cut, and it goes off entirely when the split's day pills or the plan text wrap.
- **Suggested fix:** Scroll both bodies, and use three-row wheels in a short window.
- **Related:** BUG-724, BUG-791

<a id="ma-152"></a>
#### MA-152 · Minor · The keyboard's Next key closes the keyboard instead of moving from weight to reps

- **Where:** `lib/features/workout/workout_segment_fields.dart:106` (SegmentNumberField onSubmitted), `lib/features/workout/workout_segment_fields.dart:108` (textInputAction)
- **Affects:** phone and desktop
- **When:** Workout, History, open a workout, tap a weight, type a number and press Next.
- **Effect:** The keyboard goes away and nothing is focused, so every number needs its own tap. Next should go to reps, then to the next set's weight.
- **Cause:** TextInputAction.next makes EditableText request the next field, then onSubmitted calls unfocus() on the current one. Focus changes apply later and the last request, the bare scope, wins.
- **Second check:** Checked in the framework: _finalizeEditing calls nextFocus() and then onSubmitted; unfocus() still sees hasFocus and marks the bare scope last, so the keyboard closes. VoyagerTextField adds nothing in between. The proposed fix is incomplete: after reps the next focusable widget is the Add drop icon button, which would close the keyboard anyway.
- **Suggested fix:** Drop the unfocus() in onSubmitted and name the next field explicitly (weight to reps, reps to the next row's weight), or keep the row's icon buttons out of the traversal; otherwise Next on reps lands on the Add drop button. Keep Done on the last field.
- **Related:** BUG-388

<a id="ma-153"></a>
#### MA-153 · Minor · A phone that received the "Rest timer" setting through sync is never asked for notification permission, so rests end silently in the background

- **Where:** `lib/features/settings/settings_page.dart:762` (Rest timer onChanged), `lib/features/workout/workout_session_controller.dart:541` (startRest call), `lib/core/reminders/reminder_os_notifier.dart:583` (scheduleRestEnd), `lib/core/sync/firestore_document_mapper.dart:5391`
- **Affects:** phone only
- **When:** Turn the rest timer on in Windows, or reinstall on the phone, sign in on Android 13 or later, start a workout, complete a set and leave the app.
- **Effect:** No alert comes when the rest ends, and nothing says why. The phone should ask the first time a rest starts there.
- **Cause:** The setting syncs, but this feature asks for the permission only when the switch is turned on locally. scheduleRestEnd does not check it.
- **Caveat:** Does not happen if another feature already asked on this phone: a reminder, a photo series, or pairing with Gaia.
- **Second check:** The setting is in the synced settings map (mapper 5391/5719); the only workout request is the switch's onChanged, and scheduleRestEnd neither checks nor asks. GaiaPush also asks for the permission, but only after the phone has asked to pair with Gaia (voyager_app.dart:127), so a non-Gaia user is not covered.
- **Suggested fix:** Check and request the permission when a rest starts on a device without it.
- **Related:** BUG-727

<a id="ma-154"></a>
#### MA-154 · Minor · In "Edit sets and drops", spinning weight and reps together can stop a wheel and put it back a step

- **Where:** `lib/features/workout/workout_prescription_editor.dart:274` (WorkoutWheelPair callbacks), `lib/features/workout/workout_prescription_editor.dart:112` (\_replaceFocused), `lib/core/widgets/voyager_number_wheel.dart:90` (didUpdateWidget)
- **Affects:** phone and desktop
- **When:** Long-press a planned card, Edit sets and drops, flick the weight wheel and at once flick reps.
- **Effect:** When both pass a number in the same frame, the first change is lost. That wheel stops mid-spin and slides back. Both should keep their own value.
- **Cause:** Both callbacks copy the whole segment captured at the last build, so the second overwrites the first with an old value. The wheel then sees its parent disagree and scrolls to the old number. The live workout merges against current state and is not affected.
- **Caveat:** How often two fast spins share a frame was not measured.
- **Second check:** Both callbacks close over the build-time `focused` segment, so two changes in one frame keep only the second, and the first wheel's didUpdateWidget then animates it back. The live view and the target editor keep the two numbers apart. How often two spinning wheels cross a row in the same frame was not measured.
- **Suggested fix:** Build the update from _focused inside _replaceFocused, not from the captured segment.

<a id="ma-155"></a>
#### MA-155 · Minor · Many workout controls are still well below a 48 dp touch target

- **Where:** `lib/features/workout/workout_prescription_editor.dart:408` (set drag grip), `lib/features/workout/active_workout_view.dart:532` (Apply set count), `lib/features/workout/active_workout_view.dart:573` (set chips), `lib/features/workout/active_workout_view.dart:744` (exercise strip), `lib/features/workout/exercise_detail_view.dart:550` (drop and remove buttons), `lib/features/workout/workout_history.dart:1036` (drop and remove buttons), `lib/features/workout/workout_history.dart:514` (plan day pills)
- **Affects:** phone only
- **When:** Use the live workout, the set editors or Log past workout with a finger.
- **Effect:** The grip that reorders sets is about 20 by 16 dp, the plan day pills about 24 dp tall, set chips and exercise strip about 35 dp, and Add drop sits directly beside Remove set at 40 dp each. A miss can remove a logged set. (The planner toolbar is already in BUG-809.)
- **Cause:** Sizes come from icon, text and padding; compact density takes icon buttons to 40 dp. BUG-735 fixed only the cycle stepper and the day play button.
- **Caveat:** Sizes estimated from padding and font size at normal text scale.
- **Second check:** Sizes hold from padding and font sizes; SelectorPill, the grip and the chips have no Android branch. The Week/Split pill is part of "Workout toolbar 25-29 tall" in the open BUG-809, so drop it here; the other controls are not in that list.
- **Suggested fix:** Use the same Android constraints as BUG-735 on these, and pad the grip.
- **Related:** BUG-735, BUG-725

<a id="ma-156"></a>
#### MA-156 · Minor · "Skip exercise" and "Remove set" delete sets on one tap with no confirmation or undo

- **Where:** `lib/features/workout/active_workout_view.dart:216` (Skip exercise), `lib/features/workout/workout_session_controller.dart:670` (skipExercise), `lib/features/workout/workout_history.dart:753` (\_removeSet)
- **Affects:** phone and desktop
- **When:** Tap Skip exercise by mistake (it sits just above Complete set), or the bin beside a set in a past workout.
- **Effect:** The rest of the exercise, or the logged set, is gone at once. A skipped exercise can only be added again at the end with its current target; a logged set has to be typed in again. Deleting an exercise or a whole workout asks first and offers Undo.
- **Cause:** Both tombstone rows directly, without softDeleteWithUndo, which deleting an exercise or a whole workout uses.
- **Caveat:** Trash does not list a single removed set, so it is no way back. "Remove from day" also has no undo, by design.
- **Second check:** Both go straight to tombstones with no confirm or toast. Trash marks workoutSetLogs `listed: false` (trash_kinds.dart:707), so a single removed set cannot be brought back there either. The wording "other deletions here" is too broad: "Remove from day" also has no undo, by SOFT_DELETE_TOAST.md:69, which does not mention sets.
- **Suggested fix:** Show the standard undo toast for both.

<a id="ma-157"></a>
#### MA-157 · Minor · Leaving a Study, Cram or LeetCode session before its cards have loaded erases the saved round it was about to resume

- **Where:** `lib/core/session_resume/session_checkpoint_controller.dart:94` (flush), `lib/features/study/study_session_page.dart:153` (dispose), `lib/features/study/study_session_page.dart:165` (\_buildCheckpoint), `lib/features/study/study_cram_page.dart:159`, `lib/features/leetcode/leetcode_session_page.dart:153`, `lib/features/leetcode/leetcode_cram_page.dart:161`, `lib/features/leetcode/leetcode_session_page.dart:164` (\_buildCheckpoint)
- **Affects:** phone and desktop
- **When:** Leave a round half done. Open it again and press Back, or switch away from the app, before the first card appears, for example right after a cold start.
- **Effect:** The saved round is deleted and the next visit starts fresh, losing the order, Cram buckets, undo history and LeetCode scratch pads. Grades are kept. An unloaded page should leave the file alone.
- **Cause:** flush() treats a null build as "finished" and clears the slot, but build also returns null while the queue has not been built. Dispose and the app-pause flush both call it. On a pause the round survives only if the page then loads and saves it again.
- **Caveat:** The window is short once the cards are cached; its length on the phone was not measured.
- **Second check:** flush() clears the slot whenever build() returns null, and all four _buildCheckpoint methods return null before the queue exists; dispose and PendingFlushRegistry (app pause) both reach it. The window is normally a fraction of a second.
- **Suggested fix:** Do nothing in flush() until the page has read the slot and built its queue.
- **Related:** BUG-196

<a id="ma-158"></a>
#### MA-158 · Cosmetic · Four workout sheets drag shut but show no grab handle

- **Where:** `lib/features/workout/workout_history.dart:37` (workout history), `lib/features/workout/exercise_detail_view.dart:47` (exercise detail), `lib/features/workout/workout_exercise_picker.dart:13` (exercise picker), `lib/features/workout/workout_name_modal.dart:16` (showWorkoutNameModal)
- **Affects:** phone only
- **When:** On the phone, open workout history, an exercise, the exercise picker or the name sheet.
- **Effect:** No handle is shown although a downward drag closes the sheet. Finance, Study and the workout target sheet show one.
- **Cause:** They never use VoyagerSheetHandle. VOYAGER_SHEET_DISMISS_HLD.md pairs drag with a handle.
- **Caveat:** Traced in code, not run.
- **Second check:** All four use showVoyagerModal, which drags on Android and adds no handle itself; none uses withVoyagerModalHandle or VoyagerSheetHandle.
- **Suggested fix:** Add the standard handle on Android.
- **Related:** BUG-400, BUG-652

### Photos, images and the secure vault

<a id="ma-159"></a>
#### MA-159 · Major · Lightbox "Copy image" reports success, but the clipboard points at a provider the app never declares

- **Where:** `lib/core/media/widgets/media_lightbox.dart:441` (\_copyImage), `android/app/src/main/AndroidManifest.xml`
- **Affects:** phone only
- **When:** On the phone, open an image in the lightbox, tap Copy image, then paste into another app.
- **Effect:** "Image copied." is shown, but the paste is expected to fail or insert nothing.
- **Cause:** super_clipboard puts a content:// URI on its SuperClipboardDataProvider authority on the clipboard. Its README requires a matching <provider> in the app manifest; neither the app manifest nor the plugin manifest has one, so the URI cannot be resolved.
- **Caveat:** Not pasted on the phone. If the clipboard write itself fails there, no message appears at all.
- **Second check:** The vendored data_provider.rs puts content://<package>.SuperClipboardDataProvider/<id> on the clipboard for image data, and neither the app manifest nor the plugin manifest declares that provider, which the README requires. An undeclared authority cannot be opened by the receiving app.
- **Suggested fix:** Declare the com.superlist.super_native_extensions.DataProvider entry from the plugin README in AndroidManifest.xml.

<a id="ma-160"></a>
#### MA-160 · Major · "Save as…" in the image viewer does nothing on Android

- **Where:** `lib/core/media/widgets/media_lightbox.dart:481` (\_saveAs), `lib/core/media/widgets/media_lightbox.dart:764` (\_LightboxActions)
- **Affects:** phone only
- **When:** Open any attached image (journal, dream, to-do, rankings, study) full screen and tap the download icon.
- **Effect:** No save dialog and no message: the image cannot be saved from the phone.
- **Cause:** _saveAs calls FilePicker.platform.saveFile without bytes. file_picker 8.3.7 throws ArgumentError on Android when bytes is null, the future is not awaited or caught, so the error is silent.
- **Caveat:** Traced through the plugin source, not run.
- **Second check:** file_picker 8.3.7 file_picker_io.dart saveFile throws ArgumentError on Android when bytes is null; _saveAs passes none and has no catch, and onSave() is not awaited. BUG-746 fixed only the export tile.
- **Suggested fix:** Pass file.bytes to saveFile and on Android skip the File(targetPath).writeAsBytes that follows, as backup_list_dialog.dart _saveCopy does. Catch and report failures.
- **Related:** BUG-746

<a id="ma-161"></a>
#### MA-161 · Major · Hypothesis · Vault auto-lock may not run while the phone sleeps

- **Where:** `lib/features/notifications/secure_vault_session.dart:27` (idleTimeout), `lib/features/notifications/secure_vault_session.dart:37` (touch), `lib/main.dart:244` (didChangeAppLifecycleState)
- **Affects:** phone only
- **When:** Unlock Photos or Secure notes, turn the screen off without locking the vault, and reopen the app much later.
- **Effect:** The vault could still be open hours after the 5-minute limit, for as long as the process survived.
- **Likely cause:** The idle lock is a plain Dart Timer with no wall-clock check on resume. Dart timers are understood to use a monotonic clock that stops in deep sleep. A search of the session's users found no lifecycle-driven lock.
- **Caveat:** Timer behaviour in deep sleep was not tested here. To settle it: unlock, unplug, screen off for over 30 minutes, reopen.
- **Second check:** The idle lock is a plain Timer and neither resume handler (main.dart, voyager_app.dart) checks the vault. Whether Dart timers stop in deep sleep needs a phone run: unlock, unplug, screen off 30+ minutes, reopen. The phone's own lock screen still stands in front.
- **Suggested fix:** Record the last activity as wall-clock time and, on resume, lock at once if 5 minutes have passed.

<a id="ma-162"></a>
#### MA-162 · Minor · Hypothesis · A copied secure note may stay on the clipboard well past 30 seconds if the phone is locked or the app is frozen

- **Where:** `lib/core/secure_vault/secure_clipboard.dart:56` (copy), `lib/core/secure_vault/secure_clipboard.dart:59` (\_clearIfStill)
- **Affects:** phone only
- **When:** Copy a secure note, switch to another app or lock the phone straight away, and leave Voyager in the background.
- **Effect:** The note stays on the phone's clipboard, and on a PC linked with Phone Link, until Voyager runs again. If Android kills the process it is never cleared.
- **Likely cause:** The clear is an in-memory Dart Timer, which does not run while the process is frozen and is lost when it is killed.
- **Caveat:** BUG-419 was checked with the app running. Settle it by copying, locking the phone for a few minutes, then reading the clipboard.
- **Second check:** The clear is an in-memory Timer with no resume check and no native fallback. BUG-419's fix covers the clear itself, not a frozen or killed process. Copy, leave the app a few minutes, then read the clipboard.
- **Suggested fix:** Schedule the clear natively (an alarm or a short job in MainActivity's channel), and clear on resume if it is overdue.
- **Related:** BUG-419

<a id="ma-163"></a>
#### MA-163 · Minor · Image strip can't be swiped by its thumbnails; the swipe drags an image instead

- **Where:** `lib/core/media/widgets/media_gallery_strip.dart:415` (\_Thumbnails.build), `lib/core/media/widgets/media_gallery_strip.dart:399` (ReorderableListView.builder)
- **Affects:** phone only
- **When:** On a to-do, ranking or study card with more images than fit (about 4 or more at 72 dp), swipe sideways on a thumbnail. Also swipe vertically starting on a thumbnail to scroll the editor.
- **Effect:** The thumbnail lifts and reorders rather than the strip or the editor scrolling, so images can be reordered by accident. The strip is hard to scroll by touch.
- **Cause:** Each thumbnail is wrapped whole in ReorderableDragStartListener, whose immediate multi-drag recognizer accepts at touch slop and sits deeper than the scroll views. Other lists (to-do, settings) switch to ReorderableDelayedDragStartListener on touch.
- **Caveat:** Not run on this strip; the same listener dragged instead of scrolling on the phone in BUG-446 and BUG-600.
- **Second check:** Each thumbnail is wrapped in the immediate ReorderableDragStartListener with no Android branch. Same listener and conflict that BUG-446 and BUG-600 showed on the phone; not run on this strip.
- **Suggested fix:** Use ReorderableDelayedDragStartListener on Android here too.

<a id="ma-164"></a>
#### MA-164 · Minor · Check-in photo uploads interrupted by leaving the app stay queued until some later trigger

- **Where:** `lib/core/secure_vault/vault_media_service.dart:541` (\_recordFailure), `lib/core/secure_vault/vault_media_service.dart:325` (requeueFailed), `lib/main.dart:245` (didChangeAppLifecycleState), `lib/main.dart:375` (reconnect drain), `lib/main.dart:565` (SyncForegroundService.begin)
- **Affects:** phone only
- **When:** Save a check-in with several photos and leave the app straight away, or save on a poor connection, then come back.
- **Effect:** The photos are not on the other devices and nothing in the UI says so. A failed upload waits for another vault drain; one parked as failed after 4 attempts waits for the next app launch.
- **Cause:** _recordFailure sets no retry timer (MediaTransferWorker has _scheduleRetry), resume does not drain the vault queue, and the reconnect path calls drain() but not requeueFailed(). The foreground service covers the outbox, not image or vault uploads. problemWith looks only at download state.
- **Caveat:** Whether Android stops the upload depends on how soon it freezes the process. The missing retry holds either way. No photo is lost locally.
- **Second check:** _recordFailure has no retry timer, resume drains only the outbox, reconnect calls drain() and not requeueFailed(). Downgraded: nothing is lost locally, and the next check-in, reconnect or launch sends pending uploads (parked ones wait for the launch).
- **Suggested fix:** Give the vault queue the same backoff retry as MediaTransferWorker, drain it on resume, keep the foreground service up while it uploads, and show pending or failed uploads.
- **Related:** BUG-264, BUG-223, BUG-300

<a id="ma-165"></a>
#### MA-165 · Minor · The check-in note dialog stays open and readable after the vault locks, then drops the edit

- **Where:** `lib/features/photo_series/photo_series_dialogs.dart:463` (showPhotoNoteDialog), `lib/features/photo_series/photo_series_dialogs.dart:479` (\_NoteDialogState), `lib/features/photo_series/photo_series_detail.dart:237` (\_editNote), `lib/features/photo_series/vault_activity.dart:7` (VaultActivity)
- **Affects:** phone and desktop
- **When:** Open a check-in's note to edit it and stay in the dialog until the 5-minute lock fires, for example by typing a long note.
- **Effect:** The decrypted note stays on screen after the lock, with screenshot blocking off. Save then closes the dialog and discards the text with no message.
- **Cause:** The dialog has no session listener and is not inside VaultActivity, so it neither closes on lock nor holds the lock off. _editNote returns silently when the session is null after the dialog.
- **Second check:** _NoteDialog is a separate root route with no VaultActivity and no session listener; _editNote returns silently when the session is null. The lock also clears FLAG_SECURE. Downgraded: it takes over 5 minutes in a short note dialog.
- **Suggested fix:** Wrap it in VaultActivity, close it on lock as the check-in dialog does, and tell the user if text was dropped (or ask to unlock and then save).

<a id="ma-166"></a>
#### MA-166 · Minor · Typing on the soft keyboard doesn't count as vault activity

- **Where:** `lib/features/photo_series/vault_activity.dart:14` (VaultActivity), `lib/features/notifications/notification_inbox_popover.dart:203` (\_onKey), `lib/features/photo_series/photo_check_in_dialog.dart:561` (session listener), `lib/features/notifications/secure_vault_session.dart:27` (idleTimeout), `lib/features/notifications/secure_vault_session.dart:37` (touch), `lib/features/notifications/notification_inbox_popover.dart:774` (\_SecureNotesSectionState)
- **Affects:** phone only
- **When:** Type a check-in note or a secure note for 5 minutes without touching the app outside the keyboard.
- **Effect:** The vault locks mid-typing. The check-in dialog closes with its photos and note; the secure-note draft goes with its section.
- **Cause:** Both places call touch() from pointer and hardware key events only. Soft keyboard input arrives through the text input connection.
- **Caveat:** Any tap in the app during those 5 minutes avoids it.
- **Second check:** touch() is reached only from pointer events and KeyEvents, in both VaultActivity and the inbox; lock removes the secure notes section and pops the check-in dialog. Needs 5 minutes of typing without one tap in the app. That the keyboard sends no key events is general Flutter behaviour, not run.
- **Suggested fix:** Also call touch() when the text of the fields inside changes.

<a id="ma-167"></a>
#### MA-167 · Minor · Photo viewer's date, count and Close row sits under the status bar

- **Where:** `lib/features/photo_series/photo_series_viewer.dart:312` (Positioned top: 16)
- **Affects:** phone only
- **When:** Open a check-in photo full screen on the phone in portrait.
- **Effect:** The row overlaps the system icons, and taps on the part of Close inside the status bar are likely ignored, as BUG-409 found for the other viewer. Back still closes it.
- **Cause:** Fixed top: 16 with no status-bar inset. BUG-409 was fixed only in media_lightbox.dart.
- **Second check:** The viewer is a root PageRouteBuilder with a bare Scaffold and Positioned(top: 16), no SafeArea or inset. BUG-409 was fixed in media_lightbox.dart only.
- **Suggested fix:** Add MediaQuery.paddingOf(context).top, as media_lightbox.dart:675 does.
- **Related:** BUG-409

<a id="ma-168"></a>
#### MA-168 · Minor · Switching angle while zoomed in blocks swiping in the photo viewer

- **Where:** `lib/features/photo_series/photo_series_viewer.dart:373` (onSelected), `lib/features/photo_series/photo_series_viewer.dart:155` (\_unzoom), `lib/features/photo_series/photo_series_viewer.dart:226` (physics)
- **Affects:** phone and desktop
- **When:** Pinch to zoom a check-in photo, then tap another angle's chip.
- **Effect:** The new photo shows unzoomed, but swiping between check-ins or angles does nothing. The chevrons still work.
- **Cause:** The chip sets _angleId without _unzoom(), which _angle() does call, so _zoomed stays true and the pager keeps NeverScrollableScrollPhysics.
- **Second check:** The chip only sets _angleId; the new photo has its own identity controller, so _zoomed stays true until that photo is zoomed in and out. _angle() does call _unzoom().
- **Suggested fix:** Call _unzoom() in the chip's onSelected.

<a id="ma-169"></a>
#### MA-169 · Minor · Skip during a capture puts the photo under the next angle

- **Where:** `lib/features/photo_series/photo_capture_screen.dart:238` (\_shoot), `lib/features/photo_series/photo_capture_screen.dart:274` (\_next), `lib/features/photo_series/photo_capture_screen.dart:348` (Skip)
- **Affects:** phone only
- **When:** Press the shutter and tap Skip before the photo appears.
- **Effect:** The photo arrives on the next angle's step, and Use saves it there. On the last angle it is lost.
- **Cause:** Skip stays enabled while _shooting, and _shoot does not check that the step is still the one it started on.
- **Second check:** Skip is disabled only when _shot is non-null, not while _shooting; _shoot sets _shot without checking the step. On the last angle the route pops and the late photo is dropped.
- **Suggested fix:** Disable Skip while _shooting, or remember the step and drop a late photo.

<a id="ma-170"></a>
#### MA-170 · Minor · A camera check-in taken before midnight is dated the next day if saved after it

- **Where:** `lib/features/photo_series/photo_check_in_dialog.dart:226` (\_Picked), `lib/features/photo_series/photo_check_in_dialog.dart:242` (\_takenOn), `lib/features/photo_series/photo_check_in_dialog.dart:493` (save)
- **Affects:** phone and desktop
- **When:** Take photos at 23:58, leave the date as it is, and save at 00:01.
- **Effect:** The check-in lands on the next day, though the date button may still show the earlier one. A daily series counts the first day as missed.
- **Cause:** Photos from the first camera run are stored as _Picked(value, null), without reading their EXIF as _take does, so _takenOn falls back to DateTime.now() each time it is read.
- **Caveat:** The date can be changed by hand.
- **Second check:** Correct for the normal camera run: captured photos become _Picked(value, null), ignoring their EXIF. A photo retaken through the dialog's own Camera button goes through _take, which reads EXIF, so it is not affected if the camera writes the date.
- **Suggested fix:** Read photoTakenOnFromExif for captured photos too, or stamp the capture time.

<a id="ma-171"></a>
#### MA-171 · Minor · Gallery photos without JPEG EXIF are dated today

- **Where:** `lib/features/photo_series/photo_check_in_dialog.dart:313` (\_chooseFile), `lib/features/photo_series/photo_series_service.dart:462` (photoTakenOnFromExif)
- **Affects:** phone only
- **When:** Choose an older HEIC, PNG or WebP photo, or a JPEG whose metadata was stripped, for a check-in.
- **Effect:** The check-in is dated today rather than the day the photo was taken, unless the user notices and changes it.
- **Cause:** Only JPEG EXIF is read. The fallback is the file's modified time, which on Android is that of the copy the picker just made.
- **Caveat:** BUG-739's notes mention the copy's date, but its fix covers only deleting the copy.
- **Second check:** photoTakenOnFromExif uses decodeJpgExif only, and the fallback is lastModified of the picker's cache copy. BUG-739's notes state the copy's date is always today on Android, but its fix covered only deleting the copy.
- **Suggested fix:** Read HEIC EXIF, and on Android don't treat the copy's modified time as the photo's date: ask, or mark the date as unknown.
- **Related:** BUG-739

<a id="ma-172"></a>
#### MA-172 · Minor · Check-in dialog and alignment editor don't fit in landscape

- **Where:** `lib/features/photo_series/photo_check_in_dialog.dart:688` (height: 280), `lib/features/photo_series/photo_check_in_dialog.dart:796` (height: 110), `lib/features/photo_series/photo_align_editor.dart:347` (editor column)
- **Affects:** phone only
- **When:** Hold the phone in landscape (361 dp tall) and open a check-in, its review step, or the alignment editor.
- **Effect:** The content overflows: Camera, Choose file and Paste are out of reach, and the alignment photo shrinks to nothing above its sliders.
- **Cause:** Fixed heights in Columns that don't scroll. About 157 dp is left for the content, less than the 280 dp photo area or the roughly 174 dp of sliders.
- **Caveat:** Sizes worked out from the code, not measured. Rotating to portrait gets round it.
- **Second check:** Neither content Column scrolls; 280 dp photo area, 110 dp review strip plus date and note, and the align editor's slider rows are fixed. Sizes are computed, not measured; only the align photo is Flexible.
- **Suggested fix:** Make the content scroll and cap the photo area by the window height; put the sliders beside the photo in landscape.
- **Related:** BUG-303, BUG-743, BUG-747

<a id="ma-173"></a>
#### MA-173 · Minor · Vault password dialogs don't scroll, so the landscape keyboard covers them

- **Where:** `lib/features/notifications/secure_vault_dialogs.dart:289` (\_VaultDialog.build)
- **Affects:** phone only
- **When:** In landscape, open the vault unlock, setup, change password or reset dialog. The field takes focus and the keyboard opens.
- **Effect:** The fields have almost no room left and overflow. The three-field Reset dialog is also tight in portrait at large font sizes.
- **Cause:** An AlertDialog with a plain Column, not scrollable, and autofocus. BUG-613, BUG-638 and BUG-666 fixed the same pattern in other dialogs.
- **Caveat:** Worked out from the layout, not run.
- **Second check:** _VaultDialog is an AlertDialog with a plain Column, no scrollable flag, autofocus on the first field. Computed from layout, not run.
- **Suggested fix:** Set scrollable: true or wrap the content in a scroll view.
- **Related:** BUG-613, BUG-638, BUG-666

<a id="ma-174"></a>
#### MA-174 · Minor · Back or a tap outside discards alignment, note and series edits without asking

- **Where:** `lib/features/photo_series/photo_align_editor.dart:60` (showVoyagerDialog), `lib/features/photo_series/photo_series_dialogs.dart:463` (showPhotoNoteDialog), `lib/features/photo_series/photo_series_dialogs.dart:46` (series form)
- **Affects:** phone and desktop
- **When:** Change a photo's alignment, a check-in note or a series' settings, then press Back or tap outside the dialog.
- **Effect:** The changes are gone with no warning.
- **Cause:** These dialogs use the default barrierDismissible: true and have no PopScope. The check-in dialog does ask.
- **Second check:** showVoyagerDialog defaults to barrierDismissible: true and none of the three passes false or adds a PopScope. The HLD says alignment is dropped on Cancel or a lock, but says nothing of a stray tap outside; BUG-286 covered the check-in dialog only.
- **Suggested fix:** Ask before closing when something changed, as the check-in dialog does.
- **Related:** BUG-286

<a id="ma-175"></a>
#### MA-175 · Minor · Playback scrubber is only 28 dp tall

- **Where:** `lib/features/photo_series/photo_series_playback.dart:645` (height: 28)
- **Affects:** phone only
- **When:** Drag the scrubber in Playback with a finger.
- **Effect:** The target is easy to miss.
- **Cause:** Fixed 28 dp height, below the 48 dp used in the BUG-749 pass.
- **Second check:** The GestureDetector wraps a SizedBox of height 28. BUG-749's fix covered the period strip and alignment sliders, not this.
- **Suggested fix:** Give it a 48 dp touch area and keep the drawn bar as it is.
- **Related:** BUG-749

<a id="ma-176"></a>
#### MA-176 · Minor · Images picked for journals, dreams and to-dos leave a plain copy in the app's cache

- **Where:** `lib/core/media/widgets/media_attach.dart:146` (pickImageFiles)
- **Affects:** phone only
- **When:** Attach images from the picker on Android.
- **Effect:** Each pick leaves a full-size copy in cache/file_picker, so storage use grows until Android clears the cache or another flow does.
- **Cause:** pickImageFiles never calls clearTemporaryFiles(). BUG-739 added that only to the check-in dialog and Import Backup, whose calls also clear these copies.
- **Caveat:** The copies are in app-private storage and are not vault photos.
- **Second check:** pickImageFiles never clears; clearTemporaryFiles is called only in photo_check_in_dialog.dart:319 and settings_page.dart:1111. Those calls delete the whole file_picker folder, so growth lasts until one of them runs.
- **Suggested fix:** Call FilePicker.platform.clearTemporaryFiles() on Android once the bytes are read.
- **Related:** BUG-739

### Gaia on the phone

<a id="ma-177"></a>
#### MA-177 · Major · A message typed in a Gaia chat on the phone is thrown away when you leave the chat, with no warning and no draft

- **Where:** `lib/features/gaia/page/gaia_remote_chat.dart:71` (\_composer), `lib/features/gaia/page/gaia_remote_chat.dart:120` (dispose), `lib/features/gaia/page/gaia_remote_chat.dart:418` (Scaffold, no PopScope)
- **Affects:** phone only
- **When:** Gaia > open a chat, type a long message, press Back (to check a memory or the Status tab, say) and open the chat again. The same happens if Android kills the app in the background.
- **Effect:** The composer is empty and the text is gone. The desktop keeps and syncs a draft per chat (gaia_drafts), so a kept draft is the expected behaviour.
- **Cause:** The text lives only in the page's TextEditingController, which dispose() throws away. Nothing on the phone page writes a GaiaDraft or asks before popping.
- **Second check:** Traced: the only store is _composer (gaia_remote_chat.dart:71), disposed at 125 with the page; no draft write, PopScope or restorationId anywhere in the file. GAIA_HLD.md specifies per-chat synced drafts for the companion only and says nothing on the phone. GA-092/GA-096 are about sending, not leaving.
- **Suggested fix:** Save the composer's text per chat on change (debounced) and flush it on pause and dispose, then restore it in initState. A local-only store avoids fighting the desktop's synced draft.
- **Related:** GA-138

<a id="ma-178"></a>
#### MA-178 · Minor · A message the desktop refuses can't be copied, edited or sent again: it stays only as dead text in a faded bubble that disappears when you leave the chat

- **Where:** `lib/features/gaia/page/gaia_remote_chat.dart:234` (\_submit clears the composer), `lib/features/gaia/page/gaia_remote_chat.dart:374` (pending), `lib/features/gaia/page/gaia_remote_chat.dart:798` (\_PendingBubble), `lib/features/gaia/host/gaia_host.dart:2891` (\_runCommand)
- **Affects:** phone only
- **When:** Abort Gaia from the Status tab, open a chat (the composer looks normal and says nothing about it) and send a long message.
- **Effect:** The bubble shows 'Gaia is aborted. Rearm it first.'. The composer is empty and the bubble's text can't be selected. Rearming means leaving the chat for the Status tab, which also removes the bubble, so the message must be typed from memory. The refusals 'not paired' and 'too late to run' behave the same way.
- **Cause:** _submit clears the composer before the command is sent, and a failed or rejected command is only drawn as a plain Text in _PendingBubble from page state, with no retry, copy or give-back. The page also never looks at beacon.aborted.
- **Caveat:** GA-096 covers commands that never settle; this is the settled, refused case.
- **Second check:** Traced: _submit clears at 234 before _send; the host throws 'Gaia is aborted. Rearm it first.' (gaia_host.dart:2891); the pending filter only drops a prompt whose status is done, so a refused one stays as plain Text in page state. There is no SelectionArea on the page and beacon.aborted isn't read there.
- **Suggested fix:** When a prompt settles as failed or rejected, put its text back in an empty composer, or give the bubble Retry and Copy. Show 'Gaia is aborted' with Rearm above the composer when beacon.aborted is true.
- **Related:** GA-096, GA-092

<a id="ma-179"></a>
#### MA-179 · Minor · Tapping Allow, Deny, Save or an answer on a card gives no sign it registered, and a second tap puts a red error under a request that went through

- **Where:** `lib/features/gaia/page/gaia_remote_chat.dart:274` (\_answer), `lib/features/gaia/page/gaia_remote_chat.dart:337` (onPick), `lib/features/gaia/page/gaia_remote_chat.dart:374` (pending), `lib/features/gaia/page/gaia_remote_chat.dart:384` (failed), `lib/features/gaia/companion/gaia_controller.dart:11562` (\_remoteAnswer)
- **Affects:** phone only
- **When:** Have a reply wait on a permission or single-select question. On a slow connection tap Allow (or an option), see nothing change, and tap again.
- **Effect:** The card looks exactly the same, buttons live, until the desktop's reply comes back. The second tap is sent as a second command, and the chat shows 'That card was already decided.' in red for about 30 s although the first tap worked. Tapping Allow then Deny likewise leaves it unclear which one counted.
- **Cause:** _send records answers in _sent, but only prompts are drawn as pending; for an answer only its error is ever shown. No state marks the card as being answered, and for a single-select question the pick is removed again before a rebuild could show it.
- **Second check:** Traced: only prompts enter `pending`; an answer shows only as `failed`. _remoteAnswer throws 'That card was already decided.' for the second command. The card does change once the live document or saved reply comes back, so the window is one round trip.
- **Suggested fix:** Keep the ids of cards with an unsettled answer, disable their buttons and show 'Sending…' (or the pick), and ignore further taps until the command settles.
- **Related:** BUG-750, GA-096

<a id="ma-180"></a>
#### MA-180 · Minor · Scrolled up in a Gaia chat on the phone, the text you are reading keeps sliding away while a reply streams

- **Where:** `lib/features/gaia/page/gaia_remote_chat.dart:468` (GaiaSteadyList), `lib/features/gaia/companion/gaia_steady_list.dart:115` (steady defaults to false), `lib/features/gaia/companion/gaia_app.dart:4534` (steady: true)
- **Affects:** phone only
- **When:** Start a long reply in a chat, then scroll up a little to read its beginning or the message just above it while it streams.
- **Effect:** Each live update, about once a second, pushes the text you are reading further up the screen. On the desktop it stays where it is.
- **Cause:** The list is reversed, so its offset counts from the bottom and anything growing there moves what is above. GaiaSteadyList corrects for this only with steady: true. The companion passes it; the phone page leaves it at the default false.
- **Caveat:** Read from the code, not run on the device. Scrolled more than about 250 dp past the live reply, that row is no longer laid out and the shift should stop.
- **Second check:** Traced: _RenderSteadySliverList anchors only when steady (or held), the phone passes neither, and the list is reversed, so growth at the newest end moves what is above it. Nothing in the default scroll physics compensates.
- **Suggested fix:** Pass steady: true on the phone page. Check it with the live reply being replaced by the saved message, since the phone's rows for those have no shared key.

<a id="ma-181"></a>
#### MA-181 · Minor · A chat whose desktop crashed or lost power mid-reply shows as Running in the phone's chat list, with Delete turned off, until that desktop comes back

- **Where:** `lib/features/gaia/page/gaia_providers.dart:165` (gaiaRunningChatsProvider), `lib/features/gaia/page/gaia_page.dart:2399` (\_ChatRow spinner), `lib/features/gaia/page/gaia_page.dart:2423` (Delete enabled), `lib/features/gaia/page/gaia_page.dart:599` (project delete)
- **Affects:** phone only
- **When:** Start a reply on the desktop, then crash it, power it off or let it lose its connection. Hours later open Gaia > Chats on the phone.
- **Effect:** The row still spins as Running, its Delete is greyed out, and 'Also delete its chats' for its project says 'Stop the one running first'. The chat page itself shows the chat as not running and offers no Stop, so nothing on the phone explains or clears it except removing that desktop on the Status tab.
- **Cause:** gaiaRunningChatsProvider collects the runs of every beacon document without checking onlineAt. Only a clean quit empties a beacon's runs, so a dead desktop's last heartbeat counts for ever. The chat page filters by onlineAt (gaia_remote_chat.dart:141).
- **Second check:** Traced: gaiaRunningChatsProvider (gaia_providers.dart:165) reads beacon.runs with no onlineAt check, while the chat page filters by onlineAt. BUG-760's note confirms a killed desktop leaves its beacon document as it was. The mark also clears if that desktop's Voyager starts again.
- **Suggested fix:** Count only beacons with onlineAt(now), watching gaiaClockProvider so the state expires by itself.
- **Related:** BUG-760, BUG-751

<a id="ma-182"></a>
#### MA-182 · Minor · After signing out on the phone, it can still show notifications with text from the old account's Gaia replies

- **Where:** `lib/app/account_admission.dart:63` (signOutPausingSync), `lib/features/gaia/remote/gaia_push.dart:66` (setFcmToken), `functions/src/gaia_notify.ts:27`
- **Affects:** phone only
- **When:** From a paired phone start a long run, or leave a chat last driven from the phone draining its queue. Sign out in Settings > Account, and optionally sign in as someone else.
- **Effect:** When the run asks something or finishes, the phone still gets a push with the reply's first line. Signing out should stop the account's content reaching the device.
- **Cause:** The FCM token is written to users/{uid}/gaia_devices/{deviceId} and never removed. Sign-out neither clears the field nor deletes the token, and gaiaNotify sends to every unrevoked device document that has one.
- **Caveat:** Only chats last driven from this phone notify it, so exposure ends when those runs do or the desktop's Voyager restarts.
- **Second check:** Traced: signOutPausingSync only disables the network and signs out; setFcmToken is the only writer of the token on the device; deleteToken appears nowhere; gaiaNotify filters on revokedAt and toDevice only. Limited to runs last driven from this phone.
- **Suggested fix:** Before signing out, clear fcmToken on the device document and call FirebaseMessaging.deleteToken(). Deleting the token alone also covers an offline sign-out.

<a id="ma-183"></a>
#### MA-183 · Minor · With no desktop online the phone composer's tier picker is dead: it always reads Auto, and picking a tier or /deep does nothing

- **Where:** `lib/features/gaia/page/gaia_remote_chat.dart:560` (\_Composer, offline), `lib/features/gaia/page/gaia_remote_chat.dart:566` (onTier: (\_) {}), `lib/features/gaia/page/gaia_remote_chat.dart:252` (\_queueOffline), `lib/features/gaia/page/gaia_remote_chat.dart:740` (\_Palette pick)
- **Affects:** phone only
- **When:** With every desktop offline open an existing chat whose tier is Deep. Tap the tier label and choose Quick, or type / and pick /deep, then send.
- **Effect:** The label says Auto whatever the chat's tier is. The menu closes with no change, and /deep is removed from the text with no effect. The queued prompt later runs on the chat's own tier.
- **Cause:** The offline composer is built with tier: null and an empty onTier, but still draws the picker and offers tiers in the palette. A queued item carries no tier.
- **Second check:** Traced: the offline _Composer gets tier: null and onTier: (_) {} (gaia_remote_chat.dart:560-566), the palette still lists tiers and strips the token, and GaiaQueueItem is written with no tier.
- **Suggested fix:** Hide the tier picker and the palette's tiers while offline, or store the tier with the queued prompt.

<a id="ma-184"></a>
#### MA-184 · Minor · Tapping a recalled memory in a chat opened from Voyager's Search drops you back on the Search page and shows no memory

- **Where:** `lib/features/gaia/page/gaia_remote_chat.dart:990` (GaiaRecallChip onOpen), `lib/features/search/search_page.dart:1049` (result onTap), `lib/features/gaia/page/gaia_page.dart:80` (gaiaRevealMemoryProvider listener)
- **Affects:** phone only
- **When:** Search > /gaia and a word > open a result > expand 'Recalled N memories' > tap a memory.
- **Effect:** The chat closes and you are back at the search results, as if the tap had meant Back. The Gaia page has quietly switched to its Memories tab, which you only find if you open it yourself.
- **Cause:** onOpen sets the reveal provider and pops to the navigator's first route, assuming the chat was opened from the Gaia page. A chat opened from Search is on the Search tab's own navigator, whose first route is the Search page.
- **Second check:** Traced: onOpen pops its own navigator to the first route; Search pushes the chat on its own tab's navigator (search_page.dart:1052), so that route is Search. The Gaia page takes the reveal by listener, or in initState if it was never opened.
- **Suggested fix:** After setting the provider, also go to /gaia, as _openGaiaChat does for a push.

<a id="ma-185"></a>
#### MA-185 · Minor · Unsaved GAIA.md, name or router text on the phone's Gaia Settings tab is lost when you tap another Gaia tab

- **Where:** `lib/features/gaia/page/gaia_page.dart:183` (\_GaiaPageState tab switch), `lib/features/gaia/page/gaia_page.dart:2488` (\_SettingsTabState.\_gaiaMd), `lib/features/gaia/page/gaia_page.dart:2578` (\_NameSectionState.\_name), `lib/features/gaia/page/gaia_page.dart:2931` (\_UtilitySectionState)
- **Affects:** phone only
- **When:** Gaia > Settings, type a paragraph into GAIA.md, tap Memories to check something, and come back to Settings.
- **Effect:** The field shows the old text; everything typed since the last Save is gone without a prompt.
- **Cause:** The page builds only the selected tab, so switching disposes _SettingsTab and its controllers. Nothing keeps dirty text or asks.
- **Caveat:** Same fault as GA-138, which lists only the desktop panel's files; the phone page is separate code.
- **Second check:** Traced: the tab switch builds one tab at a time and _SettingsTabState, _NameSectionState and _UtilitySectionState own their controllers; no dirty check. GA-138 names only the desktop panel's files, so the phone page is a separate site of the same fault.
- **Suggested fix:** Hold dirty text in the page's state, or confirm before leaving the tab. Share the fix with the desktop panel.
- **Related:** GA-138

<a id="ma-186"></a>
#### MA-186 · Minor · The Add command dialog doesn't fit above the phone's keyboard, so its lower part overflows while you type

- **Where:** `lib/features/gaia/page/gaia_page.dart:3220` (\_CommandDialog), `lib/features/gaia/page/gaia_page.dart:2809` (\_AddAgentDialog), `lib/features/gaia/page/gaia_page.dart:2139` (\_MemoryDialog)
- **Affects:** phone only
- **When:** Portrait, default font: Gaia > Settings > Add command, tap Template and type several lines. Landscape: any of the three dialogs with a field focused.
- **Effect:** The 'Send as soon as it is picked' box and the lower lines of the template are cut off or run under Cancel and Save, and can't be scrolled to.
- **Cause:** The AlertDialog's content is a plain Column with no scroll view. On a 361x794 dp screen with a keyboard about 290 dp tall, the dialog has roughly 255 dp for content after its title, padding and actions. Three fields, a 3 to 10 line template and a two-line checkbox need about 300 dp or more.
- **Caveat:** Worked out from the layout, not seen on the phone.
- **Second check:** The content is a bare Column in AlertDialog's Flexible, so it overflows once too tall. With Gboard at the 330 dp used in BUG-402's test, a 794 dp screen leaves about 260 dp for content, against 300 or more for two fields, a 3-line template and a two-line checkbox, and the template grows to 10 lines. Worked out from the layout, not run.
- **Suggested fix:** Wrap the content in a SingleChildScrollView (or set scrollable: true) in all three dialogs.
- **Related:** BUG-638, BUG-785

<a id="ma-187"></a>
#### MA-187 · Minor · In landscape with the keyboard up, typing / in a Gaia chat opens a command list taller than the room left, pushing the message field out of view

- **Where:** `lib/features/gaia/page/gaia_remote_chat.dart:744` (\_Palette maxHeight 220), `lib/features/gaia/page/gaia_remote_chat.dart:689` (\_Composer Column), `lib/features/gaia/page/gaia_remote_chat.dart:465` (body Column)
- **Affects:** phone only
- **When:** Turn the phone to landscape, open a chat, tap the composer and type /.
- **Effect:** The page overflows at the bottom and the field being typed in goes behind the keyboard. The field should stay visible with the list shrinking to fit.
- **Cause:** The palette may take 220 dp whatever the height available, and the composer below it isn't flexible. A 361 dp tall screen less a keyboard of about 200 dp and a 56 dp app bar leaves around 100 dp for list and composer together.
- **Caveat:** Worked out from measured keyboard height (BUG-613) and Material row heights, not seen on the phone.
- **Second check:** With no commands saved, / alone lists the three tiers, about 190 dp of two-line rows. BUG-613 measured the landscape keyboard at about 167 dp, leaving roughly 140 dp under the app bar for list and composer, so the Column must overflow at the bottom. Worked out from the layout, not run.
- **Suggested fix:** Cap the composer area by the height available (LayoutBuilder), shrinking or scrolling the palette first, and lower maxLines when the page is short.
- **Related:** BUG-455, BUG-717

<a id="ma-188"></a>
#### MA-188 · Minor · Allow and Deny on Gaia's cards are 28 dp tall and 8 dp apart on the phone, and a memory's topic × is about 16 dp

- **Where:** `lib/features/gaia/companion/gaia_card_view.dart:222` (Deny), `lib/features/gaia/companion/gaia_card_view.dart:240` (Allow), `lib/features/gaia/companion/gaia_proposal_card.dart:170` (Turn down), `lib/features/gaia/page/gaia_page.dart:2091` (\_TopicChip ×), `lib/features/gaia/page/gaia_remote_chat.dart:1149` (\_ProjectCrumb)
- **Affects:** phone only
- **When:** Answer a permission or proposal card with a thumb, or take a memory out of a topic on the Memories tab.
- **Effect:** Easy to miss or to hit the neighbour. The neighbours are opposites: Allow beside Deny, Save beside Turn down, and on a suggested topic, accept beside dismiss. An Allow can't be taken back.
- **Cause:** The cards reuse the desktop's GaiaButton with size: 28, whose gesture area is exactly its drawn box. The topic × is a 10 dp icon with 3 dp padding.
- **Caveat:** BUG-809's list of what is left under 48 dp doesn't include Gaia's cards.
- **Second check:** GaiaButton is an AnimatedContainer at the given height with no tap-target padding; the buttons are 8 dp apart; _TopicChip's × is a 10 dp icon plus 3 dp padding each side. BUG-809's list doesn't mention them.
- **Suggested fix:** Give these controls a 48 dp hit area on Android with more space between opposites, as BUG-771 did for GlassButton.
- **Related:** BUG-809, BUG-771

<a id="ma-189"></a>
#### MA-189 · Minor · Deleting a queued prompt, a slash command or an agent on the phone happens on one tap, with no undo or confirmation

- **Where:** `lib/features/gaia/page/gaia_queue_tab.dart:152` (Delete), `lib/features/gaia/page/gaia_page.dart:3154` (command Remove), `lib/features/gaia/page/gaia_page.dart:2749` (agent Remove)
- **Affects:** phone and desktop
- **When:** Gaia > Queue or Settings, and tap the bin icon by mistake, for example when reaching for Edit right beside it in the queue.
- **Effect:** The prompt, or a long command template, is gone at once with no Undo toast. Chats and memories on the same page do offer Undo.
- **Cause:** These buttons write the deletion straight to the repository. The chat and memory rows go through softDeleteWithUndo; these don't. Queued prompts are also kept off the Trash list (trash_kinds.dart, listed: false), so there is no other way back.
- **Second check:** Traced at all three sites: direct upsert with no toast or dialog, and gaiaQueue is listed: false in trash_kinds.dart. GAIA_HLD.md lists delete on the Queue tab without calling the missing undo a choice.
- **Suggested fix:** Use softDeleteWithUndo for queued prompts, and an Undo toast that puts the item back in settings for commands and agents.

<a id="ma-190"></a>
#### MA-190 · Minor · Hypothesis · The cloud forecast record never drops old days, so after a year or so of daily use the weather forecast could stop updating

- **Where:** `functions/src/forecast_archive.ts:120` (writeForecastArchive), `functions/src/forecast_archive.ts:69` (mergeForecastArchive)
- **Affects:** phone and desktop
- **When:** Use the forecast daily from one location for a long time.
- **Effect:** Every 3-hour period ever fetched stays in users/{uid}/weather/forecast, though the code means to keep today onward. The record grows without limit; once it passes Firestore's per-document limits the write fails, refreshWeatherForecast throws, and the forecast stops refreshing until the location changes.
- **Likely cause:** mergeForecastArchive leaves out periods before today, but writeForecastArchive saves the result with { merge: true }. That merges the nested periods map key by key, so the keys left out are never deleted.
- **Caveat:** The missing cleanup is certain from the code. When it breaks is an estimate: about 8 periods a day of 6 indexed fields each would reach 40,000 index entries in roughly 14 months. Count the keys in the live document to check.
- **Second check:** The missing cleanup is certain: set(..., {merge: true}) merges the nested periods map per key, so mergeForecastArchive's pruning never reaches the document. The failure is an extrapolation: about 48 leaf fields a day, each indexed twice, reaches 40,000 entries in about 14 months. The live document's key count would settle it. Not in known_bugs.md.
- **Suggested fix:** Write without merge (the call already sets every field), or pass mergeFields so periods is replaced whole.

<a id="ma-191"></a>
#### MA-191 · Minor · Tables in Gaia's replies run off the side of the phone even when their text could wrap to fit

- **Where:** `lib/features/gaia/companion/gaia_markdown.dart:2358` (\_TableColumnWidth.minIntrinsicWidth), `lib/features/gaia/companion/gaia_markdown.dart:2393` (\_RenderTableFit), `lib/features/gaia/companion/gaia_markdown.dart:1862` (sideways scroll)
- **Affects:** phone and desktop
- **When:** On the phone, open a chat whose reply has a table with a sentence in any column.
- **Effect:** A column with long text never gets narrower than 320 dp, and the chat is 329 dp wide. A short label column of 80 dp plus one text column is already 400 dp, and two text columns are over 640, so each row has to be read by scrolling sideways and back.
- **Cause:** The 320 dp floor was sized for the desktop window and is not tied to the room available.
- **Caveat:** The table does scroll sideways, so nothing is lost. The floor is deliberate on desktop.
- **Second check:** minIntrinsicWidth is min(content, 320) per column and _RenderTableFit widens the table to that sum; the phone's room is 361 - 32 = 329 dp. No platform or width branch. Nothing is lost, as it scrolls sideways.
- **Suggested fix:** Cap the floor by the room, for example min(320, room * 0.45), so text columns wrap on a narrow screen.

<a id="ma-192"></a>
#### MA-192 · Minor · The checkboxes in Gaia's task lists are only about 15 dp wide to tap

- **Where:** `lib/features/gaia/companion/gaia_markdown.dart:2177` (\_TaskCircle GestureDetector), `lib/features/gaia/companion/gaia_markdown.dart:2051` (size), `lib/features/gaia/page/gaia_remote_chat.dart:962` (onCheck on the phone)
- **Affects:** phone and desktop
- **When:** On the phone, try to tick an item in a task list in a Gaia reply.
- **Effect:** The tap area is exactly the circle, about 15 dp against the 48 dp guideline. Most taps miss, and tapping the item's text does nothing.
- **Cause:** The GestureDetector wraps the drawn circle with no padding, and its size follows the font size without the text scaler.
- **Second check:** The GestureDetector wraps only the size x size circle (14 x 1.1 = 15.4 dp), and the gap beside it is outside the detector; the phone passes onCheck. Not in BUG-809's list.
- **Suggested fix:** On a touch platform, make the whole item row toggle the task, or give the circle a larger tap area.
- **Related:** BUG-809

<a id="ma-193"></a>
#### MA-193 · Cosmetic · On the phone a pinned memory looks like any other: the pin only shows inside its menu

- **Where:** `lib/features/gaia/page/gaia_page.dart:1850` (\_MemoryRow compact trailing), `lib/features/gaia/page/gaia_page.dart:1894` (wide layout's filled pin)
- **Affects:** phone only
- **When:** Gaia > Memories in portrait, with some memories pinned to every chat.
- **Effect:** No row shows which memories are pinned. You have to open each row's menu and see whether it says Unpin. On wider screens a filled pin marks them.
- **Cause:** The BUG-765 fix moved the row's four icons into one menu on compact widths. The pin icon was also the only sign of the pinned state, and nothing replaced it.
- **Second check:** Traced: on compact width the whole trailing Row, with the filled pin, is replaced by one menu (gaia_page.dart:1850), and nothing else in the row uses memory.pinned.
- **Suggested fix:** Show a small filled pin beside a pinned memory's text or date on compact widths.
- **Related:** BUG-765

<a id="ma-194"></a>
#### MA-194 · Cosmetic · Hypothesis · Numbers in Gaia's numbered lists wrap onto two lines at a large system font size

- **Where:** `lib/features/gaia/companion/gaia_markdown.dart:1749` (markerWidth), `lib/features/gaia/companion/gaia_markdown.dart:1766` (SizedBox around the number)
- **Affects:** phone and desktop
- **When:** Set Android's font size to about 1.5 to 2.0 and open a Gaia reply with a numbered list of ten or more items.
- **Effect:** The number's box keeps its unscaled width while the text grows, so "10." is expected to split over two lines. Single digits probably still fit.
- **Likely cause:** markerWidth is worked out from the style's font size without the text scaler.
- **Caveat:** Worked out from an assumed digit width of 0.6 em. A widget test with the real font at 1.5 and 2.0 would settle it.
- **Second check:** markerWidth does use the unscaled font size while Text scales, and no text-scale cap applies in the chat. By the assumed digit width '10.' wraps from about 1.55x; the single-digit case needs about 1.9x, which Android's non-linear scaling may never reach at 14 sp. Settle with a widget test using the real font, or the phone at font size 1.5 and 2.0.
- **Suggested fix:** Scale it with MediaQuery.textScalerOf(context).scale(fontSize).

<a id="ma-195"></a>
#### MA-195 · Cosmetic · In landscape, a Gaia chat opened from a notification runs its messages under the camera cutout

- **Where:** `lib/features/gaia/page/gaia_remote_chat.dart:470` (list padding), `lib/app/voyager_app.dart:343` (\_openGaiaChat, root navigator)
- **Affects:** phone only
- **When:** Tap a Gaia notification to open its chat, then turn the phone sideways.
- **Effect:** Messages start 16 dp from the screen edge, inside the cutout's strip (or under the side navigation bar with three buttons), so the first letters of lines can be hidden. The message box below is inset correctly.
- **Cause:** The route sits over the shell, so the shell's SafeArea doesn't apply. The composer has its own SafeArea but the transcript has fixed 16 dp padding.
- **Caveat:** A chat opened from the Gaia page is inside the shell and is fine. How much is hidden depends on the cutout; not seen on the device.
- **Second check:** The push goes to the root navigator, the body Column has no horizontal SafeArea and the list has explicit 16 dp padding, while the composer has SafeArea(top: false). Downgraded: a punch-hole covers only a short strip, and scrolling moves the hidden text clear of it. How much is hidden needs a look on the phone.
- **Suggested fix:** Wrap the body in SafeArea(top: false, bottom: false).

### Settings, backup and device transfer

<a id="ma-196"></a>
#### MA-196 · Major · 'Save a copy' of an automatic backup loads the whole ZIP into memory, the crash path Export Backup was moved off

- **Where:** `lib/features/settings/backup_list_dialog.dart:231` (\_BackupListDialogState.\_saveCopy), `lib/features/settings/settings_page.dart:994` (Export Backup, the streamed version), `android/app/src/main/kotlin/com/example/voyager/MainActivity.kt:27` (voyager/save\_document)
- **Affects:** phone only
- **When:** On a phone with a large image library: Settings > Data > Automatic backups > ... > Save a copy…
- **Effect:** The file is read into a Dart byte list and passed through the platform channel, which copies it again. With a large backup the app can run out of memory and close. There is also no 'Saving…' toast while it works.
- **Cause:** _saveCopy still uses readAsBytes plus FilePicker.saveFile(bytes:). Export Backup now streams through the voyager/save_document channel, and its comment says passing bytes 'ran the app out of memory' for a large ZIP. The backup list was not changed with it. Automatic backups hold the same media files as an export.
- **Caveat:** The code path is certain, and the native comment records that the same path ran the app out of memory for an export. The size at which it happens on this phone was not measured.
- **Second check:** Traced: _saveCopy uses readAsBytes and saveFile(bytes:), which file_picker needs on Android; Export was moved to voyager/save_document for this very reason. The manifest has no largeHeap and BUG-816 records a 256 MB Java heap limit on this phone, so a ZIP in the low hundreds of MB would close the app. Major only if the library is that big; small backups save fine.
- **Suggested fix:** Use the voyager/save_document channel here too; the backup already exists as a file, so its path can be passed directly.
- **Related:** BUG-746, BUG-816

<a id="ma-197"></a>
#### MA-197 · Minor · Automatic backup never runs if every visit to the app is shorter than 30 seconds, and nothing says so

- **Where:** `lib/features/settings/services/auto_backup_service.dart:107` (\_startupDelay), `lib/features/settings/services/auto_backup_service.dart:167` (\_schedule), `lib/features/settings/services/auto_backup_service.dart:352` (openedDays), `lib/app/voyager_app.dart:476` (resume and pause calls)
- **Affects:** phone only
- **When:** Use the phone app only in short visits: open, tick a task or jot a note, leave within 30 seconds.
- **Effect:** No backup is made on those days, and the days aren't counted as opened, so the missed-backup status has nothing to report.
- **Cause:** Pausing cancels the timer and every resume starts a new full 30-second wait. The opened-day record is only written inside the run itself.
- **Caveat:** AUTO_BACKUP_HLD.md section 6.1 chooses foreground-only and restarting timers on purpose; it doesn't mention this result. Cloud sync still holds the data.
- **Second check:** Traced: pause cancels both timers, resume restarts the full 30 s, and openedDays is written only inside _runIfDue. pullEnded runs a backup only if one was already waiting. AUTO_BACKUP_HLD.md 6.1 chooses the restart but not this result.
- **Suggested fix:** Record the opened day on resume, and on a resume (not a cold start) with no backup today, run after a short delay instead of 30 seconds.
- **Related:** BUG-777

<a id="ma-198"></a>
#### MA-198 · Minor · Hypothesis · Daily backup check loads every kept backup, photos included, fully into memory

- **Where:** `lib/features/settings/services/data_import_service.dart:534` (extractBackupIsolate), `lib/features/settings/services/data_import_service.dart:640` (verifyBackupFile), `lib/features/settings/services/auto_backup_service.dart:410` (re-verify loop)
- **Affects:** phone and desktop
- **When:** A phone with a large image or photo-series library (hundreds of MB) when the day's automatic backup runs.
- **Effect:** Android may kill the app about 30 seconds after opening, and again on the next open because the day's run never finished.
- **Likely cause:** Verifying reads the whole ZIP, then holds an extra copy of every media file. This repeats for each kept archive, one after another. The code catches OutOfMemoryError, but a kill by Android can't be caught.
- **Caveat:** Not measured. It depends on library size and the phone's free memory; small libraries are fine.
- **Second check:** The code is as described: verifyBackupFile reads the ZIP whole and extractBackupIsolate copies every media member, for each kept archive in turn. Whether Android kills the app depends on library size and free memory, so it needs measuring with a large library.
- **Suggested fix:** Verify by streaming: hash each member from disk without keeping the bytes, and parse only the JSON members.

<a id="ma-199"></a>
#### MA-199 · Minor · The Autocorrect switch in Settings does nothing on a phone with an on-screen keyboard

- **Where:** `lib/features/settings/settings_page.dart:300` (Autocorrect SwitchListTile), `lib/core/spellcheck/autocorrect_session.dart:627` (softKeyboard check)
- **Affects:** phone only
- **When:** Settings > Editing > Autocorrect, on or off, then type a typo such as 'wtih' with Gboard in a journal body.
- **Effect:** The app behaves the same either way. The row promises that it 'Fixes obvious typos' and that 'Backspace right after undoes it', neither of which happens. Turning it off does not stop Gboard correcting words either, so someone trying to stop corrections gets no result.
- **Cause:** Since the BUG-403 fix, the correction step returns early whenever no key event came with the text and the platform is not a desktop one, which is every on-screen keyboard. The user's own flagged-word replacements ignore the switch by design, and the setting is not passed on to the keyboard's own autocorrect flag.
- **Caveat:** It still works with a hardware keyboard attached to the phone. The skip itself is deliberate; only the leftover switch is the problem.
- **Second check:** Traced: _considerCorrection returns when typedChar is null on Android with no flagged-word pair, before autocorrectFor or shiftFixFor, so cascadeEnabled() is never decisive for soft-keyboard text. The skip is BUG-403's deliberate trade-off; the leftover switch is not logged. autocorrectEnabled is synced (firestore_document_mapper.dart:5321), so flipping it on the phone changes only the PC.
- **Suggested fix:** On Android, hide the row as BUG-399 did for the Caps Lock switch, or reword it to say it only applies to a hardware keyboard.
- **Related:** BUG-403, BUG-399

<a id="ma-200"></a>
#### MA-200 · Minor · Hypothesis · Exporting a backup over an existing, larger file can leave the old file's last bytes on the end, giving a ZIP that will not open

- **Where:** `android/app/src/main/kotlin/com/example/voyager/MainActivity.kt:131` (openOutputStream(uri, "w"))
- **Affects:** phone only
- **When:** Settings > Export Backup, pick an existing, larger Voyager backup in the Android save dialog and accept Overwrite.
- **Effect:** The new ZIP is written over the start of the old one and the old tail stays. Voyager says it saved, but the file is damaged. It should hold only the new backup.
- **Likely cause:** Since Android 10, mode "w" no longer implies truncation (ParcelFileDescriptor.parseMode); "wt" does. The result is not checked after writing.
- **Caveat:** Depends on the document provider: some truncate anyway, and some save under a new name instead of overwriting. Settle by exporting over a larger dummy file on the phone and comparing sizes.
- **Second check:** MainActivity opens with "w" and does not check the length. Downgraded: the suggested name carries a millisecond timestamp, so a user must deliberately pick an old backup and accept Overwrite, and that one must be larger. Settle by exporting over a larger dummy file on the phone.
- **Suggested fix:** Open with "wt", and compare the written length with the source.
- **Related:** BUG-746

<a id="ma-201"></a>
#### MA-201 · Minor · Hypothesis · Moving to a new phone with Android's transfer or backup copies Voyager's device identity, so two phones can write journal text under the same operation ids

- **Where:** `android/app/src/main/res/xml/data_extraction_rules.xml:6` (data-extraction-rules), `android/app/src/main/res/xml/backup_rules.xml:3` (full-backup-content), `lib/app/providers.dart:1024` (\_ensureDeviceId), `lib/domain/services/character_op_session.dart:467` (op id)
- **Affects:** phone only
- **When:** Set up a new phone from the old one (or restore from Google backup), keep using both, and type in the same entry on each before they sync.
- **Effect:** Both phones are one device to sync: characters can overwrite each other's in the cloud and be lost, compaction treats the other phone's typing as its own, and Settings, Devices and per-device reminder targeting show a single phone.
- **Likely cause:** The backup rules exclude only files/backups/, so voyager.sqlite is copied, and deviceId is a settings row in it. ensureDeviceId keeps any id it finds. Text operation ids are clientId_clock_position, with the clock continuing from the ops known locally, so two copies generate the same ids. DEV_PROFILE_HLD.md already names a shared deviceId as a problem between instances.
- **Caveat:** No backup or transfer was run, and a store with media over 25 MB may not be backed up to the cloud at all (media/ isn't excluded either); device transfer has no such cap. Check with adb shell bmgr backupnow and a restore, comparing the device id on the Dev page.
- **Second check:** Backup rules exclude only backups/, the database is in app-support files, ensureDeviceId keeps any stored id, and op ids are clientId_clock_position. SECURITY_REVIEW.md accepts the backup for exposure but does not cover the copied id. Downgraded: text is at risk only when both phones stay in use and edit the same entry before syncing. Needs a real transfer or bmgr restore.
- **Suggested fix:** Exclude voyager.sqlite* and the other app files from cloud backup and device transfer (Firestore restores the data), or store an install marker outside the backup and mint a new deviceId when it is missing.

<a id="ma-202"></a>
#### MA-202 · Minor · In landscape with the keyboard up, the Settings dialogs collapse to a title and buttons, so text is typed blind

- **Where:** `lib/features/settings/snippets_dialog.dart:125` (\_SnippetsDialogState.build, compact), `lib/features/settings/dictionary_dialog.dart:374` (\_DictionaryDialogState.build, compact), `lib/features/settings/custom_quotes_dialog.dart:155` (\_CustomQuotesDialogState.build), `lib/features/settings/account_section.dart:112` (\_ChangePasswordDialogState.build), `lib/features/settings/settings_page.dart:2228` (\_JobProfileDialogState.build), `lib/features/settings/settings_page.dart:2325` (\_LeetCodeUsernameDialogState.build), `lib/features/settings/job_experience_snippets_dialog.dart:351` (\_ExperienceEditorDialogState.build)
- **Affects:** phone only
- **When:** Hold the phone in landscape. Settings > Editing > Text snippets > Add snippet (or Dictionary, Custom quotes, Change password, Job application profile, LeetCode username, Add experience) and tap a field.
- **Effect:** About 160 dp remain above the keyboard and the dialog's margins, title and buttons take nearly all of it, so the field being typed in has no visible height and the columns overflow. The field should stay in view, as it does in Search, New tracker and Resolve conflict.
- **Cause:** These are plain AlertDialogs with a pinned title and actions. The scrolling content added for BUG-402/406 only applies when isCompactWidth is true, and a landscape phone (about 800 dp) is not compact; the other five never scroll at all. The short-window treatment from BUG-613/638/785 was not carried to Settings.
- **Caveat:** Worked out from the layout and from the identical logged cases; not seen on the device for these dialogs.
- **Second check:** Every listed dialog is an AlertDialog with a pinned title and actions; BUG-402/406 scrolling depends on isCompactWidth, false at 794 dp. BUG-613, 638 and 785 saw the same shape collapse on this phone, with the keyboard taking about 167 of 361 dp. No shared dialog fix covers these.
- **Suggested fix:** Use the same cramped-dialog frame as BUG-613/638: apply the keyboard inset at once, drop the title in a short window, and end the scrolling content with the buttons. Key it on height, not on width.
- **Related:** BUG-402, BUG-406, BUG-613, BUG-638, BUG-785

<a id="ma-203"></a>
#### MA-203 · Minor · In landscape, the Startup page and Experience snippets dialogs run past their bottom edge even without a keyboard

- **Where:** `lib/features/settings/settings_page.dart:1492` (\_showStartupPageDialog), `lib/features/settings/job_experience_snippets_dialog.dart:154` (\_ExperienceSnippetsDialog.build)
- **Affects:** phone only
- **When:** In landscape: Settings > Appearance > Startup page > Custom page... Or Settings > Pages > Experience snippets with three or more entries.
- **Effect:** The content overflows: the page dropdown, or the Add experience button, is cut off below the visible area and cannot be scrolled to.
- **Cause:** A 361 dp tall window leaves roughly 165 dp for dialog content. The startup dialog is an unscrollable Column of three 56 dp radio rows plus a 64 dp dropdown. The experience dialog puts its list in a ConstrainedBox(maxHeight: 360) that is not Flexible, so the list never gives up height.
- **Caveat:** The heights are estimates from Material defaults; a landscape screenshot would confirm the exact overflow.
- **Second check:** The Startup dialog's content is a bare Column (three 56 dp radio rows alone are about 168 dp, against roughly 157 dp of room), and the experience list's ConstrainedBox isn't Flexible. Worked out from the layout, not run.
- **Suggested fix:** Make the startup dialog scrollable, and wrap the experience list in Flexible as custom_quotes_dialog.dart does.
- **Related:** BUG-402

<a id="ma-204"></a>
#### MA-204 · Minor · Pressing Back during a backup restore removes the guard that blocks input, and anything typed then is lost

- **Where:** `lib/features/settings/backup_list_dialog.dart:85` (confirmAndRestoreBackup), `lib/features/settings/backup_list_dialog.dart:158` (\_RestoringBarrier)
- **Affects:** phone only
- **When:** Settings > Data > Import Backup (or restore from Automatic backups). While the toast says 'Saving a snapshot, then restoring…', press Back, open Journal and type.
- **Effect:** Back silently closes the invisible barrier and the app becomes usable mid-restore. Text typed after the snapshot is in neither the snapshot nor the restored data: the pages are remounted at the end and the old editors' saves are refused as stale. Input should stay blocked until the restore ends.
- **Cause:** The barrier is a dialog route with barrierDismissible: false, which stops taps but not the system Back button. _RestoringBarrier has no PopScope, although the comment above it says nothing can be typed while the restore runs. restoreGeneration then bumps and RestoreFence.isStale drops pending saves.
- **Caveat:** The window is short for a small backup and longer for one with many images. A save that lands before the restore's transaction may survive, or be overwritten by the restored row.
- **Second check:** Traced: _RestoringBarrier is a plain dialog route with no PopScope, so Back pops it, and its later self-pop is guarded by `mounted`, so nothing else notices. PendingFlushRegistry skips flushes while restoring, and Journal, Dreams and To-Do drop saves once restoreGeneration moves.
- **Suggested fix:** Wrap _RestoringBarrier in PopScope(canPop: false), and close it with an explicit pop when the restore is done.
- **Related:** BUG-780

<a id="ma-205"></a>
#### MA-205 · Minor · Settings dialogs save the settings as they were when opened, undoing changes that synced in meanwhile

- **Where:** `lib/features/settings/settings_page.dart:1390` (\_showReorderNavDialog), `lib/features/settings/settings_page.dart:1551` (\_showStartupPageDialog), `lib/features/settings/settings_page.dart:1434` (\_showJobProfileDialog), `lib/features/settings/settings_page.dart:1462` (\_showLeetCodeUsernameDialog), `lib/features/settings/settings_page.dart:1199` (\_pickCalendarKey), `lib/features/settings/settings_page.dart:1281` (\_pickGradeKey), `lib/features/settings/settings_page.dart:568` (birth date), `lib/app/providers.dart:1110` (SettingsNotifier.saveSettings)
- **Affects:** phone and desktop
- **When:** Open Navigation pages (or another of these dialogs) on the phone. While it is open, change a different setting on the desktop, such as the theme. Then tap Save on the phone.
- **Effect:** The desktop's change is reverted on both devices, because the old value is saved and stamped as the newest. A weather refresh or location change that landed while the dialog was open is rolled back locally too.
- **Cause:** Each dialog calls settings.copyWith(...) on the object captured when it opened, and saveSettings writes the whole row. restampSettings compares that object with the current row, so every field that changed in between counts as a fresh local edit and is uploaded. Only the snippet lists and the inbox orders are protected.
- **Caveat:** Needs a change to arrive during the seconds a dialog is open.
- **Second check:** Traced: the dialogs keep the opening `settings` object; _writeSettings compares it with the current row and restampSettings stamps every field that differs as a new local edit. SettingsNotifier protects only the snippet lists, inbox orders and two expanded flags.
- **Suggested fix:** Build the change from the current settingsProvider value at save time, as job_experience_snippets_dialog.dart's _write does.
- **Related:** BUG-233

<a id="ma-206"></a>
#### MA-206 · Minor · Swiping up from a colour swatch reorders the palette instead of scrolling the Appearance tab

- **Where:** `lib/features/settings/settings_color_palette_section.dart:299` (Draggable in build), `lib/features/settings/settings_color_palette_section.dart:159` (\_drop)
- **Affects:** phone only
- **When:** Settings > Appearance. Start a scroll swipe with your finger on any palette swatch.
- **Effect:** The page does not scroll. The swatch lifts, and letting go over the palette saves a new order that syncs to other devices, with no undo. The palette spans the page's width over many rows, so ordinary scrolling hits it easily.
- **Cause:** The chips are immediate Draggables, so the drag claims the touch as soon as it moves. BUG-393 made the Navigation pages list start a drag on long press for this reason; its notes mention the palette having the same fault and leave it unfixed, with no entry of its own.
- **Caveat:** The BUG-393 notes already saw the page not scrolling, with no entry of its own; the accidental reorder isn't mentioned there.
- **Second check:** The chips are plain Draggable<int>s, whose recognizer sits inside the scroll view's and wins. The BUG-393 note saw that a swipe from a swatch doesn't scroll the page and left it 'not part of this bug, not fixed'; that it also saves a new palette order is new.
- **Suggested fix:** On touch, drag from a long press, and move 'Replace everywhere…' to a tap menu or button, since long press already opens that menu.
- **Related:** BUG-393, BUG-774

<a id="ma-207"></a>
#### MA-207 · Minor · Image storage's delete buttons are 22 dp wide on 52 dp thumbnails, so a tap meant to open an image often asks to delete it

- **Where:** `lib/features/settings/media_storage_dialog.dart:192` (crossAxisCount: 4), `lib/features/settings/media_storage_dialog.dart:290` (\_GridTile trash button)
- **Affects:** phone only
- **When:** Settings > Data > Image storage in portrait, then tap a thumbnail to view it.
- **Effect:** Four columns in a dialog about 233 dp wide make each thumbnail about 52 dp. The bin covers its top right corner and is well under the 48 dp touch target, so it is easy to hit by mistake and hard to hit on purpose. A confirm dialog follows, so nothing is deleted at once.
- **Cause:** The grid's column count and the dialog's 40 dp side margins are fixed for desktop. The bin is a 14 dp icon with 4 dp of padding.
- **Second check:** The arithmetic holds: 361 - 80 - 48 = 233 dp of content, four columns with 8 dp gaps give 52 dp tiles; the bin is 14 + 2x4 = 22 dp. A confirm follows a tap on the bin.
- **Suggested fix:** Use a maximum tile size (about 100 dp) and a narrower margin at compact width, with a larger bin target.
- **Related:** BUG-770

<a id="ma-208"></a>
#### MA-208 · Minor · Back throws away a half-written experience description without asking

- **Where:** `lib/features/settings/job_experience_snippets_dialog.dart:295` (showJobExperienceEditor), `lib/features/settings/job_experience_snippets_dialog.dart:351` (\_ExperienceEditorDialogState.build)
- **Affects:** phone only
- **When:** Settings > Pages > Experience snippets > Add experience. Type or paste a description, then press Back twice (the first press hides the keyboard).
- **Effect:** The editor closes and the text is gone, with no confirmation and no draft.
- **Cause:** The dialog sets barrierDismissible: false because a stray click 'would otherwise throw away a pasted description with no way back', but there is no PopScope, so the system Back button still does exactly that.
- **Second check:** Traced: no PopScope and no draft; its own comment says a stray click must not throw the text away. The same applies when editing an existing experience.
- **Suggested fix:** Add a PopScope that asks before discarding when the fields have changed.
- **Related:** BUG-186

<a id="ma-209"></a>
#### MA-209 · Minor · Hypothesis · Dragging the petal or rest-length sliders saves the settings and rebuilds the app's pages on every step

- **Where:** `lib/features/settings/settings_page.dart:1947` (\_PetalSettings sliders), `lib/features/settings/settings_page.dart:790` (Rest length slider), `lib/app/providers.dart:1110` (SettingsNotifier.saveSettings)
- **Affects:** phone and desktop
- **When:** Light theme: Settings > Appearance, drag Fall speed or Wind frequency. Or Settings > Pages, drag Rest length.
- **Effect:** Each pointer move publishes new settings to every mounted page and does a database read and full-row write, so the drag is likely to stutter on a phone.
- **Likely cause:** onChanged calls saveSettings directly. The comment on saveSettings says every page in the shell watches the provider and stays mounted. The dark theme's sliders avoid this: they update a local notifier and save once after 250 ms.
- **Caveat:** Not measured. A frame-time capture during a drag would settle it. Cloud uploads go through a scheduler, so they are not one per step.
- **Second check:** onChanged saves on every value change and saveSettings publishes to every watcher, then reads and rewrites the row. Fall speed, Wind frequency and Wind burst strength are continuous; Max petals and Rest length have fixed steps, so they save far less often. Whether it stutters needs a profile-build drag.
- **Suggested fix:** Keep the value in local state while dragging and save in onChangeEnd, or debounce as the geometric sliders do.

<a id="ma-210"></a>
#### MA-210 · Minor · Hypothesis · Copying a long Dev log on the phone probably does nothing, with no message

- **Where:** `lib/features/dev/dev_error_log_tile.dart:34` (Copy error log to clipboard), `lib/core/dev/error_logger.dart:10` (\_maxLogBytes)
- **Affects:** phone only
- **When:** Dev > Copy error log to clipboard once the log is past roughly 500,000 characters.
- **Effect:** Nothing happens: the clipboard keeps its old content and no message appears. This is the main way to get the log off a phone.
- **Likely cause:** The whole log, up to 8 MB, goes to Clipboard.setData. Android limits such a transaction to about 1 MB and is expected to throw; Flutter passes that to Dart as a PlatformException, and the handler has no catch, so the code that shows the message never runs.
- **Caveat:** Copy a log of more than 1 MB on the phone to check that Android rejects it. The sync compare and journal logs share the pattern.
- **Second check:** The stated effect is wrong. In the engine source setPrimaryClip isn't caught, and MethodChannel.java:285 turns the RuntimeException into an error envelope, which reaches Dart as a PlatformException (OptionalMethodChannel only forgives a missing plugin). So the 'Copied N characters' line isn't reached. Whether Android rejects the size still needs a run.
- **Suggested fix:** On Android, save or share the log as a file, or copy only the last part and say so. Catch the failure and show it.

<a id="ma-211"></a>
#### MA-211 · Cosmetic · Weekday pickers for repeats and reminders always start on Monday, even when the week is set to start on Sunday

- **Where:** `lib/core/widgets/repeat_selector_popover.dart:511` (\_WeekdayChips), `lib/features/notifications/scheduled_reminders_section.dart:1148`, `lib/features/photo_series/photo_series_dialogs.dart:147`
- **Affects:** phone and desktop
- **When:** Turn off 'Week starts on Monday', then open a repeat's weekday chips, a scheduled reminder's days, or a photo series' reminder day.
- **Effect:** Days run M to S while calendars and date pickers run S to S. The repeat chips show single letters, so the first and last chips are easy to misread.
- **Cause:** The three loops run from Monday to Sunday and never read weekStartsOnMonday.
- **Caveat:** The day chosen is still saved correctly.
- **Second check:** All three loops run Monday to Sunday and none of the files reads weekStartsOnMonday, while the date picker, calendars and the workout page (_weekOrder, workout_page.dart:725) do. No HLD calls for a fixed Monday order in these pickers. The full reminder and photo-series pills show day names; only the repeat chips use single letters.
- **Suggested fix:** Order the days from the week-start setting, as the date picker does.

<a id="ma-212"></a>
#### MA-212 · Cosmetic · The Custom quotes, Automatic backups and Image storage dialogs have an empty band above their first row on the phone

- **Where:** `lib/features/settings/custom_quotes_dialog.dart:274` (ListView.builder), `lib/features/settings/backup_list_dialog.dart:304` (ListView), `lib/features/settings/media_storage_dialog.dart:189` (GridView.builder)
- **Affects:** phone only
- **When:** On the phone, open Settings > Pages > Custom quotes with at least one quote, or Settings > Data > Automatic backups or Image storage.
- **Effect:** A blank gap as tall as the status bar sits above the first row, and one as tall as the gesture bar below the last. In Custom quotes this eats much of the short list left above the keyboard.
- **Cause:** A ListView or GridView with no padding takes the system insets from MediaQuery, and showVoyagerDialog adds no SafeArea. Snippets, Dictionary, Trash and the bucket list were fixed with padding: EdgeInsets.zero; these three were missed.
- **Second check:** All three open through showVoyagerDialog, which uses showGeneralDialog with no SafeArea, and Dialog removes only view insets, so the lists take MediaQuery.padding. BUG-663 saw the same band on the phone.
- **Suggested fix:** Pass padding: EdgeInsets.zero to all three.
- **Related:** BUG-402, BUG-406, BUG-663, BUG-770

<a id="ma-213"></a>
#### MA-213 · Cosmetic · Settings on the phone offers keyboard shortcuts that can't be set there: calendar period keys and the four Study grade keys

- **Where:** `lib/features/settings/settings_page.dart:334` (Calendar: previous period), `lib/features/settings/settings_page.dart:347` (Calendar: next period), `lib/features/settings/settings_page.dart:665` (Grade: Fail, and the three tiles after it), `lib/features/settings/key_binding_dialog.dart:65` (\_KeyBindingDialogState.build)
- **Affects:** phone only
- **When:** Settings > Editing > Calendar: previous period, or Settings > Pages > Grade: Fail, on a phone with no hardware keyboard.
- **Effect:** A dialog says 'Press a new letter key, or Esc to cancel', but no keyboard appears and nothing can be entered. The only way out is Cancel or Back.
- **Cause:** The tiles have no platform check, unlike the global hotkeys and the Caps Lock indicator (BUG-399). The dialog listens to HardwareKeyboard only and has no text field.
- **Caveat:** They do work with a Bluetooth keyboard.
- **Second check:** Traced: no platform check on these tiles; the dialog listens only to HardwareKeyboard and has no text field.
- **Suggested fix:** Hide these tiles on Android unless a hardware keyboard is attached, or say they need one.
- **Related:** BUG-399, BUG-212, BUG-159

<a id="ma-214"></a>
#### MA-214 · Cosmetic · Text on the phone still tells people to right-click, click and press Esc

- **Where:** `lib/features/settings/settings_color_palette_section.dart:280` (build), `lib/features/settings/settings_page.dart:277` (Vim keybindings), `lib/features/rankings/rankings_location_dialog.dart:791` (map hint), `lib/features/notifications/notification_inbox_popover.dart:1502` (note tooltip, read by TalkBack), `lib/features/settings/job_experience_snippets_dialog.dart:148`
- **Affects:** phone only
- **When:** Read the Color palette help text in Appearance, the Vim keybindings subtitle in Editing, or the map hint in the rankings location dialog; or use TalkBack on an Inbox note.
- **Effect:** The palette says 'right-click one to replace every use of it', but on a phone the action is a long press, which nothing mentions, so 'Replace everywhere…' is effectively hidden. Vim says 'Press Esc', a key the phone keyboard lacks.
- **Cause:** The strings are fixed, with no touch wording. BUG-395's notes mention the palette line, but it was never changed.
- **Second check:** The strings are fixed. The palette line was noted in passing under BUG-395 and not changed. 'In one click' is ordinary English and can be dropped. [MA-214](#ma-214) is the same fault at two more sites, folded in here.
- **Suggested fix:** Say 'long-press' on Android, and note that Vim needs a hardware keyboard.
- **Related:** BUG-395, BUG-410

### Shell, navigation and weather

<a id="ma-215"></a>
#### MA-215 · Minor · A new weather location goes back to the old one if the first weather fetch fails

- **Where:** `lib/domain/services/weather_service.dart:58` (\_refresh), `lib/domain/services/weather_service.dart:111` (saveLocation), `lib/domain/services/weather_service.dart:413` (\_persistCache)
- **Affects:** phone and desktop
- **When:** In Settings, save a new weather location when the city lookup works but the weather request after it fails (signal drops, service error), or while another device holds the 2-minute weather lock.
- **Effect:** The phone's saved location returns to the old city and later refreshes keep using it. When the fetch fails the tile shows an error, but not that the location was put back; when another device holds the lock it shows no error at all, and the forecast is then fetched for the old city too. The settings document has the new city, so another device may show it instead.
- **Cause:** saveLocation clears the cached weather, so _refresh treats the account's stored weather for the old city as newer and _persistCache writes that snapshot's label and coordinates over the location just saved. Only a successful fetch puts the new one back. The remote copy isn't re-applied because its weatherLocationUpdatedAt equals the local one.
- **Caveat:** Traced in code, not run. A successful fetch hides it.
- **Second check:** saveLocation clears the icon, so _snapshotFromSettings is null, any stored remote weather is "newer", and _persistCache writes its lat, lon and label over the new place. If the fetch then throws, nothing restores it.
- **Suggested fix:** Never let _persistCache write weatherLat, weatherLon or the label. Ignore a remote snapshot whose coordinates differ from the saved location.
- **Related:** BUG-244, BUG-775

<a id="ma-216"></a>
#### MA-216 · Minor · In landscape, the navigation rail shows fewer than two pages at a time

- **Where:** `lib/features/shell/app_shell.dart:387` (rail height), `lib/features/shell/app_shell.dart:391` (\_RailDestinationList between fixed shoulders), `lib/features/shell/app_shell.dart:435` (\_railMinHeight)
- **Affects:** phone and desktop
- **When:** Turn the phone sideways and try to switch to another page.
- **Effect:** About 290 dp of rail is left after the system bars and padding. The clock and weather above and the inbox bell below, with their gaps, take about 190 of it, so the list gets around 100 dp: one page button of about 60 dp and part of the next, out of about 15. Reaching a page means scrolling that small gap several times.
- **Cause:** The rail's top and bottom blocks are fixed, and only the list between them gives way. BUG-385's 260 dp floor stops the overflow but not the squeeze.
- **Caveat:** Heights are computed from the code, not measured. The page list still scrolls and fades at its ends.
- **Second check:** 361 dp less the system bars and 16 dp padding leaves about 290-300, and the code's own comment puts the shoulders at ~195, so the list gets about 100 dp for buttons 60 dp apart. The 260 dp floor doesn't apply at that height. The selected page is scrolled into view, and nothing else widens the list.
- **Suggested fix:** On a short window let the whole rail scroll at its natural height, or drop the clock and weather block.
- **Related:** BUG-385, BUG-622

<a id="ma-217"></a>
#### MA-217 · Minor · After the phone has slept, the clock and "today" can stay on the old time or day for up to a minute

- **Where:** `lib/features/shell/app_shell.dart:926` (\_ClockTextState.\_scheduleTick), `lib/main.dart:232` (\_minuteTickTimer), `lib/main.dart:244` (didChangeAppLifecycleState), `lib/app/providers.dart:2408` (todayProvider)
- **Affects:** phone only
- **When:** Leave Voyager in the background overnight with its process alive, then open it in the morning.
- **Effect:** The top strip shows last night's time, and everything built on todayProvider still treats yesterday as today, for up to about 60 seconds. A value logged from a "today" control in that time can go to yesterday.
- **Cause:** Both are plain Dart timers with no refresh on resume. didChangeAppLifecycleState drains the outbox and registers the device but doesn't bump minuteTickProvider. The timers' monotonic clock doesn't advance in deep sleep, so the remaining part of the minute still has to run after waking.
- **Caveat:** Traced from code, not timed on the phone. The delay varies from 0 to 60 s. BUG-636 fixed rows that never moved to the new day; this is the delay before the new day is noticed.
- **Second check:** Both refreshes are plain Dart timers, and didChangeAppLifecycleState (main.dart:244) bumps neither. The todayProvider comment accepts catching up on the next tick, so this is only the delay of up to a minute after waking; that it reaches a full minute rests on timers not advancing in deep sleep, not timed on the phone.
- **Suggested fix:** On resumed, bump minuteTickProvider and have the clock re-read the time and reschedule.
- **Related:** BUG-636, BUG-007

<a id="ma-218"></a>
#### MA-218 · Minor · When the forecast can't be fetched, the weather sheet shows a blank error box instead of its message and Retry button

- **Where:** `lib/features/shell/weather_forecast_sheet.dart:74` (\_ForecastContent.build), `lib/features/shell/weather_forecast_sheet.dart:100` (\_forecastErrorMessage), `lib/app/providers.dart:925` (weatherForecastProvider)
- **Affects:** phone and desktop
- **When:** With a location set and the stored forecast out of date, open Voyager on a flaky connection so the forecast call fails after the fetch lock was taken. Then tap the weather in the top strip.
- **Effect:** The sheet body is Flutter's error widget: a grey box in a release build. There is no message and no Retry.
- **Cause:** build reads forecastAsync.value before calling when(). In Riverpod 2.6.1, AsyncError.value rethrows the error when there is no earlier value, so build throws and the error branch is never reached.
- **Caveat:** Being fully offline takes a different path (next finding). Not run.
- **Second check:** riverpod 2.6.1 common.dart:493-497: AsyncError.value throws when hasValue is false; .settled passes the error through; and lib sets no ErrorWidget.builder. If a forecast had loaded earlier in the session the previous value is kept and the sheet works.
- **Suggested fix:** Use valueOrNull. Then give _forecastErrorMessage plain wording, since it would print the raw exception, and fall back to the cached forecast.
- **Related:** BUG-775

<a id="ma-219"></a>
#### MA-219 · Minor · Offline, the weather sheet can ask the user to set a location they have already set

- **Where:** `lib/features/shell/weather_forecast_sheet.dart:93` (\_ForecastContent.build), `lib/domain/services/weather_service.dart:292` (forecast fetch, claim lost), `lib/data/remote/firestore_sync_repository.dart:548` (claimWeatherFetchLock)
- **Affects:** phone and desktop
- **When:** Set a location, have no forecast stored on this device yet, go offline (or let another device hold the fetch lock), and tap the weather.
- **Effect:** The sheet shows "Weather isn't set up" although a location is set, which sends the user to Settings for nothing.
- **Cause:** claimWeatherFetchLock catches being offline and returns false. The service then returns null when nothing is cached, and the sheet treats every null as "no location".
- **Caveat:** Hypothesis: with an old cached forecast and no network, the sheet may also spin until the Firestore transaction gives up (default timeout 30 s) before it shows the cached one. Not timed.
- **Second check:** claimWeatherFetchLock catches everything and returns false, _fetchForecast then returns null with nothing cached, and the sheet maps every null to _NoLocationPrompt.
- **Suggested fix:** Show the prompt only when settings have no weather location; otherwise say the forecast couldn't be loaded and offer Retry.

<a id="ma-220"></a>
#### MA-220 · Minor · In landscape the forecast sheet leaves almost no height for the chart

- **Where:** `lib/features/shell/weather_forecast_sheet.dart:314` (header, daily cards and chart column)
- **Affects:** phone only
- **When:** Turn the phone sideways (794x361 dp) and open the weather sheet.
- **Effect:** The header, daily cards and gaps take about 224 dp of roughly 280, which leaves about 50-60 dp for the legend, the plot and the hour axis. The curve is a few dp tall, and nothing scrolls. A larger system font leaves even less.
- **Cause:** The column gives its fixed rows (48 dp header, 116 dp cards, gaps) their full size and the chart only what is left in an Expanded, with no minimum height or landscape layout.
- **Caveat:** Worked out from the sizes in code, not measured on the phone. BUG-396's fix covered portrait.
- **Second check:** Fixed rows add up to 48+16+~20+8+116+16 = 224 dp, and the sheet adds about 48 dp of padding and handle, with the chart in a bare Expanded and nothing scrolling. Sizes are from code, not measured.
- **Suggested fix:** Give the chart a minimum height inside a scroll view, or put the cards beside the chart when the height is short.
- **Related:** BUG-396

<a id="ma-221"></a>
#### MA-221 · Cosmetic · Rotating the phone makes a visible bottom message (SnackBar) disappear

- **Where:** `lib/core/layout/compact_text_scaler.dart:43` (CompactTextScale.build), `lib/features/gaia/page/gaia_remote_chat.dart:198` (\_send)
- **Affects:** phone only
- **When:** Cause a message that still uses a SnackBar, such as Gaia's "Couldn't send", and rotate the phone while it shows.
- **Effect:** The message vanishes at once. Everything between the text scaler and the Navigator is also rebuilt from scratch, so the reminder stickies and the background restart.
- **Cause:** build returns the bare child on a wide window and wraps it in MediaQuery on a compact one. Crossing 600 dp changes the widget type at that spot, so Flutter remounts the subtree, including the ScaffoldMessenger. The Navigator survives through its GlobalKey, so pages and Voyager's own toasts are kept.
- **Caveat:** No SnackBar in lib has an action, so no Undo is lost. Not run.
- **Second check:** CompactTextScale returns child or MediaQuery(child), and RecordingScaffoldMessenger has no key, so crossing 600 dp remounts the subtree.
- **Suggested fix:** Always return the MediaQuery and change only its data.

### Text entry and the soft keyboard

<a id="ma-222"></a>
#### MA-222 · Minor · New text snippets do not expand on a phone by default, because the expand key is Tab and phone keyboards have none

- **Where:** `lib/domain/models/settings_models.dart:75` (snippetExpandKey default), `lib/core/snippets/snippet_session.dart:493` (soft Space handled only when the expand key is Space), `lib/features/settings/snippets_dialog.dart:126` (Tab / Space choice), `lib/features/settings/snippets_dialog.dart:218` (dialog explanation), `lib/core/sync/firestore_document_mapper.dart:5326` (choice is synced)
- **Affects:** phone only
- **When:** On the phone, add a snippet and leave 'Expand automatically' off, which is the default. Type its trigger and a space with Gboard.
- **Effect:** Nothing expands. The dialog says 'Type a trigger in any text box and it expands' and never mentions that Tab cannot be pressed here. Switching the expand key to Space fixes the phone but also changes the PC, because the choice is synced.
- **Cause:** BUG-401 made Space work from an on-screen keyboard, but only when the expand key is Space. The default stayed Tab on every platform.
- **Caveat:** Snippets set to expand automatically work, and so does a hardware Tab. The Tab / Space choice is in the same dialog, so the workaround is discoverable, but it is synced to the PC.
- **Second check:** Traced: _handleEditingChanged expands a manual trigger from typed text only when the expand key is Space, and the default is Tab. This is the part BUG-401's fix left out (its tests assert no expansion with Tab). The dialog does show an Expand key picker with Tab / Space, so there is a workaround a user can find.
- **Suggested fix:** Let a typed Space expand manual snippets on Android whatever the expand key is, or keep the expand key per device with Space as the Android default. At the least, say so in the dialog.
- **Related:** BUG-401

<a id="ma-223"></a>
#### MA-223 · Minor · Change-password fields offer "Add to dictionary" and spelling suggestions on the typed password

- **Where:** `lib/features/settings/account_section.dart:119` (\_ChangePasswordDialogState.build, Current password), `lib/features/settings/account_section.dart:128` (New password), `lib/features/settings/account_section.dart:136` (Confirm new password), `lib/core/widgets/labeled_text_field.dart:319` (contextMenuBuilder), `lib/core/widgets/spell_check_field_support.dart:389` (\_buildContextMenuBuilder), `lib/core/widgets/text_field_context_menu.dart:157` (\_addToDictionary)
- **Affects:** phone and desktop
- **When:** Settings > Account > Change password, type a password whose last run is letters only and not a dictionary word, then long-press or double-tap the field.
- **Effect:** The toolbar adds spelling suggestions derived from the hidden password, plus "Add to dictionary". A tap on that stores the password word in the custom dictionary, which is synced and listed in Settings in clear text; a tap on a suggestion silently changes the hidden text.
- **Cause:** Only the two login fields were given standardContextMenu for BUG-389. The menu builder reads the real text and never looks at obscureText.
- **Caveat:** Tokens with digits are skipped by the spellchecker, so many strong passwords never show it. Needs a deliberate tap to store. The obscured LabeledTextField at lib/features/dev/dev_weather_api_tile.dart:73 (developer settings) is built the same way.
- **Second check:** LabeledTextField uses the word menu unless standardContextMenu is set, and only login_page.dart sets it. The builder calls misspellingAtCursor on the real text with no obscureText check. "Add snippet" is not offered, since vimSuitsField excludes obscured fields. Tokens holding a digit are skipped (word_token.dart).
- **Suggested fix:** Use the platform menu for every obscured field inside LabeledTextField (obscureText || standardContextMenu), so no caller has to remember the flag.
- **Related:** BUG-389

<a id="ma-224"></a>
#### MA-224 · Minor · Secure note and vault photo-note fields still offer "Add to dictionary", which writes a word of the secret in plaintext

- **Where:** `lib/core/widgets/spell_check_field_support.dart:389` (\_buildContextMenuBuilder), `lib/core/widgets/voyager_text_field.dart:339` (contextMenuBuilder), `lib/features/notifications/notification_inbox_popover.dart:960` (secure note composer), `lib/features/notifications/notification_inbox_popover.dart:1445` (\_PinnedNoteRowState.build, secure row edit), `lib/features/photo_series/photo_series_dialogs.dart:496`, `lib/features/photo_series/photo_check_in_dialog.dart:870`, `lib/core/widgets/text_field_context_menu.dart:239` (Add to dictionary item)
- **Affects:** phone and desktop
- **When:** With Secure Notes unlocked, type or edit a note containing a name or made-up word, long-press that word, tap "Add to dictionary".
- **Effect:** The word leaves the encrypted note and is stored unencrypted in the synced custom dictionary, visible in Settings after the vault locks. Suggestions show although spellcheck is meant to be off in these fields.
- **Cause:** spellcheckAllowed: false only gates "Flag as misspelling" and "Stop flagging". The misspellingAtCursor lookup and the Add to dictionary item run regardless.
- **Caveat:** Needs a deliberate tap. Ordinary single-line fields also pass spellcheckAllowed false, and there the lookup looks intended.
- **Second check:** sensitive reaches the builder only as spellcheckAllowed false, which gates the flag items alone; hydrated and the Add to dictionary item are ungated. SECURE_NOTES_HLD.md does not exempt this. FLAGGED_WORDS.md section 8 keeps the item for ordinary single-line fields, not for secrets.
- **Suggested fix:** Skip the misspelling lookup when the field is sensitive. Add a separate sensitive flag rather than reusing spellcheckAllowed if ordinary non-spellchecked fields should keep the suggestions.
- **Related:** BUG-389

<a id="ma-225"></a>
#### MA-225 · Minor · Finance Store/Source suggestions stay open after Back lowers the keyboard (BUG-706 fixed only in the Jobs company field)

- **Where:** `lib/features/finance/finance_origin_field.dart:111` (\_handleFocusChanged), `lib/features/finance/finance_origin_field.dart:141` (\_showOverlay), `lib/features/jobs/jobs_company_field.dart:275` (\_followKeyboard, the fix that was not copied), `lib/features/finance/finance_origin_field.dart:228` (build)
- **Affects:** phone only
- **When:** Finance > add a transaction with earlier stores in the ledger, tap Store so the list opens, press Back once to lower the keyboard.
- **Effect:** The field keeps focus, so the list stays up over Note, Tags and Date until another field is tapped or a suggestion is chosen.
- **Cause:** The overlay closes only on focus loss, a selection, Escape or no matches. Lowering the Android keyboard causes none of these.
- **Caveat:** Traced from code, not run on a phone. The # tag popup and the rankings tag field were not confirmed to have the same problem.
- **Second check:** FinanceOriginField closes the list only on focus loss, pick, Escape, label change or no matches; nothing follows viewInsets. BUG-706 was observed on the phone for the same construction, so Back keeping focus is established. Used in the transaction and subscription sheets.
- **Suggested fix:** Follow viewInsets here as JobsCompanyField does, ideally through one shared helper.
- **Related:** BUG-706

<a id="ma-226"></a>
#### MA-226 · Minor · Hypothesis · The # tag popup is placed without regard to the keyboard and is not re-placed when the page moves

- **Where:** `lib/core/widgets/tag_suggestion_overlay.dart:387` (\_position), `lib/core/widgets/tag_suggestion_overlay.dart:240` (\_scheduleMeasure), `lib/features/finance/finance_transaction_modal.dart:818` (Tags field in a sheet), `lib/features/leetcode/leetcode_track_modal.dart:1160` (Tags field in a sheet), `lib/core/widgets/glass_surface.dart:242` (useRootNavigator)
- **Affects:** phone only
- **When:** In the finance transaction sheet, tap Tags and type # with several finance tags in use. Also: open the popup in a body field, then scroll without typing.
- **Effect:** The list is laid out below the caret and behind the keyboard, so few or no rows can be seen or tapped. After a scroll or a keyboard slide it floats away from the # it belongs to until the next keystroke.
- **Likely cause:** _position flips above the caret only when the list passes the bottom of the whole overlay. For root-navigator sheets that overlay reaches under the keyboard, and viewInsets is never subtracted. The anchor is measured only after a text or selection change.
- **Caveat:** The code path is traced, but how much is covered depends on where the sheet scrolls the field. Settle it by typing # in the finance Tags field on the phone with 5+ tags. Fields on shell pages are less affected, as the page body resizes above the keyboard.
- **Second check:** Traced: _position uses the full overlay size, and the anchor is measured only from the controller listener. In a root-navigator sheet the overlay reaches behind the keyboard. How many rows are hidden depends on where the sheet scrolls the field: type # in finance Tags on the phone with 5 or more tags.
- **Suggested fix:** Subtract the bottom view inset from the bounds, and re-measure on scroll and on metrics changes.

<a id="ma-227"></a>
#### MA-227 · Minor · No text field asks for sentence capitals, so the soft keyboard never auto-capitalises

- **Where:** `lib/core/widgets/tag_highlighted_text_field.dart:399` (TextField), `lib/core/widgets/voyager_text_field.dart:335` (TextField), `lib/core/widgets/labeled_text_field.dart:315` (TextField), `lib/features/dream_journal/dream_sticky_note.dart:395` (TextField)
- **Affects:** phone only
- **When:** Write a journal entry, dream or note on the phone keyboard with its auto-capitalisation on.
- **Effect:** Every sentence starts in lower case unless Shift is tapped each time, unlike other Android writing apps.
- **Cause:** textCapitalization is set nowhere in lib, and Flutter's default is none, which tells the keyboard not to capitalise.
- **Caveat:** No document or logged bug says this is deliberate, but it could be a preference.
- **Second check:** No textCapitalization anywhere in lib, and Flutter defaults to none, so Android gets no cap-sentences flag. No doc or logged bug mentions capitals as a choice.
- **Suggested fix:** Pass TextCapitalization.sentences for prose bodies and notes; leave tags, triggers, code, e-mail and password fields at none.

<a id="ma-228"></a>
#### MA-228 · Minor · Paste from the Android selection toolbar drops rich formatting that Ctrl+V keeps

- **Where:** `lib/core/widgets/text_field_context_menu.dart:268` (Android toolbar buttons), `lib/core/widgets/spell_check_field_support.dart:403` (platform toolbar), `lib/core/vim/vim_text_scope.dart:962` (Ctrl+V to pasteProse), `lib/core/media/widgets/media_paste_scope.dart:198` (\_pasteText)
- **Affects:** phone only
- **When:** Copy bold or highlighted text from a web page in a phone browser, then long-press in a journal body and tap Paste.
- **Effect:** Plain text goes in with no bold, italic or highlight markers. A hardware Ctrl+V in the same field converts them, as EMPHASIS_FORMATTING.md section 7 describes.
- **Cause:** The toolbar's Paste button is Flutter's own plain-text paste. pasteProse is called only from the Ctrl+V handlers.
- **Caveat:** Whether pasteProse gets HTML from the Android clipboard was not run on a phone. Pastes from Gboard's clipboard strip arrive as typed text and cannot be converted this way.
- **Second check:** The Android toolbar takes editableTextState.contextMenuButtonItems as is, whose Paste is the plain pasteText; pasteProse is called only from the two Ctrl+V handlers. EMPHASIS_FORMATTING.md section 7 covers Ctrl+V and does not record the toolbar as an exception. Whether a given Android browser supplies HTML that super_clipboard reads was not run.
- **Suggested fix:** In prose fields, replace the toolbar's Paste button with one that calls pasteProse and then hides the toolbar.
- **Related:** BUG-404

<a id="ma-229"></a>
#### MA-229 · Minor · Enter just before a list item's text removes the bullet instead of adding an item above

- **Where:** `lib/core/text/list_text_editing.dart:213` (\_applyEnterContinuation)
- **Affects:** phone and desktop
- **When:** In a body with "- foo", put the caret between "- " and "foo" and press Enter. The same with "1. foo".
- **Effect:** The item becomes the plain line "foo": the marker is gone and no line is added. In a numbered list the items after it are then no longer one list.
- **Cause:** The code checks only the text before the new line break. That is an empty marker here, so it is taken for Enter on an empty item, though the item's text sits after the caret.
- **Caveat:** Some editors do leave the list here, so this could be accepted behaviour, but no comment or document states it.
- **Second check:** _matchLine("- ") matches with empty content, so _applyEnterContinuation replaces the marker and the new line with nothing. The comment covers only a genuinely empty item; the text after the caret is never checked.
- **Suggested fix:** Treat the item as empty only if nothing but whitespace follows the caret on its line; otherwise continue the list.

<a id="ma-230"></a>
#### MA-230 · Minor · The keyboard's Done key submits half-filled forms: snippet Trigger and Current password (BUG-388 fixed only at login)

- **Where:** `lib/core/widgets/snippet_editor.dart:132` (Trigger onSubmitted), `lib/core/widgets/snippet_editor.dart:291` (validateSnippetTrigger), `lib/features/settings/snippets_dialog.dart:49` (\_saveRow), `lib/features/settings/account_section.dart:125` (Current password onSubmitted), `lib/features/settings/account_section.dart:133` (New password onSubmitted)
- **Affects:** phone only
- **When:** Settings > Text snippets > add, type a trigger and tap the keyboard's action key to go on to Replacement. Or do the same after Current password in Change password.
- **Effect:** The snippet is saved with an empty replacement and its editor closes, so expanding it deletes the trigger. The password dialog shows "Fill in both passwords." instead of moving on.
- **Cause:** The first fields submit the form and set no textInputAction, so a phone shows Done. validateSnippetTrigger allows an empty replacement.
- **Caveat:** The snippet can be edited again afterwards. The code comment says an empty replacement is legal on purpose; the problem is reaching it by accident.
- **Second check:** Trigger onSubmitted calls _save and validateSnippetTrigger accepts an empty replacement; no textInputAction is set, so a single-line field shows Done. Current and New password both call _submit. All recoverable.
- **Suggested fix:** Give fields that have a next field TextInputAction.next and move focus while that field is empty, as the login e-mail field does.
- **Related:** BUG-388

<a id="ma-231"></a>
#### MA-231 · Cosmetic · A long snippet trigger can run past its row in the Text snippets dialog on a phone

- **Where:** `lib/features/settings/snippets_dialog.dart:339` (trigger Text)
- **Affects:** phone only
- **When:** Save a snippet with a trigger of roughly 15 or more characters (about 10 with both the A and w badges), then look at the list in portrait.
- **Effect:** The replacement text gets no width, and the trigger overflows or is cut off beside the edit and delete buttons.
- **Cause:** The trigger has no flexible wrapper or ellipsis, and two icon buttons take a fixed share of a narrow dialog.
- **Caveat:** The character count comes from font metrics, not a run. Long triggers are uncommon.
- **Second check:** The trigger Text is a non-flex child of the title Row with no ellipsis, and validateSnippetTrigger sets no length limit. At 361 dp the title has about 157 dp, leaving about 129 for the trigger: roughly 14 characters with no badge, 9 or 10 with both badges, before the Row overflows.
- **Suggested fix:** Wrap the trigger in Flexible with an ellipsis.
- **Related:** BUG-402

### Shared pickers, menus and dialogs

<a id="ma-232"></a>
#### MA-232 · Minor · With the phone's three-button navigation, the bottom of most bottom sheets sits under the system buttons

- **Where:** `lib/core/widgets/glass_surface.dart:228` (showVoyagerSheet, useSafeArea), `lib/features/finance/finance_allocate_modal.dart:290`, `lib/features/finance/finance_asset_modal.dart:299`, `lib/features/finance/finance_budget_modal.dart:248`, `lib/features/finance/finance_category_modal.dart:254`, `lib/features/finance/finance_contribution_room_modal.dart:294`, `lib/features/finance/finance_goal_modal.dart:248`, `lib/features/finance/finance_room_event_modal.dart:544`, `lib/features/finance/finance_room_event_modal.dart:814`, `lib/features/finance/finance_subscription_modal.dart:374`, `lib/features/finance/finance_transaction_modal.dart:665`, `lib/features/finance/finance_analytics_view.dart:1604` (\_CategoryManager), `lib/features/study/study_card_editor_modal.dart:302`, `lib/features/study/study_import_text_modal.dart:189`, `lib/features/study/study_name_modal.dart:74`, `lib/features/workout/workout_name_modal.dart:66`, `lib/features/workout/workout_prescription_editor.dart:248`, `lib/features/workout/workout_target_editor.dart:74`, `lib/features/workout/workout_exercise_picker.dart:58`, `lib/features/shell/weather_forecast_sheet.dart:28`
- **Affects:** phone only
- **When:** Use three-button navigation (a 48 dp bar), open one of these sheets and close the keyboard, or scroll to its end.
- **Effect:** The sheet reaches the screen's bottom edge, but its content ends only 16 to 24 dp above it. So about the lower 24 to 32 dp of the last control (usually Save) is behind the system bar, which takes those taps. With gesture navigation (16 to 22 dp) it only just clears.
- **Cause:** showModalBottomSheet's useSafeArea leaves the bottom inset to the content. These sheets add viewInsets.bottom, which is 0 with the keyboard closed, and never the navigation bar's padding. The shell's More sheet does it right with SafeArea(top: false).
- **Caveat:** Juno's OnePlus uses gesture navigation, where this hardly shows. It needs three-button navigation and an edge-to-edge window (Android 15 or later, or Flutter's default). Not seen on a device. The exercise picker (workout_exercise_picker.dart:58) should be left off the list: its ListView already pads its end for the navigation bar.
- **Second check:** showModalBottomSheet's useSafeArea wraps in SafeArea(bottom: false), and the listed sheets use viewInsets only. The exercise picker is mostly exempt: its ListView has no explicit padding, so Flutter adds the navigation inset inside it. Invisible with gesture navigation, which Juno uses.
- **Suggested fix:** Add the bottom inset once in showVoyagerSheet, such as a SafeArea(top: false) inside the glass (and leave it out of the More sheet).

<a id="ma-233"></a>
#### MA-233 · Minor · In landscape with the keyboard up, many more dialogs shrink to little more than their title and buttons, so text is typed blind

- **Where:** `lib/core/widgets/create_name_color_dialog.dart:86` (new journal, list, calendar, and the Jobs manage sheet), `lib/features/rankings/rankings_category_dialog.dart:93`, `lib/features/rankings/rankings_location_dialog.dart:817`, `lib/features/rankings/rankings_child_list.dart:1189` (unit editor), `lib/features/notifications/scheduled_reminders_section.dart:1285` (New reminder), `lib/features/notifications/reminder_bell_button.dart:320` (Remind me before), `lib/features/photo_series/photo_series_dialogs.dart:246` (series), `lib/features/photo_series/photo_series_dialogs.dart:492` (note), `lib/features/leetcode/leetcode_cheat_sheet.dart:2364` (\_TabDialog), `lib/features/calendar/calendar_import_dialog.dart:218`, `lib/features/gaia/page/gaia_queue_tab.dart:178` (Edit queued prompt)
- **Affects:** phone and desktop
- **When:** Hold the phone sideways and open one of these dialogs, for example New journal or New reminder, and tap its text field.
- **Effect:** The screen is 361 dp tall and the keyboard takes about 167 to 235, leaving 126 to 194. The dialog's margins, title and buttons need about 156, so the field gets 0 to about 40 dp: it is hidden or a sliver, and the ones that don't scroll overflow.
- **Cause:** A plain AlertDialog keeps its title, buttons and 24 dp vertical margins fixed; only the content gives way. The short-window treatment from BUG-613, 638, 666, 708 and 785 was added one dialog at a time and these were missed.
- **Caveat:** Portrait is fine. The same fault in the Settings, vault, quote, Gaia page and map dialogs is reported by other auditors; one shared fix covers them all. Heights are computed from the code, not measured.
- **Second check:** Every listed dialog is an AlertDialog without scrollable: true or a short-window branch, the same shape as BUG-613/638/708 seen on the phone. The Rankings unit editor has no title, so it keeps slightly more room than the rest. The dialog heights are computed, not measured. Same family as the settings/journal/gaia/photos landscape findings but different files.
- **Suggested fix:** Put the short-window treatment in one shared dialog wrapper (smaller margins, and title, content and buttons scrolling together) and use it here.
- **Related:** BUG-613, BUG-638, BUG-666, BUG-708, BUG-785

<a id="ma-234"></a>
#### MA-234 · Minor · In landscape with the keyboard up, the Study name sheet and the Workout name sheet lose their Save button

- **Where:** `lib/features/study/study_name_modal.dart:77` (Column, no scroll), `lib/features/workout/workout_name_modal.dart:68` (Column, no scroll)
- **Affects:** phone and desktop
- **When:** In landscape, create or rename a Study folder or deck, or name a workout. The field takes focus, so the keyboard opens by itself.
- **Effect:** The Study sheet needs about 230 dp and the Workout sheet about 190, with roughly 100 to 165 dp above the keyboard. The bottom of the sheet, with Save, is cut off and can't be scrolled to.
- **Cause:** Both are plain Columns with no scroll view. The Workout target editor had the same fault and got one in BUG-724.
- **Caveat:** The keyboard's Done key still submits, and closing the keyboard brings Save back.
- **Second check:** Both are plain Columns under a viewInsets padding; showVoyagerModal adds no scroll view on Android. Summing the paddings and children gives about 230 and 200 dp against 100-170 dp above the keyboard.
- **Suggested fix:** Wrap both in a SingleChildScrollView, as in workout_target_editor.dart.
- **Related:** BUG-724

<a id="ma-235"></a>
#### MA-235 · Minor · Typing a four-digit time without a colon stops at three digits, so 1230 becomes 1:23

- **Where:** `lib/core/widgets/time_text_input_formatter.dart:63` (formatEditUpdate, colon added at three digits), `lib/core/widgets/time_text_input_formatter.dart:79` (minutes cut to two digits), `lib/core/widgets/time_text_input_formatter.dart:111` (out-of-range minutes refuse the key), `lib/core/widgets/time_entry_field.dart:103` (inputFormatters)
- **Affects:** phone and desktop
- **When:** In any time picker, tap the time field and type 1230 one key at a time, without a colon. Or type 1830.
- **Effect:** 1230 ends as 1:23 and 1230p as 1:23 PM, instead of 12:30. 1400, which TIME_SELECTOR.md gives as an example, ends as 1:40. 1830 stays at 18, because the 3 is refused.
- **Cause:** The third digit turns 123 into 1:23. The fourth then arrives as 1:230, which already has a colon, so the minutes are cut to 23 instead of the digits being regrouped as 12:30. When the first regrouping has minutes over 59 (18, then 3, gives 1:83), the key is refused.
- **Caveat:** Traced in code, not run. The existing test passes 123 to 1230, a state the field never holds, since it shows 1:23 by then. Typing the colon, or typing 830, works. The wrong time shows in the field and on the wheels.
- **Second check:** Stepped through the formatter: 12, 1:23, then 1:230 is cut to 1:23; for 1830 the third key gives 1:83 and is refused. TIME_SELECTOR.md line 17 names "1400" as something to type, and it ends as 1:40. The wrong time is visible and typing the colon avoids it.
- **Suggested fix:** When the digits were typed without the user's own colon, regroup all of them on each key: three as h:mm, four as hh:mm. Hold a three-digit entry back rather than refuse it when four digits could still make it valid.
- **Related:** BUG-074

<a id="ma-236"></a>
#### MA-236 · Minor · Long-press menus with more rows than fit are clipped and cannot be scrolled (in landscape a to-do's Delete and Move are cut off)

- **Where:** `lib/core/widgets/context_menu.dart:748` (ContextMenuPanel.build, plain Column), `lib/core/widgets/context_menu.dart:896` (\_ContextMenuLayoutDelegate, 85% height cap), `lib/core/widgets/context_menu.dart:940` (\_SubmenuLayoutDelegate, same cap), `lib/features/todo/todo_page.dart:4630` (\_buildContextMenuItems, up to 9 rows)
- **Affects:** phone and desktop
- **When:** Landscape phone (about 361 dp tall): long-press a to-do in a list that offers 'Send to bottom' (worse if it also has a due date). Or, in any orientation, open 'Move task to' with more lists than fit (roughly 16 in portrait, 7 in landscape).
- **Effect:** The menu is held to 85% of the screen (about 306 dp in landscape) but its rows need about 370 dp, so the bottom rows (Move task to, Delete task) are clipped and cannot be reached. Lists past the cut in the submenu cannot be picked. A debug build should also log a RenderFlex overflow.
- **Cause:** ContextMenuPanel lays its rows in a Column with no scroll view, while both layout delegates cap the height.
- **Caveat:** Row height (about 40 dp) is worked out from the padding and text style, not measured on the phone. The same actions exist in the to-do's edit panel, and rotating to portrait shows the root menu whole.
- **Second check:** ContextMenuPanel is a bare Column under an 85% height cap. The to-do menu has up to 9 rows of about 40 dp, roughly 373 dp against 307 in landscape; 8 rows overflow too, so a due date is not needed when Send to bottom is offered.
- **Suggested fix:** Wrap the panel's rows in a SingleChildScrollView (shrink-wrapped) for the root menu and the submenu, and keep the submenu anchored to the visible position of its parent row.
- **Related:** BUG-395

<a id="ma-237"></a>
#### MA-237 · Minor · A long-press menu opened while the soft keyboard is up can open behind the keyboard

- **Where:** `lib/core/widgets/context_menu.dart:901` (\_ContextMenuLayoutDelegate.getPositionForChild), `lib/core/widgets/context_menu.dart:945` (\_SubmenuLayoutDelegate.getPositionForChild), `lib/core/widgets/context_menu.dart:159` (\_openMenu), `lib/core/widgets/contextual_popover.dart:367` (the popover route's keyboard inset, missing here)
- **Affects:** phone only
- **When:** Portrait: tap the To-Do composer so the keyboard is up, then long-press a task in the lower part of the list that is still visible.
- **Effect:** The menu drops down from the finger over the full screen height, so its lower rows sit under the keyboard. It flips upward only when it would pass the bottom of the whole screen, not the top of the keyboard. The keyboard has to be closed first to reach those rows.
- **Cause:** The menu is an entry in the root overlay, not a route, so focus and the keyboard stay up, and its delegates position against the full overlay size without subtracting MediaQuery.viewInsets. BUG-629 added that inset to the popover route only.
- **Caveat:** Traced in code, not reproduced. One phone check settles it: long-press a task near the middle of the screen with the composer focused.
- **Second check:** The menu is a root OverlayEntry, both delegates use the full overlay size, and _openMenu neither drops focus nor subtracts viewInsets. No onTapOutside in the to-do page closes the keyboard first. Not run.
- **Suggested fix:** Pad the overlay's layout by viewInsets.bottom, as contextual_popover.dart does, or drop focus when a touch opens the menu.
- **Related:** BUG-629

<a id="ma-238"></a>
#### MA-238 · Minor · In landscape the shared date picker cuts off the last weeks of the month and does not scroll

- **Where:** `lib/core/widgets/date_selector_popover.dart:827` (grid height clamp), `lib/core/widgets/date_selector_popover.dart:828` (ClipRect), `lib/core/widgets/date_selector_popover.dart:19` (kDateSelectorPopoverSize 320x400), `lib/core/widgets/datetime_selector_popover.dart:15` (date-and-time popover size), `lib/core/widgets/contextual_popover.dart:424` (height cap)
- **Affects:** phone only
- **When:** Rotate the phone to landscape and open a date field (a to-do's 'Pick a date', a journal entry's date chip, a job's applied date), then try to pick a day late in the month.
- **Effect:** The popover is capped at about 345 dp. The chips, month row and weekday row take about 160 dp, so only about 4 of the 6 week rows show, and about 3 in the date-and-time popover, which also has a Done bar. The last days of the month are not visible.
- **Cause:** The grid needs six rows of maxWidth/7. When there is less height it is clamped and clipped rather than scaled or scrolled; a drag turns the month instead.
- **Caveat:** Row counts are worked out from the code's sizes, not measured. Days in the month's final partial week can sometimes be reached from the next month's first row. Rotating to portrait avoids it.
- **Second check:** Grid height is clamped to the space left and clipped. With a 345 dp cap and about 161 dp of header, about 4.3 rows of 42 dp fit (about 3.4 in the date-and-time picker); a drag turns the month. BUG-807 changed only text scale.
- **Suggested fix:** Size the rows from the smaller of maxWidth/7 and maxHeight/6, or put the header and chips beside the grid when the height is short.
- **Related:** BUG-807, BUG-422

<a id="ma-239"></a>
#### MA-239 · Minor · The calendar event's time-range picker raises the keyboard when it opens and on spinner and duration taps (BUG-422 was fixed only in the other two pickers)

- **Where:** `lib/core/widgets/time_selector_popovers.dart:100` (TimeRangePopover initState), `lib/core/widgets/time_selector_popovers.dart:185` (\_onStartSpinnerChanged), `lib/core/widgets/time_selector_popovers.dart:191` (\_onEndSpinnerChanged), `lib/core/widgets/time_selector_popovers.dart:201` (\_applyDuration), `lib/core/widgets/time_selector_popovers.dart:347` (onInteraction, start), `lib/core/widgets/time_selector_popovers.dart:377` (onInteraction, end), `lib/features/calendar/calendar_event_panel.dart:664` (\_openTimePopover)
- **Affects:** phone only
- **When:** Calendar: open an event, tap its time chip. Close the keyboard, then turn either wheel or tap a duration.
- **Effect:** The keyboard comes up with the picker and returns on each wheel turn or duration tap. In landscape the popover is left about 130 dp or less, and its Column does not scroll, so the wheels, durations and Done are cut off.
- **Cause:** TimeRangePopover calls requestFocus unconditionally in six places. TimeSelectorPopover in the same file got the isAndroid guard for BUG-422 (lines 494 and 532). The event panel drops touch focus just before opening this popover, so the keyboard is clearly not wanted.
- **Caveat:** Not reproduced on the phone. The height available above the keyboard in landscape is an estimate.
- **Second check:** initState and the spinner, duration and onInteraction callbacks request focus with no isAndroid check, while TimeSelectorPopover has one at lines 494 and 532. The BUG-422 fix note covers only the date-and-time and single time pickers.
- **Suggested fix:** Apply the same isAndroid guard to the six calls, and let the popover's content scroll.
- **Related:** BUG-422

<a id="ma-240"></a>
#### MA-240 · Minor · Time wheels do not carry on the first notch: 5:00 rolled back to :59 gives 5:59, and 11 PM rolled to 12 gives noon

- **Where:** `lib/core/widgets/voyager_time_picker_spinner.dart:205` (\_onMinuteSelectedItemChanged), `lib/core/widgets/voyager_time_picker_spinner.dart:235` (\_onHourSelectedItemChanged), `lib/core/widgets/voyager_time_picker_spinner.dart:84` (initState, where the start offsets are known)
- **Affects:** phone and desktop
- **When:** Open any time picker at 5:00 and roll the minute wheel one notch back to 59. Or open it at 11:00 PM and roll the hour wheel one notch up to 12.
- **Effect:** The first gives 5:59 rather than 4:59. The second gives 12:00 PM (noon) the same day rather than 12:00 AM the next day. The same movement carries correctly once that wheel has already moved, so the result depends on which notch crosses the boundary. The wrong time is saved unless it is noticed.
- **Cause:** The first user change on each wheel only records the position (_isMinuteInitialized and _isHourInitialized start false) and skips the wrap check.
- **Caveat:** The new time is shown on the wheels, so it can be noticed and corrected. Only a boundary crossed on the very first notch is affected.
- **Second check:** minutesInterval defaults to 1, _isMinuteInitialized and _isHourInitialized start false and the first change only records the index, so the wrap check is skipped. This applies per wheel, once per opening.
- **Suggested fix:** Seed _lastMinuteItem and _lastHourItem with the initial offsets in initState and drop the two flags.

<a id="ma-241"></a>
#### MA-241 · Minor · Hypothesis · Rolling the hour wheel past 12 moves the date by a day, and correcting AM/PM afterwards does not move it back

- **Where:** `lib/core/widgets/voyager_time_picker_spinner.dart:249` (\_onHourSelectedItemChanged), `lib/core/widgets/voyager_time_picker_spinner.dart:186` (\_onTimeChanged keeps the shifted date)
- **Affects:** phone and desktop
- **When:** In the date-and-time picker or an event's start time, start at 9 PM, roll the hour up through 12 to 1 (now 1 AM the next day), then set the AM/PM wheel back to PM to get 1 PM.
- **Effect:** The result is 1 PM the next day. The time-range popover shows no date, so for an event the change is not visible until the popover closes.
- **Likely cause:** Crossing 12 adds 12 hours to the full date and time, but the AM/PM wheel changes only the hour within the shifted day.
- **Caveat:** The code path is traced. What is uncertain is intent: moving into the next day may be wanted when crossing midnight. Juno's answer on that settles it. The date-and-time picker does show the new day on its calendar.
- **Second check:** Path traced: the wrap adds 12 h to _currentDate and the AM/PM wheel only rewrites the hour in the shifted day. The day carry is deliberate code, so whether it is wrong in a range popover that shows no date is Juno's decision.
- **Suggested fix:** Either keep the wheels within the chosen day, or show the date (or a '+1 day' mark) in the time-range popover.

<a id="ma-242"></a>
#### MA-242 · Minor · On a phone set to 24-hour time, a typed morning time can be saved as evening

- **Where:** `lib/core/utils/time_format.dart:81` (parseTimeQuery, no-AM/PM branch), `lib/core/widgets/time_selector_popovers.dart:116` (TimeRangePopover.\_formatTime), `lib/core/widgets/time_selector_popovers.dart:510` (TimeSelectorPopover.\_formatTime), `lib/core/widgets/datetime_selector_popover.dart:191` (field text)
- **Affects:** phone and desktop
- **When:** Android set to 24-hour format. In a time field showing 14:00, type 9:00. Or in one showing 09:00, type 08:00. Or type 09:00 as the End of an event that ends at 14:00 and starts earlier that day.
- **Effect:** The field shows 24-hour times, but 9:00 is read as 21:00, 08:00 as 20:00 and the End 09:00 as 21:00. Over a morning time, 00:30 becomes 12:30. The wheels beside it are always 12-hour with AM/PM.
- **Cause:** The fields format with TimeOfDay.format(context), which follows the device setting, while parseTimeQuery treats any hour up to 12 without AM/PM as ambiguous and picks whichever reading comes soonest after the reference.
- **Caveat:** Does not happen on a phone set to 12-hour time. It depends on the time already in the field, since every keystroke moves the reference: 09:00 typed over 14:00 is read correctly. The wheels move to the parsed time, so it can be noticed.
- **Second check:** Real, but both examples were wrong. Each keystroke moves the reference, so typing 09:00 in a field at 14:00 goes through 0 = midnight and ends at 09:00. It does go wrong for 9:00 without the leading zero, for 08:00 typed over a morning time, and for 09:00 in the range picker's End field, which ignores the intermediate midnight.
- **Suggested fix:** Pass alwaysUse24HourFormat to the parser and read the hour literally when it is on, or format these fields as 12-hour like the rest of the app.

<a id="ma-243"></a>
#### MA-243 · Minor · Hypothesis · In the Jobs Track form, a tap outside an open status, date or seasons popover also presses what is under it on a phone

- **Where:** `lib/core/widgets/contextual_popover.dart:525` (\_RenderTapThroughBarrier.hitTest), `lib/features/jobs/jobs_track_modal.dart:902` (status), `lib/features/jobs/jobs_track_modal.dart:928` (date applied), `lib/features/jobs/jobs_track_modal.dart:963` (\_pickSeasons)
- **Affects:** phone only
- **When:** Jobs: Track an application, open the status, date or seasons popover, then tap elsewhere on the form to close it, for instance over Save, Cancel or another field.
- **Effect:** The popover closes and the same tap also acts on the control beneath: a field takes focus and raises the keyboard, or Save or Cancel runs.
- **Likely cause:** The barrier lets taps inside the form through with no touch check. BUG-774 made the long-press menu's barrier opaque on Android for this reason; this second barrier was not changed.
- **Caveat:** The tap-through is traced. Intent on a phone is not: a comment at jobs_track_modal.dart:952 says it is deliberate for seasons, so that Save lands in one click. That comment describes a mouse click.
- **Second check:** Tap-through is platform-blind and traced. The seasons comment makes it deliberate there; status and date pass the same argument with no stated reason. Whether it is wanted for touch after BUG-774 is a product call.
- **Suggested fix:** Pass tapThroughContext only when not on Android, or have the barrier swallow touch pointers.
- **Related:** BUG-774

<a id="ma-244"></a>
#### MA-244 · Minor · Hypothesis · The custom repeat editor does not scroll, so in landscape with the keyboard up its Done button is cut off

- **Where:** `lib/core/widgets/repeat_selector_popover.dart:190` (\_buildCustomPage, plain Column), `lib/core/widgets/contextual_popover.dart:367` (space above the keyboard)
- **Affects:** phone only
- **When:** Landscape: open an event's or to-do's repeat picker, choose Custom, pick weekly and tap the interval field.
- **Effect:** The weekly form needs about 220 dp and about 130 dp is left above the keyboard, so the weekday row and Done are clipped until the keyboard is closed.
- **Likely cause:** The page is a fixed Column inside a popover whose height is capped to the room above the keyboard.
- **Caveat:** Heights are estimates. Opening it on the phone in landscape with the interval field focused settles it. Closing the keyboard brings Done back.
- **Second check:** No scroll view anywhere in _buildCustomPage or the popover route, whose height is capped above the keyboard. The weekly form is about 220-230 dp against an estimated 130-165 dp in landscape; needs the phone to confirm the keyboard height.
- **Suggested fix:** Wrap the page in a SingleChildScrollView.
- **Related:** BUG-629, BUG-638

<a id="ma-245"></a>
#### MA-245 · Minor · Touch targets well under 48 dp in the shared repeat picker and list switcher, beyond those listed in BUG-809

- **Where:** `lib/core/widgets/repeat_selector_popover.dart:538` (weekday chips, 28x28), `lib/core/widgets/repeat_selector_popover.dart:202` (Back, 28x28), `lib/core/widgets/scope_switcher.dart:213` (menu rows, about 34 dp)
- **Affects:** phone only
- **When:** Set a weekly custom repeat and tap single weekdays, or pick a list from the header's list switcher.
- **Effect:** Weekday chips are 28 dp squares, so neighbouring days are easy to hit by mistake. Rows in the list switcher are about 34 dp tall. The Back arrow is drawn at 28 dp with a tap area of about 40.
- **Cause:** Fixed desktop sizes with no Android minimum (kMinTouchTarget).
- **Caveat:** The 28 dp chip size is set in code. The 34 dp row height and 40 dp Back area are worked out from padding, text and Material's tap-target rule. BUG-809 is still open and lists other controls; this could be added to it.
- **Second check:** Weekday chips are 28x28 InkWells with no padding, and list rows come to about 34 dp. The Back IconButton is drawn at 28 but Material pads its tap area to about 40 dp (padded target less compact density), and the chips are rounded squares, not circles. BUG-809 is open and does not list these.
- **Suggested fix:** On Android grow each tap area to 48 dp tall, keeping the drawn chip the same size.
- **Related:** BUG-809
