// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:typed_data';

import 'package:doxa_core/doxa_core.dart' show DoxaMarker;

import '../api/types.dart';
import 'pdf_objects.dart';

/// Appends [entries], as the whole outline, to [saved], the output of a
/// PDFium full save. The update is temporary: a second full save folds it,
/// so it never reaches the disk (ADR-0018). Throws [PdfStructureException]
/// when [saved] is not laid out as PDFium writes it, and [ArgumentError] for
/// a source or page that does not exist.
Uint8List writeOutline(Uint8List saved, List<OutlineEntry> entries) =>
    writeNavigation(saved, outline: entries);

/// Appends what PDFium cannot write: the [outline], the [pageLabels]
/// (ADR-0019), and the blend mode of the area highlights on [areaPages]
/// (ADR-0024).
Uint8List writeNavigation(
  Uint8List saved, {
  List<OutlineEntry>? outline,
  String? pageLabels,
  Iterable<int> areaPages = const [],
}) =>
    _OutlineWriter(PdfObjects(saved))
        .write(saved, outline, pageLabels, areaPages);

typedef _Source = ({PdfReference reference, PdfDictionary dictionary});
typedef _Update = (Map<String, String>, PdfDictionary?);

final class _OutlineWriter {
  _OutlineWriter(this.pdf) : _size = pdf.size;

  final PdfObjects pdf;
  int _size;
  final _updates = <PdfReference, _Update>{};
  final _streams = <PdfReference, Uint8List>{};
  final _sources = <String, _Source>{};
  final _seen = <PdfReference>{};
  final _used = <PdfReference>{};
  late final PdfReference _catalogRef = _required(pdf.trailer, 'Root');
  late final PdfDictionary _catalog = pdf
      .read(_catalogRef)
      .require<PdfDictionary>();
  late final _rootRef = _catalog['Outlines']?.value;
  late final List<PdfReference> _pages = _readPages();

  // Match the read-side outline limits in PdfiumBackend.
  static const _maxDepth = 64;
  static const _maxEntries = 20000;

  Uint8List write(
    Uint8List saved,
    List<OutlineEntry>? entries,
    String? pageLabels,
    Iterable<int> areaPages,
  ) {
    final catalog = _copy(_catalog);
    if (entries != null) _writeOutline(catalog, entries);
    if (pageLabels != null) catalog['PageLabels'] = pageLabels;
    for (final page in areaPages) {
      if (page >= 0 && page < _pages.length) _blendAreas(_pages[page]);
    }
    _updates[_catalogRef] = (catalog, _catalog);
    return _append(saved);
  }

  /// Gives the appearances of Doxa's area highlights on [page] the `/GS`
  /// they name, with the Multiply blend mode, so the text under them stays
  /// readable in every reader. One laid out in another way is left alone.
  void _blendAreas(PdfReference page) {
    final List<PdfValue> annotations;
    try {
      final value = _dictionary(pdf.read(page))['Annots'];
      if (value == null) return;
      annotations = pdf.resolve(value).require<List<PdfValue>>();
    } on PdfStructureException {
      return;
    }
    for (final value in annotations) {
      try {
        final annotation = _dictionary(value);
        if (annotation['Subtype']?.value != 'Highlight' ||
            !annotation.containsKey(DoxaMarker.areaKey)) {
          continue;
        }
        final appearance = _optionalDictionary(annotation['AP'])?['N']?.value;
        if (appearance is! PdfReference) continue;
        final (:dictionary, :data) = pdf.readStream(appearance);
        final opacity = switch (annotation['CA']) {
          final ca? => pdf.resolve(ca).require<num>().toDouble(),
          null => 1.0,
        };
        final alpha = _coordinate(opacity);
        final fields = _copy(dictionary)
          ..['Length'] = '${data.length}'
          ..['Resources'] =
              '<< /ExtGState << /GS << /Type /ExtGState /BM /Multiply '
              '/CA $alpha /ca $alpha /AIS false >> >> >>';
        _updates[appearance] = (fields, dictionary);
        _streams[appearance] = data;
      } on PdfStructureException {
        continue;
      }
    }
  }

  void _writeOutline(Map<String, String> catalog, List<OutlineEntry> entries) {
    final oldRoot = _catalog['Outlines'];
    if (_rootRef == _catalogRef) {
      throw const PdfStructureException('Outline root points to the catalog');
    }
    final oldDictionary = _optionalDictionary(oldRoot);
    _indexSources(oldDictionary?['First'], '', 0);
    if (entries.isEmpty) {
      catalog.remove('Outlines');
    } else {
      final root = _rootRef;
      final rootRef = root is PdfReference && oldDictionary != null
          ? root
          : _allocate();
      final dictionary = _copy(oldDictionary);
      dictionary.putIfAbsent('Type', () => '/Outlines');
      _writeChildren(dictionary, rootRef, entries, 0, open: true);
      _updates[rootRef] = (dictionary, oldDictionary);
      catalog['Outlines'] = _reference(rootRef);
    }
  }

  PdfDictionary _dictionary(PdfValue value) =>
      pdf.resolve(value).require<PdfDictionary>();

  PdfDictionary? _optionalDictionary(PdfValue? value) {
    if (value == null) return null;
    final resolved = pdf.resolve(value);
    return resolved.value == null ? null : resolved.require<PdfDictionary>();
  }

  T _required<T>(PdfDictionary dictionary, String key) =>
      dictionary[key]?.require<T>() ??
      (throw PdfStructureException('Missing /$key'));

  void _indexSources(PdfValue? link, String prefix, int depth) {
    var index = 0;
    while (link?.value != null) {
      final reference = link!.require<PdfReference>();
      if (depth >= _maxDepth ||
          _seen.length >= _maxEntries ||
          reference == _rootRef ||
          reference == _catalogRef ||
          !_seen.add(reference)) {
        throw const PdfStructureException('Outline exceeds limits or loops');
      }
      final path = '$prefix${index++}';
      final dictionary = pdf.read(reference).require<PdfDictionary>();
      _sources[path] = (reference: reference, dictionary: dictionary);
      _indexSources(dictionary['First'], '$path/', depth + 1);
      link = dictionary['Next'];
    }
  }

  PdfReference _allocate() {
    if (_size >= 0x80000000) {
      throw const PdfStructureException('No available object numbers');
    }
    return (number: _size++, generation: 0);
  }

  int _written = 0;

  /// Returns how many descendants would be visible if this parent were open.
  /// ISO 32000-1 §12.3.3 counts open branches through their visible children.
  int _writeChildren(
    Map<String, String> parent,
    PdfReference parentRef,
    List<OutlineEntry> entries,
    int depth, {
    required bool open,
  }) {
    parent
      ..remove('First')
      ..remove('Last')
      ..remove('Count');
    if (entries.isEmpty) return 0;
    if (depth >= _maxDepth || entries.length > _maxEntries - _written) {
      throw ArgumentError('Outline exceeds the entry or depth limit');
    }
    _written += entries.length;
    final siblings = [for (final entry in entries) _prepare(entry)];
    var visible = siblings.length;
    for (var i = 0; i < siblings.length; i++) {
      final (reference, dictionary, childOpen, original) = siblings[i];
      dictionary['Parent'] = _reference(parentRef);
      dictionary.remove('Prev');
      dictionary.remove('Next');
      if (i > 0) dictionary['Prev'] = _reference(siblings[i - 1].$1);
      if (i + 1 < siblings.length) {
        dictionary['Next'] = _reference(siblings[i + 1].$1);
      }
      final descendants = _writeChildren(
        dictionary,
        reference,
        entries[i].children,
        depth + 1,
        open: childOpen,
      );
      if (childOpen) visible += descendants;
      _updates[reference] = (dictionary, original);
    }
    parent['First'] = _reference(siblings.first.$1);
    parent['Last'] = _reference(siblings.last.$1);
    parent['Count'] = '${open ? visible : -visible}';
    return visible;
  }

  (PdfReference, Map<String, String>, bool, PdfDictionary?) _prepare(
    OutlineEntry entry,
  ) {
    final path = entry.source;
    final source = path == null ? null : _sources[path.join('/')];
    if (path != null && (source == null || !_used.add(source.reference))) {
      throw ArgumentError.value(path, 'source', 'Missing or repeated entry');
    }
    final dictionary = _copy(source?.dictionary);
    final title = entry.title;
    if (title != null) {
      final hex = StringBuffer('<FEFF');
      for (final unit in title.codeUnits) {
        hex.write(unit.toRadixString(16).padLeft(4, '0'));
      }
      dictionary['Title'] = '${hex.toString()}>';
    } else if (source == null) {
      throw ArgumentError('A new outline entry needs a title');
    }
    if (entry.destination case final destination?) {
      dictionary
        ..remove('A')
        ..['Dest'] = _destination(destination);
    } else if (entry.clearDestination) {
      dictionary
        ..remove('A')
        ..remove('Dest');
    }
    final count = source?.dictionary['Count'];
    final open =
        entry.open ?? (count != null && pdf.resolve(count).require<int>() > 0);
    return (
      source?.reference ?? _allocate(),
      dictionary,
      open,
      source?.dictionary,
    );
  }

  String _destination(PdfDestination destination) {
    final index = destination.pageIndex;
    if (index < 0 || index >= _pages.length) {
      throw ArgumentError.value(index, 'pageIndex', 'Outside the page tree');
    }
    final page = _reference(_pages[index]);
    final x = destination.x;
    final y = destination.y;
    return x == null && y == null
        ? '[$page /Fit]'
        : '[$page /XYZ ${_coordinate(x)} ${_coordinate(y)} null]';
  }

  List<PdfReference> _readPages() {
    final pages = <PdfReference>[];
    final seen = <PdfReference>{};
    void visit(PdfReference reference, int depth) {
      if (depth > _maxDepth || !seen.add(reference)) {
        throw const PdfStructureException('Page tree exceeds limits or loops');
      }
      final node = _dictionary(pdf.read(reference));
      switch (node['Type']?.value) {
        case 'Page':
          pages.add(reference);
        case 'Pages':
          final kids = pdf.resolve(
            node['Kids'] ??
                (throw const PdfStructureException('Missing /Kids')),
          );
          for (final kid in kids.require<List<PdfValue>>()) {
            visit(kid.require<PdfReference>(), depth + 1);
          }
        default:
          throw const PdfStructureException('Invalid page tree node');
      }
    }

    visit(_required(_catalog, 'Pages'), 0);
    return pages;
  }

  Uint8List _append(Uint8List saved) {
    final out = BytesBuilder(copy: false)..add(saved);
    void add(String text) => out.add(latin1.encode(text));
    add('\n');
    final references = _updates.keys.toList()
      ..sort((a, b) => a.number.compareTo(b.number));
    final offsets = <int>[];
    for (final reference in references) {
      offsets.add(out.length);
      add('${reference.number} ${reference.generation} obj\n<<');
      final (fields, original) = _updates[reference]!;
      for (final field in fields.entries) {
        final key = original?[field.key]?.keyToken ?? '/${field.key}';
        add('\n$key ${field.value}');
      }
      add('\n>>');
      if (_streams[reference] case final data?) {
        add('\nstream\n');
        out.add(data);
        add('\nendstream');
      }
      add('\nendobj\n');
    }
    final xref = out.length;
    add('xref\n');
    var first = 0;
    while (first < references.length) {
      var end = first + 1;
      while (end < references.length &&
          references[end].number == references[end - 1].number + 1) {
        end++;
      }
      add('${references[first].number} ${end - first}\n');
      for (var i = first; i < end; i++) {
        final offset = offsets[i].toString().padLeft(10, '0');
        final generation = references[i].generation.toString().padLeft(5, '0');
        add('$offset $generation n \n');
      }
      first = end;
    }
    add(
      'trailer\n<< /Size $_size /Root ${_reference(_catalogRef)} '
      '/Prev ${pdf.startXref}',
    );
    for (final key in ['Info', 'ID']) {
      if (pdf.trailer[key] case final value?) {
        add(' /$key ${latin1.decode(value.bytes)}');
      }
    }
    add(' >>\nstartxref\n$xref\n%%EOF\n');
    return out.takeBytes();
  }
}

String _reference(PdfReference reference) =>
    '${reference.number} ${reference.generation} R';

Map<String, String> _copy(PdfDictionary? dictionary) => {
  if (dictionary != null)
    for (final field in dictionary.entries)
      field.key: latin1.decode(field.value.bytes),
};

String _coordinate(double? value) {
  if (value == null) return 'null';
  if (!value.isFinite) throw ArgumentError.value(value, 'coordinate');
  final parts = value.abs().toString().split('e');
  if (parts.length == 1) return value.toString();
  // PDF numbers have no exponent notation.
  final mantissa = parts.first.split('.');
  final digits = mantissa.join();
  final point = mantissa.first.length + int.parse(parts.last);
  final sign = value < 0 ? '-' : '';
  if (point <= 0) return '${sign}0.${'0' * -point}$digits';
  if (point >= digits.length) {
    return '$sign$digits${'0' * (point - digits.length)}';
  }
  return '$sign${digits.substring(0, point)}.${digits.substring(point)}';
}
