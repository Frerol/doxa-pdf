// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';
import 'package:material_ui/material_ui.dart';

import 'annotation_layer.dart';

/// Paints [shape] in PDF user space (the canvas maps user space to the
/// screen), as its PDF appearance draws it (FR-NOTE-004): the outline inset
/// by half its width inside [ShapeAnnotation.rect], filled first when it has
/// a fill, with the same dash and dot lengths as the writer. Like ink, a
/// dark colour turns light on a dark page.
///
/// The shape's opacity applies once to the whole shape, so where the outline
/// overlaps the fill it is no darker than the outline alone.
void paintShape(
  Canvas canvas,
  ShapeAnnotation shape, [
  AnnotationTint tint = const AnnotationTint.light(),
]) {
  final rect = shape.rect.normalized();
  if (!(rect.width > 0) || !(rect.height > 0)) return;
  final width = shape.width;
  final inset = width / 2;
  final left = rect.left + inset, right = rect.right - inset;
  final bottom = rect.bottom + inset, top = rect.top - inset;
  if (!(right > left) || !(top > bottom)) return;

  final rgb = shape.color ?? defaultAnnotationColor;
  final opacity = shape.opacity.clamp(0.0, 1.0);
  // Only the outline over a fill would composite the alpha twice; then one
  // layer carries it for the whole shape.
  final layered = shape.fill != null && opacity < 1;
  final outline = tint
      .stroke(Color(0xFF000000 | (rgb & 0xFFFFFF)))
      .withValues(alpha: layered ? 1 : opacity);
  final fill = shape.fill;
  final fillColour = fill == null
      ? null
      : tint.stroke(Color(0xFF000000 | (fill & 0xFFFFFF)));
  final path = _shapePath(shape.kind, left, bottom, right, top);

  if (layered) {
    canvas.saveLayer(
      Rect.fromLTRB(rect.left, rect.bottom, rect.right, rect.top),
      Paint()..color = Color.fromRGBO(0, 0, 0, opacity),
    );
  }
  if (fillColour != null) {
    canvas.drawPath(path, Paint()..color = fillColour);
  }
  switch (shape.lineStyle) {
    case InkLineStyle.solid:
      canvas.drawPath(path, _strokePaint(outline, width));
    case InkLineStyle.dashed:
      canvas.drawPath(
        _dashed(path, width * 3, width * 2),
        _strokePaint(outline, width),
      );
    case InkLineStyle.dotted:
      final dots = Paint()..color = outline;
      for (final metric in path.computeMetrics()) {
        for (var d = 0.0; d < metric.length; d += width * 2) {
          final at = metric.getTangentForOffset(d)?.position;
          if (at != null) canvas.drawCircle(at, width / 2, dots);
        }
      }
  }
  if (layered) canvas.restore();
}

Paint _strokePaint(Color colour, double width) => Paint()
  ..style = PaintingStyle.stroke
  ..strokeWidth = width
  ..strokeCap = StrokeCap.butt
  ..strokeJoin = StrokeJoin.miter
  ..color = colour;

Path _shapePath(
  ShapeKind kind,
  double left,
  double bottom,
  double right,
  double top,
) {
  final path = Path();
  switch (kind) {
    case ShapeKind.rectangle:
      path
        ..moveTo(left, bottom)
        ..lineTo(right, bottom)
        ..lineTo(right, top)
        ..lineTo(left, top)
        ..close();
    case ShapeKind.ellipse:
      // Four cubics, each close to a quarter of the ellipse, as the writer
      // draws them.
      const k = 0.5523;
      final cx = (left + right) / 2, cy = (bottom + top) / 2;
      final rx = (right - left) / 2, ry = (top - bottom) / 2;
      path
        ..moveTo(cx + rx, cy)
        ..cubicTo(cx + rx, cy + k * ry, cx + k * rx, cy + ry, cx, cy + ry)
        ..cubicTo(cx - k * rx, cy + ry, cx - rx, cy + k * ry, cx - rx, cy)
        ..cubicTo(cx - rx, cy - k * ry, cx - k * rx, cy - ry, cx, cy - ry)
        ..cubicTo(cx + k * rx, cy - ry, cx + rx, cy - k * ry, cx + rx, cy)
        ..close();
  }
  return path;
}

Path _dashed(Path source, double dash, double gap) {
  final out = Path();
  for (final metric in source.computeMetrics()) {
    for (var d = 0.0; d < metric.length; d += dash + gap) {
      final end = math.min(d + dash, metric.length);
      out.addPath(metric.extractPath(d, end), Offset.zero);
    }
  }
  return out;
}
