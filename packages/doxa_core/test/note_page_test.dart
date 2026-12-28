// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_core/doxa_core.dart';
import 'package:test/test.dart';

void main() {
  test('FR-NOTE-005 every pattern stays inside its page, centred, on any '
      'page size', () {
    for (final (width, height) in [
      (595.0, 842.0),
      (842.0, 595.0),
      (3.0, 3.0),
      (14400.0, 200.0),
    ]) {
      for (final style in NotePageStyle.values) {
        final page = NotePage(width: width, height: height, style: style);
        final (:lines, :dots) = notePagePattern(page);
        expect(lines.length + dots.length, lessThan(45000));
        final points = [
          ...dots,
          for (final (a, b) in lines) ...[a, b],
        ];
        for (final p in points) {
          expect(p.x, inInclusiveRange(0, width));
          expect(p.y, inInclusiveRange(0, height));
        }
        if (points.isEmpty) continue;
        final ys = [for (final p in points) p.y]..sort();
        expect(ys.first, closeTo(height - ys.last, 1e-6));
      }
    }
  });
}
