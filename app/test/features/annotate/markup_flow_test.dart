// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_engine/testing.dart';
import 'package:doxa_pdf/features/annotate/annotation_tools.dart';
import 'package:doxa_pdf/features/library/library_database.dart';
import 'package:doxa_pdf/features/library/library_repository.dart';
import 'package:doxa_pdf/features/reader/annotation_session.dart';
import 'package:doxa_pdf/features/reader/reader_controller.dart';
import 'package:doxa_pdf/features/reader/reader_page.dart';
import 'package:doxa_pdf/features/reader/reader_view.dart';
import 'package:doxa_pdf/l10n/gen/app_localizations.dart';
import 'package:drift/drift.dart' show DatabaseConnection, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kDoubleTapTimeout;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../reader/test_images.dart';

const _source = FileSource('book.pdf');
const _identity = 'identity';

/// The colour the screen shows at [position], in [view].
Future<(int, int, int)> _pixel(
  WidgetTester tester,
  Finder view,
  Offset position,
) async => (await tester.runAsync(() async {
  // The capture is of the whole screen.
  final image = await captureImage(view.evaluate().single);
  final bytes = (await image.toByteData())!;
  final i = (position.dy.round() * image.width + position.dx.round()) * 4;
  image.dispose();
  return (bytes.getUint8(i), bytes.getUint8(i + 1), bytes.getUint8(i + 2));
}))!;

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

  /// The reader on one page whose text is "Doxa helps you study", with a
  /// session that takes annotations.
  Future<
    ({AnnotationSession session, AnnotationTools tools, FakePdfEngine engine})
  >
  open(WidgetTester tester, {List<FakePage>? pages}) async {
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
          onAnnotationSession: (opened) => session = opened,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(session, isNotNull);
    return (session: session!, tools: tools, engine: engine);
  }

  /// The centre of char [i] of the fake page's line on the screen.
  Offset charOnScreen(WidgetTester tester, int i) {
    final view = find.byType(ReaderView);
    final reader = tester.widget<ReaderView>(view).controller;
    final rect = reader.documentRect(
      0,
      PdfRect(77.0 + i * 10, 706, 77.0 + i * 10, 706),
    )!;
    return tester.getTopLeft(view) +
        (rect.topLeft - reader.offset) * reader.zoom;
  }

  Finder inSelectionBar(String tooltip) => find.descendant(
    of: find.byKey(const ValueKey('selection-bar')),
    matching: find.byTooltip(tooltip),
  );

  List<TextMarkup> markups(AnnotationSession session) => [
    ...session.annotations.page(0).values.whereType<TextMarkup>(),
  ];

  Future<void> dragOnView(
    WidgetTester tester,
    Offset from,
    Offset to, {
    PointerDeviceKind kind = PointerDeviceKind.stylus,
  }) async {
    final gesture = await tester.startGesture(from, kind: kind);
    for (var i = 1; i <= 10; i++) {
      await gesture.moveTo(Offset.lerp(from, to, i / 10)!);
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();
  }

  testWidgets('FR-MARK-001 the selection menu marks with the tool preset', (
    tester,
  ) async {
    final (:session, :tools, engine: _) = await open(tester);
    await tester.longPressAt(charOnScreen(tester, 6));
    await tester.pumpAndSettle();
    await tester.tap(inSelectionBar('Underline'));
    await tester.pumpAndSettle();
    final [markup] = markups(session);
    expect(markup.kind, MarkupKind.underline);
    expect(markup.text, 'helps');
    expect(
      markup.color,
      tools.preset(AnnotationTool.underline)!.colour & 0xFFFFFF,
    );
    // The selection is gone with its menu.
    expect(find.byKey(const ValueKey('selection-bar')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-NOTE-013 a polyline in progress: undo takes back a corner, '
      'closing the tab records it, and so does leaving the reader', (
    tester,
  ) async {
    final (:session, :tools, engine: _) = await open(tester);
    tools
      ..select(AnnotationTool.shape)
      ..updatePreset(
        AnnotationTool.shape,
        0,
        tools
            .presets(AnnotationTool.shape)[0]
            .copyWith(shape: ShapeChoice.polyline),
      )
      ..choosePreset(AnnotationTool.shape, 0);
    await tester.pumpAndSettle();
    final centre = tester.getCenter(find.byType(ReaderView));
    Future<void> tap(double dx, double dy) async {
      final pen = await tester.startGesture(
        centre + Offset(dx, dy),
        kind: PointerDeviceKind.stylus,
      );
      await pen.up();
      await tester.pumpAndSettle();
    }

    List<int> corners() => [
      for (final ink in session.annotations.page(0).values)
        if (ink is InkAnnotation) ink.strokes.single.points.length,
    ];

    await tap(-100, 0);
    await tap(0, 80);
    await tap(100, 0);
    await tester.tap(find.byTooltip('Undo'));
    await tester.pumpAndSettle();
    expect(corners(), isEmpty);
    expect(session.isBusy, isTrue);
    // What closing a tab does first; it stays open on false.
    final waited = session.waitForSave();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();
    expect(await waited, isTrue);
    expect(corners(), [2]);

    await tap(-100, -60);
    await tap(0, -140);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    expect(corners(), [2, 2]);
  });

  testWidgets('FR-MARK-014 selection and stylus create styled underlines', (
    tester,
  ) async {
    final (:session, :tools, engine: _) = await open(tester);
    const tool = AnnotationTool.underline;
    final preset = tools
        .preset(tool)!
        .copyWith(lineStyle: InkLineStyle.dashed, lineWeight: 0.18);
    tools.updatePreset(tool, 0, preset);
    await tester.pumpAndSettle();
    await tester.longPressAt(charOnScreen(tester, 6));
    await tester.pumpAndSettle();
    await tester.tap(inSelectionBar('Underline'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('tool-underline')));
    await tester.pumpAndSettle();
    await dragOnView(
      tester,
      charOnScreen(tester, 15),
      charOnScreen(tester, 18),
    );

    final created = markups(session);
    expect(created, hasLength(2));
    for (final markup in created) {
      expect(markup.kind, MarkupKind.underline);
      expect(markup.lineStyle, preset.lineStyle);
      expect(markup.lineWeight, preset.lineWeight);
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-MARK-013 a tool picked after the reader opened previews '
      'the words while the stylus drags (#226)', (tester) async {
    final (session: _, :tools, engine: _) = await open(tester);
    expect(tools.active, isNull);
    await tester.tap(find.byKey(const ValueKey('tool-smartHighlighter')));
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(
      charOnScreen(tester, 1),
      kind: PointerDeviceKind.stylus,
    );
    for (var i = 2; i <= 12; i++) {
      await gesture.moveTo(charOnScreen(tester, i));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pumpAndSettle();
    final view = tester.widget<ReaderView>(find.byType(ReaderView));
    // The preview is drawn only in a colour: none meant no preview.
    expect(view.controller.highlights(HighlightLayer.draft, 0), isNotEmpty);
    expect(
      view.draftColor?.withValues(alpha: 1),
      tools.preset(AnnotationTool.smartHighlighter)!.color.withValues(alpha: 1),
    );
    await gesture.up();
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-MARK-003 a stylus drag marks and the tool stays active', (
    tester,
  ) async {
    final (:session, :tools, engine: _) = await open(tester);
    await tester.tap(find.byKey(const ValueKey('tool-strikeout')));
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(
      charOnScreen(tester, 1),
      kind: PointerDeviceKind.stylus,
    );
    for (var i = 2; i <= 12; i++) {
      await gesture.moveTo(charOnScreen(tester, i));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();
    final [markup] = markups(session);
    expect(markup.kind, MarkupKind.strikeOut);
    expect(markup.text, 'Doxa helps you');
    expect(tools.active, AnnotationTool.strikeout);
    // The new markup is not selected: no menu opened.
    expect(find.byKey(const ValueKey('markup-menu')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-ANNO-004 while every annotation is hidden, a tool marks '
      'nothing and says why; Show brings the annotations and the tool back', (
    tester,
  ) async {
    final (:session, :tools, engine: _) = await open(tester);
    Future<void> strike() async {
      final gesture = await tester.startGesture(
        charOnScreen(tester, 1),
        kind: PointerDeviceKind.stylus,
      );
      for (var i = 2; i <= 6; i++) {
        await gesture.moveTo(charOnScreen(tester, i));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await tester.pumpAndSettle();
    }

    await tester.tap(find.byTooltip('View options'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('view-hide-annotations')));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    final reader = tester
        .widget<ReaderView>(find.byType(ReaderView))
        .controller;
    expect(reader.allAnnotationsHidden.value, isTrue);

    await tester.tap(find.byKey(const ValueKey('tool-strikeout')));
    await tester.pumpAndSettle();
    expect(
      find.text('Annotations are hidden. Show them to annotate.'),
      findsOneWidget,
    );
    await strike();
    expect(markups(session), isEmpty);

    await tester.tap(find.text('Show'));
    await tester.pumpAndSettle();
    expect(reader.allAnnotationsHidden.value, isFalse);
    expect(tools.active, AnnotationTool.strikeout);
    await strike();
    expect(markups(session), hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-MARK-007 a highlight over another of the same colour '
      'merges with it, in one undo step', (tester) async {
    final (:session, tools: _, engine: _) = await open(tester);
    await tester.tap(find.byKey(const ValueKey('tool-smartHighlighter')));
    await tester.pumpAndSettle();
    Future<void> drag(int from, int to) async {
      final gesture = await tester.startGesture(
        charOnScreen(tester, from),
        kind: PointerDeviceKind.stylus,
      );
      for (var i = from + 1; i <= to; i++) {
        await gesture.moveTo(charOnScreen(tester, i));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await tester.pumpAndSettle();
    }

    await drag(1, 7);
    expect(markups(session).single.text, 'Doxa helps');
    await drag(6, 16);
    final [merged] = markups(session);
    expect(merged.text, 'Doxa helps you study');
    expect(merged.quads, hasLength(1));

    await tester.tap(find.byTooltip('Undo'));
    await tester.pumpAndSettle();
    expect(markups(session).single.text, 'Doxa helps');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-MARK-006 the handles of a tapped markup extend and shrink '
      'it by words, in one undo step each', (tester) async {
    final (:session, tools: _, engine: _) = await open(tester);
    await tester.longPressAt(charOnScreen(tester, 6));
    await tester.pumpAndSettle();
    await tester.tap(inSelectionBar('Highlight'));
    await tester.pumpAndSettle();
    expect(markups(session).single.text, 'helps');

    await tester.tapAt(charOnScreen(tester, 7));
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    Future<void> dragHandle(String key, int toChar) async {
      final handle = find.byKey(ValueKey(key));
      expect(handle, findsOneWidget);
      final from = tester.getCenter(handle);
      final gesture = await tester.startGesture(from);
      // A handle hangs below the text; the finger follows the line above.
      final target = charOnScreen(tester, toChar) + const Offset(0, 12);
      for (var i = 1; i <= 10; i++) {
        await gesture.moveTo(Offset.lerp(from, target, i / 10)!);
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await tester.pumpAndSettle();
    }

    await dragHandle('markup-end', 12);
    expect(markups(session).single.text, 'helps you');
    await dragHandle('markup-start', 1);
    expect(markups(session).single.text, 'Doxa helps you');

    await tester.tap(find.byTooltip('Undo'));
    await tester.pumpAndSettle();
    expect(markups(session).single.text, 'helps you');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-MARK-006 a markup\'s end handle extends it onto the next '
      'line and back, in one undo step each', (tester) async {
    // Two lines, "Doxa helps you" over "study hard now", 10 x 12 pt chars.
    const first = 'Doxa helps you', second = 'study hard now';
    final boxes = <PdfRect?>[
      for (var c = 0; c < first.length; c++)
        PdfRect(72.0 + c * 10, 700, 82.0 + c * 10, 712),
      null,
      for (var c = 0; c < second.length; c++)
        PdfRect(72.0 + c * 10, 680, 82.0 + c * 10, 692),
    ];
    final (:session, tools: _, engine: _) = await open(
      tester,
      pages: [FakePage(text: '$first\n$second', charBoxes: boxes)],
    );
    Offset onScreen(int line, int c) {
      final view = find.byType(ReaderView);
      final reader = tester.widget<ReaderView>(view).controller;
      final x = 77.0 + c * 10, y = line == 0 ? 706.0 : 686.0;
      final rect = reader.documentRect(0, PdfRect(x, y, x, y))!;
      return tester.getTopLeft(view) +
          (rect.topLeft - reader.offset) * reader.zoom;
    }

    Future<void> dragEnd(int line, int c) async {
      final handle = find.byKey(const ValueKey('markup-end'));
      expect(handle, findsOneWidget);
      final from = tester.getCenter(handle);
      final gesture = await tester.startGesture(from);
      // A handle hangs below the text; the finger follows the line above.
      final target = onScreen(line, c) + const Offset(0, 12);
      for (var i = 1; i <= 10; i++) {
        await gesture.moveTo(Offset.lerp(from, target, i / 10)!);
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await tester.pumpAndSettle();
    }

    await tester.longPressAt(onScreen(0, 6));
    await tester.pumpAndSettle();
    await tester.tap(inSelectionBar('Highlight'));
    await tester.pumpAndSettle();
    expect(markups(session).single.text, 'helps');
    await tester.tapAt(onScreen(0, 7));
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();

    // Onto the next line, to the end of "hard": the markup covers both
    // lines, in reading order.
    await dragEnd(1, 9);
    final extended = markups(session).single;
    expect(extended.quads, hasLength(2));
    expect(extended.text, startsWith('helps you'));
    expect(extended.text, endsWith('study hard'));

    // Back onto the first line.
    await dragEnd(0, 12);
    expect(markups(session).single.quads, hasLength(1));
    expect(markups(session).single.text, 'helps you');

    await tester.tap(find.byTooltip('Undo'));
    await tester.pumpAndSettle();
    expect(markups(session).single, extended);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-MARK-005 tapping a markup opens its menu: change the type, '
      'undo, delete', (tester) async {
    final (:session, tools: _, engine: _) = await open(tester);
    await tester.longPressAt(charOnScreen(tester, 6));
    await tester.pumpAndSettle();
    await tester.tap(inSelectionBar('Highlight'));
    await tester.pumpAndSettle();

    await tester.tapAt(charOnScreen(tester, 7));
    // A single tap counts once the double tap can no longer come.
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    final menu = find.byKey(const ValueKey('markup-menu'));
    expect(menu, findsOneWidget);
    await tester.tap(
      find.descendant(of: menu, matching: find.byTooltip('Squiggly underline')),
    );
    await tester.pumpAndSettle();
    expect(markups(session).single.kind, MarkupKind.squiggly);

    // The tool row undoes the change, and the menu follows.
    await tester.tap(find.byTooltip('Undo'));
    await tester.pumpAndSettle();
    expect(markups(session).single.kind, MarkupKind.highlight);
    expect(menu, findsOneWidget);

    await tester.tap(
      find.descendant(of: menu, matching: find.byTooltip('Delete')),
    );
    await tester.pumpAndSettle();
    expect(markups(session), isEmpty);
    expect(menu, findsNothing);

    // Undoing the delete brings the markup back, without its menu.
    await tester.tap(find.byTooltip('Undo'));
    await tester.pumpAndSettle();
    expect(markups(session), hasLength(1));
    expect(menu, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('#304 a markup\'s menu and handles keep working while the '
      'reader resizes', (tester) async {
    final (:session, tools: _, engine: _) = await open(tester);
    await tester.longPressAt(charOnScreen(tester, 6));
    await tester.pumpAndSettle();
    await tester.tap(inSelectionBar('Highlight'));
    await tester.pumpAndSettle();
    await tester.tapAt(charOnScreen(tester, 7));
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    final menu = find.byKey(const ValueKey('markup-menu'));
    expect(menu, findsOneWidget);
    expect(find.byKey(const ValueKey('markup-end')), findsOneWidget);

    // The keyboard opens: the reader shrinks while it is laid out.
    tester.view.viewInsets = const FakeViewPadding(bottom: 400);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: menu, matching: find.byTooltip('Squiggly underline')),
    );
    await tester.pumpAndSettle();
    expect(markups(session).single.kind, MarkupKind.squiggly);
    expect(find.byKey(const ValueKey('markup-end')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('#304 the selection bar keeps working while the reader '
      'resizes', (tester) async {
    final (:session, tools: _, engine: _) = await open(tester);
    await tester.longPressAt(charOnScreen(tester, 6));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 400);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    await tester.tap(inSelectionBar('Highlight'));
    await tester.pumpAndSettle();
    expect(markups(session).single.text, 'helps');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  /// Highlights "helps" from the selection bar and opens its menu.
  Future<Finder> highlightAndOpenMenu(WidgetTester tester) async {
    await tester.longPressAt(charOnScreen(tester, 6));
    await tester.pumpAndSettle();
    await tester.tap(inSelectionBar('Highlight'));
    await tester.pumpAndSettle();
    await tester.tapAt(charOnScreen(tester, 7));
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    final menu = find.byKey(const ValueKey('markup-menu'));
    expect(menu, findsOneWidget);
    return menu;
  }

  /// Writes [text] as the note of the markup whose menu is open.
  Future<void> writeNote(WidgetTester tester, Finder menu, String text) async {
    await tester.tap(
      find.descendant(of: menu, matching: find.byTooltip('Note')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('note-editor')), findsOneWidget);
    await tester.enterText(find.byType(TextField), text);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
  }

  /// The centre on screen of the mark of [markup]'s note.
  Offset bubbleOnScreen(WidgetTester tester, TextMarkup markup) {
    final view = find.byType(ReaderView);
    final reader = tester.widget<ReaderView>(view).controller;
    final box = reader.markupNoteRect(markup)!;
    return tester.getTopLeft(view) + (box.center - reader.offset) * reader.zoom;
  }

  testWidgets('FR-NOTE-002 a markup\'s note: written from its menu, shown '
      'under it, opened from its mark, deleted, one undo step each', (
    tester,
  ) async {
    final (:session, tools: _, engine: _) = await open(tester);
    final menu = await highlightAndOpenMenu(tester);
    final card = find.byKey(const ValueKey('markup-note-card'));
    expect(card, findsNothing);
    await writeNote(tester, menu, 'Check this');
    expect(markups(session).single.contents, 'Check this');
    expect(find.byKey(const ValueKey('note-editor')), findsNothing);

    // A tap on the markup shows its note under the menu; a tap on the
    // card opens the editor.
    await tester.tapAt(charOnScreen(tester, 8));
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    expect(menu, findsOneWidget);
    expect(
      find.descendant(of: card, matching: find.text('Check this')),
      findsOneWidget,
    );
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('note-editor')), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    // The mark at the start of the text opens the note, not the menu.
    await tester.tapAt(bubbleOnScreen(tester, markups(session).single));
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    final editor = find.byKey(const ValueKey('note-editor'));
    expect(
      find.descendant(of: editor, matching: find.text('Check this')),
      findsOneWidget,
    );
    expect(menu, findsNothing);

    // Deleting the note keeps the markup.
    await tester.tap(find.byTooltip('Delete note'));
    await tester.pumpAndSettle();
    expect(editor, findsNothing);
    expect(markups(session).single.contents ?? '', isEmpty);
    expect(markups(session).single.text, 'helps');

    await tester.tap(find.byTooltip('Undo'));
    await tester.pumpAndSettle();
    expect(markups(session).single.contents, 'Check this');
    await tester.tap(find.byTooltip('Undo'));
    await tester.pumpAndSettle();
    expect(markups(session).single.contents ?? '', isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-NOTE-002 a markup\'s note survives a change of its type and '
      'of its colour', (tester) async {
    final (:session, tools: _, engine: _) = await open(tester);
    final menu = await highlightAndOpenMenu(tester);
    await writeNote(tester, menu, 'Keep me');
    await tester.tapAt(charOnScreen(tester, 7));
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();

    await tester.tap(
      find.descendant(of: menu, matching: find.byTooltip('Squiggly underline')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: menu, matching: find.byTooltip('Style')),
    );
    await tester.pumpAndSettle();
    final before = markups(session).single.color;
    final other = find.byWidgetPredicate(
      (w) => switch (w.key) {
        ValueKey<String>(:final value) =>
          value.startsWith('markup-swatch-') &&
              int.parse(value.substring(14)) & 0xFFFFFF != before,
        _ => false,
      },
    );
    await tester.tap(other.first);
    await tester.pumpAndSettle();

    final markup = markups(session).single;
    expect(markup.kind, MarkupKind.squiggly);
    expect(markup.color, isNot(before));
    expect(markup.contents, 'Keep me');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-ANNO-008 a markup locked from its menu offers only to '
      'unlock it, and each change is one undo step', (tester) async {
    final (:session, tools: _, engine: _) = await open(tester);
    await tester.longPressAt(charOnScreen(tester, 6));
    await tester.pumpAndSettle();
    await tester.tap(inSelectionBar('Highlight'));
    await tester.pumpAndSettle();
    Future<Finder> openMenu() async {
      await tester.tapAt(charOnScreen(tester, 7));
      await tester.pump(kDoubleTapTimeout);
      await tester.pumpAndSettle();
      final menu = find.byKey(const ValueKey('markup-menu'));
      expect(menu, findsOneWidget);
      return menu;
    }

    Finder inMenu(Finder menu, String tooltip) =>
        find.descendant(of: menu, matching: find.byTooltip(tooltip));

    var menu = await openMenu();
    await tester.tap(inMenu(menu, 'Lock'));
    await tester.pumpAndSettle();
    expect(markups(session).single.isLocked, isTrue);
    expect(inMenu(menu, 'Unlock'), findsOneWidget);
    for (final gone in ['Delete', 'Style', 'Squiggly underline', 'Lock']) {
      expect(inMenu(menu, gone), findsNothing, reason: gone);
    }
    expect(find.byKey(const ValueKey('markup-end')), findsNothing);

    await tester.tap(find.byTooltip('Undo'));
    await tester.pumpAndSettle();
    expect(markups(session).single.isLocked, isFalse);
    await tester.tap(find.byTooltip('Redo'));
    await tester.pumpAndSettle();
    expect(markups(session).single.isLocked, isTrue);

    menu = find.byKey(const ValueKey('markup-menu'));
    if (menu.evaluate().isEmpty) menu = await openMenu();
    await tester.tap(inMenu(menu, 'Unlock'));
    await tester.pumpAndSettle();
    expect(markups(session).single.isLocked, isFalse);
    expect(inMenu(menu, 'Delete'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-ANNO-008 a tap on locked ink opens a menu that unlocks it, '
      'never the lasso', (tester) async {
    final (:session, tools: _, engine: _) = await open(tester);
    await tester.runAsync(
      () => session.apply(
        AddAnnotations([
          InkAnnotation(
            id: 'ink',
            pageIndex: 0,
            strokes: [
              InkStroke(const [PdfPoint(100, 600), PdfPoint(200, 600)]),
            ],
            width: 4,
            flags: Annotation.printFlag | Annotation.lockedFlag,
            byDoxa: true,
          ),
        ]),
      ),
    );
    await tester.pumpAndSettle();
    final view = find.byType(ReaderView);
    final reader = tester.widget<ReaderView>(view).controller;
    final rect = reader.documentRect(0, const PdfRect(150, 600, 150, 600))!;
    final onInk =
        tester.getTopLeft(view) + (rect.topLeft - reader.offset) * reader.zoom;

    await tester.tapAt(onInk);
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    final menu = find.byKey(const ValueKey('locked-menu'));
    expect(menu, findsOneWidget);
    expect(find.byKey(const ValueKey('lasso-menu')), findsNothing);

    await tester.tap(
      find.descendant(of: menu, matching: find.byTooltip('Unlock')),
    );
    // The unlocked ink is drawn into its tiles again: let that real work
    // finish, as pumpAndSettle cannot.
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump();
    expect(session.annotations.page(0)['ink']!.isLocked, isFalse);
    expect(menu, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-NOTE-006 with the stamp tool, a finger tap and a stylus '
      'tap each place a stamp there; a finger drag places none (#345)', (
    tester,
  ) async {
    final (:session, :tools, engine: _) = await open(tester);
    tools.select(AnnotationTool.stamp);
    await tester.pumpAndSettle();
    final view = find.byType(ReaderView);
    final reader = tester.widget<ReaderView>(view).controller;
    Offset at(PdfPoint p) {
      final rect = reader.documentRect(0, PdfRect(p.x, p.y, p.x, p.y))!;
      return tester.getTopLeft(view) +
          (rect.topLeft - reader.offset) * reader.zoom;
    }

    List<StampAnnotation> stamps() => session.annotations
        .page(0)
        .values
        .whereType<StampAnnotation>()
        .toList();

    await tester.tapAt(at(const PdfPoint(150, 600)));
    // A single tap: the page waits to see that no second one follows.
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    expect(stamps(), hasLength(1));
    final first = stamps().single.rect;
    expect((first.left + first.right) / 2, closeTo(150, 1));
    expect((first.bottom + first.top) / 2, closeTo(600, 1));

    await tester.tapAt(
      at(const PdfPoint(300, 500)),
      kind: PointerDeviceKind.stylus,
    );
    await tester.pumpAndSettle();
    expect(stamps(), hasLength(2));

    await tester.dragFrom(at(const PdfPoint(300, 300)), const Offset(0, -80));
    await tester.pumpAndSettle();
    expect(stamps(), hasLength(2));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-NOTE-006 a tap on a stamp selects it with the lasso box; '
      'on a locked stamp it opens the menu that unlocks it (#344)', (
    tester,
  ) async {
    final (:session, tools: _, engine: _) = await open(tester);
    final stamp = StampAnnotation(
      id: DoxaMarker.newId(),
      pageIndex: 0,
      rect: const PdfRect(120, 560, 200, 600),
      text: 'Review',
      color: 0xE03131,
      byDoxa: true,
    );
    await tester.runAsync(() => session.apply(AddAnnotations([stamp])));
    await tester.pumpAndSettle();
    final view = find.byType(ReaderView);
    final reader = tester.widget<ReaderView>(view).controller;
    // The middle of the stamp, far from its frame.
    final rect = reader.documentRect(0, const PdfRect(160, 580, 160, 580))!;
    final onStamp =
        tester.getTopLeft(view) + (rect.topLeft - reader.offset) * reader.zoom;

    // The page draws it: its frame's left side is red on the white page.
    final frame = reader.documentRect(
      0,
      const PdfRect(120.6, 580, 120.6, 580),
    )!;
    final onFrame =
        tester.getTopLeft(view) + (frame.topLeft - reader.offset) * reader.zoom;
    final (r, g, b) = await _pixel(tester, view, onFrame);
    expect(r, greaterThan(150));
    expect(g, lessThan(120));
    expect(b, lessThan(120));

    await tester.tapAt(onStamp);
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('lasso-menu')), findsOneWidget);

    await tester.tap(find.byTooltip('Lock'));
    await tester.pumpAndSettle();
    expect(session.annotations.page(0)[stamp.id]!.isLocked, isTrue);
    expect(find.byKey(const ValueKey('lasso-menu')), findsNothing);

    await tester.tapAt(onStamp);
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    final menu = find.byKey(const ValueKey('locked-menu'));
    expect(menu, findsOneWidget);
    await tester.tap(
      find.descendant(of: menu, matching: find.byTooltip('Unlock')),
    );
    // The journal and the page are updated with real work: let it finish,
    // as pumpAndSettle cannot.
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump();
    expect(session.annotations.page(0)[stamp.id]!.isLocked, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-NOTE-004 the stylus draws a rectangle on the page, a tap '
      'on its outline selects it, and undo removes it (#234)', (tester) async {
    final (:session, :tools, engine: _) = await open(tester);
    tools
      ..select(AnnotationTool.shape)
      ..choosePreset(
        AnnotationTool.shape,
        tools
            .presets(AnnotationTool.shape)
            .indexWhere((p) => p.shape == ShapeChoice.rectangle),
      );
    await tester.pumpAndSettle();
    final view = find.byType(ReaderView);
    final reader = tester.widget<ReaderView>(view).controller;
    Offset at(PdfPoint p) {
      final rect = reader.documentRect(0, PdfRect(p.x, p.y, p.x, p.y))!;
      return tester.getTopLeft(view) +
          (rect.topLeft - reader.offset) * reader.zoom;
    }

    final pen = await tester.startGesture(
      at(const PdfPoint(150, 600)),
      kind: PointerDeviceKind.stylus,
    );
    await pen.moveTo(at(const PdfPoint(200, 560)));
    await pen.moveTo(at(const PdfPoint(300, 500)));
    await tester.pump();
    // Autosave waits while the shape is drawn.
    expect(session.strokeInProgress!(), isTrue);
    await pen.up();
    await tester.pumpAndSettle();
    expect(session.strokeInProgress!(), isFalse);
    // The page draws it: its left side is blue on the white page.
    final (r, g, b) = await _pixel(tester, view, at(const PdfPoint(150, 550)));
    expect(b - r, greaterThan(80));
    expect(r + g + b, lessThan(600));
    expect(
      session.annotations.page(0).values.whereType<ShapeAnnotation>(),
      hasLength(1),
    );

    tools.select(AnnotationTool.select);
    await tester.pumpAndSettle();
    await tester.tapAt(at(const PdfPoint(150, 550)));
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('lasso-menu')), findsOneWidget);

    await tester.runAsync(session.undo);
    await tester.pumpAndSettle();
    expect(
      session.annotations.page(0).values.whereType<ShapeAnnotation>(),
      isEmpty,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final kind in [PointerDeviceKind.touch, PointerDeviceKind.stylus]) {
    testWidgets('FR-NOTE-004 with the shape tool still on, a ${kind.name} tap '
        'selects a rectangle, a drag moves it and a corner resizes it, and a '
        'tap on nothing lets it go (#234)', (tester) async {
      final (:session, :tools, engine: _) = await open(tester);
      final shape = ShapeAnnotation(
        id: DoxaMarker.newId(),
        pageIndex: 0,
        kind: ShapeKind.rectangle,
        rect: const PdfRect(150, 500, 300, 600),
        width: 2,
        byDoxa: true,
      );
      await tester.runAsync(() => session.apply(AddAnnotations([shape])));
      tools.select(AnnotationTool.shape);
      await tester.pumpAndSettle();
      final view = find.byType(ReaderView);
      final reader = tester.widget<ReaderView>(view).controller;
      Offset at(double x, double y) {
        final rect = reader.documentRect(0, PdfRect(x, y, x, y))!;
        return tester.getTopLeft(view) +
            (rect.topLeft - reader.offset) * reader.zoom;
      }

      Future<void> tap(Offset position) async {
        await tester.tapAt(position, kind: kind);
        await tester.pump(kDoubleTapTimeout);
        await tester.pumpAndSettle();
      }

      Future<ShapeAnnotation> drag(Offset from, Offset to) async {
        final pointer = await tester.startGesture(from, kind: kind);
        for (var i = 1; i <= 10; i++) {
          await pointer.moveTo(Offset.lerp(from, to, i / 10)!);
          await tester.pump();
        }
        await pointer.up();
        // The journal is written with real work: let it finish.
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 300)),
        );
        await tester.pumpAndSettle();
        return session.annotations.page(0).values.single as ShapeAnnotation;
      }

      final menu = find.byKey(const ValueKey('lasso-menu'));
      await tap(at(150, 550));
      expect(menu, findsOneWidget);

      final view0 = reader.offset;
      final moved = await drag(at(225, 550), at(245, 520));
      expect(reader.offset, view0, reason: 'the page must not pan');
      expect(moved.rect.left, closeTo(170, 1));
      expect(moved.rect.bottom, closeTo(470, 1));
      expect(moved.rect.width, closeTo(150, 0.01));

      final resized = await drag(at(320, 470), at(395, 420));
      expect(resized.rect.width, closeTo(225, 3));
      expect(resized.rect.left, closeTo(170, 1));
      expect(reader.offset, view0);

      await tap(at(100, 550));
      expect(menu, findsNothing);
      expect(session.annotations.page(0).values.single, resized);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('FR-ANNO-008 undoing the lock of locked ink lets its menu go: '
      'the next tap selects the ink (#316)', (tester) async {
    final (:session, tools: _, engine: _) = await open(tester);
    final ink = InkAnnotation(
      id: 'ink',
      pageIndex: 0,
      strokes: [
        InkStroke(const [PdfPoint(100, 600), PdfPoint(200, 600)]),
      ],
      width: 4,
      byDoxa: true,
    );
    await tester.runAsync(() async {
      await session.apply(AddAnnotations([ink]));
      await session.apply(
        UpdateAnnotation(
          before: ink,
          after: ink.copyWith(flags: ink.flags | Annotation.lockedFlag),
        ),
      );
    });
    await tester.pumpAndSettle();
    final view = find.byType(ReaderView);
    final reader = tester.widget<ReaderView>(view).controller;
    final rect = reader.documentRect(0, const PdfRect(150, 600, 150, 600))!;
    final onInk =
        tester.getTopLeft(view) + (rect.topLeft - reader.offset) * reader.zoom;
    Future<void> settleInk() async {
      // Ink is drawn into its tiles again: let that real work finish, as
      // pumpAndSettle cannot.
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pump();
    }

    await tester.tapAt(onInk);
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('locked-menu')), findsOneWidget);

    await tester.tap(find.byTooltip('Undo'));
    await settleInk();
    expect(session.annotations.page(0)['ink']!.isLocked, isFalse);
    expect(find.byKey(const ValueKey('locked-menu')), findsNothing);

    await tester.tapAt(onInk);
    await tester.pump(kDoubleTapTimeout);
    await settleInk();
    expect(find.byKey(const ValueKey('lasso-menu')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-ANNO-008 a redo that locks the ink the lasso holds lets '
      'the selection go (#316)', (tester) async {
    final (:session, tools: _, engine: _) = await open(tester);
    final ink = InkAnnotation(
      id: 'ink',
      pageIndex: 0,
      strokes: [
        InkStroke(const [PdfPoint(100, 600), PdfPoint(200, 600)]),
      ],
      width: 4,
      byDoxa: true,
    );
    await tester.runAsync(() async {
      await session.apply(AddAnnotations([ink]));
      await session.apply(
        UpdateAnnotation(
          before: ink,
          after: ink.copyWith(flags: ink.flags | Annotation.lockedFlag),
        ),
      );
      await session.undo();
    });
    await tester.pumpAndSettle();
    final view = find.byType(ReaderView);
    final reader = tester.widget<ReaderView>(view).controller;
    final rect = reader.documentRect(0, const PdfRect(150, 600, 150, 600))!;
    final onInk =
        tester.getTopLeft(view) + (rect.topLeft - reader.offset) * reader.zoom;
    Future<void> settleInk() async {
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pump();
    }

    await tester.tapAt(onInk);
    await tester.pump(kDoubleTapTimeout);
    await settleInk();
    expect(find.byKey(const ValueKey('lasso-menu')), findsOneWidget);

    await tester.tap(find.byTooltip('Redo'));
    await settleInk();
    expect(session.annotations.page(0)['ink']!.isLocked, isTrue);
    expect(find.byKey(const ValueKey('lasso-menu')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-MARK-005 a tap a few pixels off a markup still opens its '
      'menu; a tap far from it does not', (tester) async {
    await open(tester);
    await tester.longPressAt(charOnScreen(tester, 6));
    await tester.pumpAndSettle();
    await tester.tap(inSelectionBar('Underline'));
    await tester.pumpAndSettle();
    final menu = find.byKey(const ValueKey('markup-menu'));
    // The line's box runs from 700 to 712 pt; char 7's centre is 6 pt up.
    final centre = charOnScreen(tester, 7);
    final reader = tester
        .widget<ReaderView>(find.byType(ReaderView))
        .controller;
    final ptOnScreen =
        (reader.documentRect(0, const PdfRect(0, 0, 1, 1))!.width) *
        reader.zoom;

    Future<void> tapAt(Offset position) async {
      await tester.tapAt(position);
      await tester.pump(kDoubleTapTimeout);
      await tester.pumpAndSettle();
    }

    // 6 pt from the centre is the box's edge; 8 px further is off it.
    await tapAt(centre + Offset(0, 6 * ptOnScreen + 8));
    expect(menu, findsOneWidget);
    await tapAt(centre + const Offset(600, 0)); // closes the menu
    expect(menu, findsNothing);

    await tapAt(centre + Offset(0, 6 * ptOnScreen + 40));
    expect(menu, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-MARK-009 an area highlight\'s menu offers no other '
      'markup kind', (tester) async {
    final (:session, :tools, engine: _) = await open(tester);
    await tester.tap(find.byKey(const ValueKey('tool-smartHighlighter')));
    await tester.pumpAndSettle();
    tools.updatePreset(
      AnnotationTool.smartHighlighter,
      tools.chosenIndex(AnnotationTool.smartHighlighter),
      tools.preset(AnnotationTool.smartHighlighter)!.copyWith(area: true),
    );
    final gesture = await tester.startGesture(
      charOnScreen(tester, 0) + const Offset(0, 60),
      kind: PointerDeviceKind.stylus,
    );
    for (var i = 1; i <= 12; i++) {
      await gesture.moveTo(charOnScreen(tester, i * 2) + const Offset(0, 160));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();
    final [area] = markups(session);
    expect(area.area, isTrue);

    // Back to reading, then a tap inside the rectangle opens its menu.
    tools.select(null);
    await tester.pumpAndSettle();
    await tester.tapAt(charOnScreen(tester, 8) + const Offset(0, 110));
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    final menu = find.byKey(const ValueKey('markup-menu'));
    expect(menu, findsOneWidget);
    expect(
      find.descendant(of: menu, matching: find.byTooltip('Squiggly underline')),
      findsNothing,
    );
    expect(
      find.descendant(of: menu, matching: find.byTooltip('Delete')),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-MARK-006 an area highlight\'s corner handles resize it, '
      'the opposite corner staying, in one undo step', (tester) async {
    final (:session, :tools, engine: _) = await open(tester);
    await tester.tap(find.byKey(const ValueKey('tool-smartHighlighter')));
    await tester.pumpAndSettle();
    tools.updatePreset(
      AnnotationTool.smartHighlighter,
      tools.chosenIndex(AnnotationTool.smartHighlighter),
      tools.preset(AnnotationTool.smartHighlighter)!.copyWith(area: true),
    );
    final gesture = await tester.startGesture(
      charOnScreen(tester, 0) + const Offset(0, 60),
      kind: PointerDeviceKind.stylus,
    );
    for (var i = 1; i <= 12; i++) {
      await gesture.moveTo(charOnScreen(tester, i * 2) + const Offset(0, 160));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();
    final [area] = markups(session);
    final before = TextMarkup.boundsOfQuads(area.quads).normalized();

    tools.select(null);
    await tester.pumpAndSettle();
    await tester.tapAt(charOnScreen(tester, 8) + const Offset(0, 110));
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    // Corner 2 is the top right; pull it up and to the right.
    final corner = find.byKey(const ValueKey('area-corner-2'));
    expect(corner, findsOneWidget);
    expect(find.byKey(const ValueKey('markup-end')), findsNothing);
    final from = tester.getCenter(corner);
    final drag = await tester.startGesture(from);
    for (var i = 1; i <= 10; i++) {
      await drag.moveTo(from + Offset(4.0 * i, -3.0 * i));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await drag.up();
    await tester.pumpAndSettle();
    final after = TextMarkup.boundsOfQuads(markups(session).single.quads)
        .normalized();
    expect(after.left, closeTo(before.left, 1e-6));
    expect(after.bottom, closeTo(before.bottom, 1e-6));
    expect(after.right, greaterThan(before.right));
    expect(after.top, greaterThan(before.top));
    expect(markups(session).single.area, isTrue);

    await tester.tap(find.byTooltip('Undo'));
    await tester.pumpAndSettle();
    expect(
      TextMarkup.boundsOfQuads(markups(session).single.quads).normalized(),
      before,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  /// The reader with one stroke of Doxa ink from (100, 740) to (200, 760)
  /// on page 0, and where a point of the page is on the screen.
  Future<
    ({
      AnnotationSession session,
      AnnotationTools tools,
      Offset Function(double x, double y) onScreen,
    })
  >
  openWithInk(WidgetTester tester) async {
    final (:session, :tools, engine: _) = await open(tester);
    await tester.runAsync(
      () => session.apply(
        AddAnnotations([
          InkAnnotation(
            id: 'ink',
            pageIndex: 0,
            strokes: [
              InkStroke(const [PdfPoint(100, 740), PdfPoint(200, 760)]),
            ],
            width: 2,
            byDoxa: true,
          ),
        ]),
      ),
    );
    await tester.pumpAndSettle();
    Offset onScreen(double x, double y) {
      final view = find.byType(ReaderView);
      final reader = tester.widget<ReaderView>(view).controller;
      final rect = reader.documentRect(0, PdfRect(x, y, x, y))!;
      return tester.getTopLeft(view) +
          (rect.topLeft - reader.offset) * reader.zoom;
    }

    return (session: session, tools: tools, onScreen: onScreen);
  }

  Future<void> tapWith(
    WidgetTester tester,
    Offset at, {
    PointerDeviceKind kind = PointerDeviceKind.touch,
  }) async {
    final pointer = await tester.startGesture(at, kind: kind);
    await pointer.up();
    // A finger's single tap counts once the double tap can no longer come.
    await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
  }

  testWidgets('FR-ANNO-008 a locked area highlight has no corner handles '
      '(#316)', (tester) async {
    final (:session, :tools, engine: _) = await open(tester);
    await tester.tap(find.byKey(const ValueKey('tool-smartHighlighter')));
    await tester.pumpAndSettle();
    tools.updatePreset(
      AnnotationTool.smartHighlighter,
      tools.chosenIndex(AnnotationTool.smartHighlighter),
      tools.preset(AnnotationTool.smartHighlighter)!.copyWith(area: true),
    );
    final gesture = await tester.startGesture(
      charOnScreen(tester, 0) + const Offset(0, 60),
      kind: PointerDeviceKind.stylus,
    );
    for (var i = 1; i <= 12; i++) {
      await gesture.moveTo(charOnScreen(tester, i * 2) + const Offset(0, 160));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();
    tools.select(null);
    await tester.pumpAndSettle();
    await tester.tapAt(charOnScreen(tester, 8) + const Offset(0, 110));
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('area-corner-2')), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('markup-menu')),
        matching: find.byTooltip('Lock'),
      ),
    );
    await tester.pumpAndSettle();
    expect(markups(session).single.isLocked, isTrue);
    expect(find.byKey(const ValueKey('markup-menu')), findsOneWidget);
    expect(find.byKey(const ValueKey('area-corner-2')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('#280 a finger tap near handwriting selects it with the '
      "lasso's box and menu; a tap far from it does not", (tester) async {
    final (session: _, tools: _, :onScreen) = await openWithInk(tester);
    final menu = find.byKey(const ValueKey('lasso-menu'));
    // The stroke passes (150, 750); 8 px below its edge.
    await tapWith(tester, onScreen(150, 750) + const Offset(0, 9));
    expect(menu, findsOneWidget);

    // Away from it: the selection goes.
    await tapWith(tester, onScreen(150, 750) + const Offset(0, 60));
    expect(menu, findsNothing);
    await tapWith(tester, onScreen(150, 750) + const Offset(0, 40));
    expect(menu, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('#280 with the select tool, a pen tap selects ink or markup, '
      'the pen moves the selected ink, and a tap on nothing clears it', (
    tester,
  ) async {
    final (:session, :tools, :onScreen) = await openWithInk(tester);
    tools.select(AnnotationTool.select);
    await tester.pumpAndSettle();
    final lassoMenu = find.byKey(const ValueKey('lasso-menu'));
    final markupMenu = find.byKey(const ValueKey('markup-menu'));

    await tapWith(
      tester,
      onScreen(150, 750) + const Offset(0, 6),
      kind: PointerDeviceKind.stylus,
    );
    expect(lassoMenu, findsOneWidget);

    // A pen drag inside the box moves the ink.
    final pen = await tester.startGesture(
      onScreen(150, 750),
      kind: PointerDeviceKind.stylus,
    );
    for (var i = 1; i <= 5; i++) {
      await pen.moveTo(onScreen(150, 750 - 8.0 * i));
      await tester.pump();
    }
    await pen.up();
    await tester.pumpAndSettle();
    // The session writes the move to its journal and the document with
    // real I/O, which fake time never runs (the database would wait for it).
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pumpAndSettle();
    final moved = session.annotations.page(0)['ink']! as InkAnnotation;
    expect(moved.strokes.single.points.first.y, closeTo(700, 0.5));
    expect(tools.active, AnnotationTool.select);

    // A pen tap on nothing clears the selection.
    await tapWith(tester, onScreen(400, 500), kind: PointerDeviceKind.stylus);
    expect(lassoMenu, findsNothing);

    // On text markup, a pen tap opens its menu.
    await tester.longPressAt(charOnScreen(tester, 6));
    await tester.pumpAndSettle();
    await tester.tap(inSelectionBar('Highlight'));
    await tester.pumpAndSettle();
    await tapWith(
      tester,
      charOnScreen(tester, 7),
      kind: PointerDeviceKind.stylus,
    );
    expect(markupMenu, findsOneWidget);
    expect(lassoMenu, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('#280 with no tool, the pen writes in the pen\'s preset, '
      'blue by default; a finger tap still selects', (tester) async {
    final (:session, :tools, :onScreen) = await openWithInk(tester);
    expect(tools.active, isNull);
    await dragOnView(tester, onScreen(100, 600), onScreen(250, 620));
    // The session writes the stroke with real I/O (see the move above).
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pumpAndSettle();
    final drawn = [
      for (final a in session.annotations.page(0).values)
        if (a is InkAnnotation && a.id != 'ink') a,
    ];
    expect(drawn, hasLength(1));
    expect(
      0xFF000000 | drawn.single.color!,
      tools.preset(AnnotationTool.pen)!.colour,
    );
    expect(tools.preset(AnnotationTool.pen)!.colour, 0xFF1971C2);
    expect(find.byKey(const ValueKey('lasso-menu')), findsNothing);

    await tapWith(tester, onScreen(150, 750) + const Offset(0, 6));
    expect(find.byKey(const ValueKey('lasso-menu')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('#280 the select tool: a pen tap selects, a pen drag away '
      'from the selection draws nothing, and the lasso keeps the '
      'selection', (tester) async {
    final (:session, :tools, :onScreen) = await openWithInk(tester);
    final lassoMenu = find.byKey(const ValueKey('lasso-menu'));
    await tester.tap(find.byKey(const ValueKey('tool-select')));
    await tester.pumpAndSettle();
    expect(tools.active, AnnotationTool.select);

    await tapWith(
      tester,
      onScreen(150, 750) + const Offset(0, 6),
      kind: PointerDeviceKind.stylus,
    );
    expect(lassoMenu, findsOneWidget);

    // A drag that would be a lasso around the ink selects nothing new and
    // leaves no mark.
    await tapWith(tester, onScreen(400, 500), kind: PointerDeviceKind.stylus);
    expect(lassoMenu, findsNothing);
    // Downwards, so that the page, already at its top, stays in place.
    await dragOnView(tester, onScreen(260, 775), onScreen(60, 730));
    expect(lassoMenu, findsNothing);
    expect(session.annotations.page(0), hasLength(1));

    // Selected with the select tool, the ink stays selected in the lasso.
    await tapWith(tester, onScreen(150, 750), kind: PointerDeviceKind.stylus);
    expect(lassoMenu, findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tool-lasso')));
    await tester.pumpAndSettle();
    expect(lassoMenu, findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('#424 with the select tool, a pen drag moves the page with the '
      'pen and keeps the selection', (tester) async {
    final (:session, :tools, :onScreen) = await openWithInk(tester);
    tools.select(AnnotationTool.select);
    await tester.pumpAndSettle();
    await tapWith(
      tester,
      onScreen(150, 750) + const Offset(0, 6),
      kind: PointerDeviceKind.stylus,
    );
    final lassoMenu = find.byKey(const ValueKey('lasso-menu'));
    expect(lassoMenu, findsOneWidget);

    final at = onScreen(300, 500);
    final pen = await tester.startGesture(at, kind: PointerDeviceKind.stylus);
    for (var i = 1; i <= 10; i++) {
      await pen.moveBy(const Offset(0, -10));
      await tester.pump(const Duration(milliseconds: 10));
    }
    // What was under the pen still is.
    expect(onScreen(300, 500).dy, closeTo(at.dy - 100, 0.5));
    await tester.pump(const Duration(seconds: 1));
    await pen.up();
    await tester.pumpAndSettle();
    expect(session.annotations.page(0), hasLength(1));
    expect(lassoMenu, findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-INK-008 a finger tap clears the lasso selection, not the '
      'bars', (tester) async {
    final (:session, :tools, engine: _) = await open(tester);
    await tester.runAsync(
      () => session.apply(
        AddAnnotations([
          InkAnnotation(
            id: 'ink',
            pageIndex: 0,
            strokes: [
              InkStroke(const [PdfPoint(100, 740), PdfPoint(200, 760)]),
            ],
            width: 2,
            byDoxa: true,
          ),
        ]),
      ),
    );
    await tester.pumpAndSettle();
    Offset onScreen(double x, double y) {
      final view = find.byType(ReaderView);
      final reader = tester.widget<ReaderView>(view).controller;
      final rect = reader.documentRect(0, PdfRect(x, y, x, y))!;
      return tester.getTopLeft(view) +
          (rect.topLeft - reader.offset) * reader.zoom;
    }

    tools.select(AnnotationTool.lasso);
    await tester.pumpAndSettle();
    final pen = await tester.startGesture(
      onScreen(60, 730),
      kind: PointerDeviceKind.stylus,
    );
    for (final (x, y) in [
      (260.0, 730.0),
      (260.0, 775.0),
      (60.0, 775.0),
      (60.0, 732.0),
    ]) {
      await pen.moveTo(onScreen(x, y));
      await tester.pump();
    }
    await pen.up();
    await tester.pumpAndSettle();
    final menu = find.byKey(const ValueKey('lasso-menu'));
    expect(menu, findsOneWidget);
    final search = find.byTooltip('Search');
    expect(search, findsOneWidget);

    // A finger tap away from the selection: the selection goes, the bars
    // stay.
    await tester.tapAt(onScreen(400, 600));
    await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
    expect(menu, findsNothing);
    expect(search, findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('FR-INK-008 the lasso menu follows the reader into full screen '
      'and goes with the selection', (tester) async {
    final (:session, :tools, engine: _) = await open(tester);
    await tester.runAsync(
      () => session.apply(
        AddAnnotations([
          InkAnnotation(
            id: 'ink',
            pageIndex: 0,
            strokes: [
              InkStroke(const [PdfPoint(100, 740), PdfPoint(200, 760)]),
            ],
            width: 2,
            byDoxa: true,
          ),
        ]),
      ),
    );
    await tester.pumpAndSettle();
    Offset onScreen(double x, double y) {
      final view = find.byType(ReaderView);
      final reader = tester.widget<ReaderView>(view).controller;
      final rect = reader.documentRect(0, PdfRect(x, y, x, y))!;
      return tester.getTopLeft(view) +
          (rect.topLeft - reader.offset) * reader.zoom;
    }

    tools.select(AnnotationTool.lasso);
    await tester.pumpAndSettle();
    final pen = await tester.startGesture(
      onScreen(60, 730),
      kind: PointerDeviceKind.stylus,
    );
    for (final (x, y) in [
      (260.0, 730.0),
      (260.0, 775.0),
      (60.0, 775.0),
      (60.0, 732.0),
    ]) {
      await pen.moveTo(onScreen(x, y));
      await tester.pump();
    }
    await pen.up();
    await tester.pumpAndSettle();
    final menu = find.byKey(const ValueKey('lasso-menu'));
    expect(menu, findsOneWidget);
    // Full screen from the view options lays the reader out again while
    // the menu shows; the menu must stay usable.
    await tester.tap(find.byTooltip('View options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Full screen'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(menu, findsOneWidget);

    // A finger tap away from the selection: the selection goes, the bars
    // stay.
    await tester.tapAt(onScreen(400, 600));
    await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
    expect(menu, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-TEXT-007 a drag on a page without text shows the hint once '
      'per visit and its action enables Rectangle mode', (tester) async {
    final (:session, :tools, engine: _) = await open(
      tester,
      pages: const [
        FakePage(),
        FakePage(text: 'Doxa helps you study'),
      ],
    );
    tools.choosePreset(AnnotationTool.smartHighlighter, 2);
    await tester.tap(find.byKey(const ValueKey('tool-underline')));
    await tester.pumpAndSettle();

    final view = find.byType(ReaderView);
    final center = tester.getCenter(view);
    final from = center - const Offset(100, 40);
    final to = center + const Offset(100, 40);
    final l10n = AppLocalizations.of(tester.element(view));

    await dragOnView(tester, from, to);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.text(l10n.markupNoTextRecognise), findsOneWidget);
    expect(find.text(l10n.markupUseRectangle), findsOneWidget);

    // Dismissing and dragging again on the same page stays silent.
    ScaffoldMessenger.of(tester.element(view)).removeCurrentSnackBar();
    await tester.pumpAndSettle();
    await dragOnView(tester, from, to);
    expect(find.byType(SnackBar), findsNothing);

    // Visiting another page (with text: stays silent) and returning shows
    // the hint again.
    final reader = tester.widget<ReaderView>(view).controller;
    reader.goToPage(1);
    await tester.pumpAndSettle();
    await dragOnView(tester, from, to);
    expect(find.byType(SnackBar), findsNothing);

    reader.goToPage(0);
    await tester.pumpAndSettle();
    await dragOnView(tester, from, to);
    expect(find.byType(SnackBar), findsOneWidget);

    // The action switches to the smart highlighter with its current preset's
    // Rectangle mode on.
    await tester.tap(find.text(l10n.markupUseRectangle));
    await tester.pumpAndSettle();
    expect(tools.active, AnnotationTool.smartHighlighter);
    expect(tools.chosenIndex(AnnotationTool.smartHighlighter), 2);
    expect(tools.preset(AnnotationTool.smartHighlighter)!.area, isTrue);

    await dragOnView(tester, from, to);
    expect(find.byType(SnackBar), findsNothing);
    expect(markups(session).single.area, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-TEXT-007 a page with text never shows the no-text hint', (
    tester,
  ) async {
    final (:session, tools: _, engine: _) = await open(tester);
    await tester.tap(find.byKey(const ValueKey('tool-smartHighlighter')));
    await tester.pumpAndSettle();

    await dragOnView(
      tester,
      charOnScreen(tester, 0) + const Offset(0, 120),
      charOnScreen(tester, 10) + const Offset(0, 120),
    );
    expect(markups(session), isEmpty);
    expect(find.byType(SnackBar), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
