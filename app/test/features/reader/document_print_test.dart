// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_engine/testing.dart';
import 'package:doxa_pdf/features/library/library_database.dart';
import 'package:doxa_pdf/features/library/library_repository.dart';
import 'package:doxa_pdf/features/reader/annotation_layer.dart';
import 'package:doxa_pdf/features/reader/annotation_session.dart';
import 'package:doxa_pdf/features/reader/document_print.dart';
import 'package:doxa_platform/doxa_platform.dart';
import 'package:flutter_test/flutter_test.dart';

/// Writes the print copy as the real engine does, and notes the annotations
/// the document had by then.
class _Engine extends Fake implements PdfEngine {
  _Engine(this.fake);

  final FakePdfEngine fake;
  SaveResult result = const Saved(4);
  int? annotationsPrinted;

  @override
  Future<void> addAnnotations(DocumentHandle d, List<Annotation> list) =>
      fake.addAnnotations(d, list);

  @override
  Future<List<Annotation>> annotations(DocumentHandle d, int page) =>
      fake.annotations(d, page);

  @override
  Future<SaveResult> writePrintCopy(
    DocumentHandle d,
    String path, {
    required bool annotations,
  }) async {
    annotationsPrinted = (await fake.annotations(d, 0)).length;
    File(path).writeAsStringSync('copy');
    return result;
  }
}

class _Printing implements PdfPrinting {
  bool fails = false;
  String? content;
  String? jobName;

  @override
  Future<void> printPdf(String path, String name) async {
    if (fails) throw StateError('no print service');
    content = File(path).readAsStringSync();
    jobName = name;
  }
}

void main() {
  late Directory cache;
  late LibraryDatabase db;
  late _Engine engine;
  late _Printing printing;
  late AnnotationSession session;

  setUp(() async {
    cache = Directory.systemTemp.createTempSync('doxa-print-');
    db = LibraryDatabase.memory();
    final library = LibraryRepository(db);
    final row = await library.recordOpen(
      identity: 'book',
      displayName: 'book.pdf',
    );
    final fake = FakePdfEngine({
      'book.pdf': const FakeDocument(pages: [FakePage()]),
    });
    final opened =
        await fake.open(const FileSource('book.pdf')) as DocumentOpened;
    engine = _Engine(fake);
    printing = _Printing();
    session = AnnotationSession(
      library: library,
      documentId: row.id,
      location: 'file:///book.pdf',
      displayName: 'book.pdf',
      baseIdentity: 'book',
      path: 'book.pdf',
      engine: engine,
      document: opened.handle,
      pageCount: 1,
      annotations: DocumentAnnotations(engine, opened.handle),
      reloadPage: (_) {},
      onError: (error) => fail('$error'),
      autosave: false,
    );
  });
  tearDown(() async {
    await session.dispose();
    await db.close();
    cache.deleteSync(recursive: true);
  });

  Future<void> run({bool open = true}) => printDocument(
    session,
    printing: printing,
    cache: cache.path,
    annotations: true,
    stillOpen: () => open,
  );
  List<File> copies() =>
      cache.listSync(recursive: true).whereType<File>().toList();

  test('FR-SAVE-007 printing takes the latest edit along and saves nothing, '
      'and the platform keeps the copy', () async {
    final edit = session.apply(
      AddAnnotations([
        TextMarkup(
          id: 'a',
          pageIndex: 0,
          kind: MarkupKind.highlight,
          quads: [PdfQuad.fromRect(const PdfRect(10, 10, 20, 20))],
          byDoxa: true,
        ),
      ]),
    );
    await run();
    await edit;
    expect(engine.annotationsPrinted, 1);
    expect(printing.content, 'copy');
    expect(printing.jobName, 'book.pdf');
    expect(session.hasUnsavedChanges, isTrue);
    expect(copies(), hasLength(1));
    // A copy whose dialog never finished goes away on the next start.
    await clearPrintCopies(cache.path);
    expect(copies(), isEmpty);
  });

  test('FR-SAVE-007 no copy is left when printing does not start', () async {
    printing.fails = true;
    await expectLater(run(), throwsStateError);
    expect(copies(), isEmpty);

    printing.fails = false;
    engine.result = const SaveFailed(SaveFailure.noSpace, '');
    await expectLater(run(), throwsStateError);
    expect(copies(), isEmpty);

    engine.result = const Saved(4);
    await run(open: false);
    expect(printing.content, isNull);
    expect(copies(), isEmpty);
  });
}
