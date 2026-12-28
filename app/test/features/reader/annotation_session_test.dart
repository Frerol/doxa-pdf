// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_engine/testing.dart';
import 'package:doxa_pdf/features/library/document_identity.dart';
import 'package:doxa_pdf/features/library/library_database.dart';
import 'package:doxa_pdf/features/library/library_repository.dart';
import 'package:doxa_pdf/features/library/original_backups.dart';
import 'package:doxa_pdf/features/reader/annotation_layer.dart';
import 'package:doxa_pdf/features/reader/annotation_session.dart';
import 'package:doxa_pdf/features/reader/reader_page.dart';
import 'package:doxa_pdf/features/settings/originals_page.dart';
import 'package:doxa_pdf/l10n/gen/app_localizations.dart';
import 'package:doxa_platform/doxa_platform.dart';
import 'package:drift/drift.dart'
    show DatabaseConnection, Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _source = FileSource('book.pdf');
const _before = 'before';

TextMarkup _highlight(String id) {
  return TextMarkup(
    id: id,
    pageIndex: 0,
    kind: MarkupKind.highlight,
    quads: [PdfQuad.fromRect(const PdfRect(10, 10, 20, 20))],
    byDoxa: true,
  );
}

FakePdfEngine _fake([
  List<Annotation> annotations = const [],
  int signatures = 0,
  List<OutlineNode> outline = const [],
]) => FakePdfEngine({
  _source.path: FakeDocument(
    pages: [FakePage(annotations: annotations)],
    signatureCount: signatures,
    outline: outline,
  ),
});

/// The system picker and the file's write access.
class _Saves implements PdfSaves {
  _Saves({required this.writable});

  final bool writable;
  String? copyUri = 'content://copies/book';

  /// Runs while the picker is open.
  Future<void> Function()? whilePicking;

  /// Runs while the file's write access is looked up after that.
  Future<void> Function()? whileChecking;

  @override
  Future<bool> canWrite(String uri) async {
    await whileChecking?.call();
    return writable;
  }

  @override
  Future<String?> saveCopy(String tempPath, String displayName) async {
    await whilePicking?.call();
    return copyUri;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ObservedEngine implements PdfEngine {
  @override
  Future<DocumentInfo> insertPages(
    DocumentHandle document,
    int index,
    List<NotePage> pages,
  ) {
    if (refusePages) {
      throw const PdfEngineException(
        EngineErrorKind.unsupportedEdit,
        'Encrypted page labels',
      );
    }
    return fake.insertPages(document, index, pages);
  }

  @override
  Future<DocumentInfo> deletePages(
    DocumentHandle document,
    int index,
    int count,
  ) => fake.deletePages(document, index, count);

  @override
  Future<void> addFont(String family, Uint8List bytes) =>
      fake.addFont(family, bytes);

  _ObservedEngine(this.fake);

  final FakePdfEngine fake;
  Future<void> Function()? beforeAdd;
  List<Annotation> Function(List<Annotation>)? normalize;
  Future<SaveResult> Function(String)? saveFile;
  bool encrypted = false;
  bool refusePages = false;
  bool signaturesRemoved = false;

  @override
  Future<List<OutlineNode>> outline(DocumentHandle document) =>
      fake.outline(document);

  @override
  Future<void> setOutline(
    DocumentHandle document,
    List<OutlineEntry>? entries,
  ) {
    if (encrypted && entries != null) {
      throw const PdfEngineException(
        EngineErrorKind.unsupportedEdit,
        'Encrypted',
      );
    }
    return fake.setOutline(document, entries);
  }

  @override
  Future<PageDetails> pageDetails(DocumentHandle document, int index) =>
      fake.pageDetails(document, index);

  @override
  Future<DocumentInfo> rotatePages(
    DocumentHandle document,
    Map<int, int> rotations,
  ) => fake.rotatePages(document, rotations);

  @override
  Future<DocumentInfo> removeOriginalPages(
    DocumentHandle document,
    Iterable<int> indexes,
    String copyPath,
  ) => fake.removeOriginalPages(document, indexes, copyPath);

  @override
  Future<DocumentInfo> restoreOriginalPages(
    DocumentHandle document,
    String copyPath,
  ) => fake.restoreOriginalPages(document, copyPath);

  @override
  Future<void> addAnnotations(
    DocumentHandle document,
    List<Annotation> annotations,
  ) async {
    await beforeAdd?.call();
    await fake.addAnnotations(
      document,
      normalize?.call(annotations) ?? annotations,
    );
  }

  @override
  Future<List<Annotation>> annotations(
    DocumentHandle document,
    int pageIndex,
  ) => fake.annotations(document, pageIndex);

  @override
  Future<void> deleteAnnotations(
    DocumentHandle document,
    int pageIndex,
    List<String> ids,
  ) => fake.deleteAnnotations(document, pageIndex, ids);

  @override
  Future<int> signatureCount(DocumentHandle document) async =>
      signaturesRemoved ? 0 : fake.signatureCount(document);

  @override
  Future<SaveResult> save(DocumentHandle document, String path) async {
    final result = await fake.save(document, path);
    return await saveFile?.call(path) ?? result;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<AnnotationSession> _session(
  LibraryRepository library,
  LibraryDocument row,
  _ObservedEngine engine, {
  required String path,
  bool autosave = false,
  String? identity,
  Timer Function(Duration, void Function()) startTimer = Timer.new,
  OriginalBackups? backups,
  bool backupOriginals = false,
  bool watchFile = false,
  void Function(ExternalChange)? onExternalChange,
  PdfSaves? saf,
  String? cache,
  bool Function(SaveRefusal)? onSaveRefused,
  void Function()? onOutlineRefused,
  void Function(DocumentInfo, int? Function(int), bool)? onPagesChanged,
  void Function(Object)? onError,
}) async {
  final opened = await engine.fake.open(_source) as DocumentOpened;
  final session = AnnotationSession(
    library: library,
    documentId: row.id,
    location: row.uri!,
    displayName: row.displayName,
    baseIdentity: identity ?? row.identity,
    path: path,
    engine: engine,
    document: opened.handle,
    pageCount: opened.info.pageCount,
    annotations: DocumentAnnotations(engine, opened.handle),
    reloadPage: (_) {},
    onError: onError ?? (_) {},
    autosave: autosave,
    startTimer: startTimer,
    backups: backups,
    backupOriginals: () => backupOriginals,
    fileState: watchFile
        ? () async {
            final file = File(path);
            if (!await file.exists()) return null;
            final stat = await file.stat();
            return (
              size: stat.size,
              lastModified: stat.modified.millisecondsSinceEpoch,
            );
          }
        : null,
    onExternalChange: onExternalChange,
    saf: saf,
    cacheDirectory: cache == null ? null : () async => cache,
    onSaveRefused: onSaveRefused,
    onOutlineRefused: onOutlineRefused,
    onPagesChanged: onPagesChanged,
  );
  if (watchFile) await session.watchFile();
  await session.preparePage(0);
  addTearDown(session.dispose);
  return session;
}

Future<LibraryDocument> _record(LibraryRepository library, String path) =>
    library.recordOpen(
      identity: _before,
      uri: File(path).absolute.uri.toString(),
      displayName: 'Book.pdf',
    );

class _Clock implements Timer {
  Duration _remaining = Duration.zero;
  void Function()? _callback;

  Timer start(Duration delay, void Function() callback) {
    _remaining = delay;
    _callback = callback;
    return this;
  }

  bool elapse(Duration elapsed) {
    if (_callback == null) return false;
    _remaining -= elapsed;
    if (_remaining > Duration.zero) return false;
    final callback = _callback!;
    _callback = null;
    callback();
    return true;
  }

  @override
  bool get isActive => _callback != null;

  @override
  int get tick => 0;

  @override
  void cancel() => _callback = null;
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late LibraryDatabase db;
  late LibraryRepository library;
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('doxa-journal-test-');
    db = LibraryDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    await db.select(db.documents).get();
    library = LibraryRepository(
      db,
      pageCopiesDirectory: Directory('${directory.path}/undo'),
    );
  });

  tearDown(() async {
    await db.close();
    await directory.delete(recursive: true);
  });

  const originalOutline = [
    OutlineNode(title: 'First', target: GoToTarget(PdfDestination(0, y: 30))),
    OutlineNode(title: 'Second'),
  ];

  group('FR-UTIL-002 original pages', () {
    TextMarkup mark(int page, String id, {bool byDoxa = true}) => TextMarkup(
      id: id,
      pageIndex: page,
      kind: MarkupKind.highlight,
      quads: [PdfQuad.fromRect(const PdfRect(10, 10, 20, 20))],
      byDoxa: byDoxa,
    );

    _ObservedEngine book({int signatures = 0}) {
      final fake =
          FakePdfEngine({
              _source.path: FakeDocument(
                pages: [
                  const FakePage(),
                  FakePage(annotations: [mark(1, 'foreign', byDoxa: false)]),
                  const FakePage(),
                  FakePage(annotations: [mark(3, 'unloaded')]),
                ],
                outline: const [
                  OutlineNode(
                    title: 'First',
                    target: GoToTarget(PdfDestination(0)),
                  ),
                  OutlineNode(
                    title: 'Middle',
                    target: GoToTarget(PdfDestination(1)),
                  ),
                  OutlineNode(
                    title: 'End',
                    target: GoToTarget(PdfDestination(3)),
                  ),
                ],
                signatureCount: signatures,
              ),
            })
            ..writePageCopy = (path) async {
              await File(path).writeAsString('undo');
            };
      return _ObservedEngine(fake)
        ..saveFile = (path) async {
          await File(path).writeAsString('saved');
          return const Saved(5, outline: OutlineSave.written);
        };
    }

    Future<List<String?>> bookmarks(LibraryDocument row) async => [
      for (final b in await library.watchBookmarks(row.id).first) b.name,
    ];

    Future<OriginalPageCommand> pageStep(LibraryDocument row) async {
      final journal = (await library.journalFor(row.id))!;
      expect(journal.format, 2);
      return (await library.journalCommands(journal))
          .expand(commandSteps)
          .whereType<OriginalPageCommand>()
          .last;
    }

    Future<List<int>> rotations(AnnotationSession session) async => [
      for (var page = 0; page < session.pageCount; page++)
        (await session.engine.pageDetails(session.document, page)).rotation,
    ];

    test('rotation is one step to undo each time, reports the new sizes and '
        'leaves annotations, bookmarks and outline alone', () async {
      final row = await _record(library, _source.path);
      final infos = <DocumentInfo>[];
      final session = await _session(
        library,
        row,
        book(),
        path: _source.path,
        onPagesChanged: (info, shift, removed) {
          infos.add(info);
          expect([for (var i = 0; i < 4; i++) shift(i)], [0, 1, 2, 3]);
          expect(removed, isFalse);
        },
      );
      await library.addBookmark(row.id, 1, name: 'turned');
      final own = mark(1, 'own');
      await session.apply(AddAnnotations([own]));
      await session.loadOutline();
      final outline = session.outline.value;

      await session.rotatePages({3, 1});
      await session.rotatePages({1});
      expect(await rotations(session), [0, 180, 0, 90]);
      expect(infos.last.pageSize(3).width, 792);
      expect(infos.last.pageSize(1).width, 612);
      expect(session.annotations.page(1)['own'], own);
      expect(session.outline.value, outline);
      expect(await bookmarks(row), ['turned']);
      expect(session.canUndoPages, isTrue);

      await session.undo();
      expect(await rotations(session), [0, 90, 0, 90]);
      await session.undo();
      expect(await rotations(session), [0, 0, 0, 0]);
      expect(session.canUndoPages, isFalse);
      await session.redo();
      expect(await rotations(session), [0, 90, 0, 90]);
      await expectLater(session.rotatePages({4}), throwsArgumentError);
      expect(await rotations(session), [0, 90, 0, 90]);
    });

    for (final removal in [false, true]) {
      test('recovery turns pages back to where they were and not twice'
          '${removal ? ', among removals' : ''}', () async {
        final row = await _record(library, _source.path);
        final engine = book();
        final first = await _session(library, row, engine, path: _source.path);
        await first.rotatePages({2, 3});
        if (removal) await first.removeOriginalPages({0});
        await first.rotatePages({2});
        final before = await rotations(first);
        await first.dispose();

        final again = await _session(library, row, engine, path: _source.path);
        // As when the save finished and the journal was not cleared.
        await engine.rotatePages(again.document, {2: 90, 3: 90});
        expect(await again.restore((await library.journalFor(row.id))!), 0);
        expect(await rotations(again), before);
        expect(again.hasUnsavedChanges, isTrue);
        await again.undo();
        expect(await rotations(again), [0, 0, 0, 0]);
      });
    }

    test('undo restores annotated pages, including an unloaded page, and '
        'older history still applies', () async {
      final row = await _record(library, _source.path);
      final engine = book();
      final session = await _session(library, row, engine, path: _source.path);
      final earlier = mark(1, 'earlier');
      await session.apply(AddAnnotations([earlier]));
      await library.addBookmark(row.id, 1, name: 'removed');
      await library.addBookmark(row.id, 2, name: 'kept');
      expect(session.annotations.isLoaded(3), isFalse);

      await session.removeOriginalPages({3, 1});
      expect(session.pageCount, 2);
      expect(await bookmarks(row), ['kept']);
      expect(session.outline.value!.map((item) => item.target?.page), [0, 1]);

      await session.undo();
      expect(session.pageCount, 4);
      expect(await bookmarks(row), ['removed', 'kept']);
      expect(session.annotations.page(1).keys, ['foreign', 'earlier']);
      await session.preparePage(3);
      expect(session.annotations.page(3).values, [mark(3, 'unloaded')]);
      await session.undo();
      expect(await engine.fake.annotations(session.document, 1), [
        mark(1, 'foreign', byDoxa: false),
      ]);
      await session.redo();
      await session.redo();
      expect(session.pageCount, 2);
      expect(await bookmarks(row), ['kept']);
    });

    test('after saving the removal, undo restores the exact outline and '
        'later outline edits use the copy source paths', () async {
      final path = '${directory.path}/book.pdf';
      final row = await _record(library, path);
      final engine = book();
      final session = await _session(library, row, engine, path: path);
      await session.loadOutline();
      final before = session.outline.value!.reversed.toList();
      await session.setOutline(before);
      await session.removeOriginalPages({3});
      final copy = library.pageCopy((await pageStep(row)).copyId);
      expect(await session.save(), isTrue);
      expect(copy.existsSync(), isTrue);
      expect(session.hasUnsavedChanges, isFalse);

      await session.undo();
      expect(session.hasUnsavedChanges, isTrue);
      expect(session.outline.value, before);
      final end = before.first;
      await session.setOutline([
        OutlineItem(id: end.id, title: 'Renamed', target: end.target),
        ...before.skip(1),
      ]);
      expect(engine.fake.setOutlineLog.last.$2!.first.source, [0]);
      expect(
        (await engine.fake.outline(session.document)).first.title,
        'Renamed',
      );
      expect(await session.save(), isTrue);
      await session.dispose();
      expect(copy.existsSync(), isFalse);
    });

    test('recovery regenerates an unsaved removal copy and undo restores '
        'its bookmark', () async {
      final row = await _record(library, _source.path);
      await library.addBookmark(row.id, 1, name: 'middle');
      final engine = book();
      final first = await _session(library, row, engine, path: _source.path);
      await first.removeOriginalPages({1});
      final copy = library.pageCopy((await pageStep(row)).copyId);
      await first.dispose();
      expect(copy.existsSync(), isTrue);
      await copy.delete();

      final reopened = await _session(library, row, engine, path: _source.path);
      expect(await reopened.restore((await library.journalFor(row.id))!), 0);
      expect(copy.existsSync(), isTrue);
      expect(await bookmarks(row), isEmpty);
      await reopened.undo();
      expect(reopened.pageCount, 4);
      expect(await bookmarks(row), ['middle']);
      expect(reopened.canUndo, isFalse);
    });

    test(
      'replay compares unsaved overlay values after a paired restoration',
      () async {
        final row = await _record(library, _source.path);
        final engine = book();
        final annotation = mark(2, 'edited');
        engine.normalize = (items) => [
          for (final item in items)
            AnnotationJson.decode({
              ...AnnotationJson.encode(item),
              'color': 0xABCDEF,
            }),
        ];
        final first = await _session(library, row, engine, path: _source.path);
        await first.apply(AddAnnotations([annotation]));
        await first.removeOriginalPages({2});
        await first.undo();
        await first.undo();
        final log = (await library.journalFor(row.id))!;
        final second = await _session(library, row, engine, path: _source.path);
        expect(await second.restore(log), 0);
        await second.preparePage(2);
        expect(second.annotations.page(2), isEmpty);
        expect(await engine.fake.annotations(second.document, 2), isEmpty);
      },
    );

    for (final missing in [false, true]) {
      test(
        'recovery of a saved removal then undone, copy missing = $missing',
        () async {
          final path = '${directory.path}/book.pdf';
          final row = await _record(library, path);
          final engine = book();
          final first = await _session(library, row, engine, path: path);
          await library.addBookmark(row.id, 3, name: 'end');
          await first.removeOriginalPages({3});
          expect(await first.save(), isTrue);
          await first.undo();
          final step = await pageStep(row);
          expect(step, isA<RestoreOriginalPages>());
          final copy = library.pageCopy(step.copyId);
          final log = (await library.journalFor(row.id))!;
          await first.dispose();
          if (missing) await copy.delete();
          engine.fake.documents[_source.path] = const FakeDocument(
            pages: [FakePage(), FakePage(), FakePage()],
          );
          final reopened = await _session(
            library,
            row,
            engine,
            path: path,
            identity: log.baseIdentity,
          );
          if (missing) {
            await expectLater(reopened.restore(log), throwsStateError);
            expect(
              (await library.journalCommands(log)).single,
              isA<RestoreOriginalPages>(),
            );
            expect(reopened.pageCount, 3);
          } else {
            expect(await reopened.restore(log), 0);
            expect(reopened.pageCount, 4);
            expect(await bookmarks(row), ['end']);
            await reopened.undo();
            expect(reopened.pageCount, 3);
            expect(await bookmarks(row), isEmpty);
          }
        },
      );
    }

    test(
      'a changed file skips page changes and edits depending on them',
      () async {
        final row = await _record(library, _source.path);
        final first = await _session(library, row, book(), path: _source.path);
        await first.apply(AddAnnotations([mark(0, 'prefix')]));
        await first.removeOriginalPages({1});
        await first.undo();
        await first.apply(AddAnnotations([mark(2, 'suffix')]));
        final log = (await library.journalFor(row.id))!;
        final reopened = await _session(
          library,
          row,
          book(),
          path: _source.path,
          identity: 'changed',
        );
        expect(await reopened.restore(log), 3);
        expect(reopened.pageCount, 4);
        expect(reopened.annotations.page(0).keys, ['prefix']);
        await reopened.preparePage(2);
        expect(reopened.annotations.page(2), isEmpty);
      },
    );

    test('a redo copy drops with history and launch cleans only orphans', () async {
      final path = '${directory.path}/book.pdf';
      final row = await _record(library, path);
      final session = await _session(library, row, book(), path: path);
      await session.removeOriginalPages({1});
      final copy = library.pageCopy((await pageStep(row)).copyId);
      await session.undo();
      expect(await session.save(), isTrue);
      final unrelated = File('${copy.parent.path}/unrelated.pdf')..createSync();
      final orphan = library.pageCopy(AnnotationId.generate())..createSync();
      await library.cleanPageCopies(atLaunch: true);
      expect(orphan.existsSync(), isFalse);
      expect(copy.existsSync(), isTrue);
      expect(unrelated.existsSync(), isTrue);
      await session.apply(AddAnnotations([mark(0, 'new edit')]));
      expect(session.canRedo, isFalse);
      expect(copy.existsSync(), isFalse);
      await session.dispose();
      final interrupted = File(
        '${copy.parent.path}/.${copy.uri.pathSegments.last}.doxa-save-123.tmp',
      )..createSync();
      await library.cleanPageCopies(atLaunch: true);
      expect(interrupted.existsSync(), isFalse);
    });

    test(
      'bad selections and a failed copy leave pages and bookmarks alone',
      () async {
        final row = await _record(library, _source.path);
        final engine = book();
        final session = await _session(
          library,
          row,
          engine,
          path: _source.path,
        );
        await library.addBookmark(row.id, 1, name: 'middle');
        for (final selection in <Set<int>>[
          {},
          {-1},
          {4},
          {0, 1, 2, 3},
        ]) {
          await expectLater(
            session.removeOriginalPages(selection),
            throwsArgumentError,
          );
        }
        engine.fake.writePageCopy = (_) async {
          throw const FileSystemException('Could not write undo copy');
        };
        await expectLater(
          session.removeOriginalPages({1}),
          throwsA(isA<FileSystemException>()),
        );
        expect(session.pageCount, 4);
        expect(session.canUndo, isFalse);
        expect(session.hasUnsavedChanges, isFalse);
        expect(await bookmarks(row), ['middle']);
        expect(await library.journalFor(row.id), isNull);
      },
    );

    test('a removal after a saved copy keeps the bookmarks of its own '
        'pages', () async {
      final row = await _record(library, _source.path);
      final session = await _session(
        library,
        row,
        book(),
        path: _source.path,
        cache: directory.path,
        saf: _Saves(writable: false),
      );
      await library.addBookmark(row.id, 1, name: 'middle');
      await library.addBookmark(row.id, 2, name: 'next');
      await session.removeOriginalPages({1});
      expect(await session.save(), isFalse);
      expect(await session.saveCopy(), isNotNull);
      // The library counts the pages of the original again.
      expect(await bookmarks(row), ['middle', 'next']);
      await session.removeOriginalPages({1});
      expect(await bookmarks(row), isEmpty);
      await session.undo();
      expect(await bookmarks(row), ['next']);
    });

    for (final signed in [false, true]) {
      test('save a copy settles page changes, signed = $signed', () async {
        final row = await _record(library, _source.path);
        final engine = book(signatures: signed ? 1 : 0);
        final session = await _session(
          library,
          row,
          engine,
          path: _source.path,
          cache: directory.path,
          saf: _Saves(writable: signed),
        );
        await library.addBookmark(row.id, 1, name: 'middle');
        await session.removeOriginalPages({1});
        final copy = library.pageCopy((await pageStep(row)).copyId);
        engine.signaturesRemoved = true;
        expect(await session.save(), isFalse);
        expect(
          session.refusal,
          signed ? SaveRefusal.signed : SaveRefusal.readOnly,
        );
        expect(await session.saveCopy(), isNotNull);
        expect(await bookmarks(row), ['middle']);
        expect(await library.journalFor(row.id), isNull);
        expect(copy.existsSync(), isTrue);
        await session.undo();
        expect(await bookmarks(row), ['middle']);
        expect(await pageStep(row), isA<RestoreOriginalPages>());
        await session.discard();
        expect(await bookmarks(row), ['middle']);
        await session.dispose();
        expect(copy.existsSync(), isFalse);
      });
    }
  });

  group('FR-NOTE-005 note pages', () {
    final note = NotePage(width: 300, height: 400, style: NotePageStyle.ruled);
    TextMarkup on(int page, String id) => TextMarkup(
      id: id,
      pageIndex: page,
      kind: MarkupKind.highlight,
      quads: [PdfQuad.fromRect(const PdfRect(10, 10, 20, 20))],
      byDoxa: true,
    );
    _ObservedEngine book({int pages = 2}) => _ObservedEngine(
      FakePdfEngine({
        _source.path: FakeDocument(
          pages: [for (var i = 0; i < pages; i++) const FakePage()],
          outline: const [
            OutlineNode(title: 'End', target: GoToTarget(PdfDestination(1))),
          ],
        ),
      }),
    );
    Future<List<int>> bookmarks(LibraryDocument row) async => [
      for (final b in await library.watchBookmarks(row.id).first) b.pageIndex,
    ];

    test('an inserted page moves everything after it, and undo puts it '
        'back', () async {
      final row = await _record(library, _source.path);
      await library.addBookmark(row.id, 1);
      final engine = book();
      final counts = <int>[];
      final session = await _session(
        library,
        row,
        engine,
        path: _source.path,
        onPagesChanged: (info, _, _) => counts.add(info.pageCount),
      );
      await session.loadOutline();
      final mark = on(1, DoxaMarker.newId());
      await session.apply(AddAnnotations([mark]));

      await session.insertNotePages(1, [note]);
      expect(session.pageCount, 3);
      expect(session.annotations.page(1), isEmpty);
      expect(session.annotations.page(2).keys, [mark.id]);
      expect(session.outline.value!.single.target!.page, 2);
      expect(await bookmarks(row), [2]);
      expect(
        (await engine.annotations(session.document, 2)).single.id,
        mark.id,
      );

      // The new page takes annotations, and edits on moved pages reach the
      // engine's page.
      final written = on(1, DoxaMarker.newId());
      await session.apply(AddAnnotations([written]));
      expect(await engine.annotations(session.document, 1), hasLength(1));

      await session.undo();
      await session.undo();
      expect(session.pageCount, 2);
      expect(session.annotations.page(1).keys, [mark.id]);
      expect(session.outline.value!.single.target!.page, 1);
      expect(await bookmarks(row), [1]);
      await session.undo();
      expect(await engine.annotations(session.document, 1), isEmpty);
      expect(session.hasUnsavedChanges, isFalse);
      expect(await library.journalFor(row.id), isNull);

      await session.redo();
      await session.redo();
      await session.redo();
      expect(counts, [3, 2, 3]);
      expect(session.annotations.page(1).keys, [written.id]);
      expect(session.annotations.page(2).keys, [mark.id]);
      expect(await bookmarks(row), [2]);
    });

    test('unsaved pages come back with what was written on and around '
        'them', () async {
      final row = await _record(library, _source.path);
      await library.addBookmark(row.id, 1);
      final before = await _session(library, row, book(), path: _source.path);
      final (early, written, late) = (
        on(1, DoxaMarker.newId()),
        on(1, DoxaMarker.newId()),
        on(2, DoxaMarker.newId()),
      );
      await before.apply(AddAnnotations([early]));
      await before.insertNotePages(1, [note]);
      await before.apply(AddAnnotations([written]));
      await before.apply(AddAnnotations([late]));

      final engine = book();
      final after = await _session(library, row, engine, path: _source.path);
      expect(await after.restore((await library.journalFor(row.id))!), 0);
      expect(after.pageCount, 3);
      expect(after.annotations.page(1).keys, [written.id]);
      expect(after.annotations.page(2).keys, [early.id, late.id]);
      expect(await engine.annotations(after.document, 1), hasLength(1));
      expect(await engine.annotations(after.document, 2), hasLength(2));
      expect(await bookmarks(row), [2]);

      // Restoring is one step, and leaves the file as it was.
      await after.undo();
      expect(after.pageCount, 2);
      expect(await engine.annotations(after.document, 1), isEmpty);
      expect(await bookmarks(row), [1]);
    });

    test('giving up unsaved pages puts the bookmarks back', () async {
      final row = await _record(library, _source.path);
      await library.addBookmark(row.id, 1);
      final session = await _session(library, row, book(), path: _source.path);
      await session.insertNotePages(0, [note]);
      expect(await bookmarks(row), [2]);
      await session.discard();
      expect(await bookmarks(row), [1]);
      // The reader still shows the pages until it closes.
      expect(session.libraryPage(2), 1);
      await session.discard();
      expect(session.libraryPage(2), 1);
      expect(await bookmarks(row), [1]);
    });

    test('a recovery that was undone and redone can be recovered '
        'again', () async {
      final row = await _record(library, _source.path);
      final first = await _session(library, row, book(), path: _source.path);
      await first.insertNotePages(1, [note]);
      final late = on(2, DoxaMarker.newId());
      await first.apply(AddAnnotations([late]));

      final second = await _session(library, row, book(), path: _source.path);
      expect(await second.restore((await library.journalFor(row.id))!), 0);
      await second.undo();
      await second.redo();

      final third = await _session(library, row, book(), path: _source.path);
      expect(await third.restore((await library.journalFor(row.id))!), 0);
      expect(third.pageCount, 3);
      expect(third.annotations.page(2).keys, [late.id]);
    });

    test('a bookmark on a note page comes back with the page', () async {
      final row = await _record(library, _source.path);
      final session = await _session(library, row, book(), path: _source.path);
      await session.insertNotePages(1, [note]);
      await library.addBookmark(row.id, 1, name: 'Sketch');
      await session.undo();
      expect(await bookmarks(row), isEmpty);
      await session.redo();
      expect(
        (await library.watchBookmarks(row.id).first).single.name,
        'Sketch',
      );
    });

    test('bookmarks of a read-only PDF go by its own pages once a copy has '
        'the new ones', () async {
      final row = await _record(library, _source.path);
      await library.addBookmark(row.id, 1);
      final saves = _Saves(writable: false);
      final session = await _session(
        library,
        row,
        book(),
        path: _source.path,
        saf: saves,
        cache: directory.path,
      );
      await session.insertNotePages(1, [note]);
      expect(await session.saveCopy(), isNotNull);
      expect(session.hasUnsavedChanges, isFalse);
      expect(await bookmarks(row), [1]);

      // An edit after the copy, undone: back at the copy.
      await session.apply(AddAnnotations([on(0, DoxaMarker.newId())]));
      expect(await bookmarks(row), [2]);
      await session.undo();
      expect(await library.journalFor(row.id), isNull);
      expect(await bookmarks(row), [1]);
      expect(session.libraryPage(2), 1);

      // A page added while the copy is being settled is not in it.
      await session.apply(AddAnnotations([on(0, DoxaMarker.newId())]));
      saves.whileChecking = () async {
        saves.whileChecking = null;
        await session.insertNotePages(0, [note]);
      };
      expect(await session.saveCopy(), isNotNull);
      expect(session.hasUnsavedChanges, isTrue);
      expect(await library.journalFor(row.id), isNotNull);
    });

    test('a page the engine refuses changes nothing', () async {
      final row = await _record(library, _source.path);
      final engine = _ObservedEngine(
        FakePdfEngine({
          _source.path: const FakeDocument(pages: [FakePage()]),
        }),
      )..refusePages = true;
      final session = await _session(library, row, engine, path: _source.path);
      await expectLater(
        session.insertNotePages(1, [note]),
        throwsA(isA<PdfEngineException>()),
      );
      expect(session.pageCount, 1);
      expect(session.canUndo, isFalse);
      expect(session.changingPages.value, isFalse);
      expect(await library.journalFor(row.id), isNull);
      // Editing goes on.
      await session.apply(AddAnnotations([_highlight(DoxaMarker.newId())]));
      expect(session.canUndo, isTrue);
    });
  });

  test(
    'FR-BOOK-003 undo and redo sync the outline and settle at the file',
    () async {
      final row = await _record(library, _source.path);
      final engine = _ObservedEngine(_fake([], 0, originalOutline));
      final session = await _session(library, row, engine, path: _source.path);
      expect(session.outline.value, isNull);
      await session.loadOutline();
      final original = session.outline.value!;
      final after = original.reversed.toList();
      await session.setOutline(after);
      expect(session.outline.value, after);
      await session.undo();
      expect(session.outline.value, original);
      expect(engine.fake.setOutlineLog.last.$2, isNull);
      expect(session.hasUnsavedChanges, isFalse);
      expect(await library.journalFor(row.id), isNull);
      await session.redo();
      expect(session.outline.value, after);
      expect(engine.fake.setOutlineLog.last.$2!.first.source, [1]);
      await session.setOutline(original);
      expect(engine.fake.setOutlineLog.last.$2, isNull);
      expect(session.hasUnsavedChanges, isFalse);
      expect(await library.journalFor(row.id), isNull);
    },
  );

  for (final copy in [false, true]) {
    test(
      'FR-BOOK-003 uses the new source paths after saving ${copy ? 'a copy' : 'in place'}',
      () async {
        final path = '${directory.path}/book.pdf';
        final row = await _record(library, path);
        final engine = _ObservedEngine(_fake([], 0, originalOutline))
          ..saveFile = (path) async {
            await File(path).writeAsString('saved');
            return const Saved(5, outline: OutlineSave.written);
          };
        final session = await _session(
          library,
          row,
          engine,
          path: path,
          saf: copy ? _Saves(writable: false) : null,
          cache: directory.path,
        );
        await session.loadOutline();
        final original = session.outline.value!;
        await session.setOutline([original.last]);
        if (copy) {
          expect(await session.saveCopy(), isNotNull);
        } else {
          expect(await session.save(), isTrue);
        }
        expect(session.outline.value, [original.last]);
        await session.undo();
        final entries = engine.fake.setOutlineLog.last.$2!;
        expect(entries.first.source, isNull);
        expect(entries.first.title, 'First');
        expect(entries.first.destination, const PdfDestination(0, y: 30));
        expect(entries.last.source, [0]);

        final journal = (await library.journalFor(row.id))!;
        final commands = await library.journalCommands(journal);
        final last = commands.last as SetOutline;
        expect(last.before.single.id, copy ? '1' : '0');
        expect(
          last.after.first.id,
          copy ? '0' : isNot(matches(RegExp(r'^\d+$'))),
        );
      },
    );
  }

  test('FR-BOOK-003 restores the outline journal across a save and skips it on a changed file', () async {
    final path = '${directory.path}/book.pdf';
    final row = await _record(library, path);
    final engine = _ObservedEngine(_fake([], 0, originalOutline))
      ..saveFile = (path) async {
        await File(path).writeAsString('saved');
        return const Saved(5, outline: OutlineSave.written);
      };
    final before = await _session(library, row, engine, path: path);
    await before.loadOutline();
    final loaded = before.outline.value!;
    final moved = loaded.reversed.toList();
    await before.setOutline(moved);
    expect(await before.save(), isTrue);
    await before.setOutline([moved.first]);
    final annotation = _highlight(DoxaMarker.newId());
    await before.apply(AddAnnotations([annotation]));
    final last = OutlineItem(id: OutlineItem.newId(), title: 'New', open: true);
    await before.setOutline([moved.first, last]);
    final journal = (await library.journalFor(row.id))!;
    final after = await _session(
      library,
      row,
      _ObservedEngine(_fake([], 0, originalOutline.reversed.toList())),
      path: path,
      identity: before.baseIdentity,
    );
    expect(await after.restore(journal), 0);
    expect(after.outline.value!.map((item) => item.title), ['Second', 'New']);
    expect(after.annotations.page(0).values, [annotation]);
    final changed = await _session(
      library,
      row,
      _ObservedEngine(_fake([], 0, originalOutline)),
      path: path,
      identity: 'external edit',
    );
    expect(await changed.restore((await library.journalFor(row.id))!), 2);
    expect(changed.outline.value!.map((item) => item.title), [
      'First',
      'Second',
    ]);
    expect(changed.annotations.page(0).values, [annotation]);
  });

  test(
    'FR-BOOK-003 refusal restores the saved outline and disables its edits',
    () async {
      final path = '${directory.path}/book.pdf';
      final row = await _record(library, path);
      final engine = _ObservedEngine(_fake([], 0, originalOutline))
        ..saveFile = (path) async {
          await File(path).writeAsString('saved');
          return const Saved(5, outline: OutlineSave.refused);
        };
      var refused = 0;
      final session = await _session(
        library,
        row,
        engine,
        path: path,
        onOutlineRefused: () => refused++,
      );
      await session.loadOutline();
      final original = session.outline.value!;
      await session.setOutline([]);
      expect(await session.save(), isTrue);
      expect(session.outline.value, original);
      expect(refused, 1);
      await expectLater(session.setOutline([]), throwsStateError);
      await session.undo();
      await session.redo();
      expect(session.outline.value, original);
      expect(session.hasUnsavedChanges, isFalse);
      final annotation = _highlight(DoxaMarker.newId());
      await session.apply(AddAnnotations([annotation]));
      expect(await session.save(), isTrue);
      expect(session.annotations.page(0).values, [annotation]);
      expect(refused, 1);
    },
  );

  test(
    'FR-BOOK-003 encrypted outline edits are rejected before recording',
    () async {
      final row = await _record(library, _source.path);
      final engine = _ObservedEngine(_fake([], 0, originalOutline))
        ..encrypted = true;
      final session = await _session(library, row, engine, path: _source.path);
      await expectLater(session.setOutline([]), throwsStateError);
      expect(session.outline.value!.map((item) => item.title), [
        'First',
        'Second',
      ]);
      expect(session.canUndo, isFalse);
      expect(await library.journalFor(row.id), isNull);
    },
  );

  test(
    'FR-SAVE-003 commits the journal before the engine receives the edit',
    () async {
      final row = await _record(library, _source.path);
      final engine = _ObservedEngine(_fake());
      final session = await _session(library, row, engine, path: _source.path);
      final annotation = _highlight(DoxaMarker.newId());
      var called = false;
      engine.beforeAdd = () async {
        called = true;
        final journal = (await library.journalFor(row.id))!;
        expect(
          (await library.journalCommands(journal)).single,
          isA<AddAnnotations>(),
        );
        expect(session.annotations.page(0)[annotation.id], annotation);
      };
      await session.apply(AddAnnotations([annotation]));
      expect(called, isTrue);
    },
  );

  test(
    'FR-SAVE-003 restores a durable log after restart as one undo step',
    () async {
      final disk = LibraryDatabase.inDirectory(directory.path);
      final original = LibraryRepository(disk);
      final row = await _record(original, _source.path);
      final before = await _session(
        original,
        row,
        _ObservedEngine(_fake()),
        path: _source.path,
      );
      final first = _highlight(DoxaMarker.newId());
      final second = _highlight(DoxaMarker.newId());
      await before.apply(AddAnnotations([first]));
      await before.apply(AddAnnotations([second]));
      await disk.close();

      final reopened = LibraryDatabase.inDirectory(directory.path);
      addTearDown(reopened.close);
      final recovered = LibraryRepository(reopened);
      expect(
        (await recovered.watchRecents().first).single.hasUnsavedChanges,
        isTrue,
      );
      final after = await _session(
        recovered,
        row,
        _ObservedEngine(_fake()),
        path: _source.path,
      );
      expect(await after.restore((await recovered.journalFor(row.id))!), 0);
      expect(await after.engine.annotations(after.document, 0), [
        first,
        second,
      ]);
      await after.undo();
      expect(await after.engine.annotations(after.document, 0), isEmpty);
      expect(after.canUndo, isFalse);
      // Back at the file's state: nothing is left to recover (#279).
      expect(await recovered.journalFor(row.id), isNull);
      await after.redo();
      expect(await after.engine.annotations(after.document, 0), [
        first,
        second,
      ]);
      // The log still replays onto the file as it is on disk.
      final journal = (await recovered.journalFor(row.id))!;
      final replay = AnnotationStore();
      for (final command in await recovered.journalCommands(journal)) {
        replay.apply(command);
      }
      expect(replay.page(0).values, [first, second]);
    },
  );

  test('FR-SAVE-003 a changed file skips entries that no longer fit', () async {
    final row = await _record(library, _source.path);
    final before = await _session(
      library,
      row,
      _ObservedEngine(_fake()),
      path: _source.path,
    );
    final duplicate = _highlight(DoxaMarker.newId());
    final remaining = _highlight(DoxaMarker.newId());
    await before.apply(AddAnnotations([duplicate]));
    await before.apply(AddAnnotations([remaining]));
    final after = await _session(
      library,
      row,
      _ObservedEngine(_fake([duplicate])),
      path: _source.path,
      identity: 'changed',
    );
    expect(await after.restore((await library.journalFor(row.id))!), 1);
    expect(await after.engine.annotations(after.document, 0), [
      duplicate,
      remaining,
    ]);
    await after.undo();
    expect(await after.engine.annotations(after.document, 0), [duplicate]);
  });

  test('FR-ANNO-008 the session refuses edits of a locked annotation, but '
      'unlocks it', () async {
    final row = await _record(library, _source.path);
    final session = await _session(
      library,
      row,
      _ObservedEngine(_fake()),
      path: _source.path,
    );
    final markup = _highlight(DoxaMarker.newId());
    final locked = markup.copyWith(flags: markup.flags | Annotation.lockedFlag);
    await session.apply(AddAnnotations([markup]));
    await session.apply(UpdateAnnotation(before: markup, after: locked));
    await expectLater(
      session.apply(DeleteAnnotations([locked])),
      throwsStateError,
    );
    expect(session.annotations.page(0)[markup.id], locked);
    await session.apply(UpdateAnnotation(before: locked, after: markup));
    await session.apply(DeleteAnnotations([markup]));
    expect(session.annotations.page(0), isEmpty);
  });

  test('FR-FILE-008 a file changed outside Doxa is not saved over without '
      'asking; Doxa\'s own saves are not changes', () async {
    final path = '${directory.path}/book.pdf';
    await File(path).writeAsString('opened');
    final row = await _record(library, path);
    final engine = _ObservedEngine(_fake());
    var saves = 0;
    engine.saveFile = (path) async {
      await File(path).writeAsString('doxa save ${++saves}');
      return const Saved(11);
    };
    final told = <ExternalChange>[];
    final session = await _session(
      library,
      row,
      engine,
      path: path,
      watchFile: true,
      onExternalChange: told.add,
    );
    // Doxa's own saves, one after another, are not outside changes.
    for (var i = 0; i < 2; i++) {
      await session.apply(AddAnnotations([_highlight(DoxaMarker.newId())]));
      expect(await session.save(), isTrue);
    }
    expect(told, isEmpty);

    // Another app writes the file (another size, so the change shows on any
    // file system clock).
    await File(path).writeAsString('changed by another app');
    await session.apply(AddAnnotations([_highlight(DoxaMarker.newId())]));
    expect(await session.save(), isFalse);
    expect(told, [ExternalChange.changed]);
    expect(await File(path).readAsString(), 'changed by another app');
    expect(await library.journalFor(row.id), isNotNull);
    expect(await session.checkFile(), ExternalChange.changed);

    // The user chose to overwrite.
    expect(await session.overwrite(), isTrue);
    expect(await File(path).readAsString(), 'doxa save 3');
    expect(await session.checkFile(), isNull);
  });

  test('FR-FILE-008 a file removed outside Doxa makes the document read-only, '
      'with the changes kept', () async {
    final path = '${directory.path}/book.pdf';
    await File(path).writeAsString('opened');
    final row = await _record(library, path);
    final engine = _ObservedEngine(_fake());
    engine.saveFile = (path) async {
      await File(path).writeAsString('doxa save');
      return const Saved(9);
    };
    final told = <ExternalChange>[];
    final session = await _session(
      library,
      row,
      engine,
      path: path,
      watchFile: true,
      onExternalChange: told.add,
    );
    await File(path).delete();
    await session.apply(AddAnnotations([_highlight(DoxaMarker.newId())]));
    expect(await session.save(), isFalse);
    expect(told, [ExternalChange.removed]);
    expect(session.readOnly, isTrue);
    expect(File(path).existsSync(), isFalse);
    expect(await library.journalFor(row.id), isNotNull);
  });

  test('FR-SAVE-006 the original is kept once, before the first save, '
      'only when the setting is on', () async {
    final path = '${directory.path}/book.pdf';
    await File(path).writeAsString('original bytes');
    final row = await _record(library, path);
    final engine = _ObservedEngine(_fake());
    var saves = 0;
    engine.saveFile = (path) async {
      await File(path).writeAsString('saved bytes ${++saves}');
      return const Saved(13);
    };
    final backups = OriginalBackups(() async => '${directory.path}/originals');
    final session = await _session(
      library,
      row,
      engine,
      path: path,
      backups: backups,
      backupOriginals: true,
    );
    await session.apply(AddAnnotations([_highlight(DoxaMarker.newId())]));
    expect(await session.save(), isTrue);
    await session.apply(AddAnnotations([_highlight(DoxaMarker.newId())]));
    expect(await session.save(), isTrue);
    expect(await File(path).readAsString(), 'saved bytes 2');
    final kept = (await backups.backupOf(row.id))!;
    expect(await File(kept.path).readAsString(), 'original bytes');

    // With the setting off, nothing is kept.
    final other = '${directory.path}/other.pdf';
    await File(other).writeAsString('other original');
    final otherRow = await library.recordOpen(
      identity: 'other',
      uri: File(other).absolute.uri.toString(),
      displayName: 'Other.pdf',
    );
    final off = await _session(
      library,
      otherRow,
      engine,
      path: other,
      backups: backups,
    );
    await off.apply(AddAnnotations([_highlight(DoxaMarker.newId())]));
    expect(await off.save(), isTrue);
    expect(await backups.backupOf(otherRow.id), isNull);
  });

  test(
    'FR-SAVE-006 restoring puts the original back, unless it is open',
    () async {
      final path = '${directory.path}/book.pdf';
      await File(path).writeAsString('edited bytes');
      final row = await _record(library, path);
      final backups = OriginalBackups(
        () async => '${directory.path}/originals',
      );
      final source = '${directory.path}/source.pdf';
      await File(source).writeAsString('original bytes');
      await backups.keep(row.id, source);
      final kept = (await backups.backupOf(row.id))!;

      await library.saveOpenTabs([row.id], active: 0);
      expect(await restoreOriginal(kept, library), RestoreRefusal.open);
      expect(await File(path).readAsString(), 'edited bytes');

      await library.saveOpenTabs([], active: 0);
      await library.appendJournal(
        JournalSessionsCompanion.insert(
          documentId: Value(row.id),
          baseIdentity: 'edited',
          location: journalLocationOf(row.uri!),
          displayName: row.displayName,
          startedAt: DateTime(2026, 11, 30),
        ),
        AddAnnotations([_highlight(DoxaMarker.newId())]),
      );
      expect(await restoreOriginal(kept, library), isNull);
      expect(await File(path).readAsString(), 'original bytes');
      final restored = (await library.documentById(row.id))!;
      expect(restored.identity, documentIdentitySync(source));
      // Changes logged for the replaced version no longer apply.
      expect(await library.journalFor(row.id), isNull);
    },
  );

  test(
    'FR-SAVE-003 verified save publishes identity and journal removal together',
    () async {
      final path = '${directory.path}/book.pdf';
      final row = await _record(library, path);
      final engine = _ObservedEngine(_fake());
      engine.saveFile = (path) async {
        await File(path).writeAsString('saved bytes');
        return const Saved(11);
      };
      final session = await _session(library, row, engine, path: path);
      await session.apply(AddAnnotations([_highlight(DoxaMarker.newId())]));
      final observed = library.watchRecents().take(2).toList();
      expect(
        (await library.watchRecents().first).single.hasUnsavedChanges,
        isTrue,
      );
      expect(await session.save(), isTrue);
      final [dirty, clean] = await observed;
      expect(dirty.single.identity, _before);
      expect(dirty.single.hasUnsavedChanges, isTrue);
      expect(clean.single.identity, documentIdentitySync(path));
      expect(clean.single.hasUnsavedChanges, isFalse);
      expect(await library.journalFor(row.id), isNull);
      expect(session.hasUnsavedChanges, isFalse);
    },
  );

  test(
    'FR-SAVE-003 undo after a save replays against the saved representation',
    () async {
      final path = '${directory.path}/book.pdf';
      final row = await _record(library, path);
      final annotation = _highlight(DoxaMarker.newId());
      final persisted = annotation.copyWith(
        modified: DateTime.utc(2026, 11, 28),
      );
      final engine = _ObservedEngine(_fake())
        ..normalize = ((_) => [persisted])
        ..saveFile = (path) async {
          await File(path).writeAsString('saved bytes');
          return const Saved(11);
        };
      final original = await _session(library, row, engine, path: path);
      await original.apply(AddAnnotations([annotation]));
      expect(await original.save(), isTrue);
      await original.undo();

      final reopened = await _session(
        library,
        row,
        _ObservedEngine(_fake([persisted])),
        path: path,
        identity: documentIdentitySync(path),
      );
      expect(await reopened.restore((await library.journalFor(row.id))!), 0);
      expect(await reopened.engine.annotations(reopened.document, 0), isEmpty);
    },
  );

  test('FR-SAVE-003 failed save keeps the journal and identity', () async {
    final row = await _record(library, _source.path);
    final engine = _ObservedEngine(_fake())
      ..saveFile = (_) async => const SaveFailed(SaveFailure.noSpace);
    final session = await _session(library, row, engine, path: _source.path);
    await session.apply(AddAnnotations([_highlight(DoxaMarker.newId())]));
    expect(await session.save(), isFalse);
    final document = (await library.watchRecents().first).single;
    expect(document.identity, _before);
    expect(document.hasUnsavedChanges, isTrue);
    expect(await library.journalFor(row.id), isNotNull);
  });

  for (final (refusal, signatures) in [
    (SaveRefusal.signed, 1),
    (SaveRefusal.readOnly, 0),
  ]) {
    Future<(AnnotationSession, _ObservedEngine, _Saves, LibraryDocument)> open({
      Timer Function(Duration, void Function()) startTimer = Timer.new,
      bool autosave = false,
      bool Function(SaveRefusal)? onSaveRefused,
    }) async {
      final row = await _record(library, _source.path);
      final engine = _ObservedEngine(_fake(const [], signatures));
      final saves = _Saves(writable: refusal != SaveRefusal.readOnly);
      final session = await _session(
        library,
        row,
        engine,
        path: _source.path,
        autosave: autosave,
        startTimer: startTimer,
        saf: saves,
        cache: directory.path,
        onSaveRefused: onSaveRefused,
      );
      return (session, engine, saves, row);
    }

    test('FR-FILE-010 a ${refusal.name} PDF is never saved over, and autosave '
        'says why once', () async {
      final clock = _Clock();
      final told = <SaveRefusal>[];
      var visible = false;
      final (session, engine, _, row) = await open(
        autosave: true,
        startTimer: clock.start,
        onSaveRefused: (refusal) {
          if (visible) told.add(refusal);
          return visible;
        },
      );
      Future<void> editAndWait() async {
        await session.apply(AddAnnotations([_highlight(DoxaMarker.newId())]));
        expect(clock.elapse(AnnotationSession.quietPeriod), isTrue);
        await session.waitForSave();
        await pumpEventQueue();
      }

      // Nobody saw the message yet, so it comes again.
      await editAndWait();
      visible = true;
      await editAndWait();
      await editAndWait();
      expect(told, [refusal]);
      expect(session.refusal, refusal);
      expect(engine.fake.saveLog, isEmpty);
      expect(session.hasUnsavedChanges, isTrue);
      expect(
        await library.journalCommands((await library.journalFor(row.id))!),
        hasLength(3),
      );
    });

    test('FR-FILE-010 only a verified copy settles the changes of a '
        '${refusal.name} PDF', () async {
      final (session, engine, saves, row) = await open();
      await session.apply(AddAnnotations([_highlight(DoxaMarker.newId())]));

      saves.copyUri = null;
      expect(await session.saveCopy(), isNull);
      expect(await library.journalFor(row.id), isNotNull);
      expect(session.hasUnsavedChanges, isTrue);

      // An edit made while the picker is open is not in the copy.
      saves
        ..copyUri = 'content://copies/book'
        ..whilePicking = () =>
            session.apply(AddAnnotations([_highlight(DoxaMarker.newId())]));
      expect(await session.saveCopy(), saves.copyUri);
      expect(await library.journalFor(row.id), isNotNull);
      expect(session.hasUnsavedChanges, isTrue);

      saves.whilePicking = null;
      expect(await session.saveCopy(), saves.copyUri);
      expect(await library.journalFor(row.id), isNull);
      expect(session.hasUnsavedChanges, isFalse);
      expect(
        engine.fake.saveLog.map((entry) => entry.$2),
        isNot(contains(_source.path)),
      );
    });

    test('FR-FILE-010 edits after the copy of a ${refusal.name} PDF recover '
        'onto the original', () async {
      final (session, _, _, row) = await open();
      final first = _highlight(DoxaMarker.newId());
      await session.apply(AddAnnotations([first]));
      await session.saveCopy();

      // Undone back to the copy, then edited again: twice from the copy.
      final second = _highlight(DoxaMarker.newId());
      await session.apply(AddAnnotations([second]));
      await session.undo();
      expect(await library.journalFor(row.id), isNull);
      final changed = first.copyWith(color: 0x112233);
      await session.apply(UpdateAnnotation(before: first, after: changed));

      final replay = AnnotationStore();
      final journal = (await library.journalFor(row.id))!;
      for (final command in await library.journalCommands(journal)) {
        replay.apply(command);
      }
      expect(replay.page(0).values, [changed]);
    });
  }

  test('FR-SAVE-005 a copy of a PDF that can be saved leaves its changes to '
      'save', () async {
    final row = await _record(library, _source.path);
    final session = await _session(
      library,
      row,
      _ObservedEngine(_fake()),
      path: _source.path,
      saf: _Saves(writable: true),
      cache: directory.path,
    );
    await session.apply(AddAnnotations([_highlight(DoxaMarker.newId())]));
    expect(await session.saveCopy(), isNotNull);
    expect(await library.journalFor(row.id), isNotNull);
    expect(session.hasUnsavedChanges, isTrue);
  });

  test('#279 undoing back to the saved state leaves nothing to save', () async {
    final row = await _record(library, _source.path);
    final engine = _ObservedEngine(_fake());
    final session = await _session(library, row, engine, path: _source.path);
    var notified = 0;
    session.saveChanges.addListener(() => notified++);
    await session.apply(AddAnnotations([_highlight(DoxaMarker.newId())]));
    expect(session.needsSave, isTrue);
    await session.undo();
    expect(session.hasUnsavedChanges, isFalse);
    expect(session.needsSave, isFalse);
    expect(notified, greaterThan(1));
    // Nothing is left to recover either.
    expect(await library.journalFor(row.id), isNull);
    await session.redo();
    expect(session.needsSave, isTrue);
    expect(await library.journalFor(row.id), isNotNull);
    expect(engine.fake.saveLog, isEmpty);
  });

  test('FR-SAVE-001 waits for the quiet period and group closure', () async {
    final row = await _record(library, _source.path);
    final engine = _ObservedEngine(_fake())
      ..saveFile = (_) async => const SaveFailed(SaveFailure.noSpace);
    final clock = _Clock();
    final session = await _session(
      library,
      row,
      engine,
      path: _source.path,
      autosave: true,
      startTimer: clock.start,
    );
    final annotation = _highlight(DoxaMarker.newId());
    await session.apply(AddAnnotations([annotation]));
    const tick = Duration(milliseconds: 1);
    expect(clock.elapse(AnnotationSession.quietPeriod - tick), isFalse);
    session.beginGroup();
    await session.apply(DeleteAnnotations([annotation]));
    session.backgroundSave();
    expect(clock.elapse(AnnotationSession.quietPeriod), isFalse);
    expect(engine.fake.saveLog, isEmpty);
    await session.endGroup();
    expect(clock.elapse(AnnotationSession.quietPeriod - tick), isFalse);
    expect(engine.fake.saveLog, isEmpty);
    expect(clock.elapse(tick), isTrue);
    await session.waitForSave();
    expect(engine.fake.saveLog, hasLength(1));
  });

  testWidgets('FR-SAVE-003 asks before restoring onto a changed file', (
    tester,
  ) async {
    final row = (await tester.runAsync(() => _record(library, _source.path)))!;
    final before = await _session(
      library,
      row,
      _ObservedEngine(_fake()),
      path: _source.path,
    );
    final annotation = _highlight(DoxaMarker.newId());
    await tester.runAsync(() => before.apply(AddAnnotations([annotation])));
    final engine = _fake();
    AnnotationSession? opened;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: ReaderPage(
          engine: Future.value(engine),
          source: _source,
          title: row.displayName,
          library: library,
          libraryId: row.id,
          journalLocation: row.uri,
          openedIdentity: 'changed',
          onAnnotationSession: (session) => opened = session,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text(
        'This PDF changed since you edited it. Restore the changes that still fit?',
      ),
      findsOneWidget,
    );
    expect(opened, isNull);
    await tester.tap(find.text('Restore changes'));
    await tester.pumpAndSettle();
    expect(await engine.annotations(opened!.document, 0), [annotation]);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
