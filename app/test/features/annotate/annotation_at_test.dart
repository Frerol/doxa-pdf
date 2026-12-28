// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_pdf/features/annotate/annotation_at.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TextMarkup markup(String id, PdfRect rect) => TextMarkup(
    id: id,
    pageIndex: 0,
    kind: MarkupKind.underline,
    quads: [PdfQuad.fromRect(rect)],
  );

  InkAnnotation ink(
    String id,
    double y, {
    double width = 2,
    bool byDoxa = true,
    int flags = 0,
  }) => InkAnnotation(
    id: id,
    pageIndex: 0,
    strokes: [
      InkStroke([PdfPoint(0, y), PdfPoint(100, y)]),
    ],
    width: width,
    byDoxa: byDoxa,
    flags: flags,
  );

  test('FR-MARK-005 picks the nearest markup within reach, the top one when '
      'the tap is inside several', () {
    final upper = markup('upper', const PdfRect(0, 20, 100, 30));
    final lower = markup('lower', const PdfRect(0, 0, 100, 10));
    final over = markup('over', const PdfRect(0, 0, 50, 10));
    // Between the lines, nearer the lower one.
    expect(
      annotationAt([upper, lower], const PdfPoint(50, 13), 8)?.id,
      'lower',
    );
    expect(
      annotationAt([upper, lower], const PdfPoint(50, 17), 8)?.id,
      'upper',
    );
    expect(annotationAt([upper, lower], const PdfPoint(50, -9), 8), isNull);
    // Inside both: the last drawn is on top.
    expect(annotationAt([lower, over], const PdfPoint(20, 5), 8)?.id, 'over');
    expect(annotationAt([over, lower], const PdfPoint(20, 5), 8)?.id, 'lower');
  });

  test('#280 ink counts from the visible edge of its strokes', () {
    // A 2 pt line at y = 50: its edge is 1 pt from the centreline.
    expect(
      annotationAt([ink('thin', 50)], const PdfPoint(50, 58), 8)?.id,
      'thin',
    );
    expect(annotationAt([ink('thin', 50)], const PdfPoint(50, 60), 8), isNull);
    // A 10 pt line reaches 4 pt further.
    expect(
      annotationAt([ink('wide', 50, width: 10)], const PdfPoint(50, 62), 8)?.id,
      'wide',
    );
  });

  test('FR-NOTE-004 a tap on the arrowhead selects the arrow', () {
    final line = ink(
      'line',
      50,
      width: 10,
    ).copyWith(shape: () => InkShape.line);
    final arrow = line.copyWith(shape: () => InkShape.arrow);
    const point = PdfPoint(73, 60);
    expect(annotationAt([line], point, 0), isNull);
    expect(annotationAt([arrow], point, 0), arrow);
  });

  test('FR-NOTE-004 a tail head can be selected and erased', () {
    for (final (tip, point) in [
      (ArrowTip.filled, const PdfPoint(27, 60)),
      (ArrowTip.open, const PdfPoint(27, 60)),
      (ArrowTip.circle, const PdfPoint(0, 60)),
      (ArrowTip.bar, const PdfPoint(0, 60)),
    ]) {
      final single = ink(
        'arrow',
        50,
        width: 10,
      ).copyWith(shape: () => InkShape.arrow, arrowTip: tip);
      final double = single.copyWith(bothEnds: true);
      expect(annotationAt([single], point, 0), isNull, reason: tip.name);
      expect(annotationAt([double], point, 0), double, reason: tip.name);
      expect(arrowHeadDistance(double, point), 0, reason: tip.name);
    }
  });

  test('#280 the nearer of markup and ink wins', () {
    final line = markup('markup', const PdfRect(0, 0, 100, 10));
    final writing = ink('ink', 20);
    expect(
      annotationAt([line, writing], const PdfPoint(50, 13), 8)?.id,
      'markup',
    );
    expect(annotationAt([line, writing], const PdfPoint(50, 17), 8)?.id, 'ink');
  });

  test('FR-ANNO-008 locked ink is found, to be unlocked; ink of other '
      'apps is not', () {
    final locked = ink('locked', 50, flags: Annotation.lockedFlag);
    final foreign = ink('foreign', 50, byDoxa: false);
    expect(annotationAt([locked], const PdfPoint(50, 50), 8)?.id, 'locked');
    expect(annotationAt([foreign], const PdfPoint(50, 50), 8), isNull);
  });

  test('FR-NOTE-006 a tap anywhere inside a Doxa stamp picks it, a little '
      'beyond its edge within reach; never a foreign stamp', () {
    StampAnnotation stamp(String id, {bool byDoxa = true}) => StampAnnotation(
      id: id,
      pageIndex: 0,
      rect: const PdfRect(10, 10, 60, 30),
      text: 'Review',
      byDoxa: byDoxa,
    );
    final own = stamp('own');
    // Inside, far from every edge: a frame-only hit test would miss it.
    expect(annotationAt([own], const PdfPoint(35, 20), 1)?.id, 'own');
    expect(annotationAt([own], const PdfPoint(63, 20), 4)?.id, 'own');
    expect(annotationAt([own], const PdfPoint(70, 20), 4), isNull);
    expect(
      annotationAt(
        [stamp('foreign', byDoxa: false)],
        const PdfPoint(35, 20),
        4,
      ),
      isNull,
    );
  });

  test('FR-NOTE-003 a tap anywhere inside a Doxa text box picks it, a little '
      'beyond its edge within reach; never a foreign one', () {
    TextBoxAnnotation box(String id, {bool byDoxa = true}) => TextBoxAnnotation(
      id: id,
      pageIndex: 0,
      rect: const PdfRect(10, 10, 60, 30),
      text: 'Note',
      fontFamily: 'Manrope Text',
      fontSize: 12,
      byDoxa: byDoxa,
    );
    final own = box('own');
    expect(annotationAt([own], const PdfPoint(35, 20), 1)?.id, 'own');
    expect(annotationAt([own], const PdfPoint(63, 20), 4)?.id, 'own');
    expect(annotationAt([own], const PdfPoint(70, 20), 4), isNull);
    expect(
      annotationAt([box('foreign', byDoxa: false)], const PdfPoint(35, 20), 4),
      isNull,
    );
  });

  test('FR-NOTE-013 a tap picks a polygon by every edge, also the one that '
      'closes it, and from inside only when filled; a polyline is open', () {
    InkAnnotation shape(InkShape kind, {int? fill}) => InkAnnotation(
      id: 'shape',
      pageIndex: 0,
      strokes: [
        InkStroke(const [
          PdfPoint(100, 100),
          PdfPoint(300, 100),
          PdfPoint(300, 200),
          PdfPoint(100, 200),
        ]),
      ],
      width: 2,
      shape: kind,
      fill: fill,
      byDoxa: true,
    );
    const closing = PdfPoint(100, 150), centre = PdfPoint(200, 150);
    final open = shape(InkShape.polyline), empty = shape(InkShape.polygon);
    final filled = shape(InkShape.polygon, fill: 0xFFEC99);
    expect(annotationAt([empty], closing, 4), isNotNull);
    expect(annotationAt([open], closing, 4), isNull);
    expect(annotationAt([empty], centre, 4), isNull);
    expect(annotationAt([filled], centre, 4), isNotNull);
  });

  for (final kind in ShapeKind.values) {
    test('FR-NOTE-004 a tap picks a Doxa ${kind.name} by its outline, and '
        'from inside only when filled', () {
      ShapeAnnotation shape({int? fill, bool byDoxa = true}) => ShapeAnnotation(
        id: 'shape',
        pageIndex: 0,
        kind: kind,
        rect: const PdfRect(100, 100, 300, 200),
        width: 2,
        fill: fill,
        byDoxa: byDoxa,
      );
      const edge = PdfPoint(100, 150), centre = PdfPoint(200, 150);
      expect(annotationAt([shape()], edge, 4), isNotNull);
      expect(annotationAt([shape()], centre, 4), isNull);
      expect(annotationAt([shape(fill: 0xFFEC99)], centre, 4), isNotNull);
      expect(annotationAt([shape(byDoxa: false)], edge, 4), isNull);
      // The corner of the box is on a rectangle, but far from an ellipse.
      expect(
        annotationAt([shape()], const PdfPoint(100, 100), 4),
        kind == ShapeKind.rectangle ? isNotNull : isNull,
      );
    });
  }
}
