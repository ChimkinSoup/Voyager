import 'dart:async';

import 'package:flutter/material.dart';
import 'package:voyager/features/gaia/adapters/gaia_agent_runner.dart';
import 'package:voyager/features/gaia/companion/gaia_controller.dart';

/// "Waiting for more… 12s", counting up from [since], when the last of a
/// streaming text came.
class GaiaWaitingLine extends StatefulWidget {
  const GaiaWaitingLine({super.key, required this.since, this.style});

  final DateTime since;
  final TextStyle? style;

  @override
  State<GaiaWaitingLine> createState() => _GaiaWaitingLineState();
}

class _GaiaWaitingLineState extends State<GaiaWaitingLine> {
  late final Timer _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text(
    'Waiting for more… '
    '${DateTime.now().difference(widget.since).inSeconds}s',
    style: widget.style,
  );
}

/// "Connection lost, retrying in 12s (3/10)", counting down to the attempt,
/// then "retrying now" while it runs.
class GaiaRetryLine extends StatefulWidget {
  const GaiaRetryLine({super.key, required this.retry, this.style});

  final GaiaRetry retry;
  final TextStyle? style;

  @override
  State<GaiaRetryLine> createState() => _GaiaRetryLineState();
}

class _GaiaRetryLineState extends State<GaiaRetryLine> {
  late final Timer _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      setState(() {});
      if (_left == null) _tick.cancel();
    });
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  /// Whole seconds to the attempt, rounded up; null once it's due, or
  /// when that isn't known.
  int? get _left {
    final due = widget.retry.due;
    if (due == null) return null;
    final ms = due.difference(DateTime.now()).inMilliseconds;
    return ms <= 0 ? null : (ms / 1000).ceil();
  }

  @override
  Widget build(BuildContext context) {
    final GaiaRetrying(:attempt, :maxRetries, :status) = widget.retry.retry;
    final left = _left;
    final when = left != null
        ? 'retrying in ${left}s'
        : widget.retry.due == null
        ? 'retrying'
        : 'retrying now';
    return Text(
      '${status == null ? 'Connection lost' : 'API error $status'}, '
      '$when ($attempt/$maxRetries)…',
      style: widget.style,
    );
  }
}
