import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/platform/platform_info.dart';
import 'package:voyager/core/sync/pending_flush_registry.dart';
import 'package:voyager/core/widgets/confirm_dialog.dart';
import 'package:voyager/core/widgets/glass_button.dart';
import 'package:voyager/core/widgets/voyager_dialog.dart';
import 'package:voyager/core/widgets/voyager_popup_menu_item.dart';
import 'package:voyager/core/widgets/voyager_toast.dart';
import 'package:voyager/features/settings/services/auto_backup_service.dart';
import 'package:voyager/features/settings/services/data_import_service.dart';

/// Every automatic backup and pre-restore snapshot on this device —
/// AUTO_BACKUP_HLD.md §7.1.
Future<void> showBackupListDialog(BuildContext context) {
  return showVoyagerDialog<void>(
    context: context,
    builder: (_) => const _BackupListDialog(),
  );
}

/// Confirms, then restores [file] behind a pre-restore snapshot (§7.2), and
/// reports the outcome. Shared by the backup list and Import Backup.
/// [onRestored] runs as soon as the restore has landed, before the data
/// providers reload (which can take seconds), and after a failed one, which
/// can still have written its snapshot.
///
/// Works through the container rather than a widget's `ref`: a restore
/// remounts every shell page, the one that started it included, and a
/// disposed `ref` can't be used.
Future<void> confirmAndRestoreBackup(
  BuildContext context,
  File file, {
  VoidCallback? onRestored,
}) async {
  // Resolved before the first await: the restore remounts the page that
  // started it, and the toast has to outlive that.
  final overlay = Overlay.of(context, rootOverlay: true);
  final container = ProviderScope.containerOf(context, listen: false);
  final DateTime? capturedAt;
  final checking = showVoyagerToastIn(overlay, message: 'Checking the backup…');
  try {
    // Verified before asking, not only by the restore: a file Voyager can't
    // restore is refused without a question about replacing anything (BUG-780).
    final manifest = await verifyBackupFile(file);
    capturedAt = DateTime.tryParse(manifest['exportedAt'] as String? ?? '');
    checking.dismiss();
  } catch (e) {
    checking.update(
      message: 'Import failed: $e',
      icon: PhosphorIconsRegular.warning,
      dwell: const Duration(seconds: 5),
    );
    return;
  }
  if (!context.mounted) return;

  final since = capturedAt == null
      ? 'this backup was taken'
      : DateFormat('d MMM y, HH:mm').format(capturedAt.toLocal());
  final confirmed = await showConfirmDialog(
    context,
    title: 'Restore backup',
    message:
        'Anything changed since $since will be replaced on all your devices. '
        'A snapshot of the current state is saved first, so you can undo '
        'this.',
    confirmLabel: 'Restore',
  );
  if (!confirmed || !context.mounted) return;

  // Nothing can be typed while it runs: text entered after the snapshot would
  // be in neither the snapshot nor the restored data. The barrier is clear —
  // the toast says what is going on.
  final done = Completer<void>();
  unawaited(
    showVoyagerDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.transparent,
      builder: (_) => _RestoringBarrier(done: done.future),
    ),
  );
  final toast = showVoyagerToastIn(
    overlay,
    message: 'Saving a snapshot, then restoring…',
  );
  final flushes = PendingFlushRegistry.instance;
  final BackupImportSummary summary;
  try {
    // What the open editors hold belongs in the snapshot.
    await flushes.flushAll(perCallbackDeadline: _flushDeadline);
    flushes.restoring = true;
    try {
      summary = await container.read(autoBackupServiceProvider).restore(file);
    } finally {
      flushes.restoring = false;
    }
  } catch (e) {
    done.complete();
    onRestored?.call();
    // [AutoBackupService.restore] throws only when nothing was changed.
    toast.update(
      message: 'Restore failed, nothing was changed: $e',
      icon: PhosphorIconsRegular.warning,
      dwell: const Duration(seconds: 8),
    );
    return;
  }
  // The restore has landed, so neither the barrier nor its report may wait on
  // the refresh below: a throw there would leave the barrier swallowing input
  // and the spinner running for good.
  done.complete();
  onRestored?.call();
  // Images the backup brought that this account's Storage may not hold yet
  // (BUG-273): the restore marked them `localOnly`.
  if (summary.mediaFilesRestored > 0) {
    unawaited(container.read(mediaServiceProvider).queueLocalOnlyUploads());
  }
  final restored = summary.restoredTotal;
  toast.update(
    message: [
      restored == 0 && !summary.settingsRestored
          ? 'Backup restored — everything in it was already up to date.'
          : 'Backup restored: $restored record(s) restored, '
                '${summary.skipped} already up to date. Undo it from '
                'Automatic backups → Before restore.',
      if (summary.leftErased > 0)
        '${summary.leftErased} item(s) deleted forever since the backup '
            'were left deleted.',
      ...summary.warnings,
    ].join('\n'),
    icon: summary.warnings.isEmpty
        ? PhosphorIconsRegular.check
        : PhosphorIconsRegular.warning,
    dwell: Duration(seconds: summary.warnings.isEmpty ? 6 : 12),
  );
  // A restore can rewrite any collection, so nothing on screen can be assumed
  // still current: the data first, so the pages remounted next read it fresh.
  await reloadAllDataProvidersIn(container);
  restoreGeneration.value++;
}

/// How long each open editor gets to save before the snapshot, as when the
/// window closes.
const _flushDeadline = Duration(seconds: 3);

/// Holds the pointer off the app for the length of a restore, and closes
/// itself when [done] completes.
class _RestoringBarrier extends StatefulWidget {
  const _RestoringBarrier({required this.done});

  final Future<void> done;

  @override
  State<_RestoringBarrier> createState() => _RestoringBarrierState();
}

class _RestoringBarrierState extends State<_RestoringBarrier> {
  @override
  void initState() {
    super.initState();
    widget.done.then((_) {
      if (mounted) Navigator.of(context).pop();
    });
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

enum _BackupAction { restore, saveCopy }

class _BackupListDialog extends ConsumerStatefulWidget {
  const _BackupListDialog();

  @override
  ConsumerState<_BackupListDialog> createState() => _BackupListDialogState();
}

class _BackupListDialogState extends ConsumerState<_BackupListDialog> {
  List<BackupFileEntry>? _entries;

  /// Record totals from each manifest, filled in as they are read.
  final _records = <String, int>{};

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final entries = await ref.read(autoBackupServiceProvider).listBackups();
    // Snapshots first: the one just taken is the undo for what just happened.
    entries.sort((a, b) {
      if (a.isSnapshot != b.isSnapshot) return a.isSnapshot ? -1 : 1;
      return b.capturedAt.compareTo(a.capturedAt);
    });
    if (!mounted) return;
    setState(() => _entries = entries);
    for (final entry in entries) {
      try {
        final manifest = await readBackupManifest(entry.file);
        final counts = (manifest['collections'] as Map? ?? const {}).values;
        final total = counts.fold<int>(0, (sum, c) => sum + (c as num).toInt());
        if (!mounted) return;
        setState(() => _records[entry.file.path] = total);
      } catch (_) {
        // The list still shows the file; restoring it will say what is wrong.
      }
    }
  }

  Future<void> _showInFolder() async {
    final dir = await ref.read(autoBackupServiceProvider).backupsDirectory();
    await Process.run('explorer', [dir.path]);
  }

  Future<void> _saveCopy(BackupFileEntry entry) async {
    final overlay = Overlay.of(context, rootOverlay: true);
    try {
      final bytes = await entry.file.readAsBytes();
      // Android writes [bytes] itself; the desktop pickers only return a path.
      final target = await FilePicker.platform.saveFile(
        dialogTitle: 'Save a copy',
        fileName: p.basename(entry.file.path),
        type: FileType.custom,
        allowedExtensions: ['zip'],
        bytes: bytes,
      );
      if (target == null) return;
      if (!isAndroid) await entry.file.copy(target);
      showVoyagerToastIn(
        overlay,
        message: 'Saved to: $target',
        icon: PhosphorIconsRegular.check,
        dwell: const Duration(seconds: 5),
      );
    } catch (e) {
      showVoyagerToastIn(
        overlay,
        message: 'Save failed: $e',
        icon: PhosphorIconsRegular.warning,
        dwell: const Duration(seconds: 5),
      );
    }
  }

  Future<void> _restore(BackupFileEntry entry) async {
    // The new "Before restore" row belongs in the list as soon as it exists,
    // not after the data providers have reloaded.
    await confirmAndRestoreBackup(
      context,
      entry.file,
      onRestored: () {
        if (mounted) unawaited(_reload());
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final entries = _entries;
    final now = DateTime.now();
    final time = DateFormat('d MMM y, HH:mm');

    return AlertDialog(
      title: Row(
        children: [
          const Expanded(child: Text('Automatic backups')),
          if (isWindows)
            TextButton.icon(
              onPressed: _showInFolder,
              icon: const Icon(PhosphorIconsRegular.folderOpen, size: 18),
              label: const Text('Show in folder'),
            ),
        ],
      ),
      contentPadding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
      content: SizedBox(
        width: 560,
        height: 420,
        child: entries == null
            ? const Center(child: CircularProgressIndicator())
            : entries.isEmpty
            ? Center(
                child: Text(
                  'No backups yet.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              )
            : ListView(
                children: [
                  for (final entry in entries)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        entry.isSnapshot
                            ? PhosphorIconsRegular.arrowCounterClockwise
                            : PhosphorIconsRegular.archive,
                      ),
                      title: Text(backupAgeLabel(entry, now)),
                      subtitle: Text(
                        [
                          time.format(entry.capturedAt.toLocal()),
                          formatBackupBytes(entry.bytes),
                          if (_records[entry.file.path] case final records?)
                            '$records records',
                        ].join(' · '),
                      ),
                      trailing: PopupMenuButton<_BackupAction>(
                        icon: const Icon(PhosphorIconsRegular.dotsThree),
                        onSelected: (action) => switch (action) {
                          _BackupAction.restore => _restore(entry),
                          _BackupAction.saveCopy => _saveCopy(entry),
                        },
                        itemBuilder: (_) => voyagerPopupMenuEntries([
                          (
                            value: _BackupAction.restore,
                            child: const Text('Restore…'),
                          ),
                          (
                            value: _BackupAction.saveCopy,
                            child: const Text('Save a copy…'),
                          ),
                        ]),
                      ),
                    ),
                ],
              ),
      ),
      actions: [
        GlassButton(
          dense: true,
          onPressed: () => Navigator.of(context).pop(),
          label: 'Close',
        ),
      ],
    );
  }
}
