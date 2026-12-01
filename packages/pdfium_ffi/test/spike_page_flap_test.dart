// SPDX-License-Identifier: GPL-3.0-or-later

// Spike for the "flap" idea of #228 (maintainer, 2026-12-01): give an
// existing page more room to write by growing its MediaBox and CropBox.
// Throwaway: kept on a spike branch, never merged.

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

  test('spike: a 200 pt flap on the right of page 1, kept after a save', () {
    final corpus = '${Directory.current.path}/../../test_corpus';
    final bytes = File('$corpus/navigation.pdf').readAsBytesSync();
    final buffer = malloc<Uint8>(bytes.length);
    buffer.asTypedList(bytes.length).setAll(0, bytes);
    final doc = pdfium.FPDF_LoadMemDocument64(
      buffer.cast(),
      bytes.length,
      nullptr,
    );
    final page = pdfium.FPDF_LoadPage(doc, 0);
    final l = calloc<Float>(), b = calloc<Float>();
    final r = calloc<Float>(), t = calloc<Float>();
    pdfium.FPDFPage_GetMediaBox(page, l, b, r, t);
    final box = (l.value, b.value, r.value, t.value);
    pdfium.FPDFPage_SetMediaBox(page, box.$1, box.$2, box.$3 + 200, box.$4);
    pdfium.FPDFPage_SetCropBox(page, box.$1, box.$2, box.$3 + 200, box.$4);
    for (final p in [l, b, r, t]) {
      calloc.free(p);
    }
    pdfium.FPDF_ClosePage(page);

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
    final dir = Directory('/tmp/claude-0/spike-flap')
      ..createSync(recursive: true);
    File('${dir.path}/flap.pdf').writeAsBytesSync(saved);
    // ignore: avoid_print
    print('box was $box, ${saved.length - bytes.length} B more');
  });
}
