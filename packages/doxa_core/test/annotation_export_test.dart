// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_core/doxa_core.dart';
import 'package:test/test.dart';

TextMarkup highlight(
  String id,
  int page, {
  double top = 700,
  double left = 72,
  String? text,
  String? note,
  int color = 0xFFF19B,
}) => TextMarkup(
  id: id,
  pageIndex: page,
  kind: MarkupKind.highlight,
  quads: [PdfQuad.fromRect(PdfRect(left, top - 12, left + 100, top))],
  text: text,
  contents: note,
  color: color,
  byDoxa: true,
);

void main() {
  group('T-20 FR-ANNO-005 AnnotationExport', () {
    test('items follow page, then top to bottom, then left to right', () {
      final export = AnnotationExport(
        title: 'Book',
        annotations: [
          highlight('c', 1, text: 'third'),
          highlight('b', 0, top: 300, text: 'second'),
          highlight('a2', 0, top: 700, left: 300, text: 'first right'),
          highlight('a1', 0, top: 700, text: 'first left'),
        ],
      );
      final md = export.markdown();
      final order = [
        'first left',
        'first right',
        'second',
        'third',
      ].map(md.indexOf).toList();
      expect(order.every((i) => i >= 0), isTrue);
      expect(order, [...order]..sort());
    });

    test('groups by the deepest section that starts on or before the page', () {
      final export = AnnotationExport(
        title: 'Book',
        annotations: [
          highlight('pre', 0, text: 'preface'),
          highlight('one', 3, text: 'in one'),
          highlight('sub', 6, text: 'in sub'),
          highlight('two', 9, text: 'in two'),
        ],
        sections: const [
          (title: 'Chapter 1', page: 2, level: 0),
          (title: 'Section 1.1', page: 5, level: 1),
          (title: 'Chapter 2', page: 8, level: 0),
        ],
      );
      final md = export.markdown();
      // Before the first section: no heading.
      expect(md.indexOf('preface'), lessThan(md.indexOf('## Chapter 1')));
      expect(md.indexOf('in one'), greaterThan(md.indexOf('## Chapter 1')));
      expect(md.indexOf('in one'), lessThan(md.indexOf('### Section 1.1')));
      expect(md.indexOf('in sub'), greaterThan(md.indexOf('### Section 1.1')));
      expect(md.indexOf('in two'), greaterThan(md.indexOf('## Chapter 2')));
      // By page, the same document has a heading per page with a label.
      final byPage = export.markdown(const ExportOptions(bySection: false));
      expect(byPage, contains('## Page 4'));
      expect(byPage, isNot(contains('Chapter')));
    });

    test('page labels, links, notes and colour labels', () {
      final export = AnnotationExport(
        title: 'Book',
        annotations: [highlight('a', 5, text: 'text', note: 'my note')],
        pageLabel: (page) => page == 5 ? 'iv' : null,
        colourLabels: {0xFFF19B: 'Definition'},
      );
      final md = export.markdown();
      expect(md, contains('> text'));
      expect(md, contains('my note'));
      expect(md, contains('[p. iv](#page=6) · Definition'));
      final txt = export.plainText();
      expect(txt, contains('"text"'));
      expect(txt, contains('(p. iv, Definition)'));
      // Without a label, the page number.
      final plain = AnnotationExport(
        title: 'Book',
        annotations: [highlight('a', 5, text: 'text')],
      );
      expect(plain.markdown(), contains('[p. 6](#page=6)'));
    });

    test(
      'a highlight over line breaks is one paragraph; Markdown is escaped',
      () {
        final export = AnnotationExport(
          title: 'C# *notes*',
          annotations: [
            highlight('a', 0, text: 'first line\nsecond [line] with *stars*'),
            highlight('b', 0, top: 600, text: '1. not a list'),
          ],
        );
        final md = export.markdown();
        expect(md, startsWith(r'# C\# \*notes\*'));
        expect(md, contains(r'> first line second \[line\] with \*stars\*'));
        expect(md, contains(r'> 1\. not a list'));
      },
    );

    test('filters: ink only on request, colours and labels', () {
      final ink = InkAnnotation(
        id: 'ink',
        pageIndex: 0,
        strokes: [
          InkStroke(const [PdfPoint(0, 0), PdfPoint(10, 10)]),
        ],
        width: 1,
        color: 0x000000,
        byDoxa: true,
      );
      final yellow = highlight('y', 0, text: 'yellow');
      final green = highlight('g', 0, top: 600, text: 'green', color: 0xA5D6A7);
      final export = AnnotationExport(
        title: 'Book',
        annotations: [ink, yellow, green],
        colourLabels: {0xA5D6A7: 'Exam'},
      );
      expect(export.markdown(), isNot(contains('Handwriting')));
      expect(
        export.markdown(const ExportOptions(includeInk: true)),
        contains('Handwriting'),
      );
      final byColour = export.markdown(
        const ExportOptions(colours: {0xFFF19B}),
      );
      expect(byColour, contains('yellow'));
      expect(byColour, isNot(contains('green')));
      final byLabel = export.markdown(const ExportOptions(labels: {'Exam'}));
      expect(byLabel, contains('green'));
      expect(byLabel, isNot(contains('yellow')));
      // The count follows the same filters, so the app can tell when
      // there is nothing to export.
      expect(export.count(), 2);
      expect(export.count(const ExportOptions(includeInk: true)), 3);
      expect(export.count(const ExportOptions(colours: {0x123456})), 0);
    });

    test('a document without annotations gives the title only', () {
      final export = AnnotationExport(title: 'Empty', annotations: const []);
      expect(export.markdown().trim(), '# Empty');
      expect(export.plainText().trim(), 'Empty\n=====');
    });
  });
}
