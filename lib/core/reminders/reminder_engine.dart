import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/notifications/notification_history.dart';
import 'package:voyager/core/reminders/reminder_labels.dart';
import 'package:voyager/core/reminders/reminder_os_notifier.dart';
import 'package:voyager/core/utils/ids.dart';
import 'package:voyager/domain/models/calendar_models.dart';
import 'package:voyager/domain/models/photo_series_models.dart';
import 'package:voyager/domain/models/reminder_models.dart';
import 'package:voyager/domain/models/todo_models.dart';
import 'package:voyager/domain/photo_series/photo_series_periods.dart';
import 'package:voyager/domain/photo_series/photo_series_reminders.dart';
import 'package:voyager/domain/repositories/repositories.dart';
import 'package:voyager/domain/services/reminder_schedule.dart';
import 'package:voyager/features/photo_series/photo_series_providers.dart';

enum ReminderSnooze { tenMinutes, tomorrow }

/// One reminder source — a scheduled rule, a bell or a photo series — as it
/// stands right now.
class ReminderSourceView {
  const ReminderSourceView({
    required this.sourceKey,
    required this.sourceKind,
    required this.sourceId,
    required this.title,
    required this.evaluation,
    required this.targetsThisDevice,
    this.subtitle,
    this.rule,
    this.task,
    this.event,
  });

  final String sourceKey;
  final ReminderSourceKind sourceKind;
  final String sourceId;
  final String title;
  final String? subtitle;

  /// Null for a rule that is switched off.
  final ReminderEvaluation? evaluation;

  /// False for a rule aimed at other devices only: it shows in the Inbox but
  /// never alerts here.
  final bool targetsThisDevice;

  final ScheduledReminderRule? rule;
  final TodoTask? task;
  final CalendarEvent? event;

  bool get isDue => targetsThisDevice && evaluation?.phase == ReminderPhase.due;
}

/// Works out which reminders are due on this device and delivers them
/// (`SCHEDULED_REMINDERS_HLD.md` §5): the sticky stack reads [due], the OS
/// notifier is kept in step, and acknowledge / snooze are written here.
///
/// Nothing about "due" is stored. Each evaluation is recomputed from the rules,
/// the bells, their entities and the synced delivery states, so an
/// acknowledgement that arrives by sync clears the sticky on the next
/// evaluation without anything to reconcile.
class ReminderEngine extends ChangeNotifier {
  ReminderEngine({
    required ReminderRepository repository,
    required ReminderOsNotifier os,
    required this.deviceId,
    required this.onStatesWritten,
    required this.onRulesWritten,
    required this.onLogWritten,
    DateTime Function()? clock,
  }) : _repository = repository,
       _os = os,
       _clock = clock ?? DateTime.now {
    unawaited(_loadShownHere());
    unawaited(_checkExactAlarms());
  }

  final ReminderRepository _repository;
  final ReminderOsNotifier _os;
  final DateTime Function() _clock;
  final String deviceId;

  /// Called after a write so the providers the Inbox reads re-query.
  final VoidCallback onStatesWritten;
  final VoidCallback onRulesWritten;
  final void Function(String sourceKey) onLogWritten;

  List<ScheduledReminderRule>? _rules;
  List<EntityReminder>? _bells;
  Map<String, ReminderDeliveryState>? _states;
  Map<String, TodoTask>? _tasks;
  Map<String, CalendarEvent>? _events;

  /// Not waited for, unlike the inputs above: until it loads there are no
  /// series, so nothing about one can be misjudged.
  PhotoSeriesSnapshot _photos = PhotoSeriesSnapshot.empty;

  /// When each occurrence first appeared on this device, keyed
  /// `sourceKey|occurrenceKey`, from this device's history plus what has
  /// appeared since. Null until the history has been read: an evaluation
  /// before then would re-arm an occurrence already shown here (BUG-417).
  Map<String, DateTime>? _shownHere;

  /// Set when this device's registration was removed in Settings. Null until
  /// the registration has been read: evaluated before then, a removed device
  /// took itself for a target and raised the OS alert at launch (BUG-253).
  bool? _removed;

  Map<String, ReminderSourceView> _views = const {};
  List<ReminderSourceView> _due = const [];
  String _viewSignature = '';
  Timer? _timer;
  var _disposed = false;

  /// Sticky appearances already logged this session, `sourceKey|instanceTag`.
  final _shown = <String>{};

  /// Supersessions already logged this session, `sourceKey|occurrenceKey`.
  final _superseded = <String>{};

  /// The occurrence each currently-due source was due for at the last
  /// evaluation — how a newer one replacing it unacknowledged is noticed.
  final _dueOccurrence = <String, String>{};

  String _alertSignature = '';

  String? _focusedSourceKey;
  int _focusGeneration = 0;

  /// Due reminders on this device, oldest first.
  List<ReminderSourceView> get due => _due;

  ReminderSourceView? view(String sourceKey) => _views[sourceKey];

  /// The sticky an OS notification tap asked to bring forward, and a counter
  /// that moves on every request so the same one can be asked for twice.
  String? get focusedSourceKey => _focusedSourceKey;
  int get focusGeneration => _focusGeneration;

  void focus(String sourceKey) {
    _focusedSourceKey = sourceKey;
    _focusGeneration++;
    notifyListeners();
  }

  /// Feeds the engine. A null argument leaves that input as it was; nothing is
  /// evaluated until every input has arrived once, so a bell is never judged
  /// against a task list that has not loaded yet, nor anything on a device
  /// whose registration has not.
  void updateInputs({
    List<ScheduledReminderRule>? rules,
    List<EntityReminder>? bells,
    List<ReminderDeliveryState>? states,
    List<TodoTask>? tasks,
    List<CalendarEvent>? events,
    PhotoSeriesSnapshot? photos,
    bool? removed,
  }) {
    if (rules != null) _rules = rules;
    if (bells != null) _bells = bells;
    if (states != null) _states = {for (final s in states) s.id: s};
    if (tasks != null) _tasks = {for (final t in tasks) t.id: t};
    if (events != null) _events = {for (final e in events) e.id: e};
    if (photos != null) _photos = photos;
    if (removed != null) _removed = removed;
    _evaluate();
  }

  /// [fromTimer] marks the once-a-minute wake, which notifies whether or not
  /// anything moved: the Inbox counts down between events ("Next in 11
  /// minutes"), and nothing in the signature below changes as it does.
  void _evaluate({bool fromTimer = false}) {
    if (_disposed) return;
    final rules = _rules;
    final bells = _bells;
    final states = _states;
    final tasks = _tasks;
    final events = _events;
    final removed = _removed;
    if (rules == null ||
        bells == null ||
        states == null ||
        tasks == null ||
        events == null ||
        removed == null ||
        _shownHere == null) {
      return;
    }
    final now = _clock();
    final views = <String, ReminderSourceView>{};
    final shownHere = _shownHere!;
    DateTime? Function(String) shownAt(String sourceKey) =>
        (occurrenceKey) => shownHere['$sourceKey|$occurrenceKey'];

    for (final rule in rules) {
      if (rule.deletedAt != null) continue;
      final key = reminderSourceKey(ReminderSourceKind.scheduledRule, rule.id);
      views[key] = ReminderSourceView(
        sourceKey: key,
        sourceKind: ReminderSourceKind.scheduledRule,
        sourceId: rule.id,
        title: rule.title,
        subtitle: rule.body,
        rule: rule,
        targetsThisDevice: !removed && rule.targets(deviceId),
        evaluation: rule.enabled
            ? evaluateReminder(
                latest: latestRuleOccurrence(rule, now),
                nextAfter: (after) => nextRuleFire(rule, after),
                state: states[key],
                now: now,
                shownAt: shownAt(key),
              )
            : null,
      );
    }

    for (final bell in bells) {
      if (bell.deletedAt != null || !bell.enabled) continue;
      switch (bell.sourceKind) {
        case ReminderSourceKind.todo:
          final task = tasks[bell.entityId];
          if (task == null) continue;
          final base = todoReminderBase(task);
          views[bell.id] = ReminderSourceView(
            sourceKey: bell.id,
            sourceKind: ReminderSourceKind.todo,
            sourceId: task.id,
            title: task.title.isEmpty ? '(untitled task)' : task.title,
            subtitle: base == null
                ? null
                : 'Due ${reminderWhenLabel(base, now)}',
            task: task,
            targetsThisDevice: !removed,
            evaluation: evaluateReminder(
              latest: latestTodoOccurrence(task, bell, now),
              nextAfter: (after) => nextTodoFire(task, bell, after),
              state: states[bell.id],
              now: now,
              shownAt: shownAt(bell.id),
            ),
          );
        case ReminderSourceKind.calendarEvent:
          final event = events[bell.entityId];
          if (event == null) continue;
          final evaluation = evaluateReminder(
            latest: latestEventOccurrence(event, bell, now),
            nextAfter: (after) => nextEventFire(event, bell, after),
            state: states[bell.id],
            now: now,
            shownAt: shownAt(bell.id),
          );
          final occurrence = evaluation.occurrence;
          views[bell.id] = ReminderSourceView(
            sourceKey: bell.id,
            sourceKind: ReminderSourceKind.calendarEvent,
            sourceId: event.id,
            title: event.title.isEmpty ? '(untitled event)' : event.title,
            subtitle: occurrence == null
                ? null
                : event.isFullDay
                ? 'All day'
                : 'Starts ${reminderWhenLabel(occurrence.fireAt.add(Duration(minutes: bell.offsetMinutes)), now)}',
            event: event,
            targetsThisDevice: !removed,
            evaluation: evaluation,
          );
        case ReminderSourceKind.scheduledRule:
        case ReminderSourceKind.photoSeries:
          continue;
      }
    }

    // A series is its own source, on every device (PHOTO_SERIES_HLD.md §13.1).
    for (final series in _photos.series) {
      if (series.deletedAt != null || !series.reminderEnabled) continue;
      final key = reminderSourceKey(ReminderSourceKind.photoSeries, series.id);
      final period = photoPeriodStart(now, series.cadence);
      final done = photoPeriodDone(_photos, series, period);
      views[key] = ReminderSourceView(
        sourceKey: key,
        sourceKind: ReminderSourceKind.photoSeries,
        sourceId: series.id,
        title: series.name,
        subtitle: 'Check-in due',
        targetsThisDevice: !removed,
        evaluation: evaluateReminder(
          latest: latestPhotoSeriesOccurrence(series, now, currentDone: done),
          nextAfter: (after) => nextPhotoSeriesFire(
            series,
            after,
            donePeriod: done ? period : null,
          ),
          state: states[key],
          now: now,
          shownAt: shownAt(key),
        ),
      );
    }

    _views = views;
    final due = views.values.where((v) => v.isDue).toList()
      ..sort(
        (a, b) => a.evaluation!.dueSince!.compareTo(b.evaluation!.dueSince!),
      );
    _due = due;

    _deliver(due, now);
    _syncScheduledAlerts(views.values, now);
    _armTimer(views.values, now);

    final signature = [
      for (final v in views.values)
        '${v.sourceKey}|${v.title}|${v.subtitle}|${v.targetsThisDevice}|'
            '${v.evaluation?.phase}|${v.evaluation?.instanceTag}|'
            '${v.evaluation?.snoozeUntil}|${v.evaluation?.nextFireAt}|'
            '${v.rule?.enabled}',
    ].join('\n');
    if (fromTimer || signature != _viewSignature) {
      _viewSignature = signature;
      notifyListeners();
    }
  }

  /// Logs each new sticky appearance, notices supersessions, and raises the
  /// in-app OS alert where the platform delivers that way.
  void _deliver(List<ReminderSourceView> due, DateTime now) {
    final dueKeys = <String>{};
    for (final view in due) {
      final evaluation = view.evaluation!;
      final occurrenceKey = evaluation.occurrence!.key;
      dueKeys.add(view.sourceKey);
      final previous = _dueOccurrence[view.sourceKey];
      _dueOccurrence[view.sourceKey] = occurrenceKey;
      _shownHere!.putIfAbsent(
        '${view.sourceKey}|$occurrenceKey',
        () => evaluation.dueSince!,
      );
      if (!_shown.add('${view.sourceKey}|${evaluation.instanceTag}')) continue;

      final older = evaluation.replacedKey ?? previous;
      final replaced = evaluation.supersededSnooze
          ? 'replaced a snooze'
          : (older != null && older != occurrenceKey)
          ? 'replaced $older'
          : null;
      unawaited(
        _recordAppearance(
          view,
          replaced:
              replaced != null &&
                  _superseded.add('${view.sourceKey}|$occurrenceKey')
              ? replaced
              : null,
        ),
      );
      NotificationHistory.instance.record(
        view.title,
        source: NotificationSource.reminder,
        origin: switch (view.sourceKind) {
          ReminderSourceKind.scheduledRule => 'Reminders',
          ReminderSourceKind.todo => 'To-Do',
          ReminderSourceKind.calendarEvent => 'Calendar',
          ReminderSourceKind.photoSeries => 'Photos',
        },
        detail: view.subtitle,
        // `_shown` is per run; a reminder still due after a restart is the
        // same appearance, not a new notification.
        dedupeKey: 'reminder|${view.sourceKey}|${evaluation.instanceTag}',
      );
    }
    for (final key in _dueOccurrence.keys.toList()) {
      if (dueKeys.contains(key)) continue;
      _dueOccurrence.remove(key);
      // Acknowledged or snoozed — here or on another device.
      unawaited(_os.dismiss(key));
      // Android dismisses by the source's id, which also cancels its next
      // alarm; an unchanged plan would never set it again (BUG-470).
      _alertSignature = '';
    }
  }

  /// Reads when each occurrence first appeared on this device — every sticky
  /// is logged (`stickyShown`), trimmed lines included, and the OS reports
  /// the alarms that fired while the app was closed — then evaluates.
  Future<void> _loadShownHere() async {
    final shown = <String, DateTime>{};
    try {
      final logs = await _repository.listLogs(includeDeleted: true);
      for (final log in logs) {
        if (log.deviceId != deviceId ||
            log.eventType != ReminderLogEvent.stickyShown) {
          continue;
        }
        final key = '${log.deliveryStateId}|${log.occurrenceKey}';
        final first = shown[key];
        if (first == null || log.at.isBefore(first)) shown[key] = log.at;
      }
      // An OS alarm that fired with the app closed has no sticky line; once
      // it shows as due here, its sticky records it.
      for (final alert in await _os.firedAlerts()) {
        final occurrenceKey = alert.occurrenceKey;
        if (occurrenceKey == null) continue;
        shown.putIfAbsent(
          '${alert.sourceKey}|$occurrenceKey',
          () => alert.fireAt.toUtc(),
        );
      }
    } catch (error, stackTrace) {
      _report(error, stackTrace, 'reading reminder history');
    }
    if (_disposed) return;
    _shownHere = {...shown, ...?_shownHere};
    _evaluate();
  }

  /// Logs a sticky appearance, and the supersession that brought it, and
  /// raises the in-app OS alert — each once per device across restarts:
  /// `_shown` and `_superseded` only cover this run, and a reminder still due
  /// after a restart is the same appearance. The history says what this device
  /// already did, trimmed lines included.
  Future<void> _recordAppearance(
    ReminderSourceView view, {
    String? replaced,
  }) async {
    final evaluation = view.evaluation!;
    final tag = evaluation.instanceTag;
    if (tag == null) return;
    try {
      final history = (await _repository.listLogs(
        deliveryStateId: view.sourceKey,
        includeDeleted: true,
      )).where((log) => log.deviceId == deviceId);
      bool logged(
        ReminderLogEvent event,
        bool Function(ReminderDeliveryLog) of,
      ) => history.any((log) => log.eventType == event && of(log));
      if (_disposed) return;
      if (replaced != null &&
          !logged(
            ReminderLogEvent.supersededByNatural,
            (log) => log.occurrenceKey == evaluation.occurrence!.key,
          )) {
        await _log(
          view,
          ReminderLogEvent.supersededByNatural,
          detail: replaced,
        );
      }
      // A line from before appearances were tagged has no detail; it can only
      // be matched to the natural appearance, whose tag is the bare key.
      if (!logged(
        ReminderLogEvent.stickyShown,
        (log) =>
            log.detail == tag ||
            (log.detail == null && log.occurrenceKey == tag),
      )) {
        await _log(view, ReminderLogEvent.stickyShown, detail: tag);
      }
      if (!_os.raisesDueAlertsInApp ||
          logged(ReminderLogEvent.osFired, (log) => log.detail == tag) ||
          _disposed) {
        return;
      }
      final shown = await _os.showNow(
        PlannedReminderAlert(
          sourceKey: view.sourceKey,
          title: view.title,
          body: view.subtitle,
          fireAt: _clock(),
        ),
      );
      if (shown) await _log(view, ReminderLogEvent.osFired, detail: tag);
    } catch (error, stackTrace) {
      _report(error, stackTrace, 'delivering a reminder');
    }
  }

  /// Hands the OS every upcoming alert, where the platform schedules ahead.
  /// Only when the plan changed: rescheduling cancels and rebuilds every alarm.
  void _syncScheduledAlerts(Iterable<ReminderSourceView> views, DateTime now) {
    if (_os.raisesDueAlertsInApp) return;
    final alerts = [
      for (final view in views)
        if (view.targetsThisDevice &&
            view.evaluation?.nextFireAt != null &&
            view.evaluation!.nextFireAt!.isAfter(now))
          PlannedReminderAlert(
            sourceKey: view.sourceKey,
            title: view.title,
            body: view.subtitle,
            fireAt: view.evaluation!.nextFireAt!,
            occurrenceKey: view.evaluation!.nextKey,
            wallClock: _isWallClock(view),
          ),
    ]..sort((a, b) => a.fireAt.compareTo(b.fireAt));
    // Well under Android's 500-alarm ceiling; the rest are scheduled as the
    // nearer ones fire and the app re-evaluates.
    final planned = alerts.take(50).toList();
    // In UTC: a local fireAt prints no offset, so after a timezone change the
    // same wall-clock time at a new instant would match and skip rescheduling.
    final signature = [
      for (final alert in planned)
        '${alert.sourceKey}@${alert.fireAt.toUtc().toIso8601String()}|'
            '${alert.title}|${alert.body}|${alert.wallClock}',
    ].join('\n');
    if (signature == _alertSignature) return;
    _alertSignature = signature;
    unawaited(_os.schedule(planned));
  }

  /// Whether [view]'s next alert is a time of day, which a timezone change
  /// moves, rather than an instant, which it doesn't — as evaluation computes
  /// each (BUG-469). A snooze ends at an instant whatever it snoozed.
  static bool _isWallClock(ReminderSourceView view) {
    final evaluation = view.evaluation!;
    if (evaluation.phase == ReminderPhase.snoozed &&
        evaluation.nextFireAt == evaluation.snoozeUntil) {
      return false;
    }
    return switch (view.sourceKind) {
      ReminderSourceKind.scheduledRule ||
      ReminderSourceKind.photoSeries => true,
      ReminderSourceKind.todo => !(view.task?.dueHasTime ?? false),
      ReminderSourceKind.calendarEvent => view.event?.isFullDay ?? false,
    };
  }

  /// Wakes for the next fire time, and at least once a minute so a changed
  /// clock or timezone is picked up without an event to prompt it.
  void _armTimer(Iterable<ReminderSourceView> views, DateTime now) {
    _timer?.cancel();
    var delay = const Duration(minutes: 1);
    for (final view in views) {
      final next = view.evaluation?.nextFireAt;
      if (next == null) continue;
      final until = next.difference(now);
      if (until < delay) delay = until;
    }
    if (delay < const Duration(seconds: 1)) delay = const Duration(seconds: 1);
    _timer = Timer(delay, () => _evaluate(fromTimer: true));
  }

  /// Re-evaluates now — for an app resume, where timers may have slept.
  void refresh() {
    _evaluate();
    unawaited(_checkExactAlarms());
  }

  /// Whether exact alarms were allowed when last read. Null until then.
  bool? _exactAlarms;

  /// Hands the OS every upcoming alert again, though the plan is unchanged,
  /// when exact alarms were allowed since the last read — on the system
  /// page, from Voyager or not: the alarms set before are still inexact
  /// (BUG-418).
  Future<void> _checkExactAlarms() async {
    final exact = await _os.exactAlarmsAllowed();
    final was = _exactAlarms;
    _exactAlarms = exact;
    if (_disposed || !exact || was != false) return;
    _alertSignature = '';
    _evaluate();
  }

  Future<void> acknowledge(String sourceKey) =>
      _act(sourceKey, ReminderDeliveryStatus.acked);

  Future<void> snooze(String sourceKey, ReminderSnooze snooze) =>
      _act(sourceKey, ReminderDeliveryStatus.snoozed, snooze: snooze);

  Future<void> _act(
    String sourceKey,
    ReminderDeliveryStatus status, {
    ReminderSnooze? snooze,
  }) async {
    final view = _views[sourceKey];
    final occurrence = view?.evaluation?.occurrence;
    if (view == null || occurrence == null) return;
    final now = utcNow();
    final local = _clock();
    final snoozeUntil = switch (snooze) {
      null => null,
      ReminderSnooze.tenMinutes => snoozeTenMinutesTarget(local),
      ReminderSnooze.tomorrow => snoozeTomorrowTarget(local),
    };
    // Read back rather than taken from the cached map, which a pull may have
    // moved on since the last evaluation.
    final current = await _repository.getDeliveryState(sourceKey);
    final state = ReminderDeliveryState(
      id: sourceKey,
      sourceKind: view.sourceKind,
      sourceId: view.sourceId,
      occurrenceKey: occurrence.key,
      status: status,
      snoozeUntil: snoozeUntil?.toUtc(),
      ackedAt: status == ReminderDeliveryStatus.acked ? now : null,
      createdAt: current?.createdAt ?? now,
      updatedAt: now,
      version: (current?.version ?? -1) + 1,
    );
    await _repository.upsertDeliveryState(state);
    _states = {...?_states, sourceKey: state};

    await _log(
      view,
      switch (snooze) {
        null => ReminderLogEvent.acked,
        ReminderSnooze.tenMinutes => ReminderLogEvent.snoozed10m,
        ReminderSnooze.tomorrow => ReminderLogEvent.snoozedTomorrow,
      },
      detail: snoozeUntil == null
          ? null
          : 'until ${snoozeUntil.toIso8601String()}',
    );

    // A one-shot that has been acknowledged is finished (§4.4).
    final rule = view.rule;
    if (status == ReminderDeliveryStatus.acked &&
        rule != null &&
        rule.scheduleKind == ReminderScheduleKind.once &&
        rule.enabled) {
      final completed = rule.copyWith(
        enabled: false,
        updatedAt: now,
        version: rule.version + 1,
      );
      await _repository.upsertRule(completed);
      _rules = [
        for (final r in _rules ?? const <ScheduledReminderRule>[])
          r.id == rule.id ? completed : r,
      ];
      onRulesWritten();
    }
    onStatesWritten();
    _evaluate();
  }

  Future<void> _log(
    ReminderSourceView view,
    ReminderLogEvent event, {
    String? detail,
  }) async {
    final now = utcNow();
    try {
      await _repository.appendLog(
        ReminderDeliveryLog(
          id: newId(),
          createdAt: now,
          updatedAt: now,
          deliveryStateId: view.sourceKey,
          sourceKind: view.sourceKind,
          sourceId: view.sourceId,
          occurrenceKey: view.evaluation?.occurrence?.key ?? '',
          eventType: event,
          deviceId: deviceId,
          at: now,
          detail: detail,
        ),
      );
      if (!_disposed) onLogWritten(view.sourceKey);
    } catch (error, stackTrace) {
      _report(error, stackTrace, 'writing reminder history');
    }
  }

  void _report(Object error, StackTrace stackTrace, String context) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stackTrace,
        library: 'ReminderEngine',
        context: ErrorDescription('while $context'),
      ),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}

final reminderOsNotifierProvider = Provider<ReminderOsNotifier>(
  (ref) => createReminderOsNotifier(),
);

/// The one [ReminderEngine], fed from the providers every write and pull
/// already invalidates.
///
/// Inert until the device id is known: an evaluation under the placeholder id
/// would log history, and raise alerts, as a device that does not exist. And
/// while nobody is signed in: the store keeps a signed-out account's
/// reminders for its return, which aren't to be shown or answered meanwhile
/// (BUG-355).
final reminderEngineProvider = ChangeNotifierProvider<ReminderEngine>((ref) {
  final deviceId = ref.watch(deviceIdProvider);
  final signedIn = ref.watch(signedInProvider);
  final os = ref.watch(reminderOsNotifierProvider);
  final engine = ReminderEngine(
    repository: ref.watch(reminderRepositoryProvider),
    os: os,
    deviceId: deviceId,
    onStatesWritten: () => ref.invalidate(reminderDeliveryStatesProvider),
    onRulesWritten: () => ref.invalidate(scheduledReminderRulesProvider),
    onLogWritten: (key) => ref.invalidate(reminderLogsProvider(key)),
  );
  if (deviceId == kUnresolvedDeviceId) return engine;
  if (!signedIn) {
    // Alarms already handed to the OS fire with the app killed; take the
    // signed-out account's back. The next signed-in engine reschedules.
    unawaited(os.schedule(const []));
    return engine;
  }

  ref.listen(scheduledReminderRulesProvider, (_, next) {
    engine.updateInputs(rules: next.valueOrNull);
  }, fireImmediately: true);
  ref.listen(entityRemindersProvider, (_, next) {
    engine.updateInputs(bells: next.valueOrNull);
  }, fireImmediately: true);
  ref.listen(reminderDeliveryStatesProvider, (_, next) {
    engine.updateInputs(states: next.valueOrNull);
  }, fireImmediately: true);
  ref.listen(allTodoTasksProvider, (_, next) {
    engine.updateInputs(tasks: next.valueOrNull);
  }, fireImmediately: true);
  ref.listen(calendarEventsProvider(null), (_, next) {
    engine.updateInputs(events: next.valueOrNull);
  }, fireImmediately: true);
  ref.listen(photoSeriesSnapshotProvider, (_, next) {
    engine.updateInputs(photos: next.valueOrNull);
  }, fireImmediately: true);
  ref.listen(thisDeviceRegistrationProvider, (_, next) {
    // Still loading is not "not removed".
    if (!next.hasValue && !next.hasError) return;
    final registration = next.valueOrNull;
    engine.updateInputs(removed: registration?.deletedAt != null);
  }, fireImmediately: true);
  return engine;
});
