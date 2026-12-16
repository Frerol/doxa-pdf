// SPDX-License-Identifier: GPL-3.0-or-later

import '../api/types.dart';

/// A short piece of page text around a search hit, for the results list
/// (FR-TEXT-003).
///
/// [before] and [after] keep the space next to the match, so
/// `before + match + after` reads as one piece of text.
final class SearchSnippet {
  const SearchSnippet({
    required this.before,
    required this.match,
    required this.after,
    required this.clippedStart,
    required this.clippedEnd,
  });

  /// Up to `context` UTF-16 units before the match, ending at a whole word.
  final String before;

  /// The matched text, with its whitespace runs collapsed to one space.
  final String match;

  /// Up to `context` UTF-16 units after the match, starting at a whole word.
  final String after;

  /// True when [before] leaves page text out on its left; the UI shows "…".
  final bool clippedStart;

  /// True when [after] leaves page text out on its right; the UI shows "…".
  final bool clippedEnd;

  @override
  bool operator ==(Object other) =>
      other is SearchSnippet &&
      before == other.before &&
      match == other.match &&
      after == other.after &&
      clippedStart == other.clippedStart &&
      clippedEnd == other.clippedEnd;

  @override
  int get hashCode =>
      Object.hash(before, match, after, clippedStart, clippedEnd);

  @override
  String toString() =>
      'SearchSnippet(${clippedStart ? '…' : ''}$before[$match]$after'
      '${clippedEnd ? '…' : ''})';
}

/// Builds the snippet shown for [hit] in the text layer of [text]
/// (FR-TEXT-003).
///
/// The match is every UTF-16 unit of [text] whose PDFium char index falls in
/// `[hit.charIndex, hit.charIndex + hit.charCount)`, taken from the first such
/// unit to the last. Up to [context] units on each side become [before] and
/// [after]; they are cut at a whole word, and a word longer than [context] is
/// cut instead of left out. Line breaks and whitespace runs become one space.
///
/// A stale [hit] whose range matches no unit gives an empty snippet.
SearchSnippet searchSnippet(PageText text, SearchHit hit, {int context = 40}) {
  final raw = text.text;
  final rangeEnd = hit.charIndex + hit.charCount;
  var matchStart = -1;
  var matchEnd = -1;
  for (var unit = 0; unit < raw.length; unit++) {
    final index = text.charIndexOfUnit[unit];
    if (index >= hit.charIndex && index < rangeEnd) {
      if (matchStart < 0) matchStart = unit;
      matchEnd = unit + 1;
    }
  }
  if (matchStart < 0) {
    return const SearchSnippet(
      before: '',
      match: '',
      after: '',
      clippedStart: false,
      clippedEnd: false,
    );
  }

  final start = _beforeStart(raw, matchStart, context);
  final end = _afterEnd(raw, matchEnd, context);
  return SearchSnippet(
    before: _normalizeWhitespace(raw.substring(start, matchStart)).trimLeft(),
    match: _normalizeWhitespace(raw.substring(matchStart, matchEnd)),
    after: _normalizeWhitespace(raw.substring(matchEnd, end)).trimRight(),
    clippedStart: start > 0,
    clippedEnd: end < raw.length,
  );
}

/// Search hits grouped by page, in page order and, within a page, in reading
/// order (FR-TEXT-003).
final class SearchPageGroup {
  const SearchPageGroup({required this.pageIndex, required this.hits});

  final int pageIndex;

  /// The page's hits, ordered by [SearchHit.charIndex].
  final List<SearchHit> hits;
}

/// Groups [hits] by page for the results list (FR-TEXT-003).
///
/// Groups come in page order and hits within a page by char index, whatever
/// order the hits arrive in. Pages without hits have no group. The page label
/// is the app's job.
List<SearchPageGroup> groupSearchHits(Iterable<SearchHit> hits) {
  final byPage = <int, List<SearchHit>>{};
  for (final hit in hits) {
    (byPage[hit.pageIndex] ??= []).add(hit);
  }
  final pages = byPage.keys.toList()..sort();
  return [
    for (final page in pages)
      SearchPageGroup(
        pageIndex: page,
        hits: List.unmodifiable(
          byPage[page]!..sort((a, b) => a.charIndex.compareTo(b.charIndex)),
        ),
      ),
  ];
}

/// Where the before text starts, after cutting [context] units and dropping
/// a partial word at the outer edge.
int _beforeStart(String text, int matchStart, int context) {
  if (context <= 0 || matchStart == 0) return matchStart;
  var start = matchStart - context;
  if (start < 0) start = 0;
  if (start > 0 && _isLowSurrogate(text.codeUnitAt(start))) {
    // Do not split a surrogate pair: drop the whole pair.
    start++;
  }
  if (start == 0 || start == matchStart) return start;
  // A whitespace on either side of the boundary means no word was cut.
  if (_isSpace(text.codeUnitAt(start - 1)) ||
      _isSpace(text.codeUnitAt(start))) {
    return start;
  }

  // The window begins inside a word. Keep the cut only when that word is
  // longer than the context; otherwise drop the partial word.
  final wordBegin = _wordBegin(text, start);
  final wordEnd = _wordEnd(text, start);
  if (wordEnd - wordBegin > context) return start;
  final remaining = _skipSpaces(text, wordEnd, matchStart);
  return remaining < matchStart ? remaining : matchStart;
}

/// Where the after text ends, after cutting [context] units and dropping a
/// partial word at the outer edge.
int _afterEnd(String text, int matchEnd, int context) {
  final length = text.length;
  if (context <= 0 || matchEnd >= length) return matchEnd;
  var end = matchEnd + context;
  if (end > length) end = length;
  if (end < length && _isLowSurrogate(text.codeUnitAt(end))) {
    // Do not split a surrogate pair: drop the whole pair.
    end--;
  }
  if (end == length || end == matchEnd) return end;
  // A whitespace on either side of the boundary means no word was cut.
  if (_isSpace(text.codeUnitAt(end - 1)) || _isSpace(text.codeUnitAt(end))) {
    return end;
  }

  // The window ends inside a word. Keep the cut only when that word is
  // longer than the context; otherwise drop the partial word.
  final wordBegin = _wordBegin(text, end);
  final wordEnd = _wordEnd(text, end);
  if (wordEnd - wordBegin > context) return end;
  return wordBegin >= matchEnd ? wordBegin : matchEnd;
}

/// Start of the word that holds the unit at [index].
int _wordBegin(String text, int index) {
  var start = index;
  while (start > 0 && !_isSpace(text.codeUnitAt(start - 1))) {
    start--;
  }
  return start;
}

/// End (exclusive) of the word that holds the unit at [index].
int _wordEnd(String text, int index) {
  var end = index;
  while (end < text.length && !_isSpace(text.codeUnitAt(end))) {
    end++;
  }
  return end;
}

bool _isLowSurrogate(int unit) => (unit & 0xFC00) == 0xDC00;

int _skipSpaces(String text, int from, int end) {
  var i = from;
  while (i < end && _isSpace(text.codeUnitAt(i))) {
    i++;
  }
  return i;
}

/// Collapses every whitespace run into one space. Decoding runes keeps
/// surrogate pairs intact.
String _normalizeWhitespace(String source) {
  final out = StringBuffer();
  var inSpace = false;
  for (final rune in source.runes) {
    if (_isSpace(rune)) {
      if (!inSpace) {
        out.writeCharCode(0x20);
        inSpace = true;
      }
    } else {
      out.writeCharCode(rune);
      inSpace = false;
    }
  }
  return out.toString();
}

/// Whitespace as PDFium and `foldText` see it: ASCII spaces and controls,
/// no-break space, the Unicode spaces, and the line/paragraph separators.
bool _isSpace(int rune) =>
    rune == 0x20 ||
    (rune >= 0x09 && rune <= 0x0D) ||
    rune == 0xA0 ||
    rune == 0x2028 ||
    rune == 0x2029 ||
    rune == 0x3000 ||
    (rune >= 0x2000 && rune <= 0x200A);
