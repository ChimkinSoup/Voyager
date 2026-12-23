import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/layout/touch_target.dart';
import 'package:voyager/core/layout/window_size_class.dart';
import 'package:voyager/core/platform/platform_info.dart';
import 'package:voyager/core/reminders/reminder_engine.dart';
import 'package:voyager/core/soft_delete/soft_delete_toast.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/widgets/confirm_dialog.dart';
import 'package:voyager/core/widgets/context_menu.dart';
import 'package:voyager/core/widgets/date_selector_popover.dart';
import 'package:voyager/core/widgets/glass_button.dart';
import 'package:voyager/core/widgets/silent_tooltips.dart';
import 'package:voyager/domain/models/enums.dart';
import 'package:voyager/domain/models/photo_series_models.dart';
import 'package:voyager/domain/photo_series/photo_series_periods.dart';
import 'package:voyager/features/notifications/secure_vault_session.dart';
import 'package:voyager/features/photo_series/photo_align_editor.dart';
import 'package:voyager/features/photo_series/photo_check_in_dialog.dart';
import 'package:voyager/features/photo_series/photo_series_compare.dart';
import 'package:voyager/features/photo_series/photo_series_dialogs.dart';
import 'package:voyager/features/photo_series/photo_series_page.dart';
import 'package:voyager/features/photo_series/photo_series_playback.dart';
import 'package:voyager/features/photo_series/photo_series_providers.dart';
import 'package:voyager/features/photo_series/photo_series_service.dart';
import 'package:voyager/features/photo_series/photo_series_viewer.dart';
import 'package:voyager/features/photo_series/vault_activity.dart';
import 'package:voyager/features/photo_series/vault_image_cache.dart';
import 'package:voyager/features/shell/reveal_request.dart';

/// "Week of Oct 13, 2026", "October 2026"…
String photoPeriodLabel(DateTime start, TrackerCadence cadence) =>
    switch (cadence) {
      TrackerCadence.daily => DateFormat.yMMMEd().format(start),
      TrackerCadence.weekly => 'Week of ${DateFormat.yMMMd().format(start)}',
      TrackerCadence.monthly => DateFormat.yMMMM().format(start),
      TrackerCadence.yearly => DateFormat.y().format(start),
    };

/// The grid's group [day] falls in: its month, or its year for a monthly
/// series. A group per period held one check-in, so the grid read as one
/// tile per row (§7.1) — and a year holds one of a yearly series, so it is
/// all one group.
DateTime _gridGroupStart(DateTime day, TrackerCadence cadence) =>
    switch (cadence) {
      TrackerCadence.daily ||
      TrackerCadence.weekly => DateTime(day.year, day.month),
      TrackerCadence.monthly => DateTime(day.year),
      TrackerCadence.yearly => DateTime(0),
    };

/// "October 2026", or "2026": a [_gridGroupStart]'s label. None for a
/// yearly series' one group: each tile's date says its year.
String? _gridGroupLabel(DateTime start, TrackerCadence cadence) =>
    switch (cadence) {
      TrackerCadence.daily ||
      TrackerCadence.weekly => DateFormat.yMMMM().format(start),
      TrackerCadence.monthly => DateFormat.y().format(start),
      TrackerCadence.yearly => null,
    };

enum _PhotoSeriesView { grid, playback, compare }

/// One series (PHOTO_SERIES_HLD.md §4): its stats, its period strip and its
/// check-ins as a grid, played back or compared, with the unlock card above
/// the grid while the vault is locked.
class PhotoSeriesDetail extends ConsumerStatefulWidget {
  const PhotoSeriesDetail({super.key, required this.seriesId});

  final String seriesId;

  @override
  ConsumerState<PhotoSeriesDetail> createState() => _PhotoSeriesDetailState();
}

class _PhotoSeriesDetailState extends ConsumerState<PhotoSeriesDetail> {
  final _unlockFocus = FocusNode();

  /// Each group in the grid, and each check-in's tile, for the strip to
  /// scroll to.
  final _groupKeys = <DateTime, GlobalKey>{};
  final _tileKeys = <String, GlobalKey>{};

  /// Playback and Compare need the vault; locking drops back to the grid.
  var _view = _PhotoSeriesView.grid;

  /// The strip's latest tap: an older one's scroll stops where a newer
  /// one starts, rather than pulling the grid back to its own period.
  var _scrollTurn = 0;

  /// What was pressed while the vault was locked, to carry out on unlock, and
  /// the vault it was pressed for: none opening a new one, whose photos it
  /// wasn't about. Dropped on leaving the page, which keeps this state alive.
  ({VoidCallback retry, String? vaultId})? _afterUnlock;

  /// Starts the check-in a notification tap asked for (§13.1) — unless the
  /// vault is locked, when the detail is as far as it goes.
  void _takeCheckInRequest(PhotoSeries series) {
    if (!mounted || ref.read(photoSeriesCheckInRequestProvider) != series.id) {
      return;
    }
    ref.read(photoSeriesCheckInRequestProvider.notifier).state = null;
    if (ref.read(secureVaultSessionProvider) != null) _checkIn();
  }

  /// The series as it is now, for what was pressed a while ago; null once
  /// it's gone. Entries are oldest first.
  ({
    PhotoSeries series,
    List<PhotoSeriesAngle> angles,
    List<PhotoViewerEntry> entries,
  })?
  _current() {
    final snapshot = ref.read(photoSeriesSnapshotProvider).valueOrNull;
    final series = snapshot?.series
        .where((s) => s.id == widget.seriesId)
        .firstOrNull;
    if (snapshot == null || series == null) return null;
    final angles = [
      for (final angle in snapshot.angles)
        if (angle.seriesId == series.id) angle,
    ];
    return (
      series: series,
      angles: angles,
      entries: [
        for (final group in _groups(series, snapshot, angles).reversed)
          ...group.entries.reversed,
      ],
    );
  }

  PhotoViewerEntry? _entry(String checkInId) => _current()?.entries
      .where((entry) => entry.checkIn.id == checkInId)
      .firstOrNull;

  @override
  void dispose() {
    _unlockFocus.dispose();
    super.dispose();
  }

  /// Whether the vault is open; when it isn't, points the user at the
  /// unlock card (§4.1) and has [retry] run once it opens. Only the latest
  /// control pressed is carried out; one with no [retry] has nothing run.
  bool _requireUnlocked([VoidCallback? retry]) {
    if (ref.read(secureVaultSessionProvider) != null) return true;
    _afterUnlock = retry == null
        ? null
        : (
            retry: retry,
            vaultId: ref.read(secureVaultHeaderProvider).valueOrNull?.vaultId,
          );
    _unlockFocus.requestFocus();
    return false;
  }

  Future<void> _edit(PhotoSeries series, List<PhotoSeriesAngle> angles) async {
    final form = await showPhotoSeriesDialog(
      context,
      series: series,
      angles: angles,
    );
    if (form == null) return;
    final service = ref.read(photoSeriesServiceProvider);
    if (form.name != series.name ||
        form.cadence != series.cadence ||
        form.reminder != series.reminder ||
        form.hideStyle != series.hideStyle) {
      await service.updateSeries(
        series
            .copyWith(
              name: form.name,
              cadence: form.cadence,
              hideStyle: form.hideStyle,
            )
            .withReminder(form.reminder),
      );
    }
    await service.saveAngles(series, form.angles);
    if (form.reminder.enabled) {
      unawaited(ref.read(reminderOsNotifierProvider).requestPermission());
    }
  }

  Future<void> _delete(PhotoSeries series) async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Delete series',
      message:
          '"${series.name}" and all its check-ins go to the trash, where '
          'they are kept for 30 days.',
    );
    if (!confirmed || !mounted) return;
    await ref.read(photoSeriesServiceProvider).deleteSeries(series);
    if (mounted) Navigator.of(context).maybePop();
  }

  Future<void> _checkIn() async {
    if (!_requireUnlocked(_checkIn)) return;
    final current = _current();
    if (current == null) return;
    // Nothing while one is open: a notification tap mid-check-in asks for
    // another.
    await showPhotoCheckInDialog(
      context,
      series: current.series,
      angles: current.angles,
    );
  }

  /// First click reveals, the next opens the viewer (§7.1).
  void _tapTile(String checkInId) {
    if (!_requireUnlocked(() => _tapTile(checkInId))) return;
    final revealed = ref.read(photoRevealedCheckInsProvider);
    if (!revealed.contains(checkInId)) {
      ref.read(photoRevealedCheckInsProvider.notifier).state = {
        ...revealed,
        checkInId,
      };
      return;
    }
    final current = _current();
    final entry = _entry(checkInId);
    if (current != null && entry != null) _openViewer(current.series, entry);
  }

  Future<void> _editNote(String checkInId) async {
    if (!_requireUnlocked(() => _editNote(checkInId))) return;
    final checkIn = _entry(checkInId)?.checkIn;
    if (checkIn == null) return;
    final session = ref.read(secureVaultSessionProvider)!;
    final current = await PhotoSeriesService.openNote(session, checkIn);
    if (!mounted) return;
    final text = await showPhotoNoteDialog(context, current ?? '');
    final now = ref.read(secureVaultSessionProvider);
    if (text == null || now == null) return;
    await ref.read(photoSeriesServiceProvider).setNote(now, checkIn, text);
  }

  Future<void> _setPhoto(String checkInId, String angleId) async {
    if (!_requireUnlocked(() => _setPhoto(checkInId, angleId))) return;
    final current = _current();
    final checkIn = _entry(checkInId)?.checkIn;
    final angle = current?.angles.where((a) => a.id == angleId).firstOrNull;
    if (current == null || checkIn == null || angle == null) return;
    await showPhotoCheckInDialog(
      context,
      series: current.series,
      angles: [angle],
      checkIn: checkIn,
    );
  }

  /// Not carried out on unlock, unlike the rest: it saves a change rather than
  /// opening something, and would do so unseen, whenever the vault next opens.
  void _useAsReference(String checkInId, String angleId) {
    if (!_requireUnlocked()) return;
    final image = _entry(checkInId)?.images[angleId];
    if (image != null) {
      ref.read(photoSeriesServiceProvider).setReference(image);
    }
  }

  void _pickView(_PhotoSeriesView picked) {
    if (picked != _PhotoSeriesView.grid &&
        !_requireUnlocked(() => _pickView(picked))) {
      return;
    }
    setState(() => _view = picked);
  }

  /// Scrolls the grid to [period]'s newest check-in in [groups].
  Future<void> _scrollToPeriod(
    List<_GridGroup> groups,
    TrackerCadence cadence,
    DateTime period,
  ) async {
    if (_view != _PhotoSeriesView.grid) {
      setState(() => _view = _PhotoSeriesView.grid);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scrollToPeriod(groups, cadence, period);
      });
      return;
    }
    final found = [
      for (final group in groups)
        for (final entry in group.entries)
          if (photoPeriodStart(entry.checkIn.takenOn, cadence) == period)
            (group: group, entry: entry),
    ].firstOrNull;
    if (found == null) return;
    final (:group, :entry) = found;
    final turn = ++_scrollTurn;
    final target = _groupKeys[group.start]?.currentContext;
    final sliver = target?.findRenderObject();
    if (target == null || sliver == null) return;
    final viewport = RenderAbstractViewport.of(sliver);
    final position = Scrollable.of(target).position;
    // A group far down the grid hasn't been laid out yet, so where it sits
    // is an estimate that firms up as the scroll nears it. Eased toward
    // afresh every frame, rather than animated to the first guess, which
    // stopped short and then jumped.
    Future<Duration> nextFrame() {
      final frame = Completer<Duration>();
      SchedulerBinding.instance.scheduleFrameCallback(frame.complete);
      return frame.future;
    }

    Duration? first;
    Duration? last;
    double? jumped;
    while (true) {
      final now = await nextFrame();
      if (turn != _scrollTurn || !target.mounted || !sliver.attached) return;
      // The user scrolling, dragging or flinging takes over from here.
      if (jumped != null &&
          ((position.pixels - jumped).abs() > 0.5 ||
              position.userScrollDirection != ScrollDirection.idle)) {
        return;
      }
      // Stop easing should the estimate never settle.
      first ??= now;
      if (now - first > const Duration(seconds: 2)) break;
      final goal = viewport
          .getOffsetToReveal(sliver, 0)
          .offset
          .clamp(position.minScrollExtent, position.maxScrollExtent);
      final gap = goal - position.pixels;
      if (gap.abs() < 0.5) {
        position.jumpTo(goal);
        break;
      }
      final seconds = last == null ? 0 : (now - last).inMicroseconds / 1e6;
      last = now;
      // About an easeOut over a quarter second.
      position.jumpTo(position.pixels + gap * (1 - math.exp(-seconds / 0.06)));
      jumped = position.pixels;
    }
    // Down to the tile, when the group is taller than the page.
    if (turn != _scrollTurn) return;
    final tile = _tileKeys[entry.checkIn.id]?.currentContext;
    if (tile != null && tile.mounted) {
      await Scrollable.ensureVisible(
        tile,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOut,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = ref.watch(photoSeriesSnapshotProvider).valueOrNull;
    final series = snapshot?.series
        .where((s) => s.id == widget.seriesId)
        .firstOrNull;
    if (snapshot == null || series == null) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(
          child: snapshot == null
              ? const CircularProgressIndicator()
              : const Text('This series was deleted.'),
        ),
      );
    }
    ref.listen(secureVaultSessionProvider, (_, session) {
      if (session == null) {
        setState(() => _view = _PhotoSeriesView.grid);
        return;
      }
      final pending = _afterUnlock;
      _afterUnlock = null;
      if (pending == null) return;
      if (pending.vaultId != null && pending.vaultId != session.vaultId) return;
      // After a frame: the setup dialog unlocks before it pops, which would
      // pop a dialog opened here instead.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) pending.retry();
      });
    });
    ref.listen(photoSeriesPageVisibleProvider, (_, visible) {
      if (!visible) _afterUnlock = null;
    });
    final unlocked = ref.watch(
      secureVaultSessionProvider.select((s) => s != null),
    );
    final angles = [
      for (final angle in snapshot.angles)
        if (angle.seriesId == series.id) angle,
    ];
    // Watched, not listened to: one made before the detail opened — the tap
    // that opened it — waits here for the series to load.
    if (ref.watch(photoSeriesCheckInRequestProvider) == series.id) {
      Future.microtask(() => _takeCheckInRequest(series));
    }
    final stats = photoSeriesStats(
      series: series,
      checkIns: snapshot.checkIns,
      images: snapshot.images,
      now: ref.watch(photoSeriesTodayProvider),
    );
    final groups = _groups(series, snapshot, angles);
    final theme = Theme.of(context);
    final view = unlocked ? _view : _PhotoSeriesView.grid;
    final compactHeader = context.isCompactWidth;
    final header = [
      _StatsRow(series: series, stats: stats),
      const SizedBox(height: 14),
      PhotoPeriodStrip(
        stats: stats,
        cadence: series.cadence,
        onTap: (period) => _scrollToPeriod(groups, series.cadence, period),
      ),
      const SizedBox(height: 16),
      Align(
        alignment: Alignment.centerLeft,
        // Shrunk rather than broken mid-word when the labels don't fit, and
        // with no icons on a phone (BUG-744).
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: SegmentedButton<_PhotoSeriesView>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(
                value: _PhotoSeriesView.grid,
                icon: compactHeader
                    ? null
                    : const Icon(PhosphorIconsRegular.squaresFour, size: 16),
                label: const Text('Grid'),
              ),
              ButtonSegment(
                value: _PhotoSeriesView.playback,
                icon: compactHeader
                    ? null
                    : const Icon(PhosphorIconsRegular.playCircle, size: 16),
                label: const Text('Playback'),
              ),
              ButtonSegment(
                value: _PhotoSeriesView.compare,
                icon: compactHeader
                    ? null
                    : const Icon(PhosphorIconsRegular.columns, size: 16),
                label: const Text('Compare'),
              ),
            ],
            selected: {view},
            // Not disabled while locked: picking Playback or Compare points
            // at the unlock card instead.
            onSelectionChanged: (selected) => _pickView(selected.single),
          ),
        ),
      ),
      const SizedBox(height: 16),
    ];
    // Oldest first, as Playback and Compare walk them.
    final entries = [
      for (final group in groups.reversed) ...group.entries.reversed,
    ];
    final referenceImageIds = {
      for (final angle in angles)
        if (photoReferenceFrame(angle, photoFramesOf(entries, angle.id))
            case final reference?)
          reference.image.id,
    };

    final compact = context.isCompactWidth;
    // Outside the LayoutBuilder below: the same widget each layout, so a new
    // size doesn't rebuild every tile.
    final grid = CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(24, 4, 24, 0),
          sliver: SliverList.list(
            children: [
              ...header,
              if (groups.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 32),
                  child: Center(
                    child: Text(
                      'No check-ins yet.',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                ),
            ],
          ),
        ),
        for (final group in groups)
          SliverPadding(
            key: _groupKeys.putIfAbsent(group.start, GlobalKey.new),
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
            sliver: SliverList.list(
              children: [
                if (_gridGroupLabel(group.start, series.cadence)
                    case final label?) ...[
                  Text(label, style: theme.textTheme.labelLarge),
                  const SizedBox(height: 8),
                ],
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final entry in group.entries)
                      _CheckInTile(
                        key: _tileKeys.putIfAbsent(
                          entry.checkIn.id,
                          GlobalKey.new,
                        ),
                        series: series,
                        angles: angles,
                        entry: entry,
                        referenceImageIds: referenceImageIds,
                        onTap: () => _tapTile(entry.checkIn.id),
                        onEditNote: () => _editNote(entry.checkIn.id),
                        onSetPhoto: (angleId) =>
                            _setPhoto(entry.checkIn.id, angleId),
                        onAlign: (angleId) => _align(entry.checkIn.id, angleId),
                        onUseAsReference: (angleId) =>
                            _useAsReference(entry.checkIn.id, angleId),
                      ),
                  ],
                ),
              ],
            ),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ],
    );

    return VaultActivity(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          scrolledUnderElevation: 0,
          title: Text(series.name),
          actions: [
            GlassButton(
              // Not disabled while locked: pressing it points at the
              // unlock card instead.
              onPressed: _checkIn,
              icon: const Icon(PhosphorIconsRegular.camera, size: 13),
              // Icon-only on a phone, so the series name keeps the room
              // (BUG-741).
              label: compact ? null : 'Check in',
              tooltip: compact ? 'Check in' : null,
              dense: true,
            ),
            const SizedBox(width: 8),
            const PhotoVaultLockButton(),
            const SizedBox(width: 8),
            ContextMenuButton(
              items: [
                ContextMenuItem(
                  label: 'Edit series',
                  icon: PhosphorIconsRegular.pencilSimple,
                  onTap: () => _edit(series, angles),
                ),
                ContextMenuItem(
                  label: 'Delete series',
                  icon: PhosphorIconsRegular.trash,
                  isDestructive: true,
                  onTap: () => _delete(series),
                ),
              ],
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: view != _PhotoSeriesView.grid
            // Fills the page; on one too short for the header and the
            // controls, it scrolls rather than squeezing them.
            ? LayoutBuilder(
                builder: (context, box) {
                  final playback = view == _PhotoSeriesView.playback;
                  final viewer = playback
                      ? PhotoSeriesPlayback(
                          series: series,
                          angles: angles,
                          entries: entries,
                        )
                      : PhotoSeriesCompare(angles: angles, entries: entries);
                  return SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(24, 4, 24, 16),
                    child: compact
                        // A phone's header alone takes most of a screen: the
                        // viewer gets room of its own under it rather than
                        // what the header leaves (BUG-736, BUG-737).
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              ...header,
                              if (playback)
                                SizedBox(
                                  height: math.max(box.maxHeight - 20, 480),
                                  child: viewer,
                                )
                              else
                                // Its controls run to a screen of their own
                                // at this width: the photos get most of
                                // another, with the page scrolling past.
                                PhotoSeriesCompare(
                                  angles: angles,
                                  entries: entries,
                                  imagesHeight: math.max(
                                    box.maxHeight * 0.7,
                                    320,
                                  ),
                                ),
                            ],
                          )
                        // With room for Android's 48 dp period strip (BUG-749).
                        : SizedBox(
                            height: math.max(box.maxHeight - 20, 672),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                ...header,
                                Expanded(child: viewer),
                              ],
                            ),
                          ),
                  );
                },
              )
            : LayoutBuilder(
                builder: (context, box) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Outside the scroll view, so the controls that focus it
                    // find it however far the grid has scrolled. At most half
                    // a short page, or one with the keyboard up.
                    if (!unlocked)
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: box.maxHeight / 2,
                        ),
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(24, 4, 24, 12),
                          child: PhotoVaultUnlockCard(focusNode: _unlockFocus),
                        ),
                      ),
                    Expanded(child: grid),
                  ],
                ),
              ),
      ),
    );
  }

  void _align(String checkInId, String angleId) {
    if (!_requireUnlocked(() => _align(checkInId, angleId))) return;
    final current = _current();
    final angle = current?.angles.where((a) => a.id == angleId).firstOrNull;
    final image = _entry(checkInId)?.images[angleId];
    if (current == null || angle == null || image == null) return;
    showPhotoAlignEditor(
      context,
      angle: angle,
      frames: photoFramesOf(current.entries, angle.id),
      image: image,
    );
  }

  void _openViewer(PhotoSeries series, PhotoViewerEntry entry) {
    showPhotoSeriesViewer(
      context,
      initialCheckInId: entry.checkIn.id,
      contents: (snapshot) {
        final current = snapshot.series
            .where((s) => s.id == series.id)
            .firstOrNull;
        if (current == null) return (entries: const [], angles: const []);
        final angles = [
          for (final angle in snapshot.angles)
            if (angle.seriesId == current.id) angle,
        ];
        // Oldest first, so right is later.
        return (
          entries: [
            for (final group in _groups(current, snapshot, angles).reversed)
              ...group.entries.reversed,
          ],
          angles: angles,
        );
      },
    );
  }
}

class _GridGroup {
  _GridGroup(this.start);

  /// Its month, or year, or none: [_gridGroupStart].
  final DateTime start;
  final entries = <PhotoViewerEntry>[];
}

/// [series]' check-ins with a photo, newest first, grouped by
/// [_gridGroupStart].
List<_GridGroup> _groups(
  PhotoSeries series,
  PhotoSeriesSnapshot snapshot,
  List<PhotoSeriesAngle> angles,
) {
  final angleIds = {for (final angle in angles) angle.id};
  final imagesByCheckIn = <String, Map<String, PhotoCheckInImage>>{};
  for (final image in snapshot.images) {
    if (!angleIds.contains(image.angleId)) continue;
    (imagesByCheckIn[image.checkInId] ??= {})[image.angleId] = image;
  }
  final checkIns =
      [
        for (final checkIn in snapshot.checkIns)
          if (checkIn.seriesId == series.id &&
              imagesByCheckIn.containsKey(checkIn.id))
            checkIn,
      ]..sort((a, b) {
        final byDate = b.takenOn.compareTo(a.takenOn);
        return byDate != 0 ? byDate : b.createdAt.compareTo(a.createdAt);
      });
  final groups = <_GridGroup>[];
  for (final checkIn in checkIns) {
    final start = _gridGroupStart(checkIn.takenOn, series.cadence);
    if (groups.isEmpty || groups.last.start != start) {
      groups.add(_GridGroup(start));
    }
    groups.last.entries.add((
      checkIn: checkIn,
      images: imagesByCheckIn[checkIn.id]!,
    ));
  }
  return groups;
}

class _StatsRow extends StatelessWidget {
  const _StatsRow({required this.series, required this.stats});

  final PhotoSeries series;
  final PhotoSeriesStats stats;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = scheme.onSurface.withValues(alpha: 0.6);
    final date = DateFormat.yMMMd();

    // The schedule reads as a line of facts, not as figures: only counts get
    // a number's size.
    Widget fact(IconData icon, String text) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: muted),
        const SizedBox(width: 6),
        // Wraps rather than overflowing at a large font (BUG-748).
        Flexible(
          child: Text(
            text,
            style: theme.textTheme.bodyMedium?.copyWith(color: muted),
          ),
        ),
      ],
    );

    // Counts that belong together share a card, titled and tinted by kind.
    Widget group(
      IconData icon,
      String title,
      Color color,
      List<(String, String)> figures,
    ) => Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        border: Border.all(color: color.withValues(alpha: 0.22)),
        borderRadius: BorderRadius.circular(VoyagerTheme.fieldRadius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: color),
              const SizedBox(width: 6),
              Text(
                title,
                style: theme.textTheme.labelMedium?.copyWith(color: color),
              ),
            ],
          ),
          const SizedBox(height: 4),
          // Onto a second line rather than overflowing at a large font
          // (BUG-748).
          Wrap(
            spacing: 20,
            crossAxisAlignment: WrapCrossAlignment.end,
            children: [
              for (final (value, label) in figures)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(value, style: theme.textTheme.titleLarge),
                    const SizedBox(width: 6),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 3),
                      child: Text(
                        label,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: muted,
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 18,
          runSpacing: 6,
          children: [
            fact(
              PhosphorIconsRegular.arrowsClockwise,
              photoCadenceLabel(series.cadence),
            ),
            if (stats.first case final first?)
              fact(
                PhosphorIconsRegular.calendarBlank,
                first == stats.latest
                    ? date.format(first)
                    : '${date.format(first)} – ${date.format(stats.latest!)}',
              ),
            PhotoPeriodBadge(done: stats.currentDone),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            group(PhosphorIconsRegular.images, 'Taken', scheme.onSurface, [
              ('${stats.checkIns}', 'check-ins'),
              ('${stats.photos}', 'photos'),
            ]),
            group(PhosphorIconsRegular.flame, 'Streak', scheme.primary, [
              ('${stats.currentStreak}', 'current'),
              ('${stats.bestStreak}', 'best'),
            ]),
            group(
              PhosphorIconsRegular.calendarX,
              'Missed',
              stats.missed > 0 ? scheme.error : scheme.onSurface,
              [('${stats.missed}', stats.missed == 1 ? 'period' : 'periods')],
            ),
          ],
        ),
      ],
    );
  }
}

/// One mark per period from the first to now (§8): filled when done, hollow
/// in the error tint when missed, ringed in the accent for the current one.
class PhotoPeriodStrip extends StatelessWidget {
  const PhotoPeriodStrip({
    super.key,
    required this.stats,
    required this.cadence,
    required this.onTap,
  });

  final PhotoSeriesStats stats;
  final TrackerCadence cadence;
  final ValueChanged<DateTime> onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // A finger's room for each mark on Android (BUG-749; BUG-428's rule).
    final touch = isAndroid;
    // The app turns tooltips off everywhere, but a mark is named only by its
    // tooltip: nothing else says which period it is or how it went.
    return ShownTooltips(
      child: SizedBox(
        height: touch ? kMinTouchTarget.minHeight : 22,
        // Reversed, so the current period is in view however many there are.
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            reverse: true,
            // At least as wide as the strip, so a few marks start at the left.
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: constraints.maxWidth),
              child: Row(
                children: [
                  for (final (i, period) in stats.periods.indexed)
                    Padding(
                      padding: EdgeInsets.only(right: touch ? 0 : 4),
                      child: Tooltip(
                        message:
                            '${photoPeriodLabel(period, cadence)} · '
                            '${switch (stats.states[i]) {
                              PhotoPeriodState.done => 'done',
                              PhotoPeriodState.missed => 'missed',
                              PhotoPeriodState.due => 'due',
                            }}',
                        child: InkWell(
                          onTap: stats.states[i] == PhotoPeriodState.done
                              ? () => onTap(period)
                              : null,
                          customBorder: const CircleBorder(),
                          child: ConstrainedBox(
                            constraints: touch
                                ? kMinTouchTarget
                                : const BoxConstraints(),
                            child: Center(
                              widthFactor: touch ? null : 1,
                              heightFactor: touch ? null : 1,
                              child: _PeriodMark(
                                state: stats.states[i],
                                current: i == stats.periods.length - 1,
                                scheme: scheme,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PeriodMark extends StatelessWidget {
  const _PeriodMark({
    required this.state,
    required this.current,
    required this.scheme,
  });

  final PhotoPeriodState state;
  final bool current;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    final mark = Container(
      width: 12,
      height: 12,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: state == PhotoPeriodState.done ? scheme.primary : null,
        border: state == PhotoPeriodState.done
            ? null
            : Border.all(
                color: state == PhotoPeriodState.missed
                    ? scheme.error.withValues(alpha: 0.7)
                    : scheme.onSurface.withValues(alpha: 0.4),
                width: 1.5,
              ),
      ),
    );
    if (!current) return Padding(padding: const EdgeInsets.all(3), child: mark);
    return Container(
      padding: const EdgeInsets.all(1.5),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: scheme.tertiary, width: 1.5),
      ),
      child: mark,
    );
  }
}

class _CheckInTile extends ConsumerStatefulWidget {
  const _CheckInTile({
    super.key,
    required this.series,
    required this.angles,
    required this.entry,
    required this.referenceImageIds,
    required this.onTap,
    required this.onEditNote,
    required this.onSetPhoto,
    required this.onAlign,
    required this.onUseAsReference,
  });

  final PhotoSeries series;
  final List<PhotoSeriesAngle> angles;
  final PhotoViewerEntry entry;

  /// Each angle's reference photo (§10).
  final Set<String> referenceImageIds;

  /// Those that need the vault, kept by the detail by id: this tile can be
  /// gone by the time it opens.
  final VoidCallback onTap;
  final VoidCallback onEditNote;
  final ValueChanged<String> onSetPhoto;
  final ValueChanged<String> onAlign;
  final ValueChanged<String> onUseAsReference;

  @override
  ConsumerState<_CheckInTile> createState() => _CheckInTileState();
}

class _CheckInTileState extends ConsumerState<_CheckInTile> {
  final _menu = GlobalKey<ContextMenuRegionState>();

  PhotoCheckIn get _checkIn => widget.entry.checkIn;

  Future<void> _editDate() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    // A camera clock ahead of ours can date a photo past today.
    final initial = _checkIn.takenOn.isAfter(today) ? today : _checkIn.takenOn;
    // Off the check-in itself: the menu that opened it has gone.
    final picked = await showDayPickerPopover(
      context: context,
      buttonContext: context,
      initial: initial,
      lastDate: today,
    );
    if (picked == null || !mounted) return;
    await ref
        .read(photoSeriesServiceProvider)
        .setDate(_checkIn, DateUtils.dateOnly(picked));
  }

  Future<void> _delete() async {
    final overlay = Overlay.of(context, rootOverlay: true);
    final container = ProviderScope.containerOf(context, listen: false);
    final service = ref.read(photoSeriesServiceProvider);
    final stamp = await service.deleteCheckIn(_checkIn);
    final id = _checkIn.id;
    showSoftDeleteUndoToast(
      overlay: overlay,
      message:
          'Deleted check-in from '
          '${DateFormat.yMMMd().format(_checkIn.takenOn)}',
      restore: () =>
          container.read(photoSeriesServiceProvider).restoreCheckIn(id, stamp),
    );
  }

  List<ContextMenuItem> _items() {
    final images = widget.entry.images;
    final present = [
      for (final angle in widget.angles)
        if (images[angle.id] case final image?) (angle: angle, image: image),
    ];

    /// One item for a series of one angle, else one per angle this
    /// check-in has a photo of.
    ContextMenuItem perAngle(
      String label,
      IconData icon,
      bool Function(PhotoCheckInImage image) enabled,
      void Function(PhotoSeriesAngle angle, PhotoCheckInImage image) onTap,
    ) => widget.angles.length == 1
        ? ContextMenuItem(
            label: label,
            icon: icon,
            enabled: enabled(present.single.image),
            onTap: enabled(present.single.image)
                ? () => onTap(present.single.angle, present.single.image)
                : null,
          )
        : ContextMenuItem(
            label: label,
            icon: icon,
            children: [
              for (final (:angle, :image) in present)
                ContextMenuItem(
                  label: angle.name,
                  enabled: enabled(image),
                  onTap: enabled(image) ? () => onTap(angle, image) : null,
                ),
            ],
          );

    return [
      ContextMenuItem(
        label: 'Edit date',
        icon: PhosphorIconsRegular.calendarBlank,
        onTap: _editDate,
      ),
      ContextMenuItem(
        label: _checkIn.hasNote ? 'Edit note' : 'Add note',
        icon: PhosphorIconsRegular.note,
        onTap: widget.onEditNote,
      ),
      ContextMenuItem(
        label: 'Photo',
        icon: PhosphorIconsRegular.image,
        children: [
          for (final angle in widget.angles)
            ContextMenuItem(
              label: images.containsKey(angle.id)
                  ? 'Replace ${angle.name}'
                  : 'Add ${angle.name}',
              onTap: () => widget.onSetPhoto(angle.id),
            ),
        ],
      ),
      perAngle(
        'Align',
        PhosphorIconsRegular.frameCorners,
        (_) => true,
        (angle, _) => widget.onAlign(angle.id),
      ),
      perAngle(
        'Use as reference',
        PhosphorIconsRegular.pushPin,
        (image) => !widget.referenceImageIds.contains(image.id),
        (angle, _) => widget.onUseAsReference(angle.id),
      ),
      ContextMenuItem(
        label: 'Delete check-in',
        icon: PhosphorIconsRegular.trash,
        isDestructive: true,
        onTap: _delete,
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final unlocked = ref.watch(
      secureVaultSessionProvider.select((s) => s != null),
    );
    final revealed = ref.watch(
      photoRevealedCheckInsProvider.select((s) => s.contains(_checkIn.id)),
    );
    final images = widget.entry.images;
    final shown = widget.angles
        .where((angle) => images.containsKey(angle.id))
        .first;
    final photo = unlocked
        ? VaultPhoto(
            blobId: images[shown.id]!.blobId,
            thumb: true,
            // Why a photo is missing isn't hidden with it.
            framePhoto: revealed
                ? null
                : (photo) => Stack(
                    fit: StackFit.expand,
                    children: [
                      switch (widget.series.hideStyle) {
                        PhotoHideStyle.blur => ClipRect(
                          child: ImageFiltered(
                            imageFilter: ui.ImageFilter.blur(
                              sigmaX: 18,
                              sigmaY: 18,
                            ),
                            child: photo,
                          ),
                        ),
                        PhotoHideStyle.blank => ColoredBox(
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: 0.12,
                          ),
                        ),
                      },
                      Center(
                        child: Icon(
                          PhosphorIconsRegular.eye,
                          color: Colors.white.withValues(alpha: 0.8),
                        ),
                      ),
                    ],
                  ),
          )
        : const _LockedPlaceholder();
    return ContextMenuRegion(
      key: _menu,
      itemsBuilder: _items,
      child: GestureDetector(
        onLongPressStart: (details) =>
            _menu.currentState?.openMenuAt(details.globalPosition),
        child: SizedBox(
          width: 150,
          // The hover fill paints on the nearest Material; without one here
          // that's the Scaffold's, outside the scroll view's clip, so a tile
          // scrolled under the app bar lit up over it.
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: widget.onTap,
              borderRadius: BorderRadius.circular(VoyagerTheme.fieldRadius),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(
                      VoyagerTheme.fieldRadius,
                    ),
                    child: AspectRatio(
                      aspectRatio: 3 / 4,
                      // Locked, the placeholder shows as it is: there's
                      // nothing under it to hide.
                      child: photo,
                    ),
                  ),
                  // Inset from the hover fill, which reaches the tile's edges.
                  Padding(
                    padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                DateFormat.yMMMd().format(_checkIn.takenOn),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                            if (_checkIn.hasNote) ...[
                              const SizedBox(width: 8),
                              Icon(
                                PhosphorIconsRegular.note,
                                size: 12,
                                color: theme.colorScheme.onSurface.withValues(
                                  alpha: 0.6,
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 3),
                        Wrap(
                          runSpacing: 3,
                          children: [
                            // Which angles this check-in has.
                            for (final angle in widget.angles)
                              Tooltip(
                                message: angle.name,
                                child: Container(
                                  width: 6,
                                  height: 6,
                                  margin: const EdgeInsets.only(right: 3),
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: images.containsKey(angle.id)
                                        ? theme.colorScheme.primary
                                        : theme.colorScheme.onSurface
                                              .withValues(alpha: 0.2),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LockedPlaceholder extends StatelessWidget {
  const _LockedPlaceholder();

  @override
  Widget build(BuildContext context) {
    final onSurface = Theme.of(context).colorScheme.onSurface;
    return ColoredBox(
      color: onSurface.withValues(alpha: 0.06),
      child: Icon(
        PhosphorIconsRegular.lockSimple,
        color: onSurface.withValues(alpha: 0.3),
      ),
    );
  }
}
