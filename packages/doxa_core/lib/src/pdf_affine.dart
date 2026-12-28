// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'annotation.dart';
import 'geometry.dart';

/// A 2D affine transform in PDF user space.
final class PdfAffine {
  const PdfAffine(this.a, this.b, this.c, this.d, this.e, this.f);

  const PdfAffine.identity() : this(1, 0, 0, 1, 0, 0);

  const PdfAffine.translation(double dx, double dy) : this(1, 0, 0, 1, dx, dy);

  factory PdfAffine.scaling(double sx, double sy, PdfPoint pivot) =>
      PdfAffine(sx, 0, 0, sy, pivot.x - sx * pivot.x, pivot.y - sy * pivot.y);

  factory PdfAffine.rotation(double radians, PdfPoint pivot) {
    final cos = math.cos(radians);
    final sin = math.sin(radians);
    return PdfAffine(
      cos,
      sin,
      -sin,
      cos,
      pivot.x - (cos * pivot.x - sin * pivot.y),
      pivot.y - (sin * pivot.x + cos * pivot.y),
    );
  }

  final double a, b, c, d, e, f;

  double get determinant => a * d - b * c;

  PdfPoint apply(PdfPoint point) =>
      PdfPoint(a * point.x + c * point.y + e, b * point.x + d * point.y + f);

  /// Applies this transform first, then [next].
  PdfAffine then(PdfAffine next) => PdfAffine(
    next.a * a + next.c * b,
    next.b * a + next.d * b,
    next.a * c + next.c * d,
    next.b * c + next.d * d,
    next.a * e + next.c * f + next.e,
    next.b * e + next.d * f + next.f,
  );

  /// Throws [StateError] when the determinant is zero or non-finite.
  PdfAffine inverse() {
    final det = determinant;
    if (det == 0 || !det.isFinite) {
      throw StateError('Non-invertible affine transform');
    }
    final linear = PdfAffine(d / det, -b / det, -c / det, a / det, 0, 0);
    return PdfAffine.translation(-e, -f).then(linear);
  }

  @override
  bool operator ==(Object other) =>
      other is PdfAffine &&
      a == other.a &&
      b == other.b &&
      c == other.c &&
      d == other.d &&
      e == other.e &&
      f == other.f;

  @override
  int get hashCode => Object.hash(a, b, c, d, e, f);
}

/// Transforms the geometry of ink and text markup, recomputing their bounds.
/// Ink requires a nonzero finite width after transformation.
Annotation transformAnnotation(Annotation annotation, PdfAffine m) {
  switch (annotation) {
    case final InkAnnotation a:
      final width = a.width * math.sqrt(m.determinant.abs());
      if (width <= 0 || !width.isFinite) {
        throw ArgumentError.value(
          m,
          'm',
          'Ink must retain a positive finite width',
        );
      }
      return a.copyWith(
        width: width,
        strokes: [
          for (final s in a.strokes)
            InkStroke(s.points.map(m.apply).toList(), pressures: s.pressures),
        ],
      );
    case final TextMarkup a:
      return a.copyWith(
        quads: [
          for (final q in a.quads)
            PdfQuad(m.apply(q.p1), m.apply(q.p2), m.apply(q.p3), m.apply(q.p4)),
        ],
      );
    case final TextNote a:
      // The icon keeps its size and stays upright: only its corner moves.
      return a.copyWith(at: m.apply(a.at));
    case final ShapeAnnotation a:
      // /Square and /Circle have no rotation: a rotated shape becomes the
      // box around its transformed corners.
      final r = a.rect.normalized();
      final corners = [
        m.apply(PdfPoint(r.left, r.bottom)),
        m.apply(PdfPoint(r.right, r.bottom)),
        m.apply(PdfPoint(r.left, r.top)),
        m.apply(PdfPoint(r.right, r.top)),
      ];
      final width = a.width * math.sqrt(m.determinant.abs());
      if (width <= 0 || !width.isFinite) {
        throw ArgumentError.value(
          m,
          'm',
          'A shape must retain a positive finite width',
        );
      }
      return a.copyWith(
        width: width,
        rect: PdfRect(
          corners.map((p) => p.x).reduce(math.min),
          corners.map((p) => p.y).reduce(math.min),
          corners.map((p) => p.x).reduce(math.max),
          corners.map((p) => p.y).reduce(math.max),
        ),
      );
    case final StampAnnotation a:
      // /Stamp has no rotation either: a rotated stamp becomes the box
      // around its transformed corners.
      final r = a.rect.normalized();
      final corners = [
        m.apply(PdfPoint(r.left, r.bottom)),
        m.apply(PdfPoint(r.right, r.bottom)),
        m.apply(PdfPoint(r.left, r.top)),
        m.apply(PdfPoint(r.right, r.top)),
      ];
      return a.copyWith(
        rect: PdfRect(
          corners.map((p) => p.x).reduce(math.min),
          corners.map((p) => p.y).reduce(math.min),
          corners.map((p) => p.x).reduce(math.max),
          corners.map((p) => p.y).reduce(math.max),
        ),
      );
    case final TextBoxAnnotation a:
      // The box keeps its typesetting and orientation as its anchor moves.
      final anchor = PdfPoint(a.rect.left, a.rect.top);
      final moved = m.apply(anchor);
      return a.copyWith(
        rect: PdfRect(
          moved.x,
          a.rect.bottom + moved.y - anchor.y,
          a.rect.right + moved.x - anchor.x,
          moved.y,
        ),
      );
    case OtherAnnotation():
      return annotation;
  }
}
