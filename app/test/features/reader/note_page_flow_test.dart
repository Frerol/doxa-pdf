// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'dart:io';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_engine/testing.dart';
import 'package:doxa_pdf/features/annotate/annotation_tools.dart';
import 'package:doxa_pdf/features/library/library_database.dart';
import 'package:doxa_pdf/features/library/library_repository.dart';
import 'package:doxa_pdf/features/reader/annotation_session.dart';
import 'package:doxa_pdf/features/reader/reader_controller.dart';
import 'package:doxa_pdf/features/reader/reader_page.dart';
import 'package:doxa_pdf/features/reader/reader_view.dart';
import 'package:doxa_pdf/features/reader/thumbnail_grid.dart';
import 'package:doxa_pdf/l10n/gen/app_localizations.dart';
import 'package:drift/drift.dart'
    show DatabaseConnection, Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../reader/test_images.dart';

const _source = FileSource('book.pdf');
const _identity = 'identity';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late LibraryDatabase db;
  late LibraryRepository library;
  late Directory directory;

  setUp(() async {
    db = LibraryDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    await db.select(db.documents).get();
    directory = await Directory.systemTemp.createTemp('doxa-page-flow-');
    library = LibraryRepository(db, pageCopiesDirectory: directory);
  });

  tearDown(() async {
    await db.close();
    await directory.delete(recursive: true);
  });

  /// The reader on a book of three pages, with a session that takes
  /// annotations.
  Future<
    ({AnnotationSession session, AnnotationTools tools, FakePdfEngine engine})
  >
  open(WidgetTester tester, {ReadingPosition? position, bool? restore}) async {
    tester.view
      ..physicalSize = const Size(1280, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final row = (await tester.runAsync(
      () => library.recordOpen(
        identity: _identity,
        uri: File(_source.path).absolute.uri.toString(),
        displayName: 'Book.pdf',
      ),
    ))!;
    final engine =
        FakePdfEngine({
            _source.path: const FakeDocument(
              pages: [FakePage(), FakePage(), FakePage()],
            ),
          })
          ..writePageCopy = (path) async {
            await File(path).writeAsString('undo');
          };
    final tools = AnnotationTools();
    await tester.runAsync(tools.fonts.load);
    addTearDown(tools.dispose);
    final decoder = await FakeDecoder.create(tester);
    AnnotationSession? session;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: ReaderPage(
          engine: Future.value(engine),
          source: _source,
          title: row.displayName,
          decoder: decoder.call,
          library: library,
          libraryId: row.id,
          journalLocation: row.uri,
          openedIdentity: _identity,
          tools: tools,
          initialPosition: position,
          onAnnotationSession: (opened) => session = opened,
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (restore != null) {
      // The question about unsaved changes.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(restore ? 'Restore changes' : 'Discard'));
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pumpAndSettle();
      }
    }
    expect(session, isNotNull);
    return (session: session!, tools: tools, engine: engine);
  }

  ReaderController readerOf(WidgetTester tester) =>
      tester.widget<ReaderView>(find.byType(ReaderView)).controller;

  /// Lets the session's engine work finish.
  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pumpAndSettle();
  }

  /// Ends the test inside the test's clock: widgets first, then timers.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('FR-UTIL-002 removing the reading page shows the next survivor', (
    tester,
  ) async {
    final (:session, tools: _, engine: _) = await open(
      tester,
      position: (page: 1, x: 0.5, y: 0.5, zoom: 0),
    );
    Future<void> change(Future<void> Function() action) async {
      var done = false;
      final changing = action().whenComplete(() => done = true);
      while (!done) {
        // Drift and the copy use real IO, while reader callbacks use the
        // widget clock. Let both queues run to the operation's completion.
        await tester.runAsync(() => Future<void>(() {}));
        await tester.pump();
      }
      await changing;
      await tester.pumpAndSettle();
    }

    final reader = readerOf(tester);
    expect(reader.currentPage, 1);
    await change(() => session.removeOriginalPages({1}));
    expect(reader.info.pageCount, 2);
    expect(reader.currentPage, 1);
    await change(session.undo);
    expect(reader.currentPage, 2);
    await change(() => session.removeOriginalPages({2}));
    expect(reader.currentPage, 1);
    await close(tester);
  });

  testWidgets(
    'FR-NOTE-005 a page from the thumbnails goes after the current one, '
    'and undo takes it away',
    (tester) async {
      final (:session, tools: _, engine: _) = await open(
        tester,
        position: (page: 1, x: 0.5, y: 0.5, zoom: 0),
      );
      final reader = readerOf(tester);
      expect(reader.currentPage, 1);

      await tester.tap(find.byTooltip('Thumbnails'));
      await tester.pumpAndSettle();
      expect(find.byType(ThumbnailGrid), findsOneWidget);
      await tester.tap(find.byTooltip('Insert note page'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ruled'));
      await tester.pump();
      await settle(tester);
      expect(reader.info.pageCount, 4);
      expect(session.pageCount, 4);
      expect(reader.info.pageSize(2), reader.info.pageSize(1));

      // The new page is the third.
      await tester.tap(find.text('3'));
      await tester.pumpAndSettle();
      expect(find.byType(ThumbnailGrid), findsNothing);
      expect(reader.currentPage, 2);

      unawaited(session.undo());
      await settle(tester);
      await settle(tester);
      expect(reader.info.pageCount, 3);
      expect(reader.currentPage, 1);
      await close(tester);
    },
  );

  testWidgets('FR-NOTE-005 the saved position is found again with unsaved '
      'pages, restored or given up', (tester) async {
    for (final restore in [true, false]) {
      await tester.runAsync(() async {
        final row = await library.recordOpen(
          identity: _identity,
          uri: File(_source.path).absolute.uri.toString(),
          displayName: 'Book.pdf',
        );
        await library.replaceJournal(
          JournalSessionsCompanion.insert(
            documentId: Value(row.id),
            baseIdentity: _identity,
            location: row.uri!,
            displayName: 'Book.pdf',
            startedAt: DateTime.now(),
          ),
          [
            InsertPages(
              index: 0,
              pages: [
                NotePage(width: 612, height: 792, style: NotePageStyle.blank),
              ],
            ),
          ],
        );
      });
      // Page 2 of the book, the third with the inserted one.
      await open(
        tester,
        position: (page: 2, x: 0.5, y: 0.5, zoom: 0),
        restore: restore,
      );
      final reader = readerOf(tester);
      expect(reader.info.pageCount, restore ? 4 : 3);
      expect(reader.currentPage, restore ? 2 : 1);
      await close(tester);
    }
  });
}
