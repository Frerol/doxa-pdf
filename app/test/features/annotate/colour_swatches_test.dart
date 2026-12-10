// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_pdf/features/annotate/preset_style_panel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  /// The border colour of the swatch of [colour], with [selected] picked,
  /// in a [brightness] theme.
  Future<Color> borderOf(
    WidgetTester tester,
    int colour, {
    required Brightness brightness,
    int selected = 0xFF1565C0,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: brightness),
        home: Scaffold(
          body: ColourSwatches(
            colours: [colour, selected],
            selected: selected,
            onPick: (_) {},
          ),
        ),
      ),
    );
    // A theme change animates: read the colours it ends on.
    await tester.pumpAndSettle();
    final box = tester.widget<Container>(
      find.descendant(
        of: find.byKey(ValueKey('swatch-$colour')),
        matching: find.byType(Container),
      ),
    );
    return ((box.decoration! as BoxDecoration).border! as Border).top.color;
  }

  testWidgets('#321 a swatch that would not stand out on the panel is '
      'outlined in the text colour, in both themes', (tester) async {
    for (final (colour, brightness) in [
      (0xFF000000, Brightness.dark),
      (0xFFF5F5F5, Brightness.light),
    ]) {
      final border = await borderOf(tester, colour, brightness: brightness);
      final context = tester.element(find.byType(ColourSwatches));
      expect(
        border,
        Theme.of(context).colorScheme.onSurface,
        reason: '$colour on $brightness',
      );
    }
    // A colour that stands out keeps the quiet border.
    final quiet = await borderOf(
      tester,
      0xFFE53935,
      brightness: Brightness.light,
    );
    final context = tester.element(find.byType(ColourSwatches));
    expect(quiet, Theme.of(context).colorScheme.outlineVariant);
  });
}
