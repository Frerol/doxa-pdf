// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_engine/testing.dart';
import 'package:doxa_pdf/features/library/favorite_button.dart';
import 'package:doxa_pdf/features/library/library_database.dart';
import 'package:doxa_pdf/features/library/library_home.dart';
import 'package:doxa_pdf/features/library/library_repository.dart';
import 'package:doxa_pdf/features/reader/annotation_session.dart';
import 'package:doxa_pdf/features/reader/reader_page.dart';
import 'package:doxa_pdf/features/reader/reader_tabs.dart';
import 'package:doxa_pdf/features/reader/reader_view.dart';
import 'package:doxa_pdf/features/settings/app_settings.dart';
import 'package:doxa_pdf/l10n/gen/app_localizations.dart';
import 'package:doxa_pdf/src/doxa_app.dart';
import 'package:doxa_platform/doxa_platform.dart';
import 'package:doxa_platform/doxa_platform_platform_interface.dart';
import 'package:drift/drift.dart' show DatabaseConnection, Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

PlatformPdf pdf(int id, String name, {bool persisted = true}) => PlatformPdf(
  leaseId: id,
  uri: 'content://provider/$id',
  displayName: name,
  path: '/proc/self/fd/$id',
  persistedRead: persisted,
  persistedWrite: false,
);

class FakePdfDocuments implements PdfDocuments {
  final _signals = StreamController<void>.broadcast();
  PlatformPdf? picked;
  final persisted = <String, PlatformPdf>{};
  PdfAccessError? reopenError;
  final released = <int>[];

  Future<void> close() => _signals.close();

  @override
  Stream<void> get incomingPdfs => _signals.stream;

  @override
  Future<PlatformPdf?> takeIncomingPdf() async => null;

  @override
  Future<PlatformPdf?> pickPdf() async => picked;

  @override
  Future<PlatformPdf> openPersistedPdf(String uri) async {
    if (reopenError case final error?) throw PdfAccessException(error);
    return persisted[uri] ??
        (throw const PdfAccessException(PdfAccessError.missing));
  }

  @override
  Future<void> releasePdf(int leaseId) async => released.add(leaseId);
}

class FakeLibraryFolders implements LibraryFolders {
  PlatformFolder? picked;
  final listings = <String?, List<PlatformFolderEntry>>{};
  PdfAccessError? listError;
  final released = <String>[];

  @override
  Future<PlatformFolder?> pickFolder() async => picked;

  @override
  Future<List<PlatformFolderEntry>> listFolder(
    String treeUri, {
    String? documentId,
  }) async {
    if (listError case final error?) throw PdfAccessException(error);
    return listings[documentId] ?? const [];
  }

  @override
  Future<void> releaseFolder(String treeUri) async => released.add(treeUri);
}

class FakeDocumentFiles implements DocumentFiles {
  final calls = <String>[];
  DocumentFileError? error;

  /// Whether the provider leaves a lasting grant on renamed files.
  bool persists = true;

  /// URIs whose actions fail with [DocumentFileError.failed].
  final failing = <String>{};

  void _check([String? uri]) {
    if (error case final error?) throw DocumentFileException(error);
    if (failing.contains(uri)) {
      throw const DocumentFileException(DocumentFileError.failed);
    }
  }

  @override
  Future<PlatformMovedDocument> rename(String uri, String displayName) async {
    calls.add('rename $uri $displayName');
    _check();
    return PlatformMovedDocument(
      uri: '$uri-renamed',
      displayName: displayName,
      persisted: persists,
    );
  }

  @override
  Future<PlatformMovedDocument> move(
    String uri, {
    required String targetTreeUri,
    String? targetDocumentId,
  }) async {
    calls.add('move $uri $targetTreeUri $targetDocumentId');
    _check(uri);
    final name = uri.split('/').last;
    return PlatformMovedDocument(
      uri: '$targetTreeUri/document/$targetDocumentId%2F$name',
      displayName: name,
      persisted: true,
    );
  }

  @override
  Future<void> delete(String uri) async {
    calls.add('delete $uri');
    _check(uri);
  }
}

class _SavePlatform extends DoxaPlatformPlatform
    implements PdfSaves, DownloadConditions {
  _SavePlatform(this.directory);

  final Directory directory;
  final copies = <(String, String)>[];
  final writeBacks = <String>[];
  bool cancel = false;
  bool writable = true;

  @override
  PdfSaves get pdfSaves => this;

  @override
  DownloadConditions get downloadConditions => this;

  @override
  Future<String> cacheDirectory() async => directory.path;

  @override
  Future<({int size, int lastModified})> documentState(String uri) async =>
      (size: -1, lastModified: -1);

  @override
  Future<bool> canWrite(String uri) async => writable;

  @override
  Future<void> writeBack(String uri, String tempPath) async {
    writeBacks.add(uri);
  }

  @override
  Future<String?> saveFileCopy(
    String tempPath,
    String displayName,
    String mimeType,
  ) async => null;

  @override
  Future<void> shareText(String text, {required String subject}) async {}

  @override
  Future<String?> saveCopy(String tempPath, String displayName) async {
    copies.add((tempPath, displayName));
    if (cancel) return null;
    File(tempPath).copySync('${directory.path}/export.pdf');
    return 'content://copies/book';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const tree = 'content://storage/tree/books';

PlatformFolderEntry folderEntry(String id, String name, {bool dir = false}) =>
    PlatformFolderEntry(
      documentId: id,
      uri: '$tree/document/$id',
      name: name,
      isDirectory: dir,
      size: dir ? null : 2400000,
      lastModified: DateTime(2026, 11, 20).millisecondsSinceEpoch,
    );

void main() {
  late LibraryDatabase db;
  late LibraryRepository library;
  late FakePdfDocuments documents;
  late FakePdfEngine engine;
  late FakeLibraryFolders folders;
  late FakeDocumentFiles files;
  late DateTime now;

  setUp(() {
    now = DateTime(2026, 11, 26, 10);
    db = LibraryDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    library = LibraryRepository(db, clock: () => now);
    documents = FakePdfDocuments();
    folders = FakeLibraryFolders();
    files = FakeDocumentFiles();
    engine = FakePdfEngine({
      for (final id in [1, 2])
        pdf(id, '').path: FakeDocument(
          pages: List.filled(20, const FakePage(width: 400, height: 600)),
        ),
    });
  });
  tearDown(() async {
    await documents.close();
    await db.close();
  });

  Future<void> launch(
    WidgetTester tester, {
    SettingsController? settings,
  }) async {
    tester.platformDispatcher.localesTestValue = const [Locale('en')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await tester.pumpWidget(
      DoxaApp(
        engine: () async => engine,
        settings: settings,
        pdfDocuments: documents,
        library: library,
        // One identity per path: the fake paths are not real files.
        identify: (path) async => 'id:$path',
        libraryFolders: folders,
        documentFiles: files,
        // The repository's clock, so a read now is labelled "today".
        clock: () => now,
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openPicked(WidgetTester tester, PlatformPdf picked) async {
    documents.picked = picked;
    documents.persisted[picked.uri] = picked;
    await tester.tap(find.text('Open file'));
    await tester.pumpAndSettle();
  }

  Future<void> closeReader(WidgetTester tester) async {
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
  }

  /// Opens a home section's full list with its "See all" (UX §5).
  Future<void> seeAll(WidgetTester tester, String section) async {
    final header = find.byKey(ValueKey('section-$section'));
    final inHeader = find.descendant(
      of: header,
      matching: find.text('See all'),
    );
    final button = inHeader.evaluate().isEmpty ? header : inHeader;
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  /// Back from a full list to the dashboard.
  Future<void> backHome(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  Future<void> seedRecent(int id, String name, {bool unsaved = false}) async {
    final picked = pdf(id, name);
    final row = await library.recordOpen(
      identity: 'id:${picked.path}',
      displayName: picked.displayName,
      uri: picked.uri,
    );
    if (!unsaved) return;
    await library.appendJournal(
      JournalSessionsCompanion.insert(
        documentId: Value(row.id),
        baseIdentity: row.identity,
        location: journalLocationOf(picked.uri),
        displayName: row.displayName,
        startedAt: now,
      ),
      AddAnnotations([
        TextMarkup(
          id: 'pending-highlight',
          pageIndex: 0,
          kind: MarkupKind.highlight,
          quads: [PdfQuad.fromRect(const PdfRect(10, 10, 20, 20))],
          byDoxa: true,
        ),
      ]),
    );
  }

  group('recents (FR-FILE-004, FR-BOOK-002)', () {
    testWidgets('an opened document is listed with its progress', (
      tester,
    ) async {
      await launch(tester);
      expect(find.text('Documents you open appear here.'), findsOneWidget);
      await openPicked(tester, pdf(1, 'Calculus.pdf'));
      await closeReader(tester);
      expect(find.text('Calculus.pdf'), findsOneWidget);
      // Closing the reader saved the page count and the position.
      expect(find.textContaining('p. 1 of 20'), findsOneWidget);
      expect(find.textContaining('today'), findsOneWidget);
    });

    testWidgets('removing a document hides it from recents only', (
      tester,
    ) async {
      await launch(tester);
      await openPicked(tester, pdf(1, 'Calculus.pdf'));
      await closeReader(tester);
      await seeAll(tester, 'recents');
      final addFavorite = find.byTooltip('Add to favorites');
      final removeFavorite = find.byTooltip('Remove from favorites');
      bool? favoriteSelected(Finder button) =>
          tester.getSemantics(button).flagsCollection.isSelected.toBoolOrNull();

      expect(favoriteSelected(addFavorite), isFalse);
      await tester.tap(addFavorite);
      await tester.pumpAndSettle();
      expect(favoriteSelected(removeFavorite), isTrue);
      await tester.tap(find.byTooltip('Show menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove from recents'));
      await tester.pumpAndSettle();
      expect(find.text('Calculus.pdf'), findsNothing);

      await backHome(tester);
      await seeAll(tester, 'favorites');
      expect(find.text('Calculus.pdf'), findsOneWidget);
    });

    testWidgets('#298 removing a document with unsaved changes shows a hint', (
      tester,
    ) async {
      await tester.runAsync(() => seedRecent(1, 'Calculus.pdf', unsaved: true));
      await launch(tester);
      await seeAll(tester, 'recents');

      await tester.tap(find.byTooltip('Show menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove from recents'));
      await tester.pumpAndSettle();

      expect(find.text('Calculus.pdf'), findsOneWidget);
      expect(
        find.text(
          'This document has unsaved changes. '
          'Save or discard them first to remove it from Recents.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('the name filter ignores case and accents', (tester) async {
      await launch(tester);
      await openPicked(tester, pdf(1, 'Cálculo.pdf'));
      await closeReader(tester);
      await openPicked(tester, pdf(2, 'Physics.pdf'));
      await closeReader(tester);

      await tester.tap(find.byTooltip('Search by name'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'CALC');
      await tester.pumpAndSettle();
      expect(find.text('Cálculo.pdf'), findsOneWidget);
      expect(find.text('Physics.pdf'), findsNothing);
    });
  });

  group('dashboard (UX §5)', () {
    Future<void> seed(String name, int id, {bool favorite = false}) async {
      final p = pdf(id, name);
      documents.persisted[p.uri] = p;
      final doc = await library.recordOpen(
        identity: 'id:${p.path}',
        displayName: name,
        uri: p.uri,
      );
      await library.saveState(doc.id, (
        page: 11 + id,
        x: 0,
        y: 0,
        zoom: 1,
        rightToLeft: false,
      ), pageCount: 20);
      if (favorite) await library.setFavorite(doc.id, true);
    }

    final addFavorite = find.byTooltip('Add to favorites');
    final removeFavorite = find.byTooltip('Remove from favorites');
    final favoritesShelf = find.byKey(const ValueKey('section-favorites'));
    final filledStar = find.byWidgetPredicate(
      (widget) => widget is FavoriteStar && widget.filled,
    );

    testWidgets('FR-FILE-005: Continue reading can create the first favorite', (
      tester,
    ) async {
      await seed('Calculus.pdf', 1);
      await launch(tester);
      expect(favoritesShelf, findsNothing);
      expect(filledStar, findsNothing);
      expect(
        tester
            .getSemantics(addFavorite)
            .flagsCollection
            .isSelected
            .toBoolOrNull(),
        isFalse,
      );

      await tester.tap(addFavorite);
      await tester.pumpAndSettle();
      expect(find.byType(ReaderPage), findsNothing);
      expect(favoritesShelf, findsOneWidget);
      expect(
        tester
            .getSemantics(removeFavorite)
            .flagsCollection
            .isSelected
            .toBoolOrNull(),
        isTrue,
      );
      expect(filledStar, findsOneWidget);

      await tester.tap(removeFavorite);
      await tester.pumpAndSettle();
      expect(favoritesShelf, findsNothing);
      expect(filledStar, findsNothing);
    });

    testWidgets('FR-FILE-005: a Recents row can favorite its own document', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await seed('Physics.pdf', 1);
      await seed('Calculus.pdf', 2);
      await launch(tester);
      expect(addFavorite, findsNWidgets(2));
      await tester.tap(addFavorite.last);
      await tester.pumpAndSettle();

      final docs = (await tester.runAsync(
        () => library.watchFavorites().first,
      ))!;
      expect(docs.map((doc) => doc.displayName), ['Physics.pdf']);
      expect(favoritesShelf, findsOneWidget);
      expect(filledStar, findsOneWidget);
      expect(
        tester
            .getSemantics(removeFavorite)
            .flagsCollection
            .isSelected
            .toBoolOrNull(),
        isTrue,
      );
      expect(find.byType(ReaderPage), findsNothing);
    });

    testWidgets('Recents rows keep their details and actions at the right', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await seed('Physics.pdf', 1);
      await seed('Calculus.pdf', 2);
      await launch(tester);
      final row = find
          .ancestor(of: addFavorite.last, matching: find.byType(Card))
          .first;
      final menu = find.descendant(
        of: row,
        matching: find.byWidgetPredicate((w) => w is PopupMenuButton),
      );
      // Only the row's own padding is left after its last action.
      expect(
        tester.getRect(row).right - tester.getRect(menu).right,
        closeTo(16, 1),
      );
    });

    testWidgets(
      'FR-FILE-005: the compact reader can create the first favorite',
      (tester) async {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(400, 800);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await launch(tester);
        await openPicked(tester, pdf(1, 'Calculus.pdf'));
        final menu = find.byTooltip('Document actions');

        await tester.tap(menu);
        await tester.pumpAndSettle();
        expect(filledStar, findsNothing);
        await tester.tap(find.text('Add to favorites'));
        await tester.pumpAndSettle();
        expect(find.byType(ReaderPage), findsOneWidget);

        await tester.tap(menu);
        await tester.pumpAndSettle();
        expect(find.text('Remove from favorites'), findsOneWidget);
        expect(filledStar, findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await closeReader(tester);
        expect(favoritesShelf, findsOneWidget);
        expect(filledStar, findsOneWidget);

        // The wide reader reads the same saved state, and can clear it.
        tester.view.physicalSize = const Size(800, 800);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Continue on p. 1'));
        await tester.pumpAndSettle();
        expect(
          tester
              .getSemantics(removeFavorite)
              .flagsCollection
              .isSelected
              .toBoolOrNull(),
          isTrue,
        );
        await tester.tap(removeFavorite);
        await tester.pumpAndSettle();
        expect(addFavorite, findsOneWidget);
        await closeReader(tester);
        expect(favoritesShelf, findsNothing);
      },
    );

    testWidgets('Continue reading reopens the last document where it was', (
      tester,
    ) async {
      await seed('Physics.pdf', 1);
      await seed('Calculus.pdf', 2, favorite: true);
      await launch(tester);
      expect(find.text('CONTINUE READING'), findsOneWidget);
      // The last one opened is the one to continue; the other is a recent.
      expect(find.text('Continue on p. 14'), findsOneWidget);
      await tester.tap(find.text('Continue on p. 14'));
      await tester.pumpAndSettle();
      final reader = tester.widget<ReaderPage>(find.byType(ReaderPage));
      expect(reader.title, 'Calculus.pdf');
      expect(reader.initialPosition?.page, 13);
    });

    testWidgets('See all opens a section and back returns to it', (
      tester,
    ) async {
      await seed('Physics.pdf', 1, favorite: true);
      await seed('Calculus.pdf', 2);
      await launch(tester);
      await seeAll(tester, 'favorites');
      expect(find.widgetWithText(AppBar, 'Favorites'), findsOneWidget);
      expect(find.text('Physics.pdf'), findsOneWidget);
      expect(find.text('Calculus.pdf'), findsNothing);
      await backHome(tester);
      expect(find.text('CONTINUE READING'), findsOneWidget);
    });

    for (final (name, size) in [
      ('phone', const Size(360, 780)),
      ('tablet', const Size(1280, 800)),
    ]) {
      testWidgets('fits a $name at the largest text size (UX §6)', (
        tester,
      ) async {
        tester.view
          ..physicalSize = size
          ..devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await seed(
          'A long name of a textbook on calculus.pdf',
          1,
          favorite: true,
        );
        await seed('Physics.pdf', 2, favorite: true);
        await seed('Anatomy.pdf', 3);
        folders.picked = PlatformFolder(treeUri: tree, displayName: 'Books');
        await launch(tester);
        Future<void> scrollTo(Finder target) async {
          for (var i = 0; i < 20 && target.evaluate().isEmpty; i++) {
            await tester.drag(find.byType(ListView), const Offset(0, -300));
            await tester.pumpAndSettle();
          }
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
        }

        await scrollTo(find.text('Add folder'));
        await tester.tap(find.text('Add folder'));
        await tester.pumpAndSettle();
        await scrollTo(find.text('Books'));
        expect(find.text('Books'), findsOneWidget);
        // A layout overflow anywhere on the way fails the test.
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('reopening (FR-VIEW-006)', () {
    testWidgets('restores the saved page, zoom and page order', (tester) async {
      final opened = pdf(1, 'Calculus.pdf');
      documents.persisted[opened.uri] = opened;
      final doc = await library.recordOpen(
        identity: 'id:${opened.path}',
        displayName: opened.displayName,
        uri: opened.uri,
      );
      const saved = (page: 12, x: 0.0, y: 0.25, zoom: 1.5, rightToLeft: true);
      await library.saveState(doc.id, saved, pageCount: 20);

      await launch(tester);
      await tester.tap(find.text('Calculus.pdf'));
      await tester.pumpAndSettle();
      final reader = tester.widget<ReaderPage>(find.byType(ReaderPage));
      expect(reader.initialPosition, (page: 12, x: 0.0, y: 0.25, zoom: 1.5));
      expect(reader.initialRightToLeft, isTrue);
      await closeReader(tester);
      // The tab stays open, so its source is still leased (FR-FILE-007).
      expect(documents.released, isEmpty);
    });

    testWidgets('a lost permission explains how to open the file again', (
      tester,
    ) async {
      await launch(tester);
      await openPicked(tester, pdf(1, 'Calculus.pdf'));
      await closeReader(tester);
      documents.reopenError = PdfAccessError.permissionLost;

      await tester.tap(find.text('Calculus.pdf'));
      await tester.pumpAndSettle();
      expect(find.byType(ReaderPage), findsNothing);
      expect(
        find.text(
          'This document can no longer be opened from here. '
          'Open it again with Open file.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('a file shared without a lasting grant is not reopened', (
      tester,
    ) async {
      await launch(tester);
      await openPicked(tester, pdf(1, 'Shared.pdf', persisted: false));
      await closeReader(tester);

      await tester.tap(find.text('Shared.pdf'));
      await tester.pumpAndSettle();
      expect(find.byType(ReaderPage), findsNothing);
      expect(find.textContaining('no longer be opened'), findsOneWidget);
    });
  });

  group('library folders (FR-FILE-006)', () {
    Future<void> addBooksFolder(WidgetTester tester) async {
      folders.picked = PlatformFolder(treeUri: tree, displayName: 'Books');
      await tester.tap(find.text('Add folder'));
      await tester.pumpAndSettle();
    }

    testWidgets('an added folder is browsed level by level', (tester) async {
      final inside = pdf(2, 'Algebra.pdf');
      folders.listings[null] = [
        folderEntry('calc', 'Calculus.pdf'),
        folderEntry('sem', 'Semester 1', dir: true),
        folderEntry('img', 'Notes.pdf'),
      ];
      folders.listings['sem'] = [folderEntry('alg', 'Algebra.pdf')];
      documents.persisted['$tree/document/alg'] = inside;

      await launch(tester);
      await addBooksFolder(tester);
      await tester.tap(find.text('Books'));
      await tester.pumpAndSettle();
      // Folders first, then PDFs by name.
      final titles = tester
          .widgetList<ListTile>(find.byType(ListTile))
          .map((t) => (t.title! as Text).data)
          .toList();
      expect(titles, ['Semester 1', 'Calculus.pdf', 'Notes.pdf']);
      expect(find.textContaining('2.4 MB'), findsWidgets);

      await tester.tap(find.text('Semester 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Algebra.pdf'));
      await tester.pumpAndSettle();
      expect(find.byType(ReaderPage), findsOneWidget);
      await closeReader(tester);

      // Opened through the folder, the document is in recents and keeps
      // the folder's document URI for reopening.
      final recents = await tester.runAsync(() => library.watchRecents().first);
      expect(recents!.single.displayName, 'Algebra.pdf');
      expect(recents.single.uri, inside.uri);
    });

    testWidgets('the name filter narrows a folder', (tester) async {
      folders.listings[null] = [
        folderEntry('calc', 'Cálculo.pdf'),
        folderEntry('phys', 'Physics.pdf'),
      ];
      await launch(tester);
      await addBooksFolder(tester);
      await tester.tap(find.text('Books'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Search by name'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'calc');
      await tester.pumpAndSettle();
      expect(find.text('Cálculo.pdf'), findsOneWidget);
      expect(find.text('Physics.pdf'), findsNothing);
    });

    testWidgets('a lost grant explains what to do', (tester) async {
      folders.listError = PdfAccessError.permissionLost;
      await launch(tester);
      await addBooksFolder(tester);
      await tester.tap(find.text('Books'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Access to this folder was lost'),
        findsOneWidget,
      );
    });

    testWidgets('removing a folder releases its grant', (tester) async {
      await launch(tester);
      await addBooksFolder(tester);
      await seeAll(tester, 'folders');
      await tester.tap(find.byTooltip('Show menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove from library'));
      await tester.pumpAndSettle();
      expect(find.text('Books'), findsNothing);
      expect(folders.released, [tree]);
    });
  });

  group('rename, move and delete (FR-FILE-011)', () {
    Future<void> menu(WidgetTester tester, String item) async {
      // The dashboard and full lists offer the same document menu.
      if (find.byTooltip('Show menu').evaluate().isEmpty) {
        await seeAll(tester, 'recents');
      }
      await tester.tap(find.byTooltip('Show menu').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text(item));
      await tester.pumpAndSettle();
    }

    testWidgets('renaming keeps the extension and the reading state', (
      tester,
    ) async {
      await launch(tester);
      await openPicked(tester, pdf(1, 'Calculus.pdf'));
      await closeReader(tester);
      await menu(tester, 'Rename');
      await tester.enterText(find.byType(TextField), 'Calculus II');
      await tester.pump();
      await tester.tap(find.widgetWithText(TextButton, 'Rename'));
      await tester.pumpAndSettle();

      expect(files.calls, ['rename content://provider/1 Calculus II.pdf']);
      expect(find.text('Calculus II.pdf'), findsOneWidget);
      expect(find.textContaining('p. 1 of 20'), findsOneWidget);
      final doc = (await tester.runAsync(() => library.watchRecents().first))!;
      expect(doc.single.uri, 'content://provider/1-renamed');
    });

    testWidgets('a rename that loses access says how to reopen', (
      tester,
    ) async {
      files.persists = false;
      await launch(tester);
      await openPicked(tester, pdf(1, 'Calculus.pdf'));
      await closeReader(tester);
      await menu(tester, 'Rename');
      await tester.enterText(find.byType(TextField), 'B');
      await tester.pump();
      await tester.tap(find.widgetWithText(TextButton, 'Rename'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('open it once with Open file'),
        findsOneWidget,
      );
      final doc = (await tester.runAsync(() => library.watchRecents().first))!;
      expect(doc.single.canReopen, isFalse);
    });

    testWidgets('deleting asks first, then leaves the library', (tester) async {
      await launch(tester);
      await openPicked(tester, pdf(1, 'Calculus.pdf'));
      await closeReader(tester);
      await menu(tester, 'Delete');
      expect(find.text('Delete “Calculus.pdf”?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(files.calls, isEmpty);
      expect(find.text('Calculus.pdf'), findsOneWidget);

      await menu(tester, 'Delete');
      await tester.tap(find.widgetWithText(TextButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(files.calls, ['delete content://provider/1']);
      expect(find.text('Calculus.pdf'), findsNothing);
    });

    testWidgets('a refused delete keeps the document and says why', (
      tester,
    ) async {
      files.error = DocumentFileError.unsupported;
      await launch(tester);
      await openPicked(tester, pdf(1, 'Calculus.pdf'));
      await closeReader(tester);
      await menu(tester, 'Delete');
      await tester.tap(find.widgetWithText(TextButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(
        find.text('This storage does not allow that for this file.'),
        findsOneWidget,
      );
      expect(find.text('Calculus.pdf'), findsOneWidget);
    });

    testWidgets('a file opened outside a library folder cannot be moved', (
      tester,
    ) async {
      await launch(tester);
      await openPicked(tester, pdf(1, 'Calculus.pdf'));
      await closeReader(tester);
      await seeAll(tester, 'recents');
      await tester.tap(find.byTooltip('Show menu'));
      await tester.pumpAndSettle();
      expect(find.text('Rename'), findsOneWidget);
      expect(find.text('Move'), findsNothing);
    });

    testWidgets('a folder PDF moves into a subfolder picked level by level', (
      tester,
    ) async {
      // Opened through the folder, the document keeps its folder URI.
      final calc = PlatformPdf(
        leaseId: 2,
        uri: '$tree/document/calc',
        displayName: 'Calculus.pdf',
        path: pdf(2, '').path,
        persistedRead: true,
        persistedWrite: true,
      );
      folders.listings[null] = [
        folderEntry('calc', 'Calculus.pdf'),
        folderEntry('sem', 'Semester 1', dir: true),
      ];
      folders.listings['sem'] = [folderEntry('w1', 'Week 1', dir: true)];
      documents.persisted['$tree/document/calc'] = calc;

      await launch(tester);
      folders.picked = PlatformFolder(treeUri: tree, displayName: 'Books');
      await tester.tap(find.text('Add folder'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Books'));
      await tester.pumpAndSettle();
      // Open it once, so it is in recents.
      await tester.tap(find.text('Calculus.pdf'));
      await tester.pumpAndSettle();
      await closeReader(tester);

      await menu(tester, 'Move');
      // The library folders are read from the database first.
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(find.text('Move to'), findsOneWidget);
      await tester.tap(find.text('Books'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Semester 1'));
      await tester.pumpAndSettle();
      expect(find.text('Week 1'), findsOneWidget);
      // Back goes up one level, not out of the picker.
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text('Semester 1'), findsOneWidget);
      await tester.tap(find.text('Semester 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Move here'));
      await tester.pumpAndSettle();

      expect(files.calls, ['move $tree/document/calc $tree sem']);
      final doc = (await tester.runAsync(() => library.watchRecents().first))!;
      expect(doc.single.uri, '$tree/document/sem%2Fcalc');
      expect(doc.single.canReopen, isTrue);
    });
  });

  group('selecting several documents (FR-FILE-011)', () {
    Future<void> openTwo(WidgetTester tester) async {
      await launch(tester);
      await openPicked(tester, pdf(1, 'Calculus.pdf'));
      await closeReader(tester);
      await openPicked(tester, pdf(2, 'Physics.pdf'));
      await closeReader(tester);
      await seeAll(tester, 'recents');
    }

    testWidgets(
      'long press selects, taps add, and one confirmation deletes all',
      (tester) async {
        await openTwo(tester);
        await tester.longPress(find.text('Calculus.pdf'));
        await tester.pumpAndSettle();
        expect(find.text('1 selected'), findsOneWidget);
        // While selecting, a tap selects instead of opening.
        await tester.tap(find.text('Physics.pdf'));
        await tester.pumpAndSettle();
        expect(find.byType(ReaderPage), findsNothing);
        expect(find.text('2 selected'), findsOneWidget);

        await tester.tap(find.byTooltip('Delete'));
        await tester.pumpAndSettle();
        expect(find.text('Delete 2 documents?'), findsOneWidget);
        await tester.tap(find.widgetWithText(TextButton, 'Delete'));
        await tester.pumpAndSettle();
        expect(files.calls, [
          'delete content://provider/1',
          'delete content://provider/2',
        ]);
        expect(find.text('Calculus.pdf'), findsNothing);
        expect(find.text('Physics.pdf'), findsNothing);
        expect(find.textContaining('selected'), findsNothing);
      },
    );

    testWidgets('a partly failed batch says how many were not changed', (
      tester,
    ) async {
      files.failing.add('content://provider/2');
      await openTwo(tester);
      await tester.longPress(find.text('Calculus.pdf'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Select all'));
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);
      await tester.tap(find.byTooltip('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(
        find.text('1 of 2 documents could not be changed.'),
        findsOneWidget,
      );
      expect(find.text('Calculus.pdf'), findsNothing);
      expect(find.text('Physics.pdf'), findsOneWidget);
    });

    testWidgets('back leaves selection mode first, then the full list', (
      tester,
    ) async {
      await openTwo(tester);
      await tester.longPress(find.text('Calculus.pdf'));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.textContaining('selected'), findsNothing);
      expect(find.text('Calculus.pdf'), findsOneWidget);

      await tester.longPress(find.text('Calculus.pdf'));
      await tester.pumpAndSettle();
      await backHome(tester);
      await backHome(tester);
      expect(find.textContaining('selected'), findsNothing);
      expect(find.text('Continue reading'.toUpperCase()), findsOneWidget);
    });

    testWidgets('removing a selection from recents keeps the files', (
      tester,
    ) async {
      await openTwo(tester);
      await tester.longPress(find.text('Calculus.pdf'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Physics.pdf'));
      await tester.pumpAndSettle();
      // Neither was opened from a library folder.
      expect(find.byTooltip('Move'), findsNothing);
      await tester.tap(find.byTooltip('Remove from recents'));
      await tester.pumpAndSettle();
      expect(find.text('Calculus.pdf'), findsNothing);
      expect(find.text('Physics.pdf'), findsNothing);
      expect(files.calls, isEmpty);
    });

    testWidgets(
      '#298 removing a mixed selection explains why unsaved documents stay',
      (tester) async {
        await tester.runAsync(() async {
          await seedRecent(1, 'Calculus.pdf', unsaved: true);
          await seedRecent(2, 'Physics.pdf', unsaved: true);
          await seedRecent(3, 'Algebra.pdf');
        });
        await launch(tester);
        await seeAll(tester, 'recents');

        await tester.longPress(find.text('Calculus.pdf'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Physics.pdf'));
        await tester.tap(find.text('Algebra.pdf'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Remove from recents'));
        await tester.pumpAndSettle();

        expect(find.text('Calculus.pdf'), findsOneWidget);
        expect(find.text('Physics.pdf'), findsOneWidget);
        expect(find.text('Algebra.pdf'), findsNothing);
        expect(
          find.text(
            '2 documents have unsaved changes. '
            'Save or discard them first to remove these documents from Recents.',
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets('PDFs selected in a folder move together to one folder', (
      tester,
    ) async {
      folders.listings[null] = [
        folderEntry('a', 'A.pdf'),
        folderEntry('b', 'B.pdf'),
        folderEntry('sem', 'Semester 1', dir: true),
      ];
      await launch(tester);
      folders.picked = PlatformFolder(treeUri: tree, displayName: 'Books');
      await tester.tap(find.text('Add folder'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Books'));
      await tester.pumpAndSettle();

      await tester.longPress(find.text('A.pdf'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Select all'));
      await tester.pumpAndSettle();
      // Folders are not selected.
      expect(find.text('2 selected'), findsOneWidget);
      await tester.tap(find.byTooltip('Move'));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Books'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Semester 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Move here'));
      await tester.pumpAndSettle();
      expect(files.calls, [
        'move $tree/document/a $tree sem',
        'move $tree/document/b $tree sem',
      ]);
      expect(find.textContaining('selected'), findsNothing);
    });
  });

  group('tabs (FR-FILE-007)', () {
    String shownTitle(WidgetTester tester) =>
        tester.widget<ReaderPage>(find.byType(ReaderPage)).title;

    Future<void> openBoth(WidgetTester tester) async {
      await launch(tester);
      await openPicked(tester, pdf(1, 'Calculus.pdf'));
      await closeReader(tester);
      await openPicked(tester, pdf(2, 'Physics.pdf'));
    }

    testWidgets('a document opened from home joins the open tabs', (
      tester,
    ) async {
      await openBoth(tester);
      expect(shownTitle(tester), 'Physics.pdf');
      expect(find.byTooltip('Close Calculus.pdf'), findsOneWidget);
      expect(find.byTooltip('Close Physics.pdf'), findsOneWidget);
      // Inactive tabs hold no document in the engine (NFR-PERF-006).
      expect(engine.openDocumentCount, 1);
    });

    testWidgets('switching back shows the tab where it was left', (
      tester,
    ) async {
      final first = pdf(1, 'Calculus.pdf');
      documents.persisted[first.uri] = first;
      final doc = await library.recordOpen(
        identity: 'id:${first.path}',
        displayName: first.displayName,
        uri: first.uri,
      );
      await library.saveState(doc.id, (
        page: 12,
        x: 0,
        y: 0,
        zoom: 1,
        rightToLeft: true,
      ), pageCount: 20);
      await launch(tester);
      await tester.tap(find.text('Calculus.pdf'));
      await tester.pumpAndSettle();
      await closeReader(tester);
      await openPicked(tester, pdf(2, 'Physics.pdf'));

      await tester.tap(find.text('Calculus.pdf'));
      await tester.pumpAndSettle();
      final reader = tester.widget<ReaderPage>(find.byType(ReaderPage));
      expect(reader.title, 'Calculus.pdf');
      expect(reader.initialPosition?.page, 12);
      expect(reader.initialRightToLeft, isTrue);
      expect(engine.openDocumentCount, 1);
    });

    testWidgets(
      'the tab shown last leads recents and Continue reading (#119)',
      (tester) async {
        await openBoth(tester);
        now = now.add(const Duration(minutes: 5));
        await tester.tap(
          find.descendant(
            of: find.byType(ReaderTabRow),
            matching: find.text('Calculus.pdf'),
          ),
        );
        await tester.pumpAndSettle();
        expect(shownTitle(tester), 'Calculus.pdf');

        await closeReader(tester);
        final card = find
            .ancestor(
              of: find.text('Continue reading'.toUpperCase()),
              matching: find.byType(InkWell),
            )
            .first;
        expect(
          find.descendant(of: card, matching: find.text('Calculus.pdf')),
          findsOneWidget,
        );
      },
    );

    testWidgets('opening an open document shows its tab, not a second one', (
      tester,
    ) async {
      await openBoth(tester);
      await closeReader(tester);
      await tester.tap(find.text('Calculus.pdf'));
      await tester.pumpAndSettle();
      expect(shownTitle(tester), 'Calculus.pdf');
      expect(find.byTooltip('Close Calculus.pdf'), findsOneWidget);
      // The extra lease from reopening went back at once.
      expect(documents.released, [1]);
    });

    testWidgets('closing tabs shows the one to the left, then home', (
      tester,
    ) async {
      await openBoth(tester);
      await tester.tap(find.byTooltip('Close Physics.pdf'));
      await tester.pumpAndSettle();
      expect(shownTitle(tester), 'Calculus.pdf');
      expect(documents.released, [2]);

      await tester.tap(find.byTooltip('Close Calculus.pdf'));
      await tester.pumpAndSettle();
      expect(find.byType(ReaderPage), findsNothing);
      expect(find.text('Open file'), findsOneWidget);
      expect(documents.released, [2, 1]);
    });

    testWidgets('a phone switches tabs from a grid', (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await openBoth(tester);
      expect(find.byType(ReaderTabRow), findsNothing);

      await tester.tap(find.byTooltip('2 open tabs'));
      await tester.pumpAndSettle();
      expect(find.byType(TabSwitcher), findsOneWidget);
      await tester.tap(find.text('Calculus.pdf'));
      await tester.pumpAndSettle();
      expect(shownTitle(tester), 'Calculus.pdf');

      await tester.tap(find.byTooltip('2 open tabs'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Close Physics.pdf'));
      await tester.pumpAndSettle();
      expect(find.text('Physics.pdf'), findsNothing);
      expect(documents.released, [2]);
    });

    testWidgets('open tabs are saved for the next start', (tester) async {
      await openBoth(tester);
      final saved = (await tester.runAsync(library.openTabs))!;
      expect(saved.documents.map((d) => d.displayName), [
        'Calculus.pdf',
        'Physics.pdf',
      ]);
      expect(saved.active, 1);
    });

    testWidgets('saved tabs come back after a restart, each reopened', (
      tester,
    ) async {
      final first = pdf(1, 'Calculus.pdf');
      final second = pdf(2, 'Physics.pdf');
      documents.persisted[first.uri] = first;
      documents.persisted[second.uri] = second;
      final ids = <int>[];
      for (final p in [first, second]) {
        final doc = await library.recordOpen(
          identity: 'id:${p.path}',
          displayName: p.displayName,
          uri: p.uri,
        );
        ids.add(doc.id);
      }
      await library.saveOpenTabs(ids, active: 0);

      await launch(tester);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(shownTitle(tester), 'Calculus.pdf');
      expect(find.byTooltip('Close Physics.pdf'), findsOneWidget);
      // Only the shown tab's file was reopened.
      expect(engine.openDocumentCount, 1);

      await tester.tap(find.text('Physics.pdf'));
      await tester.pumpAndSettle();
      expect(shownTitle(tester), 'Physics.pdf');
    });

    testWidgets('a saved tab whose file is gone closes and says so', (
      tester,
    ) async {
      final gone = pdf(1, 'Gone.pdf');
      final doc = await library.recordOpen(
        identity: 'id:${gone.path}',
        displayName: gone.displayName,
        uri: gone.uri,
      );
      await library.saveOpenTabs([doc.id], active: 0);

      await launch(tester);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(find.byType(ReaderPage), findsNothing);
      expect(find.textContaining('no longer be opened'), findsOneWidget);
      final recents = (await tester.runAsync(
        () => library.watchRecents().first,
      ))!;
      expect(recents.single.canReopen, isFalse);
    });
  });

  group('annotation save controls', () {
    final save = find.byKey(const ValueKey('reader-save'));
    final dot = find.byKey(const ValueKey('tab-unsaved'));
    final more = find.byKey(const ValueKey('reader-more'));
    final copy = find.text('Save a copy…');
    final autosaveItem = find.ancestor(
      of: find.text('Autosave'),
      matching: find.byWidgetPredicate(
        (widget) => widget is CheckedPopupMenuItem<Object?>,
      ),
    );
    late Directory directory;
    late File original;
    late SettingsController settings;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('reader-save-');
      original = await File('${directory.path}/book.pdf')
          .writeAsString('original');
      settings = SettingsController(MemorySettingsStore());
      engine.saveFile = (document, path) async {
        final annotations = await engine.annotations(document, 0);
        final contents = annotations.map((annotation) => annotation.id).join();
        File(path).writeAsStringSync(contents);
        return Saved(contents.length);
      };
    });

    tearDown(() async {
      settings.dispose();
      await directory.delete(recursive: true);
    });

    Future<void> settleIo(WidgetTester tester) async {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pumpAndSettle();
    }

    Future<void> finish(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await settleIo(tester);
    }

    PlatformPdf book({bool saf = false, int signatures = 0}) {
      engine.documents[original.path] = FakeDocument(
        pages: const [FakePage()],
        signatureCount: signatures,
      );
      return PlatformPdf(
        leaseId: 3,
        uri: saf ? 'content://provider/book' : original.uri.toString(),
        displayName: 'Book.pdf',
        path: original.path,
        persistedRead: true,
        persistedWrite: true,
      );
    }

    Future<void> launchBook(WidgetTester tester, PlatformPdf book) async {
      tester.view
        ..physicalSize = const Size(1280, 800)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await launch(tester, settings: settings);
      await openPicked(tester, book);
      await settleIo(tester);
    }

    Future<void> edit(WidgetTester tester) async {
      final session = tester
          .widget<ReaderView>(find.byType(ReaderView))
          .controller
          .annotationSession!;
      await session.apply(
        AddAnnotations([
          TextMarkup(
            id: 'new-highlight',
            pageIndex: 0,
            kind: MarkupKind.highlight,
            quads: [PdfQuad.fromRect(const PdfRect(10, 10, 20, 20))],
            byDoxa: true,
          ),
        ]),
      );
      await tester.pumpAndSettle();
    }

    Future<bool> menuAutosave(WidgetTester tester) async {
      await tester.tap(more);
      await tester.pumpAndSettle();
      return tester.widget<CheckedPopupMenuItem<Object?>>(autosaveItem).checked;
    }

    testWidgets(
      '#279 FR-SAVE-001 manual Save writes the original and clears the indicators',
      (tester) async {
        final picked = book();
        final row = await library.recordOpen(
          identity: 'id:${picked.path}',
          uri: picked.uri,
          displayName: picked.displayName,
        );
        await library.setAutosave(row.id, false);
        await launchBook(tester, picked);
        expect(save, findsNothing);
        expect(dot, findsNothing);

        await edit(tester);
        await tester.pump(AnnotationSession.quietPeriod);
        await settleIo(tester);
        expect(engine.saveLog, isEmpty);
        expect(original.readAsStringSync(), 'original');
        expect(save, findsOneWidget);
        expect(dot, findsOneWidget);

        await tester.runAsync(() => tester.tap(save));
        await tester.pumpAndSettle();
        await settleIo(tester);
        expect(engine.saveLog.map((entry) => entry.$2), [original.path]);
        expect(original.readAsStringSync(), 'new-highlight');
        expect(save, findsNothing);
        expect(dot, findsNothing);
        await finish(tester);
      },
    );

    testWidgets(
      '#279 FR-SAVE-001 dirty tabs show indicators only with autosave off',
      (tester) async {
        await launchBook(tester, book());
        await edit(tester);
        expect(save, findsNothing);
        expect(dot, findsNothing);
        expect(engine.saveLog, isEmpty);

        expect(await menuAutosave(tester), isTrue);
        await tester.tap(autosaveItem);
        await tester.pumpAndSettle();
        expect(save, findsOneWidget);
        expect(dot, findsOneWidget);

        tester.view.physicalSize = const Size(400, 800);
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('1 open tab'));
        await tester.pumpAndSettle();
        expect(find.byType(TabSwitcher), findsOneWidget);
        expect(dot, findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        expect(await menuAutosave(tester), isFalse);
        await tester.tap(autosaveItem);
        await tester.pumpAndSettle();
        expect(save, findsNothing);
        await tester.tap(find.byTooltip('1 open tab'));
        await tester.pumpAndSettle();
        expect(dot, findsNothing);
        expect(engine.saveLog, isEmpty);
        await finish(tester);
      },
    );

    testWidgets(
      '#279 FR-SAVE-001 the saved document choice overrides the global default on reopen',
      (tester) async {
        final first = book();
        settings.update(settings.value.copyWith(annotationAutosave: false));
        await launchBook(tester, first);
        final rows = (await tester.runAsync(
          () => library.watchRecents().first,
        ))!;
        final row = rows.single;
        expect(row.autosave, isNull);
        expect(await menuAutosave(tester), isFalse);
        await tester.tap(autosaveItem);
        await tester.pumpAndSettle();
        expect(
          (await tester.runAsync(() => library.documentById(row.id)))!.autosave,
          isTrue,
        );

        await tester.tap(find.byTooltip('Close Book.pdf'));
        await tester.pumpAndSettle();
        await openPicked(tester, first);
        await settleIo(tester);
        expect(await menuAutosave(tester), isTrue);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await closeReader(tester);

        final other = File('${directory.path}/other.pdf')
          ..writeAsStringSync('other');
        engine.documents[other.path] = const FakeDocument(pages: [FakePage()]);
        await openPicked(
          tester,
          PlatformPdf(
            leaseId: 4,
            uri: other.uri.toString(),
            displayName: 'Other.pdf',
            path: other.path,
            persistedRead: true,
            persistedWrite: true,
          ),
        );
        expect(await menuAutosave(tester), isFalse);
        await finish(tester);
      },
    );

    for (final (name, signatures, message) in [
      ('signed', 1, 'digitally signed'),
      ('read-only', 0, 'This PDF cannot be changed'),
    ]) {
      _SavePlatform install() {
        final previous = DoxaPlatformPlatform.instance;
        addTearDown(() => DoxaPlatformPlatform.instance = previous);
        final platform = _SavePlatform(directory)..writable = signatures != 0;
        return DoxaPlatformPlatform.instance = platform;
      }

      testWidgets('FR-FILE-010 autosave on a $name PDF says why and saves a '
          'copy from the message', (tester) async {
        final platform = install();
        await launchBook(tester, book(saf: true, signatures: signatures));
        final id = (await tester.runAsync(() => library.watchRecents().first))!
            .single
            .id;
        await edit(tester);
        await tester.pump(AnnotationSession.quietPeriod);
        await settleIo(tester);
        expect(find.textContaining(message), findsOneWidget);
        expect(engine.saveLog, isEmpty);

        await tester.tap(find.text('Save a copy'));
        for (var turn = 0; turn < 5; turn++) {
          await settleIo(tester);
        }
        expect(find.text('Copy saved'), findsOneWidget);
        expect(
          File('${directory.path}/export.pdf').readAsStringSync(),
          'new-highlight',
        );
        expect(platform.writeBacks, isEmpty);
        expect(original.readAsStringSync(), 'original');
        expect(await tester.runAsync(() => library.journalFor(id)), isNull);
        await finish(tester);
      });

      testWidgets('FR-FILE-010 closing an edited $name PDF offers a copy '
          'instead of Save', (tester) async {
        final platform = install();
        await launchBook(tester, book(saf: true, signatures: signatures));
        await edit(tester);
        final workspace = find.byType(ReaderWorkspace);
        final tabs = tester.widget<ReaderWorkspace>(workspace).tabs;
        var finished = false;
        final closing = tabs
            .requestClose(tester.element(workspace), tabs.activeIndex)
            .then((_) => finished = true);
        await tester.pumpAndSettle();
        expect(find.textContaining(message), findsOneWidget);
        expect(find.text('Save'), findsNothing);
        await tester.tap(copy);
        await tester.pumpAndSettle();
        for (var turn = 0; !finished && turn < 5; turn++) {
          await settleIo(tester);
        }
        expect(finished, isTrue, reason: 'The close request must finish');
        await closing;
        expect(platform.copies, hasLength(1));
        expect(find.byType(ReaderPage), findsNothing);
        expect(original.readAsStringSync(), 'original');
        await finish(tester);
      });
    }

    for (final cancel in [false, true]) {
      testWidgets(
        cancel
            ? '#279 FR-SAVE-005 cancelling the copy picker keeps the tab and journal'
            : '#279 FR-SAVE-005 closing with Save a copy exports the edits and clears the journal',
        (tester) async {
          final previous = DoxaPlatformPlatform.instance;
          final platform = _SavePlatform(directory)..cancel = cancel;
          DoxaPlatformPlatform.instance = platform;
          addTearDown(() => DoxaPlatformPlatform.instance = previous);

          settings.update(settings.value.copyWith(annotationAutosave: false));
          await launchBook(tester, book(saf: true));
          final rows = (await tester.runAsync(
            () => library.watchRecents().first,
          ))!;
          final id = rows.single.id;
          await edit(tester);
          final journal = await tester.runAsync(() => library.journalFor(id));
          expect(journal, isNotNull);

          final workspace = find.byType(ReaderWorkspace);
          final tabs = tester.widget<ReaderWorkspace>(workspace).tabs;
          final context = tester.element(workspace);
          var finished = false;
          final closing = tabs
              .requestClose(context, tabs.activeIndex)
              .then((_) => finished = true);
          await tester.pumpAndSettle();
          expect(find.text('Unsaved changes'), findsOneWidget);
          await tester.tap(copy);
          await tester.pumpAndSettle();
          // Staging creation and cleanup each cross from real I/O back to
          // the widget test's fake clock.
          for (var turn = 0; !finished && turn < 5; turn++) {
            await settleIo(tester);
          }
          expect(finished, isTrue, reason: 'The close request must finish');
          await closing;

          final [(path, name)] = platform.copies;
          expect(name, 'Book.pdf');
          expect(path, isNot(original.path));
          expect(engine.saveLog.map((entry) => entry.$2), [path]);
          expect(platform.writeBacks, isEmpty);
          expect(original.readAsStringSync(), 'original');
          final after = await tester.runAsync(() => library.journalFor(id));
          final exported = File('${directory.path}/export.pdf');
          await tester.pumpAndSettle();
          if (cancel) {
            expect(exported.existsSync(), isFalse);
            expect(find.byType(ReaderPage), findsOneWidget);
            expect(save, findsOneWidget);
            expect(dot, findsOneWidget);
            expect(after, journal);
            final commands = await tester.runAsync(
              () => library.journalCommands(after!),
            );
            expect(commands, hasLength(1));
          } else {
            expect(find.byType(ReaderPage), findsNothing);
            expect(after, isNull);
            expect(exported.readAsStringSync(), 'new-highlight');
          }
          await finish(tester);
        },
      );
    }
  });

  group('last read label (FR-BOOK-002)', () {
    late AppLocalizations l10n;

    setUpAll(() async {
      l10n = await AppLocalizations.delegate.load(const Locale('en'));
    });

    test('counts calendar days, not 24-hour periods', () {
      final morning = DateTime(2026, 11, 26, 8);
      expect(lastReadLabel(l10n, DateTime(2026, 11, 26, 7), morning), 'today');
      expect(
        lastReadLabel(l10n, DateTime(2026, 11, 25, 23, 50), morning),
        'yesterday',
      );
      expect(
        lastReadLabel(l10n, DateTime(2026, 11, 23, 9), morning),
        '3 days ago',
      );
    });

    test('shows a date from a week on', () {
      final label = lastReadLabel(
        l10n,
        DateTime(2026, 11, 2),
        DateTime(2026, 11, 26),
      );
      expect(label, contains('2026'));
    });
  });
}
