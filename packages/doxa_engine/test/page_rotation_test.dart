// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_engine/testing.dart';
import 'package:test/test.dart';

import 'page_label_fixture.dart';

const _corpus = '../../test_corpus';

// Generated from the synthetic inputs in this test under GPL-3.0-or-later.
Uint8List _fixture(String content, {bool signature = false}) {
  final form = signature ? '/AcroForm << /Fields [6 0 R] >>' : '';
  final objects = [
    '<< /Type /Catalog /Pages 2 0 R $form >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 /Rotate 0 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 100] '
        '/Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    '<< /Length ${content.length} >>\nstream\n$content\nendstream',
    if (signature) ...[
      '<< /FT /Sig /T (Signature) /V 7 0 R >>',
      '<< /Type /Sig /ByteRange [0 1 2 1] /Contents <00> >>',
    ],
  ];
  final pdf = StringBuffer('%PDF-1.7\n');
  final offsets = <int>[];
  for (final (i, object) in objects.indexed) {
    offsets.add(pdf.length);
    pdf.write('${i + 1} 0 obj\n$object\nendobj\n');
  }
  final xref = pdf.length;
  pdf.write('xref\n0 ${offsets.length + 1}\n0000000000 65535 f \n');
  for (final offset in offsets) {
    pdf.writeln('${offset.toString().padLeft(10, '0')} 00000 n ');
  }
  pdf.write(
    'trailer\n<< /Root 1 0 R /Size ${offsets.length + 1} >>\n'
    'startxref\n$xref\n%%EOF\n',
  );
  return latin1.encode(pdf.toString());
}

void main() {
  late PdfiumEngine engine;
  late Directory dir;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('doxa-rotate-');
    addTearDown(() => dir.deleteSync(recursive: true));
    engine = await PdfiumEngine.spawn();
    addTearDown(engine.dispose);
  });

  Future<DocumentOpened> open(
    DocumentSource source, {
    String? password,
  }) async => await engine.open(source, password: password) as DocumentOpened;

  Future<RenderedBitmap> render(DocumentHandle doc, DocumentInfo info) async {
    final size = info.pageSize(0);
    return await engine.render(
      RenderRequest(
        document: doc,
        pageIndex: 0,
        scale: 1,
        x: 0,
        y: 0,
        width: size.width.round(),
        height: size.height.round(),
        priority: RenderPriority.visibleTile,
        generation: 0,
      ),
    ) as RenderedBitmap;
  }

  group('FR-UTIL-002 rotation', () {
    test(
      'rotates cached renders clockwise and matches fake geometry',
      () async {
        final opened = await open(
          MemorySource(_fixture('1 0 0 rg 10 9 37 21 re f')),
        );
        final doc = opened.handle;
        final before = await render(doc, opened.info);
        final fake = FakePdfEngine({
          'art': const FakeDocument(pages: [FakePage(width: 200, height: 100)]),
        });
        addTearDown(fake.dispose);
        final fakeDoc =
            (await fake.open(const FileSource('art')) as DocumentOpened).handle;
        for (final degrees in [90, 270, 180, 0]) {
          final info = await engine.rotatePages(doc, {0: degrees});
          final fakeInfo = await fake.rotatePages(fakeDoc, {0: degrees});
          final details = await engine.pageDetails(doc, 0);
          final fakeDetails = await fake.pageDetails(fakeDoc, 0);
          expect(info.pageSize(0), fakeInfo.pageSize(0));
          expect(details.rotation, degrees);
          expect(details.rotation, fakeDetails.rotation);
          expect(details.cropBox, fakeDetails.cropBox);
          if (degrees != 90) continue;
          final after = await render(doc, info);
          final turned = Uint8List(before.pixels.length);
          for (var y = 0; y < before.height; y++) {
            for (var x = 0; x < before.width; x++) {
              final from = 4 * (y * before.width + x);
              final to = 4 * (x * after.width + before.height - 1 - y);
              turned.setRange(to, to + 4, before.pixels, from);
            }
          }
          expect(after.pixels, turned);
        }
      },
    );

    test(
      'keeps Doxa ink hidden in tiles and unchanged in the editor',
      () async {
        final opened = await open(const FileSource('$_corpus/annotations.pdf'));
        final doc = opened.handle;
        await render(doc, opened.info);
        final before = await engine.annotations(doc, 0);
        final doxa = before.whereType<InkAnnotation>().singleWhere(
          (a) => a.byDoxa,
        );
        // Midpoint of the fixture's Doxa ink, in top-left raster coordinates.
        final info = await engine.rotatePages(doc, {0: 90});
        final bitmap = await render(doc, info);
        final offset = (150 * bitmap.width + 305) * 4;
        expect(bitmap.pixels.sublist(offset, offset + 3), [255, 255, 255]);
        final after = await engine.annotations(doc, 0);
        expect(after, before);
        expect(after.singleWhere((a) => a.id == doxa.id).isHidden, isFalse);
      },
    );

    test(
      'saves and prints a document with rotation as its only edit',
      () async {
        final opened = await open(MemorySource(_fixture('')));
        final doc = opened.handle;
        final info = await engine.rotatePages(doc, {0: 90});
        final saved = '${dir.path}/saved.pdf';
        final printed = '${dir.path}/print.pdf';
        expect(
          await engine.writePrintCopy(doc, printed, annotations: false),
          isA<Saved>(),
        );
        expect(await engine.save(doc, saved), isA<Saved>());
        for (final path in [saved, printed]) {
          final copy = await open(FileSource(path));
          expect(copy.info.pageSize(0), info.pageSize(0));
          expect((await engine.pageDetails(copy.handle, 0)).rotation, 90);
        }
      },
    );

    test(
      'preserves pending navigation and rotations through removal and undo',
      () async {
        final opened = await open(const FileSource('$_corpus/navigation.pdf'));
        final doc = opened.handle;
        final link = (await engine.pageLinks(doc, 2))
            .map((link) => link.target)
            .whereType<GoToTarget>()
            .single
            .destination;
        await engine.setOutline(doc, const [
          OutlineEntry(
            source: [0],
            title: 'Study',
            destination: PdfDestination(2),
          ),
        ]);
        final rotated = await engine.rotatePages(doc, {2: 90, 5: 180});
        expect(rotated.pageLabels, opened.info.pageLabels);
        expect((await engine.outline(doc)).single.title, 'Study');
        expect(
          (await engine.pageLinks(
            doc,
            2,
          )).map((l) => l.target).whereType<GoToTarget>().single.destination,
          link,
        );
        final undo = '${dir.path}/undo.pdf';
        final removed = await engine.removeOriginalPages(doc, [0, 5], undo);
        final again = await engine.rotatePages(doc, {1: 270});
        expect(again.pageLabels, removed.pageLabels);
        expect(again.pageSize(1), rotated.pageSize(2));
        final restored = await engine.restoreOriginalPages(doc, undo);
        expect(restored.pageLabels, rotated.pageLabels);
        expect((await engine.pageDetails(doc, 2)).rotation, 90);
        expect((await engine.pageDetails(doc, 5)).rotation, 180);
        expect((await engine.outline(doc)).single.title, 'Study');
      },
    );

    test('rejects invalid batches before changing either instance', () async {
      final opened = await open(const FileSource('$_corpus/navigation.pdf'));
      final doc = opened.handle;
      final before = await engine.pageDetails(doc, 0);
      for (final (rotations, kind) in [
        ({0: 90, opened.info.pageCount: 180}, EngineErrorKind.invalidPage),
        ({0: 90, 1: 360}, EngineErrorKind.unsupportedEdit),
      ]) {
        await expectLater(
          engine.rotatePages(doc, rotations),
          throwsA(
            isA<PdfEngineException>().having((e) => e.kind, 'kind', kind),
          ),
        );
        expect((await engine.pageDetails(doc, 0)).rotation, before.rotation);
      }
      final saved = '${dir.path}/unchanged.pdf';
      expect(await engine.save(doc, saved), isA<Saved>());
      final copy = await open(FileSource(saved));
      expect(
        (await engine.pageDetails(copy.handle, 0)).rotation,
        before.rotation,
      );
    });

    test('saves encrypted files with and without labels', () async {
      final bytes = File('$_corpus/encrypted.pdf').readAsBytesSync();
      for (final (i, input) in [
        bytes,
        addLabelTree(bytes, '<< /Nums [0 << /S /R >>] >>'),
      ].indexed) {
        final opened = await open(MemorySource(input), password: 'study');
        final info = await engine.rotatePages(opened.handle, {0: 270});
        expect(info.pageLabels, i == 0 ? [null] : ['I']);
        final path = '${dir.path}/encrypted-$i.pdf';
        expect(await engine.save(opened.handle, path), isA<Saved>());
        expect(await engine.open(FileSource(path)), isA<PasswordRequired>());
        final copy = await open(FileSource(path), password: 'study');
        expect(copy.info.pageLabels, info.pageLabels);
        expect((await engine.pageDetails(copy.handle, 0)).rotation, 270);
      }
    });

    test('rotates a document with a signature field', () async {
      final opened = await open(MemorySource(_fixture('', signature: true)));
      final doc = opened.handle;
      expect(await engine.signatureCount(doc), 1);
      await engine.rotatePages(doc, {0: 90});
      expect(await engine.signatureCount(doc), 1);
      final path = '${dir.path}/signed-copy.pdf';
      expect(await engine.save(doc, path), isA<Saved>());
      final copy = await open(FileSource(path));
      expect((await engine.pageDetails(copy.handle, 0)).rotation, 90);
    });

    test('refreshes cached text for an upside-down phrase', () async {
      const phrase = 'red green blue';
      final opened = await open(
        MemorySource(
          _fixture(
            'BT /F1 10 Tf -1 0 0 -1 180 40 Tm (red) Tj '
            '-1 0 0 -1 160 40 Tm (green) Tj '
            '-1 0 0 -1 130 40 Tm (blue) Tj ET',
          ),
        ),
      );
      final doc = opened.handle;
      final before = await engine.pageText(doc, 0);
      expect(
        await engine.search(doc, const SearchQuery(phrase)).toList(),
        isEmpty,
      );
      await engine.rotatePages(doc, {0: 180});
      final after = await engine.pageText(doc, 0);
      expect(before.text, 'blue green red');
      expect(after.text, phrase);
      expect(
        await engine.search(doc, const SearchQuery(phrase)).toList(),
        hasLength(1),
      );
    });
  });
}
