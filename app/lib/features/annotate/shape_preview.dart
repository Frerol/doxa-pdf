// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';
import 'package:material_ui/material_ui.dart';

import '../reader/annotation_layer.dart';
import '../reader/shape_painter.dart';
import 'annotation_tools.dart';

/// Paints a [ShapeChoice] centred in its size, in the shape's colour and
/// fill: a line or arrow through the ink code that draws placed line and
/// arrow ink, a rectangle or ellipse through [paintShape].
class ShapePreviewPainter extends CustomPainter {
  ShapePreviewPainter({
    required this.shape,
    required this.colour,
    this.fill,
    this.lineStyle = InkLineStyle.solid,
    this.width = 1.5,
    this.opacity = 1,
  });

  /// [preset]'s shape in its own style.
  ShapePreviewPainter.of(ToolPreset preset)
    : this(
        shape: preset.shape,
        colour: preset.colour,
        fill: preset.fill,
        lineStyle: preset.lineStyle,
        width: preset.width,
        opacity: preset.opacity,
      );

  final ShapeChoice shape;

  /// Opaque ARGB.
  final int colour;

  /// Opaque ARGB, or null for no fill.
  final int? fill;
  final InkLineStyle lineStyle;

  /// The outline width in points.
  final double width;
  final double opacity;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || !(width > 0)) return;
    // Keep even the thickest stroke inside a small preset button.
    final w = math.min(width, size.shortestSide * 0.15);
    if (!(w > 0)) return;
    canvas
      ..save()
      ..translate(0, size.height)
      ..scale(1, -1);
    switch (shape) {
      case ShapeChoice.rectangle || ShapeChoice.ellipse:
        const pad = 1.0;
        if (size.width > 2 * pad && size.height > 2 * pad) {
          paintShape(
            canvas,
            ShapeAnnotation(
              id: 'preview',
              pageIndex: 0,
              kind: shape == ShapeChoice.rectangle
                  ? ShapeKind.rectangle
                  : ShapeKind.ellipse,
              rect: PdfRect(pad, pad, size.width - pad, size.height - pad),
              width: w,
              fill: fill == null ? null : fill! & 0xFFFFFF,
              lineStyle: lineStyle,
              color: colour & 0xFFFFFF,
              opacity: opacity,
            ),
          );
        }
      case ShapeChoice(:final polygon)
          when polygon != null || shape == ShapeChoice.polyline:
        // No wider than twice its height, or the shapes look alike.
        final pad = 1 + w / 2;
        final height = size.height - 2 * pad;
        final across = math.min(size.width - 2 * pad, 2 * height);
        if (across > 0 && height > 0) {
          final left = (size.width - across) / 2;
          final box = PdfRect(left, pad, left + across, pad + height);
          final corners = polygon != null
              ? polygonIn(polygon, box)
              : [
                  for (final (x, y) in const [
                    (0.0, 0.2),
                    (0.35, 0.9),
                    (0.6, 0.1),
                    (1.0, 0.8),
                  ])
                    PdfPoint(left + x * across, pad + y * height),
                ];
          paintInk(
            canvas,
            InkAnnotation(
              id: 'preview',
              pageIndex: 0,
              strokes: [InkStroke(corners)],
              width: w,
              lineStyle: lineStyle,
              shape: polygon != null ? InkShape.polygon : InkShape.polyline,
              fill: fill == null || polygon == null ? null : fill! & 0xFFFFFF,
              color: colour & 0xFFFFFF,
              opacity: opacity,
            ),
            const AnnotationTint.light(),
          );
        }
      default:
        final tip = shape.arrowTip;
        // Room for the part of a circle or a bar beyond the arrow's end.
        final beyond = switch (tip) {
          ArrowTip.circle => 3.0,
          ArrowTip.filled || ArrowTip.open => 0.0,
          _ => w / 2,
        };
        final left = 1 + (shape.bothEnds ? beyond : w / 2);
        final right = size.width - 1 - beyond;
        final middle = size.height / 2;
        if (right > left) {
          final ink = InkAnnotation(
            id: 'preview',
            pageIndex: 0,
            strokes: [
              InkStroke([PdfPoint(left, middle), PdfPoint(right, middle)]),
            ],
            width: w,
            tool: InkTool.pen,
            lineStyle: lineStyle,
            shape: tip == null ? InkShape.line : InkShape.arrow,
            arrowTip: tip ?? ArrowTip.filled,
            bothEnds: shape.bothEnds,
            color: colour & 0xFFFFFF,
            opacity: opacity,
          );
          paintInk(canvas, ink, const AnnotationTint.light());
        }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(ShapePreviewPainter oldDelegate) =>
      oldDelegate.shape != shape ||
      oldDelegate.colour != colour ||
      oldDelegate.fill != fill ||
      oldDelegate.lineStyle != lineStyle ||
      oldDelegate.width != width ||
      oldDelegate.opacity != opacity;
}
