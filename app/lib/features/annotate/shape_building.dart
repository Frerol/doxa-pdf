// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_ink/doxa_ink.dart';

import 'annotation_tools.dart';
import 'lasso_input.dart' show snapRotation;

/// The smallest side of a rectangle or ellipse, and length of a line, in
/// PDF points.
const minShapeSize = 1.0;

/// How near a line must be to an angle to take it, in radians (3°): less
/// than a selection being turned, so that a slight slant can still be drawn
/// (maintainer decision 2026-12-27).
const lineSnap = math.pi / 60;

/// The end of a line from [a] to [b], level, upright or at 45° when it is
/// within [lineSnap] of it. It stays inside the box of the two points, and so
/// on their page.
PdfPoint snapLineEnd(PdfPoint a, PdfPoint b) {
  final dx = b.x - a.x, dy = b.y - a.y;
  final angle = math.atan2(dy, dx);
  final snapped = snapRotation(angle, tolerance: lineSnap);
  if (snapped == angle) return b;
  if ((snapped / (math.pi / 4)).round().isOdd) {
    final side = math.min(dx.abs(), dy.abs());
    return PdfPoint(a.x + side * dx.sign, a.y + side * dy.sign);
  }
  return dx.abs() > dy.abs() ? PdfPoint(b.x, a.y) : PdfPoint(a.x, b.y);
}

/// The shape of [preset] from [a] to [b] (FR-NOTE-004), in PDF user space
/// of [page], or null while it is too small. A line or an arrow points at
/// [b], snapped by [snapLineEnd]; a rectangle or an ellipse has the middle of its outline on both.
Annotation? shapeBetween(
  ToolPreset preset,
  int page,
  PdfPoint a,
  PdfPoint b, {
  required String id,
  required String? author,
  required DateTime modified,
}) {
  final dx = (b.x - a.x).abs(), dy = (b.y - a.y).abs();
  final colour = preset.colour & 0xFFFFFF;
  if (!preset.shape.closed) {
    if (math.sqrt(dx * dx + dy * dy) < minShapeSize) return null;
    return InkAnnotation(
      id: id,
      pageIndex: page,
      strokes: [
        InkStroke([a, snapLineEnd(a, b)]),
      ],
      width: preset.width,
      lineStyle: preset.lineStyle,
      shape: preset.shape.arrowTip == null ? InkShape.line : InkShape.arrow,
      arrowTip: preset.shape.arrowTip ?? ArrowTip.filled,
      bothEnds: preset.shape.bothEnds,
      color: colour,
      opacity: preset.opacity,
      author: author,
      modified: modified,
      byDoxa: true,
    );
  }
  if (dx < minShapeSize || dy < minShapeSize) return null;
  if (preset.shape.polygon case final kind?) {
    return inkShape(
      preset,
      page,
      InkShape.polygon,
      polygonIn(kind, PdfRect(a.x, a.y, b.x, b.y)),
      id: id,
      author: author,
      modified: modified,
    );
  }
  // The outline is drawn inside /Rect: half its width further out puts its
  // middle on the points.
  final out = preset.width / 2;
  return ShapeAnnotation(
    id: id,
    pageIndex: page,
    kind: preset.shape == ShapeChoice.rectangle
        ? ShapeKind.rectangle
        : ShapeKind.ellipse,
    rect: PdfRect(
      math.min(a.x, b.x) - out,
      math.min(a.y, b.y) - out,
      math.max(a.x, b.x) + out,
      math.max(a.y, b.y) + out,
    ),
    width: preset.width,
    fill: switch (preset.fill) {
      final fill? => fill & 0xFFFFFF,
      null => null,
    },
    lineStyle: preset.lineStyle,
    color: colour,
    opacity: preset.opacity,
    author: author,
    modified: modified,
    byDoxa: true,
  );
}

/// A polygon or a polyline ([shape]) through [corners] in the style of
/// [preset] (ADR-0021).
InkAnnotation inkShape(
  ToolPreset preset,
  int page,
  InkShape shape,
  List<PdfPoint> corners, {
  required String id,
  required String? author,
  required DateTime modified,
}) => InkAnnotation(
  id: id,
  pageIndex: page,
  strokes: [InkStroke(corners)],
  width: preset.width,
  lineStyle: preset.lineStyle,
  shape: shape,
  fill: switch (preset.fill) {
    final fill? when shape == InkShape.polygon => fill & 0xFFFFFF,
    _ => null,
  },
  color: preset.colour & 0xFFFFFF,
  opacity: preset.opacity,
  author: author,
  modified: modified,
  byDoxa: true,
);

/// The annotation for a stroke recognized as [shape] (FR-INK-010), in the
/// style of [preset]. A rectangle or an ellipse drawn at a slant is a
/// polygon, which keeps its angle: `/Square` and `/Circle` have none. So is
/// a triangle, levelled when one of its sides almost is.
Annotation? recognizedAnnotation(
  ToolPreset preset,
  int page,
  RecognizedShape shape, {
  required String id,
  required String? author,
  required DateTime modified,
}) {
  if (uprightShape(shape) case final upright?) {
    return shapeBetween(
      preset.copyWith(shape: upright.shape),
      page,
      upright.a,
      upright.b,
      id: id,
      author: author,
      modified: modified,
    );
  }
  final (
    PdfPoint centre,
    double angle,
    List<PdfPoint> corners,
  ) = switch (shape) {
    RectangleShape(:final halfWidth, :final halfHeight) => (
      shape.centre,
      shape.angle,
      [
        PdfPoint(-halfWidth, -halfHeight),
        PdfPoint(halfWidth, -halfHeight),
        PdfPoint(halfWidth, halfHeight),
        PdfPoint(-halfWidth, halfHeight),
      ],
    ),
    EllipseShape(:final rx, :final ry) => (
      shape.centre,
      shape.angle,
      [
        for (var i = 0; i < 64; i++)
          PdfPoint(
            rx * math.cos(i * math.pi / 32),
            ry * math.sin(i * math.pi / 32),
          ),
      ],
    ),
    TriangleShape(:final corners) => _levelled(corners),
    // Always upright.
    LineShape() || ArrowShape() => (const PdfPoint(0, 0), 0, const []),
  };
  if (corners.isEmpty) return null;
  final c = math.cos(angle), s = math.sin(angle);
  return inkShape(
    preset,
    page,
    InkShape.polygon,
    [
      for (final p in corners)
        PdfPoint(centre.x + p.x * c - p.y * s, centre.y + p.x * s + p.y * c),
    ],
    id: id,
    author: author,
    modified: modified,
  );
}

/// A side of a drawn triangle that leans less than this is made level, in
/// radians (7.5°): less than for a rectangle, as one side of any triangle
/// is within 30° of level.
const maxTriangleLean = math.pi / 24;

/// The centre of the triangle, the turn that levels its most level side when
/// that is within [maxTriangleLean], and the corners around the centre.
(PdfPoint, double, List<PdfPoint>) _levelled(List<PdfPoint> corners) {
  var lean = math.pi;
  for (final (i, a) in corners.indexed) {
    final b = corners[(i + 1) % corners.length];
    final angle = math.atan2(b.y - a.y, b.x - a.x);
    final off = angle - (angle / math.pi).round() * math.pi;
    if (off.abs() < lean.abs()) lean = off;
  }
  final centre = PdfPoint(
    corners.map((p) => p.x).reduce((a, b) => a + b) / corners.length,
    corners.map((p) => p.y).reduce((a, b) => a + b) / corners.length,
  );
  return (
    centre,
    lean.abs() <= maxTriangleLean ? -lean : 0,
    [for (final p in corners) PdfPoint(p.x - centre.x, p.y - centre.y)],
  );
}

/// How far a drawn rectangle or ellipse may lean and still be made upright,
/// in radians (15°).
const maxShapeLean = math.pi / 12;

/// Ellipses rounder than this are made upright whatever their angle: a
/// hand-drawn circle always leans some way.
const roundEllipse = 0.7;

/// The shape a stroke was recognized as (FR-INK-010) as the shape tool
/// would draw it: which one, and between which points. Null for a triangle,
/// which has corners of its own, and for a rectangle
/// or an ellipse drawn at a slant: an upright one would not be what was
/// drawn.
({ShapeChoice shape, PdfPoint a, PdfPoint b})? uprightShape(
  RecognizedShape shape,
) {
  switch (shape) {
    case LineShape(:final start, :final end):
      return (shape: ShapeChoice.line, a: start, b: end);
    case ArrowShape(:final tail, :final tip):
      return (shape: ShapeChoice.arrow, a: tail, b: tip);
    case RectangleShape(
      :final centre,
      :final halfWidth,
      :final halfHeight,
      :final angle,
    ):
      // The angle is within 45° of level: the sides are swapped to match.
      if (angle.abs() > maxShapeLean) return null;
      return _around(ShapeChoice.rectangle, centre, halfWidth, halfHeight);
    case TriangleShape():
      return null;
    case EllipseShape(:final centre, :final rx, :final ry, :final angle):
      const quarter = math.pi / 2;
      final lean = (angle - (angle / quarter).round() * quarter).abs();
      final roundness = math.min(rx, ry) / math.max(rx, ry);
      if (lean > maxShapeLean && roundness < roundEllipse) return null;
      // The box around the leaning ellipse.
      final c = math.cos(angle), s = math.sin(angle);
      return _around(
        ShapeChoice.ellipse,
        centre,
        math.sqrt(rx * rx * c * c + ry * ry * s * s),
        math.sqrt(rx * rx * s * s + ry * ry * c * c),
      );
  }
}

({ShapeChoice shape, PdfPoint a, PdfPoint b}) _around(
  ShapeChoice shape,
  PdfPoint centre,
  double dx,
  double dy,
) => (
  shape: shape,
  a: PdfPoint(centre.x - dx, centre.y - dy),
  b: PdfPoint(centre.x + dx, centre.y + dy),
);
