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
/// - Pens: the pen or highlighter outline with an S-shaped stroke under it
///   in [colour], wider for the highlighter.
/// - Note: a speech bubble filled with [colour].
/// - Eraser and lasso: their outline only.
///
/// A [colour] with less than 3:1 contrast against [background] (WCAG
/// non-text contrast) is outlined in the foreground colour, so black stays
/// visible in the dark theme and pale yellow in the light one. Foreground
/// comes from the [IconTheme], as for an [Icon].
///
/// Every line has the weight of the app's other icons (#210): a glyph is
/// drawn in a box a third larger than the [IconTheme] size ([boxScale]),
/// with the Tabler outlines at the icon size, so their 2/24 stroke matches
/// an [Icon] beside it, and the lines it draws itself as thick.
class ToolGlyph extends StatelessWidget {
  const ToolGlyph({
    super.key,
    required this.tool,
    this.colour,
    this.background,
    this.size,
    this.textBoxFill,
  });

  final AnnotationTool tool;

  /// The colour the tool will use; the foreground when null.
  final Color? colour;

  /// What the glyph is drawn on, for the contrast check; the theme's
  /// surface when null.
  final Color? background;
  final double? size;
  final Color? textBoxFill;

  /// How much larger than the icon size the glyph's box is: room for the
  /// mark under a pen, with the pen itself at the icon size.
  static const boxScale = 4 / 3;

  @override
  Widget build(BuildContext context) {
    final icon = IconTheme.of(context);
    final side = size ?? (icon.size ?? 24) * boxScale;
    final foreground = icon.color ?? Theme.of(context).colorScheme.onSurface;
    return CustomPaint(
      size: Size.square(side),
      painter: ToolGlyphPainter(
        tool: tool,
        foreground: foreground,
        colour: colour ?? foreground,
        background: background ?? Theme.of(context).colorScheme.surface,
        textBoxFill: textBoxFill,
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

/// The border of a colour dot or swatch of [colour] on a panel of
/// [scheme]: the text colour when the colour has less than 3:1 contrast
/// with the panel, so black shows in the dark theme and near-white in the
/// light one (#321); the quiet outline otherwise.
Color swatchBorder(Color colour, ColorScheme scheme) =>
    contrastRatio(colour.withValues(alpha: 1), scheme.surface) <
        minimumGlyphContrast
    ? scheme.onSurface
    : scheme.outlineVariant;

/// WCAG 2.1 SC 1.4.3: text needs 4.5:1; the letter on the highlighter's
/// band is held to it.
const minimumLetterContrast = 4.5;

class ToolGlyphPainter extends CustomPainter {
  ToolGlyphPainter({
    required this.tool,
    required this.foreground,
    required this.colour,
    required this.background,
    this.textStyle = const TextStyle(),
    this.textBoxFill,
  });

  final AnnotationTool tool;
  final Color foreground;
  final Color colour;
  final Color background;
  final TextStyle textStyle;
  final Color? textBoxFill;

  /// The colour of the letter A on the smart highlighter's band: the
  /// foreground when it reads well on the band, else dark or white,
  /// whichever reads better (#225).
  Color get letterOnBand {
    final band = colour.withValues(alpha: 1);
    if (contrastRatio(foreground.withValues(alpha: 1), band) >=
        minimumLetterContrast) {
      return foreground;
    }
    return contrastRatio(_darkLetter, band) >= contrastRatio(_lightLetter, band)
        ? _darkLetter
        : _lightLetter;
  }

  static const _darkLetter = Color(0xFF161A23);
  static const _lightLetter = Color(0xFFFFFFFF);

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
        // A speech bubble filled with the note's colour; its outline only
        // when the colour is too faint to be seen.
        _centred(canvas, TablerIconsFilled.message, s, colour);
        if (outlined) _centred(canvas, TablerIcons.message, s, foreground);
      case AnnotationTool.textBox:
        _paintTextBox(canvas, s);
      case AnnotationTool.stamp:
        _centred(canvas, TablerIcons.rubberStamp, s, foreground);
      case AnnotationTool.shape:
        _centred(canvas, TablerIcons.triangleSquareCircle, s, foreground);
      case AnnotationTool.eraser:
        _centred(canvas, TablerIcons.eraser, s, foreground);
      case AnnotationTool.select:
        _centred(canvas, TablerIcons.handStop, s, foreground);
      case AnnotationTool.lasso:
        _centred(canvas, TablerIcons.lasso, s, foreground);
    }
  }

  /// The icon size inside a box of side [s] (see [ToolGlyph.boxScale]).
  static double _iconSize(double s) => s / ToolGlyph.boxScale;

  /// The line thickness: the 2/24 stroke of a Tabler icon at the icon size.
  static double _line(double s) => _iconSize(s) / 12;

  /// A Tabler [icon] at the icon size, in the middle of the box.
  void _centred(Canvas canvas, IconData icon, double s, Color color) {
    final side = _iconSize(s);
    final inset = (s - side) / 2;
    _icon(canvas, icon, side, color, Offset(inset, inset));
  }

  void _paintTextBox(Canvas canvas, double side) {
    final fill = textBoxFill;
    if (fill != null) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(0, 0, side, side),
          Radius.circular(side / 6),
        ),
        Paint()..color = fill,
      );
    }
    final backdrop = fill == null
        ? background
        : Color.alphaBlend(fill, background);
    final visible = Color.alphaBlend(colour, backdrop);
    final style = TextStyle(
      fontSize: side * 0.72,
      fontWeight: FontWeight.w700,
      height: 1,
    );
    void letter(TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(text: 'A', style: style),
        textDirection: TextDirection.ltr,
      )..layout();
      painter.paint(
        canvas,
        Offset((side - painter.width) / 2, (side - painter.height) / 2),
      );
      painter.dispose();
    }

    if (contrastRatio(visible, backdrop) < minimumLetterContrast) {
      final outline =
          contrastRatio(_darkLetter, backdrop) >
              contrastRatio(_lightLetter, backdrop)
          ? _darkLetter
          : _lightLetter;
      letter(
        style.copyWith(
          foreground: Paint()
            ..color = outline
            ..style = PaintingStyle.stroke
            ..strokeWidth = side / 14,
        ),
      );
    }
    letter(style.copyWith(color: colour));
  }

  void _paintMarkup(Canvas canvas, double s) {
    final t = _line(s);
    final letter = TextPainter(
      text: TextSpan(
        text: 'A',
        style: textStyle.copyWith(
          fontSize: s * 0.66,
          fontWeight: FontWeight.w700,
          height: 1,
          color: tool == AnnotationTool.smartHighlighter
              ? letterOnBand
              : foreground,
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
    // The pen in the upper part, at the icon size, and under it the stroke
    // it leaves: an S-shaped curve, as handwriting.
    final pen = _iconSize(s);
    _icon(canvas, glyph, pen, foreground, Offset(s - pen - s * 0.1, 0));
    final t = _line(s) * (highlighter ? 2.2 : 1.3);
    // One smooth S lying on its side, from lower left to upper right.
    final curve = Path()
      ..moveTo(s * 0.12, s * 0.9)
      ..cubicTo(s * 0.48, s * 1.06, s * 0.52, s * 0.7, s * 0.88, s * 0.84);
    _strokePath(
      canvas,
      curve,
      t,
      cap: highlighter ? StrokeCap.butt : StrokeCap.round,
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

  void _strokePath(
    Canvas canvas,
    Path path,
    double width, {
    Color? colour,
    StrokeCap cap = StrokeCap.round,
  }) {
    if (outlined) {
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width * 1.6
          ..strokeCap = cap
          ..strokeJoin = StrokeJoin.round
          ..color = foreground,
      );
    }
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = cap
        ..strokeJoin = StrokeJoin.round
        ..color = colour ?? this.colour,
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
      old.textBoxFill != textBoxFill ||
      old.textStyle != textStyle;
}
