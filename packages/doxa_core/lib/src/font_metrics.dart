// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:typed_data';

/// Metrics read from a TrueType or OpenType font, as fractions of the font size.
final class FontMetrics {
  FontMetrics._(
    this._unitsPerEm,
    this.ascent,
    this.descent,
    this._numGlyphs,
    this._numberOfHMetrics,
    this._data,
    this._hmtxOffset,
    this._cmap,
  );

  /// Ascender line above the baseline, as a fraction of the font size.
  final double ascent;

  /// Descender line below the baseline (negative), as a fraction of the size.
  final double descent;

  final int _unitsPerEm;
  final int _numGlyphs;
  final int _numberOfHMetrics;
  final _SafeData _data;
  final int _hmtxOffset;
  final _Cmap _cmap;

  /// Reads the metrics of the first font in [bytes].
  ///
  /// Throws [FormatException] if [bytes] are not a usable TrueType/OpenType
  /// font; hostile offsets and counts are checked before any read.
  static FontMetrics parse(Uint8List bytes) {
    final d = _SafeData(bytes);
    return _parse(d, _fontTables(d));
  }

  static FontMetrics _parse(_SafeData d, Map<int, _Span> tables) {
    _Span requireTable(int tag) {
      final span = tables[tag];
      if (span == null) throw const FormatException('Missing font table');
      return span;
    }

    final head = requireTable(_headTag);
    if (head.length < 54) throw const FormatException('Truncated head table');
    final unitsPerEm = d.u16(head.offset + 18);
    if (unitsPerEm == 0) throw const FormatException('Invalid unitsPerEm');

    final maxp = requireTable(_maxpTag);
    if (maxp.length < 6) throw const FormatException('Truncated maxp table');
    final numGlyphs = d.u16(maxp.offset + 4);
    if (numGlyphs == 0) throw const FormatException('Font has no glyphs');

    final hhea = requireTable(_hheaTag);
    if (hhea.length < 36) throw const FormatException('Truncated hhea table');
    final ascender = d.i16(hhea.offset + 4);
    final descender = d.i16(hhea.offset + 6);
    final numberOfHMetrics = d.u16(hhea.offset + 34);
    if (numberOfHMetrics == 0 || numberOfHMetrics > numGlyphs) {
      throw const FormatException('Invalid horizontal metric count');
    }

    final hmtx = requireTable(_hmtxTag);
    if (hmtx.length < 4 * numberOfHMetrics) {
      throw const FormatException('Truncated hmtx table');
    }

    final cmapSpan = requireTable(_cmapTag);
    if (cmapSpan.length < 4) {
      throw const FormatException('Truncated cmap table');
    }
    final cmapCount = d.u16(cmapSpan.offset + 2);
    if (cmapCount > (cmapSpan.length - 4) ~/ 8) {
      throw const FormatException('Truncated cmap directory');
    }

    _Cmap? format12;
    _Cmap? format4;
    final cmapEnd = cmapSpan.offset + cmapSpan.length;
    for (var i = 0; i < cmapCount; i++) {
      final record = cmapSpan.offset + 4 + 8 * i;
      final platform = d.u16(record);
      final encoding = d.u16(record + 2);
      final subOffset = d.u32(record + 4);
      if (subOffset > cmapSpan.length - 2) {
        throw const FormatException('Cmap subtable outside table');
      }
      final sub = cmapSpan.offset + subOffset;
      final format = d.u16(sub);
      final unicode =
          platform == 0 || (platform == 3 && (encoding == 1 || encoding == 10));
      if (!unicode) continue;
      try {
        if (format == 12 && format12 == null) {
          format12 = _parseCmap12(d, sub, cmapEnd);
        } else if (format == 4 && format4 == null) {
          format4 = _parseCmap4(d, sub, cmapEnd);
        }
      } on FormatException {
        // Large fonts can have a format 4 whose 16-bit length overflowed;
        // the font still works through another subtable.
      }
    }
    final cmap = format12 ?? format4;
    if (cmap == null) throw const FormatException('No Unicode cmap subtable');

    return FontMetrics._(
      unitsPerEm,
      ascender.abs() / unitsPerEm,
      -descender.abs() / unitsPerEm,
      numGlyphs,
      numberOfHMetrics,
      d,
      hmtx.offset,
      cmap,
    );
  }

  /// The family of an upright regular face with Latin letters, or null
  /// when unsuitable. Collections are excluded because the two renderers
  /// must agree on which face to use.
  static String? regularFamily(Uint8List bytes) {
    try {
      final d = _SafeData(bytes);
      final tables = _fontTables(d, collections: false);
      final head = tables[_headTag];
      final os2 = tables[0x4F532F32]; // OS/2
      final name = tables[0x6E616D65];
      if (head == null ||
          head.length < 54 ||
          os2 == null ||
          os2.length < 64 ||
          name == null ||
          d.u16(head.offset + 44) & 3 != 0 ||
          d.u16(os2.offset + 4) != 400 ||
          d.u16(os2.offset + 62) & 0x221 != 0) {
        return null;
      }
      final variations = tables[0x66766172]; // fvar
      if (variations != null && !_regularDefault(d, variations)) return null;
      final metrics = _parse(d, tables);
      // A symbol font can map individual Latin code points to symbols.
      for (var letter = 0x41; letter <= 0x5A; letter++) {
        if (!metrics.has(letter) || !metrics.has(letter + 32)) return null;
      }
      return _familyName(d, name);
    } on FormatException {
      return null;
    }
  }

  /// Advance width of [rune] as a fraction of the font size.
  ///
  /// Missing runes use the advance of glyph 0.
  double advance(int rune) {
    final glyph = glyphIndex(rune);
    final index = glyph < _numberOfHMetrics ? glyph : _numberOfHMetrics - 1;
    return _data.u16(_hmtxOffset + 4 * index) / _unitsPerEm;
  }

  /// The outline's glyph index, or zero for the missing glyph.
  int glyphIndex(int rune) {
    if (rune < 0 || rune > 0x10FFFF) return 0;
    final glyph = _cmap.glyph(rune);
    return glyph > 0 && glyph < _numGlyphs ? glyph : 0;
  }

  bool has(int rune) => glyphIndex(rune) != 0;

  int get unitsPerEm => _unitsPerEm;
}

Map<int, _Span> _fontTables(_SafeData d, {bool collections = true}) {
  if (d.length < 4) throw const FormatException('Font is too short');

  var offset = 0;
  if (d.u32(0) == _ttcfTag) {
    if (!collections) throw const FormatException('Font collection');
    if (d.length < 16) {
      throw const FormatException('Truncated font collection');
    }
    final version = d.u32(4);
    if (version != 0x00010000 && version != 0x00020000) {
      throw const FormatException('Unknown font collection version');
    }
    final numFonts = d.u32(8);
    if (numFonts == 0 || numFonts > (d.length - 12) ~/ 4) {
      throw const FormatException('Invalid font collection count');
    }
    offset = d.u32(12);
  }

  if (offset > d.length - 12) {
    throw const FormatException('Truncated sfnt header');
  }
  final sfnt = d.u32(offset);
  if (sfnt != _trueTypeTag &&
      sfnt != _ottoTag &&
      sfnt != _trueTag &&
      sfnt != _typ1Tag) {
    throw const FormatException('Unknown sfnt version');
  }
  final numTables = d.u16(offset + 4);
  if (numTables > (d.length - offset - 12) ~/ 16) {
    throw const FormatException('Truncated table directory');
  }

  final tables = <int, _Span>{};
  for (var i = 0; i < numTables; i++) {
    final record = offset + 12 + 16 * i;
    final tag = d.u32(record);
    final tableOffset = d.u32(record + 8);
    final tableLength = d.u32(record + 12);
    if (tableOffset > d.length || tableLength > d.length - tableOffset) {
      throw const FormatException('Table outside font data');
    }
    tables[tag] = _Span(tableOffset, tableLength);
  }

  return tables;
}

// OpenType fvar: axis defaults are signed 16.16 values.
bool _regularDefault(_SafeData d, _Span table) {
  final base = table.offset;
  if (table.length < 16 || d.u32(base) != 0x00010000) return false;
  final start = d.u16(base + 4);
  final count = d.u16(base + 8);
  final size = d.u16(base + 10);
  if (start < 16 ||
      start > table.length ||
      size < 20 ||
      count > (table.length - start) ~/ size) {
    return false;
  }
  for (var i = 0; i < count; i++) {
    final axis = base + start + i * size;
    final tag = d.u32(axis);
    final value = d.u32(axis + 8);
    if ((tag == 0x77676874 && value != 400 << 16) || // wght
        ((tag == 0x6974616C || tag == 0x736C6E74) && value != 0)) {
      // ital, slnt
      return false;
    }
  }
  return true;
}

// OpenType name: prefer typographic family (16) over legacy family (1),
// and the English Windows record over other Unicode records of that kind.
String? _familyName(_SafeData d, _Span table) {
  final base = table.offset;
  if (table.length < 6 || d.u16(base) > 1) return null;
  final count = d.u16(base + 2);
  final storage = d.u16(base + 4);
  if (storage < 6 + count * 12 || storage > table.length) return null;
  String? family;
  var best = 0;
  for (var i = 0; i < count; i++) {
    final record = base + 6 + i * 12;
    final platform = d.u16(record);
    final encoding = d.u16(record + 2);
    final name = d.u16(record + 6);
    final windows = platform == 3 && (encoding == 1 || encoding == 10);
    if ((!windows && platform != 0) || (name != 1 && name != 16)) continue;
    final english = windows && d.u16(record + 4) & 0x3FF == 9;
    final rank = (name == 16 ? 3 : 1) + (english ? 1 : 0);
    if (rank <= best) continue;
    final length = d.u16(record + 8);
    final start = storage + d.u16(record + 10);
    if (length == 0 ||
        length.isOdd ||
        length > 512 ||
        start + length > table.length) {
      continue;
    }
    final value = String.fromCharCodes([
      for (var j = 0; j < length; j += 2) d.u16(base + start + j),
    ]).trim();
    if (value.isEmpty ||
        value.runes.any(
          (rune) =>
              rune < 32 ||
              (rune >= 0x7F && rune <= 0x9F) ||
              rune == 0xFFFD ||
              (rune >= 0x202A && rune <= 0x202E) ||
              (rune >= 0x2066 && rune <= 0x2069),
        )) {
      continue;
    }
    family = value;
    best = rank;
  }
  return family;
}

final class _SafeData {
  _SafeData(Uint8List bytes) : _data = ByteData.sublistView(bytes);

  final ByteData _data;

  int get length => _data.lengthInBytes;

  void _need(int offset, int count) {
    if (offset < 0 || count < 0 || offset > length || count > length - offset) {
      throw const FormatException('Font data is truncated');
    }
  }

  int u16(int offset) {
    _need(offset, 2);
    return _data.getUint16(offset);
  }

  int i16(int offset) {
    _need(offset, 2);
    return _data.getInt16(offset);
  }

  int u32(int offset) {
    _need(offset, 4);
    return _data.getUint32(offset);
  }
}

final class _Span {
  const _Span(this.offset, this.length);

  final int offset;
  final int length;
}

abstract interface class _Cmap {
  int glyph(int rune);
}

_Cmap12 _parseCmap12(_SafeData d, int sub, int cmapEnd) {
  if (sub > cmapEnd - 16) throw const FormatException('Truncated cmap 12');
  final length = d.u32(sub + 4);
  if (length < 16 || length > cmapEnd - sub) {
    throw const FormatException('Invalid cmap 12 length');
  }
  final numGroups = d.u32(sub + 12);
  if (numGroups > (length - 16) ~/ 12) {
    throw const FormatException('Truncated cmap 12 groups');
  }
  return _Cmap12(d, sub, numGroups);
}

_Cmap4 _parseCmap4(_SafeData d, int sub, int cmapEnd) {
  if (sub > cmapEnd - 16) throw const FormatException('Truncated cmap 4');
  final length = d.u16(sub + 2);
  if (length < 16 || length > cmapEnd - sub) {
    throw const FormatException('Invalid cmap 4 length');
  }
  final segCountX2 = d.u16(sub + 6);
  if (segCountX2 == 0 || segCountX2.isOdd) {
    throw const FormatException('Invalid cmap 4 segment count');
  }
  final segCount = segCountX2 >> 1;
  if (segCount > (length - 16) ~/ 8) {
    throw const FormatException('Truncated cmap 4 segments');
  }
  return _Cmap4(d, sub, length, segCount);
}

final class _Cmap4 implements _Cmap {
  _Cmap4(this._data, this._offset, this._length, this._segCount);

  final _SafeData _data;
  final int _offset;
  final int _length;
  final int _segCount;

  int get _endBase => _offset + 14;
  int get _startBase => _offset + 16 + 2 * _segCount;
  int get _deltaBase => _offset + 16 + 4 * _segCount;
  int get _rangeBase => _offset + 16 + 6 * _segCount;
  int get _subEnd => _offset + _length;

  @override
  int glyph(int rune) {
    if (rune < 0 || rune > 0xFFFF) return 0;
    var lo = 0;
    var hi = _segCount - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final end = _data.u16(_endBase + 2 * mid);
      if (rune > end) {
        lo = mid + 1;
        continue;
      }
      if (mid > 0 && rune <= _data.u16(_endBase + 2 * (mid - 1))) {
        hi = mid - 1;
        continue;
      }
      final start = _data.u16(_startBase + 2 * mid);
      if (rune < start) return 0;
      final delta = _data.i16(_deltaBase + 2 * mid);
      final rangeOffset = _data.u16(_rangeBase + 2 * mid);
      if (rangeOffset == 0) return (rune + delta) & 0xFFFF;
      final entry = _rangeBase + 2 * mid;
      final address = entry + rangeOffset + 2 * (rune - start);
      if (address < entry || address + 2 > _subEnd) return 0;
      final gid = _data.u16(address);
      if (gid == 0) return 0;
      return (gid + delta) & 0xFFFF;
    }
    return 0;
  }
}

final class _Cmap12 implements _Cmap {
  _Cmap12(this._data, this._offset, this._numGroups);

  final _SafeData _data;
  final int _offset;
  final int _numGroups;

  int get _groupsBase => _offset + 16;

  @override
  int glyph(int rune) {
    if (rune < 0) return 0;
    var lo = 0;
    var hi = _numGroups - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final base = _groupsBase + 12 * mid;
      final start = _data.u32(base);
      final end = _data.u32(base + 4);
      if (rune < start) {
        hi = mid - 1;
      } else if (rune > end) {
        lo = mid + 1;
      } else {
        final gid = _data.u32(base + 8) + (rune - start);
        return gid < 0 || gid > 0xFFFFFFFF ? 0 : gid;
      }
    }
    return 0;
  }
}

const int _ttcfTag = 0x74746366;
const int _trueTypeTag = 0x00010000;
const int _ottoTag = 0x4F54544F;
const int _trueTag = 0x74727565;
const int _typ1Tag = 0x74797031;
const int _headTag = 0x68656164;
const int _hheaTag = 0x68686561;
const int _hmtxTag = 0x686D7478;
const int _maxpTag = 0x6D617870;
const int _cmapTag = 0x636D6170;
