// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../settings/colour_picker.dart';
import 'annotation_toolbar.dart';
import 'annotation_tools.dart';

/// The swatches of the colour page: the study palette for highlights, then
/// colours that read as lines and handwriting.
final presetSwatches = [
  for (final colour in StudyPalette.defaults().colors) colour.argb,
  0xFF212529,
  0xFF868E96,
  0xFFE03131,
  0xFF1971C2,
  0xFF2F9E44,
  0xFFF08C00,
];

/// Opens the style panel of one preset (§7, "Style panel"): a live preview
/// at the top, then the tool's settings. Every change edits the preset in
/// place (FR-INK-009). A bottom sheet on phones, a dialog elsewhere.
///
/// The pen settings beyond width and opacity (pressure, pen type, line
/// style, straight lines, stabilisation) and the markup type come with the
/// tools themselves (#180, #181).
Future<void> showPresetStylePanel(
  BuildContext context, {
  required AnnotationTools tools,
  required AnnotationTool tool,
  required int index,
}) {
  final panel = PresetStylePanel(tools: tools, tool: tool, index: index);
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

class PresetStylePanel extends StatelessWidget {
  const PresetStylePanel({
    super.key,
    required this.tools,
    required this.tool,
    required this.index,
  });

  final AnnotationTools tools;
  final AnnotationTool tool;
  final int index;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    return ListenableBuilder(
      listenable: tools,
      builder: (context, _) {
        final preset = tools.presets(tool)[index];
        void update(ToolPreset changed) =>
            tools.updatePreset(tool, index, changed);
        final range = tool.widthRange;
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${toolLabel(l10n, tool)} · ${l10n.toolPreset(index + 1)}',
                style: text.titleMedium,
              ),
              const SizedBox(height: 12),
              Semantics(
                label: l10n.toolStylePreview,
                image: true,
                child: Container(
                  height: 88,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: CustomPaint(
                      painter: PresetPreviewPainter(
                        tool: tool,
                        preset: preset,
                        sample: l10n.toolStyleSample,
                      ),
                    ),
                  ),
                ),
              ),
              if (tool.hasColour) ...[
                const SizedBox(height: 16),
                Text(l10n.toolStyleColour, style: text.labelLarge),
                const SizedBox(height: 8),
                _Swatches(
                  colours: presetSwatches,
                  selected: preset.colour,
                  onPick: (colour) => update(preset.copyWith(colour: colour)),
                  trailing: IconButton.filledTonal(
                    key: const ValueKey('custom-colour'),
                    icon: const Icon(LucideIcons.pipette),
                    tooltip: l10n.toolStyleCustomColour,
                    onPressed: () async {
                      final colour = await showColourPicker(
                        context,
                        initial: preset.color,
                        title: l10n.toolStyleCustomColour,
                      );
                      if (colour != null) {
                        update(preset.copyWith(colour: colour.toARGB32()));
                      }
                    },
                  ),
                ),
                if (tools.recentColours.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(l10n.toolStyleRecentColours, style: text.labelLarge),
                  const SizedBox(height: 8),
                  _Swatches(
                    colours: tools.recentColours,
                    selected: preset.colour,
                    onPick: (colour) => update(preset.copyWith(colour: colour)),
                  ),
                ],
              ],
              if (tool.hasWidth) ...[
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: Text(l10n.toolStyleWidth, style: text.labelLarge),
                    ),
                    Text(
                      l10n.toolStyleWidthValue(_formatWidth(preset.width)),
                      style: text.bodyMedium?.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                Slider(
                  key: const ValueKey('width'),
                  value: preset.width.clamp(range.min, range.max),
                  min: range.min,
                  max: range.max,
                  label: _formatWidth(preset.width),
                  onChanged: (width) => update(
                    preset.copyWith(width: (width * 4).roundToDouble() / 4),
                  ),
                ),
              ],
              if (tool.hasColour) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        l10n.toolStyleOpacity,
                        style: text.labelLarge,
                      ),
                    ),
                    Text(
                      '${(preset.opacity * 100).round()} %',
                      style: text.bodyMedium?.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                Slider(
                  key: const ValueKey('opacity'),
                  value: preset.opacity,
                  min: 0.1,
                  divisions: 18,
                  onChanged: (opacity) =>
                      update(preset.copyWith(opacity: opacity)),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  static String _formatWidth(double width) => width == width.roundToDouble()
      ? width.toStringAsFixed(0)
      : width.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '');
}

class _Swatches extends StatelessWidget {
  const _Swatches({
    required this.colours,
    required this.selected,
    required this.onPick,
    this.trailing,
  });

  final List<int> colours;
  final int selected;
  final ValueChanged<int> onPick;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final colour in colours)
          Semantics(
            label: '#${(colour & 0xffffff).toRadixString(16).padLeft(6, '0')}',
            button: true,
            selected: colour == selected,
            child: InkResponse(
              key: ValueKey('swatch-$colour'),
              onTap: () => onPick(colour),
              radius: 22,
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Color(colour),
                  border: Border.all(
                    color: colour == selected
                        ? scheme.primary
                        : scheme.outlineVariant,
                    width: colour == selected ? 3 : 1,
                  ),
                ),
                child: colour == selected
                    ? Icon(
                        LucideIcons.check,
                        size: 18,
                        color: Color(colour).computeLuminance() > 0.4
                            ? Colors.black
                            : Colors.white,
                      )
                    : null,
              ),
            ),
          ),
        ?trailing,
      ],
    );
  }
}

/// Draws what a preset will leave on a page: a sample line of text with
/// the markup, a stroke, an eraser tip or a note.
class PresetPreviewPainter extends CustomPainter {
  PresetPreviewPainter({
    required this.tool,
    required this.preset,
    required this.sample,
  });

  final AnnotationTool tool;
  final ToolPreset preset;
  final String sample;

  // Points to logical pixels in the preview, about a page at 100 %.
  static const _scale = 1.3;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    final colour = preset.color.withValues(alpha: preset.opacity);
    switch (tool.kind) {
      case ToolKind.markup:
        _paintMarkup(canvas, size, colour);
      case ToolKind.pen:
        _paintStroke(canvas, size, colour);
      case ToolKind.eraser:
        final radius = math.min(preset.width * _scale, size.height - 8) / 2;
        canvas.drawCircle(
          size.center(Offset.zero),
          radius,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5
            ..color = const Color(0xFF5A6070),
        );
      case ToolKind.note:
        final rect = Rect.fromCenter(
          center: size.center(Offset.zero),
          width: 40,
          height: 40,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, const Radius.circular(6)),
          Paint()..color = colour,
        );
      case ToolKind.lasso:
        break;
    }
  }

  void _paintMarkup(Canvas canvas, Size size, Color colour) {
    final painter = TextPainter(
      text: TextSpan(
        text: sample,
        style: const TextStyle(
          fontSize: 22,
          color: Color(0xFF161A23),
          fontFamily: 'serif',
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: size.width - 32);
    final origin = Offset(
      (size.width - painter.width) / 2,
      (size.height - painter.height) / 2,
    );
    final box = origin & painter.size;
    final line = Paint()
      ..color = colour
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    if (tool == AnnotationTool.smartHighlighter) {
      // Highlights multiply, so the text stays readable (FR-INK-004).
      canvas.drawRect(
        box.inflate(2),
        Paint()
          ..color = colour
          ..blendMode = BlendMode.multiply,
      );
    }
    painter.paint(canvas, origin);
    final baseline =
        origin.dy +
        painter.computeDistanceToActualBaseline(TextBaseline.alphabetic);
    switch (tool) {
      case AnnotationTool.underline:
        canvas.drawLine(
          Offset(box.left, baseline + 3),
          Offset(box.right, baseline + 3),
          line,
        );
      case AnnotationTool.strikeout:
        final middle = box.top + box.height * 0.55;
        canvas.drawLine(
          Offset(box.left, middle),
          Offset(box.right, middle),
          line,
        );
      case AnnotationTool.squiggly:
        final path = Path()..moveTo(box.left, baseline + 4);
        for (var x = box.left, up = true; x < box.right; x += 4, up = !up) {
          path.lineTo(x + 4, baseline + (up ? 1 : 5));
        }
        canvas.drawPath(path, line);
      default:
        break;
    }
    painter.dispose();
  }

  void _paintStroke(Canvas canvas, Size size, Color colour) {
    final width = math.min(preset.width * _scale, size.height * 0.4);
    const left = 24.0;
    final right = size.width - 24;
    final middle = size.height / 2;
    final amplitude = math.max(0, size.height / 2 - width / 2 - 8);
    final path = Path()..moveTo(left, middle);
    const steps = 48;
    for (var i = 1; i <= steps; i++) {
      final t = i / steps;
      path.lineTo(
        left + (right - left) * t,
        middle - amplitude * 0.6 * math.sin(t * 2 * math.pi),
      );
    }
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = tool.highlights ? StrokeCap.square : StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = colour
        ..blendMode = tool.highlights ? BlendMode.multiply : BlendMode.srcOver,
    );
  }

  @override
  bool shouldRepaint(PresetPreviewPainter old) =>
      old.tool != tool || old.preset != preset || old.sample != sample;
}
