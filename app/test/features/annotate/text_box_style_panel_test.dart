// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:doxa_pdf/features/annotate/annotation_tools.dart';
import 'package:doxa_pdf/features/annotate/preset_style_panel.dart';
import 'package:doxa_pdf/features/annotate/text_box_fonts.dart';
import 'package:doxa_pdf/features/annotate/text_font.dart';
import 'package:doxa_pdf/l10n/gen/app_localizations.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _tool = AnnotationTool.textBox;

Future<void> _showPanel(WidgetTester tester, AnnotationTools tools) async {
  tester.view
    ..physicalSize = const Size(1000, 1200)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 400,
            child: PresetStylePanel(tools: tools, tool: _tool, index: 0),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('FR-NOTE-003 FR-NOTE-007 edits text box preset style', (
    tester,
  ) async {
    final tools = AnnotationTools();
    addTearDown(tools.dispose);
    ToolPreset preset() => tools.presets(_tool).first;
    await _showPanel(tester, tools);

    await tester.tap(find.byKey(const ValueKey('text-box-font')));
    await tester.pumpAndSettle();
    Finder row(TextFont font) =>
        find.byKey(ValueKey('text-box-font-${font.family}'));
    expect(tester.widget<ListTile>(row(TextFont.sans)).selected, isTrue);
    expect(tester.widget<ListTile>(row(TextFont.serif)).selected, isFalse);
    await tester.tap(row(TextFont.serif));
    await tester.pumpAndSettle();
    expect(preset().font, TextFont.serif.family);

    await tester.tap(find.widgetWithText(ChoiceChip, '24'));
    await tester.pump();
    expect(preset().fontSize, 24);
    final sizeSlider = find.byKey(const ValueKey('fontSize'));
    await tester.tap(sizeSlider);
    await tester.pump();
    final size = preset().fontSize;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(preset().fontSize, size + 1);

    final none = find.byKey(const ValueKey('text-box-fill-none'));
    expect(tester.widget<ChoiceChip>(none).selected, isTrue);
    final fill = presetSwatchesFor(highlights: true).first;
    await tester.tap(find.byKey(ValueKey('text-box-fill-swatch-$fill')));
    await tester.pump();
    expect(preset().fill, fill);
    await tester.tap(none);
    await tester.pump();
    expect(preset().fill, isNull);

    final colour = presetSwatchesFor(highlights: false).last;
    await tester.tap(find.byKey(ValueKey('swatch-$colour')));
    await tester.pump();
    expect(preset().colour, colour);
    expect(tools.recentColours.first, colour);

    await tester.tap(find.byKey(const ValueKey('opacity')));
    await tester.pump();
    expect(preset().opacity, lessThan(1));
  });

  testWidgets('FR-NOTE-007 the button names an unavailable preset font', (
    tester,
  ) async {
    final tools = AnnotationTools();
    addTearDown(tools.dispose);
    tools.updatePreset(
      _tool,
      0,
      tools.presets(_tool).first.copyWith(font: 'Unavailable font'),
    );
    await _showPanel(tester, tools);
    await tester.pumpAndSettle();
    expect(find.text('Unavailable font'), findsOneWidget);
    expect(find.text('Not on this device'), findsOneWidget);
  });

  test('FR-NOTE-007 discovery uses names and skips broken files', () {
    final folder = Directory.systemTemp.createTempSync('doxa-font-scan-');
    addTearDown(() => folder.deleteSync(recursive: true));
    for (final (index, font) in TextFont.values.indexed) {
      File(font.asset).copySync('${folder.path}/face-$index.ttf');
    }
    File('${folder.path}/duplicate.ttf')
        .writeAsBytesSync(File(TextFont.sans.asset).readAsBytesSync());
    File('${folder.path}/broken.ttf').writeAsBytesSync([0, 1, 0, 0]);
    expect(scanSystemFontFiles([folder.path]).keys, [
      'JetBrains Mono NL',
      'Manrope',
      'Noto Serif',
    ]);
  });
}
