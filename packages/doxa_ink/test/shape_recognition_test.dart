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
