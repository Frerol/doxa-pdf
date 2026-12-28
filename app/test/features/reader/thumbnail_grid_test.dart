// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_engine/testing.dart';
import 'package:doxa_pdf/features/library/library_database.dart';
import 'package:doxa_pdf/features/library/library_repository.dart';
import 'package:doxa_pdf/features/reader/annotation_session.dart';
import 'package:doxa_pdf/features/reader/reader_controller.dart';
import 'package:doxa_pdf/features/reader/thumbnail_grid.dart';
import 'package:doxa_pdf/l10n/gen/app_localizations.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'test_images.dart';

typedef SessionForGrid = Future<AnnotationSession> Function(
  FakePdfEngine engine,
  DocumentOpened opened,
  ReaderController controller,
);

Future<ReaderController> showGrid(
  WidgetTester tester, {
  Future<void> Function(int, NotePageStyle)? insert,
  Listenable? pagesChanged,
  bool showStyles = true,
  SessionForGrid? createSession,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(360, 850);
  addTearDown(tester.view.reset);
  final engine = FakePdfEngine({
    'book.pdf': const FakeDocument(
      pages: [
        FakePage(label: 'i'),
        FakePage(label: 'ii'),
        FakePage(label: 'iii'),
      ],
    ),
  });
  final opened =
      await engine.open(const FileSource('book.pdf')) as DocumentOpened;
  final decoder = await FakeDecoder.create(tester);
  final controller = ReaderController(
    engine: engine,
    document: opened.handle,
    info: opened.info,
    decoder: decoder.call,
  )..resize(const Size(360, 600), 1);
  addTearDown(controller.dispose);
  final session = await createSession?.call(engine, opened, controller);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: ThumbnailGrid(
        controller: controller,
        session: session,
        onInsertNotePage: insert,
        pagesChanged: pagesChanged,
      ),
    ),
  );
  await tester.pumpAndSettle();
  if (insert != null && showStyles) {
    await tester.tap(find.byTooltip('Insert note page'));
    await tester.pumpAndSettle();
  }
  return controller;
}

Rect cell(WidgetTester tester, String label) => tester.getRect(
  find.ancestor(of: find.text(label), matching: find.byType(InkWell)),
);

Future<void> drop(
  WidgetTester tester,
  Offset target, {
  PointerDeviceKind kind = PointerDeviceKind.touch,
  String style = 'Blank',
}) async {
  final gesture = await tester.startGesture(
    tester.getCenter(find.text(style)),
    kind: kind,
  );
  await gesture.moveBy(const Offset(0, 24));
  await tester.pump();
  await gesture.moveTo(target);
  await tester.pump();
  await gesture.up();
  await tester.pump();
}

void main() {
  testWidgets('FR-UTIL-002 a read-only grid ignores a thumbnail long press', (
    tester,
  ) async {
    await showGrid(tester);
    await tester.longPressAt(cell(tester, 'i').center);
    await tester.pumpAndSettle();
    expect(find.text('Thumbnails'), findsOneWidget);
    expect(find.byTooltip('Remove pages'), findsNothing);
    expect(find.byTooltip('Undo'), findsNothing);
  });

  group('note page insertion (FR-NOTE-005)', () {
    testWidgets('styles and action are hidden on a read-only document', (
      tester,
    ) async {
      await showGrid(tester);
      expect(find.byTooltip('Insert note page'), findsNothing);
      expect(find.text('Blank'), findsNothing);
    });

    testWidgets('drops use thumbnail halves across a two-column row break', (
      tester,
    ) async {
      final calls = <(int, NotePageStyle)>[];
      await showGrid(
        tester,
        insert: (index, style) async {
          calls.add((index, style));
        },
      );
      final first = cell(tester, 'i');
      final second = cell(tester, 'ii');
      final third = cell(tester, 'iii');
      expect(second.top, first.top);
      expect(third.left, first.left);
      expect(third.top, greaterThan(second.top));

      const side = Offset(24, 0);
      await drop(tester, first.center - side);
      await drop(tester, second.center - side, kind: PointerDeviceKind.stylus);
      await drop(tester, second.center + side, kind: PointerDeviceKind.mouse);
      await drop(tester, third.center - side);
      await drop(tester, Offset(second.center.dx, third.center.dy));
      expect(calls, [
        (0, NotePageStyle.blank),
        (1, NotePageStyle.blank),
        (2, NotePageStyle.blank),
        (2, NotePageStyle.blank),
        (3, NotePageStyle.blank),
      ]);
    });

    testWidgets('holding a drag at the bottom scrolls the grid', (
      tester,
    ) async {
      final calls = <int>[];
      await showGrid(tester, insert: (index, _) async => calls.add(index));
      tester.view.physicalSize = const Size(360, 420);
      await tester.pumpAndSettle();
      final firstTop = cell(tester, 'i').top;
      final grid = tester.getRect(find.byType(GridView));
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Blank')),
      );
      await gesture.moveTo(
        Offset(cell(tester, 'i').center.dx, grid.bottom - 2),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 160));
      expect(cell(tester, 'i').top, lessThan(firstTop));
      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
    });

    testWidgets('a horizontal swipe reveals styles at large text sizes', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final calls = <(int, NotePageStyle)>[];
      await showGrid(
        tester,
        insert: (index, style) async {
          calls.add((index, style));
        },
      );
      final strip = find.byType(SingleChildScrollView);
      final dotted = find.text('Dotted');
      final before = tester.getCenter(dotted).dx;
      final stripBounds = tester.getRect(strip);
      await tester.dragFrom(
        Offset(stripBounds.right - 12, stripBounds.center.dy),
        const Offset(-290, 0),
      );
      await tester.pumpAndSettle();
      expect(tester.getCenter(dotted).dx, lessThan(before));
      expect(calls, isEmpty);
      await tester.tap(dotted);
      await tester.pumpAndSettle();
      expect(calls, [(1, NotePageStyle.dotted)]);
    });

    testWidgets('a drag released outside the grid does not insert', (
      tester,
    ) async {
      final calls = <int>[];
      await showGrid(tester, insert: (index, _) async => calls.add(index));
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Blank')),
      );
      await gesture.moveTo(cell(tester, 'i').center);
      await tester.pump();
      await gesture.moveTo(
        tester.getCenter(find.byTooltip('Insert note page')),
      );
      await tester.pump();
      await gesture.up();
      await tester.pump();
      expect(calls, isEmpty);
    });

    testWidgets(
      'the action opens the strip and tapping inserts after current',
      (tester) async {
        final calls = <(int, NotePageStyle)>[];
        final controller = await showGrid(
          tester,
          showStyles: false,
          insert: (index, style) async {
            calls.add((index, style));
          },
        );
        expect(find.text('Ruled'), findsNothing);
        controller.goToPage(1);
        await tester.tap(find.byTooltip('Insert note page'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Ruled'));
        await tester.pumpAndSettle();
        expect(calls, [(1, NotePageStyle.ruled)]);
      },
    );

    testWidgets('a second drop and a tap are ignored while insertion runs', (
      tester,
    ) async {
      final pending = Completer<void>();
      final calls = <int>[];
      await showGrid(
        tester,
        insert: (index, _) {
          calls.add(index);
          return pending.future;
        },
      );
      await drop(tester, cell(tester, 'i').center - const Offset(24, 0));
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      await drop(tester, cell(tester, 'ii').center);
      await tester.tap(find.text('Ruled'));
      await tester.pump();
      expect(calls, [0]);
      pending.completeError(StateError('Insertion failed'));
      await tester.pumpAndSettle();
      expect(find.byType(LinearProgressIndicator), findsNothing);
      await tester.tap(find.text('Ruled'));
      await tester.pumpAndSettle();
      expect(calls, [0, 1]);
    });

    testWidgets(
      'page changes move the current mark and the tap insertion point',
      (tester) async {
        final changed = ChangeNotifier();
        addTearDown(changed.dispose);
        final calls = <int>[];
        final controller = await showGrid(
          tester,
          pagesChanged: changed,
          insert: (index, _) async => calls.add(index),
        );
        // The controller's document info is fixed in this worktree. Move the
        // labelled page within the fake document's slots to exercise tracking.
        controller.info.pageLabels.setAll(0, ['ii', 'i', 'iii']);
        changed.notifyListeners();
        await tester.pump();
        final original = tester.widget<Text>(find.text('i'));
        final other = tester.widget<Text>(find.text('ii'));
        final primary = Theme.of(tester.element(find.text('i')))
            .colorScheme
            .primary;
        expect(original.style?.color, primary);
        expect(other.style?.color, isNot(primary));
        expect(
          find.text('Drag a page into place, or tap to add it after page i'),
          findsOneWidget,
        );
        await tester.tap(find.text('Blank'));
        await tester.pumpAndSettle();
        expect(calls, [2]);
      },
    );
  });

  group('page rotation (FR-UTIL-002)', () {
    late LibraryDatabase db;
    late LibraryRepository library;
    late int documentId;
    late ChangeNotifier pagesChanged;
    AnnotationSession? open;

    setUp(() async {
      db = LibraryDatabase.memory();
      library = LibraryRepository(db);
      documentId = (await library.recordOpen(
        identity: 'book',
        displayName: 'book.pdf',
      )).id;
      pagesChanged = ChangeNotifier();
    });

    tearDown(() {
      pagesChanged.dispose();
      return db.close();
    });

    Future<(FakePdfEngine, AnnotationSession)> showRotating(
      WidgetTester tester, {
      bool failing = false,
    }) async {
      late FakePdfEngine engine;
      late AnnotationSession session;
      await showGrid(
        tester,
        pagesChanged: pagesChanged,
        createSession: (gridEngine, opened, controller) async {
          engine = gridEngine;
          session = AnnotationSession(
            library: library,
            documentId: documentId,
            location: 'file:///book.pdf',
            displayName: 'book.pdf',
            baseIdentity: 'book',
            path: 'book.pdf',
            engine: engine,
            document: opened.handle,
            pageCount: opened.info.pageCount,
            annotations: controller.annotations,
            reloadPage: (_) {},
            onError: (_) {},
            onPagesChanged: (_, _, _) => pagesChanged.notifyListeners(),
            strokeInProgress: failing ? () => true : null,
            autosave: false,
          );
          open = session;
          return session;
        },
      );
      return (engine, session);
    }

    void testRotation(
      String name,
      Future<void> Function(
        WidgetTester tester,
        FakePdfEngine engine,
        AnnotationSession session,
      )
      body, {
      bool failing = false,
    }) {
      testWidgets(name, (tester) async {
        try {
          final (engine, session) = await showRotating(
            tester,
            failing: failing,
          );
          await body(tester, engine, session);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          unawaited(open?.dispose());
          open = null;
          for (var i = 0; i < 40; i++) {
            await tester.pump(const Duration(milliseconds: 10));
          }
        }
      });
    }

    Future<void> select(WidgetTester tester, List<String> labels) async {
      for (final label in labels) {
        await tester.longPressAt(cell(tester, label).center);
        await tester.pump();
      }
    }

    Future<void> rotate(WidgetTester tester) async {
      await tester.tap(find.byTooltip('Rotate pages'));
      await tester.pumpAndSettle();
    }

    Future<List<int>> rotations(
      FakePdfEngine engine,
      AnnotationSession session,
    ) async => [
      for (var page = 0; page < session.pageCount; page++)
        (await engine.pageDetails(session.document, page)).rotation,
    ];

    testRotation(
      'rotating the selected pages turns them and keeps the selection',
      (tester, engine, session) async {
        await select(tester, ['i', 'ii', 'iii']);
        await rotate(tester);
        expect(await rotations(engine, session), [90, 90, 90]);
        expect(find.byTooltip('Rotate pages'), findsOneWidget);
      },
    );

    testRotation('a second tap turns the selected pages to 180', (
      tester,
      engine,
      session,
    ) async {
      await select(tester, ['i', 'iii']);
      await rotate(tester);
      await rotate(tester);
      expect(await rotations(engine, session), [180, 0, 180]);
    });

    testRotation('Undo in the message turns them back by one step', (
      tester,
      engine,
      session,
    ) async {
      await select(tester, ['i', 'ii']);
      await rotate(tester);
      await rotate(tester);
      expect(await rotations(engine, session), [180, 180, 0]);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(await rotations(engine, session), [90, 90, 0]);
    });

    testRotation('a failed rotation shows the message and changes nothing', (
      tester,
      engine,
      session,
    ) async {
      await select(tester, ['i']);
      await rotate(tester);
      expect(find.text('No pages rotated.'), findsOneWidget);
      expect(await rotations(engine, session), [0, 0, 0]);
      expect(find.byTooltip('Rotate pages'), findsOneWidget);
    }, failing: true);
  });
}
