import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/constants/leetcode_constants.dart';
import 'package:voyager/core/constants/neetcode150.dart';
import 'package:voyager/core/layout/window_size_class.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/core/widgets/voyager_scroll_view.dart';
import 'package:voyager/domain/models/enums.dart';
import 'package:voyager/domain/models/leetcode_api_models.dart';
import 'package:voyager/features/finance/geometric_progress_ring.dart';

/// The Dashboard's top section: a main "total solved" ring plus one ring per
/// difficulty tier, each filled against that tier's total available problems.
/// Optionally appends a smaller NeetCode 150 ring when enabled in settings.
class LeetCodeProgressRings extends ConsumerWidget {
  const LeetCodeProgressRings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final problemsAsync = ref.watch(leetcodeProblemsProvider.settled);
    final countsAsync = ref.watch(leetcodeQuestionCountsProvider.settled);
    final showNeetCode =
        ref.watch(settingsProvider.settled).valueOrNull?.showNeetCode150 ??
        true;

    final problems = problemsAsync.valueOrNull ?? const [];
    final counts = countsAsync.valueOrNull;

    final solvedByDifficulty = <LeetCodeDifficulty, int>{
      for (final d in LeetCodeDifficulty.values) d: 0,
    };
    for (final p in problems) {
      solvedByDifficulty[p.difficulty] =
          (solvedByDifficulty[p.difficulty] ?? 0) + 1;
    }
    final totalSolved = problems.length;
    final neetSolved = countNeetCode150Matches(problems.map((p) => p.title));
    // Smaller on a phone, where at full size Hard was off the screen: the
    // total and the three tiers fit its width, and NeetCode scrolls in.
    final compact = context.isCompactWidth;
    final gap = SizedBox(width: compact ? 8 : 16);

    return VoyagerScrollView(
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 16),
      child: Row(
        children: [
          _RingTile(
            size: compact ? 104 : 132,
            progress: counts == null || counts.total == 0
                ? 0
                : totalSolved / counts.total,
            color: accent,
            gradientColors: [accent.withValues(alpha: 0.55), accent],
            label: counts == null
                ? '$totalSolved solved'
                : '$totalSolved / ${counts.total}',
            onTap: () => launchUrl(Uri.parse(kLeetCodeProblemsetUrl)),
            tooltip: 'Open LeetCode problemset',
          ),
          gap,
          for (final d in LeetCodeDifficulty.values) ...[
            _RingTile(
              size: compact ? 76 : 96,
              progress: _progressFor(d, counts, solvedByDifficulty[d] ?? 0),
              color: colorForLeetCodeDifficulty(d),
              label:
                  '${solvedByDifficulty[d] ?? 0}${counts == null ? '' : '/${_totalFor(d, counts)}'}',
              caption: labelForLeetCodeDifficulty(d),
            ),
            gap,
          ],
          if (showNeetCode)
            _RingTile(
              size: compact ? 64 : 72,
              progress: neetSolved / kNeetCode150Count,
              color: accent,
              gradientColors: [accent.withValues(alpha: 0.55), accent],
              label: '$neetSolved / $kNeetCode150Count',
              caption: 'NeetCode',
              onTap: () => launchUrl(Uri.parse(kNeetCodeRoadmapUrl)),
              tooltip: 'Open NeetCode roadmap',
            ),
        ],
      ),
    );
  }

  double _progressFor(
    LeetCodeDifficulty d,
    LeetCodeQuestionCounts? counts,
    int solved,
  ) {
    final total = counts == null ? 0 : _totalFor(d, counts);
    if (total == 0) return 0;
    return solved / total;
  }

  int _totalFor(LeetCodeDifficulty d, LeetCodeQuestionCounts counts) =>
      switch (d) {
        LeetCodeDifficulty.easy => counts.easy,
        LeetCodeDifficulty.medium => counts.medium,
        LeetCodeDifficulty.hard => counts.hard,
      };
}

class _RingTile extends StatelessWidget {
  const _RingTile({
    required this.size,
    required this.progress,
    required this.color,
    required this.label,
    this.gradientColors,
    this.caption,
    this.onTap,
    this.tooltip,
  });

  final double size;
  final double progress;
  final Color color;
  final String label;
  final List<Color>? gradientColors;
  final String? caption;
  final VoidCallback? onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget ring = GeometricProgressRing(
      progress: progress,
      color: color,
      gradientColors: gradientColors,
      size: size,
      strokeWidth: size >= 120 ? 10 : (size >= 90 ? 8 : 6),
      child: Text(
        label,
        textAlign: TextAlign.center,
        style:
            (size >= 120
                    ? theme.textTheme.titleMedium
                    : size >= 90
                    ? theme.textTheme.titleSmall
                    : theme.textTheme.labelMedium)
                ?.copyWith(fontWeight: FontWeight.w600),
      ),
    );

    if (onTap != null) {
      ring = MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onTap,
          behavior: HitTestBehavior.opaque,
          child: ring,
        ),
      );
      if (tooltip != null) {
        ring = Tooltip(message: tooltip!, child: ring);
      }
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ring,
        if (caption != null) ...[
          const SizedBox(height: 6),
          Text(
            caption!,
            // Light darkens a pale ring colour (Medium, the accent) to read
            // on cream (BUG-153); the ring itself keeps it.
            style: theme.textTheme.labelMedium?.copyWith(
              color: themedLabelInk(theme, color),
            ),
          ),
        ],
      ],
    );
  }
}
