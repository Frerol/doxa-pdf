// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_pdf/features/annotate/annotation_tools.dart';
import 'package:doxa_pdf/features/annotate/preset_style_panel.dart';
import 'package:doxa_pdf/l10n/gen/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _showPanel(
  WidgetTester tester,
  AnnotationTools tools, {
  Locale locale = const Locale('pt'),
  AnnotationTool tool = AnnotationTool.shape,
}) async {
  tester.view
    ..physicalSize = const Size(1280, 1600)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      locale: locale,
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 400,
            child: PresetStylePanel(tools: tools, tool: tool, index: 0),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('FR-NOTE-004 the shape panel names the four shapes in the '
      'app\'s language; closed shapes take a fill, lines and arrows do not, '
      'and a fill survives switching shapes and clears with "No fill"', (
    tester,
  ) async {
    final tools = AnnotationTools();
    addTearDown(tools.dispose);
    await _showPanel(tester, tools);
    ToolPreset preset() => tools.presets(AnnotationTool.shape)[0];

    for (final label in ['Linha', 'Seta', 'Retângulo', 'Elipse']) {
      expect(find.widgetWithText(ChoiceChip, label), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('line-style')), findsOneWidget);
    expect(preset().shape, ShapeChoice.line);
    expect(preset().fill, isNull);
    expect(find.byKey(const ValueKey('shape-fill-none')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('shape-choice-arrow')));
    await tester.pump();
    expect(preset().shape, ShapeChoice.arrow);
    expect(find.byKey(const ValueKey('shape-fill-none')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('shape-choice-rectangle')));
    await tester.pump();
    expect(preset().shape, ShapeChoice.rectangle);
    expect(
      find.widgetWithText(ChoiceChip, 'Sem preenchimento'),
      findsOneWidget,
    );
    expect(find.text('Preenchimento'), findsOneWidget);

    final fill = presetSwatchesFor(highlights: true).first;
    await tester.tap(find.byKey(ValueKey('shape-fill-swatch-$fill')));
    await tester.pump();
    expect(preset().fill, fill);
    expect(preset().shape, ShapeChoice.rectangle);

    // The fill is kept while a line is picked, but not offered there.
    await tester.tap(find.byKey(const ValueKey('shape-choice-line')));
    await tester.pump();
    expect(preset().shape, ShapeChoice.line);
    expect(preset().fill, fill);
    expect(find.byKey(const ValueKey('shape-fill-none')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('shape-choice-rectangle')));
    await tester.pump();
    expect(preset().shape, ShapeChoice.rectangle);
    expect(preset().fill, fill);

    await tester.tap(find.byKey(const ValueKey('shape-fill-none')));
    await tester.pump();
    expect(preset().fill, isNull);
    expect(preset().shape, ShapeChoice.rectangle);
  });

  test('FR-NOTE-004 the shape presets are line, arrow, rectangle and ellipse '
      'in blue, 1.5 pt, without fill', () {
    final presets = defaultPresets(AnnotationTool.shape);
    expect(
      [for (final preset in presets) preset.shape],
      [
        ShapeChoice.line,
        ShapeChoice.arrow,
        ShapeChoice.rectangle,
        ShapeChoice.ellipse,
      ],
    );
    for (final preset in presets) {
      expect(preset.colour, 0xFF1971C2);
      expect(preset.width, 1.5);
      expect(preset.fill, isNull);
    }
  });

  test('FR-NOTE-004 a preset keeps its shape and fill through JSON; a '
      'missing or null fill is none, a broken one falls back', () {
    final fallback = defaultPresets(AnnotationTool.shape).first;
    final filled = fallback.copyWith(
      shape: ShapeChoice.ellipse,
      fill: () => 0xFF90CAF9,
    );
    expect(ToolPreset.fromJson(filled.toJson(), fallback: fallback), filled);
    expect(
      ToolPreset.fromJson(filled.toJson(), fallback: fallback).fill,
      0xFF90CAF9,
    );

    final unfilled = fallback.copyWith(shape: ShapeChoice.rectangle);
    expect(unfilled.fill, isNull);
    expect(
      ToolPreset.fromJson(unfilled.toJson(), fallback: fallback),
      unfilled,
    );

    // Missing or null fill means no fill, even when the fallback has one.
    final withoutKey = Map<String, Object?>.of(unfilled.toJson())
      ..remove('fill');
    expect(ToolPreset.fromJson(withoutKey, fallback: filled).fill, isNull);
    expect(
      ToolPreset.fromJson({
        ...unfilled.toJson(),
        'fill': null,
      }, fallback: filled).fill,
      isNull,
    );

    for (final broken in ['red', -1, 0x1FFFFFFFF, 1.5, true]) {
      expect(
        ToolPreset.fromJson({
          ...unfilled.toJson(),
          'fill': broken,
        }, fallback: filled).fill,
        0xFF90CAF9,
        reason: 'fill: $broken',
      );
    }
    for (final broken in ['star', 42, null]) {
      expect(
        ToolPreset.fromJson({
          ...filled.toJson(),
          'shape': broken,
        }, fallback: fallback).shape,
        fallback.shape,
        reason: 'shape: $broken',
      );
    }
  });

  testWidgets('FR-INK-010 the pen\'s panel switches shape recognition, which '
      'is on by default and off limits with straight lines; the highlighter '
      'pen has no such switch', (tester) async {
    final tools = AnnotationTools();
    addTearDown(tools.dispose);
    final key = find.byKey(const ValueKey('recognize-shapes'));
    ToolPreset preset() => tools.presets(AnnotationTool.pen)[0];
    await _showPanel(tester, tools, tool: AnnotationTool.pen);
    expect(tester.widget<SwitchListTile>(key).value, isTrue);
    await tester.tap(key);
    await tester.pump();
    expect(preset().recognizeShapes, isFalse);
    await tester.tap(key);
    await tester.pump();
    expect(preset().recognizeShapes, isTrue);
    tools.updatePreset(
      AnnotationTool.pen,
      0,
      preset().copyWith(straightLine: true),
    );
    await tester.pump();
    expect(tester.widget<SwitchListTile>(key).onChanged, isNull);

    await _showPanel(tester, tools, tool: AnnotationTool.highlighterPen);
    expect(find.byKey(const ValueKey('straight-line')), findsOneWidget);
    expect(key, findsNothing);
  });
}
