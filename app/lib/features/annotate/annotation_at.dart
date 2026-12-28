// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_ink/doxa_ink.dart';

import 'markup_input.dart' show quadDistance;

/// The annotation a tap at [point] selects (FR-MARK-005, #280): the
/// nearest of [annotations] within [reach], both in PDF user space of
/// their page. Text markup counts from its quads; Doxa's ink from the
/// visible edge of its strokes, locked or not: a tap on locked ink opens
/// the menu that unlocks it (FR-ANNO-008), though the lasso never holds
/// it; Doxa's stamps and text boxes from anywhere inside their rectangle;
/// Doxa's shapes from their outline, and from inside when they are filled.
/// Of annotations
/// at the same distance (the tap inside several), the last, which is drawn
/// on top.
Annotation? annotationAt(
  List<Annotation> annotations,
  PdfPoint point,
  double reach,
) {
  Annotation? best;
  var bestDistance = double.infinity;
  for (final annotation in annotations.reversed) {
    final distance = _distance(annotation, point);
    if (distance != null && distance <= reach && distance < bestDistance) {
      best = annotation;
      bestDistance = distance;
    }
  }
  return best;
}

double? _distance(Annotation annotation, PdfPoint point) {
  switch (annotation) {
    case TextMarkup(:final quads):
      return quads
          .map((quad) => quadDistance(quad, point))
          .fold<double>(double.infinity, math.min);
    case InkAnnotation(byDoxa: true):
      if (annotation.fill != null &&
          polygonContains(annotation.strokes.single.points, point)) {
        return 0;
      }
      var nearest = arrowHeadDistance(annotation, point);
      for (final stroke in annotation.strokes) {
        final widths = strokeWidths(stroke, annotation.width, annotation.tool);
        final centre = distanceToPolyline(point.x, point.y, [
          for (final p in stroke.points) InkSample(p.x, p.y, 0, 0),
          ?closingSample(annotation, stroke),
        ]);
        nearest = math.min(
          nearest,
          math.max(0.0, centre - widths.fold<double>(0, math.max) / 2),
        );
      }
      return nearest;
    // A stamp (FR-NOTE-006) or a text box (FR-NOTE-003) covers its whole
    // rectangle.
    case StampAnnotation(byDoxa: true, :final rect) ||
        TextBoxAnnotation(byDoxa: true, :final rect):
      final r = rect.normalized();
      final dx = math.max(0.0, math.max(r.left - point.x, point.x - r.right));
      final dy = math.max(0.0, math.max(r.bottom - point.y, point.y - r.top));
      return math.sqrt(dx * dx + dy * dy);
    // Inside an unfilled shape is the page's own text (FR-NOTE-004).
    case ShapeAnnotation(byDoxa: true, :final fill):
      if (fill != null && polygonContains(shapeOutline(annotation), point)) {
        return 0;
      }
      return shapeOutlineDistance(annotation, point);
    default:
      return null;
  }
}

/// Distance from [point] to the visible edge of the outline of [shape], in
/// PDF user space; its fill does not count.
double shapeOutlineDistance(ShapeAnnotation shape, PdfPoint point) {
  final outline = shapeOutline(shape);
  final centre = distanceToPolyline(point.x, point.y, [
    for (final p in [...outline, outline.first]) InkSample(p.x, p.y, 0, 0),
  ]);
  return math.max(0, centre - shape.width / 2);
}

/// Points along the middle of the outline of [shape], in order and evenly
/// spread, in PDF user space.
List<PdfPoint> shapeOutline(ShapeAnnotation shape) {
  const perSide = 16;
  final r = shape.rect.normalized();
  final inset = shape.width / 2;
  final left = r.left + inset, right = r.right - inset;
  final bottom = r.bottom + inset, top = r.top - inset;
  switch (shape.kind) {
    case ShapeKind.rectangle:
      final corners = [
        PdfPoint(left, bottom),
        PdfPoint(right, bottom),
        PdfPoint(right, top),
        PdfPoint(left, top),
      ];
      return [
        for (final (i, a) in corners.indexed)
          for (var step = 0; step < perSide; step++)
            PdfPoint(
              a.x + (corners[(i + 1) % 4].x - a.x) * step / perSide,
              a.y + (corners[(i + 1) % 4].y - a.y) * step / perSide,
            ),
      ];
    case ShapeKind.ellipse:
      const count = 4 * perSide;
      return [
        for (var i = 0; i < count; i++)
          PdfPoint(
            (left + right) / 2 +
                (right - left) / 2 * math.cos(2 * math.pi * i / count),
            (bottom + top) / 2 +
                (top - bottom) / 2 * math.sin(2 * math.pi * i / count),
          ),
      ];
  }
}

/// The first corner of a polygon again, for the edge that closes it, which
/// its points leave out (ADR-0021); null for other ink.
InkSample? closingSample(InkAnnotation ink, InkStroke stroke) {
  if (ink.shape != InkShape.polygon) return null;
  final first = stroke.points.first;
  return InkSample(first.x, first.y, 0, 0);
}

/// Distance to the filled head of an arrow in PDF user space.
double arrowHeadDistance(InkAnnotation ink, PdfPoint point) {
  if (ink.shape != InkShape.arrow) return double.infinity;
  final points = ink.strokes.single.points;
  final arrow = arrowGeometry(
    points.first,
    points.last,
    ink.width,
    arrowTip: ink.arrowTip,
    bothEnds: ink.bothEnds,
  );
  var nearest = double.infinity;
  if (arrow != null) {
    for (final contour in arrow.contours) {
      if (polygonContains(contour, point)) return 0;
      nearest = math.min(
        nearest,
        distanceToPolyline(point.x, point.y, [
          for (final p in contour) InkSample(p.x, p.y, 0, 0),
          InkSample(contour.first.x, contour.first.y, 0, 0),
        ]),
      );
    }
  }
  return nearest;
}
