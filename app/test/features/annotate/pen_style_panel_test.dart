// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_pdf/features/annotate/annotation_tools.dart';
import 'package:doxa_pdf/features/annotate/preset_style_panel.dart';
import 'package:doxa_pdf/l10n/gen/app_localizations.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('pen style labels stay on one line in Portuguese', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1280, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final tools = AnnotationTools();
    addTearDown(tools.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('pt'),
        home: Scaffold(
          body: Center(
            // The style panel's dialog width.
            child: SizedBox(
              width: 400,
              child: PresetStylePanel(
                tools: tools,
                tool: AnnotationTool.pen,
                index: 0,
              ),
            ),
          ),
        ),
      ),
    );
    final labels = [
      'Esferográfica',
      'Tinteiro',
      'Marcador',
      'Contínua',
      'Tracejada',
      'Pontilhada',
      'Desligada',
      'Baixa',
      'Alta',
    ];
    for (final label in labels) {
      final paragraph = tester.renderObject<RenderParagraph>(find.text(label));
      expect(
        paragraph
            .getBoxesForSelection(
              TextSelection(baseOffset: 0, extentOffset: label.length),
            )
            .map((box) => box.top)
            .toSet(),
        hasLength(1),
        reason: '"$label" wraps',
      );
    }
  });

  testWidgets('FR-INK-005 the eraser panel sets its mode and ink only', (
    tester,
  ) async {
    final tools = AnnotationTools();
    addTearDown(tools.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
          body: SingleChildScrollView(
            child: PresetStylePanel(
              tools: tools,
              tool: AnnotationTool.eraser,
              index: 0,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Whole stroke'));
    await tester.pump();
    expect(tools.preset(AnnotationTool.eraser)!.eraserMode, EraserMode.stroke);
    await tester.tap(find.text('Ink only'));
    await tester.pump();
    expect(tools.preset(AnnotationTool.eraser)!.inkOnly, isFalse);
  });
}
