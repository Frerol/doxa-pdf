// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_pdf/features/annotate/annotation_tools.dart';
import 'package:doxa_pdf/features/annotate/markup_menu.dart';
import 'package:doxa_pdf/features/annotate/preset_style_panel.dart';
import 'package:doxa_pdf/l10n/gen/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _app(Widget body) => MaterialApp(
  localizationsDelegates: const [
    AppLocalizations.delegate,
    ...GlobalMaterialLocalizations.delegates,
  ],
  home: Scaffold(body: body),
);

void main() {
  final yellow = StudyPalette.defaults().colors.first.argb;
  const line = 0xFF212529;
  const purple = 0xFFD0BFFF;

  testWidgets('FR-MARK-005 swatches follow the selected markup kind', (
    tester,
  ) async {
    var markup = TextMarkup(
      id: 'markup',
      pageIndex: 0,
      kind: MarkupKind.underline,
      quads: [PdfQuad.fromRect(const PdfRect(0, 0, 80, 20))],
    );
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showMarkupStylePanel(
              context,
              markup: () => markup,
              apply: (command) async {
                markup = (command as UpdateAnnotation).after as TextMarkup;
              },
            ),
            child: const Text('Edit'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();

    Finder swatch(int colour) => find.byKey(ValueKey('markup-swatch-$colour'));
    expect(swatch(line), findsOneWidget);
    expect(swatch(yellow), findsNothing);

    await tester.tap(find.byTooltip('Highlight'));
    await tester.pumpAndSettle();
    expect(markup.kind, MarkupKind.highlight);
    expect(swatch(yellow), findsOneWidget);
    expect(swatch(purple), findsOneWidget);
    expect(swatch(line), findsNothing);
  });

  testWidgets('FR-MARK-014 an applied underline changes its line style and '
      'thickness; a squiggly only its thickness', (tester) async {
    var markup = TextMarkup(
      id: 'markup',
      pageIndex: 0,
      kind: MarkupKind.underline,
      quads: [PdfQuad.fromRect(const PdfRect(0, 0, 80, 20))],
    );
    final commands = <UpdateAnnotation>[];
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showMarkupStylePanel(
              context,
              markup: () => markup,
              apply: (command) async {
                commands.add(command as UpdateAnnotation);
                markup = command.after as TextMarkup;
              },
            ),
            child: const Text('Edit'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    Finder segment(String label) => find.descendant(
      of: find.byKey(const ValueKey('line-style')),
      matching: find.text(label),
    );

    await tester.tap(segment('Dashed'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('18 %'));
    await tester.pumpAndSettle();
    expect(markup.lineStyle, InkLineStyle.dashed);
    expect(markup.lineWeight, 0.18);
    // Each change is its own undo step.
    expect(commands, hasLength(2));
    expect((commands.first.before as TextMarkup).lineStyle, InkLineStyle.solid);

    await tester.tap(find.byTooltip('Squiggly underline'));
    await tester.pumpAndSettle();
    expect(markup.kind, MarkupKind.squiggly);
    expect(markup.lineStyle, InkLineStyle.solid);
    expect(markup.lineWeight, 0.18);
    expect(find.byKey(const ValueKey('line-style')), findsNothing);
    await tester.tap(find.text('5 %'));
    await tester.pumpAndSettle();
    expect(markup.lineWeight, 0.05);
  });

  for (final tool in [
    AnnotationTool.smartHighlighter,
    AnnotationTool.highlighterPen,
    AnnotationTool.underline,
    AnnotationTool.pen,
  ]) {
    testWidgets('FR-INK-009 preset swatches for ${tool.name}', (tester) async {
      final tools = AnnotationTools();
      addTearDown(tools.dispose);
      await tester.pumpWidget(
        _app(PresetStylePanel(tools: tools, tool: tool, index: 0)),
      );
      Finder swatch(int colour) => find.byKey(ValueKey('swatch-$colour'));
      final highlights =
          tool == AnnotationTool.smartHighlighter ||
          tool == AnnotationTool.highlighterPen;
      expect(swatch(yellow), highlights ? findsOneWidget : findsNothing);
      expect(swatch(line), highlights ? findsNothing : findsOneWidget);
    });
  }
}
