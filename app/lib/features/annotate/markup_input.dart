// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_ink/doxa_ink.dart';
import 'package:flutter/gestures.dart';

import '../reader/annotation_layer.dart';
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
    modified: modified ?? DateTime.now(),
    byDoxa: true,
  );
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

/// What a text markup tool does on the page (FR-MARK-003, FR-MARK-004,
/// FR-MARK-013, `docs/plan/05-ux-design.md` §7).
///
/// - Underline, strikeout and squiggly mark the words from where the drag
///   started to where it is, in reading order, on that page.
/// - The smart highlighter draws a stroke. One that runs along text
///   becomes a highlight over the words it covers (`snapStrokeToText`);
///   anything else stays a highlighter ink stroke.
///
/// The tool stays active afterwards and the new markup is not selected, so
/// passages can be marked one after another.
final class MarkupInput implements PageInput {
  MarkupInput({
    required this.reader,
    required this.tools,
    required this.apply,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final ReaderController reader;
  final AnnotationTools tools;

  /// Records a command in the annotation session, or null when the
  /// document cannot be annotated (read-only, not ready).
  final Future<void> Function(AnnotationCommand)? Function() apply;
  final DateTime Function() _clock;

  AnnotationTool? _tool;
  ToolPreset? _preset;
  int? _page;
  PageText? _text;
  Future<PageText?>? _loading;
  Offset _from = Offset.zero;
  bool _moved = false;
  bool _previewed = false;
  final _points = <PdfPoint>[];

  /// A markup tool with a session to record in. The stylus always marks;
  /// a finger or a mouse only with the stylus-only switch off (FR-INK-006).
  @override
  bool accepts(PointerDeviceKind kind) {
    final tool = tools.active;
    if (tool == null || tool.kind != ToolKind.markup || apply() == null) {
      return false;
    }
    return switch (kind) {
      PointerDeviceKind.stylus || PointerDeviceKind.invertedStylus => true,
      PointerDeviceKind.touch || PointerDeviceKind.mouse => !tools.stylusOnly,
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
    _preset = tools.preset(tool);
    _page = page;
    _from = position;
    final loading = _loading = _load(page);
    unawaited(
      loading.then((text) {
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
    _updateRange();
  }

  @override
  void end() {
    final page = _page, tool = _tool, preset = _preset;
    final loading = _loading;
    final points = List.of(_points);
    final moved = _moved;
    _clearPreview();
    _reset();
    if (page == null || tool == null || preset == null || !moved) return;
    unawaited(() async {
      final text = await loading;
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

  AnnotationCommand? _commit(
    AnnotationTool tool,
    ToolPreset preset,
    int page,
    PageText? text,
    List<PdfPoint> points,
  ) {
    final kind = markupKindOf(tool)!;
    if (tool == AnnotationTool.smartHighlighter) {
      if (points.length < 2) return null;
      final stroke = InkStroke(points);
      if (text != null) {
        final snap = snapStrokeToText(stroke, [
          for (var i = 0; i < text.charCount; i++) text.charBox(i),
        ]);
        if (snap != null && snap.endExclusive > snap.start) {
          final (first, _) = wordAround(text, snap.start);
          final (_, last) = wordAround(text, snap.endExclusive - 1);
          final markup = markupOver(
            text,
            first,
            last,
            kind: kind,
            preset: preset,
            modified: _clock(),
          );
          if (markup != null) return AddAnnotations([markup]);
        }
      }
      return AddAnnotations([
        InkAnnotation(
          id: DoxaMarker.newId(),
          pageIndex: page,
          strokes: [stroke],
          width: preset.width,
          tool: InkTool.highlighter,
          color: preset.colour & 0xFFFFFF,
          opacity: preset.opacity,
          modified: _clock(),
          byDoxa: true,
        ),
      ]);
    }
    if (text == null) return null;
    final range = _rangeIn(text, points);
    if (range == null) return null;
    final markup = markupOver(
      text,
      range.$1,
      range.$2,
      kind: kind,
      preset: preset,
      modified: _clock(),
    );
    return markup == null ? null : AddAnnotations([markup]);
  }

  void _addPoint(Offset position) {
    final page = _page;
    if (page == null) return;
    final user = reader.userPoint(page, reader.toDocument(position));
    if (user == null) return;
    if (_points.isNotEmpty && _points.last == user) return;
    _points.add(user);
    if (_tool == AnnotationTool.smartHighlighter && _moved) {
      final preset = _preset!;
      reader.liveStroke.value = LiveStroke(
        pageIndex: page,
        points: List.of(_points),
        width: preset.width,
        tool: InkTool.highlighter,
        color: preset.colour & 0xFFFFFF,
        opacity: preset.opacity,
      );
    }
  }

  /// Underline, strikeout and squiggly preview the words they will mark.
  void _updateRange() {
    final text = _text, page = _page;
    if (text == null ||
        page == null ||
        _tool == AnnotationTool.smartHighlighter) {
      return;
    }
    if (!_moved) return;
    final range = _rangeIn(text, _points);
    if (range == null) return;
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

  void _clearPreview() {
    if (_previewed) reader.setHighlights(HighlightLayer.draft, const {});
    if (reader.liveStroke.value != null) reader.liveStroke.value = null;
  }

  void _reset() {
    _tool = null;
    _preset = null;
    _page = null;
    _text = null;
    _loading = null;
    _moved = false;
    _previewed = false;
    _points.clear();
    _from = Offset.zero;
  }
}
