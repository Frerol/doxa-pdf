// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:typed_data';

import 'package:doxa_engine/doxa_engine.dart';
import 'package:test/test.dart';

/// A [PageText] whose boxes are all zero (unused here). By default one
/// PDFium char per UTF-16 unit; pass [charIndexOfUnit] for PDFium's
/// non-uniform mapping.
PageText pageOf(String text, {List<int>? charIndexOfUnit}) {
  final units = charIndexOfUnit ?? [for (var i = 0; i < text.length; i++) i];
  final chars = units.isEmpty ? 0 : units.reduce((a, b) => a > b ? a : b) + 1;
  return PageText(
    pageIndex: 1,
    text: text,
    charIndexOfUnit: Int32List.fromList(units),
    charBoxes: Float64List(chars * 4),
  );
}

SearchHit hitAt(int charIndex, int charCount) => SearchHit(
  pageIndex: 1,
  charIndex: charIndex,
  charCount: charCount,
  rects: const [],
);

void main() {
  group('searchSnippet (FR-TEXT-003)', () {
    test('keeps whole words on both sides and flags what it clipped', () {
      final page = pageOf(
        'alpha beta gamma delta target epsilon zeta eta theta',
      );
      final snippet = searchSnippet(page, hitAt(23, 6), context: 12);

      expect(snippet.before, 'gamma delta ');
      expect(snippet.match, 'target');
      expect(snippet.after, ' epsilon');
      expect(snippet.clippedStart, isTrue);
      expect(snippet.clippedEnd, isTrue);
      expect(
        '${snippet.before}${snippet.match}${snippet.after}',
        'gamma delta target epsilon',
      );
    });

    test('takes context across a line break and joins it with a space', () {
      final atLineStart = searchSnippet(
        pageOf('first line\nmarked second line'),
        hitAt(11, 6),
      );
      expect(atLineStart.before, 'first line ');
      expect(atLineStart.match, 'marked');
      expect(atLineStart.after, ' second line');
      expect(atLineStart.clippedStart, isFalse);
      expect(atLineStart.clippedEnd, isFalse);

      final atLineEnd = searchSnippet(
        pageOf('Alpha beta\nmarked\nsecond line'),
        hitAt(11, 6),
      );
      expect(atLineEnd.before, 'Alpha beta ');
      expect(atLineEnd.match, 'marked');
      expect(atLineEnd.after, ' second line');
      expect(atLineEnd.clippedStart, isFalse);
      expect(atLineEnd.clippedEnd, isFalse);
    });

    test('leaves the side empty at the start and the end of the page', () {
      final page = pageOf('start middle end');

      final atStart = searchSnippet(page, hitAt(0, 5));
      expect(atStart.before, isEmpty);
      expect(atStart.match, 'start');
      expect(atStart.after, ' middle end');
      expect(atStart.clippedStart, isFalse);
      expect(atStart.clippedEnd, isFalse);

      final atEnd = searchSnippet(page, hitAt(13, 3));
      expect(atEnd.before, 'start middle ');
      expect(atEnd.match, 'end');
      expect(atEnd.after, isEmpty);
      expect(atEnd.clippedStart, isFalse);
      expect(atEnd.clippedEnd, isFalse);
    });

    test('gives each hit on a line its own match and context', () {
      final page = pageOf('find one find two find three');
      final snippets = [
        for (final charIndex in [0, 9, 18])
          searchSnippet(page, hitAt(charIndex, 4)),
      ];

      expect(
        [for (final snippet in snippets) snippet.match],
        ['find', 'find', 'find'],
      );
      expect(snippets[0].before, isEmpty);
      expect(snippets[0].after, ' one find two find three');
      expect(snippets[1].before, 'find one ');
      expect(snippets[2].before, 'find one find two ');
    });

    test('cuts a word longer than the context instead of leaving it out', () {
      final snippet = searchSnippet(
        pageOf('encyclopedia word'),
        hitAt(13, 4),
        context: 5,
      );

      expect(snippet.match, 'word');
      expect(snippet.before, 'edia ');
      expect(snippet.clippedStart, isTrue);
    });

    test('drops a partial word and keeps the whole words that fit', () {
      final before = searchSnippet(
        pageOf('one two three four target five'),
        hitAt(19, 6),
        context: 10,
      );
      expect(before.before, 'four ');
      expect(before.clippedStart, isTrue);

      final after = searchSnippet(
        pageOf('target one two three four'),
        hitAt(0, 6),
        context: 10,
      );
      expect(after.after, ' one two');
      expect(after.clippedEnd, isTrue);
    });

    test('never splits a surrogate pair at the edge of the context', () {
      // The emoji is one PDFium char but takes two UTF-16 units.
      final beforePage = pageOf(
        'x😀word',
        charIndexOfUnit: [0, 1, 1, 2, 3, 4, 5],
      );
      final before = searchSnippet(beforePage, hitAt(2, 4), context: 1);
      expect(before.match, 'word');
      expect(before.before, isEmpty);
      expect(before.clippedStart, isTrue);

      final wholeBefore = searchSnippet(beforePage, hitAt(2, 4), context: 2);
      expect(wholeBefore.before, '😀');
      expect(wholeBefore.clippedStart, isTrue);

      final afterPage = pageOf(
        'word😀x',
        charIndexOfUnit: [0, 1, 2, 3, 4, 4, 5],
      );
      final after = searchSnippet(afterPage, hitAt(0, 4), context: 1);
      expect(after.match, 'word');
      expect(after.after, isEmpty);
      expect(after.clippedEnd, isTrue);

      final wholeAfter = searchSnippet(afterPage, hitAt(0, 4), context: 2);
      expect(wholeAfter.after, '😀');
      expect(wholeAfter.clippedEnd, isTrue);
    });

    test('uses charIndexOfUnit, not the string indices', () {
      // The combining mark belongs to the char before it, so one PDFium
      // char spans two UTF-16 units.
      final page = pageOf(
        'a\u0301bc def',
        charIndexOfUnit: [0, 0, 1, 2, 3, 4, 5, 6],
      );

      expect(searchSnippet(page, hitAt(0, 1)).match, 'a\u0301');
      expect(searchSnippet(page, hitAt(1, 1)).match, 'b');
      expect(searchSnippet(page, hitAt(4, 3)).match, 'def');

      final b = searchSnippet(page, hitAt(1, 1));
      expect(b.before, 'a\u0301');
      expect(b.after, 'c def');
    });

    test('returns an empty snippet for a stale hit', () {
      final snippet = searchSnippet(pageOf('some text'), hitAt(100, 4));

      expect(snippet.match, isEmpty);
      expect(snippet.before, isEmpty);
      expect(snippet.after, isEmpty);
      expect(snippet.clippedStart, isFalse);
      expect(snippet.clippedEnd, isFalse);
    });

    test('collapses whitespace runs in all three parts', () {
      final page = pageOf('a\t\tb\n c  target\t d\n\ne');
      final snippet = searchSnippet(page, hitAt(9, 6));

      expect(snippet.before, 'a b c ');
      expect(snippet.match, 'target');
      expect(snippet.after, ' d e');
    });

    test('collapses a line break inside the match', () {
      final snippet = searchSnippet(pageOf('marked\n the river'), hitAt(0, 11));

      expect(snippet.match, 'marked the');
    });
  });

  group('groupSearchHits (FR-TEXT-003)', () {
    SearchHit hitOn(int pageIndex, int charIndex) => SearchHit(
      pageIndex: pageIndex,
      charIndex: charIndex,
      charCount: 1,
      rects: const [],
    );

    test('orders groups by page and hits by char index', () {
      final groups = groupSearchHits([
        hitOn(2, 50),
        hitOn(0, 30),
        hitOn(2, 10),
        hitOn(0, 5),
        hitOn(2, 20),
      ]);

      expect([for (final group in groups) group.pageIndex], [0, 2]);
      expect([for (final hit in groups[0].hits) hit.charIndex], [5, 30]);
      expect([for (final hit in groups[1].hits) hit.charIndex], [10, 20, 50]);
    });

    test('leaves out pages without hits', () {
      final groups = groupSearchHits([hitOn(4, 1)]);

      expect(groups.single.pageIndex, 4);
      expect(groupSearchHits(const []), isEmpty);
    });
  });
}
