// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:doxa_core/doxa_core.dart';
import 'package:drift/drift.dart';

import '../annotate/annotation_tools.dart';
import '../reader/reader_geometry.dart';
import 'library_database.dart';

/// Where the reader was in a document (FR-VIEW-006): a zero-based page and
/// a point of it as fractions of the page size, the zoom, and the
/// per-document right-to-left page order (FR-VIEW-019).
typedef ReadingState = ({
  int page,
  double x,
  double y,
  double zoom,
  bool rightToLeft,
});

/// A document as the library lists it.
final class LibraryDocument {
  LibraryDocument._(DocumentRow row, {this.hasUnsavedChanges = false})
    : id = row.id,
      identity = row.identity,
      uri = row.uri,
      displayName = row.displayName,
      pageCount = row.pageCount,
      favorite = row.favorite,
      autosave = row.autosave,
      lastOpenedAt = row.lastOpenedAt,
      state = (
        page: row.page,
        x: row.pageX,
        y: row.pageY,
        zoom: row.zoom,
        rightToLeft: row.rightToLeft,
      );

  final bool hasUnsavedChanges;
  final int id;
  final String identity;

  /// See [Documents.uri].
  final String? uri;
  final String displayName;
  final int pageCount;
  final bool favorite;

  /// See [Documents.autosave].
  final bool? autosave;
  final DateTime lastOpenedAt;
  final ReadingState state;

  /// Reading progress from 0 to 1 (FR-BOOK-002): the share of pages up to
  /// and including the current one. Zero before the first open.
  double get progress =>
      pageCount == 0 ? 0 : ((state.page + 1) / pageCount).clamp(0, 1);

  bool get canReopen => uri != null;
}

/// The library's documents: recents, favorites and reading state
/// (issue #50). Every method is safe to call from the UI isolate; drift
/// runs the queries on its own isolate.
final class LibraryRepository implements PresetStore {
  LibraryRepository(this._db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final LibraryDatabase _db;
  final DateTime Function() _clock;

  /// Records that the document with [identity] was opened from [uri], and
  /// returns it with its saved reading state. The document is listed in
  /// recents again even if the user removed it before.
  ///
  /// A known document keeps its row, so its state and favorite survive a
  /// rename or a move. A null [uri] keeps the last reopenable location.
  Future<LibraryDocument> recordOpen({
    required String identity,
    required String displayName,
    String? uri,
    String? journalLocation,
    int? recoveryDocumentId,
  }) {
    return _db.transaction(() async {
      final now = _clock();
      final pending = recoveryDocumentId == null
          ? await journalAt(journalLocation ?? uri)
          : await journalFor(recoveryDocumentId);
      final existing = await (_db.select(
        _db.documents,
      )..where((d) => d.identity.equals(identity))).getSingleOrNull();
      if (pending == null && existing == null) {
        final id = await _db
            .into(_db.documents)
            .insert(
              DocumentsCompanion.insert(
                identity: identity,
                displayName: displayName,
                uri: Value(uri),
                lastOpenedAt: now,
                zoom: const Value(fitReadingZoom),
              ),
            );
        return _byId(id);
      }
      await (_db.update(
        _db.documents,
      )..where((d) => d.id.equals(pending?.documentId ?? existing!.id))).write(
        DocumentsCompanion(
          displayName: Value(displayName),
          uri: uri == null ? const Value.absent() : Value(uri),
          inRecents: const Value(true),
          lastOpenedAt: Value(now),
        ),
      );
      return _byId(pending?.documentId ?? existing!.id);
    });
  }

  Future<LibraryDocument> _byId(int id) async => LibraryDocument._(
    await (_db.select(
      _db.documents,
    )..where((d) => d.id.equals(id))).getSingle(),
  );

  /// Saves where the reader is in document [id], and its page count.
  Future<void> saveState(int id, ReadingState state, {int? pageCount}) =>
      (_db.update(_db.documents)..where((d) => d.id.equals(id))).write(
        DocumentsCompanion(
          page: Value(state.page),
          pageX: Value(state.x),
          pageY: Value(state.y),
          zoom: Value(state.zoom),
          rightToLeft: Value(state.rightToLeft),
          pageCount: pageCount == null
              ? const Value.absent()
              : Value(pageCount),
        ),
      );

  /// Recent documents, most recently opened first (FR-FILE-004).
  Stream<List<LibraryDocument>> watchRecents() => _watch(
    (d) => d.inRecents.equals(true) | d.id.isInQuery(_pendingJournalIds),
  );

  /// Favorite documents, most recently opened first (FR-FILE-005).
  Stream<List<LibraryDocument>> watchFavorites() =>
      _watch((d) => d.favorite.equals(true));

  Stream<List<LibraryDocument>> _watch(
    Expression<bool> Function($DocumentsTable d) filter,
  ) {
    final query = _db.select(_db.documents)
      ..where(filter)
      ..orderBy([
        (d) => OrderingTerm.desc(d.lastOpenedAt),
        (d) => OrderingTerm.desc(d.id),
      ]);
    final pending = _pendingJournalIds;
    final unsaved = _db.documents.id.isInQuery(pending);
    final joined = query.join([])..addColumns([unsaved]);
    return joined.watch().map(
      (rows) => [
        for (final row in rows)
          LibraryDocument._(
            row.readTable(_db.documents),
            hasUnsavedChanges: row.read(unsaved) ?? false,
          ),
      ],
    );
  }

  BaseSelectStatement<TypedResult> get _pendingJournalIds =>
      _db.selectOnly(_db.journalEntries)
        ..addColumns([_db.journalEntries.sessionId]);

  /// Records document [id] as read now, for example when its tab is shown
  /// again: it moves to the top of recents and of "Continue reading"
  /// (FR-FILE-004, FR-BOOK-002).
  Future<void> markRead(int id) =>
      (_db.update(_db.documents)..where((d) => d.id.equals(id))).write(
        DocumentsCompanion(
          inRecents: const Value(true),
          lastOpenedAt: Value(_clock()),
        ),
      );

  /// The favorite state of one document, or null once it is deleted.
  Stream<bool?> watchFavorite(int id) =>
      (_db.select(_db.documents)..where((d) => d.id.equals(id)))
          .watchSingleOrNull()
          .map((row) => row?.favorite)
          .distinct();

  Future<void> setFavorite(int id, bool favorite) =>
      (_db.update(_db.documents)..where((d) => d.id.equals(id))).write(
        DocumentsCompanion(favorite: Value(favorite)),
      );

  /// The bookmarks for a library document (FR-BOOK-001), in page order.
  Stream<List<BookmarkRow>> watchBookmarks(int documentId) =>
      (_db.select(_db.bookmarks)
            ..where((b) => b.documentId.equals(documentId))
            ..orderBy([(b) => OrderingTerm.asc(b.pageIndex)]))
          .watch();

  /// Adds a bookmark if the page does not already have one.
  Future<void> addBookmark(int documentId, int pageIndex, {String? name}) => _db
      .into(_db.bookmarks)
      .insert(
        BookmarksCompanion.insert(
          documentId: documentId,
          pageIndex: pageIndex,
          name: Value(name),
          createdAt: _clock(),
        ),
        onConflict: DoNothing(),
      );

  /// Set the name to null to keep the bookmark without a name.
  Future<void> renameBookmark(int documentId, int pageIndex, String? name) =>
      (_db.update(_db.bookmarks)..where(
            (b) =>
                b.documentId.equals(documentId) & b.pageIndex.equals(pageIndex),
          ))
          .write(BookmarksCompanion(name: Value(name)));

  Future<void> deleteBookmark(int documentId, int pageIndex) =>
      (_db.delete(_db.bookmarks)..where(
            (b) =>
                b.documentId.equals(documentId) & b.pageIndex.equals(pageIndex),
          ))
          .go();

  /// Moves the bookmarks and saved reading position of [documentId] after
  /// pages were inserted or removed in it (FR-NOTE-005, ADR-0019 decision 4).
  /// Each page goes to `shift(page)`; a bookmark whose page was removed is
  /// deleted, and a reading position whose page was removed moves to the
  /// nearest page before it that exists, or 0, keeping its point in the page.
  /// Call it after pages change in the open document, and with the inverse
  /// shift when unsaved page changes are discarded.
  Future<void> shiftPages(int documentId, int? Function(int page) shift) =>
      _db.transaction(() async {
        final document = await (_db.select(
          _db.documents,
        )..where((d) => d.id.equals(documentId))).getSingleOrNull();
        if (document == null) return;

        final bookmarks =
            await (_db.select(_db.bookmarks)
                  ..where((b) => b.documentId.equals(documentId))
                  ..orderBy([(b) => OrderingTerm.asc(b.pageIndex)]))
                .get();
        final moved = <BookmarksCompanion>[];
        var bookmarksChanged = false;
        for (final bookmark in bookmarks) {
          final page = shift(bookmark.pageIndex);
          if (page != bookmark.pageIndex) bookmarksChanged = true;
          if (page == null) continue;
          moved.add(
            BookmarksCompanion.insert(
              documentId: documentId,
              pageIndex: page,
              name: Value(bookmark.name),
              createdAt: bookmark.createdAt,
            ),
          );
        }
        if (bookmarksChanged) {
          await (_db.delete(
            _db.bookmarks,
          )..where((b) => b.documentId.equals(documentId))).go();
          await _db.batch((batch) => batch.insertAll(_db.bookmarks, moved));
        }

        final page = nearestPage(document.page, shift);
        if (page != document.page) {
          await (_db.update(_db.documents)
                ..where((d) => d.id.equals(documentId)))
              .write(DocumentsCompanion(page: Value(page)));
        }
      });

  /// The bookmarks on note pages that were taken away, for when a redo or a
  /// discarded removal brings the pages back while the app runs.
  final _removedBookmarks = <int, List<(int, List<BookmarkRow>)>>{};

  /// Applies the page changes among [commands] to the bookmarks and the
  /// reading position of [documentId].
  Future<void> _movePages(int documentId, List<AnnotationCommand> commands) =>
      _db.transaction(() async {
        final removed = _removedBookmarks[documentId] ??= [];
        for (final step in commands.expand(commandSteps)) {
          if (!movesPages(step)) continue;
          if (step case RemovePages(:final index, :final pages)) {
            removed.add((
              index,
              await (_db.select(_db.bookmarks)..where(
                    (b) =>
                        b.documentId.equals(documentId) &
                        b.pageIndex.isBetweenValues(
                          index,
                          index + pages.length - 1,
                        ),
                  ))
                  .get(),
            ));
          }
          await shiftPages(documentId, (page) => shiftPage(step, page));
          if (step case InsertPages(:final index)
              when removed.isNotEmpty && removed.last.$1 == index) {
            final (_, bookmarks) = removed.removeLast();
            await _db.batch(
              (batch) => batch.insertAll(
                _db.bookmarks,
                bookmarks,
                mode: InsertMode.insertOrIgnore,
              ),
            );
          }
        }
      });

  /// Whether document [id] saves its annotations on its own; null follows
  /// the app's setting (#279).
  Future<void> setAutosave(int id, bool? autosave) =>
      (_db.update(_db.documents)..where((d) => d.id.equals(id))).write(
        DocumentsCompanion(autosave: Value(autosave)),
      );

  /// Hides document [id] from recents (FR-FILE-004). Its reading state is
  /// kept for the next time the file is opened.
  Future<void> removeFromRecents(int id) =>
      (_db.update(_db.documents)..where((d) => d.id.equals(id))).write(
        const DocumentsCompanion(inRecents: Value(false)),
      );

  /// Forgets that document [id] can be reopened from its location, for
  /// example after its grant was lost or the file was deleted elsewhere.
  Future<void> forgetLocation(int id) =>
      (_db.update(_db.documents)..where((d) => d.id.equals(id))).write(
        const DocumentsCompanion(uri: Value(null)),
      );

  /// Records that the file the library reopens from [uri] was renamed or
  /// moved (FR-FILE-011): it now opens from [newUri] under [displayName].
  /// A null [newUri] means it can no longer be reopened from here. The
  /// reading state and favorite stay.
  Future<void> relocate(
    String uri, {
    required String? newUri,
    required String displayName,
  }) => _db.transaction(() async {
    await (_db.update(_db.documents)..where((d) => d.uri.equals(uri))).write(
      DocumentsCompanion(uri: Value(newUri), displayName: Value(displayName)),
    );
    await (_db.update(
      _db.journalSessions,
    )..where((s) => s.location.equals(journalLocationOf(uri)))).write(
      JournalSessionsCompanion(
        location: newUri == null
            ? const Value.absent()
            : Value(journalLocationOf(newUri)),
        displayName: Value(displayName),
      ),
    );
  });

  /// Forgets the documents opened from [uri] once the file was deleted
  /// (FR-FILE-011), and returns their identities so their thumbnails can be
  /// deleted too.
  Future<List<String>> forgetDeleted(String uri) => _db.transaction(() async {
    final rows = await (_db.select(
      _db.documents,
    )..where((d) => d.uri.equals(uri))).get();
    await (_db.update(
          _db.documents,
        )..where((d) => d.uri.equals(uri) & d.id.isInQuery(_pendingJournalIds)))
        .write(const DocumentsCompanion(uri: Value(null)));
    await (_db.delete(_db.documents)..where((d) => d.uri.equals(uri))).go();
    return [for (final row in rows) row.identity];
  });

  /// Saved tool presets by tool name and slot (FR-INK-009). A row whose
  /// style is not a JSON object is skipped.
  @override
  Future<Map<(String, int), Map<String, Object?>>> readPresets() async {
    final rows = await _db.select(_db.presets).get();
    return {
      for (final row in rows) (row.tool, row.slot): ?_jsonObject(row.style),
    };
  }

  @override
  Future<void> writePreset(String tool, int slot, Map<String, Object?> style) =>
      _db
          .into(_db.presets)
          .insertOnConflictUpdate(
            PresetsCompanion.insert(
              tool: tool,
              slot: slot,
              style: jsonEncode(style),
            ),
          );

  /// Colour labels by colour, 0xRRGGBB (FR-MARK-011), as they change.
  @override
  Stream<Map<int, String>> watchColourLabels() => _db
      .select(_db.colourLabels)
      .watch()
      .map((rows) => {for (final row in rows) row.colour: row.label});

  /// Names [colour] (its alpha is ignored); a null, empty or blank [label]
  /// removes its name. Surrounding whitespace is trimmed.
  @override
  Future<void> setColourLabel(int colour, String? label) async {
    final rgb = colour & 0xFFFFFF;
    final name = label?.trim();
    if (name == null || name.isEmpty) {
      await (_db.delete(
        _db.colourLabels,
      )..where((row) => row.colour.equals(rgb))).go();
      return;
    }
    await _db
        .into(_db.colourLabels)
        .insertOnConflictUpdate(
          ColourLabelsCompanion.insert(colour: Value(rgb), label: name),
        );
  }

  /// The user's own text stamps (FR-NOTE-006), oldest first: by when they
  /// were added, then by insertion order.
  @override
  Stream<List<String>> watchCustomStamps() {
    final query = _db.select(_db.customStamps)
      ..orderBy([
        (s) => OrderingTerm.asc(s.addedAt),
        (s) => OrderingTerm.asc(s.rowId),
      ]);
    return query.watch().map((rows) => [for (final row in rows) row.stampText]);
  }

  /// Adds a text stamp (FR-NOTE-006). Surrounding whitespace is trimmed; a
  /// blank [text] throws [ArgumentError]. A text already there is left as
  /// it is, keeping its place.
  @override
  Future<void> addCustomStamp(String text) async {
    final stamp = text.trim();
    if (stamp.isEmpty) {
      throw ArgumentError.value(text, 'text', 'A stamp cannot be blank');
    }
    await _db
        .into(_db.customStamps)
        .insert(
          CustomStampsCompanion.insert(
            stampText: stamp,
            addedAt: _clock().millisecondsSinceEpoch ~/ 1000,
          ),
          onConflict: DoNothing(),
        );
  }

  /// Removes a text stamp (FR-NOTE-006). Surrounding whitespace is trimmed;
  /// removing a text that is not there does nothing.
  @override
  Future<void> removeCustomStamp(String text) => (_db.delete(
    _db.customStamps,
  )..where((row) => row.stampText.equals(text.trim()))).go();

  static Map<String, Object?>? _jsonObject(String text) {
    try {
      final value = jsonDecode(text);
      return value is Map<String, Object?> ? value : null;
    } on FormatException {
      return null;
    }
  }
}

final class LibraryFolder {
  LibraryFolder._(LibraryFolderRow row)
    : id = row.id,
      treeUri = row.treeUri,
      displayName = row.displayName;

  final int id;
  final String treeUri;
  final String displayName;
}

/// The folders the user added to the library (FR-FILE-006).
extension LibraryFoldersRepository on LibraryRepository {
  /// Folders by name.
  Stream<List<LibraryFolder>> watchFolders() {
    final query = _db.select(_db.folders)
      ..orderBy([
        (f) => OrderingTerm.asc(f.displayName.collate(Collate.noCase)),
        (f) => OrderingTerm.asc(f.id),
      ]);
    return query.watch().map(
      (rows) => [for (final row in rows) LibraryFolder._(row)],
    );
  }

  /// Adds a folder; adding the same folder again only updates its name.
  Future<void> addFolder({
    required String treeUri,
    required String displayName,
  }) => _db
      .into(_db.folders)
      .insert(
        FoldersCompanion.insert(
          treeUri: treeUri,
          displayName: displayName,
          addedAt: _clock(),
        ),
        onConflict: DoUpdate(
          (_) => FoldersCompanion(displayName: Value(displayName)),
          target: [_db.folders.treeUri],
        ),
      );

  /// Removes a folder from the library; its files are not touched.
  Future<void> removeFolder(int id) =>
      (_db.delete(_db.folders)..where((f) => f.id.equals(id))).go();
}

/// The documents open in tabs, kept across restarts (FR-FILE-007).
extension OpenTabsRepository on LibraryRepository {
  /// Replaces the saved tabs with [documentIds], left to right, the one at
  /// [active] shown.
  Future<void> saveOpenTabs(List<int> documentIds, {required int active}) =>
      _db.transaction(() async {
        await _db.delete(_db.openTabs).go();
        await _db.batch(
          (batch) => batch.insertAll(_db.openTabs, [
            for (final (i, id) in documentIds.indexed)
              OpenTabsCompanion.insert(
                documentId: Value(id),
                position: i,
                active: Value(i == active),
              ),
          ]),
        );
      });

  /// The saved tabs, left to right, and which one was shown. Documents that
  /// are gone or can no longer be reopened are left out.
  Future<({List<LibraryDocument> documents, int active})> openTabs() async {
    final query = _db.select(_db.openTabs).join([
      innerJoin(
        _db.documents,
        _db.documents.id.equalsExp(_db.openTabs.documentId),
      ),
    ])..orderBy([OrderingTerm.asc(_db.openTabs.position)]);
    final documents = <LibraryDocument>[];
    var active = 0;
    for (final row in await query.get()) {
      final document = LibraryDocument._(row.readTable(_db.documents));
      if (!document.canReopen) continue;
      if (row.readTable(_db.openTabs).active) active = documents.length;
      documents.add(document);
    }
    return (documents: documents, active: active);
  }
}

/// Where the thumbnails of the library's documents are kept.
final class ThumbnailStore {
  ThumbnailStore(this.directory);

  final String directory;

  File fileFor(String identity) => File('$directory/$identity.png');

  /// Writes [png] atomically, so a reader never sees half a file.
  Future<void> write(String identity, List<int> png) async {
    final file = fileFor(identity);
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.tmp');
    await temp.writeAsBytes(png, flush: true);
    await temp.rename(file.path);
  }

  /// Deletes the thumbnail of a document whose file was deleted.
  Future<void> delete(String identity) async {
    final file = fileFor(identity);
    if (await file.exists()) await file.delete();
  }
}

/// The journal stores file paths and SAF content URIs.
String journalLocationOf(String location) {
  final uri = Uri.tryParse(location);
  return uri?.scheme == 'file' ? uri!.toFilePath() : location;
}

/// Durable applied commands, in their original order (FR-SAVE-003).
extension AnnotationJournalRepository on LibraryRepository {
  Future<JournalSessionRow?> journalFor(int id) =>
      (_db.select(_db.journalSessions)..where(
            (s) =>
                s.documentId.equals(id) &
                s.documentId.isInQuery(_pendingJournalIds),
          ))
          .getSingleOrNull();

  Future<JournalSessionRow?> journalAt(String? location) async {
    if (location == null) return null;
    return (_db.select(_db.journalSessions)
          ..where(
            (s) =>
                s.location.equals(journalLocationOf(location)) &
                s.documentId.isInQuery(_pendingJournalIds),
          )
          ..orderBy([(s) => OrderingTerm.desc(s.startedAt)])
          ..limit(1))
        .getSingleOrNull();
  }

  Future<List<AnnotationCommand>> journalCommands(
    JournalSessionRow session,
  ) async {
    if (session.format != 1) {
      throw const FormatException('Unknown journal format');
    }
    final rows =
        await (_db.select(_db.journalEntries)
              ..where((e) => e.sessionId.equals(session.documentId))
              ..orderBy([(e) => OrderingTerm.asc(e.sequence)]))
            .get();
    return [
      for (final row in rows)
        AnnotationCommand.fromJson(jsonDecode(row.command)),
    ];
  }

  /// Logs [command]. The library describes the file with its journal, so the
  /// bookmarks and the reading position move in the same transaction.
  Future<void> appendJournal(
    JournalSessionsCompanion session,
    AnnotationCommand command,
  ) => _db.transaction(() async {
    await _writeJournal(session, [command]);
    if (movesPages(command)) {
      await _movePages(session.documentId.value, [command]);
    }
  });

  /// Logs [commands] instead of what was there. With [movePages], the
  /// library did not know their page changes yet.
  Future<void> replaceJournal(
    JournalSessionsCompanion session,
    List<AnnotationCommand> commands, {
    bool movePages = false,
  }) => _db.transaction(() async {
    await discardJournal(session.documentId.value);
    await _writeJournal(session, commands);
    if (movePages && commands.any(movesPages)) {
      await _movePages(session.documentId.value, commands);
    }
  });

  Future<void> _writeJournal(
    JournalSessionsCompanion session,
    List<AnnotationCommand> commands,
  ) async {
    final id = session.documentId.value;
    await _db
        .into(_db.journalSessions)
        .insert(session, mode: InsertMode.insertOrIgnore);
    final entries = _db.journalEntries;
    final latest =
        await (_db.select(entries)
              ..where((e) => e.sessionId.equals(id))
              ..orderBy([(e) => OrderingTerm.desc(e.sequence)])
              ..limit(1))
            .getSingleOrNull();
    var sequence = latest?.sequence ?? 0;
    for (final command in commands) {
      await _db
          .into(entries)
          .insert(
            JournalEntriesCompanion.insert(
              sessionId: id,
              sequence: ++sequence,
              command: jsonEncode(command.toJson()),
            ),
          );
    }
  }

  Future<void> discardJournal(int id) => _db.transaction(() async {
    await (_db.delete(
      _db.journalEntries,
    )..where((e) => e.sessionId.equals(id))).go();
    await (_db.delete(
      _db.journalSessions,
    )..where((s) => s.documentId.equals(id))).go();
  });

  /// Forgets the unsaved changes of [id]. Where they had moved pages, the
  /// bookmarks and the reading position go back to the file's own pages, and
  /// the result says where each page went (FR-NOTE-005).
  Future<int? Function(int page)?> discardChanges(int id) =>
      _db.transaction(() async {
        final session = await journalFor(id);
        if (session == null) return null;
        final undo = [
          for (final command in (await journalCommands(session)).reversed)
            if (movesPages(command)) command.inverse(),
        ];
        await discardJournal(id);
        if (undo.isEmpty) return null;
        final group = CommandGroup(undo);
        int? shift(int page) => shiftPage(group, page);
        await _movePages(id, undo);
        return shift;
      });

  /// The library document [id], or null when it is gone.
  Future<LibraryDocument?> documentById(int id) async {
    final row = await (_db.select(
      _db.documents,
    )..where((d) => d.id.equals(id))).getSingleOrNull();
    return row == null ? null : LibraryDocument._(row);
  }

  /// The file of [id] holds its kept original again (FR-SAVE-006): it
  /// takes the original's [identity], and changes logged for the replaced
  /// version are dropped.
  Future<void> restoredOriginal(int id, String identity) async {
    await discardChanges(id);
    await completeAnnotationSave(id, identity);
  }

  Future<void> completeAnnotationSave(int id, String identity) =>
      _db.transaction(() async {
        await discardJournal(id);
        final changed =
            await (_db.update(_db.documents)..where((d) => d.id.equals(id)))
                .write(DocumentsCompanion(identity: Value(identity)));
        if (changed != 1) throw StateError('Library document is missing');
      });
}
