// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_engine/src/engine/pdf_objects.dart';
import 'package:test/test.dart';

void main() {
  late PdfiumEngine engine;
  late Directory dir;

  setUpAll(() async => engine = await PdfiumEngine.spawn());
  tearDownAll(() => engine.dispose());
  setUp(() {
    dir = Directory.systemTemp.createTempSync('doxa-note-pages-');
    addTearDown(() => dir.deleteSync(recursive: true));
  });

  Future<DocumentOpened> open(String path, {String? password}) async {
    final result = await engine.open(
      FileSource(path),
      password: password,
    ) as DocumentOpened;
    addTearDown(() => engine.close(result.handle));
    return result;
  }

  Future<DocumentOpened> corpus(String name, {String? password}) =>
      open('../../test_corpus/$name.pdf', password: password);

  final dotted = NotePage(width: 140, height: 200, style: NotePageStyle.dotted);
  final ruled = NotePage(width: 200, height: 140, style: NotePageStyle.ruled);

  test(
    'FR-NOTE-005 splices pages and keeps outline and link targets',
    () async {
      final opened = await corpus('navigation');
      final doc = opened.handle;
      final text = await engine.pageText(doc, 2);

      var info = await engine.insertPages(doc, 0, [dotted, ruled]);
      expect(info.pageLabels, ['a', 'b', 'i', 'ii', '1', '2', '3', 'A-1']);
      expect(info.metadata.title, opened.info.metadata.title);
      expect(info.pageSize(0), (width: 140, height: 200));
      expect(
        (await engine.pageDetails(doc, 0)).cropBox,
        const PdfRect(0, 0, 140, 200),
      );
      expect((await engine.pageDetails(doc, 0)).rotation, 0);
      expect((await engine.pageText(doc, 4)).text, text.text);
      expect((await engine.pageText(doc, 4)).pageIndex, 4);
      expect((await engine.pageText(doc, 2)).text, isNot(text.text));

      final outline = await engine.outline(doc);
      expect((outline[1].target as GoToTarget).destination.pageIndex, 4);
      final link = (await engine.pageLinks(
        doc,
        4,
      )).where((link) => link.target is GoToTarget).single;
      expect((link.target as GoToTarget).destination.pageIndex, 7);

      info = await engine.insertPages(doc, 5, [ruled]);
      expect(info.pageLabels[5], '1a');
      info = await engine.insertPages(doc, 6, [ruled, dotted]);
      expect(info.pageLabels.sublist(4, 8), ['1', '1a', '1b', '1c']);
      info = await engine.insertPages(doc, info.pageCount, [dotted]);
      expect(info.pageLabels.last, 'A-1a');

      await engine.deletePages(doc, info.pageCount - 1, 1);
      await engine.deletePages(doc, 5, 3);
      info = await engine.deletePages(doc, 0, 2);
      expect(info.pageLabels, opened.info.pageLabels);
      for (var i = 0; i < info.pageCount; i++) {
        expect(info.pageSize(i), opened.info.pageSize(i));
      }
      expect((await engine.pageText(doc, 2)).text, text.text);
      expect(
        () => engine.deletePages(doc, 0, info.pageCount),
        throwsA(
          isA<PdfEngineException>().having(
            (e) => e.kind,
            'kind',
            EngineErrorKind.invalidPage,
          ),
        ),
      );
    },
  );

  test('FR-NOTE-005 writes ranges and pending outline in one save', () async {
    final source = File('../../test_corpus/navigation.pdf')
        .copySync('${dir.path}/source.pdf');
    final opened = await open(source.path);
    final doc = opened.handle;
    await engine.setOutline(doc, const [
      OutlineEntry(source: [0]),
      OutlineEntry(source: [1]),
      OutlineEntry(title: 'New destination', destination: PdfDestination(5)),
    ]);
    await engine.insertPages(doc, 1, [dotted]);
    final info = await engine.insertPages(doc, 6, [ruled]);
    final copyPath = '${dir.path}/copy.pdf';
    expect(
      (await engine.save(doc, copyPath) as Saved).outline,
      OutlineSave.written,
    );
    final copy = await open(copyPath);
    expect(copy.info.pageLabels, info.pageLabels);
    final outline = await engine.outline(copy.handle);
    expect((outline[1].target as GoToTarget).destination.pageIndex, 3);
    expect((outline.last.target as GoToTarget).destination.pageIndex, 7);
    expect(
      (await engine.pageText(doc, 7)).text,
      (await engine.pageText(copy.handle, 7)).text,
    );

    await engine.deletePages(doc, 6, 1);
    await engine.deletePages(doc, 1, 1);
    expect(await engine.save(doc, source.path), isA<Saved>());
    expect((await open(source.path)).info.pageLabels, opened.info.pageLabels);
    expect(
      ((await engine.outline(doc)).last.target as GoToTarget)
          .destination
          .pageIndex,
      5,
    );
  });

  test(
    'FR-NOTE-005 draws patterns, prints unsaved pages and round-trips ink',
    () async {
      final opened = await corpus('two-column-article');
      final doc = opened.handle;
      final info = await engine.insertPages(doc, 0, [dotted, ruled]);
      expect(info.pageLabels, everyElement(isNull));
      for (final (index, note) in [dotted, ruled].indexed) {
        final bitmap = await engine.render(
          RenderRequest(
            document: doc,
            pageIndex: index,
            width: note.width.toInt() * 2,
            height: note.height.toInt() * 2,
            x: 0,
            y: 0,
            scale: 2,
            generation: 0,
            priority: RenderPriority.visiblePreview,
          ),
        ) as RenderedBitmap;
        expect(
          bitmap.pixels.indexed.any((p) => p.$1 % 4 != 3 && p.$2 < 245),
          isTrue,
        );
      }
      final ink = InkAnnotation(
        id: DoxaMarker.newId(),
        pageIndex: 0,
        width: 2,
        byDoxa: true,
        strokes: [
          InkStroke(const [PdfPoint(10, 10), PdfPoint(90, 90)]),
        ],
      );
      await engine.addAnnotations(doc, [ink]);
      final printPath = '${dir.path}/print.pdf';
      expect(
        await engine.writePrintCopy(doc, printPath, annotations: true),
        isA<Saved>(),
      );
      expect((await open(printPath)).info.pageCount, info.pageCount);
      final savePath = '${dir.path}/ink.pdf';
      expect(await engine.save(doc, savePath), isA<Saved>());
      final reopened = await open(savePath);
      final saved =
          (await engine.annotations(reopened.handle, 0)).single
              as InkAnnotation;
      expect(saved.id, ink.id);
      expect(saved.strokes.single.points, ink.strokes.single.points);
    },
  );

  test('FR-NOTE-005 discarded pages do not grow a saved file', () async {
    for (final name in ['navigation', 'two-column-article']) {
      final opened = await corpus(name);
      final doc = opened.handle;
      final clean = '${dir.path}/$name-baseline.pdf';
      final undone = '${dir.path}/$name-undone.pdf';
      expect(await engine.save(doc, clean), isA<Saved>());
      await engine.insertPages(doc, 1, [dotted]);
      await engine.deletePages(doc, 1, 1);
      expect(await engine.save(doc, undone), isA<Saved>());
      expect(
        File(undone).lengthSync(),
        lessThanOrEqualTo(File(clean).lengthSync()),
      );
    }
  });

  test('FR-NOTE-005 edits annotations on their shifted page', () async {
    final opened = await corpus('annotations');
    final doc = opened.handle;
    Future<TextMarkup> underline(DocumentHandle handle, int index) async =>
        (await engine.annotations(handle, index))
            .whereType<TextMarkup>()
            .singleWhere((a) => a.kind == MarkupKind.underline && !a.byDoxa);
    final before = await underline(doc, 0);
    expect(before.id, startsWith('page0-annot'));
    await engine.insertPages(doc, 0, [dotted]);
    final shifted = await underline(doc, 1);
    expect(shifted.id, before.id.replaceFirst('page0-', 'page1-'));
    expect(shifted.pageIndex, 1);
    final edited = await engine.updateAnnotation(
      doc,
      shifted.copyWith(contents: 'Shifted edit'),
    );
    final path = '${dir.path}/annotations.pdf';
    expect(await engine.save(doc, path), isA<Saved>());
    final reopened = await open(path);
    expect(await engine.annotations(reopened.handle, 0), isEmpty);
    final saved = await underline(reopened.handle, 1);
    expect(saved.contents, 'Shifted edit');
    expect(saved.id, edited.id);
  });

  test(
    'FR-NOTE-005 refuses encrypted labels before changing either instance',
    () async {
      final input = File('../../test_corpus/encrypted.pdf').readAsBytesSync();
      // The existing encrypted corpus file plus a numeric label range. No
      // strings or streams are added, so the fixture retains its encryption.
      final path = '${dir.path}/encrypted-labelled.pdf';
      File(
        path,
      ).writeAsBytesSync(_addLabelTree(input, '<< /Nums [0 << /S /R >>] >>'));
      final opened = await open(path, password: 'study');
      final doc = opened.handle;
      expect(opened.info.pageLabels, ['I']);
      final text = (await engine.pageText(doc, 0)).text;
      await expectLater(
        engine.insertPages(doc, 0, [ruled]),
        throwsA(
          isA<PdfEngineException>().having(
            (e) => e.kind,
            'kind',
            EngineErrorKind.unsupportedEdit,
          ),
        ),
      );
      expect((await engine.pageText(doc, 0)).text, text);
      final copy = '${dir.path}/unchanged.pdf';
      expect(await engine.save(doc, copy), isA<Saved>());
      expect((await open(copy, password: 'study')).info.pageLabels, ['I']);
    },
  );

  test(
    'FR-NOTE-005 handles number tree children and nondefault starts',
    () async {
      final input = File('../../test_corpus/navigation.pdf').readAsBytesSync();
      final path = '${dir.path}/label-tree.pdf';
      File(path).writeAsBytesSync(
        _addLabelTree(input, '''
      << /Kids [
        << /Limits [0 0] /Nums [0 << /S /r /St 3 >>] >>
        << /Limits [3 3] /Nums [3 << /P (App-) /S /D /St 7 >>] >>
      ] >>
    '''),
      );
      final opened = await open(path);
      expect(opened.info.pageLabels, [
        'iii',
        'iv',
        'v',
        'App-7',
        'App-8',
        'App-9',
      ]);
      await engine.insertPages(opened.handle, 1, [dotted]);
      final info = await engine.insertPages(opened.handle, 5, [ruled]);
      expect(info.pageLabels, [
        'iii',
        'iiia',
        'iv',
        'v',
        'App-7',
        'App-7a',
        'App-8',
        'App-9',
      ]);
      expect(await engine.save(opened.handle, path), isA<Saved>());
      final reopened = await open(path);
      expect(reopened.info.pageLabels, info.pageLabels);
      final next = await engine.insertPages(reopened.handle, 6, [dotted]);
      expect(next.pageLabels[6], 'App-7b');
    },
  );

  test(
    'FR-UTIL-002 refuses removal from an encrypted labelled document',
    () async {
      final opened = await corpus('encrypted', password: 'study');
      await engine.insertPages(opened.handle, 0, [ruled]);
      final unlabelled = '${dir.path}/unlabelled.pdf';
      expect(await engine.save(opened.handle, unlabelled), isA<Saved>());
      final labelled = File('${dir.path}/labelled.pdf')
        ..writeAsBytesSync(
          _addLabelTree(
            File(unlabelled).readAsBytesSync(),
            '<< /Nums [0 << /S /R >>] >>',
          ),
        );
      final document = await open(labelled.path, password: 'study');
      expect(document.info.pageLabels, ['I', 'II']);
      final undo = File('${dir.path}/undo.pdf');
      await expectLater(
        engine.removeOriginalPages(document.handle, [0], undo.path),
        throwsA(
          isA<PdfEngineException>().having(
            (e) => e.kind,
            'kind',
            EngineErrorKind.unsupportedEdit,
          ),
        ),
      );
      expect(undo.existsSync(), isFalse);
      final after = '${dir.path}/after.pdf';
      expect(await engine.save(document.handle, after), isA<Saved>());
      expect(
        (await open(after, password: 'study')).info.pageLabels,
        document.info.pageLabels,
      );
    },
  );

  test('FR-NOTE-005 preserves encryption on an unlabelled file', () async {
    final opened = await corpus('encrypted', password: 'study');
    final info = await engine.insertPages(opened.handle, 0, [ruled]);
    expect(info.pageLabels, everyElement(isNull));
    final path = '${dir.path}/encrypted.pdf';
    expect(await engine.save(opened.handle, path), isA<Saved>());
    expect(await engine.open(FileSource(path)), isA<PasswordRequired>());
    expect(
      (await open(path, password: 'study')).info.pageCount,
      info.pageCount,
    );
  });
}

/// Generates variations of the repository's synthetic classic-xref fixtures.
Uint8List _addLabelTree(Uint8List input, String tree) {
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
