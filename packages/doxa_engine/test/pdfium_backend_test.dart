// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_engine/src/engine/pdfium_backend.dart';
import 'package:doxa_engine/src/engine/protocol.dart';
import 'package:ffi/ffi.dart';
import 'package:pdfium_ffi/pdfium_ffi.dart';
import 'package:pdfium_ffi/testing.dart';
import 'package:test/test.dart';

void main() {
  late PdfiumBackend backend;

  setUp(() => backend = PdfiumBackend(openPdfium()));
  tearDown(() => backend.dispose());

  test('keeps separate render and editing instances (ADR-0005)', () {
    final opened = backend.open(
      7,
      MemorySource(buildMinimalPdf()),
      null,
    ) as DocumentOpened;
    expect(opened.handle, const DocumentHandle(7));

    final render = backend.renderInstance(7);
    final edit = backend.editInstance(7);
    expect(edit.address, isNot(render.address));
    expect(backend.editInstance(7).address, edit.address);
    // Using the render instance does not load anything into the editing one.
    expect(backend.pageText(7, 0).text, minimalPdfText);

    backend.close(7);
    expect(backend.isOpen(7), isFalse);
    expect(() => backend.editInstance(7), throwsA(isA<PdfEngineException>()));
  });

  test('FR-UTIL-002 a failed page load leaves both instances unrotated', () {
    final pdf = openPdfium();
    backend.open(1, const FileSource('../../test_corpus/navigation.pdf'), null);
    final render = backend.renderInstance(1);
    final edit = backend.editInstance(1);

    int rotation(Pointer<fpdf_document_t__> doc) {
      final page = pdf.FPDF_LoadPage(doc, 0);
      try {
        return pdf.FPDFPage_GetRotation(page);
      } finally {
        pdf.FPDF_ClosePage(page);
      }
    }

    final before = rotation(render);
    expect(rotation(edit), before);
    // Simulate an editor load failure after one complete pair has loaded.
    final last = backend.pageCount(1) - 1;
    pdf.FPDFPage_Delete(edit, last);
    expect(
      () => backend.changePages(1, RotatePagesEdit({0: 90, last: 180})),
      throwsA(
        isA<PdfEngineException>().having(
          (e) => e.kind,
          'kind',
          EngineErrorKind.documentError,
        ),
      ),
    );
    expect(rotation(render), before);
    expect(rotation(edit), before);
  });

  test('caches a bounded number of pages and text layers', () {
    backend.open(1, MemorySource(buildMinimalPdf()), null);
    final first = backend.pageText(1, 0);
    expect(identical(backend.pageText(1, 0), first), isTrue);
  });

  test('FR-INK-001 every line style saves its centreline and appearance', () {
    final pdf = openPdfium();
    final dir = Directory.systemTemp.createTempSync('doxa-ink-styles-');
    addTearDown(() => dir.deleteSync(recursive: true));
    backend.open(1, MemorySource(buildMinimalPdf()), null);
    final inks = [
      for (final style in InkLineStyle.values)
        InkAnnotation(
          id: DoxaMarker.newId(),
          pageIndex: 0,
          width: 3,
          lineStyle: style,
          tool: InkTool.highlighter,
          strokes: [
            InkStroke(const [PdfPoint(72, 120), PdfPoint(192, 120)]),
            InkStroke(const [PdfPoint(72, 150), PdfPoint(192, 150)]),
          ],
          byDoxa: true,
        ),
    ];
    backend.edit(1, AddAnnotationsEdit(inks));
    final path = '${dir.path}/styles.pdf';
    expect(backend.save(1, path), isA<Saved>());
    expect(backend.open(2, FileSource(path), null), isA<DocumentOpened>());
    final saved = backend.annotations(2, 0).cast<InkAnnotation>();
    expect(saved.map((ink) => ink.id), inks.map((ink) => ink.id));
    final page = pdf.FPDF_LoadPage(backend.editInstance(2), 0);
    try {
      for (final (index, ink) in saved.indexed) {
        expect(ink.lineStyle, inks[index].lineStyle);
        expect(ink.strokes, inks[index].strokes);
        final annot = pdf.FPDFPage_GetAnnot(page, index);
        try {
          expect(
            pdf.FPDFAnnot_GetObjectCount(annot),
            ink.lineStyle == InkLineStyle.solid
                ? ink.strokes.length
                : greaterThan(ink.strokes.length),
          );
        } finally {
          pdf.FPDFPage_CloseAnnot(annot);
        }
      }
    } finally {
      pdf.FPDF_ClosePage(page);
    }
  });

  test('FR-INK-011 joined strokes leave no unreachable objects and draw', () {
    final pdf = openPdfium();
    final dir = Directory.systemTemp.createTempSync('doxa-ink-join-');
    addTearDown(() => dir.deleteSync(recursive: true));
    backend.open(1, MemorySource(buildMinimalPdf()), null);
    InkStroke across(double y) => InkStroke(
      [PdfPoint(20, y), PdfPoint(180, y)],
      pressures: const [0.8, 0.9],
    );
    var ink = InkAnnotation(
      id: DoxaMarker.newId(),
      pageIndex: 0,
      width: 4,
      strokes: [across(40)],
      byDoxa: true,
    );
    backend.edit(1, AddAnnotationsEdit([ink]));
    // As the pen joins strokes drawn one after another (FR-INK-011).
    for (final y in [80.0, 120.0, 160.0]) {
      ink = ink.copyWith(strokes: [...ink.strokes, across(y)]);
      backend.edit(1, UpdateAnnotationEdit(ink));
    }
    final path = '${dir.path}/joined.pdf';
    expect(backend.save(1, path), isA<Saved>());

    final bytes = File(path).readAsBytesSync();
    expect(_unreachableObjects(bytes), isEmpty);
    // The appearance's outline is written with at most two decimals.
    final text = String.fromCharCodes(bytes);
    var forms = 0;
    for (final m in RegExp(r'(?<!end)stream\r?\n').allMatches(text)) {
      final header = text.substring(text.lastIndexOf(' obj', m.start), m.start);
      if (!header.contains('/Subtype/Form') ||
          !header.contains('/FlateDecode')) {
        continue;
      }
      forms++;
      final end = text.indexOf('endstream', m.end);
      final content = String.fromCharCodes(
        zlib.decode(bytes.sublist(m.end, end)),
      );
      expect(RegExp(r'\d\.\d{3,}').hasMatch(content), isFalse);
    }
    expect(forms, 1);
    expect(backend.open(2, FileSource(path), null), isA<DocumentOpened>());
    final saved = backend.annotations(2, 0).cast<InkAnnotation>().single;
    expect(saved.strokes, hasLength(4));

    // Rendered with its appearance, the last stroke shows where it was
    // added, so the appearance grew with the annotation.
    final doc = backend.editInstance(2);
    final page = pdf.FPDF_LoadPage(doc, 0);
    final bitmap = pdf.FPDFBitmap_Create(200, 200, 0);
    try {
      pdf.FPDFBitmap_FillRect(bitmap, 0, 0, 200, 200, 0xFFFFFFFF);
      pdf.FPDF_RenderPageBitmap(bitmap, page, 0, 0, 200, 200, 0, FPDF_ANNOT);
      final stride = pdf.FPDFBitmap_GetStride(bitmap);
      final buffer = pdf.FPDFBitmap_GetBuffer(bitmap).cast<Uint8>();
      int blue(double x, double y) =>
          buffer[(200 - y).round() * stride + x.round() * 4];
      // At x 170, clear of the page's own text.
      expect(blue(170, 160), lessThan(100));
      expect(blue(170, 140), greaterThan(200));
    } finally {
      pdf.FPDFBitmap_Destroy(bitmap);
      pdf.FPDF_ClosePage(page);
    }
  });

  test(
    'FR-INK-008 reordered layers and transformed geometry survive a save',
    () {
      final pdf = openPdfium();
      final dir = Directory.systemTemp.createTempSync('doxa-lasso-');
      addTearDown(() => dir.deleteSync(recursive: true));
      backend.open(1, MemorySource(buildMinimalPdf()), null);
      InkAnnotation ink() => InkAnnotation(
        id: DoxaMarker.newId(),
        pageIndex: 0,
        width: 4,
        strokes: [
          InkStroke(const [PdfPoint(20, 40), PdfPoint(180, 40)]),
        ],
        byDoxa: true,
      );

      const privateKey = 'ExternalPrivateKey';
      void foreign(String id) {
        final page = pdf.FPDF_LoadPage(backend.editInstance(1), 0);
        final annot = pdf.FPDFPage_CreateAnnot(page, FPDF_ANNOT_TEXT);
        final value = id.toNativeUtf16().cast<UnsignedShort>();
        try {
          for (final key in ['NM', privateKey]) {
            final name = key.toNativeUtf8().cast<Char>();
            try {
              expect(pdf.FPDFAnnot_SetStringValue(annot, name, value), 1);
            } finally {
              malloc.free(name);
            }
          }
        } finally {
          malloc.free(value);
          pdf.FPDFPage_CloseAnnot(annot);
          pdf.FPDF_ClosePage(page);
        }
      }

      final a = ink();
      final b = ink();
      foreign('foreign-first');
      backend.edit(1, AddAnnotationsEdit([a]));
      foreign('foreign-second');
      backend.edit(1, AddAnnotationsEdit([b]));
      List<String> ids(int doc) => [
        for (final annotation in backend.annotations(doc, 0)) annotation.id,
      ];
      final original = ['foreign-first', a.id, 'foreign-second', b.id];
      final reordered = ['foreign-first', 'foreign-second', b.id, a.id];
      expect(ids(1), original);
      backend.edit(1, ReorderAnnotationsEdit(0, [b.id, a.id]));
      expect(ids(1), reordered);
      final path = '${dir.path}/reordered.pdf';
      expect(backend.save(1, path), isA<Saved>());
      expect(_unreachableObjects(File(path).readAsBytesSync()), isEmpty);
      expect(backend.open(2, FileSource(path), null), isA<DocumentOpened>());
      expect(ids(2), reordered);

      expect(
        () =>
            backend.edit(1, ReorderAnnotationsEdit(0, [a.id, 'foreign-first'])),
        throwsA(isA<PdfEngineException>()),
      );
      expect(ids(1), reordered);

      const pivot = PdfPoint(20, 40);
      final transform = PdfAffine.rotation(math.pi / 2, pivot)
          .then(PdfAffine.scaling(2, 2, pivot))
          .then(const PdfAffine.translation(10, -20));
      final transformed = transformAnnotation(b, transform) as InkAnnotation;
      backend.edit(1, UpdateAnnotationEdit(transformed));
      expect(ids(1), reordered);

      final transformedPath = '${dir.path}/transformed.pdf';
      expect(backend.save(1, transformedPath), isA<Saved>());
      expect(
        backend.open(3, FileSource(transformedPath), null),
        isA<DocumentOpened>(),
      );
      expect(ids(3), reordered);
      final saved = backend.annotations(3, 0).whereType<InkAnnotation>().first;
      expect(saved.width, closeTo(transformed.width, 1e-5));
      expect(saved.strokes.single.points.last.x, closeTo(30, 1e-5));
      expect(saved.strokes.single.points.last.y, closeTo(340, 1e-5));

      final page = pdf.FPDF_LoadPage(backend.editInstance(2), 0);
      final key = privateKey.toNativeUtf8().cast<Char>();
      try {
        for (final (index, id) in reordered.take(2).indexed) {
          final annot = pdf.FPDFPage_GetAnnot(page, index);
          try {
            final length = pdf.FPDFAnnot_GetStringValue(annot, key, nullptr, 0);
            expect(length, (id.length + 1) * 2);
            final buffer = calloc<UnsignedShort>(length ~/ 2);
            try {
              pdf.FPDFAnnot_GetStringValue(annot, key, buffer, length);
              expect(buffer.cast<Utf16>().toDartString(), id);
            } finally {
              calloc.free(buffer);
            }
          } finally {
            pdf.FPDFPage_CloseAnnot(annot);
          }
        }
      } finally {
        malloc.free(key);
        pdf.FPDF_ClosePage(page);
      }
    },
  );

  test('a deleted annotation leaves no unreachable objects after a save', () {
    final dir = Directory.systemTemp.createTempSync('doxa-delete-');
    addTearDown(() => dir.deleteSync(recursive: true));
    backend.open(1, MemorySource(buildMinimalPdf()), null);
    final ink = InkAnnotation(
      id: DoxaMarker.newId(),
      pageIndex: 0,
      width: 4,
      strokes: [
        InkStroke(const [PdfPoint(20, 40), PdfPoint(180, 40)]),
      ],
      byDoxa: true,
    );
    backend
      ..edit(1, AddAnnotationsEdit([ink]))
      ..edit(1, DeleteAnnotationsEdit(0, [ink.id]));
    final path = '${dir.path}/deleted.pdf';
    expect(backend.save(1, path), isA<Saved>());
    expect(_unreachableObjects(File(path).readAsBytesSync()), isEmpty);
    // The fresh editing instance keeps working.
    backend.edit(1, AddAnnotationsEdit([ink]));
    expect(backend.annotations(1, 0).single.id, ink.id);
  });

  test('deleting an annotation also deletes its popup', () {
    final pdf = openPdfium();
    final bytes = File(
      File('test_corpus/annotations.pdf').existsSync()
          ? 'test_corpus/annotations.pdf'
          : '../../test_corpus/annotations.pdf',
    ).readAsBytesSync();
    backend.open(1, MemorySource(bytes), null);
    int count() {
      final page = pdf.FPDF_LoadPage(backend.editInstance(1), 0);
      final n = pdf.FPDFPage_GetAnnotCount(page);
      pdf.FPDF_ClosePage(page);
      return n;
    }

    const id = 'doxa:0b3f6c1e-2a4d-4e8f-9a1b-3c5d7e9f1a2b';
    final before = count();
    backend.edit(1, const DeleteAnnotationsEdit(0, [id]));
    // The highlight and the popup that belongs to it.
    expect(count(), before - 2);
    expect(
      backend.annotations(1, 0).map((Annotation a) => a.id),
      isNot(contains(id)),
    );
  });
}

/// Numbers of the objects in [bytes] that nothing reaches from the trailer:
/// written by the save but used by no page.
List<int> _unreachableObjects(List<int> bytes) {
  final text = String.fromCharCodes(bytes);
  final bodies = <int, String>{
    for (final m in RegExp(
      r'(\d+)\s+0\s+obj(.*?)endobj',
      dotAll: true,
    ).allMatches(text))
      int.parse(m.group(1)!): m
          .group(2)!
          .replaceAll(RegExp(r'stream\r?\n.*?endstream', dotAll: true), ''),
  };
  final refs = RegExp(r'(\d+)\s+0\s+R');
  final trailer = text.substring(text.lastIndexOf('trailer'));
  final seen = <int>{};
  final pending = [for (final m in refs.allMatches(trailer)) int.parse(m[1]!)];
  while (pending.isNotEmpty) {
    final n = pending.removeLast();
    final body = bodies[n];
    if (body == null || !seen.add(n)) continue;
    pending.addAll([for (final m in refs.allMatches(body)) int.parse(m[1]!)]);
  }
  return [
    for (final n in bodies.keys)
      if (!seen.contains(n)) n,
  ]..sort();
}
