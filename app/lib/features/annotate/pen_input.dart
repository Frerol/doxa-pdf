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
import 'markup_input.dart';

/// What the pens do on the page (FR-INK-001..004, FR-INK-011,
/// `docs/plan/05-ux-design.md` §7).
///
/// - The pen and the highlighter pen draw ink. The stroke is drawn live on
///   its own layer ([ReaderController.liveStroke], ADR-0006) and becomes
///   ink when the pointer lifts.
/// - The smart pen draws the same; a stroke that runs along text becomes a
///   highlight over the words it covers instead (`snapStrokeToText`).
/// - Strokes drawn one after another with the same style join one Ink
///   annotation ([StrokeGrouper]), so a handwritten word is one annotation.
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
  }) : _clock = clock ?? DateTime.now,
       _grouper = grouper ?? StrokeGrouper();

  final ReaderController reader;
  final AnnotationTools tools;

  /// Records a command in the annotation session, or null when the
  /// document cannot be annotated (read-only, not ready).
  final Future<void> Function(AnnotationCommand)? Function() apply;
  final DateTime Function() _clock;
  final StrokeGrouper _grouper;

  AnnotationTool? _tool;
  ToolPreset? _preset;
  int? _page;
  Future<PageText?>? _text;
  final _samples = <InkSample>[];
  Duration _start = Duration.zero, _last = Duration.zero;

  /// The ink the last stroke went into, which the next one may join.
  InkAnnotation? _group;

  /// A pen with a session to record in. The stylus always draws; a finger
  /// or a mouse only with the stylus-only switch off (FR-INK-006).
  @override
  bool accepts(PointerDeviceKind kind) {
    final tool = tools.active;
    if (tool == null || tool.kind != ToolKind.pen || apply() == null) {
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
    _reset();
    final layout = reader.layout;
    final tool = tools.active;
    if (layout == null || layout.pageCount == 0 || tool == null) return;
    final point = reader.toDocument(sample.position);
    final page = layout.pageAt(point);
    if (!layout.pageRect(page).contains(point)) return;
    _tool = tool;
    _preset = tools.preset(tool);
    _page = page;
    _start = sample.time;
    if (tool == AnnotationTool.smartPen) _text = _load(page);
    _add(sample);
  }

  Future<PageText?> _load(int page) async {
    try {
      await reader.pageDetails(page);
      return await reader.engine.pageText(reader.document, page);
    } on PdfEngineException {
      // No text layer: the smart pen draws ink.
      return null;
    }
  }

  @override
  void update(PageSample sample) {
    if (_page == null) return;
    _add(sample);
  }

  @override
  void end() {
    final page = _page, tool = _tool, preset = _preset;
    final samples = List.of(_samples);
    final text = _text;
    final (start, end) = (_start, _last);
    final pressure = _hasPressure;
    _reset();
    if (page == null || tool == null || preset == null || samples.isEmpty) {
      _clearLive(null);
      return;
    }
    final live = reader.liveStroke.value;
    unawaited(() async {
      try {
        await reader.pageDetails(page);
        final stroke = _stroke(page, preset, tool, samples, pressure);
        if (stroke == null) return;
        final command = _commit(
          tool,
          preset,
          page,
          stroke,
          await text,
          start,
          end,
        );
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
    _reset();
    _clearLive(null);
  }

  void _add(PageSample sample) {
    final p = sample.position;
    final timeUs = sample.time.inMicroseconds;
    final pressure = sample.pressure ?? 0.5;
    if (_samples.isNotEmpty &&
        _samples.last.x == p.dx &&
        _samples.last.y == p.dy) {
      return;
    }
    _samples.add(InkSample(p.dx, p.dy, pressure, timeUs));
    _last = sample.time;
    _hasPressure = sample.pressure != null;
    final page = _page!, preset = _preset!, tool = _tool!;
    final stroke = _stroke(page, preset, tool, _samples, _hasPressure);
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

  /// Whether the pointer reports pressure (a stylus).
  bool _hasPressure = false;

  static InkTool _inkTool(AnnotationTool tool) =>
      tool == AnnotationTool.highlighterPen ? InkTool.highlighter : InkTool.pen;

  /// [samples] (view positions) as a stroke in PDF user space of [page]:
  /// smoothed, with pressures under the pen type, and straightened as the
  /// preset says. Null when the page is not laid out yet.
  InkStroke? _stroke(
    int page,
    ToolPreset preset,
    AnnotationTool tool,
    List<InkSample> samples,
    bool hasPressure,
  ) {
    final smoothed = preset.stabilisation == Stabilisation.off
        ? samples
        : arcSmooth(samples, preset.stabilisation.radius);
    final points = <PdfPoint>[];
    final pressures = <double>[];
    for (final s in smoothed) {
      final user = reader.userPoint(page, reader.toDocument(Offset(s.x, s.y)));
      if (user == null) return null;
      if (points.isNotEmpty && points.last == user) continue;
      points.add(user);
      pressures.add(nibPressure(preset.nib, s.pressure));
    }
    if (points.isEmpty) return null;
    // Pressure off, a finger or a mouse, or the flat highlighter tip:
    // constant width (FR-INK-002, FR-INK-004).
    final withPressure =
        preset.pressure && hasPressure && tool != AnnotationTool.highlighterPen;
    final stroke = InkStroke(
      points,
      pressures: withPressure ? pressures : null,
    );
    if (!preset.straightLine) return stroke;
    return straightLineStroke(stroke.points, pressures: stroke.pressures);
  }

  AnnotationCommand? _commit(
    AnnotationTool tool,
    ToolPreset preset,
    int page,
    InkStroke stroke,
    PageText? text,
    Duration start,
    Duration end,
  ) {
    if (tool == AnnotationTool.smartPen &&
        text != null &&
        stroke.points.length > 1) {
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
          kind: MarkupKind.highlight,
          preset: preset,
          modified: _clock(),
        );
        if (markup != null) {
          _group = null;
          _grouper.reset();
          return AddAnnotations([markup]);
        }
      }
    }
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
    _tool = null;
    _preset = null;
    _page = null;
    _text = null;
    _samples.clear();
    _hasPressure = false;
  }
}
