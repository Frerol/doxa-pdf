// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:doxa_core/doxa_core.dart';
import 'package:ffi/ffi.dart';
import 'package:pdfium_ffi/pdfium_ffi.dart';

import '../api/types.dart';

const textBoxKey = 'DoxaTextBox';

/// How Doxa's own appearance streams start: [appearanceState], then the
/// line that places the box. Files from before 1.0.0-alpha.3 have the
/// state in opaque boxes too.
final textBoxPlacement = RegExp(r'^(?:/GS gs\n)?[-0-9. ]+ cm\n');

/// What an appearance stream starts with to apply [opacity], on a line of
/// its own. PDFium gives the stream its `/GS` resource only when the
/// annotation is translucent; naming it in an opaque one is an error.
String appearanceState(double opacity) =>
    (opacity.clamp(0.0, 1.0) * 255).round() == 255 ? '' : '/GS gs\n';

typedef TextBoxAppearance = ({
  PdfRect rect,
  String stream,
  String defaultAppearance,
});

/// What of [box] its appearance depends on, as kept in the PDF.
String textBoxData(TextBoxAnnotation box) => jsonEncode(
  AnnotationJson.encode(box)
    ..remove('id')
    ..remove('page')
    ..remove('rect')
    ..remove('flags')
    ..remove('modified')
    ..remove('author')
    ..remove('byDoxa')
    ..remove('subtype'),
);

/// The appearances of boxes that were changed, deleted or rebuilt. They are
/// written again as they were, so a box whose font is not on this device
/// survives an undo, or a change to another annotation of its page.
final class KeptTextBoxes {
  /// Enough for any undo in practice, at a few kilobytes each.
  static const _limit = 500;

  final _kept = <String, ({String defaultAppearance, String body})>{};

  static String _key(TextBoxAnnotation box) => '${box.id} ${textBoxData(box)}';

  void keep(
    TextBoxAnnotation box,
    ({String defaultAppearance, String stream}) appearance,
  ) {
    final stream = appearance.stream;
    final placed = textBoxPlacement.firstMatch(stream);
    if (placed == null) return;
    final key = _key(box);
    _kept
      ..remove(key)
      ..[key] = (
        defaultAppearance: appearance.defaultAppearance,
        body: stream.substring(placed.end),
      );
    if (_kept.length > _limit) _kept.remove(_kept.keys.first);
  }

  /// The kept appearance of [box] at its present place, or null.
  TextBoxAppearance? of(TextBoxAnnotation box) {
    final kept = _kept[_key(box)];
    if (kept == null) return null;
    final rect = box.rect.normalized();
    return (
      rect: rect,
      stream:
          '${appearanceState(box.opacity)}'
          '${_placement(rect, box.rotation)}\n${kept.body}',
      defaultAppearance: kept.defaultAppearance,
    );
  }
}

/// Maps the upright box, its lower left corner at the origin, onto [rect].
String _placement(PdfRect rect, int rotation) {
  final (turn, x, y) = switch (rotation) {
    0 => ('1 0 0 1', rect.left, rect.bottom),
    1 => ('0 1 -1 0', rect.right, rect.bottom),
    2 => ('-1 0 0 -1', rect.right, rect.top),
    3 => ('0 -1 1 0', rect.left, rect.top),
    _ => throw ArgumentError.value(rotation, 'rotation'),
  };
  return '$turn ${_num(x)} ${_num(y)} cm';
}

typedef _Font = ({
  Pointer<fpdf_document_t__> document,
  Pointer<fpdf_font_t__> handle,
  FontMetrics metrics,
});

/// Uses separate font documents because PDFium's font loader creates
/// indirect objects even if the font is never used in that document.
final class TextBoxFonts {
  TextBoxFonts(this._pdf);

  final PdfiumBindings _pdf;
  final _fonts = <String, _Font>{};

  void add(String family, Uint8List bytes) {
    final copy = Uint8List.fromList(bytes);
    final FontMetrics metrics;
    try {
      metrics = FontMetrics.parse(copy);
    } on FormatException catch (error) {
      throw PdfEngineException(EngineErrorKind.unsupportedEdit, error.message);
    }
    final document = _pdf.FPDF_CreateNewDocument();
    if (document == nullptr) {
      throw const PdfEngineException(
        EngineErrorKind.documentError,
        'Cannot create font document',
      );
    }
    final handle = using((arena) {
      final data = arena<Uint8>(copy.length)
        ..asTypedList(copy.length).setAll(0, copy);
      final type = ByteData.sublistView(copy).getUint32(0) == 0x4F54544F
          ? FPDF_FONT_TYPE1
          : FPDF_FONT_TRUETYPE;
      return _pdf.FPDFText_LoadFont(document, data, copy.length, type, 1);
    });
    if (handle == nullptr) {
      _pdf.FPDF_CloseDocument(document);
      throw const PdfEngineException(
        EngineErrorKind.unsupportedEdit,
        'Cannot load text box font',
      );
    }
    if (_fonts[family] case final previous?) _close(previous);
    _fonts[family] = (document: document, handle: handle, metrics: metrics);
  }

  void close() {
    for (final font in _fonts.values) {
      _close(font);
    }
    _fonts.clear();
  }

  void _close(_Font font) {
    _pdf.FPDFFont_Close(font.handle);
    _pdf.FPDF_CloseDocument(font.document);
  }

  TextBoxAppearance build(TextBoxAnnotation box) => using((arena) {
    final source = [for (final family in box.fontOrder) ?_fonts[family]];
    if (source.isEmpty) {
      throw const PdfEngineException(
        EngineErrorKind.unsupportedEdit,
        'No registered font for text box',
      );
    }
    final layout = layoutTextBox(
      box.text,
      fontSize: box.fontSize,
      width: box.boxWidth,
      fonts: [for (final font in source) font.metrics],
    );
    final r = box.rect.normalized();
    final w = layout.width, h = layout.height;
    // The box grows from the corner where its text starts.
    final rect = switch (box.rotation) {
      0 => PdfRect(r.left, r.top - h, r.left + w, r.top),
      1 => PdfRect(r.left, r.bottom, r.left + h, r.bottom + w),
      2 => PdfRect(r.right - w, r.bottom, r.right, r.bottom + h),
      3 => PdfRect(r.right - h, r.top - w, r.right, r.top),
      _ => throw ArgumentError.value(box.rotation, 'rotation'),
    };
    final stream = StringBuffer(appearanceState(box.opacity))
      ..writeln(_placement(rect, box.rotation));
    if (box.backgroundColor case final background?) {
      stream.writeln('${_rgb(background)} 0 0 ${_num(w)} ${_num(h)} re f');
    }
    final color = _rgb(box.color ?? 0);
    stream.writeln(color);
    final paths = <(int, int), String>{};
    final x = arena<Float>(), y = arena<Float>();
    for (final line in layout.lines) {
      for (final run in line.runs) {
        final index = run.fontIndex;
        final em = source[index].metrics.unitsPerEm;
        final scale = (box.fontSize / em).toStringAsFixed(9);
        for (final glyph in run.glyphs) {
          final code = glyph.glyph == 0 ? 0 : glyph.rune;
          final path = paths.putIfAbsent(
            (index, code),
            () => code == 0
                ? _missing(em)
                : _outline(source[index].handle, code, em, x, y),
          );
          if (path.isEmpty) continue;
          stream
            ..writeln(
              'q $scale 0 0 $scale ${_num(glyph.x)} ${_num(h - line.baseline)} cm',
            )
            ..write(path)
            ..writeln('f Q');
        }
      }
    }
    // ISO 32000-2 Table 122: the fixed-pitch and serif descriptor flags.
    final flags = _pdf.FPDFFont_GetFlags(source.first.handle);
    final standard = flags & 1 != 0
        ? 'Courier'
        : flags & 2 != 0
        ? 'Times-Roman'
        : 'Helvetica';
    return (
      rect: rect,
      stream: stream.toString(),
      defaultAppearance: '/$standard ${_num(box.fontSize)} Tf $color',
    );
  });

  String _outline(
    Pointer<fpdf_font_t__> font,
    int code,
    int em,
    Pointer<Float> x,
    Pointer<Float> y,
  ) {
    final path = _pdf.FPDFFont_GetGlyphPath(font, code, 1);
    if (path == nullptr) return '';
    final count = _pdf.FPDFGlyphPath_CountGlyphSegments(path);
    final output = StringBuffer();
    Pointer<fpdf_pathsegment_t> writePoint(int index) {
      final segment = _pdf.FPDFGlyphPath_GetGlyphPathSegment(path, index);
      if (_pdf.FPDFPathSegment_GetPoint(segment, x, y) == 0) {
        throw const PdfEngineException(
          EngineErrorKind.documentError,
          'Cannot read glyph path',
        );
      }
      output.write('${(x.value * em).round()} ${(y.value * em).round()} ');
      return segment;
    }

    for (var i = 0; i < count; i++) {
      var segment = writePoint(i);
      switch (_pdf.FPDFPathSegment_GetType(segment)) {
        case FPDF_SEGMENT_MOVETO:
          output.writeln('m');
        case FPDF_SEGMENT_LINETO:
          output.writeln('l');
        case FPDF_SEGMENT_BEZIERTO:
          // PDFium reports the two control points and the end separately.
          writePoint(++i);
          segment = writePoint(++i);
          output.writeln('c');
      }
      if (_pdf.FPDFPathSegment_GetClose(segment) != 0) output.writeln('h');
    }
    return output.toString();
  }
}

/// The frame of a [missingLetter]: the inner edge runs the other way round,
/// so the nonzero rule leaves it open.
String _missing(int em) {
  int at(double value) => (value * em).round();
  const m = missingLetter;
  final (l, r, t, w) = (at(m.left), at(m.right), at(m.height), at(m.line));
  return '$l 0 m $r 0 l $r $t l $l $t l h\n'
      '${l + w} $w m ${l + w} ${t - w} l ${r - w} ${t - w} l ${r - w} $w l h\n';
}

String _num(double value) => value.toStringAsFixed(4);

String _rgb(int rgb) =>
    '${_num((rgb >> 16 & 255) / 255)} '
    '${_num((rgb >> 8 & 255) / 255)} '
    '${_num((rgb & 255) / 255)} rg';
