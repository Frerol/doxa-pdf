// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

import 'package:doxa_core/doxa_core.dart';
import 'package:test/test.dart';

NotePage _page() =>
    NotePage(width: 595.28, height: 841.89, style: NotePageStyle.ruled);

/// One annotation of every subclass, with every field set, on [page].
/// [ids] rewrites the ids so the same samples can be built for another page.
List<Annotation> _samples(int page, {String Function(String id)? ids}) {
  String id(String value) => ids == null ? value : ids(value);
  final modified = DateTime.utc(2026, 12, 27, 10, 30, 15, 500, 7);
  return [
    TextMarkup(
      id: id('doxa:markup'),
      pageIndex: page,
      kind: MarkupKind.underline,
      quads: [
        const PdfQuad(
          PdfPoint(10, 20),
          PdfPoint(110, 20),
          PdfPoint(10, 32),
          PdfPoint(110, 32),
        ),
        const PdfQuad(
          PdfPoint(10, 40),
          PdfPoint(80, 40),
          PdfPoint(10, 52),
          PdfPoint(80, 52),
        ),
      ],
      rect: const PdfRect(8, 18, 112, 54),
      text: 'covered',
      area: true,
      lineStyle: InkLineStyle.dashed,
      lineWeight: 0.12,
      color: 0x112233,
      opacity: 0.7,
      author: 'Reader',
      contents: 'note on markup',
      modified: modified,
      flags: Annotation.printFlag | Annotation.hiddenFlag,
      byDoxa: true,
    ),
    InkAnnotation(
      id: id('doxa:ink-free'),
      pageIndex: page,
      rect: const PdfRect(5, 5, 50, 50),
      strokes: [
        InkStroke(
          const [PdfPoint(10, 10), PdfPoint(20, 15), PdfPoint(30, 12)],
          pressures: const [0.25, 0.5, 0.75],
        ),
      ],
      width: 3.25,
      tool: InkTool.highlighter,
      lineStyle: InkLineStyle.dotted,
      color: 0x445566,
      opacity: 0.55,
      author: 'Writer',
      contents: 'freehand',
      modified: modified,
      flags: Annotation.printFlag | Annotation.lockedFlag,
      byDoxa: true,
    ),
    InkAnnotation(
      id: id('doxa:ink-polygon'),
      pageIndex: page,
      rect: const PdfRect(0, 0, 20, 20),
      strokes: [
        InkStroke(const [PdfPoint(0, 0), PdfPoint(10, 0), PdfPoint(5, 8)]),
      ],
      width: 1.75,
      tool: InkTool.pen,
      lineStyle: InkLineStyle.solid,
      shape: InkShape.polygon,
      fill: 0xabcdef,
      color: 0x123456,
      opacity: 0.8,
      author: 'Writer',
      contents: 'shape ink',
      modified: modified,
      flags: Annotation.printFlag,
      byDoxa: true,
    ),
    TextNote.fromRect(
      id: id('doxa:note'),
      pageIndex: page,
      rect: const PdfRect(10, 20, 35, 48),
      color: 0xffcc00,
      opacity: 0.65,
      author: 'Reader',
      contents: 'a sticky note',
      modified: modified,
      flags:
          Annotation.printFlag | Annotation.noZoomFlag | Annotation.lockedFlag,
      byDoxa: true,
    ),
    ShapeAnnotation(
      id: id('doxa:shape'),
      pageIndex: page,
      kind: ShapeKind.ellipse,
      rect: const PdfRect(30, 40, 130, 90),
      width: 1.5,
      fill: 0x223344,
      lineStyle: InkLineStyle.dashed,
      color: 0x556677,
      opacity: 0.72,
      author: 'Reader',
      contents: 'an ellipse',
      modified: modified,
      flags: Annotation.printFlag | Annotation.hiddenFlag,
      byDoxa: true,
    ),
    StampAnnotation(
      id: id('doxa:stamp-symbol'),
      pageIndex: page,
      rect: const PdfRect(12, 12, 42, 42),
      symbol: StampSymbol.check,
      color: 0x008800,
      opacity: 0.9,
      author: 'Reviewer',
      contents: 'done',
      modified: modified,
      flags: Annotation.printFlag,
      byDoxa: true,
    ),
    StampAnnotation(
      id: id('doxa:stamp-text'),
      pageIndex: page,
      rect: const PdfRect(50, 50, 130, 90),
      text: 'Reviewed',
      color: 0x000088,
      opacity: 0.85,
      author: 'Reviewer',
      contents: 'checked',
      modified: modified,
      flags: Annotation.printFlag | Annotation.noRotateFlag,
      byDoxa: true,
    ),
    TextBoxAnnotation(
      id: id('doxa:textbox'),
      pageIndex: page,
      rect: const PdfRect(60, 70, 240, 110),
      text: 'typed comment',
      fontFamily: 'Literata',
      fontSize: 12.5,
      backgroundColor: 0xfff3d6,
      boxWidth: 180,
      rotation: 1,
      fallbackFonts: const ['Noto Serif', 'DejaVu Serif'],
      color: 0x123456,
      opacity: 0.95,
      author: 'Typist',
      modified: modified,
      flags: Annotation.printFlag | Annotation.lockedFlag,
      byDoxa: true,
    ),
    OtherAnnotation(
      id: id('foreign:real'),
      pageIndex: page,
      rect: const PdfRect(1, 2, 3, 4),
      subtype: 'Link',
      color: 0x010203,
      opacity: 0.4,
      author: 'Foreign',
      contents: 'a link',
      modified: modified,
      flags: Annotation.printFlag,
      byDoxa: false,
    ),
    OtherAnnotation(
      id: id('page2-annot4'),
      pageIndex: page,
      rect: const PdfRect(5, 6, 7, 8),
      subtype: 'Square',
      opacity: 1,
      byDoxa: false,
    ),
    OtherAnnotation(
      id: id('page3-annot4'),
      pageIndex: page,
      rect: const PdfRect(9, 10, 11, 12),
      subtype: 'Circle',
      color: 0x00ff00,
      byDoxa: false,
    ),
  ];
}

Map<String, Object?> _withoutPageAndId(Annotation a) => AnnotationJson.encode(a)
  ..remove('page')
  ..remove('id');

void main() {
  group('page commands (FR-NOTE-005, ADR-0019 decision 2)', () {
    test('insert then inverse gives the same snapshot and shifts pages', () {
      final start = AnnotationStore([
        ..._samples(2),
        const OtherAnnotation(
          id: 'page5-annot1',
          pageIndex: 5,
          rect: PdfRect(0, 0, 1, 1),
          subtype: 'Square',
        ),
        TextMarkup(
          id: 'doxa:stay',
          pageIndex: 0,
          kind: MarkupKind.highlight,
          quads: [PdfQuad.fromRect(const PdfRect(0, 0, 10, 10))],
        ),
      ]);
      final before = start.snapshot();
      final pages = [_page(), _page()];

      final insert = InsertPages(index: 2, pages: pages);
      final expectedOnPage4 = _samples(
        4,
        ids: (id) => id == 'page2-annot4' ? 'page4-annot4' : id,
      );
      start.apply(insert);

      expect(start.pageIndexes.toSet(), {0, 4, 7});
      expect(start.page(2), isEmpty);
      expect(start.page(0).keys, ['doxa:stay']);
      expect(start.page(4).values.toList(), equals(expectedOnPage4));
      final page4 = start.page(4).values.toList();
      final originalPage2 = _samples(2);
      for (var i = 0; i < originalPage2.length; i++) {
        expect(
          _withoutPageAndId(page4[i]),
          equals(_withoutPageAndId(originalPage2[i])),
          reason: originalPage2[i].runtimeType.toString(),
        );
      }
      expect(page4[9].id, 'page4-annot4');
      expect(page4[10].id, 'page3-annot4');
      expect(start.page(7).keys, ['page7-annot1']);
      expect(start.page(7).values.single.pageIndex, 7);

      final undo = insert.inverse();
      expect(undo, isA<RemovePages>());
      start.apply(undo);
      expect(start.snapshot(), equals(before));
    });

    test('onPage keeps every field and only follows positional ids', () {
      final original = _samples(2);
      final moved = [for (final a in original) onPage(a, 5)];
      final expected = _samples(
        5,
        ids: (id) => id == 'page2-annot4' ? 'page5-annot4' : id,
      );
      for (var i = 0; i < original.length; i++) {
        expect(
          moved[i],
          equals(expected[i]),
          reason: original[i].runtimeType.toString(),
        );
        expect(moved[i].pageIndex, 5);
        expect(
          _withoutPageAndId(moved[i]),
          equals(_withoutPageAndId(original[i])),
          reason: original[i].runtimeType.toString(),
        );
      }
      expect(moved[9].id, 'page5-annot4');
      // A real /NM that looks positional stays when its page number differs.
      expect(moved[10].id, 'page3-annot4');

      OtherAnnotation annot(String id) => OtherAnnotation(
        id: id,
        pageIndex: 2,
        rect: const PdfRect(0, 0, 1, 1),
        subtype: 'Square',
      );
      expect(onPage(annot('page2-annot7'), 5).id, 'page5-annot7');
      expect(onPage(annot('page3-annot7'), 5).id, 'page3-annot7');
      expect(onPage(annot('page2-annot'), 5).id, 'page2-annot');
      expect(onPage(annot('page2-annot7x'), 5).id, 'page2-annot7x');
      expect(onPage(annot('x page2-annot7'), 5).id, 'x page2-annot7');
      expect(onPage(annot('page02-annot7'), 5).id, 'page02-annot7');
      expect(onPage(annot('page2-annot7'), 2).id, 'page2-annot7');
    });

    test('shiftPage gives the new index or null for a removed page', () {
      final insert = InsertPages(index: 2, pages: [_page(), _page()]);
      expect(insert.shiftPage(0), 0);
      expect(insert.shiftPage(1), 1);
      expect(insert.shiftPage(2), 4);
      expect(insert.shiftPage(5), 7);

      final remove = RemovePages(index: 1, pages: [_page(), _page()]);
      expect(remove.shiftPage(0), 0);
      expect(remove.shiftPage(1), isNull);
      expect(remove.shiftPage(2), isNull);
      expect(remove.shiftPage(3), 1);
      expect(remove.shiftPage(5), 3);
    });

    test('removing a page with annotations refuses and changes nothing', () {
      final store = AnnotationStore([
        const OtherAnnotation(
          id: 'a',
          pageIndex: 1,
          rect: PdfRect(0, 0, 1, 1),
          subtype: 'Square',
        ),
        const OtherAnnotation(
          id: 'page2-annot0',
          pageIndex: 2,
          rect: PdfRect(0, 0, 1, 1),
          subtype: 'Square',
        ),
      ]);
      final before = store.snapshot();
      for (final command in [
        RemovePages(index: 1, pages: [_page()]),
        RemovePages(index: 0, pages: [_page(), _page(), _page()]),
      ]) {
        expect(() => store.apply(command), throwsStateError);
        expect(store.snapshot(), equals(before));
      }

      // A page without annotations can be removed; later pages move back.
      store.apply(RemovePages(index: 0, pages: [_page()]));
      expect(store.pageIndexes.toSet(), {0, 1});
      expect(store.page(0).keys, ['a']);
      expect(store.page(1).keys, ['page1-annot0']);
      expect(store.page(1).values.single.pageIndex, 1);
    });

    test('a failing group containing a page command rolls back everything', () {
      final store = AnnotationStore([
        ..._samples(2),
        TextMarkup(
          id: 'doxa:page0',
          pageIndex: 0,
          kind: MarkupKind.highlight,
          quads: [PdfQuad.fromRect(const PdfRect(0, 0, 10, 10))],
        ),
      ]);
      final before = store.snapshot();
      const missing = OtherAnnotation(
        id: 'missing',
        pageIndex: 0,
        rect: PdfRect(0, 0, 1, 1),
        subtype: 'Square',
      );
      final page = _page();
      for (final group in [
        CommandGroup([
          InsertPages(index: 1, pages: [page]),
          DeleteAnnotations([missing]),
        ]),
        CommandGroup([
          CommandGroup([
            CommandGroup([
              InsertPages(index: 1, pages: [page]),
            ]),
          ]),
          DeleteAnnotations([missing]),
        ]),
      ]) {
        expect(() => store.apply(group), throwsStateError);
        expect(store.snapshot(), equals(before));
      }
    });

    test('a group with a page command can delete on the shifted page', () {
      final store = AnnotationStore([
        const OtherAnnotation(
          id: 'page2-annot0',
          pageIndex: 2,
          rect: PdfRect(0, 0, 1, 1),
          subtype: 'Square',
        ),
      ]);
      final page2 = store.page(2).values.single;
      final moved = onPage(page2, 3);
      expect(moved.id, 'page3-annot0');
      store.apply(
        CommandGroup([
          InsertPages(index: 2, pages: [_page()]),
          DeleteAnnotations([moved]),
        ]),
      );
      expect(store.snapshot(), isEmpty);
    });

    test('page commands round trip through JSON', () {
      final pages = [
        _page(),
        NotePage(width: 200, height: 300, style: NotePageStyle.dotted),
      ];
      for (final command in [
        InsertPages(index: 3, pages: pages),
        RemovePages(index: 0, pages: pages),
      ]) {
        expect(command.pageIndexes, isEmpty);
        expect(lockedEdits(command), isEmpty);
        final decoded = AnnotationCommand.fromJson(
          jsonDecode(jsonEncode(command.toJson())),
        );
        expect(decoded.runtimeType, command.runtimeType);
        expect(decoded.toJson(), equals(command.toJson()));
        expect(decoded.pageIndexes, isEmpty);
        expect(lockedEdits(decoded), isEmpty);
        expect(decoded.inverse().toJson(), equals(command.inverse().toJson()));
        expect(decoded.inverse().runtimeType, command.inverse().runtimeType);
      }
      final insert = _roundTrip(InsertPages(index: 2, pages: pages));
      expect((insert as InsertPages).pages, equals(pages));

      // Page commands inside a group are not locked edits either.
      final locked = TextMarkup(
        id: 'doxa:locked',
        pageIndex: 2,
        kind: MarkupKind.highlight,
        quads: [PdfQuad.fromRect(const PdfRect(0, 0, 10, 10))],
        flags: Annotation.lockedFlag,
      );
      expect(
        lockedEdits(
          CommandGroup([
            InsertPages(index: 0, pages: pages),
            DeleteAnnotations([locked]),
          ]),
        ),
        [locked],
      );
    });

    test('bad page command JSON is rejected', () {
      final page = {'width': 100, 'height': 200, 'style': 'ruled'};
      final goodInsert = {
        'type': 'insertPages',
        'index': 1,
        'pages': [page],
      };
      final goodRemove = {
        'type': 'removePages',
        'index': 1,
        'pages': [page],
      };
      expect(AnnotationCommand.fromJson(goodInsert), isA<InsertPages>());
      expect(AnnotationCommand.fromJson(goodRemove), isA<RemovePages>());
      for (final bad in <Object?>[
        null,
        'insertPages',
        {
          'type': 'insertPage',
          'index': 0,
          'pages': [page],
        },
        {...goodInsert, 'index': -1},
        {...goodInsert, 'index': '1'},
        {...goodInsert}..remove('index'),
        {...goodInsert, 'pages': <Object?>[]},
        {...goodInsert, 'pages': 'ruled'},
        {
          ...goodInsert,
          'pages': [1],
        },
        {
          ...goodInsert,
          'pages': [
            {...page}..remove('width'),
          ],
        },
        {
          ...goodInsert,
          'pages': [
            {...page, 'width': 2},
          ],
        },
        {
          ...goodInsert,
          'pages': [
            {...page, 'height': 15000},
          ],
        },
        {
          ...goodInsert,
          'pages': [
            {...page, 'width': '100'},
          ],
        },
        {
          ...goodInsert,
          'pages': [
            {...page, 'style': 'squares'},
          ],
        },
        {
          ...goodInsert,
          'pages': [
            {...page, 'style': 1},
          ],
        },
        {...goodRemove, 'index': -1},
        {...goodRemove, 'pages': <Object?>[]},
        {
          ...goodRemove,
          'pages': [
            {...page, 'style': 'unknown'},
          ],
        },
      ]) {
        expect(
          () => AnnotationCommand.fromJson(bad),
          throwsFormatException,
          reason: '$bad',
        );
      }
    });
  });

  group('outline pages after a page command', () {
    test('shiftOutline shifts every destination at every depth', () {
      final tree = [
        OutlineItem(
          id: 'a',
          title: 'Part',
          open: true,
          target: (page: 0, x: 1.0, y: 2.5),
          children: [
            OutlineItem(
              id: 'a.1',
              title: 'Removed page entry',
              target: (page: 1, x: null, y: 3.0),
              children: [
                OutlineItem(
                  id: 'a.1.1',
                  title: 'Deep',
                  target: (page: 2, x: 4.0, y: null),
                ),
              ],
            ),
            OutlineItem(id: 'a.2', title: 'No destination'),
          ],
        ),
        OutlineItem(
          id: 'b',
          title: 'Last',
          target: (page: 5, x: null, y: null),
        ),
      ];
      final remove = RemovePages(index: 1, pages: [_page()]);
      expect(
        shiftOutline(tree, remove.shiftPage),
        equals([
          OutlineItem(
            id: 'a',
            title: 'Part',
            open: true,
            target: (page: 0, x: 1.0, y: 2.5),
            children: [
              OutlineItem(
                id: 'a.1',
                title: 'Removed page entry',
                children: [
                  OutlineItem(
                    id: 'a.1.1',
                    title: 'Deep',
                    target: (page: 1, x: 4.0, y: null),
                  ),
                ],
              ),
              OutlineItem(id: 'a.2', title: 'No destination'),
            ],
          ),
          OutlineItem(
            id: 'b',
            title: 'Last',
            target: (page: 4, x: null, y: null),
          ),
        ]),
      );

      final insert = InsertPages(index: 2, pages: [_page(), _page()]);
      final inserted = shiftOutline(tree, insert.shiftPage);
      expect(inserted[0].target, (page: 0, x: 1.0, y: 2.5));
      expect(inserted[0].children[0].target, (page: 1, x: null, y: 3.0));
      expect(inserted[0].children[0].children[0].target, (
        page: 4,
        x: 4.0,
        y: null,
      ));
      expect(inserted[0].children[1].target, isNull);
      expect(inserted[1].target, (page: 7, x: null, y: null));
    });
  });
}

AnnotationCommand _roundTrip(AnnotationCommand command) =>
    AnnotationCommand.fromJson(jsonDecode(jsonEncode(command.toJson())));
