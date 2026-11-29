// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

/// The dictionary's icon: a closed book, as Tabler draws it, with a letter
/// "A" on its cover; drawn by the app because Tabler has no such glyph
/// (ADR-0014).
/// Size and colour come from the [IconTheme], as for an [Icon].
class DictionaryIcon extends StatelessWidget {
  const DictionaryIcon({super.key, this.size, this.color});

  final double? size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final side = size ?? theme.size ?? 24;
    return CustomPaint(
      size: Size.square(side),
      painter: _DictionaryPainter(
        color: color ?? theme.color ?? const Color(0xFF000000),
        textStyle: DefaultTextStyle.of(context).style,
      ),
    );
  }
}

class _DictionaryPainter extends CustomPainter {
  _DictionaryPainter({required this.color, required this.textStyle});

  final Color color;
  final TextStyle textStyle;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final unit = s / 24;
    // Tabler's book-2 outline (MIT) on its 24 px grid, without the title
    // line, so the letter has the cover to itself.
    final book = Path()
      ..moveTo(19, 4)
      ..lineTo(19, 20)
      ..lineTo(7, 20)
      ..arcToPoint(const Offset(5, 18), radius: const Radius.circular(2))
      ..lineTo(5, 6)
      ..arcToPoint(const Offset(7, 4), radius: const Radius.circular(2))
      ..close()
      ..moveTo(19, 16)
      ..lineTo(7, 16)
      ..arcToPoint(
        const Offset(5, 18),
        radius: const Radius.circular(2),
        clockwise: false,
      );
    canvas
      ..save()
      ..scale(unit)
      ..drawPath(
        book,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = color,
      )
      ..restore();
    // The letter in the middle of the cover (x 5–19, y 4–16).
    final letter = TextPainter(
      text: TextSpan(
        text: 'A',
        style: textStyle.copyWith(
          fontSize: s * 0.48,
          fontWeight: FontWeight.w800,
          height: 1,
          color: color,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    letter.paint(
      canvas,
      Offset(12 * unit - letter.width / 2, 10.4 * unit - letter.height / 2),
    );
    letter.dispose();
  }

  @override
  bool shouldRepaint(_DictionaryPainter old) =>
      old.color != color || old.textStyle != textStyle;
}
