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
import 'annotation_at.dart' show shapeOutline;
import 'annotation_tools.dart';

/// How near an angle must be to a 45° step to take it, in radians (3°), so
/// that a slight slant is still possible (maintainer decision 2026-12-27).
const snapTolerance = math.pi / 60;

/// Snaps an angle, of a selection being turned or of a line, to the nearest
/// 45° step within [snapTolerance] of it.
double snapRotation(double radians) {
  const step = math.pi / 4;
  final nearest = (radians / step).round() * step;
  return radians >= nearest - snapTolerance &&
          radians <= nearest + snapTolerance
      ? nearest
      : radians;
}

/// The ink and notes a lasso selected on [page], as they are now, and
/// their box: four corners in PDF user space, turned with the selection.
typedef LassoSelection = ({
  int page,
  List<Annotation> annotations,
  List<PdfPoint> box,
});

/// What the lasso can select: Doxa's ink, sticky notes, stamps, text boxes
/// and shapes that are shown and not locked (`05-ux-design.md` §7, "Lasso").
bool lassoCanSelect(Annotation a) =>
    (a is InkAnnotation ||
        a is TextNote ||
        a is StampAnnotation ||
        a is TextBoxAnnotation ||
        a is ShapeAnnotation) &&
    a.byDoxa &&
    !a.isHidden &&
    !a.isLocked;

/// [annotation] changed by the user at [now].
Annotation touched(Annotation annotation, DateTime now) => switch (annotation) {
  final InkAnnotation a => a.copyWith(modified: now),
  final TextNote a => a.copyWith(modified: now),
  final TextMarkup a => a.copyWith(modified: now),
  final ShapeAnnotation a => a.copyWith(modified: now),
  final StampAnnotation a => a.copyWith(modified: now),
  final TextBoxAnnotation a => a.copyWith(modified: now),
  final OtherAnnotation a => a,
};

/// Where a long press offers to paste ([LassoInput.pasteAt]).
typedef PasteTarget = ({int page, PdfPoint point});

enum _Drag { lasso, move, resize, rotate, tap }

/// What the lasso does on the page (FR-INK-008, `05-ux-design.md` §7,
/// "Lasso"). It selects Doxa's ink, sticky notes, stamps, text boxes and
/// shapes; text markup belongs to its text.
///
/// - A drag outside the selection draws a lasso; the ink and shapes at
///   least half inside it, and the notes whose icon's centre and the stamps'
///   and text boxes' centre is inside it, are selected, with a box around
///   them. A note keeps its size when the selection is resized or turned:
///   only its corner moves. A text box is never turned or resized: it only
///   moves.
/// - A drag inside the box moves the selection, from a corner resizes it
///   (the opposite corner stays) and from the handle above it rotates it
///   about its centre. Each drag is one undo step; meanwhile the ink moves
///   on the live layer.
/// - A tap outside the box clears the selection.
/// - A long press on an empty spot, after a copy, offers to paste there.
///
/// With the select tool, it takes the stylus to select (#280): a tap goes
/// to [onTap], which selects the annotation there (ink with [select]), and
/// a tap on nothing clears the selection; the box's handles work as with
/// the lasso, but a drag elsewhere moves the page (#424).
///
/// With any tool, or none, the box of a selection and its handles take a
/// finger, the stylus and the mouse (#234): a finger tap selects with any
/// tool, so what it selected can be edited at once.
final class LassoInput implements GrabbingInput, PanningInput {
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
  bool accepts(PointerDeviceKind kind) => switch (tools.active) {
    AnnotationTool.lasso =>
      apply() != null &&
          (kind == PointerDeviceKind.stylus || kind == PointerDeviceKind.mouse),
    // The mouse keeps panning; it selects with a click, as a finger. The
    // page moves even where nothing can be selected.
    AnnotationTool.select => kind == PointerDeviceKind.stylus,
    _ => false,
  };

  @override
  bool get panning => _drag == _Drag.tap && _moved;

  @override
  bool grabs(Offset position, PointerDeviceKind kind) {
    final current = selection.value;
    if (current == null || apply() == null) return false;
    if (kind != PointerDeviceKind.touch &&
        kind != PointerDeviceKind.stylus &&
        kind != PointerDeviceKind.mouse) {
      return false;
    }
    final layout = reader.layout;
    if (layout == null || layout.pageCount == 0) return false;
    final document = reader.toDocument(position);
    if (layout.pageAt(document) != current.page) return false;
    final user = reader.userPoint(current.page, document);
    return user != null && _handleAt(current, position, user) != null;
  }

  @override
  void letGo() {
    if (selection.value != null) clear();
  }

  @override
  void start(PageSample sample, PointerDeviceKind kind) {
    _reset();
    pasteAt.value = null;
    final layout = reader.layout;
    if (layout == null || layout.pageCount == 0) return;
    final document = reader.toDocument(sample.position);
    final page = layout.pageAt(document);
    _page = page;
    _from = sample.position;
    final point = reader.userPoint(page, document);
    if (point == null) {
      // The page has not loaded: it can only be moved.
      if (tools.active == AnnotationTool.select) _drag = _Drag.tap;
      return;
    }
    _anchor = point;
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
      final select = onTap;
      if (moved || select == null || apply() == null) return;
      unawaited(
        select(at).then((selected) {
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
    final changed = [for (final a in after) touched(a, now)];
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

  /// Selects what [lassoCanSelect] on [page] inside [path] ([_points]).
  void _select(int page, List<PdfPoint> path) {
    final chosen = [
      for (final a in reader.annotations.page(page).values)
        if (lassoCanSelect(a))
          if (_points(a) case final points?)
            if (lassoSelects(path, points)) a,
    ];
    select(page, chosen);
  }

  /// The points of [a] the lasso tests, in PDF user space of its page.
  List<PdfPoint>? _points(Annotation a) => switch (a) {
    InkAnnotation(:final strokes) => [for (final s in strokes) ...s.points],
    final TextNote note => switch (_extent(note)) {
      final r? => [PdfPoint((r.left + r.right) / 2, (r.bottom + r.top) / 2)],
      null => null,
    },
    // A stamp (FR-NOTE-006) or a text box (FR-NOTE-003), like a note, by
    // its centre.
    StampAnnotation(:final rect) || TextBoxAnnotation(:final rect) => [
      PdfPoint((rect.left + rect.right) / 2, (rect.bottom + rect.top) / 2),
    ],
    final ShapeAnnotation shape => shapeOutline(shape),
    _ => null,
  };

  /// Where [a] is on its page: a note's icon as it is on screen now (it
  /// keeps its size at every zoom), anything else its `/Rect`.
  PdfRect? _extent(Annotation a) {
    if (a is! TextNote) return a.rect;
    final box = reader.noteRect(a);
    if (box == null) return null;
    final p1 = reader.userPoint(a.pageIndex, box.topLeft);
    final p2 = reader.userPoint(a.pageIndex, box.bottomRight);
    if (p1 == null || p2 == null) return null;
    return PdfRect(
      math.min(p1.x, p2.x),
      math.min(p1.y, p2.y),
      math.max(p1.x, p2.x),
      math.max(p1.y, p2.y),
    );
  }

  /// Selects [annotations] (just pasted or changed) with a box around them.
  void select(int page, List<Annotation> annotations) {
    final extents = [for (final a in annotations) ?_extent(a)];
    if (extents.isEmpty) return _clearSelection();
    var rect = extents.first;
    for (final a in extents.skip(1)) {
      rect = PdfRect(
        math.min(rect.left, a.left),
        math.min(rect.bottom, a.bottom),
        math.max(rect.right, a.right),
        math.max(rect.top, a.top),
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

  /// Offers to paste at [position] (view coordinates), as a finger's long
  /// press does with any tool (#347).
  void offerPaste(Offset position) {
    final layout = reader.layout;
    if (tools.clipboard.isEmpty || layout == null || layout.pageCount == 0) {
      return;
    }
    final document = reader.toDocument(position);
    final page = layout.pageAt(document);
    if (!layout.pageRect(page).contains(document)) return;
    final point = reader.userPoint(page, document);
    if (point == null) return;
    clear();
    pasteAt.value = (page: page, point: point);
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
    final inside = polygonContains(current.box, user);
    // A box too small to tell its corners apart (a lone note, a dot of
    // ink) moves when pressed inside: its corners' reach would cover it.
    final smallest = math.min(
      (points[1] - points[0]).distance,
      (points[3] - points[0]).distance,
    );
    if (inside && smallest < 2 * handleReach) return _Drag.move;
    if ((lassoRotateHandle(points) - screen).distance <= handleReach) {
      return _Drag.rotate;
    }
    for (final (i, c) in points.indexed) {
      if ((c - screen).distance <= handleReach) {
        _corner = i;
        return _Drag.resize;
      }
    }
    return inside ? _Drag.move : null;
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

  static Annotation _apply(Annotation a, PdfAffine m) {
    // A rectangle or an ellipse has no angle in the PDF either (/Square,
    // /Circle), but a quarter turn swaps its sides exactly.
    final quarter = m.a.abs() < 1e-9 && m.d.abs() < 1e-9;
    if (a is ShapeAnnotation && !quarter && (m.b != 0 || m.c != 0)) {
      return a.copyWith(rect: _upright(a.rect, m));
    }
    // A stamp is never turned (FR-NOTE-006): when the selection turns, it
    // stays upright and keeps its size, and only its centre moves, as a
    // note's corner does. The box around its turned corners would grow at
    // every turn.
    if (a is StampAnnotation && (m.b != 0 || m.c != 0)) {
      return a.copyWith(rect: _upright(a.rect, m));
    }
    // A text box is never turned or resized either: transformAnnotation
    // moves its anchor and keeps its typesetting, orientation and size.
    return transformAnnotation(a, m);
  }

  /// [rect] at its size, with its centre moved by [m].
  static PdfRect _upright(PdfRect rect, PdfAffine m) {
    final r = rect.normalized();
    final centre = m.apply(
      PdfPoint((r.left + r.right) / 2, (r.bottom + r.top) / 2),
    );
    final dx = r.width / 2, dy = r.height / 2;
    return PdfRect(centre.x - dx, centre.y - dy, centre.x + dx, centre.y + dy);
  }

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
