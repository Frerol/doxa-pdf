// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'annotation.dart';
import 'geometry.dart';

/// One step of a stamp symbol's path, in a unit square with y up: (0, 0)
/// is the bottom left, (1, 1) the top right (FR-NOTE-006).
sealed class StampPathStep {
  const StampPathStep();
}

/// Starts a new subpath at ([x], [y]).
final class StampMoveTo extends StampPathStep {
  const StampMoveTo(this.x, this.y);
  final double x;
  final double y;
}

/// A straight line to ([x], [y]).
final class StampLineTo extends StampPathStep {
  const StampLineTo(this.x, this.y);
  final double x;
  final double y;
}

/// A cubic Bézier curve to ([x], [y]) through two control points.
final class StampCubicTo extends StampPathStep {
  const StampCubicTo(this.x1, this.y1, this.x2, this.y2, this.x, this.y);
  final double x1;
  final double y1;
  final double x2;
  final double y2;
  final double x;
  final double y;
}

/// The drawing of a [StampSymbol]: a stroked [path] with round caps and
/// joins, and filled [dots], in a unit square (ADR-0020 §2). The PDF
/// appearance and the screen both draw from it, so they match.
final class StampSymbolShape {
  const StampSymbolShape(this.path, [this.dots = const []]);

  /// Always starts with a [StampMoveTo].
  final List<StampPathStep> path;

  /// Centres of the filled dots, of radius [stampDotRadius].
  final List<PdfPoint> dots;
}

/// The stroke width of a symbol, as a fraction of its square's side.
const stampSymbolStroke = 0.12;

/// The radius of a symbol's dot, as a fraction of its square's side.
const stampDotRadius = 0.07;

/// The drawing of [symbol].
StampSymbolShape stampSymbolShape(StampSymbol symbol) => switch (symbol) {
  StampSymbol.check => const StampSymbolShape([
    StampMoveTo(0.16, 0.52),
    StampLineTo(0.40, 0.26),
    StampLineTo(0.84, 0.76),
  ]),
  StampSymbol.cross => const StampSymbolShape([
    StampMoveTo(0.24, 0.24),
    StampLineTo(0.76, 0.76),
    StampMoveTo(0.24, 0.76),
    StampLineTo(0.76, 0.24),
  ]),
  StampSymbol.question => const StampSymbolShape(
    [
      StampMoveTo(0.30, 0.70),
      StampCubicTo(0.30, 0.92, 0.70, 0.92, 0.70, 0.70),
      StampCubicTo(0.70, 0.56, 0.52, 0.56, 0.52, 0.42),
      StampLineTo(0.52, 0.34),
    ],
    [PdfPoint(0.52, 0.18)],
  ),
  StampSymbol.exclamation => const StampSymbolShape(
    [StampMoveTo(0.50, 0.76), StampLineTo(0.50, 0.36)],
    [PdfPoint(0.50, 0.18)],
  ),
};

/// The square a symbol is drawn in: the largest one centred in [rect].
PdfRect stampSymbolSquare(PdfRect rect) {
  final r = rect.normalized();
  final side = math.min(r.width, r.height);
  final cx = (r.left + r.right) / 2, cy = (r.bottom + r.top) / 2;
  return PdfRect(cx - side / 2, cy - side / 2, cx + side / 2, cy + side / 2);
}

/// The layout of a text stamp in its rectangle (ADR-0020 §2): a rounded
/// frame stroked inside the rectangle, and the text fitted inside a
/// padding.
final class StampTextLayout {
  StampTextLayout._(this.frame, this.radius, this.stroke, this.textArea);

  /// The layout inside [rect], or null for a rectangle with no area.
  static StampTextLayout? of(PdfRect rect) {
    final r = rect.normalized();
    if (!(r.width > 0) || !(r.height > 0)) return null;
    final stroke = stampFrameStroke * r.height;
    final inset = stroke / 2;
    final frame = PdfRect(
      r.left + inset,
      r.bottom + inset,
      r.right - inset,
      r.top - inset,
    ).normalized();
    final radius = math.min(
      stampFrameRadius * r.height,
      math.min(frame.width, frame.height) / 2,
    );
    final padding = stampTextPadding * r.height;
    final area = PdfRect(
      r.left + padding,
      r.bottom + padding,
      r.right - padding,
      r.top - padding,
    );
    return StampTextLayout._(
      frame,
      radius,
      stroke,
      area.width > 0 && area.height > 0 ? area : null,
    );
  }

  /// The frame's path, centred on its stroke.
  final PdfRect frame;

  /// The frame's corner radius.
  final double radius;

  /// The frame's stroke width.
  final double stroke;

  /// Where the text is fitted and centred; null when the padding leaves
  /// no room.
  final PdfRect? textArea;
}

/// The frame's stroke width, as a fraction of the text stamp's height.
const stampFrameStroke = 0.06;

/// The frame's corner radius, as a fraction of the text stamp's height.
const stampFrameRadius = 0.20;

/// The space around the text, as a fraction of the text stamp's height.
const stampTextPadding = 0.15;
