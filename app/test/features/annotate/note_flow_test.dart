// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_engine/testing.dart';
import 'package:doxa_pdf/features/annotate/annotation_tools.dart';
import 'package:doxa_pdf/features/annotate/preset_style_panel.dart';
import 'package:doxa_pdf/features/library/library_database.dart';
import 'package:doxa_pdf/features/library/library_repository.dart';
import 'package:doxa_pdf/features/reader/annotation_session.dart';
import 'package:doxa_pdf/features/reader/reader_controller.dart';
import 'package:doxa_pdf/features/reader/reader_geometry.dart';
import 'package:doxa_pdf/features/reader/reader_page.dart';
import 'package:doxa_pdf/features/reader/reader_view.dart';
import 'package:doxa_pdf/features/settings/app_settings.dart';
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

  /// Where [note]'s icon is on the screen.
  Rect iconOnScreen(WidgetTester tester, TextNote note) {
    final reader = readerOf(tester);
    final box = reader.noteRect(note)!;
    final origin = tester.getTopLeft(find.byType(ReaderView));
    return Rect.fromPoints(
      origin + (box.topLeft - reader.offset) * reader.zoom,
      origin + (box.bottomRight - reader.offset) * reader.zoom,
    );
  }

  List<TextNote> notes(AnnotationSession session) => [
    ...session.annotations.page(0).values.whereType<TextNote>(),
  ];

  /// Lets the session's engine work finish.
  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pumpAndSettle();
  }

  /// A stylus stroke through [points], in small steps.
  Future<void> stylusThrough(WidgetTester tester, List<Offset> points) async {
    final gesture = await tester.startGesture(
      points.first,
      kind: PointerDeviceKind.stylus,
    );
    for (final (i, to) in points.indexed.skip(1)) {
      final from = points[i - 1];
      for (var step = 1; step <= 6; step++) {
        await gesture.moveTo(Offset.lerp(from, to, step / 6)!);
        await tester.pump(const Duration(milliseconds: 16));
      }
    }
    await gesture.up();
    await tester.pumpAndSettle();
  }

  Future<void> pickNoteTool(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('tool-note')));
    await tester.pumpAndSettle();
  }

  Offset onPage(WidgetTester tester) =>
      tester.getCenter(find.byType(ReaderView)) + const Offset(0, -100);

  testWidgets('FR-NOTE-001 a stylus tap with the note tool places a note in '
      "the preset's colour under the tap and opens its editor; the text is "
      'one step to undo', (tester) async {
    final (:session, :tools, engine: _) = await open(tester);
    await pickNoteTool(tester);
    final at = onPage(tester);
    await tester.tapAt(at, kind: PointerDeviceKind.stylus);
    await settle(tester);

    final placed = notes(session).single;
    expect(placed.byDoxa, isTrue);
    expect(placed.color, tools.preset(AnnotationTool.note)!.colour & 0xFFFFFF);
    expect(iconOnScreen(tester, placed).contains(at), isTrue);
    expect(find.byKey(const ValueKey('note-editor')), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Check this proof');
    await tester.tap(find.text('Done'));
    await settle(tester);
    expect(find.byKey(const ValueKey('note-editor')), findsNothing);
    expect(notes(session).single.contents, 'Check this proof');

    await tester.runAsync(session.undo);
    await tester.pumpAndSettle();
    expect(notes(session).single.contents, isNot('Check this proof'));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-NOTE-001 the editor keeps working while the keyboard '
      'opens over the reader', (tester) async {
    final (:session, tools: _, engine: _) = await open(tester);
    await pickNoteTool(tester);
    await tester.tapAt(onPage(tester), kind: PointerDeviceKind.stylus);
    await settle(tester);
    // The keyboard opens while the reader is laid out.
    tester.view.viewInsets = const FakeViewPadding(bottom: 400);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Typed');
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('note-editor')),
        matching: find.text('Typed'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Done'));
    await settle(tester);
    expect(notes(session).single.contents, 'Typed');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-NOTE-001 the keyboard covers the page instead of '
      'resizing the reader, and the editor of a note near the top stays '
      'above it (#337)', (tester) async {
    await open(tester);
    await pickNoteTool(tester);
    final view = tester.getRect(find.byType(ReaderView));
    await tester.tapAt(
      Offset(view.center.dx, view.top + 40),
      kind: PointerDeviceKind.stylus,
    );
    await settle(tester);
    final before = readerOf(tester).viewSize;

    tester.view.viewInsets = const FakeViewPadding(bottom: 400);
    await tester.pumpAndSettle();
    // A view that shrank would lay out its pages and redraw their tiles on
    // every frame of the keyboard's animation.
    expect(readerOf(tester).viewSize, before);
    final keyboardTop = tester.view.physicalSize.height - 400;
    expect(
      tester.getRect(find.byKey(const ValueKey('note-editor'))).bottom,
      lessThanOrEqualTo(keyboardTop),
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  group('#315 the keyboard after a pen touch', () {
    const tapToType = 'Tap with your finger to type';
    Finder field() => find.byKey(const ValueKey('note-text'));
    bool penWrites(WidgetTester tester) =>
        tester.widget<TextField>(field()).stylusHandwritingEnabled;
    List<String> keyboardCalls(WidgetTester tester) => [
      for (final call in tester.testTextInput.log)
        if (call.method == 'TextInput.show' || call.method == 'TextInput.hide')
          call.method,
    ];

    testWidgets('FR-NOTE-001 a note placed with the pen has a placeholder '
        'that says to tap with a finger; the pen never writes in the field, '
        'and a finger tap hides and shows the keyboard, which brings back the '
        'usual placeholder', (tester) async {
      await open(tester);
      await pickNoteTool(tester);
      await tester.tapAt(onPage(tester), kind: PointerDeviceKind.stylus);
      await settle(tester);
      expect(tester.widget<TextField>(field()).decoration?.hintText, tapToType);
      expect(penWrites(tester), isFalse);

      tester.testTextInput.log.clear();
      await tester.tap(field());
      await tester.pump(const Duration(milliseconds: 100));
      final calls = keyboardCalls(tester);
      expect(
        calls.lastIndexOf('TextInput.show'),
        greaterThan(calls.indexOf('TextInput.hide')),
      );
      expect(calls, contains('TextInput.hide'));
      await tester.pumpAndSettle();
      expect(find.text(tapToType), findsNothing);
      expect(find.text('Write a note'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('FR-NOTE-001 after a finger, the editor shows no hint and a '
        'finger tap leaves the keyboard up', (tester) async {
      await open(tester);
      await pickNoteTool(tester);
      await tester.tapAt(onPage(tester));
      // A single tap: the page waits to see that no second one follows.
      await tester.pump(kDoubleTapTimeout);
      await settle(tester);
      expect(find.text(tapToType), findsNothing);

      tester.testTextInput.log.clear();
      await tester.tap(field());
      await tester.pump(const Duration(milliseconds: 100));
      expect(keyboardCalls(tester), isNot(contains('TextInput.hide')));
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('FR-NOTE-001 with pen handwriting on in Settings, the pen '
        'writes in the field and the editor shows no hint', (tester) async {
      final settings = SettingsController(MemorySettingsStore());
      settings.update(settings.value.copyWith(notePenHandwriting: true));
      await open(tester, settings: settings);
      await pickNoteTool(tester);
      await tester.tapAt(onPage(tester), kind: PointerDeviceKind.stylus);
      await settle(tester);
      expect(penWrites(tester), isTrue);
      expect(find.text(tapToType), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  testWidgets('FR-NOTE-001 a finger tap with the note tool places a note, '
      'and a finger drag scrolls without placing one', (tester) async {
    final (:session, tools: _, engine: _) = await open(tester);
    await pickNoteTool(tester);
    final at = onPage(tester);
    final reader = readerOf(tester);
    final offset = reader.offset;
    await tester.dragFrom(at, const Offset(0, -150));
    await settle(tester);
    expect(notes(session), isEmpty);
    expect(reader.offset, isNot(offset));

    await tester.tapAt(at);
    // A single tap: the page waits to see that no second one follows.
    await tester.pump(kDoubleTapTimeout);
    await settle(tester);
    final placed = notes(session).single;
    expect(iconOnScreen(tester, placed).contains(at), isTrue);
    expect(find.byKey(const ValueKey('note-editor')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-NOTE-001 a tap on a note opens it with its text, with no '
      'tool chosen; deleting it removes the note', (tester) async {
    final (:session, :tools, engine: _) = await open(tester);
    await pickNoteTool(tester);
    await tester.tapAt(onPage(tester), kind: PointerDeviceKind.stylus);
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'Read again');
    await tester.tap(find.text('Done'));
    await settle(tester);
    await pickNoteTool(tester);
    expect(tools.active, isNull);

    final note = notes(session).single;
    await tester.tapAt(iconOnScreen(tester, note).center);
    // A single tap: the page waits to see that no second one follows.
    await tester.pump(kDoubleTapTimeout);
    await settle(tester);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('note-editor')),
        matching: find.text('Read again'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Delete note'));
    await settle(tester);
    expect(notes(session), isEmpty);
    expect(find.byKey(const ValueKey('note-editor')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-ANNO-008 the editor locks its note with the text typed '
      'so far; the lock is one undo step', (tester) async {
    final (:session, tools: _, engine: _) = await open(tester);
    await pickNoteTool(tester);
    await tester.tapAt(onPage(tester), kind: PointerDeviceKind.stylus);
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'Keep');
    await tester.tap(find.byTooltip('Lock'));
    await settle(tester);
    expect(notes(session).single.isLocked, isTrue);
    expect(notes(session).single.contents, 'Keep');
    expect(tester.widget<TextField>(find.byType(TextField)).readOnly, isTrue);
    expect(find.byTooltip('Delete note'), findsNothing);

    await tester.tap(find.byTooltip('Undo'));
    await settle(tester);
    expect(notes(session).single.isLocked, isFalse);
    expect(notes(session).single.contents, 'Keep');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-ANNO-008 the open editor follows undo and redo: it never '
      'writes back undone text, and a relocked note drops its draft (#316)', (
    tester,
  ) async {
    final (:session, tools: _, engine: _) = await open(tester);
    await pickNoteTool(tester);
    await tester.tapAt(onPage(tester), kind: PointerDeviceKind.stylus);
    await settle(tester);
    final stored = notes(session).single.contents ?? '';
    String field() =>
        tester.widget<TextField>(find.byType(TextField)).controller!.text;
    await tester.enterText(find.byType(TextField), 'New');
    await tester.tap(find.byTooltip('Lock'));
    await settle(tester);

    await tester.tap(find.byTooltip('Undo'));
    await settle(tester);
    await tester.tap(find.byTooltip('Undo'));
    await settle(tester);
    expect(notes(session).single.contents ?? '', stored);
    expect(field(), stored);

    await tester.tap(find.byTooltip('Redo'));
    await settle(tester);
    await tester.tap(find.byTooltip('Redo'));
    await settle(tester);
    expect(notes(session).single.isLocked, isTrue);
    await tester.tap(find.byTooltip('Unlock'));
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'Draft');
    await tester.tap(find.byTooltip('Undo'));
    await settle(tester);
    expect(notes(session).single.isLocked, isTrue);
    expect(field(), 'New');

    await tester.tap(find.text('Done'));
    await settle(tester);
    expect(notes(session).single.contents, 'New');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-ANNO-008 a locked note opens read only, with Unlock', (
    tester,
  ) async {
    final (:session, tools: _, engine: _) = await open(tester);
    await tester.runAsync(
      () => session.apply(
        AddAnnotations([
          TextNote(
            id: 'note',
            pageIndex: 0,
            at: const PdfPoint(200, 500),
            contents: 'Fixed',
            flags: TextNote.defaultFlags | Annotation.lockedFlag,
            byDoxa: true,
          ),
        ]),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tapAt(iconOnScreen(tester, notes(session).single).center);
    await tester.pump(kDoubleTapTimeout);
    await settle(tester);
    final editor = find.byKey(const ValueKey('note-editor'));
    expect(editor, findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).readOnly, isTrue);
    expect(find.byTooltip('Unlock'), findsOneWidget);
    expect(find.byTooltip('Delete note'), findsNothing);

    await tester.tap(find.byTooltip('Unlock'));
    await settle(tester);
    expect(notes(session).single.isLocked, isFalse);
    expect(notes(session).single.contents, 'Fixed');
    expect(tester.widget<TextField>(find.byType(TextField)).readOnly, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-NOTE-001 a colour picked in the editor recolours the note, '
      'one step to undo', (tester) async {
    final (:session, :tools, engine: _) = await open(tester);
    await pickNoteTool(tester);
    await tester.tapAt(onPage(tester), kind: PointerDeviceKind.stylus);
    await settle(tester);
    final before = notes(session).single.color!;
    final other = presetSwatchesFor(highlights: true)
        .firstWhere((c) => c & 0xFFFFFF != before);
    await tester.tap(find.byKey(ValueKey('swatch-$other')));
    await settle(tester);
    expect(notes(session).single.color, other & 0xFFFFFF);
    await tester.runAsync(session.undo);
    await tester.pumpAndSettle();
    expect(notes(session).single.color, before);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-NOTE-001 FR-INK-008 the lasso selects a note and moves '
      'it, one step to undo', (tester) async {
    final (:session, :tools, engine: _) = await open(tester);
    await pickNoteTool(tester);
    await tester.tapAt(onPage(tester), kind: PointerDeviceKind.stylus);
    await settle(tester);
    await tester.tap(find.text('Done'));
    await settle(tester);
    final note = notes(session).single;
    final icon = iconOnScreen(tester, note);

    await tester.tap(find.byKey(const ValueKey('tool-lasso')));
    await tester.pumpAndSettle();
    final loop = icon.inflate(30);
    await stylusThrough(tester, [
      loop.topLeft,
      loop.topRight,
      loop.bottomRight,
      loop.bottomLeft,
      loop.topLeft,
    ]);
    expect(find.byKey(const ValueKey('lasso-menu')), findsOneWidget);

    await stylusThrough(tester, [
      icon.center,
      icon.center + const Offset(120, 60),
    ]);
    await settle(tester);
    final moved = iconOnScreen(tester, notes(session).single);
    expect(moved.center.dx, closeTo(icon.center.dx + 120, 1));
    expect(moved.center.dy, closeTo(icon.center.dy + 60, 1));
    expect(moved.size.width, closeTo(icon.size.width, 0.01));

    await tester.runAsync(session.undo);
    await tester.pumpAndSettle();
    expect(notes(session).single.at, note.at);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FR-NOTE-001 a note keeps its size on screen and its corner on '
      'the page at every zoom', (tester) async {
    final (:session, tools: _, engine: _) = await open(tester);
    await pickNoteTool(tester);
    await tester.tapAt(onPage(tester), kind: PointerDeviceKind.stylus);
    await settle(tester);
    await tester.tap(find.text('Done'));
    await settle(tester);
    final note = notes(session).single;
    final reader = readerOf(tester);
    final before = iconOnScreen(tester, note);
    final corner = reader
        .documentRect(0, PdfRect(note.at.x, note.at.y, note.at.x, note.at.y))!
        .topLeft;
    reader.zoomTo(reader.zoom * 2);
    await tester.pumpAndSettle();
    final after = iconOnScreen(tester, note);
    expect(after.size.width, closeTo(before.size.width, 0.01));
    expect(reader.noteRect(note)!.topLeft, corner);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  group('#303 FR-VIEW-017 a tap on an annotation in a page-turn zone', () {
    /// Two pages, one at a time, and a point in the right edge zone.
    Future<
      ({
        AnnotationSession session,
        AnnotationTools tools,
        ReaderController reader,
        Offset edge,
      })
    >
    paged(WidgetTester tester) async {
      final (:session, :tools, engine: _) = await open(
        tester,
        pages: const [
          FakePage(text: 'Doxa helps you study'),
          FakePage(text: 'Second page'),
        ],
      );
      final reader = readerOf(tester);
      reader.setOptions(
        reader.options.copyWith(mode: ReaderMode.singlePage, tapZones: true),
      );
      await tester.pumpAndSettle();
      final view = tester.getRect(find.byType(ReaderView));
      final edge = Offset(view.right - view.width * 0.08, view.center.dy);
      expect(reader.currentPage, 0);
      return (session: session, tools: tools, reader: reader, edge: edge);
    }

    Future<void> fingerTap(WidgetTester tester, Offset at) async {
      await tester.tapAt(at);
      await tester.pump(kDoubleTapTimeout);
      await settle(tester);
    }

    /// [at] (global) in PDF user space of page 0.
    PdfPoint user(WidgetTester tester, ReaderController reader, Offset at) =>
        reader.userPoint(
          0,
          reader.toDocument(at - tester.getTopLeft(find.byType(ReaderView))),
        )!;

    testWidgets('a tap on nothing there still turns the page', (tester) async {
      final (session: _, tools: _, :reader, :edge) = await paged(tester);
      await fingerTap(tester, edge);
      expect(reader.currentPage, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets("selects Doxa's ink there and keeps the page", (tester) async {
      final (:session, tools: _, :reader, :edge) = await paged(tester);
      final a = user(tester, reader, edge - const Offset(0, 30));
      final b = user(tester, reader, edge + const Offset(0, 30));
      await tester.runAsync(
        () => session.apply(
          AddAnnotations([
            InkAnnotation(
              id: 'ink',
              pageIndex: 0,
              strokes: [
                InkStroke([a, b]),
              ],
              width: 2,
              color: 0x000000,
              byDoxa: true,
            ),
          ]),
        ),
      );
      await settle(tester);
      await fingerTap(tester, edge);
      expect(reader.currentPage, 0);
      expect(find.byKey(const ValueKey('lasso-menu')), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('opens a note there and keeps the page', (tester) async {
      final (:session, tools: _, :reader, :edge) = await paged(tester);
      final corner = user(tester, reader, edge - const Offset(14, 14));
      await tester.runAsync(
        () => session.apply(
          AddAnnotations([
            TextNote(id: 'note', pageIndex: 0, at: corner, byDoxa: true),
          ]),
        ),
      );
      await settle(tester);
      await fingerTap(tester, edge);
      expect(reader.currentPage, 0);
      expect(find.byKey(const ValueKey('note-editor')), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('places a note there with the note tool and keeps the page', (
      tester,
    ) async {
      final (:session, tools: _, :reader, :edge) = await paged(tester);
      await pickNoteTool(tester);
      await fingerTap(tester, edge);
      expect(reader.currentPage, 0);
      expect(notes(session), hasLength(1));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
