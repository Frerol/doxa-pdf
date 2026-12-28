// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../src/icons/tabler_icons.g.dart';
import 'annotation_session.dart';
import 'outline_tree.dart';
import 'reader_controller.dart';

/// What the Contents tab keeps while another tab shows.
final class OutlineViewState {
  final expanded = <String>{};
  bool searching = false;
  String query = '';
  bool editing = false;
}

/// The Contents tab of the side panel (FR-VIEW-007), with its edit mode
/// (FR-BOOK-003, UX §7).
class OutlineContents extends StatefulWidget {
  const OutlineContents({
    super.key,
    required this.controller,
    required this.view,
    required this.onFollow,
    this.session,
    this.selection,
  });

  final ReaderController controller;
  final OutlineViewState view;
  final ValueChanged<LinkTarget> onFollow;

  /// Records the edits; null when the document takes none.
  final AnnotationSession? session;

  /// The selected text and where it starts, for a new entry.
  final ({String text, OutlineTarget target})? Function()? selection;

  @override
  State<OutlineContents> createState() => _OutlineContentsState();
}

enum _EntryAction { rename, setPage, delete }

class _OutlineContentsState extends State<OutlineContents> {
  List<OutlineItem>? _items;
  Map<String, LinkTarget> _links = const {};
  final _scroll = ScrollController();
  EdgeDraggingAutoScroller? _autoScroll;

  /// The entry being dragged, and where it would land.
  OutlineItem? _dragged;
  ({String id, OutlineDrop drop})? _drop;

  OutlineViewState get _view => widget.view;

  /// A session that takes edits.
  AnnotationSession? get _editable =>
      widget.session?.readOnly ?? true ? null : widget.session;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(OutlineContents old) {
    super.didUpdateWidget(old);
    if (old.session == widget.session) return;
    old.session?.outline.removeListener(_follow);
    unawaited(_load());
  }

  @override
  void dispose() {
    widget.session?.outline.removeListener(_follow);
    _autoScroll?.stopAutoScroll();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final session = widget.session;
    try {
      if (session != null) {
        session.outline.addListener(_follow);
        await session.loadOutline();
        if (mounted && session == widget.session) _follow();
      } else {
        final controller = widget.controller;
        final tree = outlineItems(
          await controller.engine.outline(controller.document),
        );
        if (!mounted || widget.session != null) return;
        setState(() {
          _items = tree.items;
          _links = tree.links;
        });
      }
    } on Object {
      // A damaged outline shows as none.
      if (mounted) setState(() => _items ??= const []);
    }
  }

  void _follow() {
    if (!mounted) return;
    setState(() {
      _items = widget.session?.outline.value ?? _items;
      _links = widget.session?.outlineLinks ?? _links;
    });
  }

  LinkTarget? _target(OutlineItem item) {
    final link = _links[item.id];
    final target = item.target;
    if (target == null) return link;
    // The file's own destination may also set the zoom.
    if (link case GoToTarget(:final destination)
        when destination.pageIndex == target.page &&
            destination.x == target.x &&
            destination.y == target.y) {
      return link;
    }
    return GoToTarget(PdfDestination(target.page, x: target.x, y: target.y));
  }

  Iterable<({OutlineItem item, int depth})> _visible(
    List<OutlineItem> items,
    int depth,
  ) sync* {
    for (final item in items) {
      yield (item: item, depth: depth);
      if (_view.expanded.contains(item.id)) {
        yield* _visible(item.children, depth + 1);
      }
    }
  }

  void _say(String message, {SnackBarAction? action}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message), action: action));
  }

  Future<void> _startEditing(AnnotationSession session) async {
    final bool possible;
    try {
      possible = await session.canEditOutline();
    } on Object {
      if (mounted) _say(AppLocalizations.of(context).outlineCannotEdit);
      return;
    }
    if (!mounted) return;
    if (!possible) return _say(AppLocalizations.of(context).outlineCannotEdit);
    setState(() {
      _view
        ..editing = true
        ..searching = false
        ..query = '';
    });
  }

  /// Applies [change] to the outline as it is now: a dialog may have been
  /// open since it was read.
  Future<bool> _edit(
    List<OutlineItem> Function(List<OutlineItem>) change,
  ) async {
    final session = _editable;
    final tree = session?.outline.value;
    if (session == null || tree == null) return false;
    try {
      await session.setOutline(change(tree));
      return true;
    } on Object {
      if (mounted) _say(AppLocalizations.of(context).outlineCannotEdit);
      return false;
    }
  }

  Future<String?> _askTitle(String title, String initial) => showDialog<String>(
    context: context,
    builder: (context) => _TitleDialog(title: title, initial: initial),
  );

  /// The top of the page being read. A turned page has no single height for
  /// its top, so its entry only names the page.
  Future<OutlineTarget> _currentPage() async {
    final controller = widget.controller;
    final page = controller.currentPage;
    try {
      final details = await controller.engine.pageDetails(
        controller.document,
        page,
      );
      if (details.rotation == 0) {
        return (page: page, x: null, y: details.cropBox.top);
      }
    } on PdfEngineException {
      // The page number is enough.
    }
    return (page: page, x: null, y: null);
  }

  Future<void> _add() async {
    final l10n = AppLocalizations.of(context);
    final selected = widget.selection?.call();
    final target = selected?.target ?? await _currentPage();
    if (!mounted) return;
    final title = await _askTitle(
      l10n.outlineAdd,
      selected?.text ??
          l10n.bookmarkPageLabel(widget.controller.pageLabel(target.page)),
    );
    if (title == null) return;
    final item = OutlineItem(
      id: OutlineItem.newId(),
      title: title,
      target: target,
    );
    await _edit((tree) => addOutlineItem(tree, item));
  }

  Future<void> _act(OutlineItem item, _EntryAction action) async {
    final l10n = AppLocalizations.of(context);
    switch (action) {
      case _EntryAction.rename:
        final title = await _askTitle(l10n.bookmarkRename, item.title);
        if (title == null || title == item.title) return;
        await _edit((tree) => editOutlineItem(tree, item.id, title: title));
      case _EntryAction.setPage:
        final target = await _currentPage();
        await _edit((tree) => editOutlineItem(tree, item.id, target: target));
      case _EntryAction.delete:
        final before = _editable?.outline.value;
        if (before == null) return;
        final after = removeOutlineItem(before, item.id);
        if (!await _edit((_) => after) || !mounted) return;
        final session = widget.session;
        _say(
          l10n.outlineDeleted(outlineBranch(item).length),
          action: SnackBarAction(
            label: l10n.toolUndo,
            onPressed: () {
              // Only while nothing else changed the outline.
              if (!mounted || session != widget.session) return;
              if (session?.outline.value case final now?
                  when _sameTree(now, after)) {
                unawaited(_edit((_) => before));
              }
            },
          ),
        );
    }
  }

  static bool _sameTree(List<OutlineItem> a, List<OutlineItem> b) =>
      a.length == b.length && a.indexed.every((e) => e.$2 == b[e.$1]);

  // Dragging. The list follows the pointer itself: the dragged row can
  // scroll out of view, and its widget with it.

  void _dragMoved(PointerMoveEvent event) {
    if (_dragged == null || !_scroll.hasClients) return;
    final context = _scroll.position.context.notificationContext;
    if (context == null) return;
    final scroller = _autoScroll ??= EdgeDraggingAutoScroller(
      Scrollable.of(context),
      velocityScalar: 20,
    );
    scroller.startAutoScrollIfNecessary(
      Rect.fromCenter(center: event.position, width: 1, height: 72),
    );
  }

  void _dragEnded() {
    _autoScroll?.stopAutoScroll();
    _autoScroll = null;
    if (_dragged == null && _drop == null) return;
    setState(() => _dragged = _drop = null);
  }

  void _hover(BuildContext row, OutlineItem item, Offset pointer) {
    final box = row.findRenderObject()! as RenderBox;
    final at = box.globalToLocal(pointer).dy / box.size.height;
    final open = item.children.isNotEmpty && _view.expanded.contains(item.id);
    final drop = at < 0.3
        ? OutlineDrop.before
        : at < 0.7
        ? OutlineDrop.lastInside
        // Below an open entry is above its first child.
        : open
        ? OutlineDrop.firstInside
        : OutlineDrop.after;
    if (_drop == (id: item.id, drop: drop)) return;
    setState(() => _drop = (id: item.id, drop: drop));
  }

  void _dropOn(OutlineItem target, String id) {
    final drop = _drop?.drop;
    _dragEnded();
    if (drop == null) return;
    if (drop == OutlineDrop.lastInside) _view.expanded.add(target.id);
    unawaited(_edit((tree) => moveOutlineItem(tree, id, target.id, drop)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final items = _items;
    if (items == null) return const Center(child: CircularProgressIndicator());
    final session = _editable;
    final editing = _view.editing && session != null;
    final query = editing ? '' : _view.query;
    final all = items.expand(outlineBranch).toList();
    final branches = [
      for (final item in all)
        if (item.children.isNotEmpty) item.id,
    ];
    final allExpanded = branches.every(_view.expanded.contains);
    final rows = query.isEmpty
        ? _visible(items, 0).toList()
        : [
            for (final item in all)
              if (item.title.toLowerCase().contains(query))
                (item: item, depth: 0),
          ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (items.isNotEmpty || session != null)
          Row(
            children: [
              if (editing)
                Flexible(
                  child: TextButton.icon(
                    icon: const Icon(TablerIcons.plus),
                    label: Text(
                      l10n.outlineAdd,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onPressed: _add,
                  ),
                ),
              const Spacer(),
              if (items.isNotEmpty && !editing)
                IconButton(
                  icon: Icon(
                    _view.searching
                        ? TablerIcons.searchOff
                        : TablerIcons.search,
                  ),
                  tooltip: _view.searching
                      ? MaterialLocalizations.of(context).closeButtonTooltip
                      : l10n.outlineSearch,
                  isSelected: _view.searching,
                  onPressed: () => setState(() {
                    _view
                      ..searching = !_view.searching
                      ..query = '';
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
                  onPressed: query.isNotEmpty
                      ? null
                      : () => setState(() {
                          if (allExpanded) {
                            _view.expanded.clear();
                          } else {
                            _view.expanded.addAll(branches);
                          }
                        }),
                ),
              if (session != null)
                IconButton(
                  icon: Icon(editing ? TablerIcons.check : TablerIcons.pencil),
                  tooltip: editing ? l10n.outlineEditDone : l10n.outlineEdit,
                  onPressed: editing
                      ? () => setState(() => _view.editing = false)
                      : () => _startEditing(session),
                ),
            ],
          ),
        if (_view.searching && !editing)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: TextFormField(
              autofocus: true,
              initialValue: _view.query,
              decoration: InputDecoration(hintText: l10n.outlineSearch),
              onChanged: (text) =>
                  setState(() => _view.query = text.trim().toLowerCase()),
            ),
          ),
        if (items.isNotEmpty || session != null) const Divider(height: 1),
        Expanded(
          child: rows.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      items.isEmpty ? l10n.outlineEmpty : l10n.outlineNoMatches,
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : Listener(
                  onPointerMove: _dragMoved,
                  // After the drop: a row that scrolled away does not report
                  // the end of its drag.
                  onPointerUp: (_) => scheduleMicrotask(() {
                    if (mounted) _dragEnded();
                  }),
                  onPointerCancel: (_) => _dragEnded(),
                  child: ListView.builder(
                    controller: _scroll,
                    itemCount: rows.length,
                    itemBuilder: (context, index) {
                      final (:item, :depth) = rows[index];
                      return editing
                          ? _dropRow(item, depth)
                          : _entry(item, depth, editing: false);
                    },
                  ),
                ),
        ),
      ],
    );
  }

  Widget _dropRow(OutlineItem item, int depth) => Builder(
    key: ValueKey('outline-${item.id}'),
    builder: (row) => DragTarget<String>(
      onWillAcceptWithDetails: (details) {
        final dragged = _dragged;
        return dragged != null &&
            outlineBranch(dragged).every((i) => i.id != item.id);
      },
      onMove: (details) => _hover(row, item, details.offset),
      onLeave: (_) {
        if (_drop?.id == item.id) setState(() => _drop = null);
      },
      onAcceptWithDetails: (details) => _dropOn(item, details.data),
      builder: (context, _, _) {
        final drop = _drop?.id == item.id ? _drop!.drop : null;
        final line = BorderSide(
          color: Theme.of(context).colorScheme.primary,
          width: 2,
        );
        return DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            border: switch (drop) {
              null => null,
              OutlineDrop.before => Border(top: line),
              OutlineDrop.after ||
              OutlineDrop.firstInside => Border(bottom: line),
              OutlineDrop.lastInside => Border.fromBorderSide(line),
            },
          ),
          child: _entry(item, depth, editing: true),
        );
      },
    ),
  );

  Widget _handle(OutlineItem item) => Tooltip(
    message: AppLocalizations.of(context).outlineMove,
    child: Draggable<String>(
      key: ValueKey('outline-handle-${item.id}'),
      data: item.id,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      onDragStarted: () => setState(() => _dragged = item),
      onDragEnd: (_) => _dragEnded(),
      feedback: Material(
        elevation: 4,
        borderRadius: BorderRadius.circular(8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 240),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Text(
              item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ),
      child: const SizedBox.square(
        dimension: 48,
        child: Icon(TablerIcons.gripVertical),
      ),
    ),
  );

  Widget _entry(OutlineItem item, int depth, {required bool editing}) {
    final l10n = AppLocalizations.of(context);
    final target = _target(item);
    final page = switch (target) {
      GoToTarget(:final destination) => widget.controller.pageLabel(
        destination.pageIndex,
      ),
      _ => null,
    };
    final expanded = _view.expanded.contains(item.id);
    return LayoutBuilder(
      builder: (context, constraints) {
        final tile = ListTile(
          contentPadding: EdgeInsetsDirectional.only(
            start: 8,
            end: editing ? 0 : 12,
          ),
          title: Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis),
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
          enabled: editing || target != null,
          onTap: editing || target == null
              ? null
              : () => widget.onFollow(target),
        );
        return Padding(
          padding: EdgeInsetsDirectional.only(
            start: (depth * 16.0).clamp(0.0, constraints.maxWidth / 4),
          ),
          child: Row(
            children: [
              if (item.children.isNotEmpty && (editing || _view.query.isEmpty))
                IconButton(
                  icon: Icon(
                    expanded ? TablerIcons.chevronUp : TablerIcons.chevronDown,
                  ),
                  tooltip: expanded
                      ? l10n.outlineCollapseEntry
                      : l10n.outlineExpandEntry,
                  onPressed: () => setState(() {
                    if (expanded) {
                      _view.expanded.remove(item.id);
                    } else {
                      _view.expanded.add(item.id);
                    }
                  }),
                ),
              Expanded(
                child: !editing
                    ? tile
                    : PopupMenuButton<_EntryAction>(
                        tooltip: l10n.outlineEntryActions,
                        onSelected: (action) => unawaited(_act(item, action)),
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: _EntryAction.rename,
                            child: Text(l10n.bookmarkRename),
                          ),
                          PopupMenuItem(
                            value: _EntryAction.setPage,
                            child: Text(
                              l10n.outlineSetPage(
                                widget.controller.pageLabel(
                                  widget.controller.currentPage,
                                ),
                              ),
                            ),
                          ),
                          PopupMenuItem(
                            value: _EntryAction.delete,
                            child: Text(l10n.bookmarkDelete),
                          ),
                        ],
                        child: tile,
                      ),
              ),
              if (editing) _handle(item),
            ],
          ),
        );
      },
    );
  }
}

class _TitleDialog extends StatefulWidget {
  const _TitleDialog({required this.title, required this.initial});

  final String title;
  final String initial;

  @override
  State<_TitleDialog> createState() => _TitleDialogState();
}

class _TitleDialogState extends State<_TitleDialog> {
  late final _text = TextEditingController(text: widget.initial)
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.initial.length,
    );

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _save() {
    final title = _text.text.trim();
    if (title.isNotEmpty) Navigator.of(context).pop(title);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _text,
        autofocus: true,
        decoration: InputDecoration(labelText: l10n.outlineEntryTitle),
        onSubmitted: (_) => _save(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        // An entry without a title cannot be tapped in any reader.
        ListenableBuilder(
          listenable: _text,
          builder: (context, _) => TextButton(
            onPressed: _text.text.trim().isEmpty ? null : _save,
            child: Text(l10n.bookmarkSave),
          ),
        ),
      ],
    );
  }
}
