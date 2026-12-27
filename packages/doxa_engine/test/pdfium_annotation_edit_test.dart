// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:test/test.dart';

String corpus(String name) {
  for (final dir in ['test_corpus', '../../test_corpus']) {
    final file = File('$dir/$name');
    if (file.existsSync()) return file.absolute.path;
  }
  throw StateError('Missing test_corpus/$name');
}

const _doxaHighlight = 'doxa:0b3f6c1e-2a4d-4e8f-9a1b-3c5d7e9f1a2b';

final _when = DateTime.utc(2026, 11, 27, 12);

TextMarkup _markup(int page, {String? id, int color = 0x00FF00}) => TextMarkup(
  id: id ?? DoxaMarker.newId(),
  pageIndex: page,
  kind: MarkupKind.squiggly,
  quads: [
    PdfQuad.fromRect(const PdfRect(72, 678, 300, 694)),
    PdfQuad.fromRect(const PdfRect(72, 658, 250, 674)),
  ],
  text: 'The morning light',
  color: color,
  opacity: 0.6,
  author: 'Ana',
  contents: 'A note',
  modified: _when,
  byDoxa: true,
);

/// The decoded content of every Flate stream in a PDF file.
List<String> _streams(Uint8List bytes) {
  final text = latin1.decode(bytes);
  return [
    for (final match in RegExp(
      r'stream\r?\n',
    ).allMatches(text).where((m) => m.start == 0 || text[m.start - 1] != 'd'))
      ?_inflate(bytes, match.end),
  ];
}

String? _inflate(Uint8List bytes, int start) {
  try {
    return latin1.decode(ZLibDecoder().convert(bytes.sublist(start)));
  } on FormatException {
    return null;
  }
}

/// Matches the outer annotation dictionary, including its nested /AP.
String? _inkDictionary(String pdf, String id) => RegExp(
  '<<(?:(?:<<[^<>]*>>)|[^<>])*?/NM\\s*\\(${RegExp.escape(id)}\\)[^<>]*>>',
).stringMatch(pdf);

void main() {
  late PdfiumEngine engine;

  setUpAll(() async => engine = await PdfiumEngine.spawn());
  tearDownAll(() => engine.dispose());

  /// Opens a copy in memory: editing never touches the corpus file.
  Future<DocumentHandle> openCopy(String name) async {
    final bytes = File(corpus(name)).readAsBytesSync();
    final result = await engine.open(MemorySource(bytes));
    final handle = (result as DocumentOpened).handle;
    addTearDown(() => engine.close(handle));
    return handle;
  }

  Future<T> find<T extends Annotation>(
    DocumentHandle doc,
    int page,
    String id,
  ) async =>
      (await engine.annotations(doc, page)).singleWhere((a) => a.id == id) as T;

  Matcher fails(EngineErrorKind kind) =>
      throwsA(isA<PdfEngineException>().having((e) => e.kind, 'kind', kind));

  test(
    'FR-MARK-014 saved text markup uses private keys only for custom lines',
    () async {
      final doc = await openCopy('annotations.pdf');
      final plain = _markup(1);
      final dashed = _markup(1).copyWith(
        kind: MarkupKind.underline,
        lineStyle: InkLineStyle.dashed,
        lineWeight: 0.18,
      );
      final dotted = _markup(1).copyWith(
        kind: MarkupKind.underline,
        lineStyle: InkLineStyle.dotted,
        lineWeight: 0.12,
      );
      await engine.addAnnotations(doc, [plain, dashed, dotted]);
      final dir = Directory.systemTemp.createTempSync('doxa-markup-line-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/saved.pdf';
      expect(await engine.save(doc, path), isA<Saved>());
      final pdf = latin1.decode(File(path).readAsBytesSync());
      final reopened =
          (await engine.open(FileSource(path)) as DocumentOpened).handle;
      addTearDown(() => engine.close(reopened));

      for (final markup in [plain, dashed, dotted]) {
        final read = await find<TextMarkup>(reopened, 1, markup.id);
        expect(read.lineStyle, markup.lineStyle);
        expect(read.lineWeight, markup.lineWeight);
        final dictionary = RegExp('<<[^<>]*${markup.id}[^<>]*>>')
            .stringMatch(pdf);
        expect(dictionary, isNotNull);
        expect(dictionary, isNot(contains('/AP')));
        if (markup == plain) {
          expect(dictionary, isNot(contains('/${DoxaMarker.lineStyleKey}')));
          expect(dictionary, isNot(contains('/${DoxaMarker.lineWeightKey}')));
        } else {
          expect(dictionary, contains('/${DoxaMarker.lineStyleKey}'));
          expect(dictionary, contains('/${DoxaMarker.lineWeightKey}'));
        }
      }
    },
  );

  test(
    'FR-MARK-014 saving edits preserves private keys on foreign markup',
    () async {
      final fixture = latin1.decode(
        File(corpus('annotations.pdf')).readAsBytesSync(),
      );
      // Replace the optional /Type with an unknown key, keeping xref offsets.
      final bytes = latin1.encode(
        fixture.replaceFirst(
          '/Type /Annot /Subtype /Underline',
          '/Test (keep) /Subtype /Underline',
        ),
      );
      final doc =
          (await engine.open(MemorySource(bytes)) as DocumentOpened).handle;
      addTearDown(() => engine.close(doc));
      final foreign = (await engine.annotations(doc, 0))
          .whereType<TextMarkup>()
          .singleWhere(
            (markup) => !markup.byDoxa && markup.kind == MarkupKind.underline,
          );
      await engine.updateAnnotation(doc, foreign.copyWith(contents: 'Edited'));
      final dir = Directory.systemTemp.createTempSync('doxa-foreign-markup-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/saved.pdf';
      expect(await engine.save(doc, path), isA<Saved>());
      final pdf = latin1.decode(File(path).readAsBytesSync());
      final dictionary = RegExp(r'<<[^<>]*/Subtype\s*/Underline[^<>]*>>')
          .stringMatch(pdf);
      expect(dictionary, matches(r'/Test\s*\(keep\)'));
      expect(dictionary, matches(r'/Contents\s*\(Edited\)'));
    },
  );

  group('adding (FR-MARK-001, FR-MARK-010, FR-INK-001)', () {
    test('markup reads back with every value, on normal, rotated and cropped '
        'pages', () async {
      final doc = await openCopy('annotations.pdf');
      for (final page in [0, 1, 2]) {
        final added = _markup(page);
        await engine.addAnnotations(doc, [added]);
        final read = await find<TextMarkup>(doc, page, added.id);
        expect(read.byDoxa, isTrue);
        expect(read.kind, MarkupKind.squiggly);
        expect(read.quads, added.quads);
        expect(read.rect, added.rect);
        expect(read.color, 0x00FF00);
        // PDFium keeps /CA as an 8-bit alpha.
        expect(read.opacity, closeTo(0.6, 1 / 255));
        expect(read.text, 'The morning light');
        expect(read.contents, 'A note');
        expect(read.author, 'Ana');
        expect(read.modified, _when);
        expect(read.flags, Annotation.printFlag);
      }
    });

    test('ink reads back with its strokes, width, tool, pressure and '
        'author, and carries an appearance in its colour', () async {
      final doc = await openCopy('annotations.pdf');
      final pen = InkAnnotation(
        id: DoxaMarker.newId(),
        pageIndex: 0,
        width: 3,
        color: 0x1565C0,
        strokes: [
          InkStroke(
            const [PdfPoint(100, 200), PdfPoint(150, 230), PdfPoint(200, 210)],
            pressures: const [0.2, 0.9, 0.5],
          ),
          InkStroke(const [PdfPoint(120, 180)], pressures: const [1]),
        ],
        author: 'Ana',
        modified: _when,
        byDoxa: true,
      );
      final marker = InkAnnotation(
        id: DoxaMarker.newId(),
        pageIndex: 0,
        width: 12,
        tool: InkTool.highlighter,
        color: 0xFFEB00,
        opacity: 0.5,
        strokes: [
          InkStroke(const [PdfPoint(80, 100), PdfPoint(300, 100)]),
        ],
        byDoxa: true,
      );
      await engine.addAnnotations(doc, [pen, marker]);

      final readPen = await find<InkAnnotation>(doc, 0, pen.id);
      expect(readPen.byDoxa, isTrue);
      expect(readPen.tool, InkTool.pen);
      expect(readPen.width, 3);
      expect(readPen.strokes.map((s) => s.points), [
        for (final s in pen.strokes) s.points,
      ]);
      for (final (i, stroke) in readPen.strokes.indexed) {
        final wanted = pen.strokes[i].pressures!;
        for (final (j, p) in stroke.pressures!.indexed) {
          expect(p, closeTo(wanted[j], 0.5 / (PressureCodec.levels - 1)));
        }
      }
      // PDFium reports no /C once an appearance exists, so this colour
      // comes from the appearance Doxa built.
      expect(readPen.color, 0x1565C0);

      final readMarker = await find<InkAnnotation>(doc, 0, marker.id);
      expect(readMarker.tool, InkTool.highlighter);
      expect(readMarker.color, 0xFFEB00);
      expect(readMarker.strokes.single.pressures, isNull);
      // FR-ANNO-006: /T only when an author is set.
      expect(readPen.author, 'Ana');
      expect(readMarker.author, isNull);
    });

    test(
      'FR-MARK-009 an area highlight keeps its colour, opacity and '
      'rectangle through a change and a save, and has an appearance',
      () async {
        final doc = await openCopy('annotations.pdf');
        final area = TextMarkup(
          id: DoxaMarker.newId(),
          pageIndex: 1,
          kind: MarkupKind.highlight,
          quads: [PdfQuad.fromRect(const PdfRect(100, 200, 300, 420))],
          area: true,
          color: 0xFF9800,
          opacity: 0.4,
          byDoxa: true,
        );
        await engine.addAnnotations(doc, [area]);
        final added = await find<TextMarkup>(doc, 1, area.id);
        expect(added.area, isTrue);
        expect(added.quads, area.quads);
        expect(added.color, 0xFF9800);
        expect(added.opacity, closeTo(0.4, 1 / 255));

        await engine.updateAnnotation(doc, added.copyWith(color: 0x2196F3));
        final dir = Directory.systemTemp.createTempSync('doxa-area-');
        addTearDown(() => dir.deleteSync(recursive: true));
        final path = '${dir.path}/area.pdf';
        expect(await engine.save(doc, path), isA<Saved>());
        final reopened =
            ((await engine.open(FileSource(path))) as DocumentOpened).handle;
        addTearDown(() => engine.close(reopened));
        final read = await find<TextMarkup>(reopened, 1, area.id);
        expect(read.area, isTrue);
        expect(read.quads, area.quads);
        expect(read.color, 0x2196F3);
        // Its own appearance, in the new colour and translucent through the
        // opacity PDFium puts in /GS, draws corners of the fixed radius
        // (ADR-0017), the same at any height.
        final streams = _streams(File(path).readAsBytesSync());
        expect(
          streams,
          contains(
            '/GS gs 0.129 0.588 0.953 rg '
            '100 417.5 m 100 418.88 101.12 420 102.5 420 c '
            '297.5 420 l 298.88 420 300 418.88 300 417.5 c '
            '300 202.5 l 300 201.12 298.88 200 297.5 200 c '
            '102.5 200 l 101.12 200 100 201.12 100 202.5 c h f',
          ),
        );
        expect(streams.where((s) => s.contains('0.596 0.000 rg')), isEmpty);

        // A text highlight is not an area and has no appearance of its own.
        final text = await find<TextMarkup>(reopened, 0, _doxaHighlight);
        expect(text.area, isFalse);
      },
    );

    test('FR-NOTE-001 FR-NOTE-004 a note and shapes read back with every '
        'value, after a change and a save', () async {
      final doc = await openCopy('annotations.pdf');
      final note = TextNote(
        id: DoxaMarker.newId(),
        pageIndex: 0,
        at: const PdfPoint(300, 600),
        color: 0xFFF19B,
        opacity: 0.9,
        contents: 'Revisar “isto” — já',
        author: 'Reader',
        byDoxa: true,
      );
      final box = ShapeAnnotation(
        id: DoxaMarker.newId(),
        pageIndex: 0,
        kind: ShapeKind.rectangle,
        rect: const PdfRect(100, 100, 250, 180),
        width: 2,
        fill: 0xA5D6A7,
        lineStyle: InkLineStyle.dashed,
        color: 0x1971C2,
        byDoxa: true,
      );
      final ring = ShapeAnnotation(
        id: DoxaMarker.newId(),
        pageIndex: 0,
        kind: ShapeKind.ellipse,
        rect: const PdfRect(300, 100, 420, 160),
        width: 1.5,
        color: 0xE03131,
        byDoxa: true,
      );
      await engine.addAnnotations(doc, [note, box, ring]);
      final readNote = await find<TextNote>(doc, 0, note.id);
      expect(readNote.at, note.at);
      expect(readNote.rect, note.rect);
      expect(readNote.color, note.color);
      expect(readNote.opacity, closeTo(0.9, 1 / 255));
      expect(readNote.contents, note.contents);
      expect(readNote.flags, note.flags);
      final readBox = await find<ShapeAnnotation>(doc, 0, box.id);
      expect(readBox.kind, ShapeKind.rectangle);
      expect(readBox.rect, box.rect);
      expect(readBox.width, box.width);
      expect(readBox.fill, box.fill);
      expect(readBox.lineStyle, InkLineStyle.dashed);
      expect(readBox.color, box.color);
      final readRing = await find<ShapeAnnotation>(doc, 0, ring.id);
      expect(readRing.kind, ShapeKind.ellipse);
      expect(readRing.fill, isNull);

      await engine.updateAnnotation(
        doc,
        readNote.copyWith(contents: 'Feito', color: 0x90CAF9),
      );
      await engine.updateAnnotation(
        doc,
        readBox.copyWith(fill: () => null, width: 3),
      );
      final dir = Directory.systemTemp.createTempSync('doxa-note-shape-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/notes.pdf';
      expect(await engine.save(doc, path), isA<Saved>());
      final reopened =
          ((await engine.open(FileSource(path))) as DocumentOpened).handle;
      addTearDown(() => engine.close(reopened));
      final savedNote = await find<TextNote>(reopened, 0, note.id);
      expect(savedNote.contents, 'Feito');
      expect(savedNote.color, 0x90CAF9);
      expect(savedNote.at, note.at);
      final savedBox = await find<ShapeAnnotation>(reopened, 0, box.id);
      expect(savedBox.fill, isNull);
      expect(savedBox.width, 3);
      expect(
        (await find<ShapeAnnotation>(reopened, 0, ring.id)).rect,
        ring.rect,
      );
      // Their own appearances: the note icon in its new colour, the box
      // outline inset by half its width.
      final streams = _streams(File(path).readAsBytesSync());
      expect(streams.any((s) => s.contains('0.565 0.792 0.976 rg')), isTrue);
      expect(streams.any((s) => s.contains('101.5 101.5 147 77 re')), isTrue);
    });

    test('FR-NOTE-004 a filled shape keeps its opacity in the saved file, '
        'read back and drawn', () async {
      final doc = await openCopy('annotations.pdf');
      final box = ShapeAnnotation(
        id: DoxaMarker.newId(),
        pageIndex: 0,
        kind: ShapeKind.rectangle,
        rect: const PdfRect(60, 90, 140, 170),
        width: 10,
        fill: 0xFF0000,
        color: 0x0000FF,
        opacity: 0.6,
        byDoxa: true,
      );
      await engine.addAnnotations(doc, [box]);
      final dir = Directory.systemTemp.createTempSync('doxa-filled-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/filled.pdf';
      expect(await engine.save(doc, path), isA<Saved>());
      Future<DocumentHandle> reopen(Uint8List bytes) async {
        final handle =
            (await engine.open(MemorySource(bytes)) as DocumentOpened).handle;
        addTearDown(() => engine.close(handle));
        return handle;
      }

      final bytes = File(path).readAsBytesSync();
      final read = await find<ShapeAnnotation>(await reopen(bytes), 0, box.id);
      expect(read.opacity, closeTo(0.6, 1 / 255));
      expect(read.fill, box.fill);

      // Without Doxa's marker it is drawn as another app would draw it.
      final foreign = await reopen(
        latin1.encode(
          latin1.decode(bytes).replaceAll('/DoxaVersion', '/TestVersion'),
        ),
      );
      final bitmap = await engine.render(
        RenderRequest(
          document: foreign,
          pageIndex: 0,
          scale: 1,
          x: 0,
          y: 0,
          width: 612,
          height: 792,
          priority: RenderPriority.visibleTile,
          generation: 0,
        ),
      ) as RenderedBitmap;
      List<int> pixel(int x, int y) {
        final i = ((792 - y) * bitmap.width + x) * 4;
        return bitmap.pixels.sublist(i, i + 3);
      }

      // The page shows through the fill and the outline.
      expect(pixel(100, 130), [255, 102, 102]);
      expect(pixel(65, 130), [102, 102, 255]);
    });

    test('only Doxa ids, only once, and only markup or ink', () async {
      final doc = await openCopy('annotations.pdf');
      await expectLater(
        engine.addAnnotations(doc, [_markup(0, id: AnnotationId.generate())]),
        fails(EngineErrorKind.unsupportedEdit),
      );
      await expectLater(
        engine.addAnnotations(doc, [_markup(0, id: _doxaHighlight)]),
        fails(EngineErrorKind.unsupportedEdit),
      );
      await expectLater(
        engine.addAnnotations(doc, [
          OtherAnnotation(
            id: DoxaMarker.newId(),
            pageIndex: 0,
            rect: const PdfRect(0, 0, 10, 10),
            subtype: 'Square',
          ),
        ]),
        fails(EngineErrorKind.unsupportedEdit),
      );
      await expectLater(
        engine.addAnnotations(doc, [_markup(9)]),
        fails(EngineErrorKind.invalidPage),
      );
    });
  });

  group('changing (FR-ANNO-002)', () {
    test('Doxa\'s markup takes any change, its id stays', () async {
      final doc = await openCopy('annotations.pdf');
      final current = await find<TextMarkup>(doc, 0, _doxaHighlight);
      final moved = current.copyWith(
        kind: MarkupKind.underline,
        quads: [PdfQuad.fromRect(const PdfRect(72, 638, 200, 654))],
        color: 0xFF0000,
        contents: 'Changed',
      );
      final stored = await engine.updateAnnotation(doc, moved);
      expect(stored, isA<TextMarkup>());
      expect(stored.id, _doxaHighlight);
      final read = await find<TextMarkup>(doc, 0, _doxaHighlight);
      expect(read.kind, MarkupKind.underline);
      expect(read.quads, moved.quads);
      expect(read.color, 0xFF0000);
      expect(read.contents, 'Changed');
      expect(read.text, 'A field notebook');
    });

    test('another app\'s markup keeps its geometry; a markup without /NM '
        'gets one', () async {
      final doc = await openCopy('annotations.pdf');
      final underline = (await engine.annotations(doc, 0))
          .whereType<TextMarkup>()
          .singleWhere((m) => m.kind == MarkupKind.underline);
      final stored = await engine.updateAnnotation(
        doc,
        underline.copyWith(color: 0xFF00FF, contents: 'Mine now'),
      );
      expect(AnnotationId.isValid(stored.id), isTrue);
      expect(stored.byDoxa, isFalse);
      final read = await find<TextMarkup>(doc, 0, stored.id);
      expect(read.color, 0xFF00FF);
      expect(read.contents, 'Mine now');
      expect(read.quads, underline.quads);

      await expectLater(
        engine.updateAnnotation(
          doc,
          read.copyWith(quads: [PdfQuad.fromRect(const PdfRect(0, 0, 9, 9))]),
        ),
        fails(EngineErrorKind.unsupportedEdit),
      );
    });

    test(
      'another app\'s highlight drops its appearance to change colour',
      () async {
        final doc = await openCopy('annotated-acrobat.pdf');
        final highlight =
            (await engine.annotations(doc, 0)).single as TextMarkup;
        expect(highlight.color, 0x9643FC);
        await engine.updateAnnotation(doc, highlight.copyWith(color: 0x00FF00));
        final read = (await engine.annotations(doc, 0)).single as TextMarkup;
        expect(read.color, 0x00FF00);
        expect(read.quads, highlight.quads);
        expect(read.id, highlight.id);
      },
    );

    test('another app\'s appearance that sets the colour is refused', () async {
      // pdf.js's free text has an appearance; rebuilding it is not Doxa's
      // to do.
      final doc = await openCopy('annotated-pdfjs.pdf');
      final note = (await engine.annotations(doc, 0)).single;
      await expectLater(
        engine.updateAnnotation(
          doc,
          (note as OtherAnnotation).copyWith(color: 0xFF0000),
        ),
        fails(EngineErrorKind.unsupportedEdit),
      );
      // Its note can still change.
      final stored = await engine.updateAnnotation(
        doc,
        note.copyWith(contents: 'Seen'),
      );
      expect(stored.contents, 'Seen');
    });

    test('an unknown id is an error', () async {
      final doc = await openCopy('annotations.pdf');
      await expectLater(
        engine.updateAnnotation(doc, _markup(0)),
        fails(EngineErrorKind.unknownAnnotation),
      );
    });

    test('FR-ANNO-008 the Locked bit of Doxa\'s and another app\'s '
        'annotation survives a save, and unlocking clears it', () async {
      final doc = await openCopy('annotations.pdf');
      final mine = await find<TextMarkup>(doc, 0, _doxaHighlight);
      final foreign = (await engine.annotations(doc, 0))
          .whereType<TextMarkup>()
          .singleWhere((m) => !m.byDoxa && m.kind == MarkupKind.underline);
      // The foreign one first: it has no /NM, so its id is its place on
      // the page until this edit gives it one.
      final lockedForeign = await engine.updateAnnotation(
        doc,
        foreign.copyWith(flags: foreign.flags | Annotation.lockedFlag),
      );
      final lockedMine = await engine.updateAnnotation(
        doc,
        mine.copyWith(flags: mine.flags | Annotation.lockedFlag),
      );
      final dir = Directory.systemTemp.createTempSync('doxa-locked-');
      addTearDown(() => dir.deleteSync(recursive: true));

      Future<List<Annotation>> savedAs(
        DocumentHandle document,
        String name,
      ) async {
        final path = '${dir.path}/$name.pdf';
        expect(await engine.save(document, path), isA<Saved>());
        final reopened =
            (await engine.open(FileSource(path)) as DocumentOpened).handle;
        addTearDown(() => engine.close(reopened));
        return [
          await find<TextMarkup>(reopened, 0, lockedMine.id),
          await find<TextMarkup>(reopened, 0, lockedForeign.id),
        ];
      }

      for (final read in await savedAs(doc, 'locked')) {
        expect(read.isLocked, isTrue, reason: read.id);
        expect(read.flags & Annotation.printFlag, Annotation.printFlag);
      }
      await engine.updateAnnotation(
        doc,
        (lockedMine as TextMarkup).copyWith(flags: Annotation.printFlag),
      );
      final [unlocked, stillLocked] = await savedAs(doc, 'unlocked');
      expect(unlocked.isLocked, isFalse);
      expect(stillLocked.isLocked, isTrue);
    });
  });

  group('deleting', () {
    test('nothing is deleted when one id is unknown', () async {
      final doc = await openCopy('annotations.pdf');
      final before = await engine.annotations(doc, 0);
      await expectLater(
        engine.deleteAnnotations(doc, 0, ['square-1', 'no-such-id']),
        fails(EngineErrorKind.unknownAnnotation),
      );
      expect(await engine.annotations(doc, 0), before);
    });
  });

  test('FR-NOTE-004 lines and arrows retain their geometry and appearance '
      'after a save and after an arrow edit', () async {
    final doc = await openCopy('annotations.pdf');
    final line = InkAnnotation(
      id: DoxaMarker.newId(),
      pageIndex: 0,
      width: 3,
      strokes: [
        InkStroke(const [PdfPoint(72, 120), PdfPoint(192, 120)]),
      ],
      shape: InkShape.line,
      lineStyle: InkLineStyle.dashed,
      color: 0xFF0000,
      opacity: 0.6,
      byDoxa: true,
    );
    final arrow = InkAnnotation(
      id: DoxaMarker.newId(),
      pageIndex: 0,
      width: 4,
      strokes: [
        InkStroke(const [PdfPoint(72, 240), PdfPoint(192, 240)]),
      ],
      shape: InkShape.arrow,
      color: 0x0000FF,
      opacity: 0.4,
      byDoxa: true,
    );
    await engine.addAnnotations(doc, [line, arrow]);
    final dir = Directory.systemTemp.createTempSync('doxa-ink-shapes-');
    addTearDown(() => dir.deleteSync(recursive: true));

    Future<DocumentHandle> verifySave(
      DocumentHandle document,
      String name,
      InkAnnotation expectedArrow,
    ) async {
      final path = '${dir.path}/$name.pdf';
      expect(await engine.save(document, path), isA<Saved>());
      final reopened =
          (await engine.open(FileSource(path)) as DocumentOpened).handle;
      addTearDown(() => engine.close(reopened));
      final bytes = File(path).readAsBytesSync();
      final pdf = latin1.decode(bytes);
      final streams = _streams(bytes);
      for (final expected in [line, expectedArrow]) {
        final read = await find<InkAnnotation>(reopened, 0, expected.id);
        expect(read.shape, expected.shape);
        expect(read.strokes, expected.strokes);
        expect(read.width, expected.width);
        expect(read.color, expected.color);
        expect(read.opacity, closeTo(expected.opacity, 1 / 255));
        expect(read.lineStyle, expected.lineStyle);
        final dictionary = _inkDictionary(pdf, expected.id);
        expect(dictionary, isNotNull);
        expect(dictionary, contains('/DoxaShape'));
        expect(dictionary, isNot(contains('/DoxaPressure')));
      }

      final [tail, tip] = expectedArrow.strokes.single.points;
      final [_, right, left] = arrowGeometry(
        tail,
        tip,
        expectedArrow.width,
      )!.contours.single;
      final appearance = streams.singleWhere(
        (stream) => stream.contains('${tip.x.toInt()} ${tip.y.toInt()} m'),
      );
      expect(
        appearance,
        contains(expectedArrow.color == arrow.color ? '0 0 1 rg' : '0 1 0 rg'),
      );
      expect(appearance, matches(r'/\w+\s+gs\b'));
      final fillAlphas = RegExp(r'/ca\s*([0-9.]+)')
          .allMatches(pdf)
          .map((match) => double.parse(match[1]!));
      expect(fillAlphas, contains(closeTo(expectedArrow.opacity, 1 / 255)));
      // The tip and both base corners form a closed, filled triangle.
      final triangle = [
        '${tip.x.toInt()} ${tip.y.toInt()} m',
        '${right.x.toInt()} ${right.y.toInt()} l',
        '${left.x.toInt()} ${left.y.toInt()} l',
      ].join(r'\s+');
      expect(
        appearance,
        matches(
          '$triangle'
          r'\s+h',
        ),
      );
      expect(appearance, matches(r'\bf\b'));
      return reopened;
    }

    final reopened = await verifySave(doc, 'original', arrow);
    final stored = await find<InkAnnotation>(reopened, 0, arrow.id);
    final edited = (translateAnnotation(stored, 10, 20) as InkAnnotation)
        .copyWith(color: 0x00FF00, width: 6, lineStyle: InkLineStyle.dotted);
    await engine.updateAnnotation(reopened, edited);
    await verifySave(reopened, 'edited', edited);
  });

  test('FR-NOTE-004 arrow tips round trip and render at one opacity', () async {
    final doc = await openCopy('two-column-article.pdf');
    final arrows = [
      for (final (i, tip) in ArrowTip.values.indexed)
        for (final (j, style) in [
          InkLineStyle.solid,
          InkLineStyle.dotted,
        ].indexed)
          for (final bothEnds in [false, true])
            InkAnnotation(
              id: DoxaMarker.newId(),
              pageIndex: 0,
              strokes: [
                InkStroke([
                  PdfPoint(bothEnds ? 272 : 72, 80 + 45.0 * (i * 2 + j)),
                  PdfPoint(bothEnds ? 392 : 192, 80 + 45.0 * (i * 2 + j)),
                ]),
              ],
              width: 6,
              shape: InkShape.arrow,
              arrowTip: tip,
              bothEnds: bothEnds,
              lineStyle: style,
              color: 0x0000FF,
              opacity: 0.6,
              byDoxa: true,
            ),
    ];
    await engine.addAnnotations(doc, arrows);
    final dir = Directory.systemTemp.createTempSync('doxa-arrow-tips-');
    addTearDown(() => dir.deleteSync(recursive: true));

    Future<String> save(DocumentHandle handle) async {
      final path = '${dir.path}/arrows.pdf';
      expect(await engine.save(handle, path), isA<Saved>());
      return latin1.decode(File(path).readAsBytesSync());
    }

    Future<DocumentHandle> reopen(String pdf) async {
      final handle = (await engine.open(
        MemorySource(latin1.encode(pdf)),
      ) as DocumentOpened).handle;
      addTearDown(() => engine.close(handle));
      return handle;
    }

    final pdf = await save(doc);
    final reopened = await reopen(pdf);
    for (final arrow in arrows) {
      final read = await find<InkAnnotation>(reopened, 0, arrow.id);
      expect(read.arrowTip, arrow.arrowTip);
      expect(read.bothEnds, arrow.bothEnds);
      expect(read.strokes, arrow.strokes);
      final dictionary = _inkDictionary(pdf, arrow.id)!;
      expect(
        dictionary.contains('/DoxaArrowTip'),
        arrow.arrowTip != ArrowTip.filled,
      );
      expect(dictionary.contains('/DoxaArrowEnds'), arrow.bothEnds);
    }

    final unknown = await reopen(
      pdf.replaceAll('(circle)', '(future)').replaceAll('(both)', '(next)'),
    );
    final circle = arrows.firstWhere(
      (a) => a.arrowTip == ArrowTip.circle && a.bothEnds,
    );
    final fallback = await find<InkAnnotation>(unknown, 0, circle.id);
    expect(fallback.arrowTip, ArrowTip.filled);
    expect(fallback.bothEnds, isFalse);

    // Show the saved appearances in the render instance.
    final visible = await reopen(
      pdf.replaceAll('/DoxaVersion', '/TestVersion'),
    );
    final bitmap = await engine.render(
      RenderRequest(
        document: visible,
        pageIndex: 0,
        scale: 1,
        x: 0,
        y: 0,
        width: 612,
        height: 792,
        priority: RenderPriority.visibleTile,
        generation: 0,
      ),
    ) as RenderedBitmap;
    List<int> pixel(double x, double y) {
      final i = ((792 - y.toInt()) * bitmap.width + x.toInt()) * 4;
      return bitmap.pixels.sublist(i, i + 3);
    }

    for (final arrow in arrows) {
      final [tail, tip] = arrow.strokes.single.points;
      final inset = switch (arrow.arrowTip) {
        ArrowTip.filled => 7,
        ArrowTip.open => 12,
        ArrowTip.circle => 7,
        ArrowTip.bar => 2,
      };
      final reason =
          '${arrow.arrowTip.name} ${arrow.lineStyle.name} both=${arrow.bothEnds}';
      expect(pixel(tip.x - inset, tip.y), [102, 102, 255], reason: reason);
      if (arrow.bothEnds) {
        expect(pixel(tail.x + inset, tail.y), [102, 102, 255], reason: reason);
      }
    }

    final changed = arrows.last.copyWith(
      arrowTip: ArrowTip.filled,
      bothEnds: false,
    );
    await engine.updateAnnotation(reopened, changed);
    final edited = _inkDictionary(await save(reopened), changed.id)!;
    expect(edited, isNot(contains('/DoxaArrowTip')));
    expect(edited, isNot(contains('/DoxaArrowEnds')));
  });

  test(
    'FR-NOTE-013 ink shapes round trip and render their appearance',
    () async {
      final doc = await openCopy('annotations.pdf');
      InkAnnotation ink(
        InkShape shape,
        double x,
        InkLineStyle style, {
        int? fill,
      }) => InkAnnotation(
        id: DoxaMarker.newId(),
        pageIndex: 0,
        width: 6,
        strokes: [
          InkStroke([
            PdfPoint(x, 90),
            PdfPoint(x + 80, 90),
            PdfPoint(x + 80, 170),
            PdfPoint(x, 170),
          ]),
        ],
        shape: shape,
        color: 0x0000FF,
        fill: fill,
        opacity: 0.6,
        lineStyle: style,
        byDoxa: true,
      );
      final filled = ink(
        InkShape.polygon,
        60,
        InkLineStyle.solid,
        fill: 0xFF0000,
      );
      final dashed = ink(InkShape.polygon, 200, InkLineStyle.dashed);
      final dotted = ink(InkShape.polyline, 340, InkLineStyle.dotted);
      final shapes = [filled, dashed, dotted];
      await engine.addAnnotations(doc, shapes);
      final dir = Directory.systemTemp.createTempSync('doxa-polygons-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/shapes.pdf';
      expect(await engine.save(doc, path), isA<Saved>());

      Future<DocumentHandle> reopen(Uint8List bytes) async {
        final handle =
            (await engine.open(MemorySource(bytes)) as DocumentOpened).handle;
        addTearDown(() => engine.close(handle));
        return handle;
      }

      final bytes = File(path).readAsBytesSync();
      final reopened = await reopen(bytes);
      for (final expected in shapes) {
        final read = await find<InkAnnotation>(reopened, 0, expected.id);
        expect(read.shape, expected.shape);
        expect(read.strokes, expected.strokes);
        expect(read.width, expected.width);
        expect(read.color, expected.color);
        expect(read.opacity, closeTo(expected.opacity, 1 / 255));
        expect(read.lineStyle, expected.lineStyle);
        expect(read.fill, expected.fill);
      }

      final pdf = latin1.decode(bytes);
      final dictionary = _inkDictionary(pdf, filled.id)!;
      expect(
        dictionary,
        matches(
          r'/InkList\s*\[\[\s*60\s+90\s+140\s+90\s+140\s+170\s+60\s+170\s+60\s+90\s*\]\]',
        ),
      );

      // Let the render instance show the saved appearances as foreign ink.
      final visible = await reopen(
        latin1.encode(pdf.replaceAll('/DoxaVersion', '/TestVersion')),
      );
      final bitmap = await engine.render(
        RenderRequest(
          document: visible,
          pageIndex: 0,
          scale: 1,
          x: 0,
          y: 0,
          width: 612,
          height: 792,
          priority: RenderPriority.visibleTile,
          generation: 0,
        ),
      ) as RenderedBitmap;
      List<int> pixel(int x, int y) {
        final i = ((792 - y) * bitmap.width + x) * 4;
        return bitmap.pixels.sublist(i, i + 3);
      }

      expect(pixel(100, 130), [255, 102, 102]);
      for (final (x, y) in [
        (100, 89),
        (100, 91),
        (139, 130),
        (100, 169),
        (61, 130),
      ]) {
        expect(pixel(x, y), [102, 102, 255], reason: 'Outline at ($x, $y)');
      }
      const white = [255, 255, 255];
      expect(pixel(50, 130), white);
      expect(pixel(210, 90), isNot(white));
      expect(pixel(222, 90), white);
      expect(pixel(352, 90), isNot(white));
      expect(pixel(358, 90), white);
      expect(pixel(340, 130), white);

      // Remove two corners without shifting xref offsets.
      final malformed = await reopen(
        latin1.encode(
          pdf.replaceFirst(
            dictionary,
            dictionary.replaceFirstMapped(
              RegExp(
                r'(/InkList\s*\[\[\s*60\s+90\s+140\s+90)(\s+140\s+170\s+60\s+170)(\s+60\s+90)',
              ),
              (m) => '${m[1]}${' ' * m[2]!.length}${m[3]}',
            ),
          ),
        ),
      );
      final plain = await find<InkAnnotation>(malformed, 0, filled.id);
      expect(plain.shape, isNull);
      expect(plain.fill, isNull);
      expect(plain.strokes.single.points, hasLength(3));
      expect(
        plain.strokes.single.points.last,
        filled.strokes.single.points.first,
      );
    },
  );

  test('FR-NOTE-004 ignores unknown and malformed shape markers and '
      'preserves a foreign ink marker on save', () async {
    final doc = await openCopy('annotations.pdf');
    InkAnnotation arrow(double y) => InkAnnotation(
      id: DoxaMarker.newId(),
      pageIndex: 0,
      width: 4,
      strokes: [
        InkStroke([PdfPoint(72, y), PdfPoint(192, y)]),
      ],
      shape: InkShape.arrow,
      byDoxa: true,
    );
    final unknown = arrow(120), malformed = arrow(240), foreign = arrow(360);
    await engine.addAnnotations(doc, [unknown, malformed, foreign]);
    final dir = Directory.systemTemp.createTempSync('doxa-invalid-shapes-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/shapes.pdf';
    expect(await engine.save(doc, path), isA<Saved>());
    var pdf = latin1.decode(File(path).readAsBytesSync());
    void patch(InkAnnotation ink, String Function(String) edit) {
      final dictionary = _inkDictionary(pdf, ink.id)!;
      final changed = edit(dictionary);
      expect(changed, isNot(dictionary));
      // Keep the xref offsets valid.
      expect(changed.length, dictionary.length);
      pdf = pdf.replaceFirst(dictionary, changed);
    }

    patch(unknown, (dict) => dict.replaceFirst('(arrow)', '(other)'));
    patch(
      malformed,
      (dict) => dict.replaceFirstMapped(
        RegExp(r'(/InkList\s*\[\[\s*72\s+240)(\s+192\s+240)(\s*\]\])'),
        (m) => '${m[1]}${' ' * m[2]!.length}${m[3]}',
      ),
    );
    patch(foreign, (dict) => dict.replaceFirst('/DoxaVersion', '/TestVersion'));
    final altered = (await engine.open(
      MemorySource(latin1.encode(pdf)),
    ) as DocumentOpened).handle;
    addTearDown(() => engine.close(altered));
    for (final ink in [unknown, malformed, foreign]) {
      final read = await find<InkAnnotation>(altered, 0, ink.id);
      expect(read.shape, isNull);
      expect(read.byDoxa, ink != foreign);
      expect(read.strokes.single.points.length, ink == malformed ? 1 : 2);
    }

    final foreignInk = await find<InkAnnotation>(altered, 0, foreign.id);
    await engine.updateAnnotation(
      altered,
      foreignInk.copyWith(contents: 'Reviewed'),
    );
    final preserved = '${dir.path}/preserved.pdf';
    expect(await engine.save(altered, preserved), isA<Saved>());
    final saved = latin1.decode(File(preserved).readAsBytesSync());
    final dictionary = _inkDictionary(saved, foreign.id);
    expect(dictionary, matches(r'/DoxaShape\s*\(arrow\)'));
    expect(dictionary, matches(r'/TestVersion\s*\(1\)'));
    expect(dictionary, matches(r'/Contents\s*\(Reviewed\)'));
  });

  test('FR-INK-001 changing only the line style survives a save', () async {
    final doc = await openCopy('annotations.pdf');
    final ink = InkAnnotation(
      id: DoxaMarker.newId(),
      pageIndex: 0,
      width: 3,
      strokes: [
        InkStroke(const [PdfPoint(72, 120), PdfPoint(192, 120)]),
      ],
      byDoxa: true,
    );
    await engine.addAnnotations(doc, [ink]);
    final stored = await find<InkAnnotation>(doc, 0, ink.id);
    await engine.updateAnnotation(
      doc,
      stored.copyWith(lineStyle: InkLineStyle.dashed),
    );
    final dir = Directory.systemTemp.createTempSync('doxa-ink-update-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/updated.pdf';
    expect(await engine.save(doc, path), isA<Saved>());
    final reopened =
        ((await engine.open(FileSource(path))) as DocumentOpened).handle;
    addTearDown(() => engine.close(reopened));
    final read = await find<InkAnnotation>(reopened, 0, ink.id);
    expect(read.lineStyle, InkLineStyle.dashed);
    expect(read.strokes, stored.strokes);
  });

  test('FR-NOTE-006 symbols and a text stamp round-trip through add, save '
      'and reopen, with their own appearance', () async {
    final doc = await openCopy('annotations.pdf');
    final stamps = [
      for (final (i, symbol) in StampSymbol.values.indexed)
        StampAnnotation(
          id: DoxaMarker.newId(),
          pageIndex: 0,
          rect: PdfRect(72 + i * 80, 500, 132 + i * 80, 560),
          symbol: symbol,
          color: 0x00FF00,
          opacity: 0.7,
          byDoxa: true,
        ),
      StampAnnotation(
        id: DoxaMarker.newId(),
        pageIndex: 0,
        rect: const PdfRect(72, 400, 252, 470),
        text: 'Revisão',
        color: 0x0000FF,
        opacity: 0.8,
        byDoxa: true,
      ),
    ];
    await engine.addAnnotations(doc, stamps);
    final dir = Directory.systemTemp.createTempSync('doxa-stamps-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/stamps.pdf';
    expect(await engine.save(doc, path), isA<Saved>());
    final reopened =
        ((await engine.open(FileSource(path))) as DocumentOpened).handle;
    addTearDown(() => engine.close(reopened));

    final bytes = File(path).readAsBytesSync();
    final pdf = latin1.decode(bytes);
    final streams = _streams(bytes);
    String? hexText(String stream) {
      final match = RegExp(r'\[<([0-9A-Fa-f]+)>\]\s*TJ').firstMatch(stream);
      if (match == null) return null;
      final hex = match[1]!;
      return latin1.decode([
        for (var i = 0; i < hex.length; i += 2)
          int.parse(hex.substring(i, i + 2), radix: 16),
      ]);
    }

    for (final stamp in stamps) {
      final read = await find<StampAnnotation>(reopened, 0, stamp.id);
      expect(read.symbol, stamp.symbol, reason: stamp.id);
      expect(read.text, stamp.text, reason: stamp.id);
      expect(read.rect, stamp.rect, reason: stamp.id);
      expect(read.color, stamp.color, reason: stamp.id);
      expect(read.opacity, closeTo(stamp.opacity, 1 / 255), reason: stamp.id);
      final dictionary = _inkDictionary(pdf, stamp.id);
      expect(dictionary, isNotNull);
      expect(dictionary, contains('/Subtype/Stamp'));
      expect(dictionary, contains('/DoxaStamp'));
      expect(dictionary, isNot(contains('/Name')));
    }

    // Each symbol is an original vector path, not text.
    final symbolPaths = streams
        .where((stream) => stream.contains('0 1 0 RG'))
        .toList();
    expect(symbolPaths, isNotEmpty);
    for (final stream in symbolPaths) {
      expect(stream, isNot(contains('BT')));
      expect(stream, contains(' m'));
    }
    expect(symbolPaths.any((stream) => stream.contains(' S')), isTrue);

    // The text stamp holds a text object with its text, inside a frame.
    final textStreams = streams.where((stream) => hexText(stream) != null);
    expect(textStreams.map(hexText), contains('Revisão'));
    expect(
      streams.where(
        (stream) => stream.contains('0 0 1 RG') && stream.contains(' S'),
      ),
      isNotEmpty,
    );
  });

  test('FR-NOTE-006 invalid or foreign stamps read as OtherAnnotation and '
      'keep their keys', () async {
    final doc = await openCopy('annotations.pdf');
    StampAnnotation symbolStamp(double y) => StampAnnotation(
      id: DoxaMarker.newId(),
      pageIndex: 0,
      rect: PdfRect(72, y, 132, y + 60),
      symbol: StampSymbol.check,
      byDoxa: true,
    );
    final unknown = symbolStamp(120);
    final empty = StampAnnotation(
      id: DoxaMarker.newId(),
      pageIndex: 0,
      rect: const PdfRect(72, 240, 192, 300),
      text: 'Review',
      byDoxa: true,
    );
    final missing = symbolStamp(300);
    final foreign = symbolStamp(360);
    await engine.addAnnotations(doc, [unknown, empty, missing, foreign]);
    final dir = Directory.systemTemp.createTempSync('doxa-invalid-stamps-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/stamps.pdf';
    expect(await engine.save(doc, path), isA<Saved>());
    var pdf = latin1.decode(File(path).readAsBytesSync());
    void patch(StampAnnotation stamp, String Function(String) edit) {
      final dictionary = _inkDictionary(pdf, stamp.id)!;
      final changed = edit(dictionary);
      expect(changed, isNot(dictionary));
      // Keep the xref offsets valid.
      expect(changed.length, dictionary.length);
      pdf = pdf.replaceFirst(dictionary, changed);
    }

    patch(
      unknown,
      (dict) => dict.replaceFirst('(symbol:check)', '(symbol:other)'),
    );
    patch(empty, (dict) => dict.replaceFirst('(text:Review)', '(text:      )'));
    patch(missing, (dict) => dict.replaceFirst('/DoxaStamp', '/TestStamp'));
    patch(foreign, (dict) => dict.replaceFirst('/DoxaVersion', '/TestVersion'));
    final altered = ((await engine.open(
      MemorySource(latin1.encode(pdf)),
    )) as DocumentOpened).handle;
    addTearDown(() => engine.close(altered));
    for (final stamp in [unknown, empty, missing, foreign]) {
      final read = await find<OtherAnnotation>(altered, 0, stamp.id);
      expect(read.subtype, 'Stamp');
      expect(read.byDoxa, stamp != foreign);
    }

    // Another app's stamp keeps its keys when its note changes.
    final foreignRead = await find<OtherAnnotation>(altered, 0, foreign.id);
    await engine.updateAnnotation(
      altered,
      foreignRead.copyWith(contents: 'Reviewed'),
    );
    final preserved = '${dir.path}/preserved.pdf';
    expect(await engine.save(altered, preserved), isA<Saved>());
    final saved = latin1.decode(File(preserved).readAsBytesSync());
    final foreignDictionary = _inkDictionary(saved, foreign.id);
    expect(foreignDictionary, matches(r'/DoxaStamp\s*\(symbol:check\)'));
    expect(foreignDictionary, matches(r'/TestVersion\s*\(1\)'));
    expect(foreignDictionary, matches(r'/Contents\s*\(Reviewed\)'));
    expect(
      _inkDictionary(saved, unknown.id),
      matches(r'/DoxaStamp\s*\(symbol:other\)'),
    );
    expect(
      _inkDictionary(saved, missing.id),
      matches(r'/TestStamp\s*\(symbol:check\)'),
    );
  });

  test('FR-NOTE-006 recolouring a stamp keeps its kind and text', () async {
    final doc = await openCopy('annotations.pdf');
    final stamp = StampAnnotation(
      id: DoxaMarker.newId(),
      pageIndex: 0,
      rect: const PdfRect(100, 300, 260, 360),
      text: 'Revisão',
      color: 0x1971C2,
      opacity: 0.8,
      byDoxa: true,
    );
    await engine.addAnnotations(doc, [stamp]);
    final stored = await find<StampAnnotation>(doc, 0, stamp.id);
    final recoloured = await engine.updateAnnotation(
      doc,
      stored.copyWith(color: 0x2F9E44),
    );
    expect(recoloured, isA<StampAnnotation>());
    final read = await find<StampAnnotation>(doc, 0, stamp.id);
    expect(read.text, 'Revisão');
    expect(read.color, 0x2F9E44);

    final dir = Directory.systemTemp.createTempSync('doxa-stamp-colour-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/recoloured.pdf';
    expect(await engine.save(doc, path), isA<Saved>());
    final reopened =
        ((await engine.open(FileSource(path))) as DocumentOpened).handle;
    addTearDown(() => engine.close(reopened));
    final saved = await find<StampAnnotation>(reopened, 0, stamp.id);
    expect(saved.text, 'Revisão');
    expect(saved.color, 0x2F9E44);
    expect(saved.rect, stamp.rect);
  });

  test(
    'edits survive a save and reopen through the engine (FR-SAVE-002)',
    () async {
      final doc = await openCopy('annotations.pdf');
      final added = _markup(0);
      await engine.addAnnotations(doc, [added]);
      expect(await engine.signatureCount(doc), 0);
      final dir = Directory.systemTemp.createTempSync('doxa-engine-save-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/saved.pdf';
      expect(await engine.save(doc, path), isA<Saved>());

      final reopened =
          ((await engine.open(FileSource(path))) as DocumentOpened).handle;
      addTearDown(() => engine.close(reopened));
      expect(await find<TextMarkup>(reopened, 0, added.id), isNotNull);
    },
  );
}
