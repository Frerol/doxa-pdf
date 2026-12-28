// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_engine/src/engine/pdfium_backend.dart';
import 'package:doxa_engine/src/engine/protocol.dart';
import 'package:doxa_engine/src/engine/text_box_appearance.dart';
import 'package:ffi/ffi.dart';
import 'package:pdfium_ffi/pdfium_ffi.dart';
import 'package:pdfium_ffi/testing.dart';
import 'package:test/test.dart';

const _family = 'Manrope';
const _size = 200;

Uint8List _pixels(
  PdfiumBindings pdf,
  Pointer<fpdf_page_t__> page, {
  int flags = 0,
  int zoom = 1,
}) {
  final side = _size * zoom;
  final bitmap = pdf.FPDFBitmap_Create(side, side, 0);
  try {
    pdf.FPDFBitmap_FillRect(bitmap, 0, 0, side, side, 0xFFFFFFFF);
    pdf.FPDF_RenderPageBitmap(bitmap, page, 0, 0, side, side, 0, flags);
    return Uint8List.fromList(
      pdf.FPDFBitmap_GetBuffer(bitmap)
          .cast<Uint8>()
          .asTypedList(side * side * 4),
    );
  } finally {
    pdf.FPDFBitmap_Destroy(bitmap);
  }
}

void main() {
  late PdfiumBindings pdf;
  late PdfiumBackend backend;
  late Uint8List font;
  late Directory temp;

  setUp(() {
    pdf = openPdfium();
    backend = PdfiumBackend(pdf);
    font = File('../../app/assets/fonts/Manrope-Regular.ttf').readAsBytesSync();
    temp = Directory.systemTemp.createTempSync('doxa-text-box-');
  });
  tearDown(() {
    backend.dispose();
    temp.deleteSync(recursive: true);
  });

  TextBoxAnnotation box(String text, {int rotation = 0}) => TextBoxAnnotation(
    id: DoxaMarker.newId(),
    pageIndex: 0,
    rect: const PdfRect(30, 30, 170, 170),
    text: text,
    fontFamily: _family,
    fontSize: 24,
    rotation: rotation,
    color: 0x332211,
    modified: DateTime.utc(2026, 12, 27),
  );

  test(
    'FR-NOTE-003 round trip, external text edits, and compact saves after undo',
    () {
      backend.addFont(_family, font);
      final original = buildMinimalPdf();
      backend.open(1, MemorySource(original), null);
      final text = String.fromCharCodes(
        List.filled(12, 'Olá (“ação”) 😀 vasos.').join().runes.take(240),
      );
      final initial = box(text)
          .copyWith(boxWidth: 150, backgroundColor: 0xFFFFFF, opacity: 0.62);
      backend.edit(1, AddAnnotationsEdit([initial]));
      final saved = backend.annotations(1, 0).single as TextBoxAnnotation;
      expect(saved.sameAppearance(initial), isTrue);
      final path = '${temp.path}/text.pdf';
      expect(backend.save(1, path), isA<Saved>());
      final bytes = File(path).readAsBytesSync();
      expect(bytes.length - original.length, lessThan(15000));
      backend.open(2, FileSource(path), null);
      expect(backend.annotations(2, 0).single, saved);

      void saveWithCount(int count) {
        expect(backend.save(2, path), isA<Saved>());
        final text = latin1.decode(File(path).readAsBytesSync());
        expect(
          RegExp(r'/Subtype\s*/FreeText\b').allMatches(text),
          hasLength(count),
        );
        expect(
          RegExp(r'/Subtype\s*/Form\b').allMatches(text),
          hasLength(count),
        );
      }

      final changed = backend.edit(
        2,
        UpdateAnnotationEdit(saved.copyWith(text: '(Revised)')),
      );
      expect((changed! as TextBoxAnnotation).text, '(Revised)');
      saveWithCount(1);
      backend.edit(2, UpdateAnnotationEdit(saved));
      saveWithCount(1);
      backend.edit(2, DeleteAnnotationsEdit(0, [saved.id]));
      saveWithCount(0);
      backend.edit(2, AddAnnotationsEdit([saved]));
      saveWithCount(1);
      expect(backend.annotations(2, 0).single, saved);

      final page = pdf.FPDF_LoadPage(backend.editInstance(2), 0);
      final annot = pdf.FPDFPage_GetAnnot(page, 0);
      using((arena) {
        expect(
          pdf.FPDFAnnot_SetStringValue(
            annot,
            'Contents'.toNativeUtf8(allocator: arena).cast(),
            'Changed elsewhere'.toNativeUtf16(allocator: arena).cast(),
          ),
          1,
        );
      });
      pdf.FPDFPage_CloseAnnot(annot);
      pdf.FPDF_ClosePage(page);
      expect(
        (backend.annotations(2, 0).single as TextBoxAnnotation).text,
        'Changed elsewhere',
      );
    },
  );

  test('FR-NOTE-007 the engine replaces fonts across documents', () async {
    backend.dispose();
    final engine = await PdfiumEngine.spawn();
    addTearDown(engine.dispose);
    final first = (await engine.open(
      MemorySource(buildMinimalPdf()),
    ) as DocumentOpened).handle;
    final second = (await engine.open(
      MemorySource(buildMinimalPdf()),
    ) as DocumentOpened).handle;
    final annotation = box('iiiiiiii');
    await engine.addFont(_family, font);
    await engine.addAnnotations(first, [annotation]);
    final proportional = (await engine.annotations(first, 0)).single;
    await engine.addFont(
      _family,
      File('../../app/assets/fonts/JetBrainsMonoNL-Regular.ttf')
          .readAsBytesSync(),
    );
    await engine.addAnnotations(second, [annotation]);
    final mono = (await engine.annotations(second, 0)).single;
    expect(mono.rect.width, greaterThan(proportional.rect.width));
    expect((await engine.annotations(first, 0)).single, proportional);
  });

  // PDFium fills in operands that are missing; other readers skip the
  // operator, and the background with it.
  test('FR-NOTE-003 every operator of the appearance has its operands', () {
    final fonts = TextBoxFonts(pdf)..add(_family, font);
    addTearDown(fonts.close);
    final stream = fonts
        .build(box('Olá 😀\nave').copyWith(backgroundColor: 0xFFF19B))
        .stream;
    const operands = {
      'gs': 1, 'cm': 6, 'rg': 3, 're': 4, 'm': 2, 'l': 2, 'c': 6, //
      'f': 0, 'h': 0, 'q': 0, 'Q': 0,
    };
    var given = 0;
    final used = <String>{};
    for (final token in stream.trim().split(RegExp(r'\s+'))) {
      if (token.startsWith('/') || double.tryParse(token) != null) {
        given++;
        continue;
      }
      expect(given, operands[token], reason: 'operands of $token');
      used.add(token);
      given = 0;
    }
    expect(used, contains('re'));
  });

  for (final rotation in [0, 1]) {
    test('FR-NOTE-003 outlines match page text at rotation $rotation', () {
      backend.addFont(_family, font);
      final empty = pdf.FPDF_CreateNewDocument();
      final blank = pdf.FPDFPage_New(
        empty,
        0,
        _size.toDouble(),
        _size.toDouble(),
      );
      pdf.FPDFPage_SetRotation(blank, rotation);
      pdf.FPDF_ClosePage(blank);
      final input = backend.saver.snapshot(empty)!;
      pdf.FPDF_CloseDocument(empty);
      backend.open(1, MemorySource(input), null);
      final annotation = box(
        'Olá (ave)',
        rotation: rotation,
      ).copyWith(color: 0);
      backend.edit(1, AddAnnotationsEdit([annotation]));
      final path = '${temp.path}/pixels.pdf';
      expect(backend.save(1, path), isA<Saved>());
      backend.open(2, FileSource(path), null);
      final pdfPage = pdf.FPDF_LoadPage(backend.renderInstance(2), 0);
      final actual = _pixels(pdf, pdfPage, flags: FPDF_ANNOT, zoom: 4);
      pdf.FPDF_ClosePage(pdfPage);

      final reference = pdf.FPDF_CreateNewDocument();
      final page = pdf.FPDFPage_New(
        reference,
        0,
        _size.toDouble(),
        _size.toDouble(),
      );
      pdf.FPDFPage_SetRotation(page, rotation);
      final layout = layoutTextBox(
        annotation.text,
        fontSize: annotation.fontSize,
        fonts: [FontMetrics.parse(font)],
      );
      using((arena) {
        final raw = arena<Uint8>(font.length);
        raw.asTypedList(font.length).setAll(0, font);
        final face = pdf.FPDFText_LoadFont(
          reference,
          raw,
          font.length,
          FPDF_FONT_TRUETYPE,
          1,
        );
        final code = arena<Uint32>();
        final line = layout.lines.single;
        for (final glyph in line.runs.single.glyphs) {
          final object = pdf.FPDFPageObj_CreateTextObj(
            reference,
            face,
            annotation.fontSize,
          );
          code.value = glyph.glyph;
          expect(pdf.FPDFText_SetCharcodes(object, code, 1), 1);
          if (rotation == 0) {
            pdf.FPDFPageObj_Transform(
              object,
              1,
              0,
              0,
              1,
              30 + glyph.x,
              170 - line.baseline,
            );
          } else {
            pdf.FPDFPageObj_Transform(
              object,
              0,
              1,
              -1,
              0,
              30 + line.baseline,
              30 + glyph.x,
            );
          }
          expect(pdf.FPDFPage_InsertObject(page, object), 1);
        }
        pdf.FPDFFont_Close(face);
      });
      final expected = _pixels(pdf, page, zoom: 4);
      pdf.FPDF_ClosePage(page);
      pdf.FPDF_CloseDocument(reference);
      var ink = 0;
      var error = 0;
      for (var i = 0; i < actual.length; i += 4) {
        ink += 255 - expected[i];
        error += (actual[i] - expected[i]).abs();
      }
      expect(ink, greaterThan(0));
      expect(error / ink, lessThan(0.12));
    });
  }

  test('FR-NOTE-007 a missing font preserves the appearance on move', () {
    final source = pdf.FPDF_CreateNewDocument();
    final blank = pdf.FPDFPage_New(
      source,
      0,
      _size.toDouble(),
      _size.toDouble(),
    );
    final foreign = pdf.FPDFPage_CreateAnnot(blank, FPDF_ANNOT_FREETEXT);
    using((arena) {
      expect(
        pdf.FPDFAnnot_SetStringValue(
          foreign,
          'ForeignKey'.toNativeUtf8(allocator: arena).cast(),
          'Keep this value'.toNativeUtf16(allocator: arena).cast(),
        ),
        1,
      );
    });
    pdf.FPDFPage_CloseAnnot(foreign);
    pdf.FPDF_ClosePage(blank);
    final input = backend.saver.snapshot(source)!;
    pdf.FPDF_CloseDocument(source);
    backend.open(1, MemorySource(input), null);
    backend.addFont(_family, font);
    final annotation = box('Move')
        .copyWith(color: 0, backgroundColor: 0xFF0000, opacity: 0.5);
    backend.edit(1, AddAnnotationsEdit([annotation]));
    final path = '${temp.path}/before.pdf';
    expect(backend.save(1, path), isA<Saved>());
    Uint8List renderSaved(int id, String file) {
      backend.open(id, FileSource(file), null);
      final page = pdf.FPDF_LoadPage(backend.renderInstance(id), 0);
      try {
        return _pixels(pdf, page, flags: FPDF_ANNOT);
      } finally {
        pdf.FPDF_ClosePage(page);
      }
    }

    final before = renderSaved(2, path);
    const corner = ((_size - 168) * _size + 31) * 4;
    expect(before.sublist(corner, corner + 3), [
      closeTo(127, 2),
      closeTo(127, 2),
      255,
    ]);

    backend.dispose();
    backend = PdfiumBackend(pdf);
    backend.open(1, FileSource(path), null);
    final annotations = backend.annotations(1, 0);
    expect(annotations.first, isA<OtherAnnotation>());
    final saved = annotations.last as TextBoxAnnotation;
    expect(
      () => backend.edit(1, UpdateAnnotationEdit(saved.copyWith(text: 'New'))),
      throwsA(
        isA<PdfEngineException>().having(
          (e) => e.kind,
          'kind',
          EngineErrorKind.unsupportedEdit,
        ),
      ),
    );
    expect(backend.annotations(1, 0).last, saved);

    final r = saved.rect;
    backend.edit(
      1,
      UpdateAnnotationEdit(
        saved.copyWith(
          rect: PdfRect(r.left + 20, r.bottom - 15, r.right + 20, r.top - 15),
        ),
      ),
    );
    final moved = '${temp.path}/moved.pdf';
    expect(backend.save(1, moved), isA<Saved>());
    final after = renderSaved(2, moved);
    for (var y = 0; y < _size; y++) {
      for (var x = 0; x < _size; x++) {
        final expected = x >= 20 && y >= 15
            ? before[((y - 15) * _size + x - 20) * 4]
            : 255;
        final actual = after[(y * _size + x) * 4];
        if (actual != expected) fail('Pixel changed at ($x, $y)');
      }
    }
    expect(
      latin1.decode(File(moved).readAsBytesSync()),
      contains('/ForeignKey(Keep this value)'),
    );
  });

  test('FR-NOTE-007 a box without its font survives a change to another '
      'annotation, and the undo of its deletion', () {
    backend.addFont(_family, font);
    backend.open(1, MemorySource(buildMinimalPdf()), null);
    final below = box('Below');
    final kept = box('Kept', rotation: 3).copyWith(backgroundColor: 0xFFFF00);
    backend.edit(1, AddAnnotationsEdit([below, kept]));
    final before = '${temp.path}/before.pdf';
    expect(backend.save(1, before), isA<Saved>());

    backend.dispose();
    backend = PdfiumBackend(pdf)
      ..addFont(
        'Other',
        File('../../app/assets/fonts/NotoSerif-Regular.ttf').readAsBytesSync(),
      );
    backend.open(1, FileSource(before), null);
    var saved = backend.annotations(1, 0).last as TextBoxAnnotation;
    backend.edit(
      1,
      UpdateAnnotationEdit(
        (backend.annotations(1, 0).first as TextBoxAnnotation).copyWith(
          text: ' ',
          fontFamily: 'Other',
        ),
      ),
    );
    expect(backend.annotations(1, 0).last, saved);

    // Moved away and back, deleted, added again.
    final home = saved.rect;
    for (final dx in [15.0, -15.0]) {
      final rect = PdfRect(
        saved.rect.left + dx,
        saved.rect.bottom,
        saved.rect.right + dx,
        saved.rect.top,
      );
      saved =
          backend.edit(1, UpdateAnnotationEdit(saved.copyWith(rect: rect)))!
              as TextBoxAnnotation;
      backend.edit(1, DeleteAnnotationsEdit(0, [saved.id]));
      backend.edit(1, AddAnnotationsEdit([saved]));
    }
    expect(saved.rect, home);
    final after = '${temp.path}/after.pdf';
    expect(backend.save(1, after), isA<Saved>());

    // Only the letters of "Kept" are left to compare.
    Uint8List shown(int id, String file, {bool withoutFirst = false}) {
      backend.open(id, FileSource(file), null);
      final page = pdf.FPDF_LoadPage(backend.renderInstance(id), 0);
      if (withoutFirst) pdf.FPDFPage_RemoveAnnot(page, 0);
      try {
        return _pixels(pdf, page, flags: FPDF_ANNOT);
      } finally {
        pdf.FPDF_ClosePage(page);
      }
    }

    final wanted = shown(2, before, withoutFirst: true);
    expect(wanted.any((v) => v < 128), isTrue);
    expect(shown(3, after), wanted);
  });

  test('FR-NOTE-007 a letter no font has shows an empty box, also in a font '
      'without one', () {
    const family = 'Noto Serif';
    backend.addFont(
      family,
      File('../../app/assets/fonts/NotoSerif-Regular.ttf').readAsBytesSync(),
    );
    backend.open(1, MemorySource(buildMinimalPdf()), null);
    backend.edit(
      1,
      AddAnnotationsEdit([
        box('😀').copyWith(fontFamily: family, fontSize: 100, color: 0),
      ]),
    );
    final path = '${temp.path}/missing.pdf';
    expect(backend.save(1, path), isA<Saved>());
    backend.open(2, FileSource(path), null);
    final page = pdf.FPDF_LoadPage(backend.renderInstance(2), 0);
    final empty = _pixels(pdf, page);
    final pixels = _pixels(pdf, page, flags: FPDF_ANNOT);
    pdf.FPDF_ClosePage(page);
    final drawn = <int>[
      for (var i = 0; i < pixels.length; i += 4)
        if (empty[i] - pixels[i] > 128) i ~/ 4,
    ];
    final columns = drawn.map((i) => i % _size).toList()..sort();
    final rows = drawn.map((i) => i ~/ _size).toList()..sort();
    expect(drawn, isNotEmpty);
    final middle =
        (rows.first + rows.last) ~/ 2 * _size +
        (columns.first + columns.last) ~/ 2;
    expect(drawn, isNot(contains(middle)));
  });
}
