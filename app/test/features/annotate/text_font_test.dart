// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_pdf/features/annotate/text_font.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final font in TextFont.values) {
    testWidgets('FR-NOTE-007 ${font.family} is as wide on screen as its '
        'metrics say, so lines break as in the PDF', (tester) async {
      final bytes = (await tester.runAsync(font.load))!;
      final loader = FontLoader(font.family)
        ..addFont(Future.value(ByteData.sublistView(bytes)));
      await tester.runAsync(loader.load);
      final metrics = FontMetrics.parse(bytes);
      const size = 40.0;
      // Pairs that kern, sequences that ligate, and Portuguese accents.
      for (final text in [
        'AVATAR To Ty',
        'fi ffl -> != ===',
        'Lição: são três àquelas',
        'δοξα',
      ]) {
        expect(text.runes.where((rune) => !metrics.has(rune)), isEmpty);
        final painter = TextPainter(
          text: TextSpan(
            text: text,
            style: font.style(size: size),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        final width = text.runes.fold(0.0, (w, r) => w + metrics.advance(r));
        expect(painter.width, closeTo(width * size, 0.5), reason: text);
        painter.dispose();
      }
    });
  }
}
