import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/dev/full_sync_check.dart';
import 'package:voyager/core/dev/remote_sync_compare_service.dart';
import 'package:voyager/core/platform/desktop_window.dart';
import 'package:voyager/core/sync/pending_flush_registry.dart';
import 'package:voyager/core/widgets/glass_button.dart';
import 'package:voyager/core/widgets/voyager_dropdown_button.dart';
import 'package:voyager/core/widgets/voyager_scroll_view.dart';

class DevSyncCompareSection extends ConsumerStatefulWidget {
  const DevSyncCompareSection({super.key});

  @override
  ConsumerState<DevSyncCompareSection> createState() =>
      _DevSyncCompareSectionState();
}

class _DevSyncCompareSectionState extends ConsumerState<DevSyncCompareSection> {
  String? _selectedTodoListId;
  var _comparing = false;

  /// How far the journal comparison has read, while one runs.
  ({int done, int total})? _journalProgress;

  /// Goes up with every journal comparison started or stopped, so one that was
  /// stopped can tell: what it is reading can't be called back.
  var _journalRun = 0;

  Future<void> _flushPendingEdits() async {
    await PendingFlushRegistry.instance.flushAll();
    if (!mounted) return;
    await ref.read(remoteSyncServiceProvider).flushAllPending();
  }

  /// With [quitAfter], a clean result closes the app straight away, so nothing
  /// is written between the check and a wipe (`qa/harness/reset.ps1` refuses
  /// once the database has changed since the report).
  Future<void> _checkAllCollections({required bool quitAfter}) async {
    if (_comparing) return;
    setState(() => _comparing = true);
    final FullSyncCheckReport report;
    try {
      await _flushPendingEdits();
      if (!mounted) return;
      // Read before the check rather than after it: a write landing while
      // the check runs then leaves the database past the report's counter,
      // and reset.ps1 refuses instead of wiping a record the check never saw.
      final dbChangeCounter =
          await FullSyncCheck.currentDatabaseChangeCounter();
      report = await ref.read(fullSyncCheckProvider).run();
      await FullSyncCheck.writeReport(report, dbChangeCounter: dbChangeCounter);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Sync check failed: $error')));
      }
      return;
    } finally {
      if (mounted) setState(() => _comparing = false);
    }
    if (!mounted) return;
    final quit = quitApp;
    if (quitAfter && report.safeToWipe && quit != null) {
      await quit();
      return;
    }
    await _showFullCheckDialog(context, report);
  }

  Future<void> _compareJournalEntries() async {
    if (_comparing) return;
    final run = ++_journalRun;
    setState(() => _comparing = true);
    // Read before any await: the report belongs to the account it ran on,
    // even if another signs in meanwhile, and is kept even if this tile is
    // gone by the time it is ready.
    final uid = ref.read(authRepositoryProvider).currentUserId;
    final lastCompare = ref.read(lastJournalCompareProvider.notifier);
    final compareService = ref.read(remoteSyncCompareServiceProvider);
    try {
      await _flushPendingEdits();
      final report = await compareService.compareAllJournalEntries(
        onProgress: (done, total) {
          if (!mounted || run != _journalRun) return;
          setState(() => _journalProgress = (done: done, total: total));
        },
        stopped: () => run != _journalRun,
      );
      if (report == null) return;
      lastCompare.state = uid == null ? null : (uid: uid, report: report);
      if (!mounted) return;
      setState(() => _journalProgress = null);
      await _showJournalResultDialog(context, report);
    } catch (_) {
      // A stopped comparison's failure is nobody's news.
      if (run == _journalRun) rethrow;
    } finally {
      if (mounted && run == _journalRun) _endJournalRun();
    }
  }

  void _endJournalRun() => setState(() {
    _journalRun++;
    _journalProgress = null;
    _comparing = false;
  });

  Future<void> _compareAllTodoLists() async {
    if (_comparing) return;
    setState(() => _comparing = true);
    try {
      await _flushPendingEdits();
      if (!mounted) return;
      final report = await ref
          .read(remoteSyncCompareServiceProvider)
          .compareAllTodoLists();
      if (!mounted) return;
      await _showTodoListsResultDialog(context, report);
    } finally {
      if (mounted) setState(() => _comparing = false);
    }
  }

  Future<void> _compareTodoList() async {
    final listId = _selectedTodoListId;
    if (_comparing || listId == null) return;
    setState(() => _comparing = true);
    try {
      await _flushPendingEdits();
      if (!mounted) return;
      final result = await ref
          .read(remoteSyncCompareServiceProvider)
          .compareTodoList(listId);
      if (!mounted) return;
      await _showTodoResultDialog(context, result);
    } finally {
      if (mounted) setState(() => _comparing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final listsAsync = ref.watch(todoListsProvider.settled);
    final logger = ref.watch(syncCompareLoggerProvider);

    final lists = listsAsync.valueOrNull ?? const [];
    _selectedTodoListId ??= lists.isNotEmpty ? lists.first.id : null;
    if (_selectedTodoListId != null &&
        lists.isNotEmpty &&
        !lists.any((list) => list.id == _selectedTodoListId)) {
      _selectedTodoListId = lists.first.id;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Remote sync compare',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 4),
        Text(
          'Compares saved local SQLite data with CRDT-resolved Firestore '
          'payloads. Timestamps compare at second precision. Differences are '
          'appended to sync_compare.log.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Check every collection against the cloud'),
          subtitle: const Text(
            'Lists records the cloud is missing or holds at an older version',
          ),
          trailing: _comparing
              ? null
              : const Icon(PhosphorIconsRegular.cloudCheck),
          onTap: _comparing
              ? null
              : () => unawaited(_checkAllCollections(quitAfter: false)),
        ),
        if (quitApp != null)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Check, then quit (before a wipe)'),
            subtitle: const Text(
              'Quits only if nothing is unsynced. reset.ps1 requires this',
            ),
            trailing: _comparing
                ? null
                : const Icon(PhosphorIconsRegular.signOut),
            onTap: _comparing
                ? null
                : () => unawaited(_checkAllCollections(quitAfter: true)),
          ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Compare all journal entries'),
          subtitle: Text(switch (_journalProgress) {
            (:final done, :final total) =>
              'Reading edit histories · $done of $total',
            null => 'Field-level diff for every local entry vs remote',
          }),
          trailing: _journalProgress != null
              ? GlassButton(
                  onPressed: _endJournalRun,
                  label: 'Stop',
                  dense: true,
                )
              : _comparing
              ? const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(PhosphorIconsRegular.arrowsLeftRight),
          onTap: _comparing ? null : () => unawaited(_compareJournalEntries()),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Compare all todo lists'),
          subtitle: const Text(
            'List metadata and tasks for every local list vs remote',
          ),
          trailing: _comparing
              ? null
              : const Icon(PhosphorIconsRegular.listChecks),
          onTap: _comparing ? null : () => unawaited(_compareAllTodoLists()),
        ),
        listsAsync.when(
          data: (lists) {
            if (lists.isEmpty) {
              return const ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('No todo lists available'),
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                VoyagerDropdownButtonFormField<String>(
                  // Keyed: the field only reads its value once, and a list
                  // deleted elsewhere moves the selection from outside it.
                  key: ValueKey(_selectedTodoListId),
                  initialValue: _selectedTodoListId,
                  enabled: !_comparing,
                  decoration: const InputDecoration(
                    labelText: 'Todo list',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final list in lists)
                      DropdownMenuItem(value: list.id, child: Text(list.name)),
                  ],
                  onChanged: (value) =>
                      setState(() => _selectedTodoListId = value),
                ),
                const SizedBox(height: 8),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Compare todo list with remote'),
                  subtitle: const Text(
                    'Reports task mismatch if any task differs',
                  ),
                  trailing: const Icon(PhosphorIconsRegular.listChecks),
                  onTap: _comparing
                      ? null
                      : () => unawaited(_compareTodoList()),
                ),
              ],
            );
          },
          loading: () => const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: LinearProgressIndicator(),
          ),
          error: (error, _) => ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('Failed to load todo lists: $error'),
          ),
        ),
        const SizedBox(height: 8),
        FutureBuilder<String>(
          future: logger.logFilePath(),
          builder: (context, snapshot) {
            final path = snapshot.data;
            if (path == null) return const SizedBox.shrink();
            return ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Compare log file'),
              subtitle: Text(
                path,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            );
          },
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('View compare log'),
          trailing: const Icon(PhosphorIconsRegular.fileText),
          onTap: () => _showLogDialog(context, ref),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Copy compare log'),
          trailing: const Icon(PhosphorIconsRegular.copy),
          onTap: () async {
            final text = await ref.read(syncCompareLoggerProvider).readLog();
            await Clipboard.setData(ClipboardData(text: text));
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    text.isEmpty
                        ? 'Compare log is empty'
                        : 'Copied ${text.length} characters',
                  ),
                ),
              );
            }
          },
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Clear compare log'),
          trailing: const Icon(PhosphorIconsRegular.trash),
          onTap: () async {
            final confirmed = await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Clear sync compare log?'),
                content: const Text(
                  'This permanently deletes sync_compare.log contents.',
                ),
                actions: [
                  GlassButton(
                    onPressed: () => Navigator.pop(context, false),
                    label: 'Cancel',
                    dense: true,
                  ),
                  GlassButton(
                    onPressed: () => Navigator.pop(context, true),
                    label: 'Clear',
                    color: Theme.of(context).colorScheme.error,
                    dense: true,
                  ),
                ],
              ),
            );
            if (confirmed != true) return;
            await ref.read(syncCompareLoggerProvider).clearLog();
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Sync compare log cleared')),
              );
            }
          },
        ),
      ],
    );
  }

  /// Reading the log off disk happens with nothing on screen, so a second
  /// press landing in that gap would stack a second dialog on the first.
  static bool _logDialogOpen = false;

  Future<void> _showLogDialog(BuildContext context, WidgetRef ref) async {
    if (_logDialogOpen) return;
    _logDialogOpen = true;
    final String text;
    try {
      text = await ref.read(syncCompareLoggerProvider).readLog();
    } finally {
      // Released before the dialog rather than after it: the dialog's
      // own barrier covers the tile from the moment it is pushed, and
      // nothing awaits in between.
      _logDialogOpen = false;
    }
    if (!context.mounted) return;

    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Sync compare log'),
        content: SizedBox(
          width: 720,
          child: VoyagerScrollView(
            child: SelectableText(
              text.isEmpty ? '(empty)' : text,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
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
      ),
    );
  }

  Future<void> _showFullCheckDialog(
    BuildContext context,
    FullSyncCheckReport report,
  ) async {
    final byCollection = report.gapsByCollection;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          report.safeToWipe
              ? 'Everything is in the cloud'
              : '${report.gaps.length} record(s) not in the cloud',
        ),
        content: SizedBox(
          width: 720,
          child: VoyagerScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (report.safeToWipe)
                  const Text(
                    'Every record on this device is in the cloud at the same '
                    'version or newer.',
                  ),
                for (final MapEntry(key: name, value: reason)
                    in report.unreadable.entries)
                  Text(
                    'Could not check $name: $reason',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                for (final MapEntry(key: name, value: gaps)
                    in byCollection.entries) ...[
                  const SizedBox(height: 8),
                  Text(
                    '$name: ${gaps.length}',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  for (final gap in gaps.take(10))
                    Text(
                      '${gap.id} (${gap.reason})',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  if (gaps.length > 10)
                    Text(
                      '… and ${gaps.length - 10} more',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                ],
                const SizedBox(height: 12),
                const Text(
                  'Full result saved to sync_check.json in the app data '
                  'folder.',
                  style: TextStyle(fontStyle: FontStyle.italic),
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
      ),
    );
  }

  Future<void> _showJournalResultDialog(
    BuildContext context,
    JournalCompareReport report,
  ) async {
    final mismatches = report.results
        .where((result) => !result.matched)
        .toList();

    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          report.allMatched
              ? 'Journal entries in sync'
              : 'Journal entry mismatches',
        ),
        content: SizedBox(
          width: 720,
          child: VoyagerScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${report.matchedCount}/${report.results.length} entries in sync. '
                  '${report.mismatchCount} field mismatches, '
                  '${report.missingOnRemoteCount} missing on remote, '
                  '${report.missingOnLocalCount} missing locally.',
                ),
                if (mismatches.isEmpty) ...[
                  const SizedBox(height: 12),
                  const Text('All compared fields match Firestore.'),
                ] else ...[
                  const SizedBox(height: 12),
                  for (final result in mismatches) ...[
                    Text(
                      result.entryId,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    Text(_journalStatusLabel(result)),
                    if (result.detail != null) Text(result.detail!),
                    for (final diff in result.diffs)
                      Text(
                        '${diff.field}: local="${diff.local}" remote="${diff.remote}"',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    if (result.remoteCharOpCount != null)
                      Text(
                        'Remote char ops: ${result.remoteCharOpCount} '
                        '(chain valid: ${result.remoteOpChainValid})',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    const SizedBox(height: 8),
                  ],
                  const Text(
                    'Details saved to sync_compare.log.',
                    style: TextStyle(fontStyle: FontStyle.italic),
                  ),
                ],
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
      ),
    );
  }

  Future<void> _showTodoListsResultDialog(
    BuildContext context,
    TodoListsCompareReport report,
  ) async {
    final mismatches = report.results
        .where((result) => !result.matched)
        .toList();

    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          report.allMatched ? 'Todo lists in sync' : 'Todo list mismatches',
        ),
        content: SizedBox(
          width: 720,
          child: VoyagerScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${report.matchedCount}/${report.results.length} lists in sync. '
                  '${report.mismatchCount} with mismatches, '
                  '${report.missingOnRemoteCount} missing on remote, '
                  '${report.missingOnLocalCount} missing locally.',
                ),
                if (mismatches.isEmpty) ...[
                  const SizedBox(height: 12),
                  const Text(
                    'All compared list fields and tasks match Firestore.',
                  ),
                ] else ...[
                  const SizedBox(height: 12),
                  for (final result in mismatches) ...[
                    Text(
                      result.listName,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    Text(_todoStatusLabel(result)),
                    if (result.detail != null) Text(result.detail!),
                    for (final diff in result.listDiffs)
                      Text(
                        'list.${diff.field}: local="${diff.local}" '
                        'remote="${diff.remote}"',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    if (!result.matched &&
                        (result.mismatchedTaskCount > 0 ||
                            result.localOnlyTaskCount > 0 ||
                            result.remoteOnlyTaskCount > 0))
                      Text(
                        '${result.mismatchedTaskCount} task(s) differ, '
                        '${result.localOnlyTaskCount} local-only, '
                        '${result.remoteOnlyTaskCount} remote-only.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    const SizedBox(height: 8),
                  ],
                  const Text(
                    'Details saved to sync_compare.log.',
                    style: TextStyle(fontStyle: FontStyle.italic),
                  ),
                ],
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
      ),
    );
  }

  Future<void> _showTodoResultDialog(
    BuildContext context,
    TodoListCompareResult result,
  ) async {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(result.matched ? 'Todo list in sync' : 'Task mismatch'),
        content: SizedBox(
          width: 720,
          child: VoyagerScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('List: ${result.listName}'),
                if (result.matched) ...[
                  const SizedBox(height: 8),
                  const Text('All list fields and tasks match remote.'),
                ] else ...[
                  const SizedBox(height: 8),
                  for (final diff in result.listDiffs)
                    Text(
                      'list.${diff.field}: local="${diff.local}" '
                      'remote="${diff.remote}"',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  Text(
                    '${result.mismatchedTaskCount} task(s) differ, '
                    '${result.localOnlyTaskCount} local-only, '
                    '${result.remoteOnlyTaskCount} remote-only.',
                  ),
                  if (result.detail != null) ...[
                    const SizedBox(height: 8),
                    Text(result.detail!),
                  ],
                  const SizedBox(height: 8),
                  const Text(
                    'Details saved to sync_compare.log.',
                    style: TextStyle(fontStyle: FontStyle.italic),
                  ),
                ],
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
      ),
    );
  }

  String _todoStatusLabel(TodoListCompareResult result) {
    return switch (result.status) {
      SyncCompareSyncStatus.inSync => 'In sync',
      SyncCompareSyncStatus.mismatch => 'Mismatch',
      SyncCompareSyncStatus.missingOnRemote => 'Missing on remote',
      SyncCompareSyncStatus.missingOnLocal => 'Missing locally',
      SyncCompareSyncStatus.remoteFetchFailed => 'Remote fetch failed',
    };
  }

  String _journalStatusLabel(JournalEntryCompareResult result) {
    return switch (result.status) {
      SyncCompareSyncStatus.inSync => 'In sync',
      SyncCompareSyncStatus.mismatch => 'Mismatch',
      SyncCompareSyncStatus.missingOnRemote => 'Missing on remote',
      SyncCompareSyncStatus.missingOnLocal => 'Missing locally',
      SyncCompareSyncStatus.remoteFetchFailed => 'Remote fetch failed',
    };
  }
}
