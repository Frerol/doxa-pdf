// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:typed_data';

import 'package:doxa_engine/src/engine/pdf_objects.dart';

/// Generates variations of the repository's synthetic classic-xref fixtures.
Uint8List addLabelTree(Uint8List input, String tree) {
  final pdf = PdfObjects(input, allowEncrypted: true);
  final root = pdf.trailer['Root']!.require<PdfReference>();
  final catalog = pdf.read(root).require<PdfDictionary>();
  String token(PdfValue value) => latin1.decode(value.bytes);
  final out = BytesBuilder(copy: false)..add(input);
  void add(String syntax) => out.add(latin1.encode(syntax));
  add('\n');
  final objectOffset = out.length;
  add('${root.number} ${root.generation} obj\n<< /PageLabels $tree\n');
  for (final entry in catalog.entries) {
    if (entry.key != 'PageLabels') add('/${entry.key} ${token(entry.value)}\n');
  }
  add('>>\nendobj\n');
  final xref = out.length;
  add(
    'xref\n${root.number} 1\n'
    '${objectOffset.toString().padLeft(10, '0')} '
    '${root.generation.toString().padLeft(5, '0')} n \n'
    'trailer\n<< /Prev ${pdf.startXref} ',
  );
  for (final entry in pdf.trailer.entries) {
    add('/${entry.key} ${token(entry.value)} ');
  }
  add('>>\nstartxref\n$xref\n%%EOF\n');
  return out.takeBytes();
}
