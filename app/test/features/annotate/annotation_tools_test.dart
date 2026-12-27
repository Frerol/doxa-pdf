// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_ink/doxa_ink.dart';
import 'package:doxa_pdf/features/annotate/annotation_tools.dart';
import 'package:doxa_pdf/features/library/library_database.dart';
import 'package:doxa_pdf/features/library/library_repository.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  test('FR-INK-009 an edited preset comes back after a restart', () async {
    final db = LibraryDatabase.memory();
    addTearDown(db.close);
    final library = LibraryRepository(db);

    final before = AnnotationTools(store: library);
    addTearDown(before.dispose);
    await before.load();
    final edited = before
        .presets(AnnotationTool.pen)[2]
        .copyWith(
          colour: 0xFF7048E8,
          width: 3.5,
          opacity: 0.6,
          pressure: false,
          nib: PenNib.fountain,
          lineStyle: InkLineStyle.dotted,
          straightLine: true,
          recognizeShapes: false,
          stabilisation: Stabilisation.high,
        );
    before.updatePreset(AnnotationTool.pen, 2, edited);
    final eraser = before.preset(AnnotationTool.eraser)!;
    before.updatePreset(
      AnnotationTool.eraser,
      0,
      eraser.copyWith(eraserMode: EraserMode.stroke),
    );
    before.updatePreset(
      AnnotationTool.eraser,
      0,
      before.preset(AnnotationTool.eraser)!.copyWith(inkOnly: false),
    );
    before.updatePreset(
      AnnotationTool.smartHighlighter,
      1,
      before.presets(AnnotationTool.smartHighlighter)[1].copyWith(area: true),
    );
    await before.flush();

    final after = AnnotationTools(store: library);
    addTearDown(after.dispose);
    await after.load();
    expect(after.presets(AnnotationTool.pen)[2], edited);
    final restoredEraser = after.preset(AnnotationTool.eraser)!;
    expect(restoredEraser.eraserMode, EraserMode.stroke);
    expect(restoredEraser.inkOnly, isFalse);
    expect(after.presets(AnnotationTool.smartHighlighter)[1].area, isTrue);
    expect(after.presets(AnnotationTool.smartHighlighter)[0].area, isFalse);
    // Only the edited slot changed.
    expect(
      after.presets(AnnotationTool.pen)[1],
      defaultPresets(AnnotationTool.pen)[1],
    );
    expect(
      after.presets(AnnotationTool.underline),
      defaultPresets(AnnotationTool.underline),
    );
  });

  test('FR-INK-009 a newer version\'s preset keys survive an edit', () async {
    final store = MemoryPresetStore();
    store.rows[('pen', 0)] = {
      'colour': 0xFF000000,
      'width': 2.0,
      'opacity': 1.0,
      'pressure': true,
      'tilt': 'follow',
    };
    final tools = AnnotationTools(store: store);
    addTearDown(tools.dispose);
    await tools.load();
    final preset = tools.presets(AnnotationTool.pen)[0];
    tools.updatePreset(AnnotationTool.pen, 0, preset.copyWith(width: 4));
    await tools.flush();
    expect(store.rows[('pen', 0)], containsPair('tilt', 'follow'));
    expect(store.rows[('pen', 0)], containsPair('width', 4.0));
    expect(store.rows[('pen', 0)], containsPair('eraserMode', 'partial'));
    expect(store.rows[('pen', 0)], containsPair('inkOnly', true));
  });

  test('broken or unknown preset rows leave the defaults in place', () async {
    final store = MemoryPresetStore();
    store.rows[('pen', 1)] = {
      'colour': 'red',
      'width': -1,
      'opacity': 7,
      'nib': 'quill',
      'lineStyle': 3,
      'straightLine': 'yes',
      'recognizeShapes': 1,
      'stabilisation': 'max',
      'eraserMode': 'unknown',
      'inkOnly': 'yes',
    };
    store.rows[('pen', 9)] = {'colour': 0xFFFF0000};
    store.rows[('crayon', 0)] = {'colour': 0xFFFF0000};
    final tools = AnnotationTools(store: store);
    addTearDown(tools.dispose);
    await tools.load();
    expect(
      tools.presets(AnnotationTool.pen),
      defaultPresets(AnnotationTool.pen),
    );
  });

  test(
    'FR-INK-008 reports the lasso rotation preference when settings change',
    () {
      final saved = <bool>[];
      final tools = AnnotationTools(
        lassoRotationSnap: false,
        onSettings: ({
          required edge,
          required recentColours,
          required lassoRotationSnap,
        }) => saved.add(lassoRotationSnap),
      );
      addTearDown(tools.dispose);
      tools.dock(ToolbarEdge.left);
      tools.lassoRotationSnap = true;
      tools.lassoRotationSnap = false;
      expect(saved, [false, true, false]);
    },
  );

  test('FR-ANNO-009 a colour chosen again moves to the front once', () {
    final saved = <List<int>>[];
    final tools = AnnotationTools(
      onSettings: ({
        required edge,
        required recentColours,
        required lassoRotationSnap,
      }) => saved.add(recentColours),
    );
    addTearDown(tools.dispose);
    void pick(int colour) => tools.updatePreset(
      AnnotationTool.pen,
      0,
      tools.presets(AnnotationTool.pen)[0].copyWith(colour: colour),
    );
    pick(0xFF000001);
    pick(0xFF000002);
    pick(0xFF000001);
    expect(tools.recentColours, [0xFF000001, 0xFF000002]);
    expect(saved.last, tools.recentColours);
    for (var i = 0; i < AnnotationTools.maxRecentColours + 3; i++) {
      pick(0xFF000100 + i);
    }
    expect(tools.recentColours, hasLength(AnnotationTools.maxRecentColours));
    expect(
      tools.recentColours.first,
      0xFF000100 + AnnotationTools.maxRecentColours + 2,
    );
  });

  test(
    'FR-NOTE-006 MemoryPresetStore keeps custom stamps in order and streams',
    () async {
      final store = MemoryPresetStore();
      final expected = <List<String>>[
        [],
        ['Review'],
        ['Review', 'Exam'],
        ['Exam'],
      ];
      var seen = 0;
      final allSeen = Completer<void>();
      final subscription = store.watchCustomStamps().listen((stamps) {
        expect(stamps, expected[seen]);
        seen++;
        if (seen == expected.length) allSeen.complete();
      });
      addTearDown(subscription.cancel);

      await store.addCustomStamp('  Review ');
      await store.addCustomStamp('Exam');
      await store.addCustomStamp('Review');
      await store.removeCustomStamp('  Review ');
      await allSeen.future;
      expect(seen, expected.length);
    },
  );

  test('FR-MARK-002 the highlighters start with the study palette colours', () {
    // One yellow for the tools and the swatches (#227).
    final palette = [
      for (final colour in StudyPalette.defaults().colors) colour.argb,
    ];
    for (final tool in [
      AnnotationTool.smartHighlighter,
      AnnotationTool.highlighterPen,
    ]) {
      expect([
        for (final preset in defaultPresets(tool)) preset.colour,
      ], palette.take(presetsPerTool));
    }
  });
}
