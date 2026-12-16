// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_core/doxa_core.dart' show Annotation, AnnotationCommand;
import 'package:doxa_engine/doxa_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../src/doxa_theme.dart';
import '../../src/icons/tabler_icons.g.dart';
import '../annotate/annotation_tools.dart' show StudyColourLabels;
import '../library/library_database.dart';
import 'annotation_review_panel.dart';
import 'reader_bookmarks.dart';
import 'reader_controller.dart';
import 'search_results_list.dart';
import 'search_session.dart';

/// Search results, bookmarks, contents and annotations in the docked panel
/// or on a full-screen phone route (FR-TEXT-003, FR-BOOK-001, FR-VIEW-007,
/// FR-ANNO-003, UX §7).
class ReaderSidePanel extends StatefulWidget {
  const ReaderSidePanel({
    super.key,
    required this.controller,
    required this.onFollow,
    this.bookmarks,
    this.onShowAnnotation,
    this.applyAnnotations,
    this.exportAnnotations,
    this.colourLabels,
    this.search,
    this.onSearchResult,
    this.searchTabRequest = 0,
    this.onClose,
  });

  final ReaderController controller;
  final ValueChanged<LinkTarget> onFollow;
  final ReaderBookmarks? bookmarks;

  /// Shows an annotation tapped in the Annotations tab, which shows only
  /// with it.
  final ValueChanged<Annotation>? onShowAnnotation;

  /// Records the Annotations tab's edits of its selection; null when the
  /// document takes none.
  final Future<void> Function(AnnotationCommand)? applyAnnotations;

  /// Exports the review panel's selection (FR-ANNO-005).
  final ValueChanged<List<Annotation>>? exportAnnotations;

  /// The names of study colours, for the Annotations tab's filters and
  /// rows (FR-MARK-011).
  final StudyColourLabels? colourLabels;

  /// The open search, whose results the Search tab lists; the tab shows
  /// only while search is open, and opens when it appears.
  final SearchSession? search;

  /// After a tap in the Search tab has shown its hit.
  final VoidCallback? onSearchResult;

  /// A change opens the Search tab (the search bar's results button).
  final int searchTabRequest;

  /// On phones the panel shows a back button that closes the route.
  final VoidCallback? onClose;

  @override
  State<ReaderSidePanel> createState() => _ReaderSidePanelState();
}

enum _BookmarkAction { rename, delete }

/// The panel's tabs, in their order (UX §7).
enum _PanelTab { search, bookmarks, contents, annotations }

class _ReaderSidePanelState extends State<ReaderSidePanel> {
  late final Future<List<OutlineNode>> _outline = widget.controller.engine
      .outline(widget.controller.document);
  final _expanded = <OutlineNode>{};
  late _PanelTab _tab = widget.search != null
      ? _PanelTab.search
      : _PanelTab.contents;
  bool _searching = false;
  String _query = '';

  @override
  void didUpdateWidget(ReaderSidePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.search != null &&
        (oldWidget.search == null ||
            widget.searchTabRequest != oldWidget.searchTabRequest)) {
      _tab = _PanelTab.search;
    }
  }

  Iterable<OutlineNode> _descendants(List<OutlineNode> nodes) sync* {
    for (final node in nodes) {
      yield node;
      yield* _descendants(node.children);
    }
  }

  Iterable<({OutlineNode node, int depth})> _visible(
    List<OutlineNode> nodes,
    int depth,
  ) sync* {
    for (final node in nodes) {
      yield (node: node, depth: depth);
      if (_expanded.contains(node)) {
        yield* _visible(node.children, depth + 1);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final bookmarks = widget.bookmarks;
    final onShowAnnotation = widget.onShowAnnotation;
    final search = widget.search;
    final tabs = [
      if (search != null) _PanelTab.search,
      if (bookmarks != null) _PanelTab.bookmarks,
      _PanelTab.contents,
      if (onShowAnnotation != null) _PanelTab.annotations,
    ];
    final tab = tabs.contains(_tab) ? _tab : _PanelTab.contents;
    final close = widget.onClose;
    String title(_PanelTab tab) => switch (tab) {
      _PanelTab.search => l10n.searchTooltip,
      _PanelTab.bookmarks => l10n.bookmarksTab,
      _PanelTab.contents => l10n.outlineTab,
      _PanelTab.annotations => l10n.annotationsTab,
    };
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            leading: close == null ? const BackButton() : null,
            title: Text(
              title(tab),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: close == null
                ? null
                : IconButton(
                    icon: const Icon(TablerIcons.x),
                    tooltip: MaterialLocalizations.of(context)
                        .closeButtonTooltip,
                    onPressed: close,
                  ),
          ),
          if (tabs.length > 1)
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (final each in tabs)
                  IconButton(
                    icon: Icon(switch (each) {
                      _PanelTab.search => TablerIcons.search,
                      _PanelTab.bookmarks => TablerIcons.bookmark,
                      _PanelTab.contents => TablerIcons.listDetails,
                      _PanelTab.annotations => TablerIcons.highlight,
                    }),
                    tooltip: title(each),
                    style: iconToggleStyle(context),
                    isSelected: each == tab,
                    onPressed: () => setState(() => _tab = each),
                  ),
              ],
            ),
          Expanded(
            child: switch (tab) {
              _PanelTab.search => SearchSessionResults(
                session: search!,
                pageLabel: widget.controller.pageLabel,
                onSelected: widget.onSearchResult,
              ),
              _PanelTab.bookmarks => _bookmarkList(l10n, bookmarks!),
              _PanelTab.contents => _contents(l10n),
              _PanelTab.annotations => switch (widget.colourLabels) {
                final labels? => ValueListenableBuilder(
                  valueListenable: labels,
                  builder: (context, names, _) =>
                      _review(onShowAnnotation!, names),
                ),
                null => _review(onShowAnnotation!, const {}),
              },
            },
          ),
        ],
      ),
    );
  }

  Widget _review(ValueChanged<Annotation> onShow, Map<int, String> labels) =>
      AnnotationReviewPanel(
        controller: widget.controller,
        onShow: onShow,
        apply: widget.applyAnnotations,
        onExport: widget.exportAnnotations,
        colourLabels: labels,
      );

  Widget _bookmarkList(AppLocalizations l10n, ReaderBookmarks bookmarks) =>
      StreamBuilder<List<BookmarkRow>>(
        stream: bookmarks.changes,
        builder: (context, snapshot) {
          final rows = snapshot.data;
          if (snapshot.hasError) return _panelMessage(l10n.bookmarksLoadFailed);
          if (rows == null) {
            return const Center(child: CircularProgressIndicator());
          }
          if (rows.isEmpty) return _panelMessage(l10n.bookmarksEmpty);
          return ListView.builder(
            itemCount: rows.length,
            itemBuilder: (context, index) {
              final row = rows[index];
              final page = row.pageIndex;
              final label = l10n.bookmarkPageLabel(
                widget.controller.pageLabel(page),
              );
              return ListTile(
                title: Text(
                  row.name ?? label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: row.name == null
                    ? null
                    : Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
                onTap: page >= widget.controller.info.pageCount
                    ? null
                    : () => widget.onFollow(GoToTarget(PdfDestination(page))),
                trailing: PopupMenuButton<_BookmarkAction>(
                  icon: const Icon(TablerIcons.dotsVertical),
                  tooltip: l10n.bookmarkActions,
                  onSelected: (action) => switch (action) {
                    _BookmarkAction.rename => bookmarks.editName(
                      context,
                      page,
                      row,
                    ),
                    _BookmarkAction.delete => bookmarks.remove(context, page),
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: _BookmarkAction.rename,
                      child: Text(l10n.bookmarkRename),
                    ),
                    PopupMenuItem(
                      value: _BookmarkAction.delete,
                      child: Text(l10n.bookmarkDelete),
                    ),
                  ],
                ),
              );
            },
          );
        },
      );

  Widget _panelMessage(String message) => Center(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Text(message, textAlign: TextAlign.center),
    ),
  );

  Widget _contents(AppLocalizations l10n) => FutureBuilder(
    future: _outline,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
      final nodes = snapshot.data ?? const <OutlineNode>[];
      if (nodes.isEmpty) {
        return _panelMessage(l10n.outlineEmpty);
      }
      final all = _descendants(nodes).toList();
      final branches = all.where((node) => node.children.isNotEmpty);
      final allExpanded = branches.every(_expanded.contains);
      final rows = _query.isEmpty
          ? _visible(nodes, 0).toList()
          : [
              for (final node in all)
                if (node.title.toLowerCase().contains(_query))
                  (node: node, depth: 0),
            ];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              IconButton(
                icon: Icon(
                  _searching ? TablerIcons.searchOff : TablerIcons.search,
                ),
                tooltip: _searching
                    ? MaterialLocalizations.of(context).closeButtonTooltip
                    : l10n.outlineSearch,
                isSelected: _searching,
                onPressed: () => setState(() {
                  _searching = !_searching;
                  _query = '';
                }),
              ),
              if (branches.isNotEmpty)
                IconButton(
                  icon: Icon(
                    allExpanded ? TablerIcons.fold : TablerIcons.selector,
                  ),
                  tooltip: allExpanded
                      ? l10n.outlineCollapseAll
                      : l10n.outlineExpandAll,
                  onPressed: _query.isNotEmpty
                      ? null
                      : () => setState(() {
                          if (allExpanded) {
                            _expanded.clear();
                          } else {
                            _expanded.addAll(branches);
                          }
                        }),
                ),
            ],
          ),
          if (_searching)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: TextField(
                autofocus: true,
                decoration: InputDecoration(hintText: l10n.outlineSearch),
                onChanged: (text) =>
                    setState(() => _query = text.trim().toLowerCase()),
              ),
            ),
          const Divider(height: 1),
          Expanded(
            child: rows.isEmpty
                ? Center(
                    child: Text(
                      l10n.outlineNoMatches,
                      textAlign: TextAlign.center,
                    ),
                  )
                : ListView.builder(
                    itemCount: rows.length,
                    itemBuilder: (context, index) {
                      final row = rows[index];
                      return _entry(row.node, row.depth);
                    },
                  ),
          ),
        ],
      );
    },
  );

  Widget _entry(OutlineNode node, int depth) {
    final target = node.target;
    final page = switch (target) {
      GoToTarget(:final destination) => widget.controller.pageLabel(
        destination.pageIndex,
      ),
      _ => null,
    };
    final expanded = _expanded.contains(node);
    final l10n = AppLocalizations.of(context);
    return LayoutBuilder(
      builder: (context, constraints) => Padding(
        padding: EdgeInsetsDirectional.only(
          start: (depth * 16.0).clamp(0.0, constraints.maxWidth / 4),
        ),
        child: Row(
          children: [
            if (node.children.isNotEmpty && _query.isEmpty)
              IconButton(
                icon: Icon(
                  expanded ? TablerIcons.chevronUp : TablerIcons.chevronDown,
                ),
                tooltip: expanded
                    ? l10n.outlineCollapseEntry
                    : l10n.outlineExpandEntry,
                onPressed: () => setState(() {
                  if (expanded) {
                    _expanded.remove(node);
                  } else {
                    _expanded.add(node);
                  }
                }),
              ),
            Expanded(
              child: ListTile(
                contentPadding: const EdgeInsetsDirectional.only(
                  start: 8,
                  end: 12,
                ),
                title: Text(
                  node.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: page == null
                    ? null
                    : ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: constraints.maxWidth / 4,
                        ),
                        child: Text(
                          page,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                enabled: target != null,
                onTap: target == null ? null : () => widget.onFollow(target),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
