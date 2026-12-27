// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/testing.dart';
import 'package:doxa_pdf/features/annotate/annotation_at.dart';
import 'package:doxa_pdf/features/annotate/annotation_tools.dart';
import 'package:doxa_pdf/features/annotate/shape_input.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';

import 'markup_input_test.dart' show sampleAt, screenOf;
import 'pen_input_test.dart' show PenHarness, penHarness;

typedef _Shapes = ({PenHarness h, ShapeInput input});

Future<_Shapes> _setUp(
  WidgetTester tester,
  ShapeChoice shape, {
  Future<void>? saved,
}) async {
  final h = await penHarness(tester, const FakePage(width: 400, height: 600));
  h.tools
    ..select(AnnotationTool.shape)
    ..updatePreset(
      AnnotationTool.shape,
      0,
      h.tools
          .presets(AnnotationTool.shape)[0]
          .copyWith(
            shape: shape,
            width: 4,
            opacity: 0.5,
            lineStyle: InkLineStyle.dashed,
          ),
    )
    ..choosePreset(AnnotationTool.shape, 0);
  final input = ShapeInput(
    reader: h.reader,
    tools: h.tools,
    apply: () => (command) async {
      h.recorded.add(command);
      await saved;
      h.reader.annotations.apply(command);
    },
  );
  return (h: h, input: input);
}

void _press(_Shapes s, PdfPoint at) =>
    s.input.start(sampleAt(screenOf(s.h.reader, at)), PointerDeviceKind.stylus);

void _moveTo(_Shapes s, PdfPoint at) =>
    s.input.update(sampleAt(screenOf(s.h.reader, at)));

Annotation _added(_Shapes s) =>
    (s.h.recorded.single as AddAnnotations).annotations.single;

void main() {
  for (final (choice, shape) in [
    (ShapeChoice.line, InkShape.line),
    (ShapeChoice.arrow, InkShape.arrow),
  ]) {
    testWidgets('FR-NOTE-004 a drag draws a ${choice.name} from its start to '
        'its end with the preset\'s style, in one command', (tester) async {
      final s = await _setUp(tester, choice);
      _press(s, const PdfPoint(250, 200));
      _moveTo(s, const PdfPoint(300, 100));
      _moveTo(s, const PdfPoint(100, 300));
      s.input.end();
      await tester.pump();
      final ink = _added(s) as InkAnnotation;
      expect(ink.shape, shape);
      final [from, to] = ink.strokes.single.points;
      expect(from.x, closeTo(250, 0.5));
      expect(from.y, closeTo(200, 0.5));
      expect(to.x, closeTo(100, 0.5));
      expect(to.y, closeTo(300, 0.5));
      expect(ink.width, 4);
      expect(ink.opacity, 0.5);
      expect(ink.lineStyle, InkLineStyle.dashed);
      expect(ink.byDoxa, isTrue);
    });
  }

  for (final (choice, kind) in [
    (ShapeChoice.rectangle, ShapeKind.rectangle),
    (ShapeChoice.ellipse, ShapeKind.ellipse),
  ]) {
    testWidgets('FR-NOTE-004 a drag in any direction draws a ${choice.name} '
        'whose outline passes under both ends, with the preset\'s fill', (
      tester,
    ) async {
      final s = await _setUp(tester, choice);
      final preset = s.h.tools.preset(AnnotationTool.shape)!;
      s.h.tools.updatePreset(
        AnnotationTool.shape,
        0,
        preset.copyWith(fill: () => 0xFFFFEC99),
      );
      _press(s, const PdfPoint(250, 200));
      _moveTo(s, const PdfPoint(100, 300));
      s.input.end();
      await tester.pump();
      final shape = _added(s) as ShapeAnnotation;
      expect(shape.kind, kind);
      expect(shape.fill, 0xFFEC99);
      expect(shape.color, preset.colour & 0xFFFFFF);
      expect(shape.lineStyle, InkLineStyle.dashed);
      // The outline is drawn inside the rectangle, its middle on the drag.
      final outline = shapeOutline(shape);
      final xs = outline.map((p) => p.x).toList()..sort();
      final ys = outline.map((p) => p.y).toList()..sort();
      expect(xs.first, closeTo(100, 0.5));
      expect(xs.last, closeTo(250, 0.5));
      expect(ys.first, closeTo(200, 0.5));
      expect(ys.last, closeTo(300, 0.5));
    });
  }

  for (final choice in [ShapeChoice.line, ShapeChoice.arrowBoth]) {
    testWidgets('FR-NOTE-004 a ${choice.name} close to one of the eight '
        'compass directions takes it, shown live; others keep their angle', (
      tester,
    ) async {
      final s = await _setUp(tester, choice);
      const from = PdfPoint(200, 300);
      _press(s, from);
      double heading() {
        final ink = s.h.reader.liveShape.value! as InkAnnotation;
        final [a, b] = ink.strokes.single.points;
        return math.atan2(b.y - a.y, b.x - a.x) * 180 / math.pi;
      }

      for (var compass = -135; compass <= 180; compass += 45) {
        for (final (off, snaps) in [(-4, true), (4, true), (15, false)]) {
          final t = (compass + off) * math.pi / 180;
          _moveTo(
            s,
            PdfPoint(from.x + 120 * math.cos(t), from.y + 120 * math.sin(t)),
          );
          final expected = compass + (snaps ? 0 : off);
          final apart = (heading() - expected + 540) % 360 - 180;
          expect(
            apart,
            closeTo(0, snaps ? 0.01 : 0.5),
            reason: '$compass° and $off°',
          );
        }
      }
      s.input.cancel();
    });
  }

  testWidgets('FR-NOTE-014 a drag draws an arrow with the tip and the ends '
      'of its choice', (tester) async {
    for (final choice in ShapeChoice.arrows) {
      final s = await _setUp(tester, choice);
      _press(s, const PdfPoint(100, 200));
      _moveTo(s, const PdfPoint(300, 200));
      s.input.end();
      await tester.pump();
      final ink = _added(s) as InkAnnotation;
      expect(ink.shape, InkShape.arrow);
      expect(ink.arrowTip, choice.arrowTip);
      expect(ink.bothEnds, choice.bothEnds);
    }
  });

  testWidgets('FR-NOTE-013 a drag in any direction draws a polygon in its '
      'box, with the preset\'s style and fill', (tester) async {
    final s = await _setUp(tester, ShapeChoice.pentagon);
    final preset = s.h.tools.preset(AnnotationTool.shape)!;
    s.h.tools.updatePreset(
      AnnotationTool.shape,
      0,
      preset.copyWith(fill: () => 0xFFFFEC99),
    );
    _press(s, const PdfPoint(250, 200));
    _moveTo(s, const PdfPoint(100, 300));
    s.input.end();
    await tester.pump();
    final ink = _added(s) as InkAnnotation;
    expect(ink.shape, InkShape.polygon);
    expect(ink.fill, 0xFFEC99);
    expect(ink.lineStyle, InkLineStyle.dashed);
    expect(ink.width, 4);
    final corners = ink.strokes.single.points;
    expect(corners, hasLength(5));
    final xs = corners.map((p) => p.x).toList()..sort();
    final ys = corners.map((p) => p.y).toList()..sort();
    expect(xs.first, closeTo(100, 0.5));
    expect(xs.last, closeTo(250, 0.5));
    expect(ys.first, closeTo(200, 0.5));
    expect(ys.last, closeTo(300, 0.5));
  });

  testWidgets('FR-NOTE-004 the shape shows live, and stays until the page '
      'draws the one it becomes', (tester) async {
    final saved = Completer<void>();
    final s = await _setUp(tester, ShapeChoice.ellipse, saved: saved.future);
    _press(s, const PdfPoint(100, 100));
    _moveTo(s, const PdfPoint(150, 150));
    final small = s.h.reader.liveShape.value! as ShapeAnnotation;
    _moveTo(s, const PdfPoint(200, 200));
    final live = s.h.reader.liveShape.value! as ShapeAnnotation;
    expect(live.rect.width, greaterThan(small.rect.width));
    expect(s.h.recorded, isEmpty);
    s.input.end();
    await tester.pump();
    expect(s.h.reader.liveShape.value, live);
    saved.complete();
    await tester.pump();
    expect(s.h.reader.liveShape.value, isNull);
    expect(s.h.reader.annotations.page(0)[live.id], live);
  });

  testWidgets('FR-NOTE-004 a drag past the page\'s edge keeps the shape on '
      'the page', (tester) async {
    final s = await _setUp(tester, ShapeChoice.line);
    _press(s, const PdfPoint(200, 300));
    _moveTo(s, const PdfPoint(900, 300));
    s.input.end();
    await tester.pump();
    final ink = _added(s) as InkAnnotation;
    expect(ink.strokes.single.points.last.x, closeTo(400, 0.5));
  });

  testWidgets('FR-NOTE-004 a tap and a cancelled drag draw nothing', (
    tester,
  ) async {
    final s = await _setUp(tester, ShapeChoice.arrow);
    _press(s, const PdfPoint(200, 300));
    s.input.end();
    _press(s, const PdfPoint(200, 300));
    _moveTo(s, const PdfPoint(300, 300));
    s.input.cancel();
    await tester.pump();
    expect(s.h.recorded, isEmpty);
    expect(s.h.reader.liveShape.value, isNull);
  });

  testWidgets('FR-NOTE-004 only the stylus and the mouse draw shapes, and '
      'only with the shape tool', (tester) async {
    final s = await _setUp(tester, ShapeChoice.line);
    expect(s.input.accepts(PointerDeviceKind.stylus), isTrue);
    expect(s.input.accepts(PointerDeviceKind.mouse), isTrue);
    expect(s.input.accepts(PointerDeviceKind.touch), isFalse);
    s.h.tools.select(AnnotationTool.pen);
    expect(s.input.accepts(PointerDeviceKind.stylus), isFalse);
  });
}
