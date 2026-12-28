// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:ffi';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:doxa_core/doxa_core.dart';
import 'package:ffi/ffi.dart';
import 'package:pdfium_ffi/pdfium_ffi.dart';

import '../api/types.dart';

typedef OcrDocument = Pointer<fpdf_document_t__>;
typedef OcrPdfPage = Pointer<fpdf_page_t__>;
typedef OcrObject = Pointer<fpdf_pageobject_t__>;
typedef OcrFont = Pointer<fpdf_font_t__>;
typedef StoredOcrWord = ({String text, double size, List<double> matrix});

const _mark = 'DoxaOCR';
const _wordKey = 'Word';
const _invisible = FPDF_TEXT_RENDERMODE.FPDF_TEXTRENDERMODE_INVISIBLE;

(int, int) ocrRasterSize(double width, double height) {
  if (!width.isFinite || !height.isFinite || width <= 0 || height <= 0) {
    ocrFailure('Invalid OCR page dimensions');
  }
  const cap = 40000000;
  final scale = math.min(300 / 72, math.sqrt(cap / width / height));
  final w = (width * scale).floor().clamp(1, cap);
  final h = (height * scale).floor().clamp(1, cap ~/ w);
  return (w, h);
}

Never ocrFailure(String message) =>
    throw PdfEngineException(EngineErrorKind.documentError, message);

final class OcrText {
  OcrText(this.pdf);

  final PdfiumBindings pdf;

  T onPage<T>(OcrDocument doc, int index, T Function(OcrPdfPage) action) {
    final page = pdf.FPDF_LoadPage(doc, index);
    if (page == nullptr) ocrFailure('Cannot load OCR page $index');
    try {
      return action(page);
    } finally {
      pdf.FPDF_ClosePage(page);
    }
  }

  Iterable<OcrObject> objects(OcrPdfPage page) sync* {
    final count = pdf.FPDFPage_CountObjects(page);
    for (var i = 0; i < count; i++) {
      final object = pdf.FPDFPage_GetObject(page, i);
      if (object != nullptr) yield object;
    }
  }

  bool _text(OcrObject object) =>
      pdf.FPDFPageObj_GetType(object) == FPDF_PAGEOBJ_TEXT;

  bool _invisibleText(OcrObject object) =>
      _text(object) && pdf.FPDFTextObj_GetTextRenderMode(object) == _invisible;

  bool _formText(OcrObject object, [int depth = 0]) {
    if (_text(object)) return true;
    if (pdf.FPDFPageObj_GetType(object) != FPDF_PAGEOBJ_FORM) return false;
    if (depth >= 64) return true;
    final count = pdf.FPDFFormObj_CountObjects(object);
    for (var i = 0; i < count; i++) {
      if (_formText(pdf.FPDFFormObj_GetObject(object, i), depth + 1)) {
        return true;
      }
    }
    return false;
  }

  bool marked(OcrObject object) => _doxaMark(object) != nullptr;

  Pointer<fpdf_pageobjectmark_t__> _doxaMark(OcrObject object) {
    if (!_text(object)) return nullptr;
    final count = pdf.FPDFPageObj_CountMarks(object);
    if (count <= 0) return nullptr;
    return using((arena) {
      final name = arena<Uint16>(_mark.length + 1);
      final length = arena<UnsignedLong>();
      for (var i = 0; i < count; i++) {
        final mark = pdf.FPDFPageObj_GetMark(object, i);
        if (pdf.FPDFPageObjMark_GetName(
                  mark,
                  name.cast(),
                  (_mark.length + 1) * 2,
                  length,
                ) !=
                0 &&
            length.value == (_mark.length + 1) * 2 &&
            name.cast<Utf16>().toDartString(length: _mark.length) == _mark) {
          return mark;
        }
      }
      return nullptr;
    });
  }

  OcrPageStatus classify(OcrPdfPage page) {
    var kind = OcrTextKind.none;
    var hasMarkedText = false;
    for (final object in objects(page)) {
      if (marked(object)) hasMarkedText = true;
      if (kind == OcrTextKind.other) continue;
      if (_invisibleText(object)) {
        kind = OcrTextKind.removableInvisible;
      } else if (_formText(object)) {
        kind = OcrTextKind.other;
      }
    }
    return (text: kind, hasMarkedText: hasMarkedText);
  }

  /// The font of marked words; with [bytes], only that very font: another
  /// program may have cut the file's font down to the letters it used.
  /// A borrowed font is valid while the page that owns its text is open.
  ({OcrPdfPage page, OcrFont font})? findFont(
    OcrDocument doc, {
    Uint8List? bytes,
    int? hint,
  }) {
    final count = pdf.FPDF_GetPageCount(doc);
    for (final i in [
      ?hint,
      for (var i = 0; i < count; i++)
        if (i != hint) i,
    ]) {
      if (fontOn(doc, i, bytes: bytes) case final found?) return found;
    }
    return null;
  }

  /// [findFont] on one page.
  ({OcrPdfPage page, OcrFont font})? fontOn(
    OcrDocument doc,
    int index, {
    Uint8List? bytes,
  }) {
    final page = pdf.FPDF_LoadPage(doc, index);
    if (page == nullptr) return null;
    var keep = false;
    final others = <OcrFont>{};
    try {
      for (final object in objects(page)) {
        if (!marked(object)) continue;
        final font = pdf.FPDFTextObj_GetFont(object);
        if (font == nullptr || others.contains(font)) continue;
        if (pdf.FPDFFont_GetIsEmbedded(font) == 1 &&
            (bytes == null || _hasData(font, bytes))) {
          keep = true;
          return (page: page, font: font);
        }
        others.add(font);
      }
    } finally {
      if (!keep) pdf.FPDF_ClosePage(page);
    }
    return null;
  }

  bool _hasData(OcrFont font, Uint8List bytes) => using((arena) {
    final size = arena<Size>();
    if (pdf.FPDFFont_GetFontData(font, nullptr, 0, size) == 0 ||
        size.value != bytes.length) {
      return false;
    }
    final data = arena<Uint8>(size.value);
    if (pdf.FPDFFont_GetFontData(font, data, size.value, size) == 0) {
      return false;
    }
    final actual = data.asTypedList(size.value);
    for (var i = 0; i < bytes.length; i++) {
      if (actual[i] != bytes[i]) return false;
    }
    return true;
  });

  Uint8List fontData(OcrFont font) => using((arena) {
    final size = arena<Size>();
    if (pdf.FPDFFont_GetFontData(font, nullptr, 0, size) == 0 ||
        size.value == 0) {
      ocrFailure('Cannot read embedded OCR font');
    }
    final bytes = arena<Uint8>(size.value);
    if (pdf.FPDFFont_GetFontData(font, bytes, size.value, size) == 0) {
      ocrFailure('Cannot read embedded OCR font');
    }
    return Uint8List.fromList(bytes.asTypedList(size.value));
  });

  OcrFont loadFont(OcrDocument doc, Uint8List bytes) => using((arena) {
    if (bytes.isEmpty) ocrFailure('Missing OCR font bytes');
    final data = arena<Uint8>(bytes.length);
    data.asTypedList(bytes.length).setAll(0, bytes);
    final font = pdf.FPDFText_LoadFont(
      doc,
      data,
      bytes.length,
      FPDF_FONT_TRUETYPE,
      1,
    );
    if (font == nullptr) ocrFailure('Cannot load OCR font');
    return font;
  });

  List<OcrObject> invisibleObjects(OcrPdfPage page) =>
      objects(page).where(_invisibleText).toList();

  bool remove(OcrPdfPage page, {List<OcrObject>? objectsToRemove}) {
    final removed = objectsToRemove ?? objects(page).where(marked).toList();
    for (final object in removed) {
      if (pdf.FPDFPage_RemoveObject(page, object) == 0) {
        ocrFailure('Cannot remove invisible text');
      }
      pdf.FPDFPageObj_Destroy(object);
    }
    return removed.isNotEmpty;
  }

  void generate(OcrPdfPage page) {
    if (pdf.FPDFPage_GenerateContent(page) == 0) {
      ocrFailure('Cannot regenerate OCR page content');
    }
  }

  bool write(
    OcrDocument doc,
    OcrPdfPage page,
    OcrFont font,
    FontMetrics metrics,
    OcrPage batch,
  ) {
    return using((arena) {
      final bounds = arena<FS_RECTF_>();
      if (pdf.FPDF_GetPageBoundingBox(page, bounds) == 0) {
        ocrFailure('Cannot read OCR page bounds');
      }
      final transform = PageTransform(
        cropBox: PdfRect(
          bounds.ref.left,
          bounds.ref.bottom,
          bounds.ref.right,
          bounds.ref.top,
        ),
        rotation: pdf.FPDFPage_GetRotation(page) * 90,
      );
      final (viewWidth, viewHeight) = transform.viewSize;
      PdfPoint point(int x, int y) => transform.toUser(
        x * viewWidth / batch.width,
        y * viewHeight / batch.height,
      );
      final glyphWidth = arena<Float>();
      final supported = <int, bool>{};
      var changed = false;
      for (final word in batch.words) {
        final text = String.fromCharCodes(
          word.text.trim().runes.where(
            (rune) => supported.putIfAbsent(
              rune,
              () =>
                  metrics.has(rune) &&
                  pdf.FPDFFont_GetGlyphWidth(font, rune, 12, glyphWidth) != 0,
            ),
          ),
        );
        if (text.trim().isEmpty) continue;
        final (x, y) = (word.left, word.top);
        // Clockwise from where upright text starts.
        final corners = [
          point(x, y + word.height),
          point(x, y),
          point(x + word.width, y),
          point(x + word.width, y + word.height),
        ];
        final base = corners[word.turns % 4];
        final up = corners[(word.turns + 1) % 4];
        final right = corners[(word.turns + 3) % 4];
        changed =
            _insert(doc, page, font, text, 12, (object, scratch) {
              final edges = scratch<Float>(4);
              if (pdf.FPDFPageObj_GetBounds(
                    object,
                    edges,
                    edges + 1,
                    edges + 2,
                    edges + 3,
                  ) ==
                  0) {
                ocrFailure('Cannot measure OCR word');
              }
              final w = edges[2] - edges[0];
              final h = edges[3] - edges[1];
              if (w <= 0 || h <= 0) return null;
              final a = (right.x - base.x) / w;
              final b = (right.y - base.y) / w;
              final c = (up.x - base.x) / h;
              final d = (up.y - base.y) / h;
              return [
                a,
                b,
                c,
                d,
                base.x - a * edges[0] - c * edges[1],
                base.y - b * edges[0] - d * edges[1],
              ];
            }) ||
            changed;
      }
      return changed;
    });
  }

  bool _insert(
    OcrDocument doc,
    OcrPdfPage page,
    OcrFont font,
    String text,
    double size,
    List<double>? Function(OcrObject, Arena) matrix,
  ) {
    return using((arena) {
      final object = pdf.FPDFPageObj_CreateTextObj(doc, font, size);
      if (object == nullptr) ocrFailure('Cannot create OCR word');
      var inserted = false;
      try {
        if (pdf.FPDFText_SetText(
                  object,
                  text.toNativeUtf16(allocator: arena).cast(),
                ) ==
                0 ||
            pdf.FPDFTextObj_SetTextRenderMode(object, _invisible) == 0) {
          ocrFailure('Cannot encode OCR word');
        }
        final values = matrix(object, arena);
        if (values == null) return false;
        final m = arena<FS_MATRIX_>();
        m.ref
          ..a = values[0]
          ..b = values[1]
          ..c = values[2]
          ..d = values[3]
          ..e = values[4]
          ..f = values[5];
        final mark = pdf.FPDFPageObj_AddMark(
          object,
          _mark.toNativeUtf8(allocator: arena).cast(),
        );
        if (mark == nullptr || pdf.FPDFPageObj_SetMatrix(object, m) == 0) {
          ocrFailure('Cannot mark OCR word');
        }
        // PDFium extraction can merge or suppress overlapping words. Keep
        // the encoded input on the mark so page undo can reproduce each one.
        final utf8 = text.toNativeUtf8(allocator: arena);
        if (pdf.FPDFPageObjMark_SetBlobParam(
              doc,
              object,
              mark,
              _wordKey.toNativeUtf8(allocator: arena).cast(),
              utf8.cast(),
              utf8.length,
            ) ==
            0) {
          ocrFailure('Cannot store OCR word for page restoration');
        }
        pdf.FPDFPage_InsertObject(page, object);
        inserted = true;
        return true;
      } finally {
        if (!inserted) pdf.FPDFPageObj_Destroy(object);
      }
    });
  }

  List<StoredOcrWord> read(OcrPdfPage page, {bool forRestore = false}) {
    final markedObjects = objects(page).where(marked).toList();
    if (markedObjects.isEmpty) return [];
    final textPage = pdf.FPDFText_LoadPage(page);
    if (textPage == nullptr) ocrFailure('Cannot read OCR words');
    try {
      return [
        for (final object in markedObjects)
          using((arena) {
            final word =
                (forRestore ? _markedWord(object, arena) : null) ??
                _extractedWord(object, textPage, arena);
            final matrix = arena<FS_MATRIX_>();
            final size = arena<Float>();
            if (pdf.FPDFPageObj_GetMatrix(object, matrix) == 0 ||
                pdf.FPDFTextObj_GetFontSize(object, size) == 0) {
              ocrFailure('Cannot read OCR word geometry');
            }
            final m = matrix.ref;
            return (
              text: word,
              size: size.value,
              matrix: [m.a, m.b, m.c, m.d, m.e, m.f],
            );
          }),
      ];
    } finally {
      pdf.FPDFText_ClosePage(textPage);
    }
  }

  String? _markedWord(OcrObject object, Arena arena) {
    final mark = _doxaMark(object);
    final key = _wordKey.toNativeUtf8(allocator: arena).cast<Char>();
    final size = arena<UnsignedLong>();
    if (pdf.FPDFPageObjMark_GetParamBlobValue(mark, key, nullptr, 0, size) ==
            0 ||
        size.value == 0) {
      return null;
    }
    final buffer = arena<UnsignedChar>(size.value);
    if (pdf.FPDFPageObjMark_GetParamBlobValue(
          mark,
          key,
          buffer,
          size.value,
          size,
        ) ==
        0) {
      ocrFailure('Cannot read the stored OCR word');
    }
    return buffer.cast<Utf8>().toDartString(length: size.value);
  }

  String _extractedWord(
    OcrObject object,
    Pointer<fpdf_textpage_t__> page,
    Arena arena,
  ) {
    final length = pdf.FPDFTextObj_GetText(object, page, nullptr, 0);
    if (length < 2) ocrFailure('Cannot read OCR word');
    final text = arena<UnsignedShort>(length ~/ 2);
    if (pdf.FPDFTextObj_GetText(object, page, text, length) != length) {
      ocrFailure('Cannot read OCR word');
    }
    return text.cast<Utf16>().toDartString();
  }

  void restore(
    OcrDocument doc,
    OcrPdfPage page,
    OcrFont font,
    List<StoredOcrWord> words,
  ) {
    for (final word in words) {
      _insert(doc, page, font, word.text, word.size, (_, _) => word.matrix);
    }
  }
}
