// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../src/icons/tabler_icons.g.dart';
import 'annotation_tools.dart';
import 'preset_style_panel.dart';
import 'shape_preview.dart';
import 'stamp_preview.dart';
import 'tool_glyph.dart';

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

String toolLabel(AppLocalizations l10n, AnnotationTool tool) => switch (tool) {
  AnnotationTool.smartHighlighter => l10n.toolSmartHighlighter,
  AnnotationTool.underline => l10n.toolUnderline,
  AnnotationTool.strikeout => l10n.toolStrikeout,
  AnnotationTool.squiggly => l10n.toolSquiggly,
  AnnotationTool.pen => l10n.toolPen,
  AnnotationTool.highlighterPen => l10n.toolHighlighterPen,
  AnnotationTool.shape => l10n.toolShape,
  AnnotationTool.eraser => l10n.toolEraser,
  AnnotationTool.select => l10n.toolSelect,
  AnnotationTool.lasso => l10n.toolLasso,
  AnnotationTool.note => l10n.toolNote,
  AnnotationTool.textBox => l10n.toolTextBox,
  AnnotationTool.stamp => l10n.toolStamp,
};

/// The page area with the annotation tool row docked at one of its edges
/// (docs/plan/05-ux-design.md §7, "Annotation toolbar").
///
/// On medium and expanded widths a handle drags the row to another edge,
/// with drop zones shown while dragging; on a side edge it is a vertical
/// rail. Phones keep it at the top, and in portrait the chosen tool's
/// presets sit in a bar at the bottom.
///
/// With [overlay] (full screen, or the bars hidden) the row is drawn over
/// [child] so the page keeps its size, inside the padding the system bars
/// leave. A button at the row's end folds it into a tab at its edge
/// ([AnnotationTools.collapsed]); the tab brings it back.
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

  /// How far the row reaches into the page when drawn over it.
  double _rowExtent = 0;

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
    if (tools.collapsed) return _collapsedLayout(page, edge);
    final row = AnnotationToolRow(
      tools: tools,
      history: widget.history,
      edge: edge,
      showPresets: !presetsBelow,
      // Docked, a row that reaches the bottom of the screen keeps clear of
      // the system bars there (the taskbar, gesture area).
      safeBottom: !widget.overlay && edge != ToolbarEdge.top,
      collapse: _collapseButton(edge),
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
      // The page learns how much the row covers, so what it places at that
      // edge (the page indicator, the selection bar) stays clear of it.
      final covered = _rowExtent;
      docked = Stack(
        children: [
          Positioned.fill(
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(
                padding: padding.copyWith(
                  top: edge == ToolbarEdge.top
                      ? padding.top + covered
                      : padding.top,
                  bottom: edge == ToolbarEdge.bottom
                      ? padding.bottom + covered
                      : padding.bottom,
                  left: edge == ToolbarEdge.left
                      ? padding.left + covered
                      : padding.left,
                  right: edge == ToolbarEdge.right
                      ? padding.right + covered
                      : padding.right,
                ),
              ),
              child: page,
            ),
          ),
          Positioned(
            top: edge == ToolbarEdge.bottom ? null : padding.top,
            bottom: edge == ToolbarEdge.top ? null : padding.bottom,
            left: edge == ToolbarEdge.right ? null : padding.left,
            right: edge == ToolbarEdge.left ? null : padding.right,
            // Placed inside the padding already: the row must not add it.
            child: MediaQuery.removePadding(
              context: context,
              removeTop: true,
              removeBottom: true,
              removeLeft: true,
              removeRight: true,
              child: _Measured(
                onSize: (size) {
                  final extent = edge.vertical ? size.width : size.height;
                  if (extent != _rowExtent) {
                    setState(() => _rowExtent = extent);
                  }
                },
                child: row,
              ),
            ),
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

  Widget _collapseButton(ToolbarEdge edge) => IconButton(
    key: const ValueKey('collapse-tools'),
    icon: Icon(switch (edge) {
      ToolbarEdge.top => TablerIcons.chevronsUp,
      ToolbarEdge.bottom => TablerIcons.chevronsDown,
      ToolbarEdge.left => TablerIcons.chevronsLeft,
      ToolbarEdge.right => TablerIcons.chevronsRight,
    }),
    tooltip: AppLocalizations.of(context).toolHideTools,
    onPressed: () => widget.tools.collapsed = true,
  );

  /// The page alone, with a tab in the middle of [edge] that brings the
  /// row back.
  Widget _collapsedLayout(Widget page, ToolbarEdge edge) {
    final padding = MediaQuery.paddingOf(context);
    final colours = Theme.of(context).colorScheme;
    final inward = switch (edge) {
      ToolbarEdge.top => TablerIcons.chevronsDown,
      ToolbarEdge.bottom => TablerIcons.chevronsUp,
      ToolbarEdge.left => TablerIcons.chevronsRight,
      ToolbarEdge.right => TablerIcons.chevronsLeft,
    };
    const far = Radius.circular(16);
    final tab = Material(
      key: const ValueKey('show-tools'),
      elevation: 2,
      color: colours.surfaceContainer,
      // Rounded on the side away from the edge.
      borderRadius: switch (edge) {
        ToolbarEdge.top => const BorderRadius.vertical(bottom: far),
        ToolbarEdge.bottom => const BorderRadius.vertical(top: far),
        ToolbarEdge.left => const BorderRadius.horizontal(right: far),
        ToolbarEdge.right => const BorderRadius.horizontal(left: far),
      },
      child: IconButton(
        icon: Icon(inward),
        tooltip: AppLocalizations.of(context).toolShowTools,
        onPressed: () => widget.tools.collapsed = false,
      ),
    );
    final overlay = widget.overlay;
    return Stack(
      children: [
        Positioned.fill(child: page),
        Positioned(
          top: edge == ToolbarEdge.bottom ? null : (overlay ? padding.top : 0),
          bottom: edge == ToolbarEdge.top ? null : padding.bottom,
          left: edge == ToolbarEdge.right ? null : padding.left,
          right: edge == ToolbarEdge.left ? null : padding.right,
          child: Align(
            alignment: switch (edge) {
              ToolbarEdge.top => Alignment.topCenter,
              ToolbarEdge.bottom => Alignment.bottomCenter,
              ToolbarEdge.left => Alignment.centerLeft,
              ToolbarEdge.right => Alignment.centerRight,
            },
            child: tab,
          ),
        ),
      ],
    );
  }

  Widget _handle(ToolbarEdge edge) {
    final l10n = AppLocalizations.of(context);
    final icon = Icon(
      edge.vertical ? TablerIcons.gripHorizontal : TablerIcons.gripVertical,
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

/// The tools in order, undo and redo; then [collapse] and the [handle].
/// With [showPresets], the chosen tool's options float beside its button
/// ([_ToolOptions]).
class AnnotationToolRow extends StatelessWidget {
  const AnnotationToolRow({
    super.key,
    required this.tools,
    required this.history,
    this.edge = ToolbarEdge.top,
    this.showPresets = true,
    this.safeBottom = false,
    this.collapse,
    this.handle,
  });

  final AnnotationTools tools;
  final ToolHistory? history;

  /// The edge of the screen the row is at.
  final ToolbarEdge edge;
  final bool showPresets;

  /// Whether the row keeps clear of the system bars at the screen's bottom.
  final bool safeBottom;
  final Widget? collapse;
  final Widget? handle;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colours = Theme.of(context).colorScheme;
    final history = this.history;
    final axis = edge.vertical ? Axis.vertical : Axis.horizontal;
    final separator = axis == Axis.horizontal
        ? const SizedBox(height: 28, child: VerticalDivider(width: 17))
        : const SizedBox(width: 28, child: Divider(height: 17));
    final active = tools.active;
    return Material(
      color: colours.surfaceContainer,
      child: SafeArea(
        top: false,
        bottom: safeBottom,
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
                      if (showPresets && tool == active && tool.hasPresets)
                        _ToolOptions(
                          key: ValueKey('options-${tool.name}'),
                          tools: tools,
                          tool: tool,
                          edge: edge,
                          child: _ToolButton(tools: tools, tool: tool),
                        )
                      else
                        _ToolButton(tools: tools, tool: tool),
                    separator,
                    ListenableBuilder(
                      listenable: history?.historyChanges ?? tools,
                      builder: (context, _) => Flex(
                        direction: axis,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(TablerIcons.arrowBackUp),
                            tooltip: l10n.toolUndo,
                            onPressed: history != null && history.canUndo
                                ? () => unawaited(history.undo())
                                : null,
                          ),
                          IconButton(
                            icon: const Icon(TablerIcons.arrowForwardUp),
                            tooltip: l10n.toolRedo,
                            onPressed: history != null && history.canRedo
                                ? () => unawaited(history.redo())
                                : null,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            ?collapse,
            ?handle,
          ],
        ),
      ),
    );
  }
}

/// The options of the chosen tool, floating over the page beside its button
/// ([child]), on the side away from [edge]: its presets and a button that
/// opens the chosen one's style (maintainer decision 2026-12-27).
class _ToolOptions extends StatefulWidget {
  const _ToolOptions({
    super.key,
    required this.tools,
    required this.tool,
    required this.edge,
    required this.child,
  });

  final AnnotationTools tools;
  final AnnotationTool tool;
  final ToolbarEdge edge;
  final Widget child;

  @override
  State<_ToolOptions> createState() => _ToolOptionsState();
}

class _ToolOptionsState extends State<_ToolOptions> {
  final _portal = OverlayPortalController()..show();

  @override
  Widget build(BuildContext context) {
    final axis = widget.edge.vertical ? Axis.vertical : Axis.horizontal;
    return OverlayPortal.overlayChildLayoutBuilder(
      controller: _portal,
      overlayChildBuilder: (context, info) => CustomSingleChildLayout(
        delegate: _BesideButton(
          MatrixUtils.transformRect(
            info.childPaintTransform,
            Offset.zero & info.childSize,
          ),
          widget.edge,
          MediaQuery.paddingOf(context),
        ),
        child: Material(
          key: const ValueKey('tool-options'),
          elevation: 3,
          color: Theme.of(context).colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(24),
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Flex(
              direction: axis,
              mainAxisSize: MainAxisSize.min,
              children: [
                PresetStrip(tools: widget.tools, tool: widget.tool, axis: axis),
                IconButton(
                  key: const ValueKey('tool-options-style'),
                  icon: const Icon(TablerIcons.adjustmentsHorizontal),
                  tooltip: AppLocalizations.of(context).toolStyle,
                  onPressed: () => unawaited(
                    showPresetStylePanel(
                      context,
                      tools: widget.tools,
                      tool: widget.tool,
                      index: widget.tools.chosenIndex(widget.tool),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      child: widget.child,
    );
  }
}

/// Places the options next to [button], centred on it and inside the screen.
class _BesideButton extends SingleChildLayoutDelegate {
  _BesideButton(this.button, this.edge, this.padding);

  final Rect button;
  final ToolbarEdge edge;
  final EdgeInsets padding;

  /// Clears the end of the tool row, which is a little larger than its
  /// buttons.
  static const _gap = 10.0;
  static const _margin = 8.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size child) {
    double within(double at, double low, double high) =>
        at.clamp(low, math.max(low, high));
    final x = within(
      button.center.dx - child.width / 2,
      padding.left + _margin,
      size.width - padding.right - _margin - child.width,
    );
    final y = within(
      button.center.dy - child.height / 2,
      padding.top + _margin,
      size.height - padding.bottom - _margin - child.height,
    );
    return switch (edge) {
      ToolbarEdge.top => Offset(x, button.bottom + _gap),
      ToolbarEdge.bottom => Offset(x, button.top - _gap - child.height),
      ToolbarEdge.left => Offset(button.right + _gap, y),
      ToolbarEdge.right => Offset(button.left - _gap - child.width, y),
    };
  }

  @override
  bool shouldRelayout(_BesideButton old) =>
      old.button != button || old.edge != edge || old.padding != padding;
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
    // Every tool shows the colour it will use (FR-ANNO-009, ADR-0014); the
    // tonal square marks the active one.
    final foreground = active
        ? colours.onSecondaryContainer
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
                // The glyph keeps its own size, not the square's (#210).
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: active ? colours.secondaryContainer : null,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: IconTheme(
                  data: IconThemeData(size: 24, color: foreground),
                  child: ToolGlyph(
                    tool: tool,
                    colour: tool.hasColour ? preset?.color : null,
                    background: active
                        ? colours.secondaryContainer
                        : colours.surfaceContainer,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _tap(BuildContext context) {
    // A tap on the active tool leaves it; a long press opens its options
    // (maintainer decision 2026-12-08, #280).
    tools.select(tools.active == tool ? null : tool);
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

/// A tool's presets; tapping the chosen one again opens its style. The shape
/// tool has one for each shape ([_ShapeStrip]).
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
        if (tool == AnnotationTool.shape) {
          return _ShapeStrip(tools: tools, axis: axis);
        }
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

/// The shapes the shape tool draws, with the arrows and the polygons in
/// menus (maintainer decisions 2026-12-27). Each shape keeps its own style.
class _ShapeStrip extends StatelessWidget {
  const _ShapeStrip({required this.tools, required this.axis});

  final AnnotationTools tools;
  final Axis axis;

  static const _tool = AnnotationTool.shape;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final [line, ...others] = ShapeChoice.direct;
    return Flex(
      direction: axis,
      mainAxisSize: MainAxisSize.min,
      children: [
        _direct(context, line),
        _ShapeMenu(
          key: const ValueKey('shape-arrows'),
          tools: tools,
          label: l10n.shapeArrows,
          shapes: ShapeChoice.arrows,
          shown: tools.lastArrow,
        ),
        for (final shape in others) _direct(context, shape),
        _ShapeMenu(
          key: const ValueKey('shape-polygons'),
          tools: tools,
          label: l10n.shapePolygons,
          shapes: ShapeChoice.polygons,
          shown: tools.lastPolygon,
        ),
      ],
    );
  }

  Widget _direct(BuildContext context, ShapeChoice shape) {
    final label = shapeLabel(AppLocalizations.of(context), shape);
    final chosen = tools.chosenIndex(_tool) == shape.index;
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: _PresetButton(
        key: ValueKey('preset-shape-${shape.index}'),
        tool: _tool,
        preset: tools.presets(_tool)[shape.index],
        index: shape.index,
        label: label,
        chosen: chosen,
        onTap: () {
          if (!chosen) return tools.choosePreset(_tool, shape.index);
          unawaited(
            showPresetStylePanel(
              context,
              tools: tools,
              tool: _tool,
              index: shape.index,
            ),
          );
        },
      ),
    );
  }
}

/// A button of the shape bar that opens a menu of [shapes] and looks like
/// [shown], the one chosen last.
class _ShapeMenu extends StatelessWidget {
  const _ShapeMenu({
    super.key,
    required this.tools,
    required this.label,
    required this.shapes,
    required this.shown,
  });

  final AnnotationTools tools;
  final String label;
  final List<ShapeChoice> shapes;
  final ShapeChoice shown;

  static const _tool = AnnotationTool.shape;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final presets = tools.presets(_tool);
    return MenuAnchor(
      menuChildren: [
        for (final shape in shapes)
          MenuItemButton(
            key: ValueKey('shape-${shape.name}'),
            leadingIcon: SizedBox.square(
              dimension: 22,
              child: CustomPaint(
                painter: ShapePreviewPainter.of(presets[shape.index]),
              ),
            ),
            onPressed: () => tools.choosePreset(_tool, shape.index),
            child: Text(shapeLabel(l10n, shape)),
          ),
      ],
      builder: (context, menu, _) => Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: Stack(
          alignment: Alignment.bottomRight,
          children: [
            _PresetButton(
              tool: _tool,
              preset: presets[shown.index],
              index: shown.index,
              label: '$label: ${shapeLabel(l10n, shown)}',
              chosen: tools.chosenIndex(_tool) == shown.index,
              onTap: () => menu.isOpen ? menu.close() : menu.open(),
            ),
            // Tells that it opens a menu.
            IgnorePointer(
              child: Icon(
                TablerIcons.chevronDown,
                size: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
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
    this.label,
  });

  final AnnotationTool tool;
  final ToolPreset preset;
  final int index;

  /// What screen readers say; the preset's number without it.
  final String? label;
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
      label: label ?? l10n.toolPreset(index + 1),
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
              // A stamp preset shows its stamp: the symbol, or the first
              // letter of its text in its frame. A shape preset shows its
              // shape, filled as it will be.
              child: tool == AnnotationTool.stamp
                  ? SizedBox.square(
                      key: ValueKey('preset-dot-${tool.name}-$index'),
                      dimension: 22,
                      child: CustomPaint(
                        painter: StampPreviewPainter(
                          stamp: preset.stamp,
                          text: stampChoiceText(l10n, preset.stamp),
                          colour: preset.colour,
                          opacity: preset.opacity,
                          initialOnly: true,
                        ),
                      ),
                    )
                  : tool == AnnotationTool.shape
                  ? SizedBox.square(
                      key: ValueKey('preset-dot-${tool.name}-$index'),
                      dimension: 22,
                      child: CustomPaint(
                        painter: ShapePreviewPainter.of(preset),
                      ),
                    )
                  : tool == AnnotationTool.textBox
                  ? ToolGlyph(
                      key: ValueKey('preset-dot-${tool.name}-$index'),
                      tool: tool,
                      size: 22,
                      colour: preset.color.withValues(alpha: preset.opacity),
                      textBoxFill: preset.fill == null
                          ? null
                          : Color(preset.fill!)
                                .withValues(alpha: preset.opacity),
                      background: colours.surfaceContainer,
                    )
                  : Container(
                      key: ValueKey('preset-dot-${tool.name}-$index'),
                      width: dot,
                      height: dot,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: tool.hasColour
                            ? preset.color.withValues(alpha: preset.opacity)
                            : colours.onSurfaceVariant,
                        border: Border.all(
                          color: tool.hasColour
                              ? swatchBorder(preset.color, colours)
                              : colours.outlineVariant,
                        ),
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Reports its child's size after each layout that changes it.
class _Measured extends SingleChildRenderObjectWidget {
  const _Measured({required this.onSize, required super.child});

  final ValueChanged<Size> onSize;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMeasured(onSize);

  @override
  void updateRenderObject(BuildContext context, _RenderMeasured renderObject) {
    renderObject.onSize = onSize;
  }
}

class _RenderMeasured extends RenderProxyBox {
  _RenderMeasured(this.onSize);

  ValueChanged<Size> onSize;
  Size? _reported;

  @override
  void performLayout() {
    super.performLayout();
    if (size == _reported) return;
    _reported = size;
    final reported = size;
    // After this frame's layout, so the page rebuilds with the new padding.
    WidgetsBinding.instance.addPostFrameCallback((_) => onSize(reported));
  }
}
