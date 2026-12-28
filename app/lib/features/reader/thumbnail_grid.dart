// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../src/icons/tabler_icons.g.dart';
import 'annotation_session.dart';
import 'note_page_strip.dart';
import 'reader_controller.dart';
import 'thumbnail_painter.dart';

/// Full-screen page picker for the open document (FR-VIEW-008).
class ThumbnailGrid extends StatefulWidget {
  const ThumbnailGrid({
    super.key,
    required this.controller,
    this.onInsertNotePage,
    this.pagesChanged,
    this.session,
  });

  final ReaderController controller;
  final AnnotationSession? session;

  /// Inserts at the given zero-based index, or at the end for pageCount.
  final Future<void> Function(int index, NotePageStyle style)? onInsertNotePage;

  /// Notifies after the controller has updated its page count, sizes and labels.
  final Listenable? pagesChanged;

  @override
  State<ThumbnailGrid> createState() => _ThumbnailGridState();
}

class _ThumbnailGridState extends State<ThumbnailGrid> {
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  final _selected = <int>{};
  bool _editingPages = false;
  bool _keepSelection = false;
  _GridLayout? _layout;
  double? _pendingScrollOffset;
  int _pageEpoch = 0;

  bool get _selecting => _selected.isNotEmpty;
  bool get _busy =>
      _pendingInsert != null ||
      _editingPages ||
      (widget.session?.changingPages.value ?? false);

  final _viewport = GlobalKey();
  ScrollController? _scroll;
  late int _currentPage;
  late int _readerPage;
  late int _pageCount;
  String? _pageLabel;
  bool _showStyles = false;
  int? _pendingInsert;
  int? _highlight;
  bool _revealHighlight = false;
  Timer? _highlightTimer;
  Timer? _autoScroll;
  Offset? _pointer;

  void _sessionChanged() => setState(() {});

  void _listenToSession(AnnotationSession? session, {required bool listen}) {
    for (final changes in [session?.historyChanges, session?.changingPages]) {
      if (listen) {
        changes?.addListener(_sessionChanged);
      } else {
        changes?.removeListener(_sessionChanged);
      }
    }
  }

  ReaderController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _currentPage = _readerPage = _controller.currentPage;
    _pageCount = _controller.info.pageCount;
    _pageLabel = _controller.info.pageLabels.elementAtOrNull(_currentPage);
    widget.pagesChanged?.addListener(_pagesChanged);
    _listenToSession(widget.session, listen: true);
  }

  @override
  void didUpdateWidget(ThumbnailGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session) {
      _listenToSession(oldWidget.session, listen: false);
      _listenToSession(widget.session, listen: true);
      _selected.clear();
    }
    if (oldWidget.pagesChanged != widget.pagesChanged) {
      oldWidget.pagesChanged?.removeListener(_pagesChanged);
      widget.pagesChanged?.addListener(_pagesChanged);
    }
  }

  @override
  void dispose() {
    widget.pagesChanged?.removeListener(_pagesChanged);
    _listenToSession(widget.session, listen: false);
    _highlightTimer?.cancel();
    _autoScroll?.cancel();
    _scroll?.dispose();
    super.dispose();
  }

  void _pagesChanged() {
    final info = _controller.info;
    final newCount = info.pageCount;
    final readerPage = _controller.currentPage;
    final insertion = _pendingInsert;
    final destination = _controller.pageChangeDestination;
    if (destination != null) {
      _currentPage = destination(_currentPage);
      final layout = _layout;
      final scroll = _scroll;
      if (layout != null && scroll != null && scroll.hasClients) {
        final offset = _pendingScrollOffset ?? scroll.offset;
        final row = math.max(
          0,
          ((offset - _GridLayout.spacing) / layout.rowStride).floor(),
        );
        final firstPage = math.min(row * layout.columns, _pageCount - 1);
        final newRow = destination(firstPage) ~/ layout.columns;
        _pendingScrollOffset = offset + (newRow - row) * layout.rowStride;
      }
    } else if (insertion != null && newCount == _pageCount + 1) {
      if (insertion <= _currentPage) _currentPage++;
    } else {
      final label = _pageLabel;
      final match = label == null ? -1 : info.pageLabels.indexOf(label);
      if (match >= 0 && match == info.pageLabels.lastIndexOf(label)) {
        _currentPage = match;
      } else if (newCount != _pageCount) {
        // Unlabelled pages follow the same shift as the reader's position.
        _currentPage += readerPage - _readerPage;
      }
    }
    _readerPage = readerPage;
    _pageCount = newCount;
    _currentPage = _currentPage.clamp(0, math.max(0, newCount - 1));
    _pageLabel = info.pageLabels.elementAtOrNull(_currentPage);
    _pageEpoch++;
    if (!_keepSelection) _selected.clear();
    _highlightTimer?.cancel();
    _highlight = null;
    _revealHighlight = false;
    setState(() {});
  }

  void _togglePage(int page) {
    if (_busy || widget.session == null) return;
    setState(() {
      if (!_selected.add(page)) _selected.remove(page);
      _pointer = null;
    });
    _updateAutoScroll();
  }

  void _endSelection() {
    if (_selecting && !_busy) setState(_selected.clear);
  }

  void _message(String message, {SnackBarAction? action}) {
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    _messenger.currentState
      ?..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          action: action,
          // One with an action would otherwise cover the last row for good.
          persist: false,
          duration: Duration(seconds: action == null ? 4 : 8),
        ),
      );
  }

  Future<void> _remove() async {
    final session = widget.session;
    if (_busy || session == null || !_selecting) return;
    final selection = Set<int>.of(_selected);
    if (selection.length >= _pageCount) return;
    final strings = AppLocalizations.of(context);
    setState(() => _editingPages = true);
    _messenger.currentState?.removeCurrentSnackBar();
    try {
      final revision = await session.removeOriginalPages(selection);
      if (!mounted) return;
      _selected.clear();
      _message(
        strings.pagesRemoved(selection.length),
        action: SnackBarAction(
          label: strings.toolUndo,
          onPressed: () => _undo(revision: revision),
        ),
      );
    } on Object catch (error) {
      final message = switch (error) {
        PdfEngineException(
          kind: EngineErrorKind.unsupportedEdit,
          message: 'Encrypted page labels',
        ) =>
          strings.removePagesEncrypted,
        FileSystemException(:final osError?)
            when osError.errorCode == 28 || osError.errorCode == 112 =>
          strings.removePagesNoSpace,
        PdfEngineException(kind: EngineErrorKind.noSpace) =>
          strings.removePagesNoSpace,
        _ => strings.removePagesFailed,
      };
      _message(message);
    } finally {
      if (mounted) setState(() => _editingPages = false);
    }
  }

  Future<void> _rotate() async {
    final session = widget.session;
    if (_busy || session == null || !_selecting) return;
    final selection = Set<int>.of(_selected);
    final strings = AppLocalizations.of(context);
    _keepSelection = true;
    setState(() => _editingPages = true);
    _messenger.currentState?.removeCurrentSnackBar();
    try {
      final revision = await session.rotatePages(selection);
      if (!mounted) return;
      _message(
        strings.pagesRotated(selection.length),
        action: SnackBarAction(
          label: strings.toolUndo,
          onPressed: () => _undo(revision: revision),
        ),
      );
    } on Object {
      _message(strings.rotatePagesFailed);
    } finally {
      _keepSelection = false;
      if (mounted) setState(() => _editingPages = false);
    }
  }

  Future<void> _undo({int? revision}) async {
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    final session = widget.session;
    if (_busy || session == null || !session.canUndoPages) return;
    final strings = AppLocalizations.of(context);
    setState(() => _editingPages = true);
    _messenger.currentState?.removeCurrentSnackBar();
    try {
      await session.undoPages(revision: revision);
    } on Object {
      _message(strings.undoPagesFailed);
    } finally {
      if (mounted) setState(() => _editingPages = false);
    }
  }

  Future<void> _insert(int index, NotePageStyle style) async {
    final insert = widget.onInsertNotePage;
    if (insert == null || _busy || _selecting) return;
    final strings = AppLocalizations.of(context);
    final epoch = _pageEpoch;
    final oldCount = _pageCount;
    _highlightTimer?.cancel();
    setState(() {
      _pointer = null;
      _highlight = null;
      _pendingInsert = index;
    });
    try {
      await insert(index, style);
      if (!mounted) return;
      if (_pageEpoch == epoch) _pagesChanged();
      if (_pageEpoch == epoch + 1 &&
          _pageCount == oldCount + 1 &&
          index < _pageCount) {
        _highlight = index;
        _revealHighlight = true;
        _highlightTimer = Timer(const Duration(seconds: 1), () {
          setState(() => _highlight = null);
        });
      }
    } on Object {
      _message(strings.insertNotePageFailed);
    } finally {
      if (mounted) setState(() => _pendingInsert = null);
    }
  }

  RenderBox? get _gridBox =>
      _viewport.currentContext?.findRenderObject() as RenderBox?;

  void _move(Offset? pointer) {
    setState(() => _pointer = pointer);
    _updateAutoScroll();
  }

  void _updateAutoScroll() {
    final box = _gridBox;
    final pointer = _pointer;
    final scroll = _scroll;
    var speed = 0.0;
    if (box != null &&
        box.hasSize &&
        box.size.height > 0 &&
        pointer != null &&
        scroll != null &&
        scroll.hasClients) {
      final y = box.globalToLocal(pointer).dy;
      final edge = math.min(56.0, box.size.height / 3);
      final top = (edge - y).clamp(0.0, edge);
      final bottom = (edge - (box.size.height - y)).clamp(0.0, edge);
      speed = (bottom - top) / edge * 12;
      final position = scroll.position;
      final next = (position.pixels + speed).clamp(
        0.0,
        position.maxScrollExtent,
      );
      if (next != position.pixels) {
        scroll.jumpTo(next);
        setState(() {});
      } else {
        speed = 0;
      }
    }
    if (speed == 0) {
      _autoScroll?.cancel();
      _autoScroll = null;
    } else {
      _autoScroll ??= Timer.periodic(
        const Duration(milliseconds: 16),
        (_) => _updateAutoScroll(),
      );
    }
  }

  _Insertion? _insertion(Offset? global, _GridLayout layout) {
    final box = _gridBox;
    final scroll = _scroll;
    if (global == null || box == null || scroll == null || !scroll.hasClients) {
      return null;
    }
    final local = box.globalToLocal(global);
    if (!(Offset.zero & box.size).contains(local)) return null;
    return layout.insertionAt(local.translate(0, scroll.offset), _pageCount);
  }

  void _reveal(int page, _GridLayout layout) {
    final scroll = _scroll!;
    if (!scroll.hasClients || _highlight != page) return;
    final position = scroll.position;
    final top = layout.rowTop(page ~/ layout.columns);
    final bottom = top + layout.rowHeight;
    final offset = top < scroll.offset
        ? top - _GridLayout.spacing
        : bottom > scroll.offset + position.viewportDimension
        ? math.min(
            top,
            bottom - position.viewportDimension + _GridLayout.spacing,
          )
        : scroll.offset;
    final target = offset.clamp(0.0, position.maxScrollExtent);
    if (target != scroll.offset) scroll.jumpTo(target);
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context);
    final editable = widget.onInsertNotePage != null;
    final busy = _busy;
    final selecting = _selecting;
    return PopScope<int>(
      canPop: !selecting && !busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _endSelection();
      },
      child: ScaffoldMessenger(
        key: _messenger,
        child: Scaffold(
          appBar: AppBar(
            leading: selecting
                ? IconButton(
                    tooltip: strings.selectionClose,
                    onPressed: busy ? null : _endSelection,
                    icon: const Icon(TablerIcons.x),
                  )
                : busy
                ? IconButton(
                    tooltip: MaterialLocalizations.of(context)
                        .backButtonTooltip,
                    onPressed: null,
                    icon: const BackButtonIcon(),
                  )
                : const BackButton(),
            title: Text(
              selecting
                  ? strings.pagesSelected(_selected.length)
                  : strings.thumbnails,
            ),
            actions: [
              if (selecting) ...[
                IconButton(
                  tooltip: strings.rotatePages,
                  onPressed: busy ? null : _rotate,
                  icon: const Icon(TablerIcons.rotateClockwise),
                ),
                IconButton(
                  tooltip: strings.removePages,
                  onPressed: busy || _selected.length >= _pageCount
                      ? null
                      : _remove,
                  icon: const Icon(TablerIcons.trash),
                ),
              ] else ...[
                if (widget.session case final session?)
                  IconButton(
                    tooltip: strings.toolUndo,
                    onPressed: !busy && session.canUndoPages ? _undo : null,
                    icon: const Icon(TablerIcons.arrowBackUp),
                  ),
                if (editable)
                  IconButton(
                    tooltip: strings.insertNotePage,
                    isSelected: _showStyles,
                    onPressed: busy
                        ? null
                        : () => setState(() => _showStyles = !_showStyles),
                    icon: const Icon(TablerIcons.filePlus),
                  ),
              ],
            ],
          ),
          body: SafeArea(
            child: Column(
              children: [
                if (editable && _showStyles)
                  Offstage(
                    offstage: selecting,
                    child: ExcludeFocus(
                      excluding: selecting,
                      child: NotePageStrip(
                        afterPage: _pageCount == 0
                            ? null
                            : _controller.pageLabel(_currentPage),
                        enabled: !busy && !selecting,
                        onInsert: (style) => _insert(
                          math.min(_currentPage + 1, _pageCount),
                          style,
                        ),
                      ),
                    ),
                  ),
                if (busy) const LinearProgressIndicator(minHeight: 2),
                Expanded(child: LayoutBuilder(builder: _buildGrid)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGrid(BuildContext context, BoxConstraints constraints) {
    final theme = Theme.of(context);
    final layout = _layout = _GridLayout(constraints.maxWidth);
    final rows = (_pageCount / layout.columns).ceil();
    final maxOffset = math.max(
      0.0,
      layout.rowTop(rows) - constraints.maxHeight,
    );
    final scroll = _scroll ??= ScrollController(
      initialScrollOffset: math.min(
        (_currentPage ~/ layout.columns) * layout.rowStride,
        maxOffset,
      ),
    );
    if (_pendingScrollOffset != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !scroll.hasClients) return;
        final offset = _pendingScrollOffset;
        if (offset == null) return;
        _pendingScrollOffset = null;
        final target = offset.clamp(0.0, scroll.position.maxScrollExtent);
        if (scroll.offset != target) scroll.jumpTo(target);
      });
    }
    final epoch = _pageEpoch;
    final strings = AppLocalizations.of(context);
    final highlight = _highlight;
    if (highlight != null && _revealHighlight) {
      _revealHighlight = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _reveal(highlight, layout);
      });
    }
    final grid = GridView.builder(
      controller: scroll,
      padding: const EdgeInsets.all(_GridLayout.spacing),
      scrollCacheExtent: const ScrollCacheExtent.pixels(0),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: layout.columns,
        mainAxisExtent: layout.rowHeight,
        mainAxisSpacing: _GridLayout.spacing,
        crossAxisSpacing: _GridLayout.spacing,
      ),
      itemCount: _pageCount,
      itemBuilder: (context, page) {
        final size = _controller.info.pageSize(page);
        final current = page == _currentPage;
        final selected = _selected.contains(page);
        final label = _controller.pageLabel(page);
        final scheme = theme.colorScheme;
        void tap() {
          if (_busy || epoch != _pageEpoch) return;
          if (_selecting) {
            _togglePage(page);
          } else {
            Navigator.of(context).pop(page);
          }
        }

        final longPress = _busy || widget.session == null
            ? null
            : () {
                if (epoch == _pageEpoch) _togglePage(page);
              };
        return Semantics(
          label: label,
          button: true,
          enabled: !_busy,
          selected: _selecting ? selected : null,
          onTap: _busy ? null : tap,
          onLongPress: longPress,
          onLongPressHint: longPress == null
              ? null
              : strings.togglePageSelection,
          excludeSemantics: true,
          child: Ink(
            color: page == highlight ? scheme.primaryContainer : null,
            child: InkWell(
              onTap: _busy ? null : tap,
              // Consume a held touch in the read-only grid so release cannot
              // turn it into a page-opening tap.
              onLongPress: _busy ? null : longPress ?? () {},
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Column(
                    children: [
                      Expanded(
                        child: Center(
                          child: AspectRatio(
                            aspectRatio: size.width > 0 && size.height > 0
                                ? size.width / size.height
                                : 0.77,
                            child: ColoredBox(
                              color: const Color(0xFFFFFFFF),
                              child: CustomPaint(
                                painter: ThumbnailPainter(_controller, page),
                                child: const SizedBox.expand(),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: current ? scheme.primary : null,
                        ),
                      ),
                    ],
                  ),
                  if (selected)
                    IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border.all(color: scheme.primary, width: 3),
                        ),
                        child: Align(
                          alignment: AlignmentDirectional.topEnd,
                          child: ColoredBox(
                            color: scheme.primary,
                            child: Icon(
                              TablerIcons.check,
                              color: scheme.onPrimary,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (widget.onInsertNotePage == null) return grid;
    final mark = _insertion(_pointer, layout);
    return DragTarget<NotePageStyle>(
      onWillAcceptWithDetails: (_) => !_busy && !_selecting,
      onMove: (details) {
        if (!_busy && !_selecting) _move(details.offset);
      },
      onLeave: (_) => _move(null),
      onAcceptWithDetails: (details) {
        final index = _insertion(details.offset, layout)?.index;
        _move(null);
        if (index != null) unawaited(_insert(index, details.data));
      },
      builder: (context, _, _) => Stack(
        key: _viewport,
        fit: StackFit.expand,
        children: [
          grid,
          if (mark != null)
            Positioned(
              left: mark.x - 2,
              top: mark.y - scroll.offset,
              width: 4,
              height: layout.rowHeight,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

typedef _Insertion = ({int index, double x, double y});

class _GridLayout {
  _GridLayout(double width) : columns = math.max(2, (width / 200).round()) {
    cellWidth = math.max(0, (width - spacing * (columns + 1)) / columns);
  }

  static const spacing = 12.0;
  final int columns;
  late final double cellWidth;
  double get rowHeight => cellWidth * 1.5 + 24;
  double get rowStride => rowHeight + spacing;
  double get columnStride => cellWidth + spacing;

  double rowTop(int row) => spacing + row * rowStride;

  _Insertion insertionAt(Offset point, int pageCount) {
    if (pageCount == 0) return (index: 0, x: spacing, y: spacing);
    final row = math.max(0, ((point.dy - spacing / 2) / rowStride).floor());
    final column = ((point.dx - spacing / 2) / columnStride).floor().clamp(
      0,
      columns - 1,
    );
    final page = row * columns + column;
    if (page >= pageCount) {
      final last = pageCount - 1;
      return (
        index: pageCount,
        x: (last % columns + 1) * columnStride + spacing / 2,
        y: rowTop(last ~/ columns),
      );
    }
    final midpoint = spacing + column * columnStride + cellWidth / 2;
    final after = point.dx >= midpoint;
    return (
      index: page + (after ? 1 : 0),
      x: (column + (after ? 1 : 0)) * columnStride + spacing / 2,
      y: rowTop(row),
    );
  }
}
