// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_ink/doxa_ink.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../reader/annotation_layer.dart';
import '../reader/reader_controller.dart';
import '../reader/reader_view.dart';
import 'annotation_tools.dart';
import 'shape_building.dart';

/// What the pens do on the page (FR-INK-001..004, FR-INK-011,
/// `docs/plan/05-ux-design.md` §7).
///
/// - The pen and the highlighter pen draw ink. The stroke is drawn live on
///   its own layer ([ReaderController.liveStroke], ADR-0006) and becomes
///   ink when the pointer lifts.
/// - Strokes drawn one after another with the same style join one Ink
///   annotation ([StrokeGrouper]), so a handwritten word is one annotation.
/// - The pen held still for [holdToRecognize] at the end of a stroke turns
///   it into the line, arrow, rectangle or ellipse it looks like
///   (FR-INK-010). The shape stays as it is until the pen lifts, and is
///   recorded in the stroke's place, in one undo step.
///
/// The preset decides the width, whether it follows the pressure and how
/// (the pen type), the line style, straight lines and stabilisation.
final class PenInput implements PageInput {
  PenInput({
    required this.reader,
    required this.tools,
    required this.apply,
    DateTime Function()? clock,
    StrokeGrouper? grouper,
    this.onRecognized = HapticFeedback.mediumImpact,
  }) : _clock = clock ?? DateTime.now,
       _grouper = grouper ?? StrokeGrouper();

  final ReaderController reader;
  final AnnotationTools tools;

  /// Records a command in the annotation session, or null when the
  /// document cannot be annotated (read-only, not ready).
  final Future<void> Function(AnnotationCommand)? Function() apply;
  final DateTime Function() _clock;
  final StrokeGrouper _grouper;

  /// Tells the user a stroke became a shape: a short vibration.
  final void Function() onRecognized;

  /// How long the pen rests at the end of a stroke to turn it into a shape.
  static const holdToRecognize = Duration(milliseconds: 500);

  /// How far, in logical pixels, a resting pen may tremble (about 1.3 mm):
  /// at half of it, a hand trying to hold still often did not rest.
  static const holdSlop = 8.0;

  Timer? _hold;

  /// Where and when the pen came to rest.
  Offset _restAt = Offset.zero;
  Duration _restSince = Duration.zero;

  /// The shape the stroke became.
  Annotation? _recognized;

  AnnotationTool? _tool;
  ToolPreset? _preset;
  int? _page;
  _Live? _live;
  Duration _start = Duration.zero, _last = Duration.zero;

  /// The ink the last stroke went into, which the next one may join.
  InkAnnotation? _group;

  /// A pen with a session to record in, for a stylus or a mouse
  /// (FR-INK-006).
  @override
  bool accepts(PointerDeviceKind kind) {
    final tool = _activeTool;
    if (tool.kind != ToolKind.pen || apply() == null) {
      return false;
    }
    return switch (kind) {
      PointerDeviceKind.stylus => true,
      // A finger never annotates: it scrolls, zooms and selects text
      // (maintainer decision 2026-11-28). A mouse is the pen on desktop
      // once the pen is chosen; with no tool it pans.
      PointerDeviceKind.mouse => tools.active != null,
      _ => false,
    };
  }

  @override
  void start(PageSample sample, PointerDeviceKind kind) {
    _reset();
    final layout = reader.layout;
    final tool = _activeTool;
    if (layout == null || layout.pageCount == 0) return;
    final point = reader.toDocument(sample.position);
    final page = layout.pageAt(point);
    if (!layout.pageRect(page).contains(point)) return;
    _tool = tool;
    final preset = _preset = tools.preset(tool);
    _page = page;
    _live = _Live(preset?.stabilisation.radius ?? 0);
    _start = sample.time;
    _add(sample);
  }

  @override
  void update(PageSample sample) {
    if (_page == null) return;
    _add(sample);
  }

  @override
  void end() {
    if (_recognized case final shape?) {
      _reset();
      // The next stroke starts new ink.
      _group = null;
      final record = apply();
      if (record == null) return _clearShape(shape);
      unawaited(
        record(AddAnnotations([shape])).whenComplete(() => _clearShape(shape)),
      );
      return;
    }
    // The whole stroke shows until the ink that replaces it is drawn.
    _publish();
    final page = _page, tool = _tool, preset = _preset, samples = _live;
    final (start, end) = (_start, _last);
    final pressure = _hasPressure;
    _reset();
    if (page == null || tool == null || preset == null || samples == null) {
      _clearLive(null);
      return;
    }
    final live = reader.liveStroke.value;
    unawaited(() async {
      try {
        await reader.pageDetails(page);
        final onPage = _onPage(page, samples);
        if (onPage == null) return;
        final stroke = _stroke(preset, tool, onPage, pressure);
        if (stroke == null) return;
        final command = _commit(tool, preset, page, stroke, start, end);
        final record = apply();
        if (command != null && record != null) await record(command);
      } finally {
        // The live stroke stays until the ink that replaces it is drawn.
        _clearLive(live);
      }
    }());
  }

  @override
  void cancel() {
    if (_recognized case final shape?) _clearShape(shape);
    _reset();
    _clearLive(null);
  }

  /// Lets go of the resting pen when the document closes.
  void dispose() => _hold?.cancel();

  /// Waits for the pen, now at [sample], to rest.
  void _watchHold(PageSample sample) {
    final position = sample.position;
    final resting = _hold != null && (position - _restAt).distance <= holdSlop;
    if (resting) return;
    _restAt = position;
    _restSince = sample.time;
    _hold?.cancel();
    final preset = _preset!;
    _hold =
        _tool == AnnotationTool.pen &&
            preset.recognizeShapes &&
            !preset.straightLine
        ? Timer(holdToRecognize, _recognize)
        : null;
  }

  /// Turns the stroke so far into the shape it looks like, if any.
  void _recognize() {
    final live = _live, page = _page, preset = _preset;
    if (live == null || page == null || preset == null) return;
    final onPage = _onPage(page, live);
    if (onPage == null) return;
    // The tremble of the resting pen is not part of what was drawn.
    final since = _restSince.inMicroseconds;
    final recognized = recognizeShape([
      for (final s in onPage)
        if (s.timeUs <= since) s,
    ]);
    final upright = recognized == null ? null : uprightShape(recognized);
    if (upright == null) return;
    final shape = shapeBetween(
      preset.copyWith(shape: upright.shape),
      page,
      upright.a,
      upright.b,
      id: DoxaMarker.newId(),
      author: tools.author,
      modified: _clock(),
    );
    if (shape == null) return;
    _recognized = shape;
    _cancelFrame();
    // The shape first: autosave waits while either is there.
    reader.liveShape.value = shape;
    _clearLive(null);
    onRecognized();
  }

  void _clearShape(Annotation shape) {
    if (identical(reader.liveShape.value, shape)) {
      reader.liveShape.value = null;
    }
  }

  void _add(PageSample sample) {
    if (_recognized != null) return;
    final p = sample.position;
    _watchHold(sample);
    final timeUs = sample.time.inMicroseconds;
    final pressure = sample.pressure ?? 0.5;
    final live = _live!;
    if (live.last == p) return;
    live.last = p;
    live.samples.add(InkSample(p.dx, p.dy, pressure, timeUs));
    _last = sample.time;
    _hasPressure = sample.pressure != null;
    // A stylus reports several samples per frame: the live stroke is built
    // once, for the frame that draws it.
    _frameCallback ??= SchedulerBinding.instance.scheduleFrameCallback((_) {
      _frameCallback = null;
      _publish();
    });
  }

  int? _frameCallback;

  void _cancelFrame() {
    if (_frameCallback case final id?) {
      SchedulerBinding.instance.cancelFrameCallbackWithId(id);
      _frameCallback = null;
    }
  }

  /// Shows the stroke so far as [ReaderController.liveStroke].
  void _publish() {
    _cancelFrame();
    final live = _live, page = _page, preset = _preset, tool = _tool;
    if (live == null || page == null || preset == null || tool == null) {
      return;
    }
    final onPage = _onPage(page, live);
    if (onPage == null) return;
    // Drawn as it comes, not yet thinned within [tolerance] nor rounded:
    // that is far less than a pixel, and it would cost the whole stroke
    // again on every sample (#282).
    final stroke = _shape(
      preset,
      tool,
      [for (final s in onPage) PdfPoint(s.x, s.y)],
      [for (final s in onPage) s.pressure],
      _hasPressure,
    );
    if (stroke == null) return;
    reader.liveStroke.value = LiveStroke(
      pageIndex: page,
      points: stroke.points,
      pressures: stroke.pressures,
      width: preset.width,
      tool: _inkTool(tool),
      color: preset.colour & 0xFFFFFF,
      opacity: preset.opacity,
      lineStyle: preset.lineStyle,
    );
  }

  /// The chosen tool; with none, the stylus writes with the pen (UX §7,
  /// maintainer decision 2026-12-08, #280).
  AnnotationTool get _activeTool => tools.active ?? AnnotationTool.pen;

  /// Whether the pointer reports pressure (a stylus).
  bool _hasPressure = false;

  static InkTool _inkTool(AnnotationTool tool) =>
      tool == AnnotationTool.highlighterPen ? InkTool.highlighter : InkTool.pen;

  /// How far apart, in logical pixels on screen, the samples of a stroke
  /// are kept. The stylus reports far more than a stroke needs to look the
  /// same; every sample would make the file heavy (Spike B, ADR-0006).
  static const sampleStep = 0.5;

  /// Samples that leave the stroke within this distance of a straight line
  /// between their neighbours are dropped (Douglas–Peucker), in points
  /// (0.018 mm): nearly straight runs need few samples.
  static const tolerance = 0.05;

  /// Stored coordinates are rounded to this, in points (0.0035 mm).
  static const precision = 0.01;

  /// The samples of [live] (view positions, smoothed and thinned to one
  /// per [sampleStep]) in PDF user space of [page]; each settled sample is
  /// converted once. Null when the page is not laid out yet.
  List<InkSample>? _onPage(int page, _Live live) {
    InkSample? toUser(InkSample s) {
      final user = reader.userPoint(page, reader.toDocument(Offset(s.x, s.y)));
      return user == null
          ? null
          : InkSample(user.x, user.y, s.pressure, s.timeUs);
    }

    final samples = live.samples.samples;
    final settled = live.samples.settled;
    while (live.onPage.length < settled) {
      final user = toUser(samples[live.onPage.length]);
      if (user == null) return null;
      live.onPage.add(user);
    }
    final result = [...live.onPage];
    for (final s in samples.skip(settled)) {
      final user = toUser(s);
      if (user == null) return null;
      result.add(user);
    }
    return result;
  }

  /// [onPage] as the stroke to store: simplified within [tolerance] and
  /// rounded to [precision], shaped as the preset says ([_shape]).
  InkStroke? _stroke(
    ToolPreset preset,
    AnnotationTool tool,
    List<InkSample> onPage,
    bool hasPressure,
  ) {
    double round(double v) => (v / precision).roundToDouble() * precision;
    final points = <PdfPoint>[];
    final pressures = <double>[];
    for (final s in simplify(onPage, tolerance)) {
      final user = PdfPoint(round(s.x), round(s.y));
      if (points.isNotEmpty && points.last == user) continue;
      points.add(user);
      pressures.add(s.pressure);
    }
    return _shape(preset, tool, points, pressures, hasPressure);
  }

  /// [points] with their raw [pressures] as a stroke: pressures under the
  /// pen type, and straightened as the preset says.
  InkStroke? _shape(
    ToolPreset preset,
    AnnotationTool tool,
    List<PdfPoint> points,
    List<double> pressures,
    bool hasPressure,
  ) {
    if (points.isEmpty) return null;
    // Pressure off, a finger or a mouse, or the flat highlighter tip:
    // constant width (FR-INK-002, FR-INK-004).
    final withPressure =
        preset.pressure && hasPressure && tool != AnnotationTool.highlighterPen;
    final stroke = InkStroke(
      points,
      pressures: withPressure
          ? [for (final p in pressures) nibPressure(preset.nib, p)]
          : null,
    );
    if (!preset.straightLine) return stroke;
    return straightLineStroke(stroke.points, pressures: stroke.pressures);
  }

  AnnotationCommand? _commit(
    AnnotationTool tool,
    ToolPreset preset,
    int page,
    InkStroke stroke,
    Duration start,
    Duration end,
  ) {
    final inkTool = _inkTool(tool);
    final colour = preset.colour & 0xFFFFFF;
    final joins =
        _grouper.addStroke(
          key: (
            pageIndex: page,
            tool: inkTool,
            color: colour,
            width: preset.width,
            opacity: preset.opacity,
          ),
          start: start,
          end: end < start ? start : end,
        ) ==
        StrokeGroupDecision.append;
    final group = _group;
    // Only while that ink is still as it was left: an undo, an erase or a
    // lasso edit since then starts new ink.
    if (joins &&
        group != null &&
        group.pageIndex == page &&
        group.lineStyle == preset.lineStyle &&
        reader.annotations.page(page)[group.id] == group) {
      final after = group.copyWith(
        strokes: [...group.strokes, stroke],
        modified: _clock(),
      );
      _group = after;
      return UpdateAnnotation(before: group, after: after);
    }
    final ink = InkAnnotation(
      id: DoxaMarker.newId(),
      pageIndex: page,
      strokes: [stroke],
      width: preset.width,
      tool: inkTool,
      lineStyle: preset.lineStyle,
      color: colour,
      opacity: preset.opacity,
      author: tools.author,
      modified: _clock(),
      byDoxa: true,
    );
    _group = ink;
    return AddAnnotations([ink]);
  }

  /// Clears the live stroke if it is still [stroke] (or any, for null):
  /// a new stroke may already be drawing.
  void _clearLive(LiveStroke? stroke) {
    final current = reader.liveStroke.value;
    if (current == null) return;
    if (stroke == null || identical(current, stroke)) {
      reader.liveStroke.value = null;
    }
  }

  void _reset() {
    _cancelFrame();
    _hold?.cancel();
    _hold = null;
    _recognized = null;
    _tool = null;
    _preset = null;
    _page = null;
    _live = null;
    _hasPressure = false;
  }
}

/// The stroke being drawn: its samples smoothed and thinned as they come
/// ([IncrementalStroke]), and those that have settled in PDF user space.
final class _Live {
  _Live(double radius)
    : samples = IncrementalStroke(radius: radius, step: PenInput.sampleStep);

  final IncrementalStroke samples;
  final onPage = <InkSample>[];

  /// The last view position, to skip a sample that has not moved.
  Offset? last;
}
