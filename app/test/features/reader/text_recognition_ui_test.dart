// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_engine/testing.dart';
import 'package:doxa_pdf/features/annotate/annotation_tools.dart';
import 'package:doxa_pdf/features/library/library_database.dart';
import 'package:doxa_pdf/features/library/library_repository.dart';
import 'package:doxa_pdf/features/reader/annotation_session.dart';
import 'package:doxa_pdf/features/reader/reader_page.dart';
import 'package:doxa_pdf/features/reader/reader_view.dart';
import 'package:doxa_pdf/l10n/gen/app_localizations.dart';
import 'package:drift/drift.dart' show DatabaseConnection, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'test_images.dart';

/// Finds one word in each page; with [hold], waits until stopped or let go.
final class _Recogniser implements OcrRecogniser {
  Completer<void>? hold;

  @override
  Future<List<OcrWord>> recognise(
    Uint8List pixels,
    int width,
    int height,
  ) async {
    await hold?.future;
    return [(text: 'word', left: 1, top: 1, width: 25, height: 15, turns: 0)];
  }

  @override
  void stop() => hold?.completeError(StateError('Stopped'));
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late LibraryDatabase db;
  late LibraryRepository library;
  late FakePdfEngine engine;
  late _Recogniser recogniser;
  late FileSource source;
  final l10n = lookupAppLocalizations(const Locale('en'));

  setUp(() async {
    // Writing the text checks that the file is still there.
    final directory = await Directory.systemTemp.createTemp('doxa-ocr-ui-');
    addTearDown(() => directory.delete(recursive: true));
    source = FileSource('${directory.path}/book.pdf');
    await File(source.path).writeAsString('%PDF-');
    db = LibraryDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    await db.select(db.documents).get();
    library = LibraryRepository(db);
    recogniser = _Recogniser();
  });

  tearDown(() => db.close());

  Future<AnnotationSession> open(
    WidgetTester tester,
    List<FakePage> pages, {
    AnnotationTools? tools,
  }) async {
    tester.view
      ..physicalSize = const Size(1280, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final row = (await tester.runAsync(
      () => library.recordOpen(
        identity: 'identity',
        uri: File(source.path).absolute.uri.toString(),
        displayName: 'Book.pdf',
      ),
    ))!;
    engine = FakePdfEngine({source.path: FakeDocument(pages: pages)});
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
          source: source,
          title: row.displayName,
          decoder: decoder.call,
          library: library,
          libraryId: row.id,
          journalLocation: row.uri,
          openedIdentity: 'identity',
          tools: tools,
          recogniser: () => recogniser,
          onAnnotationSession: (opened) => session = opened,
        ),
      ),
    );
    await tester.pumpAndSettle();
    session!.updateAutosave(false);
    return session!;
  }

  /// The job reads files (the font, the document's state), which the fake
  /// clock does not run.
  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(done(), isTrue);
  }

  Future<void> untilText(WidgetTester tester, String text) =>
      until(tester, () => find.text(text).evaluate().isNotEmpty);

  Future<void> openMenu(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('reader-more')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> choose(WidgetTester tester, String scope) async {
    await openMenu(tester);
    await tester.tap(find.text('${l10n.ocrRecognise}…'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text(scope));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('FR-UTIL-001 recognises the whole document, shows how far it '
      'is, and takes the text out again', (tester) async {
    final session = await open(tester, const [
      FakePage(),
      FakePage(text: 'Printed'),
      FakePage(),
    ]);
    await openMenu(tester);
    expect(find.text('${l10n.ocrRemove}…'), findsNothing);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();

    final hold = recogniser.hold = Completer<void>();
    await choose(tester, l10n.ocrWholeDocument);
    await untilText(tester, l10n.ocrProgress(1, 3));
    recogniser.hold = null;
    hold.complete();
    await untilText(tester, l10n.ocrDone(2));
    expect(find.byKey(const ValueKey('ocr-strip')), findsNothing);
    expect(engine.ocrWriteLog.single.$2.map((page) => page.pageIndex), [0, 2]);

    await tester.pumpAndSettle();
    await openMenu(tester);
    await tester.tap(find.text('${l10n.ocrRemove}…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.ocrRemoveAction));
    await untilText(tester, l10n.ocrRemoved);
    expect(await tester.runAsync(session.hasOcr), isFalse);
    await tester.pumpAndSettle();
    await openMenu(tester);
    expect(find.text('${l10n.ocrRemove}…'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-UTIL-001 Cancel in the strip stops the job', (tester) async {
    await open(tester, const [FakePage(), FakePage()]);
    recogniser.hold = Completer<void>();
    await choose(tester, l10n.ocrWholeDocument);
    await untilText(tester, l10n.ocrProgress(1, 2));
    await tester.tap(find.text(l10n.cancel));
    await untilText(tester, l10n.ocrCancelled);
    expect(find.byKey(const ValueKey('ocr-strip')), findsNothing);
    expect(engine.ocrWriteLog, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('ADR-0027 a page with visible text is refused', (tester) async {
    final session = await open(tester, const [FakePage(text: 'Printed')]);
    await choose(tester, l10n.ocrThisPage);
    await untilText(tester, l10n.ocrPageHasText);
    expect(session.ocrJob, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('ADR-0027 asks before replacing the invisible text of a page', (
    tester,
  ) async {
    final session = await open(tester, const [
      FakePage(text: 'Scanned', invisibleText: true),
    ]);
    await choose(tester, l10n.ocrThisPage);
    await untilText(tester, l10n.ocrAgainTitle);
    await tester.tap(find.text(l10n.cancel));
    await tester.pumpAndSettle();
    expect(session.ocrJob, isNull);

    await choose(tester, l10n.ocrThisPage);
    await untilText(tester, l10n.ocrAgainTitle);
    await tester.tap(find.text(l10n.ocrAgainAction));
    await untilText(tester, l10n.ocrDone(1));
    expect(engine.ocrWriteLog.single.$3, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-TEXT-007 the message about a page without text recognises '
      'that page', (tester) async {
    final tools = AnnotationTools();
    addTearDown(tools.dispose);
    await open(tester, const [FakePage(), FakePage()], tools: tools);
    await tester.tap(find.byKey(const ValueKey('tool-underline')));
    await tester.pumpAndSettle();
    final center = tester.getCenter(find.byType(ReaderView));
    final pen = await tester.startGesture(
      center - const Offset(100, 40),
      kind: PointerDeviceKind.stylus,
    );
    await pen.moveTo(center);
    await pen.moveTo(center + const Offset(100, 40));
    await pen.up();
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.ocrRecognise));
    await untilText(tester, l10n.ocrDone(1));
    expect(engine.ocrWriteLog.single.$2.single.pageIndex, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
