// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_ink/doxa_ink.dart';
import 'package:test/test.dart';

double _distanceToSegment(PdfPoint p, PdfPoint a, PdfPoint b) {
  final dx = b.x - a.x, dy = b.y - a.y;
  final t = (((p.x - a.x) * dx + (p.y - a.y) * dy) / (dx * dx + dy * dy)).clamp(
    0.0,
    1.0,
  );
  return math.sqrt(
    math.pow(p.x - (a.x + t * dx), 2) + math.pow(p.y - (a.y + t * dy), 2),
  );
}

/// The non-zero winding number of [polygon] around [p]: 0 is outside.
int _winding(List<PdfPoint> polygon, PdfPoint p) {
  var winding = 0;
  for (var i = 0; i < polygon.length; i++) {
    final a = polygon[i], b = polygon[(i + 1) % polygon.length];
    final cross = (b.x - a.x) * (p.y - a.y) - (p.x - a.x) * (b.y - a.y);
    if (a.y <= p.y) {
      if (b.y > p.y && cross > 0) winding++;
    } else if (b.y <= p.y && cross < 0) {
      winding--;
    }
  }
  return winding;
}

void main() {
  group('stroke widths (FR-INK-002, FR-INK-004)', () {
    final stroke = InkStroke(
      const [PdfPoint(0, 0), PdfPoint(1, 0), PdfPoint(2, 0)],
      pressures: const [0, 0.5, 1],
    );

    test('the pen follows pressure, never below the minimum share', () {
      expect(strokeWidths(stroke, 4, InkTool.pen), [
        4 * minPressureWidth,
        2,
        4,
      ]);
    });

    test('the highlighter and strokes without pressure keep one width', () {
      expect(strokeWidths(stroke, 4, InkTool.highlighter), [4, 4, 4]);
      expect(strokeWidths(InkStroke(stroke.points), 4, InkTool.pen), [4, 4, 4]);
    });
  });

  group('stroke outline', () {
    const line = [PdfPoint(0, 0), PdfPoint(50, 0), PdfPoint(100, 30)];

    test('every outline point lies at half the width from the centreline', () {
      final outline = strokeOutline(line, const [6, 6, 6]);
      for (final p in outline) {
        final d = math.min(
          _distanceToSegment(p, line[0], line[1]),
          _distanceToSegment(p, line[1], line[2]),
        );
        // Joins on the corner sit a little closer; never farther.
        expect(d, lessThanOrEqualTo(3 + 1e-9));
        expect(d, greaterThan(2));
      }
    });

    test('round caps reach past the ends; flat caps do not', () {
      double reach(List<PdfPoint> o) => o.map((p) => p.x).reduce(math.min);
      expect(reach(strokeOutline(line, const [6, 6, 6])), closeTo(-3, 0.1));
      expect(
        reach(strokeOutline(line, const [6, 6, 6], roundCaps: false)),
        closeTo(0, 1e-9),
      );
    });

    test('a dot is a circle or a square; repeated points are one point', () {
      const dot = [PdfPoint(10, 10), PdfPoint(10, 10)];
      final circle = strokeOutline(dot, const [2, 4]);
      for (final p in circle) {
        expect(
          math.sqrt(math.pow(p.x - 10, 2) + math.pow(p.y - 10, 2)),
          closeTo(2, 1e-9),
        );
      }
      expect(strokeOutline(dot, const [4, 4], roundCaps: false), hasLength(4));
    });
  });

  test('FR-INK-004 a hook at the start leaves no gap in a wide flat tip', () {
    // A stylus often shivers before it moves: tiny steps back and forth,
    // then a straight 12 pt highlighter stroke to the right.
    const hook = [
      PdfPoint(0, 0),
      PdfPoint(0.6, 0.3),
      PdfPoint(0.2, 0.1),
      PdfPoint(0.9, -0.2),
    ];
    final points = [...hook, for (var x = 2.0; x <= 60; x += 2) PdfPoint(x, 0)];
    final outline = strokeOutline(
      points,
      List.filled(points.length, 12),
      roundCaps: false,
    );
    expect(outline.every((p) => p.x.isFinite && p.y.isFinite), isTrue);
    // Everywhere inside the band, near the start included, is covered.
    for (var x = 1.0; x <= 58; x += 1) {
      for (final y in [-5.0, -2.5, 0.0, 2.5, 5.0]) {
        expect(
          _winding(outline, PdfPoint(x, y)),
          isNot(0),
          reason: 'gap at ($x, $y)',
        );
      }
    }
  });

  test('outline points stay finite when a step goes straight back', () {
    const points = [PdfPoint(0, 0), PdfPoint(10, 0), PdfPoint(0, 0)];
    final outline = strokeOutline(points, const [2, 2, 2]);
    expect(outline.every((p) => p.x.isFinite && p.y.isFinite), isTrue);
  });
}
