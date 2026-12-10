// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:doxa_core/doxa_core.dart';
import 'package:flutter/gestures.dart';

import '../reader/annotation_layer.dart';
import '../reader/reader_controller.dart';
import '../reader/reader_view.dart';
import 'annotation_tools.dart';

/// Doxa's sticky note whose icon is under [position] (view coordinates),
/// the one drawn on top when icons overlap; null when there is none.
TextNote? noteAt(ReaderController reader, Offset position) {
  final layout = reader.layout;
  if (layout == null) return null;
  final point = reader.toDocument(position);
  // A fingertip lands a few pixels off: the icon reaches a little further.
  final reach = 6 / reader.zoom;
  for (final page in layout.pagesIn(reader.visibleRect)) {
    final notes = reader.drawnAnnotations(page).whereType<TextNote>();
    for (final note in notes.toList().reversed) {
      final box = reader.noteRect(note);
      if (box != null && box.inflate(reach).contains(point)) return note;
    }
  }
  return null;
}

/// Doxa's markup whose note bubble is under [position] (view coordinates,
/// FR-NOTE-002), the one drawn on top when bubbles overlap; null when there
/// is none.
TextMarkup? markupNoteAt(ReaderController reader, Offset position) {
  final layout = reader.layout;
  if (layout == null) return null;
  final point = reader.toDocument(position);
  final reach = 6 / reader.zoom;
  for (final page in layout.pagesIn(reader.visibleRect)) {
    final markups = reader
        .drawnAnnotations(page)
        .whereType<TextMarkup>()
        .where(hasMarkupNote);
    for (final markup in markups.toList().reversed) {
      final box = reader.markupNoteRect(markup);
      if (box != null && box.inflate(reach).contains(point)) return markup;
    }
  }
  return null;
}

/// The note tool (FR-NOTE-001): a tap places a sticky note in the preset's
/// colour, centred on the tap, and [onPlaced] opens its editor. A tap on a
/// note already there opens that note instead ([onNote]). A drag places
/// nothing.
///
/// It takes the stylus and the mouse. A finger tap comes through the page's
/// tap ([placeAt]), so a finger drag still scrolls (maintainer decision
/// 2026-12-09: the note tool is a finger tool too).
final class NoteInput implements PageInput {
  NoteInput({
    required this.reader,
    required this.tools,
    required this.apply,
    required this.onPlaced,
    required this.onNote,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final ReaderController reader;
  final AnnotationTools tools;

  /// Records a command, or null when the document cannot take edits.
  final Future<void> Function(AnnotationCommand)? Function() apply;

  /// Called with a note just placed, once it is recorded.
  final void Function(TextNote note) onPlaced;

  /// Called with the sticky note, or the markup whose note bubble
  /// (FR-NOTE-002), is under a tap.
  final void Function(Annotation note) onNote;
  final DateTime Function() _clock;

  Offset? _from;
  bool _moved = false;

  @override
  bool accepts(PointerDeviceKind kind) {
    if (tools.active?.kind != ToolKind.note || apply() == null) return false;
    // A finger never annotates (maintainer decision 2026-11-28).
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
    if (noteAt(reader, position) ?? markupNoteAt(reader, position)
        case final note?) {
      onNote(note);
      return;
    }
    placeAt(position);
  }

  /// Places a note centred on [position] (view coordinates); whether there
  /// was a page there to take it.
  bool placeAt(Offset position) {
    final note = _noteAt(position);
    final record = apply();
    if (note == null || record == null) return false;
    unawaited(record(AddAnnotations([note])).then((_) => onPlaced(note)));
    return true;
  }

  @override
  void cancel() {
    _from = null;
    _moved = false;
  }

  /// A note whose icon is centred on [position], on the page there; null
  /// off the pages.
  TextNote? _noteAt(Offset position) {
    final layout = reader.layout;
    final tool = tools.active;
    if (layout == null || tool == null) return null;
    final centre = reader.toDocument(position);
    final page = layout.pageAt(centre);
    if (!layout.pageRect(page).contains(centre)) return null;
    const half = noteIconSize / 2;
    final corner = reader.userPoint(
      page,
      reader.toDocument(position - const Offset(half, half)),
    );
    if (corner == null) return null;
    final preset = tools.preset(tool);
    return TextNote(
      id: DoxaMarker.newId(),
      pageIndex: page,
      at: corner,
      color: (preset?.colour ?? 0xFFFFF19B) & 0xFFFFFF,
      author: tools.author,
      modified: _clock(),
      byDoxa: true,
    );
  }
}
