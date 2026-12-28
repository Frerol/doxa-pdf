// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_engine/testing.dart';
import 'package:doxa_pdf/features/annotate/annotation_tools.dart';
import 'package:doxa_pdf/features/annotate/text_font.dart';
import 'package:doxa_pdf/features/library/library_database.dart';
import 'package:doxa_pdf/features/library/library_repository.dart';
import 'package:doxa_pdf/features/reader/annotation_session.dart';
import 'package:doxa_pdf/features/reader/reader_controller.dart';
import 'package:doxa_pdf/features/reader/reader_page.dart';
import 'package:doxa_pdf/features/reader/reader_view.dart';
import 'package:doxa_pdf/features/settings/app_settings.dart';
import 'package:doxa_pdf/l10n/gen/app_localizations.dart';
import 'package:drift/drift.dart' show DatabaseConnection, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/services.dart' show ByteData, FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../reader/test_images.dart';

const _source = FileSource('book.pdf');
const _identity = 'identity';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late LibraryDatabase db;
  late LibraryRepository library;

  setUpAll(() async {
    // Real letters: the test font is wider.
    for (final font in TextFont.values) {
      await (FontLoader(
        font.family,
      )..addFont(font.load().then(ByteData.sublistView))).load();
    }
  });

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

  /// The reader on one page whose text is "Doxa helps you study", with a
  /// session that takes annotations.
  Future<
    ({AnnotationSession session, AnnotationTools tools, FakePdfEngine engine})
  >
  open(
    WidgetTester tester, {
    List<FakePage>? pages,
    SettingsController? settings,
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
    final engine = FakePdfEngine({
      _source.path: FakeDocument(
        pages: pages ?? const [FakePage(text: 'Doxa helps you study')],
      ),
    });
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
          settings: settings,
          onAnnotationSession: (opened) => session = opened,
        ),
      ),
    );
    await tester.pumpAndSettle();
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

  final paste = find.byKey(const ValueKey('paste-menu'));

  Future<void> longPress(WidgetTester tester, Offset at) async {
    await tester.longPressAt(at);
    await settle(tester);
  }

  testWidgets("FR-INK-008 a finger's long press away from text offers Paste "
      'after a copy, without a tool; on text it selects the text', (
    tester,
  ) async {
    final (:session, :tools, engine: _) = await open(tester);
    final reader = readerOf(tester);
    final origin = tester.getTopLeft(find.byType(ReaderView));
    final empty = tester.getCenter(find.byType(ReaderView));

    await longPress(tester, empty);
    expect(paste, findsNothing, reason: 'nothing was copied');

    tools.clipboard = [
      TextNote(
        id: DoxaMarker.newId(),
        pageIndex: 0,
        at: const PdfPoint(10, 30),
        contents: 'Copied',
        byDoxa: true,
      ),
    ];
    await longPress(tester, empty);
    expect(paste, findsOneWidget);

    // On text the press belongs to the selection, and the offer goes.
    final text = (await tester.runAsync(
      () => reader.engine.pageText(reader.document, 0),
    ))!;
    final box = reader.documentRect(0, text.charBox(1)!)!;
    await longPress(
      tester,
      origin + (box.center - reader.offset) * reader.zoom,
    );
    expect(find.text('Copy'), findsOneWidget);
    expect(paste, findsNothing);

    await longPress(tester, empty);
    await tester.tap(paste);
    await settle(tester);
    expect(paste, findsNothing);
    final pasted = session.annotations
        .page(0)
        .values
        .whereType<TextNote>()
        .single;
    expect(pasted.contents, 'Copied');
    expect(tools.active, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });
}
