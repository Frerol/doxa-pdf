// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:ffi';

import 'package:doxa_core/doxa_core.dart';
import 'package:pdfium_ffi/pdfium_ffi.dart';

import '../api/types.dart';
import 'protocol.dart';

/// Describes the index change for state that lives outside PDFium.
final class PageSplice {
  PageSplice(PageEdit edit, int count)
    : index = edit.index,
      removed = edit is DeletePagesEdit ? edit.count : 0,
      added = edit is InsertPagesEdit ? edit.pages.length : 0 {
    if (index < 0 ||
        index > count ||
        removed < 0 ||
        removed > count - index ||
        (removed > 0 && removed == count)) {
      throw const PdfEngineException(
        EngineErrorKind.invalidPage,
        'Invalid page range',
      );
    }
  }

  final int index, removed, added;

  int? move(int page) => page < index
      ? page
      : page < index + removed
      ? null
      : page + added - removed;

  PdfDestination? destination(PdfDestination destination) {
    final page = move(destination.pageIndex);
    return page == null
        ? null
        : PdfDestination(
            page,
            x: destination.x,
            y: destination.y,
            zoom: destination.zoom,
          );
  }

  OutlineEntry outlineEntry(OutlineEntry entry) => OutlineEntry(
    source: entry.source,
    title: entry.title,
    destination: entry.destination == null
        ? null
        : destination(entry.destination!),
    open: entry.open,
    children: entry.children.map(outlineEntry).toList(),
  );
}

void applyPageEdit(
  PdfiumBindings pdf,
  Pointer<fpdf_document_t__> doc,
  PageEdit edit,
) {
  switch (edit) {
    case InsertPagesEdit(:final index, :final pages):
      for (final (i, note) in pages.indexed) {
        final page = pdf.FPDFPage_New(doc, index + i, note.width, note.height);
        if (page == nullptr) _failed();
        try {
          pdf.FPDFPage_SetRotation(page, 0);
          _pattern(pdf, page, note);
          _check(pdf.FPDFPage_GenerateContent(page));
        } finally {
          pdf.FPDF_ClosePage(page);
        }
      }
    case DeletePagesEdit(:final index, :final count):
      for (var i = count - 1; i >= 0; i--) {
        pdf.FPDFPage_Delete(doc, index + i);
      }
  }
}

void _pattern(PdfiumBindings pdf, Pointer<fpdf_page_t__> page, NotePage note) {
  final (:lines, :dots) = notePagePattern(note);
  if (lines.isEmpty && dots.isEmpty) return;
  final start = lines.isNotEmpty ? lines.first.$1 : dots.first;
  const radius = notePageDotDiameter / 2;
  final path = pdf.FPDFPageObj_CreateNewPath(
    start.x + (dots.isEmpty ? 0 : radius),
    start.y,
  );
  if (path == nullptr) _failed();
  const red = notePageColour >> 16;
  const green = notePageColour >> 8 & 255;
  const blue = notePageColour & 255;
  var transferred = false;
  try {
    if (dots.isEmpty) {
      _check(pdf.FPDFPageObj_SetStrokeColor(path, red, green, blue, 255));
      _check(pdf.FPDFPageObj_SetStrokeWidth(path, notePageLineWidth));
      _check(pdf.FPDFPath_SetDrawMode(path, FPDF_FILLMODE_NONE, 1));
      for (final (i, (from, to)) in lines.indexed) {
        if (i != 0) _check(pdf.FPDFPath_MoveTo(path, from.x, from.y));
        _check(pdf.FPDFPath_LineTo(path, to.x, to.y));
      }
    } else {
      _check(pdf.FPDFPageObj_SetFillColor(path, red, green, blue, 255));
      _check(pdf.FPDFPath_SetDrawMode(path, FPDF_FILLMODE_WINDING, 0));
      // Four cubic arcs make a filled circle in both PDFium and Poppler.
      const k = radius * 0.5522847498;
      for (final (i, dot) in dots.indexed) {
        final PdfPoint(:x, :y) = dot;
        if (i != 0) _check(pdf.FPDFPath_MoveTo(path, x + radius, y));
        _check(
          pdf.FPDFPath_BezierTo(
            path,
            x + radius,
            y + k,
            x + k,
            y + radius,
            x,
            y + radius,
          ),
        );
        _check(
          pdf.FPDFPath_BezierTo(
            path,
            x - k,
            y + radius,
            x - radius,
            y + k,
            x - radius,
            y,
          ),
        );
        _check(
          pdf.FPDFPath_BezierTo(
            path,
            x - radius,
            y - k,
            x - k,
            y - radius,
            x,
            y - radius,
          ),
        );
        _check(
          pdf.FPDFPath_BezierTo(
            path,
            x + k,
            y - radius,
            x + radius,
            y - k,
            x + radius,
            y,
          ),
        );
        _check(pdf.FPDFPath_Close(path));
      }
    }
    // PDFium takes ownership even if insertion fails.
    transferred = true;
    _check(pdf.FPDFPage_InsertObject(page, path));
  } finally {
    if (!transferred) pdf.FPDFPageObj_Destroy(path);
  }
}

void _check(int ok) {
  if (ok == 0) _failed();
}

Never _failed() => throw const PdfEngineException(
  EngineErrorKind.documentError,
  'Could not write a note page',
);
