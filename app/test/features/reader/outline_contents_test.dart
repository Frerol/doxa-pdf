// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_engine/testing.dart';
import 'package:doxa_pdf/features/library/library_database.dart';
import 'package:doxa_pdf/features/library/library_repository.dart';
import 'package:doxa_pdf/features/reader/annotation_session.dart';
import 'package:doxa_pdf/features/reader/outline_contents.dart';
import 'package:doxa_pdf/features/reader/reader_controller.dart';
import 'package:doxa_pdf/l10n/gen/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'navigation_test.dart' show book, settle;
import 'test_images.dart';

/// Refuses outline edits, as the engine does for an encrypted document.
final class _Encrypted extends Fake implements PdfEngine {
  _Encrypted(this.inner);
  final FakePdfEngine inner;

  @override
  Future<List<OutlineNode>> outline(DocumentHandle document) =>
      inner.outline(document);

  @override
  Future<void> setOutline(DocumentHandle d, List<OutlineEntry>? entries) async {
    if (entries != null) {
      throw const PdfEngineException(EngineErrorKind.unsupportedEdit, 'x');
    }
  }
}

void main() {
  late LibraryDatabase db;
  late LibraryRepository library;

  late int documentId;
  AnnotationSession? open;

  setUp(() async {
    db = LibraryDatabase.memory();
    library = LibraryRepository(db);
    documentId = (await library.recordOpen(
      identity: 'book',
      displayName: 'book.pdf',
    )).id;
  });
  tearDown(() => db.close());

  /// Closes the session inside the test: its work runs on the test's clock.
  void testContents(String name, Future<void> Function(WidgetTester) body) =>
      testWidgets(name, (tester) async {
        try {
          await body(tester);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          unawaited(open?.dispose());
          open = null;
          await settle(tester);
        }
      });

  Future<AnnotationSession> show(
    WidgetTester tester, {
    FakeDocument? document,
    bool encrypted = false,
    ({String text, OutlineTarget target})? selected,
    List<LinkTarget>? followed,
  }) async {
    final engine = FakePdfEngine({'book.pdf': document ?? book()});
    final opened =
        await engine.open(const FileSource('book.pdf')) as DocumentOpened;
    final decoder = await FakeDecoder.create(tester);
    final controller = ReaderController(
      engine: engine,
      document: opened.handle,
      info: opened.info,
      decoder: decoder.call,
    )..resize(const Size(400, 600), 1);
    final session = AnnotationSession(
      library: library,
      documentId: documentId,
      location: 'file:///book.pdf',
      displayName: 'book.pdf',
      baseIdentity: 'book',
      path: 'book.pdf',
      engine: encrypted ? _Encrypted(engine) : engine,
      document: opened.handle,
      pageCount: opened.info.pageCount,
      annotations: controller.annotations,
      reloadPage: (_) {},
      onError: (error) => fail('$error'),
      autosave: false,
    );
    addTearDown(controller.dispose);
    open = session;
    controller.goToPage(4);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SizedBox(
            width: 320,
            child: OutlineContents(
              controller: controller,
              view: OutlineViewState(),
              session: session,
              selection: () => selected,
              onFollow: (followed ?? []).add,
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    return session;
  }

  List<String> titles(AnnotationSession session) => [
    for (final item in session.outline.value!) item.title,
  ];

  Future<void> startEditing(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Edit contents'));
    await settle(tester);
  }

  Future<void> choose(WidgetTester tester, String entry, String action) async {
    await tester.tap(find.text(entry));
    await settle(tester);
    await tester.tap(find.textContaining(action));
    await settle(tester);
  }

  testContents('FR-BOOK-003 a tap follows an entry while reading, and only the '
      'edit mode changes it', (tester) async {
    final followed = <LinkTarget>[];
    final session = await show(tester, followed: followed);
    await tester.tap(find.text('Preface'));
    expect(followed, hasLength(1));

    await startEditing(tester);
    await choose(tester, 'Preface', 'Rename');
    await tester.enterText(find.byType(TextField), 'Foreword');
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(followed, hasLength(1));
    expect(titles(session), ['Foreword', 'Chapter 1']);

    await choose(tester, 'Foreword', 'Set to current page (3)');
    expect(session.outline.value!.first.target?.page, 4);

    for (var i = 0; i < 2; i++) {
      unawaited(session.undo());
      await settle(tester);
    }
    await tester.tap(find.byTooltip('Done'));
    await settle(tester);
    await tester.tap(find.text('Preface'));
    expect(followed.last, const TypeMatcher<GoToTarget>());
    expect((followed.last as GoToTarget).destination, const PdfDestination(0));
  });

  testContents('FR-BOOK-003 deleting takes the entries below and offers undo', (
    tester,
  ) async {
    final session = await show(tester);
    final before = session.outline.value;
    await startEditing(tester);
    await choose(tester, 'Chapter 1', 'Delete');
    expect(titles(session), ['Preface']);
    expect(find.text('2 entries deleted'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await settle(tester);
    expect(session.outline.value, before);
  });

  for (final selected in [
    null,
    (text: 'A heading', target: (page: 1, x: null, y: 480.0)),
  ]) {
    testContents('FR-BOOK-003 a new entry leads to '
        '${selected == null ? 'the current page' : 'the selected text'}', (
      tester,
    ) async {
      final session = await show(tester, selected: selected);
      await startEditing(tester);
      await tester.tap(find.text('Add entry'));
      await settle(tester);
      await tester.tap(find.text('Save'));
      await settle(tester);
      if (selected == null) {
        final added = session.outline.value!.last;
        expect(added.title, 'Page 3');
        expect(added.target, (page: 4, x: null, y: 600.0));
      } else {
        final added = session.outline.value![1];
        expect(added.title, selected.text);
        expect(added.target, selected.target);
      }
    });
  }

  testContents('FR-BOOK-003 a document without contents can get its first '
      'entry', (tester) async {
    final session = await show(
      tester,
      document: FakeDocument(
        pages: [for (var i = 0; i < 6; i++) const FakePage()],
      ),
    );
    await startEditing(tester);
    await tester.tap(find.text('Add entry'));
    await settle(tester);
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(titles(session), ['Page 5']);
    expect(find.text('Page 5'), findsOneWidget);
  });

  testContents('FR-BOOK-003 the handle drags an entry onto the middle of '
      'another to nest it, and to an edge to order it', (tester) async {
    final session = await show(tester);
    await startEditing(tester);
    Future<void> drag(String id, String target, double at) async {
      final row = tester.getRect(find.byKey(ValueKey('outline-$target')));
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(ValueKey('outline-handle-$id'))),
      );
      await tester.pump();
      await gesture.moveTo(Offset(row.center.dx, row.top + 1));
      await tester.pump();
      await gesture.moveTo(Offset(row.center.dx, row.top + row.height * at));
      await tester.pump();
      await gesture.up();
      await settle(tester);
    }

    await drag('0', '1', 0.5);
    expect(titles(session), ['Chapter 1']);
    expect(session.outline.value!.single.children.map((i) => i.title), [
      'Section 1.1',
      'Preface',
    ]);
    // The branch opened to show it.
    expect(find.text('Preface'), findsOneWidget);

    await drag('0', '1', 0.1);
    expect(titles(session), ['Preface', 'Chapter 1']);

    // Not into its own branch.
    await drag('1', '1.0', 0.5);
    expect(titles(session), ['Preface', 'Chapter 1']);
  });

  testContents('FR-BOOK-003 an encrypted document says that its contents '
      'cannot be edited', (tester) async {
    final session = await show(tester, encrypted: true);
    await startEditing(tester);
    expect(find.textContaining('cannot be edited'), findsOneWidget);
    expect(find.byTooltip('Done'), findsNothing);
    expect(session.hasUnsavedChanges, isFalse);
  });
}
