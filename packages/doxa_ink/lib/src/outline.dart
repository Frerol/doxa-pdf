// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';

/// The smallest share of the full width that a pen stroke keeps at the
/// lightest pressure, so a light touch still leaves a visible line.
const minPressureWidth = 0.1;

/// The width of [stroke] at each point (FR-INK-002).
///
/// `/DoxaPressure` holds the pressure after the user's sensitivity curve,
/// so the width is [width] times that pressure, kept above
/// [minPressureWidth]. The highlighter pen has a flat tip of constant width
/// (FR-INK-004), and so does a stroke without pressure.
List<double> strokeWidths(InkStroke stroke, double width, InkTool tool) {
  final pressures = stroke.pressures;
  if (tool == InkTool.highlighter || pressures == null) {
    return List.filled(stroke.points.length, width);
  }
  return [
    for (final p in pressures)
      width * math.max(p.clamp(0.0, 1.0), minPressureWidth),
  ];
}

/// The outline of a stroke as one closed polygon: the left side, the end
/// cap, the right side backwards and the start cap. With [roundCaps] the
/// ends are half circles (the pen); without, they are cut square (the
/// highlighter's flat tip). A single point gives a circle, or a square
/// without round caps. Sharp turns use round outer joins.
///
/// Samples closer than a quarter of the width to the previous one are left
/// out of the outline (the last one is kept): a stylus shivers a little
/// before it moves, and those tiny steps back and forth would fold a wide
/// outline over itself and leave gaps. The centreline is not changed.
List<PdfPoint> strokeOutline(
  List<PdfPoint> points,
  List<double> widths, {
  bool roundCaps = true,
  int capSegments = 8,
}) {
  assert(points.isNotEmpty && points.length == widths.length);
  // Samples too close to the previous kept one have no reliable direction;
  // drop them, keeping the widest width.
  final minStep = widths.reduce(math.max) / 4;
  final pts = <PdfPoint>[points.first];
  final ws = <double>[widths.first];
  for (var i = 1; i < points.length; i++) {
    final p = points[i];
    final step = math.sqrt(
      math.pow(p.x - pts.last.x, 2) + math.pow(p.y - pts.last.y, 2),
    );
    if (step > 0 && (step >= minStep || i == points.length - 1)) {
      if (step < minStep && pts.length > 1) {
        // The last sample replaces a kept one too close to it.
        pts.last = p;
        ws.last = math.max(ws.last, widths[i]);
      } else {
        pts.add(p);
        ws.add(widths[i]);
      }
    } else {
      ws.last = math.max(ws.last, widths[i]);
    }
  }
  if (pts.length == 1) {
    final c = pts.single;
    final r = ws.single / 2;
    if (!roundCaps) {
      return [
        PdfPoint(c.x - r, c.y - r),
        PdfPoint(c.x + r, c.y - r),
        PdfPoint(c.x + r, c.y + r),
        PdfPoint(c.x - r, c.y + r),
      ];
    }
    final n = capSegments * 2;
    return [
      for (var i = 0; i < n; i++)
        PdfPoint(
          c.x + r * math.cos(2 * math.pi * i / n),
          c.y + r * math.sin(2 * math.pi * i / n),
        ),
    ];
  }

  const cornerAngle = 35 * math.pi / 180;
  final cornerSlope = math.tan(cornerAngle);
  final left = <PdfPoint>[], right = <PdfPoint>[];
  for (var i = 0; i < pts.length; i++) {
    final a = pts[math.max(i - 1, 0)];
    final b = pts[math.min(i + 1, pts.length - 1)];
    final centre = pts[i];
    final r = ws[i] / 2;
    if (i > 0 && i < pts.length - 1) {
      final inX = centre.x - a.x, inY = centre.y - a.y;
      final outX = b.x - centre.x, outY = b.y - centre.y;
      final cross = inX * outY - inY * outX;
      final dot = inX * outX + inY * outY;
      // At 45 degrees, unevenly spaced handwriting samples can already
      // narrow the stroke. Start rounding at 35 degrees to cover those bends.
      if (dot < 0 || cross.abs() > dot * cornerSlope) {
        _appendCorner(
          centre,
          r,
          math.atan2(inY, inX),
          math.atan2(outY, outX),
          math.atan2(cross, dot),
          left,
          right,
        );
        continue;
      }
    }
    final dx = b.x - a.x, dy = b.y - a.y;
    final length = math.sqrt(dx * dx + dy * dy);
    final nx = length > 0 ? -dy / length : 0.0;
    final ny = length > 0 ? dx / length : 1.0;
    left.add(PdfPoint(centre.x + nx * r, centre.y + ny * r));
    right.add(PdfPoint(centre.x - nx * r, centre.y - ny * r));
  }

  List<PdfPoint> cap(PdfPoint centre, PdfPoint from, double radius) {
    // Half a circle from [from] around [centre], turning clockwise.
    final start = math.atan2(from.y - centre.y, from.x - centre.x);
    return [
      for (var k = 1; k < capSegments; k++)
        PdfPoint(
          centre.x + radius * math.cos(start - math.pi * k / capSegments),
          centre.y + radius * math.sin(start - math.pi * k / capSegments),
        ),
    ];
  }

  return [
    ...left,
    if (roundCaps) ...cap(pts.last, left.last, ws.last / 2),
    ...right.reversed,
    if (roundCaps) ...cap(pts.first, right.first, ws.first / 2),
  ];
}

void _appendCorner(
  PdfPoint centre,
  double radius,
  double incoming,
  double outgoing,
  double turn,
  List<PdfPoint> left,
  List<PdfPoint> right,
) {
  final turnsLeft = turn > 0;
  final outer = turnsLeft ? right : left;
  final inner = turnsLeft ? left : right;
  final outerNormal = turnsLeft ? -math.pi / 2 : math.pi / 2;

  PdfPoint offset(double angle) => PdfPoint(
    centre.x + radius * math.cos(angle),
    centre.y + radius * math.sin(angle),
  );

  // The inner chord connects the two segment offsets within the radius.
  inner.add(offset(incoming - outerNormal));
  inner.add(offset(outgoing - outerNormal));

  final steps = (turn.abs() / (math.pi / 12)).ceil();
  for (var i = 0; i < steps; i++) {
    outer.add(offset(incoming + outerNormal + turn * i / steps));
  }
  outer.add(offset(outgoing + outerNormal));
}
