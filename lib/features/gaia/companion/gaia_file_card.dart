import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/features/gaia/companion/gaia_button.dart';
import 'package:voyager/features/gaia/companion/gaia_style.dart';

/// [file]'s type, as its card shows it: "Folder", "PDF", or "File" without
/// an extension.
String gaiaFileType(GaiaFilePart file) {
  final extension = p.extension(file.path);
  return file.folder
      ? 'Folder'
      : extension.isEmpty
      ? 'File'
      : extension.substring(1).toUpperCase();
}

/// An attached file or folder (§9.3) as a card [height] tall, beside the
/// images: its name and type, its whole path on hover. [onRemove] adds a
/// close button, as on an image's thumbnail.
class GaiaFileCard extends StatelessWidget {
  const GaiaFileCard({
    super.key,
    required this.file,
    required this.height,
    this.onRemove,
  });

  final GaiaFilePart file;
  final double height;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final extension = p.extension(file.path).toLowerCase();
    final type = gaiaFileType(file);
    final icon = file.folder
        ? Icons.folder_outlined
        : extension == '.pdf'
        ? Icons.picture_as_pdf_outlined
        : Icons.description_outlined;
    return Tooltip(
      message: file.path,
      child: SizedBox(
        height: height,
        child: Stack(
          children: [
            Container(
              constraints: const BoxConstraints(maxWidth: 220),
              // Clear of the close button.
              padding: EdgeInsets.fromLTRB(8, 8, onRemove == null ? 16 : 28, 8),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(GaiaRadius.row),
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
                    child: Icon(icon, size: 20, color: accent),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          p.basename(file.path),
                          style: theme.textTheme.bodySmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          type,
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
            if (onRemove case final remove?)
              Positioned(
                right: 2,
                top: 2,
                child: GaiaButton(
                  icon: Icons.close,
                  onPressed: remove,
                  size: 24,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
