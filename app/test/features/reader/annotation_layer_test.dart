// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_engine/testing.dart';
import 'package:doxa_pdf/features/reader/annotation_layer.dart';
import 'package:doxa_pdf/features/reader/color_mode.dart';
import 'package:doxa_pdf/features/reader/reader_controller.dart';
import 'package:doxa_pdf/features/reader/reader_view.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'test_images.dart';

const _view = Size(400, 600);
final _shot = GlobalKey();

/// A page that shows 400 × 600 on screen with [rotation] and its crop box
/// at [origin], and where its quarters are in PDF user space.
({FakePage page, PdfRect topLeft, PdfRect bottomRight, PdfRect bottomLeft})
_page(int rotation, PdfPoint origin) {
  final page = FakePage(
    width: 400,
    height: 600,
    rotation: rotation,
    cropOrigin: origin,
  );
  final (x, y) = (origin.x, origin.y);
  // Turned by 90° clockwise, the user space's top-left quarter shows at
  // the top right, and its bottom-right quarter at the bottom left.
  return rotation == 0
      ? (
          page: page,
          topLeft: PdfRect(x, y + 300, x + 200, y + 600),
          bottomRight: PdfRect(x + 200, y, x + 400, y + 300),
          bottomLeft: PdfRect(x, y, x + 200, y + 300),
        )
      : (
          page: page,
          topLeft: PdfRect(x, y + 200, x + 300, y + 400),
          bottomRight: PdfRect(x + 300, y, x + 600, y + 200),
          bottomLeft: PdfRect(x, y, x + 300, y + 200),
        );
}

TextMarkup _highlight(PdfRect rect, {bool byDoxa = true}) => TextMarkup(
  id: byDoxa ? DoxaMarker.newId() : 'other-app',
  pageIndex: 0,
  kind: MarkupKind.highlight,
  quads: [PdfQuad.fromRect(rect)],
  byDoxa: byDoxa,
);

InkAnnotation _ink(PdfRect rect, {int pageIndex = 0}) => InkAnnotation(
  id: DoxaMarker.newId(),
  pageIndex: pageIndex,
  strokes: [
    InkStroke([
      PdfPoint(rect.left + 20, (rect.bottom + rect.top) / 2),
      PdfPoint(rect.right - 20, (rect.bottom + rect.top) / 2),
    ]),
  ],
  width: 40,
  color: 0x000000,
  byDoxa: true,
);

Future<ReaderController> _show(
  WidgetTester tester,
  FakePage page, {
  List<Annotation> annotations = const [],
  InkRasterizer? rasterizer,
  int cacheBudgetBytes = 160 << 20,
  PageColorMode colorMode = PageColorMode.normal,
  List<FakePage> morePages = const [],
  ValueChanged<FakePdfEngine>? onEngine,
}) async {
  tester.view
    ..physicalSize = _view
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final engine = FakePdfEngine({
    'book.pdf': FakeDocument(
      pages: [
        FakePage(
          width: page.width,
          height: page.height,
          rotation: page.rotation,
          cropOrigin: page.cropOrigin,
          annotations: annotations,
        ),
        ...morePages,
      ],
    ),
  });
  onEngine?.call(engine);
  final opened =
      await engine.open(const FileSource('book.pdf')) as DocumentOpened;
  final decoder = await FakeDecoder.create(tester);
  final controller = ReaderController(
    engine: engine,
    document: opened.handle,
    info: opened.info,
    decoder: decoder.call,
    inkRasterizer: rasterizer ?? _syncRasterizer,
    cacheBudgetBytes: cacheBudgetBytes,
  );
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: RepaintBoundary(
        key: _shot,
        child: ReaderView(
          controller: controller,
          colorFilter: pageColorFilter(colorMode),
          sheetColor: sheetColor(colorMode),
        ),
      ),
    ),
  );
  await _settle(tester);
  return controller;
}

/// Rasterises at once; the real one finishes on the raster thread, which
/// a widget test's fake clock does not wait for.
Future<ui.Image> _syncRasterizer(ui.Picture p, int w, int h) async =>
    p.toImageSync(w, h);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
}

/// The screen's pixels, as RGBA.
Future<({int width, List<int> rgba})> _pixels(WidgetTester tester) async {
  final boundary =
      _shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final data = await tester.runAsync(() async {
    final image = await boundary.toImage();
    final bytes = await image.toByteData();
    image.dispose();
    return bytes!.buffer.asUint8List();
  });
  return (width: _view.width.toInt(), rgba: data!);
}

/// The colour on screen at the middle of [rect] of page 0.
({int r, int g, int b}) _at(
  ReaderController controller,
  ({int width, List<int> rgba}) shot,
  PdfRect rect,
) {
  final document = controller.documentRect(0, rect)!.center;
  final screen = (document - controller.offset) * controller.zoom;
  final i = (screen.dy.round() * shot.width + screen.dx.round()) * 4;
  return (r: shot.rgba[i], g: shot.rgba[i + 1], b: shot.rgba[i + 2]);
}

bool _isPage(({int r, int g, int b}) c) =>
    (c.r - 128).abs() < 8 && (c.g - 128).abs() < 8 && (c.b - 128).abs() < 8;

void main() {
  group('FR-MARK-014 underline and squiggly paths', () {
    const bounds = Rect.fromLTWH(0, 0, 100, 10);
    for (final kind in [MarkupKind.underline, MarkupKind.squiggly]) {
      test(
        'thickest ${kind.name} stays inside horizontal and rotated quads',
        () {
          for (final rotate in <Offset Function(Offset)>[
            (p) => p,
            (p) => Offset(-p.dy, p.dx),
          ]) {
            PdfPoint point(Offset p) {
              final rotated = rotate(p);
              return PdfPoint(rotated.dx, rotated.dy);
            }

            final quad = PdfQuad(
              point(bounds.bottomLeft),
              point(bounds.bottomRight),
              point(bounds.topLeft),
              point(bounds.topRight),
            );
            final quadPath = Path()
              ..addPolygon([
                for (final p in [quad.p3, quad.p4, quad.p2, quad.p1])
                  Offset(p.x, p.y),
              ], true);
            for (final style in InkLineStyle.values) {
              final markup = TextMarkup(
                id: 'line',
                pageIndex: 0,
                kind: kind,
                quads: [quad],
                lineStyle: style,
                lineWeight: 2,
              );
              final path = markupPath(markup);
              expect(path.computeMetrics(), isNotEmpty);
              expect(
                Path.combine(
                  PathOperation.difference,
                  path,
                  quadPath,
                ).computeMetrics(),
                isEmpty,
              );
              expect(path.contains(rotate(const Offset(0.5, 8))), isFalse);
              expect(markup.lineWeight, TextMarkup.maxLineWeight);
            }
          }
        },
      );

      // A squiggly is always solid.
      if (kind.lineStyles.length > 1) {
        test('dashed and dotted ${kind.name} alternate marks and gaps', () {
          for (final style in [InkLineStyle.dashed, InkLineStyle.dotted]) {
            const thickness = 2.0;
            final path = markupPath(
              TextMarkup(
                id: 'line',
                pageIndex: 0,
                kind: kind,
                quads: [PdfQuad.fromRect(const PdfRect(0, 0, 100, 10))],
                lineStyle: style,
                lineWeight: thickness / 10,
              ),
            );
            final markLength = style == InkLineStyle.dashed
                ? 3 * thickness
                : thickness;
            final centre = markLength / 2;
            expect(path.contains(Offset(centre, thickness / 2)), isTrue);
            for (var y = 0.5; y < 10; y += 0.5) {
              expect(path.contains(Offset(markLength + thickness, y)), isFalse);
            }
          }
        });
      }
    }
  });

  group('ink tiles draw only the strokes crossing them (#175)', () {
    // Twice as large on screen, moved by (10, 20): a tile's document
    // units differ from PDF user space.
    final toDocument = Float64List.fromList([
      2, 0, 0, 0, //
      0, 2, 0, 0,
      0, 0, 1, 0,
      10, 20, 0, 1,
    ]);
    InkAnnotation ink(List<InkStroke> strokes) => InkAnnotation(
      id: DoxaMarker.newId(),
      pageIndex: 0,
      strokes: strokes,
      width: 4,
      byDoxa: true,
    );
    final left = InkStroke(const [PdfPoint(10, 10), PdfPoint(20, 30)]);
    final right = InkStroke(const [PdfPoint(300, 10), PdfPoint(310, 30)]);
    final across = InkStroke(const [PdfPoint(0, 200), PdfPoint(400, 200)]);

    test('FR-NOTE-004 a tile touching only the arrowhead draws it', () {
      final plain = ink([
        InkStroke(const [PdfPoint(10, 50), PdfPoint(100, 50)]),
      ]).copyWith(width: 10);
      final line = plain.copyWith(shape: () => InkShape.line);
      const point = Offset(73, 60);
      for (final style in InkLineStyle.values) {
        final arrow = plain.copyWith(
          shape: () => InkShape.arrow,
          lineStyle: style,
        );
        final area = Rect.fromCircle(
          center: point * 2 + const Offset(10, 20),
          radius: 1,
        );
        for (final path in [
          inkPath(arrow),
          inkPathWithin(arrow, toDocument, area),
        ]) {
          expect(path.contains(point), isTrue);
          expect(path.getBounds().right, closeTo(100, 0.01));
        }
        final styledLine = inkPath(line.copyWith(lineStyle: style));
        final styledPlain = inkPath(plain.copyWith(lineStyle: style));
        expect(styledLine.getBounds(), styledPlain.getBounds());
        expect(
          styledLine.computeMetrics().map((m) => m.length),
          orderedEquals(styledPlain.computeMetrics().map((m) => m.length)),
        );
      }
    });

    test('a stroke away from the tile is left out', () {
      final annotation = ink([left, right]);
      // Around the left stroke only, in document units.
      const tile = ui.Rect.fromLTRB(0, 0, 100, 100);
      final bounds = inkPathWithin(annotation, toDocument, tile).getBounds();
      expect(bounds, inkPathWithin(ink([left]), toDocument, tile).getBounds());
      expect(bounds.right, lessThan(100));
    });

    test('a stroke passing through the tile is kept, though its points are '
        'outside it', () {
      final annotation = ink([left, across]);
      // In the middle of the line, far from both of its ends.
      const tile = ui.Rect.fromLTRB(300, 380, 400, 460);
      final bounds = inkPathWithin(annotation, toDocument, tile).getBounds();
      expect(bounds.width, greaterThan(300));
      expect(bounds.top, greaterThan(150), reason: 'left out: $left');
    });

    test('a tile every stroke crosses draws the whole ink', () {
      final annotation = ink([left, right]);
      const page = ui.Rect.fromLTRB(0, 0, 1000, 1000);
      expect(
        identical(
          inkPathWithin(annotation, toDocument, page),
          inkPath(annotation),
        ),
        isTrue,
      );
    });
  });

  for (final rotated in [false, true]) {
    test('FR-MARK-001 rounded highlight corners (rotated: $rotated)', () {
      ui.Offset point(double x, double y) =>
          rotated ? ui.Offset(10 + y, 10 + x) : ui.Offset(10 + x, 30 - y);
      PdfPoint pdf(double x, double y) {
        final offset = point(x, y);
        return PdfPoint(offset.dx, offset.dy);
      }

      final path = markupPath(
        TextMarkup(
          id: 'highlight',
          pageIndex: 0,
          kind: MarkupKind.highlight,
          quads: [PdfQuad(pdf(0, 0), pdf(80, 0), pdf(0, 20), pdf(80, 20))],
        ),
      );
      for (final (x, y) in [
        (0.5, 0.5),
        (79.5, 0.5),
        (0.5, 19.5),
        (79.5, 19.5),
      ]) {
        expect(path.contains(point(x, y)), isFalse);
      }
      for (final (x, y) in [
        (40.0, 10.0),
        (40.0, 0.0),
        (40.0, 20.0),
        (0.0, 10.0),
        (80.0, 10.0),
      ]) {
        expect(path.contains(point(x, y)), isTrue);
      }
    });
  }

  test('FR-MARK-009 an area highlight has small fixed corners, not a '
      'pill (ADR-0017)', () {
    final path = markupPath(
      TextMarkup(
        id: 'area',
        pageIndex: 0,
        kind: MarkupKind.highlight,
        quads: [PdfQuad.fromRect(const PdfRect(10, 10, 210, 310))],
        area: true,
      ),
    );
    // The very corners are cut, by TextMarkup.areaCornerRadius only.
    for (final (x, y) in [
      (10.3, 10.3),
      (209.7, 10.3),
      (10.3, 309.7),
      (209.7, 309.7),
    ]) {
      expect(path.contains(ui.Offset(x, y)), isFalse, reason: '($x, $y)');
    }
    // Next to them, and along the sides of a tall one, it is filled: a
    // radius by height (a fifth of 300) would cut these away.
    for (final (x, y) in [
      (13.0, 13.0),
      (207.0, 307.0),
      (10.5, 40.0),
      (209.5, 280.0),
      (110.0, 160.0),
    ]) {
      expect(path.contains(ui.Offset(x, y)), isTrue, reason: '($x, $y)');
    }
    expect(path.contains(const ui.Offset(211, 160)), isFalse);
  });

  group('Doxa annotations over the page (ADR-0005 §4)', () {
    for (final rotation in [0, 90]) {
      for (final origin in [const PdfPoint(0, 0), const PdfPoint(37.5, 62)]) {
        for (final zoom in [1.0, 2.0]) {
          testWidgets('markup and ink land on their place: rotation $rotation, '
              'crop box at (${origin.x}, ${origin.y}), zoom $zoom', (
            tester,
          ) async {
            final page = _page(rotation, origin);
            final controller = await _show(
              tester,
              page.page,
              annotations: [
                _highlight(page.topLeft),
                _ink(page.bottomRight),
                // Another app's markup is in the tiles, not drawn here.
                _highlight(page.bottomLeft, byDoxa: false),
              ],
            );
            if (zoom != 1) controller.zoomTo(zoom);

            // Yellow multiplied over the grey page: no blue left.
            await controller.reveal(0, page.topLeft);
            await _settle(tester);
            final markup = _at(controller, await _pixels(tester), page.topLeft);
            expect(markup.b, lessThan(40), reason: '$markup');
            expect(markup.r, greaterThan(100), reason: '$markup');

            await controller.reveal(0, page.bottomRight);
            await _settle(tester);
            final ink = _at(
              controller,
              await _pixels(tester),
              page.bottomRight,
            );
            expect(ink.r + ink.g + ink.b, lessThan(60), reason: '$ink');

            await controller.reveal(0, page.bottomLeft);
            await _settle(tester);
            final foreign = _at(
              controller,
              await _pixels(tester),
              page.bottomLeft,
            );
            expect(_isPage(foreign), isTrue, reason: '$foreign');
          });
        }
      }
    }

    testWidgets('annotations stay drawn after pages before theirs are added '
        'or removed', (tester) async {
      final page = _page(0, const PdfPoint(0, 0));
      late FakePdfEngine engine;
      final controller = await _show(
        tester,
        page.page,
        annotations: [_ink(page.bottomRight)],
        onEngine: (opened) => engine = opened,
      );
      bool inkShown(int page) => controller
          .visibleTiles(page)
          .any((tile) => controller.inkTile(tile, InkTool.pen) != null);
      expect(inkShown(0), isTrue);

      final note = NotePage(
        width: 400,
        height: 600,
        style: NotePageStyle.blank,
      );
      final insert = InsertPages(index: 0, pages: [note]);
      final inserted = await engine.insertPages(controller.document, 0, [note]);
      controller.annotations.apply(insert);
      controller.changePages(inserted, insert.shiftPage);
      controller.goToPage(1);
      await _settle(tester);
      expect(inkShown(1), isTrue);

      final remove = insert.inverse();
      final removed = await engine.deletePages(controller.document, 0, 1);
      controller.annotations.apply(remove);
      controller.changePages(removed, (page) => shiftPage(remove, page));
      await _settle(tester);
      expect(controller.currentPage, 0);
      expect(inkShown(0), isTrue);
    });

    testWidgets('committed ink is rasterised once, and again after a change', (
      tester,
    ) async {
      final page = _page(0, const PdfPoint(0, 0));
      final ink = _ink(page.bottomRight);
      var rasterised = 0;
      final controller = await _show(
        tester,
        page.page,
        annotations: [ink],
        rasterizer: (p, w, h) async {
          rasterised++;
          return p.toImageSync(w, h);
        },
      );
      final tiles = controller
          .visibleTiles(0)
          .where((t) => controller.inksOn(t, InkTool.pen).isNotEmpty)
          .toList();
      expect(tiles, isNotEmpty);
      final first = [for (final t in tiles) controller.inkTile(t, InkTool.pen)];
      expect(first, everyElement(isNotNull));
      final count = rasterised;

      // Frames reuse the tiles.
      for (var i = 0; i < 3; i++) {
        controller.repaint.value++;
        await tester.pump();
      }
      expect(rasterised, count);

      controller.annotations.apply(
        UpdateAnnotation(before: ink, after: ink.copyWith(color: 0xFF0000)),
      );
      await _settle(tester);
      for (final (i, t) in tiles.indexed) {
        final changed = controller.inkTile(t, InkTool.pen);
        expect(changed, isNotNull);
        expect(changed, isNot(same(first[i])));
      }
    });

    testWidgets('ink shows as vectors while its tiles rasterise', (
      tester,
    ) async {
      final page = _page(0, const PdfPoint(0, 0));
      final never = Completer<ui.Image>();
      final controller = await _show(
        tester,
        page.page,
        annotations: [_ink(page.bottomRight)],
        rasterizer: (p, w, h) => never.future,
      );
      expect(
        controller
            .visibleTiles(0)
            .map((t) => controller.inkTile(t, InkTool.pen)),
        everyElement(isNull),
      );
      final ink = _at(controller, await _pixels(tester), page.bottomRight);
      expect(ink.r + ink.g + ink.b, lessThan(60), reason: '$ink');
    });

    testWidgets('panning does not rasterise dropped ink tiles over and '
        'over (#175)', (tester) async {
      var rasterised = 0;
      final page = _page(0, const PdfPoint(0, 0));
      final controller = await _show(
        tester,
        page.page,
        rasterizer: (picture, width, height) {
          rasterised++;
          return _syncRasterizer(picture, width, height);
        },
        // Room for what is on screen only.
        cacheBudgetBytes: 1,
      );
      controller.zoomTo(2);
      controller.annotations.apply(
        AddAnnotations([
          InkAnnotation(
            id: DoxaMarker.newId(),
            pageIndex: 0,
            strokes: [
              for (var y = 20.0; y < 600; y += 40)
                InkStroke([PdfPoint(0, y), PdfPoint(400, y)]),
            ],
            width: 30,
            byDoxa: true,
          ),
        ]),
      );
      await _settle(tester);
      final before = rasterised;
      // A slow drag: each step moves too little to need new tiles.
      for (var i = 0; i < 10; i++) {
        controller.panBy(const Offset(0, -1));
        await _settle(tester);
      }
      expect(rasterised - before, lessThan(4));
    });

    testWidgets('ink tiles stay within the image budget', (tester) async {
      final page = _page(0, const PdfPoint(0, 0));
      final controller = await _show(
        tester,
        page.page,
        // Room for what is on screen only.
        cacheBudgetBytes: 1,
      );
      controller.zoomTo(2);
      await _settle(tester);
      // Ink over the whole page, added once every page tile has loaded:
      // its tiles, on screen and one screen ahead, come last.
      const whole = PdfRect(0, 0, 400, 600);
      controller.annotations.apply(
        AddAnnotations([
          InkAnnotation(
            id: DoxaMarker.newId(),
            pageIndex: 0,
            strokes: [
              for (var y = 20.0; y < 600; y += 40)
                InkStroke([PdfPoint(whole.left, y), PdfPoint(whole.right, y)]),
            ],
            width: 30,
            byDoxa: true,
          ),
        ]),
      );
      await _settle(tester);
      expect(controller.cache.keys.toSet(), controller.visibleKeys());
    });

    testWidgets('while a new zoom level rasterises, images stand in for '
        'its ink tiles, not vectors', (tester) async {
      final page = _page(0, const PdfPoint(0, 0));
      var held = false;
      final controller = await _show(
        tester,
        page.page,
        annotations: [_ink(page.bottomRight)],
        rasterizer: (p, w, h) =>
            held ? Completer<ui.Image>().future : _syncRasterizer(p, w, h),
      );
      held = true;
      controller.zoomTo(2);
      await controller.reveal(0, page.bottomRight);
      await _settle(tester);
      final tiles = controller
          .visibleTiles(0)
          .where((t) => controller.inksOn(t, InkTool.pen).isNotEmpty);
      expect(tiles, isNotEmpty);
      expect(
        tiles.map((t) => controller.inkTile(t, InkTool.pen)),
        everyElement(isNull),
      );
      expect(controller.inkStandIns(0, InkTool.pen), isNotEmpty);

      debugInkVectorPasses = 0;
      controller.repaint.value++;
      await tester.pump();
      expect(debugInkVectorPasses, 0);
      final ink = _at(controller, await _pixels(tester), page.bottomRight);
      expect(ink.r + ink.g + ink.b, lessThan(60), reason: '$ink');
    });

    testWidgets('a pinch rasterises no ink tile until the fingers lift', (
      tester,
    ) async {
      final page = _page(0, const PdfPoint(0, 0));
      var rasterised = 0;
      final controller = await _show(
        tester,
        page.page,
        annotations: [_ink(page.bottomRight)],
        rasterizer: (p, w, h) async {
          rasterised++;
          return p.toImageSync(w, h);
        },
      );
      final before = rasterised;
      controller.pinching = true;
      for (final zoom in [1.5, 2.2, 3.1]) {
        controller.zoomTo(zoom);
        await tester.pump();
      }
      await controller.reveal(0, page.bottomRight);
      await _settle(tester);
      expect(rasterised, before);
      expect(controller.inkStandIns(0, InkTool.pen), isNotEmpty);

      controller.pinching = false;
      await _settle(tester);
      expect(rasterised, greaterThan(before));
      expect(
        controller
            .visibleTiles(0)
            .where((t) => controller.inksOn(t, InkTool.pen).isNotEmpty)
            .map((t) => controller.inkTile(t, InkTool.pen)),
        everyElement(isNotNull),
      );
    });

    testWidgets('a page a pinch brings on screen gets its ink preview '
        'before the fingers lift (#175)', (tester) async {
      final page = _page(0, const PdfPoint(0, 0));
      final controller = await _show(
        tester,
        page.page,
        morePages: [
          FakePage(
            width: 400,
            height: 600,
            annotations: [_ink(page.topLeft, pageIndex: 1)],
          ),
        ],
      );
      // Zoomed in on the top of the first page: the second is far ahead.
      controller.zoomTo(4);
      await _settle(tester);
      expect(controller.inkStandIns(1, InkTool.pen), isEmpty);

      controller.pinching = true;
      controller.zoomTo(1);
      // Where both pages show.
      controller.panBy(const Offset(0, -400));
      await _settle(tester);
      expect(
        controller
            .visibleTiles(1)
            .any((t) => controller.inksOn(t, InkTool.pen).isNotEmpty),
        isTrue,
      );
      // The page's ink preview stands in, so its ink is not drawn as
      // vectors on every frame of the pinch.
      expect(controller.inkStandIns(1, InkTool.pen), isNotEmpty);
      debugInkVectorPasses = 0;
      controller.repaint.value++;
      await tester.pump();
      expect(debugInkVectorPasses, 0);
      controller.pinching = false;
    });

    testWidgets('ink tiles rasterise when fingers of a pinch lift one by '
        'one', (tester) async {
      final page = _page(0, const PdfPoint(0, 0));
      var rasterised = 0;
      final controller = await _show(
        tester,
        page.page,
        annotations: [_ink(page.bottomRight)],
        rasterizer: (p, w, h) async {
          rasterised++;
          return p.toImageSync(w, h);
        },
      );
      final centre = Offset(_view.width / 2, _view.height / 2);
      final first = await tester.startGesture(centre - const Offset(40, 0));
      final second = await tester.startGesture(
        centre + const Offset(40, 0),
        pointer: 2,
      );
      for (var i = 1; i <= 10; i++) {
        await first.moveBy(const Offset(-12, 0));
        await second.moveBy(const Offset(12, 0));
        await tester.pump();
      }
      expect(controller.pinching, isTrue);
      final before = rasterised;
      // One finger, then after a moment the other, as hands do.
      await first.up();
      await tester.pump(const Duration(milliseconds: 80));
      await second.up();
      await _settle(tester);
      expect(controller.pinching, isFalse);
      expect(rasterised, greaterThan(before));
    });

    testWidgets('the live stroke shows on its layer and goes', (tester) async {
      final page = _page(0, const PdfPoint(0, 0));
      final controller = await _show(tester, page.page);
      final stroke = _ink(page.topLeft).strokes.single;
      controller.liveStroke.value = LiveStroke(
        pageIndex: 0,
        points: stroke.points,
        width: 40,
      );
      await tester.pump();
      final drawing = _at(controller, await _pixels(tester), page.topLeft);
      expect(drawing.r + drawing.g + drawing.b, lessThan(60));

      controller.liveStroke.value = null;
      await tester.pump();
      expect(
        _isPage(_at(controller, await _pixels(tester), page.topLeft)),
        isTrue,
      );
    });

    testWidgets('FR-ANNO-004 hiding all annotations draws none of Doxa\'s '
        'and renders the pages once without other apps\', until shown '
        'again', (tester) async {
      final page = _page(0, const PdfPoint(0, 0));
      late FakePdfEngine engine;
      final controller = await _show(
        tester,
        page.page,
        annotations: [_highlight(page.topLeft), _ink(page.bottomRight)],
        onEngine: (e) => engine = e,
      );
      bool drawn(({int width, List<int> rgba}) shot) =>
          !_isPage(_at(controller, shot, page.topLeft)) &&
          !_isPage(_at(controller, shot, page.bottomRight));
      expect(drawn(await _pixels(tester)), isTrue);

      var before = engine.renderLog.length;
      controller.setAllAnnotationsHidden(true);
      await _settle(tester);
      final hidden = engine.renderLog.skip(before).toList();
      expect(hidden, isNotEmpty);
      expect(hidden.every((r) => !r.annotations), isTrue);
      // Once per toggle: no area of a page is asked for twice.
      final areas = [for (final r in hidden) (r.pageIndex, r.scale, r.x, r.y)];
      expect(areas.toSet().length, areas.length);
      final shot = await _pixels(tester);
      expect(_isPage(_at(controller, shot, page.topLeft)), isTrue);
      expect(_isPage(_at(controller, shot, page.bottomRight)), isTrue);
      // Frames while hidden render nothing more.
      before = engine.renderLog.length;
      controller.repaint.value++;
      await _settle(tester);
      expect(engine.renderLog.length, before);

      controller.setAllAnnotationsHidden(false);
      await _settle(tester);
      final shown = engine.renderLog.skip(before).toList();
      expect(shown, isNotEmpty);
      expect(shown.every((r) => r.annotations), isTrue);
      expect(drawn(await _pixels(tester)), isTrue);
    });

    testWidgets('editing another app\'s annotation renders its page again', (
      tester,
    ) async {
      final engine = FakePdfEngine({
        'book.pdf': FakeDocument(
          pages: List.filled(3, const FakePage(width: 400, height: 600)),
        ),
      });
      tester.view
        ..physicalSize = _view
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final opened =
          await engine.open(const FileSource('book.pdf')) as DocumentOpened;
      final decoder = await FakeDecoder.create(tester);
      final controller = ReaderController(
        engine: engine,
        document: opened.handle,
        info: opened.info,
        decoder: decoder.call,
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(home: ReaderView(controller: controller)),
      );
      await _settle(tester);
      final before = engine.renderLog.length;
      controller.reloadPage(0);
      await _settle(tester);
      final again = engine.renderLog.skip(before).toList();
      expect(again, isNotEmpty);
      expect(again.map((r) => r.pageIndex).toSet(), {0});
    });
  });

  test('FR-INK-001 dashed and dotted ink leave gaps, as the live stroke', () {
    // Width 2: dashes of 6 pt with gaps of 4 pt; dots every 4 pt.
    const points = [PdfPoint(0, 0), PdfPoint(40, 0)];
    InkAnnotation ink(InkLineStyle style) => InkAnnotation(
      id: 'i',
      pageIndex: 0,
      width: 2,
      lineStyle: style,
      strokes: [InkStroke(points)],
      byDoxa: true,
    );
    const inDash = ui.Offset(3, 0), inGap = ui.Offset(8, 0);
    const onDot = ui.Offset(4, 0), betweenDots = ui.Offset(2, 0);
    expect(inkPath(ink(InkLineStyle.solid)).contains(inGap), isTrue);
    final dashed = inkPath(ink(InkLineStyle.dashed));
    expect(dashed.contains(inDash), isTrue);
    expect(dashed.contains(inGap), isFalse);
    final dotted = inkPath(ink(InkLineStyle.dotted));
    expect(dotted.contains(onDot), isTrue);
    expect(dotted.contains(betweenDots), isFalse);

    // What is drawn live is what is committed.
    for (final style in InkLineStyle.values) {
      final live = LiveStroke(
        pageIndex: 0,
        points: points,
        width: 2,
        lineStyle: style,
      ).path();
      final committed = inkPath(ink(style));
      for (final probe in [inDash, inGap, onDot, betweenDots]) {
        expect(
          live.contains(probe),
          committed.contains(probe),
          reason: '$style',
        );
      }
    }
  });

  group('annotations on tinted pages (#169)', () {
    test('a page counts as dark by its colour, custom schemes included', () {
      expect(
        AnnotationTint.forPage(sheetColor(PageColorMode.normal)).dark,
        isFalse,
      );
      expect(
        AnnotationTint.forPage(sheetColor(PageColorMode.sepia)).dark,
        isFalse,
      );
      expect(
        AnnotationTint.forPage(sheetColor(PageColorMode.night)).dark,
        isTrue,
      );
      // The default custom scheme is dark; a light one is not.
      expect(
        AnnotationTint.forPage(sheetColor(PageColorMode.custom)).dark,
        isTrue,
      );
      expect(
        AnnotationTint.forPage(
          sheetColor(
            PageColorMode.custom,
            background: const ui.Color(0xFFFFF8E1),
          ),
        ).dark,
        isFalse,
      );
    });

    test('on a dark page lines turn light and keep their hue', () {
      final tint = AnnotationTint.forPage(const ui.Color(0xFF101010));
      HSLColor hsl(ui.Color c) => HSLColor.fromColor(c);
      final black = tint.stroke(const ui.Color(0xFF000000));
      expect(hsl(black).lightness, closeTo(1, 1e-6));
      const navy = ui.Color(0xFF1A237E);
      final light = tint.stroke(navy);
      expect(hsl(light).lightness, greaterThan(0.5));
      expect(hsl(light).hue, closeTo(hsl(navy).hue, 1));
      // A colour already light stays.
      const red = ui.Color(0xFFFF5252);
      expect(tint.stroke(red), red);
      // On a light page nothing changes.
      const light2 = AnnotationTint.light();
      expect(light2.stroke(navy), navy);
      expect(light2.highlightBlend, ui.BlendMode.multiply);
    });

    test('on a dark page a highlight is a dark band of its hue, laid with '
        'Screen', () {
      final tint = AnnotationTint.forPage(const ui.Color(0xFF101010));
      const yellow = ui.Color(0xFFFFEB3B);
      final band = HSLColor.fromColor(tint.highlight(yellow));
      expect(band.lightness, lessThan(0.5));
      expect(band.hue, closeTo(HSLColor.fromColor(yellow).hue, 1));
      expect(tint.highlightBlend, ui.BlendMode.screen);
    });

    testWidgets('a new tint makes the ink tiles again, once', (tester) async {
      final page = _page(0, const PdfPoint(0, 0));
      var rasterised = 0;
      final controller = await _show(
        tester,
        page.page,
        annotations: [_ink(page.bottomRight)],
        rasterizer: (p, w, h) async {
          rasterised++;
          return p.toImageSync(w, h);
        },
      );
      final before = rasterised;
      controller.annotationTint = AnnotationTint.forPage(
        const ui.Color(0xFF101010),
      );
      await _settle(tester);
      expect(rasterised, greaterThan(before));
      final again = rasterised;
      // The same tint again changes nothing.
      controller.annotationTint = AnnotationTint.forPage(
        const ui.Color(0xFF000000),
      );
      await _settle(tester);
      expect(rasterised, again);
    });

    testWidgets('in night mode a highlight and black ink stay visible', (
      tester,
    ) async {
      final page = _page(0, const PdfPoint(0, 0));
      final controller = await _show(
        tester,
        page.page,
        annotations: [_highlight(page.topLeft), _ink(page.bottomRight)],
        colorMode: PageColorMode.night,
      );
      final shot = await _pixels(tester);
      final paper = _at(controller, shot, page.bottomLeft);
      final highlight = _at(controller, shot, page.topLeft);
      final ink = _at(controller, shot, page.bottomRight);
      int distance(({int r, int g, int b}) a, ({int r, int g, int b}) b) =>
          (a.r - b.r).abs() + (a.g - b.g).abs() + (a.b - b.b).abs();
      // The highlight stands out from the page around it, and the black
      // ink is drawn light on the dark page.
      expect(
        distance(highlight, paper),
        greaterThan(60),
        reason: '$highlight vs $paper',
      );
      expect(
        ink.r + ink.g + ink.b,
        greaterThan(paper.r + paper.g + paper.b + 150),
        reason: '$ink vs $paper',
      );
    });
  });

  test('the user-to-document matrix maps like the page transform', () {
    final transform = PageTransform(
      cropBox: const PdfRect(37.5, 62, 637.5, 462),
      rotation: 270,
      scale: 0.5,
    );
    const pageRect = ui.Rect.fromLTWH(10, 20, 200, 300);
    final m = userToDocumentMatrix(transform, pageRect);
    for (final p in const [PdfPoint(37.5, 62), PdfPoint(300, 400)]) {
      final (vx, vy) = transform.toView(p);
      final x = m[0] * p.x + m[4] * p.y + m[12];
      final y = m[1] * p.x + m[5] * p.y + m[13];
      expect(x, closeTo(vx + pageRect.left, 1e-9));
      expect(y, closeTo(vy + pageRect.top, 1e-9));
    }
  });
}
