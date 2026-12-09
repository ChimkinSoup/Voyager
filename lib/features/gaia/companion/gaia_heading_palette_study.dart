import 'package:flutter/material.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/features/gaia/companion/gaia_button.dart';
import 'package:voyager/features/gaia/companion/gaia_style.dart';

/// The debug menu's look at candidate h3 to h6 colours for Gaia's replies,
/// side by side: each palette as a short note on Gaia's dark surface and on
/// the light theme, sized and weighted as GaiaMarkdown's headings are.
class GaiaHeadingPaletteStudy extends StatelessWidget {
  const GaiaHeadingPaletteStudy({super.key});

  /// Each palette's h3 to h6, on dark then on light.
  static const _palettes = [
    (
      name: 'Aurora jumps',
      note:
          'Periwinkle, green, violet, cyan. Distinct, but no order to follow.',
      dark: [0xFFA5B9E9, 0xFF87C9AE, 0xFFBAA6DD, 0xFF7EB8C8],
      light: [0xFF314981, 0xFF28624A, 0xFF62498D, 0xFF255F6F],
    ),
    (
      name: 'Current: aurora drift',
      note: 'Periwinkle through sky and teal to aurora green, a step a level.',
      dark: [0xFFB0B7EB, 0xFF87C2DF, 0xFF64CBBA, 0xFF75CC8F],
      light: [0xFF3C4BAA, 0xFF205A77, 0xFF185E52, 0xFF205F33],
    ),
    (
      name: 'Aurora drift, stepped',
      note: 'Aurora drift, a little dimmer a step a level from h3.',
      dark: [0xFFBDC3EE, 0xFF85C0DE, 0xFF40BFA9, 0xFF43B465],
      light: [0xFF344195, 0xFF1F5874, 0xFF196659, 0xFF26713C],
    ),
    (
      name: 'Dusk drift',
      note: 'Periwinkle through violet and mauve to orchid, the other way.',
      dark: [0xFFA6B7E7, 0xFFB3ACE2, 0xFFC6ADDC, 0xFFD4ABD4],
      light: [0xFF314581, 0xFF4A3F8D, 0xFF684587, 0xFF7C467C],
    ),
    (
      name: 'Aurora greens',
      note: 'All green: teal to sage, as the main curtain shifts.',
      dark: [0xFF94D1CF, 0xFF8DCEBA, 0xFF8BC6A4, 0xFF90C196],
      light: [0xFF1D6360, 0xFF22624F, 0xFF2B6444, 0xFF36633C],
    ),
    (
      name: 'Fade',
      note: 'One periwinkle losing its colour, so each level recedes.',
      dark: [0xFFACBFEC, 0xFF9BB3D4, 0xFF93AABD, 0xFF92A2AA],
      light: [0xFF2C447D, 0xFF405B82, 0xFF566D81, 0xFF67777E],
    ),
    (
      name: 'Drift and fade',
      note: 'Aurora drift, and quieter at each level.',
      dark: [0xFFAEBDEA, 0xFF9CC4D8, 0xFF92C9C5, 0xFF8BBBA3],
      light: [0xFF2E417A, 0xFF2D5E76, 0xFF2F6A65, 0xFF3B6852],
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final lightTheme = VoyagerTheme.light(accent: theme.colorScheme.primary);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final palette in _palettes)
          Padding(
            padding: const EdgeInsets.only(bottom: 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  palette.name,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: GaiaInk.bright,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(palette.note, style: muted),
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _Note(
                        surface: gaiaSurface(theme.colorScheme.primary),
                        text: theme.colorScheme.onSurface,
                        gold: const Color(0xFFE0B860),
                        hues: palette.dark,
                        base: theme.textTheme.bodyMedium!,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _Note(
                        surface: lightTheme.colorScheme.surface,
                        text: lightTheme.colorScheme.onSurface,
                        gold: const Color(0xFF8A5F00),
                        hues: palette.light,
                        base: lightTheme.textTheme.bodyMedium!,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// A short note in one palette: every heading level, each over a line of
/// body text, as a reply in the note syntax reads.
class _Note extends StatelessWidget {
  const _Note({
    required this.surface,
    required this.text,
    required this.gold,
    required this.hues,
    required this.base,
  });

  final Color surface, text, gold;
  final List<int> hues;
  final TextStyle base;

  @override
  Widget build(BuildContext context) {
    final body = base.copyWith(color: text);
    Widget heading(String title, double scale, Color color) => Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text(
        title,
        style: body.copyWith(
          fontSize: (body.fontSize ?? 14) * scale,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
    Widget line(String words) => Text(words, style: body);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(GaiaRadius.panel),
        border: Border.all(color: GaiaInk.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // GaiaMarkdown's _headingScale.
          heading('Heading 1: Trip notes', 1.4, gold),
          line('Kyoto, three days in April.'),
          heading('Heading 2: Day one', 1.25, text),
          line('Arrive at noon, check in.'),
          heading('Heading 3: Morning', 1.12, Color(hues[0])),
          line('Fushimi Inari before the crowds.'),
          heading('Heading 4: Getting there', 1, Color(hues[1])),
          line('JR Nara line, two stops.'),
          heading('Heading 5: Tickets', 1, Color(hues[2])),
          line('IC card, topped up.'),
          heading('Heading 6: Change', 1, Color(hues[3])),
          line('Coins for the shrine.'),
          heading('Heading 4: Lunch', 1, Color(hues[1])),
          line('Somewhere near the station.'),
        ],
      ),
    );
  }
}
