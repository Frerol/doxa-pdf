// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../src/icons/tabler_icons.g.dart';
import '../annotate/annotation_tools.dart';
import '../annotate/colour_label_dialog.dart';
import '../annotate/preset_style_panel.dart' show presetSwatchesFor;
import '../annotate/tool_glyph.dart' show swatchBorder;

/// Settings › Annotating › Colour labels (FR-MARK-011, UX §7): the study
/// colours, then any other colour that has a label; a tap renames one.
class ColourLabelsPage extends StatelessWidget {
  const ColourLabelsPage({super.key, required this.labels});

  final StudyColourLabels labels;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.settingsColourLabels)),
      body: ValueListenableBuilder(
        valueListenable: labels,
        builder: (context, names, _) {
          final study = [
            for (final colour in presetSwatchesFor(highlights: true))
              colour & 0xFFFFFF,
          ];
          final colours = [
            ...study,
            for (final colour in names.keys.toList()..sort())
              if (!study.contains(colour)) colour,
          ];
          return ListView(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Text(
                  l10n.settingsColourLabelsHint,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              for (final colour in colours)
                _ColourLabelTile(
                  colour: colour,
                  label: names[colour],
                  onTap: () => unawaited(renameColour(context, labels, colour)),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _ColourLabelTile extends StatelessWidget {
  const _ColourLabelTile({
    required this.colour,
    required this.label,
    required this.onTap,
  });

  /// 0xRRGGBB.
  final int colour;
  final String? label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final color = Color(0xFF000000 | colour);
    final label = this.label;
    return ListTile(
      key: ValueKey('colour-label-$colour'),
      leading: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: color,
          border: Border.all(color: swatchBorder(color, theme.colorScheme)),
        ),
      ),
      title: label == null
          ? Text(
              l10n.colourLabelNone,
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
            )
          : Text(label),
      trailing: const Icon(TablerIcons.pencil),
      onTap: onTap,
    );
  }
}
