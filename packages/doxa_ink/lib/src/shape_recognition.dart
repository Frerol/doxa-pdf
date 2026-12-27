// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';

import 'ink_sample.dart';

/// A shape a held stroke snaps to (FR-INK-010). Coordinates are in the
/// stroke's space (PDF user space for the app).
sealed class RecognizedShape {
  const RecognizedShape();

  /// The mean distance from the stroke to the shape, relative to the
  /// shape's size: the lower, the better the fit.
  double get error;
}

final class LineShape extends RecognizedShape {
  const LineShape(this.start, this.end, {required this.error});
  final PdfPoint start;
  final PdfPoint end;
  @override
  final double error;
}

/// A line whose head was drawn in the same stroke, at [tip].
final class ArrowShape extends RecognizedShape {
  const ArrowShape(
    this.tail,
    this.tip, {
    required this.headLength,
    required this.error,
  });
  final PdfPoint tail;
  final PdfPoint tip;

  /// How far the drawn head reaches back from the tip.
  final double headLength;
  @override
  final double error;
}

/// A rectangle, possibly rotated by [angle] (radians, counterclockwise).
final class RectangleShape extends RecognizedShape {
  const RectangleShape({
    required this.centre,
    required this.halfWidth,
    required this.halfHeight,
    required this.angle,
    required this.error,
  });
  final PdfPoint centre;
  final double halfWidth;
  final double halfHeight;
  final double angle;
  @override
  final double error;

  /// The corners, counterclockwise from (−halfWidth, −halfHeight).
  List<PdfPoint> get corners => [
    for (final (x, y) in [
      (-halfWidth, -halfHeight),
      (halfWidth, -halfHeight),
      (halfWidth, halfHeight),
      (-halfWidth, halfHeight),
    ])
      _rotate(x, y, angle, centre),
  ];
}

/// Three straight sides at any angle.
final class TriangleShape extends RecognizedShape {
  const TriangleShape(this.corners, {required this.error});

  /// The three corners, counterclockwise.
  final List<PdfPoint> corners;
  @override
  final double error;
}

/// An ellipse with radii [rx] along [angle] and [ry] across it; a circle
/// when they are equal.
final class EllipseShape extends RecognizedShape {
  const EllipseShape({
    required this.centre,
    required this.rx,
    required this.ry,
    required this.angle,
    required this.error,
  });
  final PdfPoint centre;
  final double rx;
  final double ry;
  final double angle;
  @override
  final double error;

  bool get isCircle => rx == ry;
}

/// The largest relative error a shape may have and still be recognized.
const shapeMaxError = 0.1;

/// A line deviates from straight by at most this share of its length.
const lineMaxDeviation = 0.08;

/// How much of a stroke's length may be a slip at either end, as the pen
/// lands, comes to rest or lifts: a small hook there is not part of the
/// shape. At least [endSlipLength] points (1.4 mm) of a line count as one.
const endSlip = 0.1;
const endSlipLength = 4.0;

/// How far from a right angle the corners of a hand-drawn rectangle may be,
/// in radians (22.5°). More would take a trapezium for a rectangle.
const cornerSlack = math.pi / 8;

/// Opposite sides of a hand-drawn rectangle are at least this alike.
const sideRatio = 0.6;

/// The sharpest corner of a triangle, in radians (20°): a sharper one is a
/// stroke that doubles back.
const minTriangleCorner = math.pi / 9;

/// Three free corners come close to many round or cut shapes, a heart or a
/// trapezium. So the sides of a triangle must be straight between their
/// corners, bowing at most this share of their length, and it must enclose
/// what was drawn, give or take this share of its area.
const triangleMaxBow = 0.07;
const triangleAreaSlack = 0.18;

/// A stroke is closed when its ends are this close, as a share of its
/// length.
const closedGap = 0.2;

/// Ellipses with radii this close become circles.
const circleRatio = 0.9;

/// Recognizes the shape of a held [stroke], or returns null when no shape
/// fits well: such strokes stay ink (FR-INK-010).
///
/// Open strokes can be a line or an arrow (a line with its head drawn on
/// at the end); closed ones a rectangle or an ellipse. Among the shapes
/// that fit, the one closest to the stroke wins. Scribbles, open curves
/// and handwriting fit none.
RecognizedShape? recognizeShape(List<InkSample> stroke) {
  final raw = [
    for (final s in stroke)
      if (s.x.isFinite && s.y.isFinite) PdfPoint(s.x, s.y),
  ];
  if (raw.length < 3) return null;
  // Tremor of a fraction of the stroke's size would add to its length as
  // much as its shape does: keep a sample only once it has moved on.
  final steady = _steady(raw, _diagonal(raw) / 50);
  if (steady.length < 3) return null;
  final length = _length(steady);
  if (length < 8) return null;
  // Even spacing, so dense samples where the pen slowed do not weigh more.
  final points = _resample(steady, length / 64);
  // The head of an arrow would pass for a slip at the end of a line.
  final arrow = _arrow(points);
  if (arrow != null) return arrow;
  // The least trimmed stroke that is a shape: ends slip only a little.
  for (final (start, end) in _endSlips) {
    final part = points.sublist(
      (start * points.length).round(),
      points.length - (end * points.length).round(),
    );
    if (part.length < 3) continue;
    final shape = _shapeOf(part);
    if (shape != null) return shape;
  }
  return null;
}

/// Shares of the stroke to leave out at its start and its end, the smallest
/// sums first.
final _endSlips = [
  for (final start in _slipSteps)
    for (final end in _slipSteps)
      if (start + end <= 1.5 * endSlip) (start, end),
]..sort((a, b) => (a.$1 + a.$2).compareTo(b.$1 + b.$2));
const _slipSteps = [0.0, endSlip / 3, endSlip * 2 / 3, endSlip];

RecognizedShape? _shapeOf(List<PdfPoint> points) {
  final length = _length(points);
  final closed = _distance(points.first, points.last) <= closedGap * length;
  if (!closed) return _line(points, length);
  final candidates = <RecognizedShape>[
    ?_rectangle(points, length),
    ?_ellipse(points, length),
    ?_triangle(points, length),
  ]..sort((a, b) => a.error.compareTo(b.error));
  return candidates.firstOrNull;
}

LineShape? _line(List<PdfPoint> stroke, double strokeLength) {
  final points = _withoutSlip(stroke);
  final length = _length(points);
  final a = points.first, b = points.last;
  final chord = _distance(a, b);
  // A stroke that doubles back is not a line.
  if (chord < 0.9 * length) return null;
  final deviation = _meanDistanceToSegment(points, a, b) / chord;
  final worst = points.map((p) => _distanceToSegment(p, a, b)).reduce(math.max);
  if (worst / chord > lineMaxDeviation) return null;
  return LineShape(a, b, error: deviation);
}

/// [points] up to the one farthest from the start, when what follows stays
/// within the pen's slip as it comes to rest.
List<PdfPoint> _withoutSlip(List<PdfPoint> points) {
  var end = 0;
  for (var i = 1; i < points.length; i++) {
    if (_distance(points.first, points[i]) >
        _distance(points.first, points[end])) {
      end = i;
    }
  }
  final slip = math.max(
    endSlipLength,
    endSlip * _distance(points.first, points[end]),
  );
  final rest = points.skip(end + 1);
  return rest.every((p) => _distance(p, points[end]) <= slip)
      ? points.sublist(0, end + 1)
      : points;
}

ArrowShape? _arrow(List<PdfPoint> points) {
  final tail = points.first;
  // The tip is about the point farthest from the tail.
  var tipIndex = 0;
  var farthest = 0.0;
  for (var i = 0; i < points.length; i++) {
    final d = _distance(tail, points[i]);
    if (d > farthest) {
      farthest = d;
      tipIndex = i;
    }
  }
  // The head may come back to the tip: the tip is where the stroke first
  // turns back along the shaft, not a later return.
  final far = points[tipIndex];
  final ux = (far.x - tail.x) / farthest, uy = (far.y - tail.y) / farthest;
  double progress(PdfPoint p) => (p.x - tail.x) * ux + (p.y - tail.y) * uy;
  var top = 0;
  for (var i = 1; i < points.length; i++) {
    if (progress(points[i]) >= progress(points[top])) {
      top = i;
    } else if (progress(points[i]) < progress(points[top]) - 0.04 * farthest) {
      break;
    }
  }
  tipIndex = top;
  if (tipIndex == points.length - 1 || tipIndex < 2) return null;
  final tip = points[tipIndex];
  final shaft = points.sublist(0, tipIndex + 1);
  final shaftLength = _distance(tail, tip);
  final worst = shaft
      .map((p) => _distanceToSegment(p, tail, tip))
      .reduce(math.max);
  if (worst / shaftLength > lineMaxDeviation) return null;
  // The head: after the tip, short, near the tip, and going back.
  final head = points.sublist(tipIndex + 1);
  final headPath = _length([tip, ...head]);
  if (headPath < 0.1 * shaftLength || headPath > 0.8 * shaftLength) {
    return null;
  }
  final dx = (tip.x - tail.x) / shaftLength;
  final dy = (tip.y - tail.y) / shaftLength;
  var reach = 0.0;
  for (final p in head) {
    final back = (tip.x - p.x) * dx + (tip.y - p.y) * dy;
    if (back < -0.05 * shaftLength) return null; // Goes past the tip.
    reach = math.max(reach, _distance(p, tip));
  }
  if (reach > 0.4 * shaftLength || reach < 0.05 * shaftLength) return null;
  // A head has a barb on each side of the shaft; a hook at the end of a line
  // goes to one side only.
  final sides = [for (final p in head) (p.x - tip.x) * dy - (p.y - tip.y) * dx];
  final barb = 0.03 * shaftLength;
  if (sides.reduce(math.max) < barb || sides.reduce(math.min) > -barb) {
    return null;
  }
  // The barbs leave the shaft on a slant, not along it.
  final last = head.last;
  final along = ((tip.x - last.x) * dx + (tip.y - last.y) * dy).abs();
  final across = ((tip.x - last.x) * dy - (tip.y - last.y) * dx).abs();
  if (across < 0.25 * along) return null;
  return ArrowShape(
    tail,
    tip,
    headLength: reach,
    error: _meanDistanceToSegment(shaft, tail, tip) / shaftLength,
  );
}

/// The rectangle a hand meant by [points]: its four corners are found
/// first, so the sides may lean and the whole may be turned.
RectangleShape? _rectangle(List<PdfPoint> points, double length) {
  final corners = _corners(points, 4);
  if (corners == null) return null;
  final sides = [
    for (var i = 0; i < 4; i++)
      PdfPoint(
        corners[(i + 1) % 4].x - corners[i].x,
        corners[(i + 1) % 4].y - corners[i].y,
      ),
  ];
  double size(PdfPoint v) => math.sqrt(v.x * v.x + v.y * v.y);
  for (var i = 0; i < 4; i++) {
    final a = sides[i], b = sides[(i + 1) % 4], opposite = sides[(i + 2) % 4];
    final turn = math.atan2(a.x * b.y - a.y * b.x, a.x * b.x + a.y * b.y);
    if ((turn.abs() - math.pi / 2).abs() > cornerSlack) return null;
    final (one, other) = (size(a), size(opposite));
    if (math.min(one, other) < sideRatio * math.max(one, other)) return null;
  }
  // One time round, not a scribble or a spiral.
  final perimeter = sides.map(size).reduce((a, b) => a + b);
  if (length < 0.8 * perimeter || length > 1.3 * perimeter) return null;
  final outline = [...corners, corners.first];
  final scale = perimeter / 8;
  final error =
      points
          .map(
            (p) => [
              for (var i = 0; i < 4; i++)
                _distanceToSegment(p, outline[i], outline[i + 1]),
            ].reduce(math.min),
          )
          .reduce((a, b) => a + b) /
      points.length /
      scale;
  if (error > shapeMaxError) return null;
  // The four sides agree on one direction: each counts by its length.
  var ux = 0.0, uy = 0.0;
  for (final (i, side) in sides.indexed) {
    // Turned back by the quarter turns before it.
    final v = switch (i) {
      0 => side,
      1 => PdfPoint(side.y, -side.x),
      2 => PdfPoint(-side.x, -side.y),
      _ => PdfPoint(-side.y, side.x),
    };
    ux += v.x;
    uy += v.y;
  }
  // Within (−45°, 45°]: a rectangle turned a quarter is the same outline.
  final direction = math.atan2(uy, ux);
  final angle = direction - (direction / (math.pi / 2)).round() * (math.pi / 2);
  final cos = math.cos(angle), sin = math.sin(angle);
  final level = [
    for (final p in points)
      PdfPoint(p.x * cos + p.y * sin, p.y * cos - p.x * sin),
  ];
  final corner = [
    for (final p in corners)
      PdfPoint(p.x * cos + p.y * sin, p.y * cos - p.x * sin),
  ];
  final xs = [for (final p in corner) p.x]..sort();
  final ys = [for (final p in corner) p.y]..sort();
  // Each side goes through the middle of the points drawn for it: the
  // corners themselves are cut a little by a hand and by the resampling.
  final edges = [
    (xs[0] + xs[1]) / 2,
    (xs[2] + xs[3]) / 2,
    (ys[0] + ys[1]) / 2,
    (ys[2] + ys[3]) / 2,
  ];
  final sums = [0.0, 0.0, 0.0, 0.0], counts = [0, 0, 0, 0];
  for (final p in level) {
    var nearest = 0;
    for (var i = 1; i < 4; i++) {
      double off(int i) => ((i < 2 ? p.x : p.y) - edges[i]).abs();
      if (off(i) < off(nearest)) nearest = i;
    }
    sums[nearest] += nearest < 2 ? p.x : p.y;
    counts[nearest]++;
  }
  if (counts.contains(0)) return null;
  final [left, right, bottom, top] = [
    for (var i = 0; i < 4; i++) sums[i] / counts[i],
  ];
  final x = (left + right) / 2, y = (bottom + top) / 2;
  return RectangleShape(
    centre: PdfPoint(x * cos - y * sin, x * sin + y * cos),
    halfWidth: (right - left) / 2,
    halfHeight: (top - bottom) / 2,
    angle: angle,
    error: error,
  );
}

/// The triangle a hand meant by [points]: a line through the points of each
/// side, meeting at the corners, which a hand rounds or cuts.
TriangleShape? _triangle(List<PdfPoint> points, double length) {
  final rough = _corners(points, 3);
  if (rough == null) return null;
  final sides = [<PdfPoint>[], <PdfPoint>[], <PdfPoint>[]];
  for (final p in points) {
    double off(int i) => _distanceToSegment(p, rough[i], rough[(i + 1) % 3]);
    var nearest = 0;
    for (var i = 1; i < 3; i++) {
      if (off(i) < off(nearest)) nearest = i;
    }
    sides[nearest].add(p);
  }
  if (sides.any((side) => side.length < 3)) return null;
  final lines = [for (final side in sides) _fitLine(side)];
  final corners = <PdfPoint>[];
  for (var i = 0; i < 3; i++) {
    final corner = _crossing(lines[(i + 2) % 3], lines[i]);
    if (corner == null) return null;
    corners.add(corner);
  }
  final sizes = [
    for (var i = 0; i < 3; i++) _distance(corners[i], corners[(i + 1) % 3]),
  ];
  final perimeter = sizes.reduce((a, b) => a + b);
  for (var i = 0; i < 3; i++) {
    final a = sizes[i], b = sizes[(i + 2) % 3], across = sizes[(i + 1) % 3];
    if (a == 0 || b == 0) return null;
    final cosine = (a * a + b * b - across * across) / (2 * a * b);
    if (cosine > math.cos(minTriangleCorner)) return null;
  }
  // One time round, as for a rectangle.
  if (length < 0.8 * perimeter || length > 1.3 * perimeter) return null;
  var sum = 0.0;
  for (final p in points) {
    sum += [
      for (var i = 0; i < 3; i++)
        _distanceToSegment(p, corners[i], corners[(i + 1) % 3]),
    ].reduce(math.min);
  }
  final error = sum / points.length / (perimeter / 6);
  if (error > shapeMaxError) return null;
  for (final (i, side) in sides.indexed) {
    final a = corners[i], b = corners[(i + 1) % 3];
    for (final p in side) {
      final along =
          ((p.x - a.x) * (b.x - a.x) + (p.y - a.y) * (b.y - a.y)) /
          (sizes[i] * sizes[i]);
      // A hand rounds the corners themselves.
      if (along < 0.2 || along > 0.8) continue;
      if (_distanceToSegment(p, a, b) > triangleMaxBow * sizes[i]) return null;
    }
  }
  final drawn = _area(_convexHull(points)) / _area(corners);
  if ((drawn - 1).abs() > triangleAreaSlack) return null;
  return TriangleShape(corners, error: error);
}

double _area(List<PdfPoint> polygon) {
  var twice = 0.0;
  for (final (i, a) in polygon.indexed) {
    final b = polygon[(i + 1) % polygon.length];
    twice += a.x * b.y - b.x * a.y;
  }
  return twice.abs() / 2;
}

/// The line closest to [points]: a point on it and its direction.
(PdfPoint, PdfPoint) _fitLine(List<PdfPoint> points) {
  final n = points.length;
  final cx = points.map((p) => p.x).reduce((a, b) => a + b) / n;
  final cy = points.map((p) => p.y).reduce((a, b) => a + b) / n;
  var xx = 0.0, yy = 0.0, xy = 0.0;
  for (final p in points) {
    final dx = p.x - cx, dy = p.y - cy;
    xx += dx * dx;
    yy += dy * dy;
    xy += dx * dy;
  }
  final angle = math.atan2(2 * xy, xx - yy) / 2;
  return (PdfPoint(cx, cy), PdfPoint(math.cos(angle), math.sin(angle)));
}

/// Where two lines, as [_fitLine] gives them, meet; null when parallel.
PdfPoint? _crossing((PdfPoint, PdfPoint) one, (PdfPoint, PdfPoint) other) {
  final (p, d) = one;
  final (q, e) = other;
  final cross = d.x * e.y - d.y * e.x;
  if (cross.abs() < 1e-6) return null;
  final t = ((q.x - p.x) * e.y - (q.y - p.y) * e.x) / cross;
  return PdfPoint(p.x + t * d.x, p.y + t * d.y);
}

/// The [count] corners of the convex hull of [points] that matter most,
/// counterclockwise: the hull loses the corner that adds the least area
/// until they are left.
List<PdfPoint>? _corners(List<PdfPoint> points, int count) {
  final hull = _convexHull(points);
  while (hull.length > count) {
    var least = 0;
    var leastArea = double.infinity;
    for (var i = 0; i < hull.length; i++) {
      final a = hull[(i - 1 + hull.length) % hull.length];
      final b = hull[i], c = hull[(i + 1) % hull.length];
      final area = ((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x))
          .abs();
      if (area < leastArea) {
        leastArea = area;
        least = i;
      }
    }
    hull.removeAt(least);
  }
  return hull.length == count ? hull : null;
}

EllipseShape? _ellipse(List<PdfPoint> points, double length) {
  final n = points.length;
  final cx = points.map((p) => p.x).reduce((a, b) => a + b) / n;
  final cy = points.map((p) => p.y).reduce((a, b) => a + b) / n;
  var sxx = 0.0, syy = 0.0, sxy = 0.0;
  for (final p in points) {
    final x = p.x - cx, y = p.y - cy;
    sxx += x * x;
    syy += y * y;
    sxy += x * y;
  }
  sxx /= n;
  syy /= n;
  sxy /= n;
  // The main axis of the points (principal component).
  final angle = 0.5 * math.atan2(2 * sxy, sxx - syy);
  final c = math.cos(-angle), s = math.sin(-angle);
  final local = [
    for (final p in points)
      ((p.x - cx) * c - (p.y - cy) * s, (p.x - cx) * s + (p.y - cy) * c),
  ];
  // The radii and centre from the extent along each axis: points spaced
  // by arc length crowd the flatter sides, which would bias an average.
  var minX = double.infinity, maxX = -double.infinity;
  var minY = double.infinity, maxY = -double.infinity;
  for (final (x, y) in local) {
    minX = math.min(minX, x);
    maxX = math.max(maxX, x);
    minY = math.min(minY, y);
    maxY = math.max(maxY, y);
  }
  var rx = (maxX - minX) / 2, ry = (maxY - minY) / 2;
  final mx = (minX + maxX) / 2, my = (minY + maxY) / 2;
  final centre = _rotate(mx, my, angle, PdfPoint(cx, cy));
  final centred = [for (final (x, y) in local) (x - mx, y - my)];
  if (rx <= 0 || ry <= 0) return null;
  var shapeAngle = angle;
  if (math.min(rx, ry) / math.max(rx, ry) >= circleRatio) {
    rx = ry = (rx + ry) / 2;
    shapeAngle = 0;
  }
  // Ramanujan's perimeter.
  final h = math.pow(rx - ry, 2) / math.pow(rx + ry, 2);
  final perimeter =
      math.pi * (rx + ry) * (1 + 3 * h / (10 + math.sqrt(4 - 3 * h)));
  if (length < 0.8 * perimeter || length > 1.3 * perimeter) return null;
  final size = (rx + ry) / 2;
  var total = 0.0;
  for (final (x, y) in centred) {
    final r = math.sqrt(math.pow(x / rx, 2) + math.pow(y / ry, 2));
    total += (r - 1).abs() * size;
  }
  final error = total / n / size;
  if (error > shapeMaxError) return null;
  return EllipseShape(
    centre: centre,
    rx: rx,
    ry: ry,
    angle: shapeAngle,
    error: error,
  );
}

PdfPoint _rotate(double x, double y, double angle, PdfPoint origin) {
  final c = math.cos(angle), s = math.sin(angle);
  return PdfPoint(origin.x + x * c - y * s, origin.y + x * s + y * c);
}

double _diagonal(List<PdfPoint> points) {
  var minX = double.infinity, maxX = -double.infinity;
  var minY = double.infinity, maxY = -double.infinity;
  for (final p in points) {
    minX = math.min(minX, p.x);
    maxX = math.max(maxX, p.x);
    minY = math.min(minY, p.y);
    maxY = math.max(maxY, p.y);
  }
  return math.sqrt(math.pow(maxX - minX, 2) + math.pow(maxY - minY, 2));
}

/// [points] without the samples closer than [step] to the last one kept;
/// the last point always stays.
List<PdfPoint> _steady(List<PdfPoint> points, double step) {
  final out = [points.first];
  for (final p in points.skip(1)) {
    if (_distance(out.last, p) >= step) out.add(p);
  }
  if (out.last != points.last) {
    if (out.length > 1 && _distance(out.last, points.last) < step) {
      out.removeLast();
    }
    out.add(points.last);
  }
  return out;
}

double _distance(PdfPoint a, PdfPoint b) =>
    math.sqrt(math.pow(a.x - b.x, 2) + math.pow(a.y - b.y, 2));

double _length(List<PdfPoint> points) {
  var total = 0.0;
  for (var i = 1; i < points.length; i++) {
    total += _distance(points[i - 1], points[i]);
  }
  return total;
}

double _distanceToSegment(PdfPoint p, PdfPoint a, PdfPoint b) {
  final dx = b.x - a.x, dy = b.y - a.y;
  final lengthSquared = dx * dx + dy * dy;
  if (lengthSquared == 0) return _distance(p, a);
  final t = (((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared).clamp(
    0.0,
    1.0,
  );
  return _distance(p, PdfPoint(a.x + t * dx, a.y + t * dy));
}

double _meanDistanceToSegment(List<PdfPoint> points, PdfPoint a, PdfPoint b) =>
    points.map((p) => _distanceToSegment(p, a, b)).reduce((x, y) => x + y) /
    points.length;

/// Points [step] apart along [points].
List<PdfPoint> _resample(List<PdfPoint> points, double step) {
  final out = [points.first];
  var carry = 0.0;
  for (var i = 1; i < points.length; i++) {
    var a = points[i - 1];
    final b = points[i];
    var segment = _distance(a, b);
    while (carry + segment >= step) {
      final t = (step - carry) / segment;
      a = PdfPoint(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t);
      out.add(a);
      segment = _distance(a, b);
      carry = 0;
    }
    carry += segment;
  }
  if (out.last != points.last) out.add(points.last);
  return out;
}

/// Andrew's monotone chain, counterclockwise.
List<PdfPoint> _convexHull(List<PdfPoint> points) {
  final sorted = [...points]
    ..sort((a, b) => a.x != b.x ? a.x.compareTo(b.x) : a.y.compareTo(b.y));
  double cross(PdfPoint o, PdfPoint a, PdfPoint b) =>
      (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x);
  final lower = <PdfPoint>[], upper = <PdfPoint>[];
  for (final p in sorted) {
    while (lower.length >= 2 &&
        cross(lower[lower.length - 2], lower.last, p) <= 0) {
      lower.removeLast();
    }
    lower.add(p);
  }
  for (final p in sorted.reversed) {
    while (upper.length >= 2 &&
        cross(upper[upper.length - 2], upper.last, p) <= 0) {
      upper.removeLast();
    }
    upper.add(p);
  }
  return [
    ...lower.sublist(0, lower.length - 1),
    ...upper.sublist(0, upper.length - 1),
  ];
}
