// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_ink/doxa_ink.dart';
import 'package:test/test.dart';

void main() {
  const square = [
    PdfPoint(0, 0),
    PdfPoint(4, 0),
    PdfPoint(4, 4),
    PdfPoint(0, 4),
  ];
  const inside = PdfPoint(1, 2);
  const outside = PdfPoint(-1, 2);

  test('FR-INK-008 closes the lasso and includes exactly half the samples', () {
    expect(lassoSelects(square, [inside, outside]), isTrue);
    expect(lassoSelects(square, [inside, outside], share: 0.6), isFalse);
    expect(lassoSelects(square, [inside, outside, outside]), isFalse);
  });

  test('FR-INK-008 both lobes of a self-crossing lasso are inside', () {
    const bowTie = [
      PdfPoint(0, 0),
      PdfPoint(4, 4),
      PdfPoint(0, 4),
      PdfPoint(4, 0),
    ];
    expect(polygonContains(bowTie, const PdfPoint(2, 1)), isTrue);
    expect(polygonContains(bowTie, const PdfPoint(2, 3)), isTrue);
    expect(polygonContains(bowTie, const PdfPoint(0.5, 2)), isFalse);
  });

  test('FR-INK-008 empty and degenerate lassos select nothing', () {
    expect(lassoSelects([], [inside]), isFalse);
    expect(lassoSelects(square, []), isFalse);
    expect(polygonContains([inside, outside], inside), isFalse);
    expect(polygonContains([inside, inside, inside], inside), isFalse);
    expect(
      polygonContains(const [
        PdfPoint(0, 0),
        PdfPoint(1, 2),
        PdfPoint(2, 4),
      ], inside),
      isFalse,
    );
  });
}
