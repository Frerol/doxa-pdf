// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_pdf/features/reader/annotation_export_sheet.dart';
import 'package:doxa_pdf/features/reader/reader_chrome.dart';
import 'package:doxa_pdf/l10n/gen/app_localizations.dart';
import 'package:doxa_platform/doxa_platform.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Records what is shared and saved; a saved file is read back before the
/// sheet deletes it.
final class _Saves implements PdfSaves {
  final shared = <(String, String)>[];
  final saved = <({String text, String name, String mime})>[];
  String? savedPath;
  var cancel = false;

  @override
  Future<void> shareText(String text, {required String subject}) async =>
      shared.add((text, subject));

  @override
  Future<String?> saveFileCopy(
    String tempPath,
    String displayName,
    String mimeType,
  ) async {
    savedPath = tempPath;
    if (cancel) return null;
    saved.add((
      text: File(tempPath).readAsStringSync(),
      name: displayName,
      mime: mimeType,
    ));
    return 'content://export';
  }

  @override
  Future<bool> canWrite(String uri) async => false;
  @override
  Future<void> writeBack(String uri, String tempPath) async {}
  @override
  Future<String?> saveCopy(String tempPath, String displayName) async => null;
  @override
  Future<void> share(String uri) async {}
  @override
  Future<({int size, int lastModified})?> documentState(String uri) async =>
      null;
}

TextMarkup _highlight(String id, int page, String text, int colour) =>
    TextMarkup(
      id: id,
      pageIndex: page,
      kind: MarkupKind.highlight,
      quads: [PdfQuad.fromRect(const PdfRect(72, 700, 120, 712))],
      color: colour,
      text: text,
      byDoxa: true,
    );

final _ink = InkAnnotation(
  id: 'ink',
  pageIndex: 3,
  strokes: [
    InkStroke(const [PdfPoint(100, 400), PdfPoint(200, 420)]),
  ],
  width: 3,
  color: 0x2E7D32,
  byDoxa: true,
);

const _yellow = 0xFFF19B, _blue = 0x4A90E2;

final ExportSource _source = (
  annotations: [
    _highlight('a', 0, 'first idea', _yellow),
    _highlight('b', 4, 'second idea', _blue),
    _ink,
  ],
  sections: const [
    (title: 'Chapter 1', page: 0, level: 0),
    (title: 'Chapter 2', page: 4, level: 0),
  ],
  pageLabel: (page) => page == 0 ? 'i' : '${page + 1}',
);

void main() {
  late Directory cache;
  setUp(() => cache = Directory.systemTemp.createTempSync('export-test-'));
  tearDown(() => cache.deleteSync(recursive: true));

  Future<_Saves> open(WidgetTester tester, {ExportSource? source}) async {
    final saves = _Saves();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        // As the reader opens it: a sheet over a page with a Scaffold, so
        // the closing message shows.
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                builder: (_) => AnnotationExportSheet(
                  source: Future.value(source ?? _source),
                  saves: saves,
                  displayName: 'Book.pdf',
                  cacheDirectory: () async => cache.path,
                  messenger: ScaffoldMessenger.of(context),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return saves;
  }

  test('FR-ANNO-005 the outline becomes sections in document order, with '
      'their depth; entries that do not go to a page are left out', () {
    const page = PdfDestination(2);
    final sections = exportSections([
      const OutlineNode(
        title: 'Part',
        target: GoToTarget(PdfDestination(0)),
        children: [
          OutlineNode(title: 'Chapter', target: GoToTarget(page)),
          OutlineNode(title: 'Website', target: UriTarget('https://x')),
        ],
      ),
    ]);
    expect(sections, [
      (title: 'Part', page: 0, level: 0),
      (title: 'Chapter', page: 2, level: 1),
    ]);
  });

  testWidgets('FR-ANNO-005 Share sends Markdown by section, titled without '
      '.pdf, with page labels and without ink by default', (tester) async {
    final saves = await open(tester);
    await tester.tap(find.byKey(const ValueKey('export-share')));
    await tester.pumpAndSettle();
    final (text, subject) = saves.shared.single;
    expect(subject, 'Book');
    expect(text, startsWith('# Book\n'));
    expect(text, contains('## Chapter 1'));
    expect(text, contains('## Chapter 2'));
    expect(text, contains('> first idea'));
    expect(text, contains('p. i'));
    expect(text, isNot(contains('Handwriting')));
  });

  testWidgets('FR-ANNO-005 the options apply: plain text by page, with ink, '
      'without a deselected colour', (tester) async {
    final saves = await open(tester);
    await tester.tap(find.text('Plain text'));
    await tester.tap(find.text('By page'));
    await tester.tap(find.byKey(const ValueKey('export-ink')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('export-colour-$_blue')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('export-share')));
    await tester.pumpAndSettle();
    final (text, _) = saves.shared.single;
    expect(text, startsWith('Book\n===='));
    expect(text, isNot(contains('#')));
    expect(text, contains('Page i'));
    expect(text, isNot(contains('Chapter')));
    expect(text, contains('first idea'));
    expect(text, isNot(contains('second idea')));
    expect(text, contains('Handwriting'));
  });

  testWidgets('FR-ANNO-005 Save writes the chosen format to a file of its '
      'type, then removes the cached copy', (tester) async {
    final saves = await open(tester);
    await tester.tap(find.byKey(const ValueKey('export-save')));
    // The file is written for real: let its I/O finish between frames.
    for (var i = 0; i < 20 && saves.saved.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    final file = saves.saved.single;
    expect(file.name, 'Book.md');
    expect(file.mime, 'text/markdown');
    expect(file.text, contains('> second idea'));
    expect(File(saves.savedPath!).existsSync(), isFalse);
    expect(find.text('Annotations exported'), findsOneWidget);
  });

  testWidgets('FR-ANNO-005 with nothing to export, the sheet says so and '
      'neither button works', (tester) async {
    final saves = await open(
      tester,
      source: (
        annotations: [_ink],
        sections: const [],
        pageLabel: (page) => '${page + 1}',
      ),
    );
    expect(find.byKey(const ValueKey('export-nothing')), findsOneWidget);
    // No outline: no choice of grouping.
    expect(find.byKey(const ValueKey('export-grouping')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('export-share')));
    await tester.pumpAndSettle();
    expect(saves.shared, isEmpty);
    // Ink counts once it is included.
    await tester.tap(find.byKey(const ValueKey('export-ink')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('export-nothing')), findsNothing);
  });

  testWidgets('FR-ANNO-005 the ⋮ menu offers Export annotations only where '
      'the platform can share it', (tester) async {
    Future<void> menu({required bool canExport}) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: Scaffold(
            appBar: AppBar(
              actions: [
                ReaderSaveActions(
                  changes: ChangeNotifier(),
                  autosave: () => true,
                  hasUnsavedChanges: () => false,
                  canSaveCopy: canExport,
                  canExport: canExport,
                  canPrint: true,
                  onAction: (_) {},
                ),
              ],
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('reader-more')));
      await tester.pumpAndSettle();
    }

    await menu(canExport: true);
    expect(find.text('Export annotations…'), findsOneWidget);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();
    await menu(canExport: false);
    expect(find.text('Export annotations…'), findsNothing);
    expect(find.text('Print…'), findsOneWidget);
  });
}
