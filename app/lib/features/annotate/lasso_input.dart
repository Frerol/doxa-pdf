// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_ink/doxa_ink.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';

import '../reader/annotation_layer.dart';
import '../reader/reader_controller.dart';
import '../reader/reader_view.dart';
import 'annotation_tools.dart';

/// Snaps a rotation delta to the nearest 45° step within 6° of it.
double snapRotation(double radians) {
  const step = math.pi / 4;
  const tolerance = 6 * math.pi / 180;
  final nearest = (radians / step).round() * step;
  return radians >= nearest - tolerance && radians <= nearest + tolerance
      ? nearest
      : radians;
}

/// The ink a lasso selected on [page], as it is now, and its box: four
/// corners in PDF user space, turned with the selection.
typedef LassoSelection = ({
  int page,
  List<InkAnnotation> annotations,
  List<PdfPoint> box,
});

/// Where a long press offers to paste ([LassoInput.pasteAt]).
typedef PasteTarget = ({int page, PdfPoint point});

enum _Drag { lasso, move, resize, rotate, tap }

/// What the lasso does on the page (FR-INK-008, `05-ux-design.md` §7,
/// "Lasso"). It selects Doxa's ink only; text markup belongs to its text.
///
/// - A drag outside the selection draws a lasso; the ink at least half
///   inside it is selected, with a box around it.
/// - A drag inside the box moves the selection, from a corner resizes it
///   (the opposite corner stays) and from the handle above it rotates it
///   about its centre. Each drag is one undo step; meanwhile the ink moves
///   on the live layer.
/// - A tap outside the box clears the selection.
/// - A long press on an empty spot, after a copy, offers to paste there.
///
/// With no tool chosen, or the select tool, it takes the stylus to select
/// (#280): a tap goes
/// to [onTap], which selects the annotation there (ink with [select]), and
/// a tap on nothing clears the selection; the box's handles work as with
/// the lasso, but a drag elsewhere draws nothing.
final class LassoInput implements PageInput {
  LassoInput({
    required this.reader,
    required this.tools,
    required this.apply,
    this.onTap,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final ReaderController reader;
  final AnnotationTools tools;
  final Future<void> Function(AnnotationCommand)? Function() apply;
  final DateTime Function() _clock;

  /// Selects the annotation at a position of the view, if any; whether
  /// there was one.
  final Future<bool> Function(Offset position)? onTap;

  /// The current selection, for the lasso's menu.
  final selection = ValueNotifier<LassoSelection?>(null);

  /// Where a long press offers to paste, or null.
  final pasteAt = ValueNotifier<PasteTarget?>(null);

  /// Whether a drag is under way: the menu hides meanwhile.
  final dragging = ValueNotifier<bool>(false);

  /// How long the stylus rests before a press is long.
  static const longPress = Duration(milliseconds: 500);

  /// How close to a handle a press takes it, in logical pixels.
  static const handleReach = 24.0;

  _Drag? _drag;
  int? _page;
  PdfPoint _anchor = const PdfPoint(0, 0);
  Offset _from = Offset.zero;
  bool _moved = false;
  final _path = <PdfPoint>[];
  Timer? _press;
  int _corner = 0;
  PdfAffine _delta = const PdfAffine.identity();

  @override
  bool accepts(PointerDeviceKind kind) {
    if (apply() == null) return false;
    return switch (tools.active) {
      AnnotationTool.lasso =>
        kind == PointerDeviceKind.stylus || kind == PointerDeviceKind.mouse,
      // The mouse keeps panning; it selects with a click, as a finger.
      null || AnnotationTool.select =>
        onTap != null && kind == PointerDeviceKind.stylus,
      _ => false,
    };
  }

  @override
  void start(PageSample sample, PointerDeviceKind kind) {
    _reset();
    pasteAt.value = null;
    final layout = reader.layout;
    if (layout == null || layout.pageCount == 0) return;
    final document = reader.toDocument(sample.position);
    final page = layout.pageAt(document);
    final point = reader.userPoint(page, document);
    if (point == null) return;
    _page = page;
    _anchor = point;
    _from = sample.position;
    final current = selection.value;
    if (current != null && current.page == page) {
      final drag = _handleAt(current, sample.position, point);
      if (drag != null) {
        _drag = drag;
        dragging.value = true;
        reader.hideAnnotations(page, {
          for (final a in current.annotations) a.id,
        });
        _show(current.annotations, current.box);
        return;
      }
    }
    if (tools.active != AnnotationTool.lasso) {
      _drag = _Drag.tap;
      return;
    }
    _clearSelection();
    _drag = _Drag.lasso;
    _path.add(point);
    _press = Timer(longPress, () {
      if (_moved || tools.clipboard.isEmpty || _page != page) return;
      pasteAt.value = (page: page, point: point);
      _reset();
    });
  }

  @override
  void update(PageSample sample) {
    final page = _page, drag = _drag;
    if (page == null || drag == null) return;
    if ((sample.position - _from).distance > kTouchSlop) {
      _moved = true;
      _press?.cancel();
    }
    if (drag == _Drag.tap) return;
    final point = reader.userPoint(page, reader.toDocument(sample.position));
    if (point == null) return;
    if (drag == _Drag.lasso) {
      if (_path.last != point) _path.add(point);
      if (_moved) {
        reader.lassoOverlay.value = (
          page: page,
          path: List.of(_path),
          box: null,
          moving: const [],
        );
      }
      return;
    }
    final current = selection.value!;
    _delta = _transform(drag, current.box, point);
    _show([
      for (final a in current.annotations) _apply(a, _delta),
    ], current.box.map(_delta.apply).toList());
  }

  @override
  void end() {
    final page = _page, drag = _drag;
    _press?.cancel();
    if (page == null || drag == null) return _reset();
    if (drag == _Drag.tap) {
      final (moved, at) = (_moved, _from);
      _reset();
      if (moved) return;
      unawaited(
        onTap!(at).then((selected) {
          if (!selected) _clearSelection();
        }),
      );
      return;
    }
    if (drag == _Drag.lasso) {
      final path = List.of(_path);
      final moved = _moved;
      _reset();
      reader.lassoOverlay.value = null;
      if (moved && path.length > 2) _select(page, path);
      return;
    }
    final current = selection.value!;
    final delta = _delta;
    final moved = _moved;
    final after = [for (final a in current.annotations) _apply(a, delta)];
    final box = current.box.map(delta.apply).toList();
    _reset();
    final record = apply();
    if (!moved || record == null || delta == const PdfAffine.identity()) {
      _restore(current);
      return;
    }
    final now = _clock();
    final changed = [for (final a in after) a.copyWith(modified: now)];
    selection.value = (page: page, annotations: changed, box: box);
    unawaited(
      record(
        CommandGroup([
          for (final (i, before) in current.annotations.indexed)
            UpdateAnnotation(before: before, after: changed[i]),
        ]),
      ).whenComplete(() {
        // The page draws the ink again once it holds the new geometry.
        reader.hideAnnotations(page, const {});
        _showSelection();
      }),
    );
  }

  @override
  void cancel() {
    final current = selection.value;
    final dragged = _drag != null && _drag != _Drag.lasso && _drag != _Drag.tap;
    _reset();
    if (dragged && current != null) {
      _restore(current);
    } else {
      reader.lassoOverlay.value = null;
      _showSelection();
    }
  }

  /// Selects Doxa's ink on [page] at least half inside [path].
  void _select(int page, List<PdfPoint> path) {
    final chosen = [
      for (final a in reader.annotations.page(page).values)
        if (a is InkAnnotation && a.byDoxa && !a.isHidden && !a.isLocked)
          if (lassoSelects(path, [for (final s in a.strokes) ...s.points])) a,
    ];
    select(page, chosen);
  }

  /// Selects [annotations] (just pasted or changed) with a box around them.
  void select(int page, List<InkAnnotation> annotations) {
    if (annotations.isEmpty) return _clearSelection();
    var rect = annotations.first.rect;
    for (final a in annotations.skip(1)) {
      rect = PdfRect(
        math.min(rect.left, a.rect.left),
        math.min(rect.bottom, a.rect.bottom),
        math.max(rect.right, a.rect.right),
        math.max(rect.top, a.rect.top),
      );
    }
    selection.value = (
      page: page,
      annotations: annotations,
      box: [
        PdfPoint(rect.left, rect.top),
        PdfPoint(rect.right, rect.top),
        PdfPoint(rect.right, rect.bottom),
        PdfPoint(rect.left, rect.bottom),
      ],
    );
    _showSelection();
  }

  /// Clears the selection and what the lasso shows.
  void clear() {
    _reset();
    pasteAt.value = null;
    _clearSelection();
  }

  void _clearSelection() {
    if (selection.value != null) selection.value = null;
    reader.lassoOverlay.value = null;
  }

  void _showSelection() {
    final current = selection.value;
    reader.lassoOverlay.value = current == null
        ? null
        : (
            page: current.page,
            path: const [],
            box: current.box,
            moving: const [],
          );
  }

  void _show(List<Annotation> moving, List<PdfPoint> box) {
    reader.lassoOverlay.value = (
      page: _page!,
      path: const [],
      box: box,
      moving: moving,
    );
  }

  void _restore(LassoSelection current) {
    reader.hideAnnotations(current.page, const {});
    _showSelection();
  }

  /// Which part of [current]'s box is under [screen] ([user] on the page).
  _Drag? _handleAt(LassoSelection current, Offset screen, PdfPoint user) {
    final corners = [for (final p in current.box) _screen(current.page, p)];
    if (corners.contains(null)) return null;
    final points = corners.cast<Offset>();
    if ((lassoRotateHandle(points) - screen).distance <= handleReach) {
      return _Drag.rotate;
    }
    for (final (i, c) in points.indexed) {
      if ((c - screen).distance <= handleReach) {
        _corner = i;
        return _Drag.resize;
      }
    }
    return polygonContains(current.box, user) ? _Drag.move : null;
  }

  Offset? _screen(int page, PdfPoint p) {
    final rect = reader.documentRect(page, PdfRect(p.x, p.y, p.x, p.y));
    return rect == null ? null : (rect.topLeft - reader.offset) * reader.zoom;
  }

  /// The transform a [drag] from [_anchor] to [point] makes of [box].
  PdfAffine _transform(_Drag drag, List<PdfPoint> box, PdfPoint point) {
    switch (drag) {
      case _Drag.move:
        return PdfAffine.translation(point.x - _anchor.x, point.y - _anchor.y);
      case _Drag.resize:
        final fixed = box[(_corner + 2) % 4];
        final grabbed = box[_corner];
        final was = _distance(fixed, grabbed);
        if (was == 0) return const PdfAffine.identity();
        final scale = math.max(0.1, _distance(fixed, point) / was);
        return PdfAffine.scaling(scale, scale, fixed);
      case _Drag.rotate:
        final centre = PdfPoint(
          box.map((p) => p.x).reduce((a, b) => a + b) / 4,
          box.map((p) => p.y).reduce((a, b) => a + b) / 4,
        );
        final angle =
            math.atan2(point.y - centre.y, point.x - centre.x) -
            math.atan2(_anchor.y - centre.y, _anchor.x - centre.x);
        if (!tools.lassoRotationSnap) {
          return PdfAffine.rotation(angle, centre);
        }
        // Snap the selection's orientation, not this drag's turn: after a
        // free turn, it still sticks at 0°, 45°, 90°… The box's top edge
        // (corners 0 to 1) gives the orientation; it starts level.
        final heading = math.atan2(box[1].y - box[0].y, box[1].x - box[0].x);
        return PdfAffine.rotation(
          snapRotation(heading + angle) - heading,
          centre,
        );
      case _Drag.lasso || _Drag.tap:
        return const PdfAffine.identity();
    }
  }

  static double _distance(PdfPoint a, PdfPoint b) =>
      math.sqrt(math.pow(a.x - b.x, 2) + math.pow(a.y - b.y, 2));

  static InkAnnotation _apply(InkAnnotation ink, PdfAffine m) =>
      transformAnnotation(ink, m) as InkAnnotation;

  void _reset() {
    _press?.cancel();
    _press = null;
    _drag = null;
    _page = null;
    _moved = false;
    _path.clear();
    _delta = const PdfAffine.identity();
    if (dragging.value) dragging.value = false;
  }

  void dispose() {
    _press?.cancel();
    selection.dispose();
    pasteAt.dispose();
    dragging.dispose();
  }
}
