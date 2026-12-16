// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_pdf/features/annotate/annotation_tools.dart';
import 'package:doxa_pdf/features/annotate/preset_style_panel.dart';
import 'package:doxa_pdf/l10n/gen/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('FR-NOTE-006 the stamp panel offers the symbols and the '
      'built-in texts in the app\'s language; a pick sets the stamp and its '
      'colour, which the swatches can still change', (tester) async {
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
            child: SizedBox(
              width: 400,
              child: PresetStylePanel(
                tools: tools,
                tool: AnnotationTool.stamp,
                index: 0,
              ),
            ),
          ),
        ),
      ),
    );
    for (final label in ['✓', '✗', '?', '!', 'Importante', 'Revisar']) {
      expect(find.widgetWithText(ChoiceChip, label), findsOneWidget);
    }
    ToolPreset preset() => tools.presets(AnnotationTool.stamp)[0];
    expect(preset().stamp, StampChoice.check);

    await tester.tap(find.byKey(const ValueKey('stamp-choice-builtin:review')));
    await tester.pump();
    expect(preset().stamp, StampChoice.review);
    expect(preset().colour, 0xFFE03131);

    await tester.tap(
      find.byKey(const ValueKey('stamp-choice-symbol:question')),
    );
    await tester.pump();
    expect(preset().stamp, StampChoice.question);
    expect(preset().colour, 0xFF1971C2);

    // A swatch changes the colour and keeps the stamp.
    await tester.tap(find.byKey(const ValueKey('swatch-${0xFF2F9E44}')));
    await tester.pump();
    expect(preset().colour, 0xFF2F9E44);
    expect(preset().stamp, StampChoice.question);
  });
}
