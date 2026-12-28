// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_core/doxa_core.dart';
import 'package:test/test.dart';

PdfRect row(double top, {double left = 72}) =>
    PdfRect(left, top - 12, left + 100, top);

TextMarkup markup(
  String id, {
  int page = 0,
  MarkupKind kind = MarkupKind.highlight,
  bool area = false,
  double top = 700,
  double left = 72,
  String? text,
  String? note,
  int? color = 0xFFF19B,
  String? author,
  DateTime? modified,
  int flags = Annotation.printFlag,
}) => TextMarkup(
  id: id,
  pageIndex: page,
  kind: kind,
  quads: [PdfQuad.fromRect(row(top, left: left))],
  text: text,
  area: area,
  contents: note,
  color: color,
  author: author,
  modified: modified,
  flags: flags,
  byDoxa: true,
);

InkAnnotation ink(
  String id, {
  int page = 0,
  InkShape? shape,
  double top = 700,
  double left = 72,
  int? color = 0x000000,
  String? author,
  DateTime? modified,
}) => InkAnnotation(
  id: id,
  pageIndex: page,
  strokes: [
    InkStroke(const [PdfPoint(0, 0), PdfPoint(10, 10)]),
  ],
  width: 1,
  shape: shape,
  rect: row(top, left: left),
  color: color,
  author: author,
  modified: modified,
  byDoxa: true,
);

TextNote stickyNote(
  String id, {
  int page = 0,
  double top = 700,
  double left = 72,
  int? color = 0xFFF19B,
  String? note,
  String? author,
  DateTime? modified,
  int flags = TextNote.defaultFlags,
}) => TextNote.fromRect(
  id: id,
  pageIndex: page,
  rect: row(top, left: left),
  contents: note,
  color: color,
  author: author,
  modified: modified,
  flags: flags,
  byDoxa: true,
);

ShapeAnnotation shapeAnnotation(
  String id, {
  int page = 0,
  ShapeKind kind = ShapeKind.rectangle,
  double top = 700,
  double left = 72,
  int? color = 0xFFF19B,
  String? author,
  DateTime? modified,
}) => ShapeAnnotation(
  id: id,
  pageIndex: page,
  kind: kind,
  rect: row(top, left: left),
  width: 2,
  color: color,
  author: author,
  modified: modified,
  byDoxa: true,
);

OtherAnnotation otherAnnotation(
  String id, {
  int page = 0,
  String subtype = 'Stamp',
  double top = 700,
  double left = 72,
  int? color = 0xFFF19B,
  String? author,
  DateTime? modified,
  int flags = Annotation.printFlag,
}) => OtherAnnotation(
  id: id,
  pageIndex: page,
  rect: row(top, left: left),
  subtype: subtype,
  color: color,
  author: author,
  modified: modified,
  flags: flags,
);

void main() {
  group('T-24 FR-ANNO-003 annotation review', () {
    test('reviewKind names every annotation type', () {
      expect(reviewKind(markup('a')), ReviewKind.highlight);
      expect(
        reviewKind(markup('b', kind: MarkupKind.underline)),
        ReviewKind.underline,
      );
      expect(
        reviewKind(markup('c', kind: MarkupKind.strikeOut)),
        ReviewKind.strikeout,
      );
      expect(
        reviewKind(markup('d', kind: MarkupKind.squiggly)),
        ReviewKind.squiggly,
      );
      expect(reviewKind(markup('e', area: true)), ReviewKind.areaHighlight);
      expect(reviewKind(ink('f')), ReviewKind.ink);
      expect(reviewKind(ink('g', shape: InkShape.line)), ReviewKind.line);
      expect(reviewKind(ink('h', shape: InkShape.arrow)), ReviewKind.arrow);
      expect(reviewKind(stickyNote('i')), ReviewKind.note);
      expect(reviewKind(shapeAnnotation('j')), ReviewKind.rectangle);
      expect(
        reviewKind(shapeAnnotation('k', kind: ShapeKind.ellipse)),
        ReviewKind.ellipse,
      );
      expect(reviewKind(otherAnnotation('l')), ReviewKind.other);
      expect(
        reviewKind(
          TextBoxAnnotation(
            id: 'm',
            pageIndex: 0,
            rect: row(700),
            text: 'Boxed',
            fontFamily: 'sans',
            fontSize: 12,
          ),
        ),
        ReviewKind.textBox,
      );
    });

    test('isReviewed skips hidden and non-user annotations', () {
      expect(isReviewed(markup('visible')), isTrue);
      expect(
        isReviewed(markup('hidden', flags: Annotation.hiddenFlag)),
        isFalse,
      );
      expect(isReviewed(otherAnnotation('popup', subtype: 'Popup')), isFalse);
      expect(isReviewed(otherAnnotation('link', subtype: 'Link')), isFalse);
      expect(isReviewed(otherAnnotation('widget', subtype: 'Widget')), isFalse);
      expect(isReviewed(otherAnnotation('stamp', subtype: 'Stamp')), isTrue);
    });

    test('an excerpt collapses whitespace; a note keeps its lines', () {
      expect(
        reviewExcerpt(markup('a', text: '  first\n\tsecond   line ')),
        'first second line',
      );
      expect(reviewExcerpt(markup('b', text: ' \n\t ')), isNull);
      expect(reviewExcerpt(ink('c')), isNull);
      expect(reviewNote(markup('d', note: ' one\r\ntwo \n')), 'one\ntwo');
      expect(reviewNote(markup('e', note: ' \r\n ')), isNull);
    });

    test('a colours condition compares the RGB bits', () {
      const filter = ReviewFilter(colours: {0xFFF19B});
      expect(filter.accepts(markup('yellow')), isTrue);
      expect(filter.accepts(markup('green', color: 0xA5D6A7)), isFalse);
      expect(filter.accepts(markup('none', color: null)), isFalse);
      // The alpha byte is not part of the colour.
      expect(filter.accepts(markup('opaque', color: 0xFFFFF19B)), isTrue);
    });

    test('a labels condition reads the colour label', () {
      const filter = ReviewFilter(labels: {'Definition'});
      const labels = {0xFFF19B: 'Definition'};
      expect(filter.accepts(markup('labelled'), colourLabels: labels), isTrue);
      expect(
        filter.accepts(markup('other', color: 0xA5D6A7), colourLabels: labels),
        isFalse,
      );
      expect(
        filter.accepts(markup('none', color: null), colourLabels: labels),
        isFalse,
      );
    });

    test('a kinds condition uses reviewKind', () {
      const filter = ReviewFilter(kinds: {ReviewKind.note, ReviewKind.ink});
      expect(filter.accepts(stickyNote('note')), isTrue);
      expect(filter.accepts(ink('ink')), isTrue);
      expect(filter.accepts(markup('highlight')), isFalse);
    });

    test('an authors condition tells no author from a named one', () {
      const filter = ReviewFilter(authors: {'Ana', null});
      expect(filter.accepts(markup('ana', author: 'Ana')), isTrue);
      expect(filter.accepts(markup('anonymous')), isTrue);
      expect(filter.accepts(markup('bo', author: 'Bo')), isFalse);
    });

    test('the page range includes both bounds and may be open', () {
      const filter = ReviewFilter(firstPage: 2, lastPage: 4);
      expect(filter.accepts(markup('before', page: 1)), isFalse);
      expect(filter.accepts(markup('first', page: 2)), isTrue);
      expect(filter.accepts(markup('last', page: 4)), isTrue);
      expect(filter.accepts(markup('after', page: 5)), isFalse);
      expect(
        const ReviewFilter(firstPage: 2).accepts(markup('open', page: 9)),
        isTrue,
      );
      expect(
        const ReviewFilter(lastPage: 2).accepts(markup('open', page: 0)),
        isTrue,
      );
    });

    test('every set condition must pass together', () {
      const filter = ReviewFilter(
        colours: {0xFFF19B},
        kinds: {ReviewKind.highlight},
        authors: {'Ana'},
        firstPage: 1,
        lastPage: 1,
      );
      expect(filter.accepts(markup('ok', page: 1, author: 'Ana')), isTrue);
      expect(filter.accepts(markup('page', page: 2, author: 'Ana')), isFalse);
      expect(filter.accepts(markup('author', page: 1, author: 'Bo')), isFalse);
      expect(filter.accepts(ink('ink', page: 1, author: 'Ana')), isFalse);
      expect(
        filter.accepts(
          markup('colour', page: 1, author: 'Ana', color: 0xA5D6A7),
        ),
        isFalse,
      );
    });

    test('an empty filter accepts all and copyWith can clear each field', () {
      expect(const ReviewFilter().isEmpty, isTrue);
      expect(const ReviewFilter(colours: {0xFFF19B}).isEmpty, isFalse);

      const filter = ReviewFilter(colours: {0xFFF19B}, firstPage: 3);
      final changed = filter.copyWith(labels: {'Exam'}, lastPage: 5);
      expect(changed.colours, {0xFFF19B});
      expect(changed.labels, {'Exam'});
      expect(changed.firstPage, 3);
      expect(changed.lastPage, 5);

      final cleared = changed.copyWith(
        clearColours: true,
        clearFirstPage: true,
        clearLastPage: true,
      );
      expect(cleared.colours, isNull);
      expect(cleared.firstPage, isNull);
      expect(cleared.lastPage, isNull);
      expect(cleared.labels, {'Exam'});
    });

    test('page order groups pages and reads top to bottom, left to right', () {
      final groups = reviewGroups([
        markup('secondPage', page: 1),
        markup('low', top: 300),
        markup('right', top: 700, left: 300),
        markup('left', top: 700),
      ]);
      expect(groups.map((g) => g.page), [0, 1]);
      expect(groups[0].items.map((a) => a.id), ['left', 'right', 'low']);
      expect(groups[1].items.single.id, 'secondPage');
    });

    test('page order keeps input order for equal positions', () {
      final groups = reviewGroups([
        markup('first', top: 500, left: 72),
        markup('second', top: 500, left: 72),
      ]);
      expect(groups.single.items.map((a) => a.id), ['first', 'second']);
    });

    test('groups skip hidden rows and apply the filter', () {
      final groups = reviewGroups([
        markup('visible', author: 'Ana'),
        markup('hidden', flags: Annotation.hiddenFlag),
        stickyNote('note'),
      ], filter: const ReviewFilter(kinds: {ReviewKind.highlight}));
      expect(groups.single.items.map((a) => a.id), ['visible']);
    });

    test('date order is newest first, undated last, and splits a page', () {
      final groups = reviewGroups([
        markup('oldPage0', modified: DateTime(2026, 1, 1)),
        markup('newPage0', modified: DateTime(2026, 3, 1)),
        markup('middlePage1', page: 1, modified: DateTime(2026, 2, 1)),
        markup('undatedLow', top: 200),
        markup('undatedHigh', top: 600),
      ], order: ReviewOrder.date);
      // The undated rows come last, and page 0 comes back after page 1.
      expect(groups.map((g) => g.page), [0, 1, 0]);
      expect(groups[0].items.single.id, 'newPage0');
      expect(groups[1].items.single.id, 'middlePage1');
      expect(groups[2].items.map((a) => a.id), [
        'oldPage0',
        'undatedHigh',
        'undatedLow',
      ]);
    });

    test('date order keeps input order for equal dates', () {
      final date = DateTime(2026, 5, 1);
      final groups = reviewGroups([
        markup('first', modified: date),
        markup('second', modified: date),
      ], order: ReviewOrder.date);
      expect(groups.single.items.map((a) => a.id), ['first', 'second']);
    });

    test('facets follow first appearance and reviewed rows only', () {
      final facets = reviewFacets(
        [
          otherAnnotation(
            'hidden',
            top: 900,
            color: 0x123456,
            author: 'Zed',
            flags: Annotation.hiddenFlag,
          ),
          markup('yellow', top: 700, color: 0xFFF19B, author: 'Ana'),
          stickyNote('note', top: 600, color: 0xFFF19B),
          ink('ink', top: 500, color: 0xFFFFFF, author: 'ana'),
          markup('green', top: 400, color: 0xA5D6A7, author: 'bo'),
          markup('yellowAgain', top: 300, color: 0xFFF19B, author: 'Ana'),
        ],
        colourLabels: {0xFFF19B: 'Definition', 0xA5D6A7: 'Exam'},
      );
      expect(facets.colours, [0xFFF19B, 0xFFFFFF, 0xA5D6A7]);
      expect(facets.labels, ['Definition', 'Exam']);
      expect(facets.kinds, [
        ReviewKind.highlight,
        ReviewKind.ink,
        ReviewKind.note,
      ]);
      expect(facets.authors, ['Ana', 'ana', 'bo', null]);
    });

    test('facets of an empty list are empty', () {
      final facets = reviewFacets(const []);
      expect(facets.colours, isEmpty);
      expect(facets.labels, isEmpty);
      expect(facets.kinds, isEmpty);
      expect(facets.authors, isEmpty);
    });
  });
}
