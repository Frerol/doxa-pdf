// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_pdf/features/reader/annotation_layer.dart';
import 'package:doxa_pdf/features/reader/stamp_painter.dart';
import 'package:flutter_test/flutter_test.dart';

const _side = 100;

/// [stamp] painted on a transparent 100 × 100 canvas whose user space has
/// y up, as a page's has; the RGBA bytes.
Future<ByteData> _paint(
  WidgetTester tester,
  StampAnnotation stamp, [
  AnnotationTint tint = const AnnotationTint.light(),
]) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder)
    ..translate(0, _side.toDouble())
    ..scale(1, -1);
  paintStamp(canvas, stamp, tint);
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

StampAnnotation _symbol(StampSymbol symbol, {int color = 0x2F9E44}) =>
    StampAnnotation(
      id: 'symbol',
      pageIndex: 0,
      rect: const PdfRect(10, 10, 90, 90),
      symbol: symbol,
      color: color,
      byDoxa: true,
    );

void main() {
  testWidgets('FR-NOTE-006 a turned stamp is drawn turned counterclockwise in '
      'user space, as its PDF appearance is', (tester) async {
    final upright = await _paint(tester, _symbol(StampSymbol.check));
    final turned = await _paint(
      tester,
      StampAnnotation(
        id: 'turned',
        pageIndex: 0,
        rect: const PdfRect(10, 10, 90, 90),
        symbol: StampSymbol.check,
        rotation: 1,
        color: 0x2F9E44,
        byDoxa: true,
      ),
    );
    // The check's corner, at (0.40, 0.26) of its square, turns to
    // (0.74, 0.40).
    expect(_at(upright, 42, 30.8).a, 1);
    expect(_at(turned, 42, 30.8).a, 0);
    expect(_at(turned, 69.2, 42).a, 1);
  });

  testWidgets('FR-NOTE-006 a symbol is drawn along its shared shape, in the '
      "stamp's colour, and nowhere else", (tester) async {
    final bytes = await _paint(tester, _symbol(StampSymbol.check));
    // The check's corner, at (0.40, 0.26) of its square.
    final corner = _at(bytes, 10 + 0.40 * 80, 10 + 0.26 * 80);
    expect(corner.a, greaterThan(0.9));
    expect(corner.g, greaterThan(corner.r));
    // The square's top left is empty.
    expect(_at(bytes, 15, 85).a, 0);
  });

  testWidgets('FR-NOTE-006 the dot of ? and ! is filled', (tester) async {
    for (final symbol in [StampSymbol.question, StampSymbol.exclamation]) {
      final shape = stampSymbolShape(symbol);
      final dot = shape.dots.single;
      final bytes = await _paint(tester, _symbol(symbol));
      expect(
        _at(bytes, 10 + dot.x * 80, 10 + dot.y * 80).a,
        greaterThan(0.9),
        reason: symbol.name,
      );
    }
  });

  testWidgets('FR-NOTE-006 a text stamp has its frame and its text inside, '
      'and is empty between them', (tester) async {
    final bytes = await _paint(
      tester,
      StampAnnotation(
        id: 'text',
        pageIndex: 0,
        rect: const PdfRect(5, 30, 95, 70),
        text: 'Review',
        color: 0xE03131,
        byDoxa: true,
      ),
    );
    // The frame's left side, half way up.
    expect(_at(bytes, 6, 50).a, greaterThan(0.5));
    // Just inside the frame, before the padding ends: nothing.
    expect(_at(bytes, 9, 50).a, 0);
    var inked = 0;
    for (var x = 12; x < 88; x++) {
      for (var y = 37; y < 63; y++) {
        if (_at(bytes, x.toDouble(), y.toDouble()).a > 0.5) inked++;
      }
    }
    expect(inked, greaterThan(100));
  });

  testWidgets('FR-NOTE-006 on a dark page a dark stamp turns light, as ink '
      'does', (tester) async {
    final black = _symbol(StampSymbol.check, color: 0x212529);
    final light = await _paint(tester, black);
    final dark = await _paint(
      tester,
      black,
      AnnotationTint.forPage(const ui.Color(0xFF111111)),
    );
    double luminance(ByteData bytes) =>
        _at(bytes, 10 + 0.40 * 80, 10 + 0.26 * 80).computeLuminance();
    expect(luminance(light), lessThan(0.1));
    expect(luminance(dark), greaterThan(0.5));
  });
}
