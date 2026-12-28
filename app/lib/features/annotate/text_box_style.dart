// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import 'annotation_toolbar.dart' show compactToolbarWidth;
import 'preset_style_panel.dart';
import 'text_box_editing.dart';

/// The style of the selected text box (FR-NOTE-003, FR-NOTE-007), with the
/// controls of the tool's presets. Each change is one step to undo, or part
/// of the text while it is typed.
Future<void> showTextBoxStylePanel(
  BuildContext context, {
  required TextBoxEditing editing,
}) {
  final panel = _TextBoxStylePanel(editing: editing);
  if (MediaQuery.sizeOf(context).width < compactToolbarWidth) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => SafeArea(child: panel),
    );
  }
  return showDialog<void>(
    context: context,
    builder: (context) => Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: panel,
      ),
    ),
  );
}

class _TextBoxStylePanel extends StatelessWidget {
  const _TextBoxStylePanel({required this.editing});

  final TextBoxEditing editing;

  static int _opaque(int rgb) => 0xFF000000 | rgb;

  /// The box takes the font once it is read, or it would be laid out in
  /// another one.
  Future<void> _useFont(String family) async {
    final fonts = editing.fonts;
    await fonts.load([family]);
    if (!fonts.isReady(family)) return;
    editing.restyle(
      (box) => box.copyWith(
        fontFamily: family,
        fallbackFonts: [
          for (final other in fonts.orderFor(family))
            if (other != family) other,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([editing, editing.reader.repaint]),
    builder: (context, _) {
      final l10n = AppLocalizations.of(context);
      final box = editing.box;
      if (box == null) return const SizedBox.shrink();
      return SingleChildScrollView(
        key: const ValueKey('text-box-style'),
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n.toolStyle,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            TextBoxStyleControls(
              fonts: editing.fonts,
              font: box.fontFamily,
              fontSize: box.fontSize,
              fill: switch (box.backgroundColor) {
                final background? => _opaque(background),
                null => null,
              },
              labels: editing.tools.colourLabels,
              commitSizeOnRelease: true,
              onFontChanged: (family) => unawaited(_useFont(family)),
              onFontSizeChanged: (size) =>
                  editing.restyle((box) => box.copyWith(fontSize: size)),
              onFillChanged: (fill) => editing.restyle(
                (box) => fill == null
                    ? box.copyWith(clearBackground: true)
                    : box.copyWith(backgroundColor: fill & 0xFFFFFF),
              ),
            ),
            StyleColourSection(
              highlights: false,
              selected: _opaque(box.color ?? 0),
              labels: editing.tools.colourLabels,
              recent: editing.tools.recentColours,
              keyPrefix: 'text-box-',
              onPick: (colour) {
                editing.restyle(
                  (box) => box.copyWith(color: colour & 0xFFFFFF),
                );
                editing.tools.rememberColour(colour);
              },
            ),
            StyleValueSlider.opacity(
              value: box.opacity,
              keyPrefix: 'text-box-',
              commitOnRelease: true,
              onChanged: (opacity) =>
                  editing.restyle((box) => box.copyWith(opacity: opacity)),
            ),
          ],
        ),
      );
    },
  );
}
