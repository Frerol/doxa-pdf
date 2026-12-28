// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';
import 'package:flutter/widgets.dart';

import '../reader/reader_controller.dart';
import 'annotation_tools.dart';
import 'text_box_fonts.dart';

/// The corner of a text box where its text starts, in PDF user space: it
/// stays put while the box grows (the engine keeps the same one).
PdfPoint textBoxCorner(PdfRect rect, int rotation) {
  final r = rect.normalized();
  return switch (rotation) {
    1 => PdfPoint(r.left, r.bottom),
    2 => PdfPoint(r.right, r.bottom),
    3 => PdfPoint(r.right, r.top),
    _ => PdfPoint(r.left, r.top),
  };
}

/// The rectangle of a text box of [width] by [height], as it is read, whose
/// text starts at [corner].
PdfRect textBoxRect(
  PdfPoint corner,
  int rotation,
  double width,
  double height,
) {
  final PdfPoint(:x, :y) = corner;
  return switch (rotation) {
    1 => PdfRect(x, y, x + height, y + width),
    2 => PdfRect(x - width, y, x, y + height),
    3 => PdfRect(x - height, y - width, x, y),
    _ => PdfRect(x, y - height, x + width, y),
  };
}

/// The text box selected on the page, and what is being changed in it
/// (FR-NOTE-003): a tap selects a box, a second one opens the keyboard. All
/// that is typed at once is one step to undo.
final class TextBoxEditing extends ChangeNotifier {
  TextBoxEditing({
    required this.reader,
    required this.tools,
    required this.apply,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    text.addListener(_typed);
    reader.repaint.addListener(_pageChanged);
  }

  final ReaderController reader;
  final AnnotationTools tools;

  /// Records a command, or null when the document cannot take edits.
  final Future<void> Function(AnnotationCommand)? Function() apply;
  final DateTime Function() _clock;

  /// What the keyboard writes, while [typing].
  final text = TextEditingController();

  TextBoxFonts get fonts => tools.fonts;

  ({int page, String id})? _selected;
  TextBoxAnnotation? _draft;
  bool _typing = false;

  /// Whether the box is not on the page yet.
  bool _isNew = false;

  bool get typing => _typing;

  /// The selected box as it looks now, with what is not recorded yet; null
  /// when none is selected, or it is gone.
  TextBoxAnnotation? get box => _draft ?? _stored;

  TextBoxAnnotation? get _stored => switch (_selected) {
    null => null,
    (:final page, :final id) => switch (reader.annotations.page(page)[id]) {
      final TextBoxAnnotation box when !box.isLocked => box,
      _ => null,
    },
  };

  /// Selects [box], which is on the page.
  void select(TextBoxAnnotation box) {
    finish();
    _selected = (page: box.pageIndex, id: box.id);
    notifyListeners();
  }

  /// Starts a box of the tool's preset whose text starts at [corner], and
  /// opens the keyboard. It is recorded once it has text.
  void create(int page, PdfPoint corner, {int rotation = 0, double? width}) {
    finish();
    final preset = tools.preset(AnnotationTool.textBox)!;
    final box = TextBoxAnnotation(
      id: DoxaMarker.newId(),
      pageIndex: page,
      rect: PdfRect(corner.x, corner.y, corner.x, corner.y),
      text: '',
      fontFamily: preset.font,
      fallbackFonts: [
        for (final family in fonts.orderFor(preset.font))
          if (family != preset.font) family,
      ],
      fontSize: preset.fontSize,
      color: preset.colour & 0xFFFFFF,
      opacity: preset.opacity,
      backgroundColor: switch (preset.fill) {
        final fill? => fill & 0xFFFFFF,
        null => null,
      },
      boxWidth: width,
      rotation: rotation,
      author: tools.author,
    );
    _selected = (page: page, id: box.id);
    _isNew = true;
    _startTyping(box);
  }

  /// Opens the keyboard on the selected box.
  void type() {
    final box = this.box;
    if (box != null && !_typing) _startTyping(box);
  }

  void _startTyping(TextBoxAnnotation box) {
    _draft = fitted(box);
    _typing = true;
    text.value = TextEditingValue(
      text: box.text,
      selection: TextSelection.collapsed(offset: box.text.length),
    );
    // The field shows the text instead of the page.
    reader.hideAnnotations(box.pageIndex, {box.id});
    notifyListeners();
  }

  void _typed() {
    final draft = _draft;
    if (!_typing || draft == null || draft.text == text.text) return;
    _draft = fitted(draft.copyWith(text: text.text));
    notifyListeners();
  }

  /// Shows [box], the selected one while a drag changes it, without
  /// recording it; [recordDraft] or [dropDraft] ends the drag.
  void preview(TextBoxAnnotation box) {
    _draft = fitted(box);
    reader
      ..hideAnnotations(box.pageIndex, {box.id})
      ..liveShape.value = _draft;
    notifyListeners();
  }

  void dropDraft() {
    if (_typing) return;
    _draft = null;
    _showPage();
    notifyListeners();
  }

  void recordDraft() {
    final draft = _draft;
    if (_typing || draft == null) return;
    final command = _commandFor(draft);
    dropDraft();
    _send(command);
  }

  /// Gives the selected box another style: recorded at once, or with the
  /// text while [typing].
  void restyle(TextBoxAnnotation Function(TextBoxAnnotation) edit) {
    final box = this.box;
    if (box == null) return;
    final after = fitted(edit(box));
    if (_typing) {
      _draft = after;
    } else {
      _send(_commandFor(after));
    }
    notifyListeners();
  }

  /// Records what was typed, if anything changed, and lets the box go. A
  /// box left without text is not kept.
  void finish() {
    if (_selected == null) return;
    final command = _take();
    _showPage();
    _send(command);
  }

  /// Lets the box go and gives the command that keeps what was typed, for a
  /// caller that must record it later.
  AnnotationCommand? take() {
    final command = _take();
    _showPage();
    return command;
  }

  AnnotationCommand? _take() {
    if (_selected == null) return null;
    final command = _typing ? _commandFor(_draft!) : null;
    _letGo();
    return apply() == null ? null : command;
  }

  void delete() {
    final stored = _stored;
    _letGo();
    if (stored != null) unawaited(apply()?.call(DeleteAnnotations([stored])));
    _showPage();
  }

  AnnotationCommand? _commandFor(TextBoxAnnotation after) {
    final blank = after.text.trim().isEmpty;
    if (_isNew) {
      return blank
          ? null
          : AddAnnotations([after.copyWith(modified: _clock())]);
    }
    final before = _stored;
    if (before == null) return null;
    if (blank) return DeleteAnnotations([before]);
    if (after.sameAppearance(before) &&
        textBoxCorner(after.rect, after.rotation) ==
            textBoxCorner(before.rect, before.rotation)) {
      return null;
    }
    return UpdateAnnotation(
      before: before,
      after: after.copyWith(modified: _clock()),
    );
  }

  void _send(AnnotationCommand? command) {
    final record = apply();
    if (command == null || record == null) return;
    final recorded = record(command);
    final after = switch (command) {
      AddAnnotations(:final annotations) => annotations.single,
      UpdateAnnotation(:final after) => after,
      _ => null,
    };
    if (after is! TextBoxAnnotation) return unawaited(recorded);
    final (page, id) = (after.pageIndex, after.id);
    if (reader.annotations.page(page)[id] == after) return unawaited(recorded);
    // A save is running and the page gets the change after it: until then
    // the box shows as it was left.
    reader
      ..hideAnnotations(page, {id})
      ..liveShape.value = after;
    _hiddenPage = page;
    unawaited(
      recorded.whenComplete(() {
        if (!_disposed && _draft == null) _showPage();
      }),
    );
  }

  void _letGo() {
    _selected = null;
    _draft = null;
    _typing = _isNew = false;
    notifyListeners();
  }

  int? _hiddenPage;

  void _showPage() {
    reader.liveShape.value = null;
    if (_hiddenPage case final page?) reader.hideAnnotations(page, const {});
    _hiddenPage = null;
  }

  @override
  void notifyListeners() {
    if (_draft != null) _hiddenPage = _draft!.pageIndex;
    super.notifyListeners();
  }

  bool _checking = false;

  /// Lets go a box that an undo took away or a lock closed. After the
  /// frame: the reader can notify while it is laid out.
  void _pageChanged() {
    if (_selected == null || box != null || _checking) return;
    _checking = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checking = false;
      if (!_disposed && _selected != null && box == null) _letGo();
    });
  }

  /// [box] with the rectangle its text needs. A box without a chosen width
  /// gets one when its text reaches the edge of the page.
  TextBoxAnnotation fitted(TextBoxAnnotation box) {
    var sized = box;
    var layout = fonts.layout(sized);
    if (layout == null) return box;
    final corner = textBoxCorner(box.rect, box.rotation);
    final room = roomFrom(box.pageIndex, corner, box.rotation);
    if (sized.boxWidth == null && room != null && layout.width > room) {
      sized = sized.copyWith(
        boxWidth: math.max(room, minWidth(sized.fontSize)),
      );
      layout = fonts.layout(sized)!;
    }
    return sized.copyWith(
      rect: textBoxRect(corner, box.rotation, layout.width, layout.height),
    );
  }

  /// The narrowest a box is made: room for about two letters.
  static double minWidth(double fontSize) => 2 * fontSize + 2 * textBoxPadding;

  /// How far text from [corner] can run before the edge of [page], in points;
  /// null until the page's details have loaded.
  double? roomFrom(int page, PdfPoint corner, int rotation) {
    final layout = reader.layout;
    if (layout == null || page >= layout.pageCount) return null;
    final rect = layout.pageRect(page);
    final a = reader.userPoint(page, rect.topLeft);
    final b = reader.userPoint(page, rect.bottomRight);
    if (a == null || b == null) return null;
    final sheet = PdfRect(a.x, a.y, b.x, b.y).normalized();
    return switch (rotation) {
      1 => sheet.top - corner.y,
      2 => corner.x - sheet.left,
      3 => corner.y - sheet.bottom,
      _ => sheet.right - corner.x,
    };
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    reader.repaint.removeListener(_pageChanged);
    text.dispose();
    super.dispose();
  }
}
