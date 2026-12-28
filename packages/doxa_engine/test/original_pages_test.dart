// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_engine/src/engine/document_saver.dart';
import 'package:doxa_engine/src/engine/pdfium_backend.dart';
import 'package:doxa_engine/src/engine/protocol.dart';
import 'package:pdfium_ffi/pdfium_ffi.dart';
import 'package:test/test.dart';

const _navigation = '../../test_corpus/navigation.pdf';
const _encrypted = '../../test_corpus/encrypted.pdf';

void main() {
  late PdfiumEngine engine;
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('doxa-remove-pages-');
    addTearDown(() => dir.deleteSync(recursive: true));
  });

  Future<DocumentOpened> open(String path, {String? password}) async =>
      await engine.open(FileSource(path), password: password) as DocumentOpened;

  Future<void> startEngine() async {
    engine = await PdfiumEngine.spawn();
    addTearDown(engine.dispose);
  }

  int pageOf(OutlineNode node) =>
      (node.target as GoToTarget).destination.pageIndex;

  Future<Iterable<PdfDestination>> internalLinks(
    DocumentHandle doc,
    int page,
  ) async => (await engine.pageLinks(doc, page))
      .map((link) => link.target)
      .whereType<GoToTarget>()
      .map((target) => target.destination);

  TextNote note(int page, String content) => TextNote.fromRect(
    id: DoxaMarker.newId(),
    pageIndex: page,
    rect: const PdfRect(72, 640, 92, 660),
    contents: content,
    byDoxa: true,
  );

  test(
    'FR-UTIL-002 saves non-adjacent removal and restores live state',
    () async {
      await startEngine();
      final source = File(_navigation).copySync('${dir.path}/source.pdf');
      final undo = '${dir.path}/undo.pdf';
      final opened = await open(source.path);
      final doc = opened.handle;
      final link = (await internalLinks(doc, 2)).single;
      expect(link.pageIndex, 5);
      final text = (await engine.pageText(doc, 2)).text;
      final removed = note(5, 'Unsaved on removed page');
      final kept = note(2, 'Unsaved on surviving page');
      await engine.addAnnotations(doc, [removed, kept]);
      await engine.setOutline(doc, const [
        OutlineEntry(source: [0], title: 'Reading notes'),
        OutlineEntry(
          source: [1],
          children: [
            OutlineEntry(source: [1, 0]),
          ],
        ),
        OutlineEntry(source: [2]),
        OutlineEntry(title: 'Last page', destination: PdfDestination(5)),
      ]);

      final info = await engine.removeOriginalPages(doc, [5, 0], undo);
      expect(info.pageLabels, ['ii', '1', '2', '3']);
      final movedText = await engine.pageText(doc, 1);
      expect(movedText.pageIndex, 1);
      expect(movedText.text, text);
      expect(
        (await engine.annotations(doc, 1)).whereType<TextNote>().single.id,
        kept.id,
      );
      expect(await internalLinks(doc, 1), isEmpty);
      expect(
        (await engine.pageLinks(
          doc,
          1,
        )).map((link) => link.target).whereType<UriTarget>(),
        hasLength(1),
      );
      final pending = await engine.outline(doc);
      expect(pending.map((node) => node.title), [
        'Reading notes',
        'Chapter 1',
        'Project site',
      ]);
      expect(pageOf(pending.first), 0);
      expect(pageOf(pending[1].children.single), 2);

      expect(
        await engine.save(doc, source.path),
        isA<Saved>().having((s) => s.outline, 'outline', OutlineSave.written),
      );
      final saved = await open(source.path);
      expect(saved.info.pageLabels, info.pageLabels);
      expect(pageOf((await engine.outline(saved.handle)).first), 0);
      expect(await internalLinks(saved.handle, 1), isEmpty);
      expect(
        (await engine.annotations(
          saved.handle,
          1,
        )).whereType<TextNote>().single.id,
        kept.id,
      );
      await engine.close(saved.handle);

      final restored = await engine.restoreOriginalPages(doc, undo);
      expect(restored.pageLabels, opened.info.pageLabels);
      expect((await engine.pageText(doc, 2)).text, text);
      expect((await internalLinks(doc, 2)).single, link);
      expect(
        (await engine.annotations(doc, 5)).whereType<TextNote>().single.id,
        removed.id,
      );
      final restoredOutline = await engine.outline(doc);
      expect(restoredOutline.last.title, 'Last page');
      expect(pageOf(restoredOutline.last), 5);
      expect(pageOf(restoredOutline[1].children.single), 3);

      // Outline sources now refer to what is written in the undo copy.
      await engine.setOutline(doc, const [
        OutlineEntry(source: [3], title: 'Now first'),
        OutlineEntry(source: [0]),
      ]);
      expect(
        await engine.save(doc, source.path),
        isA<Saved>().having((s) => s.outline, 'outline', OutlineSave.written),
      );
      final again = await open(source.path);
      expect(again.info.pageLabels, opened.info.pageLabels);
      expect((await engine.outline(again.handle)).map((node) => node.title), [
        'Now first',
        'Reading notes',
      ]);
      expect((await internalLinks(again.handle, 2)).single, link);
    },
  );

  test(
    'FR-UTIL-002 keeps surviving links across removal, undo and redo',
    () async {
      await startEngine();
      final doc = (await open(_navigation)).handle;
      final undo = '${dir.path}/undo.pdf';
      await engine.removeOriginalPages(doc, [1, 4], undo);
      expect((await internalLinks(doc, 1)).single.pageIndex, 3);
      await engine.restoreOriginalPages(doc, undo);
      expect((await internalLinks(doc, 2)).single.pageIndex, 5);
      await engine.removeOriginalPages(doc, [1, 4], undo);
      expect((await internalLinks(doc, 1)).single.pageIndex, 3);
      await engine.restoreOriginalPages(doc, undo);
      expect((await internalLinks(doc, 2)).single.pageIndex, 5);
    },
  );

  test(
    'FR-UTIL-002 restores the folded copy in a new engine after save',
    () async {
      final source = File(_navigation).copySync('${dir.path}/source.pdf');
      final undo = '${dir.path}/undo.pdf';
      const notePage = (width: 200.0, height: 140.0);
      final beforeCrash = await PdfiumEngine.spawn();
      late List<String?> labels;
      final annotation = note(1, 'On an unsaved note page');
      try {
        final opened =
            await beforeCrash.open(FileSource(source.path)) as DocumentOpened;
        final doc = opened.handle;
        final inserted = await beforeCrash.insertPages(doc, 1, [
          NotePage(
            width: notePage.width,
            height: notePage.height,
            style: NotePageStyle.ruled,
          ),
        ]);
        labels = inserted.pageLabels;
        await beforeCrash.addAnnotations(doc, [annotation]);
        await beforeCrash.setOutline(doc, const [
          OutlineEntry(
            source: [1],
            children: [
              OutlineEntry(source: [1, 0]),
            ],
          ),
          OutlineEntry(source: [0], title: 'Second'),
        ]);
        final reduced = await beforeCrash.removeOriginalPages(doc, [
          1,
          3,
        ], undo);
        expect(reduced.pageLabels, ['i', 'ii', '2', '3', 'A-1']);
        expect(await beforeCrash.save(doc, source.path), isA<Saved>());
      } finally {
        await beforeCrash.dispose();
      }

      await startEngine();
      final reopened = await open(source.path);
      final doc = reopened.handle;
      expect(reopened.info.pageCount, 5);
      final restored = await engine.restoreOriginalPages(doc, undo);
      File(undo).deleteSync();
      expect(restored.pageLabels, labels);
      expect(restored.pageSize(1), notePage);
      expect(
        (await engine.annotations(doc, 1)).whereType<TextNote>().single.id,
        annotation.id,
      );
      final outline = await engine.outline(doc);
      expect(outline.map((node) => node.title), ['Chapter 1', 'Second']);
      expect(pageOf(outline.first), 3);
      expect((await internalLinks(doc, 3)).single.pageIndex, 6);
      expect(await engine.save(doc, source.path), isA<Saved>());
      final persisted = await open(source.path);
      expect(persisted.info.pageLabels, labels);
      expect(
        (await engine.annotations(
          persisted.handle,
          1,
        )).whereType<TextNote>().single.id,
        annotation.id,
      );
    },
  );

  test(
    'FR-UTIL-002 refuses failed copy writes and deletion of every page',
    () async {
      await startEngine();
      final opened = await open(_navigation);
      final doc = opened.handle;
      await expectLater(
        engine.removeOriginalPages(doc, [0], '${dir.path}/missing/undo.pdf'),
        throwsA(isA<PdfEngineException>()),
      );
      final blocker = Directory('${dir.path}/undo.pdf')..createSync();
      await expectLater(
        engine.removeOriginalPages(doc, [0], blocker.path),
        throwsA(isA<PdfEngineException>()),
      );
      final unused = '${dir.path}/unused.pdf';
      await expectLater(
        engine.removeOriginalPages(
          doc,
          List.generate(opened.info.pageCount, (page) => page),
          unused,
        ),
        throwsA(
          isA<PdfEngineException>().having(
            (e) => e.kind,
            'kind',
            EngineErrorKind.invalidPage,
          ),
        ),
      );
      expect(dir.listSync().map((entry) => entry.path), [blocker.path]);
      expect(pageOf((await engine.outline(doc)).first), 0);
      expect((await internalLinks(doc, 2)).single.pageIndex, 5);
      expect(await engine.save(doc, unused), isA<Saved>());
      expect((await open(unused)).info.pageLabels, opened.info.pageLabels);
    },
  );

  test(
    'FR-UTIL-002 leaves both instances live if undo copy verification fails',
    () {
      final backend = PdfiumBackend(openPdfium());
      addTearDown(backend.dispose);
      const id = 1;
      expect(
        backend.open(id, const FileSource(_navigation), null),
        isA<DocumentOpened>(),
      );
      final edit = backend.editInstance(id);
      final render = backend.renderInstance(id);
      backend.saver.fault = (step) {
        if (step == SaveStep.verify) {
          throw const FileSystemException('Injected read failure');
        }
      };
      expect(
        () => backend.changePages(
          id,
          RemoveOriginalPagesEdit([0], '${dir.path}/undo.pdf'),
        ),
        throwsA(isA<PdfEngineException>()),
      );
      expect(backend.editInstance(id), edit);
      expect(backend.renderInstance(id), render);
      expect(dir.listSync(), isEmpty);

      backend.saver.fault = (step) => throw const FileSystemException(
        'Injected write failure',
        '',
        OSError('No space left on device', 28),
      );
      expect(
        () => backend.changePages(
          id,
          RemoveOriginalPagesEdit([0], '${dir.path}/undo.pdf'),
        ),
        throwsA(
          isA<PdfEngineException>().having(
            (e) => e.kind,
            'kind',
            EngineErrorKind.noSpace,
          ),
        ),
      );
    },
  );

  test('FR-UTIL-002 keeps an encrypted undo copy and restores with the open password', () async {
    await startEngine();
    final opened = await open(_encrypted, password: 'study');
    final doc = opened.handle;
    final original = (await engine.pageText(doc, 0)).text;
    await engine.insertPages(doc, 0, [
      NotePage(width: 140, height: 200, style: NotePageStyle.ruled),
    ]);
    final undo = '${dir.path}/undo.pdf';
    final reduced = await engine.removeOriginalPages(doc, [1], undo);
    expect(reduced.pageCount, 1);
    expect((await engine.pageText(doc, 0)).text, isNot(original));
    expect(await engine.open(FileSource(undo)), isA<PasswordRequired>());
    final restored = await engine.restoreOriginalPages(doc, undo);
    expect(restored.pageCount, 2);
    expect((await engine.pageText(doc, 1)).text, original);
    final path = '${dir.path}/saved.pdf';
    expect(await engine.save(doc, path), isA<Saved>());
    expect(await engine.open(FileSource(path)), isA<PasswordRequired>());
  });
}
