// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:doxa_core/doxa_core.dart';
import 'package:flutter/gestures.dart';

import '../reader/reader_controller.dart';
import '../reader/reader_view.dart';
import 'annotation_tools.dart';
import 'shape_building.dart';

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

  ToolPreset? _preset;
  int? _page;
  Offset _from = Offset.zero;
  PdfPoint? _anchor;
  bool _moved = false;
  String _id = '';

  @override
  bool accepts(PointerDeviceKind kind) =>
      tools.active?.kind == ToolKind.shape &&
      // PolylineInput draws those.
      tools.preset(AnnotationTool.shape)?.shape != ShapeChoice.polyline &&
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
    reader.liveShape.value = shapeBetween(
      preset,
      page,
      anchor,
      user,
      id: _id,
      author: tools.author,
      modified: _clock(),
    );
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
}
