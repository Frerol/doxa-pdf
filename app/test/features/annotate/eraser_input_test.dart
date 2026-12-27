// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/testing.dart';
import 'package:doxa_pdf/features/annotate/annotation_tools.dart';
import 'package:doxa_pdf/features/annotate/eraser_input.dart';
import 'package:doxa_pdf/features/annotate/tool_input.dart';
import 'package:doxa_pdf/features/reader/reader_view.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';

import 'markup_input_test.dart' show sampleAt, screenOf;
import 'pen_input_test.dart' show PenHarness, penHarness;

final _modified = DateTime.utc(2026, 1, 1);
final _erasedAt = DateTime.utc(2026, 1, 2);

InkAnnotation _ink(String id, {double y = 300, bool byDoxa = true}) =>
    InkAnnotation(
      id: id,
      pageIndex: 0,
      strokes: [
        InkStroke([PdfPoint(50, y), PdfPoint(250, y)], pressures: [0.2, 0.8]),
      ],
      width: 2,
      byDoxa: byDoxa,
      modified: _modified,
    );

final _markup = TextMarkup(
  id: 'markup',
  pageIndex: 0,
  kind: MarkupKind.highlight,
  quads: const [
    PdfQuad(
      PdfPoint(130, 335),
      PdfPoint(170, 335),
      PdfPoint(130, 320),
      PdfPoint(170, 320),
    ),
  ],
  byDoxa: true,
);

Future<PenHarness> _harness(
  WidgetTester tester,
  List<Annotation> annotations,
) => penHarness(
  tester,
  FakePage(width: 400, height: 600, annotations: annotations),
);

EraserInput _eraser(PenHarness h) => EraserInput(
  reader: h.reader,
  tools: h.tools,
  apply: () => (command) async {
    h.recorded.add(command);
    h.reader.annotations.apply(command);
  },
  clock: () => _erasedAt,
);

PageSample _at(PenHarness h, double x, double y) =>
    sampleAt(screenOf(h.reader, PdfPoint(x, y)));

void main() {
  for (final (shape, mode, point) in [
    (InkShape.arrow, EraserMode.partial, const PdfPoint(193, 320)),
    (InkShape.arrow, EraserMode.stroke, const PdfPoint(193, 320)),
    (InkShape.arrow, EraserMode.partial, const PdfPoint(140, 300)),
    (InkShape.line, EraserMode.partial, const PdfPoint(140, 300)),
  ]) {
    testWidgets('FR-NOTE-004 ${mode.name} erase removes a ${shape.name} '
        'whole at ${point.x}', (tester) async {
      final original = InkAnnotation(
        id: 'shape',
        pageIndex: 0,
        strokes: [
          InkStroke(const [PdfPoint(50, 300), PdfPoint(250, 300)]),
        ],
        width: 20,
        shape: shape,
        byDoxa: true,
      );
      final h = await _harness(tester, [original]);
      h.tools.select(AnnotationTool.eraser);
      h.tools.updatePreset(
        AnnotationTool.eraser,
        0,
        h.tools
            .preset(AnnotationTool.eraser)!
            .copyWith(width: 4, eraserMode: mode),
      );
      _eraser(h)
        ..start(_at(h, point.x, point.y), PointerDeviceKind.stylus)
        ..end();
      await tester.pump();

      expect(h.reader.annotations.page(0), isEmpty);
      h.reader.annotations.apply(h.recorded.single.inverse());
      expect(h.reader.annotations.page(0).values.single, original);
    });
  }

  testWidgets('FR-NOTE-013 the eraser removes a polygon whole by the edge '
      'that closes it', (tester) async {
    final original = InkAnnotation(
      id: 'shape',
      pageIndex: 0,
      strokes: [
        InkStroke(const [
          PdfPoint(100, 200),
          PdfPoint(300, 200),
          PdfPoint(300, 400),
          PdfPoint(100, 400),
        ]),
      ],
      width: 2,
      shape: InkShape.polygon,
      byDoxa: true,
    );
    final h = await _harness(tester, [original]);
    h.tools.select(AnnotationTool.eraser);
    _eraser(h)
      ..start(_at(h, 100, 300), PointerDeviceKind.stylus)
      ..end();
    await tester.pump();
    expect(h.reader.annotations.page(0), isEmpty);
  });

  for (final mode in EraserMode.values) {
    testWidgets('FR-NOTE-004 ${mode.name} erase removes a filled rectangle '
        'whole by its outline, never from inside its fill', (tester) async {
      final shape = ShapeAnnotation(
        id: 'shape',
        pageIndex: 0,
        kind: ShapeKind.rectangle,
        rect: const PdfRect(100, 200, 300, 400),
        width: 2,
        fill: 0xFFEC99,
        byDoxa: true,
      );
      final h = await _harness(tester, [shape]);
      h.tools
        ..select(AnnotationTool.eraser)
        ..updatePreset(
          AnnotationTool.eraser,
          0,
          h.tools
              .preset(AnnotationTool.eraser)!
              .copyWith(width: 6, eraserMode: mode),
        );
      _eraser(h)
        ..start(_at(h, 200, 300), PointerDeviceKind.stylus)
        ..end();
      await tester.pump();
      expect(h.recorded, isEmpty);

      _eraser(h)
        ..start(_at(h, 100, 300), PointerDeviceKind.stylus)
        ..end();
      await tester.pump();
      expect(h.reader.annotations.page(0), isEmpty);
      h.reader.annotations.apply(h.recorded.single.inverse());
      expect(h.reader.annotations.page(0).values.single, shape);
    });
  }

  testWidgets('FR-INK-005 a fast pass splits ink and undo restores it', (
    tester,
  ) async {
    final original = _ink('ink');
    final h = await _harness(tester, [
      original,
      InkAnnotation(
        id: 'dot',
        pageIndex: 0,
        strokes: [
          InkStroke([const PdfPoint(150, 310)]),
        ],
        width: original.width,
        byDoxa: true,
      ),
    ]);
    final before = h.reader.annotations.page(0);
    h.tools.select(AnnotationTool.eraser);
    final input = _eraser(h)
      ..start(_at(h, 150, 270), PointerDeviceKind.stylus)
      ..update(_at(h, 150, 340));
    await tester.pump();
    // Nothing is erased before the pen lifts: the preview shows what will
    // go, and the touched annotations leave the page's own drawing.
    expect(h.recorded, isEmpty);
    expect(h.reader.annotations.page(0), before);
    final preview = h.reader.eraserPreview.value!;
    expect(preview.original.map((a) => a.id), unorderedEquals(['ink', 'dot']));
    expect((preview.kept.single as InkAnnotation).strokes, hasLength(2));
    expect(h.reader.drawnAnnotations(0), isEmpty);
    expect(h.reader.eraserCursor.value, isNotNull);

    input.end();
    await tester.pump();
    expect(h.reader.eraserCursor.value, isNull);
    expect(h.reader.eraserPreview.value, isNull);
    expect(h.reader.drawnAnnotations(0), isNotEmpty);
    final command = h.recorded.single as EraseStrokeSegments;
    final after = h.reader.annotations.page(0).values.single as InkAnnotation;
    final [left, right] = after.strokes;
    expect(left.points.first, original.strokes.single.points.first);
    expect(right.points.last, original.strokes.single.points.last);
    expect(left.points.last.x, lessThan(150));
    expect(right.points.first.x, greaterThan(150));
    expect(left.pressures!.last, greaterThan(left.pressures!.first));
    expect(right.pressures!.first, lessThan(right.pressures!.last));
    expect(after.modified, _erasedAt);
    h.reader.annotations.apply(command.inverse());
    expect(h.reader.annotations.page(0), before);
  });

  testWidgets('FR-INK-005 whole-stroke erasing takes only the touched '
      'stroke, the piece a partial pass left', (tester) async {
    // One annotation with two strokes, as a word written in two strokes.
    final word = InkAnnotation(
      id: 'word',
      pageIndex: 0,
      strokes: [
        InkStroke(const [PdfPoint(50, 300), PdfPoint(250, 300)]),
        InkStroke(const [PdfPoint(50, 340), PdfPoint(250, 340)]),
      ],
      width: 2,
      byDoxa: true,
      modified: _modified,
    );
    final h = await _harness(tester, [word]);
    h.tools.select(AnnotationTool.eraser);
    // A partial pass cuts the first stroke in two.
    _eraser(h)
      ..start(_at(h, 150, 290), PointerDeviceKind.stylus)
      ..update(_at(h, 150, 310))
      ..end();
    await tester.pump();
    expect(
      (h.reader.annotations.page(0)['word']! as InkAnnotation).strokes,
      hasLength(3),
    );

    h.tools.updatePreset(
      AnnotationTool.eraser,
      0,
      h.tools
          .preset(AnnotationTool.eraser)!
          .copyWith(eraserMode: EraserMode.stroke),
    );
    // Touching the right piece removes it alone.
    _eraser(h)
      ..start(_at(h, 230, 295), PointerDeviceKind.stylus)
      ..update(_at(h, 230, 305))
      ..end();
    await tester.pump();
    final left =
        (h.reader.annotations.page(0)['word']! as InkAnnotation).strokes;
    expect(left, hasLength(2));
    expect(
      left.any((s) => s.points.first.x == 50 && s.points.first.y == 300),
      isTrue,
    );
    expect(left.any((s) => s.points.first.y == 340), isTrue);
  });

  testWidgets('FR-INK-005 a wide highlighter erases where the eraser meets '
      'its edge', (tester) async {
    final band = InkAnnotation(
      id: 'band',
      pageIndex: 0,
      tool: InkTool.highlighter,
      strokes: [
        InkStroke(const [PdfPoint(50, 300), PdfPoint(250, 300)]),
      ],
      width: 12,
      byDoxa: true,
      modified: _modified,
    );
    final h = await _harness(tester, [band]);
    h.tools.select(AnnotationTool.eraser);
    // Along the band's upper edge, 5 pt from its centreline; the smallest
    // eraser (6 pt) does not reach the centreline.
    _eraser(h)
      ..start(_at(h, 140, 305), PointerDeviceKind.stylus)
      ..update(_at(h, 160, 305))
      ..end();
    await tester.pump();
    final strokes =
        (h.reader.annotations.page(0)['band']! as InkAnnotation).strokes;
    expect(strokes, hasLength(2));
  });

  testWidgets('FR-INK-005 a cancelled pass puts back what it erased', (
    tester,
  ) async {
    final h = await _harness(tester, [_ink('ink')]);
    final before = h.reader.annotations.page(0);
    h.tools.select(AnnotationTool.eraser);
    _eraser(h)
      ..start(_at(h, 150, 270), PointerDeviceKind.stylus)
      ..update(_at(h, 150, 340))
      ..cancel();
    await tester.pump();
    expect(h.recorded, isEmpty);
    expect(h.reader.annotations.page(0), before);
    expect(h.reader.eraserCursor.value, isNull);
  });

  testWidgets('FR-INK-005 whole-stroke erasing only deletes touched Doxa ink', (
    tester,
  ) async {
    final touched = _ink('touched');
    final untouched = _ink('untouched', y: 340);
    final foreign = _ink('foreign', byDoxa: false);
    final h = await _harness(tester, [touched, untouched, foreign]);
    h.tools
      ..select(AnnotationTool.eraser)
      ..updatePreset(
        AnnotationTool.eraser,
        0,
        h.tools
            .preset(AnnotationTool.eraser)!
            .copyWith(eraserMode: EraserMode.stroke),
      );
    _eraser(h)
      ..start(_at(h, 150, 300), PointerDeviceKind.mouse)
      ..end();
    await tester.pump();

    final command = h.recorded.single as EraseStrokeSegments;
    expect(command.erasures.single.before, touched);
    expect(command.erasures.single.after, isNull);
    expect(
      h.reader.annotations.page(0).values,
      unorderedEquals([untouched, foreign]),
    );
  });

  testWidgets(
    'FR-INK-005 one pass groups ink and markup when ink-only is off',
    (tester) async {
      final original = _ink('ink');
      final h = await _harness(tester, [original, _markup]);
      h.tools.select(AnnotationTool.eraser);
      final input = _eraser(h)
        ..start(_at(h, 150, 290), PointerDeviceKind.stylus)
        ..update(_at(h, 150, 350))
        ..end();
      await tester.pump();
      final inkOnly = h.recorded.single as EraseStrokeSegments;
      expect(h.reader.annotations.page(0)[_markup.id], _markup);
      h.reader.annotations.apply(inkOnly.inverse());
      h.recorded.clear();

      h.tools.updatePreset(
        AnnotationTool.eraser,
        0,
        h.tools.preset(AnnotationTool.eraser)!.copyWith(inkOnly: false),
      );
      input
        ..start(_at(h, 150, 290), PointerDeviceKind.stylus)
        ..update(_at(h, 150, 350))
        ..end();
      await tester.pump();
      final group = h.recorded.single as CommandGroup;
      expect(group.commands, [
        isA<EraseStrokeSegments>(),
        isA<DeleteAnnotations>(),
      ]);
      expect(h.reader.annotations.page(0), isNot(contains(_markup.id)));
      h.reader.annotations.apply(group.inverse());
      expect(h.reader.annotations.page(0), {
        original.id: original,
        _markup.id: _markup,
      });
    },
  );

  testWidgets(
    'FR-INK-006/007 the side button and eraser end keep the active tool',
    (tester) async {
      final original = _ink('ink');
      final h = await _harness(tester, [original]);
      const sideButton = PointerDownEvent(
        kind: PointerDeviceKind.stylus,
        buttons: kPrimaryStylusButton,
      );
      h.tools.choosePreset(AnnotationTool.eraser, 2);
      final input = ToolInput([_eraser(h), h.input]);
      for (final (tool, kind) in [
        (AnnotationTool.pen, inputKind(sideButton)),
        (null, PointerDeviceKind.invertedStylus),
      ]) {
        h.tools.select(tool);
        expect(input.accepts(kind), isTrue);
        // Off the stroke and outside the first eraser preset's reach.
        input
          ..start(_at(h, 150, 308), kind)
          ..end();
        await tester.pump();
        final command = h.recorded.single as EraseStrokeSegments;
        expect(h.tools.active, tool);
        expect(h.reader.annotations.page(0)[original.id], isNot(original));
        h.reader.annotations.apply(command.inverse());
        h.recorded.clear();
      }
    },
  );

  testWidgets('FR-INK-006 a finger and a missing session cannot erase', (
    tester,
  ) async {
    final h = await _harness(tester, []);
    final input = _eraser(h);
    expect(input.accepts(PointerDeviceKind.stylus), isFalse);
    expect(input.accepts(PointerDeviceKind.mouse), isFalse);
    h.tools.select(AnnotationTool.eraser);
    expect(input.accepts(PointerDeviceKind.touch), isFalse);
    final readOnly = EraserInput(
      reader: h.reader,
      tools: h.tools,
      apply: () => null,
    );
    expect(readOnly.accepts(PointerDeviceKind.stylus), isFalse);
    expect(readOnly.accepts(PointerDeviceKind.invertedStylus), isFalse);
  });

  testWidgets('FR-INK-005 a miss and a cancelled pass record nothing', (
    tester,
  ) async {
    final original = _ink('ink');
    final h = await _harness(tester, [original]);
    h.tools.select(AnnotationTool.eraser);
    final input = _eraser(h)
      ..start(_at(h, 150, 350), PointerDeviceKind.stylus)
      ..end();
    await tester.pump();
    expect(h.recorded, isEmpty);
    input
      ..start(_at(h, 150, 290), PointerDeviceKind.stylus)
      ..update(_at(h, 150, 310))
      ..cancel()
      ..end();
    await tester.pump();
    expect(h.recorded, isEmpty);
    expect(h.reader.annotations.page(0).values.single, original);
  });

  testWidgets('FR-ANNO-008 the eraser leaves a locked annotation alone', (
    tester,
  ) async {
    final ink = _ink('ink');
    final locked = ink.copyWith(flags: ink.flags | Annotation.lockedFlag);
    final h = await _harness(tester, [locked]);
    h.tools.select(AnnotationTool.eraser);
    _eraser(h)
      ..start(_at(h, 150, 270), PointerDeviceKind.stylus)
      ..update(_at(h, 150, 340))
      ..end();
    await tester.pump();
    expect(h.recorded, isEmpty);
    expect(h.reader.annotations.page(0)['ink'], locked);
  });
}
