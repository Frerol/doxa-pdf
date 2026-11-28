// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import 'annotation_tools.dart';
import 'preset_style_panel.dart';

/// Undo and redo for the tool row; the reader's annotation session.
abstract interface class ToolHistory {
  bool get canUndo;
  bool get canRedo;
  Listenable get historyChanges;
  Future<void> undo();
  Future<void> redo();
}

/// Widths below this keep the row at the top (§7 "Phones").
const compactToolbarWidth = 600.0;

IconData toolIcon(AnnotationTool tool) => switch (tool) {
  AnnotationTool.smartHighlighter => LucideIcons.highlighter,
  AnnotationTool.smartPen => LucideIcons.pencilSparkles,
  AnnotationTool.underline => LucideIcons.underline,
  AnnotationTool.strikeout => LucideIcons.strikethrough,
  AnnotationTool.squiggly => LucideIcons.waves,
  AnnotationTool.pen => LucideIcons.pen,
  AnnotationTool.highlighterPen => LucideIcons.brush,
  AnnotationTool.eraser => LucideIcons.eraser,
  AnnotationTool.lasso => LucideIcons.lassoSelect,
  AnnotationTool.note => LucideIcons.stickyNote,
};

String toolLabel(AppLocalizations l10n, AnnotationTool tool) => switch (tool) {
  AnnotationTool.smartHighlighter => l10n.toolSmartHighlighter,
  AnnotationTool.smartPen => l10n.toolSmartPen,
  AnnotationTool.underline => l10n.toolUnderline,
  AnnotationTool.strikeout => l10n.toolStrikeout,
  AnnotationTool.squiggly => l10n.toolSquiggly,
  AnnotationTool.pen => l10n.toolPen,
  AnnotationTool.highlighterPen => l10n.toolHighlighterPen,
  AnnotationTool.eraser => l10n.toolEraser,
  AnnotationTool.lasso => l10n.toolLasso,
  AnnotationTool.note => l10n.toolNote,
};

/// The page area with the annotation tool row docked at one of its edges
/// (docs/plan/05-ux-design.md §7, "Annotation toolbar").
///
/// On medium and expanded widths a handle drags the row to another edge,
/// with drop zones shown while dragging; on a side edge it is a vertical
/// rail. Phones keep it at the top, and in portrait the chosen tool's
/// presets sit in a bar at the bottom.
///
/// With [overlay] (full screen) the row is drawn over [child] so the page
/// keeps its size, inside the padding the bars leave.
class AnnotationDock extends StatefulWidget {
  const AnnotationDock({
    super.key,
    required this.tools,
    required this.history,
    required this.child,
    this.visible = true,
    this.overlay = false,
  });

  final AnnotationTools tools;
  final ToolHistory? history;
  final Widget child;
  final bool visible;
  final bool overlay;

  @override
  State<AnnotationDock> createState() => _AnnotationDockState();
}

class _AnnotationDockState extends State<AnnotationDock> {
  bool _dragging = false;

  // The page moves between layouts (edges, overlay, hidden row) without
  // being rebuilt from scratch: the reader keeps its state.
  final _pageKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.tools,
      builder: (context, _) => LayoutBuilder(builder: _layout),
    );
  }

  Widget _layout(BuildContext context, BoxConstraints constraints) {
    final page = KeyedSubtree(key: _pageKey, child: widget.child);
    if (!widget.visible) return page;
    final tools = widget.tools;
    final compact = MediaQuery.sizeOf(context).width < compactToolbarWidth;
    final size = MediaQuery.sizeOf(context);
    final portrait = size.height >= size.width;
    final edge = compact ? ToolbarEdge.top : tools.edge;
    final presetsBelow = compact && portrait;
    final row = AnnotationToolRow(
      tools: tools,
      history: widget.history,
      axis: edge.vertical ? Axis.vertical : Axis.horizontal,
      showPresets: !presetsBelow,
      handle: compact ? null : _handle(edge),
    );
    final active = tools.active;
    final presetBar = presetsBelow && active != null && active.hasPresets
        ? Material(
            color: Theme.of(context).colorScheme.surfaceContainer,
            child: SafeArea(
              top: false,
              child: SizedBox(
                height: 56,
                child: Center(
                  child: PresetStrip(
                    tools: tools,
                    tool: active,
                    axis: Axis.horizontal,
                  ),
                ),
              ),
            ),
          )
        : null;
    final Widget docked;
    if (widget.overlay) {
      final padding = MediaQuery.paddingOf(context);
      docked = Stack(
        children: [
          Positioned.fill(child: page),
          Positioned(
            top: edge == ToolbarEdge.bottom ? null : padding.top,
            bottom: edge == ToolbarEdge.top ? null : padding.bottom,
            left: edge == ToolbarEdge.right ? null : padding.left,
            right: edge == ToolbarEdge.left ? null : padding.right,
            child: row,
          ),
          if (presetBar != null)
            Positioned(left: 0, right: 0, bottom: 0, child: presetBar),
        ],
      );
    } else {
      final divider = edge.vertical
          ? const VerticalDivider(width: 1)
          : const Divider(height: 1);
      final first = edge == ToolbarEdge.top || edge == ToolbarEdge.left;
      docked = Flex(
        direction: edge.vertical ? Axis.horizontal : Axis.vertical,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        textDirection: TextDirection.ltr,
        children: [
          if (first) ...[row, divider],
          Expanded(child: page),
          if (!first) ...[divider, row],
          ?presetBar,
        ],
      );
    }
    // The same tree with or without drop zones, so the handle's drag
    // survives them appearing.
    return Stack(
      children: [
        Positioned.fill(child: docked),
        if (_dragging)
          for (final target in ToolbarEdge.values)
            _DropZone(edge: target, onDock: tools.dock),
      ],
    );
  }

  Widget _handle(ToolbarEdge edge) {
    final l10n = AppLocalizations.of(context);
    final icon = Icon(
      edge.vertical ? LucideIcons.gripHorizontal : LucideIcons.gripVertical,
    );
    return Draggable<ToolbarEdge>(
      data: edge,
      onDragStarted: () => setState(() => _dragging = true),
      onDragEnd: (_) => setState(() => _dragging = false),
      onDraggableCanceled: (_, _) => setState(() => _dragging = false),
      feedback: Material(
        elevation: 3,
        shape: const CircleBorder(),
        color: Theme.of(context).colorScheme.secondaryContainer,
        child: Padding(padding: const EdgeInsets.all(12), child: icon),
      ),
      child: Tooltip(
        message: l10n.toolMoveToolbar,
        child: Semantics(
          label: l10n.toolMoveToolbar,
          button: true,
          child: SizedBox.square(dimension: 48, child: Center(child: icon)),
        ),
      ),
    );
  }
}

class _DropZone extends StatelessWidget {
  const _DropZone({required this.edge, required this.onDock});

  final ToolbarEdge edge;
  final ValueChanged<ToolbarEdge> onDock;

  static const _depth = 72.0;

  @override
  Widget build(BuildContext context) {
    final colours = Theme.of(context).colorScheme;
    return Positioned(
      top: edge == ToolbarEdge.bottom ? null : 0,
      bottom: edge == ToolbarEdge.top ? null : 0,
      left: edge == ToolbarEdge.right ? null : 0,
      right: edge == ToolbarEdge.left ? null : 0,
      width: edge.vertical ? _depth : null,
      height: edge.vertical ? null : _depth,
      child: DragTarget<ToolbarEdge>(
        onAcceptWithDetails: (_) => onDock(edge),
        builder: (context, candidates, _) => Semantics(
          label: AppLocalizations.of(context).toolDockHere,
          child: DecoratedBox(
            key: ValueKey('dock-${edge.name}'),
            decoration: BoxDecoration(
              color: colours.primary.withValues(
                alpha: candidates.isEmpty ? 0.08 : 0.24,
              ),
              border: Border.all(color: colours.primary, width: 2),
              borderRadius: BorderRadius.circular(14),
            ),
          ),
        ),
      ),
    );
  }
}

/// The tools in order, undo and redo, the stylus-only switch, and the
/// chosen tool's presets when [showPresets] is on.
class AnnotationToolRow extends StatelessWidget {
  const AnnotationToolRow({
    super.key,
    required this.tools,
    required this.history,
    this.axis = Axis.horizontal,
    this.showPresets = true,
    this.handle,
  });

  final AnnotationTools tools;
  final ToolHistory? history;
  final Axis axis;
  final bool showPresets;
  final Widget? handle;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colours = Theme.of(context).colorScheme;
    final history = this.history;
    final separator = axis == Axis.horizontal
        ? const SizedBox(height: 28, child: VerticalDivider(width: 17))
        : const SizedBox(width: 28, child: Divider(height: 17));
    final active = tools.active;
    return Material(
      color: colours.surfaceContainer,
      child: SafeArea(
        top: false,
        bottom: false,
        left: axis == Axis.vertical,
        right: axis == Axis.vertical,
        child: Flex(
          direction: axis,
          children: [
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: axis,
                padding: const EdgeInsets.all(4),
                child: Flex(
                  direction: axis,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final tool in AnnotationTool.values)
                      _ToolButton(tools: tools, tool: tool),
                    separator,
                    ListenableBuilder(
                      listenable: history?.historyChanges ?? tools,
                      builder: (context, _) => Flex(
                        direction: axis,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(LucideIcons.undo2),
                            tooltip: l10n.toolUndo,
                            onPressed: history != null && history.canUndo
                                ? () => unawaited(history.undo())
                                : null,
                          ),
                          IconButton(
                            icon: const Icon(LucideIcons.redo2),
                            tooltip: l10n.toolRedo,
                            onPressed: history != null && history.canRedo
                                ? () => unawaited(history.redo())
                                : null,
                          ),
                        ],
                      ),
                    ),
                    separator,
                    IconButton(
                      icon: const Icon(LucideIcons.penTool),
                      tooltip: l10n.toolStylusOnly,
                      isSelected: tools.stylusOnly,
                      style: IconButton.styleFrom(
                        backgroundColor: tools.stylusOnly
                            ? colours.secondaryContainer
                            : null,
                      ),
                      onPressed: () => tools.stylusOnly = !tools.stylusOnly,
                    ),
                    if (showPresets && active != null && active.hasPresets) ...[
                      separator,
                      PresetStrip(tools: tools, tool: active, axis: axis),
                    ],
                  ],
                ),
              ),
            ),
            ?handle,
          ],
        ),
      ),
    );
  }
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({required this.tools, required this.tool});

  final AnnotationTools tools;
  final AnnotationTool tool;

  @override
  Widget build(BuildContext context) {
    final colours = Theme.of(context).colorScheme;
    final label = toolLabel(AppLocalizations.of(context), tool);
    final active = tools.active == tool;
    final preset = tools.preset(tool);
    // The active tool wears its preset's colour (FR-ANNO-009).
    final tint = active
        ? (tool.hasColour && preset != null
              ? preset.color
              : colours.onSecondaryContainer)
        : colours.onSurfaceVariant;
    return Tooltip(
      message: label,
      child: Semantics(
        label: label,
        button: true,
        selected: active,
        child: InkResponse(
          key: ValueKey('tool-${tool.name}'),
          onTap: () => _tap(context),
          onLongPress: () {
            tools.select(tool);
            _openStyle(context);
          },
          radius: 24,
          child: SizedBox.square(
            dimension: 44,
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: active ? colours.secondaryContainer : null,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(toolIcon(tool), size: 22, color: tint),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _tap(BuildContext context) {
    // A second tap on the tool opens its options (§3).
    if (tools.active == tool) {
      _openStyle(context);
    } else {
      tools.select(tool);
    }
  }

  void _openStyle(BuildContext context) {
    if (!tool.hasPresets) return;
    unawaited(
      showPresetStylePanel(
        context,
        tools: tools,
        tool: tool,
        index: tools.chosenIndex(tool),
      ),
    );
  }
}

/// A tool's four presets; tapping the chosen one again opens its style.
class PresetStrip extends StatelessWidget {
  const PresetStrip({
    super.key,
    required this.tools,
    required this.tool,
    this.axis = Axis.horizontal,
  });

  final AnnotationTools tools;
  final AnnotationTool tool;
  final Axis axis;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: tools,
      builder: (context, _) {
        final presets = tools.presets(tool);
        final chosen = tools.chosenIndex(tool);
        return Flex(
          direction: axis,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (index, preset) in presets.indexed)
              _PresetButton(
                key: ValueKey('preset-${tool.name}-$index'),
                tool: tool,
                preset: preset,
                index: index,
                chosen: index == chosen,
                onTap: () {
                  if (index == chosen) {
                    unawaited(
                      showPresetStylePanel(
                        context,
                        tools: tools,
                        tool: tool,
                        index: index,
                      ),
                    );
                  } else {
                    tools.choosePreset(tool, index);
                  }
                },
              ),
          ],
        );
      },
    );
  }
}

class _PresetButton extends StatelessWidget {
  const _PresetButton({
    super.key,
    required this.tool,
    required this.preset,
    required this.index,
    required this.chosen,
    required this.onTap,
  });

  final AnnotationTool tool;
  final ToolPreset preset;
  final int index;
  final bool chosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colours = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context);
    final range = tool.widthRange;
    // The eraser's presets are sizes; the others show their colour.
    final dot = tool.hasColour
        ? 24.0
        : 8 + 16 * ((preset.width - range.min) / (range.max - range.min));
    return Semantics(
      label: l10n.toolPreset(index + 1),
      button: true,
      selected: chosen,
      child: InkResponse(
        onTap: onTap,
        radius: 22,
        child: SizedBox.square(
          dimension: 40,
          child: Center(
            child: Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: chosen ? colours.primary : Colors.transparent,
                  width: 2,
                ),
              ),
              alignment: Alignment.center,
              child: Container(
                width: dot,
                height: dot,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: tool.hasColour
                      ? preset.color.withValues(alpha: preset.opacity)
                      : colours.onSurfaceVariant,
                  border: Border.all(color: colours.outlineVariant),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
