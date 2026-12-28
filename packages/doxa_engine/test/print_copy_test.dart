// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_engine/src/engine/pdfium_backend.dart';
import 'package:doxa_engine/src/engine/protocol.dart';
import 'package:pdfium_ffi/pdfium_ffi.dart';
import 'package:test/test.dart';

const _width = 612;
const _height = 792;

Uint8List _pixels(
  PdfiumBindings pdf,
  Pointer<fpdf_document_t__> doc, {
  required bool annotations,
}) {
  final page = pdf.FPDF_LoadPage(doc, 0);
  final bitmap = pdf.FPDFBitmap_Create(_width, _height, 0);
  try {
    pdf.FPDFBitmap_FillRect(bitmap, 0, 0, _width, _height, 0xFFFFFFFF);
    pdf.FPDF_RenderPageBitmap(
      bitmap,
      page,
      0,
      0,
      _width,
      _height,
      0,
      annotations ? FPDF_ANNOT : 0,
    );
    return Uint8List.fromList(
      pdf.FPDFBitmap_GetBuffer(bitmap)
          .cast<Uint8>()
          .asTypedList(_height * pdf.FPDFBitmap_GetStride(bitmap)),
    );
  } finally {
    pdf.FPDFBitmap_Destroy(bitmap);
    pdf.FPDF_ClosePage(page);
  }
}

int _changed(Uint8List a, Uint8List b) {
  var count = 0;
  for (var i = 0; i < a.length; i += 4) {
    if ((a[i] - b[i]).abs() > 8 ||
        (a[i + 1] - b[i + 1]).abs() > 8 ||
        (a[i + 2] - b[i + 2]).abs() > 8) {
      count++;
    }
  }
  return count;
}

// Generated here from our own PDF objects, under the repository license.
Uint8List _formFixture() {
  const objects = [
    '<< /Type /Catalog /Pages 2 0 R /AcroForm '
        '<< /Fields [4 0 R] /NeedAppearances true '
        '/DA (/F1 18 Tf 0 g) /DR << /Font << /F1 5 0 R >> >> >> >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] '
        '/Annots [4 0 R 6 0 R 7 0 R 8 0 R] >>',
    '<< /Type /Annot /Subtype /Widget /FT /Tx /Rect [72 680 250 715] '
        '/T (Answer) /V (Filled value) >>',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    '<< /Type /Annot /Subtype /Square /Rect [72 535 250 565] /F 6 '
        '/C [1 0 0] /IC [1 0 0] >>',
    '<< /Type /Annot /Subtype /Square /Rect [72 435 250 465] /F 36 '
        '/C [1 0 0] /IC [1 0 0] >>',
    '<< /Type /Annot /Subtype /Popup /Rect [72 335 250 365] /F 4 '
        '/Open true /Parent 6 0 R >>',
  ];
  final pdf = StringBuffer('%PDF-1.7\n');
  final offsets = <int>[];
  for (final (index, object) in objects.indexed) {
    offsets.add(pdf.length);
    pdf.writeln('${index + 1} 0 obj\n$object\nendobj');
  }
  final xref = pdf.length;
  pdf.writeln('xref\n0 ${objects.length + 1}\n0000000000 65535 f ');
  for (final offset in offsets) {
    pdf.writeln('${offset.toString().padLeft(10, '0')} 00000 n ');
  }
  pdf.writeln('trailer << /Root 1 0 R /Size ${objects.length + 1} >>');
  pdf.writeln('startxref\n$xref\n%%EOF');
  return ascii.encode(pdf.toString());
}

void main() {
  late Directory dir;
  late PdfiumBindings pdf;
  late PdfiumBackend backend;
  late String output;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('doxa-print-');
    output = '${dir.path}/print.pdf';
    pdf = openPdfium();
    backend = PdfiumBackend(pdf);
  });
  tearDown(() {
    backend.dispose();
    dir.deleteSync(recursive: true);
  });

  void open(int id, String file, {String? password}) {
    expect(backend.open(id, FileSource(file), password), isA<DocumentOpened>());
  }

  SaveResult printCopy({bool annotations = true}) {
    final job = backend.startPrintCopy(1, output, annotations);
    try {
      SaveResult? result;
      while (result == null) {
        result = job.step();
      }
      return result;
    } finally {
      job.close();
    }
  }

  String source(String name) => '../../test_corpus/$name.pdf';

  final cases = <String, Annotation>{
    for (final kind in [
      MarkupKind.highlight,
      MarkupKind.underline,
      MarkupKind.strikeOut,
      MarkupKind.squiggly,
    ])
      kind.name: TextMarkup(
        id: DoxaMarker.newId(),
        pageIndex: 0,
        kind: kind,
        quads: [PdfQuad.fromRect(const PdfRect(71, 697, 200, 714))],
        color: 0xFFFF00,
        opacity: 0.45,
        byDoxa: true,
      ),
    'area': TextMarkup(
      id: DoxaMarker.newId(),
      pageIndex: 0,
      kind: MarkupKind.highlight,
      quads: [PdfQuad.fromRect(const PdfRect(71, 674, 235, 692))],
      area: true,
      color: 0xFFFF00,
      opacity: 0.45,
      byDoxa: true,
    ),
    for (final shape in [null, InkShape.line, InkShape.arrow])
      shape?.name ?? 'ink': InkAnnotation(
        id: DoxaMarker.newId(),
        pageIndex: 0,
        strokes: [
          InkStroke(const [PdfPoint(95, 300), PdfPoint(200, 350)]),
        ],
        width: 5,
        color: 0x005522,
        opacity: 0.5,
        shape: shape,
        byDoxa: true,
      ),
    'filled shape': ShapeAnnotation(
      id: DoxaMarker.newId(),
      pageIndex: 0,
      kind: ShapeKind.rectangle,
      rect: const PdfRect(90, 145, 170, 190),
      width: 4,
      color: 0x008800,
      fill: 0xAA2244,
      opacity: 0.6,
      byDoxa: true,
    ),
    'text stamp': StampAnnotation(
      id: DoxaMarker.newId(),
      pageIndex: 0,
      rect: const PdfRect(120, 300, 211, 337),
      text: 'Review',
      color: 0x996600,
      byDoxa: true,
    ),
    'sticky note': TextNote(
      id: DoxaMarker.newId(),
      pageIndex: 0,
      at: const PdfPoint(120, 300),
      contents: 'Read again',
      byDoxa: true,
    ),
  };

  for (final entry in cases.entries) {
    test('print pixels for ${entry.key} match FPDF_ANNOT', () {
      open(1, source('navigation'));
      final before = _pixels(
        pdf,
        backend.renderInstance(1),
        annotations: false,
      );
      backend.edit(1, AddAnnotationsEdit([entry.value]));

      final result = printCopy();
      expect(
        result,
        isA<Saved>(),
        reason: result is SaveFailed ? result.detail : null,
      );
      final saved = '${dir.path}/editable.pdf';
      expect(backend.save(1, saved), isA<Saved>());
      open(2, saved);
      open(3, output);
      final reference = _pixels(
        pdf,
        backend.renderInstance(2),
        annotations: true,
      );
      final printed = _pixels(
        pdf,
        backend.renderInstance(3),
        annotations: false,
      );
      final changed = _changed(before, reference);
      expect(changed, greaterThan(0));
      // Form XObjects and annotation appearances can round edge pixels differently.
      expect(_changed(reference, printed), lessThan(changed * 0.08));
      if (entry.key == 'highlight') {
        var textPixels = 0;
        for (var y = 698; y <= 713; y++) {
          for (var x = 72; x < 200; x++) {
            final pixel = ((_height - y) * _width + x) * 4;
            if (before[pixel + 2] < 16) {
              textPixels++;
              expect(printed[pixel + 2], lessThan(32));
            }
          }
        }
        expect(textPixels, greaterThan(0));
      }
      expect(backend.annotations(3, 0), isEmpty);
      expect(backend.annotations(2, 0).single.id, entry.value.id);
    });
  }

  test(
    'both modes keep page geometry, including rotated and cropped pages',
    () {
      open(1, source('annotations'));
      for (final annotations in [true, false]) {
        final result = printCopy(annotations: annotations);
        expect(
          result,
          isA<Saved>(),
          reason: result is SaveFailed ? result.detail : null,
        );
        open(2, output);
        expect(backend.pageCount(2), backend.pageCount(1));
        for (var i = 0; i < backend.pageCount(1); i++) {
          final original = backend.pageDetails(1, i);
          final printed = backend.pageDetails(2, i);
          expect(printed.cropBox, original.cropBox);
          expect(printed.rotation, original.rotation);
          expect(backend.annotations(2, i), isEmpty);
        }
        if (!annotations) {
          expect(
            _changed(
              _pixels(pdf, backend.renderInstance(1), annotations: false),
              _pixels(pdf, backend.renderInstance(2), annotations: true),
            ),
            0,
          );
        }
        backend.close(2);
      }
    },
  );

  test('both modes keep form values and omit hidden, no-view and popup annotations', () {
    expect(
      backend.open(1, MemorySource(_formFixture()), null),
      isA<DocumentOpened>(),
    );
    for (final annotations in [true, false]) {
      final result = printCopy(annotations: annotations);
      expect(
        result,
        isA<Saved>(),
        reason: result is SaveFailed ? result.detail : null,
      );
      open(2, output);
      expect(backend.annotations(2, 0), isEmpty);
      expect(backend.pageText(2, 0).text, contains('Filled value'));
      final pixels = _pixels(
        pdf,
        backend.renderInstance(2),
        annotations: false,
      );
      // All ink is above the hidden, no-view and popup rectangles.
      expect(
        pixels.sublist((_height - 580) * _width * 4).every((v) => v == 255),
        isTrue,
      );
      backend.close(2);
    }
  });

  test(
    'printing unsaved changes leaves the pending outline for the next save',
    () async {
      final engine = await PdfiumEngine.spawn();
      addTearDown(engine.dispose);
      final doc = (await engine.open(
        FileSource(source('navigation')),
      ) as DocumentOpened).handle;
      final markup = cases['highlight']!;
      await engine.addAnnotations(doc, [markup]);
      await engine.setOutline(doc, const [OutlineEntry(title: 'Pending')]);

      expect(
        await engine.writePrintCopy(doc, output, annotations: true),
        isA<Saved>(),
      );
      final printed =
          (await engine.open(FileSource(output)) as DocumentOpened).handle;
      expect((await engine.outline(printed)).single.title, 'Pending');
      expect(await engine.annotations(printed, 0), isEmpty);

      final saved = '${dir.path}/editable.pdf';
      expect(
        (await engine.save(doc, saved) as Saved).outline,
        OutlineSave.written,
      );
      final editable =
          (await engine.open(FileSource(saved)) as DocumentOpened).handle;
      expect((await engine.annotations(editable, 0)).single.id, markup.id);
    },
  );

  test('a failed replacement leaves no print file or staging file', () {
    open(1, source('navigation'));
    Directory(output).createSync();
    expect(printCopy(), isA<SaveFailed>());
    expect(dir.listSync().map((entry) => entry.path), [output]);
  });

  test('the print copy of an encrypted document opens without a password, '
      'and a save stays encrypted', () {
    open(1, source('encrypted'), password: 'study');
    final text = backend.pageText(1, 0).text;
    expect(text, isNotEmpty);
    expect(printCopy(), isA<Saved>());
    open(2, output);
    expect(backend.pageText(2, 0).text, text);

    final saved = '${dir.path}/editable.pdf';
    expect(backend.save(1, saved), isA<Saved>());
    expect(backend.open(3, FileSource(saved), null), isA<PasswordRequired>());
  });
}
