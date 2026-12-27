// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'geometry.dart';

enum PolygonKind {
  diamond,
  trapezium,
  pentagon,
  hexagon,
  heptagon,
  octagon,
  cloud,
  triangle,
}

/// The corners of [kind] filling [box], in order, without repeating the first.
List<PdfPoint> polygonIn(PolygonKind kind, PdfRect box) {
  final normalized = box.normalized();
  switch (kind) {
    case PolygonKind.diamond:
      return _fit(const [
        PdfPoint(0.5, 0),
        PdfPoint(1, 0.5),
        PdfPoint(0.5, 1),
        PdfPoint(0, 0.5),
      ], normalized);
    case PolygonKind.trapezium:
      return _fit(const [
        PdfPoint(0, 0),
        PdfPoint(1, 0),
        PdfPoint(0.75, 1),
        PdfPoint(0.25, 1),
      ], normalized);
    case PolygonKind.triangle:
      return _fit(_regular(3, math.pi / 2), normalized);
    case PolygonKind.pentagon:
      return _fit(_regular(5, math.pi / 2), normalized);
    case PolygonKind.hexagon:
      return _fit(_regular(6, 0), normalized);
    case PolygonKind.heptagon:
      return _fit(_regular(7, math.pi / 2), normalized);
    case PolygonKind.octagon:
      return _fit(_regular(8, math.pi / 8), normalized);
    case PolygonKind.cloud:
      return _fit(_cloud(), normalized);
  }
}

List<PdfPoint> _regular(int sides, double startAngle) {
  final step = 2 * math.pi / sides;
  return [
    for (var i = 0; i < sides; i++)
      PdfPoint(
        math.cos(startAngle + step * i),
        math.sin(startAngle + step * i),
      ),
  ];
}

const int _cloudBumps = 8;
const int _cloudSegmentsPerArc = 16;
const double _cloudBulge = 0.35;

List<PdfPoint> _cloud() {
  final anchors = [
    for (var i = 0; i < _cloudBumps; i++)
      PdfPoint(
        math.cos(2 * math.pi * i / _cloudBumps),
        math.sin(2 * math.pi * i / _cloudBumps),
      ),
  ];
  final points = <PdfPoint>[];
  for (var i = 0; i < anchors.length; i++) {
    points.addAll(
      _bulgingArc(
        anchors[i],
        anchors[(i + 1) % anchors.length],
        _cloudSegmentsPerArc,
      ),
    );
  }
  return points;
}

List<PdfPoint> _bulgingArc(PdfPoint a, PdfPoint b, int segments) {
  final dx = b.x - a.x;
  final dy = b.y - a.y;
  final chord = math.sqrt(dx * dx + dy * dy);
  final midX = (a.x + b.x) / 2;
  final midY = (a.y + b.y) / 2;

  // The anchors run counter-clockwise, so the right-hand chord normal
  // points outwards.
  final nx = dy / chord;
  final ny = -dx / chord;
  final sagitta = _cloudBulge * chord;
  final radius = chord * chord / (8 * sagitta) + sagitta / 2;
  final centerX = midX - nx * (radius - sagitta);
  final centerY = midY - ny * (radius - sagitta);

  final start = math.atan2(a.y - centerY, a.x - centerX);
  final end = math.atan2(b.y - centerY, b.x - centerX);
  var sweep = end - start;
  if (sweep <= 0) sweep += 2 * math.pi;

  final points = <PdfPoint>[];
  for (var s = 0; s < segments; s++) {
    final angle = start + sweep * s / segments;
    points.add(
      PdfPoint(
        centerX + radius * math.cos(angle),
        centerY + radius * math.sin(angle),
      ),
    );
  }
  return points;
}

List<PdfPoint> _fit(List<PdfPoint> raw, PdfRect box) {
  var minX = raw.first.x;
  var maxX = minX;
  var minY = raw.first.y;
  var maxY = minY;
  for (final point in raw.skip(1)) {
    if (point.x < minX) minX = point.x;
    if (point.x > maxX) maxX = point.x;
    if (point.y < minY) minY = point.y;
    if (point.y > maxY) maxY = point.y;
  }
  final rawWidth = maxX - minX;
  final rawHeight = maxY - minY;
  final scaleX = rawWidth == 0 ? 0.0 : box.width / rawWidth;
  final scaleY = rawHeight == 0 ? 0.0 : box.height / rawHeight;
  return [
    for (final point in raw)
      PdfPoint(
        box.left + (point.x - minX) * scaleX,
        box.bottom + (point.y - minY) * scaleY,
      ),
  ];
}
