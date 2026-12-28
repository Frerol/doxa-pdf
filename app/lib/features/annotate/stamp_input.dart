// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:doxa_core/doxa_core.dart';
import 'package:flutter/gestures.dart';

import '../reader/reader_controller.dart';
import '../reader/reader_view.dart';
import '../reader/stamp_painter.dart';
import 'annotation_tools.dart';

/// The side of a symbol stamp as placed, in PDF points (maintainer
/// decision 2026-12-16).
const stampSymbolSide = 24.0;

/// The height of a text stamp as placed, in PDF points; its width fits
/// its text (maintainer decision 2026-12-16).
const stampTextHeight = 20.0;

/// The stamp tool (FR-NOTE-006): a tap places the preset's stamp, centred
/// on the tap, in one undo step. The tool stays on, so several stamps go
/// down one tap each. A drag places nothing.
///
/// It takes the stylus and the mouse. A finger tap comes through the page's
/// tap ([placeAt]), so a finger drag still scrolls (maintainer decision
/// 2026-12-16, as for the note tool).
final class StampInput implements PageInput {
  StampInput({
    required this.reader,
    required this.tools,
    required this.apply,
    required this.builtInText,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final ReaderController reader;
  final AnnotationTools tools;

  /// Records a command, or null when the document cannot take edits.
  final Future<void> Function(AnnotationCommand)? Function() apply;

  /// The text of a built-in text stamp ([StampChoice.important],
  /// [StampChoice.review]) in the app's language. The stamp keeps it.
  final String Function(String key) builtInText;
  final DateTime Function() _clock;

  Offset? _from;
  bool _moved = false;

  @override
  bool accepts(PointerDeviceKind kind) {
    if (tools.active?.kind != ToolKind.stamp || apply() == null) return false;
    // A finger never annotates by itself (maintainer decision 2026-11-28).
    return kind == PointerDeviceKind.stylus || kind == PointerDeviceKind.mouse;
  }

  @override
  void start(PageSample sample, PointerDeviceKind kind) {
    _from = sample.position;
    _moved = false;
  }

  @override
  void update(PageSample sample) {
    final from = _from;
    if (from != null && (sample.position - from).distance > kTouchSlop) {
      _moved = true;
    }
  }

  @override
  void end() {
    final position = _from;
    final moved = _moved;
    cancel();
    if (position == null || moved) return;
    placeAt(position);
  }

  /// Places the preset's stamp centred on [position] (view coordinates);
  /// whether there was a page there to take it.
  bool placeAt(Offset position) {
    final stamp = _stampAt(position);
    final record = apply();
    if (stamp == null || record == null) return false;
    unawaited(record(AddAnnotations([stamp])));
    return true;
  }

  @override
  void cancel() {
    _from = null;
    _moved = false;
  }

  /// The preset's stamp centred on [position], on the page there; null off
  /// the pages.
  StampAnnotation? _stampAt(Offset position) {
    final layout = reader.layout;
    final preset = tools.preset(AnnotationTool.stamp);
    if (layout == null || preset == null) return null;
    final point = reader.toDocument(position);
    final page = layout.pageAt(point);
    if (!layout.pageRect(page).contains(point)) return null;
    final centre = reader.userPoint(page, point);
    final rotation = reader.uprightTurn(page);
    if (centre == null || rotation == null) return null;
    final symbol = StampChoice.symbolOf(preset.stamp);
    final text = symbol == null ? _textOf(preset.stamp) : null;
    if (symbol == null && text == null) return null;
    final width = symbol != null
        ? stampSymbolSide
        : stampTextWidth(text!, stampTextHeight);
    final height = symbol != null ? stampSymbolSide : stampTextHeight;
    final (across, up) = rotation.isEven ? (width, height) : (height, width);
    return StampAnnotation(
      id: DoxaMarker.newId(),
      pageIndex: page,
      rect: PdfRect(
        centre.x - across / 2,
        centre.y - up / 2,
        centre.x + across / 2,
        centre.y + up / 2,
      ),
      rotation: rotation,
      symbol: symbol,
      text: text,
      color: preset.colour & 0xFFFFFF,
      opacity: preset.opacity,
      author: tools.author,
      modified: _clock(),
      byDoxa: true,
    );
  }

  String? _textOf(String key) {
    final text = key.startsWith(DoxaMarker.stampTextPrefix)
        ? key.substring(DoxaMarker.stampTextPrefix.length)
        : builtInText(key);
    final trimmed = text.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}
