import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/layout/hover_inset.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/widgets/glass_button.dart';
import 'package:voyager/core/widgets/voyager_dialog.dart';
import 'package:voyager/core/widgets/voyager_scroll_view.dart';
import 'package:voyager/domain/models/enums.dart';
import 'package:voyager/domain/models/journal_models.dart';

/// Per-journal settings: which editor controls the journal shows, whether its
/// entries join the combined list, and whether the journal page opens into it.
///
/// Every toggle writes straight through — there is no Save button, matching
/// rename and change-colour, which also commit as soon as the user picks.
Future<void> showJournalSettingsDialog(
  BuildContext context,
  WidgetRef ref,
  Journal journal,
) {
  return showVoyagerDialog<void>(
    context: context,
    builder: (context) => _JournalSettingsDialog(journalId: journal.id),
  );
}

class _JournalSettingsDialog extends ConsumerWidget {
  const _JournalSettingsDialog({required this.journalId});

  final String journalId;

  /// Applies [apply] to the row as it stands in SQLite, not to the [Journal]
  /// the frame was built from.
  ///
  /// Each write used to send a whole finished object built from the watched
  /// value, and the rebuild that would refresh that value is a DB round-trip
  /// away — so a second switch flipped before the refetch landed still held
  /// the pre-first-switch journal and wrote it back verbatim except for its
  /// own field, silently reverting the first toggle (and bumping the version
  /// and pushing the lost update to Firestore on the way).
  Future<void> _saveJournal(
    WidgetRef ref,
    Journal Function(Journal current) apply,
  ) async {
    final repo = ref.read(journalRepositoryProvider);
    final current = await repo.getJournal(journalId);
    if (current == null) return;
    final updated = apply(current);
    await repo.upsertJournal(updated);
    ref.read(remoteSyncServiceProvider).pushJournal(updated);
    ref.invalidate(journalsProvider);
    await ref.read(journalsProvider.future);
  }

  /// Setting a default clears whichever journal held it before, because
  /// [AppSettings.defaultJournalId] is a single field — the exclusivity is
  /// structural rather than something the UI has to police.
  Future<void> _saveDefaultJournal(
    WidgetRef ref, {
    required bool isDefault,
  }) async {
    final settingsRepo = ref.read(settingsRepositoryProvider);
    final settingsNotifier = ref.read(settingsProvider.notifier);
    final settings = await settingsRepo.getSettings();
    await settingsNotifier.saveSettings(
      isDefault
          ? settings.copyWith(defaultJournalId: journalId)
          : settings.copyWith(clearDefaultJournalId: true),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final journal = ref
        .watch(journalsProvider)
        .valueOrNull
        ?.cast<Journal?>()
        .firstWhere((j) => j!.id == journalId, orElse: () => null);
    final settings = ref.watch(settingsProvider.settled).valueOrNull;
    final theme = Theme.of(context);

    if (journal == null) {
      return AlertDialog(
        title: const Text('Journal settings'),
        content: const SizedBox(
          height: 96,
          child: Center(child: CircularProgressIndicator()),
        ),
        actions: [
          GlassButton(
            onPressed: () => Navigator.pop(context),
            label: 'Close',
            dense: true,
          ),
        ],
      );
    }

    final accent = Color(
      journal.colorValue ?? theme.colorScheme.primary.toARGB32(),
    );
    // A pale journal colour on the light theme's cream barely showed as the
    // on switch or the selected segment's label, so there the colour, darkened
    // until it reads, fills the track and the segment instead (BUG-599).
    final isLight = theme.brightness == Brightness.light;
    final ink = themedLabelInk(theme, accent);
    final onInk = isLight ? theme.colorScheme.surface : accent;
    final defaultJournalId = settings?.defaultJournalId;
    final isDefault = defaultJournalId == journal.id;
    final currentDefault = defaultJournalId == null
        ? null
        : ref
              .watch(journalsProvider)
              .valueOrNull
              ?.cast<Journal?>()
              .firstWhere((j) => j!.id == defaultJournalId, orElse: () => null);
    final globalQuotesOff = settings?.showQuotes == false;

    return AlertDialog(
      // Inset by [kHoverRowInset] to line up with the switch rows' labels.
      title: Padding(
        padding: const EdgeInsets.symmetric(horizontal: kHoverRowInset),
        child: Text('${journal.name} settings'),
      ),
      content: SizedBox(
        width: 420,
        // Scrollable rather than a bare Column: five switch rows plus their
        // explanatory subtitles outgrow a short window, and AlertDialog hands
        // its content whatever height is left over.
        child: VoyagerScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _toggle(
                context,
                thumb: onInk,
                track: isLight ? ink : null,
                title: 'Mood bar',
                subtitle:
                    'Hiding it leaves the mood on each entry untouched — turn it '
                    'back on and every value is still there.',
                value: journal.showMood,
                onChanged: (v) =>
                    _saveJournal(ref, (j) => j.copyWith(showMood: v)),
              ),
              _toggle(
                context,
                thumb: onInk,
                track: isLight ? ink : null,
                title: 'Weather',
                value: journal.showWeather,
                onChanged: (v) =>
                    _saveJournal(ref, (j) => j.copyWith(showWeather: v)),
              ),
              _toggle(
                context,
                thumb: onInk,
                track: isLight ? ink : null,
                title: 'Quotes',
                subtitle: globalQuotesOff
                    ? 'Quotes are off for every journal in Settings, so this has '
                          'no effect until you turn that back on.'
                    : null,
                value: journal.showQuotes,
                onChanged: (v) =>
                    _saveJournal(ref, (j) => j.copyWith(showQuotes: v)),
              ),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: kHoverRowInset,
                ),
                title: const Text('On this day'),
                subtitle: Text(
                  'Resurface entries from this day in past years, or from one '
                  'month ago.',
                  style: theme.textTheme.bodySmall,
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: kHoverRowInset),
                child: SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<OnThisDayCadence>(
                    segments: const [
                      ButtonSegment(
                        value: OnThisDayCadence.off,
                        label: Text('Off'),
                      ),
                      ButtonSegment(
                        value: OnThisDayCadence.yearly,
                        label: Text('Yearly'),
                      ),
                      ButtonSegment(
                        value: OnThisDayCadence.monthlyAndYearly,
                        // Two lines at phone width rather than clipped to
                        // "Monthly" (BUG-427).
                        label: Text(
                          'Monthly + yearly',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ],
                    selected: {journal.onThisDayCadence},
                    showSelectedIcon: false,
                    // Segments split the width evenly, and the default padding
                    // left "Monthly + yearly" a few pixels short of one line.
                    style: SegmentedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      selectedBackgroundColor: isLight
                          ? ink
                          : accent.withValues(alpha: 0.18),
                      selectedForegroundColor: onInk,
                    ),
                    onSelectionChanged: (selection) => _saveJournal(
                      ref,
                      (j) => j.copyWith(onThisDayCadence: selection.first),
                    ),
                  ),
                ),
              ),
              const Divider(height: 24),
              _toggle(
                context,
                thumb: onInk,
                track: isLight ? ink : null,
                title: 'Include in "All journals"',
                subtitle:
                    'Off keeps these entries out of the combined list. They stay '
                    'in search and analytics.',
                value: journal.includeInAllView,
                onChanged: (v) =>
                    _saveJournal(ref, (j) => j.copyWith(includeInAllView: v)),
              ),
              _toggle(
                context,
                thumb: onInk,
                track: isLight ? ink : null,
                title: 'Default view',
                subtitle: isDefault
                    ? 'The journal page always opens here.'
                    : currentDefault != null
                    ? 'Currently: ${currentDefault.name}'
                    : 'No journal is the default — the page reopens wherever you '
                          'left it.',
                value: isDefault,
                onChanged: (v) => _saveDefaultJournal(ref, isDefault: v),
              ),
            ],
          ),
        ),
      ),
      actions: [
        GlassButton(
          onPressed: () => Navigator.pop(context),
          label: 'Close',
          dense: true,
        ),
      ],
    );
  }

  Widget _toggle(
    BuildContext context, {
    required Color thumb,
    required Color? track,
    required String title,
    required bool value,
    required ValueChanged<bool> onChanged,
    String? subtitle,
  }) {
    return SwitchListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: kHoverRowInset),
      activeThumbColor: thumb,
      activeTrackColor: track,
      title: Text(title),
      subtitle: subtitle == null
          ? null
          : Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
      value: value,
      onChanged: onChanged,
    );
  }
}
