// How smooth the side-question fork's animation is in a real window: plays
// each style worth comparing over every made-up chat, a few times, and
// prints each frame's build and raster time from the engine. Asserts nothing.
//
//   flutter drive --profile -d windows [--dart-define=BLUR=Growing] \
//     --driver=test_driver/integration_test.dart \
//     --target=integration_test/gaia_btw_fork_perf_test.dart
//
// Profile mode, as debug mode's numbers mean little.

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:voyager/features/gaia/companion/gaia_btw_fork_showcase.dart';

const _chats = [
  'Short answer',
  'Code',
  'Long answer',
  'Very long answer',
  'Half-hidden question',
  'Asked mid-chat',
  'Several, with a quote',
  'Long question',
  'Almost empty chat',
];

const _styles = ['Dissolve', 'Soft focus'];
const _runs = 3;

/// The blur to measure, 'Crossfade' or 'Growing'; a launch apiece, as only
/// a launch's first fork builds the GPU programs.
const _blur = String.fromEnvironment('BLUR', defaultValue: 'Crossfade');

/// Milliseconds at [q] of [sorted].
double _at(List<double> sorted, double q) =>
    sorted[((sorted.length - 1) * q).round()];

String _describe(String what, List<ui.FrameTiming> frames, double budget) {
  if (frames.isEmpty) return '[fork] $what: no frames';
  List<double> ms(Duration Function(ui.FrameTiming) of) =>
      frames.map((f) => of(f).inMicroseconds / 1000).toList()..sort();
  final build = ms((f) => f.buildDuration);
  final raster = ms((f) => f.rasterDuration);
  final total = ms((f) => f.totalSpan);
  final over = frames
      .where(
        (f) =>
            f.buildDuration.inMicroseconds / 1000 > budget ||
            f.rasterDuration.inMicroseconds / 1000 > budget,
      )
      .length;
  String row(String name, List<double> s) =>
      '$name avg ${(s.reduce((a, b) => a + b) / s.length).toStringAsFixed(2)}'
      ' p50 ${_at(s, .5).toStringAsFixed(2)} p90 ${_at(s, .9).toStringAsFixed(2)}'
      ' p99 ${_at(s, .99).toStringAsFixed(2)} worst ${s.last.toStringAsFixed(2)}';
  return '[fork] $what: ${frames.length} frames, $over over budget '
      '(${budget.toStringAsFixed(1)} ms)\n'
      '  ${row('build ', build)}\n  ${row('raster', raster)}\n'
      '  ${row('total ', total)}';
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('the fork animation, frame by frame', (tester) async {
    final display = ui.PlatformDispatcher.instance.displays.first;
    final budget = 1000 / display.refreshRate;
    final view = tester.view;
    debugPrint(
      '[fork] $_blur blur, window ${view.physicalSize.width.round()}x'
      '${view.physicalSize.height.round()} physical px at '
      '${view.devicePixelRatio}x, display ${display.refreshRate} Hz',
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: const Scaffold(body: GaiaBtwForkShowcase()),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> tapChip(String label) async {
      final chip = find.widgetWithText(ChoiceChip, label);
      await tester.ensureVisible(chip);
      await tester.pump();
      await tester.tap(chip);
      await tester.pump();
    }

    final frames = <ui.FrameTiming>[];
    void collect(List<ui.FrameTiming> t) => frames.addAll(t);
    final totals = {for (final s in _styles) s: <ui.FrameTiming>[]};
    final report = <String, Object>{};

    // The first fork after launch builds the GPU programs the animation
    // needs, Skia's a blur radius at a time; whichever style played first
    // would pay for both. Reported apart, then left out.
    await tapChip('Long answer');
    for (final style in _styles) {
      frames.clear();
      SchedulerBinding.instance.addTimingsCallback(collect);
      await tapChip(style);
      // Picked before the replay's pause is up, so it's still the first fork.
      if (style == _styles.first) await tapChip(_blur);
      await Future<void>.delayed(const Duration(milliseconds: 3500));
      SchedulerBinding.instance.removeTimingsCallback(collect);
      debugPrint(
        _describe('$style · Long answer, first play', [...frames], budget),
      );
    }

    for (final style in _styles) {
      for (final chat in _chats) {
        await tapChip(chat);
        await Future<void>.delayed(const Duration(milliseconds: 500));
        final all = <ui.FrameTiming>[];
        for (var run = 0; run < _runs; run++) {
          frames.clear();
          SchedulerBinding.instance.addTimingsCallback(collect);
          // Picking a style replays it: the panel, the fork, the motion.
          await tapChip(style);
          await Future<void>.delayed(const Duration(milliseconds: 3500));
          SchedulerBinding.instance.removeTimingsCallback(collect);
          all.addAll(frames);
        }
        totals[style]!.addAll(all);
        debugPrint(_describe('$style · $chat', all, budget));
        report['$style · $chat'] = {
          'frames': all.length,
          'build_ms': [
            for (final f in all) f.buildDuration.inMicroseconds / 1000,
          ],
          'raster_ms': [
            for (final f in all) f.rasterDuration.inMicroseconds / 1000,
          ],
        };
      }
    }
    for (final style in _styles) {
      debugPrint(_describe('$style · every chat', totals[style]!, budget));
    }
    binding.reportData = {'budget_ms': budget, ...report};
  });
}
