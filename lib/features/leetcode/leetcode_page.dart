import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:voyager/core/layout/window_size_class.dart';
import 'package:voyager/core/motion/motion.dart';
import 'package:voyager/core/widgets/glass_button.dart';
import 'package:voyager/features/leetcode/leetcode_actions.dart';
import 'package:voyager/features/leetcode/leetcode_cheat_entry.dart';
import 'package:voyager/features/leetcode/leetcode_dashboard.dart';
import 'package:voyager/features/leetcode/leetcode_review_deck.dart';

enum _LeetCodeViewMode { dashboard, reviewDeck }

final _leetCodeViewModeProvider = StateProvider<_LeetCodeViewMode>(
  (_) => _LeetCodeViewMode.dashboard,
);

class LeetCodePage extends ConsumerWidget {
  const LeetCodePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(_leetCodeViewModeProvider);
    // A phone has no room for the segment icons or the cheat sheet's label
    // (BUG-390).
    final compact = context.isCompactWidth;

    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: GlassButton(
        tooltip: 'Track a problem',
        label: 'Track',
        icon: const Icon(PhosphorIconsRegular.plus),
        // Floats over the deck: Light's nearly clear wafer let a tile's text
        // run through "Track" (BUG-153).
        backdrop: Theme.of(context).scaffoldBackgroundColor,
        onPressed: () => startLeetCodeTrackFlow(context, ref),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Row(
                children: [
                  // Shrinks rather than pushing the cheat-sheet button off
                  // the row at a large font (BUG-683).
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: SegmentedButton<_LeetCodeViewMode>(
                          showSelectedIcon: false,
                          style: SegmentedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            visualDensity: VisualDensity.compact,
                          ),
                          segments: [
                            ButtonSegment(
                              value: _LeetCodeViewMode.dashboard,
                              icon: compact
                                  ? null
                                  : const Icon(
                                      PhosphorIconsRegular.gridFour,
                                      size: 15,
                                    ),
                              label: const Text('Dashboard'),
                            ),
                            ButtonSegment(
                              value: _LeetCodeViewMode.reviewDeck,
                              icon: compact
                                  ? null
                                  : const Icon(
                                      PhosphorIconsRegular.cards,
                                      size: 15,
                                    ),
                              label: const Text('Review Deck'),
                            ),
                          ],
                          selected: {mode},
                          onSelectionChanged: (set) {
                            if (set.isNotEmpty) {
                              ref
                                      .read(_leetCodeViewModeProvider.notifier)
                                      .state =
                                  set.first;
                            }
                          },
                        ),
                      ),
                    ),
                  ),
                  // Right-aligned opposite the segmented control, and nowhere
                  // near the Track FAB in the bottom-right corner.
                  if (compact)
                    const LeetCodeCheatSheetIconButton()
                  else
                    const LeetCodeCheatSheetButton(dense: true),
                ],
              ),
            ),
            Expanded(
              // Glass-safe: arrive stays opaque so review-deck BackdropFilter
              // glass keeps sampling the real backdrop; depart fades + recedes.
              child: VoyagerCrossfadeIndex(
                index: mode.index,
                fadeIncoming: false,
                children: const [LeetCodeDashboard(), LeetCodeReviewDeck()],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
