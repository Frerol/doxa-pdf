// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_engine/testing.dart';
import 'package:doxa_pdf/features/annotate/annotation_tools.dart';
import 'package:doxa_pdf/features/annotate/markup_input.dart';
import 'package:doxa_pdf/features/reader/reader_controller.dart';
import 'package:doxa_pdf/features/reader/reader_view.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Offset, Size;

import '../reader/test_images.dart';

/// Lines of text, each at its own left edge and baseline, with 10 × 12 pt
/// chars. PDFium's line breaks have no box.
FakePage linesPage(
  List<(String, double, double)> lines, {
  int rotation = 0,
  double width = 400,
  double height = 600,
}) {
  final text = StringBuffer();
  final boxes = <PdfRect?>[];
  for (final (i, (line, left, bottom)) in lines.indexed) {
    if (i > 0) {
      text.write('\n');
      boxes.add(null);
    }
    for (var c = 0; c < line.length; c++) {
      text.write(line[c]);
      boxes.add(
        PdfRect(left + c * 10, bottom, left + c * 10 + 10, bottom + 12),
      );
    }
  }
  return FakePage(
    width: width,
    height: height,
    rotation: rotation,
    text: text.toString(),
    charBoxes: boxes,
  );
}

/// The centre of char [c] of a line drawn by [linesPage].
PdfPoint charCentre(double left, double bottom, int c) =>
    PdfPoint(left + c * 10 + 5, bottom + 6);

typedef Harness = ({
  ReaderController reader,
  AnnotationTools tools,
  MarkupInput input,
  List<AnnotationCommand> recorded,
});

Future<Harness> harness(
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
  // The first renders settle, so no timer is left when the test ends.
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
  final tools = AnnotationTools(author: author);
  addTearDown(tools.dispose);
  final recorded = <AnnotationCommand>[];
  final input = MarkupInput(
    reader: reader,
    tools: tools,
    apply: () =>
        (command) async => recorded.add(command),
  );
  return (reader: reader, tools: tools, input: input, recorded: recorded);
}

/// [point] of page 0 on the screen.
Offset screenOf(ReaderController reader, PdfPoint point) {
  final rect = reader.documentRect(
    0,
    PdfRect(point.x, point.y, point.x, point.y),
  )!;
  return (rect.topLeft - reader.offset) * reader.zoom;
}

PageSample sampleAt(Offset position, {double? pressure, Duration? time}) =>
    (position: position, pressure: pressure, time: time ?? Duration.zero);

Future<void> drag(
  WidgetTester tester,
  Harness h,
  List<PdfPoint> points, {
  PointerDeviceKind kind = PointerDeviceKind.stylus,
}) async {
  h.input.start(sampleAt(screenOf(h.reader, points.first)), kind);
  await tester.pump();
  for (final point in points.skip(1)) {
    // Many small steps, as a real pointer moves.
    h.input.update(sampleAt(screenOf(h.reader, point)));
  }
  h.input.end();
  for (var i = 0; i < 5; i++) {
    await tester.pump();
  }
}

List<PdfPoint> path(PdfPoint from, PdfPoint to, {int steps = 20}) => [
  for (var i = 0; i <= steps; i++)
    PdfPoint(
      from.x + (to.x - from.x) * i / steps,
      from.y + (to.y - from.y) * i / steps,
    ),
];

TextMarkup onlyMarkup(List<AnnotationCommand> recorded) {
  expect(recorded, hasLength(1));
  final add = recorded.single as AddAnnotations;
  return add.annotations.single as TextMarkup;
}

void main() {
  const line = 'Doxa helps you study';

  testWidgets('FR-MARK-004 a drag on one line marks whole words', (
    tester,
  ) async {
    final h = await harness(tester, linesPage([(line, 72, 500)]));
    h.tools.select(AnnotationTool.underline);
    // From inside "Doxa" to inside "helps".
    await drag(tester, h, path(charCentre(72, 500, 1), charCentre(72, 500, 7)));
    final markup = onlyMarkup(h.recorded);
    expect(markup.kind, MarkupKind.underline);
    expect(markup.text, 'Doxa helps');
    expect(markup.quads, hasLength(1));
    expect(markup.byDoxa, isTrue);
    final preset = h.tools.preset(AnnotationTool.underline)!;
    expect(markup.color, preset.colour & 0xFFFFFF);
    expect(markup.opacity, preset.opacity);
    // FR-MARK-003: the tool stays active for the next passage.
    expect(h.tools.active, AnnotationTool.underline);
  });

  testWidgets('FR-ANNO-006 a markup carries the author name while one is set', (
    tester,
  ) async {
    String? name = 'Placeholder Author';
    final h = await harness(
      tester,
      linesPage([(line, 72, 500)]),
      author: () => name,
    );
    h.tools.select(AnnotationTool.smartHighlighter);
    final words = path(charCentre(72, 500, 1), charCentre(72, 500, 7));
    await drag(tester, h, words);
    expect(onlyMarkup(h.recorded).author, 'Placeholder Author');

    name = null;
    h.recorded.clear();
    await drag(tester, h, words);
    expect(onlyMarkup(h.recorded).author, isNull);
  });

  testWidgets('FR-MARK-009 the Rectangle mode draws an area highlight on a '
      'page without text, with a preview', (tester) async {
    final h = await harness(
      tester,
      const FakePage(width: 400, height: 600),
      author: () => 'Placeholder Author',
    );
    h.tools
      ..select(AnnotationTool.smartHighlighter)
      ..updatePreset(
        AnnotationTool.smartHighlighter,
        0,
        h.tools.preset(AnnotationTool.smartHighlighter)!.copyWith(area: true),
      );
    final points = path(const PdfPoint(250, 300), const PdfPoint(100, 420));
    h.input.start(
      sampleAt(screenOf(h.reader, points.first)),
      PointerDeviceKind.stylus,
    );
    for (final point in points.skip(1)) {
      h.input.update(sampleAt(screenOf(h.reader, point)));
    }
    final [preview] = h.reader.highlights(HighlightLayer.draft, 0);
    h.input.end();
    await tester.pump();
    expect(h.reader.highlights(HighlightLayer.draft, 0), isEmpty);

    final markup = onlyMarkup(h.recorded);
    expect(markup.area, isTrue);
    expect(markup.kind, MarkupKind.highlight);
    final rect = markup.quads.single.boundingRect;
    expect(rect, preview);
    for (final (value, wanted) in [
      (rect.left, 100.0),
      (rect.bottom, 300.0),
      (rect.right, 250.0),
      (rect.top, 420.0),
    ]) {
      expect(value, closeTo(wanted, 0.5));
    }
    final preset = h.tools.preset(AnnotationTool.smartHighlighter)!;
    expect(markup.color, preset.colour & 0xFFFFFF);
    expect(markup.opacity, preset.opacity);
    expect(markup.author, 'Placeholder Author');

    // A tap draws nothing.
    h.recorded.clear();
    await drag(tester, h, [const PdfPoint(200, 200)]);
    expect(h.recorded, isEmpty);
  });

  testWidgets('FR-MARK-004 a backward drag marks the same words', (
    tester,
  ) async {
    final h = await harness(tester, linesPage([(line, 72, 500)]));
    h.tools.select(AnnotationTool.strikeout);
    await drag(
      tester,
      h,
      path(charCentre(72, 500, 12), charCentre(72, 500, 2)),
    );
    final markup = onlyMarkup(h.recorded);
    expect(markup.kind, MarkupKind.strikeOut);
    expect(markup.text, 'Doxa helps you');
  });

  testWidgets('FR-MARK-004 a drag across lines marks one quad per line', (
    tester,
  ) async {
    final h = await harness(
      tester,
      linesPage([('first line here', 72, 500), ('second line', 72, 480)]),
    );
    h.tools.select(AnnotationTool.squiggly);
    await drag(tester, h, path(charCentre(72, 500, 7), charCentre(72, 480, 2)));
    final markup = onlyMarkup(h.recorded);
    expect(markup.kind, MarkupKind.squiggly);
    expect(markup.quads, hasLength(2));
    expect(markup.text, 'line here\nsecond');
  });

  testWidgets('FR-TEXT-005 two columns mark in reading order, not across '
      'the gutter', (tester) async {
    // PDFium reads the left column, then the right one.
    final h = await harness(
      tester,
      linesPage([
        ('left one', 20, 500),
        ('left two', 20, 480),
        ('right one', 220, 500),
        ('right two', 220, 480),
      ]),
    );
    h.tools.select(AnnotationTool.underline);
    await drag(tester, h, path(charCentre(20, 500, 5), charCentre(20, 480, 2)));
    final markup = onlyMarkup(h.recorded);
    expect(markup.text, 'one\nleft');
    for (final quad in markup.quads) {
      expect(quad.boundingRect.right, lessThanOrEqualTo(200));
    }
  });

  testWidgets('FR-MARK-004 a rotated page marks the words under the pen', (
    tester,
  ) async {
    final h = await harness(
      tester,
      linesPage([(line, 72, 300)], rotation: 90, width: 600, height: 400),
    );
    h.tools.select(AnnotationTool.underline);
    await drag(
      tester,
      h,
      path(charCentre(72, 300, 6), charCentre(72, 300, 12)),
    );
    expect(onlyMarkup(h.recorded).text, 'helps you');
  });

  testWidgets('FR-MARK-004 the smart highlighter highlights the words '
      'dragged over, and nothing in the margin', (tester) async {
    final h = await harness(tester, linesPage([(line, 72, 500)]));
    h.tools.select(AnnotationTool.smartHighlighter);
    await drag(
      tester,
      h,
      path(charCentre(72, 500, 6), charCentre(72, 500, 18)),
    );
    final markup = onlyMarkup(h.recorded);
    expect(markup.kind, MarkupKind.highlight);
    expect(markup.text, 'helps you study');

    // Free highlighter strokes are the highlighter pen's.
    h.recorded.clear();
    await drag(
      tester,
      h,
      path(const PdfPoint(60, 200), const PdfPoint(300, 120)),
    );
    expect(h.recorded, isEmpty);
    expect(h.reader.liveStroke.value, isNull);
  });

  testWidgets('a tap, or a drag that starts away from text, marks nothing', (
    tester,
  ) async {
    final h = await harness(tester, linesPage([(line, 72, 500)]));
    h.tools.select(AnnotationTool.underline);
    await drag(tester, h, [charCentre(72, 500, 2)]);
    await drag(
      tester,
      h,
      path(const PdfPoint(72, 300), const PdfPoint(200, 300)),
    );
    expect(h.recorded, isEmpty);
  });

  testWidgets('FR-INK-006 a stylus or a mouse marks, a finger never does', (
    tester,
  ) async {
    final h = await harness(tester, linesPage([(line, 72, 500)]));
    expect(h.input.accepts(PointerDeviceKind.stylus), isFalse);
    h.tools.select(AnnotationTool.underline);
    expect(h.input.accepts(PointerDeviceKind.stylus), isTrue);
    expect(h.input.accepts(PointerDeviceKind.mouse), isTrue);
    expect(h.input.accepts(PointerDeviceKind.invertedStylus), isFalse);
    expect(h.input.accepts(PointerDeviceKind.touch), isFalse);
    h.tools.select(AnnotationTool.pen);
    expect(h.input.accepts(PointerDeviceKind.stylus), isFalse);
  });

  test('quadContains follows the quad, rotated or not', () {
    final quad = PdfQuad.fromRect(const PdfRect(0, 0, 10, 5));
    expect(quadContains(quad, const PdfPoint(5, 2)), isTrue);
    expect(quadContains(quad, const PdfPoint(11, 2)), isFalse);
    // A 45° quad: its bounding box corner is outside it.
    const diamond = PdfQuad(
      PdfPoint(0, 5),
      PdfPoint(5, 10),
      PdfPoint(5, 0),
      PdfPoint(10, 5),
    );
    expect(quadContains(diamond, const PdfPoint(5, 5)), isTrue);
    expect(quadContains(diamond, const PdfPoint(1, 1)), isFalse);
  });
}
