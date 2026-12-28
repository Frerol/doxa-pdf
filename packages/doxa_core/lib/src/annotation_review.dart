// SPDX-License-Identifier: GPL-3.0-or-later

import 'annotation.dart';

/// The type a review row shows, with its icon (FR-ANNO-003).
enum ReviewKind {
  highlight,
  underline,
  strikeout,
  squiggly,
  areaHighlight,
  ink,
  line,
  arrow,
  polygon,
  polyline,
  note,
  rectangle,
  ellipse,
  stamp,
  textBox,
  other,
}

/// [a]'s kind: TextMarkup by `kind` (an `area` highlight is
/// [ReviewKind.areaHighlight]); InkAnnotation by `shape` (null is
/// [ReviewKind.ink]);
/// TextNote uses [ReviewKind.note] and TextBoxAnnotation uses
/// [ReviewKind.textBox]; ShapeAnnotation by `kind`; StampAnnotation is
/// [ReviewKind.stamp]; OtherAnnotation is [ReviewKind.other].
ReviewKind reviewKind(Annotation a) => switch (a) {
  TextMarkup() =>
    a.area
        ? ReviewKind.areaHighlight
        : switch (a.kind) {
            MarkupKind.highlight => ReviewKind.highlight,
            MarkupKind.underline => ReviewKind.underline,
            MarkupKind.strikeOut => ReviewKind.strikeout,
            MarkupKind.squiggly => ReviewKind.squiggly,
          },
  InkAnnotation() => switch (a.shape) {
    null => ReviewKind.ink,
    InkShape.line => ReviewKind.line,
    InkShape.arrow => ReviewKind.arrow,
    InkShape.polygon => ReviewKind.polygon,
    InkShape.polyline => ReviewKind.polyline,
  },
  TextNote() => ReviewKind.note,
  TextBoxAnnotation() => ReviewKind.textBox,
  ShapeAnnotation() => switch (a.kind) {
    ShapeKind.rectangle => ReviewKind.rectangle,
    ShapeKind.ellipse => ReviewKind.ellipse,
  },
  StampAnnotation() => ReviewKind.stamp,
  OtherAnnotation() => ReviewKind.other,
};

/// Whether [a] belongs in the review list: false for an annotation with the
/// Hidden flag, and for an OtherAnnotation whose subtype is Popup, Link or
/// Widget (not user annotations). True otherwise (FR-ANNO-003).
bool isReviewed(Annotation a) {
  if (a.isHidden) return false;
  if (a is OtherAnnotation) {
    return switch (a.subtype.toLowerCase()) {
      'popup' || 'link' || 'widget' => false,
      _ => true,
    };
  }
  return true;
}

/// The text a markup covers or a stamp or text box shows, with whitespace
/// collapsed to single spaces. Empty excerpts return null (FR-ANNO-003).
String? reviewExcerpt(Annotation a) {
  final raw = switch (a) {
    TextMarkup(:final text) => text,
    TextBoxAnnotation(:final text) => text,
    StampAnnotation(:final text, :final symbol) => text ?? symbol?.character,
    _ => null,
  };
  final text = raw?.replaceAll(RegExp(r'\s+'), ' ').trim();
  return text == null || text.isEmpty ? null : text;
}

/// The note (`contents`), CRLF to LF, trimmed; null when empty
/// (FR-ANNO-003).
String? reviewNote(Annotation a) {
  final note = a.contents?.replaceAll('\r\n', '\n').trim();
  return note == null || note.isEmpty ? null : note;
}

/// The conditions the review panel's filter chips set (FR-ANNO-003): every
/// set condition must pass, and a null field means no condition.
final class ReviewFilter {
  const ReviewFilter({
    this.colours,
    this.labels,
    this.kinds,
    this.authors,
    this.firstPage,
    this.lastPage,
  });

  /// 0xRRGGBB; null means all colours.
  final Set<int>? colours;

  /// Colour labels (FR-MARK-011); null means all labels.
  final Set<String>? labels;

  /// The kinds to show; null means all kinds.
  final Set<ReviewKind>? kinds;

  /// Authors; a null element means annotations without an author, and a
  /// null field means all authors.
  final Set<String?>? authors;

  /// Zero-based, inclusive; null leaves that bound open.
  final int? firstPage;
  final int? lastPage;

  /// Whether no condition is set.
  bool get isEmpty =>
      colours == null &&
      labels == null &&
      kinds == null &&
      authors == null &&
      firstPage == null &&
      lastPage == null;

  /// [a] passes every set condition. Colours compare `color & 0xFFFFFF`; an
  /// annotation without a colour fails a colours or labels condition. A label
  /// is `colourLabels[rgb]`.
  bool accepts(Annotation a, {Map<int, String> colourLabels = const {}}) {
    final rgb = a.color == null ? null : a.color! & 0xFFFFFF;
    final colours = this.colours;
    if (colours != null && (rgb == null || !colours.contains(rgb))) {
      return false;
    }
    final labels = this.labels;
    if (labels != null) {
      final label = rgb == null ? null : colourLabels[rgb];
      if (label == null || !labels.contains(label)) return false;
    }
    final kinds = this.kinds;
    if (kinds != null && !kinds.contains(reviewKind(a))) return false;
    final authors = this.authors;
    if (authors != null && !authors.contains(a.author)) return false;
    final firstPage = this.firstPage;
    if (firstPage != null && a.pageIndex < firstPage) return false;
    final lastPage = this.lastPage;
    if (lastPage != null && a.pageIndex > lastPage) return false;
    return true;
  }

  /// A copy with the given fields changed. Each `clear…` flag sets its field
  /// back to null, which no nullable argument can express.
  ReviewFilter copyWith({
    Set<int>? colours,
    Set<String>? labels,
    Set<ReviewKind>? kinds,
    Set<String?>? authors,
    int? firstPage,
    int? lastPage,
    bool clearColours = false,
    bool clearLabels = false,
    bool clearKinds = false,
    bool clearAuthors = false,
    bool clearFirstPage = false,
    bool clearLastPage = false,
  }) => ReviewFilter(
    colours: clearColours ? null : colours ?? this.colours,
    labels: clearLabels ? null : labels ?? this.labels,
    kinds: clearKinds ? null : kinds ?? this.kinds,
    authors: clearAuthors ? null : authors ?? this.authors,
    firstPage: clearFirstPage ? null : firstPage ?? this.firstPage,
    lastPage: clearLastPage ? null : lastPage ?? this.lastPage,
  );
}

/// How the review list is ordered (FR-ANNO-003).
enum ReviewOrder { page, date }

/// A run of reviewed annotations on one page: a page, and its rows.
typedef ReviewGroup = ({int page, List<Annotation> items});

/// The reviewed annotations that pass [filter], in groups (FR-ANNO-003).
///
/// By page: one group per page, pages ascending, items in reading order (top
/// to bottom by `rect.normalized().top`, then left to right; ties keep input
/// order). By date: newest `modified` first; annotations without a date last,
/// in page and reading order; consecutive items on the same page share a
/// group, so a page can come back in several groups.
List<ReviewGroup> reviewGroups(
  Iterable<Annotation> annotations, {
  ReviewFilter filter = const ReviewFilter(),
  ReviewOrder order = ReviewOrder.page,
  Map<int, String> colourLabels = const {},
}) {
  final items = [
    for (final a in annotations)
      if (isReviewed(a) && filter.accepts(a, colourLabels: colourLabels)) a,
  ];
  final ordered = switch (order) {
    ReviewOrder.page => _inPageOrder(items),
    ReviewOrder.date => _inDateOrder(items),
  };
  final groups = <ReviewGroup>[];
  for (final a in ordered) {
    if (groups.isEmpty || groups.last.page != a.pageIndex) {
      groups.add((page: a.pageIndex, items: []));
    }
    groups.last.items.add(a);
  }
  return [
    for (final group in groups)
      (page: group.page, items: List<Annotation>.unmodifiable(group.items)),
  ];
}

/// Page ascending, then reading order, then input order.
List<Annotation> _inPageOrder(List<Annotation> items) {
  final indexed =
      [
        for (var i = 0; i < items.length; i++) (annotation: items[i], index: i),
      ]..sort((a, b) {
        final byPage = a.annotation.pageIndex.compareTo(b.annotation.pageIndex);
        if (byPage != 0) return byPage;
        final byReading = _compareReadingOrder(a.annotation, b.annotation);
        return byReading != 0 ? byReading : a.index.compareTo(b.index);
      });
  return [for (final entry in indexed) entry.annotation];
}

/// Newest first; undated last in page and reading order; ties keep input
/// order.
List<Annotation> _inDateOrder(List<Annotation> items) {
  final dated = <({Annotation annotation, int index})>[];
  final undated = <({Annotation annotation, int index})>[];
  for (var i = 0; i < items.length; i++) {
    final entry = (annotation: items[i], index: i);
    (items[i].modified == null ? undated : dated).add(entry);
  }
  dated.sort((a, b) {
    final byDate = b.annotation.modified!.compareTo(a.annotation.modified!);
    return byDate != 0 ? byDate : a.index.compareTo(b.index);
  });
  undated.sort((a, b) {
    final byPage = a.annotation.pageIndex.compareTo(b.annotation.pageIndex);
    if (byPage != 0) return byPage;
    final byReading = _compareReadingOrder(a.annotation, b.annotation);
    return byReading != 0 ? byReading : a.index.compareTo(b.index);
  });
  return [
    for (final entry in dated) entry.annotation,
    for (final entry in undated) entry.annotation,
  ];
}

/// Top to bottom, then left to right.
int _compareReadingOrder(Annotation a, Annotation b) {
  final ra = a.rect.normalized(), rb = b.rect.normalized();
  final byTop = rb.top.compareTo(ra.top);
  return byTop != 0 ? byTop : ra.left.compareTo(rb.left);
}

/// What the filter chips offer: only values that occur among the reviewed
/// annotations (FR-ANNO-003).
final class ReviewFacets {
  ReviewFacets({
    required Iterable<int> colours,
    required Iterable<String> labels,
    required Iterable<ReviewKind> kinds,
    required Iterable<String?> authors,
  }) : colours = List.unmodifiable(colours),
       labels = List.unmodifiable(labels),
       kinds = List.unmodifiable(kinds),
       authors = List.unmodifiable(authors);

  /// 0xRRGGBB, in order of first appearance in page/reading order.
  final List<int> colours;

  /// The labels of [colours] that have one, in the same order, no duplicates.
  final List<String> labels;

  /// In enum order.
  final List<ReviewKind> kinds;

  /// Sorted case-insensitively; null (no author) last when present.
  final List<String?> authors;
}

/// The colours, labels, kinds and authors the review panel offers for
/// [annotations] (FR-ANNO-003), computed over the reviewed ones only.
ReviewFacets reviewFacets(
  Iterable<Annotation> annotations, {
  Map<int, String> colourLabels = const {},
}) {
  final reviewed = _inPageOrder([
    for (final a in annotations)
      if (isReviewed(a)) a,
  ]);
  final colours = <int>[];
  final labels = <String>[];
  final kinds = <ReviewKind>{};
  final authors = <String?>[];
  for (final a in reviewed) {
    final rgb = a.color == null ? null : a.color! & 0xFFFFFF;
    if (rgb != null && !colours.contains(rgb)) {
      colours.add(rgb);
      final label = colourLabels[rgb];
      if (label != null && !labels.contains(label)) labels.add(label);
    }
    kinds.add(reviewKind(a));
    if (!authors.contains(a.author)) authors.add(a.author);
  }
  authors.sort((a, b) {
    if (a == null) return b == null ? 0 : 1;
    if (b == null) return -1;
    final byLower = a.toLowerCase().compareTo(b.toLowerCase());
    return byLower != 0 ? byLower : a.compareTo(b);
  });
  return ReviewFacets(
    colours: colours,
    labels: labels,
    kinds: [
      for (final kind in ReviewKind.values)
        if (kinds.contains(kind)) kind,
    ],
    authors: authors,
  );
}
