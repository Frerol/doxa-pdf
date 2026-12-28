// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';
import 'dart:typed_data';

import 'package:doxa_core/doxa_core.dart';
import 'package:test/test.dart';

void main() {
  final fonts = Directory('../../app/assets/fonts');

  test('FR-NOTE-007 discovers family names from the font data', () {
    for (final (file, family) in [
      ('Manrope-Regular.ttf', 'Manrope'),
      ('NotoSerif-Regular.ttf', 'Noto Serif'),
      ('JetBrainsMonoNL-Regular.ttf', 'JetBrains Mono NL'),
    ]) {
      final bytes = File('${fonts.path}/$file').readAsBytesSync();
      expect(FontMetrics.regularFamily(bytes), family);
    }
    expect(
      FontMetrics.regularFamily(
        File('${fonts.path}/Manrope-Variable.ttf').readAsBytesSync(),
      ),
      isNull,
    );
  });

  test('FR-NOTE-007 handles truncated directories and broken name tables', () {
    final bytes = File('${fonts.path}/Manrope-Regular.ttf').readAsBytesSync();
    for (final end in [0, 7, 83, bytes.length ~/ 2]) {
      expect(
        FontMetrics.regularFamily(Uint8List.sublistView(bytes, 0, end)),
        isNull,
      );
    }
    final data = ByteData.sublistView(bytes);
    for (var i = 0; i < data.getUint16(4); i++) {
      final record = 12 + 16 * i;
      if (data.getUint32(record) == 0x6E616D65) {
        final nameTable = data.getUint32(record + 8);
        data.setUint16(nameTable + 4, 0xFFFF);
        expect(FontMetrics.regularFamily(bytes), isNull);
        return;
      }
    }
    fail('The fixture has no name table');
  });
}
