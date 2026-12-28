// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_engine/src/engine/engine_host.dart';
import 'package:doxa_engine/src/engine/pdfium_backend.dart';
import 'package:doxa_engine/src/engine/protocol.dart';
import 'package:pdfium_ffi/pdfium_ffi.dart';
import 'package:test/test.dart';

String _stream(String content, [String dictionary = '']) =>
    '<< /Length ${content.length} $dictionary >>\nstream\n$content\nendstream';

/// Generated pages use a nonzero CropBox origin and asymmetric artwork.
Uint8List _pdf(
  List<(int, String)> pages, {
  String box = '20 30 220 330',
  bool annotation = false,
}) {
  final ids = [for (var i = 0; i < pages.length; i++) 6 + i * 2];
  const annot =
      '/Annots [<< /Type /Annot /Subtype /Square /Rect [40 250 70 290] '
      '/AP << /N 5 0 R >> >>]';
  final objects = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Count ${pages.length} /Kids [${ids.map((i) => '$i 0 R').join(' ')}] >>',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    _stream(
      'BT /F 12 Tf 3 Tr 90 200 Td (Nested) Tj ET',
      '/Type /XObject /Subtype /Form /BBox [0 0 300 400] /Resources << /Font << /F 3 0 R >> >>',
    ),
    _stream(
      '0 g 0 0 30 40 re f',
      '/Type /XObject /Subtype /Form /BBox [0 0 30 40]',
    ),
    for (final (i, (rotation, content)) in pages.indexed) ...[
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 5000 5000] /CropBox [$box] '
          '/Rotate $rotation /Contents ${ids[i] + 1} 0 R '
          '${annotation ? annot : ''} '
          '/Resources << /Font << /F 3 0 R >> /XObject << /X 4 0 R >> >> >>',
      _stream(content),
    ],
  ];
  final out = StringBuffer('%PDF-1.7\n');
  final offsets = <int>[];
  for (final (i, object) in objects.indexed) {
    offsets.add(out.length);
    out.write('${i + 1} 0 obj\n$object\nendobj\n');
  }
  final xref = out.length;
  out.write('xref\n0 ${objects.length + 1}\n0000000000 65535 f \n');
  for (final offset in offsets) {
    out.writeln('${offset.toString().padLeft(10, '0')} 00000 n ');
  }
  out.write(
    'trailer\n<< /Root 1 0 R /Size ${objects.length + 1} >>\nstartxref\n$xref\n%%EOF\n',
  );
  return Uint8List.fromList(ascii.encode(out.toString()));
}

const _art = '0 g 45 90 30 20 re f';
const _foreign = 'BT /F 12 Tf 3 Tr 75 100 Td (Foreign) Tj ET';
const _visible = 'BT /F 12 Tf 0 Tr 75 60 Td (Visible) Tj ET';
const _word = (
  text: 'açã≤o',
  left: 150,
  top: 120,
  width: 80,
  height: 40,
  turns: 0,
);

void main() {
  schedulingTests();
  late PdfiumEngine engine;
  late Directory dir;
  final font = File('../../app/assets/fonts/NotoSerif-Regular.ttf')
      .readAsBytesSync();

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('doxa-ocr-');
    addTearDown(() => dir.deleteSync(recursive: true));
    engine = await PdfiumEngine.spawn();
    addTearDown(() => engine.dispose());
  });

  Future<DocumentHandle> open(
    DocumentSource source, {
    String? password,
  }) async =>
      (await engine.open(source, password: password) as DocumentOpened).handle;

  Future<OcrRaster> raster(DocumentHandle doc, int page) async =>
      await engine.renderForOcr(doc, page) as OcrRaster;

  Future<OcrPage> batch(DocumentHandle doc, int page, {String? text}) async {
    final image = await raster(doc, page);
    return (
      pageIndex: page,
      width: image.width,
      height: image.height,
      words: [
        if (text == null)
          _word
        else
          (
            text: text,
            left: _word.left,
            top: _word.top,
            width: _word.width,
            height: _word.height,
            turns: 0,
          ),
      ],
    );
  }

  test(
    'FR-UTIL-001 rotated and cropped OCR aligns and leaves pixels identical',
    () async {
      final doc = await open(
        MemorySource(
          _pdf([
            for (final rotation in [0, 90, 180, 270]) (rotation, _art),
          ]),
        ),
      );
      final before = [for (var i = 0; i < 4; i++) await raster(doc, i)];
      expect(before[0].width, 833);
      expect(before[0].height, 1250);
      expect(before[1].width, 1250);
      expect(before[0].pixels, containsAll([0, 255]));
      expect(before[0].pixels.length, before[0].width * before[0].height);
      for (var i = 0; i < 4; i++) {
        expect((await engine.pageText(doc, i)).text, isEmpty);
        final transform = (await engine.pageDetails(doc, i)).transform();
        final (w, h) = transform.viewSize;
        final (x, y) = transform.toView(const PdfPoint(60, 100));
        final image = before[i];
        expect(
          image.pixels[(y * image.height / h).floor() * image.width +
              (x * image.width / w).floor()],
          0,
        );
      }
      expect(
        await engine.writeOcr(doc, [
          for (var i = 0; i < 4; i++) await batch(doc, i),
        ], font),
        4,
      );
      final hits = await engine
          .search(doc, const SearchQuery('ação', ignoreDiacritics: false))
          .toList();
      expect(hits.map((hit) => hit.pageIndex), [0, 1, 2, 3]);
      for (final hit in hits) {
        final i = hit.pageIndex;
        final t = (await engine.pageDetails(doc, i)).transform();
        final (w, h) = t.viewSize;
        final rect = hit.rects.reduce((a, b) => a.union(b));
        final a = t.toView(PdfPoint(rect.left, rect.bottom));
        final b = t.toView(PdfPoint(rect.right, rect.top));
        final expectedX = [
          150 * w / before[i].width,
          230 * w / before[i].width,
        ];
        final expectedY = [
          120 * h / before[i].height,
          160 * h / before[i].height,
        ];
        final xs = [a.$1, b.$1]..sort();
        final ys = [a.$2, b.$2]..sort();
        for (var j = 0; j < 2; j++) {
          expect(
            xs[j],
            closeTo(expectedX[j], 1.0),
            reason: 'page $i x edge $j',
          );
          expect(
            ys[j],
            closeTo(expectedY[j], 1.0),
            reason: 'page $i y edge $j',
          );
        }
        expect((await raster(doc, i)).pixels, before[i].pixels);
      }
      expect(await engine.removeOcr(doc), 4);
      for (var i = 0; i < 4; i++) {
        expect((await engine.pageText(doc, i)).text, isEmpty);
        expect((await raster(doc, i)).pixels, before[i].pixels);
      }
    },
  );

  test(
    'FR-UTIL-001 OCR raster excludes the foreign annotation appearance',
    () async {
      final doc = await open(MemorySource(_pdf([(0, _art)], annotation: true)));
      final plain = await open(MemorySource(_pdf([(0, _art)])));
      final reader = await engine.render(
        RenderRequest(
          document: doc,
          pageIndex: 0,
          priority: RenderPriority.visibleTile,
          scale: 1,
          x: 0,
          y: 0,
          width: 200,
          height: 300,
          generation: 0,
        ),
      ) as RenderedBitmap;
      expect(reader.pixels[(60 * 200 + 35) * 4], 0);
      expect((await raster(doc, 0)).pixels, (await raster(plain, 0)).pixels);
    },
  );

  test('FR-UTIL-001 refuses visible, nested and unconfirmed text before changing any page', () async {
    final doc = await open(
      MemorySource(_pdf([(0, ''), (0, _foreign), (0, _visible), (0, '/X Do')])),
    );
    expect(await engine.classifyOcrPage(doc, 1), (
      text: OcrTextKind.removableInvisible,
      hasMarkedText: false,
    ));
    expect((await engine.classifyOcrPage(doc, 3)).text, OcrTextKind.other);
    for (var i = 1; i <= 3; i++) {
      final pages = [await batch(doc, 0), await batch(doc, i)];
      await expectLater(
        engine.writeOcr(doc, pages, font, replaceInvisible: i != 1),
        throwsA(
          isA<PdfEngineException>().having(
            (e) => e.kind,
            'kind',
            EngineErrorKind.unsupportedEdit,
          ),
        ),
      );
      expect(await engine.hasOcr(doc), isFalse);
    }
    expect(
      await engine.writeOcr(
        doc,
        [await batch(doc, 1)],
        font,
        replaceInvisible: true,
      ),
      1,
    );
    expect((await engine.pageText(doc, 1)).text, 'ação');
    expect(await engine.removeOcr(doc), 1);
    expect((await engine.pageText(doc, 1)).text, isEmpty);
  });

  test('#414 an annotation added and a save asked for while text is being '
      'written keep both', () async {
    final source = File('${dir.path}/busy.pdf')
      ..writeAsBytesSync(_pdf([for (var i = 0; i < 4; i++) (0, _art)]));
    final doc = await open(FileSource(source.path));
    final pages = [for (var i = 0; i < 4; i++) await batch(doc, i)];
    final box = (await engine.pageDetails(doc, 0)).cropBox;
    // Sent together, so the others arrive before the second page.
    final writing = engine.writeOcr(doc, pages, font);
    final adding = engine.addAnnotations(doc, [
      InkAnnotation(
        id: DoxaMarker.newId(),
        pageIndex: 0,
        strokes: [
          InkStroke([
            PdfPoint(box.left + 5, box.bottom + 5),
            PdfPoint(box.left + 50, box.bottom + 50),
          ]),
        ],
        width: 2,
        byDoxa: true,
      ),
    ]);
    final saving = engine.save(doc, source.path);
    expect(await writing, 4);
    await adding;
    expect(await saving, isA<Saved>());

    final saved = await open(FileSource(source.path));
    expect(await engine.annotations(saved, 0), hasLength(1));
    for (var i = 0; i < 4; i++) {
      expect((await engine.pageText(saved, i)).text, 'ação');
    }
  });

  test('FR-UTIL-001 removes only marked text after reopen', () async {
    final path = '${dir.path}/output.pdf';
    final doc = await open(
      MemorySource(
        _pdf([
          (
            0,
            '$_visible $_foreign /DoxaOCR BMC BT /F 12 Tf 3 Tr 75 130 Td (Marked) Tj ET EMC',
          ),
        ]),
      ),
    );
    expect(await engine.hasOcr(doc), isTrue);
    expect(await engine.save(doc, path), isA<Saved>());
    final reopened = await open(FileSource(path));
    final before = await raster(reopened, 0);
    expect(await engine.removeOcr(reopened), 1);
    final text = (await engine.pageText(reopened, 0)).text;
    expect(
      text,
      allOf(
        contains('Visible'),
        contains('Foreign'),
        isNot(contains('Marked')),
      ),
    );
    expect((await raster(reopened, 0)).pixels, before.pixels);
    expect(await engine.save(reopened, path), isA<Saved>());
    expect(await engine.hasOcr(await open(FileSource(path))), isFalse);
  });

  test(
    'FR-UTIL-001 reuses one font through 25 save cycles and reopen',
    () async {
      final path = '${dir.path}/batches.pdf';
      File(path).writeAsBytesSync(_pdf(List.filled(25, (0, ''))));
      var doc = await open(FileSource(path));
      late int firstSize;
      for (var i = 0; i < 25; i++) {
        expect(
          await engine.writeOcr(doc, [
            await batch(doc, i, text: i == 24 ? 'Órgão' : null),
          ], font),
          1,
        );
        final save = await engine.save(doc, path) as Saved;
        if (i == 0) firstSize = save.bytes;
        if (i == 11) {
          await engine.close(doc);
          doc = await open(FileSource(path));
        }
      }
      final file = File(path);
      expect(file.lengthSync(), lessThan(firstSize + 20000));
      expect(
        RegExp(r'/FontFile2\s')
            .allMatches(latin1.decode(file.readAsBytesSync())),
        hasLength(1),
      );
      expect(await engine.search(doc, const SearchQuery('ação')).length, 24);
      expect((await engine.pageText(doc, 24)).text, 'Órgão');
      expect(await engine.removeOcr(doc), 25);
      expect(await engine.save(doc, path), isA<Saved>());
      expect(
        latin1.decode(file.readAsBytesSync()),
        isNot(contains('/FontFile2')),
      );
    },
  );

  test('FR-UTIL-001 keeps the letters of a word when the marked text in the '
      'file has another font', () async {
    final path = '${dir.path}/fonts.pdf';
    File(path).writeAsBytesSync(_pdf(List.filled(3, (0, ''))));
    final doc = await open(FileSource(path));
    final other = File('../../app/assets/fonts/Manrope-Regular.ttf')
        .readAsBytesSync();
    await engine.writeOcr(doc, [await batch(doc, 0)], other);
    expect(await engine.save(doc, path), isA<Saved>());
    // Manrope has no \u0250.
    for (final page in [1, 2]) {
      await engine.writeOcr(doc, [
        await batch(doc, page, text: 'a\u0250b'),
      ], font);
      expect((await engine.pageText(doc, page)).text, 'a\u0250b');
      expect(await engine.save(doc, path), isA<Saved>());
    }
    expect(
      RegExp(r'/FontFile2\s')
          .allMatches(latin1.decode(File(path).readAsBytesSync())),
      hasLength(2),
    );
  });

  for (final mode in ['unsaved', 'saved', 'reopened']) {
    test(
      'FR-UTIL-001 carries OCR through page removal and restoration ($mode)',
      () async {
        final path = '${dir.path}/source.pdf';
        final copy = '${dir.path}/undo.pdf';
        File(path).writeAsBytesSync(_pdf([(0, _art), (90, _art), (180, _art)]));
        var doc = await open(FileSource(path));
        await engine.removeOriginalPages(doc, [0], copy);
        final page = await batch(doc, 0);
        // PDFium suppresses duplicate text at the same position during
        // extraction, but undo must be able to carry both objects.
        final overlapping = (
          pageIndex: page.pageIndex,
          width: page.width,
          height: page.height,
          words: [...page.words, ...page.words],
        );
        expect(await engine.writeOcr(doc, [overlapping], font), 1);
        if (mode != 'unsaved') {
          expect(await engine.save(doc, path), isA<Saved>());
        }
        if (mode == 'reopened') {
          await engine.dispose();
          engine = await PdfiumEngine.spawn();
          doc = await open(FileSource(path));
        }
        await engine.restoreOriginalPages(doc, copy);
        expect((await engine.pageText(doc, 0)).text, isEmpty);
        expect((await engine.pageText(doc, 1)).text, 'ação');
        expect(
          await engine.writeOcr(doc, [
            await batch(doc, 2, text: 'Restored'),
          ], font),
          1,
        );
        await engine.removeOriginalPages(doc, [2], copy);
        expect(await engine.removeOcr(doc), 1);
        if (mode != 'unsaved') {
          expect(await engine.save(doc, path), isA<Saved>());
        }
        await engine.restoreOriginalPages(doc, copy);
        expect(await engine.hasOcr(doc), isFalse);
      },
    );
  }

  test(
    'FR-UTIL-001 the text of a turned word runs the way it is read',
    () async {
      // Unrotated and rotated pages: the turns count from the raster.
      final doc = await open(MemorySource(_pdf([(0, _art), (90, _art)])));
      for (var page = 0; page < 2; page++) {
        final image = await raster(doc, page);
        await engine.writeOcr(doc, [
          (
            pageIndex: page,
            width: image.width,
            height: image.height,
            words: [
              for (var turns = 0; turns < 4; turns++)
                (
                  text: 'abcd',
                  left: 100,
                  top: 100 + 180 * turns,
                  width: turns.isEven ? 160 : 40,
                  height: turns.isEven ? 40 : 160,
                  turns: turns,
                ),
            ],
          ),
        ], font);
        final transform = (await engine.pageDetails(doc, page)).transform();
        final text = await engine.pageText(doc, page);
        final directions = <(int, int)>{};
        for (final match in 'abcd'.allMatches(text.text)) {
          (double, double) centre(int unit) {
            final box = text.charIndexOfUnit[unit] * 4;
            return transform.toView(
              PdfPoint(
                (text.charBoxes[box] + text.charBoxes[box + 2]) / 2,
                (text.charBoxes[box + 1] + text.charBoxes[box + 3]) / 2,
              ),
            );
          }

          final (ax, ay) = centre(match.start);
          final (dx, dy) = centre(match.start + 3);
          directions.add(
            (dx - ax).abs() > (dy - ay).abs()
                ? ((dx - ax).sign.toInt(), 0)
                : (0, (dy - ay).sign.toInt()),
          );
        }
        expect(directions, {(1, 0), (0, 1), (-1, 0), (0, -1)});
      }
    },
  );

  test(
    'FR-UTIL-002 rotated OCR stays searchable, verifiable and removable',
    () async {
      final doc = await open(MemorySource(_pdf([(0, _art)])));
      expect(await engine.writeOcr(doc, [await batch(doc, 0)], font), 1);
      final before = await raster(doc, 0);
      await engine.rotatePages(doc, {0: 90});
      final after = await raster(doc, 0);
      expect((after.width, after.height), (before.height, before.width));
      final path = '${dir.path}/rotated-ocr.pdf';
      expect(await engine.save(doc, path), isA<Saved>());
      final reopened = await open(FileSource(path));
      expect((await engine.pageText(reopened, 0)).text, 'ação');
      expect(await engine.removeOcr(reopened), 1);
      expect((await engine.pageText(reopened, 0)).text, isEmpty);
    },
  );

  test('FR-UTIL-001 retains encryption through write and removal', () async {
    final doc = await open(
      const FileSource('../../test_corpus/encrypted.pdf'),
      password: 'study',
    );
    await engine.insertPages(doc, 0, [
      NotePage(width: 200, height: 300, style: NotePageStyle.blank),
    ]);
    expect(await engine.writeOcr(doc, [await batch(doc, 0)], font), 1);
    final path = '${dir.path}/encrypted.pdf';
    expect(await engine.save(doc, path), isA<Saved>());
    expect(await engine.open(FileSource(path)), isA<PasswordRequired>());
    final reopened = await open(FileSource(path), password: 'study');
    expect((await engine.pageText(reopened, 0)).text, 'ação');
    expect(await engine.removeOcr(reopened), 1);
    expect(await engine.save(reopened, path), isA<Saved>());
    expect(await engine.open(FileSource(path)), isA<PasswordRequired>());
  });
}

void schedulingTests() {
  test(
    'FR-UTIL-001 reader renders run before queued OCR and OCR is cancellable',
    () async {
      final backend = PdfiumBackend(openPdfium());
      final replies = ReceivePort();
      final host = EngineHost(backend, replies.sendPort.send);
      addTearDown(() {
        backend.dispose();
        replies.close();
      });
      final stream = StreamIterator(replies.cast<EngineReply>());
      addTearDown(stream.cancel);
      host.handle(
        OpenCommand(
          1,
          MemorySource(_pdf([(0, _art)], box: '0 0 2000 2500')),
          null,
        ),
      );
      expect(await stream.moveNext(), isTrue);
      final doc =
          ((stream.current as ValueReply).value! as DocumentOpened).handle;
      const ocrId = 2;
      host.handle(OcrCommand(ocrId, doc.id, OcrOperation.render, pageIndex: 0));
      host.handle(
        RenderCommand(
          3,
          RenderRequest(
            document: doc,
            pageIndex: 0,
            priority: RenderPriority.background,
            scale: 1,
            x: 0,
            y: 0,
            width: 32,
            height: 32,
            generation: 0,
          ),
        ),
      );
      expect(await stream.moveNext(), isTrue);
      expect(stream.current.id, 3);
      host.handle(const CancelCommand(ocrId));
      expect(await stream.moveNext(), isTrue);
      expect(
        stream.current,
        isA<SkippedReply>().having(
          (r) => r.reason,
          'reason',
          SkipReason.cancelled,
        ),
      );

      expect(
        backend.open(
          2,
          const FileSource('../../test_corpus/scanned-300.pdf'),
          null,
        ),
        isA<DocumentOpened>(),
      );
      for (final id in [doc.id, 2]) {
        final tiles = backend.renderForOcr(id, 0);
        var turns = 0;
        RenderedPixels? image;
        do {
          expect(tiles.moveNext(), isTrue);
          turns++;
          image = tiles.current;
        } while (image == null);
        expect(turns, greaterThan(1));
        if (id == doc.id) {
          expect(
            image.width * image.height,
            inInclusiveRange(39980000, 40000000),
          );
        }
      }
    },
  );
}
