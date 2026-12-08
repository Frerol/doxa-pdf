// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'arc_smooth.dart';
import 'ink_sample.dart';
import 'resampling.dart';

/// A stroke being drawn, smoothed and thinned as its samples arrive, at a
/// cost per sample that does not grow with the stroke (#282).
///
/// [samples] is always what
/// `resampleByDistance(arcSmooth(raw, radius), step)` gives for the raw
/// samples added so far (without [arcSmooth] when [radius] is not
/// positive), but only its last few samples are worked out again on each
/// [add]: [arcSmooth] averages each sample with at most four neighbours on
/// either side, and [resampleByDistance] keeps samples greedily from the
/// start. The first [settled] of [samples] never change afterwards, so a
/// caller can convert each of them once.
final class IncrementalStroke {
  IncrementalStroke({required this.radius, required this.step});

  /// The [arcSmooth] radius; not positive (or not finite) for none.
  final double radius;

  /// The [resampleByDistance] step.
  final double step;

  bool get _smooths => radius > 0 && radius.isFinite;

  int _count = 0;
  InkSample? _first, _last;

  // [arcSmooth]'s resampling at radius / 4, without the last raw sample
  // that it appends, and the distance carried to the next segment.
  final _res = <InkSample>[];
  var _dist = 0.0;

  // The smoothed samples that no later raw sample changes.
  final _smoothed = <InkSample>[];

  // The thinned samples kept from [_smoothed] (or from the raw samples
  // but the last, without smoothing).
  final _kept = <InkSample>[];

  /// How many of the raw samples but the last have gone into [_kept].
  var _rawKept = 0;
  final _raw = <InkSample>[];

  /// How many leading [samples] stay as they are from now on.
  int get settled => _kept.length;

  void add(InkSample sample) {
    _count++;
    if (_smooths) {
      if (_count == 1) {
        _res.add(sample);
      } else {
        _segment(_last!, sample);
      }
    } else {
      _raw.add(sample);
    }
    _first ??= sample;
    _last = sample;
    // [arcSmooth] and [resampleByDistance] return their input as it is
    // below three samples: nothing settles until then.
    if (_count < 3) return;
    if (_smooths) {
      // Sample i averages up to four on either side; with all of them in
      // [_res] and the end five or more away, it is final.
      while (_smoothed.length <= _res.length - 5) {
        final i = _smoothed.length;
        _smoothed.add(_average(i, math.min(4, i), _res.length + 1));
        _keep(_smoothed.last);
      }
    } else {
      while (_rawKept < _raw.length - 1) {
        _keep(_raw[_rawKept++]);
      }
    }
  }

  /// The stroke so far, smoothed and thinned.
  List<InkSample> get samples {
    if (_count == 0) return [];
    if (_count < 3) return [_first!, if (_count == 2) _last!];
    final List<InkSample> tail;
    if (_smooths) {
      final length = _res.length + 1;
      tail = [
        for (var i = _smoothed.length; i < length; i++)
          _average(i, math.min(4, math.min(i, length - 1 - i)), length),
      ];
      if (_smoothed.length + tail.length < 3) return [..._smoothed, ...tail];
    } else {
      tail = _raw.sublist(_rawKept);
    }
    final result = [..._kept];
    for (final sample in tail.take(tail.length - 1)) {
      if (result.isEmpty || _far(result.last, sample)) result.add(sample);
    }
    result.add(tail.last);
    return result;
  }

  void _keep(InkSample sample) {
    if (_kept.isEmpty || _far(_kept.last, sample)) _kept.add(sample);
  }

  bool _far(InkSample a, InkSample b) {
    // [resampleByDistance] keeps every sample for a step that is not
    // positive.
    if (step <= 0) return true;
    final dx = b.x - a.x, dy = b.y - a.y;
    return dx * dx + dy * dy >= step * step;
  }

  /// [arcSmooth]'s resampling of the segment from [a] to [b].
  void _segment(InkSample a, InkSample b) {
    final h = radius / 4;
    final dx = b.x - a.x, dy = b.y - a.y;
    final seg = math.sqrt(dx * dx + dy * dy);
    if (seg == 0) return;
    var t = h - _dist;
    while (t <= seg) {
      final f = t / seg;
      _res.add(
        InkSample(
          a.x + dx * f,
          a.y + dy * f,
          a.pressure + (b.pressure - a.pressure) * f,
          b.timeUs,
        ),
      );
      t += h;
    }
    _dist = seg - (t - h);
  }

  /// [arcSmooth]'s triangular window of half-width [w] at sample [i] of
  /// its resampling, which has [length] samples, the last raw one last.
  InkSample _average(int i, int w, int length) {
    InkSample at(int k) => k == length - 1 ? _last! : _res[k];
    var sx = 0.0, sy = 0.0, sp = 0.0, sw = 0.0;
    for (var j = -w; j <= w; j++) {
      final wt = (w + 1 - j.abs()).toDouble();
      final q = at(i + j);
      sx += q.x * wt;
      sy += q.y * wt;
      sp += q.pressure * wt;
      sw += wt;
    }
    return InkSample(sx / sw, sy / sw, sp / sw, at(i).timeUs);
  }
}
