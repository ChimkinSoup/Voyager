import 'package:flutter/material.dart';
import 'package:voyager/features/gaia/companion/gaia_aurora_edge.dart';
import 'package:voyager/features/gaia/companion/gaia_style.dart';
import 'package:voyager/features/gaia/companion/gaia_text_field.dart';

/// The composer's box: what the draft carries over its text, in one fill and
/// one edge (GAIA_HLD.md §9.3). What vanishes in it is cut off only at the
/// box's own edge.
class GaiaComposerBox extends StatelessWidget {
  const GaiaComposerBox({
    super.key,
    required this.focusNode,
    required this.draft,
    required this.field,
  });

  /// [field]'s.
  final FocusNode focusNode;

  /// The draft's attachments and context, top first; each empty without any.
  final List<Widget> draft;

  /// The text, in a [GaiaTextField] without its own edge.
  final Widget field;

  @override
  Widget build(BuildContext context) => Padding(
    // Room its glow spreads into.
    padding: const EdgeInsets.all(2),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: gaiaFieldFill,
        borderRadius: BorderRadius.circular(GaiaRadius.row),
      ),
      child: GaiaAuroraEdge(
        focusNode: focusNode,
        // So the aurora's frames don't paint the thumbnails and text again,
        // nor a thumbnail's spinner the aurora.
        child: RepaintBoundary(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(GaiaRadius.row),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Many of them scroll, in what the text leaves.
                Flexible(
                  // Part of the field: a click here keeps the focus, or gives
                  // it to the text.
                  child: TextFieldTapRegion(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: focusNode.requestFocus,
                      child: ConstrainedBox(
                        // Room for the chat.
                        constraints: BoxConstraints(
                          maxHeight: MediaQuery.sizeOf(context).height / 2,
                        ),
                        child: SingleChildScrollView(
                          primary: false,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: draft,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                field,
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// A row of the draft in a [GaiaComposerBox], wrapping: its attachments, or
/// its context's chips. Nothing without any.
class GaiaDraftRow extends StatelessWidget {
  const GaiaDraftRow({
    super.key,
    required this.spacing,
    required this.children,
  });

  final double spacing;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => children.isEmpty
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 0),
          child: Wrap(
            spacing: spacing,
            runSpacing: spacing,
            children: children,
          ),
        );
}
