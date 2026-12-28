// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:doxa_core/doxa_core.dart';
import 'package:material_ui/material_ui.dart';

import 'annotation_layer.dart';

final _texts = Expando<TextPainter>('stamp text');

/// Paints [stamp] in PDF user space (the canvas maps user space to the
/// screen), as its PDF appearance draws it (ADR-0020 §2): a symbol from
/// [stampSymbolShape], or a rounded frame with the text fitted inside it
/// (FR-NOTE-006). Like ink, a dark colour turns light on a dark page.
void paintStamp(
  ui.Canvas canvas,
  StampAnnotation stamp, [
  AnnotationTint tint = const AnnotationTint.light(),
]) {
  final colour = tint.stroke(annotationColor(stamp));
  final rect = stamp.rect.normalized();
  final cx = (rect.left + rect.right) / 2, cy = (rect.bottom + rect.top) / 2;
  canvas
    ..save()
    ..translate(cx, cy)
    // User space has y up, so a positive angle is counterclockwise.
    ..rotate(stamp.rotation * math.pi / 2)
    ..translate(-cx, -cy);
  if (stamp.symbol case final symbol?) {
    _paintSymbol(canvas, stamp.uprightRect, symbol, colour);
  } else {
    _paintText(canvas, stamp, colour);
  }
  canvas.restore();
}

void _paintSymbol(
  ui.Canvas canvas,
  PdfRect rect,
  StampSymbol symbol,
  ui.Color colour,
) {
  final square = stampSymbolSquare(rect);
  final side = square.width;
  if (!(side > 0)) return;
  ui.Offset p(double fx, double fy) =>
      ui.Offset(square.left + fx * side, square.bottom + fy * side);
  final shape = stampSymbolShape(symbol);
  final path = ui.Path();
  for (final step in shape.path) {
    switch (step) {
      case StampMoveTo(:final x, :final y):
        final at = p(x, y);
        path.moveTo(at.dx, at.dy);
      case StampLineTo(:final x, :final y):
        final at = p(x, y);
        path.lineTo(at.dx, at.dy);
      case StampCubicTo(:final x1, :final y1, :final x2, :final y2):
        final c1 = p(x1, y1), c2 = p(x2, y2), at = p(step.x, step.y);
        path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, at.dx, at.dy);
    }
  }
  canvas.drawPath(
    path,
    ui.Paint()
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = stampSymbolStroke * side
      ..strokeCap = ui.StrokeCap.round
      ..strokeJoin = ui.StrokeJoin.round
      ..color = colour,
  );
  final fill = ui.Paint()..color = colour;
  for (final dot in shape.dots) {
    canvas.drawCircle(p(dot.x, dot.y), stampDotRadius * side, fill);
  }
}

void _paintText(ui.Canvas canvas, StampAnnotation stamp, ui.Color colour) {
  final layout = StampTextLayout.of(stamp.uprightRect);
  if (layout == null) return;
  final frame = layout.frame;
  if (frame.width > 0 && frame.height > 0) {
    canvas.drawRRect(
      ui.RRect.fromLTRBR(
        frame.left,
        frame.bottom,
        frame.right,
        frame.top,
        ui.Radius.circular(layout.radius),
      ),
      ui.Paint()
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = layout.stroke
        ..color = colour,
    );
  }
  final area = layout.textArea;
  if (area == null) return;
  // Laid out once at a large size per colour; the canvas scales it to fit
  // the area, as the writer scales its font.
  var text = _texts[stamp];
  if (text == null || (text.text as TextSpan?)?.style?.color != colour) {
    text?.dispose();
    text = _texts[stamp] = _layOut(stamp.text!, colour);
  }
  if (!(text.width > 0) || !(text.height > 0)) return;
  final scale = math.min(area.width / text.width, area.height / text.height);
  canvas
    ..save()
    ..translate((area.left + area.right) / 2, (area.bottom + area.top) / 2)
    // User space has y up: flip it back, so the text stands upright.
    ..scale(scale, -scale);
  text.paint(canvas, Offset(-text.width / 2, -text.height / 2));
  canvas.restore();
}

/// [text] laid out at a size of 100, as text stamps draw it before they
/// scale it to fit.
TextPainter _layOut(String text, ui.Color colour) => TextPainter(
  text: TextSpan(
    text: text,
    style: TextStyle(
      fontSize: 100,
      fontWeight: FontWeight.bold,
      color: colour,
      height: 1,
    ),
  ),
  textDirection: TextDirection.ltr,
  maxLines: 1,
)..layout();

/// The width, in PDF points, of a text stamp of [height] that fits [text]
/// at full height between its paddings (FR-NOTE-006).
double stampTextWidth(String text, double height) {
  final painter = _layOut(text, const ui.Color(0xFF000000));
  final area = height * (1 - 2 * stampTextPadding);
  final width = painter.height > 0
      ? painter.width * area / painter.height
      : 0.0;
  painter.dispose();
  return width + 2 * stampTextPadding * height;
}
