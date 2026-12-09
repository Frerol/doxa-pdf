// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_engine/testing.dart';
import 'package:doxa_pdf/features/annotate/annotation_tools.dart';
import 'package:doxa_pdf/features/library/library_database.dart';
import 'package:doxa_pdf/features/library/library_repository.dart';
import 'package:doxa_pdf/features/reader/reader_page.dart';
import 'package:doxa_pdf/features/reader/reader_tabs.dart';
import 'package:doxa_pdf/features/reader/reader_view.dart';
import 'package:doxa_pdf/l10n/gen/app_localizations.dart';
import 'package:drift/drift.dart' show DatabaseConnection, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _source = FileSource('book.pdf');
const _identity = 'identity';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late LibraryDatabase db;
  late LibraryRepository library;

  setUp(() async {
    db = LibraryDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    await db.select(db.documents).get();
    library = LibraryRepository(db);
  });

  tearDown(() => db.close());

  testWidgets('FR-FILE-007 an edited tab keeps its session, unsaved mark '
      'and undo history while the library is shown (#292)', (tester) async {
    tester.view
      ..physicalSize = const Size(1280, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final row = (await tester.runAsync(() async {
      final row = await library.recordOpen(
        identity: _identity,
        uri: File(_source.path).absolute.uri.toString(),
        displayName: 'Book.pdf',
      );
      await library.setAutosave(row.id, false);
      return row;
    }))!;
    final engine = FakePdfEngine({
      _source.path: const FakeDocument(
        pages: [FakePage(text: 'Doxa helps you study')],
      ),
    });
    final tools = AnnotationTools();
    addTearDown(tools.dispose);
    final tab = ReaderTab(
      key: _identity,
      title: row.displayName,
      source: _source,
      libraryId: row.id,
      journalLocation: row.uri,
      openedIdentity: _identity,
    );
    final tabs = ReaderTabs()..open(tab);
    final navigator = GlobalKey<NavigatorState>();

    // The library pushes the reader; going back pops it, as in the app.
    Future<void> showReader() async {
      unawaited(
        navigator.currentState!.push(
          MaterialPageRoute<void>(
            builder: (_) => ReaderWorkspace(
              tabs: tabs,
              tools: tools,
              library: library,
              engine: Future.value(engine),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: const Scaffold(body: Text('Library')),
      ),
    );
    await showReader();

    // An underline from the selection menu.
    final view = find.byType(ReaderView);
    final reader = tester.widget<ReaderView>(view).controller;
    final rect = reader.documentRect(0, const PdfRect(137, 706, 137, 706))!;
    await tester.longPressAt(
      tester.getTopLeft(view) + (rect.topLeft - reader.offset) * reader.zoom,
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('selection-bar')),
        matching: find.byTooltip('Underline'),
      ),
    );
    await tester.pumpAndSettle();
    final session = reader.annotationSession!;
    expect(tab.needsSave, isTrue);
    expect(session.canUndo, isTrue);

    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.text('Library'), findsOneWidget);
    expect(find.byType(ReaderPage), findsNothing);
    // The document stays open with its edits, not just in the journal.
    expect(engine.openDocumentCount, greaterThan(0));
    expect(tab.needsSave, isTrue);

    await showReader();
    expect(
      find.text('Restore the unsaved annotations in this PDF?'),
      findsNothing,
    );
    expect(find.byType(AlertDialog), findsNothing);
    final shown = tester.widget<ReaderView>(find.byType(ReaderView));
    expect(shown.controller.annotationSession, same(session));
    expect(tab.needsSave, isTrue);
    expect(session.canUndo, isTrue);

    // Closing the tab closes the kept document too.
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    tabs.close(0);
    await tester.pumpAndSettle();
    expect(engine.openDocumentCount, 0);
    tabs.dispose();
  });
}
