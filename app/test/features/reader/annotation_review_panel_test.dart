// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_engine/testing.dart';
import 'package:doxa_pdf/features/annotate/annotation_tools.dart';
import 'package:doxa_pdf/features/library/library_database.dart';
import 'package:doxa_pdf/features/library/library_repository.dart';
import 'package:doxa_pdf/features/reader/annotation_review_panel.dart';
import 'package:doxa_pdf/features/reader/annotation_session.dart';
import 'package:doxa_pdf/features/reader/reader_page.dart';
import 'package:doxa_pdf/l10n/gen/app_localizations.dart';
import 'package:drift/drift.dart' show DatabaseConnection, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'test_images.dart';

const _source = FileSource('book.pdf');
const _identity = 'identity';

/// A quad over chars [from, to) of the fake page's text line.
PdfQuad _chars(int from, int to) =>
    PdfQuad.fromRect(PdfRect(72.0 + from * 10, 700, 72.0 + to * 10, 712));

final _highlight = TextMarkup(
  id: 'hl',
  pageIndex: 0,
  kind: MarkupKind.highlight,
  quads: [_chars(0, 4)],
  color: 0xFFF19B,
  text: 'Doxa',
  contents: 'Key idea',
  modified: DateTime.utc(2026, 1, 1),
  byDoxa: true,
);

final _underline = TextMarkup(
  id: 'ul',
  pageIndex: 0,
  kind: MarkupKind.underline,
  quads: [_chars(10, 14)],
  color: 0x4A90E2,
  text: 'you',
  modified: DateTime.utc(2026, 3, 1),
  byDoxa: true,
);

final _ink = InkAnnotation(
  id: 'ink',
  pageIndex: 2,
  strokes: [
    InkStroke(const [PdfPoint(100, 400), PdfPoint(200, 420)]),
  ],
  width: 3,
  color: 0x2E7D32,
  modified: DateTime.utc(2026, 2, 1),
  byDoxa: true,
);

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

  /// Lets the engine's work finish.
  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pumpAndSettle();
  }

  /// The reader on three pages with a highlight and an underline on the
  /// first and ink on the third, the side panel open on its Annotations
  /// tab.
  Future<AnnotationSession> open(
    WidgetTester tester, {
    AnnotationTools? tools,
    List<Annotation> extra = const [],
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
        pages: [
          FakePage(
            text: 'Doxa helps you study',
            annotations: [_underline, _highlight, ...extra],
          ),
          const FakePage(text: 'Nothing here'),
          FakePage(text: 'Drawn on', annotations: [_ink]),
        ],
      ),
    });
    if (tools == null) {
      tools = AnnotationTools();
      addTearDown(tools.dispose);
    }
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
          onAnnotationSession: (opened) => session = opened,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(session, isNotNull);
    await tester.tap(find.byTooltip('Side panel'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Annotations'));
    await settle(tester);
    return session!;
  }

  /// The ids of the rows, top to bottom.
  List<String> rows(WidgetTester tester) {
    final keys = tester
        .widgetList<ListTile>(
          find.descendant(
            of: find.byKey(const ValueKey('review-list')),
            matching: find.byType(ListTile),
          ),
        )
        .map((tile) => (tile.key! as ValueKey<String>).value)
        .toList();
    return [for (final key in keys) key.substring('review-row-'.length)];
  }

  test('FR-ANNO-003 a colour that would not stand out on the panel gets an '
      'outline, in both modes; one that does gets none', () {
    const dark = Color(0xFF14161B), onDark = Color(0xFFE3E3E3);
    const light = Color(0xFFFFFFFF), onLight = Color(0xFF1B1B1F);
    for (final (colour, background, text) in [
      (const Color(0xFF000000), dark, onDark), // black ink at night
      (const Color(0xFF0D1B5E), dark, onDark), // navy at night
      (const Color(0xFFFFF19B), light, onLight), // the default yellow by day
      (const Color(0xFFF2F2F2), light, onLight), // near-white by day
    ]) {
      expect(reviewOutline(colour, background, text), text, reason: '$colour');
    }
    expect(reviewOutline(const Color(0xFF1565C0), light, onLight), isNull);
    expect(reviewOutline(const Color(0xFFFFF19B), dark, onDark), isNull);
  });

  testWidgets('FR-ANNO-003 the Annotations tab lists every page\'s '
      'annotations in reading order, under page headers, with excerpt, '
      'note and type', (tester) async {
    await open(tester);
    // The third page was never on screen: the panel loaded it.
    expect(rows(tester), ['hl', 'ul', 'ink']);
    final list = find.byKey(const ValueKey('review-list'));
    expect(
      find.descendant(of: list, matching: find.text('Page 1')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: list, matching: find.text('Page 3')),
      findsOneWidget,
    );
    final highlight = find.byKey(const ValueKey('review-row-hl'));
    for (final text in ['Doxa', 'Key idea']) {
      expect(
        find.descendant(of: highlight, matching: find.text(text)),
        findsOneWidget,
      );
    }
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('review-row-ink')),
        matching: find.byWidgetPredicate(
          (w) => w is Icon && w.semanticLabel == 'Handwriting',
        ),
      ),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-ANNO-003 colour and type chips filter the list; the date '
      'order puts the newest first', (tester) async {
    await open(tester);
    await tester.tap(find.byTooltip('Filter'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('review-colour-${0x4A90E2}')));
    await tester.pumpAndSettle();
    expect(rows(tester), ['ul']);
    await tester.tap(find.byKey(const ValueKey('review-kind-ink')));
    await tester.pumpAndSettle();
    expect(rows(tester), isEmpty);
    expect(find.text('No annotations match the filters.'), findsOneWidget);
    await tester.tap(find.text('Clear filters'));
    await tester.pumpAndSettle();
    expect(rows(tester), ['hl', 'ul', 'ink']);

    await tester.tap(find.byTooltip('Sort'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('By date'));
    await tester.pumpAndSettle();
    expect(rows(tester), ['ul', 'ink', 'hl']);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-ANNO-003 a tap on a row shows the annotation and opens its '
      'menu, keeping the panel open', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('review-row-ul')));
    await settle(tester);
    expect(find.byKey(const ValueKey('markup-menu')), findsOneWidget);
    expect(find.byKey(const ValueKey('review-list')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-MARK-011 renaming a colour relabels the filter chip, the '
      'rows and the markup menu at once', (tester) async {
    final tools = AnnotationTools();
    addTearDown(tools.dispose);
    await tools.load();
    await open(tester, tools: tools);
    final hl = find.byKey(const ValueKey('review-row-hl'));
    await tester.tap(find.byTooltip('Filter'));
    await tester.pumpAndSettle();
    final chip = find.byKey(const ValueKey('review-colour-${0xFFF19B}'));
    expect(
      find.descendant(of: chip, matching: find.text('#FFF19B')),
      findsOneWidget,
    );

    await tester.runAsync(() => tools.colourLabels.rename(0xFFFFF19B, 'Exam'));
    await tester.pumpAndSettle();
    for (final where in [chip, hl]) {
      expect(find.descendant(of: where, matching: find.text('Exam')), findsOne);
    }
    // The filter still picks the colour by its new name.
    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(rows(tester), ['hl']);

    await tester.tap(hl);
    await settle(tester);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('markup-colour-label')),
        matching: find.text('Exam'),
      ),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-ANNO-003 the list follows edits, undo and redo', (
    tester,
  ) async {
    final session = await open(tester);
    await tester.runAsync(() => session.apply(DeleteAnnotations([_underline])));
    await tester.pumpAndSettle();
    expect(rows(tester), ['hl', 'ink']);
    await tester.tap(find.byTooltip('Undo'));
    await settle(tester);
    expect(rows(tester), ['hl', 'ul', 'ink']);
    await tester.tap(find.byTooltip('Redo'));
    await settle(tester);
    expect(rows(tester), ['hl', 'ink']);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  Finder inBar(String tooltip) => find.descendant(
    of: find.byKey(const ValueKey('review-selection-bar')),
    matching: find.byTooltip(tooltip),
  );

  /// Chooses [label] from the selection bar's ⋮ menu.
  Future<void> fromMenu(WidgetTester tester, String label) async {
    await tester.tap(find.byKey(const ValueKey('review-selection-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(label));
  }

  Annotation stored(AnnotationSession session, Annotation a) =>
      session.annotations.page(a.pageIndex)[a.id]!;

  testWidgets('FR-ANNO-003 a long press starts a selection that is deleted '
      'in one undo step; a locked row stays', (tester) async {
    final session = await open(tester);
    await tester.longPress(find.byKey(const ValueKey('review-row-hl')));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    // In a selection, a tap adds a row instead of showing it.
    await tester.tap(find.byKey(const ValueKey('review-row-ink')));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);
    expect(find.byKey(const ValueKey('markup-menu')), findsNothing);
    await tester.tap(inBar('Select all'));
    await tester.pumpAndSettle();
    expect(find.text('3 selected'), findsOneWidget);

    // Lock one, then delete all: the locked one stays, still selected.
    await tester.runAsync(
      () => session.apply(
        UpdateAnnotation(
          before: _ink,
          after: _ink.copyWith(flags: _ink.flags | Annotation.lockedFlag),
        ),
      ),
    );
    await settle(tester);
    await tester.tap(inBar('Delete'));
    await settle(tester);
    expect(rows(tester), ['ink']);
    expect(find.text('1 selected'), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(
            find.ancestor(
              of: inBar('Delete'),
              matching: find.byType(IconButton),
            ),
          )
          .onPressed,
      isNull,
      reason: 'nothing left that can be deleted',
    );

    await tester.tap(find.byTooltip('Undo'));
    await settle(tester);
    expect(rows(tester), ['hl', 'ul', 'ink']);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-ANNO-003 FR-ANNO-008 the selection is recoloured, locked '
      'and unlocked, each in one undo step', (tester) async {
    final session = await open(tester);
    await tester.longPress(find.byKey(const ValueKey('review-row-hl')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('review-row-ul')));
    await tester.pumpAndSettle();

    await tester.tap(inBar('Colour'));
    await tester.pumpAndSettle();
    final swatches = find.byType(InkResponse).evaluate().length;
    expect(swatches, greaterThan(1));
    // Any swatch the two do not have yet.
    final pick = find.byWidgetPredicate(
      (w) => switch (w.key) {
        ValueKey<String>(:final value) =>
          value.startsWith('swatch-') &&
              {
                _highlight.color,
                _underline.color,
              }.every((c) => int.parse(value.substring(7)) & 0xFFFFFF != c),
        _ => false,
      },
    );
    final chosen =
        int.parse(
          (tester.widget(pick.first).key! as ValueKey<String>).value.substring(
            7,
          ),
        ) &
        0xFFFFFF;
    await tester.tap(pick.first);
    await settle(tester);
    expect(stored(session, _highlight).color, chosen);
    expect(stored(session, _underline).color, chosen);

    await fromMenu(tester, 'Lock');
    await settle(tester);
    expect(stored(session, _highlight).isLocked, isTrue);
    expect(stored(session, _underline).isLocked, isTrue);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('review-row-hl')),
        matching: find.byWidgetPredicate(
          (w) => w is Icon && w.semanticLabel == 'Locked',
        ),
      ),
      findsOneWidget,
    );
    await fromMenu(tester, 'Unlock');
    await settle(tester);
    expect(stored(session, _highlight).isLocked, isFalse);

    // Unlock, lock and recolour: three steps back to the start.
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byTooltip('Undo'));
      await settle(tester);
    }
    expect(stored(session, _highlight), _highlight);
    expect(stored(session, _underline), _underline);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-ANNO-003 the colour sheet stays clear of the system\'s '
      'navigation bar', (tester) async {
    await open(tester);
    const bar = 48.0;
    tester.view
      ..padding = const FakeViewPadding(bottom: bar)
      ..viewPadding = const FakeViewPadding(bottom: bar);
    await tester.pumpAndSettle();
    await tester.longPress(find.byKey(const ValueKey('review-row-hl')));
    await tester.pumpAndSettle();
    await tester.tap(inBar('Colour'));
    await tester.pumpAndSettle();
    final swatches = find.byWidgetPredicate(
      (w) => switch (w.key) {
        ValueKey<String>(:final value) => value.startsWith('swatch-'),
        _ => false,
      },
    );
    expect(swatches, findsWidgets);
    final screen =
        tester.view.physicalSize.height / tester.view.devicePixelRatio;
    for (final swatch in swatches.evaluate()) {
      expect(
        tester.getRect(find.byWidget(swatch.widget)).bottom,
        lessThanOrEqualTo(screen - bar),
      );
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-NOTE-003 a text box has its type label and icon, and is '
      'recoloured from the review panel', (tester) async {
    final box = TextBoxAnnotation(
      id: 'tb',
      pageIndex: 0,
      rect: const PdfRect(72, 600, 160, 640),
      text: 'Boxed note',
      fontFamily: 'Manrope Text',
      fontSize: 12,
      color: 0x1971C2,
      modified: DateTime.utc(2026, 2, 1),
      byDoxa: true,
    );
    final session = await open(tester, extra: [box]);
    expect(rows(tester), contains('tb'));
    final row = find.byKey(const ValueKey('review-row-tb'));
    expect(
      find.descendant(of: row, matching: find.text('Boxed note')),
      findsOne,
    );
    expect(
      find.descendant(
        of: row,
        matching: find.byWidgetPredicate(
          (w) => w is Icon && w.semanticLabel == 'Text box',
        ),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Filter'));
    await tester.pumpAndSettle();
    final chip = find.byKey(const ValueKey('review-kind-textBox'));
    expect(
      find.descendant(of: chip, matching: find.text('Text box')),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Filter'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.longPress(row);
    await tester.pumpAndSettle();
    await tester.tap(inBar('Colour'));
    await tester.pumpAndSettle();
    final pick = find.byWidgetPredicate(
      (w) => switch (w.key) {
        ValueKey<String>(:final value) =>
          value.startsWith('swatch-') &&
              int.parse(value.substring(7)) & 0xFFFFFF != box.color,
        _ => false,
      },
    );
    final chosen =
        int.parse(
          (tester.widget(pick.first).key! as ValueKey<String>).value.substring(
            7,
          ),
        ) &
        0xFFFFFF;
    await tester.tap(pick.first);
    await settle(tester);
    final after = stored(session, box) as TextBoxAnnotation;
    expect(after.color, chosen);
    expect(after.text, box.text);
    expect(after.fontFamily, box.fontFamily);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
