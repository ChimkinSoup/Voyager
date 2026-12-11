import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:voyager/core/theme/app_fonts.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/features/gaia/companion/gaia_button.dart';
import 'package:voyager/features/gaia/companion/gaia_controls.dart';
import 'package:voyager/features/gaia/companion/gaia_notch.dart';
import 'package:voyager/features/gaia/companion/gaia_style.dart';

/// [text]'s size as a paste's card says it: its lines, or its characters
/// when it's one line.
String gaiaPasteSize(String text) {
  final count = NumberFormat.decimalPattern();
  final lines = '\n'.allMatches(text).length + 1;
  return lines > 1
      ? '${count.format(lines)} lines'
      : '${count.format(text.length)} characters';
}

/// A long paste, in the draft or a sent message, as a card [height] tall
/// beside its images: its token and size. Clicked, it shows the whole of
/// it; [onRemove] adds a close button, as on an image's thumbnail.
class GaiaPasteCard extends StatelessWidget {
  const GaiaPasteCard({
    super.key,
    required this.paste,
    required this.height,
    this.onRemove,
  });

  final GaiaPastePart paste;
  final double height;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final size = gaiaPasteSize(paste.text);
    return SizedBox(
      height: height,
      child: Stack(
        children: [
          Material(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(GaiaRadius.row),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => _preview(context),
              child: Container(
                constraints: const BoxConstraints(maxWidth: 220),
                // Clear of the close button.
                padding: EdgeInsets.fromLTRB(
                  8,
                  8,
                  onRemove == null ? 16 : 28,
                  8,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: height - 16,
                      height: height - 16,
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(GaiaRadius.chip),
                      ),
                      child: Icon(Icons.content_paste, size: 20, color: accent),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            gaiaPasteToken(paste.label),
                            style: theme.textTheme.bodySmall,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            size,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (onRemove case final remove?)
            Positioned(
              right: 2,
              top: 2,
              child: GaiaButton(icon: Icons.close, onPressed: remove, size: 24),
            ),
        ],
      ),
    );
  }

  Future<void> _preview(BuildContext context) => showGaiaDialog<void>(
    context: context,
    builder: (context) => _PastePreview(paste: paste),
  );
}

/// At most this much of a line is one row of [_PastePreview]: a log's
/// megabyte on one line would be one paragraph to lay out.
const _rowChars = 2000;

/// What was pasted, whole, in a dialog most of the window wide: each line a
/// row, built only as it scrolls into view, so even a huge paste opens at
/// once.
class _PastePreview extends StatefulWidget {
  const _PastePreview({required this.paste});

  final GaiaPastePart paste;

  @override
  State<_PastePreview> createState() => _PastePreviewState();
}

class _PastePreviewState extends State<_PastePreview> {
  late final _rows = [
    for (final line in widget.paste.text.split('\n'))
      if (line.length <= _rowChars)
        line
      else
        for (var at = 0; at < line.length; at += _rowChars)
          line.substring(at, min(at + _rowChars, line.length)),
  ];

  var _copied = false;
  Timer? _uncopy;

  @override
  void dispose() {
    _uncopy?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.paste.text));
    if (!mounted) return;
    setState(() => _copied = true);
    _uncopy?.cancel();
    _uncopy = Timer(
      const Duration(seconds: 2),
      () => setState(() => _copied = false),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final window = MediaQuery.sizeOf(context);
    final mono = theme.textTheme.bodySmall?.copyWith(
      fontFamily: AppFonts.monoFamily,
      color: GaiaInk.dim,
      height: 1.5,
    );
    return GaiaDialog(
      maxWidth: 1100,
      insetPadding: const EdgeInsets.all(24),
      content: SizedBox(
        // Most of the window; the dialog's insets and width still cap it.
        width: window.width * 0.9,
        height: window.height * 0.85,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.content_paste,
                    size: 20,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 10),
                  // The buttons at the right edge.
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            gaiaPasteToken(widget.paste.label),
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: GaiaInk.bright,
                              fontWeight: FontWeight.w600,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          gaiaPasteSize(widget.paste.text),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: GaiaInk.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  GaiaButton(
                    tooltip: _copied ? 'Copied' : 'Copy',
                    icon: _copied ? Icons.check : Icons.content_copy,
                    size: 32,
                    onPressed: _copy,
                  ),
                  const SizedBox(width: 4),
                  GaiaButton(
                    tooltip: 'Close',
                    icon: Icons.close,
                    size: 32,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(GaiaRadius.row),
                  ),
                  child: SelectionArea(
                    contextMenuBuilder: gaiaSelectionMenu,
                    child: ListView.builder(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      itemCount: _rows.length,
                      itemBuilder: (context, i) => Text(_rows[i], style: mono),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
