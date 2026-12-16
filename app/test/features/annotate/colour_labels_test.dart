// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_pdf/features/annotate/annotation_tools.dart';
import 'package:doxa_pdf/features/annotate/preset_style_panel.dart';
import 'package:doxa_pdf/features/library/library_database.dart';
import 'package:doxa_pdf/features/library/library_repository.dart';
import 'package:doxa_pdf/features/settings/app_settings.dart';
import 'package:doxa_pdf/features/settings/settings_page.dart';
import 'package:doxa_pdf/l10n/gen/app_localizations.dart';
import 'package:drift/drift.dart' show DatabaseConnection, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _app(Widget home) => MaterialApp(
  localizationsDelegates: const [
    AppLocalizations.delegate,
    ...GlobalMaterialLocalizations.delegates,
  ],
  supportedLocales: AppLocalizations.supportedLocales,
  locale: const Locale('en'),
  home: home,
);

void main() {
  final yellow = StudyPalette.defaults().colors.first.argb;
  final green = StudyPalette.defaults().colors[1].argb;

  /// Names the colour of the open dialog [label], or cancels it.
  Future<void> answer(WidgetTester tester, String? label) async {
    if (label != null) {
      await tester.enterText(
        find.byKey(const ValueKey('colour-label-field')),
        label,
      );
    }
    await tester.tap(find.text(label == null ? 'Cancel' : 'OK'));
    await tester.pumpAndSettle();
  }

  test('FR-MARK-011 labels persist across restarts', () async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final db = LibraryDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    addTearDown(db.close);
    final before = AnnotationTools(store: LibraryRepository(db));
    await before.load();
    await before.colourLabels.rename(yellow, ' Definition ');
    await before.colourLabels.rename(green, 'Exam');
    await before.colourLabels.rename(green, '');
    before.dispose();

    final after = AnnotationTools(store: LibraryRepository(db));
    addTearDown(after.dispose);
    await after.load();
    await pumpEventQueue();
    expect(after.colourLabels.value, {yellow & 0xFFFFFF: 'Definition'});
  });

  testWidgets('FR-MARK-011 a long press on a swatch of a style panel names '
      'its colour, shown under the swatch; cancelling keeps the name', (
    tester,
  ) async {
    final store = MemoryPresetStore();
    final tools = AnnotationTools(store: store);
    addTearDown(tools.dispose);
    await tester.runAsync(tools.load);
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: PresetStylePanel(
            tools: tools,
            tool: AnnotationTool.smartHighlighter,
            index: 0,
          ),
        ),
      ),
    );
    final swatch = find.byKey(ValueKey('swatch-$yellow'));
    final chosen = tools.preset(AnnotationTool.smartHighlighter)!.colour;

    await tester.longPress(swatch);
    await tester.pumpAndSettle();
    await answer(tester, 'Doubt');
    expect(store.colourLabels, {yellow & 0xFFFFFF: 'Doubt'});
    expect(find.text('Doubt'), findsOneWidget);
    // Naming is not picking: the preset keeps its colour.
    expect(tools.preset(AnnotationTool.smartHighlighter)!.colour, chosen);

    await tester.longPress(swatch);
    await tester.pumpAndSettle();
    await answer(tester, null);
    expect(find.text('Doubt'), findsOneWidget);

    await tester.longPress(swatch);
    await tester.pumpAndSettle();
    await answer(tester, '  ');
    expect(store.colourLabels, isEmpty);
    expect(find.text('Doubt'), findsNothing);
  });

  group('FR-MARK-011 Settings › Annotating › Colour labels', () {
    Future<void> showAnnotating(
      WidgetTester tester, {
      AnnotationTools? tools,
    }) async {
      tester.view
        ..physicalSize = const Size(800, 1600)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final settings = SettingsController(MemorySettingsStore());
      await tester.pumpWidget(
        _app(SettingsPage(settings: settings, tools: tools)),
      );
      await tester.tap(find.text('Annotating'));
      await tester.pumpAndSettle();
    }

    testWidgets('lists the study colours and names one', (tester) async {
      final store = MemoryPresetStore();
      final tools = AnnotationTools(store: store);
      addTearDown(tools.dispose);
      await tester.runAsync(tools.load);
      await showAnnotating(tester, tools: tools);
      await tester.tap(find.text('Colour labels'));
      await tester.pumpAndSettle();
      final row = find.byKey(ValueKey('colour-label-${green & 0xFFFFFF}'));
      expect(
        find.descendant(of: row, matching: find.text('No label')),
        findsOneWidget,
      );

      await tester.tap(row);
      await tester.pumpAndSettle();
      await answer(tester, 'Exam');
      expect(store.colourLabels, {green & 0xFFFFFF: 'Exam'});
      expect(find.descendant(of: row, matching: find.text('Exam')), findsOne);
    });

    testWidgets('is not offered without the annotation tools', (tester) async {
      await showAnnotating(tester);
      expect(find.text('Author name'), findsOneWidget);
      expect(find.text('Colour labels'), findsNothing);
    });
  });
}
