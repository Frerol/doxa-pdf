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
  int index = 0,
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
            child: PresetStylePanel(tools: tools, tool: tool, index: index),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('FR-NOTE-004 the panel of a shape names it in the app\'s '
      'language and offers a fill, except for a line and an arrow', (
    tester,
  ) async {
    final tools = AnnotationTools();
    addTearDown(tools.dispose);
    final none = find.byKey(const ValueKey('shape-fill-none'));
    for (final (shape, title) in [
      (ShapeChoice.line, 'Formas · Linha'),
      (ShapeChoice.arrow, 'Formas · Seta'),
      (ShapeChoice.arrowBoth, 'Formas · Seta dupla'),
    ]) {
      await _showPanel(tester, tools, index: shape.index);
      expect(find.text(title), findsOneWidget);
      expect(find.byKey(const ValueKey('line-style')), findsOneWidget);
      expect(none, findsNothing);
    }

    await _showPanel(tester, tools, index: ShapeChoice.triangle.index);
    expect(find.text('Formas · Triângulo'), findsOneWidget);
    ToolPreset preset(ShapeChoice shape) =>
        tools.presets(AnnotationTool.shape)[shape.index];
    final fill = presetSwatchesFor(highlights: true).first;
    await tester.tap(find.byKey(ValueKey('shape-fill-swatch-$fill')));
    await tester.pump();
    expect(preset(ShapeChoice.triangle).fill, fill);
    // Each shape has a style of its own.
    expect(preset(ShapeChoice.rectangle).fill, isNull);
    await tester.tap(none);
    await tester.pump();
    expect(preset(ShapeChoice.triangle).fill, isNull);
  });

  test('FR-NOTE-004 FR-NOTE-013 every shape has a preset in its own slot and '
      'one place in the bar, in blue, 1.5 pt, without fill', () {
    final presets = defaultPresets(AnnotationTool.shape);
    expect([for (final preset in presets) preset.shape], ShapeChoice.values);
    expect([
      ...ShapeChoice.direct,
      ...ShapeChoice.arrows,
      ...ShapeChoice.polygons,
    ], unorderedEquals(ShapeChoice.values));
    for (final preset in presets) {
      expect(preset.colour, 0xFF1971C2);
      expect(preset.width, 1.5);
      expect(preset.fill, isNull);
    }
  });

  test('FR-NOTE-013 a saved preset keeps its style but not a shape other '
      'than its slot\'s', () async {
    final store = MemoryPresetStore();
    final saved = defaultPresets(AnnotationTool.shape).first
        .copyWith(shape: ShapeChoice.pentagon, colour: 0xFFE03131);
    await store.writePreset('shape', 0, saved.toJson());
    final tools = AnnotationTools(store: store);
    addTearDown(tools.dispose);
    await tools.load();
    final first = tools.presets(AnnotationTool.shape).first;
    expect(first.shape, ShapeChoice.line);
    expect(first.colour, 0xFFE03131);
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
