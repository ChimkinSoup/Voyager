import 'package:flutter/material.dart';
import 'package:voyager/core/widgets/ctrl_enter_to_submit_scope.dart';
import 'package:voyager/core/widgets/enter_to_submit_scope.dart';
import 'package:voyager/core/widgets/glass_button.dart';
import 'package:voyager/core/widgets/labeled_text_field.dart';
import 'package:voyager/core/widgets/palette_color_picker.dart';
import 'package:voyager/core/widgets/voyager_dialog.dart';
import 'package:voyager/core/widgets/voyager_scroll_view.dart';

/// Prompts for a name and palette color when creating journals/lists.
Future<({String name, int color})?> showCreateNameColorDialog(
  BuildContext context, {
  required String title,
  required List<int> palette,
  required int initialColor,
  Set<int> usedColors = const {},
  String submitLabel = 'Create',
}) {
  return showVoyagerDialog<({String name, int color})>(
    context: context,
    builder: (context) => _CreateNameColorDialog(
      title: title,
      palette: palette,
      initialColor: initialColor,
      usedColors: usedColors,
      submitLabel: submitLabel,
    ),
  );
}

class _CreateNameColorDialog extends StatefulWidget {
  const _CreateNameColorDialog({
    required this.title,
    required this.palette,
    required this.initialColor,
    required this.usedColors,
    required this.submitLabel,
  });

  final String title;
  final List<int> palette;
  final int initialColor;
  final Set<int> usedColors;
  final String submitLabel;

  @override
  State<_CreateNameColorDialog> createState() => _CreateNameColorDialogState();
}

class _CreateNameColorDialogState extends State<_CreateNameColorDialog> {
  late final TextEditingController _nameController;
  final _nameFocusNode = FocusNode();
  late int _selectedColor;
  var _showEmptyNameError = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController();
    _selectedColor = widget.initialColor;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _nameFocusNode.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _showEmptyNameError = true);
      // The field's own submit unfocuses it; hand focus back so the name can
      // be typed straight away.
      _nameFocusNode.requestFocus();
      return;
    }
    Navigator.pop(context, (name: name, color: _selectedColor));
  }

  @override
  Widget build(BuildContext context) {
    final dialog = EnterToSubmitScope(
      onSubmit: _submit,
      child: AlertDialog(
        title: Text(widget.title),
        content: SizedBox(
          width: 520,
          // Scrolls in a window too short for the palette's three rows.
          child: VoyagerScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LabeledTextField(
                  label: 'Name',
                  controller: _nameController,
                  focusNode: _nameFocusNode,
                  autofocus: true,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _submit(),
                  onChanged: (_) {
                    if (_showEmptyNameError) {
                      setState(() => _showEmptyNameError = false);
                    }
                  },
                ),
                if (_showEmptyNameError) ...[
                  const SizedBox(height: 6),
                  Text(
                    'Name cannot be empty',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Text('Color', style: Theme.of(context).textTheme.labelLarge),
                const SizedBox(height: 8),
                // Part of the field for taps, so a swatch click leaves the
                // caret in Name and Enter still creates (BUG-179).
                TextFieldTapRegion(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final radius = paletteSwatchRadiusToFill(
                        constraints.maxWidth,
                        32,
                      );
                      return ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: paletteViewportHeight(
                            radius,
                            visibleRows: 3,
                          ),
                        ),
                        child: ColorPaletteGrid(
                          palette: widget.palette,
                          selected: _selectedColor,
                          usedColors: widget.usedColors,
                          onSelected: (color) =>
                              setState(() => _selectedColor = color),
                          swatchRadius: radius,
                          maxWidth: 520,
                          maxHeight: paletteViewportHeight(
                            radius,
                            visibleRows: 3,
                          ),
                          tightLayout: true,
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          GlassButton(
            onPressed: () => Navigator.pop(context),
            label: 'Cancel',
            dense: true,
          ),
          GlassButton(
            onPressed: _submit,
            label: widget.submitLabel,
            dense: true,
          ),
        ],
      ),
    );
    return CtrlEnterToSubmitScope(onSubmit: _submit, child: dialog);
  }
}
