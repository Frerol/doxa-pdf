// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_engine/testing.dart';
import 'package:doxa_ink/doxa_ink.dart';
import 'package:doxa_pdf/features/annotate/annotation_tools.dart';
import 'package:doxa_pdf/features/annotate/markup_input.dart';
import 'package:doxa_pdf/features/annotate/pen_input.dart';
import 'package:doxa_pdf/features/annotate/tool_input.dart';
import 'package:doxa_pdf/features/reader/annotation_layer.dart';
import 'package:doxa_pdf/features/reader/reader_controller.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Size;

import '../reader/test_images.dart';
import 'markup_input_test.dart' show path, sampleAt, screenOf;

typedef PenHarness = ({
  ReaderController reader,
  AnnotationTools tools,
  PenInput input,
  List<AnnotationCommand> recorded,
});

Future<PenHarness> penHarness(
  WidgetTester tester,
  FakePage page, {
  String? Function()? author,
}) async {
  final engine = FakePdfEngine({
    'a.pdf': FakeDocument(pages: [page]),
  });
  final opened = await engine.open(const FileSource('a.pdf')) as DocumentOpened;
  final decoder = await FakeDecoder.create(tester);
  final reader = ReaderController(
    engine: engine,
    document: opened.handle,
    info: opened.info,
    decoder: decoder.call,
  )..resize(const Size(400, 600), 1);
  addTearDown(reader.dispose);
  await reader.pageDetails(0);
  await reader.annotations.load(0);
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
  final tools = AnnotationTools(author: author)..select(AnnotationTool.pen);
  addTearDown(tools.dispose);
  final recorded = <AnnotationCommand>[];
  final input = PenInput(
    reader: reader,
    tools: tools,
    // As the session does: what the reader draws follows each command.
    apply: () => (command) async {
      recorded.add(command);
      reader.annotations.apply(command);
    },
  );
  return (reader: reader, tools: tools, input: input, recorded: recorded);
}

/// Draws through [points] of page 0, from [at] for 100 ms.
Future<void> stroke(
  WidgetTester tester,
  PenHarness h,
  List<PdfPoint> points, {
  PointerDeviceKind kind = PointerDeviceKind.stylus,
  double? Function(int i)? pressure,
  Duration at = Duration.zero,
}) async {
  final step = const Duration(milliseconds: 100) ~/ points.length;
  double? pressureAt(int i) => pressure != null
      ? pressure(i)
      : (kind == PointerDeviceKind.stylus ? 0.5 : null);
  h.input.start(
    sampleAt(
      screenOf(h.reader, points.first),
      pressure: pressureAt(0),
      time: at,
    ),
    kind,
  );
  for (final (i, point) in points.indexed.skip(1)) {
    h.input.update(
      sampleAt(
        screenOf(h.reader, point),
        pressure: pressureAt(i),
        time: at + step * i,
      ),
    );
  }
  h.input.end();
  for (var i = 0; i < 5; i++) {
    await tester.pump();
  }
}

InkAnnotation inkOf(AnnotationCommand command) => switch (command) {
  AddAnnotations(:final annotations) => annotations.single as InkAnnotation,
  UpdateAnnotation(:final after) => after as InkAnnotation,
  _ => throw StateError('Not an ink command: $command'),
};

void main() {
  const blank = FakePage(width: 400, height: 600);
  final line = path(const PdfPoint(50, 300), const PdfPoint(250, 340));

  testWidgets('FR-INK-001 a stroke becomes Doxa ink in the preset style', (
    tester,
  ) async {
    final h = await penHarness(tester, blank);
    h.tools.updatePreset(
      AnnotationTool.pen,
      0,
      h.tools
          .preset(AnnotationTool.pen)!
          .copyWith(
            colour: 0xFF1971C2,
            width: 3,
            opacity: 0.8,
            lineStyle: InkLineStyle.dashed,
          ),
    );
    await stroke(tester, h, line);

    final ink = inkOf(h.recorded.single);
    expect(h.recorded.single, isA<AddAnnotations>());
    expect(ink.byDoxa, isTrue);
    expect(ink.tool, InkTool.pen);
    expect(ink.color, 0x1971C2);
    expect(ink.width, 3);
    expect(ink.opacity, 0.8);
    expect(ink.lineStyle, InkLineStyle.dashed);
    final points = ink.strokes.single.points;
    expect(points.first.x, closeTo(50, 0.5));
    expect(points.first.y, closeTo(300, 0.5));
    expect(points.last.x, closeTo(250, 0.5));
    expect(points.last.y, closeTo(340, 0.5));
    expect(h.reader.liveStroke.value, isNull);
  });

  testWidgets('FR-INK-001 a dense stroke is stored thinned and rounded', (
    tester,
  ) async {
    final h = await penHarness(tester, blank);
    // 400 samples 0.25 pt apart, as a fast digitizer reports a slow line.
    await stroke(
      tester,
      h,
      path(const PdfPoint(50, 300), const PdfPoint(150, 300), steps: 400),
    );
    final points = inkOf(h.recorded.single).strokes.single.points;
    final perPoint = 100 / (points.length - 1);
    expect(perPoint, greaterThan(PenInput.sampleStep * 0.9));
    expect(points.first.x, closeTo(50, 0.01));
    expect(points.last.x, closeTo(150, 0.01));
    for (final p in points) {
      expect((p.x * 100).roundToDouble(), closeTo(p.x * 100, 1e-6));
      expect((p.y * 100).roundToDouble(), closeTo(p.y * 100, 1e-6));
    }
  });

  testWidgets('FR-INK-003 the live stroke lies where the ink it becomes '
      'lands, with every stabilisation', (tester) async {
    final h = await penHarness(tester, blank);
    // A long scribble: loops and a pressure that changes.
    final scribble = [
      for (var i = 0; i <= 600; i++)
        PdfPoint(
          60 + i * 0.4 + 20 * math.cos(i / 9),
          300 + 25 * math.sin(i / 7),
        ),
    ];
    for (final stabilisation in Stabilisation.values) {
      h.tools.updatePreset(
        AnnotationTool.pen,
        h.tools.chosenIndex(AnnotationTool.pen),
        h.tools
            .preset(AnnotationTool.pen)!
            .copyWith(stabilisation: stabilisation),
      );
      LiveStroke? live;
      void keep() => live = h.reader.liveStroke.value ?? live;
      h.reader.liveStroke.addListener(keep);
      h.recorded.clear();
      await stroke(
        tester,
        h,
        scribble,
        pressure: (i) => 0.3 + 0.5 * (i % 100) / 100,
        at: Duration(seconds: 10 * (stabilisation.index + 1)),
      );
      h.reader.liveStroke.removeListener(keep);
      final ink = inkOf(h.recorded.single).strokes.last;
      final drawn = [for (final p in live!.points) InkSample(p.x, p.y, 0.5, 0)];
      // Within the simplification and rounding of the stored stroke.
      const reach = PenInput.tolerance + PenInput.precision;
      for (final p in ink.points) {
        expect(
          distanceToPolyline(p.x, p.y, drawn),
          lessThanOrEqualTo(reach),
          reason: '$stabilisation',
        );
      }
      expect(live!.points.first, ink.points.first);
    }
  });

  testWidgets('FR-INK-001 a stroke keeps its shape within the tolerance', (
    tester,
  ) async {
    final h = await penHarness(tester, blank);
    // A quarter circle of 60 pt radius, densely sampled.
    final arc = [
      for (var i = 0; i <= 300; i++)
        PdfPoint(
          100 + 60 * math.cos(i / 300 * math.pi / 2),
          300 + 60 * math.sin(i / 300 * math.pi / 2),
        ),
    ];
    await stroke(tester, h, arc);
    final points = inkOf(h.recorded.single).strokes.single.points;
    expect(points.length, lessThan(arc.length ~/ 4));
    // Every sample drawn lies within the tolerance (and the rounding) of
    // the stored line.
    double distanceToStored(PdfPoint p) {
      var best = double.infinity;
      for (var i = 1; i < points.length; i++) {
        final a = points[i - 1], b = points[i];
        final dx = b.x - a.x, dy = b.y - a.y;
        final t = (((p.x - a.x) * dx + (p.y - a.y) * dy) / (dx * dx + dy * dy))
            .clamp(0.0, 1.0);
        best = math.min(
          best,
          math.sqrt(
            math.pow(p.x - a.x - t * dx, 2) + math.pow(p.y - a.y - t * dy, 2),
          ),
        );
      }
      return best;
    }

    for (final p in arc) {
      expect(
        distanceToStored(p),
        lessThan(PenInput.tolerance + PenInput.precision + 0.02),
      );
    }

    // A straight line needs only its ends.
    await stroke(
      tester,
      h,
      path(const PdfPoint(50, 100), const PdfPoint(150, 100), steps: 400),
      at: const Duration(seconds: 5),
    );
    expect(inkOf(h.recorded.last).strokes.last.points, hasLength(2));
  });

  testWidgets('FR-INK-011 strokes in quick succession join one ink', (
    tester,
  ) async {
    final h = await penHarness(tester, blank);
    await stroke(tester, h, line);
    await stroke(
      tester,
      h,
      path(const PdfPoint(50, 200), const PdfPoint(250, 200)),
      at: const Duration(milliseconds: 300),
    );

    expect(h.recorded, hasLength(2));
    final first = inkOf(h.recorded.first);
    final joined = h.recorded.last as UpdateAnnotation;
    expect(joined.before, first);
    expect(inkOf(joined).id, first.id);
    expect(inkOf(joined).strokes, hasLength(2));
    expect(h.reader.annotations.page(0).values.single, inkOf(joined));
  });

  testWidgets('FR-ANNO-006 new ink carries the author name; ink it joins '
      'keeps its own', (tester) async {
    String? name = 'Placeholder Author';
    final h = await penHarness(tester, blank, author: () => name);
    await stroke(tester, h, line);
    expect(inkOf(h.recorded.last).author, 'Placeholder Author');

    // A stroke that joins that ink edits it: its author stays.
    name = 'Another Placeholder';
    await stroke(tester, h, line, at: const Duration(milliseconds: 300));
    expect(h.recorded.last, isA<UpdateAnnotation>());
    expect(inkOf(h.recorded.last).author, 'Placeholder Author');

    name = null;
    await stroke(tester, h, line, at: const Duration(seconds: 3));
    expect(h.recorded.last, isA<AddAnnotations>());
    expect(inkOf(h.recorded.last).author, isNull);
  });

  testWidgets('FR-INK-011 a pause, a new style or an undo starts new ink', (
    tester,
  ) async {
    final h = await penHarness(tester, blank);
    await stroke(tester, h, line);
    // After the grouping window.
    await stroke(tester, h, line, at: const Duration(seconds: 3));
    expect(h.recorded.last, isA<AddAnnotations>());

    // Another preset.
    h.tools.choosePreset(AnnotationTool.pen, 1);
    await stroke(tester, h, line, at: const Duration(milliseconds: 3200));
    expect(h.recorded.last, isA<AddAnnotations>());

    // The last ink was undone (deleted) before the next stroke.
    final last = h.recorded.last as AddAnnotations;
    h.reader.annotations.apply(last.inverse());
    await stroke(tester, h, line, at: const Duration(milliseconds: 3400));
    expect(h.recorded.last, isA<AddAnnotations>());
    expect(h.recorded.whereType<UpdateAnnotation>(), isEmpty);
  });

  testWidgets('FR-INK-002 the width follows pressure only when it is on', (
    tester,
  ) async {
    final h = await penHarness(tester, blank);
    double ramp(int i) => i / (line.length - 1);
    await stroke(tester, h, line, pressure: ramp);
    final pressed = inkOf(h.recorded.last).strokes.single;
    final widths = strokeWidths(pressed, 2, InkTool.pen);
    expect(widths.last, greaterThan(widths.first));

    // A mouse has no pressure: constant width.
    await stroke(
      tester,
      h,
      line,
      kind: PointerDeviceKind.mouse,
      at: const Duration(seconds: 5),
    );
    expect(inkOf(h.recorded.last).strokes.last.pressures, isNull);

    h.tools.updatePreset(
      AnnotationTool.pen,
      0,
      h.tools.preset(AnnotationTool.pen)!.copyWith(pressure: false),
    );
    await stroke(
      tester,
      h,
      line,
      pressure: ramp,
      at: const Duration(seconds: 10),
    );
    expect(inkOf(h.recorded.last).strokes.last.pressures, isNull);
  });

  testWidgets('FR-INK-002 the pen type maps the pressure', (tester) async {
    final h = await penHarness(tester, blank);
    h.tools.updatePreset(
      AnnotationTool.pen,
      0,
      h.tools.preset(AnnotationTool.pen)!.copyWith(nib: PenNib.fountain),
    );
    await stroke(tester, h, line, pressure: (_) => 0.3);
    expect(
      inkOf(h.recorded.single).strokes.single.pressures,
      everyElement(closeTo(nibPressure(PenNib.fountain, 0.3), 1e-9)),
    );
  });

  testWidgets('FR-INK-004 the highlighter pen draws flat, straight if set', (
    tester,
  ) async {
    final h = await penHarness(tester, blank);
    h.tools
      ..select(AnnotationTool.highlighterPen)
      ..updatePreset(
        AnnotationTool.highlighterPen,
        0,
        h.tools
            .preset(AnnotationTool.highlighterPen)!
            .copyWith(straightLine: true, pressure: true),
      );
    final wobbly = [
      for (final (i, p) in line.indexed)
        PdfPoint(p.x, p.y + (i.isEven ? 6 : -6)),
    ];
    await stroke(tester, h, wobbly);
    final ink = inkOf(h.recorded.single);
    expect(ink.tool, InkTool.highlighter);
    expect(ink.strokes.single.points, hasLength(2));
    expect(ink.strokes.single.pressures, isNull);
  });

  testWidgets('FR-INK-006 a stylus or a mouse draws, a finger never does', (
    tester,
  ) async {
    final h = await penHarness(tester, blank);
    expect(h.input.accepts(PointerDeviceKind.touch), isFalse);
    expect(h.input.accepts(PointerDeviceKind.stylus), isTrue);
    expect(h.input.accepts(PointerDeviceKind.mouse), isTrue);
    expect(h.input.accepts(PointerDeviceKind.invertedStylus), isFalse);
    h.tools.select(AnnotationTool.underline);
    expect(h.input.accepts(PointerDeviceKind.stylus), isFalse);
  });

  testWidgets('a cancelled stroke leaves nothing', (tester) async {
    final h = await penHarness(tester, blank);
    h.input
      ..start(
        sampleAt(screenOf(h.reader, line.first), pressure: 0.5),
        PointerDeviceKind.stylus,
      )
      ..update(sampleAt(screenOf(h.reader, line.last), pressure: 0.5));
    // The live stroke is built for the next frame.
    await tester.pump();
    expect(h.reader.liveStroke.value, isNotNull);
    h.input.cancel();
    await tester.pump();
    expect(h.reader.liveStroke.value, isNull);
    expect(h.recorded, isEmpty);
  });

  testWidgets('the tool input sends each tool to its own input', (
    tester,
  ) async {
    final h = await penHarness(tester, blank);
    final markups = <AnnotationCommand>[];
    final input = ToolInput([
      MarkupInput(
        reader: h.reader,
        tools: h.tools,
        apply: () =>
            (c) async => markups.add(c),
      ),
      h.input,
    ]);
    h.tools.select(AnnotationTool.pen);
    input
      ..start(
        sampleAt(screenOf(h.reader, line.first), pressure: 0.5),
        PointerDeviceKind.stylus,
      )
      ..update(sampleAt(screenOf(h.reader, line.last), pressure: 0.5))
      ..end();
    for (var i = 0; i < 5; i++) {
      await tester.pump();
    }
    expect(h.recorded, hasLength(1));
    expect(markups, isEmpty);
    // With no tool the stylus still writes, with the pen (#280); the
    // mouse pans and a finger never draws.
    h.tools.select(null);
    expect(input.accepts(PointerDeviceKind.stylus), isTrue);
    expect(input.accepts(PointerDeviceKind.mouse), isFalse);
    expect(input.accepts(PointerDeviceKind.touch), isFalse);
  });
}
