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

/// The pen slips a little as it comes to rest: this much at the end of a
/// line, in points (1.4 mm) or as a share of its length, is not part of it.
const restingSlip = 4.0;
const restingSlipShare = 0.04;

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
  final closed = _distance(steady.first, steady.last) <= closedGap * length;
  final candidates = <RecognizedShape>[
    if (!closed) ...[?_line(points, length), ?_arrow(points)],
    if (closed) ...[?_rectangle(points, length), ?_ellipse(points, length)],
  ];
  if (candidates.isEmpty) return null;
  candidates.sort((a, b) => a.error.compareTo(b.error));
  return candidates.first;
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
    restingSlip,
    restingSlipShare * _distance(points.first, points[end]),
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

RectangleShape? _rectangle(List<PdfPoint> points, double length) {
  final hull = _convexHull(points);
  if (hull.length < 3) return null;
  // The smallest box around the hull has a side along one hull edge.
  ({
    double area,
    double angle,
    double minX,
    double maxX,
    double minY,
    double maxY,
  })?
  best;
  for (var i = 0; i < hull.length; i++) {
    final a = hull[i], b = hull[(i + 1) % hull.length];
    final angle = math.atan2(b.y - a.y, b.x - a.x);
    final c = math.cos(-angle), s = math.sin(-angle);
    var minX = double.infinity, maxX = -double.infinity;
    var minY = double.infinity, maxY = -double.infinity;
    for (final p in hull) {
      final x = p.x * c - p.y * s, y = p.x * s + p.y * c;
      minX = math.min(minX, x);
      maxX = math.max(maxX, x);
      minY = math.min(minY, y);
      maxY = math.max(maxY, y);
    }
    final area = (maxX - minX) * (maxY - minY);
    if (best == null || area < best.area) {
      best = (
        area: area,
        angle: angle,
        minX: minX,
        maxX: maxX,
        minY: minY,
        maxY: maxY,
      );
    }
  }
  final box = best!;
  final hw = (box.maxX - box.minX) / 2, hh = (box.maxY - box.minY) / 2;
  if (hw <= 0 || hh <= 0) return null;
  final size = (hw + hh) / 2;
  // One time round, not a scribble or a spiral.
  final perimeter = 4 * (hw + hh);
  if (length < 0.8 * perimeter || length > 1.3 * perimeter) return null;
  // Keep the angle in (−45°, 45°], with the sides swapped to match.
  var angle = box.angle;
  var halfWidth = hw, halfHeight = hh;
  while (angle > math.pi / 4) {
    angle -= math.pi / 2;
    (halfWidth, halfHeight) = (halfHeight, halfWidth);
  }
  while (angle <= -math.pi / 4) {
    angle += math.pi / 2;
    (halfWidth, halfHeight) = (halfHeight, halfWidth);
  }
  final cx = (box.minX + box.maxX) / 2, cy = (box.minY + box.maxY) / 2;
  final centre = _rotate(cx, cy, box.angle, const PdfPoint(0, 0));
  final c = math.cos(-angle), s = math.sin(-angle);
  var total = 0.0;
  for (final p in points) {
    final x = (p.x - centre.x) * c - (p.y - centre.y) * s;
    final y = (p.x - centre.x) * s + (p.y - centre.y) * c;
    total += _distanceToBox(x, y, halfWidth, halfHeight);
  }
  final error = total / points.length / size;
  if (error > shapeMaxError) return null;
  return RectangleShape(
    centre: centre,
    halfWidth: halfWidth,
    halfHeight: halfHeight,
    angle: angle,
    error: error,
  );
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

/// From (x, y) to the outline of the box with half sides [hw] and [hh].
double _distanceToBox(double x, double y, double hw, double hh) {
  final dx = x.abs() - hw, dy = y.abs() - hh;
  if (dx <= 0 && dy <= 0) return math.min(-dx, -dy);
  return math.sqrt(math.pow(math.max(dx, 0), 2) + math.pow(math.max(dy, 0), 2));
}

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
