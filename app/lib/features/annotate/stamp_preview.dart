// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_core/doxa_core.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../reader/stamp_painter.dart';
import 'annotation_tools.dart';

/// The text of a built-in text stamp in the app's language (FR-NOTE-006).
String stampBuiltInText(AppLocalizations l10n, String key) => switch (key) {
  StampChoice.important => l10n.stampImportant,
  StampChoice.review => l10n.stampReview,
  _ => '',
};

/// The text the stamp [key] places, or null for a symbol.
String? stampChoiceText(AppLocalizations l10n, String key) {
  if (StampChoice.symbolOf(key) != null) return null;
  if (key.startsWith(DoxaMarker.stampTextPrefix)) {
    return key.substring(DoxaMarker.stampTextPrefix.length);
  }
  return stampBuiltInText(l10n, key);
}

/// Paints the stamp [stamp] (a [StampChoice] key) centred in its size, as
/// the page draws it. With [initialOnly], a text stamp shows only its first
/// letter, for a small preset button.
class StampPreviewPainter extends CustomPainter {
  StampPreviewPainter({
    required this.stamp,
    required this.text,
    required this.colour,
    this.opacity = 1,
    this.initialOnly = false,
  });

  final String stamp;

  /// The text of a text stamp, from [stampChoiceText].
  final String? text;
  final int colour;
  final double opacity;
  final bool initialOnly;

  @override
  void paint(Canvas canvas, Size size) {
    final symbol = StampChoice.symbolOf(stamp);
    var label = text?.trim() ?? '';
    if (symbol == null && label.isEmpty) return;
    if (initialOnly && label.isNotEmpty) {
      label = String.fromCharCodes(label.runes.take(1));
    }
    // A symbol fills a square; a text its width, at the height it fits.
    final double height, width;
    if (symbol != null) {
      height = width = size.shortestSide;
    } else {
      final natural = stampTextWidth(label, 1);
      final h = size.width / natural;
      height = h < size.height ? h : size.height;
      width = natural * height;
    }
    final left = (size.width - width) / 2, top = (size.height - height) / 2;
    final preview = StampAnnotation(
      id: 'preview',
      pageIndex: 0,
      // In a y-up space whose origin is the canvas' bottom left.
      rect: PdfRect(
        left,
        size.height - top - height,
        left + width,
        size.height - top,
      ),
      symbol: symbol,
      text: symbol == null ? label : null,
      color: colour & 0xFFFFFF,
      opacity: opacity,
    );
    canvas
      ..save()
      ..translate(0, size.height)
      ..scale(1, -1);
    paintStamp(canvas, preview);
    canvas.restore();
  }

  @override
  bool shouldRepaint(StampPreviewPainter oldDelegate) =>
      oldDelegate.stamp != stamp ||
      oldDelegate.text != text ||
      oldDelegate.colour != colour ||
      oldDelegate.opacity != opacity ||
      oldDelegate.initialOnly != initialOnly;
}
