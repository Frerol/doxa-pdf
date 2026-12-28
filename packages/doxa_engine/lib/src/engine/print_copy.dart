// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:ffi';

import 'package:pdfium_ffi/pdfium_ffi.dart';

import '../api/types.dart';
import 'backend.dart';
import 'document_saver.dart';

final class FailedPrintCopy implements PrintCopy {
  FailedPrintCopy(String detail)
    : _result = SaveFailed(SaveFailure.writeFailed, detail);

  final SaveFailed _result;

  @override
  SaveResult step() => _result;

  @override
  void close() {}
}

final class PdfiumPrintCopy implements PrintCopy {
  PdfiumPrintCopy(
    this._pdf,
    this._saver,
    this._doc,
    this._path,
    this._annotations,
    this._releaseBuffer,
  ) : _pages = _pdf.FPDF_GetPageCount(_doc);

  final PdfiumBindings _pdf;
  final DocumentSaver _saver;
  final Pointer<fpdf_document_t__> _doc;
  final String _path;
  final bool _annotations;
  final void Function() _releaseBuffer;
  final int _pages;
  int _nextPage = 0;

  @override
  SaveResult? step() {
    if (_nextPage == _pages) {
      return _saver.save(
        _doc,
        path: _path,
        password: null,
        changedPages: const [],
        // Android's print dialog cannot open an encrypted file.
        removeSecurity: true,
      );
    }
    final index = _nextPage++;
    final page = _pdf.FPDF_LoadPage(_doc, index);
    if (page == nullptr) return _failed(index);
    try {
      return _flatten(page) ? null : _failed(index);
    } finally {
      _pdf.FPDF_ClosePage(page);
    }
  }

  bool _flatten(Pointer<fpdf_page_t__> page) {
    var needsAppearance = false;
    for (var i = _pdf.FPDFPage_GetAnnotCount(page) - 1; i >= 0; i--) {
      final annot = _pdf.FPDFPage_GetAnnot(page, i);
      if (annot == nullptr) {
        if (_pdf.FPDFPage_RemoveAnnot(page, i) == 0) return false;
        continue;
      }
      final bool remove;
      try {
        final subtype = _pdf.FPDFAnnot_GetSubtype(annot);
        final flags = _pdf.FPDFAnnot_GetFlags(annot);
        remove =
            (!_annotations && subtype != FPDF_ANNOT_WIDGET) ||
            subtype == FPDF_ANNOT_POPUP ||
            flags & (FPDF_ANNOT_FLAG_HIDDEN | FPDF_ANNOT_FLAG_NOVIEW) != 0;
        if (!remove) {
          // FLAT_PRINT skips annotations without the Print flag.
          if (_pdf.FPDFAnnot_SetFlags(annot, flags | FPDF_ANNOT_FLAG_PRINT) ==
              0) {
            return false;
          }
          needsAppearance |=
              subtype != FPDF_ANNOT_LINK &&
              _pdf.FPDFAnnot_GetAP(
                    annot,
                    FPDF_ANNOT_APPEARANCEMODE_NORMAL,
                    nullptr,
                    0,
                  ) <=
                  2;
        }
      } finally {
        _pdf.FPDFPage_CloseAnnot(annot);
      }
      if (remove && _pdf.FPDFPage_RemoveAnnot(page, i) == 0) return false;
    }
    if (needsAppearance) {
      // Rendering initializes missing appearances, including AP-less markup
      // (ADR-0008). This bitmap is discarded; the PDF keeps vector content.
      final bitmap = _pdf.FPDFBitmap_Create(1, 1, 0);
      if (bitmap == nullptr) return false;
      try {
        _pdf.FPDF_RenderPageBitmap(bitmap, page, 0, 0, 1, 1, 0, FPDF_ANNOT);
      } finally {
        _pdf.FPDFBitmap_Destroy(bitmap);
      }
    }
    return _pdf.FPDFPage_Flatten(page, FLAT_PRINT) != FLATTEN_FAIL &&
        _pdf.FPDFPage_GetAnnotCount(page) == 0;
  }

  SaveFailed _failed(int index) => SaveFailed(
    SaveFailure.writeFailed,
    'Could not flatten page ${index + 1}',
  );

  @override
  void close() {
    _pdf.FPDF_CloseDocument(_doc);
    _releaseBuffer();
  }
}
