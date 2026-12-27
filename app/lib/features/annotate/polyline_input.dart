// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';
import 'package:flutter/gestures.dart';

import '../reader/reader_controller.dart';
import '../reader/reader_view.dart';
import 'annotation_tools.dart';
import 'shape_building.dart';

/// The shape tool's polyline (FR-NOTE-013): each press adds a corner where
/// it lifts, so a drag shows the segment first. A press on the last corner
/// finishes the line, one on the first corner closes it into a polygon. The
/// whole is one undo step; until then, undo takes back a corner.
///
/// Anything that leaves the line behind keeps what is drawn: another tool or
/// shape, a corner on another page, and closing the document ([take]).
final class PolylineInput implements PageInput {
  PolylineInput({
    required this.reader,
    required this.tools,
    required this.apply,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    tools.addListener(_onTools);
  }

  final ReaderController reader;
  final AnnotationTools tools;

  /// Records a command, or null when the document cannot take edits.
  final Future<void> Function(AnnotationCommand)? Function() apply;
  final DateTime Function() _clock;

  /// How near the first or the last corner a press must lift to end the
  /// line, in logical pixels.
  static const cornerReach = 14.0;

  /// How far a press must go to be a drag, in logical pixels.
  static const minDrag = 4.0;

  final _corners = <PdfPoint>[];

  /// The polyline's own style, also once another shape is chosen.
  late ToolPreset _style;
  int _page = 0;
  String _id = '';

  /// The press under way: where it began, on the screen and on the page,
  /// and where it is now.
  ({Offset from, PdfPoint start, PdfPoint at, bool moved})? _press;

  bool get _chosen =>
      tools.active == AnnotationTool.shape &&
      tools.preset(AnnotationTool.shape)?.shape == ShapeChoice.polyline;

  @override
  bool accepts(PointerDeviceKind kind) =>
      _chosen &&
      (kind == PointerDeviceKind.stylus || kind == PointerDeviceKind.mouse) &&
      apply() != null;

  @override
  void start(PageSample sample, PointerDeviceKind kind) {
    _press = null;
    final layout = reader.layout;
    if (layout == null || layout.pageCount == 0) return;
    final point = reader.toDocument(sample.position);
    final page = layout.pageAt(point);
    if (!layout.pageRect(page).contains(point)) return;
    if (page != _page) unawaited(finish());
    final at = reader.userPoint(page, point);
    if (at == null) return;
    if (_corners.isEmpty) {
      _page = page;
      _style = tools.preset(AnnotationTool.shape)!;
      _id = DoxaMarker.newId();
    }
    _press = (from: sample.position, start: at, at: at, moved: false);
    _show();
  }

  @override
  void update(PageSample sample) {
    final press = _press, sheet = reader.layout?.pageRect(_page);
    if (press == null || sheet == null) return;
    final moved =
        press.moved || (sample.position - press.from).distance >= minDrag;
    if (!moved) return;
    final point = reader.toDocument(sample.position);
    final at = reader.userPoint(
      _page,
      Offset(
        point.dx.clamp(sheet.left, sheet.right),
        point.dy.clamp(sheet.top, sheet.bottom),
      ),
    );
    if (at == null) return;
    _press = (from: press.from, start: press.start, at: at, moved: true);
    _show();
  }

  @override
  void end() {
    if (_press == null) return;
    final (:corners, :closed, :done) = _pressed();
    _press = null;
    // Only a new corner changes the list, which may be the one returned.
    if (!done) _corners.addAll(corners.sublist(_corners.length));
    done ? unawaited(_commit(closed: closed)) : _show();
  }

  /// Drops the press under way; the corners before it stay.
  @override
  void cancel() {
    if (_press == null) return;
    _press = null;
    _show();
  }

  /// Takes back the last corner. False when no line is being drawn.
  bool undoCorner() {
    if (_corners.isEmpty) return false;
    _press = null;
    _corners.removeLast();
    _show();
    return true;
  }

  /// Ends the line with the corners it has; one corner is no line. Done once
  /// it is recorded.
  Future<void> finish() {
    _press = null;
    return _corners.isEmpty ? Future.value() : _commit(closed: false);
  }

  /// Stops drawing and gives the command that keeps the line, if there is
  /// one, for a caller that must record it later.
  AnnotationCommand? take() {
    _press = null;
    final shape = _corners.length < 2 || apply() == null
        ? null
        : _shape(_corners, closed: false);
    _clear();
    return shape == null ? null : AddAnnotations([shape]);
  }

  void dispose() => tools.removeListener(_onTools);

  void _onTools() {
    if (_corners.isEmpty) return;
    // A new colour or width shows on the line at once.
    if (!_chosen) return unawaited(finish());
    _style = tools.preset(AnnotationTool.shape)!;
    _show();
  }

  /// The line if the press lifted now.
  ({List<PdfPoint> corners, bool closed, bool done}) _pressed() {
    final press = _press;
    if (press == null) return (corners: _corners, closed: false, done: false);
    if (_corners.isEmpty) {
      return (
        corners: [press.start, if (press.moved) press.at],
        closed: false,
        done: false,
      );
    }
    final reach = _reach(press.from);
    bool on(PdfPoint corner) => _distance(corner, press.at) <= reach;
    if (_corners.length >= 3 && on(_corners.first)) {
      return (corners: _corners, closed: true, done: true);
    }
    if (on(_corners.last)) {
      // On a single corner there is no line yet to finish.
      return (corners: _corners, closed: false, done: _corners.length >= 2);
    }
    return (corners: [..._corners, press.at], closed: false, done: false);
  }

  /// [cornerReach] in points of the page.
  double _reach(Offset position) {
    final a = reader.userPoint(_page, reader.toDocument(position));
    final b = reader.userPoint(
      _page,
      reader.toDocument(position + const Offset(cornerReach, 0)),
    );
    return a == null || b == null ? 0 : _distance(a, b);
  }

  static double _distance(PdfPoint a, PdfPoint b) =>
      math.sqrt(math.pow(a.x - b.x, 2) + math.pow(a.y - b.y, 2));

  void _show() {
    final (:corners, :closed, done: _) = _pressed();
    if (corners.isEmpty) return _clear();
    reader.liveCorners.value = (
      page: _page,
      first: corners.first,
      last: corners.last,
    );
    reader.liveShape.value = _shape(
      // One corner shows as a dot.
      corners.length == 1
          ? [
              corners.single,
              PdfPoint(corners.single.x + 0.01, corners.single.y),
            ]
          : corners,
      closed: closed,
    );
  }

  Annotation _shape(List<PdfPoint> corners, {required bool closed}) => inkShape(
    _style,
    _page,
    closed ? InkShape.polygon : InkShape.polyline,
    List.of(corners),
    id: _id,
    author: tools.author,
    modified: _clock(),
  );

  Future<void> _commit({required bool closed}) async {
    final record = apply();
    if (_corners.length < 2 || record == null) return _clear();
    final shape = _shape(_corners, closed: closed);
    _corners.clear();
    reader.liveCorners.value = null;
    // The live line stays until the page draws the one that replaces it.
    reader.liveShape.value = shape;
    try {
      await record(AddAnnotations([shape]));
    } finally {
      if (identical(reader.liveShape.value, shape)) {
        reader.liveShape.value = null;
      }
    }
  }

  void _clear() {
    _corners.clear();
    reader.liveCorners.value = null;
    reader.liveShape.value = null;
  }
}
