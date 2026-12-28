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
import 'package:flutter/semantics.dart';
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
  open(
    WidgetTester tester, {
    ReadingPosition? position,
    bool? restore,
    List<FakePage> pages = const [FakePage(), FakePage(), FakePage()],
  }) async {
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
    final engine = FakePdfEngine({_source.path: FakeDocument(pages: pages)})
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

  Finder barButton(String tooltip) => find.byWidgetPredicate(
    (widget) => widget is IconButton && widget.tooltip == tooltip,
  );

  final remove = barButton('Remove pages');
  final undo = barButton('Undo');
  final undoMessage = find.widgetWithText(SnackBarAction, 'Undo');

  Future<void> openGrid(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Thumbnails'));
    await tester.pumpAndSettle();
    expect(find.byType(ThumbnailGrid), findsOneWidget);
  }

  Future<void> select(WidgetTester tester, String label) async {
    await tester.longPress(find.text(label));
    await tester.pump();
  }

  // Drift and the undo copy use real IO. Advance the widget clock only
  // enough to deliver callbacks, leaving the snackbar and autosave timers alone.
  Future<void> finishPageAction(WidgetTester tester) async {
    final progress = find.byType(LinearProgressIndicator);
    for (var i = 0; i < 200 && progress.evaluate().isNotEmpty; i++) {
      await tester.runAsync(() => Future<void>(() {}));
      await tester.pump();
    }
    expect(progress, findsNothing);
    await tester.pumpAndSettle();
  }

  testWidgets('FR-UTIL-002 selection has accessible toggles and keeps the grid '
      'open when cleared', (tester) async {
    await open(tester);
    await openGrid(tester);
    await tester.tap(find.byTooltip('Insert note page'));
    await tester.pumpAndSettle();
    final first = find.text('1');
    final data = tester.getSemantics(first).getSemanticsData();
    expect(data.hasAction(SemanticsAction.longPress), isTrue);
    expect(
      tester.getSemantics(first).hintOverrides?.onLongPressHint,
      'Toggle page selection',
    );

    await select(tester, '1');
    expect(find.text('1 page selected'), findsOneWidget);
    expect(
      tester.getSemantics(first).flagsCollection.isSelected.toBoolOrNull(),
      isTrue,
    );
    expect(find.text('Blank'), findsNothing);
    expect(find.byTooltip('Insert note page'), findsNothing);
    await tester.tap(find.text('2'));
    await tester.pump();
    expect(find.text('2 pages selected'), findsOneWidget);
    await select(tester, '3');
    expect(tester.widget<IconButton>(remove).onPressed, isNull);
    await select(tester, '3');
    expect(tester.widget<IconButton>(remove).onPressed, isNotNull);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(ThumbnailGrid), findsOneWidget);
    expect(remove, findsNothing);
    expect(find.text('Blank'), findsOneWidget);

    await select(tester, '1');
    await tester.tap(find.byTooltip('Clear selection'));
    await tester.pump();
    expect(remove, findsNothing);
    await select(tester, '1');
    await tester.tap(first);
    await tester.pump();
    expect(remove, findsNothing);
    expect(find.text('Blank'), findsOneWidget);
    await close(tester);
  });

  testWidgets(
    'FR-UTIL-002 the grid removes pages and the message restores them',
    (tester) async {
      final (:session, tools: _, :engine) = await open(
        tester,
        position: (page: 1, x: 0.5, y: 0.5, zoom: 0),
        pages: const [
          FakePage(label: 'i'),
          FakePage(label: 'ii'),
          FakePage(label: 'iii'),
        ],
      );
      await openGrid(tester);
      final survivor = find.text('iii');
      Color? labelColor(Finder label) =>
          tester.widget<Text>(label).style?.color;
      final currentColor = labelColor(find.text('ii'));
      expect(labelColor(survivor), isNot(currentColor));
      final copy = engine.writePageCopy!;
      final allowCopy = Completer<void>();
      engine.writePageCopy = (path) async {
        await allowCopy.future;
        await copy(path);
      };
      expect(tester.widget<IconButton>(undo).onPressed, isNull);
      await select(tester, 'ii');
      await tester.tap(find.text('i'));
      await tester.pump();
      await tester.tap(remove);
      await tester.pump();
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      await tester.tap(survivor);
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(find.text('2 pages selected'), findsOneWidget);
      expect(session.pageCount, 3);

      allowCopy.complete();
      await finishPageAction(tester);
      expect(find.text('2 pages removed'), findsOneWidget);
      expect(find.text('ii'), findsNothing);
      expect(labelColor(survivor), currentColor);
      expect(tester.widget<IconButton>(undo).onPressed, isNotNull);
      await tester.tap(undoMessage);
      await tester.pump();
      await finishPageAction(tester);
      expect(session.pageCount, 3);
      expect(find.text('ii'), findsOneWidget);
      expect(find.text('i'), findsOneWidget);
      expect(labelColor(survivor), currentColor);
      expect(tester.widget<IconButton>(undo).onPressed, isNull);
      await close(tester);
    },
  );

  testWidgets('FR-UTIL-002 message Undo works during a new selection, and the '
      'message goes away by itself', (tester) async {
    final (:session, tools: _, engine: _) = await open(tester);
    await openGrid(tester);
    await select(tester, '3');
    await tester.tap(remove);
    await tester.pump();
    await finishPageAction(tester);
    await select(tester, '1');
    await tester.tap(undoMessage);
    await tester.pump();
    await finishPageAction(tester);
    expect(session.pageCount, 3);
    // The new selection had the page numbers from before the undo.
    expect(remove, findsNothing);

    await select(tester, '3');
    await tester.tap(remove);
    await tester.pump();
    await finishPageAction(tester);
    expect(undoMessage, findsOneWidget);
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(undoMessage, findsNothing);
    await settle(tester);
    await close(tester);
  });

  testWidgets('FR-UTIL-002 stale message Undo leaves a newer page step alone', (
    tester,
  ) async {
    final (:session, tools: _, engine: _) = await open(tester);
    await openGrid(tester);
    await select(tester, '3');
    await tester.tap(remove);
    await tester.pump();
    await finishPageAction(tester);
    expect(find.text('1 page removed'), findsOneWidget);

    await tester.tap(find.byTooltip('Insert note page'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Blank'));
    await tester.pump();
    await finishPageAction(tester);
    expect(session.pageCount, 3);
    await tester.tap(undoMessage);
    await tester.pump();
    await finishPageAction(tester);
    expect(session.pageCount, 3);

    await tester.tap(undo);
    await tester.pump();
    await finishPageAction(tester);
    expect(session.pageCount, 2);
    await close(tester);
  });

  testWidgets('FR-UTIL-002 grid Undo cannot take a markup over a page step', (
    tester,
  ) async {
    final (:session, tools: _, engine: _) = await open(tester);
    await openGrid(tester);
    await tester.tap(find.byTooltip('Insert note page'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Blank'));
    await tester.pump();
    await finishPageAction(tester);
    expect(tester.widget<IconButton>(undo).onPressed, isNotNull);
    final annotation = TextMarkup(
      id: 'highlight',
      pageIndex: 0,
      kind: MarkupKind.highlight,
      quads: [PdfQuad.fromRect(const PdfRect(10, 10, 20, 20))],
    );
    await tester.runAsync(() => session.apply(AddAnnotations([annotation])));
    await tester.pumpAndSettle();
    expect(tester.widget<IconButton>(undo).onPressed, isNull);
    expect(session.annotations.page(0).keys, contains(annotation.id));
    await close(tester);
  });

  testWidgets(
    'FR-UTIL-002 failed removal keeps the selection and reports space',
    (tester) async {
      final (:session, tools: _, :engine) = await open(tester);
      engine.writePageCopy = (_) async => throw const PdfEngineException(
        EngineErrorKind.noSpace,
        'Cannot write copy',
      );
      await openGrid(tester);
      await select(tester, '2');
      await tester.tap(remove);
      await tester.pump();
      await finishPageAction(tester);
      expect(find.text('1 page selected'), findsOneWidget);
      expect(tester.widget<IconButton>(remove).onPressed, isNotNull);
      expect(find.textContaining('not enough space'), findsOneWidget);
      expect(undoMessage, findsNothing);
      expect(session.pageCount, 3);
      await close(tester);
    },
  );

  testWidgets(
    'FR-UTIL-002 a failed undo reports the failure and keeps the step',
    (tester) async {
      final (:session, tools: _, :engine) = await open(tester);
      late String copyPath;
      final copy = engine.writePageCopy!;
      engine.writePageCopy = (path) {
        copyPath = path;
        return copy(path);
      };
      await openGrid(tester);
      await select(tester, '3');
      await tester.tap(remove);
      await tester.pump();
      await finishPageAction(tester);
      await tester.runAsync(() => File(copyPath).delete());

      await tester.tap(undoMessage);
      await tester.pump();
      await finishPageAction(tester);
      expect(find.text('Could not undo the page change.'), findsOneWidget);
      expect(session.pageCount, 2);
      expect(tester.widget<IconButton>(undo).onPressed, isNotNull);
      await close(tester);
    },
  );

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
