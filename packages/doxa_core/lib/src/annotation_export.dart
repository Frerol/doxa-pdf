// SPDX-License-Identifier: GPL-3.0-or-later

import 'annotation.dart';

/// An outline entry for grouping an export: its title, the zero-based page
/// it starts on, and its depth (0 for top level), in document order.
typedef ExportSection = ({String title, int page, int level});

/// The words an export uses around the annotations; the app passes
/// translated ones. The defaults are English.
final class ExportStrings {
  const ExportStrings({
    this.page = _page,
    this.pageReference = _pageReference,
    this.handwriting = 'Handwriting',
  });

  /// A heading for a page, when grouping by page.
  final String Function(String label) page;

  /// The short reference to a page after each item.
  final String Function(String label) pageReference;

  /// What an ink annotation is called, when ink is included.
  final String handwriting;

  static String _page(String label) => 'Page $label';
  static String _pageReference(String label) => 'p. $label';
}

/// What goes into an export and how it is grouped (FR-ANNO-005).
final class ExportOptions {
  const ExportOptions({
    this.bySection = true,
    this.includeInk = false,
    this.colours,
    this.labels,
  });

  /// Group by outline section when there is an outline; by page otherwise.
  final bool bySection;

  /// Include ink annotations, as a line naming them; off by default.
  final bool includeInk;

  /// Only annotations of these colours (0xRRGGBB); all when null.
  final Set<int>? colours;

  /// Only annotations whose colour has one of these labels; all when null.
  final Set<String>? labels;
}

/// Highlights and notes of a document as Markdown or plain text
/// (FR-ANNO-005): the document title, then each section (or page) with its
/// annotations in reading order. A text markup shows the text it covers,
/// its note, its colour label and a link to its page.
final class AnnotationExport {
  AnnotationExport({
    required this.title,
    required Iterable<Annotation> annotations,
    this.pageLabel,
    this.sections = const [],
    this.colourLabels = const {},
    this.strings = const ExportStrings(),
  }) : annotations = List.unmodifiable(annotations);

  final String title;
  final List<Annotation> annotations;

  /// The label of a zero-based page (for example "iv"); the page number
  /// when null or when it gives null.
  final String? Function(int page)? pageLabel;

  /// The outline in document order.
  final List<ExportSection> sections;

  /// Colour labels (FR-MARK-011) by colour, 0xRRGGBB.
  final Map<int, String> colourLabels;
  final ExportStrings strings;

  String markdown([ExportOptions options = const ExportOptions()]) {
    final out = StringBuffer('# ${_escape(title)}\n');
    for (final group in _groups(options)) {
      if (group.heading case final heading?) {
        final level = (2 + group.level).clamp(2, 6);
        out.write('\n${'#' * level} ${_escape(heading)}\n');
      }
      for (final a in group.items) {
        out.write('\n');
        final quote = _quote(a);
        if (quote != null) out.write('> ${_escape(quote)}\n');
        if (a is InkAnnotation) out.write('*${strings.handwriting}*\n');
        final note = _note(a);
        if (note != null) {
          if (quote != null) out.write('\n');
          // Each line of the note stays its own line.
          out.write('${note.split('\n').map(_escape).join('  \n')}\n');
        }
        final label = _label(a.pageIndex);
        final reference =
            '[${_escape(strings.pageReference(label))}](#page=${a.pageIndex + 1})';
        final colour = _colourLabel(a);
        out.write(
          '\n$reference${colour == null ? '' : ' · ${_escape(colour)}'}\n',
        );
      }
    }
    return out.toString();
  }

  String plainText([ExportOptions options = const ExportOptions()]) {
    final out = StringBuffer('$title\n${'=' * title.length}\n');
    for (final group in _groups(options)) {
      if (group.heading case final heading?) {
        out.write('\n${'  ' * group.level}$heading\n');
      }
      for (final a in group.items) {
        out.write('\n');
        final quote = _quote(a);
        if (quote != null) out.write('"$quote"\n');
        if (a is InkAnnotation) out.write('[${strings.handwriting}]\n');
        final note = _note(a);
        if (note != null) out.write('$note\n');
        final colour = _colourLabel(a);
        out.write(
          '(${strings.pageReference(_label(a.pageIndex))}'
          '${colour == null ? '' : ', $colour'})\n',
        );
      }
    }
    return out.toString();
  }

  String _label(int page) => pageLabel?.call(page) ?? '${page + 1}';

  String? _colourLabel(Annotation a) =>
      a.color == null ? null : colourLabels[a.color! & 0xFFFFFF];

  /// The text a markup covers, as one paragraph.
  static String? _quote(Annotation a) {
    if (a is! TextMarkup) return null;
    final text = a.text?.replaceAll(RegExp(r'\s*[\r\n]+\s*'), ' ').trim();
    return text == null || text.isEmpty ? null : text;
  }

  static String? _note(Annotation a) {
    final note = a.contents?.replaceAll('\r\n', '\n').trim();
    return note == null || note.isEmpty ? null : note;
  }

  bool _wanted(Annotation a, ExportOptions options) {
    final exported = switch (a) {
      TextMarkup() => _quote(a) != null || _note(a) != null,
      InkAnnotation() => options.includeInk,
      _ => _note(a) != null,
    };
    if (!exported) return false;
    final rgb = a.color == null ? null : a.color! & 0xFFFFFF;
    if (options.colours case final colours?
        when rgb == null || !colours.contains(rgb)) {
      return false;
    }
    if (options.labels case final labels?) {
      final label = rgb == null ? null : colourLabels[rgb];
      if (label == null || !labels.contains(label)) return false;
    }
    return true;
  }

  /// Annotations grouped by section or page, each group in reading order:
  /// by page, then top to bottom, then left to right.
  List<({String? heading, int level, List<Annotation> items})> _groups(
    ExportOptions options,
  ) {
    final items = annotations.where((a) => _wanted(a, options)).toList()
      ..sort((a, b) {
        final byPage = a.pageIndex.compareTo(b.pageIndex);
        if (byPage != 0) return byPage;
        final aTop = a.rect.normalized(), bTop = b.rect.normalized();
        final byTop = bTop.top.compareTo(aTop.top);
        return byTop != 0 ? byTop : aTop.left.compareTo(bTop.left);
      });
    final groups = <({String? heading, int level, List<Annotation> items})>[];
    if (options.bySection && sections.isNotEmpty) {
      int? current;
      for (final a in items) {
        // The deepest section that starts on or before the page: the last
        // one in document order.
        int? section;
        for (var i = 0; i < sections.length; i++) {
          if (sections[i].page <= a.pageIndex) section = i;
        }
        if (groups.isEmpty || section != current) {
          current = section;
          groups.add((
            heading: section == null ? null : sections[section].title,
            level: section == null ? 0 : sections[section].level,
            items: [],
          ));
        }
        groups.last.items.add(a);
      }
    } else {
      for (final a in items) {
        if (groups.isEmpty ||
            groups.last.items.first.pageIndex != a.pageIndex) {
          groups.add((
            heading: strings.page(_label(a.pageIndex)),
            level: 0,
            items: [],
          ));
        }
        groups.last.items.add(a);
      }
    }
    return groups;
  }

  static final _special = RegExp(r'([\\`*_\[\]<>#|~])');
  static final _lineStart = RegExp(r'^(\s*)([-+=]|\d+\.)');

  /// Escapes what Markdown would read as markup.
  static String _escape(String text) => text
      .replaceAllMapped(_special, (m) => '\\${m[1]}')
      .replaceAllMapped(_lineStart, (m) {
        final mark = m[2]!;
        return mark.endsWith('.')
            ? '${m[1]}${mark.substring(0, mark.length - 1)}\\.'
            : '${m[1]}\\$mark';
      });
}
