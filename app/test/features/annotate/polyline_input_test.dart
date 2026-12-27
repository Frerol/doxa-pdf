// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/testing.dart';
import 'package:doxa_pdf/features/annotate/annotation_tools.dart';
import 'package:doxa_pdf/features/annotate/polyline_input.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';

import 'markup_input_test.dart' show sampleAt, screenOf;
import 'pen_input_test.dart' show PenHarness, penHarness;

typedef _Lines = ({PenHarness h, PolylineInput input});

const _a = PdfPoint(100, 300);
const _b = PdfPoint(200, 400);
const _c = PdfPoint(300, 300);

Future<_Lines> _setUp(WidgetTester tester) async {
  final h = await penHarness(tester, const FakePage(width: 400, height: 600));
  h.tools
    ..select(AnnotationTool.shape)
    ..updatePreset(
      AnnotationTool.shape,
      0,
      h.tools
          .presets(AnnotationTool.shape)[0]
          .copyWith(
            shape: ShapeChoice.polyline,
            width: 4,
            fill: () => 0xFFFFEC99,
          ),
    )
    ..choosePreset(AnnotationTool.shape, 0);
  final input = PolylineInput(
    reader: h.reader,
    tools: h.tools,
    apply: () => (command) async {
      h.recorded.add(command);
      h.reader.annotations.apply(command);
    },
  );
  addTearDown(input.dispose);
  return (h: h, input: input);
}

void _tap(_Lines s, PdfPoint at, {Offset off = Offset.zero}) => s.input
  ..start(sampleAt(screenOf(s.h.reader, at) + off), PointerDeviceKind.stylus)
  ..end();

InkAnnotation _added(_Lines s) =>
    (s.h.recorded.single as AddAnnotations).annotations.single as InkAnnotation;

InkAnnotation _live(_Lines s) => s.h.reader.liveShape.value! as InkAnnotation;

void _expectCorners(InkAnnotation ink, List<PdfPoint> corners) {
  final points = ink.strokes.single.points;
  expect(points, hasLength(corners.length));
  for (final (i, corner) in corners.indexed) {
    expect(points[i].x, closeTo(corner.x, 0.5));
    expect(points[i].y, closeTo(corner.y, 0.5));
  }
}

void main() {
  testWidgets('FR-NOTE-013 taps add corners, shown live; one near the last '
      'finishes the polyline in one command, without a fill', (tester) async {
    final s = await _setUp(tester);
    for (final corner in [_a, _b, _c]) {
      _tap(s, corner);
    }
    _expectCorners(_live(s), [_a, _b, _c]);
    expect(s.h.recorded, isEmpty);
    _tap(s, _c, off: const Offset(6, 6));
    await tester.pump();
    final ink = _added(s);
    expect(ink.shape, InkShape.polyline);
    expect(ink.fill, isNull);
    expect(ink.width, 4);
    _expectCorners(ink, [_a, _b, _c]);
    expect(s.h.reader.liveShape.value, isNull);
    expect(s.h.reader.liveCorners.value, isNull);
  });

  testWidgets('FR-NOTE-013 a tap on the first corner closes it into a filled '
      'polygon, only from three corners on', (tester) async {
    final s = await _setUp(tester);
    _tap(s, _a);
    _tap(s, _b);
    _tap(s, _a);
    expect(s.h.recorded, isEmpty);
    s.input.undoCorner();
    _tap(s, _c);
    _tap(s, _a, off: const Offset(-6, 0));
    await tester.pump();
    final ink = _added(s);
    expect(ink.shape, InkShape.polygon);
    expect(ink.fill, 0xFFEC99);
    _expectCorners(ink, [_a, _b, _c]);
  });

  testWidgets('FR-NOTE-013 a drag draws a segment, a cancelled press adds '
      'nothing, and a second tap on a lone corner adds none', (tester) async {
    final s = await _setUp(tester);
    s.input
      ..start(sampleAt(screenOf(s.h.reader, _a)), PointerDeviceKind.stylus)
      ..update(sampleAt(screenOf(s.h.reader, _b)));
    _expectCorners(_live(s), [_a, _b]);
    s.input
      ..end()
      ..start(sampleAt(screenOf(s.h.reader, _c)), PointerDeviceKind.stylus)
      ..cancel();
    _expectCorners(_live(s), [_a, _b]);
    s.input.undoCorner();
    _tap(s, _a);
    expect(s.h.recorded, isEmpty);
    // The last corner taken back leaves nothing.
    expect(s.input.undoCorner(), isTrue);
    expect(s.h.reader.liveShape.value, isNull);
    expect(s.input.undoCorner(), isFalse);
  });

  testWidgets('FR-NOTE-013 another tool keeps what is drawn; one corner '
      'alone is dropped', (tester) async {
    final s = await _setUp(tester);
    _tap(s, _a);
    s.h.tools.select(AnnotationTool.pen);
    await tester.pump();
    expect(s.h.recorded, isEmpty);
    expect(s.h.reader.liveShape.value, isNull);

    s.h.tools.select(AnnotationTool.shape);
    _tap(s, _a);
    _tap(s, _b);
    s.h.tools.select(AnnotationTool.pen);
    await tester.pump();
    _expectCorners(_added(s), [_a, _b]);
  });

  testWidgets('FR-NOTE-013 a style chosen while drawing shows on the line', (
    tester,
  ) async {
    final s = await _setUp(tester);
    _tap(s, _a);
    _tap(s, _b);
    s.h.tools.updatePreset(
      AnnotationTool.shape,
      0,
      s.h.tools.preset(AnnotationTool.shape)!.copyWith(colour: 0xFFE03131),
    );
    expect(_live(s).color, 0xE03131);
    expect(s.h.recorded, isEmpty);
  });

  testWidgets('FR-NOTE-013 choosing another shape keeps the line in its own '
      'style', (tester) async {
    final s = await _setUp(tester);
    _tap(s, _a);
    _tap(s, _b);
    s.h.tools.choosePreset(AnnotationTool.shape, ShapeChoice.arrow.index);
    await tester.pump();
    expect(_added(s).width, 4);
  });
}
