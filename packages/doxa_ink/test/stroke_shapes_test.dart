// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_ink/doxa_ink.dart';
import 'package:test/test.dart';

void main() {
  test('FR-INK-001 dashed centreline has a 3:2 dash to gap ratio', () {
    const points = [PdfPoint(0, 0), PdfPoint(100, 0)];
    final pieces = splitStroke(points, [2, 2], InkLineStyle.dashed, 2);
    // The last gap reaches the end, so there is no zero-length final dash.
    expect(pieces.last.points.last.x, lessThan(points.last.x));
    final dashLength = pieces.fold(
      0.0,
      (total, piece) => total + piece.points.last.x - piece.points.first.x,
    );
    expect(dashLength / (100 - dashLength), closeTo(3 / 2, 1e-9));
  });

  test('FR-INK-001 cuts follow the centreline and interpolate width', () {
    final pieces = splitStroke(
      const [PdfPoint(0, 0), PdfPoint(3, 4), PdfPoint(3, 12)],
      [1, 2, 4],
      InkLineStyle.dashed,
      1,
    );
    final first = pieces.first;
    expect(first.points.last.x, closeTo(1.8, 1e-9));
    expect(first.points.last.y, closeTo(2.4, 1e-9));
    expect(first.widths.last, closeTo(1.6, 1e-9));
    expect(pieces[1].points.first, const PdfPoint(3, 4));
    expect(pieces[1].points.last, const PdfPoint(3, 7));
    expect(pieces[1].widths.last, closeTo(2.75, 1e-9));
  });

  test('FR-INK-001 a stroke shorter than a dash keeps both endpoints', () {
    const points = [PdfPoint(1, 1), PdfPoint(2, 1)];
    final piece = splitStroke(points, [0.5, 1], InkLineStyle.dashed, 1).single;
    expect(piece.points, points);
    expect(piece.widths, [0.5, 1]);
  });

  test('FR-INK-001 dots have round outlines with the local diameter', () {
    final pieces = splitStroke(
      const [PdfPoint(0, 0), PdfPoint(5, 0)],
      [1, 2],
      InkLineStyle.dotted,
      1,
    );
    expect(pieces.map((p) => p.points.single.x), [0, 2, 4]);
    final dot = pieces[1];
    final centre = dot.points.single;
    final outline = strokeOutline(dot.points, dot.widths, roundCaps: true);
    expect(outline.length, greaterThan(4));
    for (final point in outline) {
      final dx = point.x - centre.x, dy = point.y - centre.y;
      expect(math.sqrt(dx * dx + dy * dy), closeTo(0.7, 1e-9));
    }
  });

  test('FR-INK-001 empty and one-point input work for each style', () {
    const point = PdfPoint(3, 4);
    for (final style in InkLineStyle.values) {
      expect(splitStroke([], [], style, 1), isEmpty);
      final piece = splitStroke([point], [1], style, 1).single;
      expect(piece.points.single, point);
    }
    expect(straightLineStroke([]), isNull);
    expect(straightLineStroke([point])!.points, [point, point]);
  });

  test('FR-INK-001 a straight line retains only endpoint samples', () {
    const points = [PdfPoint(0, 1), PdfPoint(1, 3), PdfPoint(2, 1)];
    final line = straightLineStroke(points, pressures: [0.2, 0.9, 0.4])!;
    expect(line.points, [points.first, points.last]);
    expect(line.pressures, [0.2, 0.4]);
    expect(strokeWidths(straightLineStroke(points)!, 2, InkTool.pen), [2, 2]);
  });
}
