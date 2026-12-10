// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../reader/reader_controller.dart';
import '../reader/text_selection.dart';
import 'lasso_menu.dart';
import 'markup_input.dart';

/// Handles at the start and end of a tapped text markup that extend or
/// shrink the text it covers (FR-MARK-005, FR-MARK-006). A handle snaps to
/// words as the text selection does (#224); while it moves, the new extent
/// shows as a preview, and releasing it records one undo step.
///
/// An area highlight is a rectangle, not text: it gets a handle at each
/// corner instead, the opposite corner staying put (#237).
class MarkupHandles extends StatefulWidget {
  const MarkupHandles({
    super.key,
    required this.reader,
    required this.page,
    required this.id,
    required this.apply,
  });

  final ReaderController reader;
  final int page;
  final String id;
  final Future<void> Function(AnnotationCommand) apply;

  static const reach = 40.0;

  @override
  State<MarkupHandles> createState() => _MarkupHandlesState();
}

class _MarkupHandlesState extends State<MarkupHandles> {
  PageText? _text;

  /// The chars the markup covers, first and last.
  (int, int)? _range;

  /// While a handle is dragged: the end that stays, how the other one
  /// snaps, and the range it gives.
  WordSnap? _snap;
  (int, int)? _dragged;

  /// While an area corner is dragged: the corner that stays, and the
  /// rectangle the drag gives.
  PdfPoint? _fixedCorner;
  PdfRect? _draggedRect;

  TextMarkup? get _area =>
      switch (widget.reader.annotations.page(widget.page)[widget.id]) {
        final TextMarkup markup when markup.area && !markup.isLocked => markup,
        _ => null,
      };

  TextMarkup? get _markup =>
      switch (widget.reader.annotations.page(widget.page)[widget.id]) {
        // Area highlights are rectangles; locked markups keep their extent
        // (FR-ANNO-008).
        final TextMarkup markup when !markup.area && !markup.isLocked => markup,
        _ => null,
      };

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(MarkupHandles old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id || old.page != widget.page) {
      _range = null;
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    try {
      final text = await widget.reader.engine.pageText(
        widget.reader.document,
        widget.page,
      );
      if (!mounted) return;
      setState(() => _text = text);
    } on PdfEngineException {
      // A page without text: the markup keeps its extent.
    }
  }

  /// The chars under [markup]'s quads.
  (int, int)? _rangeOf(TextMarkup markup, PageText text) {
    int? first, last;
    for (var i = 0; i < text.charCount; i++) {
      final box = text.charBox(i)?.normalized();
      if (box == null) continue;
      final centre = PdfPoint(
        (box.left + box.right) / 2,
        (box.bottom + box.top) / 2,
      );
      if (markup.quads.any((quad) => quadContains(quad, centre))) {
        first ??= i;
        last = i;
      }
    }
    return first == null || last == null ? null : (first, last);
  }

  Offset _screen(Offset document) =>
      (document - widget.reader.offset) * widget.reader.zoom;

  /// Where the handles stand: under the start of the first char and the
  /// end of the last.
  (Offset, Offset)? _handles(PageText text, (int, int) range) {
    final (first, last) = range;
    final rects = lineRects(text, first, last - first + 1);
    if (rects.isEmpty) return null;
    final start = widget.reader.documentRect(widget.page, rects.first);
    final end = widget.reader.documentRect(widget.page, rects.last);
    if (start == null || end == null) return null;
    return (_screen(start.bottomLeft), _screen(end.bottomRight));
  }

  int? _charAt(PageText text, Offset position) {
    final user = widget.reader.userPoint(
      widget.page,
      widget.reader.toDocument(position),
    );
    return user == null ? null : closestChar(text, user);
  }

  void _start(bool start) {
    final range = _range;
    if (range == null) return;
    final (first, last) = range;
    _snap = WordSnap(start ? last : first);
    _dragged = range;
  }

  void _move(Offset position) {
    final text = _text, snap = _snap;
    if (text == null || snap == null) return;
    final char = _charAt(text, position);
    if (char == null) return;
    final end = snap.endFor(text, char);
    final range = end < snap.fixed ? (end, snap.fixed) : (snap.fixed, end);
    setState(() => _dragged = range);
    final (first, last) = range;
    widget.reader.setHighlights(HighlightLayer.selection, {
      widget.page: lineRects(text, first, last - first + 1),
    });
  }

  void _end() {
    final text = _text, range = _dragged, markup = _markup;
    _snap = null;
    _dragged = null;
    widget.reader.setHighlights(HighlightLayer.selection, const {});
    if (text == null || range == null || markup == null) return;
    if (range == _range) return;
    final (first, last) = range;
    final [selection] = buildMarkupSelection([
      (
        pageIndex: text.pageIndex,
        text: text.text,
        charIndexOfUnit: text.charIndexOfUnit,
        charBoxes: text.charBoxes,
        charAngles: text.charAngles,
        start: first,
        end: last + 1,
      ),
    ]);
    if (selection.quads.isEmpty) return;
    setState(() => _range = range);
    unawaited(
      widget.apply(
        UpdateAnnotation(
          before: markup,
          after: markup.copyWith(
            quads: selection.quads,
            text: selection.text,
            modified: DateTime.now(),
          ),
        ),
      ),
    );
  }

  /// The corners of [r], in user space: bottom-left, bottom-right,
  /// top-right, top-left.
  static List<PdfPoint> _corners(PdfRect r) {
    final n = r.normalized();
    return [
      PdfPoint(n.left, n.bottom),
      PdfPoint(n.right, n.bottom),
      PdfPoint(n.right, n.top),
      PdfPoint(n.left, n.top),
    ];
  }

  Offset? _screenOf(PdfPoint p) {
    final doc = widget.reader.documentRect(
      widget.page,
      PdfRect(p.x, p.y, p.x, p.y),
    );
    return doc == null ? null : _screen(doc.topLeft);
  }

  void _startCorner(PdfRect rect, int corner) {
    _fixedCorner = _corners(rect)[(corner + 2) % 4];
    _draggedRect = rect.normalized();
  }

  void _moveCorner(Offset position) {
    final fixed = _fixedCorner;
    if (fixed == null) return;
    final user = widget.reader.userPoint(
      widget.page,
      widget.reader.toDocument(position),
    );
    if (user == null) return;
    final rect = PdfRect(
      math.min(fixed.x, user.x),
      math.min(fixed.y, user.y),
      math.max(fixed.x, user.x),
      math.max(fixed.y, user.y),
    );
    // Not thinner than a few points, so it stays a rectangle to grab.
    if (rect.right - rect.left < 4 || rect.top - rect.bottom < 4) return;
    setState(() => _draggedRect = rect);
    widget.reader.setHighlights(HighlightLayer.selection, {
      widget.page: [rect],
    });
  }

  void _endCorner() {
    final rect = _draggedRect, area = _area;
    _fixedCorner = null;
    _draggedRect = null;
    widget.reader.setHighlights(HighlightLayer.selection, const {});
    if (rect == null || area == null) return;
    final quad = PdfQuad.fromRect(rect);
    if (area.quads.length == 1 && area.quads.single == quad) return;
    unawaited(
      widget.apply(
        UpdateAnnotation(
          before: area,
          after: area.copyWith(quads: [quad], modified: DateTime.now()),
        ),
      ),
    );
  }

  Widget _areaHandles(BuildContext context, TextMarkup area, Color colour) {
    final rect = _draggedRect ?? TextMarkup.boundsOfQuads(area.quads);
    final corners = [for (final c in _corners(rect)) _screenOf(c)];
    if (corners.contains(null)) return const SizedBox.shrink();
    return Stack(
      children: [
        for (final (i, at) in corners.indexed)
          Positioned(
            left: at!.dx - MarkupHandles.reach / 2,
            top: at.dy - MarkupHandles.reach / 2,
            width: MarkupHandles.reach,
            height: MarkupHandles.reach,
            child: GestureDetector(
              key: ValueKey('area-corner-$i'),
              behavior: HitTestBehavior.opaque,
              onPanStart: (_) => _startCorner(rect, i),
              onPanUpdate: (details) {
                final layer = context.findRenderObject()! as RenderBox;
                _moveCorner(layer.globalToLocal(details.globalPosition));
              },
              onPanEnd: (_) => _endCorner(),
              onPanCancel: _endCorner,
              child: Center(
                child: Container(
                  width: 16,
                  height: 16,
                  decoration: BoxDecoration(
                    color: colour,
                    borderRadius: BorderRadius.circular(3),
                    border: Border.all(color: Colors.white, width: 2),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  @override
  void dispose() {
    if (_dragged != null || _draggedRect != null) {
      widget.reader.setHighlights(HighlightLayer.selection, const {});
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colour = Theme.of(context).colorScheme.primary;
    // FollowView, not a ListenableBuilder: the reader notifies while it is
    // laid out when its size changes (#304).
    return FollowView(
      view: widget.reader.repaint,
      builder: (context) {
        if (_area case final area?) {
          return _areaHandles(context, area, colour);
        }
        final text = _text, markup = _markup;
        if (text == null || markup == null) return const SizedBox.shrink();
        final range = _dragged ?? (_range ??= _rangeOf(markup, text));
        if (range == null) return const SizedBox.shrink();
        final ends = _handles(text, range);
        if (ends == null) return const SizedBox.shrink();
        final (start, end) = ends;
        Widget handle(Offset at, {required bool isStart}) => Positioned(
          left: at.dx - MarkupHandles.reach / 2,
          top: at.dy - 4,
          width: MarkupHandles.reach,
          height: MarkupHandles.reach,
          child: GestureDetector(
            key: ValueKey(isStart ? 'markup-start' : 'markup-end'),
            behavior: HitTestBehavior.opaque,
            onPanStart: (_) => _start(isStart),
            onPanUpdate: (details) {
              // The handle moves with the preview: measure from the layer,
              // and track the text line above the finger, not the handle.
              final layer = context.findRenderObject()! as RenderBox;
              _move(
                layer.globalToLocal(details.globalPosition) -
                    const Offset(0, 12),
              );
            },
            onPanEnd: (_) => _end(),
            onPanCancel: _end,
            child: Align(
              alignment: Alignment.topCenter,
              child: Container(
                width: 16,
                height: 16,
                decoration: BoxDecoration(
                  color: colour,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2),
                ),
              ),
            ),
          ),
        );
        return Stack(
          children: [handle(start, isStart: true), handle(end, isStart: false)],
        );
      },
    );
  }
}
