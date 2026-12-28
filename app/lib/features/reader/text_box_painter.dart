// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:doxa_core/doxa_core.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import '../annotate/text_box_fonts.dart';
import 'annotation_layer.dart';

/// Paints [box] in PDF user space (the canvas maps user space to the
/// screen), as its PDF appearance draws it (FR-NOTE-003, FR-NOTE-007). The
/// upright box is placed on [TextBoxAnnotation.rect] with its counterclockwise
/// quarter turns, exactly as the engine's appearance places it: from the
/// corner where its text starts. Its colours are those of [textBoxColours].
void paintTextBox(
  ui.Canvas canvas,
  TextBoxAnnotation box,
  TextBoxFonts fonts, [
  AnnotationTint? tint,
]) {
  final effectiveTint = tint ?? const AnnotationTint.light();
  final order = fonts.orderFor(box.fontFamily);
  var drawn = _drawn[box];
  if (drawn == null ||
      drawn.tint != effectiveTint ||
      !listEquals(drawn.order, order)) {
    final layout = fonts.layout(box);
    if (layout == null) return;
    final recorder = ui.PictureRecorder();
    _paintUpright(
      ui.Canvas(recorder),
      box,
      layout,
      order,
      fonts,
      effectiveTint,
    );
    drawn = (
      picture: recorder.endRecording(),
      order: order,
      tint: effectiveTint,
    );
    _drawn[box] = drawn;
  }
  final rect = box.rect.normalized();
  // Maps local coordinates (x right, y down from the top of the box) to PDF
  // user space, as the engine's placement matrix does for the upright box.
  final (a, b, c, d, e, f) = switch (box.rotation) {
    0 => (1.0, 0.0, 0.0, -1.0, rect.left, rect.top),
    1 => (0.0, 1.0, 1.0, 0.0, rect.left, rect.bottom),
    2 => (-1.0, 0.0, 0.0, 1.0, rect.right, rect.bottom),
    3 => (0.0, -1.0, -1.0, 0.0, rect.right, rect.top),
    _ => throw ArgumentError.value(box.rotation, 'rotation'),
  };
  canvas
    ..save()
    ..transform(
      Float64List.fromList([a, b, 0, 0, c, d, 0, 0, 0, 0, 1, 0, e, f, 0, 1]),
    )
    ..drawPicture(drawn.picture)
    ..restore();
}

/// What each box last looked like, upright: its text is not laid out again
/// for every frame of a scroll.
final _drawn =
    Expando<({ui.Picture picture, List<String> order, AnnotationTint tint})>();

/// The colours [box] shows in. Like ink, dark text turns light on a dark
/// page; over a background of its own it keeps the colours it was given,
/// which were chosen to be read together.
({ui.Color text, ui.Color? background}) textBoxColours(
  TextBoxAnnotation box,
  AnnotationTint tint,
) {
  final colour = annotationColor(box);
  return switch (box.backgroundColor) {
    null => (text: tint.stroke(colour), background: null),
    final background => (
      text: colour,
      background: ui.Color(0xFF000000 | (background & 0xFFFFFF))
          .withValues(alpha: box.opacity.clamp(0.0, 1.0)),
    ),
  };
}

void _paintUpright(
  ui.Canvas canvas,
  TextBoxAnnotation box,
  TextBoxLayout layout,
  List<String> order,
  TextBoxFonts fonts,
  AnnotationTint tint,
) {
  final (text: colour, :background) = textBoxColours(box, tint);
  if (background != null) {
    canvas.drawRect(
      ui.Rect.fromLTWH(0, 0, layout.width, layout.height),
      ui.Paint()..color = background,
    );
  }
  for (final line in layout.lines) {
    for (final run in line.runs) {
      final style = _style(
        fonts.paintFamily(order[run.fontIndex]),
        box.fontSize,
        colour,
      );
      final glyphs = run.glyphs;
      var i = 0;
      while (i < glyphs.length) {
        final glyph = glyphs[i];
        if (glyph.glyph == 0) {
          _paintMissing(canvas, glyph.x, line.baseline, box.fontSize, colour);
          i++;
          continue;
        }
        final start = i;
        final runes = <int>[];
        while (i < glyphs.length && glyphs[i].glyph != 0) {
          runes.add(glyphs[i].rune);
          i++;
        }
        final painter = TextPainter(
          text: TextSpan(text: String.fromCharCodes(runes), style: style),
          textDirection: TextDirection.ltr,
          textScaler: TextScaler.noScaling,
        )..layout();
        final baseline = painter.computeDistanceToActualBaseline(
          TextBaseline.alphabetic,
        );
        painter.paint(
          canvas,
          ui.Offset(glyphs[start].x, line.baseline - baseline),
        );
        painter.dispose();
      }
    }
  }
}

TextStyle _style(String family, double size, ui.Color colour) => TextStyle(
  fontFamily: family,
  fontSize: size,
  color: colour,
  fontWeight: FontWeight.w400,
  letterSpacing: 0,
  wordSpacing: 0,
  fontFeatures: const [
    ui.FontFeature.disable('kern'),
    ui.FontFeature.disable('liga'),
    ui.FontFeature.disable('clig'),
    ui.FontFeature.disable('calt'),
  ],
);

/// The frame of a letter no font has, [missingLetter], on the baseline at
/// [baseline], starting at [x].
void _paintMissing(
  ui.Canvas canvas,
  double x,
  double baseline,
  double fontSize,
  ui.Color colour,
) {
  const m = missingLetter;
  final outer = ui.Rect.fromLTRB(
    x + m.left * fontSize,
    baseline - m.height * fontSize,
    x + m.right * fontSize,
    baseline,
  );
  final inner = outer.deflate(m.line * fontSize);
  final path = ui.Path()
    ..fillType = ui.PathFillType.evenOdd
    ..addRect(outer);
  if (inner.width > 0 && inner.height > 0) path.addRect(inner);
  canvas.drawPath(path, ui.Paint()..color = colour);
}
