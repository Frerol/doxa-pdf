// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_pdf/features/reader/annotation_layer.dart';
import 'package:doxa_pdf/features/reader/shape_painter.dart';
import 'package:flutter_test/flutter_test.dart';

const _side = 100;

/// [shape] painted on a transparent 100 × 100 canvas whose user space has
/// y up, as a page's has; the RGBA bytes.
Future<ByteData> _paint(
  WidgetTester tester,
  Annotation shape, [
  AnnotationTint tint = const AnnotationTint.light(),
]) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder)
    ..translate(0, _side.toDouble())
    ..scale(1, -1);
  switch (shape) {
    case ShapeAnnotation():
      paintShape(canvas, shape, tint);
    case InkAnnotation():
      paintInk(canvas, shape, tint);
    default:
      throw ArgumentError.value(shape);
  }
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

ShapeAnnotation _shape(
  ShapeKind kind, {
  int? fill,
  double width = 6,
  double opacity = 1,
  int color = 0x1971C2,
}) => ShapeAnnotation(
  id: 'shape',
  pageIndex: 0,
  kind: kind,
  rect: const PdfRect(10, 10, 90, 90),
  width: width,
  fill: fill,
  color: color,
  opacity: opacity,
  byDoxa: true,
);

void main() {
  testWidgets('FR-NOTE-013 a polygon is closed and filled with its opacity '
      'laid down once; a polyline stays open', (tester) async {
    InkAnnotation ink(InkShape shape, {int? fill}) => InkAnnotation(
      id: 'ink',
      pageIndex: 0,
      strokes: [
        InkStroke(const [
          PdfPoint(20, 20),
          PdfPoint(80, 20),
          PdfPoint(80, 80),
          PdfPoint(20, 80),
        ]),
      ],
      width: 10,
      shape: shape,
      fill: fill,
      color: 0x0000FF,
      opacity: 0.5,
      byDoxa: true,
    );
    final polygon = await _paint(tester, ink(InkShape.polygon, fill: 0xFF0000));
    final centre = _at(polygon, 50, 50);
    expect(centre.a, closeTo(0.5, 0.02));
    // The bytes are premultiplied: a pure colour is as strong as its alpha.
    expect(centre.r, closeTo(0.5, 0.02));
    expect(centre.b, closeTo(0, 0.02));
    // The closing edge, over the fill and beyond it.
    for (final x in [17.0, 23.0]) {
      final edge = _at(polygon, x, 50);
      expect(edge.a, closeTo(0.5, 0.02), reason: 'at $x');
      expect(edge.b, closeTo(0.5, 0.02), reason: 'at $x');
    }
    final polyline = await _paint(tester, ink(InkShape.polyline));
    expect(_at(polyline, 20, 50).a, 0);
    expect(_at(polyline, 80, 50).a, closeTo(0.5, 0.02));
  });

  testWidgets('FR-NOTE-004 a rectangle is outlined inside its rect, and its '
      'middle is empty without a fill and filled with one', (tester) async {
    final empty = await _paint(tester, _shape(ShapeKind.rectangle));
    // Outline inset by half its width: the left side covers x 10..16.
    final side = _at(empty, 11, 50);
    expect(side.a, greaterThan(0.9));
    expect(side.b, greaterThan(side.r));
    expect(_at(empty, 50, 50).a, 0);

    final filled = await _paint(
      tester,
      _shape(ShapeKind.rectangle, fill: 0x2F9E44),
    );
    final middle = _at(filled, 50, 50);
    expect(middle.a, greaterThan(0.9));
    expect(middle.g, greaterThan(middle.r));
    expect(middle.g, greaterThan(middle.b));
  });

  testWidgets('FR-NOTE-004 an ellipse follows its curve and leaves the '
      'corners empty', (tester) async {
    final bytes = await _paint(tester, _shape(ShapeKind.ellipse, width: 4));
    // The ellipse touches its inset rect at the axes, not at the corners.
    expect(_at(bytes, 88, 50).a, greaterThan(0.9));
    expect(_at(bytes, 12, 12).a, 0);
    expect(_at(bytes, 88, 88).a, 0);
    expect(_at(bytes, 50, 50).a, 0);
  });

  testWidgets('FR-NOTE-004 at 50 % opacity the outline over the fill is not '
      'darker than the outline alone', (tester) async {
    final alone = await _paint(
      tester,
      _shape(ShapeKind.rectangle, opacity: 0.5),
    );
    final filled = await _paint(
      tester,
      _shape(ShapeKind.rectangle, fill: 0xE03131, opacity: 0.5),
    );
    final outline = _at(alone, 13, 50);
    final overlap = _at(filled, 13, 50);
    expect(outline.a, inInclusiveRange(0.4, 0.6));
    expect(overlap.a, closeTo(outline.a, 1 / 255));
    expect(overlap.r, closeTo(outline.r, 1 / 255));
    expect(overlap.g, closeTo(outline.g, 1 / 255));
    expect(overlap.b, closeTo(outline.b, 1 / 255));
  });

  testWidgets('FR-NOTE-004 on a dark page a dark shape outline turns light, '
      'as ink does', (tester) async {
    final dark = _shape(ShapeKind.rectangle, color: 0x212529);
    final light = await _paint(tester, dark);
    final tinted = await _paint(
      tester,
      dark,
      AnnotationTint.forPage(const ui.Color(0xFF111111)),
    );
    expect(_at(light, 11, 50).computeLuminance(), lessThan(0.1));
    expect(_at(tinted, 11, 50).computeLuminance(), greaterThan(0.5));
  });
}
