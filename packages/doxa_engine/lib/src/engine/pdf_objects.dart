// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:typed_data';

/// The bytes are not laid out as a PDFium full save writes them.
final class PdfStructureException implements Exception {
  const PdfStructureException(this.message);
  final String message;

  @override
  String toString() => 'PdfStructureException: $message';
}

typedef PdfReference = ({int number, int generation});
typedef PdfDictionary = Map<String, PdfValue>;

enum PdfStringKind { literal, hex }

/// The original token span, alongside the structure needed for navigation.
final class PdfValue {
  const PdfValue(this.bytes, this.value, {this.keyToken});

  final Uint8List bytes;
  final Object? value;
  final String? keyToken;

  T require<T>() {
    final result = value;
    if (result is T) return result;
    throw PdfStructureException('Expected $T');
  }
}

/// Reads the classic, single-section layout produced by a PDFium full save.
final class PdfObjects {
  PdfObjects(this._bytes, {bool allowEncrypted = false}) {
    // Only the footer is searched. Stream contents cannot supply object offsets.
    var end = _bytes.length;
    String previousWord() {
      while (end > 0 && _space(_bytes[end - 1])) {
        end--;
      }
      final stop = end;
      while (end > 0 && !_space(_bytes[end - 1])) {
        end--;
      }
      return latin1.decode(Uint8List.sublistView(_bytes, end, stop));
    }

    if (previousWord() != '%%EOF') {
      throw const PdfStructureException('Missing %%EOF');
    }
    final offset = _unsigned(previousWord());
    if (previousWord() != 'startxref' || offset >= end) {
      throw const PdfStructureException('Invalid startxref');
    }
    startXref = offset;
    final parser = _Parser(_bytes, offset, end);
    parser.expect('xref');
    final numbers = <int>{};
    while (!parser.take('trailer')) {
      final first = parser.unsigned();
      final count = parser.unsigned();
      if (first + count > 0x80000000 || count > (end - parser.pos) ~/ 5) {
        throw const PdfStructureException('Invalid xref subsection');
      }
      for (var i = 0; i < count; i++) {
        final position = parser.unsigned();
        final generation = parser.unsigned();
        final flag = parser.word();
        final number = first + i;
        if (!numbers.add(number) ||
            generation > 65535 ||
            (flag != 'n' && flag != 'f') ||
            (flag == 'n' && (number == 0 || position >= offset))) {
          throw const PdfStructureException('Invalid xref entry');
        }
        if (flag == 'n') {
          _offsets[(number: number, generation: generation)] = position;
        }
      }
    }
    trailer = parser.value().require<PdfDictionary>();
    parser.skip();
    if (parser.pos != end) {
      throw const PdfStructureException('Unexpected data after trailer');
    }
    for (final key in ['XRefStm', 'Prev', if (!allowEncrypted) 'Encrypt']) {
      if (trailer.containsKey(key)) {
        throw PdfStructureException('Unsupported trailer key /$key');
      }
    }
    final declaredSize = trailer['Size']?.value;
    if (declaredSize is! int ||
        declaredSize <= 0 ||
        declaredSize > 0x80000000 ||
        numbers.any((number) => number >= declaredSize)) {
      throw const PdfStructureException('Invalid trailer /Size');
    }
    size = declaredSize;
    final offsets = _offsets.values.toList()..sort();
    for (var i = 0; i < offsets.length; i++) {
      final limit = i + 1 < offsets.length ? offsets[i + 1] : offset;
      if (offsets[i] >= limit) {
        throw const PdfStructureException('Duplicate xref offset');
      }
      _limits[offsets[i]] = limit;
    }
  }

  final Uint8List _bytes;
  final _offsets = <PdfReference, int>{};
  final _limits = <int, int>{};
  final _objects = <PdfReference, PdfValue>{};
  late final int startXref;
  late final int size;
  late final PdfDictionary trailer;

  PdfValue read(PdfReference reference) => _objects.putIfAbsent(reference, () {
    final offset = _offsets[reference];
    if (offset == null) {
      throw PdfStructureException('Missing plain object ${reference.number}');
    }
    final parser = _Parser(_bytes, offset, _limits[offset]!);
    if (parser.unsigned() != reference.number ||
        parser.unsigned() != reference.generation) {
      throw PdfStructureException('Wrong object at xref offset $offset');
    }
    parser.expect('obj');
    final value = parser.value();
    // A stream has a different layout and is outside this reader's contract.
    parser.expect('endobj');
    return value;
  });

  /// The dictionary of the stream object at [reference] and its data, still
  /// encoded.
  ({PdfDictionary dictionary, Uint8List data}) readStream(
    PdfReference reference,
  ) {
    final offset = _offsets[reference];
    if (offset == null) {
      throw PdfStructureException('Missing plain object ${reference.number}');
    }
    final parser = _Parser(_bytes, offset, _limits[offset]!);
    if (parser.unsigned() != reference.number ||
        parser.unsigned() != reference.generation) {
      throw PdfStructureException('Wrong object at xref offset $offset');
    }
    parser.expect('obj');
    final dictionary = parser.value().require<PdfDictionary>();
    parser.expect('stream');
    // ISO 32000-1 §7.3.8.1: CR LF or LF, then /Length bytes.
    if (parser.peek == 13) parser.pos++;
    if (parser.peek != 10) parser.fail('Expected a line end');
    final start = parser.pos + 1;
    final length = resolve(
      dictionary['Length'] ??
          (throw const PdfStructureException('Missing /Length')),
    ).require<int>();
    if (length < 0 || length > parser.limit - start) {
      throw const PdfStructureException('Invalid stream /Length');
    }
    parser
      ..pos = start + length
      ..expect('endstream')
      ..expect('endobj');
    return (
      dictionary: dictionary,
      data: Uint8List.sublistView(_bytes, start, start + length),
    );
  }

  /// Follow only the references the caller needs. Dictionary back-links such
  /// as /Parent are normal and must not be followed implicitly.
  PdfValue resolve(PdfValue value) {
    final seen = <PdfReference>{};
    while (value.value is PdfReference) {
      final reference = value.require<PdfReference>();
      if (!seen.add(reference)) {
        throw const PdfStructureException('Cyclic object reference');
      }
      value = read(reference);
    }
    return value;
  }
}

bool _space(int byte) =>
    byte == 0 ||
    byte == 9 ||
    byte == 10 ||
    byte == 12 ||
    byte == 13 ||
    byte == 32;

const _delimiters = [40, 41, 60, 62, 91, 93, 123, 125, 47, 37];

bool _delimiter(int byte) =>
    byte == -1 || _space(byte) || _delimiters.contains(byte);

final _digits = RegExp(r'^[0-9]+$');
final _integer = RegExp(r'^[+-]?[0-9]+$');
final _number = RegExp(r'^[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)$');

int? _tryUnsigned(String word) =>
    _digits.hasMatch(word) ? int.tryParse(word) : null;

int _unsigned(String word) {
  final number = _tryUnsigned(word);
  if (number == null || number > 0x7fffffffff) {
    throw const PdfStructureException('Invalid unsigned integer');
  }
  return number;
}

int _hex(int byte) => switch (byte) {
  >= 48 && <= 57 => byte - 48,
  >= 65 && <= 70 => byte - 55,
  >= 97 && <= 102 => byte - 87,
  _ => -1,
};

// ISO 32000-1 §7.2–7.3. Each parser has an exclusive byte limit.
final class _Parser {
  _Parser(this.bytes, this.pos, this.limit);

  final Uint8List bytes;
  final int limit;
  int pos;

  int get peek => pos < limit ? bytes[pos] : -1;

  Never fail(String message) =>
      throw PdfStructureException('$message at byte $pos');

  void skip() {
    while (true) {
      if (_space(peek)) {
        pos++;
      } else if (peek == 37) {
        do {
          pos++;
        } while (peek != -1 && peek != 10 && peek != 13);
      } else {
        return;
      }
    }
  }

  String word() {
    skip();
    final start = pos;
    while (!_delimiter(peek)) {
      pos++;
    }
    return latin1.decode(Uint8List.sublistView(bytes, start, pos));
  }

  int unsigned() => _unsigned(word());

  bool take(String token) {
    final start = pos;
    if (word() == token) return true;
    pos = start;
    return false;
  }

  void expect(String token) {
    if (!take(token)) fail('Expected $token');
  }

  String name() {
    if (peek != 47) fail('Expected a name');
    pos++;
    final decoded = <int>[];
    while (!_delimiter(peek)) {
      if (peek == 35) {
        if (pos + 2 >= limit) fail('Truncated name escape');
        final high = _hex(bytes[pos + 1]);
        final low = _hex(bytes[pos + 2]);
        if (high < 0 || low < 0) fail('Invalid name escape');
        decoded.add(high * 16 + low);
        pos += 3;
      } else {
        decoded.add(bytes[pos++]);
      }
    }
    return String.fromCharCodes(decoded);
  }

  PdfValue value([int depth = 0, String? keyToken]) {
    skip();
    final start = pos;
    final Object? data;
    switch (peek) {
      case 47:
        data = name();
      case 40:
        literalString();
        data = PdfStringKind.literal;
      case 60:
        pos++;
        if (peek == 60) {
          if (depth >= 64) fail('Object nesting exceeds 64');
          pos++;
          final dictionary = <String, PdfValue>{};
          while (true) {
            skip();
            if (peek == 62) {
              pos++;
              if (peek != 62) fail('Expected >>');
              pos++;
              break;
            }
            final keyStart = pos;
            final key = name();
            final spelling = latin1.decode(
              Uint8List.sublistView(bytes, keyStart, pos),
            );
            dictionary[key] = value(depth + 1, spelling);
          }
          data = dictionary;
        } else {
          while (peek != 62) {
            if (!_space(peek) && _hex(peek) < 0) fail('Invalid hex string');
            pos++;
          }
          pos++;
          data = PdfStringKind.hex;
        }
      case 91:
        if (depth >= 64) fail('Object nesting exceeds 64');
        pos++;
        final array = <PdfValue>[];
        skip();
        while (peek != 93) {
          array.add(value(depth + 1));
          skip();
        }
        pos++;
        data = array;
      default:
        final token = word();
        data = switch (token) {
          'true' => true,
          'false' => false,
          'null' => null,
          _ => numberOrReference(token),
        };
    }
    return PdfValue(
      Uint8List.sublistView(bytes, start, pos),
      data,
      keyToken: keyToken,
    );
  }

  Object numberOrReference(String token) {
    if (!_number.hasMatch(token)) fail('Invalid object token');
    if (_integer.hasMatch(token)) {
      final integer = int.tryParse(token);
      if (integer == null) fail('Integer out of range');
      final end = pos;
      if (integer > 0 && _digits.hasMatch(token)) {
        final generation = _tryUnsigned(word());
        if (generation != null && take('R')) {
          if (generation > 65535 || integer >= 0x80000000) {
            fail('Invalid indirect reference');
          }
          return (number: integer, generation: generation);
        }
        pos = end;
      }
      return integer;
    }
    final real = double.tryParse(token);
    if (real == null || !real.isFinite) fail('Real number out of range');
    return real;
  }

  void literalString() {
    pos++;
    var depth = 1;
    while (depth != 0) {
      switch (peek) {
        case -1:
          fail('Unterminated literal string');
        case 92:
          pos++;
          if (peek == -1) fail('Unterminated string escape');
        case 40:
          if (++depth > 64) fail('String nesting exceeds 64');
        case 41:
          depth--;
      }
      pos++;
    }
  }
}
