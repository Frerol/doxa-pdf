// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:doxa_core/doxa_core.dart';
import 'package:test/test.dart';

void main() {
  test(
    'FR-NOTE-003 wraps selected fonts without splitting a base and mark',
    () {
      final fonts = [
        for (final name in ['Manrope', 'NotoSerif'])
          FontMetrics.parse(
            File('../../app/assets/fonts/$name-Regular.ttf').readAsBytesSync(),
          ),
      ];
      const text = 'a\u0250\u0301b\n\n😀';
      final free = layoutTextBox(text, fontSize: 12, fonts: fonts);
      final runs = free.lines.first.runs;
      expect(runs.map((r) => r.fontIndex), [0, 1, 0]);
      expect(runs.map((r) => text.substring(r.start, r.end)), ['a', 'ɐ́', 'b']);
      expect(runs[1].x - runs[0].x, closeTo(12 * fonts[0].advance(0x61), 1e-6));
      expect(free.lines[1].runs, isEmpty);
      expect(free.lines[2].runs.single.glyphs.single.glyph, 0);
      expect(
        free.lines[2].baseline - free.lines[1].baseline,
        closeTo(free.lines[1].baseline - free.lines[0].baseline, 1e-6),
      );

      final narrow = layoutTextBox(text, fontSize: 12, width: 10, fonts: fonts);
      expect(narrow.width, 10);
      expect(narrow.height, greaterThan(free.height));
      expect(
        narrow.lines
            .expand((line) => line.runs)
            .map((r) => text.substring(r.start, r.end)),
        contains('ɐ́'),
      );

      final empty = layoutTextBox('', fontSize: 12, fonts: fonts);
      expect(empty.lines.single.runs, isEmpty);
      expect(empty.width, lessThan(free.width));
    },
  );

  test('FR-NOTE-007 a letter the PDF cannot draw is the empty box on screen '
      'too', () {
    final mono = FontMetrics.parse(
      File('../../app/assets/fonts/JetBrainsMonoNL-Regular.ttf')
          .readAsBytesSync(),
    );
    const letter = '\u{1D538}';
    expect(mono.has(letter.runes.single), isTrue);
    final layout = layoutTextBox(letter, fontSize: 12, fonts: [mono]);
    expect(layout.lines.single.runs.single.glyphs.single.glyph, 0);
  });

  test('FR-NOTE-007 a journalled move retains box style and reverses', () {
    final box = TextBoxAnnotation(
      id: 'doxa:box',
      pageIndex: 0,
      rect: const PdfRect(12, 12, 82, 52),
      text: 'A box with “quotes”',
      fontFamily: 'Manrope',
      fontSize: 14,
      backgroundColor: 0xFFFF00,
      opacity: 0.5,
      boxWidth: 40,
      rotation: 1,
      fallbackFonts: ['Noto Serif'],
    );
    final move = AnnotationCommand.fromJson(
      MoveAnnotations([box], dx: 5, dy: -2).toJson(),
    );
    final store = AnnotationStore([box])..apply(move);
    final moved = store.page(0)[box.id]! as TextBoxAnnotation;
    expect(moved.sameAppearance(box), isTrue);
    expect(moved.rect.left, box.rect.left + 5);
    expect(reviewExcerpt(moved), box.text);
    final export = AnnotationExport(title: 'Study', annotations: [moved]);
    expect(export.markdown(), contains(box.text));
    expect(export.plainText(), contains(box.text));
    store.apply(move.inverse());
    expect(store.page(0)[box.id], box);
  });
}
