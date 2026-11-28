// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';

import 'outline.dart';

/// One visible centreline piece and its interpolated width at each point.
typedef StrokePiece = ({List<PdfPoint> points, List<double> widths});

/// Splits a centreline and its per-point [widths] by arc length.
///
/// The pattern starts at the first point. Dashes are three times [baseWidth]
/// and gaps are twice [baseWidth], measured along the centreline before caps.
/// Dots are single-point pieces spaced two times [baseWidth] apart. Pass
/// these to [strokeOutline] with round caps to draw circles.
/// Solid pieces reuse the input lists. An empty stroke yields no pieces.
List<StrokePiece> splitStroke(
  List<PdfPoint> points,
  List<double> widths,
  InkLineStyle style,
  double baseWidth,
) {
  assert(points.length == widths.length);
  if (points.isEmpty) return [];
  if (points.length == 1 ||
      style == InkLineStyle.solid ||
      !baseWidth.isFinite ||
      baseWidth <= 0) {
    return [(points: points, widths: widths)];
  }

  final dotted = style == InkLineStyle.dotted;
  final gap = 2 * baseWidth;
  final dash = 3 * baseWidth;
  final pieces = <StrokePiece>[];
  var active = (points: [points.first], widths: [widths.first]);
  var drawing = !dotted;
  if (dotted) pieces.add(active);

  var distance = 0.0;
  var nextCut = dotted ? gap : dash;
  for (var i = 1; i < points.length; i++) {
    final a = points[i - 1], b = points[i];
    final dx = b.x - a.x, dy = b.y - a.y;
    final length = math.sqrt(dx * dx + dy * dy);
    final end = distance + length;
    if (!end.isFinite) return [(points: points, widths: widths)];
    while (nextCut <= end) {
      final t = (nextCut - distance) / length;
      final point = nextCut == end ? b : PdfPoint(a.x + dx * t, a.y + dy * t);
      final width = nextCut == end
          ? widths[i]
          : widths[i - 1] + (widths[i] - widths[i - 1]) * t;
      if (dotted) {
        pieces.add((points: [point], widths: [width]));
      } else if (drawing) {
        active.points.add(point);
        active.widths.add(width);
        pieces.add(active);
        drawing = false;
      } else {
        active = (points: [point], widths: [width]);
        drawing = true;
      }
      final following = nextCut + (drawing ? dash : gap);
      if (following <= nextCut) return pieces;
      nextCut = following;
    }
    if (drawing && active.points.last != b) {
      active.points.add(b);
      active.widths.add(widths[i]);
    } else if (drawing) {
      active.widths.last = math.max(active.widths.last, widths[i]);
    }
    distance = end;
  }
  // A stroke ending exactly at the next dash start has no visible dash there.
  if (drawing && (active.points.length > 1 || pieces.isEmpty)) {
    pieces.add(active);
  }
  return pieces;
}

/// Connects the first and last samples, keeping their pressures when present.
///
/// Missing pressures give a constant-width stroke. An empty input has no
/// line, and a single sample gives a line with coincident endpoints.
InkStroke? straightLineStroke(
  List<PdfPoint> points, {
  List<double>? pressures,
}) {
  assert(pressures == null || pressures.length == points.length);
  if (points.isEmpty) return null;
  return InkStroke([
    points.first,
    points.last,
  ], pressures: pressures == null ? null : [pressures.first, pressures.last]);
}
