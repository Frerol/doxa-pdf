// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_engine/testing.dart';
import 'package:doxa_pdf/features/annotate/annotation_tools.dart';
import 'package:doxa_pdf/features/annotate/markup_input.dart';
import 'package:doxa_pdf/features/library/document_identity.dart';
import 'package:doxa_pdf/features/library/library_database.dart';
import 'package:doxa_pdf/features/library/library_repository.dart';
import 'package:doxa_pdf/features/reader/annotation_layer.dart';
import 'package:doxa_pdf/features/reader/annotation_session.dart';
import 'package:doxa_pdf/features/reader/reader_controller.dart';
import 'package:doxa_pdf/features/reader/reader_tabs.dart';
import 'package:doxa_pdf/features/reader/reader_view.dart';
import 'package:doxa_pdf/features/reader/search_session.dart';
import 'package:doxa_pdf/l10n/gen/app_localizations.dart';
import 'package:doxa_platform/doxa_platform.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

OcrWord _word(String text) =>
    (text: text, left: 1, top: 1, width: 25, height: 15, turns: 0);

/// The test can hold or fail a particular call, and stop settles it early.
final class _Recogniser implements OcrRecogniser {
  int calls = 0;
  int stops = 0;
  int? failAt;
  int? holdAt;
  OcrWord Function(String) word = _word;
  final held = Completer<void>();
  Completer<List<OcrWord>>? _result;

  @override
  Future<List<OcrWord>> recognise(
    Uint8List pixels,
    int width,
    int height,
  ) async {
    expect(pixels.length, width * height);
    final call = ++calls;
    if (call == failAt) throw StateError('Recognition failed');
    if (call == holdAt) {
      final result = _result = Completer<List<OcrWord>>();
      held.complete();
      return result.future;
    }
    return [word('word$call')];
  }

  void release() => _result!.complete([word('word$calls')]);

  @override
  void stop() {
    stops++;
    _result?.completeError(StateError('Stopped'));
    _result = null;
  }
}

final class _ReadOnly implements PdfSaves {
  @override
  Future<bool> canWrite(String uri) async => false;

  @override
  Future<String?> saveCopy(String tempPath, String displayName) async =>
      'content://copies/test';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// "Save a copy" stays open until the test closes it.
final class _HeldCopy implements PdfSaves {
  final opened = Completer<void>();
  final closed = Completer<String?>();

  @override
  Future<bool> canWrite(String uri) async => true;

  @override
  Future<String?> saveCopy(String tempPath, String displayName) {
    opened.complete();
    return closed.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

TextMarkup _markup() => TextMarkup(
  id: DoxaMarker.newId(),
  pageIndex: 0,
  kind: MarkupKind.highlight,
  quads: [PdfQuad.fromRect(const PdfRect(1, 1, 4, 4))],
  byDoxa: true,
);

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late LibraryDatabase db;
  late LibraryRepository library;
  late File file;
  late LibraryDocument row;
  late FakePdfEngine engine;
  late List<Set<int>> changes;
  late List<Object> errors;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('doxa-ocr-test-');
    db = LibraryDatabase(NativeDatabase.memory());
    library = LibraryRepository(
      db,
      pageCopiesDirectory: Directory('${directory.path}/undo'),
    );
    file = await File('${directory.path}/book.pdf').writeAsString('original');
    row = await library.recordOpen(
      identity: await documentIdentity(file.path),
      uri: file.uri.toString(),
      displayName: 'Book.pdf',
    );
    changes = [];
    errors = [];
  });

  tearDown(() async {
    await db.close();
    await directory.delete(recursive: true);
  });

  Future<AnnotationSession> open(
    PdfEngine pdf, {
    bool autosave = false,
    PdfSaves? saf,
    String? identity,
    void Function(DocumentOpened)? onOpened,
    void Function(Set<int>)? onTextChanged,
    Future<DocumentFileState?> Function()? fileState,
    void Function(ExternalChange)? onExternalChange,
  }) async {
    final opened = await pdf.open(FileSource(file.path)) as DocumentOpened;
    onOpened?.call(opened);
    final session = AnnotationSession(
      library: library,
      documentId: row.id,
      location: row.uri!,
      displayName: row.displayName,
      baseIdentity: identity ?? row.identity,
      path: file.path,
      engine: pdf,
      document: opened.handle,
      pageCount: opened.info.pageCount,
      annotations: DocumentAnnotations(pdf, opened.handle),
      reloadPage: (_) {},
      onError: errors.add,
      onOcrChanged: (pages) {
        changes.add(pages);
        onTextChanged?.call(pages);
      },
      fileState: fileState,
      onExternalChange: onExternalChange,
      autosave: autosave,
      startTimer: (_, _) => _IdleTimer(),
      saf: saf,
      cacheDirectory: () async => directory.path,
    );
    addTearDown(() async {
      await session.dispose();
      await pdf.close(opened.handle);
    });
    return session;
  }

  Future<AnnotationSession> fake({
    int pages = 1,
    bool autosave = false,
    PdfSaves? saf,
    int signatures = 0,
    Map<int, FakePage> contents = const {},
  }) async {
    engine = FakePdfEngine({
      file.path: FakeDocument(
        signatureCount: signatures,
        pages: List.generate(
          pages,
          (page) => contents[page] ?? const FakePage(width: 24, height: 24),
        ),
      ),
    });
    engine.writePageCopy = (path) async {
      await File(path).writeAsString('undo copy');
    };
    engine.saveFile = (_, path) async {
      await File(path).writeAsString('saved ${engine.saveLog.length}');
      return const Saved(0);
    };
    return open(engine, autosave: autosave, saf: saf);
  }

  test(
    'FR-UTIL-001 writes batches in order and skips pages with text',
    () async {
      final session = await fake(
        pages: 24,
        contents: {
          4: const FakePage(text: 'Visible text'),
          10: const FakePage(text: 'Invisible text', invisibleText: true),
        },
      );
      final job = session.startOcr(_Recogniser(), currentPage: 5);
      await job.completed;
      expect(job.state, OcrJobState.finished, reason: '${job.failure}');
      expect(job.pagesDone, 22);
      expect(job.pagesSkipped, 2);
      expect(job.pagesToDo, 0);
      expect(engine.ocrWriteLog.map((batch) => batch.$2.length), [20, 2]);
      expect(engine.ocrRenderLog.map((entry) => entry.$2), [
        5,
        for (var page = 0; page < 24; page++)
          if (![4, 5, 10].contains(page)) page,
      ]);
      expect(engine.saveLog, isEmpty);
      expect(session.hasUnsavedChanges, isTrue);
      expect(await library.journalFor(row.id), isNull);
      expect(await session.save(), isTrue);
    },
  );

  test('single page refuses text until replacement is authorised', () async {
    final session = await fake(
      contents: {0: const FakePage(text: 'Old text', invisibleText: true)},
    );
    expect(
      (await session.classifyOcrPage(0)).text,
      OcrTextKind.removableInvisible,
    );
    final skipped = session.startOcr(_Recogniser(), page: 0);
    await skipped.completed;
    expect(skipped.pagesSkipped, 1);
    final replaced = session.startOcr(
      _Recogniser(),
      page: 0,
      replaceInvisible: true,
    );
    await replaced.completed;
    expect(await session.hasOcr(), isTrue);
    expect((await engine.pageText(session.document, 0)).text, 'word1');
    await session.removeOcr();
    expect((await engine.pageText(session.document, 0)).text, isEmpty);
    expect(changes, [
      {0},
      {0},
    ]);
  });

  test(
    'closing during render stops the job before recognition or write',
    () async {
      final session = await fake();
      final rendering = Completer<void>();
      final release = Completer<void>();
      engine.beforeOcrRender = (_, token) async {
        token!.onCancel(release.complete);
        rendering.complete();
        await release.future;
      };
      final recogniser = _Recogniser();
      final job = session.startOcr(recogniser);
      await rendering.future;
      await session.dispose();
      expect(job.state, OcrJobState.cancelled);
      expect(recogniser.calls, 0);
      expect(engine.ocrWriteLog, isEmpty);
    },
  );

  test('cancel stops recognition and drops the unfinished batch', () async {
    final session = await fake(pages: 23);
    final recogniser = _Recogniser()..holdAt = 22;
    final job = session.startOcr(recogniser);
    await recogniser.held.future;
    job.cancel();
    await job.completed;
    expect(recogniser.stops, 1);
    expect(job.state, OcrJobState.cancelled);
    expect(engine.ocrWriteLog.single.$2.length, 20);
    expect((await engine.pageText(session.document, 20)).text, isEmpty);
  });

  test(
    'lifecycle pause retains words and retries the interrupted page',
    () async {
      final session = await fake(pages: 2);
      final recogniser = _Recogniser()..holdAt = 2;
      final job = session.startOcr(recogniser);
      await recogniser.held.future;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      expect(job.state, OcrJobState.paused);
      expect(recogniser.stops, 1);
      expect(job.pagesDone, 1);
      expect(engine.ocrWriteLog, isEmpty);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await job.completed;
      expect(recogniser.calls, 3);
      expect(engine.ocrWriteLog.single.$2.map((p) => p.words.single.text), [
        'word1',
        'word3',
      ]);
    },
  );

  for (final duringSave in [false, true]) {
    test(
      'cancel during ${duringSave ? 'save' : 'write'} keeps the batch whole',
      () async {
        final session = await fake(pages: 21, autosave: duringSave);
        final entered = Completer<void>();
        final release = Completer<void>();
        if (duringSave) {
          final save = engine.saveFile!;
          engine.saveFile = (document, path) async {
            entered.complete();
            await release.future;
            return save(document, path);
          };
        } else {
          engine.beforeOcrWrite = (_) async {
            entered.complete();
            await release.future;
          };
        }
        final job = session.startOcr(_Recogniser());
        await entered.future;
        job.cancel();
        release.complete();
        await job.completed;
        expect(job.state, OcrJobState.cancelled);
        expect(engine.ocrWriteLog.single.$2.length, 20);
        expect(session.hasUnsavedChanges, !duringSave);
      },
    );
  }

  test('autosave commits each batch, with no OCR journal', () async {
    final session = await fake(pages: 21, autosave: true);
    final job = session.startOcr(_Recogniser());
    await job.completed;
    expect(job.state, OcrJobState.finished, reason: '${job.failure}');
    expect(engine.saveLog, hasLength(2));
    expect(session.hasUnsavedChanges, isFalse);
    expect(await library.journalFor(row.id), isNull);
  });

  for (final signed in [false, true]) {
    test(
      '${signed ? 'signed' : 'read-only'} OCR stays dirty until a copy',
      () async {
        final session = await fake(
          autosave: true,
          saf: signed ? null : _ReadOnly(),
          signatures: signed ? 1 : 0,
        );
        final job = session.startOcr(_Recogniser());
        await job.completed;
        expect(job.state, OcrJobState.finished, reason: '${job.failure}');
        expect(session.hasUnsavedChanges, isTrue);
        expect(engine.saveLog, isEmpty);
        expect(
          session.refusal,
          signed ? SaveRefusal.signed : SaveRefusal.readOnly,
        );
        if (!signed) {
          expect(await session.saveCopy(), isNotNull);
          expect(session.hasUnsavedChanges, isFalse);
        }
      },
    );
  }

  test('a batch written while a copy is being saved does not fail the job, '
      'and stays unsaved', () async {
    final platform = _HeldCopy();
    final session = await fake(autosave: true, saf: platform);
    await session.loadOutline();
    final copy = session.saveCopy();
    await platform.opened.future;
    final job = session.startOcr(_Recogniser());
    await job.completed;
    expect(job.state, OcrJobState.finished, reason: '${job.failure}');
    platform.closed.complete('content://copies/test');
    await copy;
    // The copy was made before the text was recognised.
    expect(session.hasUnsavedChanges, isTrue);
  });

  test('a recogniser failure skips one page and continues', () async {
    final session = await fake(pages: 3);
    final job = session.startOcr(_Recogniser()..failAt = 2);
    await job.completed;
    expect(job.state, OcrJobState.finished);
    expect(job.pagesFailed, 1);
    expect(engine.ocrWriteLog.single.$2.map((page) => page.pageIndex), [0, 2]);
  });

  test('failed write leaves earlier batches and allows more edits', () async {
    final session = await fake(pages: 21);
    engine.beforeOcrWrite = (pages) async {
      if (pages.first.pageIndex >= 20) throw StateError('Write failed');
    };
    final job = session.startOcr(_Recogniser());
    await job.completed;
    expect(job.state, OcrJobState.failed);
    expect(engine.ocrWriteLog.single.$2.length, 20);
    await session.apply(AddAnnotations([_markup()]));
    expect(await session.save(), isTrue);
  });

  test('disk full stops further pages and allows a later save', () async {
    final session = await fake(pages: 41, autosave: true);
    final save = engine.saveFile!;
    engine.saveFile = (document, path) async => engine.saveLog.length == 2
        ? const SaveFailed(SaveFailure.noSpace)
        : save(document, path);
    final job = session.startOcr(_Recogniser());
    await job.completed;
    expect(job.state, OcrJobState.failed);
    expect(job.failure.toString(), contains('noSpace'));
    expect(engine.ocrRenderLog, hasLength(40));
    expect(session.hasUnsavedChanges, isTrue);
    expect(await session.save(), isTrue);
  });

  test(
    'insertion, removal and undo preserve the identity of buffered pages',
    () async {
      final session = await fake(pages: 4);
      final recogniser = _Recogniser()..holdAt = 3;
      final job = session.startOcr(recogniser);
      await recogniser.held.future;
      await session.insertNotePages(0, [
        NotePage(width: 24, height: 24, style: NotePageStyle.blank),
      ]);
      await session.removeOriginalPages({1});
      await session.undo();
      recogniser.release();
      await job.completed;
      expect(job.state, OcrJobState.finished, reason: '${job.failure}');
      final wordsByPage = {
        for (final page in engine.ocrWriteLog.single.$2)
          page.pageIndex: page.words.single.text,
      };
      expect(wordsByPage[1], isNot('word1'));
      expect(wordsByPage[2], 'word2');
      expect(wordsByPage[3], 'word3');
      expect(wordsByPage, hasLength(5));
    },
  );

  test('FR-UTIL-002 a page turned before its words are written is read '
      'again, and a written one is not', () async {
    final session = await fake(pages: 2);
    final recogniser = _Recogniser()..holdAt = 2;
    final job = session.startOcr(recogniser);
    await recogniser.held.future;
    // The first page waits for its batch, the second is being read.
    await session.rotatePages({0, 1});
    recogniser.release();
    await job.completed;
    expect(job.state, OcrJobState.finished, reason: '${job.failure}');
    final written = engine.ocrWriteLog.single.$2;
    expect(written.map((page) => page.pageIndex), unorderedEquals([0, 1]));
    expect(
      written.map((page) => page.words.single.text),
      unorderedEquals(['word3', 'word4']),
    );

    final single = session.startOcr(_Recogniser(), page: 0);
    await single.completed;
    expect(single.pagesSkipped, 1);
  });

  test(
    'OCR keeps undo and redo and stays dirty after undo to disk state',
    () async {
      final session = await fake();
      await session.apply(AddAnnotations([_markup()]));
      await session.undo();
      final job = session.startOcr(_Recogniser());
      await job.completed;
      expect(session.canRedo, isTrue);
      await session.redo();
      await session.undo();
      expect(session.hasUnsavedChanges, isTrue);
      expect(await session.hasOcr(), isTrue);
      expect(session.annotations.page(0), isEmpty);
    },
  );

  testWidgets('an inactive tab recognises text until the tab closes', (
    tester,
  ) async {
    const otherPath = 'other.pdf';
    const document = FakeDocument(pages: [FakePage()]);
    engine = FakePdfEngine({file.path: document, otherPath: document});
    final tabs = ReaderTabs()
      ..open(
        ReaderTab(
          key: 'first',
          title: row.displayName,
          source: FileSource(file.path),
          libraryId: row.id,
          journalLocation: row.uri,
          openedIdentity: row.identity,
        ),
      );
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: ReaderWorkspace(
          tabs: tabs,
          engine: Future.value(engine),
          library: library,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final reader = tester
        .widget<ReaderView>(find.byType(ReaderView))
        .controller;
    final session = reader.annotationSession!;
    final recogniser = _Recogniser()..holdAt = 1;
    final job = session.startOcr(recogniser);
    await recogniser.held.future;
    tabs.open(
      ReaderTab(
        key: 'other',
        title: 'Other',
        source: const FileSource(otherPath),
      ),
    );
    await tester.pumpAndSettle();
    expect(job.state, OcrJobState.running);
    expect(recogniser.stops, 0);
    tabs.close(0);
    await job.completed;
    await tester.pumpAndSettle();
    expect(job.state, OcrJobState.cancelled);
    expect(recogniser.stops, 1);
    expect(engine.ocrWriteLog, isEmpty);
    expect(engine.openDocumentCount, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    tabs.dispose();
  });

  test('jobs in different documents share a single recognition slot', () async {
    final first = await fake();
    final second = await open(engine);
    final recognise = _Recogniser()..holdAt = 1;
    final job = first.startOcr(recognise);
    await recognise.held.future;
    expect(() => second.startOcr(_Recogniser()), throwsStateError);
    recognise.release();
    await job.completed;
    await second.startOcr(_Recogniser()).completed;
    expect(await first.hasOcr(), isTrue);
    expect(await second.hasOcr(), isTrue);
  });

  test(
    'a changed file uses the session conflict handler and stops OCR',
    () async {
      await fake();
      var modified = 0;
      final conflicts = <ExternalChange>[];
      final session = await open(
        engine,
        fileState: () async => (size: 100, lastModified: modified),
        onExternalChange: conflicts.add,
      );
      await session.watchFile();
      final recognise = _Recogniser()..holdAt = 1;
      final job = session.startOcr(recognise);
      await recognise.held.future;
      modified++;
      recognise.release();
      await job.completed;
      expect(job.state, OcrJobState.failed);
      expect(conflicts, [ExternalChange.changed]);
      expect(engine.ocrWriteLog, isEmpty);
    },
  );

  test(
    'PDFium OCR is searchable, accepts markup and survives journal recovery',
    () async {
      final pdf = await PdfiumEngine.spawn();
      addTearDown(pdf.dispose);
      await File('../test_corpus/scanned-300.pdf').copy(file.path);
      late SearchSession search;
      final first = await open(
        pdf,
        identity: await documentIdentity(file.path),
        onOpened: (opened) {
          final reader = ReaderController(
            engine: pdf,
            document: opened.handle,
            info: opened.info,
          );
          search = SearchSession(reader);
          addTearDown(() {
            search.dispose();
            reader.dispose();
          });
        },
        onTextChanged: (pages) => search.textChanged(pages),
      );
      Future<void> waitForSearch(bool Function(SearchStatus) predicate) {
        final ready = Completer<void>();
        void update() {
          if (!predicate(search.status.value)) return;
          search.status.removeListener(update);
          ready.complete();
        }

        search.status.addListener(update);
        update();
        return ready.future;
      }

      search.start(const SearchQuery('word1'));
      await waitForSearch((status) => !status.searching);
      expect(search.hits, isEmpty);
      final recogniser = _Recogniser()
        ..word = (text) =>
            (text: text, left: 150, top: 120, width: 120, height: 40, turns: 0);
      expect((await first.classifyOcrPage(0)).text, OcrTextKind.none);
      final job = first.startOcr(recogniser, page: 0);
      await job.completed;
      expect(job.state, OcrJobState.finished, reason: '${job.failure}');
      await waitForSearch((status) => status.count == 1);
      final hit = search.hits.single;
      final text = await pdf.pageText(first.document, 0);
      final markup = markupOver(
        text,
        hit.charIndex,
        hit.charIndex + hit.charCount - 1,
        kind: MarkupKind.highlight,
        preset: const ToolPreset(colour: 0xFFFFFF00),
      );
      expect(markup?.text, 'word1');
      expect(await first.save(), isTrue);
      await first.apply(AddAnnotations([markup!]));
      expect(errors, isEmpty);
      expect(await pdf.annotations(first.document, 0), hasLength(1));
      final journal = (await library.journalFor(row.id))!;
      await first.dispose();
      await pdf.close(first.document);
      final recovered = await open(
        pdf,
        identity: await documentIdentity(file.path),
      );
      expect(await recovered.restore(journal), 0);
      expect(await recovered.hasOcr(), isTrue);
      expect(errors, isEmpty);
      expect(await pdf.annotations(recovered.document, 0), hasLength(1));
      await recovered.removeOcr();
      expect((await pdf.pageText(recovered.document, 0)).text, isEmpty);
      expect(await pdf.annotations(recovered.document, 0), hasLength(1));
    },
  );
}

final class _IdleTimer implements Timer {
  @override
  void cancel() {}

  @override
  bool get isActive => false;

  @override
  int get tick => 0;
}
