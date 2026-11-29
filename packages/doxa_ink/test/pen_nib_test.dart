// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_ink/doxa_ink.dart';
import 'package:test/test.dart';

void main() {
  const pressures = [0.0, 0.1, 0.25, 0.5, 0.75, 0.9, 1.0];

  test('FR-INK-002 every nib gives the full width at full pressure', () {
    for (final nib in PenNib.values) {
      expect(nibPressure(nib, 1), closeTo(1, 1e-12), reason: nib.name);
    }
  });

  test('FR-INK-002 every nib is monotonic in pressure', () {
    for (final nib in PenNib.values) {
      for (var i = 1; i < pressures.length; i++) {
        expect(
          nibPressure(nib, pressures[i]),
          greaterThan(nibPressure(nib, pressures[i - 1])),
          reason: '${nib.name} at ${pressures[i]}',
        );
      }
    }
  });

  test('FR-INK-002 the fountain nib varies most and the marker least', () {
    double range(PenNib nib) => nibPressure(nib, 1) - nibPressure(nib, 0.1);
    expect(range(PenNib.fountain), greaterThan(range(PenNib.ballpoint)));
    expect(range(PenNib.ballpoint), greaterThan(range(PenNib.marker)));
  });

  test('FR-INK-002 out-of-range and NaN pressures stay in 0..1', () {
    for (final nib in PenNib.values) {
      for (final p in [-1.0, 2.0, double.nan]) {
        expect(nibPressure(nib, p), inInclusiveRange(0, 1));
      }
    }
  });
}
