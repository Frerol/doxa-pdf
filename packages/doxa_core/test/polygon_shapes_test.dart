// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';
import 'package:test/test.dart';

PdfRect _bounds(List<PdfPoint> points) {
  var left = points.first.x;
  var right = points.first.x;
  var bottom = points.first.y;
  var top = points.first.y;
  for (final point in points.skip(1)) {
    if (point.x < left) left = point.x;
    if (point.x > right) right = point.x;
    if (point.y < bottom) bottom = point.y;
    if (point.y > top) top = point.y;
  }
  return PdfRect(left, bottom, right, top);
}

void _expectBounds(List<PdfPoint> points, PdfRect box) {
  final actual = _bounds(points);
  final expected = box.normalized();
  expect(actual.left, closeTo(expected.left, 1e-6));
  expect(actual.right, closeTo(expected.right, 1e-6));
  expect(actual.bottom, closeTo(expected.bottom, 1e-6));
  expect(actual.top, closeTo(expected.top, 1e-6));
}

void _expectLeftRightSymmetry(List<PdfPoint> points, double centerX) {
  for (final point in points) {
    final mirrorX = 2 * centerX - point.x;
    final found = points.any(
      (other) =>
          (other.x - mirrorX).abs() <= 1e-6 &&
          (other.y - point.y).abs() <= 1e-6,
    );
    expect(found, isTrue, reason: 'missing mirror of (${point.x}, ${point.y})');
  }
}

double _regularAspect(int sides, double startAngle) {
  final step = 2 * math.pi / sides;
  var minX = double.infinity;
  var maxX = -double.infinity;
  var minY = double.infinity;
  var maxY = -double.infinity;
  for (var i = 0; i < sides; i++) {
    final angle = startAngle + step * i;
    final x = math.cos(angle);
    final y = math.sin(angle);
    if (x < minX) minX = x;
    if (x > maxX) maxX = x;
    if (y < minY) minY = y;
    if (y > maxY) maxY = y;
  }
  return (maxX - minX) / (maxY - minY);
}

double _cross(PdfPoint origin, PdfPoint a, PdfPoint b) =>
    (a.x - origin.x) * (b.y - origin.y) - (a.y - origin.y) * (b.x - origin.x);

bool _segmentsCross(PdfPoint a, PdfPoint b, PdfPoint c, PdfPoint d) {
  final d1 = _cross(c, d, a);
  final d2 = _cross(c, d, b);
  final d3 = _cross(a, b, c);
  final d4 = _cross(a, b, d);
  return ((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) &&
      ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0));
}

bool _selfIntersects(List<PdfPoint> points) {
  final n = points.length;
  for (var i = 0; i < n; i++) {
    final a = points[i];
    final b = points[(i + 1) % n];
    for (var j = i + 1; j < n; j++) {
      if (j == i + 1 || (i == 0 && j == n - 1)) continue;
      final c = points[j];
      final d = points[(j + 1) % n];
      if (_segmentsCross(a, b, c, d)) return true;
    }
  }
  return false;
}

double _signedArea(List<PdfPoint> points) {
  var twiceArea = 0.0;
  for (var i = 0; i < points.length; i++) {
    final a = points[i];
    final b = points[(i + 1) % points.length];
    twiceArea += a.x * b.y - b.x * a.y;
  }
  return twiceArea / 2;
}

List<double> _turnAngles(List<PdfPoint> points) {
  final n = points.length;
  final turns = <double>[];
  for (var i = 0; i < n; i++) {
    final previous = points[(i - 1 + n) % n];
    final current = points[i];
    final next = points[(i + 1) % n];
    final incoming = math.atan2(current.y - previous.y, current.x - previous.x);
    final outgoing = math.atan2(next.y - current.y, next.x - current.x);
    var turn = outgoing - incoming;
    while (turn > math.pi) {
      turn -= 2 * math.pi;
    }
    while (turn < -math.pi) {
      turn += 2 * math.pi;
    }
    turns.add(turn);
  }
  return turns;
}

void main() {
  const wide = PdfRect(10, 20, 110, 60);
  const tall = PdfRect(10, 20, 60, 220);
  const swappedBoth = PdfRect(110, 60, 10, 20);
  const swappedX = PdfRect(110, 20, 10, 60);
  const swappedY = PdfRect(10, 60, 110, 20);

  test('point counts do not repeat the first point', () {
    const counts = {
      PolygonKind.diamond: 4,
      PolygonKind.triangle: 3,
      PolygonKind.trapezium: 4,
      PolygonKind.pentagon: 5,
      PolygonKind.hexagon: 6,
      PolygonKind.heptagon: 7,
      PolygonKind.octagon: 8,
    };
    for (final entry in counts.entries) {
      final points = polygonIn(entry.key, wide);
      expect(points, hasLength(entry.value));
      expect(points.last, isNot(points.first));
    }
    final cloud = polygonIn(PolygonKind.cloud, wide);
    expect(cloud.length, greaterThan(8));
    expect(cloud.length, lessThanOrEqualTo(400));
    expect(cloud.last, isNot(cloud.first));
  });

  test('bounding box matches wide, tall and swapped boxes', () {
    const boxes = [wide, tall, swappedBoth, swappedX, swappedY];
    for (final kind in PolygonKind.values) {
      for (final box in boxes) {
        _expectBounds(polygonIn(kind, box), box);
      }
    }
  });

  test('left-right symmetry about the box center', () {
    for (final kind in PolygonKind.values) {
      for (final box in [wide, tall, swappedBoth]) {
        final normalized = box.normalized();
        final centerX = (normalized.left + normalized.right) / 2;
        _expectLeftRightSymmetry(polygonIn(kind, box), centerX);
      }
    }
  });

  test('regular polygons have equal sides in natural proportions', () {
    final shapes = [
      (PolygonKind.triangle, 3, math.pi / 2),
      (PolygonKind.pentagon, 5, math.pi / 2),
      (PolygonKind.hexagon, 6, 0.0),
      (PolygonKind.heptagon, 7, math.pi / 2),
      (PolygonKind.octagon, 8, math.pi / 8),
    ];
    for (final (kind, sides, startAngle) in shapes) {
      final aspect = _regularAspect(sides, startAngle);
      const height = 100.0;
      final box = PdfRect(5, 7, 5 + aspect * height, 7 + height);
      final points = polygonIn(kind, box);
      final lengths = [
        for (var i = 0; i < points.length; i++)
          math.sqrt(
            math.pow(points[(i + 1) % points.length].x - points[i].x, 2) +
                math.pow(points[(i + 1) % points.length].y - points[i].y, 2),
          ),
      ];
      for (final length in lengths) {
        expect(length, closeTo(lengths.first, 1e-6));
      }
    }
  });

  test('outline never crosses itself', () {
    for (final kind in PolygonKind.values) {
      for (final box in [wide, tall]) {
        expect(
          _selfIntersects(polygonIn(kind, box)),
          isFalse,
          reason: '$kind in $box',
        );
      }
    }
  });

  test('cloud has inward notches and smooth arcs', () {
    final points = polygonIn(PolygonKind.cloud, const PdfRect(0, 0, 200, 200));
    expect(_signedArea(points), greaterThan(0));
    final turns = _turnAngles(points);
    final notches = turns.where((turn) => turn < -0.5).length;
    expect(notches, greaterThanOrEqualTo(4));
    expect(notches, lessThan(turns.length ~/ 4));

    final arcTurns = turns.where((turn) => turn >= -0.5);
    for (final turn in arcTurns) {
      expect(turn.abs(), lessThan(0.25));
    }
    final smooth = turns.where((turn) => turn.abs() < 0.25).length;
    expect(smooth, greaterThan(turns.length * 0.8));
  });

  test('degenerate boxes produce finite points on the box', () {
    const boxes = [
      PdfRect(5, 5, 5, 20),
      PdfRect(5, 5, 20, 5),
      PdfRect(5, 5, 5, 5),
      PdfRect(5, 20, 5, 5),
      PdfRect(20, 5, 5, 5),
    ];
    for (final kind in PolygonKind.values) {
      for (final box in boxes) {
        final points = polygonIn(kind, box);
        expect(points, isNotEmpty);
        for (final point in points) {
          expect(point.x.isNaN, isFalse);
          expect(point.y.isNaN, isFalse);
          expect(box.normalized().contains(point), isTrue);
        }
        _expectBounds(points, box);
      }
    }
  });
}
