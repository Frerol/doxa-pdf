// SPDX-License-Identifier: GPL-3.0-or-later

import 'geometry.dart';

/// What is printed on a note page (FR-NOTE-005, ADR-0019).
enum NotePageStyle { blank, ruled, grid, dotted }

/// A page for handwriting, inserted into a document: its size in points,
/// upright, and its pattern.
final class NotePage {
  NotePage({required this.width, required this.height, required this.style}) {
    // The limits of a PDF page (ISO 32000-1, Annex C).
    if (!(width >= 3 && width <= 14400 && height >= 3 && height <= 14400)) {
      throw ArgumentError('Not a page size: $width × $height');
    }
  }

  final double width;
  final double height;
  final NotePageStyle style;

  @override
  bool operator ==(Object other) =>
      other is NotePage &&
      width == other.width &&
      height == other.height &&
      style == other.style;

  @override
  int get hashCode => Object.hash(width, height, style);
}

/// The pattern's colour, light enough to write over.
const notePageColour = 0xC3CCD9;
const notePageLineWidth = 0.5;
const notePageDotDiameter = 1.4;

/// The pattern of [page] in its user space (origin at the lower left): the
/// PDF and the previews draw the same one. It is centred, so that opposite
/// margins are equal.
({List<(PdfPoint, PdfPoint)> lines, List<PdfPoint> dots}) notePagePattern(
  NotePage page,
) {
  // About 7 mm between lines and 5 mm in a grid, as in most notebooks; a
  // very large page gets a wider pattern rather than thousands of marks.
  final spacing = page.style == NotePageStyle.ruled ? 20.0 : 14.0;
  final longest = page.width > page.height ? page.width : page.height;
  final step = longest / spacing > 200 ? longest / 200 : spacing;
  List<double> marks(double length) {
    final gaps = (length / step).ceil() - 2;
    if (gaps < 0) return const [];
    final first = (length - gaps * step) / 2;
    return [for (var i = 0; i <= gaps; i++) first + i * step];
  }

  final across = marks(page.width), up = marks(page.height);
  return switch (page.style) {
    NotePageStyle.blank => (lines: const [], dots: const []),
    NotePageStyle.ruled || NotePageStyle.grid => (
      lines: [
        for (final y in up) (PdfPoint(0, y), PdfPoint(page.width, y)),
        if (page.style == NotePageStyle.grid)
          for (final x in across) (PdfPoint(x, 0), PdfPoint(x, page.height)),
      ],
      dots: const [],
    ),
    NotePageStyle.dotted => (
      lines: const [],
      dots: [
        for (final y in up)
          for (final x in across) PdfPoint(x, y),
      ],
    ),
  };
}
