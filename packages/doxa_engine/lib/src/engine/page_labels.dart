// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:typed_data';

import 'pdf_objects.dart';

/// The range and offset that give an existing page its label. Keeping the
/// range identity lets undo join ranges again without flattening their styles.
typedef PageLabel = ({
  LabelRange range,
  int offset,
  String? text,
  String? base,
});

final class LabelRange {
  const LabelRange(this.style, this.prefix, this.start, {this.hasType = false});
  final String? style;
  final String? prefix;
  final int? start;
  final bool hasType;

  String at(int offset) {
    final number = (start ?? 1) + offset;
    return '<<${hasType ? ' /Type /PageLabel' : ''}'
        '${style == null ? '' : ' /S /$style'}'
        '${prefix == null ? '' : ' /P $prefix'}'
        '${start != null || (style != null && offset != 0) ? ' /St $number' : ''} >>';
  }
}

/// Reads the ISO 32000-1 §7.9.7 number tree from a PDFium full save.
List<PageLabel>? readPageLabels(Uint8List snapshot, List<String?> labels) {
  final pdf = PdfObjects(snapshot, allowEncrypted: true);
  final catalog = pdf
      .resolve(
        pdf.trailer['Root'] ??
            (throw const PdfStructureException('Missing /Root')),
      )
      .require<PdfDictionary>();
  final tree = catalog['PageLabels'];
  if (tree == null) return null;
  if (pdf.trailer.containsKey('Encrypt')) {
    throw const PdfStructureException('Encrypted page labels');
  }

  final ranges = <int, LabelRange>{};
  final visited = <PdfValue>{};
  void read(PdfValue value, int depth) {
    final node = pdf.resolve(value);
    if (depth > 64 || !visited.add(node)) {
      throw const PdfStructureException('Cyclic or deep page label tree');
    }
    final dict = node.require<PdfDictionary>();
    final kids = dict['Kids'], nums = dict['Nums'];
    if (dict.keys.any((key) => !['Kids', 'Nums', 'Limits'].contains(key)) ||
        (kids == null) == (nums == null)) {
      throw const PdfStructureException('Unsupported page label tree');
    }
    if (kids != null) {
      for (final child in pdf.resolve(kids).require<List<PdfValue>>()) {
        read(child, depth + 1);
      }
      return;
    }
    final values = pdf.resolve(nums!).require<List<PdfValue>>();
    if (values.length.isOdd) {
      throw const PdfStructureException('Incomplete page label range');
    }
    for (var i = 0; i < values.length; i += 2) {
      final index = pdf.resolve(values[i]).require<int>();
      final range = pdf.resolve(values[i + 1]).require<PdfDictionary>();
      final style = range['S'], prefix = range['P'], start = range['St'];
      final styleToken = style == null
          ? null
          : pdf.resolve(style).require<String>();
      final type = range['Type'];
      final prefixValue = prefix == null ? null : pdf.resolve(prefix);
      final startValue = start == null
          ? null
          : pdf.resolve(start).require<int>();
      if (index < 0 ||
          index >= labels.length ||
          ranges.containsKey(index) ||
          range.keys.any((key) => !['Type', 'S', 'P', 'St'].contains(key)) ||
          (type != null && pdf.resolve(type).value != 'PageLabel') ||
          (styleToken != null &&
              !['D', 'r', 'R', 'a', 'A'].contains(styleToken)) ||
          (prefixValue != null && prefixValue.value is! PdfStringKind) ||
          (startValue != null && startValue < 1)) {
        throw const PdfStructureException('Unsupported page label range');
      }
      ranges[index] = LabelRange(
        styleToken,
        prefixValue == null ? null : latin1.decode(prefixValue.bytes),
        startValue,
        hasType: type != null,
      );
    }
  }

  read(tree, 0);
  if (!ranges.containsKey(0)) {
    throw const PdfStructureException('Missing first page label range');
  }
  var range = ranges[0]!;
  var start = 0;
  final pages = <PageLabel>[];
  for (final (i, text) in labels.indexed) {
    if (ranges[i] case final next?) {
      range = next;
      start = i;
    }
    // A saved note range is a literal label. Recover its base from the
    // preceding label so insertion after it can continue the suffixes.
    final previous = pages.lastOrNull;
    final base = previous?.base ?? previous?.text ?? '';
    final continued =
        range.style == null &&
        range.prefix != null &&
        text != null &&
        text.startsWith(base) &&
        _isSuffix(text.substring(base.length), labels.length);
    pages.add((
      range: range,
      offset: i - start,
      text: text,
      base: continued ? base : null,
    ));
  }
  return pages;
}

bool _isSuffix(String text, int pageCount) {
  var ordinal = 0;
  for (final letter in text.codeUnits) {
    if (letter < 97 || letter > 122) return false;
    ordinal = ordinal * 26 + letter - 96;
    if (ordinal > pageCount) return false;
  }
  return ordinal != 0;
}

String writePageLabels(List<PageLabel> pages) {
  final out = StringBuffer('<< /Nums [');
  PageLabel? previous;
  for (final (i, page) in pages.indexed) {
    if (previous == null ||
        previous.range != page.range ||
        previous.offset + 1 != page.offset) {
      out.write(' $i ${page.range.at(page.offset)}');
    }
    previous = page;
  }
  return (out..write(' ] >>')).toString();
}

List<String> noteLabels(Iterable<String?> labels, String base, int count) {
  final used = labels.toSet();
  String suffix(int i) => i < 26
      ? String.fromCharCode(97 + i)
      : suffix(i ~/ 26 - 1) + String.fromCharCode(97 + i % 26);
  var next = 0;
  return List.generate(count, (_) {
    String label;
    do {
      label = base + suffix(next++);
    } while (!used.add(label));
    return label;
  });
}

PageLabel noteLabel(String text, String base) {
  final hex = text.codeUnits.map(
    (unit) => unit.toRadixString(16).padLeft(4, '0'),
  );
  return (
    range: LabelRange(null, '<FEFF${hex.join()}>', null),
    offset: 0,
    text: text,
    base: base,
  );
}
