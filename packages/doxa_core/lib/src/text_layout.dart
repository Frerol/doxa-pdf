// SPDX-License-Identifier: GPL-3.0-or-later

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
}) {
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
  double Function(int rune) advance,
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
    glyphs.add(_Glyph(rune, i, next, advance(rune)));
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

bool _isCombining(int rune) {
  return (rune >= 0x0300 && rune <= 0x036F) ||
      (rune >= 0x1AB0 && rune <= 0x1AFF) ||
      (rune >= 0x20D0 && rune <= 0x20FF);
}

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

final class _Glyph {
  const _Glyph(this.rune, this.start, this.end, this.width);

  final int rune;
  final int start;
  final int end;
  final double width;
}
