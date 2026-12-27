// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';
import 'package:flutter/gestures.dart';

import '../reader/reader_controller.dart';
import '../reader/reader_view.dart';
import 'annotation_tools.dart';

/// The shape tool (FR-NOTE-004): a drag draws the preset's shape from where
/// it starts to where it ends, shown live, in one undo step. A line or an
/// arrow points at the end; a rectangle or an ellipse has its outline
/// through both corners. The shape stays on its page. A tap draws nothing:
/// it goes to [onTap], which selects the annotation there.
///
/// It takes the stylus and the mouse: a finger never annotates (maintainer
/// decision 2026-11-28).
final class ShapeInput implements PageInput {
  ShapeInput({
    required this.reader,
    required this.tools,
    required this.apply,
    this.onTap,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final ReaderController reader;
  final AnnotationTools tools;

  /// Records a command, or null when the document cannot take edits.
  final Future<void> Function(AnnotationCommand)? Function() apply;
  final DateTime Function() _clock;

  /// Selects the annotation at a position of the view, if any.
  final Future<bool> Function(Offset position)? onTap;

  /// How far, in logical pixels, the pointer must go to draw: less than a
  /// finger's slop, as a pen can draw a small shape.
  static const minDrag = 4.0;

  /// The smallest side of a rectangle or ellipse, and length of a line, in
  /// PDF points.
  static const minSize = 1.0;

  ToolPreset? _preset;
  int? _page;
  Offset _from = Offset.zero;
  PdfPoint? _anchor;
  bool _moved = false;
  String _id = '';

  @override
  bool accepts(PointerDeviceKind kind) =>
      tools.active?.kind == ToolKind.shape &&
      (kind == PointerDeviceKind.stylus || kind == PointerDeviceKind.mouse) &&
      apply() != null;

  @override
  void start(PageSample sample, PointerDeviceKind kind) {
    cancel();
    final layout = reader.layout;
    if (layout == null || layout.pageCount == 0) return;
    final point = reader.toDocument(sample.position);
    final page = layout.pageAt(point);
    if (!layout.pageRect(page).contains(point)) return;
    _anchor = reader.userPoint(page, point);
    if (_anchor == null) return;
    _page = page;
    _preset = tools.preset(AnnotationTool.shape);
    _from = sample.position;
    _id = DoxaMarker.newId();
  }

  @override
  void update(PageSample sample) {
    final page = _page, anchor = _anchor, preset = _preset;
    if (page == null || anchor == null || preset == null) return;
    if ((sample.position - _from).distance >= minDrag) _moved = true;
    final sheet = reader.layout?.pageRect(page);
    if (!_moved || sheet == null) return;
    final point = reader.toDocument(sample.position);
    final user = reader.userPoint(
      page,
      Offset(
        point.dx.clamp(sheet.left, sheet.right),
        point.dy.clamp(sheet.top, sheet.bottom),
      ),
    );
    if (user == null) return;
    reader.liveShape.value = _shape(preset, page, anchor, user);
  }

  @override
  void end() {
    final shape = _page == null ? null : reader.liveShape.value;
    final tapped = _page != null && !_moved;
    _reset();
    if (tapped) {
      if (onTap case final onTap?) unawaited(onTap(_from));
      return;
    }
    final record = apply();
    if (shape == null || record == null) {
      reader.liveShape.value = null;
      return;
    }
    // The live shape stays until the page draws the one that replaces it.
    unawaited(
      record(AddAnnotations([shape])).whenComplete(() {
        if (identical(reader.liveShape.value, shape)) {
          reader.liveShape.value = null;
        }
      }),
    );
  }

  @override
  void cancel() {
    _reset();
    reader.liveShape.value = null;
  }

  void _reset() {
    _preset = null;
    _page = null;
    _anchor = null;
    _moved = false;
  }

  /// The preset's shape from [a] to [b], or null while it is too small.
  Annotation? _shape(ToolPreset preset, int page, PdfPoint a, PdfPoint b) {
    final dx = (b.x - a.x).abs(), dy = (b.y - a.y).abs();
    final colour = preset.colour & 0xFFFFFF;
    if (!preset.shape.closed) {
      if (math.sqrt(dx * dx + dy * dy) < minSize) return null;
      return InkAnnotation(
        id: _id,
        pageIndex: page,
        strokes: [
          InkStroke([a, b]),
        ],
        width: preset.width,
        lineStyle: preset.lineStyle,
        shape: preset.shape == ShapeChoice.arrow
            ? InkShape.arrow
            : InkShape.line,
        color: colour,
        opacity: preset.opacity,
        author: tools.author,
        modified: _clock(),
        byDoxa: true,
      );
    }
    if (dx < minSize || dy < minSize) return null;
    // The outline is drawn inside /Rect: half its width further out puts
    // its middle under the pen.
    final out = preset.width / 2;
    return ShapeAnnotation(
      id: _id,
      pageIndex: page,
      kind: preset.shape == ShapeChoice.rectangle
          ? ShapeKind.rectangle
          : ShapeKind.ellipse,
      rect: PdfRect(
        math.min(a.x, b.x) - out,
        math.min(a.y, b.y) - out,
        math.max(a.x, b.x) + out,
        math.max(a.y, b.y) + out,
      ),
      width: preset.width,
      fill: switch (preset.fill) {
        final fill? => fill & 0xFFFFFF,
        null => null,
      },
      lineStyle: preset.lineStyle,
      color: colour,
      opacity: preset.opacity,
      author: tools.author,
      modified: _clock(),
      byDoxa: true,
    );
  }
}
