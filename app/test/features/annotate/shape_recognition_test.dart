// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/testing.dart';
import 'package:doxa_ink/doxa_ink.dart';
import 'package:doxa_pdf/features/annotate/annotation_at.dart';
import 'package:doxa_pdf/features/annotate/annotation_tools.dart';
import 'package:doxa_pdf/features/annotate/pen_input.dart';
import 'package:doxa_pdf/features/annotate/shape_building.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';

import 'markup_input_test.dart' show path, sampleAt, screenOf;
import 'pen_input_test.dart' show PenHarness, penHarness;

typedef _Pen = ({PenHarness h, PenInput input, List<void> vibrations});

Future<_Pen> _setUp(WidgetTester tester, {Future<void>? saved}) async {
  final h = await penHarness(tester, const FakePage(width: 400, height: 600));
  final vibrations = <void>[];
  final input = PenInput(
    reader: h.reader,
    tools: h.tools,
    apply: () => (command) async {
      h.recorded.add(command);
      await saved;
      h.reader.annotations.apply(command);
    },
    onRecognized: () => vibrations.add(null),
  );
  addTearDown(input.dispose);
  return (h: h, input: input, vibrations: vibrations);
}

var _time = Duration.zero;

void _to(_Pen p, PdfPoint at, {Offset off = Offset.zero}) => p.input.update(
  sampleAt(
    screenOf(p.h.reader, at) + off,
    pressure: 0.5,
    time: _time += const Duration(milliseconds: 8),
  ),
);

/// Draws through [points] and leaves the pen down.
Future<void> _draw(WidgetTester tester, _Pen p, List<PdfPoint> points) async {
  p.input.start(
    sampleAt(
      screenOf(p.h.reader, points.first),
      pressure: 0.5,
      time: _time += const Duration(milliseconds: 100),
    ),
    PointerDeviceKind.stylus,
  );
  for (final point in points.skip(1)) {
    _to(p, point);
  }
  await tester.pump();
}

Future<void> _hold(WidgetTester tester) =>
    tester.pump(PenInput.holdToRecognize);

Future<void> _lift(WidgetTester tester, _Pen p) async {
  p.input.end();
  for (var i = 0; i < 5; i++) {
    await tester.pump();
  }
}

Annotation _added(AnnotationCommand command) =>
    (command as AddAnnotations).annotations.single;

final _line = path(const PdfPoint(100, 300), const PdfPoint(250, 340));

/// A closed box around (200, 300), 160 × 100 pt, leaning by [degrees].
List<PdfPoint> _box(double degrees) {
  final t = degrees * math.pi / 180;
  final corners = [
    for (final (x, y) in [(-80, -50), (80, -50), (80, 50), (-80, 50)])
      PdfPoint(
        200 + x * math.cos(t) - y * math.sin(t),
        300 + x * math.sin(t) + y * math.cos(t),
      ),
  ];
  return [
    for (var i = 0; i < 4; i++) ...path(corners[i], corners[(i + 1) % 4]),
  ];
}

void main() {
  testWidgets('FR-INK-010 a held stroke becomes a line in the pen\'s style, '
      'with one vibration and in one undo step', (tester) async {
    final saved = Completer<void>();
    final p = await _setUp(tester, saved: saved.future);
    final preset = p.h.tools.preset(AnnotationTool.pen)!;
    await _draw(tester, p, _line);
    expect(p.h.reader.liveStroke.value, isNotNull);
    await _hold(tester);
    final live = p.h.reader.liveShape.value;
    expect(live, isNotNull);
    expect(p.h.reader.liveStroke.value, isNull);
    expect(p.vibrations, hasLength(1));
    expect(p.h.recorded, isEmpty);

    // Lifting the pen moves it a little: the shape stays as it is.
    _to(p, const PdfPoint(270, 360));
    await tester.pump();
    expect(p.h.reader.liveStroke.value, isNull);
    await _lift(tester, p);
    // It shows until the page draws the one it becomes.
    expect(p.h.reader.liveShape.value, live);
    saved.complete();
    await tester.pump();
    expect(p.h.reader.liveShape.value, isNull);

    final ink = _added(p.h.recorded.single) as InkAnnotation;
    expect(ink, live);
    expect(ink.shape, InkShape.line);
    expect(ink.width, preset.width);
    expect(ink.color, preset.colour & 0xFFFFFF);
    final [from, to] = ink.strokes.single.points;
    expect(from.x, closeTo(100, 1));
    expect(to.x, closeTo(250, 1));
    expect(to.y, closeTo(340, 1));
  });

  testWidgets('FR-INK-010 a held line that is almost level becomes level', (
    tester,
  ) async {
    final p = await _setUp(tester);
    await _draw(
      tester,
      p,
      path(const PdfPoint(100, 300), const PdfPoint(300, 312)),
    );
    await _hold(tester);
    await _lift(tester, p);
    final ink = _added(p.h.recorded.single) as InkAnnotation;
    final [from, to] = ink.strokes.single.points;
    expect(to.y, from.y);
    expect(to.x - from.x, closeTo(200, 2));
  });

  testWidgets('FR-INK-010 a held box that leans a little becomes an upright '
      'rectangle where it was drawn', (tester) async {
    final p = await _setUp(tester);
    await _draw(tester, p, _box(6));
    await _hold(tester);
    await _lift(tester, p);
    final shape = _added(p.h.recorded.single) as ShapeAnnotation;
    expect(shape.kind, ShapeKind.rectangle);
    expect(shape.fill, isNull);
    final xs = shapeOutline(shape).map((q) => q.x).toList()..sort();
    final ys = shapeOutline(shape).map((q) => q.y).toList()..sort();
    expect(xs.last - xs.first, closeTo(160, 5));
    expect(ys.last - ys.first, closeTo(100, 5));
    expect((xs.first + xs.last) / 2, closeTo(200, 3));
    expect((ys.first + ys.last) / 2, closeTo(300, 3));
  });

  testWidgets('FR-INK-010 a stroke stays ink without a hold, and when it '
      'looks like no shape', (tester) async {
    final p = await _setUp(tester);
    final wave = [
      for (var i = 0; i <= 60; i++)
        PdfPoint(100 + i * 3, 300 + 40 * math.sin(i / 5)),
    ];
    for (final (points, held) in [(_line, false), (wave, true)]) {
      p.h.recorded.clear();
      await _draw(tester, p, points);
      if (held) await _hold(tester);
      expect(p.h.reader.liveShape.value, isNull);
      await _lift(tester, p);
      final ink = switch (p.h.recorded.single) {
        AddAnnotations(:final annotations) => annotations.single,
        UpdateAnnotation(:final after) => after,
        final other => throw StateError('$other'),
      } as InkAnnotation;
      expect(ink.shape, isNull);
    }
    expect(p.vibrations, isEmpty);
  });

  testWidgets('FR-INK-010 FR-NOTE-013 a box or an ellipse drawn at a slant '
      'keeps it, as a polygon', (tester) async {
    final p = await _setUp(tester);
    const t = 35 * math.pi / 180;
    PdfPoint turned(double x, double y) => PdfPoint(
      200 + x * math.cos(t) - y * math.sin(t),
      300 + x * math.sin(t) + y * math.cos(t),
    );
    final ellipse = [
      for (var i = 0; i <= 72; i++)
        turned(
          90 * math.cos(i * math.pi / 36),
          40 * math.sin(i * math.pi / 36),
        ),
    ];
    // The ends of the long axis of the ellipse, a corner of the box.
    for (final (points, reached) in [
      (_box(35), [turned(80, 50), turned(-80, 50)]),
      (ellipse, [turned(90, 0), turned(-90, 0), turned(0, 40)]),
    ]) {
      p.h.recorded.clear();
      await _draw(tester, p, points);
      await _hold(tester);
      await _lift(tester, p);
      final ink = _added(p.h.recorded.single) as InkAnnotation;
      expect(ink.shape, InkShape.polygon);
      final corners = ink.strokes.single.points;
      if (points != ellipse) expect(corners, hasLength(4));
      for (final at in reached) {
        final nearest = corners
            .map(
              (c) =>
                  math.sqrt(math.pow(c.x - at.x, 2) + math.pow(c.y - at.y, 2)),
            )
            .reduce(math.min);
        expect(nearest, lessThan(5), reason: '$at');
      }
    }
  });

  testWidgets('FR-INK-010 FR-NOTE-013 a held triangle becomes one, level '
      'when its base almost is', (tester) async {
    final p = await _setUp(tester);
    for (final (degrees, level) in [(5.0, true), (20.0, false)]) {
      p.h.recorded.clear();
      final t = degrees * math.pi / 180;
      final corners = [
        for (final (x, y) in [(-80, -50), (80, -50), (0, 70)])
          PdfPoint(
            200 + x * math.cos(t) - y * math.sin(t),
            300 + x * math.sin(t) + y * math.cos(t),
          ),
      ];
      await _draw(tester, p, [
        for (var i = 0; i < 3; i++) ...path(corners[i], corners[(i + 1) % 3]),
      ]);
      await _hold(tester);
      await _lift(tester, p);
      final ink = _added(p.h.recorded.single) as InkAnnotation;
      expect(ink.shape, InkShape.polygon);
      final points = ink.strokes.single.points;
      expect(points, hasLength(3));
      final ys = points.map((q) => q.y).toList()..sort();
      expect(ys[1] - ys[0], level ? closeTo(0, 0.01) : greaterThan(40));
    }
  });

  testWidgets('FR-INK-010 a trembling pen still rests; one that moves on '
      'does not', (tester) async {
    final p = await _setUp(tester);
    await _draw(tester, p, _line);
    const steps = 10;
    // The first tremble may still count as the end of the stroke.
    for (var i = 0; i <= steps; i++) {
      _to(p, _line.last, off: Offset(i.isEven ? 5 : 0, i.isEven ? 0 : 5));
      await tester.pump(PenInput.holdToRecognize ~/ steps);
    }
    expect(p.h.reader.liveShape.value, isNotNull);
    p.input.cancel();
    expect(p.h.reader.liveShape.value, isNull);

    // As slow, but going on: drawing, not resting.
    await _draw(tester, p, _line);
    for (var i = 1; i <= steps; i++) {
      _to(p, _line.last, off: Offset(i * 3.0, 0));
      await tester.pump(PenInput.holdToRecognize ~/ steps);
    }
    expect(p.h.reader.liveShape.value, isNull);
    await _lift(tester, p);
  });

  testWidgets('FR-INK-010 handwriting after a shape starts new ink, not the '
      'ink from before it', (tester) async {
    final p = await _setUp(tester);
    await _draw(tester, p, _line);
    await _lift(tester, p);
    await _draw(tester, p, _line);
    await _hold(tester);
    await _lift(tester, p);
    await _draw(tester, p, _line);
    await _lift(tester, p);
    expect(p.h.recorded, everyElement(isA<AddAnnotations>()));
    expect(p.h.recorded, hasLength(3));
  });

  testWidgets('FR-INK-010 the preset\'s switch, straight lines and the '
      'highlighter pen keep a held stroke as ink', (tester) async {
    final p = await _setUp(tester);
    Future<void> staysInk() async {
      await _draw(tester, p, _line);
      await _hold(tester);
      expect(p.h.reader.liveShape.value, isNull);
      p.input.cancel();
    }

    final preset = p.h.tools.preset(AnnotationTool.pen)!;
    void use(ToolPreset preset) =>
        p.h.tools.updatePreset(AnnotationTool.pen, 0, preset);
    p.h.tools.choosePreset(AnnotationTool.pen, 0);
    use(preset.copyWith(recognizeShapes: false));
    await staysInk();
    use(preset.copyWith(straightLine: true));
    await staysInk();
    p.h.tools.select(AnnotationTool.highlighterPen);
    await staysInk();
  });

  test('FR-INK-010 a hand-drawn circle is made upright whatever its lean, a '
      'flat ellipse only when it hardly leans', () {
    EllipseShape ellipse(double ry, double degrees) => EllipseShape(
      centre: const PdfPoint(0, 0),
      rx: 100,
      ry: ry,
      angle: degrees * math.pi / 180,
      error: 0,
    );
    expect(uprightShape(ellipse(85, 45)), isNotNull);
    expect(uprightShape(ellipse(40, 45)), isNull);
    expect(uprightShape(ellipse(40, 5)), isNotNull);
    // Drawn standing: its long axis is upright.
    final standing = uprightShape(ellipse(40, 88))!;
    expect(standing.b.y - standing.a.y, closeTo(200, 1));
    expect(standing.b.x - standing.a.x, closeTo(80, 1));
  });
}
