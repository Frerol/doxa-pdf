// SPDX-License-Identifier: GPL-3.0-or-later

// Spike for #235 (FR-NOTE-005): can PDFium insert a ruled note page, sized
// like its neighbour, that other readers open? Throwaway: kept on a spike
// branch, never merged.

import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:pdfium_ffi/pdfium_ffi.dart';
import 'package:test/test.dart';

late PdfiumBindings pdfium;
void Function(List<int>)? _sink;

int _writeBlockImpl(
  Pointer<FPDF_FILEWRITE_> self,
  Pointer<Void> data,
  int size,
) {
  _sink!(Uint8List.fromList(data.cast<Uint8>().asTypedList(size)));
  return 1;
}

final _writeBlock =
    Pointer.fromFunction<
      Int Function(Pointer<FPDF_FILEWRITE_>, Pointer<Void>, UnsignedLong)
    >(_writeBlockImpl, 0);

void main() {
  setUpAll(() {
    pdfium = openPdfium();
    final config = calloc<FPDF_LIBRARY_CONFIG_>();
    config.ref.version = 2;
    pdfium.FPDF_InitLibraryWithConfig(config);
    calloc.free(config);
  });
  tearDownAll(() => pdfium.FPDF_DestroyLibrary());

  test(
    'spike #235: insert a ruled page after page 1, then save and reopen',
    () {
      final corpus = '${Directory.current.path}/../../test_corpus';
      final bytes = File('$corpus/navigation.pdf').readAsBytesSync();
      final buffer = malloc<Uint8>(bytes.length);
      buffer.asTypedList(bytes.length).setAll(0, bytes);
      final doc = pdfium.FPDF_LoadMemDocument64(
        buffer.cast(),
        bytes.length,
        nullptr,
      );
      final before = pdfium.FPDF_GetPageCount(doc);

      // The size of page 1 (index 0).
      final size = calloc<FS_SIZEF_>();
      pdfium.FPDF_GetPageSizeByIndexF(doc, 0, size);
      final width = size.ref.width, height = size.ref.height;
      calloc.free(size);

      final stopwatch = Stopwatch()..start();
      final page = pdfium.FPDFPage_New(doc, 1, width, height);
      expect(page, isNot(nullptr));
      // Ruled: a light blue line every 24 pt, with a 36 pt margin.
      for (var y = height - 72; y > 36; y -= 24) {
        final line = pdfium.FPDFPageObj_CreateNewPath(36, y);
        pdfium.FPDFPath_LineTo(line, width - 36, y);
        pdfium.FPDFPageObj_SetStrokeColor(line, 150, 190, 230, 255);
        pdfium.FPDFPageObj_SetStrokeWidth(line, 0.5);
        pdfium.FPDFPath_SetDrawMode(line, 0, 1);
        pdfium.FPDFPage_InsertObject(page, line);
      }
      expect(pdfium.FPDFPage_GenerateContent(page), isNot(0));
      pdfium.FPDF_ClosePage(page);
      stopwatch.stop();

      final out = BytesBuilder(copy: false);
      final writer = calloc<FPDF_FILEWRITE_>();
      writer.ref
        ..version = 1
        ..WriteBlock = _writeBlock;
      _sink = out.add;
      expect(pdfium.FPDF_SaveAsCopy(doc, writer, 0), isNot(0));
      _sink = null;
      calloc.free(writer);
      pdfium.FPDF_CloseDocument(doc);
      malloc.free(buffer);

      final saved = out.takeBytes();
      final dir = Directory('/tmp/claude-0/spike-235')
        ..createSync(recursive: true);
      File('${dir.path}/note-page.pdf').writeAsBytesSync(saved);

      final again = malloc<Uint8>(saved.length);
      again.asTypedList(saved.length).setAll(0, saved);
      final reopened = pdfium.FPDF_LoadMemDocument64(
        again.cast(),
        saved.length,
        nullptr,
      );
      final after = pdfium.FPDF_GetPageCount(reopened);
      final inserted = pdfium.FPDF_LoadPage(reopened, 1);
      final objects = pdfium.FPDFPage_CountObjects(inserted);
      pdfium.FPDF_ClosePage(inserted);
      pdfium.FPDF_CloseDocument(reopened);
      malloc.free(again);
      // ignore: avoid_print
      print(
        'pages $before -> $after, ${saved.length - bytes.length} B more, '
        'inserted page objects $objects, ${stopwatch.elapsedMicroseconds} us',
      );
      expect(after, before + 1);
      expect(objects, greaterThan(20));
    },
  );
}
