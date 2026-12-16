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
/// it; Doxa's stamps from anywhere inside their rectangle. Of annotations at the same distance (the tap inside several), the
/// last, which is drawn on top.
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
      var nearest = arrowHeadDistance(annotation, point);
      for (final stroke in annotation.strokes) {
        final widths = strokeWidths(stroke, annotation.width, annotation.tool);
        final centre = distanceToPolyline(point.x, point.y, [
          for (final p in stroke.points) InkSample(p.x, p.y, 0, 0),
        ]);
        nearest = math.min(
          nearest,
          math.max(0.0, centre - widths.fold<double>(0, math.max) / 2),
        );
      }
      return nearest;
    // A stamp covers its whole rectangle (FR-NOTE-006).
    case StampAnnotation(byDoxa: true, :final rect):
      final r = rect.normalized();
      final dx = math.max(0.0, math.max(r.left - point.x, point.x - r.right));
      final dy = math.max(0.0, math.max(r.bottom - point.y, point.y - r.top));
      return math.sqrt(dx * dx + dy * dy);
    default:
      return null;
  }
}

/// Distance to the filled head of an arrow in PDF user space.
double arrowHeadDistance(InkAnnotation ink, PdfPoint point) {
  if (ink.shape == InkShape.arrow) {
    final points = ink.strokes.single.points;
    if (arrowHead(points.first, points.last, ink.width) case final head?) {
      // A repeated corner lets the quad distance handle the triangle.
      return quadDistance(
        PdfQuad(head.tip, head.right, head.left, head.left),
        point,
      );
    }
  }
  return double.infinity;
}
