// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';
import 'package:test/test.dart';

void main() {
  const tail = PdfPoint(10, 20);
  const tip = PdfPoint(50, 20);
  final stroke = InkStroke(const [tail, tip]);

  InkAnnotation ink(InkShape? shape, {List<InkStroke>? strokes}) =>
      InkAnnotation(
        id: 'ink',
        pageIndex: 0,
        strokes: strokes ?? [stroke],
        width: 2,
        shape: shape,
      );

  group('FR-NOTE-004 ink shapes', () {
    test('require one two-point stroke without pressure', () {
      for (final strokes in [
        [stroke, stroke],
        [
          InkStroke(const [tail]),
        ],
        [
          InkStroke(const [tail, tip, tail]),
        ],
        [
          InkStroke(const [tail, tip], pressures: const [0.3, 0.5]),
        ],
      ]) {
        expect(
          () => ink(InkShape.arrow, strokes: strokes),
          throwsA(isA<AssertionError>()),
        );
        expect(ink(null, strokes: strokes).strokes, strokes);
      }
    });

    test('journal round trips shape and preserves legacy free ink', () {
      for (final shape in [null, ...InkShape.values]) {
        final original = ink(shape);
        final json = AnnotationJson.encode(original);
        expect(json.containsKey('shape'), shape != null);
        if (shape != null) expect(json['shape'], shape.name);
        final restored = AnnotationJson.decode(json) as InkAnnotation;
        expect(restored.shape, shape);
        expect(restored, original);
        expect(restored.hashCode, original.hashCode);
      }
      // These have identical points and bounds, but different meanings.
      expect(ink(InkShape.line), isNot(ink(null)));
      final arrow = ink(InkShape.arrow);
      expect(arrow.copyWith(color: 0x3388AA).shape, InkShape.arrow);
      expect(arrow.copyWith(shape: () => null), ink(null));
      expect(
        () => AnnotationJson.decode({
          ...AnnotationJson.encode(ink(null, strokes: [stroke, stroke])),
          'shape': 'arrow',
        }),
        throwsFormatException,
      );
    });

    test('head grows with width and fits in both short arrows and bounds', () {
      final thin = arrowHead(tail, tip, 0.2)!;
      final thinner = arrowHead(tail, tip, 0.1)!;
      final thick = arrowHead(tail, tip, 4)!;
      expect(thin.shaftEnd.x, closeTo(thinner.shaftEnd.x, 1e-9));
      expect(thick.shaftEnd.x, lessThan(thin.shaftEnd.x));
      expect(
        thick.left.y - thick.right.y,
        greaterThan(thin.left.y - thin.right.y),
      );

      const near = PdfPoint(11, 20);
      final short = arrowHead(tail, near, 4)!;
      expect(
        near.x - short.shaftEnd.x,
        lessThanOrEqualTo((near.x - tail.x) / 2),
      );
      expect(short.shaftEnd.x, lessThan(near.x));
      expect(arrowHead(tail, tail, 4), isNull);

      final arrow = ink(InkShape.arrow);
      final head = arrowHead(tail, tip, arrow.width)!;
      for (final point in [head.tip, head.left, head.right]) {
        expect(arrow.rect.contains(point), isTrue);
      }
    });

    test('moving, rotating and resizing preserve arrow geometry', () {
      final original = ink(InkShape.arrow);
      final moved = translateAnnotation(original, 5, -4) as InkAnnotation;
      expect(moved.shape, InkShape.arrow);
      expect(moved.strokes.single.points.first, const PdfPoint(15, 16));

      final transform = PdfAffine.rotation(
        math.pi / 2,
        tail,
      ).then(PdfAffine.scaling(2, 2, tail));
      final transformed =
          transformAnnotation(original, transform) as InkAnnotation;
      expect(transformed.shape, InkShape.arrow);
      final [from, to] = transformed.strokes.single.points;
      expect(to.x, closeTo(from.x, 1e-9));
      expect(to.y - from.y, closeTo(2 * (tip.x - tail.x), 1e-9));
      expect(transformed.width, closeTo(2 * original.width, 1e-9));
      final head = arrowHead(from, to, transformed.width)!;
      expect(transformed.rect.contains(head.left), isTrue);
      expect(transformed.rect.contains(head.right), isTrue);
    });
  });
}
