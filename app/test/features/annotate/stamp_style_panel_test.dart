// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_pdf/features/annotate/annotation_tools.dart';
import 'package:doxa_pdf/features/annotate/preset_style_panel.dart';
import 'package:doxa_pdf/l10n/gen/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _showPanel(WidgetTester tester, AnnotationTools tools) async {
  tester.view
    ..physicalSize = const Size(1280, 800)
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
}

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

  testWidgets('FR-NOTE-006 the user\'s text stamps follow the built-in ones; '
      'a new one is saved and picked, a deleted one leaves the preset its '
      'text (#346)', (tester) async {
    final store = MemoryPresetStore()..customStamps.add('Exam');
    final tools = AnnotationTools(store: store);
    addTearDown(tools.dispose);
    await tools.load();
    await _showPanel(tester, tools);
    await tester.pump();
    expect(find.widgetWithText(InputChip, 'Exam'), findsOneWidget);
    ToolPreset preset() => tools.presets(AnnotationTool.stamp)[0];

    await tester.tap(find.byKey(const ValueKey('stamp-new')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('stamp-text-field')),
      '  See later ',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('stamp-text-add')));
    await tester.pumpAndSettle();
    expect(store.customStamps, ['Exam', 'See later']);
    expect(preset().stamp, 'text:See later');
    expect(preset().colour, 0xFFE03131);
    expect(find.widgetWithText(InputChip, 'See later'), findsOneWidget);

    await tester.tap(find.byTooltip('Delete \u201cSee later\u201d'));
    await tester.pumpAndSettle();
    expect(store.customStamps, ['Exam']);
    expect(find.widgetWithText(InputChip, 'See later'), findsNothing);
    // Still placed by the preset that had it.
    expect(preset().stamp, 'text:See later');
  });

  testWidgets('FR-NOTE-006 the new stamp dialog refuses text the stamp\'s '
      'font cannot write, and blank text', (tester) async {
    final tools = AnnotationTools();
    addTearDown(tools.dispose);
    await _showPanel(tester, tools);
    await tester.tap(find.byKey(const ValueKey('stamp-new')));
    await tester.pumpAndSettle();
    bool canAdd() =>
        tester
            .widget<TextButton>(find.byKey(const ValueKey('stamp-text-add')))
            .onPressed !=
        null;
    expect(canAdd(), isFalse);
    await tester.enterText(
      find.byKey(const ValueKey('stamp-text-field')),
      'Ζήτα',
    );
    await tester.pump();
    expect(canAdd(), isFalse);
    expect(
      find.text(
        'Stamps can use Latin letters, digits and common symbols only.',
      ),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const ValueKey('stamp-text-field')),
      'Revisão',
    );
    await tester.pump();
    expect(canAdd(), isTrue);
    await tester.enterText(
      find.byKey(const ValueKey('stamp-text-field')),
      '  ',
    );
    await tester.pump();
    expect(canAdd(), isFalse);
  });
}
