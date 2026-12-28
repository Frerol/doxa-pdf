// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:ui' as ui;
import 'dart:ui';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_engine/testing.dart';
import 'package:doxa_pdf/features/reader/reader_controller.dart';
import 'package:doxa_pdf/features/reader/reader_geometry.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_images.dart';

const viewSize = Size(400, 600);

Future<(ReaderController, FakePdfEngine, FakeDecoder)> openReader(
  WidgetTester tester, {
  int pages = 50,
  int cacheBudgetBytes = 160 << 20,
  ReaderOptions options = const ReaderOptions(),
  ReadingPosition? initialPosition,
  FitMode fitMode = FitMode.page,
  bool zoomOutPastFit = false,
}) async {
  final engine = FakePdfEngine({
    'book.pdf': FakeDocument(
      pages: List.filled(pages, const FakePage(width: 400, height: 600)),
    ),
  });
  final opened =
      await engine.open(const FileSource('book.pdf')) as DocumentOpened;
  final decoder = await FakeDecoder.create(tester);
  final controller = ReaderController(
    engine: engine,
    document: opened.handle,
    info: opened.info,
    decoder: decoder.call,
    cacheBudgetBytes: cacheBudgetBytes,
    options: options,
    initialPosition: initialPosition,
    fitMode: fitMode,
    zoomOutPastFit: zoomOutPastFit,
  );
  addTearDown(controller.dispose);
  return (controller, engine, decoder);
}

/// Runs the fake engine's timers and the decoder until nothing is left.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
}

/// A widget test that lets pending renders finish before it ends.
void testReader(String description, WidgetTesterCallback body) =>
    testWidgets(description, (tester) async {
      await body(tester);
      await settle(tester);
    });

void main() {
  group('inserted pages (FR-NOTE-005)', () {
    testReader('the reading position and the jump history follow their pages, '
        'and every page renders at its new place', (tester) async {
      final (controller, engine, _) = await openReader(tester);
      controller
        ..resize(viewSize, 2)
        ..goToPage(5)
        ..goToPage(20, record: true)
        ..zoomTo(2);
      await settle(tester);
      final at = controller.position!;

      final info = await engine.insertPages(controller.document, 10, [
        NotePage(width: 400, height: 600, style: NotePageStyle.blank),
      ]);
      final before = engine.renderLog.length;
      controller.changePages(info, (page) => page < 10 ? page : page + 1);
      expect(controller.info.pageCount, 51);
      expect(controller.position!.page, 21);
      expect(controller.position!.x, closeTo(at.x, 1e-6));
      expect(controller.position!.y, closeTo(at.y, 1e-6));
      expect(controller.zoom, 2);
      await settle(tester);
      expect(
        engine.renderLog.skip(before).map((r) => r.pageIndex),
        contains(21),
      );
      controller.goBack();
      expect(controller.currentPage, 5);
      controller.goForward();
      expect(controller.currentPage, 21);

      // Its page goes: the one before it shows.
      controller.goToPage(10);
      final without = await engine.deletePages(controller.document, 10, 1);
      controller.changePages(
        without,
        (page) => page == 10 ? null : (page < 10 ? page : page - 1),
      );
      expect(controller.currentPage, 9);
    });

    testReader('annotations asked for before the pages changed are not taken '
        'for those of another page', (tester) async {
      final (controller, engine, _) = await openReader(tester, pages: 3);
      controller.annotations.hold();
      final loading = controller.annotations.load(1);
      await engine.insertPages(controller.document, 1, [
        NotePage(width: 400, height: 600, style: NotePageStyle.blank),
      ]);
      controller.annotations
        ..apply(
          InsertPages(
            index: 1,
            pages: [
              NotePage(width: 400, height: 600, style: NotePageStyle.blank),
            ],
          ),
        )
        ..release();
      await loading;
      // The new page is known to be empty; the moved one still loads.
      expect(controller.annotations.isLoaded(1), isTrue);
      expect(controller.annotations.isLoaded(2), isFalse);
      await controller.annotations.load(2);
      expect(controller.annotations.isLoaded(2), isTrue);
    });
  });

  group('pinching (#201)', () {
    testReader('a pinch asks for no tiles until the fingers lift; the level '
        'it started at stands in, then the new level comes', (tester) async {
      final (controller, engine, _) = await openReader(tester);
      controller.resize(viewSize, 2);
      controller.zoomTo(2);
      await settle(tester);
      final page = controller.currentPage;
      final startTiles = controller.visibleTiles(page).toList();
      expect(startTiles.every((t) => controller.cache.contains(t.key)), isTrue);

      final before = engine.renderLog.length;
      controller.pinching = true;
      for (final zoom in [2.4, 3.1, 4.2, 5.5]) {
        controller.zoomTo(zoom);
        await tester.pump();
      }
      await settle(tester);
      // Previews only, while the zoom keeps changing.
      expect(
        engine.renderLog
            .skip(before)
            .where((r) => r.priority != RenderPriority.visiblePreview),
        isEmpty,
      );
      final wanted = controller.visibleTiles(page).toList();
      expect(wanted.any((t) => controller.cache.contains(t.key)), isFalse);
      expect(controller.tileStandIns(page), isNotEmpty);

      controller.pinching = false;
      await settle(tester);
      expect(wanted.every((t) => controller.cache.contains(t.key)), isTrue);
    });
  });

  group('panning a zoomed page (#175)', () {
    testReader('tiles the budget cannot hold are not rendered over and over', (
      tester,
    ) async {
      // Room for the screen's tiles and some of the next screen, not all
      // (the fake decoder's images are 4 × 4 pixels).
      const tile = 4 * 4 * 4;
      final (controller, engine, _) = await openReader(
        tester,
        cacheBudgetBytes: 12 * tile,
      );
      controller.resize(viewSize, 2);
      controller.zoomTo(4);
      controller.panBy(const Offset(0, -1000));
      await settle(tester);
      final before = engine.renderLog.length;
      // A slow drag: each step moves too little to need new tiles.
      for (var i = 0; i < 10; i++) {
        controller.panBy(const Offset(0, -1));
        await settle(tester);
      }
      expect(engine.renderLog.length - before, lessThan(4));
    });
  });

  group('reading position (FR-VIEW-006)', () {
    for (final mode in [ReaderMode.continuous, ReaderMode.singlePage]) {
      testReader('a saved position reopens at the same page and zoom '
          '(${mode.name})', (tester) async {
        final options = ReaderOptions(mode: mode);
        final (first, _, _) = await openReader(tester, options: options);
        first.resize(viewSize, 2);
        first.goToPage(30);
        first.zoomTo(2);
        final saved = first.position!;

        final (second, _, _) = await openReader(
          tester,
          options: options,
          initialPosition: saved,
        );
        second.resize(viewSize, 2);
        expect(second.currentPage, first.currentPage);
        expect(second.zoom, closeTo(first.zoom, 1e-9));
        expect(second.position!.page, saved.page);
      });
    }

    testReader('a position past the end of the document starts at page 1', (
      tester,
    ) async {
      final (controller, _, _) = await openReader(
        tester,
        pages: 10,
        initialPosition: (page: 40, x: 0, y: 0, zoom: 3),
      );
      controller.resize(viewSize, 2);
      expect(controller.currentPage, 0);
      expect(controller.zoom, 1);
    });
  });

  testReader('requests visible previews first, then tiles, then nearby', (
    tester,
  ) async {
    final (controller, engine, _) = await openReader(tester);
    controller.resize(viewSize, 2);
    await settle(tester);

    final log = engine.renderLog;
    expect(log.first.priority, RenderPriority.visiblePreview);
    expect(log.first.pageIndex, 0);
    final priorities = log.map((r) => r.priority).toList();
    expect(
      priorities.indexOf(RenderPriority.visibleTile),
      greaterThan(priorities.lastIndexOf(RenderPriority.visiblePreview)),
    );
    expect(priorities, contains(RenderPriority.nearPreview));
    // The screen shows page 0 only (600 px high pages, 8 px gap).
    expect(
      log
          .where((r) => r.priority == RenderPriority.visibleTile)
          .map((r) => r.pageIndex),
      everyElement(0),
    );
    expect(controller.cache.contains('p:0'), isTrue);
    expect(controller.pendingRequests, 0);
  });

  testReader('does not request what it already has', (tester) async {
    final (controller, engine, _) = await openReader(tester);
    controller.resize(viewSize, 1);
    await settle(tester);
    final first = engine.renderLog.length;
    controller.panBy(Offset.zero);
    await settle(tester);
    expect(engine.renderLog.length, first);
  });

  testReader('asks again for stale tiles that are still on screen', (
    tester,
  ) async {
    final (controller, engine, _) = await openReader(tester);
    controller.resize(viewSize, 1);
    // Several viewport generations before any render completes.
    controller
      ..panBy(const Offset(0, -10))
      ..panBy(const Offset(0, -10))
      ..panBy(const Offset(0, -10));
    await settle(tester);
    for (final key in controller.visibleKeys()) {
      expect(controller.cache.contains(key), isTrue, reason: key);
    }
  });

  testReader('clamps the view to the document', (tester) async {
    final (controller, _, _) = await openReader(
      tester,
      pages: 3,
      zoomOutPastFit: true,
    );
    controller.resize(viewSize, 1);
    controller.panBy(const Offset(100, 100));
    expect(controller.offset, Offset.zero);
    controller.panBy(const Offset(0, -1e6));
    final layout = controller.layout!;
    expect(controller.offset.dy, layout.contentSize.height - viewSize.height);
    // Zoomed out, the pages are centred horizontally.
    controller.zoomTo(0.5);
    expect(controller.offset.dx, -200);
  });

  testReader('zooms around the focal point and limits the zoom', (
    tester,
  ) async {
    final (controller, _, _) = await openReader(tester, zoomOutPastFit: true);
    controller.resize(viewSize, 1);
    const focal = Offset(100, 300);
    final before = controller.toDocument(focal);
    controller.zoomAround(2, before, focal);
    expect(controller.zoom, 2);
    expect(controller.toDocument(focal), before);
    controller.zoomAround(100, before, focal);
    expect(controller.zoom, ReaderController.maxZoom);
    controller.zoomAround(0, before, focal);
    expect(controller.zoom, ReaderController.minZoom);
  });

  testReader('a pinch out stops at the fit of a single page (#120)', (
    tester,
  ) async {
    final (controller, _, _) = await openReader(
      tester,
      options: const ReaderOptions(mode: ReaderMode.singlePage),
    );
    controller.resize(const Size(800, 600), 1);
    controller.goToPage(10);
    final fit = controller.visibleRect;
    const focal = Offset(700, 100);
    controller.zoomAround(2, controller.toDocument(focal), focal);
    controller.zoomAround(0.3, controller.toDocument(focal), focal);

    // Back at the fit, centred on the page: its neighbours stay hidden.
    expect(controller.atFit, isTrue);
    expect(controller.currentPage, 10);
    expect(controller.zoom, closeTo(controller.lowestZoom, 1e-9));
    expect(controller.visibleRect.center, fit.center);
    expect(controller.visibleRect.size, fit.size);
  });

  testReader('the fit width is the floor of a continuous view (#120)', (
    tester,
  ) async {
    final (controller, _, _) = await openReader(tester, fitMode: FitMode.width);
    controller.resize(viewSize, 1);
    controller.goToPage(10);
    const focal = Offset(200, 300);
    controller.zoomAround(2, controller.toDocument(focal), focal);
    final point = controller.toDocument(focal);
    controller.zoomAround(0.5, point, focal);

    final page = controller.layout!.pageRect(10);
    expect(controller.visibleRect.width, closeTo(page.width, 1e-6));
    expect(controller.visibleRect.left, closeTo(page.left, 1e-6));
    // The view stays where it was read instead of jumping to the page top.
    expect(controller.toDocument(focal).dy, closeTo(point.dy, 1e-6));
  });

  for (final mode in [ReaderMode.continuous, ReaderMode.singlePage]) {
    testReader('at fit width on a wide screen, a pinch out reaches the whole '
        'page and a double tap goes back, ${mode.name} (#425)', (tester) async {
      final (controller, _, _) = await openReader(
        tester,
        options: ReaderOptions(mode: mode),
        fitMode: FitMode.width,
      );
      controller.resize(const Size(800, 600), 1);
      controller.goToPage(10);
      final width = controller.zoom;
      Rect page() => controller.layout!.pageRect(10);
      expect(controller.visibleRect.height, lessThan(page().height));

      const focal = Offset(400, 300);
      controller.zoomAround(0.01, controller.toDocument(focal), focal);
      expect(controller.zoom, lessThan(width));
      expect(
        controller.visibleRect.height,
        greaterThanOrEqualTo(page().height - 1e-6),
      );
      expect(controller.zoom, closeTo(controller.lowestZoom, 1e-9));
      if (mode == ReaderMode.singlePage) {
        expect(controller.currentPage, 10);
        expect(controller.visibleRect.center.dx, closeTo(page().center.dx, .1));
        for (final other in [9, 11]) {
          expect(
            controller.visibleRect
                .deflate(1e-6)
                .overlaps(controller.layout!.pageRect(other)),
            isFalse,
          );
        }
      }

      // Turned upright, the page is not left smaller than the screen allows.
      controller.resize(const Size(600, 800), 1);
      expect(controller.zoom, greaterThanOrEqualTo(controller.lowestZoom));

      controller.resize(const Size(800, 600), 1);
      controller.smartZoom(focal);
      expect(controller.atFit, isTrue);
      expect(controller.zoom, closeTo(width, 1e-9));
    });
  }

  testReader('the zoom-out setting lifts and restores the floor (#120)', (
    tester,
  ) async {
    final (controller, _, _) = await openReader(
      tester,
      options: const ReaderOptions(mode: ReaderMode.singlePage),
      zoomOutPastFit: true,
    );
    controller.resize(const Size(800, 600), 1);
    final fit = controller.visibleRect;
    const focal = Offset(400, 300);
    controller.zoomAround(
      controller.zoom / 2,
      controller.toDocument(focal),
      focal,
    );
    expect(controller.visibleRect.width, greaterThan(fit.width));

    controller.setZoomOutPastFit(false);
    expect(controller.atFit, isTrue);
    expect(controller.visibleRect.size, fit.size);
  });

  testReader('a single page that fits does not move up or down', (
    tester,
  ) async {
    // At fit width the 400 × 600 page fills the width and fits the height,
    // but its screen-sized cell is taller than the view.
    final (controller, _, _) = await openReader(
      tester,
      options: const ReaderOptions(mode: ReaderMode.singlePage),
      fitMode: FitMode.width,
    );
    controller.resize(const Size(800, 1400), 1);
    controller.goToPage(3);
    final page = controller.layout!.pageRect(3);
    expect(controller.visibleRect.height, greaterThan(page.height));
    expect(
      controller.visibleRect.height,
      lessThan(controller.layout!.spreadRect(3).height),
    );
    final before = controller.offset;
    controller.panBy(const Offset(0, -40));
    expect(controller.offset.dy, before.dy);
    controller.panBy(const Offset(0, 40));
    expect(controller.offset.dy, before.dy);
    expect(controller.visibleRect.center.dy, closeTo(page.center.dy, 1e-6));

    // Zoomed in, it scrolls up and down to the page's edges, not beyond.
    controller.zoomTo(controller.zoom * 2);
    controller.panBy(const Offset(0, 1e6));
    expect(controller.visibleRect.top, closeTo(page.top, 1e-6));
    controller.panBy(const Offset(0, -1e6));
    expect(controller.visibleRect.bottom, closeTo(page.bottom, 1e-6));
  });

  testReader('resize re-fits the current page or its width (FR-VIEW-004)', (
    tester,
  ) async {
    final (controller, _, _) = await openReader(tester);
    controller.resize(viewSize, 1);
    controller.goToPage(10);
    controller.resize(const Size(400, 300), 1);
    var page = controller.layout!.pageRect(10);
    expect(controller.currentPage, 10);
    expect(controller.visibleRect.height, closeTo(page.height, 1e-6));
    expect(controller.visibleRect.center.dy, closeTo(page.center.dy, 1e-6));

    controller.fitWidth();
    controller.resize(const Size(500, 350), 1);
    page = controller.layout!.pageRect(10);
    expect(controller.currentPage, 10);
    expect(controller.visibleRect.width, closeTo(page.width, 1e-6));
    expect(controller.visibleRect.left, closeTo(page.left, 1e-6));
  });

  testReader(
    'keeps a user zoom and reading position when the width changes (FR-VIEW-004)',
    (tester) async {
      final (controller, _, _) = await openReader(tester);
      controller.resize(viewSize, 1);
      controller.goToPage(20);
      final zoom = controller.zoom;
      controller.zoomTo(zoom); // A user zoom can have the same scale as fit.
      controller.panBy(const Offset(0, -150)); // A quarter into page 20.
      controller.resize(const Size(800, 500), 1);
      expect(controller.zoom, closeTo(zoom, 1e-6));
      final page = controller.layout!.pageRect(20);
      expect(controller.offset.dy, closeTo(page.top + page.height / 4, 1e-6));
    },
  );

  testReader('evicts old images over budget, never visible ones', (
    tester,
  ) async {
    // Each fake image is 4 × 4 px = 64 bytes.
    final (controller, _, _) = await openReader(tester, cacheBudgetBytes: 640);
    controller.resize(viewSize, 1);
    await settle(tester);
    for (var page = 1; page < 30; page += 2) {
      controller.goToPage(page);
      await settle(tester);
    }
    expect(controller.cache.bytes, lessThanOrEqualTo(640));
    for (final key in controller.visibleKeys()) {
      expect(controller.cache.contains(key), isTrue, reason: key);
    }
    expect(controller.cache.contains('p:0'), isFalse);
  });

  testReader('trimMemory keeps only what is on screen', (tester) async {
    final (controller, _, _) = await openReader(tester);
    controller.resize(viewSize, 1);
    await settle(tester);
    expect(
      controller.cache.length,
      greaterThan(controller.visibleKeys().length),
    );
    controller.trimMemory();
    expect(controller.cache.keys.toSet(), controller.visibleKeys());
  });

  testReader('drops tiles rendered for an older layout', (tester) async {
    final (controller, _, decoder) = await openReader(tester);
    final gate = Completer<void>();
    final widthOf = <ui.Image, int>{};
    final gated = ReaderController(
      engine: controller.engine,
      document: controller.document,
      info: controller.info,
      decoder: (bitmap) async {
        // Hold back the tiles of the first layout (400 px wide pages).
        if (bitmap.width == 400) await gate.future;
        final image = await decoder(bitmap);
        widthOf[image] = bitmap.width;
        return image;
      },
    );
    addTearDown(gated.dispose);
    gated.resize(viewSize, 1);
    // Renders finish; old tiles wait at the gate.
    await tester.pump(const Duration(milliseconds: 1));
    gated.resize(const Size(600, 400), 1); // The tablet rotates.
    await settle(tester); // New tiles arrive first...
    gate.complete(); // ...then the old ones.
    await settle(tester);

    final tiles = gated.cache.keys.where((k) => k.startsWith('t:')).toList();
    expect(tiles, isNotEmpty);
    for (final key in tiles) {
      final page = int.parse(key.split(':')[1]);
      final spec = tilesFor(
        gated.layout!,
        page,
        bucket: gated.bucket,
        devicePixelRatio: 1,
        visible: gated.layout!.pageRect(page),
      ).singleWhere((t) => t.key == key);
      expect(widthOf[gated.cache.peek(key)], spec.width, reason: key);
    }
  });

  testReader('a disposed controller drops late renders', (tester) async {
    final engine = FakePdfEngine({
      'book.pdf': const FakeDocument(pages: [FakePage()]),
    }, renderDelay: const Duration(milliseconds: 5));
    final opened =
        await engine.open(const FileSource('book.pdf')) as DocumentOpened;
    final decoder = await FakeDecoder.create(tester);
    final controller = ReaderController(
      engine: engine,
      document: opened.handle,
      info: opened.info,
      decoder: decoder.call,
    )..resize(viewSize, 1);
    controller.dispose();
    await settle(tester);
    expect(decoder.decoded, isEmpty);
  });
}
