// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:ui' as ui;

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_pdf/features/annotate/text_box_fonts.dart';
import 'package:doxa_pdf/features/annotate/text_font.dart';
import 'package:doxa_pdf/features/reader/annotation_layer.dart';
import 'package:doxa_pdf/features/reader/text_box_painter.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _side = 120;

Future<TextBoxFonts> _loadFonts(WidgetTester tester) async {
  final fonts = TextBoxFonts();
  addTearDown(fonts.dispose);
  await tester.runAsync(() async {
    await fonts.load();
    for (final font in TextFont.values) {
      final bytes = await font.load();
      final loader = FontLoader(font.family)
        ..addFont(Future.value(ByteData.sublistView(bytes)));
      await loader.load();
    }
  });
  return fonts;
}

/// [box] painted on a transparent 120 × 120 canvas whose user space has y
/// up, as a page's has; the RGBA bytes.
Future<ByteData> _paint(
  WidgetTester tester,
  TextBoxAnnotation box,
  TextBoxFonts fonts,
) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder)
    ..translate(0, _side.toDouble())
    ..scale(1, -1);
  paintTextBox(canvas, box, fonts);
  final picture = recorder.endRecording();
  return (await tester.runAsync(() async {
    final image = await picture.toImage(_side, _side);
    final bytes = await image.toByteData();
    image.dispose();
    picture.dispose();
    return bytes!;
  }))!;
}

/// The colour at user-space ([x], [y]).
ui.Color _at(ByteData bytes, double x, double y) {
  final i = ((_side - y).floor() * _side + x.floor()) * 4;
  return ui.Color.fromARGB(
    bytes.getUint8(i + 3),
    bytes.getUint8(i),
    bytes.getUint8(i + 1),
    bytes.getUint8(i + 2),
  );
}

/// The number of inked pixels inside and outside [rect] in PDF user space.
(int, int) _inkCounts(ByteData bytes, PdfRect rect) {
  final r = rect.normalized();
  var inside = 0, outside = 0;
  for (var row = 0; row < _side; row++) {
    for (var col = 0; col < _side; col++) {
      final i = (row * _side + col) * 4;
      if (bytes.getUint8(i + 3) == 0) continue;
      final x = col + 0.5, y = _side - row - 0.5;
      if (x >= r.left && x <= r.right && y >= r.bottom && y <= r.top) {
        inside++;
      } else {
        outside++;
      }
    }
  }
  return (inside, outside);
}

/// A box with its rect sized to the layout, anchored at (20, 20).
TextBoxAnnotation _box(
  TextBoxFonts fonts,
  String text, {
  int rotation = 0,
  int? background,
  double fontSize = 18,
}) {
  final probe = TextBoxAnnotation(
    id: 'box',
    pageIndex: 0,
    rect: const PdfRect(0, 0, 1, 1),
    text: text,
    fontFamily: TextFont.sans.family,
    fontSize: fontSize,
    backgroundColor: background,
    rotation: rotation,
    byDoxa: true,
  );
  final layout = fonts.layout(probe)!;
  final odd = rotation.isOdd;
  final width = odd ? layout.height : layout.width;
  final height = odd ? layout.width : layout.height;
  return probe.copyWith(rect: PdfRect(20, 20, 20 + width, 20 + height));
}

void main() {
  testWidgets('FR-NOTE-003 a text box paints inside its rect and nowhere '
      'else, at every rotation', (tester) async {
    final fonts = await _loadFonts(tester);
    for (final rotation in [0, 1, 2, 3]) {
      final box = _box(fonts, 'Doxa', rotation: rotation);
      final bytes = await _paint(tester, box, fonts);
      final (inside, outside) = _inkCounts(bytes, box.rect);
      expect(inside, greaterThan(20), reason: 'rotation $rotation');
      expect(outside, 0, reason: 'rotation $rotation');
    }
  });

  testWidgets('FR-NOTE-003 a text box draws its background in its colour', (
    tester,
  ) async {
    final fonts = await _loadFonts(tester);
    final box = _box(fonts, '', background: 0xFFEC99, fontSize: 20);
    final bytes = await _paint(tester, box, fonts);
    final colour = _at(bytes, box.rect.left + 1.5, box.rect.bottom + 1.5);
    expect(colour.a, greaterThan(0.99));
    expect(colour.r, greaterThan(0.99));
    expect(colour.g, greaterThan(0.9));
    expect(colour.b, lessThan(0.7));
    final (_, outside) = _inkCounts(bytes, box.rect);
    expect(outside, 0);
  });

  testWidgets('FR-NOTE-007 a glyph no font has is its empty frame, not the '
      'character Flutter would draw', (tester) async {
    final fonts = await _loadFonts(tester);
    final box = _box(fonts, '😀', fontSize: 40);
    final layout = fonts.layout(box)!;
    final line = layout.lines.single;
    final glyph = line.runs.single.glyphs.single;
    expect(glyph.glyph, 0);
    final bytes = await _paint(tester, box, fonts);
    const m = missingLetter;
    final size = box.fontSize;
    final left = box.rect.left + glyph.x + m.left * size;
    final right = box.rect.left + glyph.x + m.right * size;
    final x = (left + right) / 2;
    final top = line.baseline - m.height * size;
    final frameY = box.rect.top - (top + m.line * size / 2);
    final centreY = box.rect.top - (top + m.height * size / 2);
    expect(_at(bytes, x, frameY).a, greaterThan(0.5));
    expect(_at(bytes, x, centreY).a, 0);
  });

  testWidgets('FR-NOTE-003 nothing is painted before a font is ready', (
    tester,
  ) async {
    final fonts = TextBoxFonts();
    addTearDown(fonts.dispose);
    final box = TextBoxAnnotation(
      id: 'box',
      pageIndex: 0,
      rect: const PdfRect(20, 20, 80, 60),
      text: 'Doxa',
      fontFamily: TextFont.sans.family,
      fontSize: 18,
      backgroundColor: 0xFFEC99,
      byDoxa: true,
    );
    final bytes = await _paint(tester, box, fonts);
    final (inside, outside) = _inkCounts(bytes, box.rect);
    expect(inside, 0);
    expect(outside, 0);
  });

  test('FR-NOTE-003 on a dark page dark text turns light, but not over a '
      'background of its own', () {
    const page = ui.Color(0xFF101010);
    final tint = AnnotationTint.forPage(page);
    TextBoxAnnotation box(int? background) => TextBoxAnnotation(
      id: 'box',
      pageIndex: 0,
      rect: const PdfRect(0, 0, 40, 20),
      text: 'Doxa',
      fontFamily: TextFont.sans.family,
      fontSize: 12,
      color: 0x101010,
      backgroundColor: background,
      byDoxa: true,
    );
    double contrast(ui.Color a, ui.Color b) {
      final x = a.computeLuminance() + 0.05, y = b.computeLuminance() + 0.05;
      return x > y ? x / y : y / x;
    }

    final bare = textBoxColours(box(null), tint);
    expect(contrast(bare.text, page), greaterThan(4.5));
    final card = textBoxColours(box(0xFFF19B), tint);
    expect(contrast(card.text, card.background!), greaterThan(4.5));
  });
}
