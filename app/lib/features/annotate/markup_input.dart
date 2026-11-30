// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/gestures.dart';

import '../reader/reader_controller.dart';
import '../reader/reader_view.dart';
import '../reader/text_selection.dart';
import 'annotation_tools.dart';

/// The markup kind a text markup tool leaves.
MarkupKind? markupKindOf(AnnotationTool tool) => switch (tool) {
  AnnotationTool.smartHighlighter => MarkupKind.highlight,
  AnnotationTool.underline => MarkupKind.underline,
  AnnotationTool.strikeout => MarkupKind.strikeOut,
  AnnotationTool.squiggly => MarkupKind.squiggly,
  _ => null,
};

/// The tool whose presets a markup kind uses from the text selection menu.
AnnotationTool markupToolOf(MarkupKind kind) => switch (kind) {
  MarkupKind.highlight => AnnotationTool.smartHighlighter,
  MarkupKind.underline => AnnotationTool.underline,
  MarkupKind.strikeOut => AnnotationTool.strikeout,
  MarkupKind.squiggly => AnnotationTool.squiggly,
};

/// A Doxa markup of [kind] over the chars [first]..[last] (inclusive) of
/// [text], in reading order (FR-TEXT-005, FR-MARK-001); null when none of
/// them has a box.
TextMarkup? markupOver(
  PageText text,
  int first,
  int last, {
  required MarkupKind kind,
  required ToolPreset preset,
  String? author,
  DateTime? modified,
}) {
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
  if (selection.quads.isEmpty) return null;
  return TextMarkup(
    id: DoxaMarker.newId(),
    pageIndex: text.pageIndex,
    kind: kind,
    quads: selection.quads,
    text: selection.text,
    color: preset.colour & 0xFFFFFF,
    opacity: preset.opacity,
    author: author,
    modified: modified ?? DateTime.now(),
    byDoxa: true,
  );
}

/// The command that adds [markup], merged with the markups of its page it
/// overlaps or touches, of the same kind and colour (FR-MARK-007, #238).
/// [page] is the page's annotations; [text] gives the merged text.
AnnotationCommand addMarkup(
  TextMarkup markup,
  PageText text,
  Iterable<Annotation> page,
) => addMergedMarkup(markup, page, textFor: (quads) => textUnder(text, quads));

/// The text of the chars whose box centre is inside [quads], in reading
/// order, from the first such char to the last; null when there is none.
String? textUnder(PageText text, List<PdfQuad> quads) {
  int? first, last;
  for (var i = 0; i < text.charCount; i++) {
    final box = text.charBox(i)?.normalized();
    if (box == null) continue;
    final centre = PdfPoint(
      (box.left + box.right) / 2,
      (box.bottom + box.top) / 2,
    );
    if (quads.any((quad) => quadContains(quad, centre))) {
      first ??= i;
      last = i;
    }
  }
  if (first == null || last == null) return null;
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
  return selection.text;
}

/// Whether [point] is inside [quad], whose corners may be in either turn.
bool quadContains(PdfQuad quad, PdfPoint point) {
  // p1–p2 run along the top edge and p3–p4 along the bottom one.
  final corners = [quad.p1, quad.p2, quad.p4, quad.p3];
  var sign = 0;
  for (var i = 0; i < 4; i++) {
    final a = corners[i], b = corners[(i + 1) % 4];
    final cross = (b.x - a.x) * (point.y - a.y) - (b.y - a.y) * (point.x - a.x);
    if (cross == 0) continue;
    final side = cross > 0 ? 1 : -1;
    if (sign != 0 && side != sign) return false;
    sign = side;
  }
  return true;
}

/// Diagnostics for #226 (the smart highlighter's preview shows only some
/// of the time). Off unless the app is built with
/// `--dart-define=DOXA_TRACE_MARKUP=true`; then `adb logcat -s flutter`
/// shows each stroke's start, when its page text arrived, every change in
/// whether the preview shows (and why not), and its end.
const markupTrace = bool.fromEnvironment('DOXA_TRACE_MARKUP');

void _trace(String message) {
  if (markupTrace) debugPrint('Doxa markup: $message');
}

/// What a text markup tool does on the page (FR-MARK-003, FR-MARK-004,
/// `docs/plan/05-ux-design.md` §7).
///
/// Each tool marks the words from where the drag started to where it is,
/// in reading order, on that page, with a preview while dragging. A drag
/// that does not start on text marks nothing; free highlighter strokes are
/// the highlighter pen's (maintainer decision 2026-11-28).
///
/// In its Rectangle mode, the text highlighter draws an area highlight
/// instead: the rectangle from where the drag started to where it is, on
/// any page, with or without text (FR-MARK-009).
///
/// The tool stays active afterwards and the new markup is not selected, so
/// passages can be marked one after another.
final class MarkupInput implements PageInput {
  MarkupInput({
    required this.reader,
    required this.tools,
    required this.apply,
    this.onNoText,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    reader.page.addListener(_onPageChanged);
  }

  final ReaderController reader;
  final AnnotationTools tools;

  /// Records a command in the annotation session, or null when the
  /// document cannot be annotated (read-only, not ready).
  final Future<void> Function(AnnotationCommand)? Function() apply;

  /// Called at most once per visit to a page when a text markup drag
  /// finds no text layer on it (FR-TEXT-007).
  final void Function(int page)? onNoText;
  final DateTime Function() _clock;
  final _warnedNoText = <int>{};

  AnnotationTool? _tool;
  ToolPreset? _preset;
  int? _page;
  PageText? _text;
  Future<PageText?>? _loading;
  Offset _from = Offset.zero;
  bool _moved = false;
  bool _previewed = false;
  bool _area = false;
  final _points = <PdfPoint>[];

  /// A markup tool with a session to record in, for a stylus or a mouse
  /// (FR-INK-006). A finger marks text through the selection menu.
  @override
  bool accepts(PointerDeviceKind kind) {
    final tool = tools.active;
    if (tool == null || tool.kind != ToolKind.markup || apply() == null) {
      return false;
    }
    return switch (kind) {
      PointerDeviceKind.stylus => true,
      // A finger never annotates: it scrolls, zooms and selects text
      // (maintainer decision 2026-11-28). A mouse is the pen on desktop.
      PointerDeviceKind.mouse => true,
      _ => false,
    };
  }

  @override
  void start(PageSample sample, PointerDeviceKind kind) {
    final position = sample.position;
    _reset();
    final layout = reader.layout;
    final tool = tools.active;
    if (layout == null || layout.pageCount == 0 || tool == null) return;
    final point = reader.toDocument(position);
    final page = layout.pageAt(point);
    if (!layout.pageRect(page).contains(point)) return;
    _tool = tool;
    final preset = _preset = tools.preset(tool);
    _page = page;
    _from = position;
    _area = tool == AnnotationTool.smartHighlighter && (preset?.area ?? false);
    _started = DateTime.now();
    _lastPreview = null;
    _trace(
      'start ${tool.name} page $page area=$_area '
      'colour=${preset?.colour.toRadixString(16)} '
      'opacity=${preset?.opacity}',
    );
    if (_area) {
      // A rectangle needs no text.
      _addPoint(position);
      return;
    }
    final loading = _loading = _load(page);
    unawaited(
      loading.then((text) {
        _trace(
          'text ${text == null ? 'none' : '${text.charCount} chars'} after '
          '${DateTime.now().difference(_started).inMilliseconds} ms'
          '${_loading != loading ? ' (stroke already over)' : ''}',
        );
        if (_loading != loading) return;
        _text = text;
        _updateRange();
      }),
    );
    _addPoint(position);
  }

  Future<PageText?> _load(int page) async {
    try {
      await reader.pageDetails(page);
      return await reader.engine.pageText(reader.document, page);
    } on PdfEngineException {
      // No text layer: underlines cannot snap, the highlighter stays ink.
      return null;
    }
  }

  @override
  void update(PageSample sample) {
    final position = sample.position;
    if (_page == null) return;
    if ((position - _from).distance > kTouchSlop) _moved = true;
    _addPoint(position);
    if (_area) {
      _previewArea();
    } else {
      _updateRange();
    }
  }

  @override
  void end() {
    _trace(
      'end after ${DateTime.now().difference(_started).inMilliseconds} ms, '
      '${_points.length} points, moved=$_moved, preview was '
      '${_lastPreview ?? 'never set'}',
    );
    final page = _page, tool = _tool, preset = _preset;
    final loading = _loading;
    final points = List.of(_points);
    final moved = _moved;
    final area = _area;
    _clearPreview();
    _reset();
    if (page == null || tool == null || preset == null || !moved) return;
    if (area) {
      final markup = _areaMarkup(preset, page, points);
      final record = apply();
      if (markup != null && record != null) {
        unawaited(record(AddAnnotations([markup])));
      }
      return;
    }
    unawaited(() async {
      final text = await loading;
      if (text == null || !_hasText(text)) {
        _reportNoText(page);
        return;
      }
      final command = _commit(tool, preset, page, text, points);
      final record = apply();
      if (command != null && record != null) await record(command);
    }());
  }

  @override
  void cancel() {
    _clearPreview();
    _reset();
  }

  void _onPageChanged() {
    final current = reader.page.value;
    final layout = reader.layout;
    final shown = layout == null || current < 0 || current >= layout.pageCount
        ? {current}
        : layout.pagesOf(layout.spreadOf(current)).toSet();
    _warnedNoText.retainAll(shown);
  }

  void _reportNoText(int page) {
    if (!_warnedNoText.add(page)) return;
    onNoText?.call(page);
  }

  /// Whether [text] has at least one glyph with a bounding box.
  static bool _hasText(PageText text) {
    for (var i = 0; i < text.charCount; i++) {
      if (text.charBox(i) != null) return true;
    }
    return false;
  }

  AnnotationCommand? _commit(
    AnnotationTool tool,
    ToolPreset preset,
    int page,
    PageText text,
    List<PdfPoint> points,
  ) {
    final kind = markupKindOf(tool)!;
    final range = _rangeIn(text, points);
    if (range == null) return null;
    final markup = markupOver(
      text,
      range.$1,
      range.$2,
      kind: kind,
      preset: preset,
      author: tools.author,
      modified: _clock(),
    );
    return markup == null
        ? null
        : addMarkup(markup, text, reader.annotations.page(page).values);
  }

  /// An area highlight over the rectangle of [points]' first and last,
  /// or null when it has no area.
  TextMarkup? _areaMarkup(ToolPreset preset, int page, List<PdfPoint> points) {
    final rect = _areaRect(points);
    if (rect == null) return null;
    return TextMarkup(
      id: DoxaMarker.newId(),
      pageIndex: page,
      kind: MarkupKind.highlight,
      quads: [PdfQuad.fromRect(rect)],
      area: true,
      color: preset.colour & 0xFFFFFF,
      opacity: preset.opacity,
      author: tools.author,
      modified: _clock(),
      byDoxa: true,
    );
  }

  /// The rectangle between [points]' first and last, in user space; null
  /// when it is thinner than a point.
  static PdfRect? _areaRect(List<PdfPoint> points) {
    if (points.length < 2) return null;
    final a = points.first, b = points.last;
    final rect = PdfRect(
      math.min(a.x, b.x),
      math.min(a.y, b.y),
      math.max(a.x, b.x),
      math.max(a.y, b.y),
    );
    if (rect.right - rect.left < 1 || rect.top - rect.bottom < 1) return null;
    return rect;
  }

  /// Previews the rectangle the highlighter will mark.
  void _previewArea() {
    final page = _page;
    final rect = _areaRect(_points);
    if (page == null || !_moved || rect == null) return;
    _previewed = true;
    reader.setHighlights(HighlightLayer.draft, {
      page: [rect],
    });
  }

  void _addPoint(Offset position) {
    final page = _page;
    if (page == null) return;
    final user = reader.userPoint(page, reader.toDocument(position));
    if (user == null) return;
    if (_points.isNotEmpty && _points.last == user) return;
    _points.add(user);
  }

  /// Previews the words the tool will mark.
  void _updateRange() {
    final text = _text, page = _page;
    if (page == null) return;
    if (text == null) return _tracePreview('no text yet');
    if (!_moved) return _tracePreview('not moved past the slop');
    final range = _rangeIn(text, _points);
    if (range == null) {
      return _tracePreview(
        _points.isEmpty ? 'no point on the page' : 'start not on text',
      );
    }
    _tracePreview('shown, chars ${range.$1}..${range.$2}');
    _previewed = true;
    final (first, last) = range;
    reader.setHighlights(HighlightLayer.draft, {
      page: lineRects(text, first, last - first + 1),
    });
  }

  /// Whole words from the char at the first point to the one nearest the
  /// last, or null when the drag did not start on text.
  (int, int)? _rangeIn(PageText text, List<PdfPoint> points) {
    if (points.isEmpty) return null;
    final anchor = closestChar(text, points.first, maxDistance: 12);
    if (anchor == null) return null;
    final end = closestChar(text, points.last) ?? anchor;
    final (startFirst, startLast) = wordAround(text, anchor);
    final (endFirst, endLast) = wordAround(text, end);
    return end >= anchor ? (startFirst, endLast) : (endFirst, startLast);
  }

  DateTime _started = DateTime.now();
  String? _lastPreview;

  /// Traces the preview's state when it changes, not on every sample.
  void _tracePreview(String state) {
    final key = state.startsWith('shown') ? 'shown' : state;
    if (key == _lastPreview) return;
    _lastPreview = key;
    _trace(
      'preview: $state at ${DateTime.now().difference(_started).inMilliseconds}'
      ' ms, ${_points.length} points',
    );
  }

  void _clearPreview() {
    if (_previewed) reader.setHighlights(HighlightLayer.draft, const {});
  }

  void _reset() {
    _tool = null;
    _preset = null;
    _page = null;
    _text = null;
    _loading = null;
    _moved = false;
    _previewed = false;
    _area = false;
    _points.clear();
    _from = Offset.zero;
  }
}
