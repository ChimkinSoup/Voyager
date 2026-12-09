import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:voyager/core/vim/vim_enabled_scope.dart';
import 'package:voyager/core/vim/vim_text_overlay.dart';
import 'package:voyager/core/vim/vim_text_scope.dart';
import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/constants/build_info.dart';
import 'package:voyager/core/constants/hotkey_defaults.dart';
import 'package:voyager/core/layout/window_size_class.dart';
import 'package:voyager/core/platform/dev_profile.dart';
import 'package:voyager/core/platform/launch_at_login.dart';
import 'package:voyager/core/platform/platform_info.dart';
import 'package:voyager/core/reminders/reminder_engine.dart';
import 'package:voyager/core/utils/key_binding.dart';
import 'package:voyager/core/utils/keyboard_focus_utils.dart';
import 'package:voyager/core/widgets/color_picker_field.dart';
import 'package:voyager/core/widgets/field_scroll_padding.dart';
import 'package:voyager/core/widgets/glass_button.dart';
import 'package:voyager/core/widgets/petal_field.dart' show petalColorWeights;
import 'package:voyager/core/widgets/keep_alive_scroll.dart';
import 'package:voyager/core/widgets/rounded_drag_proxy.dart';
import 'package:voyager/core/widgets/voyager_dropdown_button.dart';
import 'package:voyager/core/widgets/voyager_text_field.dart';
import 'package:voyager/core/widgets/voyager_toast.dart';
import 'package:voyager/domain/models/settings_models.dart';
import 'package:voyager/domain/models/enums.dart';
import 'package:voyager/domain/models/study_models.dart';
import 'package:voyager/domain/services/color_palette_codec.dart';
import 'package:voyager/features/shell/shell_destinations.dart';
import 'package:voyager/features/hotkeys/hotkey_service.dart';
import 'package:voyager/features/hotkeys/quick_capture.dart';
import 'package:voyager/features/notifications/notification_history_dialog.dart';
import 'package:voyager/features/rankings/rankings_offline_maps_dialogs.dart';
import 'package:voyager/features/settings/account_section.dart';
import 'package:voyager/features/settings/backup_list_dialog.dart';
import 'package:voyager/features/settings/folder_backup_section.dart';
import 'package:voyager/features/settings/heat_watch_section.dart';
import 'package:voyager/features/trash/trash_dialog.dart';
import 'package:voyager/features/settings/custom_quotes_dialog.dart';
import 'package:voyager/features/settings/services/auto_backup_service.dart';
import 'package:voyager/features/settings/devices_section.dart';
import 'package:voyager/features/settings/dictionary_dialog.dart';
import 'package:voyager/features/settings/job_experience_snippets_dialog.dart';
import 'package:voyager/features/settings/media_storage_dialog.dart';
import 'package:voyager/features/settings/key_binding_dialog.dart';
import 'package:voyager/features/settings/settings_color_palette_section.dart';
import 'package:voyager/features/settings/settings_reveal.dart';
import 'package:voyager/features/settings/settings_tab_memory.dart';
import 'package:voyager/features/settings/snippets_dialog.dart';
import 'package:voyager/features/settings/weather_location_tile.dart';
import 'package:voyager/features/shell/reveal_request.dart';
import 'package:voyager/features/shell/shell_page_storage_keys.dart';

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

/// The tab strip's labels, in order. [_dataTab] holds the automatic-backup
/// tiles the inbox's "Backups failing" row reveals; [_pagesTab] the weather
/// location tile the forecast sheet reveals.
const _settingsTabs = [
  'Account',
  'Appearance',
  'Editing',
  'Pages',
  'Data',
  'About',
];
final _dataTab = _settingsTabs.indexOf('Data');
final _pagesTab = _settingsTabs.indexOf('Pages');
final _aboutTab = _settingsTabs.indexOf('About');

class _SettingsPageState extends ConsumerState<SettingsPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(
    length: _settingsTabs.length,
    vsync: this,
    // A reveal requested before Settings opened: start on the tab holding
    // the requested tiles so they mount and answer it themselves. Otherwise
    // wherever the user left Settings last time, even in an earlier run.
    initialIndex:
        ref.read(revealAutoBackupRequestProvider) ||
            ref.read(revealFolderBackupsRequestProvider)
        ? _dataTab
        : ref.read(revealWeatherLocationRequestProvider)
        ? _pagesTab
        : ref.read(revealHeatWatchRequestProvider)
        ? _aboutTab
        : math.max(0, _settingsTabs.indexOf(SettingsTabMemory.lastTab ?? '')),
  );

  @override
  void initState() {
    super.initState();
    _tabs.addListener(
      () => SettingsTabMemory.remember(_settingsTabs[_tabs.index]),
    );
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  /// Swipes to [tab] while Settings is on screen. Arriving from another page
  /// it jumps there instead, under the page switch's fade, which a swipe
  /// would otherwise play across.
  void _showTab(int tab) {
    if (subtreeIsVisible(context)) {
      _tabs.animateTo(tab);
    } else {
      _tabs.index = tab;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(revealAutoBackupRequestProvider, (_, next) {
      if (next) _showTab(_dataTab);
    });
    ref.listen<bool>(revealFolderBackupsRequestProvider, (_, next) {
      if (next) _showTab(_dataTab);
    });
    ref.listen<bool>(revealWeatherLocationRequestProvider, (_, next) {
      if (next) _showTab(_pagesTab);
    });
    ref.listen<bool>(revealHeatWatchRequestProvider, (_, next) {
      if (next) _showTab(_aboutTab);
    });
    final settingsAsync = ref.watch(settingsProvider.settled);
    final takenHotkeys = ref.watch(unavailableHotkeysProvider);

    return settingsAsync.when(
      data: (settings) => Column(
        children: [
          TabBar(
            controller: _tabs,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [for (final label in _settingsTabs) Tab(text: label)],
          ),
          Expanded(
            // Tiles paint their hover/splash ink on the nearest Material,
            // which the list's clip doesn't cover — without this one, a tile
            // scrolled under the tab bar highlights over the tabs.
            child: Material(
              type: MaterialType.transparency,
              clipBehavior: Clip.hardEdge,
              child: TabBarView(
                controller: _tabs,
                children: [
                  KeepAliveScrollView(
                    storageKey: ShellPageStorageKeys.settingsAccountTab,
                    padding: const EdgeInsets.all(16),
                    children: const [
                      AccountSettingsSection(),
                      SizedBox(height: 16),
                      DevicesSettingsSection(),
                    ],
                  ),
                  KeepAliveScrollView(
                    storageKey: ShellPageStorageKeys.settingsAppearanceTab,
                    padding: const EdgeInsets.all(16),
                    children: [
                      Text(
                        'Colors',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      ListTile(
                        title: const Text('App accent color'),
                        subtitle: Text(formatColorHex(settings.accentColor)),
                        leading: CircleAvatar(
                          backgroundColor: Color(settings.accentColor),
                        ),
                        onTap: () => pickAccentColor(
                          context,
                          ref,
                          settings,
                          (s) => _save(ref, s),
                        ),
                      ),
                      const SizedBox(height: 8),
                      SettingsColorPaletteSection(
                        settings: settings,
                        onSave: (s) => _save(ref, s),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Theme & background',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      ListTile(
                        title: const Text('Theme'),
                        subtitle: Text(
                          settings.themeMode == AppThemeMode.light
                              ? 'Light — cream paper with drifting petals'
                              : 'Dark — geometric night',
                        ),
                        trailing: SegmentedButton<AppThemeMode>(
                          segments: const [
                            ButtonSegment(
                              value: AppThemeMode.dark,
                              icon: Icon(PhosphorIconsRegular.moon),
                              label: Text('Dark'),
                            ),
                            ButtonSegment(
                              value: AppThemeMode.light,
                              icon: Icon(PhosphorIconsRegular.sun),
                              label: Text('Light'),
                            ),
                          ],
                          selected: {settings.themeMode},
                          showSelectedIcon: false,
                          onSelectionChanged: (sel) => _save(
                            ref,
                            settings.copyWith(themeMode: sel.first),
                          ),
                        ),
                      ),
                      if (settings.themeMode == AppThemeMode.light)
                        _PetalSettings(
                          settings: settings,
                          onSave: (s) => _save(ref, s),
                        )
                      else
                        const _GeometricSettings(),
                      const SizedBox(height: 16),
                      Text(
                        'Navigation',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      ListTile(
                        title: const Text('Navigation pages'),
                        subtitle: const Text(
                          "Reorder pages, or hide the ones you don't use",
                        ),
                        trailing: const Icon(PhosphorIconsRegular.caretRight),
                        onTap: () =>
                            _showReorderNavDialog(context, ref, settings),
                      ),
                      ListTile(
                        title: const Text('Startup page'),
                        subtitle: Text(_startupPageLabel(settings)),
                        trailing: const Icon(PhosphorIconsRegular.caretRight),
                        onTap: () =>
                            _showStartupPageDialog(context, ref, settings),
                      ),
                    ],
                  ),
                  KeepAliveScrollView(
                    storageKey: ShellPageStorageKeys.settingsEditingTab,
                    padding: const EdgeInsets.all(16),
                    children: [
                      Text(
                        'Text editing',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      SwitchListTile(
                        title: const Text('Vim keybindings'),
                        subtitle: const Text(
                          'Press Esc in any text box for Normal mode: motions, operators, '
                          'text objects, visual mode and / search. Fields still start in '
                          'Insert, so typing works as usual until you ask for Vim',
                        ),
                        value: settings.vimModeEnabled,
                        onChanged: (v) =>
                            _save(ref, settings.copyWith(vimModeEnabled: v)),
                      ),
                      // Only where the indicator draws: a phone has no Caps
                      // Lock key to show (BUG-399).
                      if (isWindows || isLinux)
                        SwitchListTile(
                          title: const Text('Caps Lock indicator'),
                          subtitle: const Text(
                            'Shows a mark next to the caret while Caps Lock is on and a text '
                            'box has focus. Windows and Linux only — macOS draws its own',
                          ),
                          value: settings.capsLockIndicatorEnabled,
                          onChanged: (v) => _save(
                            ref,
                            settings.copyWith(capsLockIndicatorEnabled: v),
                          ),
                        ),
                      SwitchListTile(
                        title: const Text('Autocorrect'),
                        subtitle: const Text(
                          'Fixes obvious typos in multi-line text boxes as you finish a '
                          'word — only when one dictionary word is a single swapped, '
                          'missing or extra letter away. Backspace right after undoes it '
                          'and stops it happening again for that word',
                        ),
                        value: settings.autocorrectEnabled,
                        onChanged: (v) => _save(
                          ref,
                          settings.copyWith(autocorrectEnabled: v),
                        ),
                      ),
                      ListTile(
                        title: const Text('Text snippets'),
                        subtitle: Text(
                          settings.snippets.isEmpty
                              ? 'Type a shortcut in any text box and expand it into '
                                    'something longer — none set up yet'
                              : '${settings.snippets.length} '
                                    '${settings.snippets.length == 1 ? 'snippet' : 'snippets'}'
                                    '${settings.snippetsEnabled ? '' : ' (disabled)'}',
                        ),
                        trailing: const Icon(PhosphorIconsRegular.textAa),
                        onTap: () => showSnippetsDialog(context),
                      ),
                      const _DictionaryTile(),
                      const SizedBox(height: 16),
                      Text(
                        'Keyboard',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      ListTile(
                        title: const Text('Calendar: previous period'),
                        subtitle: Text(
                          '${formatKeyBinding(settings.calendarNavigateLeftKey)} '
                          '(also Left arrow)',
                        ),
                        onTap: () => _pickCalendarKey(
                          context,
                          ref,
                          settings,
                          previous: true,
                        ),
                      ),
                      ListTile(
                        title: const Text('Calendar: next period'),
                        subtitle: Text(
                          '${formatKeyBinding(settings.calendarNavigateRightKey)} '
                          '(also Right arrow)',
                        ),
                        onTap: () => _pickCalendarKey(
                          context,
                          ref,
                          settings,
                          previous: false,
                        ),
                      ),
                      if (isWindows) ...[
                        ListTile(
                          title: const Text('Journal hotkey'),
                          subtitle: _HotkeySubtitle(
                            '${settings.journalHotkey}\n'
                            'Avoid Ctrl+Shift combos that browsers use (e.g. Chrome DevTools).',
                            taken: takenHotkeys.contains(
                              QuickCaptureKind.journal,
                            ),
                          ),
                        ),
                        ListTile(
                          title: const Text('To-do hotkey'),
                          subtitle: _HotkeySubtitle(
                            '${settings.todoHotkey}\n'
                            'Default is $defaultTodoHotkey so Chrome Ctrl+Shift+T still works.',
                            taken: takenHotkeys.contains(QuickCaptureKind.todo),
                          ),
                        ),
                        ListTile(
                          title: const Text('Finance hotkey'),
                          subtitle: _HotkeySubtitle(
                            settings.financeHotkey,
                            taken: takenHotkeys.contains(
                              QuickCaptureKind.finance,
                            ),
                          ),
                        ),
                        ListTile(
                          title: const Text('Scheduled reminder hotkey'),
                          subtitle: _HotkeySubtitle(
                            settings.reminderHotkey,
                            taken: takenHotkeys.contains(
                              QuickCaptureKind.reminder,
                            ),
                          ),
                        ),
                        ListTile(
                          title: const Text('Quick note hotkey'),
                          subtitle: _HotkeySubtitle(
                            '${settings.noteHotkey}\n'
                            'Adds a quick reminder to the Inbox.',
                            taken: takenHotkeys.contains(QuickCaptureKind.note),
                          ),
                        ),
                        ListTile(
                          title: const Text('Calendar hotkey'),
                          subtitle: _HotkeySubtitle(
                            settings.calendarHotkey,
                            taken: takenHotkeys.contains(
                              QuickCaptureKind.calendar,
                            ),
                          ),
                        ),
                        const _LaunchAtLoginTile(),
                      ],
                      if (isAndroid)
                        const ListTile(
                          title: Text('Global hotkeys'),
                          subtitle: Text('Available on Windows only'),
                        ),
                      const SizedBox(height: 16),
                      Text(
                        'Sound',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      SwitchListTile(
                        title: const Text('Sounds'),
                        subtitle: const Text(
                          'Plays a short sound when you complete, save or log '
                          'something. Off silences every sound, the task '
                          'chime included',
                        ),
                        value: settings.soundsEnabled,
                        onChanged: (v) =>
                            _save(ref, settings.copyWith(soundsEnabled: v)),
                      ),
                    ],
                  ),
                  KeepAliveScrollView(
                    storageKey: ShellPageStorageKeys.settingsPagesTab,
                    padding: const EdgeInsets.all(16),
                    children: [
                      Text(
                        'Journal',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      SwitchListTile(
                        title: const Text('Show quotes on journal entries'),
                        value: settings.showQuotes,
                        onChanged: (v) =>
                            _save(ref, settings.copyWith(showQuotes: v)),
                      ),
                      ListTile(
                        title: const Text('Custom quotes'),
                        subtitle: const Text(
                          'Add your own quotes to the pool a new entry picks from',
                        ),
                        trailing: const Icon(PhosphorIconsRegular.quotes),
                        onTap: () => showCustomQuotesDialog(context),
                      ),
                      ListTile(
                        title: const Text('Day starts at'),
                        subtitle: const Text(
                          'Journal and dream entries written before this count '
                          'toward the previous day',
                        ),
                        trailing: SizedBox(
                          width: 120,
                          child: VoyagerDropdownButtonFormField<int>(
                            // Keyed by the value so a change synced in from
                            // another device replaces what the field shows.
                            key: ValueKey(settings.dayStartHour),
                            initialValue: settings.dayStartHour,
                            isExpanded: true,
                            items: [
                              for (var hour = 0; hour <= 6; hour++)
                                DropdownMenuItem(
                                  value: hour,
                                  child: Text(
                                    DateFormat.j().format(
                                      DateTime(2000, 1, 1, hour),
                                    ),
                                  ),
                                ),
                            ],
                            onChanged: (v) =>
                                _save(ref, settings.copyWith(dayStartHour: v)),
                          ),
                        ),
                      ),
                      WeatherLocationTile(settings: settings),
                      const SizedBox(height: 16),
                      Text(
                        'To-Do',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      SwitchListTile(
                        title: const Text('Hide completed tasks'),
                        subtitle: const Text(
                          'Removes completed tasks and the completed section from to-do',
                        ),
                        value: settings.hideCompletedTasks,
                        onChanged: (v) => _save(
                          ref,
                          settings.copyWith(hideCompletedTasks: v),
                        ),
                      ),
                      SwitchListTile(
                        title: const Text('Sound on task completion'),
                        subtitle: const Text(
                          'Plays a short chime when you complete a task',
                        ),
                        value: settings.taskCompleteSoundEnabled,
                        onChanged: (v) => _save(
                          ref,
                          settings.copyWith(taskCompleteSoundEnabled: v),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Calendar',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      SwitchListTile(
                        title: const Text('Week starts on Monday'),
                        // Purely a display preference now: weekly tracker values are
                        // always filed under Monday (see
                        // [kTrackerStorageWeekStartsMonday]), so this only decides which
                        // column a calendar draws first. It used to re-anchor every
                        // stored weekly value on each flip, which meant a per-device
                        // setting repartitioned synced data — and rewrote each row's
                        // periodStart while leaving its id derived from the old anchor.
                        onChanged: (v) => _save(
                          ref,
                          settings.copyWith(weekStartsOnMonday: v),
                        ),
                        value: settings.weekStartsOnMonday,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Life Tracker',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      ListTile(
                        title: const Text('Birth date'),
                        subtitle: Text(
                          settings.birthDate == null
                              ? 'Not set — the Life Tracker tree will show a placeholder'
                              : DateFormat.yMMMMd().format(settings.birthDate!),
                        ),
                        trailing: const Icon(PhosphorIconsRegular.calendar),
                        onTap: () async {
                          final picked = await showDatePicker(
                            context: context,
                            initialDate:
                                settings.birthDate ?? DateTime(1995, 1, 1),
                            firstDate: DateTime(1900),
                            lastDate: DateTime.now(),
                            builder: (context, child) =>
                                _EnterAcceptsTypedDate(child: child!),
                          );
                          if (picked != null) {
                            _save(ref, settings.copyWith(birthDate: picked));
                          }
                        },
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Analytics',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      // The old companion toggle for the analytics *calendar* view is
                      // gone with that view itself — a statistic's calendar now opens as
                      // a popup from its grid tile, so this one switch governs whether
                      // built-in trackers show up at all.
                      SwitchListTile(
                        title: const Text('Default trackers in grid view'),
                        subtitle: const Text(
                          'Show built-in trackers like Journal Entries in the analytics '
                          'grid view',
                        ),
                        value: settings.showDefaultTrackersInGrid,
                        onChanged: (v) => _save(
                          ref,
                          settings.copyWith(showDefaultTrackersInGrid: v),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Finance',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      SwitchListTile(
                        title: const Text('Show annualized subscription cost'),
                        subtitle: const Text(
                          'Displays each recurring bill\'s yearly total in faint text on '
                          'the Bill Radar (e.g. \$180/yr for a \$15/month plan)',
                        ),
                        value: settings.showAnnualizedSubscriptionCost,
                        onChanged: (v) => _save(
                          ref,
                          settings.copyWith(showAnnualizedSubscriptionCost: v),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Jobs',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      ListTile(
                        title: const Text('Job application profile'),
                        subtitle: Text(_jobProfileSummary(settings)),
                        trailing: const Icon(PhosphorIconsRegular.caretRight),
                        onTap: () =>
                            _showJobProfileDialog(context, ref, settings),
                      ),
                      ListTile(
                        title: const Text('Experience snippets'),
                        subtitle: Text(jobExperienceSnippetsSummary(settings)),
                        trailing: const Icon(PhosphorIconsRegular.caretRight),
                        onTap: () => showJobExperienceSnippetsDialog(context),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'LeetCode',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      ListTile(
                        title: const Text('LeetCode username'),
                        subtitle: Text(
                          settings.leetcodeUsername == null ||
                                  settings.leetcodeUsername!.isEmpty
                              ? 'Not set — Track will open with blank fields'
                              : settings.leetcodeUsername!,
                        ),
                        trailing: const Icon(PhosphorIconsRegular.caretRight),
                        onTap: () =>
                            _showLeetCodeUsernameDialog(context, ref, settings),
                      ),
                      SwitchListTile(
                        title: const Text('View NeetCode 150'),
                        subtitle: const Text(
                          'Show a progress ring for NeetCode 150 problems on the '
                          'LeetCode dashboard',
                        ),
                        value: settings.showNeetCode150,
                        onChanged: (v) =>
                            _save(ref, settings.copyWith(showNeetCode150: v)),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Study',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      ListTile(
                        title: const Text('Grade: Fail'),
                        subtitle: Text(formatKeyBinding(settings.srsFailKey)),
                        onTap: () => _pickGradeKey(
                          context,
                          ref,
                          settings,
                          StudyGrade.fail,
                        ),
                      ),
                      ListTile(
                        title: const Text('Grade: Hard'),
                        subtitle: Text(formatKeyBinding(settings.srsHardKey)),
                        onTap: () => _pickGradeKey(
                          context,
                          ref,
                          settings,
                          StudyGrade.hard,
                        ),
                      ),
                      ListTile(
                        title: const Text('Grade: Good'),
                        subtitle: Text(formatKeyBinding(settings.srsGoodKey)),
                        onTap: () => _pickGradeKey(
                          context,
                          ref,
                          settings,
                          StudyGrade.good,
                        ),
                      ),
                      ListTile(
                        title: const Text('Grade: Easy'),
                        subtitle: Text(formatKeyBinding(settings.srsEasyKey)),
                        onTap: () => _pickGradeKey(
                          context,
                          ref,
                          settings,
                          StudyGrade.easy,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Dream Journal',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      SwitchListTile(
                        title: const Text('Show dream statistics in analytics'),
                        subtitle: const Text(
                          'Adds a stat to the analytics page showing whether you logged '
                          'a dream each day',
                        ),
                        value: settings.showDreamStatistics,
                        onChanged: (v) => _save(
                          ref,
                          settings.copyWith(showDreamStatistics: v),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Workout',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      ListTile(
                        title: const Text('Weight unit'),
                        subtitle: Text(
                          settings.weightUnit == WeightUnit.kg
                              ? 'Kilograms'
                              : 'Pounds',
                        ),
                        trailing: SegmentedButton<WeightUnit>(
                          segments: const [
                            ButtonSegment(
                              value: WeightUnit.lb,
                              label: Text('lb'),
                            ),
                            ButtonSegment(
                              value: WeightUnit.kg,
                              label: Text('kg'),
                            ),
                          ],
                          selected: {settings.weightUnit},
                          showSelectedIcon: false,
                          onSelectionChanged: (selection) => _save(
                            ref,
                            settings.copyWith(weightUnit: selection.first),
                          ),
                        ),
                      ),
                      SwitchListTile(
                        title: const Text('Rest timer between sets'),
                        subtitle: Text(
                          'Starts a ${settings.workoutRestSeconds}s countdown when you '
                          'complete a set',
                        ),
                        value: settings.workoutRestTimerEnabled,
                        onChanged: (v) {
                          // A rest's end rings as a notification while the
                          // app is in the background (BUG-727).
                          if (v) {
                            unawaited(
                              ref
                                  .read(reminderOsNotifierProvider)
                                  .requestPermission(),
                            );
                          }
                          _save(
                            ref,
                            settings.copyWith(workoutRestTimerEnabled: v),
                          );
                        },
                      ),
                      if (settings.workoutRestTimerEnabled)
                        ListTile(
                          title: const Text('Rest length'),
                          subtitle: Slider(
                            value: settings.workoutRestSeconds.toDouble().clamp(
                              15,
                              300,
                            ),
                            min: 15,
                            max: 300,
                            divisions: 19,
                            label: '${settings.workoutRestSeconds}s',
                            onChanged: (v) => _save(
                              ref,
                              settings.copyWith(workoutRestSeconds: v.round()),
                            ),
                          ),
                        ),
                      SwitchListTile(
                        title: const Text('Show workouts on the calendar'),
                        subtitle: const Text(
                          'Adds a small icon to month and week days you worked out on',
                        ),
                        value: settings.showWorkoutsOnCalendar,
                        onChanged: (v) => _save(
                          ref,
                          settings.copyWith(showWorkoutsOnCalendar: v),
                        ),
                      ),
                      SwitchListTile(
                        title: const Text(
                          'Show workout statistics in analytics',
                        ),
                        subtitle: const Text(
                          'Adds a stat to the analytics page showing whether you worked '
                          'out each day',
                        ),
                        value: settings.showWorkoutStatistics,
                        onChanged: (v) => _save(
                          ref,
                          settings.copyWith(showWorkoutStatistics: v),
                        ),
                      ),
                    ],
                  ),
                  KeepAliveScrollView(
                    storageKey: ShellPageStorageKeys.settingsDataTab,
                    padding: const EdgeInsets.all(16),
                    children: [
                      Text(
                        'Notifications',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      ListTile(
                        title: const Text('Notification history'),
                        subtitle: const Text(
                          'Every notification shown on this device in the last '
                          '30 days',
                        ),
                        leading: const Icon(
                          PhosphorIconsRegular.clockCounterClockwise,
                        ),
                        trailing: const Icon(PhosphorIconsRegular.caretRight),
                        onTap: () => showNotificationHistoryDialog(context),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Images',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      SwitchListTile(
                        title: const Text('Upload images to the cloud'),
                        subtitle: const Text(
                          'Off keeps attached images on this device forever. Your other '
                          'devices still see that an image exists, but can never get the '
                          'picture itself',
                        ),
                        value: settings.mediaRemoteUploadsEnabled,
                        onChanged: (v) async {
                          await _save(
                            ref,
                            settings.copyWith(mediaRemoteUploadsEnabled: v),
                          );
                          // Turning uploads on is the moment everything attached while
                          // they were off can finally leave — without this those images
                          // would stay stranded on one device forever.
                          if (!v) return;
                          // Photos too (BUG-300).
                          unawaited(
                            ref
                                .read(vaultMediaServiceProvider)
                                .queueLocalOnlyUploads(),
                          );
                          final queued = await ref
                              .read(mediaServiceProvider)
                              .queueLocalOnlyUploads();
                          if (queued == 0 || !context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                'Queued $queued image${queued == 1 ? '' : 's'} for upload.',
                              ),
                            ),
                          );
                        },
                      ),
                      SwitchListTile(
                        title: const Text('Download images from the cloud'),
                        subtitle: const Text(
                          'Off shows "Download disabled" wherever an image is not already '
                          'on this device, instead of a spinner that never finishes',
                        ),
                        value: settings.mediaRemoteDownloadsEnabled,
                        onChanged: (v) async {
                          await _save(
                            ref,
                            settings.copyWith(mediaRemoteDownloadsEnabled: v),
                          );
                          // What was learned while it was off (BUG-263),
                          // photos' thumbnails included (BUG-300). Prefetch
                          // checked inside.
                          if (v) {
                            unawaited(
                              ref
                                  .read(vaultMediaServiceProvider)
                                  .drainDownloads(),
                            );
                            await ref
                                .read(mediaTransferWorkerProvider)
                                .prefetchMissing();
                          }
                        },
                      ),
                      SwitchListTile(
                        title: const Text('Download images in the background'),
                        subtitle: Text(
                          settings.mediaRemoteDownloadsEnabled
                              ? 'Fetches every synced image after a sync, so they are '
                                    'there next time you are offline'
                              : 'Needs "Download images from the cloud" to be on',
                        ),
                        value: settings.mediaBackgroundPrefetchEnabled,
                        // Prefetch is meaningless while downloads are off, so it is
                        // disabled rather than left on as a setting with no effect.
                        onChanged: settings.mediaRemoteDownloadsEnabled
                            ? (v) async {
                                await _save(
                                  ref,
                                  settings.copyWith(
                                    mediaBackgroundPrefetchEnabled: v,
                                  ),
                                );
                                if (v) {
                                  unawaited(
                                    ref
                                        .read(vaultMediaServiceProvider)
                                        .drainDownloads(),
                                  );
                                  await ref
                                      .read(mediaTransferWorkerProvider)
                                      .prefetchMissing();
                                }
                              }
                            : null,
                      ),
                      const _MediaStorageTile(),
                      const RankingOfflineMapsTile(),
                      const SizedBox(height: 16),
                      Text(
                        'Backup & Restore',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      ListTile(
                        title: const Text('Trash'),
                        subtitle: const Text(
                          'Restore anything deleted in the last 30 days, or delete it '
                          'for good',
                        ),
                        leading: const Icon(PhosphorIconsRegular.trash),
                        trailing: const Icon(PhosphorIconsRegular.caretRight),
                        onTap: () => showTrashDialog(context),
                      ),
                      const _AutoBackupTiles(),
                      if (isWindows) const FolderBackupSection(),
                      ListTile(
                        title: const Text('Export Backup'),
                        subtitle: const Text(
                          'Export everything — journal, tasks, calendar, trackers, '
                          'finance, study, workouts and settings — to a ZIP file',
                        ),
                        leading: const Icon(
                          PhosphorIconsRegular.downloadSimple,
                        ),
                        onTap: () async {
                          // Taken before the save dialog: the export goes ahead
                          // even if this tile is gone by the time it returns.
                          final overlay = Overlay.of(
                            context,
                            rootOverlay: true,
                          );
                          final exporter = ref.read(dataExportServiceProvider);
                          VoyagerToast? toast;
                          try {
                            // saveFile, not getDirectoryPath: on Windows every other
                            // file_picker dialog runs on a spawned isolate, but
                            // getDirectoryPath drives COM's IFileOpenDialog inline on the
                            // platform thread and takes the process down with an access
                            // violation before it ever returns a path.
                            final fileName =
                                'voyager_backup_${DateTime.now().millisecondsSinceEpoch}.zip';
                            if (isAndroid) {
                              // Android's picker writes the file itself
                              // (BUG-746), so the ZIP is built first, in the
                              // cache, copied there natively as a stream (as
                              // bytes, a large one ran the app out of memory),
                              // and removed once handed over.
                              toast = showVoyagerToastIn(
                                overlay,
                                message: 'Exporting backup…',
                              );
                              final temp = await Directory.systemTemp
                                  .createTemp('voyager_export');
                              try {
                                final zip = await exporter.exportDataToZip(
                                  File('${temp.path}/$fileName'),
                                );
                                final target =
                                    await const MethodChannel(
                                      'voyager/save_document',
                                    ).invokeMethod<String>('save', {
                                      'path': zip.path,
                                      'name': fileName,
                                      'mimeType': 'application/zip',
                                    });
                                if (target == null) {
                                  toast.dismiss();
                                  return;
                                }
                                toast.update(
                                  message: 'Backup exported to: $target',
                                  icon: PhosphorIconsRegular.check,
                                  dwell: const Duration(seconds: 5),
                                );
                              } finally {
                                await temp.delete(recursive: true);
                              }
                              return;
                            }
                            final targetPath = await FilePicker.platform.saveFile(
                              dialogTitle: 'Export Backup',
                              fileName: fileName,
                              type: FileType.custom,
                              allowedExtensions: ['zip'],
                            );
                            if (targetPath == null) return;

                            toast = showVoyagerToastIn(
                              overlay,
                              message: 'Exporting backup…',
                            );

                            final file = await exporter.exportDataToZip(
                              File(targetPath),
                            );

                            toast.update(
                              message: 'Backup exported to: ${file.path}',
                              icon: PhosphorIconsRegular.check,
                              dwell: const Duration(seconds: 5),
                            );
                          } catch (e) {
                            if (toast != null) {
                              toast.update(
                                message: 'Export failed: $e',
                                icon: PhosphorIconsRegular.warning,
                                dwell: const Duration(seconds: 5),
                              );
                            } else {
                              showVoyagerToastIn(
                                overlay,
                                message: 'Export failed: $e',
                                icon: PhosphorIconsRegular.warning,
                                dwell: const Duration(seconds: 5),
                              );
                            }
                          }
                        },
                      ),
                      ListTile(
                        title: const Text('Import Backup'),
                        subtitle: const Text(
                          'Restore everything from a ZIP file. Records the backup and this '
                          'device already agree on are left untouched',
                        ),
                        leading: const Icon(PhosphorIconsRegular.uploadSimple),
                        onTap: () async {
                          // Resolved before the first await: the restore
                          // remounts this page, and a failure has to be
                          // reported past that.
                          final overlay = Overlay.of(
                            context,
                            rootOverlay: true,
                          );
                          try {
                            final result = await FilePicker.platform.pickFiles(
                              type: FileType.custom,
                              allowedExtensions: ['zip'],
                            );
                            if (result == null ||
                                result.files.single.path == null) {
                              return;
                            }
                            if (!context.mounted) return;

                            // Behind a pre-restore snapshot, like any other restore.
                            await confirmAndRestoreBackup(
                              context,
                              File(result.files.single.path!),
                            );
                          } catch (e) {
                            showVoyagerToastIn(
                              overlay,
                              message: 'Import failed: $e',
                              icon: PhosphorIconsRegular.warning,
                              dwell: const Duration(seconds: 5),
                            );
                          } finally {
                            // The picker's plain copy of the ZIP in the app's
                            // cache on a phone (BUG-739).
                            if (isAndroid) {
                              await FilePicker.platform.clearTemporaryFiles();
                            }
                          }
                        },
                      ),
                    ],
                  ),
                  KeepAliveScrollView(
                    storageKey: ShellPageStorageKeys.settingsAboutTab,
                    padding: const EdgeInsets.all(16),
                    children: [
                      ListTile(
                        title: const Text('About'),
                        subtitle: Text(
                          'Voyager — local-first journal and productivity\n'
                          'Build $buildLabel',
                        ),
                        trailing: const Icon(
                          PhosphorIconsRegular.copy,
                          size: 18,
                        ),
                        onTap: () async {
                          await Clipboard.setData(
                            ClipboardData(text: buildLabel),
                          );
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Build info copied')),
                          );
                        },
                      ),
                      ListTile(
                        title: const Text('Weather data'),
                        subtitle: const Text('Provided by OpenWeather'),
                        trailing: const Icon(
                          PhosphorIconsRegular.arrowSquareOut,
                          size: 18,
                        ),
                        onTap: () => launchUrl(
                          Uri.parse('https://openweathermap.org/'),
                          mode: LaunchMode.externalApplication,
                        ),
                      ),
                      if (isWindows) const HeatWatchSection(),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('$e')),
    );
  }

  /// Writes through [SettingsNotifier], which publishes the new value itself
  /// — invalidating instead would re-read the row and rebuild every page in
  /// the shell a second time for a value we already have.
  Future<void> _save(WidgetRef ref, AppSettings settings) {
    return ref.read(settingsProvider.notifier).saveSettings(settings);
  }

  /// Rebinds the calendar's previous or next period key. A key the other
  /// direction already has is swapped rather than shared: the other direction
  /// takes this one's old key, since a shared key only ever moves back
  /// (BUG-212).
  Future<void> _pickCalendarKey(
    BuildContext context,
    WidgetRef ref,
    AppSettings settings, {
    required bool previous,
  }) async {
    final current = previous
        ? settings.calendarNavigateLeftKey
        : settings.calendarNavigateRightKey;
    final other = previous
        ? settings.calendarNavigateRightKey
        : settings.calendarNavigateLeftKey;
    final picked = await showKeyBindingDialog(
      context,
      title: previous ? 'Previous period key' : 'Next period key',
      current: current,
    );
    if (picked == null || picked == current) return;
    final swapped = formatKeyBinding(picked) == formatKeyBinding(other);
    final otherKey = swapped ? current : other;
    await _save(
      ref,
      settings.copyWith(
        calendarNavigateLeftKey: previous ? picked : otherKey,
        calendarNavigateRightKey: previous ? otherKey : picked,
      ),
    );
    if (swapped && context.mounted) {
      showVoyagerToast(
        context,
        message:
            '${previous ? 'Next' : 'Previous'} period moved to '
            '${formatKeyBinding(current)}, since '
            '${previous ? 'previous' : 'next'} period took '
            '${formatKeyBinding(picked)}',
        icon: PhosphorIconsRegular.arrowsLeftRight,
        dwell: const Duration(seconds: 4),
      );
    }
  }

  /// Like [_pickCalendarKey], for one of the four grades. A key another grade
  /// already has is swapped rather than shared: the other grade takes this
  /// one's old key, so every grade keeps a key of its own — a shared one only
  /// ever fires the grade checked first (BUG-159). Settings saved before that
  /// can hold one key on several grades; past the first, each of those goes
  /// back to its default key, or to any default no grade is using.
  Future<void> _pickGradeKey(
    BuildContext context,
    WidgetRef ref,
    AppSettings settings,
    StudyGrade grade,
  ) async {
    String keyOf(AppSettings s, StudyGrade g) => switch (g) {
      StudyGrade.fail => s.srsFailKey,
      StudyGrade.hard => s.srsHardKey,
      StudyGrade.good => s.srsGoodKey,
      StudyGrade.easy => s.srsEasyKey,
    };
    AppSettings withKey(AppSettings s, StudyGrade g, String key) => switch (g) {
      StudyGrade.fail => s.copyWith(srsFailKey: key),
      StudyGrade.hard => s.copyWith(srsHardKey: key),
      StudyGrade.good => s.copyWith(srsGoodKey: key),
      StudyGrade.easy => s.copyWith(srsEasyKey: key),
    };
    String defaultOf(StudyGrade g) => switch (g) {
      StudyGrade.fail => defaultStudyFailKey,
      StudyGrade.hard => defaultStudyHardKey,
      StudyGrade.good => defaultStudyGoodKey,
      StudyGrade.easy => defaultStudyEasyKey,
    };
    String label(StudyGrade g) => switch (g) {
      StudyGrade.fail => 'Fail',
      StudyGrade.hard => 'Hard',
      StudyGrade.good => 'Good',
      StudyGrade.easy => 'Easy',
    };
    bool same(String a, String b) => formatKeyBinding(a) == formatKeyBinding(b);

    final current = keyOf(settings, grade);
    final picked = await showKeyBindingDialog(
      context,
      title: '${label(grade)} key',
      current: current,
    );
    if (picked == null || picked == current) return;
    var next = withKey(settings, grade, picked);
    final moves = <String>[];
    for (final other in StudyGrade.values) {
      if (other == grade || !same(keyOf(next, other), picked)) continue;
      bool free(String key) =>
          StudyGrade.values.every((g) => !same(keyOf(next, g), key));
      final String? to = moves.isEmpty
          ? current
          : [
              defaultOf(other),
              for (final g in StudyGrade.values) defaultOf(g),
            ].where(free).firstOrNull;
      if (to == null) continue;
      next = withKey(next, other, to);
      moves.add('${label(other)} moved to ${formatKeyBinding(to)}');
    }
    await _save(ref, next);
    if (moves.isNotEmpty && context.mounted) {
      showVoyagerToast(
        context,
        message:
            '${moves.join(', ')}, '
            'since ${label(grade)} took ${formatKeyBinding(picked)}',
        icon: PhosphorIconsRegular.arrowsLeftRight,
        dwell: const Duration(seconds: 4),
      );
    }
  }

  String _startupPageLabel(AppSettings settings) {
    switch (settings.startupPageMode) {
      case StartupPageMode.first:
        return 'First page in navigation order';
      case StartupPageMode.lastSeen:
        return 'Last seen page';
      case StartupPageMode.custom:
        final path = settings.customStartupPage;
        if (path == null) return 'Custom (none selected)';
        final dest = shellDestinations.cast<ShellDestination?>().firstWhere(
          (d) => d?.path == path,
          orElse: () => null,
        );
        return dest != null ? 'Custom: ${dest.label}' : 'Custom: $path';
    }
  }

  Future<void> _showReorderNavDialog(
    BuildContext context,
    WidgetRef ref,
    AppSettings settings,
  ) async {
    final items = getOrderedDestinations(settings, shellDestinations).toList();
    final hidden = settings.hiddenNavPages.toSet();

    await showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setState) {
            final touch = switch (Theme.of(context).platform) {
              TargetPlatform.android ||
              TargetPlatform.iOS ||
              TargetPlatform.fuchsia => true,
              _ => false,
            };
            return AlertDialog(
              // On a phone the default 40dp inset leaves the labels too little
              // room, and they broke mid-word (BUG-393).
              insetPadding: context.isCompactWidth
                  ? const EdgeInsets.symmetric(horizontal: 16, vertical: 24)
                  : null,
              title: const Text('Navigation pages'),
              content: SizedBox(
                width: 320,
                child: ReorderableListView(
                  shrinkWrap: true,
                  // The default desktop handle makes only the trailing icon
                  // draggable; wrapping each row ourselves makes the whole
                  // option — icon, label and handle — the grab area.
                  buildDefaultDragHandles: false,
                  proxyDecorator: roundedDragProxy,
                  onReorder: (oldIndex, newIndex) {
                    if (oldIndex < newIndex) {
                      newIndex -= 1;
                    }
                    final item = items.removeAt(oldIndex);
                    items.insert(newIndex, item);
                    setState(() {});
                  },
                  children: [
                    for (var i = 0; i < items.length; i++)
                      // On a touch screen a swipe has to scroll the list, so
                      // a reorder starts on a long press there, as Material's
                      // own touch handles do (BUG-393).
                      (touch
                          ? ReorderableDelayedDragStartListener.new
                          : ReorderableDragStartListener.new)(
                        key: ValueKey(items[i].dest.path),
                        index: i,
                        child: _NavPageRow(
                          dest: items[i].dest,
                          hidden: hidden.contains(items[i].dest.path),
                          // Settings stays: it's the only way back to here.
                          onToggleHidden: items[i].dest.path == '/settings'
                              ? null
                              : () => setState(() {
                                  final path = items[i].dest.path;
                                  if (!hidden.remove(path)) hidden.add(path);
                                }),
                        ),
                      ),
                  ],
                ),
              ),
              actions: [
                GlassButton(
                  onPressed: () => Navigator.of(context).pop(),
                  label: 'Cancel',
                  dense: true,
                ),
                GlassButton(
                  onPressed: () {
                    final newOrder = items.map((e) => e.dest.path).toList();
                    _save(
                      ref,
                      settings.copyWith(
                        navPageOrder: newOrder,
                        hiddenNavPages: hidden.toList(),
                      ),
                    );
                    Navigator.of(context).pop();
                  },
                  label: 'Save',
                  dense: true,
                ),
              ],
            );
          },
        );
      },
    );
  }

  /// Names the slots that carry a link, so the tile says what the Jobs header
  /// will actually show without opening the dialog.
  static String _jobProfileSummary(AppSettings settings) {
    final filled = [
      if ((settings.jobProfileLinkedInUrl ?? '').isNotEmpty) 'LinkedIn',
      if ((settings.jobProfileGitHubUrl ?? '').isNotEmpty) 'GitHub',
      if ((settings.jobProfilePortfolioUrl ?? '').isNotEmpty) 'Portfolio',
    ];
    if (filled.isEmpty) {
      return 'Not set — no copy buttons on the Jobs page';
    }
    return '${filled.join(', ')} set';
  }

  Future<void> _showJobProfileDialog(
    BuildContext context,
    WidgetRef ref,
    AppSettings settings,
  ) async {
    await showDialog<void>(
      context: context,
      builder: (context) => _JobProfileDialog(
        settings: settings,
        onSave: (linkedIn, gitHub, portfolio) {
          _save(
            ref,
            settings.copyWith(
              jobProfileLinkedInUrl: linkedIn.isEmpty ? null : linkedIn,
              clearJobProfileLinkedInUrl: linkedIn.isEmpty,
              jobProfileGitHubUrl: gitHub.isEmpty ? null : gitHub,
              clearJobProfileGitHubUrl: gitHub.isEmpty,
              jobProfilePortfolioUrl: portfolio.isEmpty ? null : portfolio,
              clearJobProfilePortfolioUrl: portfolio.isEmpty,
            ),
          );
        },
      ),
    );
  }

  Future<void> _showLeetCodeUsernameDialog(
    BuildContext context,
    WidgetRef ref,
    AppSettings settings,
  ) async {
    // Controller/FocusNode live on the dialog State — disposing them here after
    // showDialog returns races the dismiss animation (TextField still listening).
    await showDialog<void>(
      context: context,
      builder: (context) => _LeetCodeUsernameDialog(
        initialUsername: settings.leetcodeUsername ?? '',
        onSave: (value) {
          _save(
            ref,
            settings.copyWith(
              leetcodeUsername: value.isEmpty ? null : value,
              clearLeetcodeUsername: value.isEmpty,
            ),
          );
        },
      ),
    );
  }

  Future<void> _showStartupPageDialog(
    BuildContext context,
    WidgetRef ref,
    AppSettings settings,
  ) async {
    final ordered = getVisibleDestinations(settings);
    StartupPageMode mode = settings.startupPageMode;
    // Only pages in the rail are offered, so one picked before it was hidden
    // shows as the rail's first page instead.
    String? customPath = settings.customStartupPage == null
        ? null
        : startupPathFor(settings, settings.customStartupPage);

    await showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setState) {
            return AlertDialog(
              title: const Text('Startup page'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  RadioListTile<StartupPageMode>(
                    title: const Text('First page in navigation order'),
                    value: StartupPageMode.first,
                    groupValue: mode,
                    onChanged: (v) => setState(() => mode = v!),
                  ),
                  RadioListTile<StartupPageMode>(
                    title: const Text('Last seen page'),
                    value: StartupPageMode.lastSeen,
                    groupValue: mode,
                    onChanged: (v) => setState(() => mode = v!),
                  ),
                  RadioListTile<StartupPageMode>(
                    title: const Text('Custom page...'),
                    value: StartupPageMode.custom,
                    groupValue: mode,
                    onChanged: (v) {
                      setState(() {
                        mode = v!;
                        customPath ??= ordered.first.dest.path;
                      });
                    },
                  ),
                  if (mode == StartupPageMode.custom)
                    Padding(
                      padding: const EdgeInsets.only(left: 48, top: 8),
                      child: VoyagerDropdownButtonFormField<String>(
                        initialValue: customPath,
                        items: [
                          for (final d in ordered)
                            DropdownMenuItem(
                              value: d.dest.path,
                              child: Row(
                                children: [
                                  Icon(d.dest.icon, size: 16),
                                  const SizedBox(width: 8),
                                  Text(d.dest.label),
                                ],
                              ),
                            ),
                        ],
                        onChanged: (v) => setState(() => customPath = v),
                      ),
                    ),
                ],
              ),
              actions: [
                GlassButton(
                  onPressed: () => Navigator.of(context).pop(),
                  label: 'Cancel',
                  dense: true,
                ),
                GlassButton(
                  onPressed: () {
                    _save(
                      ref,
                      settings.copyWith(
                        startupPageMode: mode,
                        customStartupPage: customPath,
                      ),
                    );
                    Navigator.of(context).pop();
                  },
                  label: 'Save',
                  dense: true,
                ),
              ],
            );
          },
        );
      },
    );
  }
}

/// Opens the app-wide spell-check dictionary, and counts the user's own words
/// in its subtitle.
///
/// Its own widget so that count — which changes every time a word is added
/// from a misspelling popup anywhere in the app — rebuilds one tile instead of
/// the whole settings page.
/// How much disk the image cache is using, plus the low-disk warning.
///
/// Its own widget rather than a row in the list above so that recomputing the
/// cache size — which walks the media directory — rebuilds only this tile and
/// not the whole settings page.
/// The automatic-backups switch and its status row — AUTO_BACKUP_HLD.md §9.
/// Makes Enter in the date picker's typed-date field accept the date, as OK
/// does. The stock dialog maps Enter there to [NextFocusIntent], which only
/// moves focus, so a typed date needed a click on OK. Tab (the same intent)
/// still just moves focus.
class _EnterAcceptsTypedDate extends StatelessWidget {
  const _EnterAcceptsTypedDate({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Actions(
      actions: {
        NextFocusIntent: CallbackAction<NextFocusIntent>(
          onInvoke: (_) {
            final focus = FocusManager.instance.primaryFocus;
            final keys = HardwareKeyboard.instance.logicalKeysPressed;
            final field = focus?.context
                ?.findAncestorStateOfType<EditableTextState>();
            final form = focus?.context == null
                ? null
                : Form.maybeOf(focus!.context!);
            if (field == null ||
                form == null ||
                !(keys.contains(LogicalKeyboardKey.enter) ||
                    keys.contains(LogicalKeyboardKey.numpadEnter))) {
              focus?.nextFocus();
              return null;
            }
            // The field's own validator shows "Invalid format." / "Out of
            // range." and keeps the dialog open, as OK does.
            if (!form.validate()) return null;
            form.save();
            Navigator.of(context).pop(
              MaterialLocalizations.of(
                context,
              ).parseCompactDate(field.textEditingValue.text),
            );
            return null;
          },
        ),
      },
      child: child,
    );
  }
}

/// One page in the navigation pages dialog: drag to reorder, eye to hide.
class _NavPageRow extends StatelessWidget {
  const _NavPageRow({
    required this.dest,
    required this.hidden,
    required this.onToggleHidden,
  });

  final ShellDestination dest;
  final bool hidden;

  /// Null for a page that can't be hidden.
  final VoidCallback? onToggleHidden;

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).disabledColor;
    return ListTile(
      leading: Icon(dest.icon, color: hidden ? muted : null),
      title: Text(
        dest.label,
        style: hidden ? TextStyle(color: muted) : null,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (onToggleHidden != null)
            IconButton(
              tooltip: hidden ? 'Show in navigation' : 'Hide from navigation',
              icon: Icon(
                hidden
                    ? PhosphorIconsRegular.eyeSlash
                    : PhosphorIconsRegular.eye,
              ),
              onPressed: onToggleHidden,
            ),
          const Icon(Icons.drag_handle),
        ],
      ),
    );
  }
}

class _LaunchAtLoginTile extends StatefulWidget {
  const _LaunchAtLoginTile();

  @override
  State<_LaunchAtLoginTile> createState() => _LaunchAtLoginTileState();
}

class _LaunchAtLoginTileState extends State<_LaunchAtLoginTile> {
  var _state = launchAtLoginState();

  // Startup apps can turn the entry off while this tile is alive; returning
  // to the window re-reads it.
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () => setState(() => _state = launchAtLoginState()),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The Run entry is machine-wide: a dev profile would repoint the normal
    // instance's autostart.
    if (devProfile != null) {
      return SwitchListTile(
        title: const Text('Start with Windows'),
        subtitle: Text('Not available in dev profile $devProfile'),
        value: false,
        onChanged: null,
      );
    }
    return SwitchListTile(
      title: const Text('Start with Windows'),
      subtitle: Text(
        _state == LaunchAtLogin.elsewhere
            ? 'Another copy of Voyager starts at login. Turn on to start this one instead'
            : 'Starts hidden in the tray at login, so the hotkeys work right away',
      ),
      value: _state == LaunchAtLogin.on,
      onChanged: (v) {
        try {
          setLaunchAtLogin(v);
        } catch (error) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Could not change Start with Windows: $error'),
            ),
          );
        }
        setState(() => _state = launchAtLoginState());
      },
    );
  }
}

class _AutoBackupTiles extends ConsumerStatefulWidget {
  const _AutoBackupTiles();

  @override
  ConsumerState<_AutoBackupTiles> createState() => _AutoBackupTilesState();
}

class _AutoBackupTilesState extends ConsumerState<_AutoBackupTiles> {
  @override
  void initState() {
    super.initState();
    // Fresh each time Settings opens (§9.2).
    ref.read(autoBackupServiceProvider).refreshStatus();
    if (ref.read(revealAutoBackupRequestProvider)) _reveal();
  }

  /// Answers the inbox's "Backups failing" row.
  void _reveal() => revealSettingsSection(
    context,
    clearRequest: () =>
        ref.read(revealAutoBackupRequestProvider.notifier).state = false,
  );

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(revealAutoBackupRequestProvider, (_, next) {
      if (next) _reveal();
    });
    final service = ref.watch(autoBackupServiceProvider);
    final status = service.status;
    final theme = Theme.of(context);

    final (Color? dot, String word) = switch (status?.health) {
      null => (null, ''),
      AutoBackupHealth.backingUp => (null, 'Backing up…'),
      AutoBackupHealth.off => (theme.colorScheme.outline, 'Off'),
      AutoBackupHealth.attention => (Colors.amber, 'Attention'),
      AutoBackupHealth.notYetBackedUp => (
        theme.colorScheme.outline,
        'Not yet backed up',
      ),
      AutoBackupHealth.due => (theme.colorScheme.outline, 'Due'),
      AutoBackupHealth.healthy => (Colors.green, 'Healthy'),
    };

    return Column(
      children: [
        SwitchListTile(
          title: const Text('Automatic backups'),
          subtitle: const Text(
            'A verified backup every day on this device: the last 3 days, '
            'one about a week old and one about a month old',
          ),
          value: status?.enabled ?? true,
          onChanged: status == null ? null : (v) => service.setEnabled(v),
        ),
        ListTile(
          leading: const Icon(PhosphorIconsRegular.shieldCheck),
          title: Text(
            status == null
                ? 'Reading backups…'
                : [
                        '${status.backupCount} '
                            '${status.backupCount == 1 ? 'backup' : 'backups'}',
                        if (status.snapshotCount > 0)
                          '+ ${status.snapshotCount} restore '
                              '${status.snapshotCount == 1 ? 'snapshot' : 'snapshots'}',
                      ].join(' ') +
                      ' · ${formatBackupBytes(status.totalBytes)}',
          ),
          subtitle: status == null ? null : Text(status.detail),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (status?.health == AutoBackupHealth.backingUp)
                const SizedBox.square(
                  dimension: 10,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else if (dot != null)
                Icon(Icons.circle, size: 10, color: dot),
              const SizedBox(width: 6),
              Text(word, style: theme.textTheme.labelMedium),
              const SizedBox(width: 4),
              const Icon(PhosphorIconsRegular.caretRight),
            ],
          ),
          onTap: () => showBackupListDialog(context),
        ),
      ],
    );
  }
}

class _MediaStorageTile extends ConsumerWidget {
  const _MediaStorageTile();

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    const units = ['KB', 'MB', 'GB'];
    var value = bytes / 1024;
    var unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    return '${value.toStringAsFixed(value >= 10 ? 0 : 1)} ${units[unit]}';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final usage = ref.watch(mediaStorageUsageProvider.settled).valueOrNull;
    final diskLow =
        ref.watch(mediaDiskLowProvider.settled).valueOrNull ?? false;
    final theme = Theme.of(context);

    final pending = usage == null
        ? 0
        : usage.pendingUploadCount + usage.pendingDownloadCount;

    return ListTile(
      title: const Text('Image storage'),
      subtitle: Text(
        usage == null
            ? 'Measuring…'
            : [
                '${usage.assetCount} '
                    '${usage.assetCount == 1 ? 'image' : 'images'}',
                _formatBytes(usage.byteSize),
                if (pending > 0) '$pending waiting to sync',
                if (diskLow) 'Less than 5% of this disk is free',
              ].join(' · '),
        style: diskLow
            ? theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              )
            : null,
      ),
      trailing: Icon(
        diskLow
            ? PhosphorIconsRegular.warningCircle
            : PhosphorIconsRegular.hardDrives,
        color: diskLow ? theme.colorScheme.error : null,
      ),
      onTap: () => showMediaStorageDialog(context),
    );
  }
}

class _DictionaryTile extends ConsumerWidget {
  const _DictionaryTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count =
        ref.watch(customWordsProvider.settled).valueOrNull?.length ?? 0;
    final flagged =
        ref.watch(flaggedWordsProvider.settled).valueOrNull?.length ?? 0;
    // Both numbers once either is non-zero: "custom words" alone stopped
    // describing this list when flags arrived (`FLAGGED_WORDS.md` §7).
    return ListTile(
      title: const Text('Dictionary'),
      subtitle: Text(
        count == 0 && flagged == 0
            ? 'Add extra words the spell checker should accept, or flag ones '
                  'it should mark'
            : flagged == 0
            ? '$count custom ${count == 1 ? 'word' : 'words'}'
            : '$count custom, $flagged flagged',
      ),
      trailing: const Icon(PhosphorIconsRegular.bookOpen),
      onTap: () => showDictionaryDialog(context),
    );
  }
}

/// Light-theme petal controls. Only mounted while the light theme is active.
///
/// Kept in the settings list (not a separate page) so tuning is immediate: the
/// background is live behind the settings sheet, so every slider change is
/// visible as it is dragged.
class _PetalSettings extends ConsumerWidget {
  const _PetalSettings({required this.settings, required this.onSave});

  final AppSettings settings;
  final Future<void> Function(AppSettings settings) onSave;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          title: const Text('Petal color'),
          subtitle: Text(
            '${formatColorHex(settings.petalColor)} · '
            '${(petalColorWeights[settings.minorPetalColors.length][0] * 100).round()}% of petals',
          ),
          leading: CircleAvatar(backgroundColor: Color(settings.petalColor)),
          onTap: () => _pickPetalColor(context, ref),
        ),
        ..._minorColorTiles(context, ref),
        _PetalSlider(
          label: 'Max petals',
          value: settings.petalMaxCount.toDouble(),
          min: 0,
          max: 200,
          divisions: 40,
          valueLabel: settings.petalMaxCount.toString(),
          onChanged: (v) => onSave(settings.copyWith(petalMaxCount: v.round())),
        ),
        _PetalSlider(
          label: 'Fall speed',
          value: settings.petalFallSpeed,
          min: 8,
          max: 120,
          valueLabel: settings.petalFallSpeed.toStringAsFixed(0),
          onChanged: (v) => onSave(settings.copyWith(petalFallSpeed: v)),
        ),
        _PetalSlider(
          label: 'Wind frequency',
          value: settings.petalWindFrequency,
          min: 0.02,
          max: 0.6,
          valueLabel: '${settings.petalWindFrequency.toStringAsFixed(2)} Hz',
          onChanged: (v) => onSave(settings.copyWith(petalWindFrequency: v)),
        ),
        _PetalSlider(
          label: 'Wind burst strength',
          value: settings.petalWindStrength,
          min: 0,
          max: 160,
          valueLabel: settings.petalWindStrength.toStringAsFixed(0),
          onChanged: (v) => onSave(settings.copyWith(petalWindStrength: v)),
        ),
      ],
    );
  }

  Future<void> _pickPetalColor(BuildContext context, WidgetRef ref) async {
    // Ensure the current petal color is always selectable even when it isn't
    // one of the palette swatches (the default rose usually isn't).
    final palette = <int>[
      settings.petalColor,
      ...ref.read(colorPaletteProvider).where((c) => c != settings.petalColor),
    ];
    final picked = await pickColorFromPalette(
      context,
      palette: palette,
      current: settings.petalColor,
      title: 'Petal color',
    );
    if (picked != null) {
      await onSave(settings.copyWith(petalColor: picked));
    }
  }

  /// One tile per configured minor color plus a trailing "add" tile, capped
  /// at 3 minor colors total. See [petalColorWeights] for the ratio each
  /// count maps to.
  List<Widget> _minorColorTiles(BuildContext context, WidgetRef ref) {
    final minors = settings.minorPetalColors;
    final weights = petalColorWeights[minors.length];
    return [
      for (var i = 0; i < minors.length; i++)
        ListTile(
          title: Text('Minor color ${i + 1}'),
          subtitle: Text(
            '${formatColorHex(minors[i])} · '
            '${(weights[i + 1] * 100).round()}% of petals',
          ),
          leading: CircleAvatar(backgroundColor: Color(minors[i])),
          onTap: () => _pickMinorPetalColor(context, ref, i),
          trailing: IconButton(
            icon: const Icon(PhosphorIconsRegular.trash),
            tooltip: 'Remove minor color',
            onPressed: () => _removeMinorPetalColor(i),
          ),
        ),
      if (minors.length < 3)
        ListTile(
          title: const Text('Add minor color'),
          leading: const Icon(PhosphorIconsRegular.plus),
          onTap: () => _addMinorPetalColor(context, ref),
        ),
    ];
  }

  Future<void> _pickMinorPetalColor(
    BuildContext context,
    WidgetRef ref,
    int index,
  ) async {
    final current = settings.minorPetalColors[index];
    final palette = <int>[
      current,
      ...ref.read(colorPaletteProvider).where((c) => c != current),
    ];
    final picked = await pickColorFromPalette(
      context,
      palette: palette,
      current: current,
      title: 'Minor color ${index + 1}',
    );
    if (picked != null) {
      final updated = List<int>.from(settings.minorPetalColors);
      updated[index] = picked;
      await onSave(settings.copyWith(minorPetalColors: updated));
    }
  }

  Future<void> _addMinorPetalColor(BuildContext context, WidgetRef ref) async {
    if (settings.minorPetalColors.length >= 3) return;
    final palette = ref.read(colorPaletteProvider);
    final picked = await pickColorFromPalette(
      context,
      palette: palette,
      current: palette.isNotEmpty ? palette.first : null,
      title: 'Add minor color',
    );
    if (picked != null) {
      final updated = List<int>.from(settings.minorPetalColors)..add(picked);
      await onSave(settings.copyWith(minorPetalColors: updated));
    }
  }

  Future<void> _removeMinorPetalColor(int index) async {
    final updated = List<int>.from(settings.minorPetalColors)..removeAt(index);
    await onSave(settings.copyWith(minorPetalColors: updated));
  }
}

/// The dark theme's counterpart to [_PetalSettings]: the few geometric
/// background knobs worth owning outside Dev. The rest (scale, focal point,
/// variation floor, wave shape and timing) stay in the Dev panels.
///
/// Goes through the params notifiers rather than [AppSettings] directly, so a
/// drag repaints the grid live and persists once, debounced.
class _GeometricSettings extends ConsumerWidget {
  const _GeometricSettings();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texture = ref.watch(geometricTextureParamsProvider);
    final wave = ref.watch(geometricWaveParamsProvider);
    final textureNotifier = ref.read(geometricTextureParamsProvider.notifier);
    final waveNotifier = ref.read(geometricWaveParamsProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _PetalSlider(
          label: 'Grid intensity',
          value: texture.intensity,
          min: 0,
          max: 1,
          divisions: 100,
          valueLabel: '${(texture.intensity * 100).round()}%',
          onChanged: (v) =>
              textureNotifier.update(texture.copyWith(intensity: v)),
        ),
        _PetalSlider(
          label: 'Glow spread',
          value: texture.focalSpread,
          min: 0.1,
          max: 2,
          divisions: 190,
          valueLabel: texture.focalSpread.toStringAsFixed(2),
          onChanged: (v) =>
              textureNotifier.update(texture.copyWith(focalSpread: v)),
        ),
        // Scatter overrides the wave when both flags are set, so the switches
        // are mutually exclusive: each shows only what actually renders.
        SwitchListTile(
          title: const Text('Wave'),
          subtitle: const Text('Triangles lift in a sweep across the grid'),
          value: wave.enabled && !wave.scatterMode,
          onChanged: (v) => waveNotifier.update(
            wave.copyWith(enabled: v, scatterMode: v ? false : null),
          ),
        ),
        SwitchListTile(
          title: const Text('Scatter'),
          subtitle: const Text('Triangles light up at random across the grid'),
          value: wave.scatterMode,
          onChanged: (v) => waveNotifier.update(
            wave.copyWith(scatterMode: v, enabled: v ? false : null),
          ),
        ),
      ],
    );
  }
}

class _PetalSlider extends StatelessWidget {
  const _PetalSlider({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.valueLabel,
    required this.onChanged,
    this.divisions,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final String valueLabel;
  final int? divisions;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(label, style: Theme.of(context).textTheme.bodyMedium),
              Text(
                valueLabel,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(
                    context,
                  ).colorScheme.onSurface.withValues(alpha: 0.7),
                ),
              ),
            ],
          ),
          Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

/// Owns the username field's controller and focus node so Enter-to-save cannot
/// dispose them while the dialog's dismiss animation still rebuilds the field.
/// Edits all three profile-link slots together (§3.4). One save path, so the
/// three `clear` flags travel in a single [AppSettings.copyWith].
class _JobProfileDialog extends StatefulWidget {
  const _JobProfileDialog({required this.settings, required this.onSave});

  final AppSettings settings;
  final void Function(String linkedIn, String gitHub, String portfolio) onSave;

  @override
  State<_JobProfileDialog> createState() => _JobProfileDialogState();
}

class _JobProfileDialogState extends State<_JobProfileDialog> {
  late final _linkedInController = TextEditingController(
    text: widget.settings.jobProfileLinkedInUrl ?? '',
  );
  late final _gitHubController = TextEditingController(
    text: widget.settings.jobProfileGitHubUrl ?? '',
  );
  late final _portfolioController = TextEditingController(
    text: widget.settings.jobProfilePortfolioUrl ?? '',
  );

  @override
  void dispose() {
    _linkedInController.dispose();
    _gitHubController.dispose();
    _portfolioController.dispose();
    super.dispose();
  }

  void _submit() {
    widget.onSave(
      _linkedInController.text.trim(),
      _gitHubController.text.trim(),
      _portfolioController.text.trim(),
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Job application profile'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _field(
              controller: _linkedInController,
              label: 'LinkedIn',
              hint: 'https://linkedin.com/in/…',
              autofocus: true,
            ),
            const SizedBox(height: 12),
            _field(
              controller: _gitHubController,
              label: 'GitHub',
              hint: 'https://github.com/…',
            ),
            const SizedBox(height: 12),
            _field(
              controller: _portfolioController,
              label: 'Portfolio',
              hint: 'https://…',
            ),
          ],
        ),
      ),
      actions: [
        GlassButton(
          dense: true,
          onPressed: () => Navigator.of(context).pop(),
          label: 'Cancel',
        ),
        GlassButton(dense: true, onPressed: _submit, label: 'Save'),
      ],
    );
  }

  Widget _field({
    required TextEditingController controller,
    required String label,
    required String hint,
    bool autofocus = false,
  }) {
    return VoyagerTextField(
      controller: controller,
      autofocus: autofocus,
      // Enter commits from any of the three, the way the one-field dialogs
      // in this page already behave.
      onSubmitted: (_) => _submit(),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        contentPadding: kM3OutlinedContentPadding,
      ),
    );
  }
}

class _LeetCodeUsernameDialog extends StatefulWidget {
  const _LeetCodeUsernameDialog({
    required this.initialUsername,
    required this.onSave,
  });

  final String initialUsername;
  final ValueChanged<String> onSave;

  @override
  State<_LeetCodeUsernameDialog> createState() =>
      _LeetCodeUsernameDialogState();
}

class _LeetCodeUsernameDialogState extends State<_LeetCodeUsernameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialUsername,
  );
  final _focusNode = FocusNode();

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _submit() {
    // Enter does exactly what Save does. A one-field dialog that makes you
    // reach for the mouse to commit a name you just finished typing is
    // asking for a step the keyboard already offered.
    widget.onSave(_controller.text.trim());
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('LeetCode username'),
      content: VimTextScope(
        enabled: VimEnabledScope.of(context) && vimSuitsField(),
        controller: _controller,
        multiline: false,
        builder: (context, vim) {
          final theme = Theme.of(context);
          final textStyle = theme.textTheme.bodyLarge ?? const TextStyle();
          const hintText = 'e.g. johndoe123';
          return VimOverlayHost(
            session: vim.session,
            snippetSession: vim.snippetSession,
            overlayPaintsSelection: vim.overlayPaintsSelection,
            controller: _controller,
            focusNode: _focusNode,
            style: textStyle,
            accentColor: theme.colorScheme.primary,
            overlayPadding: vimOverlayPadding(
              contentPadding: kM3OutlinedContentPadding,
              density: theme.visualDensity,
              cursorWidth: vim.overlayCaretWidth,
              outlineGap: true,
              outlineCenter: true,
            ),
            hintText: hintText,
            child: TextField(
              controller: _controller,
              focusNode: _focusNode,
              autofocus: true,
              style: textStyle,
              cursorColor: vim.overlayCaretColor(theme.colorScheme.primary),
              cursorWidth: vim.overlayCaretWidth,
              undoController: vim.undoController,
              scrollPadding: kVoyagerFieldScrollPadding,
              scrollPhysics: const VoyagerFieldScrollPhysics(),
              onSubmitted: (_) => _submit(),
              decoration: const InputDecoration(
                hintText: hintText,
                contentPadding: kM3OutlinedContentPadding,
              ),
            ),
          );
        },
      ),
      actions: [
        GlassButton(
          onPressed: () => Navigator.of(context).pop(),
          label: 'Cancel',
          dense: true,
        ),
        GlassButton(onPressed: _submit, label: 'Save', dense: true),
      ],
    );
  }
}

/// A global hotkey's combo, with a notice when another app holds it, so it
/// does nothing in Voyager until that app lets go.
class _HotkeySubtitle extends StatelessWidget {
  const _HotkeySubtitle(this.text, {required this.taken});

  final String text;
  final bool taken;

  @override
  Widget build(BuildContext context) {
    if (!taken) return Text(text);
    return Text.rich(
      TextSpan(
        text: '$text\n',
        children: [
          TextSpan(
            text: devProfile != null
                ? 'Hotkeys are off in dev profile $devProfile.'
                : 'Another app is using this shortcut, so it does nothing in '
                      'Voyager. Close that app and come back to Voyager to '
                      'pick it up.',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
      ),
    );
  }
}
