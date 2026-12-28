// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import 'reader_controller.dart';
import 'search_results_list.dart';

/// What the search bar shows.
final class SearchStatus {
  const SearchStatus({
    this.count = 0,
    this.current = -1,
    this.searching = false,
    this.active = false,
  });

  final int count;

  /// Index of the current hit, or -1 when there is none yet.
  final int current;

  /// Pages are still being searched.
  final bool searching;

  /// A non-empty query has been started.
  final bool active;
}

/// One full-text search over the document (FR-TEXT-001, FR-TEXT-002):
/// hits stream in page by page, all hits on screen are highlighted, and
/// [next] and [previous] move between them.
///
/// The first current hit is the first one on or after the page the search
/// started from, so a search never jumps back to page 1 by itself.
final class SearchSession {
  SearchSession(this.reader);

  final ReaderController reader;
  final status = ValueNotifier(const SearchStatus());

  /// The snippets of the results list (FR-TEXT-003), kept while search is
  /// open: page text does not depend on the query.
  SearchSnippets get snippets => _snippets;
  late SearchSnippets _snippets = _newSnippets();

  SearchSnippets _newSnippets() =>
      SearchSnippets((page) => reader.engine.pageText(reader.document, page));

  /// Where the results list was scrolled, so it opens there again; a new
  /// search starts it at the top.
  double resultsOffset = 0;

  final _refreshes = <int, Object>{};
  final _hits = <SearchHit>[];
  final _byPage = <int, List<PdfRect>>{};
  SearchQuery? _query;
  StreamSubscription<SearchHit>? _subscription;
  int _startPage = 0;
  int _current = -1;
  bool _searching = false;
  bool _active = false;
  Timer? _debounce;
  Timer? _publishTimer;

  List<SearchHit> _published = const [];

  /// The hits as last published with [status]: the same list until the
  /// next publish, so the results list regroups only when they change.
  List<SearchHit> get hits => _published;
  SearchHit? get currentHit =>
      _current >= 0 && _current < _hits.length ? _hits[_current] : null;

  /// Starts [query] after a short pause, so typing does not start one
  /// search per key.
  /// Whether [query] differs from the running search, or a new one is
  /// about to start.
  bool isStale(SearchQuery query) =>
      (_debounce?.isActive ?? false) ||
      _query == null ||
      _query!.text != query.text ||
      _query!.matchCase != query.matchCase ||
      _query!.wholeWord != query.wholeWord ||
      _query!.ignoreDiacritics != query.ignoreDiacritics;

  void update(
    SearchQuery query, {
    Duration delay = const Duration(milliseconds: 300),
  }) {
    _debounce?.cancel();
    _debounce = Timer(delay, () => start(query));
  }

  /// Cancels any running search and starts [query] now.
  void start(SearchQuery query) {
    _debounce?.cancel();
    _cancel();
    _refreshes.clear();
    _hits.clear();
    _byPage.clear();
    _query = query;
    _current = -1;
    _active = query.text.trim().isNotEmpty;
    _searching = _active;
    _startPage = reader.currentPage;
    resultsOffset = 0;
    _publish();
    if (!_active) return;
    _subscription = reader.engine
        .search(reader.document, query)
        .listen(_onHit, onError: (Object _) => _finish(), onDone: _finish);
  }

  void _onHit(SearchHit hit) {
    if (_refreshes.containsKey(hit.pageIndex)) return;
    final index = _hits.isEmpty || _hits.last.pageIndex <= hit.pageIndex
        ? -1
        : _hits.indexWhere((other) => other.pageIndex > hit.pageIndex);
    _hits.insert(index < 0 ? _hits.length : index, hit);
    if (index >= 0 && index <= _current) _current++;
    (_byPage[hit.pageIndex] ??= []).addAll(hit.rects);
    if (_current < 0 && hit.pageIndex >= _startPage) {
      _current = _hits.indexOf(hit);
      _showCurrent();
    }
    // Hits arrive in bursts: publish at most once per frame.
    _publishTimer ??= Timer(const Duration(milliseconds: 16), _publish);
  }

  void _finish() {
    _searching = false;
    _subscription = null;
    // Nothing after the start page: wrap around to the first hit.
    if (_current < 0 && _hits.isNotEmpty) {
      _current = 0;
      _showCurrent();
    }
    _publish();
  }

  /// Makes [hit] the current hit and shows it, as a tap in the results
  /// list does.
  void select(SearchHit hit) {
    final index = _hits.indexOf(hit);
    if (index < 0) return;
    _current = index;
    _showCurrent();
    _publish();
  }

  void next() => _move(1);
  void previous() => _move(-1);

  void _move(int step) {
    if (_hits.isEmpty) return;
    if (_current < 0) {
      // Nothing found after the start page yet: going back means the last
      // hit before it, going forward the first one overall.
      _current = step < 0 ? _hits.length - 1 : 0;
    } else {
      _current = (_current + step) % _hits.length;
    }
    _showCurrent();
    _publish();
  }

  void _showCurrent() {
    final hit = currentHit;
    if (hit == null || hit.rects.isEmpty) return;
    unawaited(reader.reveal(hit.pageIndex, hit.rects.first));
  }

  void _publish() {
    _publishTimer?.cancel();
    _publishTimer = null;
    if (!listEquals(_published, _hits)) {
      _published = List.unmodifiable(_hits);
    }
    reader.setHighlights(HighlightLayer.searchHits, Map.of(_byPage));
    final hit = currentHit;
    reader.setHighlights(
      HighlightLayer.currentHit,
      hit == null ? const {} : {hit.pageIndex: hit.rects},
    );
    status.value = SearchStatus(
      count: _hits.length,
      current: _current,
      searching: _searching,
      active: _active,
    );
  }

  void _cancel() {
    unawaited(_subscription?.cancel());
    _subscription = null;
  }

  /// Refreshes just the changed pages, even if the original search is
  /// still streaming hits from the rest of the document.
  void textChanged(Set<int> pages) {
    _snippets.textChanged(pages);
    final query = _query;
    if (!_active || query == null) return;
    final matcher = TextMatcher(query);
    final current = currentHit;
    _hits.removeWhere((hit) => pages.contains(hit.pageIndex));
    _byPage.removeWhere((page, _) => pages.contains(page));
    _current = current == null ? -1 : _hits.indexOf(current);
    for (final page in pages) {
      final refresh = _refreshes[page] = Object();
      unawaited(_refreshPage(page, refresh, matcher));
    }
    _publish();
  }

  Future<void> _refreshPage(
    int page,
    Object refresh,
    TextMatcher matcher,
  ) async {
    final PageText text;
    try {
      text = await reader.engine.pageText(reader.document, page);
    } on PdfEngineException {
      return;
    }
    if (!identical(_refreshes[page], refresh)) return;
    final current = currentHit;
    for (final hit in matcher.findAll(text)) {
      _hits.add(hit);
      (_byPage[page] ??= []).addAll(hit.rects);
    }
    _hits.sort((a, b) {
      final order = a.pageIndex.compareTo(b.pageIndex);
      return order == 0 ? a.charIndex.compareTo(b.charIndex) : order;
    });
    _current = current == null ? -1 : _hits.indexOf(current);
    if (_current < 0 && _hits.isNotEmpty) {
      _current = _hits.indexWhere((hit) => hit.pageIndex >= _startPage);
      if (_current < 0) _current = 0;
    }
    _publish();
  }

  /// Searches again after pages were inserted or removed: hits and
  /// snippets are kept by page.
  void pagesChanged() {
    _snippets = _newSnippets();
    if (_query case final query? when _active) start(query);
  }

  /// Stops searching and removes the highlights.
  void close() {
    _debounce?.cancel();
    _publishTimer?.cancel();
    _publishTimer = null;
    _cancel();
    _refreshes.clear();
    _hits.clear();
    _byPage.clear();
    _query = null;
    _current = -1;
    _active = false;
    _searching = false;
    resultsOffset = 0;
    snippets.clear();
    _publish();
  }

  void dispose() {
    _refreshes.clear();
    _debounce?.cancel();
    _publishTimer?.cancel();
    _cancel();
    status.dispose();
  }
}
