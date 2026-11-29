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

  group('corner coverage (FR-INK-002, FR-INK-004)', () {
    const zigzag = [
      PdfPoint(0, 0),
      PdfPoint(20, -12),
      PdfPoint(40, 12),
      PdfPoint(60, -12),
      PdfPoint(80, 0),
    ];
    final random = math.Random(42);
    final handwriting = [
      for (var i = 0; i <= 40; i++)
        PdfPoint(
          i * 3 + random.nextDouble() - 0.5,
          7 * math.sin(i * 0.8) + random.nextDouble() - 0.5,
        ),
    ];
    final cases = [
      for (final degrees in [30, 60, 90, 120, 150, 180])
        (
          '$degrees-degree turn',
          [
            const PdfPoint(-20, 0),
            const PdfPoint(0, 0),
            if (degrees == 180)
              const PdfPoint(-20, 0)
            else
              PdfPoint(
                20 * math.cos(degrees * math.pi / 180),
                20 * math.sin(degrees * math.pi / 180),
              ),
          ],
          const [4.0, 4.0, 4.0],
          true,
        ),
      ('zigzag', zigzag, List.filled(zigzag.length, 4.0), true),
      ('flat 12 pt zigzag', zigzag, List.filled(zigzag.length, 12.0), false),
      (
        'width change at a corner',
        const [PdfPoint(-20, 0), PdfPoint(0, 0), PdfPoint(0, -20)],
        const [1.0, 6.0, 6.0],
        true,
      ),
      (
        'seeded handwriting',
        handwriting,
        List.filled(handwriting.length, 2.0),
        true,
      ),
    ];

    for (final (name, points, widths, roundCaps) in cases) {
      final outline = strokeOutline(points, widths, roundCaps: roundCaps);
      test('$name stays within the maximum radius', () {
        final radius = widths.reduce(math.max) / 2;
        for (final p in outline) {
          final distance = [
            for (var i = 1; i < points.length; i++)
              _distanceToSegment(p, points[i - 1], points[i]),
          ].reduce(math.min);
          expect(distance, lessThanOrEqualTo(radius + 1e-6));
        }
      });

      test('$name fills the band without gaps', () {
        final radius = 0.9 * widths.reduce(math.min) / 2;

        void expectCovered(PdfPoint p) {
          expect(
            _winding(outline, p),
            isNot(0),
            reason: 'gap at (${p.x}, ${p.y})',
          );
        }

        for (var i = 1; i < points.length; i++) {
          final a = points[i - 1], b = points[i];
          final dx = b.x - a.x, dy = b.y - a.y;
          final length = math.sqrt(dx * dx + dy * dy);
          final steps = (length * 4 / radius).ceil();
          for (var j = 1; j < steps; j++) {
            final t = j / steps;
            for (var k = -8; k <= 8; k++) {
              final offset = radius * k / (8 * length);
              expectCovered(
                PdfPoint(
                  a.x + t * dx - offset * dy,
                  a.y + t * dy + offset * dx,
                ),
              );
            }
          }
        }
        // Flat caps deliberately exclude the discs at the two endpoints.
        for (var i = 0; i < points.length; i++) {
          if (!roundCaps && (i == 0 || i == points.length - 1)) continue;
          final p = points[i];
          for (var ring = 0; ring <= 4; ring++) {
            for (var k = 0; k < 72; k++) {
              final angle = 2 * math.pi * k / 72;
              final r = radius * ring / 4;
              expectCovered(
                PdfPoint(p.x + r * math.cos(angle), p.y + r * math.sin(angle)),
              );
            }
          }
        }
      });
    }

    test('straight and gentle turns need only one offset per side', () {
      for (final y in [0.0, 3.0]) {
        final points = [
          const PdfPoint(0, 0),
          const PdfPoint(20, 0),
          PdfPoint(40, y),
        ];
        expect(
          strokeOutline(points, const [4, 4, 4], roundCaps: false).length,
          lessThanOrEqualTo(2 * points.length),
        );
      }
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
