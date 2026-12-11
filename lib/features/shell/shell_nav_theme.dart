import 'package:flutter/material.dart';
import 'package:voyager/core/motion/motion.dart';
import 'package:voyager/core/theme/voyager_list_item_surface.dart';
import 'package:voyager/features/shell/shell_page_transition.dart';

/// Shared visual tokens for the two shell navigations.
///
/// The desktop rail and the phone bottom bar are separate compositions on
/// purpose, but they are the same control wearing different proportions: an
/// 18px-radius highlight, a hairline accent border when selected, icon over
/// label. These live here so the two cannot drift apart.

/// Both navigations use a 68x56 item box, so a destination looks identical
/// whether it sits in the rail or the bottom bar.
const double shellNavItemWidth = 68.0;
const double shellNavItemHeight = 56.0;

/// The phone shell's status strip (clock, weather, inbox bell) under the
/// system status bar. Shorter than a 48 touch row: the page below it is
/// where the room is needed, and its icons are only glanced at.
const double shellCompactStripHeight = 40.0;

/// The resting fill behind a selected destination: the card tone pulled a
/// third of the way back toward the scaffold, then held just short of opaque
/// so the paper grain still reads through it. The alpha is shared with dark
/// sidebar rows, so the rail and the lists agree on how much grid shows.
Color shellNavSelectedFill(ThemeData theme) => Color.lerp(
  theme.colorScheme.surface,
  theme.scaffoldBackgroundColor,
  0.35,
)!.withValues(alpha: VoyagerListItemSurface.solidAlpha);

/// Pointer-hover fill. Never appears on touch, where there is no hover state
/// to enter — the selected fill is what marks position there.
Color shellNavHoverFill(ThemeData theme) =>
    theme.colorScheme.onSurface.withValues(alpha: 0.10);

/// How long the selected-destination treatment — fill, accent border, accent
/// icon and label — takes to settle: the same clock as the branch switch the
/// tap triggers, so the indicator and the page arrive together. Shortens under
/// reduced motion exactly as the branch switch does, so the two stay paired.
Duration shellNavSelectionDuration(BuildContext context) =>
    VoyagerMotion.reduced(context)
    ? VoyagerMotion.crossfade
    : kShellBranchSwitchDuration;

/// Pointer-hover feedback stays fast whatever the selection does — hover is
/// about pointer latency, not about a section arriving.
const Duration shellNavHoverDuration = Duration(milliseconds: 100);
