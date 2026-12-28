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
      removed = switch (edit) {
        DeletePagesEdit(:final count) => count,
        RemoveOriginalPagesEdit(:final indexes) => indexes.length,
        _ => 0,
      },
      added = edit is InsertPagesEdit ? edit.pages.length : 0,
      original = edit is RemoveOriginalPagesEdit
          ? _originalRemoval(edit, count)
          : null {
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

  final RemoveOriginalPages? original;

  int? move(int page) => original != null
      ? original!.shiftPage(page)
      : page < index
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
    clearDestination: entry.clearDestination,
    open: entry.open,
    children: entry.children.map(outlineEntry).toList(),
  );
}

RemoveOriginalPages _originalRemoval(RemoveOriginalPagesEdit edit, int count) {
  if (edit.copyPath.isEmpty) {
    throw const PdfEngineException(
      EngineErrorKind.documentError,
      'Missing undo copy path',
    );
  }
  final indexes = edit.indexes;
  if (indexes.isEmpty ||
      indexes.first < 0 ||
      indexes.last >= count ||
      indexes.length == count) {
    throw const PdfEngineException(
      EngineErrorKind.invalidPage,
      'Invalid pages to remove',
    );
  }
  return RemoveOriginalPages(indexes: indexes, copyId: edit.copyPath);
}

void validatePageRotations(Map<int, int> rotations, int pageCount) {
  if (rotations.keys.any((index) => index < 0 || index >= pageCount)) {
    throw const PdfEngineException(
      EngineErrorKind.invalidPage,
      'Invalid page range',
    );
  }
  if (rotations.values.any(
    (degrees) => degrees < 0 || degrees > 270 || degrees % 90 != 0,
  )) {
    throw const PdfEngineException(
      EngineErrorKind.unsupportedEdit,
      'Page rotation must be 0, 90, 180 or 270 degrees',
    );
  }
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
    case RemoveOriginalPagesEdit(:final indexes):
      for (final index in indexes.reversed) {
        pdf.FPDFPage_Delete(doc, index);
      }
    case RotatePagesEdit():
      throw StateError('Rotation updates both live instances');
    case RestoreOriginalPagesEdit():
      throw StateError('Restoration replaces both instances');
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

/// Resolves the editable fields against the tree in the editing instance.
List<OutlineNode> resolveOutline(
  List<OutlineNode> source,
  List<OutlineEntry> entries,
) => _resolveEntries(
  source,
  entries,
  (entry, node, children) => OutlineNode(
    title: entry.title ?? node?.title ?? '',
    target: switch (entry.destination) {
      final destination? => GoToTarget(destination),
      null when entry.clearDestination => null,
      null => node?.target,
    },
    children: children,
  ),
);

List<T> _resolveEntries<T>(
  List<OutlineNode> source,
  List<OutlineEntry> entries,
  T Function(OutlineEntry entry, OutlineNode? source, List<T> children) build,
) {
  OutlineNode? at(List<int>? path) {
    if (path == null) return null;
    var siblings = source;
    OutlineNode? result;
    for (final index in path) {
      if (index < 0 || index >= siblings.length) return null;
      result = siblings[index];
      siblings = result.children;
    }
    return result;
  }

  return [
    for (final entry in entries)
      build(
        entry,
        at(entry.source),
        _resolveEntries(source, entry.children, build),
      ),
  ];
}

List<OutlineEntry> _outlineSources(
  List<OutlineNode> nodes, [
  List<int> parent = const [],
]) => [
  for (final (index, node) in nodes.indexed)
    OutlineEntry(
      source: [...parent, index],
      children: _outlineSources(node.children, [...parent, index]),
    ),
];

/// Applies ADR-0026 while retaining the paths the writer uses to copy
/// existing dictionaries, including actions on entries without page targets.
List<OutlineEntry> removeOutlinePages(
  List<OutlineNode> source,
  List<OutlineEntry>? pending,
  int count,
  PageSplice splice,
) {
  final originals = <String, (OutlineEntry, PdfDestination?)>{};
  final items = _resolveEntries(source, pending ?? _outlineSources(source), (
    OutlineEntry entry,
    OutlineNode? node,
    List<OutlineItem> children,
  ) {
    final sourceTarget = node?.target;
    final destination =
        entry.destination ??
        (!entry.clearDestination && sourceTarget is GoToTarget
            ? sourceTarget.destination
            : null);
    final id = '${originals.length}';
    originals[id] = (entry, destination);
    return OutlineItem(
      id: id,
      title: entry.title ?? node?.title ?? '',
      target: destination == null
          ? null
          : (page: destination.pageIndex, x: destination.x, y: destination.y),
      open: entry.open,
      children: children,
    );
  });

  OutlineEntry toEntry(OutlineItem item) {
    final (entry, destination) = originals[item.id]!;
    final target = item.target;
    final moved = destination == null ? null : splice.destination(destination);
    return OutlineEntry(
      source: entry.source,
      title: entry.title,
      open: entry.open,
      clearDestination:
          entry.clearDestination || (target == null && destination != null),
      destination: switch (target) {
        null => null,
        (page: final page, :final x, :final y)
            when moved != null &&
                page == moved.pageIndex &&
                x == moved.x &&
                y == moved.y =>
          entry.destination == null ? null : moved,
        (page: final page, :final x, :final y) => PdfDestination(
          page,
          x: x,
          y: y,
        ),
      },
      children: item.children.map(toEntry).toList(),
    );
  }

  return outlineAfterPageRemoval(
    items,
    count,
    splice.move,
  ).map(toEntry).toList();
}
