// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:flutter/foundation.dart';

import 'text_font.dart';

/// The fonts of text boxes (FR-NOTE-007, ADR-0023), read once for the whole
/// app: their metrics for the layout, and their files for the PDF. Listeners
/// hear when more fonts are ready.
final class TextBoxFonts extends ChangeNotifier {
  final _ready = <String, ({FontMetrics metrics, Uint8List bytes})>{};
  final _loading = <String, Future<void>>{};
  final _sent = Expando<Map<String, Future<void>>>();

  /// Whether [family] can be laid out and written now.
  bool isReady(String family) => _ready.containsKey(family);

  /// The metrics of [family], or null until [load] has read it.
  FontMetrics? metricsOf(String family) => _ready[family]?.metrics;

  /// The family name to draw [family] with in Flutter. A system font has a
  /// name of its own there, so it never replaces a font of the app.
  String paintFamily(String family) =>
      TextFont.values.any((font) => font.family == family)
      ? family
      : 'Doxa text: $family';

  /// The families, in order, that a box in [family] takes letters from: those
  /// that are ready of the chosen one and the bundled fonts.
  List<String> orderFor(String family) => [
    if (isReady(family)) family,
    for (final font in [TextFont.serif, TextFont.sans, TextFont.mono])
      if (font.family != family && isReady(font.family)) font.family,
  ];

  /// Lays [box] out with the fonts that are ready, or null without any. The
  /// runs' font indexes are those of [orderFor].
  TextBoxLayout? layout(TextBoxAnnotation box) {
    // Asked for while painting: it repaints once the font is read.
    if (!_loading.containsKey(box.fontFamily)) {
      unawaited(load([box.fontFamily]));
    }
    final order = orderFor(box.fontFamily);
    if (order.isEmpty) return null;
    return layoutTextBox(
      box.text,
      fontSize: box.fontSize,
      width: box.boxWidth,
      fonts: [for (final family in order) metricsOf(family)!],
    );
  }

  /// Reads the bundled fonts and [families]. One that is not on this device
  /// is left out.
  Future<void> load([Iterable<String> families = const []]) => Future.wait([
    for (final family in {
      for (final font in TextFont.values) font.family,
      ...families,
    })
      _loading[family] ??= _read(family),
  ]);

  Future<void> _read(String family) async {
    try {
      final bytes = await _file(family);
      if (bytes == null) return;
      _ready[family] = (metrics: FontMetrics.parse(bytes), bytes: bytes);
      notifyListeners();
    } on Object catch (error) {
      debugPrint('Doxa: cannot use the font $family: $error');
    }
  }

  Future<Uint8List?> _file(String family) async {
    for (final font in TextFont.values) {
      if (font.family == family) return font.load();
    }
    return null;
  }

  /// Gives [engine] every font that [boxes] can take letters from, before
  /// they are written.
  Future<void> addTo(
    PdfEngine engine,
    Iterable<TextBoxAnnotation> boxes,
  ) async {
    if (boxes.isEmpty) return;
    await load([for (final box in boxes) box.fontFamily]);
    final sent = _sent[engine] ??= {};
    await Future.wait([
      for (final family in {
        for (final box in boxes) ...orderFor(box.fontFamily),
      })
        sent[family] ??= engine.addFont(family, _ready[family]!.bytes),
    ]);
  }
}
