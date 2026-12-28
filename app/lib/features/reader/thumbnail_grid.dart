// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../src/icons/tabler_icons.g.dart';
import 'note_page_strip.dart';
import 'reader_controller.dart';
import 'thumbnail_painter.dart';

/// Full-screen page picker for the open document (FR-VIEW-008).
class ThumbnailGrid extends StatefulWidget {
  const ThumbnailGrid({
    super.key,
    required this.controller,
    this.onInsertNotePage,
    this.insertingNotePages = false,
    this.pagesChanged,
  });

  final ReaderController controller;

  /// Inserts at the given zero-based index, or at the end for pageCount.
  final Future<void> Function(int index, NotePageStyle style)? onInsertNotePage;
  final bool insertingNotePages;

  /// Notifies after the controller has updated its page count, sizes and labels.
  final Listenable? pagesChanged;

  @override
  State<ThumbnailGrid> createState() => _ThumbnailGridState();
}

class _ThumbnailGridState extends State<ThumbnailGrid> {
  final _viewport = GlobalKey();
  ScrollController? _scroll;
  late int _currentPage;
  late int _readerPage;
  late int _pageCount;
  String? _pageLabel;
  late bool _showStyles;
  int? _pendingInsert;
  int? _highlight;
  bool _revealHighlight = false;
  Timer? _highlightTimer;
  Timer? _autoScroll;
  Offset? _pointer;

  ReaderController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _currentPage = _readerPage = _controller.currentPage;
    _pageCount = _controller.info.pageCount;
    _pageLabel = _controller.info.pageLabels.elementAtOrNull(_currentPage);
    _showStyles = widget.insertingNotePages;
    widget.pagesChanged?.addListener(_pagesChanged);
  }

  @override
  void didUpdateWidget(ThumbnailGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pagesChanged != widget.pagesChanged) {
      oldWidget.pagesChanged?.removeListener(_pagesChanged);
      widget.pagesChanged?.addListener(_pagesChanged);
    }
  }

  @override
  void dispose() {
    widget.pagesChanged?.removeListener(_pagesChanged);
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
    if (insertion != null && newCount == _pageCount + 1) {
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
    setState(() {});
  }

  Future<void> _insert(int index, NotePageStyle style) async {
    final insert = widget.onInsertNotePage;
    if (insert == null || _pendingInsert != null) return;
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
      _pagesChanged();
      if (_pageCount > oldCount && index < _pageCount) {
        _highlight = index;
        _revealHighlight = true;
        _highlightTimer = Timer(const Duration(seconds: 1), () {
          setState(() => _highlight = null);
        });
      }
    } catch (_) {
      // The caller reports insertion failures.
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
    final busy = _pendingInsert != null;
    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(),
        title: Text(strings.thumbnails),
        actions: [
          if (editable)
            IconButton(
              tooltip: strings.insertNotePage,
              isSelected: _showStyles,
              onPressed: () => setState(() => _showStyles = !_showStyles),
              icon: const Icon(TablerIcons.filePlus),
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (editable && _showStyles)
              NotePageStrip(
                afterPage: _pageCount == 0
                    ? null
                    : _controller.pageLabel(_currentPage),
                enabled: !busy,
                onInsert: (style) =>
                    _insert(math.min(_currentPage + 1, _pageCount), style),
              ),
            if (editable && busy) const LinearProgressIndicator(minHeight: 2),
            Expanded(child: LayoutBuilder(builder: _buildGrid)),
          ],
        ),
      ),
    );
  }

  Widget _buildGrid(BuildContext context, BoxConstraints constraints) {
    final theme = Theme.of(context);
    final layout = _GridLayout(constraints.maxWidth);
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
        final selected = page == _currentPage;
        return Ink(
          color: page == highlight ? theme.colorScheme.primaryContainer : null,
          child: InkWell(
            // Until the insertion ends, this index may be of another page.
            onTap: _pendingInsert != null
                ? null
                : () => Navigator.of(context).pop(page),
            child: Column(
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
                  _controller.pageLabel(page),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: selected ? theme.colorScheme.primary : null,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (widget.onInsertNotePage == null) return grid;
    final mark = _insertion(_pointer, layout);
    return DragTarget<NotePageStyle>(
      onWillAcceptWithDetails: (_) => _pendingInsert == null,
      onMove: (details) {
        if (_pendingInsert == null) _move(details.offset);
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
