// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_pdf/features/library/document_identity.dart';
import 'package:doxa_pdf/features/library/library_database.dart';
import 'package:doxa_pdf/features/library/library_repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late LibraryDatabase db;
  late LibraryRepository library;
  var now = DateTime(2026, 11, 26, 9);

  setUp(() {
    db = LibraryDatabase.memory();
    now = DateTime(2026, 11, 26, 9);
    library = LibraryRepository(db, clock: () => now);
  });
  tearDown(() => db.close());

  Future<LibraryDocument> open(
    String identity, {
    String name = 'Book.pdf',
    String? uri = 'content://book',
  }) {
    now = now.add(const Duration(minutes: 1));
    return library.recordOpen(identity: identity, displayName: name, uri: uri);
  }

  test(
    '#279 FR-SAVE-001 a document autosave choice can return to the default',
    () async {
      final document = await open('a');
      for (final choice in [false, true, null]) {
        await library.setAutosave(document.id, choice);
        expect((await library.documentById(document.id))!.autosave, choice);
      }
    },
  );

  const state = (page: 41, x: 0.25, y: 0.5, zoom: 2.0, rightToLeft: true);

  group('bookmarks (FR-BOOK-001)', () {
    test(
      'named and unnamed bookmarks persist across database reopening',
      () async {
        final dir = await Directory.systemTemp.createTemp(
          'doxa_bookmarks_test',
        );
        addTearDown(() => dir.delete(recursive: true));
        final disk = LibraryDatabase.inDirectory(dir.path);
        final original = LibraryRepository(disk, clock: () => now);
        late final int id;
        try {
          final document = await original.recordOpen(
            identity: 'book',
            displayName: 'Book.pdf',
          );
          id = document.id;
          await original.addBookmark(id, 7, name: 'Review');
          await original.addBookmark(id, 2);
          await original.addBookmark(id, 7);
        } finally {
          await disk.close();
        }

        final reopened = LibraryDatabase.inDirectory(dir.path);
        addTearDown(reopened.close);
        final rows = await LibraryRepository(reopened).watchBookmarks(id).first;
        expect(rows.map((row) => (row.pageIndex, row.name)), [
          (2, null),
          (7, 'Review'),
        ]);
        expect(rows.last.createdAt, now);
      },
    );

    test('a file rename keeps bookmarks with its document identity', () async {
      final dir = await Directory.systemTemp.createTemp('doxa_bookmarks_test');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/Book.pdf');
      await file.writeAsBytes([1, 2, 3]);
      final first = await open(
        await documentIdentity(file.path),
        uri: file.uri.toString(),
      );
      await library.addBookmark(first.id, 4, name: 'Review');

      final renamed = await file.rename('${dir.path}/Renamed.pdf');
      final again = await open(
        await documentIdentity(renamed.path),
        name: 'Renamed.pdf',
        uri: renamed.uri.toString(),
      );
      final rows = await library.watchBookmarks(again.id).first;
      expect(rows.map((row) => (row.pageIndex, row.name)), [(4, 'Review')]);
    });

    test('deleting a document removes only its bookmarks', () async {
      final removed = await open('a', uri: 'content://books/a');
      final kept = await open('b', uri: 'content://books/b');
      await library.addBookmark(removed.id, 4);
      await library.addBookmark(kept.id, 4);

      await library.forgetDeleted(removed.uri!);

      expect(await library.watchBookmarks(removed.id).first, isEmpty);
      expect((await library.watchBookmarks(kept.id).first).single.pageIndex, 4);
    });
  });

  group('page shifts (FR-NOTE-005, ADR-0019)', () {
    NotePage notePage() =>
        NotePage(width: 600, height: 800, style: NotePageStyle.blank);

    test('bookmarks on neighbouring pages shift by 1 and by 2', () async {
      final doc = await open('a');
      for (var page = 0; page < 4; page++) {
        await library.addBookmark(doc.id, page, name: 'Page $page');
      }

      final byOne = InsertPages(index: 0, pages: [notePage()]);
      await library.shiftPages(doc.id, byOne.shiftPage);
      var rows = await library.watchBookmarks(doc.id).first;
      expect(rows.map((row) => (row.pageIndex, row.name)), [
        (1, 'Page 0'),
        (2, 'Page 1'),
        (3, 'Page 2'),
        (4, 'Page 3'),
      ]);

      await library.shiftPages(doc.id, byOne.inverse().shiftPage);
      final byTwo = InsertPages(index: 0, pages: [notePage(), notePage()]);
      await library.shiftPages(doc.id, byTwo.shiftPage);
      rows = await library.watchBookmarks(doc.id).first;
      expect(rows.map((row) => (row.pageIndex, row.name)), [
        (2, 'Page 0'),
        (3, 'Page 1'),
        (4, 'Page 2'),
        (5, 'Page 3'),
      ]);
    });

    test('removing a bookmarked page deletes its bookmark only', () async {
      final doc = await open('a');
      for (var page = 0; page < 4; page++) {
        await library.addBookmark(doc.id, page, name: 'Page $page');
      }

      final remove = RemovePages(index: 1, pages: [notePage()]);
      await library.shiftPages(doc.id, remove.shiftPage);
      final rows = await library.watchBookmarks(doc.id).first;
      expect(rows.map((row) => (row.pageIndex, row.name)), [
        (0, 'Page 0'),
        (1, 'Page 2'),
        (2, 'Page 3'),
      ]);
    });

    test(
      'insertion then removal gives back the same named bookmarks',
      () async {
        final doc = await open('a');
        await library.addBookmark(doc.id, 0, name: 'Intro');
        now = now.add(const Duration(minutes: 1));
        await library.addBookmark(doc.id, 3, name: 'Conclusion');
        final before = await library.watchBookmarks(doc.id).first;

        final insert = InsertPages(index: 1, pages: [notePage(), notePage()]);
        await library.shiftPages(doc.id, insert.shiftPage);
        expect(
          (await library.watchBookmarks(doc.id).first).map(
            (row) => (row.pageIndex, row.name),
          ),
          [(0, 'Intro'), (5, 'Conclusion')],
        );

        await library.shiftPages(doc.id, insert.inverse().shiftPage);
        final after = await library.watchBookmarks(doc.id).first;
        expect(
          after.map((row) => (row.pageIndex, row.name, row.createdAt)),
          before.map((row) => (row.pageIndex, row.name, row.createdAt)),
        );
      },
    );

    test(
      'the reading position moves with inserted and removed pages',
      () async {
        final doc = await open('a');
        const at = (page: 2, x: 0.25, y: 0.75, zoom: 2.0, rightToLeft: true);
        await library.saveState(doc.id, at, pageCount: 10);

        final insert = InsertPages(index: 0, pages: [notePage()]);
        await library.shiftPages(doc.id, insert.shiftPage);
        expect((await library.documentById(doc.id))!.state, (
          page: 3,
          x: 0.25,
          y: 0.75,
          zoom: 2.0,
          rightToLeft: true,
        ));

        await library.shiftPages(doc.id, insert.inverse().shiftPage);
        expect((await library.documentById(doc.id))!.state, at);
      },
    );

    test(
      'a removed reading position goes to the previous page, or 0',
      () async {
        final doc = await open('a');
        const at = (page: 3, x: 0.25, y: 0.75, zoom: 2.0, rightToLeft: true);
        await library.saveState(doc.id, at, pageCount: 10);
        final remove = RemovePages(index: 2, pages: [notePage(), notePage()]);
        await library.shiftPages(doc.id, remove.shiftPage);
        expect((await library.documentById(doc.id))!.state, (
          page: 1,
          x: 0.25,
          y: 0.75,
          zoom: 2.0,
          rightToLeft: true,
        ));

        final first = await open('b', uri: 'content://books/b');
        await library.saveState(first.id, (
          page: 0,
          x: 0.5,
          y: 0.5,
          zoom: 1.0,
          rightToLeft: false,
        ), pageCount: 5);
        final removeFirst = RemovePages(index: 0, pages: [notePage()]);
        await library.shiftPages(first.id, removeFirst.shiftPage);
        expect((await library.documentById(first.id))!.state, (
          page: 0,
          x: 0.5,
          y: 0.5,
          zoom: 1.0,
          rightToLeft: false,
        ));
      },
    );

    test('leaves other documents untouched', () async {
      final a = await open('a', uri: 'content://books/a');
      final b = await open('b', uri: 'content://books/b');
      await library.addBookmark(a.id, 1, name: 'A');
      await library.addBookmark(b.id, 1, name: 'B');
      const stateB = (page: 1, x: 0.1, y: 0.2, zoom: 1.5, rightToLeft: true);
      await library.saveState(a.id, (
        page: 1,
        x: 0.0,
        y: 0.0,
        zoom: 1.0,
        rightToLeft: false,
      ), pageCount: 5);
      await library.saveState(b.id, stateB, pageCount: 5);

      final insert = InsertPages(index: 0, pages: [notePage(), notePage()]);
      await library.shiftPages(a.id, insert.shiftPage);

      expect((await library.watchBookmarks(a.id).first).single.pageIndex, 3);
      final bBookmarks = await library.watchBookmarks(b.id).first;
      expect(bBookmarks.single.pageIndex, 1);
      expect(bBookmarks.single.name, 'B');
      expect((await library.documentById(b.id))!.state, stateB);
    });

    test('the bookmark stream emits the shifted state once', () async {
      final doc = await open('a');
      for (var page = 0; page < 4; page++) {
        await library.addBookmark(doc.id, page, name: 'Page $page');
      }
      final seen = <List<(int, String?)>>[];
      final subscription = library
          .watchBookmarks(doc.id)
          .listen(
            (rows) =>
                seen.add([for (final row in rows) (row.pageIndex, row.name)]),
          );
      addTearDown(subscription.cancel);
      await pumpEventQueue();
      expect(seen, [
        [(0, 'Page 0'), (1, 'Page 1'), (2, 'Page 2'), (3, 'Page 3')],
      ]);

      final insert = InsertPages(index: 0, pages: [notePage()]);
      await library.shiftPages(doc.id, insert.shiftPage);
      await pumpEventQueue();
      expect(seen, [
        [(0, 'Page 0'), (1, 'Page 1'), (2, 'Page 2'), (3, 'Page 3')],
        [(1, 'Page 0'), (2, 'Page 1'), (3, 'Page 2'), (4, 'Page 3')],
      ]);
    });

    test('a shift that changes nothing writes nothing', () async {
      final doc = await open('a');
      await library.addBookmark(doc.id, 2, name: 'Two');
      await library.saveState(doc.id, (
        page: 1,
        x: 0.5,
        y: 0.5,
        zoom: 1.0,
        rightToLeft: false,
      ));
      var bookmarkEvents = 0;
      var documentEvents = 0;
      final bookmarksSubscription = library
          .watchBookmarks(doc.id)
          .listen((_) => bookmarkEvents++);
      final recentsSubscription = library.watchRecents().listen(
        (_) => documentEvents++,
      );
      addTearDown(bookmarksSubscription.cancel);
      addTearDown(recentsSubscription.cancel);
      await pumpEventQueue();
      expect(bookmarkEvents, 1);
      expect(documentEvents, 1);

      await library.shiftPages(doc.id, (page) => page);
      await pumpEventQueue();
      expect(bookmarkEvents, 1);
      expect(documentEvents, 1);
    });
  });

  group('colour labels (FR-MARK-011)', () {
    test('are set, renamed and removed', () async {
      await library.setColourLabel(0xE03131, 'Definition');
      expect(await library.watchColourLabels().first, {0xE03131: 'Definition'});

      await library.setColourLabel(0xE03131, 'Exam');
      expect(await library.watchColourLabels().first, {0xE03131: 'Exam'});

      await library.setColourLabel(0xE03131, null);
      expect(await library.watchColourLabels().first, isEmpty);
    });

    test('a blank label removes the name', () async {
      await library.setColourLabel(0x1C7ED6, 'Doubt');
      await library.setColourLabel(0x1C7ED6, '   ');
      expect(await library.watchColourLabels().first, isEmpty);
    });

    test('surrounding whitespace is trimmed', () async {
      await library.setColourLabel(0x2F9E44, '  Exam\t');
      expect(await library.watchColourLabels().first, {0x2F9E44: 'Exam'});
    });

    test(
      'alpha is ignored, so 0xFFE03131 and 0xE03131 are one colour',
      () async {
        await library.setColourLabel(0xFFE03131, 'Definition');
        await library.setColourLabel(0xE03131, 'Exam');
        expect(await library.watchColourLabels().first, {0xE03131: 'Exam'});
      },
    );

    test('the stream emits the new map after each change', () async {
      final expected = <Map<int, String>>[
        {},
        {0xE03131: 'Definition'},
        {0xE03131: 'Exam'},
      ];
      var seen = 0;
      final initial = Completer<void>();
      final done = Completer<void>();
      final subscription = library.watchColourLabels().listen((labels) {
        expect(labels, expected[seen]);
        seen++;
        if (seen == 1) initial.complete();
        if (seen == expected.length) done.complete();
      });
      addTearDown(subscription.cancel);

      await initial.future;
      await library.setColourLabel(0xE03131, 'Definition');
      await library.setColourLabel(0xE03131, 'Exam');
      await done.future;
      expect(seen, expected.length);
    });

    test('labels survive closing and reopening the database file', () async {
      final dir = await Directory.systemTemp.createTemp('doxa_labels_test');
      addTearDown(() => dir.delete(recursive: true));
      final disk = LibraryDatabase.inDirectory(dir.path);
      try {
        final original = LibraryRepository(disk, clock: () => now);
        await original.setColourLabel(0xE03131, 'Definition');
        await original.setColourLabel(0x1C7ED6, 'Exam');
      } finally {
        await disk.close();
      }

      final reopened = LibraryDatabase.inDirectory(dir.path);
      addTearDown(reopened.close);
      expect(await LibraryRepository(reopened).watchColourLabels().first, {
        0xE03131: 'Definition',
        0x1C7ED6: 'Exam',
      });
    });
  });

  group('custom stamps (FR-NOTE-006)', () {
    test('are added, trimmed and kept in insertion order', () async {
      await library.addCustomStamp('  Review  ');
      now = now.add(const Duration(seconds: 1));
      await library.addCustomStamp('Exam');
      expect(await library.watchCustomStamps().first, ['Review', 'Exam']);
    });

    test('a blank text throws', () async {
      await expectLater(library.addCustomStamp('   '), throwsArgumentError);
      expect(await library.watchCustomStamps().first, isEmpty);
    });

    test('a duplicate keeps one copy and its place', () async {
      await library.addCustomStamp('Review');
      now = now.add(const Duration(seconds: 1));
      await library.addCustomStamp('Exam');
      now = now.add(const Duration(seconds: 1));
      await library.addCustomStamp(' Review ');
      expect(await library.watchCustomStamps().first, ['Review', 'Exam']);
    });

    test('equal seconds keep insertion order', () async {
      await library.addCustomStamp('First');
      await library.addCustomStamp('Second');
      await library.addCustomStamp('Third');
      expect(await library.watchCustomStamps().first, [
        'First',
        'Second',
        'Third',
      ]);
    });

    test(
      'a stamp is removed, and removing a missing one does nothing',
      () async {
        await library.addCustomStamp('Review');
        await library.addCustomStamp('Exam');
        await library.removeCustomStamp('  Review ');
        expect(await library.watchCustomStamps().first, ['Exam']);
        await library.removeCustomStamp('Missing');
        expect(await library.watchCustomStamps().first, ['Exam']);
      },
    );

    test('the stream emits the new list after each change', () async {
      final expected = <List<String>>[
        [],
        ['Review'],
        ['Review', 'Exam'],
        ['Exam'],
      ];
      // Drift may fold quick changes into one: check the list after each.
      final seen = <List<String>>[];
      final subscription = library.watchCustomStamps().listen(seen.add);
      addTearDown(subscription.cancel);
      Future<void> settled() => pumpEventQueue();

      await settled();
      expect(seen.last, expected[0]);
      await library.addCustomStamp('Review');
      await settled();
      expect(seen.last, expected[1]);
      await library.addCustomStamp('Exam');
      await settled();
      expect(seen.last, expected[2]);
      await library.removeCustomStamp('Review');
      await settled();
      expect(seen.last, expected[3]);
    });

    test('stamps survive closing and reopening the database file', () async {
      final dir = await Directory.systemTemp.createTemp('doxa_stamps_test');
      addTearDown(() => dir.delete(recursive: true));
      final disk = LibraryDatabase.inDirectory(dir.path);
      try {
        final original = LibraryRepository(disk, clock: () => now);
        await original.addCustomStamp('Review');
        await original.addCustomStamp('Exam');
      } finally {
        await disk.close();
      }

      final reopened = LibraryDatabase.inDirectory(dir.path);
      addTearDown(reopened.close);
      expect(await LibraryRepository(reopened).watchCustomStamps().first, [
        'Review',
        'Exam',
      ]);
    });
  });

  group('reading state (FR-VIEW-006)', () {
    test('is restored on reopen', () async {
      final first = await open('a');
      expect(first.state.page, 0);
      await library.saveState(first.id, state, pageCount: 100);
      final again = await open('a');
      expect(again.state, state);
      expect(again.pageCount, 100);
    });

    test('survives a rename or move of the same file', () async {
      final first = await open('a');
      await library.saveState(first.id, state, pageCount: 100);
      await library.setFavorite(first.id, true);
      final moved = await open('a', name: 'Renamed.pdf', uri: 'content://x');
      expect(moved.id, first.id);
      expect(moved.state, state);
      expect(moved.favorite, isTrue);
      expect(moved.displayName, 'Renamed.pdf');
      expect(moved.uri, 'content://x');
    });

    test('a reopen without a location keeps the last one', () async {
      await open('a', uri: 'content://book');
      final again = await open('a', uri: null);
      expect(again.uri, 'content://book');
      expect(again.canReopen, isTrue);
    });
  });

  group('recents (FR-FILE-004, FR-BOOK-002)', () {
    test('lists the most recently opened first', () async {
      await open('a', name: 'A');
      await open('b', name: 'B');
      await open('a', name: 'A');
      final recents = await library.watchRecents().first;
      expect(recents.map((d) => d.displayName), ['A', 'B']);
    });

    test(
      'a removed document comes back, with its state, when opened',
      () async {
        final doc = await open('a');
        await library.saveState(doc.id, state, pageCount: 100);
        await library.removeFromRecents(doc.id);
        expect(await library.watchRecents().first, isEmpty);
        final again = await open('a');
        expect(again.state, state);
        expect((await library.watchRecents().first).single.id, doc.id);
      },
    );

    test('progress grows with the page and reaches 1 on the last', () async {
      final doc = await open('a');
      Future<double> progressAt(int page) async {
        await library.saveState(doc.id, (
          page: page,
          x: 0,
          y: 0,
          zoom: 1,
          rightToLeft: false,
        ), pageCount: 10);
        return (await library.watchRecents().first).single.progress;
      }

      final early = await progressAt(1);
      final late_ = await progressAt(5);
      expect(late_, greaterThan(early));
      expect(await progressAt(9), 1);
    });
  });

  group('favorites (FR-FILE-005)', () {
    test('list only favorites, and removing from recents keeps them', () async {
      final a = await open('a', name: 'A');
      await open('b', name: 'B');
      await library.setFavorite(a.id, true);
      await library.removeFromRecents(a.id);
      final favorites = await library.watchFavorites().first;
      expect(favorites.map((d) => d.displayName), ['A']);
    });
  });

  group('rename, move and delete (FR-FILE-011)', () {
    test('a renamed or moved file keeps its state and favorite', () async {
      final doc = await open('a', uri: 'content://t/1/document/a');
      await library.saveState(doc.id, state, pageCount: 100);
      await library.setFavorite(doc.id, true);
      await library.relocate(
        'content://t/1/document/a',
        newUri: 'content://t/1/document/b',
        displayName: 'Renamed.pdf',
      );
      final moved = (await library.watchFavorites().first).single;
      expect(moved.uri, 'content://t/1/document/b');
      expect(moved.displayName, 'Renamed.pdf');
      expect(moved.state, state);
    });

    test(
      'a file without a lasting grant afterwards cannot be reopened',
      () async {
        await open('a', uri: 'content://doc/1');
        await library.relocate(
          'content://doc/1',
          newUri: null,
          displayName: 'B.pdf',
        );
        final doc = (await library.watchRecents().first).single;
        expect(doc.canReopen, isFalse);
        expect(doc.displayName, 'B.pdf');
      },
    );

    test('a deleted file leaves the library, other files stay', () async {
      await open('a', uri: 'content://doc/1');
      await open('b', uri: 'content://doc/2');
      expect(await library.forgetDeleted('content://doc/1'), ['a']);
      final recents = await library.watchRecents().first;
      expect(recents.map((d) => d.identity), ['b']);
    });
  });

  group('open tabs (FR-FILE-007)', () {
    test('come back in order with the shown one', () async {
      final a = await open('a', uri: 'content://doc/a');
      final b = await open('b', uri: 'content://doc/b');
      await library.saveOpenTabs([b.id, a.id], active: 1);
      final tabs = await library.openTabs();
      expect(tabs.documents.map((d) => d.identity), ['b', 'a']);
      expect(tabs.active, 1);

      await library.saveOpenTabs([a.id], active: 0);
      expect((await library.openTabs()).documents.single.identity, 'a');
    });

    test('leave out documents that cannot be reopened or are gone', () async {
      final a = await open('a', uri: 'content://doc/a');
      final b = await open('b', uri: 'content://doc/b');
      final c = await open('c', uri: 'content://doc/c');
      await library.saveOpenTabs([a.id, b.id, c.id], active: 2);
      await library.forgetLocation(a.id);
      await library.forgetDeleted('content://doc/b');
      final tabs = await library.openTabs();
      expect(tabs.documents.map((d) => d.identity), ['c']);
      expect(tabs.active, 0);
    });
  });

  group('library folders (FR-FILE-006)', () {
    test('are listed by name, and adding one again renames it', () async {
      await library.addFolder(treeUri: 'content://t/2', displayName: 'zoology');
      await library.addFolder(
        treeUri: 'content://t/1',
        displayName: 'Articles',
      );
      await library.addFolder(treeUri: 'content://t/2', displayName: 'Biology');
      final folders = await library.watchFolders().first;
      expect(folders.map((f) => f.displayName), ['Articles', 'Biology']);
    });

    test('removing a folder keeps the documents opened from it', () async {
      await library.addFolder(treeUri: 'content://t/1', displayName: 'Books');
      await open('a', uri: 'content://t/1/document/a');
      final folder = (await library.watchFolders().first).single;
      await library.removeFolder(folder.id);
      expect(await library.watchFolders().first, isEmpty);
      expect(await library.watchRecents().first, hasLength(1));
    });
  });
}
