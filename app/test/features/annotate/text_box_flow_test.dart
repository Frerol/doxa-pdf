// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'dart:io';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_engine/testing.dart';
import 'package:doxa_pdf/features/annotate/annotation_tools.dart';
import 'package:doxa_pdf/features/annotate/text_box_overlay.dart';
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
import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kDoubleTapTimeout;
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

  List<TextBoxAnnotation> boxes(AnnotationSession session) => [
    ...session.annotations.page(0).values.whereType<TextBoxAnnotation>(),
  ];

  Offset onPage(WidgetTester tester, [Offset by = Offset.zero]) =>
      tester.getCenter(find.byType(ReaderView)) + const Offset(-60, -100) + by;

  Rect onScreen(WidgetTester tester, TextBoxAnnotation box) {
    final reader = readerOf(tester);
    final rect = reader.documentRect(0, box.rect)!;
    final origin = tester.getTopLeft(find.byType(ReaderView));
    return Rect.fromPoints(
      origin + (rect.topLeft - reader.offset) * reader.zoom,
      origin + (rect.bottomRight - reader.offset) * reader.zoom,
    );
  }

  final field = find.byKey(const ValueKey('text-box-field'));
  final menu = find.byKey(const ValueKey('text-box-menu'));

  Future<void> pick(WidgetTester tester, AnnotationTools tools) async {
    tools.select(AnnotationTool.textBox);
    await tester.pumpAndSettle();
  }

  /// A finger tap, past the wait for a double tap.
  Future<void> fingerTap(WidgetTester tester, Offset at) async {
    await tester.tapAt(at);
    await tester.pump(kDoubleTapTimeout);
    await settle(tester);
  }

  /// Not awaited: it waits for a save that only runs with the test's clock.
  Future<void> undo(WidgetTester tester, AnnotationSession session) async {
    unawaited(session.undo());
    await settle(tester);
    await settle(tester);
  }

  /// Ends the test inside the test's clock: widgets first, then timers.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  }

  Future<TextBoxAnnotation> write(
    WidgetTester tester,
    AnnotationSession session,
    AnnotationTools tools,
    String text,
  ) async {
    await pick(tester, tools);
    await tester.tapAt(onPage(tester), kind: PointerDeviceKind.stylus);
    await settle(tester);
    await tester.enterText(field, text);
    await tester.tap(find.byTooltip('Done'));
    await settle(tester);
    return boxes(session).single;
  }

  for (final kind in [PointerDeviceKind.stylus, PointerDeviceKind.touch]) {
    testWidgets('FR-NOTE-003 a ${kind.name} tap starts a box in the preset, '
        'and its text is one step to undo', (tester) async {
      final (:session, :tools, :engine) = await open(tester);
      tools.updatePreset(
        AnnotationTool.textBox,
        0,
        tools
            .preset(AnnotationTool.textBox)!
            .copyWith(
              fontSize: 20,
              colour: 0xFF2F9E44,
              fill: () => 0xFFFFF19B,
              font: TextFont.serif.family,
            ),
      );
      await pick(tester, tools);
      final at = onPage(tester);
      if (kind == PointerDeviceKind.touch) {
        await fingerTap(tester, at);
      } else {
        await tester.tapAt(at, kind: kind);
        await settle(tester);
      }
      expect(field, findsOneWidget);
      expect(boxes(session), isEmpty, reason: 'nothing typed yet');
      await tester.enterText(field, 'Prove');
      await tester.enterText(field, 'Prove this');
      await tester.tap(find.byTooltip('Done'));
      await settle(tester);

      final box = boxes(session).single;
      expect(box.text, 'Prove this');
      expect(box.fontFamily, TextFont.serif.family);
      expect(
        (box.fontSize, box.color, box.backgroundColor),
        (20, 0x2F9E44, 0xFFF19B),
      );
      expect(box.boxWidth, isNull);
      expect(onScreen(tester, box).inflate(1).contains(at), isTrue);
      final handle = readerOf(tester).document;
      expect(
        (await tester.runAsync(() => engine.annotations(handle, 0)))!
            .whereType<TextBoxAnnotation>(),
        hasLength(1),
      );

      await undo(tester, session);
      expect(boxes(session), isEmpty);
      await close(tester);
    });
  }

  testWidgets('FR-NOTE-003 a box left without text is not kept', (
    tester,
  ) async {
    final (:session, :tools, engine: _) = await open(tester);
    await pick(tester, tools);
    await tester.tapAt(onPage(tester), kind: PointerDeviceKind.stylus);
    await settle(tester);
    await tester.enterText(field, '  \n');
    await tester.tapAt(
      onPage(tester, const Offset(0, 250)),
      kind: PointerDeviceKind.stylus,
    );
    await settle(tester);
    expect(field, findsNothing);
    expect(session.canUndo, isFalse);
    await close(tester);
  });

  testWidgets('FR-NOTE-003 a drag sets the width, and the text breaks inside '
      'it', (tester) async {
    final (:session, :tools, engine: _) = await open(tester);
    await pick(tester, tools);
    final at = onPage(tester);
    await stylusThrough(tester, [at, at + const Offset(120, 30)]);
    await settle(tester);
    await tester.enterText(field, 'Several words that need a few lines');
    await tester.tap(find.byTooltip('Done'));
    await settle(tester);
    final box = boxes(session).single;
    final screen = onScreen(tester, box);
    expect(screen.width, closeTo(120, 2));
    expect(screen.left, closeTo(at.dx, 2));
    expect(box.rect.height, greaterThan(3 * box.fontSize));
    await close(tester);
  });

  testWidgets('FR-NOTE-003 a tap selects a box and a second one opens the '
      'keyboard; text taken out deletes it', (tester) async {
    final (:session, :tools, engine: _) = await open(tester);
    final box = await write(tester, session, tools, 'Lemma');
    tools.select(null);
    await tester.pumpAndSettle();
    final centre = onScreen(tester, box).center;
    await fingerTap(tester, centre);
    expect(menu, findsOneWidget);
    expect(field, findsNothing);
    await tester.tapAt(centre);
    await settle(tester);
    expect(tester.widget<TextField>(field).controller!.text, 'Lemma');
    await tester.enterText(field, 'Lemma 2');
    // A tap elsewhere keeps the text and lets the box go.
    await fingerTap(tester, onPage(tester, const Offset(0, 250)));
    expect(menu, findsNothing);
    expect(boxes(session).single.text, 'Lemma 2');
    expect(boxes(session).single.id, box.id);

    await fingerTap(tester, centre);
    await tester.tap(find.byTooltip('Edit text'));
    await settle(tester);
    await tester.enterText(field, '');
    await tester.tap(find.byTooltip('Done'));
    await settle(tester);
    expect(boxes(session), isEmpty);
    await undo(tester, session);
    expect(boxes(session).single.text, 'Lemma 2');
    await close(tester);
  });

  testWidgets('FR-NOTE-003 a selected box moves with a drag, and its handle '
      'changes its width; each is one step to undo', (tester) async {
    final (:session, :tools, engine: _) = await open(tester);
    final box = await write(tester, session, tools, 'A few words here');
    await tester.tapAt(
      onScreen(tester, box).center,
      kind: PointerDeviceKind.stylus,
    );
    await settle(tester);
    final before = onScreen(tester, box);
    await stylusThrough(tester, [
      before.center,
      before.center + const Offset(40, 70),
    ]);
    await settle(tester);
    final moved = boxes(session).single;
    // The recogniser takes the first pixels of a drag.
    final by = onScreen(tester, moved).topLeft - before.topLeft;
    expect(by.dx, inInclusiveRange(15, 41));
    expect(by.dy, inInclusiveRange(35, 71));
    expect(moved.sameAppearance(box), isTrue);

    final handle = tester.getCenter(
      find.byKey(const ValueKey('text-box-width')),
    );
    await stylusThrough(tester, [handle, handle - const Offset(60, 0)]);
    await settle(tester);
    final narrow = boxes(session).single;
    expect(narrow.boxWidth, lessThan(moved.rect.width));
    expect(narrow.rect.height, greaterThan(moved.rect.height));
    expect(narrow.rect.top, closeTo(moved.rect.top, 1e-6));

    await undo(tester, session);
    expect(boxes(session).single, moved);
    await close(tester);
  });

  testWidgets('FR-NOTE-003 the field breaks its lines where the page does', (
    tester,
  ) async {
    final (:session, :tools, engine: _) = await open(tester);
    await pick(tester, tools);
    final at = onPage(tester);
    // Wide enough for its longest word: the field cuts longer ones
    // elsewhere until the text is done.
    await stylusThrough(tester, [at, at + const Offset(260, 30)]);
    await settle(tester);
    const text =
        'The mitochondria is the powerhouse of the cell, and ATP the '
        'currency; see also well-known cases (ch. 4).';
    await tester.enterText(field, text);
    await tester.pumpAndSettle();
    final editable = tester.renderObject<RenderBox>(
      find.descendant(of: field, matching: find.byType(EditableText)),
    );
    final shown = editable.size.height;
    await tester.tap(find.byTooltip('Done'));
    await settle(tester);
    final box = boxes(session).single;
    final lines = tools.fonts.layout(box)!.lines.length;
    final scale = onScreen(tester, box).width / box.rect.width;
    expect(shown / (1.4 * box.fontSize * scale), closeTo(lines, 0.1));
    await close(tester);
  });

  testWidgets('FR-NOTE-003 the page rises when the keyboard would cover the '
      'box', (tester) async {
    final (session: _, :tools, engine: _) = await open(tester);
    await pick(tester, tools);
    final low = Offset(onPage(tester).dx, 640);
    await tester.tapAt(low, kind: PointerDeviceKind.stylus);
    await settle(tester);
    expect(tester.getRect(field).bottom, greaterThan(500));
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(find.byType(KeyboardLift), findsOneWidget);
    expect(tester.getRect(field).bottom, lessThanOrEqualTo(500));
    await tester.tap(find.byTooltip('Done'));
    await settle(tester);
    await close(tester);
  });

  testWidgets('FR-NOTE-003 what is typed is kept when the tool changes', (
    tester,
  ) async {
    final (:session, :tools, engine: _) = await open(tester);
    await pick(tester, tools);
    await tester.tapAt(onPage(tester), kind: PointerDeviceKind.stylus);
    await settle(tester);
    await tester.enterText(field, 'Kept');
    tools.select(AnnotationTool.pen);
    await settle(tester);
    expect(field, findsNothing);
    expect(boxes(session).single.text, 'Kept');
    await close(tester);
  });

  testWidgets('FR-NOTE-007 the style panel changes the selected box, one step '
      'each', (tester) async {
    final (:session, :tools, engine: _) = await open(tester);
    final box = await write(tester, session, tools, 'Theorem');
    await tester.tapAt(
      onScreen(tester, box).center,
      kind: PointerDeviceKind.stylus,
    );
    await settle(tester);
    await tester.tap(
      find.descendant(of: menu, matching: find.byTooltip('Style')),
    );
    await settle(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, '24'));
    await settle(tester);
    final big = boxes(session).single;
    expect(big.fontSize, 24);
    expect(big.rect.height, greaterThan(box.rect.height));
    expect(big.rect.top, closeTo(box.rect.top, 1e-6));

    await tester.tap(find.byKey(const ValueKey('text-box-font')));
    await settle(tester);
    await tester.tap(
      find.byKey(ValueKey('text-box-font-${TextFont.mono.family}')),
    );
    await settle(tester);
    expect(boxes(session).single.fontFamily, TextFont.mono.family);
    // The preset keeps its own style.
    expect(tools.preset(AnnotationTool.textBox)!.fontSize, 14);
    expect(tools.preset(AnnotationTool.textBox)!.font, TextFont.sans.family);

    await undo(tester, session);
    expect(boxes(session).single, big);
    await close(tester);
  });
}
