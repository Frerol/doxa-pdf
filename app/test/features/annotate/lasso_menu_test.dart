// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/testing.dart';
import 'package:doxa_pdf/features/annotate/annotation_tools.dart';
import 'package:doxa_pdf/features/annotate/lasso_input.dart';
import 'package:doxa_pdf/features/annotate/lasso_menu.dart';
import 'package:doxa_pdf/l10n/gen/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'pen_input_test.dart' show PenHarness, penHarness;

InkAnnotation _ink(String id, double x, double y) => InkAnnotation(
  id: id,
  pageIndex: 0,
  strokes: [
    InkStroke([PdfPoint(x, y), PdfPoint(x + 100, y + 60)]),
  ],
  width: 2,
  byDoxa: true,
);

Future<({PenHarness h, LassoInput lasso})> _menu(WidgetTester tester) async {
  final h = await penHarness(tester, const FakePage(width: 400, height: 600));
  h.reader.annotations.apply(
    AddAnnotations([_ink('a', 100, 300), _ink('b', 120, 320)]),
  );
  h.tools.select(AnnotationTool.lasso);
  final lasso = LassoInput(
    reader: h.reader,
    tools: h.tools,
    apply: () => (command) async {
      h.recorded.add(command);
      h.reader.annotations.apply(command);
    },
  );
  addTearDown(lasso.dispose);
  Future<void> apply(AnnotationCommand command) async {
    h.recorded.add(command);
    h.reader.annotations.apply(command);
  }

  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      home: Scaffold(
        body: Stack(
          children: [
            Positioned.fill(
              child: LassoMenu(
                reader: h.reader,
                lasso: lasso,
                tools: h.tools,
                apply: apply,
              ),
            ),
            Positioned.fill(
              child: PasteMenu(
                reader: h.reader,
                lasso: lasso,
                tools: h.tools,
                apply: apply,
              ),
            ),
          ],
        ),
      ),
    ),
  );
  return (h: h, lasso: lasso);
}

ShapeAnnotation _rectangle() => ShapeAnnotation(
  id: 'rectangle',
  pageIndex: 0,
  kind: ShapeKind.rectangle,
  rect: const PdfRect(100, 260, 180, 300),
  width: 3,
  opacity: 0.8,
  modified: DateTime.utc(2026),
  byDoxa: true,
);

Finder _styleControl(String name) => find.byKey(ValueKey('lasso-$name'));

void main() {
  _darkSwatchTest();

  testWidgets('FR-INK-008 the menu deletes the selection', (tester) async {
    final m = await _menu(tester);
    m.lasso.select(0, [m.h.reader.annotations.page(0)['a']! as InkAnnotation]);
    await tester.pump();
    await tester.tap(find.byTooltip('Delete'));
    await tester.pump();
    expect(m.h.recorded.single, isA<DeleteAnnotations>());
    expect(m.h.reader.annotations.page(0).keys, ['b']);
    expect(m.lasso.selection.value, isNull);
  });

  testWidgets('FR-INK-008 bring forward moves the selection up one step', (
    tester,
  ) async {
    final m = await _menu(tester);
    m.lasso.select(0, [m.h.reader.annotations.page(0)['a']! as InkAnnotation]);
    await tester.pump();
    await tester.tap(find.byTooltip('Bring forward'));
    await tester.pump();
    final reorder = m.h.recorded.single as ReorderAnnotations;
    expect(reorder.before, ['a', 'b']);
    expect(reorder.after, ['b', 'a']);
    expect(m.h.reader.annotations.page(0).keys, ['b', 'a']);
    // Already on top: nothing more to do.
    await tester.tap(find.byTooltip('Bring forward'));
    await tester.pump();
    expect(m.h.recorded, hasLength(1));
  });

  for (final shape in <InkShape?>[null, InkShape.arrow]) {
    testWidgets('FR-INK-008 a copy pastes where the long press was, selected'
        '${shape == null ? '' : ' (${shape.name})'}', (tester) async {
      final m = await _menu(tester);
      final a = (m.h.reader.annotations.page(0)['a']! as InkAnnotation)
          .copyWith(shape: () => shape);
      m.lasso.select(0, [a]);
      await tester.pump();
      await tester.tap(find.byTooltip('Copy'));
      await tester.pump();
      expect(m.h.tools.clipboard, [a]);

      m.lasso.pasteAt.value = (page: 0, point: const PdfPoint(300, 150));
      await tester.pump();
      await tester.tap(find.text('Paste'));
      await tester.pump();
      final add = m.h.recorded.single as AddAnnotations;
      final pasted = add.annotations.single as InkAnnotation;
      expect(pasted.id, isNot(a.id));
      expect(pasted.byDoxa, isTrue);
      expect(pasted.shape, shape);
      final centre = PdfPoint(
        (pasted.rect.left + pasted.rect.right) / 2,
        (pasted.rect.bottom + pasted.rect.top) / 2,
      );
      expect(centre.x, closeTo(300, 0.01));
      expect(centre.y, closeTo(150, 0.01));
      expect(m.lasso.selection.value!.annotations.single.id, pasted.id);
      expect(m.lasso.pasteAt.value, isNull);
    });
  }

  testWidgets('FR-NOTE-006 a copied stamp pastes as a new stamp with its '
      'symbol, text and colour (#344)', (tester) async {
    final m = await _menu(tester);
    final stamp = StampAnnotation(
      id: DoxaMarker.newId(),
      pageIndex: 0,
      rect: const PdfRect(100, 100, 180, 120),
      text: 'Review',
      color: 0xE03131,
      opacity: 0.8,
      byDoxa: true,
    );
    m.h.reader.annotations.apply(AddAnnotations([stamp]));
    m.lasso.select(0, [stamp]);
    await tester.pump();
    await tester.tap(find.byTooltip('Copy'));
    await tester.pump();
    m.lasso.pasteAt.value = (page: 0, point: const PdfPoint(300, 150));
    await tester.pump();
    await tester.tap(find.text('Paste'));
    await tester.pump();
    final pasted =
        (m.h.recorded.last as AddAnnotations).annotations.single
            as StampAnnotation;
    expect(pasted.id, isNot(stamp.id));
    expect(pasted.text, 'Review');
    expect(pasted.color, stamp.color);
    expect(pasted.opacity, stamp.opacity);
    expect(pasted.rect.width, closeTo(stamp.rect.width, 1e-9));
    expect((pasted.rect.left + pasted.rect.right) / 2, closeTo(300, 0.01));
  });

  testWidgets('FR-NOTE-003 a copied text box pastes as a new one with its '
      'style and text, shifted to the target', (tester) async {
    final m = await _menu(tester);
    final box = TextBoxAnnotation(
      id: DoxaMarker.newId(),
      pageIndex: 0,
      rect: const PdfRect(100, 100, 180, 140),
      text: 'Study',
      fontFamily: 'Noto Serif',
      fontSize: 14,
      backgroundColor: 0xFFFF00,
      boxWidth: 70,
      rotation: 1,
      fallbackFonts: const ['Manrope Text'],
      color: 0xE03131,
      opacity: 0.8,
      byDoxa: true,
    );
    m.h.reader.annotations.apply(AddAnnotations([box]));
    m.lasso.select(0, [box]);
    await tester.pump();
    await tester.tap(find.byTooltip('Copy'));
    await tester.pump();
    m.lasso.pasteAt.value = (page: 0, point: const PdfPoint(300, 150));
    await tester.pump();
    await tester.tap(find.text('Paste'));
    await tester.pump();
    final pasted =
        (m.h.recorded.last as AddAnnotations).annotations.single
            as TextBoxAnnotation;
    expect(pasted.id, isNot(box.id));
    expect(pasted.byDoxa, isTrue);
    expect(pasted.text, box.text);
    expect(pasted.fontFamily, box.fontFamily);
    expect(pasted.fontSize, box.fontSize);
    expect(pasted.backgroundColor, box.backgroundColor);
    expect(pasted.boxWidth, box.boxWidth);
    expect(pasted.rotation, box.rotation);
    expect(pasted.fallbackFonts, box.fallbackFonts);
    expect(pasted.color, box.color);
    expect(pasted.opacity, box.opacity);
    expect(pasted.rect.width, closeTo(box.rect.width, 1e-9));
    expect(pasted.rect.height, closeTo(box.rect.height, 1e-9));
    expect((pasted.rect.left + pasted.rect.right) / 2, closeTo(300, 0.01));
  });

  testWidgets('FR-NOTE-003 the lasso style panel recolours a text box, with '
      'the line colours', (tester) async {
    final (:h, :lasso) = await _menu(tester);
    final box = TextBoxAnnotation(
      id: DoxaMarker.newId(),
      pageIndex: 0,
      rect: const PdfRect(100, 100, 180, 140),
      text: 'Study',
      fontFamily: 'Noto Serif',
      fontSize: 14,
      color: 0x1971C2,
      byDoxa: true,
    );
    h.reader.annotations.apply(AddAnnotations([box]));
    lasso.select(0, [box]);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showLassoStylePanel(
                context,
                lasso: lasso,
                apply: (command) async => h.reader.annotations.apply(command),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(_styleControl('opacity'), findsOneWidget);
    expect(_styleControl('width'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('lasso-swatch-${0xFFE03131}')));
    await tester.pumpAndSettle();
    final after = h.reader.annotations.page(0)[box.id]! as TextBoxAnnotation;
    expect(after.color, 0xE03131);
    expect(after.text, box.text);
  });

  testWidgets('FR-NOTE-004 a copied rectangle pastes as a new one with its '
      'whole style', (tester) async {
    final m = await _menu(tester);
    final shape = ShapeAnnotation(
      id: DoxaMarker.newId(),
      pageIndex: 0,
      kind: ShapeKind.ellipse,
      rect: const PdfRect(100, 100, 180, 120),
      width: 3,
      fill: 0xFFEC99,
      lineStyle: InkLineStyle.dotted,
      color: 0xE03131,
      opacity: 0.8,
      byDoxa: true,
    );
    m.h.reader.annotations.apply(AddAnnotations([shape]));
    m.lasso.select(0, [shape]);
    await tester.pump();
    await tester.tap(find.byTooltip('Copy'));
    await tester.pump();
    m.lasso.pasteAt.value = (page: 0, point: const PdfPoint(300, 150));
    await tester.pump();
    await tester.tap(find.text('Paste'));
    await tester.pump();
    final pasted =
        (m.h.recorded.last as AddAnnotations).annotations.single
            as ShapeAnnotation;
    expect(pasted.id, isNot(shape.id));
    expect(
      (pasted.kind, pasted.width, pasted.fill, pasted.lineStyle),
      (shape.kind, shape.width, shape.fill, shape.lineStyle),
    );
    expect((pasted.color, pasted.opacity), (shape.color, shape.opacity));
    expect((pasted.rect.left + pasted.rect.right) / 2, closeTo(300, 0.01));
  });

  testWidgets('FR-NOTE-006 the lasso style panel recolours a stamp, with the '
      'line colours (#344)', (tester) async {
    final (:h, :lasso) = await _menu(tester);
    final stamp = StampAnnotation(
      id: DoxaMarker.newId(),
      pageIndex: 0,
      rect: const PdfRect(100, 100, 124, 124),
      symbol: StampSymbol.question,
      color: 0x1971C2,
      byDoxa: true,
    );
    h.reader.annotations.apply(AddAnnotations([stamp]));
    lasso.select(0, [stamp]);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showLassoStylePanel(
                context,
                lasso: lasso,
                apply: (command) async => h.reader.annotations.apply(command),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(_styleControl('opacity'), findsOneWidget);
    expect(_styleControl('width'), findsNothing);
    expect(_styleControl('line-style'), findsNothing);
    expect(_styleControl('fill-none'), findsNothing);
    // Red is a line colour, not a highlighter one.
    await tester.tap(find.byKey(const ValueKey('lasso-swatch-${0xFFE03131}')));
    await tester.pumpAndSettle();
    final after = h.reader.annotations.page(0)[stamp.id]! as StampAnnotation;
    expect(after.color, 0xE03131);
    expect(after.symbol, StampSymbol.question);
  });

  testWidgets('FR-INK-008 rectangle style edits each undo in one step', (
    tester,
  ) async {
    final (:h, :lasso) = await _menu(tester);
    final rectangle = _rectangle();
    h.reader.annotations.apply(AddAnnotations([rectangle]));
    lasso.select(0, [rectangle]);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Style'));
    await tester.pumpAndSettle();

    ShapeAnnotation current() =>
        h.reader.annotations.page(0)[rectangle.id]! as ShapeAnnotation;

    final opacity = _styleControl('opacity');
    await tester.ensureVisible(opacity);
    final drag = await tester.startGesture(tester.getCenter(opacity));
    await drag.moveBy(const Offset(-40, 0));
    await tester.pump();
    final firstValue = tester.widget<Slider>(opacity).value;
    await drag.moveBy(const Offset(-40, 0));
    await tester.pump();
    final lastValue = tester.widget<Slider>(opacity).value;
    expect(lastValue, lessThan(firstValue));
    expect(find.text('${(lastValue * 100).round()} %'), findsOneWidget);
    expect(h.recorded, isEmpty);
    await drag.up();
    await tester.pumpAndSettle();
    final faded = current();
    expect(faded.opacity, closeTo(lastValue, 1e-9));
    expect(faded.modified, isNot(rectangle.modified));
    expect(h.recorded, hasLength(1));

    final dashed = find.descendant(
      of: _styleControl('line-style'),
      matching: find.text('Dashed'),
    );
    await tester.ensureVisible(dashed);
    await tester.tap(dashed);
    await tester.pumpAndSettle();
    final styled = current();
    expect(styled.lineStyle, InkLineStyle.dashed);
    expect(h.recorded, hasLength(2));

    final fill = _styleControl(
      'fill-swatch-${StudyPalette.defaults().colors.first.argb}',
    );
    await tester.ensureVisible(fill);
    await tester.tap(fill);
    await tester.pumpAndSettle();
    expect(current().fill, isNotNull);
    expect(h.recorded, hasLength(3));
    await tester.tap(fill);
    await tester.pumpAndSettle();
    expect(h.recorded, hasLength(3));

    for (final (command, before) in [
      (h.recorded[2], styled),
      (h.recorded[1], faded),
      (h.recorded[0], rectangle),
    ]) {
      h.reader.annotations.apply(command.inverse());
      expect(current(), before);
    }
  });

  testWidgets('FR-INK-008 fill edits only the closed shape in mixed ink', (
    tester,
  ) async {
    final (:h, :lasso) = await _menu(tester);
    final ink = h.reader.annotations.page(0)['a']!;
    final rectangle = _rectangle();
    h.reader.annotations.apply(AddAnnotations([rectangle]));
    Future<void> open(List<Annotation> annotations) async {
      lasso.select(0, annotations);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Style'));
      await tester.pumpAndSettle();
    }

    final noFill = _styleControl('fill-none');
    await open([ink]);
    expect(noFill, findsNothing);
    Navigator.of(tester.element(_styleControl('opacity'))).pop();
    await tester.pumpAndSettle();

    await open([ink, rectangle]);
    expect(noFill, findsOneWidget);
    final fill = _styleControl(
      'fill-swatch-${StudyPalette.defaults().colors.first.argb}',
    );
    await tester.ensureVisible(fill);
    await tester.tap(fill);
    await tester.pumpAndSettle();
    final group = h.recorded.single as CommandGroup;
    final update = group.commands.single as UpdateAnnotation;
    expect(update.before, rectangle);
    expect((update.after as ShapeAnnotation).fill, isNotNull);
    expect(h.reader.annotations.page(0)[ink.id], ink);
  });

  testWidgets('FR-ANNO-008 the menu locks the selection in one step and '
      'lets it go', (tester) async {
    final m = await _menu(tester);
    final a = m.h.reader.annotations.page(0)['a']! as InkAnnotation;
    m.lasso.select(0, [a]);
    await tester.pump();
    await tester.tap(find.byTooltip('Lock'));
    await tester.pump();
    final update = m.h.recorded.single as UpdateAnnotation;
    expect(update.before, a);
    expect(update.after.isLocked, isTrue);
    expect(lockedEdits(update), isEmpty);
    expect(m.lasso.selection.value, isNull);
  });

  testWidgets('FR-INK-008 the menu turns rotation snapping on and off', (
    tester,
  ) async {
    final m = await _menu(tester);
    m.lasso.select(0, [m.h.reader.annotations.page(0)['a']! as InkAnnotation]);
    await tester.pump();
    final snap = find.byKey(const ValueKey('lasso-snap'));
    expect(m.h.tools.lassoRotationSnap, isTrue);
    await tester.tap(snap);
    await tester.pump();
    expect(m.h.tools.lassoRotationSnap, isFalse);
    expect(tester.widget<IconButton>(snap).isSelected, isFalse);
    await tester.tap(snap);
    await tester.pump();
    expect(m.h.tools.lassoRotationSnap, isTrue);
  });
}

void _darkSwatchTest() {
  testWidgets('FR-MARK-011 the menu shows the label of a selection of one '
      'named colour, and its style panel the labels under the swatches', (
    tester,
  ) async {
    final (:h, :lasso) = await _menu(tester);
    final yellow = StudyPalette.defaults().colors.first.argb;
    final green = StudyPalette.defaults().colors[1].argb;
    await tester.runAsync(
      () => h.tools.colourLabels.rename(yellow, 'Definition'),
    );
    InkAnnotation marker(String id, int colour) => _ink(
      id,
      100,
      300,
    ).copyWith(tool: InkTool.highlighter, color: colour & 0xFFFFFF);
    final label = find.byKey(const ValueKey('lasso-colour-label'));

    lasso.select(0, [marker('a', yellow), marker('b', yellow)]);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Text>(find.descendant(of: label, matching: find.byType(Text)))
          .data,
      'Definition',
    );

    final bar = find.byKey(const ValueKey('lasso-menu'));
    final labelledWidth = tester.getSize(bar).width;

    // Two colours have no one label.
    lasso.select(0, [marker('a', yellow), marker('b', green)]);
    await tester.pumpAndSettle();
    expect(label, findsNothing);
    // The label sits above the bar, so it never widens it (it would not
    // fit beside the docked panel).
    expect(tester.getSize(bar).width, labelledWidth);

    await tester.tap(find.byTooltip('Style'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.text('Definition'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('#321 in the dark theme, the lasso style panel outlines the '
      'near-black swatch in the text colour', (tester) async {
    final (:h, :lasso) = await _menu(tester);
    final blue = _ink('a', 100, 300).copyWith(color: 0x1971C2);
    lasso.select(0, [blue]);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showLassoStylePanel(
                context,
                lasso: lasso,
                apply: (command) async => h.reader.annotations.apply(command),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    Color border(int swatch) {
      final box = tester.widget<Container>(
        find.descendant(
          of: find.byKey(ValueKey('lasso-swatch-$swatch')),
          matching: find.byType(Container),
        ),
      );
      return ((box.decoration! as BoxDecoration).border! as Border).top.color;
    }

    final scheme = Theme.of(tester.element(find.text('open'))).colorScheme;
    expect(border(0xFF212529), scheme.onSurface);
    expect(border(0xFFE03131), scheme.outlineVariant);
  });
}
