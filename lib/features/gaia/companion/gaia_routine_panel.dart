import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/features/gaia/companion/gaia_button.dart';
import 'package:voyager/features/gaia/companion/gaia_controller.dart';
import 'package:voyager/features/gaia/companion/gaia_controls.dart';
import 'package:voyager/features/gaia/companion/gaia_orb_materials.dart';
import 'package:voyager/features/gaia/companion/gaia_routines.dart';
import 'package:voyager/features/gaia/companion/gaia_scroll_fade.dart';
import 'package:voyager/features/gaia/companion/gaia_settings_panel.dart';
import 'package:voyager/features/gaia/companion/gaia_style.dart';
import 'package:voyager/features/gaia/companion/settings/gaia_routines_tab.dart';

/// A routine run's side panel (GAIA_ROUTINES_HLD.md §11.1): the Gaia window
/// docked to the screen's right edge, on top, out of capture. The run, what
/// it's on, what's next, and its parked items with a note and Retry.
class GaiaRoutinePanel extends StatelessWidget {
  const GaiaRoutinePanel({super.key, required this.controller});

  final GaiaController controller;

  @override
  Widget build(BuildContext context) {
    final runner = controller.routineRunner;
    final launched = controller.routineLaunch?.runId;
    final run =
        runner.run ??
        controller.routineRuns.firstWhereOrNull((r) => r.id == launched);
    final routine =
        runner.routine ??
        controller.routines.firstWhereOrNull((r) => r.id == run?.routineId);
    final waiting = runner.waitingOnYou;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The header takes the screen edge's colour while a handoff waits.
        AnimatedContainer(
          duration: GaiaMotion.move,
          color: waiting == null
              ? GaiaInk.hover
              : const Color(
                  0xFF000000 | kGaiaHandoffColor,
                ).withValues(alpha: 0.28),
          padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
          child: Row(
            children: [
              Icon(Icons.repeat, size: 16, color: GaiaInk.muted),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  [
                    routine?.name ?? 'Routine',
                    if (run != null) _modeName(run.mode),
                  ].join(' · '),
                  overflow: TextOverflow.ellipsis,
                  style: GaiaType.row.copyWith(color: GaiaInk.bright),
                ),
              ),
              GaiaButton(
                tooltip: 'Close the panel',
                icon: Icons.close,
                size: 24,
                iconSize: 16,
                onPressed: controller.closeRoutinePanel,
              ),
            ],
          ),
        ),
        Expanded(
          child: run == null
              ? Center(
                  child: Text(
                    'No run.',
                    style: GaiaType.label.copyWith(color: GaiaInk.faint),
                  ),
                )
              : GaiaScrollFade(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
                    children: _body(run, routine, waiting),
                  ),
                ),
        ),
      ],
    );
  }

  List<Widget> _body(
    GaiaRoutineRun run,
    GaiaRoutine? routine,
    String? waiting,
  ) {
    final runner = controller.routineRunner;
    final live = runner.run?.id == run.id;
    final done = run.items.where((item) => !_open(item.status)).length;
    final total = run.items.length;
    final cap = run.tokenCap ?? routine?.tokenCap;
    final elapsed = (run.endedAt ?? DateTime.now().toUtc()).difference(
      run.startedAt,
    );
    final now = run.items.firstWhereOrNull(
      (item) => item.status == GaiaRunItemStatus.running,
    );
    final posting = runner.gate?.posting;
    final next = run.items
        .where((item) => item.status == GaiaRunItemStatus.waiting)
        .take(3);
    // The item a handoff waits on is the "Your turn" card's (BUG-469).
    final parked = run.items.where(
      (item) => gaiaItemParked(item) && !runner.waitsOnYou(item),
    );
    TextStyle style(Color color) => GaiaType.label.copyWith(color: color);
    return [
      Text(
        '$done of $total · ${gaiaRunStateLabel(run)} · '
        '${elapsed.inMinutes} min',
        style: style(GaiaInk.dim),
      ),
      const SizedBox(height: 6),
      GaiaProgressBar(value: total == 0 ? 0 : done / total),
      const SizedBox(height: 8),
      Text(
        '${gaiaCompactTokens(run.usage.counted)}'
        '${cap == null ? '' : ' of ${gaiaCompactTokens(cap)}'} tokens',
        style: style(GaiaInk.faint),
      ),
      Text(gaiaRunCounts(run), style: style(GaiaInk.faint)),
      if (waiting != null) ...[
        const SizedBox(height: 12),
        _Handoff(controller: controller, reason: waiting),
      ],
      if (now != null) ...[
        const SizedBox(height: 12),
        const Text('Now', style: GaiaType.heading),
        const SizedBox(height: 4),
        Text(now.label, style: style(GaiaInk.dim)),
        if (posting != null)
          Text(
            [
              '${posting['location'] ?? ''}',
              'fit: ${posting['fit']}',
            ].where((part) => part.trim().isNotEmpty).join(' · '),
            style: style(GaiaInk.faint),
          ),
      ],
      if (next.isNotEmpty) ...[
        const SizedBox(height: 12),
        const Text('Next', style: GaiaType.heading),
        const SizedBox(height: 4),
        for (final item in next)
          Text(
            item.label,
            overflow: TextOverflow.ellipsis,
            style: style(GaiaInk.faint),
          ),
      ],
      if (parked.isNotEmpty) ...[
        const SizedBox(height: 12),
        const Text('Parked', style: GaiaType.heading),
        for (final item in parked)
          GaiaParkedItem(
            key: ValueKey('${item.url} ${item.chatId}'),
            controller: controller,
            run: run,
            item: item,
          ),
      ],
      if (live) ...[
        const SizedBox(height: 14),
        GaiaRunControls(controller: controller, run: run),
      ],
    ];
  }

  static bool _open(GaiaRunItemStatus status) =>
      status == GaiaRunItemStatus.waiting ||
      status == GaiaRunItemStatus.running;

  static String _modeName(GaiaRunMode mode) => switch (mode) {
    GaiaRunMode.unattended => 'Unattended',
    GaiaRunMode.attended => 'Attended',
  };
}

/// An attended run waiting on the user (§9.3): why, and Resume with notes
/// for Gaia. An item's `ask_user` is answered in its chat instead.
class _Handoff extends StatefulWidget {
  const _Handoff({required this.controller, required this.reason});

  final GaiaController controller;
  final String reason;

  @override
  State<_Handoff> createState() => _HandoffState();
}

class _HandoffState extends State<_Handoff> {
  final _notes = TextEditingController();
  var _toBank = true;

  @override
  void initState() {
    super.initState();
    _notes.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final runner = widget.controller.routineRunner;
    final asking = runner.handoff == null ? runner.itemChat : null;
    const color = Color(0xFF000000 | kGaiaHandoffColor);
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(GaiaRadius.row),
        border: Border.all(color: color.withValues(alpha: 0.7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Your turn', style: GaiaType.row.copyWith(color: color)),
          const SizedBox(height: 4),
          Text(
            widget.reason.isEmpty ? 'Gaia needs you.' : widget.reason,
            style: GaiaType.label.copyWith(color: GaiaInk.dim),
          ),
          const SizedBox(height: 8),
          if (asking != null)
            Align(
              alignment: Alignment.centerRight,
              child: GaiaButton(
                label: 'Answer in chat',
                icon: Icons.chat_bubble_outline,
                size: 30,
                padding: 12,
                onPressed: () => widget.controller.openRoutineItemChat(asking),
              ),
            )
          else ...[
            GaiaPanelField(
              controller: _notes,
              hintText: 'Notes for Gaia (optional)',
              minLines: 1,
              maxLines: 4,
            ),
            const SizedBox(height: 8),
            // A note can go to the answer bank, as on a parked item's row
            // (BUG-511). Wrapped for a narrow panel (BUG-499).
            Wrap(
              alignment: _notes.text.trim().isEmpty
                  ? WrapAlignment.end
                  : WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              runSpacing: 4,
              children: [
                if (_notes.text.trim().isNotEmpty)
                  GaiaTick(
                    label: 'Save to answer bank',
                    value: _toBank,
                    onChanged: (on) => setState(() => _toBank = on),
                  ),
                GaiaButton(
                  label: 'Resume',
                  icon: Icons.play_arrow,
                  size: 30,
                  padding: 12,
                  onPressed: () => widget.controller.resumeRoutine(
                    notes: _notes.text,
                    toBank: _toBank,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// A parked item (§10.2): its reason, a note that also goes to the answer
/// bank when ticked, and Retry. Saving a note queues it too.
class GaiaParkedItem extends StatefulWidget {
  const GaiaParkedItem({
    super.key,
    required this.controller,
    required this.run,
    required this.item,
  });

  final GaiaController controller;
  final GaiaRoutineRun run;
  final GaiaRunItem item;

  @override
  State<GaiaParkedItem> createState() => _GaiaParkedItemState();
}

class _GaiaParkedItemState extends State<GaiaParkedItem> {
  final _note = TextEditingController();
  var _toBank = true;
  var _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _note.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _submittedByYou() async {
    setState(() => _busy = true);
    final error = await widget.controller.markRoutineSubmitted(
      widget.run,
      widget.item,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  Future<void> _retry({required bool withNote}) async {
    setState(() => _busy = true);
    final controller = widget.controller;
    final error = withNote
        ? await controller.noteRoutineItem(
            widget.run,
            widget.item,
            _note.text,
            toBank: _toBank,
          )
        : await controller.retryRoutineItem(widget.run, widget.item);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final chatId = item.chatId;
    final hasNote = _note.text.trim().isNotEmpty;
    // Each its own tile, so one item's note and buttons don't run into
    // the next's.
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: GaiaInk.hover,
        borderRadius: BorderRadius.circular(GaiaRadius.row),
        border: Border.all(color: GaiaInk.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: chatId == null
                ? null
                : () => widget.controller.openRoutineItemChat(chatId),
            child: Text(
              '${_statusName(item.status)}: ${item.label}',
              overflow: TextOverflow.ellipsis,
              style: GaiaType.label.copyWith(color: GaiaInk.dim),
            ),
          ),
          if ((item.reason ?? '').isNotEmpty)
            Text(
              item.reason!,
              style: GaiaType.label.copyWith(color: GaiaInk.faint),
            ),
          const SizedBox(height: 6),
          GaiaPanelField(
            controller: _note,
            hintText: 'Note: answer what it asked',
            minLines: 1,
            maxLines: 4,
          ),
          const SizedBox(height: 6),
          // Wrapped, so a narrow panel puts the buttons under the box
          // rather than overflowing (BUG-499). The answer bank tick shows
          // once there's a note to save, as on the "Your turn" card.
          Wrap(
            alignment: hasNote ? WrapAlignment.spaceBetween : WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            runSpacing: 4,
            children: [
              if (hasNote)
                GaiaTick(
                  label: 'Save to answer bank',
                  value: _toBank,
                  onChanged: (on) => setState(() => _toBank = on),
                ),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  // One sent by hand files its tracker entry (§13.1).
                  if (item.status == GaiaRunItemStatus.ready && !hasNote)
                    GaiaButton(
                      label: 'I submitted it',
                      icon: Icons.check,
                      size: 28,
                      padding: 10,
                      tooltip: 'Adds it to the Jobs tracker',
                      onPressed: _busy ? null : _submittedByYou,
                    ),
                  GaiaButton(
                    label: hasNote ? 'Save' : 'Retry',
                    icon: Icons.replay,
                    size: 28,
                    padding: 10,
                    onPressed: _busy ? null : () => _retry(withNote: hasNote),
                  ),
                ],
              ),
            ],
          ),
          if (_error case final error?)
            Text(error, style: GaiaType.label.copyWith(color: kGaiaStatusRose)),
        ],
      ),
    );
  }

  static String _statusName(GaiaRunItemStatus status) => switch (status) {
    GaiaRunItemStatus.ready => 'Ready',
    GaiaRunItemStatus.failed => 'Failed',
    _ => 'Needs you',
  };
}

/// **Answer these** for [run] (§10.1), on its card and its row in the
/// Routines tab: a chat in its routine's project that asks the questions
/// its items met.
class GaiaAnswerThese extends StatefulWidget {
  const GaiaAnswerThese({
    super.key,
    required this.controller,
    required this.run,
  });

  final GaiaController controller;
  final GaiaRoutineRun run;

  @override
  State<GaiaAnswerThese> createState() => _GaiaAnswerTheseState();
}

class _GaiaAnswerTheseState extends State<GaiaAnswerThese> {
  var _busy = false;
  String? _error;

  Future<void> _answer() async {
    setState(() => _busy = true);
    final error = await widget.controller.answerRoutineQuestions(widget.run);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final count = gaiaRunQuestions(widget.run).length;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        GaiaButton(
          label: _busy ? 'Checking the answer bank…' : 'Answer these ($count)',
          icon: Icons.question_answer_outlined,
          size: 28,
          padding: 10,
          tooltip: 'Questions the materials didn\'t answer, for answers.md',
          onPressed: _busy ? null : _answer,
        ),
        if (_error case final error?) ...[
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              error,
              style: GaiaType.label.copyWith(color: GaiaInk.faint),
            ),
          ),
        ],
      ],
    );
  }
}

/// A live run's Pause, Resume and End (§8.7), on its card and the panel.
class GaiaRunControls extends StatelessWidget {
  const GaiaRunControls({
    super.key,
    required this.controller,
    required this.run,
  });

  final GaiaController controller;
  final GaiaRoutineRun run;

  @override
  Widget build(BuildContext context) {
    final runner = controller.routineRunner;
    final next = run.items.firstWhereOrNull(
      (item) => item.status == GaiaRunItemStatus.waiting,
    );
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      alignment: WrapAlignment.end,
      children: [
        if (run.state == GaiaRunState.running)
          GaiaButton(
            label: 'Pause',
            icon: Icons.pause,
            size: 30,
            padding: 12,
            onPressed: runner.pause,
          ),
        if (run.state == GaiaRunState.paused && run.stopReason == 'token cap')
          GaiaButton(
            label: 'Raise cap and resume',
            icon: Icons.play_arrow,
            size: 30,
            padding: 12,
            onPressed: () => controller.resumeRoutine(
              tokenCap: run.usage.counted + (runner.routine?.tokenCap ?? 0),
            ),
          )
        else if (run.state == GaiaRunState.paused)
          // It starts the next waiting item, not a parked one (BUG-475).
          GaiaButton(
            label: next == null ? 'Resume run' : 'Resume: next item',
            icon: Icons.play_arrow,
            size: 30,
            padding: 12,
            tooltip: next == null
                ? null
                : 'Runs ${next.label} next. A parked item stays parked: '
                      'its Retry runs it next.',
            onPressed: controller.resumeRoutine,
          ),
        GaiaButton(
          label: 'End run',
          icon: Icons.stop,
          size: 30,
          padding: 12,
          onPressed: runner.end,
        ),
      ],
    );
  }
}

/// A Gaia checkbox with its [label] beside it, which flips it too.
class GaiaTick extends StatelessWidget {
  const GaiaTick({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: () => onChanged(!value),
    child: MouseRegion(
      cursor: SystemMouseCursors.click,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            GaiaCheckbox(value: value, onChanged: onChanged),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: GaiaType.label.copyWith(
                  color: value ? GaiaInk.muted : GaiaInk.faint,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
