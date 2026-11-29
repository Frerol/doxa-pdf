// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../src/icons/tabler_icons.g.dart';
import 'annotation_tools.dart';

/// The app's own glyph of an annotation tool (ADR-0014): it shows what the
/// tool leaves on the page, in the colour it will use.
///
/// - Text markup: a letter "A" with a band behind it (highlight), or a line
///   under it (underline), through it (strikeout) or a wave under it
///   (squiggly), in [colour].
/// - Pens: the pen or highlighter outline with a stroke under it in
///   [colour], wider and translucent for the highlighter.
/// - Note: the note filled with [colour] under its outline.
/// - Eraser and lasso: their outline only.
///
/// A [colour] with less than 3:1 contrast against [background] (WCAG
/// non-text contrast) is outlined in the foreground colour, so black stays
/// visible in the dark theme and pale yellow in the light one. Size and
/// foreground come from the [IconTheme], as for an [Icon].
class ToolGlyph extends StatelessWidget {
  const ToolGlyph({
    super.key,
    required this.tool,
    this.colour,
    this.background,
    this.size,
  });

  final AnnotationTool tool;

  /// The colour the tool will use; the foreground when null.
  final Color? colour;

  /// What the glyph is drawn on, for the contrast check; the theme's
  /// surface when null.
  final Color? background;
  final double? size;

  @override
  Widget build(BuildContext context) {
    final icon = IconTheme.of(context);
    final side = size ?? icon.size ?? 24;
    final foreground = icon.color ?? Theme.of(context).colorScheme.onSurface;
    return CustomPaint(
      size: Size.square(side),
      painter: ToolGlyphPainter(
        tool: tool,
        foreground: foreground,
        colour: colour ?? foreground,
        background: background ?? Theme.of(context).colorScheme.surface,
        textStyle: DefaultTextStyle.of(context).style,
      ),
    );
  }
}

/// WCAG contrast ratio of two opaque colours, from 1 to 21.
double contrastRatio(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

/// WCAG 2.1 SC 1.4.11: non-text elements need 3:1 against what is behind.
const minimumGlyphContrast = 3.0;

class ToolGlyphPainter extends CustomPainter {
  ToolGlyphPainter({
    required this.tool,
    required this.foreground,
    required this.colour,
    required this.background,
    this.textStyle = const TextStyle(),
  });

  final AnnotationTool tool;
  final Color foreground;
  final Color colour;
  final Color background;
  final TextStyle textStyle;

  /// Whether the coloured part needs an outline to be seen.
  bool get outlined =>
      contrastRatio(colour.withValues(alpha: 1), background) <
      minimumGlyphContrast;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    switch (tool) {
      case AnnotationTool.smartHighlighter:
      case AnnotationTool.underline:
      case AnnotationTool.strikeout:
      case AnnotationTool.squiggly:
        _paintMarkup(canvas, s);
      case AnnotationTool.pen:
        _paintPen(canvas, s, TablerIcons.pencil, highlighter: false);
      case AnnotationTool.highlighterPen:
        _paintPen(canvas, s, TablerIcons.highlight, highlighter: true);
      case AnnotationTool.note:
        // The note's paper in the colour, under its outline (Tabler has no
        // filled note).
        canvas.drawRRect(
          RRect.fromLTRBR(
            s * 0.2,
            s * 0.2,
            s * 0.8,
            s * 0.8,
            Radius.circular(s * 0.08),
          ),
          Paint()..color = colour,
        );
        _icon(canvas, TablerIcons.note, s, foreground, Offset.zero);
      case AnnotationTool.eraser:
        _icon(canvas, TablerIcons.eraser, s, foreground, Offset.zero);
      case AnnotationTool.lasso:
        _icon(canvas, TablerIcons.lasso, s, foreground, Offset.zero);
    }
  }

  /// The line thickness, as the 2 px stroke of a 24 px icon.
  static double _line(double s) => s / 12;

  void _paintMarkup(Canvas canvas, double s) {
    final t = _line(s);
    final letter = TextPainter(
      text: TextSpan(
        text: 'A',
        style: textStyle.copyWith(
          fontSize: s * 0.66,
          fontWeight: FontWeight.w700,
          height: 1,
          color: foreground,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final origin = Offset((s - letter.width) / 2, s * 0.42 - letter.height / 2);
    final box = origin & letter.size;
    final left = s * 0.16, right = s * 0.84;
    switch (tool) {
      case AnnotationTool.smartHighlighter:
        final band = RRect.fromLTRBR(
          left,
          box.top - t * 0.5,
          right,
          box.bottom + t * 0.5,
          Radius.circular(s * 0.14),
        );
        canvas.drawRRect(band, Paint()..color = colour);
        if (outlined) {
          canvas.drawRRect(
            band,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = s / 24
              ..color = foreground,
          );
        }
        letter.paint(canvas, origin);
      case AnnotationTool.underline:
        letter.paint(canvas, origin);
        _bar(canvas, Rect.fromLTRB(left, s * 0.80, right, s * 0.80 + t));
      case AnnotationTool.strikeout:
        letter.paint(canvas, origin);
        final middle = box.top + box.height * 0.55;
        _bar(
          canvas,
          Rect.fromLTRB(left, middle - t / 2, right, middle + t / 2),
        );
      case AnnotationTool.squiggly:
        letter.paint(canvas, origin);
        final wave = Path()..moveTo(left, s * 0.84);
        const waves = 3;
        final step = (right - left) / (waves * 2);
        for (var i = 0; i < waves * 2; i++) {
          wave.relativeQuadraticBezierTo(
            step / 2,
            i.isEven ? -s * 0.09 : s * 0.09,
            step,
            0,
          );
        }
        _strokePath(canvas, wave, t);
      default:
        break;
    }
    letter.dispose();
  }

  void _paintPen(
    Canvas canvas,
    double s,
    IconData glyph, {
    required bool highlighter,
  }) {
    // The pen in the upper part, the stroke it leaves under it.
    const scale = 0.78;
    _icon(canvas, glyph, s * scale, foreground, Offset(s * 0.11, 0));
    final t = _line(s) * (highlighter ? 2.4 : 1.4);
    final y = s * 0.88;
    final bar = Rect.fromLTRB(s * 0.1, y - t / 2, s * 0.9, y + t / 2);
    _bar(
      canvas,
      bar,
      radius: highlighter ? s * 0.04 : t / 2,
      fill: highlighter ? colour.withValues(alpha: colour.a * 0.75) : colour,
    );
  }

  /// A filled bar in [fill] (the colour by default), outlined when the
  /// colour is too faint against the background.
  void _bar(Canvas canvas, Rect rect, {double? radius, Color? fill}) {
    final rrect = RRect.fromRectAndRadius(
      rect,
      Radius.circular(radius ?? rect.shortestSide / 2),
    );
    if (outlined) {
      canvas.drawRRect(
        rrect.inflate(rect.shortestSide * 0.35),
        Paint()..color = foreground,
      );
    }
    canvas.drawRRect(rrect, Paint()..color = fill ?? colour);
  }

  void _strokePath(Canvas canvas, Path path, double width) {
    if (outlined) {
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width * 1.7
          ..strokeCap = StrokeCap.round
          ..color = foreground,
      );
    }
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = colour,
    );
  }

  void _icon(
    Canvas canvas,
    IconData icon,
    double size,
    Color color,
    Offset offset,
  ) {
    final painter = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(
          fontFamily: icon.fontFamily,
          package: icon.fontPackage,
          fontSize: size,
          height: 1,
          color: color,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(canvas, offset);
    painter.dispose();
  }

  @override
  bool shouldRepaint(ToolGlyphPainter old) =>
      old.tool != tool ||
      old.foreground != foreground ||
      old.colour != colour ||
      old.background != background ||
      old.textStyle != textStyle;
}
