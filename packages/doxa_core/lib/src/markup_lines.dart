// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'annotation.dart';
import 'geometry.dart';

/// The filled outlines of the lines of [markup] (an underline, a strikeout
/// or a squiggly) in PDF user space, along each quad's own edges: p1–p2 is
/// its top and p3–p4 its bottom. Empty for a highlight. The screen and the
/// PDF appearance both draw from it, so they match (ADR-0025).
List<List<PdfPoint>> markupLineOutlines(TextMarkup markup) => [
  if (markup.kind != MarkupKind.highlight)
    for (final quad in markup.quads) ..._quadLines(quad, markup),
];

/// Whether a line of [markup] does not run left to right in PDF user space,
/// as on a rotated page. Readers draw a markup without an appearance along
/// its bounding box, which is wrong for these (ADR-0025).
bool markupIsTurned(TextMarkup markup) => markup.quads.any((q) {
  final dx = q.p4.x - q.p3.x, dy = q.p4.y - q.p3.y;
  // One degree leaves out the tilt of a scanned page's text layer.
  return math.atan2(dy, dx).abs() > math.pi / 180;
});

/// Works in fractions of the quad, so every outline stays inside it.
Iterable<List<PdfPoint>> _quadLines(PdfQuad q, TextMarkup markup) sync* {
  double distance(PdfPoint a, PdfPoint b) =>
      math.sqrt(math.pow(b.x - a.x, 2) + math.pow(b.y - a.y, 2));
  final height = distance(q.p3, q.p1);
  final length = distance(q.p3, q.p4);
  if (!(height > 0 && length > 0 && height.isFinite && length.isFinite)) return;

  PdfPoint between(PdfPoint a, PdfPoint b, double f) =>
      PdfPoint(a.x + (b.x - a.x) * f, a.y + (b.y - a.y) * f);
  PdfPoint at(double t, double f) =>
      between(between(q.p3, q.p4, t), between(q.p1, q.p2, t), f);

  if (markup.kind == MarkupKind.strikeOut) {
    const half = TextMarkup.defaultLineWeight / 2;
    yield [
      at(0, 0.5 - half),
      at(1, 0.5 - half),
      at(1, 0.5 + half),
      at(0, 0.5 + half),
    ];
    return;
  }

  final squiggly = markup.kind == MarkupKind.squiggly;
  final steps = squiggly ? math.max(2, (length / (height / 4)).round()) : 1;
  double base(double t) {
    if (!squiggly) return 0;
    final phase = (t * steps) % 2;
    return 0.12 * (phase <= 1 ? phase : 2 - phase);
  }

  final weight = markup.lineWeight;
  List<PdfPoint> band(double from, double to) {
    final positions = [
      from,
      for (var i = (from * steps).floor() + 1; i < to * steps; i++) i / steps,
      to,
    ];
    return [
      for (final t in positions) at(t, base(t)),
      for (final t in positions.reversed) at(t, base(t) + weight),
    ];
  }

  if (markup.lineStyle == InkLineStyle.solid) {
    yield band(0, 1);
    return;
  }

  final unit = weight * height / length;
  final dotted = markup.lineStyle == InkLineStyle.dotted;
  final mark = dotted ? unit : 3 * unit;
  final period = mark + 2 * unit;
  for (var from = 0.0; from < 1; from += period) {
    final to = math.min(1.0, from + mark);
    if (!dotted) {
      yield band(from, to);
      continue;
    }
    final centre = (from + to) / 2;
    final radius = (to - from) / 2;
    final verticalRadius = math.min(weight / 2, radius * length / height);
    final middle = base(centre) + weight / 2;
    // Map the circle into the quad's own frame, including its rotation.
    yield [
      for (var i = 0; i < 16; i++)
        at(
          centre + radius * math.cos(i * math.pi / 8),
          middle + verticalRadius * math.sin(i * math.pi / 8),
        ),
    ];
  }
}
