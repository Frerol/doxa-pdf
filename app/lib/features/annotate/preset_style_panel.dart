// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_ink/doxa_ink.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../src/icons/tabler_icons.g.dart';
import '../reader/annotation_layer.dart';
import '../settings/colour_picker.dart';
import 'annotation_toolbar.dart';
import 'annotation_tools.dart';
import 'colour_label_dialog.dart';
import 'markup_input.dart';
import 'shape_preview.dart';
import 'stamp_input.dart' show stampSymbolSide, stampTextHeight;
import 'stamp_preview.dart';
import 'stamp_text_dialog.dart';
import 'text_box_fonts.dart';
import 'text_font.dart';
import 'tool_glyph.dart' show swatchBorder;

part 'text_box_style_controls.dart';

/// The study palette for highlights, or colours for lines and handwriting.
List<int> presetSwatchesFor({required bool highlights}) =>
    highlights ? _highlightSwatches : _lineSwatches;

const _markupWeights = [0.05, TextMarkup.defaultLineWeight, 0.12, 0.18];

final _highlightSwatches = List<int>.unmodifiable([
  for (final colour in StudyPalette.defaults().colors) colour.argb,
  0xFFFFC078,
  0xFFD0BFFF,
]);

const _lineSwatches = [
  0xFF212529,
  0xFF868E96,
  0xFFE03131,
  0xFF1971C2,
  0xFF2F9E44,
  0xFFF08C00,
  0xFF7048E8,
];

/// Opens the style panel of one preset (§7, "Style panel"): a live preview
/// at the top, then the tool's settings. Every change edits the preset in
/// place (FR-INK-009). A bottom sheet on phones, a dialog elsewhere.
///
/// Pens also have pressure, pen type, line style, straight lines and
/// stabilisation (FR-INK-002, FR-INK-004).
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

/// What [choice] is called in the app's language.
String shapeLabel(AppLocalizations l10n, ShapeChoice choice) =>
    switch (choice) {
      ShapeChoice.line => l10n.reviewKindLine,
      ShapeChoice.arrow => l10n.reviewKindArrow,
      ShapeChoice.rectangle => l10n.reviewKindRectangle,
      ShapeChoice.ellipse => l10n.reviewKindEllipse,
      ShapeChoice.diamond => l10n.shapeDiamond,
      ShapeChoice.trapezium => l10n.shapeTrapezium,
      ShapeChoice.pentagon => l10n.shapePentagon,
      ShapeChoice.hexagon => l10n.shapeHexagon,
      ShapeChoice.heptagon => l10n.shapeHeptagon,
      ShapeChoice.octagon => l10n.shapeOctagon,
      ShapeChoice.cloud => l10n.shapeCloud,
      ShapeChoice.polyline => l10n.reviewKindPolyline,
      ShapeChoice.triangle => l10n.shapeTriangle,
      ShapeChoice.arrowOpen => l10n.shapeArrowOpen,
      ShapeChoice.arrowCircle => l10n.shapeArrowCircle,
      ShapeChoice.arrowBar => l10n.shapeArrowBar,
      ShapeChoice.arrowBoth => l10n.shapeArrowBoth,
      ShapeChoice.arrowOpenBoth => l10n.shapeArrowOpenBoth,
      ShapeChoice.arrowCircleBoth => l10n.shapeArrowCircleBoth,
      ShapeChoice.arrowBarBoth => l10n.shapeArrowBarBoth,
    };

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

  static Widget _lineStyle(
    AppLocalizations l10n,
    ToolPreset preset,
    ValueChanged<ToolPreset> update,
  ) => lineStyleButton(
    l10n,
    selected: preset.lineStyle,
    onChanged: (style) => update(preset.copyWith(lineStyle: style)),
  );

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
                '${toolLabel(l10n, tool)} · ${tool == AnnotationTool.shape ? shapeLabel(l10n, preset.shape) : l10n.toolPreset(index + 1)}',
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
                    child: tool == AnnotationTool.textBox
                        ? _TextBoxPreview(
                            fonts: tools.fonts,
                            family: preset.font,
                            size: preset.fontSize,
                            colour: preset.color,
                            fill: preset.fill,
                            opacity: preset.opacity,
                          )
                        : CustomPaint(
                            painter: PresetPreviewPainter(
                              tool: tool,
                              preset: preset,
                              sample: l10n.toolStyleSample,
                              stampText: stampChoiceText(l10n, preset.stamp),
                            ),
                          ),
                  ),
                ),
              ),
              if (tool == AnnotationTool.textBox)
                TextBoxStyleControls(
                  fonts: tools.fonts,
                  font: preset.font,
                  fontSize: preset.fontSize,
                  fill: preset.fill,
                  labels: tools.colourLabels,
                  onFontChanged: (font) => update(preset.copyWith(font: font)),
                  onFontSizeChanged: (size) =>
                      update(preset.copyWith(fontSize: size)),
                  onFillChanged: (fill) =>
                      update(preset.copyWith(fill: () => fill)),
                ),
              if (tool.hasColour)
                StyleColourSection(
                  highlights: tool.highlights,
                  selected: preset.colour,
                  labels: tools.colourLabels,
                  recent: tools.recentColours,
                  onPick: (colour) => update(preset.copyWith(colour: colour)),
                ),
              if (tool.hasWidth)
                StyleValueSlider.width(
                  value: preset.width,
                  range: range,
                  onChanged: (width) => update(preset.copyWith(width: width)),
                ),
              if (tool.hasColour)
                StyleValueSlider.opacity(
                  value: preset.opacity,
                  onChanged: (opacity) =>
                      update(preset.copyWith(opacity: opacity)),
                ),
              if (tool == AnnotationTool.smartHighlighter) ...[
                const SizedBox(height: 8),
                SwitchListTile(
                  key: const ValueKey('area'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.toolStyleArea),
                  subtitle: Text(l10n.toolStyleAreaHint),
                  value: preset.area,
                  onChanged: (value) => update(preset.copyWith(area: value)),
                ),
              ],
              if (markupKindOf(tool) case final kind?
                  when kind.supportsLineStyle)
                ...markupLineControls(
                  context,
                  kind: kind,
                  lineStyle: preset.lineStyle,
                  lineWeight: preset.lineWeight,
                  onLineStyle: (style) =>
                      update(preset.copyWith(lineStyle: style)),
                  onLineWeight: (weight) =>
                      update(preset.copyWith(lineWeight: weight)),
                ),
              if (tool.kind == ToolKind.pen)
                ..._penSettings(context, preset, update),
              if (tool == AnnotationTool.eraser)
                ..._eraserSettings(context, preset, update),
              if (tool == AnnotationTool.stamp)
                ..._stampSettings(context, preset, update),
              if (tool == AnnotationTool.shape)
                ..._shapeSettings(context, preset, update),
            ],
          ),
        );
      },
    );
  }

  /// Which stamp the preset places (FR-NOTE-006): the symbols, then
  /// "Important" and "Review", then the user's own text stamps, which
  /// "New text stamp" adds and each chip's delete button removes. Picking one also gives it its colour (✓
  /// green, ✗ red, ? blue, ! orange, texts red; maintainer decision
  /// 2026-12-16), which the swatches above can change.
  List<Widget> _stampSettings(
    BuildContext context,
    ToolPreset preset,
    void Function(ToolPreset) update,
  ) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    void pick(String choice) => update(
      preset.copyWith(stamp: choice, colour: StampChoice.defaultColour(choice)),
    );
    Future<void> create() async {
      final stamp = await askStampText(context);
      if (stamp == null) return;
      await tools.customStamps.add(stamp);
      pick('${DoxaMarker.stampTextPrefix}$stamp');
    }

    return [
      const SizedBox(height: 16),
      Text(l10n.toolStyleStamp, style: text.labelLarge),
      const SizedBox(height: 8),
      ValueListenableBuilder(
        valueListenable: tools.customStamps,
        builder: (context, custom, _) => Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final choice in StampChoice.builtIn)
              ChoiceChip(
                key: ValueKey('stamp-choice-$choice'),
                label: Text(
                  StampChoice.symbolOf(choice)?.character ??
                      stampBuiltInText(l10n, choice),
                ),
                selected: preset.stamp == choice,
                onSelected: (_) => pick(choice),
              ),
            for (final stamp in custom)
              InputChip(
                key: ValueKey('stamp-custom-$stamp'),
                label: Text(stamp),
                selected: preset.stamp == '${DoxaMarker.stampTextPrefix}$stamp',
                onSelected: (_) => pick('${DoxaMarker.stampTextPrefix}$stamp'),
                // The stamps placed with it, and a preset that has it, keep
                // their text.
                onDeleted: () => unawaited(tools.customStamps.remove(stamp)),
                deleteButtonTooltipMessage: l10n.stampDelete(stamp),
              ),
            ActionChip(
              key: const ValueKey('stamp-new'),
              avatar: const Icon(TablerIcons.plus),
              label: Text(l10n.stampNew),
              onPressed: () => unawaited(create()),
            ),
          ],
        ),
      ),
    ];
  }

  /// The line style of the preset's shape and, unless it is a line or an
  /// arrow, its fill in the highlighter colours (FR-NOTE-004).
  List<Widget> _shapeSettings(
    BuildContext context,
    ToolPreset preset,
    void Function(ToolPreset) update,
  ) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    return [
      const SizedBox(height: 16),
      Text(l10n.toolStyleLineStyle, style: text.labelLarge),
      const SizedBox(height: 8),
      _lineStyle(l10n, preset, update),
      if (preset.shape.closed)
        StyleFillSection(
          fill: preset.fill,
          labels: tools.colourLabels,
          onPick: (fill) => update(preset.copyWith(fill: () => fill)),
        ),
    ];
  }

  /// Whole strokes or the part under the eraser (FR-INK-005), and whether
  /// it leaves text markup alone (§7, "Eraser").
  List<Widget> _eraserSettings(
    BuildContext context,
    ToolPreset preset,
    void Function(ToolPreset) update,
  ) {
    final l10n = AppLocalizations.of(context);
    return [
      const SizedBox(height: 16),
      SegmentedButton<EraserMode>(
        key: const ValueKey('eraser-mode'),
        showSelectedIcon: false,
        segments: [
          ButtonSegment(
            value: EraserMode.partial,
            label: _SegmentLabel(l10n.toolStyleEraserPartial),
          ),
          ButtonSegment(
            value: EraserMode.stroke,
            label: _SegmentLabel(l10n.toolStyleEraserStroke),
          ),
        ],
        selected: {preset.eraserMode},
        onSelectionChanged: (value) =>
            update(preset.copyWith(eraserMode: value.single)),
      ),
      const SizedBox(height: 8),
      SwitchListTile(
        key: const ValueKey('ink-only'),
        contentPadding: EdgeInsets.zero,
        title: Text(l10n.toolStyleInkOnly),
        subtitle: Text(l10n.toolStyleInkOnlyHint),
        value: preset.inkOnly,
        onChanged: (value) => update(preset.copyWith(inkOnly: value)),
      ),
    ];
  }

  List<Widget> _penSettings(
    BuildContext context,
    ToolPreset preset,
    void Function(ToolPreset) update,
  ) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    // The highlighter pen has a flat tip of constant width (FR-INK-004).
    final followsPressure = tool != AnnotationTool.highlighterPen;
    Widget label(String value) => Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 8),
      child: Text(value, style: text.labelLarge),
    );
    return [
      if (followsPressure) ...[
        const SizedBox(height: 8),
        SwitchListTile(
          key: const ValueKey('pressure'),
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.toolStylePressure),
          value: preset.pressure,
          onChanged: (value) => update(preset.copyWith(pressure: value)),
        ),
        label(l10n.toolStylePenType),
        SegmentedButton<PenNib>(
          key: const ValueKey('pen-type'),
          showSelectedIcon: false,
          segments: [
            ButtonSegment(
              value: PenNib.ballpoint,
              label: _SegmentLabel(l10n.toolStylePenBallpoint),
            ),
            ButtonSegment(
              value: PenNib.fountain,
              label: _SegmentLabel(l10n.toolStylePenFountain),
            ),
            ButtonSegment(
              value: PenNib.marker,
              label: _SegmentLabel(l10n.toolStylePenMarker),
            ),
          ],
          selected: {preset.nib},
          // The pen type only shapes how the width follows the pressure.
          onSelectionChanged: preset.pressure
              ? (value) => update(preset.copyWith(nib: value.single))
              : null,
        ),
      ],
      label(l10n.toolStyleLineStyle),
      _lineStyle(l10n, preset, update),
      const SizedBox(height: 8),
      SwitchListTile(
        key: const ValueKey('straight-line'),
        contentPadding: EdgeInsets.zero,
        title: Text(l10n.toolStyleStraightLine),
        value: preset.straightLine,
        onChanged: (value) => update(preset.copyWith(straightLine: value)),
      ),
      if (tool == AnnotationTool.pen)
        SwitchListTile(
          key: const ValueKey('recognize-shapes'),
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.toolStyleRecognizeShapes),
          subtitle: Text(l10n.toolStyleRecognizeShapesHint),
          value: preset.recognizeShapes && !preset.straightLine,
          // A straight-line pen draws nothing else.
          onChanged: preset.straightLine
              ? null
              : (value) => update(preset.copyWith(recognizeShapes: value)),
        ),
      label(l10n.toolStyleStabilisation),
      SegmentedButton<Stabilisation>(
        key: const ValueKey('stabilisation'),
        showSelectedIcon: false,
        segments: [
          ButtonSegment(
            value: Stabilisation.off,
            label: _SegmentLabel(l10n.toolStyleStabilisationOff),
          ),
          ButtonSegment(
            value: Stabilisation.low,
            label: _SegmentLabel(l10n.toolStyleStabilisationLow),
          ),
          ButtonSegment(
            value: Stabilisation.high,
            label: _SegmentLabel(l10n.toolStyleStabilisationHigh),
          ),
        ],
        selected: {preset.stabilisation},
        onSelectionChanged: (value) =>
            update(preset.copyWith(stabilisation: value.single)),
      ),
    ];
  }
}

class StyleColourSection extends StatelessWidget {
  const StyleColourSection({
    super.key,
    required this.highlights,
    required this.selected,
    required this.onPick,
    this.labels,
    this.recent = const [],
    this.keyPrefix = '',
  });

  final bool highlights;
  final int selected;
  final ValueChanged<int> onPick;
  final StudyColourLabels? labels;
  final List<int> recent;
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        Text(l10n.toolStyleColour, style: text.labelLarge),
        const SizedBox(height: 8),
        ColourSwatches(
          keyPrefix: keyPrefix,
          colours: presetSwatchesFor(highlights: highlights),
          selected: selected,
          labels: labels,
          onPick: onPick,
          trailing: IconButton.filledTonal(
            key: ValueKey('${keyPrefix}custom-colour'),
            icon: const Icon(TablerIcons.colorPicker),
            tooltip: l10n.toolStyleCustomColour,
            onPressed: () async {
              final colour = await showColourPicker(
                context,
                initial: Color(selected),
                title: l10n.toolStyleCustomColour,
              );
              if (colour != null && context.mounted) {
                onPick(colour.toARGB32());
              }
            },
          ),
        ),
        if (recent.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(l10n.toolStyleRecentColours, style: text.labelLarge),
          const SizedBox(height: 8),
          ColourSwatches(
            keyPrefix: keyPrefix.isEmpty ? '' : '${keyPrefix}recent-',
            colours: recent,
            selected: selected,
            labels: labels,
            onPick: onPick,
          ),
        ],
      ],
    );
  }
}

class StyleFillSection extends StatelessWidget {
  const StyleFillSection({
    super.key,
    required this.fill,
    required this.onPick,
    this.labels,
    this.keyPrefix = 'shape-fill-',
    this.title,
  });

  final String? title;
  final int? fill;
  final ValueChanged<int?> onPick;
  final StudyColourLabels? labels;
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        Text(
          title ?? l10n.toolStyleFill,
          style: Theme.of(context).textTheme.labelLarge,
        ),
        const SizedBox(height: 8),
        Wrap(
          children: [
            ChoiceChip(
              key: ValueKey('${keyPrefix}none'),
              label: Text(l10n.toolStyleFillNone),
              selected: fill == null,
              onSelected: (_) => onPick(null),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ColourSwatches(
          colours: presetSwatchesFor(highlights: true),
          selected: fill ?? 0,
          labels: labels,
          keyPrefix: keyPrefix,
          onPick: onPick,
        ),
      ],
    );
  }
}

class StyleValueSlider extends StatefulWidget {
  const StyleValueSlider.width({
    super.key,
    required this.value,
    required this.range,
    required this.onChanged,
    this.keyPrefix = '',
    this.commitOnRelease = false,
  }) : _kind = _StyleValue.width;

  const StyleValueSlider.opacity({
    super.key,
    required this.value,
    required this.onChanged,
    this.keyPrefix = '',
    this.commitOnRelease = false,
  }) : range = (min: 0.1, max: 1.0),
       _kind = _StyleValue.opacity;

  const StyleValueSlider.fontSize({
    super.key,
    required this.value,
    required this.onChanged,
    this.commitOnRelease = false,
  }) : range = (min: ToolPreset.minFontSize, max: ToolPreset.maxFontSize),
       keyPrefix = '',
       _kind = _StyleValue.fontSize;

  final double value;
  final ({double min, double max}) range;
  final ValueChanged<double> onChanged;
  final String keyPrefix;
  final bool commitOnRelease;
  final _StyleValue _kind;

  @override
  State<StyleValueSlider> createState() => _StyleValueSliderState();
}

enum _StyleValue { width, opacity, fontSize }

class _StyleValueSliderState extends State<StyleValueSlider> {
  // Selection edits keep the drag local until it becomes one undo step.
  double? _draft;
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final value = _draft ?? widget.value;
    final kind = widget._kind;
    final opacity = kind == _StyleValue.opacity;
    final formatted = value == value.roundToDouble()
        ? value.toStringAsFixed(0)
        : value.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '');
    return Column(
      children: [
        SizedBox(height: opacity ? 8 : 16),
        Row(
          children: [
            Expanded(
              child: Text(switch (kind) {
                _StyleValue.width => l10n.toolStyleWidth,
                _StyleValue.opacity => l10n.toolStyleOpacity,
                _StyleValue.fontSize => l10n.textBoxFontSize,
              }, style: text.labelLarge),
            ),
            Text(
              opacity
                  ? '${(value * 100).round()} %'
                  : l10n.toolStyleWidthValue(formatted),
              style: text.bodyMedium?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        Slider(
          key: ValueKey('${widget.keyPrefix}${kind.name}'),
          focusNode: kind == _StyleValue.fontSize ? _focus : null,
          onChangeStart: kind == _StyleValue.fontSize
              ? (_) => _focus.requestFocus()
              : null,
          semanticFormatterCallback: kind == _StyleValue.fontSize
              ? (size) => l10n.toolStyleWidthValue(size.round().toString())
              : null,
          value: value.clamp(widget.range.min, widget.range.max),
          min: widget.range.min,
          max: widget.range.max,
          divisions: switch (kind) {
            _StyleValue.width => null,
            _StyleValue.opacity => 18,
            _StyleValue.fontSize =>
              (widget.range.max - widget.range.min).round(),
          },
          label: opacity ? null : formatted,
          onChanged: (value) {
            final next = switch (kind) {
              _StyleValue.width => (value * 4).roundToDouble() / 4,
              _StyleValue.opacity => value,
              _StyleValue.fontSize => value.roundToDouble(),
            };
            if (widget.commitOnRelease) {
              setState(() => _draft = next);
            } else {
              widget.onChanged(next);
            }
          },
          onChangeEnd: widget.commitOnRelease
              ? (_) {
                  final draft = _draft;
                  setState(() => _draft = null);
                  if (draft != null) widget.onChanged(draft);
                }
              : null,
        ),
      ],
    );
  }
}

/// A row of colour swatches, [selected] ticked, wrapping when it is full.
/// A colour with less than 3:1 contrast against the panel is outlined in
/// the text colour, as the tool icons are (#210, #321), so black shows in
/// the dark theme and near-white in the light one.
///
/// With [labels], a colour's label shows under its swatch and a long press
/// renames it (FR-MARK-011).
class ColourSwatches extends StatelessWidget {
  const ColourSwatches({
    super.key,
    required this.colours,
    required this.selected,
    required this.onPick,
    this.trailing,
    this.labels,
    this.keyPrefix = '',
  });

  final List<int> colours;
  final int selected;
  final ValueChanged<int> onPick;
  final Widget? trailing;
  final StudyColourLabels? labels;

  /// Put before each swatch's `swatch-<colour>` key.
  final String keyPrefix;

  /// The width of a swatch with its label under it.
  static const labelledWidth = 60.0;

  @override
  Widget build(BuildContext context) {
    final labels = this.labels;
    if (labels == null) return _row(context, const {});
    return ValueListenableBuilder(
      valueListenable: labels,
      builder: (context, names, _) => _row(context, names),
    );
  }

  Widget _row(BuildContext context, Map<int, String> names) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final labels = this.labels;
    // Only a row with labels offers to rename, so only it needs the words.
    final renameHint = labels == null
        ? ''
        : AppLocalizations.of(context).colourLabelRename;
    String? name(int colour) => names[colour & 0xFFFFFF];
    final labelled = colours.any((colour) => name(colour) != null);
    return Wrap(
      spacing: labelled ? 4 : 8,
      runSpacing: 8,
      crossAxisAlignment: labelled
          ? WrapCrossAlignment.start
          : WrapCrossAlignment.center,
      children: [
        for (final colour in colours)
          _swatch(
            colour,
            scheme,
            semantic: name(colour) ?? hexColour(colour),
            label: labelled
                ? SizedBox(
                    width: labelledWidth,
                    child: Text(
                      name(colour) ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.labelSmall,
                    ),
                  )
                : null,
            onLongPress: labels == null
                ? null
                : () => unawaited(renameColour(context, labels, colour)),
            longPressHint: renameHint,
          ),
        ?trailing,
      ],
    );
  }

  Widget _swatch(
    int colour,
    ColorScheme scheme, {
    required String semantic,
    required Widget? label,
    required VoidCallback? onLongPress,
    required String longPressHint,
  }) {
    final circle = InkResponse(
      key: ValueKey('${keyPrefix}swatch-$colour'),
      onTap: () => onPick(colour),
      onLongPress: onLongPress,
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
                : swatchBorder(Color(colour), scheme),
            width: colour == selected ? 3 : 1,
          ),
        ),
        child: colour == selected
            ? Icon(
                TablerIcons.check,
                size: 18,
                color: Color(colour).computeLuminance() > 0.4
                    ? Colors.black
                    : Colors.white,
              )
            : null,
      ),
    );
    return Semantics(
      label: semantic,
      button: true,
      selected: colour == selected,
      onLongPressHint: onLongPress == null ? null : longPressHint,
      child: label == null
          ? circle
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                circle,
                const SizedBox(height: 2),
                ExcludeSemantics(child: label),
              ],
            ),
    );
  }
}

/// [colour] as `#rrggbb`, for a colour without a label.
String hexColour(int colour) =>
    '#${(colour & 0xffffff).toRadixString(16).padLeft(6, '0')}';

/// Draws what a preset will leave on a page: a sample line of text with
/// the markup, a stroke, an eraser tip or a note.
class PresetPreviewPainter extends CustomPainter {
  PresetPreviewPainter({
    required this.tool,
    required this.preset,
    required this.sample,
    this.stampText,
  });

  final AnnotationTool tool;
  final ToolPreset preset;
  final String sample;

  /// The text of the preset's stamp, when it is a text stamp.
  final String? stampText;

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
      case ToolKind.shape:
        final box = Size(size.width - 32, size.height - 16);
        canvas
          ..save()
          ..translate(16, 8);
        ShapePreviewPainter(
          shape: preset.shape,
          colour: preset.colour,
          fill: preset.fill,
          lineStyle: preset.lineStyle,
          width: preset.width * _scale,
          opacity: preset.opacity,
        ).paint(canvas, box);
        canvas.restore();
      case ToolKind.stamp:
        // At its placed size, as on a page at 100 %.
        final height =
            (StampChoice.symbolOf(preset.stamp) != null
                ? stampSymbolSide
                : stampTextHeight) *
            _scale;
        final box = Size(size.width - 32, height);
        canvas
          ..save()
          ..translate(16, (size.height - height) / 2);
        StampPreviewPainter(
          stamp: preset.stamp,
          text: stampText,
          colour: preset.colour,
          opacity: preset.opacity,
        ).paint(canvas, box);
        canvas.restore();
      case ToolKind.textBox || ToolKind.lasso:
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
    switch (tool) {
      case AnnotationTool.underline:
      case AnnotationTool.squiggly:
        final preview = TextMarkup(
          id: 'preset-preview',
          pageIndex: 0,
          kind: markupKindOf(tool)!,
          quads: [
            PdfQuad.fromRect(
              PdfRect(box.left, -box.bottom, box.right, -box.top),
            ),
          ],
          lineStyle: preset.lineStyle,
          lineWeight: preset.lineWeight,
        );
        canvas.save();
        canvas.scale(1, -1);
        canvas.drawPath(markupPath(preview), Paint()..color = colour);
        canvas.restore();
      case AnnotationTool.strikeout:
        final middle = box.top + box.height * 0.55;
        canvas.drawLine(
          Offset(box.left, middle),
          Offset(box.right, middle),
          line,
        );
      default:
        break;
    }
    painter.dispose();
  }

  /// A wave drawn as the ink will be (`strokeOutline`, `splitStroke`):
  /// pressure rises and falls along it, so the pen type shows.
  void _paintStroke(Canvas canvas, Size size, Color colour) {
    final width = math.min(preset.width * _scale, size.height * 0.4);
    const left = 24.0;
    final right = size.width - 24;
    final middle = size.height / 2;
    final amplitude = math.max(0, size.height / 2 - width / 2 - 8);
    const steps = 48;
    var points = [
      for (var i = 0; i <= steps; i++)
        PdfPoint(
          left + (right - left) * i / steps,
          middle - amplitude * 0.6 * math.sin(i / steps * 2 * math.pi),
        ),
    ];
    var pressures = [
      for (var i = 0; i <= steps; i++)
        nibPressure(preset.nib, 0.15 + 0.85 * math.sin(i / steps * math.pi)),
    ];
    if (preset.straightLine) {
      points = [points.first, PdfPoint(right, middle - amplitude * 0.4)];
      pressures = [pressures.first, pressures.last];
    }
    final inkTool = tool == AnnotationTool.highlighterPen
        ? InkTool.highlighter
        : InkTool.pen;
    final stroke = InkStroke(
      points,
      pressures: preset.pressure ? pressures : null,
    );
    final path = Path();
    for (final piece in splitStroke(
      points,
      strokeWidths(stroke, width, inkTool),
      preset.lineStyle,
      width,
    )) {
      final outline = strokeOutline(
        piece.points,
        piece.widths,
        roundCaps:
            inkTool == InkTool.pen || preset.lineStyle == InkLineStyle.dotted,
      );
      path.addPolygon([for (final p in outline) Offset(p.x, p.y)], true);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = colour
        ..blendMode = tool.highlights ? BlendMode.multiply : BlendMode.srcOver,
    );
  }

  @override
  bool shouldRepaint(PresetPreviewPainter old) =>
      old.tool != tool || old.preset != preset || old.sample != sample;
}

/// A segment's label on one line: a long word shrinks a little to fit
/// rather than breaking in the middle.
/// The line style choice of ink and of underline and squiggly markup,
/// limited to [styles].
Widget lineStyleButton(
  AppLocalizations l10n, {
  required InkLineStyle selected,
  required ValueChanged<InkLineStyle> onChanged,
  List<InkLineStyle> styles = InkLineStyle.values,
  String keyPrefix = '',
}) => SegmentedButton<InkLineStyle>(
  key: ValueKey('${keyPrefix}line-style'),
  showSelectedIcon: false,
  segments: [
    for (final style in styles)
      ButtonSegment(
        value: style,
        label: _SegmentLabel(switch (style) {
          InkLineStyle.solid => l10n.toolStyleLineSolid,
          InkLineStyle.dashed => l10n.toolStyleLineDashed,
          InkLineStyle.dotted => l10n.toolStyleLineDotted,
        }),
      ),
  ],
  selected: {selected},
  onSelectionChanged: (value) => onChanged(value.single),
);

/// The line style and thickness of an underline or squiggly (FR-MARK-014),
/// in a tool's style panel and in one markup's.
List<Widget> markupLineControls(
  BuildContext context, {
  required MarkupKind kind,
  required InkLineStyle lineStyle,
  required double lineWeight,
  required ValueChanged<InkLineStyle> onLineStyle,
  required ValueChanged<double> onLineWeight,
}) {
  final l10n = AppLocalizations.of(context);
  final text = Theme.of(context).textTheme;
  return [
    // A squiggly has one line style: nothing to choose.
    if (kind.lineStyles.length > 1) ...[
      const SizedBox(height: 12),
      Text(l10n.toolStyleLineStyle, style: text.labelLarge),
      const SizedBox(height: 8),
      lineStyleButton(
        l10n,
        styles: kind.lineStyles,
        selected: kind.lineStyles.contains(lineStyle)
            ? lineStyle
            : InkLineStyle.solid,
        onChanged: onLineStyle,
      ),
    ],
    const SizedBox(height: 12),
    Text(l10n.toolStyleLineThickness, style: text.labelLarge),
    const SizedBox(height: 8),
    SegmentedButton<double>(
      key: const ValueKey('line-weight'),
      showSelectedIcon: false,
      emptySelectionAllowed: true,
      segments: [
        for (final weight in _markupWeights)
          ButtonSegment(
            value: weight,
            label: Text('${(weight * 100).round()} %'),
          ),
      ],
      selected: {if (_markupWeights.contains(lineWeight)) lineWeight},
      onSelectionChanged: (values) {
        if (values.isNotEmpty) onLineWeight(values.single);
      },
    ),
  ];
}

class _SegmentLabel extends StatelessWidget {
  const _SegmentLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Text(text, maxLines: 1, softWrap: false),
  );
}
