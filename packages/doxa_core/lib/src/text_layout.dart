// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'font_metrics.dart';

/// One wrapped line as UTF-16 offsets into the source text.
final class TextLine {
  const TextLine({required this.start, required this.end, required this.width});

  /// First UTF-16 code unit of the line in the source text.
  final int start;

  /// One past the last UTF-16 code unit, without trailing spaces or breaks.
  final int end;

  /// Sum of the advances of the line's characters, without trailing spaces.
  final double width;
}

/// Breaks [text] into lines no wider than [width], in units of the font size.
///
/// [advance] returns a rune's width as a fraction of the font size.
List<TextLine> breakLines(
  String text, {
  required double width,
  required double Function(int rune) advance,
}) => _breakLines(text, width, (rune, _) => advance(rune));

List<TextLine> _breakLines(
  String text,
  double width,
  double Function(int rune, int offset) advance,
) {
  final lines = <TextLine>[];
  var paragraphStart = 0;
  var i = 0;
  while (i < text.length) {
    final unit = text.codeUnitAt(i);
    if (unit == 0x0A || unit == 0x0D) {
      _layoutParagraph(text, paragraphStart, i, width, advance, lines);
      if (unit == 0x0D &&
          i + 1 < text.length &&
          text.codeUnitAt(i + 1) == 0x0A) {
        i += 2;
      } else {
        i += 1;
      }
      paragraphStart = i;
    } else {
      i += 1;
    }
  }
  _layoutParagraph(text, paragraphStart, text.length, width, advance, lines);
  return lines;
}

void _layoutParagraph(
  String text,
  int start,
  int end,
  double width,
  double Function(int rune, int offset) advance,
  List<TextLine> lines,
) {
  if (start == end) {
    lines.add(TextLine(start: start, end: start, width: 0));
    return;
  }

  final glyphs = <_Glyph>[];
  var i = start;
  while (i < end) {
    final unit = text.codeUnitAt(i);
    var rune = unit;
    var next = i + 1;
    if (unit >= 0xD800 && unit <= 0xDBFF && i + 1 < end) {
      final low = text.codeUnitAt(i + 1);
      if (low >= 0xDC00 && low <= 0xDFFF) {
        rune = 0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00);
        next = i + 2;
      }
    }
    glyphs.add(_Glyph(rune, i, next, advance(rune, i)));
    i = next;
  }

  final prefix = List<double>.filled(glyphs.length + 1, 0);
  for (var k = 0; k < glyphs.length; k++) {
    prefix[k + 1] = prefix[k] + glyphs[k].width;
  }

  final segmentEnds = <int>[];
  for (var k = 0; k < glyphs.length; k++) {
    // A mark on a space or a hyphen stays with it.
    final marked = k + 1 < glyphs.length && _joinsPrevious(glyphs[k + 1].rune);
    if (_isBreakAfter(glyphs[k].rune) && !marked) {
      segmentEnds.add(k + 1);
    }
  }
  if (segmentEnds.isEmpty || segmentEnds.last < glyphs.length) {
    segmentEnds.add(glyphs.length);
  }

  void addLine(int from, int to, {bool allowEmpty = true}) {
    var trimEnd = to;
    while (trimEnd > from && _isSpaceOrTab(glyphs[trimEnd - 1].rune)) {
      trimEnd--;
    }
    if (!allowEmpty && trimEnd == from) return;
    final startOffset = glyphs[from].start;
    final endOffset = trimEnd > from ? glyphs[trimEnd - 1].end : startOffset;
    final lineWidth = trimEnd > from ? prefix[trimEnd] - prefix[from] : 0.0;
    lines.add(TextLine(start: startOffset, end: endOffset, width: lineWidth));
  }

  var segmentIndex = 0;
  var lineStart = 0;
  var lineEnd = 0;
  var lineTrimmedWidth = 0.0;
  var lineTrailingWidth = 0.0;

  while (segmentIndex < segmentEnds.length) {
    final subStart = lineEnd;
    final segEnd = segmentEnds[segmentIndex];

    final lastIsSpace = _isSpaceOrTab(glyphs[segEnd - 1].rune);
    final subTotal = prefix[segEnd] - prefix[subStart];
    final allSpace = segEnd - subStart == 1 && lastIsSpace;
    final trailingWidth = lastIsSpace ? glyphs[segEnd - 1].width : 0.0;
    final contentWidth = allSpace ? 0.0 : subTotal - trailingWidth;

    final double newTrimmedWidth;
    final double newTrailingWidth;
    if (allSpace) {
      newTrimmedWidth = lineTrimmedWidth;
      newTrailingWidth = lineTrailingWidth + subTotal;
    } else {
      newTrimmedWidth = lineTrimmedWidth + lineTrailingWidth + contentWidth;
      newTrailingWidth = trailingWidth;
    }

    if (newTrimmedWidth <= width) {
      lineTrimmedWidth = newTrimmedWidth;
      lineTrailingWidth = newTrailingWidth;
      lineEnd = segEnd;
      segmentIndex++;
      continue;
    }

    if (lineEnd > lineStart) {
      // Finish the current line and retry this segment on a fresh line.
      addLine(lineStart, lineEnd, allowEmpty: false);
      lineStart = lineEnd;
      lineTrimmedWidth = 0;
      lineTrailingWidth = 0;
      continue;
    }

    // The segment does not fit even on an empty line; split between clusters.
    var clusterStart = subStart;
    var prefixEnd = subStart;
    var clusterWidth = 0.0;
    var first = true;
    while (clusterStart < segEnd) {
      final clusterEnd = _clusterEnd(glyphs, clusterStart, segEnd);
      final nextWidth = prefix[clusterEnd] - prefix[clusterStart];
      if (!first && clusterWidth + nextWidth > width) break;
      clusterWidth += nextWidth;
      prefixEnd = clusterEnd;
      clusterStart = clusterEnd;
      first = false;
    }

    addLine(subStart, prefixEnd);
    var nextPos = prefixEnd;
    // Spaces after a forced break are trailing spaces of the finished line.
    while (nextPos < glyphs.length &&
        _isSpaceOrTab(glyphs[nextPos].rune) &&
        (nextPos + 1 == glyphs.length ||
            _canBreakBefore(glyphs, nextPos + 1))) {
      nextPos++;
    }
    lineStart = nextPos;
    lineEnd = nextPos;
    lineTrimmedWidth = 0;
    lineTrailingWidth = 0;
    while (segmentIndex < segmentEnds.length &&
        segmentEnds[segmentIndex] <= nextPos) {
      segmentIndex++;
    }
  }

  if (lineEnd > lineStart) {
    addLine(lineStart, lineEnd);
  }
}

int _clusterEnd(List<_Glyph> glyphs, int start, int limit) {
  var j = start + 1;
  while (j < limit && !_canBreakBefore(glyphs, j)) {
    j++;
  }
  return j;
}

bool _canBreakBefore(List<_Glyph> glyphs, int index) {
  if (_joinsPrevious(glyphs[index].rune)) return false;
  return glyphs[index - 1].rune != 0x200D;
}

bool _joinsPrevious(int rune) {
  return _isCombining(rune) || _isVariationSelector(rune) || rune == 0x200D;
}

final _combiningMark = RegExp(r'^\p{M}$', unicode: true);

bool _isCombining(int rune) =>
    rune >= 0x300 && _combiningMark.hasMatch(String.fromCharCode(rune));

bool _isVariationSelector(int rune) {
  return (rune >= 0x180B && rune <= 0x180D) ||
      rune == 0x180F ||
      (rune >= 0xFE00 && rune <= 0xFE0F) ||
      (rune >= 0xE0100 && rune <= 0xE01EF);
}

bool _isSpaceOrTab(int rune) => rune == 0x20 || rune == 0x09;

bool _isHyphen(int rune) {
  return rune == 0x2D || rune == 0x2010 || rune == 0x2013 || rune == 0x2014;
}

bool _isBreakAfter(int rune) => _isSpaceOrTab(rune) || _isHyphen(rune);

/// [rune]'s glyph, zero for a [missingLetter]. PDFium gives no outlines beyond
/// the basic plane, so the screen does not show those letters either.
int _glyphOf(FontMetrics font, int rune) =>
    rune > 0xFFFF ? 0 : font.glyphIndex(rune);

final class _Glyph {
  const _Glyph(this.rune, this.start, this.end, this.width);

  final int rune;
  final int start;
  final int end;
  final double width;
}

/// Glyph positions in a run, in points from the left edge of the box. The
/// glyph is zero for a [missingLetter].
typedef TextBoxGlyph = ({int rune, int glyph, double x});

/// A span in the source text (UTF-16 offsets) painted with one font.
typedef TextBoxRun = ({
  int fontIndex,
  int start,
  int end,
  double x,
  List<TextBoxGlyph> glyphs,
});

typedef TextBoxLine = ({double baseline, List<TextBoxRun> runs});
typedef TextBoxLayout = ({
  double width,
  double height,
  List<TextBoxLine> lines,
});

const textBoxPadding = 2.0;

/// The empty box for a letter no font has, in font sizes from its place on
/// the baseline: a frame [line] thick. Doxa draws it itself, because some
/// fonts have none and Flutter would take the letter from another font.
const missingLetter = (
  advance: 0.6,
  left: 0.08,
  right: 0.52,
  height: 0.7,
  line: 0.05,
);

/// Layout in points, with baselines measured down from the top of the box.
/// A fixed [width] includes padding. Oversize clusters still get a line.
TextBoxLayout layoutTextBox(
  String text, {
  required double fontSize,
  double? width,
  required List<FontMetrics> fonts,
}) {
  if (fonts.isEmpty ||
      !fontSize.isFinite ||
      fontSize <= 0 ||
      (width != null && (!width.isFinite || width <= 0))) {
    throw ArgumentError(
      'Text boxes need a font and positive finite dimensions',
    );
  }
  final selected = <int, ({int rune, int end, int font, double advance})>{};
  var font = 0;
  var offset = 0;
  for (final rune in text.runes) {
    final end = offset + (rune > 0xFFFF ? 2 : 1);
    if (!_joinsPrevious(rune)) {
      final found = fonts.indexWhere((metrics) => _glyphOf(metrics, rune) != 0);
      font = found < 0 ? 0 : found;
    }
    final metrics = fonts[font];
    final advance = switch (rune) {
      0x09 => 4 * metrics.advance(0x20),
      0x200D => 0.0,
      _ when _isVariationSelector(rune) => 0.0,
      _ when _glyphOf(metrics, rune) == 0 => missingLetter.advance,
      _ => metrics.advance(rune),
    };
    selected[offset] = (rune: rune, end: end, font: font, advance: advance);
    offset = end;
  }
  final lines = _breakLines(
    text,
    width == null
        ? double.infinity
        : math.max(0, width - 2 * textBoxPadding) / fontSize,
    (_, offset) => selected[offset]!.advance,
  );
  var naturalWidth = 0.0;
  final result = <TextBoxLine>[];
  for (final (i, line) in lines.indexed) {
    naturalWidth = math.max(naturalWidth, line.width * fontSize);
    final runs = <TextBoxRun>[];
    var x = textBoxPadding;
    var offset = line.start;
    while (offset < line.end) {
      final start = offset;
      final left = x;
      final font = selected[offset]!.font;
      final glyphs = <TextBoxGlyph>[];
      while (offset < line.end && selected[offset]!.font == font) {
        final item = selected[offset]!;
        final rune = item.rune;
        if (rune != 0x09 && rune != 0x200D && !_isVariationSelector(rune)) {
          glyphs.add((rune: rune, glyph: _glyphOf(fonts[font], rune), x: x));
        }
        x += item.advance * fontSize;
        offset = item.end;
      }
      runs.add((
        fontIndex: font,
        start: start,
        end: offset,
        x: left,
        glyphs: List.unmodifiable(glyphs),
      ));
    }
    // Fixed em spacing keeps a fallback from moving this or later lines.
    result.add((
      baseline: textBoxPadding + (1.1 + i * 1.4) * fontSize,
      runs: List.unmodifiable(runs),
    ));
  }
  return (
    width: width ?? naturalWidth + 2 * textBoxPadding,
    height: 2 * textBoxPadding + lines.length * 1.4 * fontSize,
    lines: List.unmodifiable(result),
  );
}
