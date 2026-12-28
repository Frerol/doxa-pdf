// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:doxa_engine/doxa_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import 'search_session.dart';

/// Loads and caches the snippet of each hit; one page text request per page.
final class SearchSnippets {
  SearchSnippets(this.loadPage);

  final Future<PageText> Function(int pageIndex) loadPage;

  final _pages = <int, Future<PageText>>{};

  /// The snippet of [hit], built with `searchSnippet` from the page's text.
  ///
  /// The page text is requested once per page and cached (also while the
  /// first request is still running). A failed load gives null and is not
  /// cached, so a later call retries.
  Future<SearchSnippet?> of(SearchHit hit) async {
    final page = hit.pageIndex;
    final future = _pages[page] ??= Future.sync(() => loadPage(page));
    try {
      final text = await future;
      return identical(_pages[page], future) ? searchSnippet(text, hit) : null;
    } on Object catch (_) {
      // Drop the failed request; keep a newer one started after clear().
      if (identical(_pages[page], future)) {
        _pages.removeWhere((p, _) => p == page);
      }
      return null;
    }
  }

  void textChanged(Set<int> pages) =>
      _pages.removeWhere((page, _) => pages.contains(page));

  /// Forgets every cached page (a new search or a changed document).
  void clear() => _pages.clear();
}

/// The results list of a [SearchSession], as the side panel's Search tab
/// and the phone's sheet show it (FR-TEXT-003). A tap makes the hit the
/// current one and shows it; the list opens where it was left.
class SearchSessionResults extends StatefulWidget {
  const SearchSessionResults({
    super.key,
    required this.session,
    required this.pageLabel,
    this.onSelected,
  });

  final SearchSession session;
  final String Function(int pageIndex) pageLabel;

  /// After a tap has made its hit current (the phone's sheet closes).
  final VoidCallback? onSelected;

  @override
  State<SearchSessionResults> createState() => _SearchSessionResultsState();
}

class _SearchSessionResultsState extends State<SearchSessionResults> {
  late final _scroll = ScrollController(
    initialScrollOffset: widget.session.resultsOffset,
  )..addListener(_keepOffset);

  void _keepOffset() => widget.session.resultsOffset = _scroll.offset;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    return ValueListenableBuilder(
      valueListenable: session.status,
      builder: (context, status, _) => SearchResultsList(
        hits: session.hits,
        current: session.currentHit,
        searching: status.searching,
        snippets: session.snippets,
        pageLabel: widget.pageLabel,
        scrollController: _scroll,
        onSelect: (hit) {
          session.select(hit);
          widget.onSelected?.call();
        },
      ),
    );
  }
}

/// The search results list of the side panel (FR-TEXT-003): hits grouped by
/// page, each with a snippet around the match.
class SearchResultsList extends StatefulWidget {
  const SearchResultsList({
    super.key,
    required this.hits,
    required this.current,
    required this.searching,
    required this.snippets,
    required this.pageLabel,
    required this.onSelect,
    this.scrollController,
  });

  /// Hits in arrival order (any order).
  final List<SearchHit> hits;

  /// The current hit, or null.
  final SearchHit? current;

  /// Pages are still being searched.
  final bool searching;

  final SearchSnippets snippets;

  /// Label of a page, as the reader shows it.
  final String Function(int pageIndex) pageLabel;

  /// Called with the hit of a tapped row.
  final ValueChanged<SearchHit> onSelect;

  /// Kept by the owner to remember the scroll position.
  final ScrollController? scrollController;

  @override
  State<SearchResultsList> createState() => _SearchResultsListState();
}

class _SearchResultsListState extends State<SearchResultsList> {
  // Hits arrive every frame while a search runs: group them again only
  // when they changed, not on every build.
  List<SearchHit>? _groupedHits;
  int _groupedCount = -1;
  List<SearchPageGroup> _groups = const [];

  List<SearchPageGroup> get _grouped {
    final hits = widget.hits;
    if (!identical(hits, _groupedHits) || hits.length != _groupedCount) {
      _groupedHits = hits;
      _groupedCount = hits.length;
      _groups = groupSearchHits(hits);
    }
    return _groups;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final groups = _grouped;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(l10n),
        const Divider(height: 1),
        Expanded(
          child: groups.isEmpty
              ? widget.searching
                    ? const SizedBox.shrink()
                    : Center(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(
                            l10n.searchNoResults,
                            textAlign: TextAlign.center,
                          ),
                        ),
                      )
              : _list(l10n, groups),
        ),
      ],
    );
  }

  Widget _header(AppLocalizations l10n) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 16, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              l10n.searchResults(widget.hits.length),
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
          ),
          if (widget.searching) ...[
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 8),
            Text(
              l10n.searchSearching,
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _list(AppLocalizations l10n, List<SearchPageGroup> groups) {
    // Headers and rows in one lazy list: thousands of hits stay smooth, as
    // only the rows on screen are built.
    final entries = <Object>[
      for (final group in groups) ...[group.pageIndex, ...group.hits],
    ];
    return ListView.builder(
      key: const ValueKey('search-results-list'),
      controller: widget.scrollController,
      itemCount: entries.length,
      itemBuilder: (context, index) => switch (entries[index]) {
        final int page => _pageHeader(l10n, page),
        final SearchHit hit => _HitRow(
          key: ValueKey('search-hit-${hit.pageIndex}-${hit.charIndex}'),
          hit: hit,
          selected: _isCurrent(hit),
          snippets: widget.snippets,
          onSelect: widget.onSelect,
        ),
        _ => const SizedBox.shrink(),
      },
    );
  }

  bool _isCurrent(SearchHit hit) {
    final current = widget.current;
    return current != null &&
        current.pageIndex == hit.pageIndex &&
        current.charIndex == hit.charIndex &&
        current.charCount == hit.charCount;
  }

  Widget _pageHeader(AppLocalizations l10n, int page) => Padding(
    key: ValueKey('search-page-$page'),
    padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 16, 4),
    child: Text(
      l10n.searchResultsPage(widget.pageLabel(page)),
      style: Theme.of(context).textTheme.labelLarge
          ?.copyWith(color: Theme.of(context).colorScheme.primary),
    ),
  );
}

/// One hit row: loads its snippet once built and shows a fixed-height
/// placeholder until it arrives.
class _HitRow extends StatefulWidget {
  const _HitRow({
    super.key,
    required this.hit,
    required this.selected,
    required this.snippets,
    required this.onSelect,
  });

  final SearchHit hit;
  final bool selected;
  final SearchSnippets snippets;
  final ValueChanged<SearchHit> onSelect;

  @override
  State<_HitRow> createState() => _HitRowState();
}

class _HitRowState extends State<_HitRow> {
  SearchSnippet? _snippet;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(_HitRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.snippets, widget.snippets) ||
        oldWidget.hit.pageIndex != widget.hit.pageIndex ||
        oldWidget.hit.charIndex != widget.hit.charIndex ||
        oldWidget.hit.charCount != widget.hit.charCount) {
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final request = ++_request;
    _snippet = null;
    final snippet = await widget.snippets.of(widget.hit);
    if (!mounted || request != _request) return;
    setState(() => _snippet = snippet);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final base = theme.textTheme.bodyMedium ?? const TextStyle();
    final fontSize = base.fontSize ?? 14;
    final height = base.height ?? 1.4;
    final lineHeight =
        (MediaQuery.textScalerOf(context).scale(fontSize) * height)
            .ceilToDouble();
    final style = TextStyle(
      fontSize: fontSize,
      fontWeight: base.fontWeight,
      height: height,
    );
    final snippet = _snippet;
    final Widget title;
    if (snippet == null) {
      title = SizedBox(
        height: lineHeight * 2,
        child: Align(
          alignment: AlignmentDirectional.topStart,
          child: Text('…', maxLines: 1, style: style),
        ),
      );
    } else {
      title = SizedBox(
        height: lineHeight * 2,
        child: Align(
          alignment: AlignmentDirectional.topStart,
          child: Text.rich(
            TextSpan(
              children: [
                if (snippet.clippedStart) const TextSpan(text: '…'),
                TextSpan(text: snippet.before),
                TextSpan(
                  text: snippet.match,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                TextSpan(text: snippet.after),
                if (snippet.clippedEnd) const TextSpan(text: '…'),
              ],
            ),
            style: style,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      );
    }
    final hit = widget.hit;
    return ListTile(
      selected: widget.selected,
      selectedTileColor: theme.colorScheme.secondaryContainer,
      selectedColor: theme.colorScheme.onSecondaryContainer,
      title: title,
      onTap: () => widget.onSelect(hit),
    );
  }
}
