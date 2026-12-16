// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:doxa_core/doxa_core.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../src/icons/tabler_icons.g.dart';
import '../reader/reader_controller.dart';
import 'annotation_lock.dart';
import 'annotation_toolbar.dart';
import 'annotation_tools.dart' show StudyColourLabels;
import 'lasso_menu.dart';
import 'markup_menu.dart';
import 'pen_keyboard.dart';
import 'preset_style_panel.dart';

/// The editor of a sticky note (FR-NOTE-001) or of a markup's note
/// (FR-NOTE-002): a card next to its icon on tablets, at the bottom on
/// phones (docs/plan/05-ux-design.md §7). The text is written to the
/// annotation's `/Contents` as one step to undo when the editor closes; it
/// closes by itself when the annotation is gone (deleted, undone).
///
/// A sticky note's colour is picked here; a markup keeps its colour in its
/// own menu, and deleting its note leaves the markup. A locked note, or
/// the note of a locked markup, is read only, and the editor offers to
/// unlock it; a sticky note is also locked here (FR-ANNO-008).
class NoteEditor extends StatefulWidget {
  const NoteEditor({
    super.key,
    required this.reader,
    required this.page,
    required this.id,
    required this.apply,
    required this.onClose,
    this.colourLabels,
    this.penHandwriting = false,
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;

  final ReaderController reader;
  final int page;
  final String id;
  final Future<void> Function(AnnotationCommand) apply;
  final VoidCallback onClose;

  /// The names of study colours, under the note's swatches (FR-MARK-011).
  final StudyColourLabels? colourLabels;

  /// Whether the pen writes by hand into the text (#315). Off, the pen never
  /// writes in it, and after a pen touch the field says to tap with a
  /// finger, which brings the keyboard.
  final bool penHandwriting;
  final DateTime Function() clock;

  @override
  State<NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends State<NoteEditor> {
  late final _text = TextEditingController(text: _note?.contents ?? '');
  bool _closed = false;

  /// The note's text when the field last took it.
  late String? _seen = _note?.contents;
  bool _syncing = false;

  /// A finger touched the field after a pen (#315).
  bool _fingerAfterPen = false;

  @override
  void initState() {
    super.initState();
    PenKeyboard.install();
    widget.reader.repaint.addListener(_noteChanged);
  }

  /// After an undo or redo changed the note under the editor, shows its
  /// text, or the field would keep stale text and Done would write it back
  /// (#316). A note locked meanwhile drops what was typed, which it can no
  /// longer take. Checked after the frame: the reader can notify while it
  /// is laid out, when the field may not rebuild.
  void _noteChanged() {
    if (_syncing) return;
    _syncing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncing = false;
      final note = _note;
      if (!mounted || _closed || note == null) return;
      final contents = note.contents;
      final stale =
          contents != _seen ||
          (note.isLocked && _text.text != (contents ?? ''));
      _seen = contents;
      if (stale && _text.text != (contents ?? '')) {
        _text.text = contents ?? '';
      }
    });
  }

  /// The sticky note or markup the note belongs to.
  Annotation? get _note =>
      switch (widget.reader.annotations.page(widget.page)[widget.id]) {
        final TextNote note => note,
        final TextMarkup markup => markup,
        _ => null,
      };

  static Annotation _withContents(Annotation a, String text, DateTime when) =>
      switch (a) {
        final TextNote note => note.copyWith(contents: text, modified: when),
        final TextMarkup markup => markup.copyWith(
          contents: text,
          modified: when,
        ),
        _ => a,
      };

  @override
  void dispose() {
    widget.reader.repaint.removeListener(_noteChanged);
    _commit();
    _text.dispose();
    super.dispose();
  }

  /// Writes the text to the note when it changed.
  void _commit() {
    if (_closed) return;
    _closed = true;
    final note = _note;
    if (note == null || note.isLocked) return;
    if (_text.text == (note.contents ?? '')) return;
    unawaited(
      widget.apply(
        UpdateAnnotation(
          before: note,
          after: _withContents(note, _text.text, widget.clock()),
        ),
      ),
    );
  }

  void _close() {
    _commit();
    widget.onClose();
  }

  /// Gives the note [colour] (ARGB), one step to undo.
  void _recolour(TextNote note, int colour) {
    final rgb = colour & 0xFFFFFF;
    if (note.color == rgb) return;
    unawaited(
      widget.apply(
        UpdateAnnotation(
          before: note,
          after: note.copyWith(color: rgb, modified: widget.clock()),
        ),
      ),
    );
  }

  /// Locks or unlocks [note], one step to undo. Text typed so far is
  /// written first, as locking makes the note read only.
  void _setLocked(Annotation note, {required bool locked}) {
    var current = note;
    if (locked && _text.text != (note.contents ?? '')) {
      current = _withContents(note, _text.text, widget.clock());
      unawaited(widget.apply(UpdateAnnotation(before: note, after: current)));
    }
    final command = lockCommand([current], locked: locked, now: widget.clock());
    if (command != null) unawaited(widget.apply(command));
  }

  /// Deletes a sticky note; on a markup, deletes only its note.
  void _delete(Annotation note) {
    _closed = true;
    widget.onClose();
    final command = switch (note) {
      TextMarkup(contents: final text) when (text ?? '').isEmpty => null,
      TextMarkup() => UpdateAnnotation(
        before: note,
        after: _withContents(note, '', widget.clock()),
      ),
      _ => DeleteAnnotations([note]),
    };
    if (command != null) unawaited(widget.apply(command));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final reader = widget.reader;
    // FollowView, not a ListenableBuilder: the reader notifies while it
    // is laid out when the keyboard resizes it, and a rebuild then would
    // leave the editor stuck on screen.
    return FollowView(
      view: reader.repaint,
      builder: (context) {
        final note = _note;
        final box = switch (note) {
          final TextNote note => reader.noteRect(note),
          final TextMarkup markup => reader.markupNoteRect(markup),
          _ => null,
        };
        if (note == null || box == null) return const SizedBox.shrink();
        final colours = Theme.of(context).colorScheme;
        final card = Material(
          key: const ValueKey('note-editor'),
          elevation: 4,
          borderRadius: BorderRadius.circular(16),
          color: colours.surfaceContainerHigh,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Listener(
                    // After a pen, the keyboard app keeps its pen mode and
                    // shows no keyboard; a finger brings it back (#315).
                    onPointerDown: (event) => _fingerAfterPen =
                        event.kind == PointerDeviceKind.touch &&
                        PenKeyboard.afterPen,
                    onPointerUp: (_) {
                      if (!_fingerAfterPen || note.isLocked) return;
                      _fingerAfterPen = false;
                      unawaited(PenKeyboard.reshow());
                    },
                    child: ValueListenableBuilder(
                      valueListenable: PenKeyboard.lastUp,
                      builder: (context, _, _) => TextField(
                        key: const ValueKey('note-text'),
                        controller: _text,
                        readOnly: note.isLocked,
                        autofocus:
                            !note.isLocked && (note.contents ?? '').isEmpty,
                        minLines: 3,
                        maxLines: 8,
                        keyboardType: TextInputType.multiline,
                        stylusHandwritingEnabled: widget.penHandwriting,
                        decoration: InputDecoration(
                          // After a pen touch the placeholder says how to
                          // get the keyboard (#315).
                          hintText:
                              !widget.penHandwriting &&
                                  !note.isLocked &&
                                  PenKeyboard.afterPen
                              ? l10n.noteTapToType
                              : l10n.noteHint,
                          border: InputBorder.none,
                        ),
                      ),
                    ),
                  ),
                  if (note is TextNote && !note.isLocked)
                    Padding(
                      padding: const EdgeInsets.only(right: 8, bottom: 8),
                      child: ColourSwatches(
                        colours: presetSwatchesFor(highlights: true),
                        selected: 0xFF000000 | (note.color ?? 0),
                        onPick: (colour) => _recolour(note, colour),
                        labels: widget.colourLabels,
                      ),
                    ),
                  Row(
                    children: [
                      if (note.isLocked)
                        IconButton(
                          icon: const Icon(TablerIcons.lockOpen),
                          tooltip: l10n.annotationUnlock,
                          onPressed: () => _setLocked(note, locked: false),
                        )
                      else ...[
                        // A markup is locked from its own menu.
                        if (note is TextNote)
                          IconButton(
                            icon: const Icon(TablerIcons.lock),
                            tooltip: l10n.annotationLock,
                            onPressed: () => _setLocked(note, locked: true),
                          ),
                        IconButton(
                          icon: const Icon(TablerIcons.trash),
                          tooltip: l10n.noteDelete,
                          onPressed: () => _delete(note),
                        ),
                      ],
                      const Spacer(),
                      TextButton(onPressed: _close, child: Text(l10n.noteDone)),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
        final padding = MediaQuery.paddingOf(context);
        // The reader does not shrink for the keyboard, which covers its
        // bottom (#337): the editor keeps clear of it.
        final keyboard = MediaQuery.viewInsetsOf(context).bottom;
        final bottom = keyboard > padding.bottom ? keyboard : padding.bottom;
        if (MediaQuery.sizeOf(context).width < compactToolbarWidth) {
          return Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: EdgeInsets.fromLTRB(8, 0, 8, 8 + bottom),
              child: card,
            ),
          );
        }
        final screen = Rect.fromPoints(
          (box.topLeft - reader.offset) * reader.zoom,
          (box.bottomRight - reader.offset) * reader.zoom,
        );
        return CustomSingleChildLayout(
          delegate: FloatingBarLayout(screen, padding.copyWith(bottom: bottom)),
          child: SizedBox(width: 360, child: card),
        );
      },
    );
  }
}
