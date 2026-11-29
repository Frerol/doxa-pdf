// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_ink/doxa_ink.dart';
import 'package:flutter/gestures.dart';

import '../reader/reader_controller.dart';
import '../reader/reader_view.dart';
import 'annotation_tools.dart';
import 'markup_input.dart' show quadContains;

/// Erases Doxa annotations on the page where the gesture began
/// (FR-INK-005, FR-INK-006, FR-INK-007).
///
/// Ink goes as the pen passes: each step is applied to what the reader
/// draws at once, and the eraser's circle follows the pen
/// ([ReaderController.eraserCursor]). When the pen lifts, those steps are
/// taken back and the whole gesture is recorded as one command, so undo,
/// the journal and saving see one change.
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

  /// The last point (user space) the live erasing reached, or null when
  /// the page was not ready and erasing waits for the pen to lift.
  PdfPoint? _last;

  /// The steps applied to the reader while erasing, in order.
  final _steps = <AnnotationCommand>[];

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
      _last = reader.userPoint(page, point);
      if (_last != null) _eraseTo(_last!);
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

  /// Erases from [_last] to [to] on the reader now.
  void _eraseTo(PdfPoint to) {
    final page = _page!, preset = _preset!;
    final from = _last!;
    reader.eraserCursor.value = (
      page: page,
      centre: to,
      radius: preset.width / 2,
    );
    final step = _command(page, preset, [from, to]);
    _last = to;
    if (step == null) return;
    reader.annotations.apply(step);
    _steps.add(step);
  }

  @override
  void end() {
    final page = _page, preset = _preset;
    final positions = List.of(_positions);
    final live = _last != null;
    final gesture = live ? _gestureCommand() : null;
    cancel();
    if (page == null || preset == null) return;
    if (live) {
      final record = apply();
      if (gesture != null && record != null) unawaited(record(gesture));
      return;
    }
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
      final command = _command(page, preset, points);
      if (command != null) await record(command);
    }());
  }

  /// The live steps as one command, from the annotations as they were to
  /// as they are now.
  AnnotationCommand? _gestureCommand() {
    if (_steps.isEmpty) return null;
    final before = <String, Annotation>{};
    void saw(Annotation? a) {
      if (a != null) before.putIfAbsent(a.id, () => a);
    }

    for (final step in _steps) {
      switch (step) {
        case EraseStrokeSegments(:final erasures):
          for (final e in erasures) {
            saw(e.before);
          }
        case DeleteAnnotations(:final annotations):
          annotations.forEach(saw);
        case CommandGroup(:final commands):
          for (final c in commands) {
            if (c case EraseStrokeSegments(:final erasures)) {
              for (final e in erasures) {
                saw(e.before);
              }
            } else if (c case DeleteAnnotations(:final annotations)) {
              annotations.forEach(saw);
            }
          }
        default:
          break;
      }
    }
    final now = reader.annotations.page(_page!);
    final erasures = [
      for (final a in before.values)
        if (a is InkAnnotation)
          StrokeErasure(before: a, after: now[a.id] as InkAnnotation?),
    ];
    final markups = [
      for (final a in before.values)
        if (a is! InkAnnotation) a,
    ];
    final commands = [
      if (erasures.isNotEmpty) EraseStrokeSegments(erasures),
      if (markups.isNotEmpty) DeleteAnnotations(markups),
    ];
    return switch (commands) {
      [] => null,
      [final command] => command,
      _ => CommandGroup(commands),
    };
  }

  @override
  void cancel() {
    // Takes back what the reader shows; the session never saw it.
    for (final step in _steps.reversed) {
      reader.annotations.apply(step.inverse());
    }
    _steps.clear();
    if (reader.eraserCursor.value != null) reader.eraserCursor.value = null;
    _page = null;
    _preset = null;
    _last = null;
    _positions.clear();
  }

  AnnotationCommand? _command(
    int page,
    ToolPreset preset,
    List<PdfPoint> points,
  ) {
    final radius = preset.width / 2;
    if (radius == 0) return null;
    final centres = _circleCentres(points, radius).toList();
    final erasures = <StrokeErasure>[];
    final markups = <TextMarkup>[];
    for (final annotation in reader.annotations.page(page).values) {
      if (!annotation.byDoxa) continue;
      final bounds = annotation.rect.inflate(radius);
      final nearby = centres.where(bounds.contains).toList();
      if (nearby.isEmpty) continue;
      switch (annotation) {
        case InkAnnotation():
          final erasure = _eraseInk(
            annotation,
            nearby,
            radius,
            preset.eraserMode,
          );
          if (erasure != null) erasures.add(erasure);
        case TextMarkup() when !preset.inkOnly:
          if (annotation.quads.any((quad) => _hitsQuad(quad, nearby, radius))) {
            markups.add(annotation);
          }
        default:
          break;
      }
    }
    final commands = [
      if (erasures.isNotEmpty) EraseStrokeSegments(erasures),
      if (markups.isNotEmpty) DeleteAnnotations(markups),
    ];
    return switch (commands) {
      [] => null,
      [final command] => command,
      _ => CommandGroup(commands),
    };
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

  StrokeErasure? _eraseInk(
    InkAnnotation ink,
    List<PdfPoint> centres,
    double radius,
    EraserMode mode,
  ) {
    final remaining = <InkStroke>[];
    var changed = false;
    for (final stroke in ink.strokes) {
      final samples = [
        for (final (i, point) in stroke.points.indexed)
          InkSample(point.x, point.y, stroke.pressures?[i] ?? 0.5, 0),
      ];
      if (mode == EraserMode.stroke) {
        if (centres.any(
          (p) => hitsStroke(
            samples,
            p.x,
            p.y,
            radius,
            strokeRadius: ink.width / 2,
          ),
        )) {
          return StrokeErasure(before: ink, after: null);
        }
        continue;
      }
      var pieces = [samples];
      for (final p in centres) {
        pieces = [
          for (final piece in pieces)
            if (distanceToPolyline(p.x, p.y, piece) < radius)
              ...eraseSegment(piece, p.x, p.y, radius)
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
    if (!changed) return null;
    return StrokeErasure(
      before: ink,
      after: remaining.isEmpty
          ? null
          : ink.copyWith(strokes: remaining, modified: _clock()),
    );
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
