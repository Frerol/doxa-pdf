// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_ink/doxa_ink.dart';
import 'package:flutter/gestures.dart';

import '../reader/reader_controller.dart';
import '../reader/reader_view.dart';
import 'annotation_at.dart'
    show arrowHeadDistance, closingSample, shapeOutlineDistance;
import 'annotation_tools.dart';
import 'markup_input.dart' show quadContains;

/// Erases Doxa annotations on the page where the gesture began
/// (FR-INK-005, FR-INK-006, FR-INK-007).
///
/// While the pen moves, nothing is erased yet: the touched annotations
/// leave the page's tiles and are drawn on the live layer instead, what
/// will go faint and what stays as usual
/// ([ReaderController.eraserPreview]), under the eraser's circle
/// ([ReaderController.eraserCursor]). When the pen lifts, the gesture is
/// recorded as one command (one undo step).
///
/// - Partial: cuts the touched strokes where the eraser passes. Shapes
///   (FR-NOTE-004) are removed whole in either mode, where the eraser meets
///   their outline: handwriting over a fill can be erased without it.
/// - Whole stroke: removes each touched stroke, so after a partial pass it
///   takes the piece that was left, not the strokes that join it in the
///   same annotation (a handwritten word is one annotation, FR-INK-011).
/// - A stroke counts as touched where the eraser meets its visible width,
///   not only its centreline, so a wide highlighter erases at its edge.
final class EraserInput implements PageInput {
  EraserInput({
    required this.reader,
    required this.tools,
    required this.apply,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final ReaderController reader;
  final AnnotationTools tools;

  /// Records a command in the annotation session, or null when the
  /// document cannot be annotated.
  final Future<void> Function(AnnotationCommand)? Function() apply;
  final DateTime Function() _clock;

  int? _page;
  ToolPreset? _preset;
  final _positions = <Offset>[];

  /// The last point (user space) erased up to, or null when the page was
  /// not ready and erasing waits for the pen to lift.
  PdfPoint? _last;

  /// The touched annotations as they were, and as they will be (null:
  /// removed), by id.
  final _original = <String, Annotation>{};
  final _working = <String, Annotation?>{};

  @override
  bool accepts(PointerDeviceKind kind) {
    final erases = switch (kind) {
      PointerDeviceKind.invertedStylus => true,
      PointerDeviceKind.stylus ||
      PointerDeviceKind.mouse => tools.active == AnnotationTool.eraser,
      _ => false,
    };
    return erases && apply() != null;
  }

  @override
  void start(PageSample sample, PointerDeviceKind kind) {
    cancel();
    if (!accepts(kind)) return;
    final layout = reader.layout;
    if (layout == null || layout.pageCount == 0) return;
    final point = reader.toDocument(sample.position);
    final page = layout.pageAt(point);
    if (!layout.pageRect(page).contains(point)) return;
    _page = page;
    _preset = tools.preset(AnnotationTool.eraser);
    _positions.add(point);
    if (reader.annotations.isLoaded(page)) {
      final user = reader.userPoint(page, point);
      if (user != null) {
        _last = user;
        _eraseTo(user);
      }
    }
  }

  @override
  void update(PageSample sample) {
    if (_page == null) return;
    final point = reader.toDocument(sample.position);
    if (_positions.last == point) return;
    _positions.add(point);
    if (_last != null) {
      final user = reader.userPoint(_page!, point);
      if (user != null) _eraseTo(user);
    }
  }

  /// Erases from [_last] to [to] in the preview.
  void _eraseTo(PdfPoint to) {
    final page = _page!, preset = _preset!;
    final from = _last!;
    _last = to;
    reader.eraserCursor.value = (
      page: page,
      centre: to,
      radius: preset.width / 2,
    );
    final before = _working.length;
    final changes = _erase(page, preset, [from, to], _working);
    if (changes.isEmpty) return;
    for (final MapEntry(key: id, value: current) in changes.entries) {
      _original.putIfAbsent(id, () => reader.annotations.page(page)[id]!);
      _working[id] = current;
    }
    // Touched annotations leave the page's tiles once, when first touched.
    if (_working.length != before) {
      reader.hideAnnotations(page, _working.keys.toSet());
    }
    reader.eraserPreview.value = (
      page: page,
      original: _original.values.toList(),
      kept: [for (final a in _working.values) ?a],
    );
  }

  @override
  void end() {
    final page = _page, preset = _preset;
    final positions = List.of(_positions);
    if (_last != null) {
      final gesture = _command(_original, _working);
      final record = apply();
      _resetGesture();
      if (gesture == null || record == null) {
        _clearPreview(page!);
      } else {
        // The preview stays until the command reaches the page, so nothing
        // blinks back in between.
        unawaited(record(gesture).whenComplete(() => _clearPreview(page!)));
      }
      return;
    }
    cancel();
    if (page == null || preset == null) return;
    // The page was not ready when the pen went down: erase it all now.
    unawaited(() async {
      await reader.pageDetails(page);
      await reader.annotations.load(page);
      final record = apply();
      if (record == null) return;
      final points = <PdfPoint>[];
      for (final position in positions) {
        final point = reader.userPoint(page, position);
        if (point == null) return;
        points.add(point);
      }
      final changes = _erase(page, preset, points, const {});
      final command = _command({
        for (final id in changes.keys) id: reader.annotations.page(page)[id]!,
      }, changes);
      if (command != null) await record(command);
    }());
  }

  @override
  void cancel() {
    final page = _page;
    _resetGesture();
    if (page != null) _clearPreview(page);
  }

  void _resetGesture() {
    _page = null;
    _preset = null;
    _last = null;
    _positions.clear();
    _original.clear();
    _working.clear();
    if (reader.eraserCursor.value != null) reader.eraserCursor.value = null;
  }

  void _clearPreview(int page) {
    if (reader.eraserPreview.value?.page == page) {
      reader.eraserPreview.value = null;
    }
    reader.hideAnnotations(page, const {});
  }

  /// The command from [original] to [working] (null: removed).
  AnnotationCommand? _command(
    Map<String, Annotation> original,
    Map<String, Annotation?> working,
  ) {
    final erasures = <StrokeErasure>[];
    final removed = <Annotation>[];
    for (final MapEntry(key: id, value: before) in original.entries) {
      switch (before) {
        case InkAnnotation():
          erasures.add(
            StrokeErasure(before: before, after: working[id] as InkAnnotation?),
          );
        default:
          removed.add(before);
      }
    }
    final commands = [
      if (erasures.isNotEmpty) EraseStrokeSegments(erasures),
      if (removed.isNotEmpty) DeleteAnnotations(removed),
    ];
    return switch (commands) {
      [] => null,
      [final command] => command,
      _ => CommandGroup(commands),
    };
  }

  /// What erasing along [points] changes on [page], starting from
  /// [working] where it has an entry and from the page otherwise: the new
  /// state of each changed annotation by id (null: removed).
  Map<String, Annotation?> _erase(
    int page,
    ToolPreset preset,
    List<PdfPoint> points,
    Map<String, Annotation?> working,
  ) {
    final radius = preset.width / 2;
    final changes = <String, Annotation?>{};
    if (radius == 0) return changes;
    final centres = _circleCentres(points, radius).toList();
    for (final stored in reader.annotations.page(page).values) {
      // Locked annotations stay (FR-ANNO-008).
      if (!stored.byDoxa || stored.isLocked) continue;
      final annotation = working.containsKey(stored.id)
          ? working[stored.id]
          : stored;
      if (annotation == null) continue;
      switch (annotation) {
        case InkAnnotation():
          final bounds = annotation.rect.inflate(radius);
          final nearby = centres.where(bounds.contains).toList();
          if (nearby.isEmpty) continue;
          final after = _eraseInk(
            annotation,
            nearby,
            radius,
            preset.eraserMode,
          );
          if (!identical(after, annotation)) changes[annotation.id] = after;
        case ShapeAnnotation():
          final bounds = annotation.rect.inflate(radius);
          if (centres
              .where(bounds.contains)
              .any((p) => shapeOutlineDistance(annotation, p) < radius)) {
            changes[annotation.id] = null;
          }
        case TextMarkup() when !preset.inkOnly:
          final bounds = annotation.rect.inflate(radius);
          final nearby = centres.where(bounds.contains).toList();
          if (nearby.isEmpty) continue;
          if (annotation.quads.any((quad) => _hitsQuad(quad, nearby, radius))) {
            changes[annotation.id] = null;
          }
        default:
          break;
      }
    }
    return changes;
  }

  /// Overlapping circles fill the gaps between pointer events, including
  /// fast drags with no sample directly over the ink.
  Iterable<PdfPoint> _circleCentres(
    List<PdfPoint> points,
    double radius,
  ) sync* {
    // Bound the sampling cost even for stored widths below the slider range.
    final spacing = math.max(0.25, radius / 2);
    yield points.first;
    for (var i = 1; i < points.length; i++) {
      final a = points[i - 1], b = points[i];
      final dx = b.x - a.x, dy = b.y - a.y;
      final steps = (math.sqrt(dx * dx + dy * dy) / spacing).ceil();
      for (var step = 1; step < steps; step++) {
        yield PdfPoint(a.x + dx * step / steps, a.y + dy * step / steps);
      }
      yield b;
    }
  }

  /// [ink] with its touched strokes cut ([EraserMode.partial]) or removed
  /// ([EraserMode.stroke]); [ink] itself when nothing is touched, null when
  /// nothing is left.
  InkAnnotation? _eraseInk(
    InkAnnotation ink,
    List<PdfPoint> centres,
    double radius,
    EraserMode mode,
  ) {
    final reach = radius + ink.width / 2;
    final remaining = <InkStroke>[];
    var changed = false;
    for (final stroke in ink.strokes) {
      final samples = [
        for (final (i, point) in stroke.points.indexed)
          InkSample(point.x, point.y, stroke.pressures?[i] ?? 0.5, 0),
        ?closingSample(ink, stroke),
      ];
      if (mode == EraserMode.stroke || ink.shape != null) {
        if (centres.any(
          (p) =>
              distanceToPolyline(p.x, p.y, samples) < reach ||
              arrowHeadDistance(ink, p) < radius,
        )) {
          changed = true;
        } else {
          remaining.add(stroke);
        }
        continue;
      }
      var pieces = [samples];
      for (final p in centres) {
        pieces = [
          for (final piece in pieces)
            if (distanceToPolyline(p.x, p.y, piece) < reach)
              ...eraseSegment(piece, p.x, p.y, reach)
            else
              piece,
        ];
        if (pieces.isEmpty) break;
      }
      if (pieces.length == 1 && identical(pieces.single, samples)) {
        remaining.add(stroke);
      } else {
        changed = true;
        remaining.addAll([
          for (final piece in pieces)
            InkStroke(
              [for (final point in piece) PdfPoint(point.x, point.y)],
              pressures: stroke.pressures == null
                  ? null
                  : [for (final point in piece) point.pressure],
            ),
        ]);
      }
    }
    if (!changed) return ink;
    if (remaining.isEmpty) return null;
    return ink.copyWith(strokes: remaining, modified: _clock());
  }

  bool _hitsQuad(PdfQuad quad, List<PdfPoint> centres, double radius) {
    final edges = [
      for (final point in [quad.p1, quad.p2, quad.p4, quad.p3, quad.p1])
        InkSample(point.x, point.y, 0.5, 0),
    ];
    return centres.any(
      (p) => quadContains(quad, p) || hitsStroke(edges, p.x, p.y, radius),
    );
  }
}
