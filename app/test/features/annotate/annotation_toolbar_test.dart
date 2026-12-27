// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_engine/testing.dart';
import 'package:doxa_pdf/features/annotate/annotation_toolbar.dart';
import 'package:doxa_pdf/features/annotate/annotation_tools.dart';
import 'package:doxa_pdf/features/annotate/preset_style_panel.dart';
import 'package:doxa_pdf/features/annotate/tool_glyph.dart';
import 'package:doxa_pdf/features/reader/reader_page.dart';
import 'package:doxa_pdf/l10n/gen/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../reader/test_images.dart';

final class _History implements ToolHistory {
  final _changes = ChangeNotifier();
  @override
  bool canUndo = false;
  @override
  bool canRedo = false;
  int undos = 0;
  int redos = 0;

  @override
  Listenable get historyChanges => _changes;

  // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
  void changed() => _changes.notifyListeners();

  @override
  Future<void> undo() async => undos++;
  @override
  Future<void> redo() async => redos++;
}

Widget _app(Widget home) => MaterialApp(
  localizationsDelegates: const [
    AppLocalizations.delegate,
    ...GlobalMaterialLocalizations.delegates,
  ],
  supportedLocales: AppLocalizations.supportedLocales,
  locale: const Locale('en'),
  home: home,
);

void _screen(WidgetTester tester, Size size) {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<AnnotationTools> _dock(
  WidgetTester tester, {
  Size size = const Size(1280, 800),
  ToolHistory? history,
  AnnotationTools? tools,
}) async {
  _screen(tester, size);
  final state = tools ?? AnnotationTools();
  addTearDown(state.dispose);
  await tester.pumpWidget(
    _app(
      Scaffold(
        body: AnnotationDock(
          tools: state,
          history: history,
          child: const ColoredBox(
            key: ValueKey('page'),
            color: Color(0xFFEEEEEE),
          ),
        ),
      ),
    ),
  );
  return state;
}

Finder _tool(AnnotationTool tool) => find.byKey(ValueKey('tool-${tool.name}'));

/// The colour [tool]'s glyph shows (ADR-0014).
Color? _tint(WidgetTester tester, AnnotationTool tool) => tester
    .widget<ToolGlyph>(
      find.descendant(of: _tool(tool), matching: find.byType(ToolGlyph)),
    )
    .colour;

Future<void> _dragToolbarTo(WidgetTester tester, ToolbarEdge edge) async {
  final handle = find.byTooltip('Move the toolbar');
  final gesture = await tester.startGesture(tester.getCenter(handle));
  await gesture.moveBy(const Offset(20, 20));
  await tester.pump();
  final zone = find.byKey(ValueKey('dock-${edge.name}'));
  expect(zone, findsOneWidget);
  await gesture.moveTo(tester.getCenter(zone));
  await tester.pump();
  await gesture.up();
  await tester.pumpAndSettle();
}

void main() {
  _darkPresetDotTest();

  testWidgets('FR-ANNO-009 a tool stays chosen until another is picked', (
    tester,
  ) async {
    final tools = await _dock(tester);
    expect(tools.active, isNull);
    await tester.tap(_tool(AnnotationTool.pen));
    await tester.pumpAndSettle();
    expect(tools.active, AnnotationTool.pen);
    // Every tool shows the colour it will use (ADR-0014).
    expect(
      _tint(tester, AnnotationTool.pen),
      tools.preset(AnnotationTool.pen)!.color,
    );
    expect(
      _tint(tester, AnnotationTool.underline),
      tools.preset(AnnotationTool.underline)!.color,
    );

    await tester.tap(_tool(AnnotationTool.underline));
    await tester.pumpAndSettle();
    expect(tools.active, AnnotationTool.underline);
    expect(find.byType(PresetStylePanel), findsNothing);
  });

  testWidgets('FR-INK-009 a second tap on the preset opens the style panel, '
      'which edits the preset in place', (tester) async {
    final tools = await _dock(tester);
    await tester.tap(_tool(AnnotationTool.pen));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('preset-pen-2')));
    await tester.pumpAndSettle();
    expect(tools.chosenIndex(AnnotationTool.pen), 2);
    expect(find.byType(PresetStylePanel), findsNothing);

    // Tapping the chosen preset opens its style.
    await tester.tap(find.byKey(const ValueKey('preset-pen-2')));
    await tester.pumpAndSettle();
    expect(find.byType(PresetStylePanel), findsOneWidget);
    final colour = presetSwatchesFor(highlights: false)
        .firstWhere((c) => c != tools.preset(AnnotationTool.pen)!.colour);
    await tester.tap(find.byKey(ValueKey('swatch-$colour')));
    await tester.pumpAndSettle();
    expect(tools.presets(AnnotationTool.pen)[2].colour, colour);
    expect(
      tools.presets(AnnotationTool.pen)[1],
      defaultPresets(AnnotationTool.pen)[1],
    );
    // The colour is now a recent one, and the preview follows the preset.
    expect(tools.recentColours.first, colour);
    final preview = tester.widget<CustomPaint>(
      find.descendant(
        of: find.byType(PresetStylePanel),
        matching: find.byWidgetPredicate(
          (w) => w is CustomPaint && w.painter is PresetPreviewPainter,
        ),
      ),
    );
    expect((preview.painter! as PresetPreviewPainter).preset.colour, colour);

    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(_tint(tester, AnnotationTool.pen), Color(colour));
  });

  testWidgets('#280 a tap on the active tool leaves it; a long press opens '
      'its style panel', (tester) async {
    final tools = await _dock(tester);
    await tester.tap(_tool(AnnotationTool.pen));
    await tester.pumpAndSettle();
    expect(tools.active, AnnotationTool.pen);

    await tester.tap(_tool(AnnotationTool.pen));
    await tester.pumpAndSettle();
    expect(tools.active, isNull);
    expect(find.byType(PresetStylePanel), findsNothing);

    // A long press chooses the tool and opens its style, active or not.
    await tester.longPress(_tool(AnnotationTool.underline));
    await tester.pumpAndSettle();
    expect(tools.active, AnnotationTool.underline);
    expect(find.byType(PresetStylePanel), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await tester.longPress(_tool(AnnotationTool.underline));
    await tester.pumpAndSettle();
    expect(tools.active, AnnotationTool.underline);
    expect(find.byType(PresetStylePanel), findsOneWidget);
  });

  testWidgets('undo and redo follow the history', (tester) async {
    final history = _History();
    await _dock(tester, history: history);
    IconButton button(String tooltip) => tester.widget<IconButton>(
      find.ancestor(
        of: find.byTooltip(tooltip),
        matching: find.byType(IconButton),
      ),
    );
    expect(button('Undo').onPressed, isNull);
    expect(button('Redo').onPressed, isNull);

    history.canUndo = true;
    history.changed();
    await tester.pump();
    expect(button('Undo').onPressed, isNotNull);
    expect(button('Redo').onPressed, isNull);
    await tester.tap(find.byTooltip('Undo'));
    expect(history.undos, 1);

    history
      ..canUndo = false
      ..canRedo = true
      ..changed();
    await tester.pump();
    expect(button('Undo').onPressed, isNull);
    await tester.tap(find.byTooltip('Redo'));
    expect(history.redos, 1);
  });

  testWidgets('tool glyphs keep their own size, so their lines weigh as '
      'much as the other icons (#210)', (tester) async {
    await _dock(tester);
    final undo = tester.getSize(
      find.descendant(of: find.byTooltip('Undo'), matching: find.byType(Icon)),
    );
    for (final tool in AnnotationTool.values) {
      final glyph = tester.getSize(
        find.descendant(of: _tool(tool), matching: find.byType(ToolGlyph)),
      );
      // The box around an icon of the same size as undo's (ToolGlyph).
      expect(glyph.width, undo.width * ToolGlyph.boxScale, reason: tool.name);
    }
  });

  for (final size in const [Size(1280, 800), Size(400, 800)]) {
    testWidgets('FR-NOTE-001 the row offers every tool, the note too '
        '(#232), at ${size.width.round()} wide', (tester) async {
      await _dock(tester, size: size);
      for (final tool in AnnotationTool.values) {
        expect(_tool(tool), findsOneWidget, reason: tool.name);
      }
    });
  }

  for (final size in const [Size(1280, 800), Size(800, 1280)]) {
    final orientation = size.width > size.height ? 'landscape' : 'portrait';
    testWidgets('the row docks to every edge in $orientation', (tester) async {
      final tools = await _dock(tester, size: size);
      final page = find.byKey(const ValueKey('page'));
      for (final edge in [
        ToolbarEdge.left,
        ToolbarEdge.bottom,
        ToolbarEdge.right,
        ToolbarEdge.top,
      ]) {
        await _dragToolbarTo(tester, edge);
        expect(tools.edge, edge);
        final first = tester.getRect(_tool(AnnotationTool.smartHighlighter));
        final second = tester.getRect(_tool(AnnotationTool.underline));
        final area = tester.getRect(page);
        // A rail on the sides, a row on top and bottom, beside the page.
        if (edge.vertical) {
          expect(second.left, first.left);
          expect(second.top, greaterThan(first.top));
        } else {
          expect(second.top, first.top);
          expect(second.left, greaterThan(first.left));
        }
        switch (edge) {
          case ToolbarEdge.left:
            expect(first.right, lessThanOrEqualTo(area.left));
          case ToolbarEdge.right:
            expect(first.left, greaterThanOrEqualTo(area.right));
          case ToolbarEdge.top:
            expect(first.bottom, lessThanOrEqualTo(area.top));
          case ToolbarEdge.bottom:
            expect(first.top, greaterThanOrEqualTo(area.bottom));
        }
      }
    });
  }

  for (final edge in ToolbarEdge.values) {
    testWidgets('the options of the chosen tool float over the page beside '
        'its button, inside the screen, at the ${edge.name} edge', (
      tester,
    ) async {
      final tools = await _dock(tester, tools: AnnotationTools(edge: edge));
      final page = tester.getRect(find.byKey(const ValueKey('page')));
      final options = find.byKey(const ValueKey('tool-options'));
      expect(options, findsNothing);
      for (final tool in AnnotationTool.values.where((t) => t.hasPresets)) {
        tools.select(tool);
        await tester.pumpAndSettle();
        final button = tester.getRect(_tool(tool));
        final bar = tester.getRect(options);
        expect(page.contains(bar.topLeft), isTrue, reason: tool.name);
        expect(page.contains(bar.bottomRight), isTrue, reason: tool.name);
        // Right beside the button, and level with it.
        final beside = edge.vertical
            ? Rect.fromLTRB(0, bar.top, 1280, bar.bottom)
            : Rect.fromLTRB(bar.left, 0, bar.right, 800);
        expect(beside.contains(button.center), isTrue, reason: tool.name);
        expect(bar.inflate(16).overlaps(button), isTrue, reason: tool.name);
      }
      // The page keeps its size: the options are drawn over it.
      expect(tester.getRect(find.byKey(const ValueKey('page'))), page);
      tools.select(AnnotationTool.pen);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('preset-pen-1')));
      await tester.pump();
      expect(tools.chosenIndex(AnnotationTool.pen), 1);
      await tester.tap(find.byKey(const ValueKey('tool-options-style')));
      await tester.pumpAndSettle();
      expect(find.byType(PresetStylePanel), findsOneWidget);
    });
  }

  for (final size in const [Size(1280, 800), Size(360, 740)]) {
    testWidgets('FR-NOTE-013 FR-NOTE-014 the bar offers every shape, arrows '
        'and polygons in menus that keep the last one, on $size', (
      tester,
    ) async {
      final tools = await _dock(tester, size: size);
      tools.select(AnnotationTool.shape);
      await tester.pumpAndSettle();
      ShapeChoice shape() => tools.preset(AnnotationTool.shape)!.shape;
      for (final choice in ShapeChoice.direct.reversed) {
        await tester.tap(find.byKey(ValueKey('preset-shape-${choice.index}')));
        await tester.pumpAndSettle();
        expect(shape(), choice);
      }
      for (final (menu, choices) in [
        ('shape-arrows', ShapeChoice.arrows),
        ('shape-polygons', ShapeChoice.polygons),
      ]) {
        for (final choice in choices) {
          await tester.tap(find.byKey(ValueKey(menu)));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(ValueKey('shape-${choice.name}')));
          await tester.pumpAndSettle();
          expect(shape(), choice);
        }
      }
      // Another shape leaves the menus' buttons on what they chose last.
      await tester.tap(find.byKey(const ValueKey('preset-shape-0')));
      await tester.pumpAndSettle();
      expect(tools.lastArrow, ShapeChoice.arrows.last);
      expect(tools.lastPolygon, ShapeChoice.polygons.last);
    });
  }

  testWidgets('phones keep the row at the top, presets at the bottom in '
      'portrait', (tester) async {
    final tools = await _dock(
      tester,
      size: const Size(400, 800),
      tools: AnnotationTools(edge: ToolbarEdge.left),
    );
    expect(find.byTooltip('Move the toolbar'), findsNothing);
    final page = tester.getRect(find.byKey(const ValueKey('page')));
    expect(
      tester.getRect(_tool(AnnotationTool.pen)).bottom,
      lessThanOrEqualTo(page.top),
    );

    await tester.tap(_tool(AnnotationTool.pen));
    await tester.pumpAndSettle();
    expect(tools.active, AnnotationTool.pen);
    final preset = tester.getRect(find.byKey(const ValueKey('preset-pen-0')));
    final pageNow = tester.getRect(find.byKey(const ValueKey('page')));
    expect(preset.top, greaterThanOrEqualTo(pageNow.bottom));
  });

  testWidgets('Back leaves the active tool before the document', (
    tester,
  ) async {
    _screen(tester, const Size(1280, 800));
    final tools = AnnotationTools();
    addTearDown(tools.dispose);
    final decoder = await FakeDecoder.create(tester);
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ReaderPage(
                      engine: Future.value(
                        FakePdfEngine({
                          'a.pdf': const FakeDocument(
                            pages: [FakePage(width: 400, height: 600)],
                          ),
                        }),
                      ),
                      source: const FileSource('a.pdf'),
                      title: 'a.pdf',
                      decoder: decoder.call,
                      tools: tools,
                    ),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    await tester.tap(_tool(AnnotationTool.pen));
    await tester.pumpAndSettle();
    expect(tools.active, AnnotationTool.pen);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tools.active, isNull);
    expect(find.byType(ReaderPage), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(ReaderPage), findsNothing);
  });

  testWidgets('the page keeps its state when the row moves or hides', (
    tester,
  ) async {
    _screen(tester, const Size(1280, 800));
    final tools = AnnotationTools();
    addTearDown(tools.dispose);
    var created = 0;
    Widget dock({required bool visible, bool overlay = false}) => _app(
      Scaffold(
        body: AnnotationDock(
          tools: tools,
          history: null,
          visible: visible,
          overlay: overlay,
          child: _Counted(onCreate: () => created++),
        ),
      ),
    );
    await tester.pumpWidget(dock(visible: true));
    tools.dock(ToolbarEdge.right);
    await tester.pump();
    await tester.pumpWidget(dock(visible: false));
    await tester.pumpWidget(dock(visible: true, overlay: true));
    tools.dock(ToolbarEdge.top);
    await tester.pump();
    tools.collapsed = true;
    await tester.pump();
    tools.collapsed = false;
    await tester.pump();
    expect(created, 1);
  });

  testWidgets('the row folds into a tab and back, keeping the tool', (
    tester,
  ) async {
    final tools = await _dock(tester);
    tools.select(AnnotationTool.pen);
    final page = find.byKey(const ValueKey('page'));
    final docked = tester.getRect(page);

    await tester.tap(find.byTooltip('Hide tools'));
    await tester.pump();
    expect(_tool(AnnotationTool.pen), findsNothing);
    // The page takes the row's place.
    expect(tester.getRect(page).height, greaterThan(docked.height));
    expect(tools.active, AnnotationTool.pen);

    await tester.tap(find.byTooltip('Show tools'));
    await tester.pump();
    expect(_tool(AnnotationTool.pen), findsOneWidget);
    expect(tester.getRect(page), docked);
  });

  testWidgets('a rail keeps its end clear of the system bars at the bottom', (
    tester,
  ) async {
    _screen(tester, const Size(1280, 800));
    final tools = AnnotationTools()..dock(ToolbarEdge.left);
    addTearDown(tools.dispose);
    const taskbar = 48.0;
    await tester.pumpWidget(
      _app(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(1280, 800),
            padding: EdgeInsets.only(bottom: taskbar),
          ),
          child: Scaffold(
            body: AnnotationDock(
              tools: tools,
              history: null,
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ),
    );
    final handle = tester.getRect(find.byTooltip('Move the toolbar'));
    expect(handle.bottom, lessThanOrEqualTo(800 - taskbar));
  });

  testWidgets('#222 drawn over the page, the row adds its size to the '
      'page\'s padding at its edge', (tester) async {
    _screen(tester, const Size(1280, 800));
    final tools = AnnotationTools();
    addTearDown(tools.dispose);
    late EdgeInsets padding;
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: AnnotationDock(
            tools: tools,
            history: null,
            overlay: true,
            child: Builder(
              builder: (context) {
                padding = MediaQuery.paddingOf(context);
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final row = tester.getRect(find.byType(AnnotationToolRow));
    expect(padding.top, row.bottom);
    expect(padding.left, 0);

    tools.dock(ToolbarEdge.left);
    await tester.pump();
    await tester.pump();
    final rail = tester.getRect(find.byType(AnnotationToolRow));
    expect(padding.left, rail.right);
    expect(padding.top, 0);
  });
}

class _Counted extends StatefulWidget {
  const _Counted({required this.onCreate});
  final VoidCallback onCreate;

  @override
  State<_Counted> createState() => _CountedState();
}

class _CountedState extends State<_Counted> {
  @override
  void initState() {
    super.initState();
    widget.onCreate();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

void _darkPresetDotTest() {
  testWidgets('#321 a preset dot that would not stand out on the toolbar is '
      'outlined in the text colour', (tester) async {
    _screen(tester, const Size(1280, 800));
    final tools = AnnotationTools()..select(AnnotationTool.pen);
    addTearDown(tools.dispose);
    tools.updatePreset(
      AnnotationTool.pen,
      0,
      tools.presets(AnnotationTool.pen)[0].copyWith(colour: 0xFF000000),
    );
    tools.updatePreset(
      AnnotationTool.pen,
      1,
      tools.presets(AnnotationTool.pen)[1].copyWith(colour: 0xFFFFD54F),
    );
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
          body: AnnotationDock(
            tools: tools,
            history: null,
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Color border(int index) {
      final dot = tester.widget<Container>(
        find.byKey(ValueKey('preset-dot-pen-$index')),
      );
      return ((dot.decoration! as BoxDecoration).border! as Border).top.color;
    }

    final scheme = Theme.of(tester.element(find.byType(AnnotationDock)))
        .colorScheme;
    expect(border(0), scheme.onSurface);
    expect(border(1), scheme.outlineVariant);
  });
}
