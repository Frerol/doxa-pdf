// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math';

import 'package:doxa_core/doxa_core.dart';
import 'package:test/test.dart';

void main() {
  test('FR-NOTE-003 empty text and newline forms produce the right lines', () {
    final empty = breakLines('', width: 10, advance: _testAdvance);
    expect(empty, hasLength(1));
    expect([empty.single.start, empty.single.end], [0, 0]);
    expect(empty.single.width, 0);

    final lf = breakLines('ab\ncd', width: 10, advance: _testAdvance);
    expect(lf.map((l) => 'ab\ncd'.substring(l.start, l.end)), ['ab', 'cd']);
    expect(lf[1].start, 3);

    final crlf = breakLines('ab\r\ncd', width: 10, advance: _testAdvance);
    expect(crlf.map((l) => 'ab\r\ncd'.substring(l.start, l.end)), ['ab', 'cd']);
    expect(crlf[1].start, 4);

    final cr = breakLines('ab\rcd', width: 10, advance: _testAdvance);
    expect(cr.map((l) => 'ab\rcd'.substring(l.start, l.end)), ['ab', 'cd']);
    expect(cr[1].start, 3);

    final blank = breakLines('a\n\nb', width: 10, advance: _testAdvance);
    expect(blank.map((l) => 'a\n\nb'.substring(l.start, l.end)), [
      'a',
      '',
      'b',
    ]);
    expect([blank[1].start, blank[1].end, blank[1].width], [2, 2, 0]);
  });

  test('FR-NOTE-003 breaks after spaces, tabs and hyphens; trailing spaces do not count', () {
    for (final separator in [' ', '\t']) {
      final text = 'aa${separator}bb';
      final lines = breakLines(text, width: 2, advance: _testAdvance);
      expect(lines.map((l) => text.substring(l.start, l.end)), ['aa', 'bb']);
      expect(lines.first.width, closeTo(2, 1e-9));
    }
    for (final hyphen in ['-', '\u2010', '\u2013', '\u2014']) {
      final text = 'aa${hyphen}bb';
      final lines = breakLines(text, width: 3, advance: _testAdvance);
      expect(lines.map((l) => text.substring(l.start, l.end)), [
        'aa$hyphen',
        'bb',
      ]);
      expect(lines.first.width, closeTo(3, 1e-9));
    }
    final spaced = breakLines('aa   ', width: 2, advance: _testAdvance);
    expect(spaced, hasLength(1));
    expect([spaced.single.start, spaced.single.end], [0, 2]);
    expect(spaced.single.width, closeTo(2, 1e-9));
  });

  test('FR-NOTE-003 never breaks at non-breaking spaces or hyphens as if breakable', () {
    for (final glue in ['\u00A0', '\u202F']) {
      final text = 'aa${glue}bb';
      final lines = breakLines(text, width: 4, advance: _testAdvance);
      expect(lines.first.end, 4);
      expect(lines[1].start, 4);
    }
    final hyphen = breakLines('aa\u2011bb', width: 4, advance: _testAdvance);
    expect(hyphen.first.end, 4);
    expect(hyphen[1].start, 4);
  });

  test('FR-NOTE-003 breaks wide words between characters, not inside surrogate pairs', () {
    const text = '\u{1F600}\u{1F600}';
    final lines = breakLines(text, width: 1.5, advance: _testAdvance);
    expect(lines.map((l) => [l.start, l.end]), [
      [0, 2],
      [2, 4],
    ]);
  });

  test('FR-NOTE-003 never breaks before combining marks, variation selectors or ZWJ', () {
    const text = 'e\u0301a\uFE0Fb';
    final lines = breakLines(text, width: 1, advance: _testAdvance);
    expect(lines.map((l) => [l.start, l.end]), [
      [0, 2],
      [2, 4],
      [4, 5],
    ]);

    final vsSupplement = breakLines(
      'a\u{E0100}b',
      width: 1,
      advance: _testAdvance,
    );
    expect(vsSupplement.map((l) => [l.start, l.end]), [
      [0, 3],
      [3, 4],
    ]);

    final joined = breakLines('a\u200Db', width: 1, advance: _testAdvance);
    expect(joined, hasLength(1));
    expect([joined.single.start, joined.single.end], [0, 3]);
  });

  test('FR-NOTE-003 a mark on a hyphen or a space never starts a line', () {
    for (final text in ['aa-\u0301bb', 'aa \u0301bb', 'aaa \u0301b']) {
      for (final width in [1.0, 2.0, 3.0]) {
        for (final line in breakLines(
          text,
          width: width,
          advance: _testAdvance,
        )) {
          expect(text.startsWith('\u0301', line.start), isFalse, reason: text);
        }
      }
    }
  });

  test('FR-NOTE-003 does not special-case widths of combining characters', () {
    final lines = breakLines(
      'e\u0301',
      width: 1.5,
      advance: (rune) => rune == 0x0301 ? 2.0 : 1.0,
    );
    expect(lines, hasLength(1));
    expect(lines.single.width, closeTo(3, 1e-9));
  });

  test('FR-NOTE-003 takes at least one character at any width', () {
    for (final width in [0.0, -1.0]) {
      final lines = breakLines('abc', width: width, advance: _testAdvance);
      expect(lines.map((l) => [l.start, l.end]), [
        [0, 1],
        [1, 2],
        [2, 3],
      ]);
    }
  });

  test(
    'FR-NOTE-003 line breaking invariants hold for many texts and widths',
    () {
      final widths = [
        0.0,
        0.5,
        1.0,
        1.5,
        2.0,
        2.5,
        3.0,
        4.0,
        6.0,
        10.0,
        1000.0,
      ];
      final texts = <String>[
        '',
        ' ',
        '\n',
        '\r\n',
        'a\n\nb',
        'a b c',
        'a\u00A0b\u202Fc',
        'aa-bb\u2011cc',
        'e\u0301 a\uFE0F',
        'a\u200Db',
        '\u{1F600}a',
      ];
      final pieces = [
        'a',
        'b',
        'c',
        'W',
        'i',
        ' ',
        '\t',
        '-',
        '\u2010',
        '\u2013',
        '\u2014',
        '\u00A0',
        '\u202F',
        '\u2011',
        '\n',
        '\r\n',
        '\r',
        '\u0301',
        '\u1AB0',
        '\u20D0',
        '\uFE0F',
        '\u{E0100}',
        '\u200D',
        '\u{1F600}',
      ];
      final random = Random(36);
      for (var i = 0; i < 120; i++) {
        final count = random.nextInt(20);
        final buffer = StringBuffer();
        for (var k = 0; k < count; k++) {
          buffer.write(pieces[random.nextInt(pieces.length)]);
        }
        texts.add(buffer.toString());
      }

      for (final text in texts) {
        int? previousCount;
        for (final width in widths) {
          final lines = breakLines(text, width: width, advance: _testAdvance);
          _checkCover(text, lines);
          _checkWidth(text, width, lines);
          if (previousCount != null) {
            expect(
              lines.length,
              lessThanOrEqualTo(previousCount),
              reason: 'text=$text width=$width',
            );
          }
          previousCount = lines.length;
        }
      }
    },
  );
}

double _testAdvance(int rune) {
  if (_isZeroWidth(rune)) return 0;
  if (rune == 0x20 || rune == 0x09) return 0.5;
  if (rune == 0x1F600) return 1.5;
  return 1;
}

bool _isZeroWidth(int rune) {
  return (rune >= 0x0300 && rune <= 0x036F) ||
      (rune >= 0x1AB0 && rune <= 0x1AFF) ||
      (rune >= 0x20D0 && rune <= 0x20FF) ||
      (rune >= 0xFE00 && rune <= 0xFE0F) ||
      (rune >= 0xE0100 && rune <= 0xE01EF) ||
      rune == 0x200D;
}

bool _isDroppable(int codeUnit) {
  return codeUnit == 0x20 ||
      codeUnit == 0x09 ||
      codeUnit == 0x0A ||
      codeUnit == 0x0D;
}

void _checkCover(String text, List<TextLine> lines) {
  expect(lines, isNotEmpty, reason: text);
  var cursor = 0;
  for (final line in lines) {
    expect(line.start, greaterThanOrEqualTo(cursor), reason: text);
    expect(line.end, greaterThanOrEqualTo(line.start), reason: text);
    expect(line.end, lessThanOrEqualTo(text.length), reason: text);
    for (var i = cursor; i < line.start; i++) {
      expect(_isDroppable(text.codeUnitAt(i)), isTrue, reason: text);
    }
    final content = text.substring(line.start, line.end);
    expect(content.contains('\n'), isFalse, reason: text);
    expect(content.contains('\r'), isFalse, reason: text);
    if (content.isNotEmpty) {
      final last = content.codeUnitAt(content.length - 1);
      expect(last == 0x20 || last == 0x09, isFalse, reason: text);
    }
    var sum = 0.0;
    for (final rune in content.runes) {
      sum += _testAdvance(rune);
    }
    expect(line.width, closeTo(sum, 1e-9), reason: text);
    cursor = line.end;
  }
  for (var i = cursor; i < text.length; i++) {
    expect(_isDroppable(text.codeUnitAt(i)), isTrue, reason: text);
  }
}

void _checkWidth(String text, double width, List<TextLine> lines) {
  for (final line in lines) {
    if (line.width > width + 1e-9) {
      final content = text.substring(line.start, line.end);
      expect(
        _hasBreakableBoundary(content),
        isFalse,
        reason: 'line "$content" is wider than $width in "$text"',
      );
    }
  }
}

bool _hasBreakableBoundary(String content) {
  final runes = content.runes.toList();
  for (var i = 1; i < runes.length; i++) {
    final next = runes[i];
    final previous = runes[i - 1];
    final joins =
        (next >= 0x0300 && next <= 0x036F) ||
        (next >= 0x1AB0 && next <= 0x1AFF) ||
        (next >= 0x20D0 && next <= 0x20FF) ||
        (next >= 0xFE00 && next <= 0xFE0F) ||
        (next >= 0xE0100 && next <= 0xE01EF) ||
        next == 0x200D ||
        previous == 0x200D;
    if (!joins) return true;
  }
  return false;
}
