// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_ink/doxa_ink.dart';
import 'package:test/test.dart';

/// A stroke through [points], with up to [noise] points of jitter and
/// uneven spacing, as a hand on a digitizer gives.
List<InkSample> stroke(
  List<PdfPoint> points, {
  double noise = 0.8,
  int seed = 1,
  int perSegment = 24,
}) {
  final random = math.Random(seed);
  final out = <InkSample>[];
  var time = 0;
  for (var i = 1; i < points.length; i++) {
    final a = points[i - 1], b = points[i];
    // Uneven: more samples where the pen slows near corners.
    final steps = perSegment + random.nextInt(perSegment);
    final ease = 0.7 + random.nextDouble() * 0.6;
    for (var k = 0; k < steps; k++) {
      final t = math.pow(k / steps, ease);
      out.add(
        InkSample(
          a.x + (b.x - a.x) * t + (random.nextDouble() * 2 - 1) * noise,
          a.y + (b.y - a.y) * t + (random.nextDouble() * 2 - 1) * noise,
          0.5,
          time += 8000,
        ),
      );
    }
  }
  out.add(InkSample(points.last.x, points.last.y, 0.5, time + 8000));
  return out;
}

List<PdfPoint> ellipsePoints(
  PdfPoint centre,
  double rx,
  double ry, {
  double angle = 0,
  double turns = 1,
  int count = 72,
}) => [
  for (var i = 0; i <= (count * turns).round(); i++)
    () {
      final t = 2 * math.pi * i / count;
      final x = rx * math.cos(t), y = ry * math.sin(t);
      return PdfPoint(
        centre.x + x * math.cos(angle) - y * math.sin(angle),
        centre.y + x * math.sin(angle) + y * math.cos(angle),
      );
    }(),
];

List<PdfPoint> rectanglePoints(
  PdfPoint centre,
  double hw,
  double hh, {
  double angle = 0,
}) {
  PdfPoint at(double x, double y) => PdfPoint(
    centre.x + x * math.cos(angle) - y * math.sin(angle),
    centre.y + x * math.sin(angle) + y * math.cos(angle),
  );
  return [at(-hw, -hh), at(hw, -hh), at(hw, hh), at(-hw, hh), at(-hw, -hh)];
}

void main() {
  group('T-19 FR-INK-010 recognizeShape', () {
    test('a straight stroke is a line between its ends', () {
      final shape = recognizeShape(
        stroke(const [PdfPoint(100, 100), PdfPoint(300, 160)]),
      );
      expect(shape, isA<LineShape>());
      final line = shape! as LineShape;
      expect(line.start.x, closeTo(100, 2));
      expect(line.end.y, closeTo(160, 2));
    });

    test('a line with its head drawn on is an arrow', () {
      // Tail to tip, one barb, back to the tip, the other barb.
      final shape = recognizeShape(
        stroke(const [
          PdfPoint(100, 100),
          PdfPoint(300, 100),
          PdfPoint(270, 120),
          PdfPoint(300, 100),
          PdfPoint(270, 80),
        ]),
      );
      expect(shape, isA<ArrowShape>());
      final arrow = shape! as ArrowShape;
      expect(arrow.tip.x, closeTo(300, 3));
      expect(arrow.headLength, closeTo(36, 6));
    });

    test('a closed four-sided stroke is a rectangle, keeping its angle', () {
      for (final angle in [0.0, 0.3, -0.5]) {
        final shape = recognizeShape(
          stroke(
            rectanglePoints(const PdfPoint(200, 200), 80, 40, angle: angle),
          ),
        );
        expect(shape, isA<RectangleShape>(), reason: 'angle $angle');
        final rect = shape! as RectangleShape;
        expect(rect.centre.x, closeTo(200, 3));
        // The same box, whichever side was taken as the width.
        final sides = [rect.halfWidth, rect.halfHeight]..sort();
        expect(sides[0], closeTo(40, 3));
        expect(sides[1], closeTo(80, 3));
        final wanted = rect.halfWidth > rect.halfHeight
            ? angle
            : angle + math.pi / 2;
        final turn = (rect.angle - wanted) % (math.pi);
        expect(math.min(turn, math.pi - turn), closeTo(0, 0.06));
      }
    });

    test('a closed round stroke is an ellipse, and a near circle a circle', () {
      final ellipse = recognizeShape(
        stroke(ellipsePoints(const PdfPoint(200, 200), 90, 45, angle: 0.4)),
      );
      expect(ellipse, isA<EllipseShape>());
      final e = ellipse! as EllipseShape;
      expect(e.isCircle, isFalse);
      expect(e.rx, closeTo(90, 6));
      expect(e.ry, closeTo(45, 4));
      expect(e.angle, closeTo(0.4, 0.06));

      final circle = recognizeShape(
        stroke(ellipsePoints(const PdfPoint(200, 200), 60, 57)),
      );
      expect(circle, isA<EllipseShape>());
      expect((circle! as EllipseShape).isCircle, isTrue);
    });

    test('scribbles, open curves, a U and handwriting stay ink', () {
      final random = math.Random(7);
      final scribble = [
        for (var i = 0; i < 30; i++)
          PdfPoint(
            200 + random.nextDouble() * 80,
            200 + random.nextDouble() * 80,
          ),
      ];
      final arc = ellipsePoints(
        const PdfPoint(200, 200),
        80,
        80,
      ).sublist(0, 30);
      const u = [
        PdfPoint(100, 200),
        PdfPoint(100, 100),
        PdfPoint(200, 100),
        PdfPoint(200, 200),
      ];
      // A cursive "lle": loops along a line.
      final handwriting = [
        for (var i = 0; i <= 120; i++)
          PdfPoint(
            100 + i * 1.5 + 12 * math.cos(i / 6),
            100 + 20 * math.sin(i / 6).abs(),
          ),
      ];
      final spiral = ellipsePoints(
        const PdfPoint(200, 200),
        60,
        60,
        turns: 2.5,
      );
      for (final (name, points) in [
        ('scribble', scribble),
        ('arc', arc),
        ('U', u),
        ('handwriting', handwriting),
        ('spiral', spiral),
      ]) {
        expect(recognizeShape(stroke(points)), isNull, reason: name);
      }
    });

    test('each shape fits its stroke better than the other candidates', () {
      // The winner's error is below every other shape that also fits.
      for (final points in [
        rectanglePoints(const PdfPoint(200, 200), 70, 70),
        ellipsePoints(const PdfPoint(200, 200), 70, 70),
      ]) {
        final shape = recognizeShape(stroke(points))!;
        expect(shape.error, lessThan(shapeMaxError));
      }
      final square = recognizeShape(
        stroke(rectanglePoints(const PdfPoint(200, 200), 70, 70)),
      );
      final round = recognizeShape(
        stroke(ellipsePoints(const PdfPoint(200, 200), 70, 70)),
      );
      expect(square, isA<RectangleShape>());
      expect(round, isA<EllipseShape>());
    });

    test('a short line stays a line when the pen slips as it rests, in any '
        'direction', () {
      const end = PdfPoint(140, 103);
      for (var i = 0; i < 8; i++) {
        final t = i * math.pi / 4;
        final shape = recognizeShape(
          stroke([
            const PdfPoint(100, 100),
            end,
            PdfPoint(end.x + 3 * math.cos(t), end.y + 3 * math.sin(t)),
          ], noise: 0.2),
        );
        expect(shape, isA<LineShape>(), reason: 'slip at ${i * 45}°');
        expect((shape! as LineShape).end.x, closeTo(end.x, 4));
      }
    });

    test('shapes drawn by a loose hand: bowed lines, squares whose corners '
        'miss and whose ends do not meet', () {
      final bowed = [
        for (var i = 0; i <= 20; i++)
          PdfPoint(100 + i * 10, 100 + 13 * math.sin(math.pi * i / 20)),
      ];
      expect(recognizeShape(stroke(bowed, noise: 0.2)), isA<LineShape>());
      const square = [
        PdfPoint(100, 100),
        PdfPoint(207, 93),
        PdfPoint(194, 208),
        PdfPoint(92, 194),
        PdfPoint(108, 109),
      ];
      expect(recognizeShape(stroke(square, noise: 0.2)), isA<RectangleShape>());
    });

    test('a small curl as the pen lands or lifts does not hide a line or a '
        'square', () {
      // A curl of [r] points going on from the stroke's last two points.
      List<PdfPoint> curled(List<PdfPoint> points, double r, double turn) {
        final a = points[points.length - 2], b = points.last;
        final heading = math.atan2(b.y - a.y, b.x - a.x);
        final centre = PdfPoint(
          b.x - r * turn.sign * math.sin(heading),
          b.y + r * turn.sign * math.cos(heading),
        );
        return [
          ...points,
          for (var i = 1; i <= 6; i++)
            PdfPoint(
              centre.x + r * turn.sign * math.sin(heading + turn * i / 6),
              centre.y - r * turn.sign * math.cos(heading + turn * i / 6),
            ),
        ];
      }

      const line = [PdfPoint(100, 100), PdfPoint(300, 108)];
      final square = rectanglePoints(const PdfPoint(200, 200), 50, 50);
      for (final turn in [1.5, -1.5, 2.5, -2.5]) {
        for (final landing in [false, true]) {
          List<InkSample> drawn(List<PdfPoint> points, double r) {
            final curl = curled(points, r, turn);
            return stroke(
              landing ? curl.reversed.toList() : curl,
              noise: 0.4,
              perSegment: 6,
            );
          }

          final reason = 'curl $turn, ${landing ? 'landing' : 'lifting'}';
          expect(
            recognizeShape(drawn(line, 7)),
            isA<LineShape>(),
            reason: reason,
          );
          expect(
            recognizeShape(drawn(square, 12)),
            isA<RectangleShape>(),
            reason: reason,
          );
        }
      }
    });

    test('a square whose ends cross or whose sides lean is a rectangle', () {
      const crossing = [
        PdfPoint(85, 100),
        PdfPoint(200, 100),
        PdfPoint(200, 200),
        PdfPoint(100, 200),
        PdfPoint(100, 85),
      ];
      const leaning = [
        PdfPoint(100, 100),
        PdfPoint(200, 100),
        PdfPoint(227, 200),
        PdfPoint(127, 200),
        PdfPoint(100, 100),
      ];
      expect(recognizeShape(stroke(crossing)), isA<RectangleShape>());
      expect(recognizeShape(stroke(leaning)), isA<RectangleShape>());
    });

    test('a triangle keeps its corners, whatever its angles, also when they '
        'are rounded or the ends do not meet', () {
      const sharp = [PdfPoint(0, 0), PdfPoint(100, 0), PdfPoint(50, 87)];
      const flat = [PdfPoint(0, 0), PdfPoint(150, 0), PdfPoint(75, 45)];
      const right = [PdfPoint(0, 0), PdfPoint(100, 0), PdfPoint(0, 100)];
      const rounded = [
        PdfPoint(12, 0),
        PdfPoint(88, 0),
        PdfPoint(94, 10),
        PdfPoint(56, 77),
        PdfPoint(44, 77),
        PdfPoint(6, 10),
        PdfPoint(12, 0),
      ];
      const open = [
        PdfPoint(8, 14),
        PdfPoint(50, 87),
        PdfPoint(100, 0),
        PdfPoint(12, 0),
      ];
      for (final (drawn, corners) in [
        ([...sharp, sharp.first], sharp),
        ([...flat, flat.first], flat),
        ([...right, right.first], right),
        (rounded, sharp),
        (open, sharp),
      ]) {
        final shape = recognizeShape(stroke(drawn))! as TriangleShape;
        for (final corner in corners) {
          final nearest = shape.corners
              .map(
                (c) => math.sqrt(
                  math.pow(c.x - corner.x, 2) + math.pow(c.y - corner.y, 2),
                ),
              )
              .reduce(math.min);
          expect(nearest, lessThan(7), reason: '$corner of $corners');
        }
      }
    });

    test('a star, a tick, a trapezium and a figure of eight are not '
        'triangles', () {
      final eight = [
        for (var i = 0; i <= 40; i++)
          PdfPoint(
            100 + 30 * math.sin(i / 10 * math.pi),
            100 + 60 * math.cos(i / 20 * math.pi),
          ),
      ];
      for (final (name, points) in [
        (
          'star',
          [
            for (var i = 0; i <= 10; i++)
              PdfPoint(
                100 + (i.isEven ? 60 : 25) * math.cos(i * math.pi / 5),
                100 + (i.isEven ? 60 : 25) * math.sin(i * math.pi / 5),
              ),
          ],
        ),
        ('tick', const [PdfPoint(0, 20), PdfPoint(12, 0), PdfPoint(45, 60)]),
        ('eight', eight),
      ]) {
        expect(recognizeShape(stroke(points)), isNull, reason: name);
      }
      const trapezium = [
        PdfPoint(0, 0),
        PdfPoint(100, 0),
        PdfPoint(75, 60),
        PdfPoint(25, 60),
        PdfPoint(0, 0),
      ];
      expect(recognizeShape(stroke(trapezium)), isNot(isA<TriangleShape>()));
    });

    test('a tiny or broken stroke is not a shape', () {
      expect(recognizeShape(const []), isNull);
      expect(
        recognizeShape(stroke(const [PdfPoint(0, 0), PdfPoint(3, 1)])),
        isNull,
      );
      expect(
        recognizeShape(const [
          InkSample(double.nan, 0, 1, 0),
          InkSample(0, 0, 1, 1),
        ]),
        isNull,
      );
    });
  });

  test('recognition holds across many hands (noise seeds)', () {
    for (var seed = 1; seed <= 20; seed++) {
      expect(
        recognizeShape(
          stroke(const [PdfPoint(50, 50), PdfPoint(260, 120)], seed: seed),
        ),
        isA<LineShape>(),
        reason: 'line, seed $seed',
      );
      expect(
        recognizeShape(
          stroke(const [
            PdfPoint(100, 100),
            PdfPoint(300, 100),
            PdfPoint(270, 120),
            PdfPoint(300, 100),
            PdfPoint(270, 80),
          ], seed: seed),
        ),
        isA<ArrowShape>(),
        reason: 'arrow, seed $seed',
      );
      expect(
        recognizeShape(
          stroke(
            rectanglePoints(const PdfPoint(200, 200), 90, 50, angle: 0.2),
            seed: seed,
          ),
        ),
        isA<RectangleShape>(),
        reason: 'rectangle, seed $seed',
      );
      expect(
        recognizeShape(
          stroke(
            ellipsePoints(const PdfPoint(200, 200), 80, 50),
            seed: seed,
            perSegment: 4,
          ),
        ),
        isA<EllipseShape>(),
        reason: 'ellipse, seed $seed',
      );
    }
  });
}
