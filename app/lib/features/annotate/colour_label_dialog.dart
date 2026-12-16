// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import 'annotation_tools.dart';
import 'tool_glyph.dart' show swatchBorder;

/// Asks for the label of [colour] (FR-MARK-011) and saves it in [labels];
/// an empty label shows the colour only. Cancelling changes nothing.
Future<void> renameColour(
  BuildContext context,
  StudyColourLabels labels,
  int colour,
) async {
  final chosen = await showDialog<String>(
    context: context,
    builder: (_) =>
        ColourLabelDialog(colour: colour, initial: labels.of(colour)),
  );
  if (chosen != null && chosen.trim() != (labels.of(colour) ?? '')) {
    await labels.rename(colour, chosen);
  }
}

/// The label of one colour: its swatch and a text field.
class ColourLabelDialog extends StatefulWidget {
  const ColourLabelDialog({super.key, required this.colour, this.initial});

  final int colour;
  final String? initial;

  @override
  State<ColourLabelDialog> createState() => _ColourLabelDialogState();
}

class _ColourLabelDialogState extends State<ColourLabelDialog> {
  late final _name = TextEditingController(text: widget.initial ?? '');

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final material = MaterialLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final colour = Color(0xFF000000 | widget.colour);
    return AlertDialog(
      title: Text(l10n.colourLabelTitle),
      content: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: colour,
              border: Border.all(color: swatchBorder(colour, scheme)),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: TextField(
              key: const ValueKey('colour-label-field'),
              controller: _name,
              autofocus: true,
              maxLength: 40,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                hintText: l10n.colourLabelHint,
                helperText: l10n.colourLabelHelper,
                helperMaxLines: 2,
              ),
              onSubmitted: (text) => Navigator.of(context).pop(text),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(material.cancelButtonLabel),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(_name.text),
          child: Text(material.okButtonLabel),
        ),
      ],
    );
  }
}
