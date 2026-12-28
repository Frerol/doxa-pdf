// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_core/doxa_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// The fonts text boxes offer besides the system's (FR-NOTE-007, ADR-0023).
/// Static files: PDFium draws a variable font in its default weight.
enum TextFont {
  sans('Manrope Text', 'assets/fonts/Manrope-Regular.ttf'),
  serif('Noto Serif', 'assets/fonts/NotoSerif-Regular.ttf'),
  mono('JetBrains Mono NL', 'assets/fonts/JetBrainsMonoNL-Regular.ttf');

  const TextFont(this.family, this.asset);

  /// The family as declared in `pubspec.yaml`.
  final String family;
  final String asset;

  /// The font file, for the PDF and for [FontMetrics].
  Future<Uint8List> load() async =>
      Uint8List.sublistView(await rootBundle.load(asset));

  /// Draws the letters as wide as [FontMetrics] says and the PDF shows them:
  /// one by one, without kerning or ligatures.
  TextStyle style({required double size, Color? colour}) => TextStyle(
    fontFamily: family,
    fontSize: size,
    color: colour,
    fontWeight: FontWeight.w400,
    letterSpacing: 0,
    wordSpacing: 0,
    fontFeatures: const [
      FontFeature.disable('kern'),
      FontFeature.disable('liga'),
      FontFeature.disable('clig'),
      FontFeature.disable('calt'),
    ],
  );
}
