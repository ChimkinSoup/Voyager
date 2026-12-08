# Voyager QA Audit, Mobile (Android): Test Plan

Written 2026-11-22, on `349e49df` plus the uncommitted Gaia settings work. The desktop audit (`qa/TEST_PLAN.md`, Phases 1–28B and FV, Windows only) treated Android and the compact layout as out of scope (PROGRESS.md §6). This plan covers that ground. Its two-device side is `qa/MOBILE_SYNC_TEST_PLAN.md`.

This plan doesn't repeat the desktop functional checks one by one. The pages are the same Dart code, and the desktop phases already went through their logic. Each mobile phase instead:
1. runs the page's **main flows end to end on the phone**, because the compact layout, touch input, soft keyboard and Android lifecycle can break a flow that works on desktop;
2. tests what exists **only on Android**, or behaves differently there (§0.2 lists the code that branches);
3. re-checks the desktop phase's **Blocker and Major bugs** that are marked fixed and touch that page, from the phone;
4. tests **features shipped after the desktop audit** that no desktop phase covered (§0.3).

---

## DEVICE: Juno's OnePlus 12R over USB (decided 2026-11-22)

The audit runs on **Juno's own phone**, not the emulator. The emulator heated the laptop and used 5.4 GB of RAM. Wherever this plan, `MOBILE_SYNC_TEST_PLAN.md` or PROGRESS.md still says "emulator", read "the phone", with the differences below. M0 was first run on the emulator and must be **redone on the phone** (see its Status line).

- **The phone:** OnePlus 12R, OxygenOS, Android 16. It is connected by USB with USB debugging on, and Juno doesn't use it during testing. The USB mode is **"Charging this device"**, which worked for adb with another app. If adb, an install or input misbehaves, ask Juno to switch it to **"File transfer"** rather than working around it. M0 records:
  - the serial from `adb devices` (scripts target it with `-s` / `flutter run -d <serial>`);
  - the real `wm size` / `wm density`, which replace the emulator's 1080×2400 figures below;
  - its dp width, i.e. which shell it gets;
  - its cutout.
- **Voyager on the phone is disposable.** Juno doesn't use Voyager on the phone, so wiping or uninstalling an existing install is fine (Juno, 2026-11-22). If a differently signed copy is installed, `flutter run` uninstalls it on its own. The guard still applies: never send input while the app holds a non-QA account. If `phone.ps1 check` refuses, first back up `files/` through `run-as` if it works (as M0 did for qa-128), then `pm clear` or uninstall. There's no need to ask Juno first.
- **Global settings:** Juno is fine with phases changing the phone's settings: font scale, display size, rotation, timezone, clock, airplane mode, dark mode, permissions, Doze, "Don't keep activities". **Restore Juno's own values, not the plan's standard ones.** M0 records Juno's values in PROGRESS.md §1b. Session start sets the standard configuration, and session end puts Juno's values back. If a session dies mid-phase, the next session start fixes things.
- **Do Not Disturb during every session**, like `voy.ps1 awake on/off` on desktop. Heads-up notifications from other apps cover the top of the screen, swallow taps and land in screenshots.
  - Session start records the current mode (`settings get global zen_mode`), then turns DND on (`cmd notification set_dnd on`).
  - Session end restores the recorded mode (`set_dnd off` if it was 0).
  - Checks that expect a **Voyager** notification to pop up turn DND off for that check and back on afterwards: M4 reminders, M18 series reminders, M19 Gaia push, sync plan MS-8.
  - Juno doesn't mind other apps' notifications showing in the shade or in shots. Never open, tap or dismiss them.
- **Screen lock: defer, don't ask.** M0 checks whether a lock is set (`locksettings get-disabled`, or the lock screen showing after `input keyevent 26` twice). **Never type a PIN.** While a lock is set:
  - keep the screen on all session with `svc power stayon usb` (session end: `svc power stayon false`), so the lock never engages mid-session;
  - don't run any check that turns the screen off, reboots, or needs the lock screen. That covers `input keyevent 26` screen off/on, `adb reboot` (after a reboot Android wants the PIN before the app's storage unlocks), lock-screen notification visibility, and anything else that ends at the lock screen;
  - mark such an item `[~] deferred (lock)` in the checklist and add it to PROGRESS.md §6b "Deferred until the screen lock is off" with the phase, then carry on;
  - every phase report tells Juno how many items are on that list. Juno offered to turn the lock off for a session: at M25, or earlier if Juno asks, one session runs the whole list. Before it starts, remind Juno to turn the lock back on afterwards.
- **There are no emulator-only commands** (`adb emu …`):
  - **incoming call** (`gsm call`): add it to §6b's list as "needs Juno to call the phone";
  - **location** (`geo fix`): the real GPS reports where Juno actually is. Test the permission flow (ask, deny, "don't ask again", grant) and that the map centres on *something*. Don't write coordinates or place names into BUGS.md, PROGRESS.md or logs, and delete any screenshot that shows Juno's real position once you've looked at it;
  - **slow network** (`network speed` / `network delay`): use Wi-Fi/data/airplane toggles for "flaky". Slow-link checks go to §6b as "manual: slow network";
  - **camera:** the real cameras. Captures photograph whatever the phone faces; they live in the QA account's vault and `pm clear` wipes them. The real-optics items (M18) are **in scope now**;
  - **hardware-keyboard spot check:** there's no host keyboard. Send key events with `input keyevent` and `input keycombination` (e.g. Ctrl+Enter, Esc); M0 checks that they work;
  - **display cutout:** the phone's real one; no developer-option simulation.
- **Nothing to boot or shut down.** Session start waits for `adb devices` to show the phone as `device`. If it shows `unauthorized`, ask Juno to accept the USB-debugging prompt. If it's missing, ask Juno to check the cable or the USB mode. There's no `adb emu kill`; the phone stays on.
- **OxygenOS quirks:**
  - if `input`, `pm grant` or `appops` fails with a `SecurityException`, Developer options may need "Disable permission monitoring" (or a similar OEM switch): ask Juno, don't hunt for it yourself;
  - OxygenOS kills background apps more aggressively than stock Android. For reminders, sync and Gaia push that's real behaviour: record it, and judge whether it's a Voyager bug or a platform limit (the app could ask for an exemption, for example);
  - keyboard: record which one is the default in M0 (`settings get secure default_input_method`). The plan assumes Gboard.
- **Battery:** Juno turns on the phone's battery protection. Nothing to do here.
- **The emulator stays installed but unused**, unless Juno asks for it.

---

## HOW TO RUN A PHASE SESSION

You start with no context. Read `qa/PROGRESS.md` (environment, harness, accounts, quirks, manual-only list), this file, and the last ~20 entries of `qa/BUGS.md`. Read `qa/TEST_PLAN.md` for the desktop phase each mobile phase points to: its flows, test data and bugs tell you what's already known.

### RULES (every mobile session)

Every desktop rule still applies (`TEST_PLAN.md` "RULES" and the account safety rules): test by running the app, don't write a test suite, never fix bugs or change app code, never exercise anything MANUAL-ONLY, one session at a time, only `voyager-qa-*@example.com` accounts, harness scripts go in `qa/` only. On top of those:

- **Phone safety comes first.** The emulator's Voyager has been signed into Juno's real account before (memory `phone-guard-real-account`). Send input **only** through `qa/harness/phone.ps1` (or the harness built in M0 on top of it), which refuses anything unless the app is signed out or its data belongs to a UID in `qa/harness/phone_accounts.txt`. Run `phone.ps1 check` at session start and before anything destructive. If it refuses, **stop and ask Juno**: the install may hold unsynced real data. Never add a real account's UID to the allowlist.
- **Add each new QA account's UID to `phone_accounts.txt`** as soon as it exists, from its desktop profile (`settings_table.local_owner_uid`) or by reading the phone DB after sign-in.
- **`adb install -r` keeps the old sign-in.** After any reinstall, run `phone.ps1 check` before the first tap.
- **`pm clear com.example.voyager`** is the phone's baseline reset (wipe + sign out). Use it only after `phone.ps1 check` passes and the outbox is drained (`pending_uploads_table` = 0 in the pulled DB). Like `reset.ps1`'s sync gate, it must not throw away unsynced QA data you still need.
- **No real Google sign-in.** Continue with Google is visible on Android (`login_page.dart:138`). It stays MANUAL-ONLY, as on desktop.
- **Don't change the phone's global state and leave it.** Font scale, display size, rotation lock, airplane mode, Doze, permissions, timezone, dark mode and developer options are all set by `adb`. Every phase that changes one restores **Juno's own value** at the end (PROGRESS.md §1b), and the session log records the restore (the M0 toolbox lists the undo for each).
- **Juno keeps the laptop.** The phone sits beside it on USB; nothing runs on the laptop's screen. Nothing in this plan needs the Windows foreground except the desktop half of the sync plan, which has its own rules.

### SESSION WORKFLOW

1. Read the files above.
2. Pick the first Not Started phase (unless Juno names one) and set it to In Progress.
3. **Phone SESSION START** (M0 builds it): the phone shows as `device` in `adb devices` → Do Not Disturb on, screen kept on → `phone.ps1 check` → install or reuse the debug build → sign in (fresh account with sign-up, or reuse one) → `phone.ps1 check` again, which must report the QA UID → check the standard configuration below.
4. Work through the phase's checklist and all five dimensions. Tick items as you go, and log bugs as you find them, not at the end.
5. Before finishing: set the phase to Done (or leave it In Progress with exactly where you stopped), update PROGRESS.md (phase log, accounts, test data, quirks, handoff), and tell Juno the next phase and the bug count by severity.
6. **Phone SESSION END**: wait for the outbox to drain → sign out in the app (Settings → Account) → `pm clear` → `phone.ps1 check` says `signed out` → restore Juno's value for every global setting the phase changed → restore Do Not Disturb and `stayon`. Report the count on PROGRESS.md §6b's deferred list.

### Standard test configuration (phone)

- **Device:** Juno's OnePlus 12R (see DEVICE above). Record its real size and density in M0 with `adb shell wm size` / `wm density`. It should be the **compact** shell (below 600 dp, `window_size_class.dart`). The emulator figures this plan was written with were 1080×2400 at 420 dpi (411×914 dp); where a phase quotes them, use the phone's.
- **Orientation:** portrait, auto-rotate off (`settings put system accelerometer_rotation 0`), unless the phase tests rotation.
- **App theme:** Dark + Scatter (the app defaults; the same SQL check as desktop: `theme_mode='dark'`, `geometric_wave_scatter_mode=1`, `geometric_wave_enabled=0`, `geometric_texture_scale=15.0`). Each phase spot-checks Light once. M21 is the full Light pass.
- **System:** gesture navigation, font scale 1.0, default display size, system dark mode **on** (so the system bars match). English (US) locale. Gboard as the keyboard.
- **Build:** debug APK from the working tree. Record `git log -1 --oneline` and `git status --short lib/` in the session log, as on desktop. M23 also needs a release (or profile) build.

### Practical notes

- **Coordinates are physical pixels** (the phone's `wm size`, from PROGRESS.md §1b), the same as `phone.ps1 shot` PNGs. Prefer `phone.ps1 ui` for text targets. Flutter exposes little to UI Automator, so check M0's result before relying on it; the VM-service `find` (desktop `vm.ps1`) is the better locator once M0 connects it to the phone.
- **Look at a screenshot after every meaningful action.** The background animates, so two shots of the same state differ there.
- **Data checks are read-only.** Pull the DB **with its WAL**: `adb exec-out run-as com.example.voyager cat files/voyager.sqlite > …`, the same for `voyager.sqlite-wal` and `-shm`, into a scratch folder, then open it read-only in Python. A pull without the WAL misses recent writes. M0 wraps this in a script.
- **Errors:** check the `flutter run` / attach output and `adb logcat` (filter `flutter`, `AndroidRuntime`, `FATAL`) for `EXCEPTION CAUGHT`, `RenderFlex overflowed`, `Another exception`, ANRs and native crashes after each flow. A FlutterError is a bug even if the UI looks fine. The app's error log lives in the app's documents directory on Android (`app_data_directory.dart`); M0 records its path.
- **"Survives restart"** on the phone means `am force-stop` → relaunch, then re-check the UI and the DB. **"Survives process death"** is different and matters more on Android: Home → `am kill com.example.voyager` (it kills only a backgrounded app) → reopen from Recents. **"Cold re-login"** = sign out → `pm clear` → sign in again → wait for the startup pull.
- **HLD docs** are listed per phase. A mismatch between the HLD and the app is worth logging. Many HLDs have an Android paragraph; read it.
- **Bug severity:** as on desktop (Blocker, Major, Minor, Cosmetic). Tag mobile bugs `[M<phase>]` in the title, e.g. `### BUG-384 [M5] …`. **Next bug ID: BUG-687.** **Next free account: qa-131**.

### The five dimensions (mobile)

Every phase ticks this sweep, or notes "n/a + why":

- **D1 Functional:** every control on the page does what its label says, by touch; the happy path end to end on the phone.
- **D2 Data integrity:** each create/edit/delete is in the pulled SQLite DB and survives force-stop → relaunch **and** process death. The outbox drains (`pending_uploads_table` → 0). A cold re-login restores it. No duplicates, no orphans, no stray soft-deletes. Where the desktop can see the account (any QA profile signed in), spot-check that the change arrived there too. The full two-device work is in the sync plan.
- **D3 Visual/layout:** run in Dark + Scatter at the standard size, and check every phase at these sizes too:
  - **small phone:** `wm size 720x1280` + `wm density 320` (360×640 dp, the bottom nav's design width);
  - **landscape:** rotate; at 914 dp wide this is the **expanded (desktop) shell** with the rail, so the page switches composition mid-session;
  - **tablet:** `wm size 1600x2560` + `wm density 320` (800 dp, expanded shell in portrait);
  - **font scale:** 1.3 and 2.0 (`settings put system font_scale …`);
  - **soft keyboard open:** every form with the keyboard up. Nothing the user needs may be hidden under it (`adjustResize`), and the focused field must scroll into view;
  - **system insets:** the status bar, the gesture bar and the display cutout (the phone's real one).

  Also check truncation of long titles and the empty states. Watch for `RenderFlex overflowed`. Undo each `wm`/font change afterwards (`wm size reset`, `wm density reset`, `font_scale 1.0`).
- **D4 Touch, Back and soft keyboard** (replaces desktop "keyboard-only"):
  - every control reachable by touch, with no hover-only or right-click-only action left without a touch equivalent (long-press, a visible button, a menu);
  - touch targets at least 48 dp (`kMinTouchTarget`, `touch_target.dart`);
  - taps near the screen edges and the gesture bar land on the control, not the system;
  - scroll, fling, swipe, drag-reorder and pinch where the page has them;
  - **Back** (gesture and `phone.ps1 key 4`) at every depth: it closes the top sheet, dialog, menu or sub-view first, never loses a draft silently, and only leaves the app from the home section (`_handleSystemBack`, `app_shell.dart`);
  - soft keyboard: the IME action (Next / Done / Send) does something sensible, tapping outside dismisses the keyboard where expected, and Enter in a multi-line field inserts a newline;
  - **hardware-keyboard spot check** once per phase: send real key events with `input keyevent` / `input keycombination` (there's no host keyboard on the phone). Vim (Settings → Vim keybindings), Ctrl+Enter submit (`ctrl_enter_to_submit_scope.dart` treats Ctrl the same on Android) and Esc should behave as on desktop. The shell shortcuts (Ctrl+Tab, Ctrl+/) are **off** on Android by design (`shell_keyboard_shortcuts.dart:13`), so confirm they do nothing harmful.
- **D5 Failure cases and lifecycle:**
  - invalid input (empty, whitespace-only, negative/huge numbers, bad dates);
  - very long input (5,000+ chars, a 300-char word, emoji/CJK/RTL). `adb shell input text` can't type spaces or most symbols, so put text on the clipboard (VM eval of `Clipboard.setData`, from M0) and paste with long-press → Paste;
  - rapid repeated taps (double-tap Save, 20 fast toggles);
  - **interruptions, the phone's own list:** Home mid-edit, switching to another app and back, process death while backgrounded, force-stop mid-edit, rotation mid-edit, a notification shade pull, an incoming call (no `adb emu` on the phone: goes on PROGRESS.md §6b's deferred list), screen off/on (`input keyevent 26`; **deferred while a screen lock is set**), Doze (`dumpsys deviceidle force-idle`);
  - **real offline:** airplane mode (`cmd connectivity airplane-mode enable`), or Wi-Fi and data off (`svc wifi disable; svc data disable`). Unlike the desktop's Dev → Force offline, this cuts weather and sign-in too;
  - permission denied (notifications, location, camera);
  - empty/no-data states.

---

## 0. Background for every phase

### 0.1 What's the same, and what isn't

The app is one Flutter codebase. On Android:
- the **shell** switches to the compact composition below 600 dp: a 48 dp status strip (clock, weather, connectivity, sync activity, inbox bell), one pane, and `ShellBottomNav` with **four destinations plus More** (a sheet listing the rest, in the user's nav order). At 600 dp and up (landscape, tablets) it's the desktop rail;
- **Journal, Dreams, Workout, Calendar's day grid and the reminder sticky stack** have their own compact layouts (`isCompactWidth`). Journal and Dreams show the list and the editor one at a time, and register **Back interceptors** so Back closes the editor first;
- **sheets** always drag to dismiss and show a grab handle on Android (`voyagerSheetDrags`, `glass_surface.dart:193`; VOYAGER_SHEET_DISMISS_HLD.md), where desktop drags only some kinds;
- the **app's autocorrect and snippet auto-expansion** drop their "typed on a hardware keyboard" requirement on Android (`autocorrect_session.dart:843`, `snippet_session.dart:556`; SNIPPET.md §7), so they act on soft-keyboard input. That's a different input path from anything desktop tested;
- **Firestore and Firebase Storage run on the native Android SDKs.** Windows runs Firestore on the C++ SDK and media through `FirebaseRestMediaStorage` (`providers.dart:281`). Weather goes through the `cloud_functions` plugin, not the Windows HTTP callable (`providers.dart:724`). Same Dart above, different plumbing below.

### 0.2 Code that behaves differently on Android (the sweep)

Every `isAndroid` / `isWindows` / `isCompactWidth` / `defaultTargetPlatform` branch in `lib/`, as of this plan. Each is tested in the phase named.

| Where | What differs on Android | Phase |
|---|---|---|
| `app_shell.dart` | Compact shell, status strip, bottom nav + More, system Back handling, `SystemNavigator.pop` at home | M2 |
| `shell_bottom_nav.dart` | Four items + More sheet; rail order and hidden pages reused | M2 |
| `shell_keyboard_shortcuts.dart` | Shell shortcuts off on Android | M2 |
| `shell_page_transition.dart` | No rail gutter in compact | M2 |
| `glass_surface.dart` | Every sheet drags to dismiss with a handle; Android-specific sheet route | M2, each page |
| `login_page.dart` | Google button shown; no autofocus on the e-mail field | M1 |
| `firebase_auth_repository.dart` | Windows-only auth path skipped | M1 |
| `voyager_app.dart` | Lifecycle: on resume, reminder engine refresh and auto-backup resume; on pause, auto-backup pause; pending edits flushed on inactive/paused/detached; Gaia push started once paired; no tray, window manager, folder backups or heat watch | M4, M19, M21, M22 |
| `reminder_os_notifier.dart` | `flutter_local_notifications` with **scheduled** alarms (exact if permitted, else inexact, both allow-while-idle), notification permission request, open system settings, launch-from-notification source key, real dismiss/cancel; `raisesDueAlertsInApp` is false | M4 |
| `AndroidManifest.xml` | Boot / package-replaced / timezone-changed receivers, exact-alarm and boot permissions, location, camera (no microphone), predictive Back (`enableOnBackInvokedCallback`), `adjustResize`, backup rules | M1, M4, M14, M18 |
| `device_registration.dart` | Registers as an Android device | M4 |
| `notification_inbox_popover.dart` | Dismiss buttons always visible, 48 dp slot (hover-revealed on desktop) | M4 |
| `scheduled_reminders_section.dart` | Row actions always visible (hover on desktop) | M4 |
| `reminder_sticky_stack.dart` | Compact layout | M4 |
| `secure_window.dart` | `FLAG_SECURE` through `MainActivity` while the vault is unlocked (blank screenshots and Recents thumbnail) | M4, M18 |
| `secure_clipboard.dart` | Android clipboard path for vault content | M4 |
| `photo_capture_screen.dart` | Camera capture with the ghost overlay, Android only (`photoCaptureSupported`) | M18 |
| `journal_page.dart`, `dream_journal_page.dart` | Compact list ↔ editor, Back interceptors | M5, M6 |
| `calendar_day_grid.dart` | Compact day grid | M8 |
| `calendar_event_panel.dart` | No refocus of Title after a picker on touch | M8 |
| `workout_page.dart` | Compact layout | M17 |
| `study_*_modal.dart`, `study_linked_deck.dart` | Android-only buttons in the name, move, move-destination and link-deck modals | M16 |
| `backup_list_dialog.dart` | Save a copy writes through the Android picker (bytes); no Show in folder | M21 |
| `settings_page.dart` | "Global hotkeys: Available on Windows only"; no Start with Windows, folder backups or heat watch | M21 |
| `auto_backup_service` (AUTO_BACKUP_HLD §6.1, §8) | Runs in the foreground only; backups in app-private storage, **wiped on uninstall**; excluded from Android Auto Backup | M21 |
| `app_sounds.dart` | Sounds through `audioplayers` (Windows has its own path) | M21 |
| `media_file_store.dart`, `app_data_directory.dart` | Android storage paths; no dev profiles | M0 |
| `hotkey_service.dart` | No-op hotkeys | M2 |
| `caps_lock_state.dart` | No Caps Lock mark | M3 |
| `providers.dart` | Native Firebase Storage; weather through the `cloud_functions` plugin | M21, M22 |
| `gaia_page.dart`, `gaia_providers.dart`, `gaia_status_tab.dart` | The phone is a Gaia **remote client** of a desktop beacon: pairing, remote commands, Status-tab actions, push; no local runs, drag-reorder or F2 | M19 |
| `features/gaia/host/gaia_flash.dart`, `gaia_control_showcase.dart` | Platform checks in Gaia's flash and control showcase | M19 |

### 0.3 Features the desktop audit never covered

From `git log` since the desktop audit's last phase (28B, 2026-10-20) and the HLDs, checked against `TEST_PLAN.md` and `MULTI_DEVICE_SYNC_TEST_PLAN.md`. Gaia has its own trail (the GAIA_*_HLD §§ live passes and `GAIA_REMAINING_TESTS.md`). For everything else below, no QA phase names it, so this plan tests it on the phone. Juno may also want a desktop pass.

| Feature | Commit / doc | Phase |
|---|---|---|
| Counter statistic (− / + only, carries over, day log) | `COUNTER_STATISTIC_HLD.md`, `counter_controls.dart` | M10 |
| Rankings repeat counter | `RANKINGS_COUNTER_HLD.md` | M14 |
| Sounds (complete / save / log) and the Sounds switch | `473551ac`, `app_sounds.dart` | M21 |
| Timezone change handling; stale-day UI refresh | `42b6efda`, `efa04a45` | M4, M7, M8, M22 |
| Default journal / list / calendar switching | `79f5c468` | M5, M7, M8 |
| Calendar current-date capsule | `c26c586f` | M8 |
| Delete toast changes | `a4f64972` | M20 |
| Global inbox opens Analytics; inbox performance | `c8607d8c`, `48852a2a` | M4 |
| On This Day 31-day fixed period | `e115d85a` | M5 |
| Journal hotkey opens today's entry (desktop), and the "journal start time" fixes | `cbdde752`, `91d6cf75` | M5 (the phone's equivalent path) |
| Undo puts the caret at the change | `99bd8d07` | M3 |
| Photo series hide style, compare/playback fixes, padding, alignment fixes | `d7d2230f`, `cfa76786`, `9dc718ab`, `70fe806d` | M18 |
| Dropdown menu selector UI | `beafa745` | every phase (D1/D3) |
| Firebase SDK updates | `f0892ff4` | M22, sync plan |
| Gaia on the phone: chats, pairing, remote use, push, queue, projects, memory topics, history, fork/rewind/chapters, `/btw`, settings tabs | GAIA_*_HLD.md, `GAIA_REMAINING_TESTS.md` | M19 |

### 0.4 Manual-only on the phone (do not execute)

Add these to PROGRESS.md §6 in M0. Every desktop MANUAL-ONLY row still applies.

| Item | Why |
|---|---|
| Continue with Google on the phone | Real Google OAuth |
| Forgot password with an e-mail filled in | Sends a real e-mail |
| Links that open the browser or another app (`launchUrl`) | Opens real apps and Juno's real accounts on the phone; checking the link exists is fine |
| Juno's other apps and data on the phone: notifications, other apps, files outside Voyager's sandbox and `/sdcard/Pictures` test images | Juno's personal phone. Never open, tap or dismiss other apps' notifications. Push test images only into a `Pictures/VoyagerQA/` folder, and delete it at phase end |
| Gaia prompts that reach a real model, and remote `sleep` / `shutdown` that would act on Juno's laptop | Real cost; real power actions. Use the dummy replies (`/msg1`, `/card1`, …) and a desktop beacon in a QA profile. Cancel any power countdown, as the Gaia passes did |
| The real-device pass (§ at the end): what's left of it | Needs Juno's hands (a call, travel, voice) |

---

## Phase list

| # | Phase | Desktop reference | Status |
|---|---|---|---|
| M0 | Setup: phone, harness, background operation (redo on the OnePlus 12R) | Phase 0 | Done |
| M1 | Install, first run, auth & account lifecycle | P1 | Done |
| M2 | Phone shell, navigation, Back, rotation & sheets | P2 | Done |
| M3 | Text input on the phone: soft keyboard, autocorrect, snippets, formatting, images | P3, P4 | Done |
| M4 | Notifications, reminders, inbox, Secure Notes & devices | P6 (+ P5's reminder parts) | Done (gaps on its Status line) |
| M5 | Journal | P7 | Done (gaps on its Status line) |
| M6 | Dream journal | P8 | Done (gaps on its Status line) |
| M7 | To-Do | P9 | Done (gaps on its Status line) |
| M8 | Calendar | P10 | Done (gaps on its Status line) |
| M9 | Search | P11 | Done (gaps on its Status line) |
| M10 | Analytics, trackers & counter statistic | P12 | Done (gaps on its Status line) |
| M11 | Finance A–C | P13, P14, P15 | Done (gaps on its Status line) |
| M12 | Life tracker | P16 | Done (gaps on its Status line) |
| M13 | LeetCode | P17, P18 | Done (gaps on its Status line) |
| M14 | Rankings, map & repeat counter | P19A, P19B | Not Started |
| M15 | Jobs | P20 | Not Started |
| M16 | Study | P21, P22 | Not Started |
| M17 | Workout | P23 | Not Started |
| M18 | Photos: vault, camera capture, ghost, FLAG_SECURE, playback, compare, alignment | P28A, P28B | Not Started |
| M19 | Gaia on the phone | GAIA_*_HLD passes, `GAIA_REMAINING_TESTS.md` | Not Started |
| M20 | Trash, soft delete & undo | P24 | Not Started |
| M21 | Settings, theming & data management (full Light pass) | P25 | Not Started |
| M22 | Sync, offline, lifecycle & Dev page (one device) | P26 | Not Started |
| M23 | Performance, memory, stability & release build | — | Not Started |
| M24 | Accessibility: TalkBack, font scale, contrast, targets | — | Not Started |
| FV-M | Fix verification: app changes made during this audit | FV | Not Started |
| M25 | Final review | P27 | Not Started |

Keep this table and each phase's **Status** line in sync. M1–M3 come first because every later phase leans on the shell, Back and text input working. After that the order is free, except M19, which needs a desktop beacon (see its prerequisites). Run the sync plan after M22.

---

## Phase M0 — Setup: phone, harness, background operation
- **Status:** Done (redo on Juno's OnePlus 12R, 2026-11-22, qa-129). Each item's phone result is marked "Phone:"; the first run's results stay after it as "Emulator:" (reference only). Deferred to PROGRESS.md §6b: reboot and screen off/on (pattern lock), incoming call. adb permission changes work since Juno turned on OxygenOS's "Disable permission monitoring" (20:50). Bugs: BUG-385 (Major), BUG-386 (Minor); BUG-384 reproduced.
- **Redo notes:**
  - **What carries over:** the harness scripts and how they work (vm.dart reads the app's files over adb, `find` beats UI Automator, `type`/`clip`, the guard, login retries), the BUG-384 finding, and account qa-129 (already in `phone_accounts.txt`; reuse it or sign up qa-130). Re-check each item on the phone anyway. Paths and journal mode can differ by Android version.
  - **First, without touching anything:**
    - `adb devices` → the serial (`unauthorized` → ask Juno to accept the prompt);
    - model, `ro.build.version.release`, the OxygenOS build;
    - `wm size` / `wm density` → dp width;
    - `pm list packages com.example.voyager` (if it's installed: `dumpsys package com.example.voyager` for the version and install time);
    - the lock state (`locksettings get-disabled`);
    - the default keyboard;
    - **Juno's current values for every setting the toolbox changes**: font scale, display size/density, rotation (`accelerometer_rotation`, `user_rotation`), `cmd uimode night`, airplane/Wi-Fi/data, `auto_time`, `auto_time_zone`, the timezone, `always_finish_activities`, `stay_on_while_plugged_in`, `zen_mode`, the navigation mode, the locale.

    Write them all into PROGRESS.md §1b, replacing the emulator facts (keep the emulator's `-gpu host` crash note under an "Emulator (not used)" line).
  - **Then convert the harness** (`qa/` only):
    - `phone_launch.ps1`: the hardcoded `emulator-5554` becomes the phone's serial, kept in one place;
    - adb calls: add `-s <serial>` wherever a second device (the emulator) could ever be attached;
    - `phone_session_start.ps1`: no emulator boot; wait for the phone as `device`; DND on after recording `zen_mode`; `svc power stayon usb`;
    - `phone_session_end.ps1`: restore DND and `stayon`; drop `-Shutdown` / `adb emu kill`;
    - `phone_standard.ps1`: split into "standard for testing" (session start) and "restore Juno's values" (session end), since the two differ on a real phone;
    - the toolbox's `adb emu` rows become the substitutes in the DEVICE section;
    - test images go to `/sdcard/Pictures/VoyagerQA/`.
  - **Add PROGRESS.md §6b "Deferred until the screen lock is off"** (phase, item, why). Seed it with the toolbox's reboot and screen off/on rows if a lock is set, and the incoming call.
- **Goal:** everything the later phases assume, verified once and written into PROGRESS.md (a new "§1b Phone environment" section and a phone column in the account table).
- **Checklist:**
  - [x] **Headless boot** (on the phone: **Connection** instead. `adb devices` shows the phone as `device` in the "Charging this device" USB mode, `phone.ps1 shot` gives a real frame, and the laptop's RAM/CPU with no emulator is recorded): `emulator -avd Medium_Phone_API_37.0 -no-window -no-audio -no-boot-anim` (full path in memory `android-emulator-location`), then `adb wait-for-device` and poll `getprop sys.boot_completed`. Record the boot time and the host RAM/CPU it takes. Check that a window-less emulator still renders (`phone.ps1 shot` gives a real frame) and that hardware acceleration is on (`emulator -accel-check`). → Phone: serial `f324d872` shows as `device` in "Charging this device"; `phone.ps1 shot` gives real 1264×2780 frames. Laptop with no emulator: 9.1 GB of 31.1 GB RAM free, CPU 1%. → Emulator: Boot 24–33 s; 5.4 GB RAM, ~10% CPU idle; WHPX on; window-less frames are real. **Boot with `-gpu host`**: the default software rendering crashed qemu 4 times.
  - [x] **Juno keeps the laptop:** with the emulator headless and a phase-like workload running (install, launch, 50 taps, screenshots), confirm the Windows foreground never changes and nothing steals focus. Note how the system feels under load, and whether `voy.ps1 awake on` (or `awake.ps1`) is needed to stop the laptop sleeping mid-run (the emulator pauses when the host sleeps). Also set `svc power stayon true` so the phone's own screen doesn't time out. → Phone: 50 taps + 10 shots in 47 s, free RAM 6.4 GB, CPU 1%. The foreground changed once, logged by process: Juno switching from the IDE to FreeTube, not the harness. Session start sets `stayon usb` (Juno's own Stay awake is already on). → Emulator: 50 taps + 10 shots, foreground never changed. On AC no sleep; on battery (3 min sleep) use `voy.ps1 awake on`. `stayon` set.
  - [x] **Image type:** Google Play or Google APIs? (`getprop ro.build.flavor`, `adb root`.) Record whether `adb root` works. Without root, setting the clock and timezone needs another route: try `settings put global auto_time 0` and `auto_time_zone 0`, then `cmd alarm set-time` / `service call alarm` / `setprop persist.sys.timezone`, and record what works. M4, M7, M8 and M22 need a timezone change, and ideally a clock change. → Phone: `user` build, no `adb root`, Play services 26.45 + Play Store. Timezone (`cmd alarm set-timezone`) and clock (`cmd alarm set-time <ms>` with `auto_time 0`) work without root, as on the emulator; session end restores Juno's timezone from `qa/logs/phone_juno_state.txt`. → Emulator: Google Play, `user` build, no `adb root`. Timezone: `cmd alarm set-timezone`; clock: `cmd alarm set-time <ms>` with `auto_time 0` (ms computed on the host). Both work without root.
  - [x] **Build and install:** `flutter build apk --debug` and `adb install -r`, or `flutter run -d emulator-5554` in the background. Record the time a warm build takes. Juno's own `flutter run` on Windows must be left alone (PROGRESS.md quirks): building an APK doesn't touch the Windows debug exe, but check for clashes in `build/`. → Phone: Gradle 83 s + install 9.5 s; session start 134 s including that first build. No clash with Juno's `flutter run -d windows`. → Emulator: Warm APK build 88 s, install 3 s, no clash with Juno's `flutter run -d windows`. It builds Juno's working tree: use `-Attach` when that doesn't compile.
  - [x] **VM service on the phone:** a `phone_launch.ps1` (new, in `qa/harness/`) that runs `flutter run -d emulator-5554 --debug` (or `flutter attach`) in the background, writes the VM URI to `qa/logs/vm_uri_phone.txt` and the log to `qa/logs/run-phone-<timestamp>.log`. Then make `vm.ps1` and `evalc.ps1` accept `-Profile phone` (or a `-VmUri`), so `whoami`, `find`, `shot`, `eval` and seeding through the app's repositories work on the phone as on desktop. Verify: `vm.ps1 -Profile phone whoami` reports the QA account. → Phone: `phone_launch.ps1` targets the serial in `phone_serial.txt`; `vm.ps1 -Profile phone whoami` reported qa-129. `-Attach` after process death: 6 s. → Emulator: `phone_launch.ps1` (+ `-Attach`); `vm.ps1`/`evalc.ps1 -Profile phone` with no new flag (vm.dart reads and writes the app's files over adb). `whoami` reported the QA account.
  - [x] **Locating targets:** compare `phone.ps1 ui` (UI Automator) with the VM-service `find` on three pages. Record which works. If `find` works, add `phone.ps1 tapf <text>` (find + tap through the guard). → Phone: on Journal `find` listed 16 targets in 0.9 s (tooltips included), UI Automator 6 in 2.5 s; To-Do and the More sheet the same. `find`/`tapf` stay the locator. UI Automator is still needed for system dialogs (it read the notification permission prompt; `find` only sees Flutter). → Emulator: `find` beats UI Automator (tooltips, keys; 0.4 s vs 3 s). `phone.ps1 tapf` added.
  - [x] **Typing:** `phone.ps1 text` can't send spaces (it joins arguments) or most symbols. Add a guarded `phone.ps1 type "<text with spaces>"` (escape spaces as `%s` for `input text`) and a clipboard setter by VM eval. Confirm both into a journal body. → Phone: `type` landed all 51 characters (spaces and symbols) in a journal title; `clip` pasted emoji, Chinese/Japanese and Hebrew into the body. **Phone Link copies the phone's clipboard to Juno's Windows clipboard**, so `clip` overwrites it (warning in `phone.ps1` help). → Emulator: `phone.ps1 type` and `clip` added; both confirmed into a journal body (paste through Gboard's clipboard chip).
  - [x] **DB pull:** `phone_db.ps1` (new) copies `voyager.sqlite` with its `-wal`/`-shm` through `run-as` into `qa/logs/phone_db/` and prints a read-only `sqlite3` URI. Verify that a row typed 1 s ago shows up. → Phone: pull 1.3 s, still `journal_mode=delete`; the row typed just before was in the copy. → Emulator: `phone_db.ps1`. No WAL on Android (`journal_mode=delete`). A row typed 1 s before was in the pull.
  - [x] **Paths:** record the phone's data directory, media directory, backups directory (AUTO_BACKUP_HLD §8.1 says `files/backups`), drafts/prefs files, session checkpoints, Firestore cache and the app error log, as in PROGRESS.md §1 Storage. → Phone: same paths as the emulator (PROGRESS.md §1b Storage), re-checked. → Emulator: PROGRESS.md §1b Storage on the phone.
  - [x] **Logs:** `adb logcat -c` at session start, then a background `adb logcat -v time` to `qa/logs/logcat-<timestamp>.txt`. Grep patterns for FlutterErrors, `FATAL EXCEPTION`, `ANR in com.example.voyager`. → Phone: **FlutterErrors don't reach logcat on this phone**: they are only in the run log and `app_flutter/voyager_errors.log`, where BUG-385/386 showed up. The full logcat ran ~2 MB a minute, so the recorder is now `*:E flutter:V`. → Emulator: In `phone_session_start.ps1`; patterns matched real errors (BUG-384 came from the app error log).
  - [x] **Sign-in for QA:** a guarded `phone_login.ps1 -Email … [-SignUp]` (types into the login page through `phone.ps1`, refusing a non-QA e-mail), then adds the account's UID to `phone_accounts.txt` and runs `phone.ps1 check`. → Phone: `phone_login.ps1` signed qa-129 in (twice, the second at 20:43). → Emulator: `phone_login.ps1` (qa-129 signed up, then signed in through it).
  - [x] **Session start/end scripts:** `phone_session_start.ps1` and `phone_session_end.ps1`, matching the desktop ones: check, pull and assert outbox 0 before any `pm clear`, print `SIGNED-OUT` at the end. → Phone: both end to end twice: start 134 s with the first build, end 8 s with outbox 0. **OxygenOS refused `pm clear`** then, so session end uninstalled (it works since Juno's switch, 20:56); `SIGNED-OUT`, and Juno's DND (0), Stay awake (15) and timezone were back both times. → Emulator: Both run end to end several times (start 51 s, end 8 s).
  - [x] **Device-state toolbox:** verify each command once and record it, with its undo, in PROGRESS.md §1b: → Phone: run once each: rotation (landscape is 794 dp, so the expanded shell with the rail), size/density/font, dark mode, airplane and Wi-Fi/data (network back ~2 s after), Doze, App Standby (backgrounded), kill, force-stop, "Don't keep activities", notification and alarm reads, test images, timezone, clock, DND, `stayon`. **Permissions:** OxygenOS refused `pm grant/revoke`, `appops set` and `pm clear` until Juno turned on "Disable permission monitoring" at 20:50 (2026-11-22); since then `pm grant/revoke` (POST_NOTIFICATIONS, CAMERA, ACCESS_FINE/COARSE_LOCATION), `appops set SCHEDULE_EXACT_ALARM deny|allow`, `appops reset` and `pm clear` all work, read back by `dumpsys package` / `appops get`. Two catches: a revoke kills the app (as on any Android; `phone.ps1 launch` + `phone_launch.ps1 -Attach` after), and `appops set` on CAMERA / COARSE_LOCATION returns ok but stays `allow` (tied to the runtime permission): use `pm revoke` for those. The app's own system prompt also works (UI Automator reads it, `phone.ps1` allows the tap). Reboot and screen off/on are in §6b (pattern lock); location and camera are the real ones (M14, M18). → Emulator: Every row run once; commands, undo and caveats in PROGRESS.md §1b (App Standby needs the app backgrounded; `geo fix` unconfirmed until an app asks for location, M14).
    - rotation: `settings put system accelerometer_rotation 0` + `user_rotation 1` (undo `user_rotation 0`);
    - size, density and font scale (`wm size` / `wm density` / `font_scale`, undo `reset` / `1.0`);
    - system dark mode: `cmd uimode night yes|no`;
    - airplane mode, `svc wifi`, `svc data`;
    - Doze: `dumpsys deviceidle force-idle` / `unforce`, `dumpsys battery unplug` / `reset`;
    - App Standby: `am set-inactive com.example.voyager true`;
    - process death: `am kill`. Force-stop: `am force-stop`;
    - "Don't keep activities": `settings put global always_finish_activities 1` (undo 0);
    - notifications: `dumpsys notification --noredact` (read-only check of what's posted), `cmd notification` to expand the shade;
    - alarms: `dumpsys alarm` filtered on the package (see what's scheduled);
    - permissions: `pm grant|revoke com.example.voyager android.permission.POST_NOTIFICATIONS`, `appops set com.example.voyager SCHEDULE_EXACT_ALARM allow|deny`, the same for CAMERA and location;
    - location: (emulator: `adb emu geo fix <lon> <lat>`) phone: the real GPS; see DEVICE for what not to record;
    - camera: the phone's real front and back cameras;
    - test images: `adb push qa/data/img01.png /sdcard/Pictures/VoyagerQA/`, then a media scan broadcast so the picker sees them;
    - reboot: `adb reboot` + boot wait (deferred while a screen lock is set);
    - a phone call: (emulator: `adb emu gsm call` / `gsm cancel`) phone: none, goes on §6b's list;
    - Do Not Disturb: `cmd notification set_dnd on|off` (+ `settings get global zen_mode` to record Juno's);
    - screen kept on: `svc power stayon usb|false`.
  - [x] **FCM:** confirm the image has Google Play services, so Gaia's push (M19) can arrive. The 2026-10-31 Gaia passes got an FCM token on this AVD (qa-124 notes). → Phone: the app got a 142-character FCM token. → Emulator: Play services present; the app got an FCM token.
  - [x] **Desktop beside the phone:** confirm a desktop QA profile (`-Profile qa`) can run at the same time as the emulator without starving it. The sync plan needs both. → Phone: not re-run: the phone uses no laptop RAM or CPU, and RAM was the only limit found on the emulator. → Emulator: Profile `qa` ran beside it fine; RAM is the limit (stop the Gradle daemon, shut the emulator down between sessions).
  - [x] Write the §0.4 rows into PROGRESS.md §6, and replace its "Android / compact layout: Out of scope" row with a pointer to this plan. → Emulator: Done.
- **Skipped/blocked:** reboot and screen off/on (lock), incoming call: in PROGRESS.md §6b. "Desktop beside the phone" not re-run (no laptop load).

---

## Phase M1 — Install, first run, auth & account lifecycle
- **Status:** Done (2026-11-24 17:01–18:15, Juno's OnePlus 12R, debug APK of `33a2fd84` + uncommitted `lib/features/gaia/companion/gaia_text_field_studies.dart`). Accounts qa-130 (new; password now `qavoyager2027`) and qa-129 (reused for the account switch). Bugs: BUG-387 (Major), BUG-388, BUG-389, BUG-390, BUG-391 (Minor); BUG-384 and BUG-386 reproduced. At 17:23 Juno's working tree stopped compiling (Gaia `temporaryAt`), so `flutter attach` couldn't connect after the first force-stop: from then on input went through `phone.ps1` with UI Automator (`phone.ps1 ui`) for targets and `voyager_errors.log` for errors; no VM `find`/`eval`. Nothing new deferred to §6b.
- **Desktop reference:** P1 (BUG-003, BUG-004, BUG-005, BUG-010, BUG-011, BUG-012 were found there and in P2; re-check the fixed ones from the phone).
- **Scope:** a fresh install, the login page in compact, sign-up/sign-in and their errors, every page's first visit on the phone, the startup page, sign-out, change password, relaunch signed in vs signed out, reinstall and uninstall behaviour. **Deferred:** shell mechanics → M2; Settings in general → M21.
- **HLD docs:** PLAN.md, PRODUCT.md, SESSION_RESUME_HLD.md, GAPS.md, AUTO_BACKUP_HLD.md §8 (uninstall and Auto Backup)
- **Flows:**
  - [x] Fresh install (`pm clear`, or uninstall + install): splash/launch theme → login page. **No permission prompt** should appear before the user does something that needs one. Record exactly when the app first asks for notifications. → Splash: the Voyager icon on black, then the dark login page (after uninstall + install too). No prompt at first launch, after sign-up, or on the first visit to every page; `POST_NOTIFICATIONS` stayed `granted=false` all session. The only notification UI is Settings → Account "Notifications are off … Open settings". The app never asked during M1 (M4 owns the first ask).
  - [x] Login page at 411 dp and 360 dp: card fits, nothing under the status bar. Tapping the e-mail field raises the keyboard and the password field and Sign in button stay reachable (scroll or resize). The e-mail field is **not** autofocused on Android (`login_page.dart:161`). Sign in ↔ Create account keeps the typed values. → Not autofocused ✓; the toggle keeps both values ✓. At 361 dp without the keyboard it fits. **BUG-387:** the card doesn't scroll: with the keyboard up and an error line it overflows by 23 px (Create account clipped), at 360×640 dp by 165 px (Sign in, Google, Create account and the error line under the keyboard), at font 2.0 by 96 px, and in landscape by 87 px with no keyboard; with the keyboard up the card slides under the status bar.
  - [x] IME: the e-mail field offers the e-mail keyboard and Next moves to the password; the password field is obscured and Done/Go submits. Gboard's password-manager suggestions don't break the field. → **BUG-388:** e-mail field is plain text with autocorrect (`0x8001`) and its ✓ is Done, which submits ("Email and password are required.") and jumps to Password. Password: obscured, `0x80081`, ✓ submits ✓. Gboard offered no password-manager suggestions.
  - [x] Sign-up (fresh qa account) → lands on the first page. The same error messages as desktop P1 (empty, bad e-mail, weak password, existing account); wrong password and unknown e-mail give the shared failure line; a padded e-mail is trimmed. → qa-130 signed up with "  voyager-qa-130@example.com  " (trimmed; `whoami` = qa-130) → Journal. Errors identical to P1. Wrong password and unknown e-mail both give **"Incorrect email or password."** on Android (desktop said "Sign in failed. Check your email and password, then try again."; Android's Firebase returns `invalid-credential` for both, `firebase_auth_errors.dart`), still one shared line.
  - [x] Double-tap Sign in → one sign-in. Turn on airplane mode, then sign in → a clear offline error, no hang. Then airplane off → retry works. → Double tap on Sign up and on Sign in: one attempt each (one account, one discard dialog). Airplane: "Network error. Check your connection and try again." within 13 s, no spinner left; airplane off → the retry signed in.
  - [x] Continue with Google is **shown** (check only; MANUAL-ONLY to tap). Forgot password with an empty e-mail → the validation message. → Shown; "Enter your email to reset your password." ✓.
  - [x] First visit to every page through the bottom bar and More: no crash, no FlutterError, sensible empty states. Same list as desktop P1, plus **Photos** and **Gaia**. → All 17 (Journal, Dreams, To-Do, Calendar, Search, Analytics, Finance, Life, LeetCode, Rankings, Jobs, Study, Workout, Photos, Gaia, Demo, Settings) opened without a crash; empty states sensible ("No dreams logged yet.", "Create your first list", "No categories yet", "Nothing here yet", Workout's starter exercises, "No chats yet…"). FlutterErrors: **BUG-390** (Calendar 164 px, LeetCode 76 px, Jobs 15 px right overflows); **BUG-391** (Life's first-run labels overlap); Search autofocuses and raises the keyboard, which fires BUG-386. Journal's header on the fresh account shows only a chevron until the first entry (then "Journal 1"; the M0 lead).
  - [x] Startup page First / Last seen / Custom on the phone: after force-stop, after process death, after sign-in. → First → Journal after sign-up and after qa-129's sign-in; Last seen → Finance after force-stop, Rankings after process death; Custom (To-Do) → To-Do after a force-stop from Finance and after qa-130's sign-in on a device holding qa-129 (BUG-011 holds). DB `startup_page_mode`/`custom_startup_page`/`last_seen_nav_page` matched each time.
  - [x] Relaunch signed in skips the login page, with no flash of it (`auth.isSettling` wait). Relaunch after sign-out shows it. → Force-stop and process-death relaunches: splash → background only → the page (screenshot bursts at ~1–3 s; `screenrecord` is refused on this phone). After sign-out, relaunch shows the login page.
  - [x] Sign out (Settings → Account) → login page. Then sign in to a **different** QA account on the same install: none of the first account's data shows, and none of it uploads to the second (desktop BUG-005's class). → Sign out: no confirmation, straight to the login page; qa-130's rows stay in the DB until the next sign-in. Signing in as qa-129 (with one signed-out change queued, BUG-389) raised "Discard unsynced changes? … 1 change(s) from the account signed in before…"; Discard and sign in → DB held only qa-129's M0 entry, no qa-130 entry/task/word, outbox 0. Signing back in as qa-130 pulled its entry and task back.
  - [x] Change password on the phone (record the new one in PROGRESS.md at once): the same validation cases as P1. → "Fill in both passwords.", "Password is too weak. Use at least 6 characters.", "New passwords do not match." as P1; wrong current gives **"Current password is incorrect."** (Android wording). Success via the ✓ in Confirm closed the dialog; qa-130 = `qavoyager2027` (PROGRESS.md §2), old password then rejected. Back with the dialog's keyboard up hides the keyboard first, the dialog stays.
  - [x] Sign in while the app is backgrounded halfway (Home during the spinner, back after 10 s): ends signed in or with a clear error, never stuck. → Signed in, on To-Do (Custom), qa-130's data pulled.
  - [x] Process death on the login page with typed text → relaunch: the fields may be empty, but no crash. → Fields empty, no crash, no FATAL in logcat.
  - [x] Reinstall over the top (`adb install -r`): still signed in, data intact (and `phone.ps1 check` first, per the rules). Uninstall + install: signed out, local data and **local backups gone** (AUTO_BACKUP_HLD §8.1), and the cloud copy comes back on sign-in. → `install -r`: guard ok (qa-130), signed in, entry/task intact, outbox 0. Uninstall + install: no `files/` or `shared_prefs/` at all (backups for both UIDs gone), login page, guard "signed out"; sign-in brought back the entry, task, Light theme and Custom → To-Do; a fresh `files/backups/<qa-130>/` only.
  - [x] First-run defaults on the phone: same values as desktop P1 (dark, scatter, accent). → `dark`, scatter 1 (lit 0.025), wave 0, scale 15, intensity 0.67, spread 1.1, focal (0.1, 0.5), floor 0.8, accent #7c9eff, 160 petals, fall 38.86, 2 minor colours: identical.
- **Five-dimension sweep:**
  - D1: the flows above, by touch.
  - D2: entry and task in SQLite at once, outbox 0 throughout; survived force-stop, process death, `install -r` and a cold re-login (uninstall + install); account switch left no foreign rows. No desktop profile holds qa-130, so no desktop spot-check.
  - D3: login page at 361 dp, 360×640 dp, landscape, font 2.0, with and without the keyboard (BUG-387); every page's first visit at 361 dp (BUG-390, BUG-391); To-Do at tablet size (expanded shell with the rail) and font 1.3: fine. Light spot-check: Settings, Journal, login page legible. Cutout and status bar: clear except BUG-387's card slide.
  - D4: Back hides the keyboard before closing a dialog; Back on the login page leaves the app (only page). Hardware keys: Tab (`keyevent 61`) moves Email → Password, Enter submits. The login buttons are 40 dp tall (140 px) by their semantics bounds: for M24's list. Settings' palette help still says "right-click one to replace every use of it" (M21).
  - D5: empty/invalid/weak/existing, 300-char e-mail (field scrolls; "Enter a valid email address."), double taps, airplane, Home mid-sign-in, process death, rotation with typed text (kept). Paste into the password field: the long-press menu has no Paste (BUG-389); Gboard's clipboard chip was left alone (it holds Juno's synced clipboard). Screen off/on and an incoming call stay on §6b.
- **Test data:** qa-130: 1 journal entry, 1 task, startup Custom → To-Do, Dark + Scatter (Light was tried and switched back). qa-129 unchanged.
- **Harness notes:** OxygenOS blacks out `screencap` while a password field has focus (use the VM `shot`, or hide the keyboard); `screenrecord` can't write its file; a swipe that starts on a palette swatch drags it instead of scrolling (swipe at x≈1235); Back on the login page leaves the app, so only hide the keyboard after `dumpsys input_method` shows `mInputShown=true`.
- **Skipped/blocked:** VM `find`/`eval` after 17:23 (working tree didn't compile); `phone.ps1 clip` paste test (needs the VM).

---

## Phase M2 — Phone shell, navigation, Back, rotation & sheets
- **Status:** Done (2026-11-24 19:31–20:37, Juno's OnePlus 12R, debug build of `972fd4d8` + uncommitted Gaia work in `lib/features/gaia/`; qa-130 reused)
- **Desktop reference:** P2. Desktop-only items there (window, tray, Ctrl+Tab, second instance) are n/a on the phone; this phase checks they're absent rather than broken.
- **Scope:** the compact shell (`_CompactShell`, `_CompactStatusStrip`, `ShellBottomNav`, More sheet), the system Back chain, predictive Back, page state across switches, the switch between compact and expanded shells (rotation, tablet size), sheets and dialogs on the phone, system insets, overlays (workout island, FPS counter, cache status), the weather button and forecast sheet, connectivity and sync indicators, and the desktop-only pieces that must be absent.
- **HLD docs:** DESIGN.md, BACKGROUND.md, VOYAGER_SHEET_DISMISS_HLD.md, SCOPE_SWITCHER_HLD.md, GLASS_BUTTON.md
- **Flows:**
  - [x] **Bottom bar** → Journal, Dreams, To-Do, Calendar + More; the selected item gets the accent outline and label; every item navigates. More opens a full-height sheet (handle, scrolls) listing Search … Settings in nav order; a row navigates and closes it; while on an overflow page the bar shows **More** selected.
  - [x] Nav order and hidden pages → hiding Dreams and dragging Calendar to the top changed the bar and the More sheet at once. With 3 pages visible (by eval: Journal, To-Do, Settings) More disappears and Settings sits in the bar; with only Settings the bar has one item, and a relaunch with the custom startup page (To-Do) hidden opens Settings. **BUG-393**: the dialog's list can't be scrolled by touch (every swipe reorders), so Jobs … Settings can't be reached; labels break mid-word. (Dev is hidden by default; restored to the defaults afterwards.)
  - [x] **Back chain** → **BUG-392 (Major)**: Back on any section but Journal (Dreams, Settings) and Back in the journal editor *quit the app* (`wm_finish_activity … app-request`); the shell's `PopScope` sits on the outer `ShellRoute`'s navigator, so go_router never reaches `_handleSystemBack`. A modal sheet (More, transaction editor) and the inbox popover do close on Back first. The journal title had autosaved. Reopening restarts on the startup page, not the page left. Pushed routes (LeetCode/Study sessions) weren't reached (no data; M13/M16).
  - [~] **Predictive Back** → the edge back-swipe (`input swipe` from x=3) closes the More sheet like Back. A cancelled half-swipe can't be scripted with `input swipe` (it always lifts at the end): not run.
  - [x] Page state across bottom-bar switches → a scrolled To-Do list (23 tasks), its composer draft, and the journal editor with an unsaved body all survived Journal ↔ Calendar ↔ To-Do switches. (The forecast is a dialog that closes, so there's no selected day to keep: BUG-396.)
  - [x] **Status strip** → clock: sampled every ~2 s across three minute boundaries, it flipped within 2 s each time (one earlier 7:41-vs-7:42 reading after a dialog didn't reproduce with the More sheet). Weather icon and 4° after setting Chicago, US; the forecast opens as a centred dialog, picking a day redraws the chart, a drag doesn't close it (**BUG-396**). Offline badge (red Wi-Fi) 71 s after airplane on (two failed probes, as the Dev text says), cleared 18 s after airplane off. The sync activity icon wasn't caught during an upload (gone before `find` ran).
  - [x] **Inbox bell** → opens the inbox as a floating card under the strip (reminder field, Scheduled +, Log stats); Back closes it. Details in M4.
  - [x] **Rotation** → landscape (`user_rotation 1`; auto-rotate had to be turned off first) switches to the rail at 794 dp; To-Do's scroll position and draft and the journal editor survive and come back on rotating back. The rail fits only ~2 destinations at 361 dp tall and scrolls by touch. In landscape the journal editor's body box disappears with a 2.9 px overflow (noted on **BUG-385**). The More sheet stays open across rotation (over the rail). With the keyboard up, rotation keeps the text but drops focus and closes the keyboard. 10 rotations 400 ms apart: no crash, state intact.
  - [x] **Tablet size** (1600×2560 @ 320) → expanded shell with the full rail; To-Do, Journal (split view) and Calendar render their desktop layouts fine. Touch routes: `ContextMenuRegion` opens only on right-click, so every right-click menu is unreachable by touch at any size: **BUG-395 (Major)** (a task can't be deleted, moved or sent to the bottom; Journal's Statistics / Change Journal). Long-press on a task opens the edit panel; on a journal card, the entry.
  - [x] **Sheets** → More: handle, drags down to close, Back closes. Finance transaction editor: no handle, a drag doesn't move it, Back/✕ close it and the typed amount is kept for the next open (**BUG-400**, HLD says drag + handle on Android). LeetCode track form, Study card editor/import and workout target editor not reached (no data): M13/M16/M17.
  - [x] **Dialogs** at 361 dp → Navigation pages (BUG-393), Manage lists, forecast (BUG-396) fit; Back closes them.
  - [~] **System insets** → status bar, punch-hole and gesture bar are clear in portrait and landscape; the bottom bar sits on the gesture inset with no gap. 3-button navigation: `cmd overlay enable-exclusive … navbar.threebutton` set `navigation_mode 0` but OxygenOS drew no buttons, and the switch recreated the activity (the app restarted and an unsaved composer draft was lost, as on any config change Flutter doesn't handle). Restored to gestural; a real 3-button check needs Juno's Settings → System → Gestures.
  - [~] **Workout island** → "Start today" needs a planned day ("Nothing is planned for that day yet"): moved to M17.
  - [x] Dev page → FPS HUD and cache-status card both ignore the compact insets (**BUG-394**, Cosmetic): HUD over the status bar and bell (taps pass through), cache card over the bottom bar (blocks To-Do) and off the right edge.
  - [x] **Desktop-only pieces absent** → Editing shows "Global hotkeys: Available on Windows only", no hotkey rows, no Start with Windows; Data has no folder backups or heat watch; no tray. But the "Caps Lock indicator" switch is still listed (**BUG-399**, Cosmetic). Ctrl+Tab and Ctrl+/ (`input keycombination 113 61` / `113 76`) did nothing.
  - [x] Rapid bottom-bar tapping → 20 taps through the guard (~0.5 s apart; `phone.ps1` can't do 60 ms): no errors; the final page was To-Do, but the order of concurrent guarded taps isn't guaranteed, so "ends on the last tapped page" isn't proven.
  - [ ] Recents thumbnail → not run: the Recents screen shows Juno's other apps.
- **Five-dimension sweep:**
  - D1: the flows above by touch; BUG-392 and BUG-395 are the functional gaps.
  - D2: 22 tasks typed through the composer + "M2 add check", the journal body edit, weather location, nav-order/hidden-page changes (restored) all in SQLite; outbox 0 at every check; process death on Finance → relaunch on To-Do (custom startup) with 24 tasks, both entries, Dark, `last_seen_nav_page=/finance`. No desktop profile holds qa-130.
  - D3: 361 dp, 360×640 dp (fine), landscape (rail; BUG-385 note), tablet (fine), font 1.3 (fine), font 2.0 (**BUG-397**), keyboard up (**BUG-398**: the bar stays above the keyboard and hid "Save location"), insets (fine; 3-button not drawn). Light spot-check of To-Do and the More sheet: legible, status icons dark.
  - D4: Back everywhere (BUG-392); touch-only routes (BUG-395, BUG-393); sheet drag (BUG-400); hardware Ctrl+Tab / Ctrl+/ harmless; edge swipe = Back.
  - D5: airplane mode (badge on/off), rotation ×10, process death mid-navigation, rotation with the keyboard up, nav-mode config change (activity recreated). Back spam from a deep route wasn't run separately: with BUG-392 the second Back already leaves the app.
- **Test data:** qa-130: 23 more tasks ("M2 task 01…22", "M2 add check") in To-do, entry "M2 back draft" (body "unsaved body M2"), weather location Chicago, Illinois, US; nav order/hidden pages and Dev toggles back to defaults.
- **Harness notes:** auto-rotate was on at session start (`accelerometer_rotation 1`), so `user_rotation` did nothing until it was set to 0. `phone.ps1 key` has no key-combination form; `key '0; input keycombination 113 61'` goes through its guard. The nav-pages tile scrolls off the Appearance tab; `find` lists offstage pages' texts too (e.g. To-Do rows on Settings).
- **Skipped/blocked:** Recents thumbnail (privacy), cancelled predictive-back swipe (not scriptable), workout island (M17), pushed-route Back and the other HLD editors (M13/M16/M17), a real 3-button bar (OxygenOS).

---

## Phase M3 — Text input on the phone
- **Status:** Done (2026-11-24 22:54–23:25 and 2026-11-24 23:29 – 2026-11-25 00:08, Juno's OnePlus 12R, debug build of `49bcd26b` + uncommitted Gaia work; qa-130). Bugs: BUG-401, 402, 407, 408 (Major), BUG-403, 404, 405, 406, 409, 410 (Minor); BUG-385 and BUG-386 reproduced. **Session 1** (to the usage limit): autocorrect with Gboard (Gboard corrects `wtih` once, no double; app corrects `hangry`→`angry` and strip picks: BUG-403; soft Backspace reverts and suppresses; the single-line To-Do composer gets Gboard's correction only, by design); glide typing not scriptable; long-press/double-tap → app word menu, Add to dictionary, Flag as misspelling + Replace this one, Add snippet quick editor all work by touch; no selection toolbar (BUG-404; Gboard's Text editing panel works); Text snippets dialog (BUG-402); snippets on the soft keyboard (BUG-401; auto-expand works, caret on $0 per HLD, hardware Tab expands/advances); undo (BUG-405). **Session 2:** Dictionary dialog add (✓ IME action or +) / rename / remove by touch work, layout BUG-406; emphasis (`**`, `*`, `__`, `==`, nesting) renders and reveals under the caret, and a Gboard suggestion pick inside a hidden-marker span keeps the markers; Enter on Gboard continues `-` and `1.` lists and an empty item exits; **indent has no Tab/Shift+Tab route on the phone**: two typed leading spaces before `- ` give an indented item that continues, which is the only way; undo route on the soft keyboard = Gboard's Undo/Redo chip after a paste (works); paste via Gboard's clipboard chip: mixed markers/emoji/CJK/RTL intact and rendered, 5,000 chars in ~2 s with the caret line visible above the keyboard, **50,000 chars → Gboard pastes only the first 20,000** (no app limit; the app's clipboard read had all 50,000), typing stays responsive (no ANR); hardware Ctrl+A / Ctrl+C / Ctrl+V do nothing here, in the journal body and the plain To-Do composer alike, while Ctrl+Z works: likely the adb key path through Gboard, so §6b (Juno, real keyboard); images: BUG-407 (Journal/Dreams have no Android route; Gboard GIF/sticker tabs greyed), To-Do's Add images picker works, rows `uploaded`, 34.4 MB refused with the 20 MB toast, lightbox swipe and Back work, BUG-408 (no touch Remove), BUG-409 (toolbar under the status bar), pinch/double-tap zoom not scriptable (§6b); Vim hardware Esc → NORMAL badge, then BUG-410; Ctrl+Enter in a calendar event's Notes saves the event (notes "note", no newline); Caps Lock: no mark (by design; BUG-399 already covers the useless switch). D3: Dictionary/Snippets dialogs at 360×640, font 2.0 (Snippets overflows 1146 px, added to BUG-402), tablet 800 dp (both fine); font 1.3 and landscape of the dialogs not run. D5: rotation mid-composition keeps text, caret and the word being composed (landscape + keyboard: BUG-385 note); process death right after typing: Home had already saved the last word; force-stop mid-edit not run separately (M2 covered it). Harness: `wm density 440` for a visible journal body; `vm.ps1 field` cuts at ~100 chars, so read the whole text with `vm.ps1 eval widgets/editable_text.dart` on `FocusManager.instance.primaryFocus?.context?.findAncestorStateOfType<EditableTextState>()`; set the clipboard with `String.fromCharCodes([...]) * n` (no quotes survive PowerShell). **The file picker opens on Juno's own recent photos and Drive accounts: never screenshot it; search the picker for the test file name and tap from `phone.ps1 ui`.**
- **Desktop reference:** P3 (Vim) and P4 (autocorrect, dictionary, flagged words, snippets, emphasis, lists, Ctrl+Enter, images, scroll insets).
- **Scope:** every text-editing helper driven by the **soft keyboard**, which no desktop phase did, plus a hardware-keyboard pass of Vim. On Android the app's own autocorrect and snippet auto-expansion act on soft-keyboard input (§0.1), on top of Gboard's own corrections and suggestions.
- **HLD docs:** AUTOCORRECT.md, DICTIONARY.md, FLAGGED_WORDS.md, SNIPPET.md (§7 mobile), RIGHT_CLICK_SNIPPET.md, EMPHASIS_FORMATTING.md, MULTILINE_FIELD_SCROLL_INSETS.md, MEDIA.md, VIM.md, UNDO.md, TEXTBOX_WIDGET.md
- **Flows:**
  - [x] **Autocorrect with Gboard:** type `wtih ` by soft keyboard (Gboard's own autocorrect on, then off). Who corrects, once or twice? Does the app's flash show? Does Backspace revert and suppress? The same for a word Gboard knows but the app's dictionary flags, and the reverse. A Gboard suggestion-strip pick or a swipe-typed word that the app then "corrects" is a bug.
  - [x] Gboard's composing region (the underlined word in progress) with app autocorrect: no lost or doubled letters, the caret stays put. Try in the journal body, a To-Do title and a dialog field.
  - [x] **Spell suggestions on touch:** desktop reaches them by right-click. Find the phone's route (long-press, the selection toolbar, a tap on the squiggle) and record it. If there is none, log it. The same for **Add to dictionary**, **Flag as misspelling**, and the right-click **Add snippet** menu.
  - [x] Settings → Dictionary and Text snippets dialogs at 360 dp with the keyboard up: add, search, edit, delete.
  - [x] **Snippets on the soft keyboard:** the Space expand key works by soft keyboard; the **Tab** key doesn't exist there, so with expand key = Tab, is manual expansion reachable at all? Auto-expanding snippets work with soft-keyboard input (the hardware requirement is dropped on Android). Tabstops (`$0`, `$1`): how does the user advance without Tab? Undo of an expansion.
  - [x] **Emphasis and lists:** `**bold**`, `_italic_`, highlights and nesting render and reveal under the caret; Enter on the soft keyboard continues `-`, `*`, `1.` lists and exits on an empty item. Indent/outdent needs Tab/Shift+Tab: record whether the phone has any way to do it.
  - [x] **Undo/redo on the phone:** no Ctrl+Z on a soft keyboard. Find the route (Gboard's undo, a toolbar button, shake?) and record it. With a hardware keyboard, Ctrl+Z puts the caret at the change (`99bd8d07`).
  - [x] **Selection:** long-press selects a word, the handles drag, the toolbar's Cut / Copy / Paste / Select all work, and the emphasis markers don't confuse the selection.
  - [x] **Paste** (long-press → Paste) of: plain text, 5,000 chars, emoji/CJK/RTL, and text with markers.
  - [x] **Images in text** (journal, dreams, study card faces, rankings): every Android intake route. That's the picker/gallery button if there is one, clipboard paste of an image (Gboard clipboard, or set by VM eval), and **Gboard's image/GIF insert** (rich content insertion): accepted or cleanly refused? The lightbox: swipe between images, pinch-zoom, Back closes it, Remove asks first. Oversize image → the toast. Images land in `media_assets_table` and upload (native Storage, §0.1).
  - [x] **Multi-line scroll insets with the keyboard up:** a long journal body scrolled to the bottom, the caret on the last line, the keyboard up: the caret line stays visible (desktop BUG-029's strip, compare).
  - [x] **Vim, hardware keyboard:** turn on Settings → Vim keybindings, type on the emulator's host keyboard: the Normal badge, `i a o`, `dd`, `u`, `/search`, Esc from Insert. Then **with the soft keyboard**, Vim ON: can a soft-keyboard user get stuck in Normal (no Esc key)? Record what Gboard sends and whether typing still works. This is likely a real hazard.
  - [x] Ctrl+Enter submit with the hardware keyboard on a form (calendar event, finance transaction): works as on desktop.
  - [x] Caps Lock: no mark on Android (by design, CAPS_LOCK.md §2.2).
- **Five-dimension sweep:** D3 the dictionary/snippet dialogs at every size; D4 is the phase itself; D5 rapid typing bursts by `input text`, a paste of 50,000 chars into a journal body (time it, watch for an ANR), rotation mid-composition, process death mid-typing (what's autosaved?).
- **Skipped/blocked:** voice typing (needs a microphone; real-device pass).

---

## Phase M4 — Notifications, reminders, inbox, Secure Notes & devices
- **Status:** Done, with gaps listed below (2026-11-26 15:53–17:27, Juno's OnePlus 12R, debug build of `4b983182` + uncommitted Gaia work (`lib/features/gaia/companion/*`); qa-130). Bugs: BUG-416 (Major), BUG-417, 418, 419 (Minor), BUG-420 (Cosmetic). **Juno was on a phone call for the whole session**, so nothing that cuts the network (airplane mode, Wi-Fi/data off) was run: those items are open, not passed. Fire times are the posted notification's `when` against the due minute. **Not covered:** tapping a notification (cold and warm; the input guard refuses the notification shade and widening it was refused by the permission system, so it needs Juno's approval to add `com.android.systemui` to `phone.ps1`'s focus list, or Juno's hands); a rule made on the desktop with the phone's app killed (left to MOBILE_SYNC_TEST_PLAN MS-8.1, no desktop QA profile on qa-130 this session); DST crossing; the notification channel turned off (no adb route without root; needs the system settings UI); airplane mode at fire time and an offline edit (Juno's call); the Recents thumbnail with FLAG_SECURE (Recents is the launcher, outside the guard).
- **Desktop reference:** P6 (and P5's quick-reminder floater, which has no phone equivalent: reminders are made from Settings, the entity bells and the inbox). FV re-checked BUG-039, BUG-040, BUG-041. Secure Notes were tested on desktop in the 2026-10 multi-device sessions (qa-096).
- **Scope:** Android notifications end to end. This is the largest platform difference in the app: on Windows the app raises due alerts itself while running; on Android it **schedules OS alarms** that fire with the app closed (`reminder_os_notifier.dart`, manifest receivers). Also the inbox on a phone, pinned notes, Secure Notes with `FLAG_SECURE` and the secure clipboard, entity bells, scheduled rules, the sticky stack in compact, Settings → Devices.
- **HLD docs:** SCHEDULED_REMINDERS_HLD.md (its Android sections), UNIFIED_NOTIFICATIONS.md, INBOX_POPOVER_HLD.md, INBOX_HIDDEN_RESTORE_HLD.md, SECURE_NOTES_HLD.md
- **Method:** verify what's posted with `dumpsys notification --noredact` and what's scheduled with `dumpsys alarm`, plus `reminder_delivery_logs_table` in the pulled DB. Use rules a few minutes ahead and record fire times to the second.
- **Flows:**
  - [x] **Permission (Android 13+):** nothing asks at startup. Creating the first scheduled rule shows the system prompt (`requestPermission()` after `upsertRule`); the to-do and event bells ask the same way. "Don't allow" → Settings → Devices shows "Notifications are off / Reminders still show inside the app, but not as system notifications"; tapping it opens OxygenOS's per-app notification settings (`openSystemSettings`). Granted there (`pm grant`) → back in the app the row reads "Notifications are allowed" on resume. `pm revoke` with rules present kills the app (Android); after relaunch the row says off and stickies still show in the app.
  - [x] **Exact alarms:** default `SCHEDULE_EXACT_ALARM` is denied for this targetSdk 36 app, so alarms are `inexactAllowWhileIdle` (+2:17 seen) and nothing in the UI says so → **BUG-418**. `appops … allow`: `canScheduleExactNotifications()` true, alarms `exactAllowReason=permission`, but OxygenOS still puts a window on them (delays +3 s … +2:45, BUG-418 notes).
  - [~] **A scheduled rule fires** (title + note in the notification):
    - [x] foreground: in-app sticky (Snooze 10 min / Tomorrow / Acknowledge) at hh:mm:00.0x; **no system notification ever** → **BUG-416**;
    - [x] background (Home, cached and frozen): **nothing at all** until the app is reopened → **BUG-416**;
    - [x] process killed: "M4 killed" (inexact) 4:13 → 4:15:16.8; "M4 exact doze" posted under Doze, see below; title and note both in the notification;
    - [x] force-stopped: `dumpsys alarm` drops all of Voyager's alarms at once (Android behaviour); nothing fires until the app is next opened;
    - [~] deferred (lock): reboot (PROGRESS §6b);
    - [x] app update (`adb install -r` of the same APK, app killed): the alarm is re-armed (new alarm object, same instant) and "M4 update" posted at 4:32:09.7;
    - [x] Doze (`dumpsys battery unplug; deviceidle force-idle` → IDLE, app killed, exact allowed): "M4 exact doze" 4:24 → 4:26:16.7;
    - [~] deferred (lock): screen off.
  - [ ] **A rule made on another device rings with the phone's app closed:** not run (no desktop QA profile on qa-130 this session); MS-8.1 covers it.
  - [ ] **Tap a notification:** not run; the guard refuses the shade (Status line).
  - [x] **Acknowledge / Snooze / Tomorrow** from the in-app sticky: Acknowledge withdraws the posted notification at once (`dumpsys notification` empty after the tap, "M4 forcestop"). Snooze 10 min at 4:17:27 → state `snoozed` until 21:27:27Z, alarm at 16:27:27; with the app killed in between it posted at 4:27:38.9. Tomorrow not pressed (desktop P6 covered its math).
  - [x] Once / Daily / Weekly at 360 dp (`wm size 720x1280`, density 320): create, Edit, Turn off / Turn on, History, Delete + Undo, all by touch; "Show N more"; the time chip opens the date + time picker, a typed "4:50 PM" + Enter works; device chips list every registered device and "Android device (this device)". Messages: "Give the reminder a title", "Pick at least one day", "Pick at least one device", and for a past once-time "That time has already passed" under the chip plus "Pick a time that hasn't passed yet" on Create (**desktop BUG-039 fixed on the phone**). Edit 4:45 → 4:50 moved the alarm to 16:50; Turn off and Delete each removed it. The picker's spinner overflows → **BUG-420**. Back closes the editor and throws the typed title away without asking (desktop behaviour of this dialog).
  - [x] **Entity bells:** to-do bell (presets No reminder / At time / 15 min / 1 h / 1 day / Custom…) "At time" 4:47 → alarm 16:47; due time moved to 4:49 → alarm 16:49; with the app killed it posted "M2 task 21 / Due 4:49 PM" at 4:49:02.7. Completing the task removed its sticky, withdrew the notification and dropped the alarm. Event "M4 eventbell" 5:08 PM with "15 minutes before" → alarm 16:53, posted at 4:53:27 with the app killed (no body text), sticky "Starts 5:08 PM", its title opens the event panel. Deleting the event (repository soft delete by eval: the phone has no touch route to delete an event from the month grid, the panel has no Delete) withdrew the notification and the sticky.
  - [x] **Timezone change** with a rule pending, app closed → **BUG-417** (the alarm keeps its old instant; on open, already-fired once-rules are re-armed at the same wall-clock time in the new zone). Due labels in the Inbox followed the new zone.
  - [ ] DST crossing: not run.
  - [x] 22 rules at the same minute (4:59, app killed, exact allowed): all 22 posted between 5:01:42.2 and 5:01:45.3 (+2:42), not grouped; relaunch showed 3 stickies and "+20 more"; 20 Acknowledge taps on the bottom card acked exactly 20 and withdrew 20 notifications.
  - [x] **Inbox on the phone:** opens from the strip's bell; "1 item needs attention" + broom; a due-today task under Notifications with the urgency dot; dismiss ✕ always visible (48 dp); toast `Hidden "M2 task 19"` + Undo; Hidden (1) footer with Restore all and per-row Restore (1); pinned note add (Enter on Gboard), edit (tap → field, keyboard up, the row stays above Gboard), delete → `Deleted "…"` toast + Undo restores. The task row opens To-Do with its panel. The global inbox → Analytics link wasn't checked.
  - [~] **Secure Notes:** a 1.5 s hold on "Inbox" opens Create secure vault (password + confirm, warning text); while unlocked the activity has `FLAG_SECURE` and `screencap` comes back black (the VM frame grab still works); after Lock, screenshots are normal again. Wrong password → "Wrong password."; right password decrypts the note. Change password (current/new/confirm) worked: the new password unlocks. Reset vault (type RESET + new password) deleted the old note (`deleted_at` set) and opened an empty vault. Closing the Inbox locks it; Home and back with the Inbox open keeps it unlocked (HLD: minimizing doesn't lock). Copy: the phone's clipboard is cleared at 30 s, but Phone Link carried the plaintext to the PC, where it stays → **BUG-419**. Not checked: the Recents thumbnail, Gboard's clipboard-chip preview, the 5-minute idle lock.
  - [x] **Settings → Devices:** this phone listed "Android device · This device", "Android · last seen 5:02 PM", the notification permission row; Rename → "QA OnePlus" (synced); 8 stale "Android device" rows from earlier `pm clear`s (by design, desktop P6); Remove asks "Remove device?" and soft-deletes the row.
  - [x] Row actions (⋯ More) are always visible on Android at 361 and 360 dp.
- **Failure cases:** airplane at fire time and a rule edited offline: **not run** (Juno's call). 200 daily rules (eval seed): cold start `am start -W` TotalTime 2286 ms with 9 rules vs 2269 / 2148 ms with 209; alarms scheduled 4.7–4.9 s after launch either way (the plan caps at 50: 110 alarm lines = 50 Voyager alarms + other apps'); the same two "Skipped ~100 / ~70 frames" in both cases, so no measurable slowdown. Channel turned off: not run (no adb route).
- **Five-dimension sweep:** D1 above. D2: every rule, state, log, bell, pinned note, dismissal, device rename/removal in the pulled DB at once; outbox 0 at the end; rules created by eval synced like typed ones. D3: Dark at 361 dp; 360×640 dp (editor, Inbox, row menu); landscape (expanded shell, Inbox as a centred popover); tablet 800 dp; font 2.0 (sticky wraps, buttons stack, Inbox title row wraps; no overflow logged); Light spot check (Inbox, sticky: Acknowledge keeps its accent, **desktop BUG-042's sticky half fixed**). Overflows: BUG-420, and the event panel overflows by up to 66 px at the bottom with Gboard up (the BUG-385/398 family; 40 lines in `voyager_errors.log`). D4: touch for every control; Enter on Gboard adds pinned and secure notes and commits the time field; Back closes the Inbox, the rule editor and the event panel without leaving the app. Hardware-key spot check: none beyond Enter / Backspace (M3 covered keys). D5: rapid Acknowledge (20 taps), wrong vault password, past once-rule, permission denied, process death, force-stop, Doze. Once, during Settings → Devices, the bottom bar ignored taps for about a minute (More and Calendar did nothing) until a task panel was opened and closed; not reproduced, not filed.
- **Test data:** see PROGRESS.md §4 (all M4 rules deleted at the end; "M4 pinned one edited" and the new empty vault (password `qavault2028`) left on qa-130).
- **Skipped/blocked:** the real-device pass covers OEM battery killers (Samsung, Xiaomi), which the emulator can't show.

---

## Phases M5–M17 — the pages

Each page phase follows the same pattern. **Part A:** run the desktop phase's main flows (its "Flows" list in `TEST_PLAN.md`) on the phone, at the standard size, by touch. Tick them in groups, noting only what differs. **Part B:** the phone-specific checks listed below. **Part C:** re-check that phase's Blocker/Major bugs that are marked fixed, from the phone (list them from BUGS.md at session start; note each result on its BUGS.md entry). Then the five-dimension sweep, where D3 always covers small phone, landscape (the expanded shell), tablet and font scale 2.0.

Every page phase also checks these, so they're not repeated below:
- every hover-only or right-click-only action on the page has a touch route (long-press, a visible button, a menu);
- every sheet drags to close and Back closes it; a form's draft survives Back where it does on desktop (Esc);
- autosave on **Home** and on **process death** mid-edit;
- the page in airplane mode: writes queue and drain after;
- the page's Ctrl+F search or keyboard shortcuts: their touch equivalent, if any;
- the Light-theme spot-check.

## Phase M5 — Journal
- **Status:** Done, with gaps listed below (2026-11-26 21:46–22:50 local, Juno's OnePlus 12R, debug build of `4b983182` + uncommitted work in `lib/` (Gaia routines: `gaia_models.dart`, `gaia_commands.dart`, `gaia_controller.dart`, `gaia_settings_panel.dart`, `gaia_tier_commands.dart`, `settings/gaia_settings_tab.dart` at the build; by 22:07 Juno's tree also touched `remote_sync_service.dart`, `app_database.dart` and more, and the VM service failed to re-attach for one restart while it didn't compile); qa-130). Bugs: BUG-421 (Major), BUG-422, 423, 428 (Minor), BUG-424, 425, 426, 427 (Cosmetic); notes added to BUG-053, BUG-220, BUG-413. **Not covered:** screen off/on mid-edit (lock, §6b), an incoming call mid-edit (§6b), the list/editor divider drag in the expanded shell, the date picker's month header (not clickable on desktop either, P7), journal delete with "Yes (delete all entries)" on the phone, Vim on the journal (M3 covered Vim on Android; BUG-410).
- **Desktop reference:** P7 (and FV items for BUG-046 … BUG-059; BUG-220 and BUG-229 from the multi-device run touch the journal too).
- **HLD docs:** JOURNAL_DATA_LOSS_POSTMORTEM.md, SAVING.md, ON_THIS_DAY_HLD.md, SESSION_RESUME_HLD.md, UNDO.md, DRAFT.md, SOFT_DELETE_TOAST.md
- **Method:** touch through `phone.ps1` (`tap`, `long`, `swipe`, `type`, `clip`, `key '0; …'` for keys typed and Home/Recents/force-stop in one adb shell so they land inside the 400 ms debounce), `vm.ps1 -Profile phone find` for targets, `phone.ps1 shot` downscaled for review, `phone_db.ps1` + `python -X utf8` for the DB. Seeds through the app's repositories: `qa/steps/m5-seed.dart.txt` (journal Beta, 8 On This Day cases around Nov 26, 40 spaced entries), `m5-long.dart.txt` (a 41,074-char entry; its non-ASCII line came out as mojibake because `evalc.ps1` reads the file in PowerShell 5.1's ANSI, a harness artifact), `m5-remote220*.dart.txt` ("device B" snapshot writes), `m5-readcloud.dart.txt`.
- **Part A (P7 flows on the phone, by touch):**
  - [x] Create a journal (gear → New journal): Enter on an empty name says "Name cannot be empty" and keeps focus (BUG-050 fixed); "Alpha" created alone (BUG-048 fixed). Closing Manage journals made a blank entry in Alpha but stayed on the list (BUG-053 note). Colour grid → **BUG-425**. All journals counts 58 = 6 + 31 + 21 (BUG-046 fixed).
  - [x] Autosave (Part B below), edit title / mood (tap and drag) / weather menu / tags (`#m5tag` → `["m5tag"]`) / date and time by touch: all in SQLite within 2.5 s; `entry_date` changes, `timestamp` keeps creation.
  - [x] Delete → confirm → `Deleted "Seed 36 alpha"` + Undo → restored (deleted_at null); Recently deleted → ⋯ → Restore (Seed 38); no lingering "Restored" toast after 10 s (BUG-051 fixed). Trash title → **BUG-426**.
  - [x] Journal ⋯ → Rename / Change color (DB `color_value` and header follow) / Settings / Delete present; Change color at 360 dp OK apart from BUG-425.
  - [x] Quotes: Edit quote (Save, Ctrl+Enter, Cancel; Esc, Back and a barrier tap *save* by design: `PopScope` "save the current text instead of discarding it"), Browse quotes (4 bundled, case-insensitive search, "No quotes match …"). An entry without a quote shows "Add a quote" (BUG-052 fixed).
  - [x] On This Day (Part B).
  - [x] Entry list: newest first, 30+ entries scroll; long-press a row → Statistics / Change Journal / Delete (touch route for the right-click menu); Change Journal → Beta moved `m5-seed-32`.
  - [x] Long input: 41,074-char body scrolls to its end with 26 flings; typing at the end lands and saves. Arabic + CJK + emoji + a 300-char word pasted into a title through Gboard's clipboard chip: saved exactly (`length(title)` 330), list truncates with "…".
  - [x] Rapid taps: three taps on New entry in 0.1 s → one entry (the editor covers the button); New entry → Back leaves a blank "Untitled" each time (BUG-053, still open).
- **Part B:**
  - [x] **Compact list ↔ editor:** a row tap opens the editor alone (keyboard down); Back and the left-edge swipe return to the list with the text saved; New entry opens the editor with the Title focused; the list keeps its scroll position (same rows before and after). Deleting from the editor opens the next entry rather than returning to the list.
  - [x] Rotation with the editor open: landscape = expanded shell, rail + list + editor (the editor scrolled to the body, keyboard up); back to portrait → still in the editor, keyboard up, text kept.
  - [x] **Autosave under Android lifecycle** (`input text` + key in one adb shell): Home → kept; Recents → kept; Home + `am kill` (dead in < 1 s) → kept; force-stop inside the debounce → the last 4 chars lost (same as a desktop hard kill, not logged); force-stop 2 s after typing → kept. [~] deferred (lock): screen off.
  - [x] Mood (tap 10 and drag), weather, date/time picker and tags by touch at 361 dp and at 360×640: work. Picker → **BUG-422**; spinner drag works with the keyboard down; BUG-420 seen again (6.3 / 6.8 px).
  - [x] Journal manager, journal settings, colour picker and quotes: centred dialogs, not phone sheets. VOYAGER_SHEET_DISMISS_HLD keeps "manage UIs" as dialogs, so not a bug. Each fits at 361 dp and 360×640 with the keyboard up; Back closes each (keyboard first). Settings segment → **BUG-427**.
  - [x] **On This Day** in compact: auto-expands once over the list, tucked strip at the right edge (covers ~24 dp of the list cards and the mood slider's end; mood 10 still settable). Paging ‹ › 1 of 4 → 4 of 4 works; a horizontal swipe does nothing (no swipe paging, buttons only); there is no "Open" button: tapping the memory opens it (HLD §5 still says "Open"); a list tap tucks the card and opens that row. 31-day period: Oct 26 matched, Oct 25 didn't; yearly Nov 26 2025 22:00 local (already Nov 27 UTC) matched; Beta (off) excluded. Moving an entry's date out of today drops the count 4 → 3 live. Targets → **BUG-428**.
  - [x] **Default journal switching:** Alpha → Default view on (`default_journal_id`). "All journals" New entry reads "New entry in Alpha"; a restart opens Journal on Alpha; after a cold re-login the first visit opens Alpha (BUG-229 fixed). The startup page (To-Do, custom) is unaffected.
  - [x] Desktop journal hotkey equivalent: **none on the phone.** No launcher shortcut or widget (manifest has none), and Ctrl+Alt+J (`input keycombination 113 57 38`) does nothing; today's entry is New entry or the top row.
  - [x] Delete by touch → Undo toast (at the **top**, under the status strip, not above the bottom bar) → Undo restores; Recently deleted → Restore. The toast's dwell is ~8 s, so a slow Undo misses (the tap then hit the inbox button under it).
  - [x] Long entries: see Part A. Frame drops left to M23.
- **Part C:** no P7 bug was Blocker/Major. BUG-220 (Major, P26, journal): **fails for restored entries → BUG-421** (holds for fresh and reopened entries; note on BUG-220). Minor P7 fixes seen holding in passing: BUG-046, 048, 050, 051, 052, 229. BUG-053 and BUG-058 are still open (skipped in the desktop audit).
- **Five-dimension sweep:**
  - D1 functional: Parts A and B.
  - D2 data: every edit read back from the pulled DB; outbox 0 at every check. Airplane mode: the edit saved locally, the write gate gave up after 45 s ("Sync stalled …"), 2 rows went to `pending_uploads_table`, and they drained 8.6 s after airplane mode went off. Force-stop and process death above. **Cold re-login** (sign-out by eval → `pm clear` → sign in): journals, 58 entries and `default_journal_id` identical (md5 of every entry's fields equal before and after). No desktop profile holds qa-130.
  - D3 visual: Dark + Scatter at 361 dp; 360×640 (editor, list, picker, manager, Change color: fine apart from BUG-422/425); landscape (expanded shell, rail scrolls); tablet 800 dp (rail + list + editor); font 2.0 → **BUG-423**. Light spot-check → **BUG-424** (the list is fine). Errors: `voyager_errors.log` has BUG-420's overflows, BUG-422's 71/97 px, and three overflows (10, 17, 21 px; `journal_page.dart:3259` row at w ≤ 157.7) from the moment `wm size` applied before `wm density` (a transient ~205 dp window), not counted. No FlutterError otherwise.
  - D4 touch/Back/keyboard: long-press covers the right-click menu; Back closes keyboard → dialog → editor → list at every depth (no app exit); edge swipe = Back. IME: Title's → moves to the body; Gboard ↵ in Edit quote inserts a newline; Enter in New journal submits. Hardware keys: Ctrl+Enter saves Edit quote; Esc closes it (saving, by design); Ctrl+Tab does nothing harmful. Keyboard re-raise on route close (BUG-413 note). Targets → **BUG-428**.
  - D5 failures: empty journal name, 41k body, 300-char word, RTL/CJK/emoji, rapid New entry; Home/Recents/process death/force-stop/rotation/notification-shade pull (keyboard stays, typing continues)/Doze (`force-idle` with the app backgrounded, resumed in the editor); airplane mode. [~] deferred: screen off/on (lock), incoming call (Juno). Permission denials: n/a (the journal asks for none; Add images is the system picker, M3).
- **Skipped/blocked:** see Status. Tests here can't tell whether BUG-421 also happens on desktop.
- **Leads (not logged):** taps on the bottom bar's label row (y ≈ 2710–2730 px) were dropped intermittently after the cold re-login, while y ≈ 2650–2700 always worked; seen only then (quirk in PROGRESS §5). A plain 300 ms swipe on the To-Do list moved "M2 task 14" from 8th to 3rd: a scroll gesture started a reorder (for M7). The Trash item's ⋯ menu "Delete forever…" not exercised.

## Phase M6 — Dream journal
- **Status:** Done, with gaps listed below (2026-11-27 15:04–15:58 local, Juno's OnePlus 12R, debug build of `4b983182` + uncommitted work in `lib/` (Gaia routines, sync, database); qa-130). Bugs: BUG-434 (Major), BUG-435, 436, 437, 439 (Minor), BUG-438 (Cosmetic); notes added to BUG-061, 063, 422, 424, 426. From 15:10 to ~15:39 Juno's tree didn't compile (`gaia_controller.dart:5972`, `GaiaRoutineRunner` missing `idle`), so `-Attach` failed and that stretch ran on touch + DB reads only. **Not covered:** screen off/on and an incoming call mid-edit (§6b rows), Vim on the dream editor (M3 covered Vim on Android; BUG-410), the dream-statistics Analytics card (M10), a note-only match in Search (BUG-092, desktop).
- **Desktop reference:** P8.
- **HLD docs:** DREAM_JOURNAL.md
- **Method:** touch through `phone.ps1` (`tap`, `long`, `swipe`, `type`, `clip`, `key '0; …'`), `phone.ps1 ui` for targets while the VM was down, `vm.ps1 -Profile phone find` after, `phone.ps1 shot` downscaled, `phone_db.ps1` + `python -X utf8`. Seed: `qa/steps/m6-seed.dart.txt` (40 dreams `m6-seed-0…39`, notes on every third, plus `m6-long`: 300-char title, 700-word body). A 6,239-char clipboard was set with a generator expression through `vm.ps1 eval`, because `phone.ps1 clip` passes char codes on the command line and fails silently above ~6k chars.
- **Part A (P8 flows on the phone, by touch):**
  - [x] Create/edit: New dream → Title, Gboard ↵ → body; title, body and `#lucid` tag saved within 2.5 s. A held New dream writes nothing until it has content (three taps in one adb shell → one in-memory "Untitled", row count unchanged). Restart keeps everything, notes included (BUG-061, Part C).
  - [x] Sticky note: opens from its corner button; with the body focused the caret stays in the hidden body → **BUG-435**; with nothing focused it takes the caret. ✕ closes it and drops the keyboard. Esc (`keyevent 111`) in the note does nothing.
  - [x] Split width: in landscape (expanded shell) a divider drag stored `dream_split_width` 266.3; portrait (compact) ignores it; back to landscape it's restored; null after a cold re-login (device-local, as on desktop).
  - [x] Delete: trash → "Delete dream?" → toast "Deleted …" + Undo (at the top; ~8 s) → Undo restores the dream, its note and its image reference. Without Undo, Journal → manage → Recently deleted → Dreams → ⋯ → Restore brings back the dream and its image (BUG-426 seen). After a delete the editor opens the newest dream, not the neighbour. The Dreams page has no "Recently deleted" link of its own (same on desktop).
  - [x] Long-press a row → See statistics / Delete (the touch route for the right-click menu). Statistics: date, 14 words, 75 chars, note, theme tag; Back closes it.
  - [x] Images: Add images → Android picker (searched by file name, no screenshot) → reference written, asset `uploaded`. Stale fan in a new dream → **BUG-434**.
  - [x] Date: the date pill opens the date-and-time picker (BUG-422 / BUG-420 again); Nov 8 saved, `created_at` kept, list re-sorted.
  - [x] Long input: 300-char title (field scrolls, list truncates), 700-word seeded body, 6,239-char pasted body with CJK/emoji/Arabic (saved exactly), title of 328 chars with `夢 🌙 حلم 你好` (saved exactly). Unicode hashtags `#夢 #café #naïve` → tags (BUG-063 holds).
- **Part B:**
  - [x] Compact list ↔ editor: a row tap opens the editor alone (keyboard down); Back hides the keyboard, then returns to the list (text saved), then goes to Journal, the home section (BUG-392's fix holds); Back on Journal leaves the app (by design). Back with the note open → **BUG-437**. Split width: see Part A.
  - [x] Sticky notes and visuals at 360 dp and in landscape: the note fits at 361×794; with the keyboard up at 360×640 and in landscape it is pushed off → **BUG-436**; landscape list column → **BUG-438**. The branch painter is gone (commit `20e5ba9f` "branch overlay removed"; DREAM_JOURNAL.md still describes it, like the removed pin noted in P8). Rows show a moon-phase dot. The night wash runs full-bleed in compact (no rail gutter) and up to the rail's divider in landscape and at tablet size.
  - [x] Dream search on the phone: More → Search → "/dream " → "Dream journals" chip; "corridor" → 40 matches with highlights; a result opens the Dream dialog; an edit + Save wrote `m6-seed-1` (version 3); Back hides the keyboard first. Dream images through the M3 routes (picker; Gboard image insert was verified in the BUG-407 fix pass). Delete + Undo: Part A.
- **Part C:** P8's Blocker/Major marked fixed: **BUG-061 holds** (typed body + typed note and a seeded note with a typed body edit kept their notes after force-stop → relaunch and after a cold re-login; `notes = body` on 0 of 45 rows). Also seen holding: BUG-063, BUG-392 (Back chain), BUG-407 (Add images). BUG-062's desktop behaviour is unchanged; its phone consequence is BUG-435.
- **Five-dimension sweep:**
  - D1 functional: Parts A and B.
  - D2 data: every change read back from the pulled DB; outbox 0 at every check. Airplane mode: a body and a note edit saved locally; after ~50 s 2 rows sat in `pending_uploads_table` (offline icon in the top bar); drained within ~6 s of airplane off. Force-stop, process death: D5. **Cold re-login** (`signOutPausingSync` by eval → `pm clear` → sign in): 45 dream rows with an identical md5 of id/title/body/notes/date/tags/deleted_at, both dream media references as before; `dream_split_width` null (device-local). No desktop profile holds qa-130.
  - D3 visual: Dark + Scatter at 361 dp; 360×640 (list, editor, note; BUG-436); landscape (expanded shell, split; BUG-436/438); tablet 800 dp (rail + list + editor, fine); font 2.0 (list rows wrap, date pill ellipsized "Nov 27, 202…", the Title label sits on the field's outline: same field style as BUG-423's area, not logged separately). Light spot-check: list, editor, note legible, petals falling; pale Add images icon (BUG-424 note). Back to Dark. Errors: `voyager_errors.log` and the run logs show only BUG-420's 6.3 px and BUG-438's 19–20 px; no FlutterError otherwise, no FATAL/ANR in logcat.
  - D4 touch/Back/keyboard: long-press covers the right-click menu; Back chain above; IME ↵ in the Title moves to the body; Gboard ↵ in the body inserts a newline. Hardware keys: Tab from the Title → body; Esc does nothing in the note; Ctrl+Tab harmless. Targets → **BUG-439** (Add images / Delete 40 dp); the note button and image fan are 56 dp.
  - D5 failures: Home inside the debounce (`input text …; input keyevent 3` in one shell) → kept; Home + `am kill` → kept; force-stop inside the debounce → the last 4 chars lost (as Journal, not logged); force-stop 2 s after typing → kept; rotation mid-edit (portrait → landscape → portrait) → still in the editor, keyboard up, text kept; notification shade pull mid-note → typing continued; Doze (`force-idle` → IDLE with the app backgrounded) → resumed with the note open; airplane mode (D2); rapid New dream taps; long/intl input (Part A). [~] deferred: screen off/on (lock), incoming call (Juno). Permission denials: n/a (Add images uses the system picker, no permission).
- **Skipped/blocked:** see Status.
- **Leads (not logged):** `settings get system accelerometer_rotation` was back to 1 twice mid-session after it had been set to 0 (once after a force-stop/relaunch), so a `user_rotation` change did nothing until it was set to 0 again; cause not found (§5 quirk). The in-memory "Untitled" from New dream stays in the list after Back until the page rebuilds (desktop P8 behaviour).

## Phase M7 — To-Do
- **Status:** Done, with gaps listed below (2026-11-27 21:04–22:20 local, Juno's OnePlus 12R, debug build of `5265a97f` with `lib/` clean; the cold re-login's rebuild at 22:14 also took in Juno's uncommitted Gaia routines work, which doesn't touch To-Do; qa-130). Bugs: BUG-446 (Major), BUG-447, 448, 449, 450, 452, 453, 454, 455, 456, 457, 458, 459 (Minor), BUG-451 (Cosmetic); notes added to BUG-413 and BUG-071. **Not covered:** screen off/on and an incoming call mid-edit (§6b rows), task images (the strip's picker/paste; M3 covered the routes), list rename/colour/delete (shared dialogs, P5/P9), the row menu's Send to bottom / Due today / Due tomorrow / Pick a date, subtask ⋮ actions and subtask reorder, Vim on the composer (M3, BUG-410), the confetti itself (too short for `screencap`; the complete sound did play, see below).
- **Desktop reference:** P9 (BUG-012 and the subtask draft store from FV).
- **HLD docs:** TODO_EDIT_PANEL_UI.md, TODO_LIST_SEARCH_HLD.md, SOFT_DELETE_TOAST.md, UNDO.md
- **Method:** touch through `phone.ps1` (`tap`, `long`, `swipe`, `type`, `clip`, `key '0; …'`), `vm.ps1 -Profile phone find/field`, `phone.ps1 ui` for menus and the permission prompt, `phone.ps1 shot` downscaled (status-bar icons blanked), `phone_db.ps1` + Python for the DB. Evals (`evalc.ps1`): `qa/steps/m7-lists.dart.txt` (read `todoListsProvider`), `m7-hide.dart.txt` (toggle Hide completed tasks), `m7-theme.dart.txt` (Dark ↔ Light), `m7-scrolltop.dart.txt` (jump every scrolled list to the top: the only way back up, BUG-446), `m7-draft.dart.txt` (read `todoCaptureDraftProvider`), `m7-targets.dart.txt` (hit-box sizes; too noisy, not used).
- **Part B:**
  - [x] Composer with the soft keyboard: Gboard shows ✓ (Done); ✓ adds the task, keeps focus and the keyboard up, and the next one can be typed at once; the new task shows in place (undated tasks go under dated ones). The bottom bar now hides under the keyboard (BUG-398 fixed). Whitespace-only is rejected (the spaces stay). A 326-char title with CJK/emoji ZWJ/Arabic pasted from Gboard's clipboard chip saved exactly and truncates with "…". **Scrolling the list by touch is impossible → BUG-446**: every swipe on a row reorders it.
  - [x] The edit panel on a phone: a tap on a row slides the panel over the list (a ~16 dp strip of the list stays visible); keyboard down on open. Title → Gboard → (Next) → Notes; Gboard ↵ in Notes inserts a newline (desktop Enter closes the panel); `#m7tag` pill. Subtasks: Add subtask + ✓ keeps focus, newest first. Date & time picker: Tomorrow, typed "9:30 AM" (BUG-420/422 as known); repeat menu → Custom… opens by tap (numeric keyboard, "2 days" → `daily;i=2`); bell → "15 minutes before" raised the Android notification prompt (Allow) and wrote `entity_reminders_table` (offset 15). Every closing popover re-raised the keyboard on the last text field (BUG-413 note). → **BUG-448** (Back leaves the page instead of closing the panel), **BUG-449** (subtask rows painted over the image strip / Add subtask), **BUG-450** (date reads "Sat,…"), **BUG-451** ("Move to journal" flag). Esc does nothing in the panel.
  - [x] Complete/uncomplete by tap: the row checkbox completes (Completed (n) section appears; uncomplete puts the task back at the top of its class); the panel's checkbox on a moved repeating task rolled it Nov 28 → Nov 30 and logged a completion row (BUG-065 holds). Completed section collapse persisted (`todo_completed_section_expanded` 0). Hide completed tasks (by eval) hides the section → **BUG-454** (FlutterError). Star sorts a task to the top of its date class. The complete sound played: logcat shows Voyager's audio track starting at both completions (Sounds on). Two taps 0.15 s apart on the same checkbox cancel out (the second un-ticks the row still playing its check, by design per BUG-068's fix); 0.6 s apart they complete two tasks in order; the list didn't jump and no layout-cycle error (BUG-068 holds). Drag-reorder: a deliberate slow drag of an unstarred task above starred ones snapped back (sort rules); every quick swipe reorders (BUG-446).
  - [x] List search: no search button; the touch route is `/search ` typed in the composer, which hands off to the bar (live filter, "11 matches", AND tokens). The first match opens in the panel over the results; Gboard's ✓ doesn't walk matches → **BUG-453**. A hardware Enter walks (18 → 14 → 16); Esc (`keyevent 111`) closes the bar and the keyboard. Shift+Enter untestable (Gboard eats the chord).
  - [x] Lists manager and list settings: both are centred dialogs, not sheets (the manager's three buttons stack in a staircase at 361 dp; colour grid as BUG-425). New list "Work M7" (Gboard ✓ creates). Its Settings spun forever until the manager was closed → **BUG-452**. Default list switching (`79f5c468`): Work M7 → Default view on (`default_todo_list_id` set), then To-do's settings say "Currently: Work M7" and one toggle moves the default to To-do. After a force-stop the page opened on To-do. Long-press a row → the full row menu (BUG-395's fix holds for To-Do); Move task to → submenu opens on tap → Work M7 moved "M2 add check". Back with that menu open → **BUG-447**.
  - [x] Across midnight (`efa04a45`): a task due today 11:59 PM showed "Nov 27 · 11:59 PM" in the normal colour; the clock set to 00:01 the next day (`auto_time 0; cmd alarm set-time`, app open): the strip clock and the row turned overdue (red) at the next minute tick, ~60 s after the jump; back to normal after `auto_time 1`. A real midnight would land on the tick.
- **Part C:** P9's Blocker/Major marked fixed: **BUG-066 holds** (task with sub A / sub B moved To-do → Work M7 from the panel flag: all three rows got Work M7's `list_id`). Also seen holding: BUG-065 (panel shows the rolled date after move + complete), BUG-068 (rapid ticks, no jump), BUG-395 (row long-press menu), BUG-398 (bottom bar under the keyboard). BUG-012: n/a (qa-130 already has the built-in list; creating Work M7 made no extra list).
- **Five-dimension sweep:**
  - D1 functional: Part B.
  - D2 data: every change read back from the pulled DB (title, notes, due date/time, `daily;i=2`, bell row, `list_id` of parent and subtasks, completions, star, sort order, default list, collapse flag); outbox 0 at every check. Force-stop → relaunch: opens on the default list with everything. Process death: Notes typed then Home inside the debounce, then `am kill` → "PDnote1" saved. Airplane mode: a task added and one completed offline saved locally, outbox stayed 0, nothing lost after reconnecting (the phone's Wi-Fi didn't rejoin by itself after airplane off + Doze: `svc wifi` off/on fixed it; a phone matter, §5). **Cold re-login** (session end → session start): 33 task rows with an identical md5 of id/list/parent/title/notes/due/flags/recurrence/deleted_at, 2 lists, 9 completions, 2 to-do bells, default list To-do; the page opened on To-do. No desktop profile holds qa-130.
  - D3 visual: Dark + Scatter at 361 dp; 360×640 (list fine; panel's Add subtask under the footer until scrolled; Notes usable with the keyboard up; status strip 11 px = BUG-415); landscape (expanded shell, list + panel side by side) → **BUG-455** with the keyboard up; tablet 800 dp (rail + list + panel, fine); font 2.0 → **BUG-456** (list fine). Light spot-check: page and panel fine, petals drift over the rows; list name in the header still pale (BUG-071 note). Back to Dark. Errors: BUG-420's 6.3 px (picker), BUG-454, BUG-415's 11 px, BUG-455's 32/0.143 px; nothing else; no FATAL/ANR in logcat.
  - D4 touch/Back/keyboard: long-press covers the right-click row menu; submenus open on tap. Back: hides the keyboard first, then leaves To-Do for Journal even with the panel or a menu open (BUG-447, BUG-448). IME: composer ✓ adds, Title → Next → Notes, Notes ↵ newline, Custom repeat gets the numeric keyboard. Hardware keys: Enter walks search matches, Esc closes search (nothing in the panel), Ctrl+Tab acts as Tab (focus to Notes), harmless. Targets → **BUG-457**.
  - D5 failures: whitespace-only task (rejected), 326-char intl title, rapid ticks, offline, Home + process death, force-stop, rotation mid-edit → **BUG-459**, Doze (`force-idle` with the app backgrounded) → resumed with the panel open, clock jump past midnight. The stray composer "c" → **BUG-458**. [~] deferred: screen off/on (lock), incoming call (Juno). Permission: the notification prompt appeared on the first bell and Allow worked; denial not driven (M4 covered it).
- **Skipped/blocked:** see Status.
- **Leads (not logged):** a `/search task 1` sent as one `input text` burst reached the bar as "ask 1" (first letter after the space lost); typed with a pause it was fine (adb speed?). The list keeps its scroll offset per list and after search (P9 lead), which with BUG-446 leaves no way back to the top. An empty list (Work M7 before its first task) shows a blank page, no empty-state hint. Undo after a task delete also opens the restored task in the panel. Submenus draw over their parent menu's lower items at phone width.

## Phase M8 — Calendar
- **Status:** Done, with gaps (2026-12-02 21:47–22:40, OnePlus 12R, debug build of `c2829928` + uncommitted work in `lib/`, qa-130). Not run: workouts on the calendar (qa-130 has no workout data; M17), "Also show" overlays (not driven on the phone), touch-target measurement, Doze. [~] deferred: screen off/on (lock), incoming call (Juno). The phone dropped off USB for ~4 min at 22:13 (Juno reseated it; the app kept running).
- **Desktop reference:** P10.
- **HLD docs:** WEEKLY_CALENDAR.md, CALENDAR_OVERLAY_HLD.md, TIME_SELECTOR.md
- **Part A (P10 flows, by touch):** Import (paste through Gboard's clipboard chip, 14 events from `qa/steps/m8-import1.json`, all dates/times right) → **BUG-601**. Views Week/Month/Year, the ‹ › arrows, the clock button (back to today), Year → tap a month zooms into it. Event create from an empty Week slot, a Month day cell and Add event (Title focused, the keyboard's ✓ / Enter saves, Ctrl+Enter by `input keycombination` saves, Esc closes). Recurring: "This event only" edit and delete, "This and all future" delete, all right in the DB. Calendars: New calendar (name + colour), Set as default, the switcher (All calendars / each calendar). To-do markers and completing from the marker's panel.
- **Part B:**
  - [x] Week / month / year at 361 and 360 dp: Month at 361 fine apart from **BUG-603**; Week → **BUG-602**, **BUG-604**; Year → **BUG-607**; 360×640 → **BUG-608**. Swiping left/right doesn't change the period in Month or Week (arrows only; a swipe on Week's timeline scrolls it vertically). The current-date capsule "Wed, Dec 2" stays put while paging and is display-only (tapping it does nothing; the clock button goes to today).
  - [x] Create by tapping a slot / day (no long-press needed; long-press on an event opens Edit/Change colour/Delete). The panel opens with the keyboard up and doesn't fit → **BUG-605**. All-day (from Month) vs timed (from a Week slot); multi-day by long-press a day + tap the end day in the date popover (Dec 16 → 18); weekly repeat from the repeat popover. After a time pick (Done) or a repeat pick the Title is not refocused (keyboard stays down) — but after a **date** pick it is → **BUG-606**.
  - [x] Overlapping events in compact → **BUG-604** (untitled slivers). To-do markers: shown for the **default** calendar's scope only (by design, they disappear in other calendars' views); tap opens the task panel (title, due, list, notes, completion circle); completion → next occurrence; completed markers stay outlined (BUG-080 holds).
  - [x] Calendars manager: create, colour, Set as default, switcher, All calendars. Default calendar switching: a force-stop relaunch opens on the default (M8 Work); after a cold sign-in it doesn't → **BUG-611**. Import dialog with the keyboard up → **BUG-601**. (Hide = the switcher, as on desktop.)
  - [x] Timezone change with an event open (`cmd alarm set-timezone America/Los_Angeles`, 22:22 Toronto): the panel kept "9:00 AM → 10:00 AM", the grid kept every event at its wall-clock time (T Dec10 9–10 still at 9 AM), the app clock moved to 7:23 PM within a minute; DB unchanged (start 14:00Z, version 0). Matches `calendar_models.dart`: an event keeps the wall clock where it was set. Zone restored.
- **Part C:** P10's Blocker/Major marked fixed: **BUG-074 holds** (end typed "12" then ":30p" after start 11a: start stays 11:00 AM). **BUG-078 holds** (Week tap on Friday's occurrence opens Fri, Dec 11; This event only edits that day). Also seen holding: BUG-080 (completed markers), BUG-447 on Calendar (Back closes the long-press menu). BUG-386 not seen.
- **Five-dimension sweep:**
  - D1 functional: Parts A and B.
  - D2 data: every create/edit/delete read back from the pulled DB; outbox 0 at every check. Force-stop → relaunch: everything there, opens on the default calendar. Airplane mode: an event added offline saved locally, nothing lost after reconnecting. Home + process death with a new event typed → lost (**BUG-610**). **Cold re-login**: 23 event rows and 2 calendars with identical md5 (ids, calendar, title, start/end, all-day, recurrence, exceptions, overrides, deleted flags), `default_calendar_id` restored; the page's initial calendar → BUG-611. No desktop profile holds qa-130.
  - D3 visual: Dark + Scatter at 361 dp (BUG-602, 603, 604, 605, 607); 360×640 (**BUG-608**); landscape (expanded shell, **BUG-608**); tablet 800 dp (rail; Week and Month fine, Month shows titles; BUG-075's untitled continuation bar still there); font 2.0 (**BUG-609**). Light spot-check (Week, Month, panel): legible. Back to Dark. No FATAL/ANR in logcat; `voyager_errors.log` got only app-start lines.
  - D4 touch/Back/keyboard: long-press covers the right-click event menu. Back: hides the keyboard, then closes the panel saving the draft (desktop Esc), closes the long-press menu and Manage calendars, then leaves Calendar for Journal (by design since BUG-392). IME ✓ saves. Hardware keys: Esc closes the panel, Ctrl+Enter saves. Touch targets not measured.
  - D5 failures: whitespace-only title (nothing saved), double Save in one adb shell (one event), 130-char title (truncates "LONGTITLE_0…" / "LON…"), offline, process death (BUG-610), force-stop, timezone change. [~] deferred: screen off/on (lock), incoming call (Juno). Doze not run.
- **Test data (qa-130):** calendar "M8 Work" (green, **default calendar**); 14 imported events in Dec 2026 on "Calendar" (OV1–OV6 Dec 9, Daily walk series ending Dec 12 with exceptions Dec 11/12 and override "Fri11 walk", Weekly standup, Monthly rent, multi-day, LONGTITLE); "M8 slot tap" (Dec 8), "M8 back draft" (weekly Thu from Dec 17), "M8 ctrl enter" (Dec 2), "M8 work evt" / "M8 offline evt" / "M8 dbl save" on M8 Work. "M2 task 17 ed" completed once (next due Dec 4).
- **Skipped/blocked:** see Status.
- **Leads (not logged):** "Synced 2 items" toast appears after every relaunch even with the outbox at 0. Week view never shows a "+N" for hidden overlaps (part of BUG-604). Month at 361 dp shows one event title per day (the rest as "+N").

## Phase M9 — Search
- **Status:** Done, with gaps (2026-12-02 22:41–23:44, OnePlus 12R, debug build of `c2829928` + uncommitted work in `lib/`, qa-130). Not run: check-in notes (qa-130 has no photo series; Search reads journals and dreams only, so check again in M18), cold re-login, desktop spot-check, the Light dialog (results only), touch-target measurement, Doze. [~] deferred: screen off/on (lock), incoming call (Juno).
- **Desktop reference:** P11.
- **Part A (P11 flows, by touch):** seeded journal "Search QA" (14 keyword entries + 300 bulk) and 4 dreams (`qa/steps/m9-seed.dart.txt`; they show after a relaunch, seed-only). Multi-word order-free (`beach went`), case (XYLOPHONE / xylophone), accents (`cafe`, pasted `café`: BUG-090 holds), markers (`foobar`: BUG-089 holds), tags (`#work`, `#alpha #work`, `#multi-tag`), deep hit with a "…" window (`quokkafish`), CRLF body, `100%`, `snake_case`, `a.b*c`, `(paren) [bracket]`, CJK / Arabic / emoji pasted through Gboard's clipboard chip, counts (`proj` 301, `x` 307, `commonword` 300) and the empty state (BUG-087 holds). Dream scope via `/dream` (chip + × to leave; hint cut → **BUG-620**); a note-only dream match still shows no reason (BUG-092). Long-press a result → Statistics / Change Journal / Delete: Delete + Undo toast, Delete then Restore from Manage journals → Recently deleted (back in Search without a restart), Change Journal to Beta; all read back in the DB.
- **Part B:**
  - [x] Search field with the soft keyboard: autofocused with the keyboard up on arrival; the IME key is ✓, not search (**BUG-616**), it hides the keyboard and keeps the query. 300 results scroll smoothly with the keyboard up. A result opens in place without raising the keyboard; with the body focused the dialog fits above the keyboard in portrait (Cancel/Save visible), not in landscape (**BUG-613**). Enter in the body is a newline (BUG-085 holds). Back hides the keyboard, then closes and saves; the query and scroll are kept, but the keyboard comes back up over the results (**BUG-618**). In the dream scope Back leaves Search for Journal (by design since BUG-392); coming back restores scope and query. Dialog row overflow at phone width: **BUG-612**.
  - [x] Gaia messages: not in Voyager's Search (`zebragaia`: no match), though GAIA_HLD §17 says the chat search hooks into it → **BUG-615**. The Gaia page's own chat search works on the phone (hit and "No chats match"), in a ~70 dp box → **BUG-619**.
  - [x] Secure notes never appear: "m9securezeta" in the vault (unlocked and locked) → no match; a pinned note's text → no match. Check-in notes: not driven (no photo series on qa-130; Search's corpus is journals + dreams only, `search_page.dart`).
- **Part C:** P11's Blocker/Major marked fixed: **BUG-084 holds** (autosave on Home, through `am kill`; Back saves; Cancel reverts an autosaved edit; offline edit queued and drained). Also holding: BUG-085, 087, 089, 090. BUG-092 still reproduces (Minor, skipped in P11).
- **Five-dimension sweep:**
  - D1 functional: Parts A and B.
  - D2 data: every edit, delete, restore and move read back from the pulled DB. Home + process death with a dialog edit → kept (BUG-084). Airplane mode: edit saved with outbox 1, 0 after reconnecting. Force-stop/relaunch fine. Not run: cold re-login, desktop.
  - D3 visual: Dark at 361 dp (BUG-612, 620); 360×640 (results fine, dialog BUG-612); landscape (expanded shell with the rail, results fine; dialog with the keyboard **BUG-613**); tablet 800 dp (results and dialog fine); font 2.0 (**BUG-617**); Light spot-check of the results (legible; highlight visible). Back to Dark. Run log: only the overflows above; no FATAL/ANR in logcat. Bottom bar's label row ignores taps (**BUG-614**).
  - D4 touch/Back/keyboard: long-press covers the right-click menu. Back: keyboard, then dialog (saves), then page. Hardware keys: Esc and Ctrl+Enter close the dialog. Touch targets not measured.
  - D5 failures: whitespace-only query (lists entries as for an empty field), 5,000-char pasted query (no lag; empty state prints it all → **BUG-621**), double-tap on a result (one dialog), offline, process death, force-stop. [~] deferred: screen off/on (lock), incoming call (Juno). Doze not run.
- **Test data (qa-130):** journal "Search QA" (`m9-journal`) with `m9-kw-00…13` and `m9-bulk-000…299` (m9-kw-11 moved to Beta; m9-bulk-292 body has " M9EDIT", and others have " M9PDTEXT" / " M9OFFLINE" appended); dreams `m9-dream-0…3`; Gaia chat "M9 gaia chat" (2 messages); secure note "m9securezeta" (vault password `qavault2028`).
- **Skipped/blocked:** see Status.
- **Leads (not logged):** after a Back-close the edited result's snippet updated a few seconds late. The "Syncing with the cloud · N of M items" toast shows on every relaunch.

## Phase M10 — Analytics, trackers & counter statistic
- **Status:** Done, with gaps (2026-12-04 00:20–01:18, OnePlus 12R, debug build of `17c5c243`, `lib/` clean, qa-130, one cold re-login at 01:14). Not run: Doze, desktop spot-check, Vim on the tracker fields, "Fit axis to data", the Dream Today / Workout Today tiles, restoring a deleted tracker from Trash (M20). Moved on: Doze and the desktop spot-check → M22, Vim and "Fit axis to data" → M21, the two tiles → M17. "Show on calendar" has nothing to test (**BUG-642**). Deleting a tracker has no touch route (BUG-625), so delete + Undo was run from the row's menu opened by eval. [~] deferred: screen off/on (lock), incoming call (Juno).
- **Desktop reference:** P12. The counter statistic has **no desktop phase** (§0.3).
- **HLD docs:** ANALYTICS_PAGE.md, ANALYTICS_EXPLANATION.md, LIFE_TRACKER.md, **COUNTER_STATISTIC_HLD.md** (its header still says "design" → **BUG-641**)
- **Part A (P12 flows, by touch):** tiles against a hand count of the DB (372 entries, 38,553 words, longest streak 163, 215 days journaled; 22 open / 7 done / 24 %). Created Number heatmap, Number sparkline with limits, Boolean weekly, Dropdown daily, Boolean monthly, Number yearly and a Counter; validation (inverted limits, no option, duplicate option), option drag-reorder, a typed but not added option kept on Create. Popovers: Number, slider, Boolean, Dropdown; Back and a tap outside cancel; value delete + Undo. Star, drag-reorder of rows, rename. Every write read back from the DB.
- **Part B:**
  - [x] Stat tiles, heatmap, mood card, sparklines at 360 dp and in landscape: tiles and mood card fine. Sparkline and counter cards don't fit (**BUG-626, 627**), nor do the detail popup's calendars and chart labels (**BUG-628, 634**). Landscape is fine without the keyboard. There are no heatmap modes and no grid/list toggle any more (P12). Own rows don't move to the new day after midnight (**BUG-636**).
  - [x] Trackers: all types and cadences (**BUG-633** dialog labels, **BUG-637** names over ~20 characters); values by touch (**BUG-640**: popover behind the keyboard for rows low on the page); no touch route to Delete (**BUG-625**).
  - [x] **Counter statistic:** starting value −5; 20 taps in ~2 s all counted (−5 → 15, one row, version 21); no way to type a value; carry-over across midnight (clock set to 23:59:40: the total stayed, + wrote a Dec 5 row); past day by the detail calendar (Dec 2 −3) and before the creation day (Nov 10 +2), later days shifted; History hides net-0 days; erase and erase + Undo; average / highest / lowest right; offline taps reached the cloud after reconnecting, and after a force-stop while offline (the outbox table stayed at 0: Firestore's own queue held them); delete + Undo brought tracker and rows back. After the re-login (new device id) a tap made a second row for Dec 4, the day showed the sum (+23), and the erase wrote −22 to this device's row only. Rows match HLD §§4–5. Layout: **BUG-626, 631, 632**.
  - [x] Inbox → Analytics: from Journal, tapping a tracker's name in Log stats opens Analytics, scrolls the row to mid-screen and lights it up. Log stats itself: **BUG-629** (field under the keyboard), **BUG-630** (Dropdown shows the previous date's value), BUG-631.
- **Part C:** P12's Major bugs marked fixed: **BUG-097, 099, 101 hold**. Also BUG-098.
- **Five-dimension sweep:**
  - D1 functional: Parts A and B.
  - D2 data: every tracker, value and counter row identical after the cold re-login; force-stop fine; outbox 0.
  - D3 visual: 360×640 fine beyond the bugs above; landscape (keyboard: **BUG-638**); tablet 800 dp fine; font 1.3 and 2.0 (**BUG-639**); Light legible. Run logs: only the overflows logged; no FATAL/ANR.
  - D4 touch/Back/keyboard: Back closes the popover, dialog, detail popup and inbox first. Esc cancels and Ctrl+Enter creates in the dialog. Targets: **BUG-635**.
  - D5 failures: long numbers, inverted limits, 249-character name, double-tap on Create (one tracker), airplane mode, force-stop, Home + process death, rotation mid-edit (text kept, BUG-640's note). [~] deferred: screen off/on (lock), incoming call (Juno). Doze not run.
- **Test data (qa-130):** trackers "M10 Pages" (starred), "M10 Weight", "M10 Gym", "M10 Feeling", "M10 Count", "M10 Rent", "Minutes of guitar practice", "M10 ctrl"; see PROGRESS.md §4.
- **Skipped/blocked:** see Status.
- **Leads (not logged):** an unsaved New tracker dialog is lost on Home + process death. The number keypad offers "−" but the popover drops it ("-5" → 5), while the inbox field accepts it. The second tap of a double-tap on Create lands on the button behind it and opens a new dialog. The slider sets two-decimal values (176.98).

## Phase M11 — Finance A–C
- **Status:** Done, with gaps (2026-12-04 01:33–02:43, OnePlus 12R, debug build of `17c5c243`, `lib/` clean, qa-130, cold re-logins at 02:13 and 02:40). Not run: editing a transaction, bill, budget or category; deleting a bill, budget, category or asset; detaching an asset from its room; the weekly and yearly charts; Income by Source with data; very long text; the ledger search (no touch route, BUG-646); Vim; Doze; desktop spot-check. Moved on: edits and deletes → M20, Vim → M21, Doze and the desktop spot-check → M22, the weekly and yearly charts, Income by Source and very long text → FV-M. [~] deferred: screen off/on (lock), incoming call (Juno).
- **Desktop reference:** P13, P14, P15 (and FV's finance items, e.g. BUG-106's time-zone half that desktop couldn't test).
- **HLD docs:** FINANCIAL_TRACKER.md, FINANCE_BREAKDOWN_AND_LEDGER_UX_HLD.md, FINANCE_HERO_NET_FLOW_CHART_HLD.md, FINANCE_TRANSACTION_ORIGIN_HLD.md, FINANCE_CONTRIBUTION_ROOM_HLD.md, VOYAGER_SHEET_DISMISS_HLD.md
- **Part A (P13–P15 flows, by touch):** one expense through the sheet, 2 bills, 2 budgets, 2 categories, a goal with funds, 2 assets and a shared room made in the UI; ~160 dated rows seeded (`m11-seed`, `m11-real`). Month / 7D / 30D / 90D / YTD legends and December's breakdown equal SQL. Log payment moved the bill to its next cycle.
- **Part B:**
  - [x] Transaction sheet: numeric keypad with "." and "−"; Gboard's ✓ walks Amount → Store → Note → Tags and saves. "1,5", "-5" and too-large amounts are refused with a message (BUG-108 holds). Fastest route to a new transaction: More → Finance → + (three taps; + is on all three tabs).
  - [x] Ledger by day, range picker, chart (press and drag shows a day's values; a tap jumps to that day) and calendar (a tap on Jan 15 jumped there): **BUG-643, 646, 648, 649, 650, 651, 657**. Filters: **BUG-645**.
  - [x] Categories, budgets, bills, radar, Analytics tab: donuts and legends fit; **BUG-644, 647**. Long-press menus work on bills, budgets, breakdown rows and assets.
  - [x] Goals, assets, rooms: create, add funds, over-withdrawal refused, contribute, withdraw, transfer, post-dated contribution, history, delete + Undo; bars right. **BUG-652, 654, 658, 659, 660**.
  - [x] Time zone east of UTC (Pacific/Kiritimati, UTC+14): everything on the right day, also after a wipe and sign-in there and back in Toronto. BUG-106's untested half passes.
  - [x] Tab memory: Analytics + Store after a force-stop, Goals after process death; cleared by `pm clear`, as designed (device-local).
- **Part C:** Major bugs marked fixed: **BUG-106, 128, 129, 132, 134 hold**. Also BUG-108, 121, 125, 126, 127. BUG-113 (skipped) still shows "SATURDAY, OCT 1" for 2016.
- **Five-dimension sweep:**
  - D1 functional: Parts A and B.
  - D2 data: every write read back from the DB; all ten finance tables identical after both cold re-logins; outbox 0.
  - D3 visual: 360×640 (**BUG-648**), landscape (**BUG-649, 651**), tablet 800 dp fine, font 1.3 and 2.0 (**BUG-655**), Light legible (unselected tab labels are pale). Run logs: only RenderFlex overflows; no FATAL/ANR.
  - D4 touch/Back/keyboard: Back closes the menu, date picker and sheet first, except BUG-650. Targets: **BUG-656**. Hardware Enter works; Ctrl+F by `input keycombination` did nothing.
  - D5 failures: triple tap on Add (one row), a row added in airplane mode then force-stop (in the cloud after), Home + process death mid-entry (**BUG-653**), rotation mid-edit (text kept).
- **Test data (qa-130):** see PROGRESS.md §4.
- **Skipped/blocked:** see Status.
- **Leads (not logged):** the ledger's day total counts room contributions and withdrawals, while the Net flow card leaves them out (TODAY −$2,015.99 with a −$2,074.66 month). Selecting a tag chip in the category sheet widens it, so the chips after it move under the finger. Closing the sheet with an invalid amount ("2.228") and nothing else typed keeps no draft. The app clock showed the previous minute in several screenshots (e.g. 1:46 for most of 1:47); it kept time when sampled for two idle minutes. Tapping a bar in Income vs. Expense showed nothing in the screenshot 0.6 s later; holding shows its value. Tapping empty space in the budget sheet drops the keyboard and the sheet with it, so a second tap in the same place hits the backdrop and closes it.

## Phase M12 — Life tracker
- **Status:** Done, with gaps (2026-12-04 17:27–18:08, OnePlus 12R, debug build of `e731a121`, `lib/` clean at the first build; qa-130, one cold re-login at 18:01, whose build also had Juno's uncommitted Gaia edits). Not run: the page left open across midnight, Vim, Doze, desktop spot-check, the note dialog under process death, the delete toast of a very long title, Save on a blank note field (BUG-665). Moved on: Vim → M21, Doze, midnight and the desktop spot-check → M22, the long-title toast → M20, the two note-dialog checks → FV-M. [~] deferred: screen off/on (lock), incoming call (Juno).
- **Desktop reference:** P16.
- **HLD docs:** LIFE_TRACKER.md
- **Part A (P16 flows, by touch):** without a birth date the page asks for it once above the tree. June 15, 1990 typed in Settings → Pages (Enter saves). Weeks 2,257 / 43.40 years, sleep 12 yrs 57 days, 451 moons and heartbeats equal a hand calculation; Tasks 7 equals SQL. Mood 4.9 agrees with SQL's plain average (4.93). The figures move by the minute (BUG-141).
- **Part B:**
  - [x] Tree canvas at 360 dp and in landscape: the sky is full-bleed and the fallen petals don't pile into a column at the edges (BUG-139). Landscape and the 800 dp tablet labels are fine; portrait labels: **BUG-662**.
  - [x] Stat popups: all seven open by tap, fit the screen and close with Back.
  - [x] Bucket list: add by ✓, + and Enter; blanks refused with focus kept; rename (✓, Back and a tap outside save); complete with a note, Skip and un-complete; delete + Undo. **BUG-661, 663, 664, 665, 669, 670, 671**.
- **Part C:** P16 had no Blocker or Major. BUG-136, 139, 140, 141 and 143 hold on the phone; BUG-142's fix makes BUG-662. BUG-137 (Tab) wasn't run. BUG-138 (skipped) is worse by touch (BUG-661).
- **Five-dimension sweep:**
  - D1 functional: Parts A and B.
  - D2 data: every write read back from the DB. All 71 bucket rows and the birth date were identical after the cold re-login; outbox 0. An item added and one completed in airplane mode survived a force-stop and were in the cloud after.
  - D3 visual: 360×640 (**BUG-663**), landscape with the keyboard (**BUG-666**), tablet 800 dp fine, font 1.3 and 2.0 (**BUG-668**), Light legible. Run logs: only RenderFlex overflows; no FATAL/ANR.
  - D4 touch/Back/keyboard: Back closes the keyboard, then the dialog, then the list. Targets: **BUG-661, 669**. Hardware Enter and Esc work; Ctrl+Enter in the note dialog did nothing by `input keycombination` (chords don't reliably arrive that way; §6b's real-keyboard row).
  - D5 failures: blank titles, a 6,603-character title and CJK/Arabic/emoji (wrap, seeded), 70 items, double tap on a circle (BUG-664), airplane mode, force-stop, Home + process death (**BUG-667**), rotation with the note dialog open (text kept). Zone switched to UTC+14 for under a minute with the page open: no wrong figure.
- **Test data (qa-130):** see PROGRESS.md §4.
- **Skipped/blocked:** see Status.
- **Leads (not logged):** during a cold sign-in's restore (still so about a minute in) the page says "Set your birth date in Settings" and Tasks 0 although the birth date is already in the local database. "Set your birth date in Settings" isn't a link. After a rotation the open bucket list stays where the old orientation put it instead of centring. "rot" typed in the note became "not" (the app's autocorrect or Gboard's, not checked). In portrait the tree fills the lower half only and the sky above it is empty.

## Phase M13 — LeetCode
- **Status:** Done, with gaps (2026-12-04 18:15–19:05, OnePlus 12R, debug build of `e731a121` + Juno's uncommitted Gaia edits, LeetCode code unchanged; qa-130, one cold re-login at 19:00). Not run: cheat-sheet tabs, sections and entries CRUD, search with data, export and collapsed state (blocked by **BUG-682**: there is no Edit button on the phone); the Min Stack (Java) and Two Sum (Python) starter helpers (neither came up in the Study queue); offline and airplane-mode checks (a phone call was live on Juno's phone the whole session; the M4 precedent); Light spot-check; BUG-155 (resume under a deck filter). Moved on: Light → M21; cheat-sheet CRUD, the starter helpers, offline and BUG-155 → FV-M ("Owed from M13"). [~] deferred: screen off/on (lock), incoming call (Juno).
- **Desktop reference:** P17, P18. LeetCode username sync stays MANUAL-ONLY.
- **HLD docs:** LEETCODE_TRACKER.md, NEETCODE150.md, LEETCODE_TYPE_HIGHLIGHT_HLD.md, LEETCODE_CHEAT_SHEET_HLD.md, LEETCODE_SCRATCH_PAD.md, LEETCODE_SCRATCH_STARTER_HELPERS.md, SESSION_RESUME_HLD.md
- **Part B:**
  - [x] Dashboard rings, activity calendar/chart and tag matrix at 360 dp. Rings 40/4129 with Easy 14 / Medium 13 / Hard 13 and NeetCode 11/150, the 30-day chart and the tag matrix all equal hand counts of the seed. The rings row scrolls sideways; the legend filters; Back closes the expanded view. 360×640, landscape and an 800 dp tablet fit. **BUG-672, 673, 674**.
  - [x] Track modal with its device-local draft: opens focused (BUG-145 holds). The draft is written to `files/leetcode_track_draft.json` and survives Back and process death; "Picked up your draft" + Clear draft work (BUG-152's message holds; Clear deletes the file). An edited problem has no handle and Back asks "Discard changes?" (BUG-144 holds). The create sheet shows a handle but doesn't drag: **BUG-676**. **BUG-675, 685, 686**.
  - [x] **Session and cram by touch:** tap flips; the Fail/Hard/Good/Easy buttons grade (Good 1d, Fail re-queued, Hard 1d, Easy 3d, one log row each). Hardware U and R undo and redo (log tombstoned, SRS reverted). The touch Undo/Redo and cheat-sheet buttons are off-screen in portrait: **BUG-677**. Cram's ←/→ change no SRS field and write no log. The scratch pad takes focus by tap.
  - [x] **Scratch pad:** soft-keyboard brackets, parentheses, `:` and auto-indent after `if x:` work; language pills switch the highlighting; Compare, Strip and Clear work; the text survives process death (in the session checkpoint). **BUG-678, 679, 680, 681**. Starter helpers not run (see Status).
  - [x] **Cheat sheet:** the phone's route is the icon in the page header, in the Track form and in the expanded scratch editor (all open the same sheet). Its header overflows and hides Edit and Close: **BUG-682**. CRUD, search, export and collapsed state blocked.
  - [x] Session resume toast after process death mid-session: "Resuming your previous session · 19 left" + Start over, also after a cold relaunch.
- **Part C:** P17/P18's Majors: BUG-144 holds (edit sheet: no handle, Back asks). BUG-157 holds by touch: after a tap in the pad, typed letters go into the pad and don't grade the card. BUG-145 and BUG-152 (Minor/Cosmetic) also hold.
- **Five-dimension sweep:**
  - D1 functional: Part B.
  - D2 data: every write read back from the pulled DB (edit, delete + Undo, grades, undo/redo, the long-name create). After the cold re-login: 41 problems, 14 review logs, the 296-character title and the edited "Valid Anagram ed" identical; outbox 0.
  - D3 visual: 360×640, landscape (**BUG-684**), tablet 800 dp fine, font 1.3 and 2.0 (**BUG-683**). Light not run. Run logs: only RenderFlex overflows (168, 183, 65, 14, 102, 321, 12 px); no FATAL/ANR.
  - D4 touch/Back/keyboard: Back closes the keyboard, then the toast/sheet, then the session. Targets: **BUG-679**. Hardware U/R/Esc work. Calendar day hover has no touch route: **BUG-672**.
  - D5 failures: empty name (**BUG-685**), a 296-character name with CJK and emoji pasted (saved intact, ellipsised on the card), double-tap Save (one row), process death mid-draft, mid-session and with the scratch pad open, force-stop. Offline not run (live call).
- **Test data (qa-130):** see PROGRESS.md §4.
- **Skipped/blocked:** see Status.
- **Leads (not logged):** after process death the app reopens on To-Do, not on LeetCode with the sheet; Enter in the Tags field hides the keyboard; a tap on the 30-day chart shows no tooltip; switching the scratch language keeps the other language's starter text (shown unhighlighted); the "Clear draft" toast action missed once when tapped about 2 s after the sheet opened (worked on retry); OxygenOS shows a black `screencap` while the code editor has focus (use `vm.ps1 shot`).

## Phase M14 — Rankings, map & repeat counter
- **Status:** Done, with gaps (2026-12-06 19:34–20:40, OnePlus 12R, debug build of `8c9f47fe`, lib clean at start; qa-130, one cold re-login at 20:34). Not run: the no-key state (needs a build without the Geoapify key, and Juno's tree stopped compiling mid-session); template field editors (Entry/Episode fields tabs) and the gallery/media grid with images (picker opens on Juno's photos); drag-reorder of units/locations by long-press; Light spot-check. Moved on: Light → M21; no-key, field editors, gallery and drag-reorder → FV-M ("Owed from M14"). [~] deferred: pinch-zoom and two-finger rotate (Juno: adb has one pointer), screen off/on (lock), incoming call (Juno).
- **Desktop reference:** P19A, P19B (RANKINGS_MAP_HLD §11's acceptance criteria). The repeat counter has **no desktop phase** (§0.3).
- **HLD docs:** RANKINGS.md, RANKINGS_UI.md, RANKINGS_PARENT_TAGS_HLD.md, RANKINGS_SCORE_INPUT_HLD.md, RANKINGS_MAP_HLD.md, **RANKINGS_COUNTER_HLD.md**
- **Method:** a category "Restaurants" created by touch (child units, both counters and Locations turned on from Manage in landscape, see BUG-689), entries made by touch, then `qa/steps/p19b-seed.dart.txt` (`-Lib features/rankings/rankings_actions.dart`, 200 map items + "Chain Tims" + "Cafes"). The saved device position was overwritten with a fixture point (`qa/steps/m14-devpoint.dart.txt`, `-Lib features/rankings/rankings_map_view.dart`) so map shots show no real position; screenshots that did show it were deleted.
- **Part B:**
  - [x] Categories, parents and children, the edit panel, the score input, tags at 361 dp. Empty state, create dialog (Enter / Done creates; **BUG-690**), the header has no room for the category switcher and its chips overflow (**BUG-688**, Major), Manage is unusable in portrait (**BUG-689**, Major; works in landscape). Stars are display-only (RANKINGS_SCORE_INPUT_HLD §7); the number opens the popover with the number pad: 4.3 → 4.5 (Half), the roller dragged 4 → 3 saved 3.5, Esc reverts. Tags: Enter and comma commit, `#` stripped, lowercased, "rom com" refused. Units added from "Add Episode" by Enter. Rows clip titles to two letters and blank the tag chips (**BUG-694**); the Add button covers the panel (**BUG-692**); Back leaves the page with the panel open (**BUG-693**). Template field editors and the gallery not run (Status).
  - [x] **Repeat counter, full pass:** both toggles saved; every row starts at 1; on touch the row's `+` is invisible and a tap there opens the panel without counting (HLD "Editor-only on touch screens"); the panel's `Count − N +`: three taps → 4 (one `ranking_counts` row, delta 3) and the queued entry went to In progress; 20 taps at ~10/s all counted (24); 30 fast − taps stopped at 1 (delta 0, the extra 7 wrote nothing). Row badge `×3` only when ≥ 2. Units: Pad Thai +3 → `×4` in the unit list, separate from the entry's count; Green curry +2 then Cancel took back exactly 2. Offline: two taps (5) kept and on the server after the cold re-login. Steppers are 24 dp (**BUG-691**). Sorting by count is a non-goal (HLD §2). Matches the HLD's "Changes from the design".
  - [x] **Location permission:** opening the map asks nothing; Locate asks (Precise / Approximate). Don't allow → "Voyager isn't allowed to use your location"; second denial = don't ask again → same toast, no route to settings, stacked toasts that never time out (**BUG-695**). Granted (`pm grant`) → the map centres on the phone with a blue dot. After `pm revoke` the map still opens on that saved fix with the dot (**BUG-696**).
  - [~] **Map gestures:** pan by swipe, tap a bubble (zooms in), tap a pin (opens the panel), long-press a pin → Open / Rate… / Edit location… / Remove this location, Rate… quick-rates (roller), long-press the empty map → New entry here (address reverse-geocoded, created queued) / Add to an existing entry…, tag filter (27 pins + "2 without a location" = 29, header follows), All categories (208 entries, Cafes chip off → 203, no List toggle; reached only in landscape, BUG-688). Attribution covered by the Add button, 28 dp map buttons (**BUG-697**); landscape map is a strip (**BUG-698**). [~] deferred (Juno): pinch-zoom and two-finger rotate.
  - [x] Add location dialog with the keyboard up: search suggestions above the keyboard (5 Tim Hortons), choosing one moves the pin; a Google Maps `/place/…!3d!4d` link pasted from Gboard's clipboard chip → exact coordinates + address; dropped pin; duplicate → "This entry already has a location here", nothing added. Long-press on the empty field gives no Paste (BUG-404 family).
  - [x] Tile cache and offline (airplane mode): cached tiles draw at street and region zoom, an uncached area stays blank, the header shows the offline icon; search → "Search needs a connection"; a pin dropped offline added a branch (coordinates only), and it was on the server after the cold re-login.
  - [ ] The no-key state: not run (Status).
- **Five-dimension sweep:**
  - D1 functional: Part B.
  - D2 data: every write read back from the pulled DB (category toggles, counts, units, score, tags, locations, notes). Force-stop → relaunch (three times) and process death mid-edit (a typed note was saved, status In progress). Cold re-login: 2 categories, 209 entries, 2 units, 3 count rows identical, outbox 0.
  - D3 visual: 360×640 (header overflow 105 px), landscape (BUG-698), tablet 800 dp fine, font 1.3 (143 px) and 2.0 (234 px + 30 px bottom; titles "Map item …"); all in BUG-688. Light not run. Run logs: only RenderFlex overflows; no FATAL/ANR in logcat; `voyager_errors.log` unchanged (62 bytes).
  - D4 touch/Back/keyboard: BUG-691, 693, 697; Back closes the keyboard, the filter popover and the pin menu first; IME Done submits the new-entry dialog and the score popover; hardware Esc reverts the score; Ctrl+Tab does nothing harmful.
  - D5 failures: empty title (nothing created), a 278-character title with CJK/Arabic/emoji pasted (saved whole), double-tap OK (one row), rapid counter taps, offline counter and branch, permission denied / revoked, process death and force-stop.
- **Test data (qa-130):** see PROGRESS.md §4.
- **Leads (not logged):** the filter popover first drew a blank gap above its last tags; a branch added offline keeps bare coordinates after reconnecting (no address filled in later); the dialogs say "Click the map to drop a pin." on a phone and their map attribution loses "Powered by Geoapify" at the left edge; with the keyboard up the Add location dialog hides the chosen address under the map; the app reopens on its start page after process death.
- **Skipped/blocked:** see Status.

## Phase M15 — Jobs
- **Status:** Done, with gaps (2026-12-06 20:48–21:41, OnePlus 12R, debug build of `8c9f47fe` + Juno's uncommitted Gaia edits (Jobs code unchanged); qa-130, one cold re-login at 21:34). Not run: experience snippet edit, delete and drag-reorder by touch; the delete toast's Undo and a Trash restore of an application; stage colour and drag-reorder, category colour; a 300-application seed at phone size; Vim in the Track form and panel Notes. Moved on: those → FV-M ("Owed from M15"). No new §6b rows.
- **Desktop reference:** P20. Opening job URLs stays MANUAL-ONLY (the panel's Open button and the row menu's "Open application URL" exist; not tapped).
- **HLD docs:** JOBS.md, JOBS_SMART_PASTE_HLD.md, JOBS_EXPERIENCE_SNIPPETS_HLD.md
- **Method:** everything made by touch on qa-130 (no seed): four applications, a duplicate (the original then deleted), stage "Phone screen", "Applied" renamed "Sent" (landscape), season "Winter 2027" (archived), category "Fintech" (Globex QA), profile links LinkedIn + GitHub, one experience snippet. Clipboard fixtures set by VM eval (`Clipboard.setData`), so Phone Link copied each QA string to Juno's Windows clipboard.
- **Part B:**
  - [x] The jobs table on a phone: it neither scrolls sideways nor collapses. With all seven columns Company and Season get 10 px (invisible), Title "S…", Notes nothing (**BUG-699**). Columns can hide Date applied, Season and Notes (Company and Title can't be hidden), which makes Company / Title / Status readable; the hidden ones stay reachable in the panel. Long-press on a row opens Status / Seasons / Open application URL / Duplicate / Delete; Back closes it. A row tap opens the panel: status picker (Applied → Interview wrote one event, History shows it), season picker, Notes autosave; Back leaves the page with the panel open (**BUG-702**); the Add button covers History (**BUG-703**).
  - [x] Track modal with smart paste: the open-time sniff from the Android clipboard filled "Senior Engineer (Backend)" + URL, markdown `[Backend Eng](…)` → title + URL, title-only text → title, a 10k-character description → a truncated title, an already-tracked URL → "You have already tracked this posting"; the chip's × clears only what it filled. A paste from Gboard's clipboard strip into the empty URL field skips the split (**BUG-705**); long-press on an empty field offers no Paste (BUG-404 family). Device-local draft: kept across Back ("Picked up where you left off") and across process death (Home → `am kill`), Start over clears it. Company autocomplete by tap ("goo" → Google). IME Next moves Company → Title → URL; Enter in URL only lowers the keyboard. Picking a date brings the keyboard back on Company (**BUG-704**). The suggestion list stays open after Back and hides Role title and the empty-company error (**BUG-706**). Double-tap Save made one row. Hardware Esc closes the form (draft kept); `input keycombination` Ctrl+Enter delivers only Enter (Gboard, known).
  - [x] Stages, categories, seasons manager: portrait is unreadable, names one letter per line (**BUG-700**, Major); adding a stage, season and category works by touch (Enter submits), a company is assigned to a category by search + checkbox, Back lowers the keyboard first. Landscape is readable (one row visible at a time): an in-use stage renamed (Applied → Sent, every row and chip followed; the rename field is hidden by the keyboard, **BUG-708**), an in-use stage deleted ("Interview" stays on Globex as an orphan, history unchanged, as JOBS.md §7.5). Season archived → its application leaves the default list, Include archived brings it back with the archive mark, the Track form then says "No seasons yet". Status events: each create / move wrote one row. Header at 361 dp: lifetime total, statuses folded into "+2" (tap → filter menu, Clear), sparkline; once profile links and an experience exist the right half overflows by 33 px, the sparkline goes and the experience menu can't be opened (**BUG-701**, Major; works in landscape, copy reached the clipboard). Experience snippet created in Settings → Pages with a pasted curly-quote/bullet/NBSP text: warning shown, Clean paste → 32 characters, saved byte for byte. Profile: Enter in LinkedIn saves the dialog (as on desktop); the header's LinkedIn button copied the link.
- **Five-dimension sweep:**
  - D1 functional: Part B; search ("intern") and status filter.
  - D2 data: every write read back from the pulled DB (applications, events, stages, seasons, category + company, snippet). Process death mid-edit twice (Track draft; panel Notes "panel note before kill" saved). Airplane mode: an application saved offline (offline icon shown; `pending_uploads_table` stayed 0) was on the server after the cold re-login. Cold re-login: four applications, five live events, season (archived), category and company, snippet identical; stages "Sent" and "Phone screen" came down and the four seed stages came back when Jobs opened.
  - D3 visual: 360×640 same as standard (BUG-699, 701); tablet 800 dp fine (full table, chips, sparkline); landscape fine apart from BUG-708 and the one-row Manage list; font 1.3 and 2.0 (**BUG-707**); Light spot-check: nothing new. Run logs: RenderFlex overflows only (header 33 px; landscape rename 28 / 5.7 px; font sizes); no FATAL/ANR in logcat.
  - D4 touch/Back/keyboard: BUG-702, 706, 709 (32 dp Columns / Manage / Close, 23 dp status pill, 28 dp experience caret). Back closes the keyboard, row menu, pickers, Manage and the Track form (draft kept) first. Ctrl+Tab did nothing harmful.
  - D5 failures: empty company (error under the suggestion list, BUG-706), a 314-character CJK/Arabic/emoji title (saved whole), a 10k paste, double-tap Save, offline save, process death, delete of an in-use stage.
- **Test data (qa-130):** see PROGRESS.md §4.
- **Leads (not logged):** "Picked up where you left off" wraps to two lines even at font 1.0; the Track form's Close × overlaps the URL field once the form scrolls; the Track form says "No seasons yet" when the only season is archived; the delete confirm names only title and company ("Backend Eng intern at Google"), so it can't tell a duplicate from its original (the row deleted here was the original); in the snippet editor the Clean paste / Cancel / Save buttons stack one per line.
- **Skipped/blocked:** see Status.

## Phase M16 — Study
- **Status:** Done, with gaps (2026-12-07 19:49–20:41, OnePlus 12R, debug build of `8c9f47fe` + Juno's uncommitted Gaia edits (Study code unchanged; `notification_inbox_popover.dart` also changed by the second start); qa-130, one cold re-login at 20:35). Not run: image paste into a card face (only the file-picker route), card Delete → Undo and a Trash restore, folder delete, Fork / Unlink by touch, "Study this linked subset" with cards due, the Hub-scope resume, Vim in the card editor. Moved on: those → FV-M ("Owed from M16"). No new §6b rows.
- **Desktop reference:** P21, P22.
- **HLD docs:** STUDY.md, STUDY_DECK_LINKS_HLD.md, STUDY_IMAGES.md, SESSION_RESUME_HLD.md
- **Method:** qa-130 had no Study data; everything made by touch: folders "M16 Biology" › "M16 Cells", decks "M16 Root deck", "M16 Cell deck" (moved into M16 Cells), a 293-character deck; two cards typed (LaTeX, an image on the front), 502 imported from a clipboard fixture (VM `Clipboard.setData`; Juno's PC clipboard saved and restored around both uses), the Root deck linked into the Cell deck.
- **Part B:**
  - [x] Folders/decks tree and breadcrumb by touch: empty-state New folder / New deck, the floating + menu (New folder, New deck, Populate debug deck), IME Done saves a name, long-press on a tile → Recolor / Rename / Move to… / Delete. Folder Move leaves the folder itself out; deck Move into a subfolder wrote `parent_folder_id`. Breadcrumb taps jump levels; in the workbench it scrolls sideways but opens at its start, so the current deck is off-screen. Back from any folder or deck leaves Study for Journal (**BUG-712**); Study keeps the folder for next time. Workbench at 361 dp and 360×640: the header (breadcrumb, title, Study/Cram, toolbar) stays fixed, so about 1.5 rows of cards show; 504 cards scroll and fling smoothly. Toolbar icons 36×28 dp (**BUG-716**).
  - [x] **The Android-only "buttons"** in `study_name_modal.dart`, `study_move_modal.dart`, `study_move_destination_modal.dart`, `study_link_deck_modal.dart` and `study_linked_deck.dart` are **grab pills** (`if (isAndroid)` → a 36×4 dp handle), not buttons: the modals are bottom sheets on Android. All five open as sheets with the pill; Back closes each (the move sheet closes whole rather than stepping up a level). Name modal with the keyboard up: field, error and Save all above it; whitespace-only → "Name cannot be empty". Link deck: self left out, the link written, the linked tile's switch and the linked view (sheet; header cramped at 361 dp: "M16 Ro…", counts wrap). The linked tile's long-press menu works (Study this linked subset / Fork / Visit / Unlink); Visit → "Included in: M16 Cell deck" link back; the parent counted the linked cards (505 due).
  - [x] Card editor: opens as a sheet with Front focused, fits above the keyboard; `$\frac{a}{b}$`, `^`, `_`, `\sum` typed on the phone render in the live preview and on the tile; invalid `$\frac{$` falls back to raw text. Gboard turned `i=1` into `I=1` (autocorrect on the faces). Add image → the system picker (searched for the pushed test file, never shot) → thumbnail + preview on the front; the reference is `study_cards`/`front`; with an image the Save button sits under the keyboard but the sheet scrolls to it. Dragging the sheet down, Back and hardware Esc with edits each ask "Discard changes?" (Keep editing / Discard); a second Esc keeps editing. **No touch path to a card's Edit / Reverse / Reset progress in the workbench (BUG-710):** tap flips, long-press selects; the selection bar overflows at 361 dp (**BUG-713**). Selection → Move → destination sheet moved a card to another deck.
  - [x] Import text modal with a large paste: 504 lines from Gboard's clipboard chip → "502 cards ready" + preview + "2 lines will be skipped"; Back asks "Discard pasted cards?"; Import wrote 502 cards in ~1 s and listed the skipped lines with numbers and reasons; `\|` kept as a literal pipe, extra pipes stay in the back, CJK/emoji/Arabic intact.
  - [x] **Session and cram by touch:** flip by tap; Fail / Hard / Good / Easy on four new cards → interval/ease 0/2.3, 1/2.35, 1/2.5, 3/2.65 and `due_at` now + interval, matching `applyStudyGrade` (and P22); one review-log row each. The header overflows by 87 px at 361 dp and the undo/redo buttons can't be tapped (**BUG-711**); hardware U / R undo and redo correctly (SRS restored, log row tombstoned and revived). Long-press on the session card → Edit… / Reverse / Reset progress / Delete; Edit updated the card live. Back closes the session to the workbench; re-entering shows "Resuming your previous session · N left" with Start over. Cram: tap flip, ← / → buttons, drags left and right, undo/redo buttons, 20 rapid → taps; no SRS writes (card sums and log count unchanged).
  - [x] Session resume after process death mid-session: one more grade, 3 s, Home → `am kill` (pid gone) → relaunch (opened on To-Do, not Study) → the deck's Study → resume toast "501 left" on the same next card (M16 imp 316). It also resumed after a force-stop.
- **Five-dimension sweep:**
  - D1 functional: Part B.
  - D2 data: every write read back from the pulled DB (folders, decks, cards, image reference, link, review logs). Airplane mode: a card added offline, the outbox 0 after airplane off. Cold re-login: folders 2, decks 3, cards 506, review logs 5, image reference 1 identical (scratch `snap.py`, ignoring version/updated_at); the deck link arrived ~3 min after the rest. The session checkpoint is device-local (gone after `pm clear`, by design).
  - D3 visual: 360×640 as standard plus a tighter grid; landscape (expanded shell) workbench shows one row of cards, session and cram fine; tablet 800 dp fine (four-column grid); font 1.3 and 2.0 (**BUG-715**); session header at 2.0 overflows 254 px (BUG-711); Light spot-check: workbench and session readable. Run logs: RenderFlex overflows only (27, 87/88/254, 142 px, plus 79/123 px at a `wm size` switch); no FATAL/ANR.
  - D4 touch/Back/keyboard: BUG-710, 712, 716. Back closes sheets, dialogs and the session first. IME Done saves names. Hardware: Esc in the editor, U / R in a session; Ctrl+Tab did nothing harmful.
  - D5 failures: whitespace-only name, a 293-character CJK/emoji/Arabic deck name (saved whole; **BUG-714**), double-tap Save (one deck), invalid LaTeX, malformed import lines, 20 rapid cram taps, offline add, process death and force-stop mid-session.
- **Test data (qa-130):** see PROGRESS.md §4.
- **Leads (not logged):** the workbench breadcrumb opens scrolled to its start (current deck off-screen); the fixed workbench header leaves ~1.5 rows of cards at 361 dp and one row in landscape; Gboard autocorrect edits LaTeX on card faces (`i` → `I`); the linked view's header truncates the deck name at 361 dp; after a process death the app reopened on To-Do rather than the page it was on.
- **Skipped/blocked:** see Status.

## Phase M17 — Workout
- **Status:** Not Started
- **Desktop reference:** P23.
- **HLD docs:** WORKOUT_TRACKER.md
- **Part B:**
  - [ ] The compact layout (`workout_page.dart:151`): plans (weekly vs cycle), day columns, the exercise library and detail view, prescriptions and the target editor sheet.
  - [ ] **Active workout:** set entry by numeric keyboard, the rest timer. Then the phone's real case, **the rest timer with the screen off or the app backgrounded**: does it finish on time, does anything alert the user, and is the elapsed time right after resume (Dart timers stop while suspended)? Process death mid-workout: is the workout recoverable?
  - [ ] The workout island stays above the page across bottom-bar switches and doesn't cover the bar (M2).
  - [ ] History list/log/session views; lb/kg; workouts on the calendar.
- **Owed from M10:** the **Dream Today** and **Workout Today** tiles on Analytics (here because they need workout data). Turn on Settings → "Show dream statistics in analytics" and "Show workout statistics in analytics":
  - [ ] With one on, then both (5 and 6 tiles): the tiles fit at 361 dp and at font 1.3 (BUG-639).
  - [ ] Each reads No, then Yes after a dream / a finished workout today; a blank dream stays No (BUG-103). Their detail popups agree with the tile.
  - [ ] Left open across midnight, both go back to No (BUG-636's cause should make them stale). Turn both switches back off.
- **Skipped/blocked:** —

---

## Phase M18 — Photos on Android
- **Status:** Not Started
- **Desktop reference:** P28A, P28B (BUG-284 … BUG-304), MD-18 (BUG-305 … BUG-313). Android capture was MANUAL-ONLY there ("no phone"); with the emulator most of it is testable now. Only what needs a real camera's optics moves to the real-device pass.
- **Scope:** everything in PHOTO_SERIES_HLD on the phone: the vault on the page, series, the **Android capture screen** (camera, ghost overlay, angles, front/back, mirroring), check-ins (capture and gallery), the grid, the viewer, periods and streaks, playback, compare, the alignment editor by touch, series reminders (Android OS notifications), Trash, backups, and **no plaintext on disk**, plus **`FLAG_SECURE`**.
- **HLD docs:** PHOTO_SERIES_HLD.md (all, especially §9 capture, §10 alignment, §16's Android pass, §17 risks), SECURE_NOTES_HLD.md, MEDIA.md, SCHEDULED_REMINDERS_HLD.md
- **Prerequisites:** a fresh account (`-SignUp`), its **vault password** recorded in PROGRESS.md at once. M0's camera check done (the emulator's virtual scene for the back camera; the front camera set to the scene or emulated).
- **Flows:**
  - [ ] Vault states on the page: no vault → set up; locked (stats and the strip show, thumbnails are placeholders, Check in / Playback / Compare disabled); unlocked; Lock; Reset vault. The session shared with Secure Notes (M4).
  - [ ] **`FLAG_SECURE`:** while unlocked, `adb exec-out screencap` is black and the Recents thumbnail is blank; after Lock both are normal. Also check across process death and rotation (the flag must be re-applied to the new activity window).
  - [ ] The vault locks on Home → return, process death, and its idle timeout; it doesn't lock when the inbox closes while Photos is the visible page (§18.7).
  - [ ] **Camera permission:** first capture asks. Deny → a clear state and a route to settings; grant → the preview. No microphone permission is requested (manifest removes RECORD_AUDIO).
  - [ ] **Capture screen:** preview, the shutter, multi-angle series (Skip / Back / Next through angles), review, retake, date and note, save. The **ghost overlay** of the previous photo at the default 35% and at other opacities (§18.4); switching the ghost source if offered.
  - [ ] **Front camera:** saved stills are **unmirrored** (HLD wants them unmirrored; §17 says to watch CameraX). Compare the preview's aspect with the still's at `ResolutionPreset.veryHigh` (§17).
  - [ ] Cancel / Back / scrim / drag with photos taken → "Discard photos?" asks (BUG-286's fix made this cross-platform; on Android it was always there).
  - [ ] Process death **on the capture screen** with photos taken but not saved: what's lost? Any plaintext left behind?
  - [ ] **No plaintext on disk:** after captures and gallery ingests, list `files/`, `cache/` and the camera's temp location through `run-as`. No decodable JPEG/PNG from the session, and the camera's temp file is gone (§16). Pull the vault blobs and check they don't decode.
  - [ ] Check-in from the **gallery** (images pushed in M0) through the Android picker.
  - [ ] Grid (blur, reveal by tap, the long-press menu as the desktop's context menu), the viewer (swipe, pinch, Back), periods, streaks and missed marks.
  - [ ] **Playback** (4 fps default) of a long series (seed 100+ check-ins by VM eval): memory in M23's numbers, no OOM, scrubbing by touch. **Compare** by touch (slider/swipe).
  - [ ] **Alignment editor by touch** (§10 says Windows and Android): drag, pinch-scale, rotate if offered, "Use as reference".
  - [ ] **Series reminders:** an Android notification at the set time (app closed), tap → Photos; a check-in before the fire time cancels it; auto-acknowledge when the period is done; no inbox row while the page is hidden.
  - [ ] Trash for Photos kinds, the 30-day purge of vault blobs; export/import of Photos tables and ciphertext blobs through the Android pickers.
  - [ ] Sign-out with the vault unlocked: everything locked and cleared (§14 teardown).
  - [ ] **Check-in notes never appear in Search** (PHOTO_SERIES_HLD §16; owed from M9, which had no series to test with): give a check-in a note with a unique word, then search for it with the vault unlocked and locked, in the journal scope and in `/dream`. Expect no match, and no note text in any result or snippet.
- **Five-dimension sweep:** D3 the capture screen at every size and rotation (camera preview orientation!), D5 storage near full (`adb shell` fill a file, if practical), airplane mode during a check-in.
- **Skipped/blocked:** real optics, low light, a real front camera's mirroring on hardware → real-device pass.

---

## Phase M19 — Gaia on the phone
- **Status:** Not Started
- **Desktop reference:** the Gaia live passes recorded in GAIA_HLD.md §19 and each GAIA_*_HLD's live-test section, PROGRESS.md handoffs (qa-124 … qa-128), and `qa/GAIA_REMAINING_TESTS.md`, whose phone items (§D, §F3, and the phone parts of §A, §B, §E3, §E5, §H) were never run or ran only partly. Phone bugs so far: BUG-322, BUG-324, BUG-325, BUG-327, BUG-329, BUG-330, BUG-331, BUG-363 (open, Major), BUG-383.
- **Scope:** the Android Gaia page as the **full remote client** (GAIA_HLD §12, §14, §17): pairing, chats (list, search, pinned, recents, projects, history), sending prompts to a desktop beacon, streaming replies, cards (proposals, questions, permissions) on the phone, Stop and Abort, the queue and drain mode, Status (beacons online, runs, paired devices, Revoke), usage, memories and topics, push notifications (FCM), the no-beacon case, remote power commands (cancelled). Plus every Gaia feature that has a phone surface: fork, rewind, chapters, `/btw`, greetings, token usage, tool-call details, history.
- **HLD docs:** GAIA_HLD.md (§8, §12, §13, §14, §17), GAIA_PROJECTS_HLD.md, GAIA_MEMORY_TOPICS_HLD.md, GAIA_HISTORY_HLD.md, GAIA_FORKING_HLD.md, GAIA_REWIND_HLD.md, GAIA_CHAPTERS_HLD.md, GAIA_BTW_HLD.md, GAIA_GREETINGS_HLD.md, GAIA_TOKEN_USAGE.md, GAIA_TOOL_CALLS.md, GAIA_SETTINGS_HLD.md (which parts exist on the phone), GAIA_AUTONOMY_HLD.md §11.4 (phone prompts in Auto)
- **Prerequisites:** a desktop beacon in a QA profile (`gaiaqa`, qa-128, per the recent handoffs, or a fresh one) on the same account as the phone, with **dummy replies only** (`/msg1`, `/msg4`, `/card1`, `/propose2`, `/slow`, …). No real model turns unless Juno says so. Never run a power command to the end.
- **Flows:**
  - [ ] **Pairing:** pair from the phone (the code/QR flow) → accept on the desktop → the phone shows the beacon online. Decline, then pair again (BUG-324). Revoke on the desktop → the phone can't send, and says why → remove and re-pair.
  - [ ] Chats list on the phone: search, pinned, recents, projects, history; opening a long chat (1,000+ messages) scrolls without jank; BUG-363's scenario (messages written while the desktop was signed out) and whether it's fixed.
  - [ ] **Send a prompt** from the phone → the beacon claims it → the reply streams on the phone. With the phone backgrounded mid-reply → push on completion → tap opens that chat.
  - [ ] **Cards on the phone:** a proposal (Accept / Decline, BUG-322), a question, a permission card. A card the phone saw and then left (BUG-329); the phone dying mid-card (BUG-330, `am kill` while watching); a reply ending in the 60 s after the phone died (BUG-331).
  - [ ] **Stop and Abort** from the phone (GAIA_AUTONOMY §11.4): time to effect (the 2026-11-04 check measured 1.0–1.6 s).
  - [ ] **Queue** on the phone: add, reorder (drag on desktop; record the phone's route, since drags are off on Android, `gaia_page.dart:1507`), copy, pop; drain mode from the phone.
  - [ ] **Status tab:** beacons, runs, devices, Revoke; commands sent from the Status tab are cleaned up and their errors shown (BUG-325).
  - [ ] **Remote power:** start `sleep` from the phone, then **Cancel** within the countdown. The countdown ticks on the phone (BUG-327). The UI warns that it's one-way. Never let it finish.
  - [ ] **No beacon online:** close the desktop beacon → the phone says so, greys out CLI-only agents (GAIA_HLD §12.2); an API-key agent, if configured, is out of scope unless Juno sets one.
  - [ ] **Push:** permission asked only once the phone has paired (`voyager_app.dart:124`); denied → no crash; the FCM token in `gaia_devices`; a notification for a completion, a question and a new card; tap opens the chat; a notification while the app is in the foreground.
  - [ ] Composer on the phone: empty send with a card open (§F3), attachments from the phone (gallery, camera?), long text, Markdown and LaTeX rendering (`11ee048d`), the `/` palette by touch, chips (project, topics) by tap.
  - [ ] Memories and topics on the phone: list, edit, recall chips (BUG-383), the Sort these suggestions.
  - [ ] Fork, rewind, chapters, `/btw`, greetings, token usage and the Moon, tool-call details: each one's phone surface, or its documented absence.
  - [ ] The Gaia sky background on the phone (GAIA_SKY_AUDIT.md): performance in M23, legibility at 360 dp, the starfield stops when hidden (`GaiaController.skyActive`).
  - [ ] Accessibility: Gaia turned off accessibility on desktop because the Flutter engine crashed (`bb148767`). Does TalkBack on the Gaia page crash the app on Android? (M24 runs TalkBack generally; do the Gaia page here.)
- **Five-dimension sweep:** as usual; D5 airplane mode mid-stream, then reconnect: the stream resumes or the message is complete from Firestore.
- **Skipped/blocked:** real model turns and power actions (MANUAL-ONLY unless Juno runs them).

---

## Phase M20 — Trash, soft delete & undo
- **Status:** Not Started
- **Desktop reference:** P24.
- **HLD docs:** TRASH_HLD.md, SOFT_DELETE_TOAST.md, UNDO.md
- **Flows:**
  - [ ] The Undo toast for every deletable kind on the phone: it sits above the bottom bar and the gesture bar, its 8 s dwell, Undo by tap. Does a touch hold pause it the way hover does on desktop? The changed delete toast (`a4f64972`).
  - [ ] Settings → Trash on the phone: list by kind, item detail, restore, permanent delete (confirm), empty trash; long lists scroll.
  - [ ] Restore contracts (a child whose parent is deleted) and erasure, as P24, from the phone.
  - [ ] Delete → Home → process death before the toast ends: the delete stands, and Trash has it.
- **Owed from M12:** the bucket list's delete toast with a very long title (m12-b-long, 6,603 characters, already in Trash: restore it, delete it from the list, Undo).
- **Owed from M11:** on Finance, edit a transaction, a bill, a budget and a category; delete a bill, a budget, a category and an asset, each with Undo and then from Trash; detach an asset from its room.
- **Skipped/blocked:** the 30-day purge needs a clock change (M0's route) or seeded old rows.

---

## Phase M21 — Settings, theming & data management
- **Status:** Not Started
- **Desktop reference:** P25 (BUG-209 … BUG-216). Desktop-only tiles (Start with Windows, folder backups, heat watch, Show in folder) must be absent.
- **HLD docs:** AUTO_BACKUP_HLD.md (§6.1 Android foreground-only, §8 storage and Auto Backup), IMPORT_EXPORT.md, DARK_THEME_AUDIT.md, WHITE_THEME.md, ON_COLOR_LABEL.md, GLASS_BUTTON.md, SCOPE_SWITCHER_HLD.md, BACKGROUND.md
- **Flows:**
  - [ ] Every Settings tile on the phone at 360 dp: accent, theme, palette (long-press as the desktop's right-click Replace everywhere), petals and the geometric texture/wave settings, nav pages (drag reorder by long-press), startup page, week start, birth date, default trackers, weight unit, rest timer, the image switches, image storage, weather location, custom quotes, snippets/dictionary launchers, Vim, autocorrect, Account. Each persists across force-stop, process death and (synced ones) a cold re-login.
  - [ ] **Full Light-theme pass** of every page on the phone (the one full pass; other phases spot-check), including the map tiles.
  - [ ] **System dark mode vs the app theme:** app Dark with the system Light, and the reverse: the status-bar and navigation-bar icons stay legible.
  - [ ] **Sounds** (`app_sounds.dart`, `audioplayers`; §0.3): complete a task, save, log; the Sounds switch off silences them; sounds respect the phone's media volume and Do Not Disturb (record); no crash with the volume at 0.
  - [ ] **Weather location** through the `cloud_functions` plugin (Android path, §0.1): set a location, the strip shows it, the forecast sheet fills. Airplane mode → a clean error.
  - [ ] **Automatic backups on Android:** a run at app start (foreground only); Home → the timers pause; resume → they restart (`voyager_app.dart:476`); retention as P25 (plant files through `run-as`); damaged/unsupported handling. The backup list has no Show in folder; **Save a copy** goes through the Android save picker and writes the bytes (`backup_list_dialog.dart:238`): the saved file is byte-identical (pull and compare). Restore from the list → confirm → data identical (row counts per table), then Undo from "Before restore".
  - [ ] **Export / Import backup** through the Android pickers (SAF): export → a valid ZIP (pull it, run the P25 checks); import onto a fresh account → identical; the P25 failure fixtures (push them to `/sdcard/Download`) → each refused, nothing changed. Cancel each picker.
  - [ ] **Import while offline** (real airplane mode): desktop couldn't test this (P25 "Not covered"). Then reconnect: everything uploads.
  - [ ] **Android Auto Backup excludes `backups/`** (AUTO_BACKUP_HLD §8.2, `backup_rules`): read the built manifest's rules; `adb shell bmgr backupnow com.example.voyager` if the image allows, then check what was included. Otherwise mark it for the real-device pass.
  - [ ] About: build info copy (to the Android clipboard).
  - [ ] Image upload off → a new image is `localOnly`; on → `uploaded` (native Storage); download off → placeholders.
- **Owed from M12:** Vim in the bucket list's add, rename and note fields (BUG-016).
- **Owed from M14:** Light spot-check of Rankings: list, entry panel, map (pins and bubbles legible), Add location dialog.
- **Owed from M13:** Light spot-check of the LeetCode dashboard, Review Deck, Study card and scratch pad.
- **Owed from M11:** Vim in the finance sheets: Esc in Amount, Store, Note and Tags (BUG-112).
- **Owed from M10:**
  - [ ] **Vim in the tracker fields** (with the Vim tile): the New tracker dialog's Name, limits and Add option, and the value popover. Hardware Esc enters Normal, or closes the dialog (record which, against VIM.md); typing on Gboard in Normal drops to Insert (BUG-410). Normal-mode letters need a real keyboard: PROGRESS.md §6b's M3 row.
  - [ ] **Fit axis to data** on "M10 Weight" and "M10 Count": the card and the detail chart start near the lowest value instead of 0, the days before the first value are right, and turning it off restores the 0 axis. It survives a force-stop and a cold re-login. The switch is hidden for heatmap, Boolean and Dropdown trackers.
- **Skipped/blocked:** —

---

## Phase M22 — Sync, offline, lifecycle & Dev page (one device)
- **Status:** Not Started
- **Desktop reference:** P26 (BUG-217 … BUG-223), and the "edits during a long startup download" section. Two-device work is in `MOBILE_SYNC_TEST_PLAN.md`.
- **Scope:** the outbox and offline queue on the phone under **real** network loss (airplane mode, Wi-Fi/data toggles, a flaky link), the Android lifecycle's effect on sync (background, Doze, process death, force-stop with a non-empty outbox), the startup pull on a cold re-login, media upload/download through the native Storage SDK, and the Dev page on the phone.
- **HLD docs:** SAVING.md, DATA_INTEGRITY_AUDIT_REPORT.md, JOURNAL_DATA_LOSS_POSTMORTEM.md, MEDIA.md, RELEASE_CHECKLIST.md
- **Flows:**
  - [ ] **Airplane mode:** create/edit/delete across five kinds → rows in `pending_uploads_table` (record when: immediately, or after the write gate's 45 s, as desktop Force offline did) → airplane off → drains → a cold re-login shows all of it.
  - [ ] **Wi-Fi ↔ mobile data switch** mid-drain (`svc wifi disable` with data on): the drain continues, no duplicates. A 10× fast toggle of airplane mode.
  - [ ] **Flaky network:** the emulator's network delay/speed settings (`adb emu network delay gprs`, `network speed edge`), or toggling every few seconds during a 300-write drain: nothing lost, nothing doubled.
  - [ ] **Force-stop with a non-empty outbox** → relaunch → it drains. **Process death** with a non-empty outbox (Home, `am kill`) → reopen → it drains. Kill mid-drain at roughly half (seed 300 task edits as P26 did).
  - [ ] **Background:** edit, Home immediately: does the upload finish in the background, or wait until the next open? Record how long Android lets it run. Then Doze (`force-idle`) with queued writes → unforce → open the app → drains.
  - [ ] **Resume catch-up:** while the phone is backgrounded, change data from the desktop (any QA profile on the same account; the full matrix is in the sync plan). Reopen the phone: the change shows without a restart.
  - [ ] **Startup pull on a big account** (qa-026's 3,900 docs, or a fresh seed): time it on the phone. Edit during the pull (journal, to-do, transaction), switch pages, Home mid-pull, kill mid-pull → relaunch resumes. Re-check BUG-221 (the to-do lost during a pull).
  - [ ] **Media:** an image added offline uploads on reconnect (re-check BUG-223); download off/on; a 10 MB image on a slow network (`network speed edge`): progress, no ANR.
  - [ ] **Dev page on the phone:** Device ID and Firebase UID match; Force offline (it should behave as on desktop, and now it can be compared with real airplane mode); Verbose sync lines in the log; sync compare and backlog tiles; the conflict banner (force conflict UI) on a phone screen; the error log view and copy; the FPS counter. Destructive tools stay unrun, as on desktop.
  - [ ] The sync activity indicator and connectivity badge in the compact strip during all of the above.
- **Owed from M9:** a cold re-login (sign out → `pm clear` → sign in) on an account with Search data, then Search finds the same results as before: `commonword` 300 matches, the `/dream` hits, and the edited bodies (" M9EDIT"). Also Doze (`force-idle`) with a Search result dialog's edit queued → unforce → it drains. Then a desktop comparison: sign in to the same account on a desktop QA profile and check that the phone's Search edits show there: m9-kw-11 in Beta, bulk-292's " M9EDIT", the restored m9-kw-11, and the deleted-then-undone m9-kw-12 present.
- **Owed from M12:** Doze with a bucket-list edit queued → unforce → it reaches the cloud. The Life page left open across midnight: Weeks Left, Sleep and Full Moons move to the new day (BUG-141). The same account on a desktop QA profile shows the bucket list and the birth date June 15, 1990.
- **Owed from M11:** Doze with a finance row queued → unforce → it reaches the cloud. Then the same account on a desktop QA profile shows M11's finance data (PROGRESS.md §4) on the same days.
- **Owed from M10:** Doze (`force-idle`) with a tracker value and several counter taps queued → unforce → they reach the cloud, each tap counted once. M10 saw `pending_uploads_table` stay at 0 for offline counter taps, so check the cloud row (`qa/steps/m10-cloud.dart.txt`), not only the outbox. Then a desktop comparison: the same account on a desktop QA profile shows M10's trackers (names, colours, order, star), values and "M10 Count" = 3 with the same History.
- **Skipped/blocked:** —

---

## Phase M23 — Performance, memory, stability & release build
- **Status:** Not Started
- **Desktop reference:** none as a phase (desktop had the perf stall log and FPS counter in P26).
- **Scope:** what a phone user feels: start-up time, frame rate, memory, ANRs, and the release build. The emulator's numbers are only relative (it runs on the laptop's CPU and GPU). The real-device pass repeats the key ones.
- **Flows:**
  - [ ] **Cold start** (force-stop → launch) to the first page interactive: `am start -W` gives the activity time; add the time until the page has data. Debug and **release/profile** builds both (debug is far slower). Then a warm start from Recents.
  - [ ] **Frame rate:** `dumpsys gfxinfo com.example.voyager` (janky frames %) for scrolling a long journal list, To-Do with 300 tasks, the calendar morph, the Life tree, the map with 200 pins, Photos playback, and the Gaia chat with the sky. Each with **Dark + Scatter on** (the background animates every frame) and again with it off: Scatter's cost on a phone.
  - [ ] **Memory:** `dumpsys meminfo com.example.voyager` at idle, after visiting every page (the shell keeps every page mounted and warms the rest, `app_router.dart`), during Photos playback of 100+ frames, and after 30 minutes of use. Look for steady growth.
  - [ ] **Low memory:** `am send-trim-memory com.example.voyager RUNNING_CRITICAL`, and `COMPLETE` while backgrounded: no crash, state restored on return.
  - [ ] **ANRs:** watch logcat throughout M1–M22 for `ANR in`. Big pastes, big imports and the startup pull are the likely spots.
  - [ ] **Release build** (`flutter build apk --release` with the same dart-defines; sign with the debug key if no release key is set up, and don't publish anything): Demo is absent from the nav; Dev is reachable only as configured; no debug banner; the app runs the same flows as M1, M2 and M5 without errors. R8/obfuscation issues (a missing class at runtime) show up here, so watch logcat. Note that `phone.ps1 check` reads the DB through `run-as`, which works on debug builds only. A release build needs another guard: sign in by hand with Juno, or confirm the account from the UI before any input.
  - [ ] APK size; installed size after a big sync (`dumpsys package` / `du` through `run-as` on the debug build).
- **Skipped/blocked:** battery drain and thermal behaviour (real-device pass).

---

## Phase M24 — Accessibility
- **Status:** Not Started
- **Scope:** TalkBack, font scale, contrast and touch targets across the app. Desktop never tested a screen reader (Flutter exposed no semantics tree to the harness there).
- **Flows:**
  - [ ] **TalkBack on** (`settings put secure enabled_accessibility_services com.google.android.marvin.talkback/com.google.android.marvin.talkback.TalkBackService` + `accessibility_enabled 1`, if TalkBack is on the image): walk the login page, the bottom bar and More, and the main page of each section. Every control has a spoken label (icon-only buttons with tooltips should read their tooltip); no crash. Gaia's page is done in M19. **Turn TalkBack off afterwards** (it changes how every tap works).
  - [ ] **Font scale 2.0** on every page (D3 did each page's main screen; here the dialogs, sheets and toasts): no clipped labels, no overflow errors.
  - [ ] **Touch targets:** list any control under 48 dp found during M1–M22 (`kMinTouchTarget`).
    - Owed from M9 (not measured there): Search's result rows, the `/dream` scope chip's ×, the result dialog's bookmark, weather and date controls, and the Gaia page's chat search box (BUG-619).
  - [ ] **Contrast:** the light and dark themes' text on lit triangles and glass panels, at phone brightness (DARK_THEME_AUDIT.md, WHITE_THEME.md expectations).
    - Owed from M9: Search's result editor (journal and dream) in Light. M9 checked only the results list in Light.
  - [ ] **Reduce motion** (`settings put global animator_duration_scale 0`, `transition_animation_scale 0`, `window_animation_scale 0`): the app still works; any animation that the app drives itself and doesn't honour this is noted (undo to 1).
- **Skipped/blocked:** —

---

## Fix verification (FV-M) — app changes made during this audit
- **Status:** Not Started
- **Why:** as desktop FV: phase sessions never change app code, but Juno may fix bugs while this audit runs. Each fix gets its own FV-M-n entry (change, commit, what to check on the phone, result), run after the phase that found it is Done.
- **Owed from M12** (checks M12 didn't run): Save on the blank "Add a note?" field of an item that has a note (BUG-665: the code removes the note), and Home + `am kill` with a typed note in that dialog (BUG-667).
- **Owed from M13** (checks M13 didn't run): once BUG-682 is fixed, the cheat sheet by touch: tabs, sections and entries CRUD, search, export (Android save picker), collapsed state across a restart. The scratch starter helpers on Min Stack (Java, `m13-s-03`) and Two Sum (Python, `m13-s-10`). Airplane mode: a grade and a Track save offline survive a force-stop and reach the cloud. BUG-155 (resume under a deck filter) on the phone.
- **Owed from M16** (Study checks M16 didn't run): an image pasted into a card face (Gboard clipboard chip) and one on the back; card Delete → Undo and a Trash restore (media refs back); folder delete with decks; Fork and Unlink → Undo from the linked tile's menu; "Study this linked subset" with cards due; the Hub-scope resume toast; Vim in the card editor. Use qa-130's Study data (PROGRESS.md §4); edit cards from inside a session until BUG-710 is fixed.
- **Owed from M15** (Jobs checks M15 didn't run): experience snippet edit, delete and drag-reorder by touch (Settings → Pages → Experience snippets); the delete toast's Undo on an application and a Trash restore (history back); stage colour (palette) and drag-reorder of stages and seasons, category colour; 300 applications (`qa/steps/p20-seed300.dart.txt`) at 361 dp: scrolling, header counts, search; Vim in the Track form and panel Notes. Use qa-130's jobs data (PROGRESS.md §4); Manage in landscape until BUG-700 is fixed.
- **Owed from M14** (checks M14 didn't run): the map's no-key state (a build without the Geoapify key: "Map unavailable", stored locations listed, a full pasted link still adds); the Entry fields / Episode fields template editors (add, rename, rescale warning, precision) — in landscape until BUG-689 is fixed; the gallery and media grid with images (add from the picker by its search, drag-reorder by long-press, lightbox); drag-reorder of units and locations by long-press. Use qa-130's Restaurants (PROGRESS.md §4).
- **Owed from M11** (finance checks M11 didn't run, not fixes; moved here at Juno's request, 2026-12-04). Use qa-130's finance data (PROGRESS.md §4):
  - [ ] **Weekly and yearly charts:** Finance → Analytics → Income vs. Expense → W, then Y. The In / Out / Net totals and a few bars (press and hold for the value) equal SQL; labels and the totals row fit at 361 dp (BUG-647).
  - [ ] **Income by Source with data:** add a deposit or two dated this month (M11's December had none), then switch Spending Breakdown to Income by Source. Amounts equal SQL, the centre doesn't say "spent" (BUG-123), and a long source name fits.
  - [ ] **Very long text:** a 5,000-character note, a 300-character store and name, and emoji/CJK/RTL in the transaction, bill, goal and asset sheets. Saved intact in the DB; rows, cards and delete toasts cut it without an overflow.

---

## Phase M25 — Final review
- **Status:** Not Started
- **Checklist:**
  - [ ] Re-check every Blocker/Major mobile bug for duplicates, including duplicates of **desktop** bugs (same root behaviour seen on both platforms: note it on both entries, don't delete; BUGS.md is append-only).
  - [ ] Confirm every phase M0–M24 and FV-M is Done or has documented skips.
  - [ ] Write a mobile summary at the top of BUGS.md (or a second summary block under the desktop one): counts by severity, by phase, the list of Blockers, which bugs are Android-only vs shared code.
  - [ ] Run PROGRESS.md §6b's "Deferred until the screen lock is off" list in one session with Juno's lock off (ask Juno first, and remind them to turn it back on afterwards). List anything still manual in the summary.
  - [ ] Update PROGRESS.md; final phone SESSION END; restore Juno's global settings on the phone.

---

## Real-device pass (MANUAL, with Juno's phone)

Written when the phases ran on the emulator. **Since 2026-11-22 the phases run on the real phone**, so each phase covers these items where it can: camera optics in M18, OxygenOS battery management in M4/M22, performance and heat in M23, real touch and notifications in their phases. What still needs Juno's hands goes on PROGRESS.md §6b's list: an incoming call, moving between networks (Wi-Fi to cellular, a tunnel, a captive portal), voice typing, Google sign-in, and lock-screen notification text. Use a QA account, never Juno's real one on a test build.

- Camera optics: front-camera mirroring on real hardware, the still vs preview aspect, low light, the ghost overlay outdoors (PHOTO_SERIES_HLD §16, §17).
- OEM battery management (Samsung, Xiaomi, OnePlus): do scheduled reminders still fire with the app closed for a day? Does background sync stop sooner than on stock Android?
- Real performance, battery drain, heat: cold start, scrolling, Scatter's cost, Photos playback, the Gaia sky.
- Real touch: gesture-bar conflicts, palm rejection, one-handed reach to the strip and the bar.
- Real network: switching from Wi-Fi to cellular, a lift or tunnel, a captive portal.
- Real notifications: grouping, lock-screen visibility of reminder text (and that secure-note or check-in text never shows there), Do Not Disturb.
- Android Auto Backup actually excluding `backups/` (M21, if `bmgr` didn't settle it).
- Voice typing in the journal; Gboard image insert.
- Google sign-in end to end (with Juno's consent, on a QA Google account if one exists).
