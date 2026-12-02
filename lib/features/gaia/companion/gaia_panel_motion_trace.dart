import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// A diagnostic for things in the settings panel sliding in from an angle
/// when it opens or changes tab, rather than just appearing (seen now and
/// then, cause not found). For about a second after it's called, each frame
/// it notes where every box under [context] sits within its parent, and each
/// text box's scroll, then logs to companion.log, as "[gaia] panel motion",
/// a summary and the ones that slid (moved on three or more frames), with
/// the widgets that built them. Remove once the cause is found.
void traceGaiaPanelMotion(BuildContext context, String why) {
  final view = View.of(context);
  final boxes = <RenderBox, List<(int, Offset)>>{};
  final scrolls = <RenderEditable, List<(int, double)>>{};
  final sizes = <(int, Size)>[];
  Duration? first;
  var last = Duration.zero;
  var longestGap = Duration.zero;
  var frames = 0;

  void note<T>(List<(int, T)> track, T value, bool Function(T, T) same) {
    if (track.isEmpty || !same(track.last.$2, value)) {
      track.add((frames, value));
    }
  }

  void visit(RenderObject node) {
    if (node is RenderBox && node.hasSize) {
      // Within its nearest box, so what moves is the box that moved, not
      // everything under it. The tab switcher's own 1% rise is left out.
      var parent = node.parent;
      while (parent != null && parent is! RenderBox) {
        parent = parent.parent;
      }
      final switcherRise =
          node.parent is RenderFractionalTranslation &&
          (node.parent! as RenderFractionalTranslation).translation.dx == 0 &&
          (node.parent! as RenderFractionalTranslation).translation.dy.abs() <=
              0.011;
      if (parent is RenderBox && !switcherRise) {
        note(
          boxes.putIfAbsent(node, () => []),
          node.localToGlobal(Offset.zero, ancestor: parent),
          (a, b) => (a - b).distance < 0.5,
        );
      }
      if (node is RenderEditable && node.offset.hasPixels) {
        note(
          scrolls.putIfAbsent(node, () => []),
          node.offset.pixels,
          (a, b) => (a - b).abs() < 0.5,
        );
      }
    }
    node.visitChildren(visit);
  }

  String text(RenderObject node) {
    String? found;
    void find(RenderObject child) {
      if (found != null) return;
      if (child is RenderParagraph) {
        found = child.text.toPlainText();
      } else if (child is RenderEditable) {
        found = child.text?.toPlainText();
      } else {
        child.visitChildren(find);
      }
    }

    find(node);
    final words = (found ?? '').replaceAll('\n', ' ');
    return words.length > 30 ? '${words.substring(0, 30)}…' : words;
  }

  String at(Offset o) =>
      '(${o.dx.toStringAsFixed(1)}, ${o.dy.toStringAsFixed(1)})';

  void report() {
    final slid = [
      for (final MapEntry(key: box, value: track) in boxes.entries)
        if (box.attached && track.length >= 3) (box, track),
    ];
    final jumped = boxes.entries
        .where((e) => e.key.attached && e.value.length == 2)
        .length;
    final scrolled = [
      for (final MapEntry(key: box, value: track) in scrolls.entries)
        if (box.attached && track.length >= 2) (box, track),
    ];
    final ms = (last - (first ?? last)).inMilliseconds;
    debugPrint(
      '[gaia] panel motion ($why): $frames frames in ${ms}ms, longest gap '
      '${longestGap.inMilliseconds}ms, view '
      '${sizes.map((s) => '${s.$2.width.round()}x${s.$2.height.round()}'
          '@f${s.$1}').join(' → ')}, ${slid.length} slid, $jumped jumped, '
      '${scrolled.length} text boxes scrolled',
    );
    for (final (box, track) in slid.take(12)) {
      debugPrint(
        '[gaia] panel motion slid: ${box.runtimeType} "${text(box)}" '
        '${track.map((p) => '${at(p.$2)}@f${p.$1}').join(' ')}; built by '
        '${box.debugCreator.toString().split('\n').first}',
      );
    }
    if (slid.length > 12) {
      debugPrint('[gaia] panel motion slid: and ${slid.length - 12} more');
    }
    for (final (box, track) in scrolled.take(6)) {
      debugPrint(
        '[gaia] panel motion text scrolled: "${text(box)}" '
        '${track.map((p) => '${p.$2.toStringAsFixed(1)}@f${p.$1}').join(' ')}'
        '; built by ${box.debugCreator.toString().split('\n').first}',
      );
    }
  }

  void sample(Duration stamp) {
    if (!context.mounted) return;
    first ??= stamp;
    if (stamp - last > longestGap && frames > 0) longestGap = stamp - last;
    last = stamp;
    note(sizes, view.physicalSize, (a, b) => a == b);
    try {
      context.findRenderObject()?.visitChildren(visit);
    } catch (error) {
      // A diagnostic: never the panel's undoing.
      debugPrint('[gaia] panel motion sample failed: $error');
      return;
    }
    frames++;
    if (stamp - first! >= const Duration(seconds: 1)) return report();
    SchedulerBinding.instance
      ..addPostFrameCallback(sample)
      ..scheduleFrame();
  }

  SchedulerBinding.instance.addPostFrameCallback(sample);
}
