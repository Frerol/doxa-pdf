// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:typed_data';

import 'package:doxa_engine/src/engine/pdf_objects.dart';
import 'package:test/test.dart';

/// Generates an in-memory fixture with a separate xref subsection per object.
Uint8List classicPdf(
  Map<int, String> objects, {
  String trailer = '/Root 1 0 R',
  Map<int, int> redirect = const {},
  int? xrefObject,
}) {
  final body = StringBuffer('%PDF-1.7\n');
  final offsets = <int, int>{0: 0};
  for (final entry in objects.entries) {
    offsets[entry.key] = body.length;
    body.write('${entry.key} 0 obj\n${entry.value}\nendobj\n');
  }
  final xref = xrefObject == null ? body.length : offsets[xrefObject]!;
  if (xrefObject == null) {
    body.writeln('xref');
    for (final number in offsets.keys) {
      final offset = offsets[redirect[number] ?? number]!;
      final flag = number == 0 ? '65535 f' : '00000 n';
      body.writeln('$number 1\n${offset.toString().padLeft(10, '0')} $flag ');
    }
    final size = offsets.keys.reduce((a, b) => a > b ? a : b) + 1;
    body.writeln('trailer\n<< /Size $size $trailer >>');
  }
  body.writeln('startxref\n$xref\n%%EOF');
  return latin1.encode(body.toString());
}

const firstObject = (number: 1, generation: 0);
final structureError = throwsA(isA<PdfStructureException>());

void main() {
  test('FR-BOOK-003 reads all subsections and keeps exact value spans', () {
    const array =
        r'[(outer (inner) \) \050) <A b C> /n#61me true false null '
        '+42 -.5 2 % indirect reference\n 0 R << /Nested 1. >>]';
    final raw = array.replaceAll(r'\n', '\n');
    final pdf = PdfObjects(
      classicPdf({1: '<< /A#72ray $raw >>', 2: '(other)'}),
    );
    final value = pdf.read(firstObject).require<PdfDictionary>()['Array']!;
    expect(latin1.decode(value.bytes), raw);
    final items = value.require<List<PdfValue>>();
    expect(items.map((item) => item.value).take(9), [
      PdfStringKind.literal,
      PdfStringKind.hex,
      'name',
      true,
      false,
      null,
      42,
      -.5,
      (number: 2, generation: 0),
    ]);
    expect(latin1.decode(items.first.bytes), r'(outer (inner) \) \050)');
    expect(latin1.decode(items[1].bytes), '<A b C>');
    expect(latin1.decode(pdf.resolve(items[8]).bytes), '(other)');
    expect(items.last.require<PdfDictionary>()['Nested']!.value, 1.0);
  });

  for (final key in ['XRefStm', 'Prev', 'Encrypt']) {
    test('refuses trailer /$key even when null', () {
      expect(
        () => PdfObjects(classicPdf({1: 'null'}, trailer: '/$key null')),
        structureError,
      );
    });
  }

  test('refuses a cross-reference stream at startxref', () {
    final bytes = classicPdf({
      1: '<< /Type /XRef >>\nstream\nendstream',
    }, xrefObject: 1);
    expect(() => PdfObjects(bytes), structureError);
  });

  test('refuses a required object stream or an object missing from xref', () {
    final pdf = PdfObjects(
      classicPdf({
        1: '<< /Type /ObjStm >>\nstream\n2 0 (compressed)\nendstream',
      }),
    );
    expect(() => pdf.read(firstObject), structureError);
    expect(() => pdf.read((number: 2, generation: 0)), structureError);
  });

  test('refuses a wrong xref offset without looking for the object', () {
    final pdf = PdfObjects(
      classicPdf({1: 'null', 2: 'true'}, redirect: {1: 2, 2: 1}),
    );
    expect(() => pdf.read(firstObject), structureError);
  });

  test('refuses a truncated footer', () {
    final bytes = classicPdf({1: 'null'});
    expect(
      () => PdfObjects(Uint8List.sublistView(bytes, 0, bytes.length - 2)),
      structureError,
    );
  });

  for (final token in [
    '[[',
    '<< /Key',
    '(unterminated',
    '<abc',
    '/a#2',
    '[1e3]',
    '${'[' * 65}${']' * 65}',
    '${'(' * 65}${')' * 65}',
  ]) {
    test('refuses a malformed or over-nested object: $token', () {
      final pdf = PdfObjects(classicPdf({1: token, 2: 'null'}));
      expect(() => pdf.read(firstObject), structureError);
    });
  }

  test('refuses cycles when resolving indirect values', () {
    final pdf = PdfObjects(classicPdf({1: '2 0 R', 2: '1 0 R'}));
    expect(() => pdf.resolve(pdf.read(firstObject)), structureError);
  });
}
