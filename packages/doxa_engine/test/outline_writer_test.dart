// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_engine/src/engine/outline_writer.dart';
import 'package:doxa_engine/src/engine/pdf_objects.dart';
import 'package:doxa_engine/src/engine/pdfium_backend.dart';
import 'package:ffi/ffi.dart';
import 'package:pdfium_ffi/pdfium_ffi.dart';
import 'package:test/test.dart';

import 'pdf_objects_test.dart' show classicPdf, firstObject, structureError;

Uint8List _corpus(String name) =>
    File('../../test_corpus/$name.pdf').readAsBytesSync();

void main() {
  group('FR-BOOK-003 PDFium interoperability', () {
    late PdfiumBindings pdf;
    late PdfiumBackend backend;

    setUp(() {
      pdf = openPdfium();
      backend = PdfiumBackend(pdf);
    });
    tearDown(() => backend.dispose());

    Uint8List fullSave(Uint8List bytes) {
      final buffer = calloc<Uint8>(bytes.length);
      try {
        buffer.asTypedList(bytes.length).setAll(0, bytes);
        final doc = pdf.FPDF_LoadMemDocument64(
          buffer.cast(),
          bytes.length,
          nullptr,
        );
        expect(doc, isNot(nullptr));
        try {
          return backend.saver.snapshot(doc)!;
        } finally {
          pdf.FPDF_CloseDocument(doc);
        }
      } finally {
        calloc.free(buffer);
      }
    }

    (int, List<OutlineNode>) read(Uint8List bytes) {
      final opened = backend.open(1, MemorySource(bytes), null);
      expect(opened, isA<DocumentOpened>());
      try {
        return ((opened as DocumentOpened).info.pageCount, backend.outline(1));
      } finally {
        backend.close(1);
      }
    }

    for (final name in [
      'annotated-acrobat',
      'rtl-cjk',
      'navigation',
      'many-pages',
      'two-column-article',
    ]) {
      test('$name survives writing and folding', () {
        final original = _corpus(name);
        final (pages, _) = read(original);
        final saved = fullSave(original);
        final appended = writeOutline(saved, [
          OutlineEntry(
            title: 'Índice — 日本語 📚',
            destination: PdfDestination(pages - 1),
            open: true,
            children: const [
              OutlineEntry(
                title: 'Coordinates',
                destination: PdfDestination(0, y: 72),
              ),
            ],
          ),
          const OutlineEntry(title: 'Untargeted'),
        ]);
        expect(Uint8List.sublistView(appended, 0, saved.length), saved);

        void check(Uint8List bytes) {
          final (count, outline) = read(bytes);
          expect(count, pages);
          expect(outline.map((node) => node.title), [
            'Índice — 日本語 📚',
            'Untargeted',
          ]);
          expect(_destination(outline.first), PdfDestination(pages - 1));
          final child = outline.first.children.single;
          expect(child.title, 'Coordinates');
          expect(_destination(child), const PdfDestination(0, y: 72));
          expect(outline.last.target, isNull);
        }

        check(appended);
        final folded = fullSave(appended);
        check(folded);
        final contents = latin1.decode(folded);
        expect('%%EOF'.allMatches(contents), hasLength(1));
        expect(RegExp(r'/Type\s*/XRef\b').hasMatch(contents), isFalse);
        expect(PdfObjects(folded).trailer, isNot(contains('Prev')));
      });
    }

    test('FR-BOOK-003 keeps entry color and style after saving a rename', () {
      final dir = Directory.systemTemp.createTempSync('doxa-outline-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final output = File('${dir.path}/renamed.pdf');
      expect(
        backend.open(1, MemorySource(_fixture()), null),
        isA<DocumentOpened>(),
      );
      backend.setOutline(1, const [
        OutlineEntry(source: [0], title: 'Renamed'),
      ]);
      expect(
        (backend.save(1, output.path) as Saved).outline,
        OutlineSave.written,
      );

      final bytes = output.readAsBytesSync();
      final pdf = PdfObjects(bytes);
      final catalog = _follow(pdf, pdf.trailer, 'Root');
      final root = _follow(pdf, catalog, 'Outlines');
      final entry = _follow(pdf, root, 'First');
      expect(entry['C']!.require<List<PdfValue>>().map((v) => v.value), [
        .4,
        0,
        .6,
      ]);
      expect(entry['F']!.value, 2);
      backend.close(1);
      expect(read(bytes).$2.single.title, 'Renamed');
    });

    test('navigation: move, nest, rename, delete, and retain targets', () {
      final saved = fullSave(_corpus('navigation'));
      final (_, before) = read(saved);
      final (_, after) = read(
        writeOutline(saved, const [
          OutlineEntry(
            source: [2],
            title: 'Moved site',
            children: [
              OutlineEntry(source: [1, 0]),
            ],
          ),
          OutlineEntry(title: 'Added', destination: PdfDestination(1, x: 17)),
          OutlineEntry(source: [0]),
        ]),
      );
      expect(after.map((n) => n.title), ['Moved site', 'Added', 'Preface']);
      expect(
        (after[0].target! as UriTarget).uri,
        (before[2].target! as UriTarget).uri,
      );
      expect(
        _destination(after[0].children.single),
        _destination(before[1].children.single),
      );
      expect(_destination(after[1]), const PdfDestination(1, x: 17));
      expect(_destination(after[2]), _destination(before[0]));
      expect(read(writeOutline(saved, [])).$2, isEmpty);
    });

    test('fixed-seed mutations return bytes or a typed structural error', () {
      final saved = fullSave(_corpus('navigation'));
      final random = Random(244);
      for (var i = 0; i < 600; i++) {
        final truncated = i.isEven;
        final bytes = truncated
            ? Uint8List.sublistView(saved, 0, random.nextInt(saved.length))
            : Uint8List.fromList(saved);
        if (!truncated) {
          bytes[random.nextInt(bytes.length)] ^= 1 << random.nextInt(8);
        }
        try {
          writeOutline(bytes, const [OutlineEntry(title: 'Fuzz')]);
        } on PdfStructureException {
          // Mutations can also land in objects the writer never needs.
        }
      }
    }, timeout: const Timeout(Duration(seconds: 10)));
  });

  test(
    'FR-BOOK-003 preserves dictionaries and applies signed visible counts',
    () {
      final saved = _fixture();
      final output = writeOutline(saved, const [
        OutlineEntry(
          title: 'Open',
          open: true,
          children: [
            OutlineEntry(
              source: [0],
              title: 'Renamed',
              children: [
                OutlineEntry(
                  title: 'Closed child',
                  children: [OutlineEntry(title: 'Hidden')],
                ),
              ],
            ),
            OutlineEntry(
              title: 'Open child',
              open: true,
              children: [OutlineEntry(title: 'Visible')],
            ),
          ],
        ),
        OutlineEntry(
          title: 'Destination',
          destination: PdfDestination(0, x: 1e-8),
        ),
      ]);
      final old = PdfObjects(saved);
      final update = _updateObjects(saved, output);
      final catalog = update.read(firstObject).require<PdfDictionary>();
      expect(catalog['Outlines']!.value, (number: 5, generation: 0));
      final root = _follow(update, catalog, 'Outlines');
      final open = _follow(update, root, 'First');
      final renamed = _follow(update, open, 'First');
      final closed = _follow(update, renamed, 'First');
      final destination = _follow(update, open, 'Next');

      final oldCatalog = old.read(firstObject).require<PdfDictionary>();
      final oldRoot = _follow(old, oldCatalog, 'Outlines');
      final source = _follow(old, oldRoot, 'First');
      for (final (before, after, keys) in [
        (oldCatalog, catalog, ['Type', 'Pages', 'Other']),
        (oldRoot, root, ['Extra']),
        (source, renamed, ['C', 'F', 'A', 'SE', 'Foreign']),
        (old.trailer, update.trailer, ['Info', 'ID']),
      ]) {
        for (final key in keys) {
          expect(after[key]!.bytes, before[key]!.bytes, reason: '/$key');
          expect(after[key]!.keyToken, before[key]!.keyToken, reason: '/$key');
        }
      }
      expect(open['First']!.value, oldRoot['First']!.value);
      expect(
        renamed['Title']!.bytes,
        ascii.encode('<FEFF00520065006e0061006d00650064>'),
      );
      expect(root['Count']!.value, 5);
      expect(open['Count']!.value, 3);
      expect(renamed['Count']!.value, -1);
      expect(closed['Count']!.value, -1);
      expect(
        latin1.decode(destination['Dest']!.bytes),
        '[4 0 R /XYZ 0.00000001 null null]',
      );

      final replacement = _updateObjects(
        saved,
        writeOutline(saved, const [
          OutlineEntry(source: [0], destination: PdfDestination(0)),
        ]),
      );
      final changed = replacement.read((
        number: 6,
        generation: 0,
      )).require<PdfDictionary>();
      expect(changed, isNot(contains('A')));
      expect(latin1.decode(changed['Dest']!.bytes), '[4 0 R /Fit]');
    },
  );

  test('rejects invalid edit arguments', () {
    final saved = _fixture();
    for (final entries in const [
      [
        OutlineEntry(source: [0]),
        OutlineEntry(source: [0]),
      ],
      [OutlineEntry(source: [])],
      [
        OutlineEntry(source: [0, 0]),
      ],
      [OutlineEntry()],
      [OutlineEntry(title: 'Out of range', destination: PdfDestination(1))],
    ]) {
      expect(() => writeOutline(saved, entries), throwsArgumentError);
    }
  });

  test('rejects cycles in the outline and page tree', () {
    expect(
      () => writeOutline(_fixture(next: '/Next 6 0 R'), []),
      structureError,
    );
    expect(
      () => writeOutline(_fixture(kid: 3), const [
        OutlineEntry(title: 'Cycle', destination: PdfDestination(0)),
      ]),
      structureError,
    );
  });
}

PdfDestination _destination(OutlineNode node) =>
    (node.target! as GoToTarget).destination;

PdfDictionary _follow(PdfObjects pdf, PdfDictionary parent, String key) =>
    pdf.resolve(parent[key]!).require<PdfDictionary>();

PdfObjects _updateObjects(Uint8List saved, Uint8List updated) {
  // Read just the appended xref in the structural assertions. All objects
  // inspected through this view must have been rewritten by the update.
  final suffix = latin1.decode(Uint8List.sublistView(updated, saved.length));
  final prev = suffix.lastIndexOf('/Prev ');
  expect(
    suffix.substring(prev),
    startsWith('/Prev ${PdfObjects(saved).startXref}'),
  );
  final detached = Uint8List.fromList(updated)
    ..setRange(
      saved.length + prev,
      saved.length + prev + 5,
      ascii.encode('/Base'),
    );
  return PdfObjects(detached);
}

Uint8List _fixture({String next = '', int kid = 4}) => classicPdf({
  1: r'<< /Type /Catalog /Pages 2 0 R /Outlines 5 0 R /O#74her (cat\141log) >>',
  2: '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  3: '<< /Type /Pages /Parent 2 0 R /Kids [$kid 0 R] /Count 1 >>',
  4: '<< /Type /Page /Parent 3 0 R /MediaBox [0 0 72 72] >>',
  5: '<< /Type /Outlines /First 6 0 R /Last 6 0 R /Count 1 /Extra <a B c> >>',
  6:
      r'<< /Parent 5 0 R /Title (Old) /C [.4 0 .6] /F 2 /SE 7 0 R '
      r'/A << /S /URI /URI (https://example.org/\(outline\)) >> '
      '/For#65ign [true % preserve this comment\n null] $next >>',
  7: '<< /Producer (Test) >>',
}, trailer: '/Root 1 0 R /Info 7 0 R /ID [<AA> <bb>]');
