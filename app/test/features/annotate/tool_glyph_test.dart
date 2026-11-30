// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_pdf/features/annotate/annotation_tools.dart';
import 'package:doxa_pdf/features/annotate/preset_style_panel.dart';
import 'package:doxa_pdf/features/annotate/tool_glyph.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const darkSurface = Color(0xFF1C1F26);
  const lightSurface = Color(0xFFF4F5F8);
  const black = Color(0xFF212529);
  const yellow = Color(0xFFFFEB3B);
  const red = Color(0xFFE03131);

  ToolGlyphPainter painter(Color colour, Color background) => ToolGlyphPainter(
    tool: AnnotationTool.underline,
    foreground: const Color(0xFF888888),
    colour: colour,
    background: background,
  );

  test('ADR-0014 a colour too faint against the surface is outlined', () {
    // Black in the dark theme, pale yellow in the light one (WCAG 1.4.11).
    expect(painter(black, darkSurface).outlined, isTrue);
    expect(painter(yellow, lightSurface).outlined, isTrue);
    // Enough contrast needs no outline.
    expect(painter(black, lightSurface).outlined, isFalse);
    expect(painter(yellow, darkSurface).outlined, isFalse);
    expect(painter(red, lightSurface).outlined, isFalse);
  });

  test('the contrast ratio is the WCAG one', () {
    expect(
      contrastRatio(const Color(0xFF000000), const Color(0xFFFFFFFF)),
      closeTo(21, 0.01),
    );
    expect(contrastRatio(red, red), closeTo(1, 1e-9));
  });

  testWidgets('every tool draws a glyph in both themes', (tester) async {
    for (final brightness in Brightness.values) {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: Wrap(
            children: [
              for (final tool in AnnotationTool.values)
                ToolGlyph(tool: tool, colour: black),
            ],
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(
        find.byType(ToolGlyph),
        findsNWidgets(AnnotationTool.values.length),
      );
    }
  });

  test('#225 the smart highlighter\'s letter reads on every band colour', () {
    // Every swatch, dark custom colours and pale ones, under the
    // foregrounds of both themes.
    final bands = [
      ...presetSwatchesFor(highlights: true).map(Color.new),
      ...presetSwatchesFor(highlights: false).map(Color.new),
      const Color(0xFF0B3D91),
      const Color(0xFF1B1B1B),
      const Color(0xFF6A1B9A),
      const Color(0xFFFFFFFF),
    ];
    for (final foreground in const [Color(0xFFE6E8EF), Color(0xFF161A23)]) {
      for (final band in bands) {
        final glyph = ToolGlyphPainter(
          tool: AnnotationTool.smartHighlighter,
          foreground: foreground,
          colour: band,
          background: lightSurface,
        );
        expect(
          contrastRatio(glyph.letterOnBand, band),
          greaterThanOrEqualTo(minimumLetterContrast),
          reason: 'band $band, foreground $foreground',
        );
      }
    }
  });
}
