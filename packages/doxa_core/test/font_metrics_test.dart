// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';
import 'dart:typed_data';

import 'package:doxa_core/doxa_core.dart';
import 'package:test/test.dart';

void main() {
  test(
    'FR-NOTE-003 reads metrics, prefers cmap 12 and falls back to glyph 0',
    () {
      final metrics = FontMetrics.parse(_buildFont());
      expect(metrics.ascent, closeTo(0.8, 1e-9));
      expect(metrics.descent, closeTo(-0.2, 1e-9));
      expect(metrics.descent, lessThan(0));

      expect(metrics.has(0x41), isTrue);
      expect(metrics.has(0x42), isFalse);
      expect(metrics.has(0x1F600), isTrue);

      // Format 12 wins over format 4: 'A' maps to glyph 2, not glyph 1.
      expect(metrics.advance(0x41), closeTo(0.7, 1e-9));
      expect(metrics.advance(0x69), closeTo(0.2, 1e-9));
      // Glyph 3 has no hmtx entry, so it uses the last one's advance.
      expect(metrics.advance(0x1F600), closeTo(0.7, 1e-9));
      expect(metrics.advance(0x42), closeTo(0.5, 1e-9));
      expect(metrics.advance(-1), closeTo(0.5, 1e-9));
    },
  );

  test('FR-NOTE-003 reads a format 4 subtable when there is no format 12', () {
    final metrics = FontMetrics.parse(_buildFont(includeFormat12: false));
    expect(metrics.advance(0x41), closeTo(0.2, 1e-9));
    expect(metrics.advance(0x69), closeTo(0.7, 1e-9));
    expect(metrics.has(0x1F600), isFalse);
    expect(metrics.advance(0x1F600), closeTo(0.5, 1e-9));
  });

  test(
    'FR-NOTE-003 a broken format 4 subtable does not hide a good format 12',
    () {
      final font = _buildFont();
      // The cmap is the first table: header, two records, then format 4.
      final cmap = ByteData.sublistView(font).getUint32(12 + 8);
      ByteData.sublistView(font).setUint16(cmap + 20 + 2, 0xFFFF);
      expect(FontMetrics.parse(font).advance(0x41), closeTo(0.7, 1e-9));
    },
  );

  test('FR-NOTE-003 uses the first font of a collection', () {
    final font = _buildFont();
    final ttc = Uint8List(20 + font.length);
    final data = ByteData.sublistView(ttc);
    data
      ..setUint32(0, 0x74746366)
      ..setUint32(4, 0x00010000)
      ..setUint32(8, 2)
      ..setUint32(12, 20)
      ..setUint32(16, 0xFFFFFFFF);
    ttc.setRange(20, ttc.length, font);
    // Table offsets in a collection are from the start of the collection.
    final source = ByteData.sublistView(font);
    final numTables = source.getUint16(4);
    for (var i = 0; i < numTables; i++) {
      final record = 12 + 16 * i;
      final tableOffset = source.getUint32(record + 8);
      data.setUint32(20 + record + 8, tableOffset + 20);
    }
    final metrics = FontMetrics.parse(ttc);
    expect(metrics.advance(0x41), closeTo(0.7, 1e-9));
  });

  test('FR-NOTE-003 every truncation throws FormatException or gives valid metrics', () {
    final font = _buildFont();
    for (var cut = 0; cut < font.length; cut++) {
      final bytes = Uint8List.sublistView(font, 0, cut);
      try {
        final metrics = FontMetrics.parse(bytes);
        expect(metrics.ascent.isFinite, isTrue);
        expect(metrics.descent.isFinite, isTrue);
        expect(metrics.advance(0x41).isFinite, isTrue);
        expect(metrics.advance(0x1F600).isFinite, isTrue);
        metrics.has(0x69);
      } on FormatException {
        // Most cuts cannot hold the tables they advertise.
      }
    }
  });

  test('FR-NOTE-003 huge table offsets and lengths throw FormatException', () {
    final font = _buildFont();
    final numTables = ByteData.sublistView(font).getUint16(4);
    for (var i = 0; i < numTables; i++) {
      final record = 12 + 16 * i;
      for (final field in [record + 8, record + 12]) {
        for (final huge in [0x7FFFFFFF, 0xFFFFFFFF]) {
          final bad = Uint8List.fromList(font);
          ByteData.sublistView(bad).setUint32(field, huge);
          expect(() => FontMetrics.parse(bad), throwsFormatException);
        }
      }
    }
  });

  test('FR-NOTE-003 reads Manrope metrics from the app assets', () {
    final bytes = File('../../app/assets/fonts/Manrope-Variable.ttf')
        .readAsBytesSync();
    final metrics = FontMetrics.parse(bytes);
    expect(metrics.ascent, greaterThan(0));
    expect(metrics.descent, lessThan(0));
    expect(metrics.has(0xE7), isTrue); // ç
    expect(metrics.advance(0x57), greaterThan(metrics.advance(0x69)));
  });
}

Uint8List _buildFont({bool includeFormat12 = true}) {
  final head = Uint8List(54);
  ByteData.sublistView(head).setUint16(18, 1000);

  final hhea = Uint8List(36);
  ByteData.sublistView(hhea)
    ..setInt16(4, 800)
    ..setInt16(6, -200)
    ..setUint16(34, 3);

  final maxp = Uint8List(6);
  ByteData.sublistView(maxp)
    ..setUint32(0, 0x00010000)
    ..setUint16(4, 4);

  final hmtx = Uint8List(14);
  final hmtxData = ByteData.sublistView(hmtx);
  final advances = [500, 200, 700];
  for (var i = 0; i < advances.length; i++) {
    hmtxData
      ..setUint16(4 * i, advances[i])
      ..setInt16(4 * i + 2, 0);
  }

  const segCount = 3;
  const f4Length = 16 + 8 * segCount + 2;
  final format4 = Uint8List(f4Length);
  final f4 = ByteData.sublistView(format4);
  f4
    ..setUint16(0, 4)
    ..setUint16(2, f4Length)
    ..setUint16(6, segCount * 2)
    ..setUint16(14, 0x0041)
    ..setUint16(16, 0x0069)
    ..setUint16(18, 0xFFFF)
    ..setUint16(22, 0x0041)
    ..setUint16(24, 0x0069)
    ..setUint16(26, 0xFFFF)
    ..setInt16(28, 1 - 0x0041)
    ..setInt16(30, 0)
    ..setInt16(32, 1)
    ..setUint16(34, 0)
    ..setUint16(36, 4)
    ..setUint16(38, 0)
    ..setUint16(40, 2);

  final groups = [
    [0x0041, 0x0041, 2],
    [0x0069, 0x0069, 1],
    [0x1F600, 0x1F600, 3],
  ];
  final format12 = Uint8List(16 + 12 * groups.length);
  final f12 = ByteData.sublistView(format12);
  f12
    ..setUint16(0, 12)
    ..setUint32(4, format12.length)
    ..setUint32(12, groups.length);
  for (var i = 0; i < groups.length; i++) {
    final base = 16 + 12 * i;
    f12
      ..setUint32(base, groups[i][0])
      ..setUint32(base + 4, groups[i][1])
      ..setUint32(base + 8, groups[i][2]);
  }

  final recordCount = includeFormat12 ? 2 : 1;
  final cmapHeader = 4 + 8 * recordCount;
  final cmapLength =
      cmapHeader + format4.length + (includeFormat12 ? format12.length : 0);
  final cmap = Uint8List(cmapLength);
  final cmapData = ByteData.sublistView(cmap);
  cmapData
    ..setUint16(0, 0)
    ..setUint16(2, recordCount)
    ..setUint16(4, 3)
    ..setUint16(6, 1)
    ..setUint32(8, cmapHeader);
  if (includeFormat12) {
    cmapData
      ..setUint16(12, 3)
      ..setUint16(14, 10)
      ..setUint32(16, cmapHeader + format4.length);
  }
  cmap.setRange(cmapHeader, cmapHeader + format4.length, format4);
  if (includeFormat12) {
    cmap.setRange(cmapHeader + format4.length, cmap.length, format12);
  }

  final tables = <String, Uint8List>{
    'cmap': cmap,
    'head': head,
    'hhea': hhea,
    'hmtx': hmtx,
    'maxp': maxp,
  };
  final tags = tables.keys.toList();
  final numTables = tags.length;
  final offsets = <String, int>{};
  var offset = 12 + 16 * numTables;
  for (final tag in tags) {
    offsets[tag] = offset;
    offset += (tables[tag]!.length + 3) & ~3;
  }
  final font = Uint8List(offset);
  final fontData = ByteData.sublistView(font);
  fontData
    ..setUint32(0, 0x00010000)
    ..setUint16(4, numTables);
  for (var i = 0; i < numTables; i++) {
    final tag = tags[i];
    final table = tables[tag]!;
    final record = 12 + 16 * i;
    fontData
      ..setUint32(record, _tag(tag))
      ..setUint32(record + 8, offsets[tag]!)
      ..setUint32(record + 12, table.length);
    font.setRange(offsets[tag]!, offsets[tag]! + table.length, table);
  }
  return font;
}

int _tag(String text) {
  return (text.codeUnitAt(0) << 24) |
      (text.codeUnitAt(1) << 16) |
      (text.codeUnitAt(2) << 8) |
      text.codeUnitAt(3);
}
