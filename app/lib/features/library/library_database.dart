// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';

import 'library_database.steps.dart';

part 'library_database.g.dart';

/// Documents the user has opened (docs/plan/03-architecture.md §7): where
/// they are, their reading state, and whether they are listed in recents
/// and favorites (FR-FILE-004, FR-FILE-005, FR-BOOK-002, FR-VIEW-006).
///
/// A row is keyed by the document's [identity], so renaming or moving the
/// file keeps its reading state. Annotations are never stored here: they
/// live in the PDF.
@DataClassName('DocumentRow')
class Documents extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// See `documentIdentity`.
  TextColumn get identity => text().unique()();

  /// Where to reopen the file: a `content:` URI with a persisted grant on
  /// Android, or a `file:` URI. Null when the file cannot be reopened
  /// (a shared file without a persistable grant).
  TextColumn get uri => text().nullable()();

  TextColumn get displayName => text()();

  /// Zero until the document has been opened once.
  IntColumn get pageCount => integer().withDefault(const Constant(0))();

  /// Reading position: a zero-based page and a point of it, as fractions
  /// of the page size, plus the zoom (see `ReadingState`).
  IntColumn get page => integer().withDefault(const Constant(0))();
  RealColumn get pageX => real().withDefault(const Constant(0))();
  RealColumn get pageY => real().withDefault(const Constant(0))();
  RealColumn get zoom => real().withDefault(const Constant(1))();

  /// Right-to-left page order is per document (FR-VIEW-019).
  BoolColumn get rightToLeft => boolean().withDefault(const Constant(false))();

  BoolColumn get favorite => boolean().withDefault(const Constant(false))();

  /// Whether annotations are saved into the file on their own (FR-SAVE-001,
  /// #279); null follows the app's setting.
  BoolColumn get autosave => boolean().nullable()();

  /// False once the user removes the document from recents. The row stays,
  /// so its reading state comes back if the file is opened again.
  BoolColumn get inRecents => boolean().withDefault(const Constant(true))();

  DateTimeColumn get lastOpenedAt => dateTime()();
}

/// Folders the user added to the library (FR-FILE-006), each a folder tree
/// with a persisted grant on Android.
@DataClassName('LibraryFolderRow')
class Folders extends Table {
  @override
  String get tableName => 'library_folders';

  IntColumn get id => integer().autoIncrement()();

  /// The tree URI the folder picker returned.
  TextColumn get treeUri => text().unique()();
  TextColumn get displayName => text()();
  DateTimeColumn get addedAt => dateTime()();
}

/// The documents open in tabs (FR-FILE-007), so they come back after a
/// restart. A row whose document is gone is ignored.
@DataClassName('OpenTabRow')
class OpenTabs extends Table {
  @override
  String get tableName => 'open_tabs';

  /// The document's [Documents.id].
  IntColumn get documentId => integer()();

  /// Left to right, from 0.
  IntColumn get position => integer()();

  /// The tab that was shown.
  BoolColumn get active => boolean().withDefault(const Constant(false))();

  @override
  Set<Column<Object>> get primaryKey => {documentId};
}

@DataClassName('JournalSessionRow')
class JournalSessions extends Table {
  IntColumn get documentId => integer()();
  TextColumn get location => text()();
  TextColumn get baseIdentity => text()();
  TextColumn get displayName => text()();
  DateTimeColumn get startedAt => dateTime()();
  IntColumn get format => integer().withDefault(const Constant(1))();

  @override
  Set<Column<Object>> get primaryKey => {documentId};
}

class JournalEntries extends Table {
  IntColumn get sessionId => integer().references(
    JournalSessions,
    #documentId,
    onDelete: KeyAction.cascade,
  )();
  IntColumn get sequence => integer()();
  TextColumn get command => text()();

  @override
  Set<Column<Object>> get primaryKey => {sessionId, sequence};
}

/// The annotation tools' presets (FR-INK-009, FR-ANNO-009): four per
/// tool, each slot a JSON style (`ToolPreset.toJson`). A tool without a row
/// for a slot uses its default preset.
@DataClassName('PresetRow')
class Presets extends Table {
  /// An `AnnotationTool` name.
  TextColumn get tool => text()();
  IntColumn get slot => integer()();
  TextColumn get style => text()();

  @override
  Set<Column<Object>> get primaryKey => {tool, slot};
}

/// Reader bookmarks (FR-BOOK-001), one per page of a library document.
@DataClassName('BookmarkRow')
class Bookmarks extends Table {
  IntColumn get documentId =>
      integer().references(Documents, #id, onDelete: KeyAction.cascade)();
  IntColumn get pageIndex => integer()();
  TextColumn get name => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {documentId, pageIndex};

  @override
  List<String> get customConstraints => ['CHECK (page_index >= 0)'];
}

/// Colour labels (FR-MARK-011): a name for a study colour, shared by all
/// documents.
@DataClassName('ColourLabelRow')
class ColourLabels extends Table {
  /// 0xRRGGBB, no alpha.
  IntColumn get colour => integer()();
  TextColumn get label => text()();

  @override
  Set<Column<Object>> get primaryKey => {colour};

  @override
  List<String> get customConstraints => [
    'CHECK (colour BETWEEN 0 AND 16777215)',
    'CHECK (length(trim(label)) > 0)',
  ];
}

/// The user's own text stamps (FR-NOTE-006), shared by all documents.
@DataClassName('CustomStampRow')
class CustomStamps extends Table {
  /// The stamp's text, trimmed.
  TextColumn get stampText => text()();

  /// When it was added, Unix seconds: the order the style panel shows.
  IntColumn get addedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {stampText};

  @override
  List<String> get customConstraints => [
    'CHECK (length(trim(stamp_text)) > 0)',
  ];
}

@DriftDatabase(
  tables: [
    Documents,
    Folders,
    OpenTabs,
    JournalSessions,
    JournalEntries,
    Presets,
    Bookmarks,
    ColourLabels,
    CustomStamps,
  ],
)
class LibraryDatabase extends _$LibraryDatabase {
  LibraryDatabase(super.executor);

  /// Opens the database file in [directory], on a background isolate.
  factory LibraryDatabase.inDirectory(String directory) => LibraryDatabase(
    NativeDatabase.createInBackground(
      File('$directory/library.sqlite'),
      setup: (db) {
        db.execute('PRAGMA journal_mode = WAL');
        db.execute('PRAGMA synchronous = NORMAL');
      },
    ),
  );

  /// A database in memory (tests).
  factory LibraryDatabase.memory() => LibraryDatabase(NativeDatabase.memory());

  /// Bump on every schema change, add a migration step, and run
  /// `dart run drift_dev make-migrations` in `app/` to save the new schema
  /// for the migration tests.
  @override
  int get schemaVersion => 9;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    beforeOpen: (_) => customStatement('PRAGMA foreign_keys = ON'),
    onUpgrade: stepByStep(
      from1To2: (m, schema) => m.createTable(schema.libraryFolders),
      from2To3: (m, schema) => m.createTable(schema.openTabs),
      from3To4: (m, schema) async {
        await m.createTable(schema.journalSessions);
        await m.createTable(schema.journalEntries);
      },
      from4To5: (m, schema) => m.createTable(schema.presets),
      from5To6: (m, schema) =>
          m.addColumn(schema.documents, schema.documents.autosave),
      from6To7: (m, schema) => m.createTable(schema.bookmarks),
      from7To8: (m, schema) => m.createTable(schema.colourLabels),
      from8To9: (m, schema) => m.createTable(schema.customStamps),
    ),
  );
}
