// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:typed_data';

import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_pdf/features/reader/search_results_list.dart';
import 'package:doxa_pdf/l10n/gen/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

PageText pageText(int pageIndex, String text) => PageText(
  pageIndex: pageIndex,
  text: text,
  charIndexOfUnit: Int32List.fromList([
    for (var i = 0; i < text.length; i++) i,
  ]),
  charBoxes: Float64List(text.length * 4),
);

SearchHit hit(int pageIndex, int charIndex, int charCount) => SearchHit(
  pageIndex: pageIndex,
  charIndex: charIndex,
  charCount: charCount,
  rects: const [],
);

String hitKey(SearchHit h) => 'search-hit-${h.pageIndex}-${h.charIndex}';

String pageLabel(int pageIndex) => '${pageIndex + 1}';

Future<void> pumpList(
  WidgetTester tester, {
  required List<SearchHit> hits,
  required SearchSnippets snippets,
  SearchHit? current,
  bool searching = false,
  ValueChanged<SearchHit>? onSelect,
  ScrollController? scrollController,
}) => tester.pumpWidget(
  MaterialApp(
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('en'),
    home: Scaffold(
      body: SearchResultsList(
        hits: hits,
        current: current,
        searching: searching,
        snippets: snippets,
        pageLabel: pageLabel,
        onSelect: onSelect ?? (_) {},
        scrollController: scrollController,
      ),
    ),
  ),
);

/// The hit rows' keys, top to bottom.
List<String> hitKeys(WidgetTester tester) {
  final finder = find.byWidgetPredicate(
    (w) =>
        w.key is ValueKey<String> &&
        (w.key! as ValueKey<String>).value.startsWith('search-hit-'),
  );
  final found = [
    for (final element in finder.evaluate())
      (
        (element.widget.key! as ValueKey<String>).value,
        tester
            .getTopLeft(
              find.byKey(
                ValueKey((element.widget.key! as ValueKey<String>).value),
              ),
            )
            .dy,
      ),
  ]..sort((a, b) => a.$2.compareTo(b.$2));
  return [for (final entry in found) entry.$1];
}

/// The text span of a hit row's snippet or placeholder.
TextSpan rowSpan(WidgetTester tester, SearchHit h) {
  final text = tester.widget<Text>(
    find.descendant(
      of: find.byKey(ValueKey(hitKey(h))),
      matching: find.byType(Text),
    ),
  );
  return text.textSpan! as TextSpan;
}

List<String> boldTexts(TextSpan span) {
  final out = <String>[];
  void visit(InlineSpan s) {
    if (s is! TextSpan) return;
    if (s.style?.fontWeight == FontWeight.bold && s.text != null) {
      out.add(s.text!);
    }
    for (final child in s.children ?? const <InlineSpan>[]) {
      visit(child);
    }
  }

  visit(span);
  return out;
}

void main() {
  testWidgets('FR-TEXT-003 hits arriving out of order are grouped by page '
      'and shown in reading order', (tester) async {
    final page0 = pageText(0, 'alpha beta gamma');
    final page2 = pageText(2, 'delta epsilon');
    final pages = {0: page0, 2: page2};
    final alpha = hit(0, page0.text.indexOf('alpha'), 5);
    final gamma = hit(0, page0.text.indexOf('gamma'), 5);
    final delta = hit(2, page2.text.indexOf('delta'), 5);
    final epsilon = hit(2, page2.text.indexOf('epsilon'), 7);
    await pumpList(
      tester,
      hits: [epsilon, gamma, delta, alpha],
      snippets: SearchSnippets((page) async => pages[page]!),
    );
    await tester.pumpAndSettle();
    expect(hitKeys(tester), [
      hitKey(alpha),
      hitKey(gamma),
      hitKey(delta),
      hitKey(epsilon),
    ]);
    expect(find.text('Page 1'), findsOneWidget);
    expect(find.text('Page 3'), findsOneWidget);
    expect(find.text('Page 2'), findsNothing);
  });

  testWidgets('FR-TEXT-003 snippets show ellipses only on the clipped side', (
    tester,
  ) async {
    final startPage = pageText(0, 'Start of the page');
    final endPage = pageText(1, 'The very end');
    final long =
        '${List.filled(12, 'prefix').join(' ')} target '
        '${List.filled(12, 'suffix').join(' ')}';
    final middlePage = pageText(2, long);
    final start = hit(0, 0, 5);
    final end = hit(1, endPage.text.indexOf('end'), 3);
    final middle = hit(2, long.indexOf('target'), 6);
    final pages = {0: startPage, 1: endPage, 2: middlePage};
    await pumpList(
      tester,
      hits: [start, end, middle],
      snippets: SearchSnippets((page) async => pages[page]!),
    );
    await tester.pumpAndSettle();
    final startText = rowSpan(tester, start).toPlainText();
    expect(startText, startsWith('Start'));
    expect(startText, isNot(contains('…')));
    expect(boldTexts(rowSpan(tester, start)), ['Start']);

    final endText = rowSpan(tester, end).toPlainText();
    expect(endText, endsWith('end'));
    expect(endText, isNot(contains('…')));
    expect(boldTexts(rowSpan(tester, end)), ['end']);

    final middleText = rowSpan(tester, middle).toPlainText();
    expect(middleText, startsWith('…'));
    expect(middleText, endsWith('…'));
    expect(middleText, contains('target'));
    expect(boldTexts(rowSpan(tester, middle)), ['target']);
  });

  testWidgets('FR-TEXT-003 several hits on one line each get a row with '
      'their own bold match', (tester) async {
    const text = 'alpha beta alpha gamma';
    final first = hit(0, text.indexOf('alpha'), 5);
    final second = hit(0, text.indexOf('alpha', 1), 5);
    await pumpList(
      tester,
      hits: [second, first],
      snippets: SearchSnippets((page) async => pageText(0, text)),
    );
    await tester.pumpAndSettle();
    expect(hitKeys(tester), [hitKey(first), hitKey(second)]);
    final firstText = rowSpan(tester, first).toPlainText();
    final secondText = rowSpan(tester, second).toPlainText();
    expect(firstText, contains('alpha beta alpha gamma'));
    expect(secondText, startsWith('alpha beta alpha'));
    expect(boldTexts(rowSpan(tester, first)), ['alpha']);
    expect(boldTexts(rowSpan(tester, second)), ['alpha']);
    // The match is a separate span from the surrounding text.
    final spans = rowSpan(tester, second).children!.cast<TextSpan>();
    expect(
      spans.where((s) => s.style?.fontWeight == FontWeight.bold).length,
      1,
    );
  });

  testWidgets('FR-TEXT-003 tapping a row selects its hit and the current '
      'row is marked selected', (tester) async {
    const text = 'one two three';
    final first = hit(0, text.indexOf('one'), 3);
    final second = hit(0, text.indexOf('two'), 3);
    SearchHit? selected;
    await pumpList(
      tester,
      hits: [first, second],
      current: second,
      snippets: SearchSnippets((page) async => pageText(0, text)),
      onSelect: (h) => selected = h,
    );
    await tester.pumpAndSettle();
    final theme = Theme.of(
      tester.element(find.byKey(ValueKey(hitKey(second)))),
    );
    final firstTile = tester.widget<ListTile>(
      find.descendant(
        of: find.byKey(ValueKey(hitKey(first))),
        matching: find.byType(ListTile),
      ),
    );
    final secondTile = tester.widget<ListTile>(
      find.descendant(
        of: find.byKey(ValueKey(hitKey(second))),
        matching: find.byType(ListTile),
      ),
    );
    expect(firstTile.selected, isFalse);
    expect(secondTile.selected, isTrue);
    expect(secondTile.selectedTileColor, theme.colorScheme.secondaryContainer);
    expect(secondTile.selectedColor, theme.colorScheme.onSecondaryContainer);

    await tester.tap(find.byKey(ValueKey(hitKey(first))));
    await tester.pump();
    expect(selected, same(first));
  });

  testWidgets('FR-TEXT-003 a row is tappable and keeps its height while its '
      'snippet loads', (tester) async {
    final completer = Completer<PageText>();
    final h = hit(0, 0, 5);
    SearchHit? selected;
    await pumpList(
      tester,
      hits: [h],
      snippets: SearchSnippets((page) => completer.future),
      onSelect: (hit) => selected = hit,
    );
    await tester.pump();
    final row = find.byKey(ValueKey(hitKey(h)));
    expect(find.descendant(of: row, matching: find.text('…')), findsOneWidget);
    final loadingHeight = tester.getSize(row).height;
    await tester.tap(row);
    await tester.pump();
    expect(selected, same(h));

    completer.complete(pageText(0, 'Start here'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: row, matching: find.text('…')), findsNothing);
    expect(rowSpan(tester, h).toPlainText(), startsWith('Start'));
    expect(tester.getSize(row).height, loadingHeight);
  });

  test('FR-TEXT-003 SearchSnippets asks loadPage once per page, also for '
      'concurrent calls, and retries after a failed load', () async {
    final page0 = pageText(0, 'one two three');
    final page1 = pageText(1, 'four five six');
    final loads = <int, int>{};
    final completions = <int, Completer<PageText>>{};
    final snippets = SearchSnippets((page) {
      loads[page] = (loads[page] ?? 0) + 1;
      return (completions[page] ??= Completer<PageText>()).future;
    });
    final one = hit(0, 0, 3);
    final two = hit(0, 4, 3);
    final four = hit(1, 0, 4);
    final futures = [
      snippets.of(one),
      snippets.of(two),
      snippets.of(four),
      snippets.of(one),
    ];
    expect(loads, {0: 1, 1: 1});
    completions[0]!.complete(page0);
    completions[1]!.complete(page1);
    final results = await Future.wait(futures);
    expect(results.map((s) => s?.match), ['one', 'two', 'four', 'one']);
    expect(loads, {0: 1, 1: 1});

    expect((await snippets.of(hit(0, 8, 5)))?.match, 'three');
    expect(loads, {0: 1, 1: 1}, reason: 'cached after completion');

    snippets.clear();
    completions[0] = Completer<PageText>()..complete(page0);
    expect((await snippets.of(one))?.match, 'one');
    expect(loads, {0: 2, 1: 1});

    var calls = 0;
    final failing = SearchSnippets((page) {
      calls++;
      if (calls <= 2) throw StateError('offline');
      return Future.value(page0);
    });
    expect(await failing.of(one), isNull);
    expect(calls, 1);
    expect(await failing.of(one), isNull);
    expect(calls, 2);
    expect((await failing.of(one))?.match, 'one');
    expect(calls, 3);
  });

  testWidgets('FR-TEXT-003 the header shows the count and searching, and an '
      'empty finished search shows No results', (tester) async {
    final snippets = SearchSnippets((page) async => pageText(page, ''));
    await pumpList(tester, hits: const [], searching: true, snippets: snippets);
    await tester.pump();
    expect(find.text('0 results'), findsOneWidget);
    expect(find.text('Searching…'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('No results'), findsNothing);

    await pumpList(
      tester,
      hits: const [],
      searching: false,
      snippets: snippets,
    );
    await tester.pump();
    expect(find.text('Searching…'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('No results'), findsOneWidget);
  });
}
