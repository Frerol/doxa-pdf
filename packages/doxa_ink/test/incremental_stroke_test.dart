// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'package:doxa_ink/doxa_ink.dart';
import 'package:test/test.dart';

void main() {
  /// Handwriting-like samples: loops, a pause (repeated points), jumps
  /// longer than the smoothing step and pressure changes.
  List<InkSample> scribble(int n, int seed) {
    final random = math.Random(seed);
    var x = 0.0, y = 0.0;
    return [
      for (var i = 0; i < n; i++)
        InkSample(
          x += random.nextInt(10) == 0
              ? 0
              : 3 * math.cos(i / 7) +
                    random.nextDouble() * (i % 50 == 0 ? 30 : 1.5),
          y += random.nextInt(10) == 0
              ? 0
              : 3 * math.sin(i / 5) + random.nextDouble(),
          random.nextDouble(),
          i * 4000,
        ),
    ];
  }

  List<List<num>> fields(List<InkSample> samples) => [
    for (final s in samples) [s.x, s.y, s.pressure, s.timeUs],
  ];

  for (final radius in [0.0, 2.0, 4.0]) {
    for (final step in [0.5, 0.0]) {
      test('radius $radius, step $step: after every sample the stroke is '
          'what smoothing and thinning all of it gives, and its settled '
          'samples never change', () {
        for (final seed in [1, 2, 3]) {
          final raw = scribble(400, seed);
          final stroke = IncrementalStroke(radius: radius, step: step);
          var before = <InkSample>[];
          var settledBefore = 0;
          for (var n = 1; n <= raw.length; n++) {
            stroke.add(raw[n - 1]);
            final all = raw.sublist(0, n);
            final expected = resampleByDistance(
              radius > 0 ? arcSmooth(all, radius) : all,
              step,
            );
            final samples = stroke.samples;
            expect(fields(samples), fields(expected), reason: 'sample $n');
            expect(stroke.settled, lessThanOrEqualTo(samples.length));
            // What had settled before is still there, unchanged.
            expect(
              fields(samples.take(settledBefore).toList()),
              fields(before.take(settledBefore).toList()),
            );
            before = samples;
            settledBefore = stroke.settled;
          }
        }
      });
    }
  }

  test('a long stroke settles all but a few samples', () {
    final stroke = IncrementalStroke(radius: 4, step: 0.5);
    for (final sample in scribble(2000, 4)) {
      stroke.add(sample);
    }
    expect(stroke.samples.length - stroke.settled, lessThan(10));
  });
}
