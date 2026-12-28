// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/painting.dart';

import '../reader/reader_controller.dart';
import '../reader/reader_view.dart';
import 'annotation_tools.dart';
import 'text_box_editing.dart';

/// The text box tool (FR-NOTE-003): a tap starts a box there and opens the
/// keyboard, a drag also sets its width. A tap on something already on the
/// page goes to [onTap] first.
///
/// It takes the stylus and the mouse. A finger tap comes through the page's
/// tap ([placeAt]), so a finger drag still scrolls, as for the note tool.
final class TextBoxInput implements PageInput {
  TextBoxInput({
    required this.reader,
    required this.tools,
    required this.editing,
    required this.onTap,
  });

  final ReaderController reader;
  final AnnotationTools tools;
  final TextBoxEditing editing;

  /// Selects what is under a tap, closes what is open, or starts a box.
  final Future<bool> Function(Offset position) onTap;

  Offset? _from;
  Offset? _to;

  @override
  bool accepts(PointerDeviceKind kind) =>
      tools.active?.kind == ToolKind.textBox &&
      editing.apply() != null &&
      (kind == PointerDeviceKind.stylus || kind == PointerDeviceKind.mouse);

  @override
  void start(PageSample sample, PointerDeviceKind kind) {
    _from = sample.position;
    _to = null;
  }

  @override
  void update(PageSample sample) {
    final from = _from;
    if (from == null) return;
    if (_to == null && (sample.position - from).distance <= kTouchSlop) return;
    // What was typed in another box is kept before a new one shows.
    if (_to == null) editing.finish();
    _to = sample.position;
    final box = _dragged(from, sample.position);
    final preset = tools.preset(AnnotationTool.textBox)!;
    reader.liveShape.value = box == null
        ? null
        : ShapeAnnotation(
            id: 'text-box',
            pageIndex: box.page,
            kind: ShapeKind.rectangle,
            rect: textBoxRect(
              box.corner,
              box.rotation,
              box.width,
              _lineHeight(preset.fontSize),
            ),
            width: 1 / reader.zoom,
            color: preset.colour & 0xFFFFFF,
          );
  }

  @override
  void end() {
    final from = _from, to = _to;
    cancel();
    if (from == null) return;
    if (to == null) {
      unawaited(onTap(from));
      return;
    }
    final box = _dragged(from, to);
    if (box == null) return;
    editing.create(
      box.page,
      box.corner,
      rotation: box.rotation,
      width: box.width,
    );
  }

  @override
  void cancel() {
    if (_to != null) reader.liveShape.value = null;
    _from = _to = null;
  }

  static double _lineHeight(double fontSize) =>
      1.4 * fontSize + 2 * textBoxPadding;

  /// Starts a box whose first line is at [position] (view coordinates);
  /// whether there was a page there to take it.
  bool placeAt(Offset position) {
    final frame = _frameAt(reader.toDocument(position));
    if (frame == null) return false;
    final size = tools.preset(AnnotationTool.textBox)!.fontSize;
    // The caret appears under the tap, and near the page's edge there is
    // still room for a few letters.
    final sheet = frame.sheet;
    final at = reader.toDocument(position);
    final room = math.min(6 * size * frame.scale, sheet.width);
    final corner = reader.userPoint(
      frame.page,
      Offset(
        math.max(
          sheet.left,
          math.min(at.dx - textBoxPadding * frame.scale, sheet.right - room),
        ),
        math.max(sheet.top, at.dy - _lineHeight(size) / 2 * frame.scale),
      ),
    );
    if (corner == null) return false;
    editing.create(frame.page, corner, rotation: frame.rotation);
    return true;
  }

  /// The box a drag between two view positions gives.
  ({int page, PdfPoint corner, int rotation, double width})? _dragged(
    Offset from,
    Offset to,
  ) {
    final start = reader.toDocument(from);
    final frame = _frameAt(start);
    if (frame == null) return null;
    final sheet = frame.sheet;
    final end = reader.toDocument(to);
    final left = math.max(sheet.left, math.min(start.dx, end.dx));
    final right = math.min(sheet.right, math.max(start.dx, end.dx));
    final corner = reader.userPoint(
      frame.page,
      Offset(left, math.max(sheet.top, math.min(start.dy, end.dy))),
    );
    if (corner == null) return null;
    final size = tools.preset(AnnotationTool.textBox)!.fontSize;
    return (
      page: frame.page,
      corner: corner,
      rotation: frame.rotation,
      width: math.max(
        (right - left) / frame.scale,
        TextBoxEditing.minWidth(size),
      ),
    );
  }

  /// The page at [point] (document units), the quarter turns that make text
  /// upright on it, and its document units per point.
  ({int page, Rect sheet, int rotation, double scale})? _frameAt(Offset point) {
    final layout = reader.layout;
    if (layout == null) return null;
    final page = layout.pageAt(point);
    final sheet = layout.pageRect(page);
    if (!sheet.contains(point)) return null;
    final a = reader.userPoint(page, sheet.topLeft);
    final b = reader.userPoint(page, sheet.topRight);
    if (a == null || b == null) return null;
    final dx = b.x - a.x, dy = b.y - a.y;
    final length = math.sqrt(dx * dx + dy * dy);
    if (length == 0) return null;
    return (
      page: page,
      sheet: sheet,
      rotation: (math.atan2(dy, dx) / (math.pi / 2)).round() % 4,
      scale: sheet.width / length,
    );
  }
}
