// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_core/doxa_core.dart';
import 'package:test/test.dart';

/// A quad over chars [from, to) of a line of 10 pt chars at [bottom].
PdfQuad chars(int from, int to, {double bottom = 700}) => PdfQuad.fromRect(
  PdfRect(72.0 + from * 10, bottom, 72.0 + to * 10, bottom + 12),
);

TextMarkup markup(
  String id,
  List<PdfQuad> quads, {
  MarkupKind kind = MarkupKind.highlight,
  int color = 0xFFF19B,
  String? text,
  String? note,
  bool byDoxa = true,
  bool area = false,
}) => TextMarkup(
  id: id,
  pageIndex: 0,
  kind: kind,
  quads: quads,
  color: color,
  text: text,
  contents: note,
  byDoxa: byDoxa,
  area: area,
);

/// Applies [command] to [page] and returns the page's markups by id.
Map<String, Annotation> apply(
  AnnotationCommand command,
  List<Annotation> page,
) {
  final store = AnnotationStore()..apply(AddAnnotations(page));
  store.apply(command);
  return store.page(0);
}

void main() {
  test(
    'FR-MARK-014 markup line settings survive the journal and type changes',
    () {
      final styled = markup(
        'styled',
        [chars(0, 4)],
        kind: MarkupKind.underline,
      ).copyWith(lineStyle: InkLineStyle.dashed, lineWeight: 0.18);
      final decoded =
          AnnotationJson.decode(AnnotationJson.encode(styled)) as TextMarkup;
      expect(decoded, styled);
      // A broken wave reads poorly: a squiggly is always solid, and keeps
      // the thickness.
      final wave = decoded.copyWith(kind: MarkupKind.squiggly);
      expect(wave.lineStyle, InkLineStyle.solid);
      expect(wave.lineWeight, styled.lineWeight);
      expect(
        wave.copyWith(lineStyle: InkLineStyle.dotted).lineStyle,
        InkLineStyle.solid,
      );
    },
  );

  test(
    'FR-MARK-014 overlapping markup merges only with the same line settings',
    () {
      final old = markup(
        'old',
        [chars(0, 4)],
        kind: MarkupKind.underline,
      ).copyWith(lineStyle: InkLineStyle.dashed, lineWeight: 0.18);
      final added = markup(
        'new',
        [chars(2, 6)],
        kind: old.kind,
      ).copyWith(lineStyle: old.lineStyle, lineWeight: old.lineWeight);

      for (final different in [
        added.copyWith(lineStyle: InkLineStyle.dotted),
        added.copyWith(lineWeight: 0.12),
      ]) {
        final page = apply(addMergedMarkup(different, [old]), [old]);
        expect(page.keys, unorderedEquals([old.id, added.id]));
      }
      final merged =
          apply(addMergedMarkup(added, [old]), [old]).values.single
              as TextMarkup;
      expect(merged.quads, [chars(0, 6)]);
      expect(merged.lineStyle, added.lineStyle);
      expect(merged.lineWeight, added.lineWeight);
    },
  );

  group('T-21 FR-MARK-007 addMergedMarkup', () {
    test('an overlapping highlight of the same colour merges into one', () {
      final old = markup('old', [chars(0, 6)], text: 'Doxa h', note: 'n1');
      final added = markup('new', [chars(4, 10)], text: 'a help');
      final command = addMergedMarkup(added, [old]);
      final page = apply(command, [old]);
      expect(page.keys, ['new']);
      final result = page['new']! as TextMarkup;
      expect(result.quads, [chars(0, 10)]);
      expect(result.contents, 'n1');
      // Without page text, the texts are joined in reading order.
      expect(result.text, 'Doxa h a help');
    });

    test('touching merges, a gap does not', () {
      final old = markup('old', [chars(0, 4)]);
      final touching = markup('a', [chars(4, 8)]);
      final apart = markup('b', [chars(6, 8)]);
      expect(apply(addMergedMarkup(touching, [old]), [old]).keys, ['a']);
      expect(
        apply(addMergedMarkup(apart, [old]), [old]).keys,
        unorderedEquals(['old', 'b']),
      );
    });

    test('another colour, kind, an area highlight or another app\'s markup '
        'stays apart', () {
      final added = markup('new', [chars(2, 8)]);
      for (final other in [
        markup('colour', [chars(0, 4)], color: 0xA5D6A7),
        markup('kind', [chars(0, 4)], kind: MarkupKind.underline),
        markup('area', [chars(0, 4)], area: true),
        markup('foreign', [chars(0, 4)], byDoxa: false),
      ]) {
        expect(addMergedMarkup(added, [other]), isA<AddAnnotations>());
      }
    });

    test('FR-ANNO-008 a locked markup is left alone: the new one is added '
        'beside it, and merges with the unlocked ones (#316)', () {
      final locked = markup('locked', [
        chars(0, 4),
      ]).copyWith(flags: Annotation.printFlag | Annotation.lockedFlag);
      final open = markup('open', [chars(6, 9)]);
      final added = markup('new', [chars(3, 7)]);
      final command = addMergedMarkup(added, [locked, open]);
      expect(lockedEdits(command), isEmpty);
      final page = apply(command, [locked, open]);
      expect(page.keys, unorderedEquals(['locked', 'new']));
      expect(page['locked'], locked);
    });

    test('a highlight across lines merges line by line, in reading order', () {
      final first = markup('a', [chars(5, 10, bottom: 700)]);
      final second = markup('b', [chars(0, 3, bottom: 685)]);
      final added = markup('new', [
        chars(8, 12, bottom: 700),
        chars(0, 6, bottom: 685),
      ]);
      final page = apply(addMergedMarkup(added, [first, second]), [
        first,
        second,
      ]);
      final result = page.values.single as TextMarkup;
      expect(result.quads, [
        chars(5, 12, bottom: 700),
        chars(0, 6, bottom: 685),
      ]);
    });

    test('a highlight that bridges two others takes both, and the page '
        'text gives the text', () {
      final left = markup('l', [chars(0, 3)], note: 'left');
      final right = markup('r', [chars(8, 12)], note: 'right');
      final added = markup('new', [chars(2, 9)]);
      final command = addMergedMarkup(added, [
        left,
        right,
      ], textFor: (quads) => 'from page text ${quads.length}');
      final page = apply(command, [left, right]);
      final result = page.values.single as TextMarkup;
      expect(result.quads, [chars(0, 12)]);
      expect(result.text, 'from page text 1');
      expect(result.contents, 'left\n\nright');
    });

    test('undo gives back the originals exactly', () {
      final old = markup('old', [chars(0, 6)], text: 'x', note: 'n');
      final added = markup('new', [chars(4, 10)]);
      final command = addMergedMarkup(added, [old]);
      final store = AnnotationStore()..apply(AddAnnotations([old]));
      store
        ..apply(command)
        ..apply(command.inverse());
      expect(store.page(0), {'old': old});
    });

    test('rotated text merges along its own line', () {
      // A line running up the page (text rotated 90°).
      PdfQuad up(double from, double to) => PdfQuad(
        PdfPoint(100, from),
        PdfPoint(100, to),
        PdfPoint(112, from),
        PdfPoint(112, to),
      );
      final old = markup('old', [up(0, 50)]);
      final added = markup('new', [up(40, 90)]);
      final result =
          apply(addMergedMarkup(added, [old]), [old]).values.single
              as TextMarkup;
      final box = result.quads.single.boundingRect.normalized();
      expect(box.bottom, closeTo(0, 1e-9));
      expect(box.top, closeTo(90, 1e-9));
      expect(box.left, closeTo(100, 1e-9));
      expect(box.right, closeTo(112, 1e-9));
    });
  });
}
