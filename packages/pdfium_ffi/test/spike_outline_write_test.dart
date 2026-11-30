// SPDX-License-Identifier: GPL-3.0-or-later

// Spike for #244 (FR-BOOK-003): can Doxa write a document outline although
// PDFium has no API for it? Throwaway: kept on a spike branch, never merged.
//
// Plan under test:
// 1. PDFium full save (FPDF_SaveAsCopy, flags 0), as Doxa saves today.
// 2. Inspect what it wrote: a classic xref table and no object streams would
//    make the catalog a plain object that Dart can read.
// 3. Dart appends one update: the outline objects and a new catalog with
//    /Outlines.
// 4. PDFium opens the result and reads the outline back.
// 5. A second PDFium full save folds the update in: one %%EOF, outline kept.

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:pdfium_ffi/pdfium_ffi.dart';
import 'package:test/test.dart';

late PdfiumBindings pdfium;
void Function(List<int>)? _sink;

int _writeBlockImpl(
  Pointer<FPDF_FILEWRITE_> self,
  Pointer<Void> data,
  int size,
) {
  _sink!(Uint8List.fromList(data.cast<Uint8>().asTypedList(size)));
  return 1;
}

final _writeBlock =
    Pointer.fromFunction<
      Int Function(Pointer<FPDF_FILEWRITE_>, Pointer<Void>, UnsignedLong)
    >(_writeBlockImpl, 0);

/// Opens [bytes], runs [body], closes.
T withDoc<T>(Uint8List bytes, T Function(Pointer<fpdf_document_t__>) body) {
  final buffer = malloc<Uint8>(bytes.length);
  buffer.asTypedList(bytes.length).setAll(0, bytes);
  final doc = pdfium.FPDF_LoadMemDocument64(
    buffer.cast(),
    bytes.length,
    nullptr,
  );
  if (doc == nullptr) {
    malloc.free(buffer);
    throw StateError('PDFium cannot open: ${pdfium.FPDF_GetLastError()}');
  }
  try {
    return body(doc);
  } finally {
    pdfium.FPDF_CloseDocument(doc);
    malloc.free(buffer);
  }
}

Uint8List fullSave(Pointer<fpdf_document_t__> doc) {
  final out = BytesBuilder(copy: false);
  final writer = calloc<FPDF_FILEWRITE_>();
  writer.ref
    ..version = 1
    ..WriteBlock = _writeBlock;
  _sink = out.add;
  try {
    expect(pdfium.FPDF_SaveAsCopy(doc, writer, 0), isNot(0));
  } finally {
    _sink = null;
    calloc.free(writer);
  }
  return out.takeBytes();
}

/// (title, page index) of each top-level bookmark, then of their children.
List<(String, int, int)> readOutline(Pointer<fpdf_document_t__> doc) {
  final out = <(String, int, int)>[];
  void walk(Pointer<fpdf_bookmark_t__> item, int depth) {
    while (item != nullptr) {
      final length = pdfium.FPDFBookmark_GetTitle(item, nullptr, 0);
      final buffer = calloc<Uint16>(length ~/ 2 + 1);
      pdfium.FPDFBookmark_GetTitle(item, buffer.cast(), length);
      final title = String.fromCharCodes(buffer.asTypedList(length ~/ 2 - 1));
      calloc.free(buffer);
      final dest = pdfium.FPDFBookmark_GetDest(doc, item);
      final page = dest == nullptr
          ? -1
          : pdfium.FPDFDest_GetDestPageIndex(doc, dest);
      out.add((title, page, depth));
      walk(pdfium.FPDFBookmark_GetFirstChild(doc, item), depth + 1);
      item = pdfium.FPDFBookmark_GetNextSibling(doc, item);
    }
  }

  walk(pdfium.FPDFBookmark_GetFirstChild(doc, nullptr), 0);
  return out;
}

String latin1Text(Uint8List bytes) => latin1.decode(bytes);

/// The structure of a saved file.
({bool xrefStream, bool objectStreams, int tables, int eofs}) structure(
  Uint8List bytes,
) {
  final text = latin1Text(bytes);
  return (
    xrefStream: RegExp(r'/Type\s*/XRef').hasMatch(text),
    objectStreams: RegExp(r'/Type\s*/ObjStm').hasMatch(text),
    tables: RegExp(r'(^|[\r\n])xref[\r\n]').allMatches(text).length,
    eofs: '%%EOF'.allMatches(text).length,
  );
}

/// The PDF text string of [s] (UTF-16BE with BOM), as a hex string.
String pdfText(String s) {
  final units = [0xFE, 0xFF];
  for (final u in s.codeUnits) {
    units
      ..add(u >> 8)
      ..add(u & 0xFF);
  }
  return '<${units.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}>';
}

/// Appends an outline to [saved], a PDFium full save (classic xref, plain
/// objects). [entries] are (title, page index, depth) in document order.
Uint8List appendOutline(Uint8List saved, List<(String, int, int)> entries) {
  final text = latin1Text(saved);
  final trailer = RegExp(
    r'trailer\s*<<(.*?)>>\s*startxref',
    dotAll: true,
  ).allMatches(text).last.group(1)!;
  final root = int.parse(
    RegExp(r'/Root\s+(\d+)\s+0\s+R').firstMatch(trailer)!.group(1)!,
  );
  final size = int.parse(
    RegExp(r'/Size\s+(\d+)').firstMatch(trailer)!.group(1)!,
  );
  final prev = int.parse(
    RegExp(r'startxref\s*(\d+)\s*%%EOF\s*$').firstMatch(text)!.group(1)!,
  );
  String objectBody(int number) {
    final match = RegExp(
      '(^|[\\r\\n])$number 0 obj\\s*(.*?)\\s*endobj',
      dotAll: true,
    ).firstMatch(text)!;
    return match.group(2)!;
  }

  final catalog = objectBody(root);
  // The page objects in order, from the page tree.
  final pagesRoot = int.parse(
    RegExp(r'/Pages\s+(\d+)\s+0\s+R').firstMatch(catalog)!.group(1)!,
  );
  final pages = <int>[];
  void collect(int number) {
    final body = objectBody(number);
    if (RegExp(r'/Type\s*/Pages\b').hasMatch(body)) {
      final kids = RegExp(
        r'/Kids\s*\[(.*?)\]',
        dotAll: true,
      ).firstMatch(body)!.group(1)!;
      for (final kid in RegExp(r'(\d+)\s+0\s+R').allMatches(kids)) {
        collect(int.parse(kid.group(1)!));
      }
    } else {
      pages.add(number);
    }
  }

  collect(pagesRoot);

  // Object numbers: the outline root, then one per entry.
  final outlines = size;
  final first = size + 1;
  final objects = <int, String>{};
  // Parent of each entry: the last entry one level up, or the root.
  final parents = <int>[];
  final stack = <int>[];
  for (final (i, (_, _, depth)) in entries.indexed) {
    while (stack.length > depth) {
      stack.removeLast();
    }
    parents.add(stack.isEmpty ? outlines : first + stack.last);
    stack.add(i);
  }
  for (final (i, (title, page, _)) in entries.indexed) {
    final number = first + i;
    final siblings = [
      for (var j = 0; j < entries.length; j++)
        if (parents[j] == parents[i]) j,
    ];
    final at = siblings.indexOf(i);
    final children = [
      for (var j = 0; j < entries.length; j++)
        if (parents[j] == number) j,
    ];
    final keys = StringBuffer(
      '<< /Title ${pdfText(title)} /Parent ${parents[i]} 0 R',
    );
    if (at > 0) keys.write(' /Prev ${first + siblings[at - 1]} 0 R');
    if (at < siblings.length - 1)
      keys.write(' /Next ${first + siblings[at + 1]} 0 R');
    if (children.isNotEmpty) {
      keys.write(
        ' /First ${first + children.first} 0 R /Last ${first + children.last} 0 R'
        ' /Count ${children.length}',
      );
    }
    keys.write(' /Dest [${pages[page]} 0 R /Fit] >>');
    objects[number] = keys.toString();
  }
  final top = [
    for (var j = 0; j < entries.length; j++)
      if (parents[j] == outlines) j,
  ];
  objects[outlines] =
      '<< /Type /Outlines /First ${first + top.first} 0 R /Last ${first + top.last} 0 R'
      ' /Count ${top.length} >>';
  // The catalog again, with /Outlines (replacing any old one).
  final dict = catalog.trim();
  final inner = dict
      .substring(2, dict.length - 2)
      .replaceAll(RegExp(r'/Outlines\s+\d+\s+\d+\s+R'), '');
  objects[root] = '<<$inner /Outlines $outlines 0 R >>';

  final out = BytesBuilder(copy: false)..add(saved);
  var offset = saved.length;
  void write(String s) {
    final bytes = latin1.encode(s);
    out.add(bytes);
    offset += bytes.length;
  }

  write('\n');
  final offsets = <int, int>{};
  for (final number in objects.keys.toList()..sort()) {
    offsets[number] = offset;
    write('$number 0 obj\n${objects[number]}\nendobj\n');
  }
  final xref = offset;
  final newSize = first + entries.length;
  final xrefText = StringBuffer('xref\n');
  // One subsection per object (simple and valid).
  for (final number in offsets.keys.toList()..sort()) {
    xrefText.write(
      '$number 1\n${offsets[number].toString().padLeft(10, '0')} 00000 n\r\n',
    );
  }
  write(xrefText.toString());
  final info =
      RegExp(r'/Info\s+\d+\s+\d+\s+R').firstMatch(trailer)?.group(0) ?? '';
  final id = RegExp(r'/ID\s*\[[^\]]*\]').firstMatch(trailer)?.group(0) ?? '';
  write(
    'trailer\n<< /Size $newSize /Root $root 0 R /Prev $prev $info $id >>\n'
    'startxref\n$xref\n%%EOF\n',
  );
  return out.takeBytes();
}

void main() {
  setUpAll(() {
    pdfium = openPdfium();
    final config = calloc<FPDF_LIBRARY_CONFIG_>();
    config.ref.version = 2;
    pdfium.FPDF_InitLibraryWithConfig(config);
    calloc.free(config);
  });
  tearDownAll(() => pdfium.FPDF_DestroyLibrary());

  final corpus = '${Directory.current.path}/../../test_corpus';
  for (final name in [
    'annotated-acrobat.pdf', // xref stream + object streams
    'rtl-cjk.pdf', // xref stream + object streams
    'navigation.pdf', // has an outline already
    'many-pages.pdf',
    'two-column-article.pdf',
  ]) {
    test('spike #244: $name', () {
      final original = File('$corpus/$name').readAsBytesSync();
      final before = structure(original);
      final saved = withDoc(original, fullSave);
      final afterSave = structure(saved);
      final pageCount = withDoc(saved, pdfium.FPDF_GetPageCount);
      final entries = [
        ('Capítulo 1 — Doxa', 0, 0),
        ('Seção 1.1', pageCount > 1 ? 1 : 0, 1),
        ('Seção 1.2 “aspas”', pageCount > 2 ? 2 : 0, 1),
        ('Capítulo 2', pageCount - 1, 0),
      ];
      final appended = appendOutline(saved, entries);
      final read = withDoc(appended, readOutline);
      final folded = withDoc(appended, fullSave);
      final afterFold = structure(folded);
      final readFolded = withDoc(folded, readOutline);
      final pagesFolded = withDoc(folded, pdfium.FPDF_GetPageCount);
      // ignore: avoid_print
      print(
        '$name: original=$before ${original.length}B\n'
        '  full save=$afterSave ${saved.length}B\n'
        '  appended outline read back=$read\n'
        '  folded=$afterFold ${folded.length}B pages=$pagesFolded/$pageCount '
        'outline=$readFolded',
      );
      // PDFium writes a classic table and plain objects. An old xref stream
      // can stay as an unused object; the second full save drops it.
      expect(afterSave.objectStreams, isFalse);
      expect(afterSave.tables, 1);
      expect(afterFold.xrefStream, isFalse);
      final out = Directory('/tmp/claude-0/spike-244')
        ..createSync(recursive: true);
      File('${out.path}/appended-$name').writeAsBytesSync(appended);
      File('${out.path}/folded-$name').writeAsBytesSync(folded);
      expect(read, entries);
      expect(readFolded, entries);
      expect(afterFold.eofs, 1);
      expect(pagesFolded, pageCount);
    });
  }
}
