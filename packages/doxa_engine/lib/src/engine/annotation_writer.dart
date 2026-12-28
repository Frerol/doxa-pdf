// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:ffi';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_ink/doxa_ink.dart';
import 'package:ffi/ffi.dart';
import 'package:pdfium_ffi/pdfium_ffi.dart';

import '../api/types.dart';
import 'annotation_reader.dart';
import 'text_box_appearance.dart';

typedef _Annot = Pointer<fpdf_annotation_t__>;
typedef _Page = Pointer<fpdf_page_t__>;

/// Adds, changes and deletes annotations in an editing instance, as
/// ADR-0008 decides. Must only be used from the engine isolate, and never
/// on an instance that is rendered with `FPDF_ANNOT`.
///
/// - Text markup is written without `/AP`, and readers draw it, except
///   lines on turned text (ADR-0025) and area highlights (ADR-0024).
/// - Ink gets an appearance built from page objects, appended after every
///   other setter: `FPDFAnnot_SetBorder` deletes an existing appearance,
///   and `FPDFAnnot_SetColor` fails once one exists.
/// - Doxa's own annotations are rebuilt on every change. Another app's
///   annotation is patched key by key and never rebuilt, so its unknown
///   keys stay (FR-ANNO-002); a change that would need a rebuild is
///   refused with [EngineErrorKind.unsupportedEdit].
final class AnnotationWriter {
  AnnotationWriter(this._pdf, this._reader);

  final PdfiumBindings _pdf;
  final AnnotationReader _reader;
  late final _textBoxFonts = TextBoxFonts(_pdf);
  final _keptTextBoxes = KeptTextBoxes();

  void addFont(String family, Uint8List bytes) =>
      _textBoxFonts.add(family, bytes);

  void closeFonts() => _textBoxFonts.close();

  void _keepTextBox(_Annot annot, Annotation? annotation) {
    if (annotation is! TextBoxAnnotation) return;
    final appearance = _reader.textBoxAppearance(annot, annotation);
    if (appearance != null) _keptTextBoxes.keep(annotation, appearance);
  }

  /// Called with the document when an area highlight's appearance was
  /// written: a save must complete it ([areaAppearanceState], ADR-0024).
  void Function(Pointer<fpdf_document_t__> doc)? onAreaAppearance;

  /// The clock for `/M` and `/CreationDate` when an annotation has none.
  DateTime Function() now = DateTime.now;

  /// Adds Doxa's [annotations] to their pages.
  void add(Pointer<fpdf_document_t__> doc, List<Annotation> annotations) {
    for (final annotation in annotations) {
      if (!DoxaMarker.isDoxaId(annotation.id)) {
        throw PdfEngineException(
          EngineErrorKind.unsupportedEdit,
          'Doxa only creates annotations with its own ids: ${annotation.id}',
        );
      }
      _onPage(doc, annotation.pageIndex, (page) {
        if (_find(page, annotation.pageIndex, annotation.id) != null) {
          throw PdfEngineException(
            EngineErrorKind.unsupportedEdit,
            'Already on page ${annotation.pageIndex}: ${annotation.id}',
          );
        }
        _create(page, annotation, doc);
      });
    }
  }

  /// Changes the annotation with [annotation]'s id to match it, and
  /// returns it as the page now holds it. A foreign annotation without
  /// `/NM` gets one, so its id changes.
  Annotation update(
    Pointer<fpdf_document_t__> doc,
    Annotation annotation,
  ) => _onPage(doc, annotation.pageIndex, (page) {
    final pageIndex = annotation.pageIndex;
    final index = _find(page, pageIndex, annotation.id);
    if (index == null) {
      throw PdfEngineException(
        EngineErrorKind.unknownAnnotation,
        'Not on page $pageIndex: ${annotation.id}',
      );
    }
    final current = _readAt(page, pageIndex, index)!;
    if (current.byDoxa) {
      if (!annotation.byDoxa || annotation.runtimeType != current.runtimeType) {
        throw PdfEngineException(
          EngineErrorKind.unsupportedEdit,
          'A Doxa annotation keeps its kind: ${annotation.id}',
        );
      }
      if (current is TextBoxAnnotation &&
          annotation is TextBoxAnnotation &&
          current.sameAppearance(annotation)) {
        // PDFium maps the existing appearance's BBox onto the new rectangle.
        // Keeping the stream also keeps resources added by another reader.
        final annot = _pdf.FPDFPage_GetAnnot(page, index);
        try {
          final old = current.rect;
          final wanted = annotation.rect.normalized();
          _setRect(
            annot,
            PdfRect(
              wanted.left,
              wanted.bottom,
              wanted.left + old.width,
              wanted.bottom + old.height,
            ),
          );
          _check(
            _pdf.FPDFAnnot_SetFlags(annot, annotation.flags) != 0,
            'SetFlags',
          );
          _setString(annot, 'M', formatPdfDate(annotation.modified ?? now()));
        } finally {
          _pdf.FPDFPage_CloseAnnot(annot);
        }
        return _readAt(page, pageIndex, index)!;
      }
      // Doxa's own annotations hold nothing Doxa did not write, so a
      // rebuild loses nothing.
      final tail = _ownedFrom(page, pageIndex, index);
      _rebuild(page, tail.keys, [
        annotation,
        for (final MapEntry(:key, :value) in tail.entries)
          if (key != index) value,
      ], doc);
      final rebuilt = _find(page, pageIndex, annotation.id)!;
      return _readAt(page, pageIndex, rebuilt)!;
    }
    final annot = _pdf.FPDFPage_GetAnnot(page, index);
    try {
      _patchForeign(annot, current, annotation);
      final id = _reader.idOf(annot, pageIndex, index);
      return _reader.readOne(annot, pageIndex, index) ??
          (throw PdfEngineException(
            EngineErrorKind.documentError,
            'Cannot read back $id',
          ));
    } finally {
      _pdf.FPDFPage_CloseAnnot(annot);
    }
  });

  /// Rebuilds Doxa's annotations in [ids] order on the editing page.
  void reorder(
    Pointer<fpdf_document_t__> doc,
    int pageIndex,
    List<String> ids,
  ) => _onPage(doc, pageIndex, (page) {
    final owned = _ownedFrom(page, pageIndex, 0);
    final byId = {for (final a in owned.values) a.id: a};
    if (ids.length != owned.length ||
        ids.toSet().length != ids.length ||
        !ids.every(byId.containsKey)) {
      throw const PdfEngineException(
        EngineErrorKind.unsupportedEdit,
        'Expected every Doxa annotation id on the page exactly once',
      );
    }
    final current = owned.values.toList();
    if (ids.indexed.every((entry) => entry.$2 == current[entry.$1].id)) {
      return;
    }
    _rebuild(page, owned.keys, ids.map((id) => byId[id]!), doc);
  });

  Map<int, Annotation> _ownedFrom(_Page page, int pageIndex, int start) {
    final owned = <int, Annotation>{};
    final count = _pdf.FPDFPage_GetAnnotCount(page);
    for (var i = start; i < count; i++) {
      final annot = _pdf.FPDFPage_GetAnnot(page, i);
      if (annot == nullptr) continue;
      try {
        if (!_reader.isDoxa(annot)) continue;
        final value = _reader.readOne(annot, pageIndex, i);
        if (value == null) continue;
        _keepTextBox(annot, value);
        owned[i] = value;
      } finally {
        _pdf.FPDFPage_CloseAnnot(annot);
      }
    }
    return owned;
  }

  void _rebuild(
    _Page page,
    Iterable<int> originals,
    Iterable<Annotation> replacements,
    Pointer<fpdf_document_t__> doc,
  ) {
    final count = _pdf.FPDFPage_GetAnnotCount(page);
    try {
      for (final annotation in replacements) {
        _create(page, annotation, doc);
      }
    } catch (_) {
      final added = _pdf.FPDFPage_GetAnnotCount(page) - count;
      _remove(page, Iterable.generate(added, (i) => count + i));
      rethrow;
    }
    _remove(page, originals);
  }

  /// Deletes the annotations with [ids] from page [pageIndex], with the
  /// popups that belong to them. Nothing is deleted when an id is not on
  /// the page.
  void delete(
    Pointer<fpdf_document_t__> doc,
    int pageIndex,
    List<String> ids,
  ) => _onPage(doc, pageIndex, (page) {
    final indices = <int>{};
    for (final id in ids) {
      final index = _find(page, pageIndex, id);
      if (index == null) {
        throw PdfEngineException(
          EngineErrorKind.unknownAnnotation,
          'Not on page $pageIndex: $id',
        );
      }
      indices.add(index);
      final annot = _pdf.FPDFPage_GetAnnot(page, index);
      try {
        _keepTextBox(annot, _reader.readOne(annot, pageIndex, index));
        final popup = _linked(annot, 'Popup');
        if (popup != nullptr) {
          final popupIndex = _pdf.FPDFPage_GetAnnotIndex(page, popup);
          _pdf.FPDFPage_CloseAnnot(popup);
          if (popupIndex >= 0) indices.add(popupIndex);
        }
      } finally {
        _pdf.FPDFPage_CloseAnnot(annot);
      }
    }
    _remove(page, indices);
  });

  /// Applies to the render instance [doc] the change of another app's
  /// annotation from [before] to [after] that [update] made in the editing
  /// instance, so tiles show it (ADR-0005). The annotation is found by its
  /// content (`/Rect` aside, see [_contentKey]): ids can differ between the instances, since one without
  /// `/NM` gets a new one when edited. [after]'s `/NM` is copied, so later
  /// edits find it either way. Returns false when it is not found.
  bool mirrorUpdate(
    Pointer<fpdf_document_t__> doc,
    Annotation before,
    Annotation after,
  ) => _onPage(doc, before.pageIndex, (page) {
    final index = _findLike(page, before);
    if (index == null) return false;
    final annot = _pdf.FPDFPage_GetAnnot(page, index);
    try {
      final current = _reader.readOne(annot, before.pageIndex, index)!;
      _patchForeign(annot, current, after, nm: after.id, rendered: true);
      return true;
    } finally {
      _pdf.FPDFPage_CloseAnnot(annot);
    }
  });

  /// Deletes from the render instance [doc] the annotations of another app
  /// that [delete] removed from the editing instance, found by content as
  /// in [mirrorUpdate]. Returns false when one is not found; the others
  /// are still deleted.
  bool mirrorDelete(
    Pointer<fpdf_document_t__> doc,
    int pageIndex,
    List<Annotation> deleted,
  ) {
    final ids = _onPage(doc, pageIndex, (page) {
      return [
        for (final annotation in deleted)
          if (_findLike(page, annotation) case final index?)
            _idAt(page, pageIndex, index),
      ];
    });
    if (ids.isNotEmpty) delete(doc, pageIndex, ids);
    return ids.length == deleted.length;
  }

  /// The index of the annotation equal to [wanted] in all but its id.
  int? _findLike(_Page page, Annotation wanted) {
    final key = _contentKey(wanted);
    final count = _pdf.FPDFPage_GetAnnotCount(page);
    for (var i = 0; i < count; i++) {
      final annotation = _readAt(page, wanted.pageIndex, i);
      if (annotation != null && _contentKey(annotation) == key) return i;
    }
    return null;
  }

  /// [annotation] without its id and `/Rect`: PDFium grows the `/Rect`
  /// of an annotation whose appearance it builds while rendering.
  static String _contentKey(Annotation annotation) => jsonEncode(
    AnnotationJson.encode(annotation)
      ..remove('id')
      ..remove('rect'),
  );

  T _onPage<T>(
    Pointer<fpdf_document_t__> doc,
    int pageIndex,
    T Function(_Page page) action,
  ) {
    final count = _pdf.FPDF_GetPageCount(doc);
    if (pageIndex < 0 || pageIndex >= count) {
      throw PdfEngineException(
        EngineErrorKind.invalidPage,
        'Page $pageIndex is outside 0..${count - 1}',
      );
    }
    final page = _pdf.FPDF_LoadPage(doc, pageIndex);
    if (page == nullptr) {
      throw PdfEngineException(
        EngineErrorKind.documentError,
        'Cannot load page $pageIndex for editing',
      );
    }
    try {
      return action(page);
    } finally {
      _pdf.FPDF_ClosePage(page);
    }
  }

  /// The index of the annotation with [id], as `read` gives ids.
  int? _find(_Page page, int pageIndex, String id) {
    final count = _pdf.FPDFPage_GetAnnotCount(page);
    for (var i = 0; i < count; i++) {
      final annot = _pdf.FPDFPage_GetAnnot(page, i);
      if (annot == nullptr) continue;
      try {
        if (AnnotationReader.isSkipped(_pdf.FPDFAnnot_GetSubtype(annot))) {
          continue;
        }
        if (_reader.idOf(annot, pageIndex, i) == id) return i;
      } finally {
        _pdf.FPDFPage_CloseAnnot(annot);
      }
    }
    return null;
  }

  String _idAt(_Page page, int pageIndex, int index) {
    final annot = _pdf.FPDFPage_GetAnnot(page, index);
    try {
      return _reader.idOf(annot, pageIndex, index);
    } finally {
      _pdf.FPDFPage_CloseAnnot(annot);
    }
  }

  Annotation? _readAt(_Page page, int pageIndex, int index) {
    final annot = _pdf.FPDFPage_GetAnnot(page, index);
    try {
      return _reader.readOne(annot, pageIndex, index);
    } finally {
      _pdf.FPDFPage_CloseAnnot(annot);
    }
  }

  void _remove(_Page page, Iterable<int> indices) {
    for (final index in indices.toList()..sort((a, b) => b.compareTo(a))) {
      if (_pdf.FPDFPage_RemoveAnnot(page, index) == 0) {
        throw PdfEngineException(
          EngineErrorKind.documentError,
          'Cannot remove annotation $index',
        );
      }
    }
  }

  void _create(
    _Page page,
    Annotation annotation,
    Pointer<fpdf_document_t__> doc,
  ) {
    switch (annotation) {
      case TextMarkup():
        _createMarkup(page, annotation, doc);
      case InkAnnotation():
        _createInk(page, annotation);
      case TextNote():
        _createNote(page, annotation);
      case ShapeAnnotation():
        _createShape(page, annotation);
      case StampAnnotation():
        _createStamp(page, annotation, doc);
      case TextBoxAnnotation():
        _createTextBox(page, annotation);
      case OtherAnnotation():
        throw PdfEngineException(
          EngineErrorKind.unsupportedEdit,
          'Doxa does not create ${annotation.subtype} annotations',
        );
    }
  }

  void _createMarkup(
    _Page page,
    TextMarkup markup,
    Pointer<fpdf_document_t__> doc,
  ) {
    final annot = _pdf.FPDFPage_CreateAnnot(page, _markupSubtype(markup.kind));
    _check(annot != nullptr, 'CreateAnnot');
    try {
      final quad = calloc<FS_QUADPOINTSF>();
      try {
        for (final q in markup.quads) {
          quad.ref
            ..x1 = q.p1.x
            ..y1 = q.p1.y
            ..x2 = q.p2.x
            ..y2 = q.p2.y
            ..x3 = q.p3.x
            ..y3 = q.p3.y
            ..x4 = q.p4.x
            ..y4 = q.p4.y;
          _check(
            _pdf.FPDFAnnot_AppendAttachmentPoints(annot, quad) != 0,
            'AppendAttachmentPoints',
          );
        }
      } finally {
        calloc.free(quad);
      }
      _setRect(annot, markup.rect);
      _setColor(annot, markup.color ?? 0xFFFF00, markup.opacity);
      _setCommon(annot, markup);
      if (markup.text case final text?) {
        _setString(annot, DoxaMarker.textKey, text);
      }
      if (markup.lineStyle != InkLineStyle.solid) {
        _setString(annot, DoxaMarker.lineStyleKey, markup.lineStyle.name);
      }
      if (markup.lineWeight != TextMarkup.defaultLineWeight) {
        _setString(
          annot,
          DoxaMarker.lineWeightKey,
          markup.lineWeight.toString(),
        );
      }
      if (markup.area) {
        _setString(annot, DoxaMarker.areaKey, '1');
        // An encrypted file cannot be completed after the save, so its
        // area highlights have no appearance: some readers round their
        // ends, but the text under them stays readable (ADR-0024).
        if (_pdf.FPDF_GetSecurityHandlerRevision(doc) == -1) {
          // Last: SetColor fails once an appearance exists (ADR-0008).
          _setAreaAppearance(annot, markup);
          onAreaAppearance?.call(doc);
        }
      } else if (markup.kind != MarkupKind.highlight &&
          markupIsTurned(markup)) {
        // Other readers draw it along its bounding box (ADR-0025). Last,
        // for the same reason.
        _setAppearance(annot, _linesStream(markup));
      }
    } finally {
      _pdf.FPDFPage_CloseAnnot(annot);
    }
  }

  /// The lines of [markup] as filled outlines.
  static String _linesStream(TextMarkup markup) {
    final out = StringBuffer(
      '${appearanceState(markup.opacity)}'
      '${_channels(markup.color ?? 0xFFFF00)} rg',
    );
    for (final outline in markupLineOutlines(markup)) {
      for (final (i, p) in outline.indexed) {
        out.write(' ${_num(p.x)} ${_num(p.y)} ${i == 0 ? 'm' : 'l'}');
      }
      out.write(' h');
    }
    out.write(' f');
    return out.toString();
  }

  /// The appearance of an area highlight: its quads filled in its colour,
  /// with square corners in every reader (ADR-0016). Readers that draw a
  /// Highlight without `/AP` round its ends by the quad's height, which
  /// turns a tall rectangle into a pill. The save gives the stream its
  /// `/GS`, with the opacity and the Multiply blend mode, which PDFium
  /// cannot write (ADR-0024).
  void _setAreaAppearance(_Annot annot, TextMarkup markup) {
    final colour = markup.color ?? 0xFFFF00;
    String channel(int shift) =>
        ((colour >> shift & 0xFF) / 255).toStringAsFixed(3);
    // Rounded to 0.01 pt, like ink outlines.
    String number(double v) {
      final rounded = (v * 100).round() / 100;
      return rounded == rounded.truncateToDouble()
          ? rounded.toInt().toString()
          : rounded.toString();
    }

    String point(PdfPoint p) => '${number(p.x)} ${number(p.y)}';
    final stream = StringBuffer(
      '/GS gs ${channel(16)} ${channel(8)} ${channel(0)} rg',
    );
    for (final q in markup.quads) {
      _roundedQuad(stream, q, TextMarkup.areaCornerRadius, point);
    }
    stream.write(' f');
    final value = stream.toString().toNativeUtf16().cast<UnsignedShort>();
    try {
      _check(
        _pdf.FPDFAnnot_SetAP(annot, FPDF_ANNOT_APPEARANCEMODE_NORMAL, value) !=
            0,
        'SetAP',
      );
    } finally {
      calloc.free(value);
    }
  }

  /// Writes [q] as a closed path with corners of [radius] (at most half its
  /// shorter side), each a cubic close to a quarter circle (ADR-0017).
  static void _roundedQuad(
    StringBuffer stream,
    PdfQuad q,
    double radius,
    String Function(PdfPoint) point,
  ) {
    // p1–p2 run along the top edge and p3–p4 along the bottom one.
    final corners = [q.p1, q.p2, q.p4, q.p3];
    double length(PdfPoint a, PdfPoint b) =>
        math.sqrt(math.pow(b.x - a.x, 2) + math.pow(b.y - a.y, 2));
    final lengths = [
      for (var i = 0; i < 4; i++) length(corners[i], corners[(i + 1) % 4]),
    ];
    final r = math.min(radius, lengths.reduce(math.min) / 2);
    // Moves from [from] toward [to] by [d].
    PdfPoint toward(PdfPoint from, PdfPoint to, double d) {
      final l = length(from, to);
      return l == 0
          ? from
          : PdfPoint(
              from.x + (to.x - from.x) * d / l,
              from.y + (to.y - from.y) * d / l,
            );
    }

    // The control points of a cubic quarter circle sit this far along.
    const k = 0.5523;
    for (var i = 0; i < 4; i++) {
      final corner = corners[i];
      final start = toward(corner, corners[(i + 3) % 4], r);
      final end = toward(corner, corners[(i + 1) % 4], r);
      stream.write(i == 0 ? ' ${point(start)} m' : ' ${point(start)} l');
      if (r > 0) {
        stream.write(
          ' ${point(toward(start, corner, r * k))}'
          ' ${point(toward(end, corner, r * k))} ${point(end)} c',
        );
      }
    }
    stream.write(' h');
  }

  void _createInk(_Page page, InkAnnotation ink) {
    final annot = _pdf.FPDFPage_CreateAnnot(page, FPDF_ANNOT_INK);
    _check(annot != nullptr, 'CreateAnnot');
    try {
      final shape = ink.shape;
      final closed = shape == InkShape.polygon;
      for (final stroke in ink.strokes) {
        final vertices = closed
            ? [...stroke.points, stroke.points.first]
            : stroke.points;
        final points = calloc<FS_POINTF_>(vertices.length);
        try {
          for (final (i, p) in vertices.indexed) {
            points[i]
              ..x = p.x
              ..y = p.y;
          }
          _check(
            _pdf.FPDFAnnot_AddInkStroke(annot, points, vertices.length) >= 0,
            'AddInkStroke',
          );
        } finally {
          calloc.free(points);
        }
      }
      _setRect(
        annot,
        shape == InkShape.arrow
            ? ink.rect.union(
                InkAnnotation.boundsOfStrokes(
                  ink.strokes,
                  ink.width,
                  shape: shape,
                  arrowTip: ink.arrowTip,
                  bothEnds: ink.bothEnds,
                ),
              )
            : ink.rect,
      );
      // Every dictionary value first: SetBorder deletes an existing
      // appearance, and SetColor fails once one exists (ADR-0008).
      _check(
        _pdf.FPDFAnnot_SetBorder(annot, 0, 0, ink.width) != 0,
        'SetBorder',
      );
      final color = ink.color ?? 0x000000;
      _setColor(annot, color, ink.opacity);
      _setCommon(annot, ink);
      _setString(annot, DoxaMarker.toolKey, ink.tool.name);
      _setString(annot, DoxaMarker.lineStyleKey, ink.lineStyle.name);
      if (shape != null) {
        _setString(annot, DoxaMarker.shapeKey, shape.name);
        if (ink.arrowTip != ArrowTip.filled) {
          _setString(annot, DoxaMarker.arrowTipKey, ink.arrowTip.name);
        }
        if (ink.bothEnds) {
          _setString(annot, DoxaMarker.arrowEndsKey, 'both');
        }
      } else if (ink.strokes.any((s) => s.pressures != null)) {
        _setString(
          annot,
          DoxaMarker.pressureKey,
          PressureCodec.encode([
            for (final s in ink.strokes) s.pressures ?? const <double>[],
          ]),
        );
      }
      if (closed || shape == InkShape.polyline) {
        _setString(annot, DoxaMarker.colorKey, _hexOf(color));
        if (ink.fill case final fill?) {
          _setString(annot, DoxaMarker.fillKey, _hexOf(fill));
        }
        final points = ink.strokes.single.points;
        _appendStrokePath(
          annot,
          points.first,
          color,
          (ink.opacity.clamp(0.0, 1.0) * 255).round(),
          ink.width,
          (path) {
            for (final point in points.skip(1)) {
              _lineTo(path, point);
            }
            if (closed) _check(_pdf.FPDFPath_Close(path) != 0, 'Path_Close');
          },
          lineStyle: ink.lineStyle,
          fill: ink.fill,
        );
        return;
      }
      if (shape == InkShape.arrow) {
        final points = ink.strokes.single.points;
        final arrow = arrowGeometry(
          points.first,
          points.last,
          ink.width,
          arrowTip: ink.arrowTip,
          bothEnds: ink.bothEnds,
        );
        if (arrow != null) {
          final shaft = [arrow.shaftStart, arrow.shaftEnd];
          final dotted = ink.lineStyle == InkLineStyle.dotted;
          final shaftWidth = dotted ? arrow.dotWidth : ink.width;
          final pieces = splitStroke(
            shaft,
            [shaftWidth, shaftWidth],
            ink.lineStyle,
            ink.width,
          );
          _appendInkPath(annot, ink, color, [
            ...arrow.contours,
            for (final piece in pieces)
              // Single-point outlines wind in the opposite direction.
              if (dotted)
                strokeOutline(piece.points, piece.widths).reversed
              else
                strokeOutline(piece.points, piece.widths, roundCaps: false),
          ]);
          return;
        }
      }
      for (final stroke in ink.strokes) {
        final pieces = splitStroke(
          stroke.points,
          strokeWidths(stroke, ink.width, ink.tool),
          ink.lineStyle,
          ink.width,
        );
        for (final piece in pieces) {
          _appendInkPath(annot, ink, color, [
            strokeOutline(
              piece.points,
              piece.widths,
              roundCaps:
                  ink.tool == InkTool.pen ||
                  ink.lineStyle == InkLineStyle.dotted,
            ),
          ]);
        }
      }
    } finally {
      _pdf.FPDFPage_CloseAnnot(annot);
    }
  }

  /// A sticky note (FR-NOTE-001): its icon as Doxa's own appearance, a
  /// speech bubble in the note's colour, so every reader shows the same
  /// icon (ADR-0005 §5). The icon is drawn in the note's `/Rect`.
  void _createNote(_Page page, TextNote note) {
    final annot = _pdf.FPDFPage_CreateAnnot(page, FPDF_ANNOT_TEXT);
    _check(annot != nullptr, 'CreateAnnot');
    try {
      _setRect(annot, note.rect);
      final color = note.color ?? 0xFFF19B;
      _setColor(annot, color, note.opacity);
      _setCommon(annot, note);
      _setString(annot, DoxaMarker.colorKey, _hexOf(color));
      // Last: SetColor fails once an appearance exists (ADR-0008).
      _setAppearance(
        annot,
        _noteIcon(note.rect.normalized(), color, note.opacity),
      );
    } finally {
      _pdf.FPDFPage_CloseAnnot(annot);
    }
  }

  /// A rectangle or an ellipse (FR-NOTE-004), drawn inside its `/Rect` so
  /// its outline is never clipped, with Doxa's own appearance.
  void _createShape(_Page page, ShapeAnnotation shape) {
    final annot = _pdf.FPDFPage_CreateAnnot(
      page,
      shape.kind == ShapeKind.rectangle ? FPDF_ANNOT_SQUARE : FPDF_ANNOT_CIRCLE,
    );
    _check(annot != nullptr, 'CreateAnnot');
    try {
      _setRect(annot, shape.rect);
      // Every dictionary value first: SetBorder deletes an existing
      // appearance, and SetColor fails once one exists (ADR-0008).
      _check(
        _pdf.FPDFAnnot_SetBorder(annot, 0, 0, shape.width) != 0,
        'SetBorder',
      );
      final color = shape.color ?? 0x000000;
      _setColor(annot, color, shape.opacity);
      if (shape.fill case final fill?) {
        // Either colour sets the annotation's one opacity (/CA).
        _setColor(annot, fill, shape.opacity, interior: true);
        _setString(annot, DoxaMarker.fillKey, _hexOf(fill));
      }
      _setCommon(annot, shape);
      _setString(annot, DoxaMarker.colorKey, _hexOf(color));
      _setString(annot, DoxaMarker.lineStyleKey, shape.lineStyle.name);
      _setAppearance(annot, _shapeStream(shape, color));
    } finally {
      _pdf.FPDFPage_CloseAnnot(annot);
    }
  }

  static String _hexOf(int rgb) =>
      (rgb & 0xFFFFFF).toRadixString(16).padLeft(6, '0');

  /// FreeText carries portable outlines because SetAP has no font resources.
  void _createTextBox(_Page page, TextBoxAnnotation box) {
    final appearance = _keptTextBoxes.of(box) ?? _textBoxFonts.build(box);
    final annot = _pdf.FPDFPage_CreateAnnot(page, FPDF_ANNOT_FREETEXT);
    _check(annot != nullptr, 'CreateAnnot');
    try {
      _setRect(annot, appearance.rect);
      _setColor(annot, box.color ?? 0, box.opacity);
      _setCommon(annot, box);
      _setString(annot, 'Contents', box.text);
      _setString(annot, 'DA', appearance.defaultAppearance);
      _setString(annot, textBoxKey, textBoxData(box));
      using((arena) {
        final value = appearance.stream.toNativeUtf16(allocator: arena);
        _check(
          _pdf.FPDFAnnot_SetAP(
                annot,
                FPDF_ANNOT_APPEARANCEMODE_NORMAL,
                value.cast(),
              ) !=
              0,
          'SetAP',
        );
      });
    } catch (_) {
      _remove(page, [_pdf.FPDFPage_GetAnnotIndex(page, annot)]);
      rethrow;
    } finally {
      _pdf.FPDFPage_CloseAnnot(annot);
    }
  }

  /// A stamp (FR-NOTE-006): a symbol as vector paths, or a rounded frame
  /// with the text in Helvetica-Bold. Every dictionary value comes first;
  /// the appearance is page objects appended last, as for ink (ADR-0008).
  void _createStamp(
    _Page page,
    StampAnnotation stamp,
    Pointer<fpdf_document_t__> doc,
  ) {
    if (stamp.symbol == null && !stampTextFitsStandardFont(stamp.text!)) {
      throw ArgumentError.value(
        stamp.text,
        'text',
        'Not in Helvetica-Bold\'s standard encoding',
      );
    }
    final annot = _pdf.FPDFPage_CreateAnnot(page, FPDF_ANNOT_STAMP);
    _check(annot != nullptr, 'CreateAnnot');
    try {
      _setRect(annot, stamp.rect);
      final color = stamp.color ?? 0x000000;
      _setColor(annot, color, stamp.opacity);
      _setCommon(annot, stamp);
      _setString(annot, DoxaMarker.colorKey, _hexOf(color));
      _setString(annot, DoxaMarker.stampKey, stamp.stampMarker);
      if (stamp.rotation != 0) {
        _setString(annot, DoxaMarker.stampRotationKey, '${stamp.rotation}');
      }
      switch (stamp.symbol) {
        case final symbol?:
          _setStampSymbol(annot, stamp, symbol, color);
        case null:
          _setStampText(annot, stamp, doc, color);
      }
    } finally {
      _pdf.FPDFPage_CloseAnnot(annot);
    }
  }

  static int _alpha(double opacity) => (opacity.clamp(0.0, 1.0) * 255).round();

  /// The symbol drawn in a square of [StampAnnotation.rect]'s smaller side,
  /// centred in the rectangle, from [stampSymbolShape] in [color].
  void _setStampSymbol(
    _Annot annot,
    StampAnnotation stamp,
    StampSymbol symbol,
    int color,
  ) {
    final square = stampSymbolSquare(stamp.uprightRect);
    final side = square.width;
    if (!(side > 0)) return;
    PdfPoint p(double fx, double fy) =>
        PdfPoint(square.left + fx * side, square.bottom + fy * side);
    final alpha = _alpha(stamp.opacity);
    final shape = stampSymbolShape(symbol);
    final first = shape.path.first as StampMoveTo;
    _appendStrokePath(
      annot,
      p(first.x, first.y),
      color,
      alpha,
      stampSymbolStroke * side,
      (path) {
        for (final step in shape.path.skip(1)) {
          switch (step) {
            case StampMoveTo(:final x, :final y):
              _moveTo(path, p(x, y));
            case StampLineTo(:final x, :final y):
              _lineTo(path, p(x, y));
            case StampCubicTo(:final x1, :final y1, :final x2, :final y2):
              _bezierTo(path, p(x1, y1), p(x2, y2), p(step.x, step.y));
          }
        }
        _turn(path, stamp);
      },
    );
    for (final dot in shape.dots) {
      _appendFilledDot(
        annot,
        p(dot.x, dot.y),
        stampDotRadius * side,
        color,
        alpha,
        stamp,
      );
    }
  }

  /// A rounded frame stroked inside the rectangle and the text fitted
  /// inside it ([StampTextLayout]).
  void _setStampText(
    _Annot annot,
    StampAnnotation stamp,
    Pointer<fpdf_document_t__> doc,
    int color,
  ) {
    final layout = StampTextLayout.of(stamp.uprightRect);
    if (layout == null) return;
    final alpha = _alpha(stamp.opacity);
    final frame = layout.frame;
    if (frame.width > 0 && frame.height > 0) {
      _appendRoundedFrame(
        annot,
        frame,
        layout.radius,
        color,
        alpha,
        layout.stroke,
        stamp,
      );
    }
    final area = layout.textArea;
    if (area == null) return;
    _appendStampTextObject(
      annot,
      doc,
      stamp,
      area.width,
      area.height,
      color,
      alpha,
    );
  }

  /// A rounded rectangle path stroked with [width] points.
  void _appendRoundedFrame(
    _Annot annot,
    PdfRect frame,
    double radius,
    int color,
    int alpha,
    double width,
    StampAnnotation stamp,
  ) {
    final l = frame.left, b = frame.bottom;
    final right = frame.right, t = frame.top;
    final rr = right - radius, lr = l + radius;
    final tb = b + radius, tt = t - radius;
    const k = 0.5523;
    final c = k * radius;
    _appendStrokePath(annot, PdfPoint(lr, t), color, alpha, width, (path) {
      _lineTo(path, PdfPoint(rr, t));
      _bezierTo(
        path,
        PdfPoint(rr + c, t),
        PdfPoint(right, tt + c),
        PdfPoint(right, tt),
      );
      _lineTo(path, PdfPoint(right, tb));
      _bezierTo(
        path,
        PdfPoint(right, tb - c),
        PdfPoint(rr + c, b),
        PdfPoint(rr, b),
      );
      _lineTo(path, PdfPoint(lr, b));
      _bezierTo(
        path,
        PdfPoint(lr - c, b),
        PdfPoint(l, tb - c),
        PdfPoint(l, tb),
      );
      _lineTo(path, PdfPoint(l, tt));
      _bezierTo(
        path,
        PdfPoint(l, tt + c),
        PdfPoint(lr - c, t),
        PdfPoint(lr, t),
      );
      _check(_pdf.FPDFPath_Close(path) != 0, 'Path_Close');
      _turn(path, stamp);
    });
  }

  /// Turns [object], drawn upright, by the stamp's quarter turns.
  void _turn(Pointer<fpdf_pageobject_t__> object, StampAnnotation stamp) {
    if (stamp.rotation == 0) return;
    final (a, b) = const [
      (1.0, 0.0),
      (0.0, 1.0),
      (-1.0, 0.0),
      (0.0, -1.0),
    ][stamp.rotation];
    final r = stamp.rect.normalized();
    final cx = (r.left + r.right) / 2, cy = (r.bottom + r.top) / 2;
    _pdf.FPDFPageObj_Transform(
      object,
      a,
      b,
      -b,
      a,
      cx - a * cx + b * cy,
      cy - b * cx - a * cy,
    );
  }

  /// The text of [stamp] in Helvetica-Bold, scaled to the largest size that
  /// fits the available space, centred, in [color].
  void _appendStampTextObject(
    _Annot annot,
    Pointer<fpdf_document_t__> doc,
    StampAnnotation stamp,
    double availableWidth,
    double availableHeight,
    int color,
    int alpha,
  ) {
    final rect = stamp.uprightRect;
    final name = 'Helvetica-Bold'.toNativeUtf8().cast<Char>();
    Pointer<fpdf_font_t__> font = nullptr;
    try {
      font = _pdf.FPDFText_LoadStandardFont(doc, name);
      _check(font != nullptr, 'LoadStandardFont');
      // Created at size 1 so its natural bounds give the scale.
      final object = _pdf.FPDFPageObj_CreateTextObj(doc, font, 1);
      _check(object != nullptr, 'CreateTextObj');
      var appended = false;
      try {
        final utf16 = stamp.text!.toNativeUtf16().cast<UnsignedShort>();
        try {
          _check(_pdf.FPDFText_SetText(object, utf16) != 0, 'Text_SetText');
        } finally {
          calloc.free(utf16);
        }
        final left = calloc<Float>(), bottom = calloc<Float>();
        final right = calloc<Float>(), top = calloc<Float>();
        try {
          _check(
            _pdf.FPDFPageObj_GetBounds(object, left, bottom, right, top) != 0,
            'PageObj_GetBounds',
          );
          final width = right.value - left.value;
          final height = top.value - bottom.value;
          if (width > 0 && height > 0) {
            final scale = math.min(
              availableWidth / width,
              availableHeight / height,
            );
            final cx = (left.value + right.value) / 2;
            final cy = (bottom.value + top.value) / 2;
            _pdf.FPDFPageObj_Transform(
              object,
              scale,
              0,
              0,
              scale,
              (rect.left + rect.right) / 2 - scale * cx,
              (rect.bottom + rect.top) / 2 - scale * cy,
            );
            _turn(object, stamp);
          }
        } finally {
          calloc
            ..free(left)
            ..free(bottom)
            ..free(right)
            ..free(top);
        }
        _check(
          _pdf.FPDFPageObj_SetFillColor(
                object,
                color >> 16 & 0xFF,
                color >> 8 & 0xFF,
                color & 0xFF,
                alpha,
              ) !=
              0,
          'PageObj_SetFillColor',
        );
        appended = _pdf.FPDFAnnot_AppendObject(annot, object) != 0;
        _check(appended, 'AppendObject');
      } finally {
        if (!appended) _pdf.FPDFPageObj_Destroy(object);
      }
    } finally {
      if (font != nullptr) _pdf.FPDFFont_Close(font);
      calloc.free(name);
    }
  }

  /// A path with round caps and joins and an optional fill.
  void _appendStrokePath(
    _Annot annot,
    PdfPoint start,
    int color,
    int alpha,
    double width,
    void Function(Pointer<fpdf_pageobject_t__> path) draw, {
    InkLineStyle lineStyle = InkLineStyle.solid,
    int? fill,
  }) {
    final path = _newPath(start);
    var appended = false;
    try {
      draw(path);
      // One fill-and-stroke operation gives the same translucent overlap
      // as the appearance of a rectangle or ellipse.
      _check(
        _pdf.FPDFPath_SetDrawMode(
              path,
              fill == null ? FPDF_FILLMODE_NONE : FPDF_FILLMODE_WINDING,
              1,
            ) !=
            0,
        'Path_SetDrawMode',
      );
      _check(
        _pdf.FPDFPageObj_SetStrokeColor(
              path,
              color >> 16 & 0xFF,
              color >> 8 & 0xFF,
              color & 0xFF,
              alpha,
            ) !=
            0,
        'PageObj_SetStrokeColor',
      );
      _check(
        _pdf.FPDFPageObj_SetStrokeWidth(path, width) != 0,
        'PageObj_SetStrokeWidth',
      );
      _check(
        _pdf.FPDFPageObj_SetLineCap(path, FPDF_LINECAP_ROUND) != 0,
        'PageObj_SetLineCap',
      );
      _check(
        _pdf.FPDFPageObj_SetLineJoin(path, FPDF_LINEJOIN_ROUND) != 0,
        'PageObj_SetLineJoin',
      );
      if (fill != null) {
        _check(
          _pdf.FPDFPageObj_SetFillColor(
                path,
                fill >> 16 & 0xFF,
                fill >> 8 & 0xFF,
                fill & 0xFF,
                alpha,
              ) !=
              0,
          'PageObj_SetFillColor',
        );
      }
      if (lineStyle != InkLineStyle.solid) {
        final dash = calloc<Float>(2);
        try {
          dash[0] = lineStyle == InkLineStyle.dotted ? 0 : width * 3;
          dash[1] = width * 2;
          _check(
            _pdf.FPDFPageObj_SetDashArray(path, dash, 2, 0) != 0,
            'PageObj_SetDashArray',
          );
        } finally {
          calloc.free(dash);
        }
      }
      appended = _pdf.FPDFAnnot_AppendObject(annot, path) != 0;
      _check(appended, 'AppendObject');
    } finally {
      if (!appended) _pdf.FPDFPageObj_Destroy(path);
    }
  }

  /// A filled circle, the dot of a question or exclamation mark.
  void _appendFilledDot(
    _Annot annot,
    PdfPoint center,
    double radius,
    int color,
    int alpha,
    StampAnnotation stamp,
  ) {
    final path = _newPath(PdfPoint(center.x + radius, center.y));
    var appended = false;
    try {
      const k = 0.5523;
      final cx = center.x, cy = center.y, c = k * radius;
      _bezierTo(
        path,
        PdfPoint(cx + radius, cy + c),
        PdfPoint(cx + c, cy + radius),
        PdfPoint(cx, cy + radius),
      );
      _bezierTo(
        path,
        PdfPoint(cx - c, cy + radius),
        PdfPoint(cx - radius, cy + c),
        PdfPoint(cx - radius, cy),
      );
      _bezierTo(
        path,
        PdfPoint(cx - radius, cy - c),
        PdfPoint(cx - c, cy - radius),
        PdfPoint(cx, cy - radius),
      );
      _bezierTo(
        path,
        PdfPoint(cx + c, cy - radius),
        PdfPoint(cx + radius, cy - c),
        PdfPoint(cx + radius, cy),
      );
      _check(_pdf.FPDFPath_Close(path) != 0, 'Path_Close');
      _check(
        _pdf.FPDFPath_SetDrawMode(path, FPDF_FILLMODE_WINDING, 0) != 0,
        'Path_SetDrawMode',
      );
      _check(
        _pdf.FPDFPageObj_SetFillColor(
              path,
              color >> 16 & 0xFF,
              color >> 8 & 0xFF,
              color & 0xFF,
              alpha,
            ) !=
            0,
        'PageObj_SetFillColor',
      );
      _turn(path, stamp);
      appended = _pdf.FPDFAnnot_AppendObject(annot, path) != 0;
      _check(appended, 'AppendObject');
    } finally {
      if (!appended) _pdf.FPDFPageObj_Destroy(path);
    }
  }

  Pointer<fpdf_pageobject_t__> _newPath(PdfPoint at) {
    final path = _pdf.FPDFPageObj_CreateNewPath(_round(at.x), _round(at.y));
    _check(path != nullptr, 'CreateNewPath');
    return path;
  }

  void _moveTo(Pointer<fpdf_pageobject_t__> path, PdfPoint at) => _check(
    _pdf.FPDFPath_MoveTo(path, _round(at.x), _round(at.y)) != 0,
    'Path_MoveTo',
  );

  void _lineTo(Pointer<fpdf_pageobject_t__> path, PdfPoint at) => _check(
    _pdf.FPDFPath_LineTo(path, _round(at.x), _round(at.y)) != 0,
    'Path_LineTo',
  );

  void _bezierTo(
    Pointer<fpdf_pageobject_t__> path,
    PdfPoint c1,
    PdfPoint c2,
    PdfPoint end,
  ) => _check(
    _pdf.FPDFPath_BezierTo(
          path,
          _round(c1.x),
          _round(c1.y),
          _round(c2.x),
          _round(c2.y),
          _round(end.x),
          _round(end.y),
        ) !=
        0,
    'Path_BezierTo',
  );

  static double _round(double v) => (v * 100).roundToDouble() / 100;

  static String _channels(int rgb) => [
    for (final shift in [16, 8, 0])
      ((rgb >> shift & 0xFF) / 255).toStringAsFixed(3),
  ].join(' ');

  /// Rounded to 0.01 pt, like ink outlines.
  static String _num(double v) {
    final rounded = (v * 100).round() / 100;
    return rounded == rounded.truncateToDouble()
        ? rounded.toInt().toString()
        : rounded.toString();
  }

  /// A speech bubble filling [r]: a rounded body with a tail at its
  /// bottom left, in [color] with a dark outline, and three text lines.
  static String _noteIcon(PdfRect r, int color, double opacity) {
    final w = r.right - r.left, h = r.top - r.bottom;
    String p(double fx, double fy) =>
        '${_num(r.left + fx * w)} ${_num(r.bottom + fy * h)}';
    final body = StringBuffer()
      ..write(' ${p(0.15, 0.30)} m')
      ..write(' ${p(0.05, 0.30)} ${p(0.05, 0.40)} ${p(0.05, 0.40)} c')
      ..write(' ${p(0.05, 0.85)} l')
      ..write(' ${p(0.05, 0.95)} ${p(0.15, 0.95)} ${p(0.15, 0.95)} c')
      ..write(' ${p(0.85, 0.95)} l')
      ..write(' ${p(0.95, 0.95)} ${p(0.95, 0.85)} ${p(0.95, 0.85)} c')
      ..write(' ${p(0.95, 0.40)} l')
      ..write(' ${p(0.95, 0.30)} ${p(0.85, 0.30)} ${p(0.85, 0.30)} c')
      ..write(' ${p(0.40, 0.30)} l ${p(0.15, 0.05)} l h');
    final lines = StringBuffer();
    for (final fy in [0.78, 0.63, 0.48]) {
      lines.write(' ${p(0.22, fy)} m ${p(0.78, fy)} l');
    }
    return '${appearanceState(opacity)}${_channels(color)} rg 0.35 0.37 0.42 RG '
        '${_num(w * 0.05)} w 1 j$body B'
        ' ${_num(w * 0.05)} w 1 J$lines S';
  }

  /// [shape]'s outline inset by half its width, filled when it has a fill.
  static String _shapeStream(ShapeAnnotation shape, int color) {
    final r = shape.rect.normalized();
    final inset = shape.width / 2;
    final left = r.left + inset, right = r.right - inset;
    final bottom = r.bottom + inset, top = r.top - inset;
    final out = StringBuffer(
      '${appearanceState(shape.opacity)}'
      '${_channels(color)} RG ${_num(shape.width)} w',
    );
    if (shape.fill case final fill?) out.write(' ${_channels(fill)} rg');
    switch (shape.lineStyle) {
      case InkLineStyle.solid:
        break;
      case InkLineStyle.dashed:
        out.write(' [${_num(shape.width * 3)} ${_num(shape.width * 2)}] 0 d');
      case InkLineStyle.dotted:
        out.write(' 1 J [0 ${_num(shape.width * 2)}] 0 d');
    }
    switch (shape.kind) {
      case ShapeKind.rectangle:
        out.write(
          ' ${_num(left)} ${_num(bottom)} ${_num(right - left)} '
          '${_num(top - bottom)} re',
        );
      case ShapeKind.ellipse:
        // Four cubics, each close to a quarter of the ellipse.
        const k = 0.5523;
        final cx = (left + right) / 2, cy = (bottom + top) / 2;
        final rx = (right - left) / 2, ry = (top - bottom) / 2;
        String pt(double x, double y) => '${_num(x)} ${_num(y)}';
        out
          ..write(' ${pt(cx + rx, cy)} m')
          ..write(
            ' ${pt(cx + rx, cy + k * ry)} ${pt(cx + k * rx, cy + ry)} ${pt(cx, cy + ry)} c',
          )
          ..write(
            ' ${pt(cx - k * rx, cy + ry)} ${pt(cx - rx, cy + k * ry)} ${pt(cx - rx, cy)} c',
          )
          ..write(
            ' ${pt(cx - rx, cy - k * ry)} ${pt(cx - k * rx, cy - ry)} ${pt(cx, cy - ry)} c',
          )
          ..write(
            ' ${pt(cx + k * rx, cy - ry)} ${pt(cx + rx, cy - k * ry)} ${pt(cx + rx, cy)} c h',
          );
    }
    out.write(shape.fill == null ? ' S' : ' B');
    return out.toString();
  }

  void _setAppearance(_Annot annot, String stream) {
    final value = stream.toNativeUtf16().cast<UnsignedShort>();
    try {
      _check(
        _pdf.FPDFAnnot_SetAP(annot, FPDF_ANNOT_APPEARANCEMODE_NORMAL, value) !=
            0,
        'SetAP',
      );
    } finally {
      calloc.free(value);
    }
  }

  /// Fills the outlines together so overlapping parts of an arrow use the
  /// same opacity as the rest of the shape.
  void _appendInkPath(
    _Annot annot,
    InkAnnotation ink,
    int color,
    List<Iterable<PdfPoint>> outlines,
  ) {
    // Rounded to 0.01 pt (0.0035 mm): more digits only make the file heavy.
    double round(double v) => (v * 100).roundToDouble() / 100;
    final first = outlines.first.first;
    final path = _pdf.FPDFPageObj_CreateNewPath(round(first.x), round(first.y));
    _check(path != nullptr, 'CreateNewPath');
    var appended = false;
    try {
      for (final (index, outline) in outlines.indexed) {
        if (index > 0) {
          final start = outline.first;
          _check(
            _pdf.FPDFPath_MoveTo(path, round(start.x), round(start.y)) != 0,
            'Path_MoveTo',
          );
        }
        for (final p in outline.skip(1)) {
          _check(
            _pdf.FPDFPath_LineTo(path, round(p.x), round(p.y)) != 0,
            'Path_LineTo',
          );
        }
        _check(_pdf.FPDFPath_Close(path) != 0, 'Path_Close');
      }
      _check(
        _pdf.FPDFPath_SetDrawMode(path, FPDF_FILLMODE_WINDING, 0) != 0,
        'Path_SetDrawMode',
      );
      _check(
        _pdf.FPDFPageObj_SetFillColor(
              path,
              color >> 16 & 0xFF,
              color >> 8 & 0xFF,
              color & 0xFF,
              ink.shape == null
                  ? 255
                  : (ink.opacity.clamp(0.0, 1.0) * 255).round(),
            ) !=
            0,
        'PageObj_SetFillColor',
      );
      if (ink.tool == InkTool.highlighter) {
        final mode = 'Multiply'.toNativeUtf8().cast<Char>();
        try {
          _pdf.FPDFPageObj_SetBlendMode(path, mode);
        } finally {
          calloc.free(mode);
        }
      }
      appended = _pdf.FPDFAnnot_AppendObject(annot, path) != 0;
      _check(appended, 'AppendObject');
    } finally {
      if (!appended) _pdf.FPDFPageObj_Destroy(path);
    }
  }

  /// Patches the keys of another app's annotation that [wanted] changes.
  void _patchForeign(
    _Annot annot,
    Annotation current,
    Annotation wanted, {
    String? nm,
    bool rendered = false,
  }) {
    if (wanted.byDoxa ||
        wanted.subtype != current.subtype ||
        (wanted.rect != current.rect && !rendered) ||
        !_sameGeometry(current, wanted)) {
      throw PdfEngineException(
        EngineErrorKind.unsupportedEdit,
        'Only the colour, opacity, note, author and flags of another '
        'app\'s annotation change: ${wanted.id}',
      );
    }
    if (wanted.color != current.color || wanted.opacity != current.opacity) {
      if (_reader.hasAppearance(annot)) {
        // A markup is drawn without /AP (ADR-0008), so its appearance can
        // go; other appearances would need rebuilding. In a [rendered]
        // instance, an edit that passed in the editing instance means any
        // other appearance is one PDFium generated while rendering, which
        // it builds again when the page reloads.
        if (current is! TextMarkup && !rendered) {
          throw PdfEngineException(
            EngineErrorKind.unsupportedEdit,
            'The appearance of ${wanted.subtype} ${wanted.id} sets its colour',
          );
        }
        _check(
          _pdf.FPDFAnnot_SetAP(
                annot,
                FPDF_ANNOT_APPEARANCEMODE_NORMAL,
                nullptr,
              ) !=
              0,
          'SetAP',
        );
      }
      _setColor(annot, wanted.color ?? 0x000000, wanted.opacity);
    }
    if (wanted.contents != current.contents) {
      _setString(annot, 'Contents', wanted.contents ?? '');
    }
    if (wanted.author != current.author) {
      _setString(annot, 'T', wanted.author ?? '');
    }
    if (wanted.flags != current.flags) {
      _check(_pdf.FPDFAnnot_SetFlags(annot, wanted.flags) != 0, 'SetFlags');
    }
    // An annotation without /NM gets one the first time it changes (03 §5).
    if (!_hasKey(annot, 'NM')) {
      _setString(annot, 'NM', nm ?? AnnotationId.generate());
    }
    _setString(annot, 'M', formatPdfDate(wanted.modified ?? now()));
  }

  static bool _sameGeometry(Annotation a, Annotation b) => switch ((a, b)) {
    (TextMarkup a, TextMarkup b) =>
      a.kind == b.kind &&
          a.lineStyle == b.lineStyle &&
          a.lineWeight == b.lineWeight &&
          _listEquals(a.quads, b.quads),
    (InkAnnotation a, InkAnnotation b) =>
      a.width == b.width &&
          a.tool == b.tool &&
          a.shape == b.shape &&
          a.fill == b.fill &&
          a.lineStyle == b.lineStyle &&
          _listEquals(a.strokes, b.strokes),
    (TextNote a, TextNote b) => a.rect == b.rect,
    (ShapeAnnotation a, ShapeAnnotation b) =>
      a.kind == b.kind &&
          a.rect == b.rect &&
          a.width == b.width &&
          a.fill == b.fill &&
          a.lineStyle == b.lineStyle,
    (OtherAnnotation(), OtherAnnotation()) => true,
    _ => false,
  };

  static bool _listEquals<T>(List<T> a, List<T> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// `/NM`, `/DoxaVersion`, `/T`, `/Contents`, `/M`, `/CreationDate` and
  /// `/F` of an annotation Doxa creates.
  void _setCommon(_Annot annot, Annotation annotation) {
    _check(_pdf.FPDFAnnot_SetFlags(annot, annotation.flags) != 0, 'SetFlags');
    _setString(annot, 'NM', annotation.id);
    _setString(annot, DoxaMarker.versionKey, DoxaMarker.version);
    if (annotation.author case final author?) _setString(annot, 'T', author);
    if (annotation.contents case final contents?) {
      _setString(annot, 'Contents', contents);
    }
    final date = formatPdfDate(annotation.modified ?? now());
    _setString(annot, 'M', date);
    _setString(annot, 'CreationDate', date);
  }

  /// `/C`, and `/CA` from [opacity] (PDFium writes it with the colour).
  void _setColor(
    _Annot annot,
    int color,
    double opacity, {
    bool interior = false,
  }) => _check(
    _pdf.FPDFAnnot_SetColor(
          annot,
          interior
              ? FPDFANNOT_COLORTYPE.FPDFANNOT_COLORTYPE_InteriorColor
              : FPDFANNOT_COLORTYPE.FPDFANNOT_COLORTYPE_Color,
          color >> 16 & 0xFF,
          color >> 8 & 0xFF,
          color & 0xFF,
          (opacity.clamp(0.0, 1.0) * 255).round(),
        ) !=
        0,
    'SetColor',
  );

  void _setRect(_Annot annot, PdfRect rect) {
    final r = calloc<FS_RECTF_>();
    try {
      final n = rect.normalized();
      r.ref
        ..left = n.left
        ..bottom = n.bottom
        ..right = n.right
        ..top = n.top;
      _check(_pdf.FPDFAnnot_SetRect(annot, r) != 0, 'SetRect');
    } finally {
      calloc.free(r);
    }
  }

  void _setString(_Annot annot, String key, String value) {
    final name = key.toNativeUtf8().cast<Char>();
    final text = value.toNativeUtf16().cast<UnsignedShort>();
    try {
      _check(
        _pdf.FPDFAnnot_SetStringValue(annot, name, text) != 0,
        'SetStringValue($key)',
      );
    } finally {
      calloc
        ..free(name)
        ..free(text);
    }
  }

  bool _hasKey(_Annot annot, String key) {
    final name = key.toNativeUtf8().cast<Char>();
    try {
      return _pdf.FPDFAnnot_HasKey(annot, name) != 0;
    } finally {
      calloc.free(name);
    }
  }

  _Annot _linked(_Annot annot, String key) {
    final name = key.toNativeUtf8().cast<Char>();
    try {
      return _pdf.FPDFAnnot_GetLinkedAnnot(annot, name);
    } finally {
      calloc.free(name);
    }
  }

  static int _markupSubtype(MarkupKind kind) => switch (kind) {
    MarkupKind.highlight => FPDF_ANNOT_HIGHLIGHT,
    MarkupKind.underline => FPDF_ANNOT_UNDERLINE,
    MarkupKind.squiggly => FPDF_ANNOT_SQUIGGLY,
    MarkupKind.strikeOut => FPDF_ANNOT_STRIKEOUT,
  };

  static void _check(bool ok, String call) {
    if (!ok) {
      throw PdfEngineException(
        EngineErrorKind.documentError,
        'PDFium refused $call',
      );
    }
  }
}
