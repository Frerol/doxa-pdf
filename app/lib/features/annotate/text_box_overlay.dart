// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../src/icons/tabler_icons.g.dart';
import '../reader/reader_controller.dart';
import '../reader/text_box_painter.dart';
import 'annotation_lock.dart';
import 'lasso_menu.dart';
import 'markup_menu.dart';
import 'pen_keyboard.dart';
import 'text_box_editing.dart';
import 'text_box_style.dart';
import 'text_font.dart';

/// Where a text box is on the screen: its corner where the text starts, how
/// far it is turned, and logical pixels per point.
typedef _Place = ({Offset corner, double angle, double scale});

_Place? _placeOf(ReaderController reader, TextBoxAnnotation box) {
  final m = reader.userToDocument(box.pageIndex);
  if (m == null) return null;
  Offset screen(double x, double y) =>
      (Offset(m[0] * x + m[4] * y + m[12], m[1] * x + m[5] * y + m[13]) -
          reader.offset) *
      reader.zoom;
  final corner = textBoxCorner(box.rect, box.rotation);
  final turn = box.rotation * math.pi / 2;
  final at = screen(corner.x, corner.y);
  final along =
      screen(corner.x + math.cos(turn), corner.y + math.sin(turn)) - at;
  return (corner: at, angle: along.direction, scale: along.distance);
}

Rect? _screenRect(ReaderController reader, TextBoxAnnotation box) {
  final rect = reader.documentRect(box.pageIndex, box.rect);
  if (rect == null) return null;
  return Rect.fromPoints(
    (rect.topLeft - reader.offset) * reader.zoom,
    (rect.bottomRight - reader.offset) * reader.zoom,
  );
}

/// The selected text box (FR-NOTE-003): its frame, which a drag moves, the
/// handle that sets its width, its menu, and the text field while it is
/// typed in.
class TextBoxOverlay extends StatelessWidget {
  const TextBoxOverlay({
    super.key,
    required this.editing,
    this.penHandwriting = false,
  });

  final TextBoxEditing editing;

  /// Whether the pen writes into the text by hand, as in the note editor.
  final bool penHandwriting;

  static const _reach = 20.0;

  @override
  Widget build(BuildContext context) => FollowView(
    view: Listenable.merge([editing, editing.reader.repaint, editing.fonts]),
    builder: (context) {
      final box = editing.box;
      final place = box == null ? null : _placeOf(editing.reader, box);
      final rect = box == null ? null : _screenRect(editing.reader, box);
      if (box == null || place == null || rect == null) {
        return const SizedBox.shrink();
      }
      final upright = box.rotation.isEven ? box.rect : _turned(box.rect);
      final size = Size(upright.width, upright.height) * place.scale;
      return Stack(
        children: [
          Positioned(
            left: 0,
            top: 0,
            // Everything inside is laid out as the box is read; the margin
            // keeps the handle where touches still reach it.
            child: Transform(
              transform:
                  Matrix4.translationValues(place.corner.dx, place.corner.dy, 0)
                    ..rotateZ(place.angle)
                    ..translateByDouble(-_reach, -_reach, 0, 1),
              child: SizedBox(
                width: size.width + 2 * _reach,
                height: size.height + 2 * _reach,
                child: Stack(
                  children: [
                    Positioned(
                      left: _reach,
                      top: _reach,
                      width: size.width,
                      height: size.height,
                      child: _Frame(
                        editing: editing,
                        box: box,
                        scale: place.scale,
                        penHandwriting: penHandwriting,
                      ),
                    ),
                    Positioned(
                      right: 0,
                      top: size.height / 2,
                      width: 2 * _reach,
                      height: 2 * _reach,
                      child: _WidthHandle(
                        editing: editing,
                        box: box,
                        scale: place.scale,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: CustomSingleChildLayout(
              delegate: FloatingBarLayout(
                rect,
                MediaQuery.paddingOf(context),
                below: _reach,
              ),
              child: _Menu(editing: editing, box: box),
            ),
          ),
        ],
      );
    },
  );

  static PdfRect _turned(PdfRect r) => PdfRect(0, 0, r.height, r.width);
}

class _Frame extends StatefulWidget {
  const _Frame({
    required this.editing,
    required this.box,
    required this.scale,
    required this.penHandwriting,
  });

  final TextBoxEditing editing;
  final TextBoxAnnotation box;
  final double scale;
  final bool penHandwriting;

  @override
  State<_Frame> createState() => _FrameState();
}

class _FrameState extends State<_Frame> {
  /// The box when the drag that moves it began, and how far it went.
  TextBoxAnnotation? _from;

  ({Color text, Color? background}) get _colours =>
      textBoxColours(widget.box, widget.editing.reader.annotationTint);
  Offset _moved = Offset.zero;

  @override
  Widget build(BuildContext context) {
    final editing = widget.editing;
    final colour = Theme.of(context).colorScheme.primary;
    final border = DecoratedBox(
      decoration: BoxDecoration(border: Border.all(color: colour, width: 1.5)),
    );
    if (editing.typing) {
      return Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.none,
        children: [
          if (_colours.background case final background?)
            ColoredBox(color: background),
          IgnorePointer(child: border),
          _Field(
            editing: editing,
            box: widget.box,
            scale: widget.scale,
            penHandwriting: widget.penHandwriting,
          ),
        ],
      );
    }
    return GestureDetector(
      key: const ValueKey('text-box-frame'),
      behavior: HitTestBehavior.opaque,
      onTap: editing.type,
      onPanStart: (_) {
        _from = widget.box;
        _moved = Offset.zero;
      },
      onPanUpdate: (details) {
        final from = _from;
        if (from == null) return;
        _moved += details.delta / widget.scale;
        // The delta is along the text: turn it back into the page.
        final turn = from.rotation * math.pi / 2;
        final right = _moved.dx, up = -_moved.dy;
        editing.preview(
          translateAnnotation(
            from,
            right * math.cos(turn) - up * math.sin(turn),
            right * math.sin(turn) + up * math.cos(turn),
          ) as TextBoxAnnotation,
        );
      },
      onPanEnd: (_) => _drop(editing.recordDraft),
      onPanCancel: () => _drop(editing.dropDraft),
      child: border,
    );
  }

  void _drop(VoidCallback end) {
    if (_from == null) return;
    _from = null;
    end();
  }
}

/// Drags the edge the lines run to: the box gets that width and its text
/// breaks again.
class _WidthHandle extends StatefulWidget {
  const _WidthHandle({
    required this.editing,
    required this.box,
    required this.scale,
  });

  final TextBoxEditing editing;
  final TextBoxAnnotation box;
  final double scale;

  @override
  State<_WidthHandle> createState() => _WidthHandleState();
}

class _WidthHandleState extends State<_WidthHandle> {
  double? _width;

  double _widthOf(TextBoxAnnotation box) =>
      box.rotation.isEven ? box.rect.width : box.rect.height;

  void _resize(double width) {
    final editing = widget.editing, box = widget.box;
    final corner = textBoxCorner(box.rect, box.rotation);
    final room = editing.roomFrom(box.pageIndex, corner, box.rotation);
    final least = TextBoxEditing.minWidth(box.fontSize);
    final next = box.copyWith(
      boxWidth: math.max(least, math.min(width, room ?? width)),
    );
    if (editing.typing) {
      editing.restyle((_) => next);
    } else {
      editing.preview(next);
    }
  }

  void _end(VoidCallback end) {
    if (_width == null) return;
    _width = null;
    if (!widget.editing.typing) end();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    key: const ValueKey('text-box-width'),
    behavior: HitTestBehavior.opaque,
    onPanStart: (_) => _width = _widthOf(widget.box),
    onPanUpdate: (details) {
      final width = _width;
      if (width == null) return;
      _resize(_width = width + details.delta.dx / widget.scale);
    },
    onPanEnd: (_) => _end(widget.editing.recordDraft),
    onPanCancel: () => _end(widget.editing.dropDraft),
    child: Center(
      child: Container(
        width: 10,
        height: 22,
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.primary,
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: Colors.white, width: 2),
        ),
      ),
    ),
  );
}

/// The text while it is typed, with the letters, the size and the line
/// height it will have on the page.
class _Field extends StatefulWidget {
  const _Field({
    required this.editing,
    required this.box,
    required this.scale,
    required this.penHandwriting,
  });

  final TextBoxEditing editing;
  final TextBoxAnnotation box;
  final double scale;
  final bool penHandwriting;

  @override
  State<_Field> createState() => _FieldState();
}

class _FieldState extends State<_Field> {
  final _focus = FocusNode();

  /// A finger touched the field after a pen (#315).
  bool _fingerAfterPen = false;

  @override
  void initState() {
    super.initState();
    PenKeyboard.install();
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  static const _caret = 2.0;

  @override
  Widget build(BuildContext context) {
    final box = widget.box, scale = widget.scale;
    final fonts = widget.editing.fonts;
    final order = fonts.orderFor(box.fontFamily);
    final size = box.fontSize * scale;
    final family = fonts.paintFamily(order.firstOrNull ?? box.fontFamily);
    final style = TextFont.sans
        .style(
          size: size,
          colour: textBoxColours(
            box,
            widget.editing.reader.annotationTint,
          ).text,
        )
        .copyWith(
          fontFamily: family,
          fontFamilyFallback: [
            for (final other in order.skip(1)) fonts.paintFamily(other),
          ],
        );
    // The page puts the first baseline 1.1 sizes down; the strut puts it
    // where the font's own proportions say.
    final metrics = fonts.metricsOf(order.firstOrNull ?? box.fontFamily);
    final down = metrics == null
        ? 0.0
        : 1.1 - 1.4 * metrics.ascent / (metrics.ascent - metrics.descent);
    final padding = textBoxPadding * scale;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: padding,
          top: padding + down * size,
          // The field keeps room for its caret beside the text; without it
          // here, lines would break sooner than on the page.
          right: padding - _caret - 2,
          child: Listener(
            onPointerDown: (event) => _fingerAfterPen =
                event.kind == PointerDeviceKind.touch && PenKeyboard.afterPen,
            onPointerUp: (_) {
              if (!_fingerAfterPen) return;
              _fingerAfterPen = false;
              unawaited(PenKeyboard.reshow());
            },
            child: TextField(
              key: const ValueKey('text-box-field'),
              controller: widget.editing.text,
              focusNode: _focus,
              autofocus: true,
              maxLines: null,
              keyboardType: TextInputType.multiline,
              stylusHandwritingEnabled: widget.penHandwriting,
              style: style,
              strutStyle: StrutStyle(
                fontFamily: family,
                fontSize: size,
                height: 1.4,
                forceStrutHeight: true,
              ),
              cursorWidth: _caret,
              // The page does not grow with the system's text size.
              textAlignVertical: TextAlignVertical.top,
              scrollPhysics: const NeverScrollableScrollPhysics(),
              decoration: const InputDecoration.collapsed(hintText: null),
            ),
          ),
        ),
      ],
    );
  }
}

class _Menu extends StatelessWidget {
  const _Menu({required this.editing, required this.box});

  final TextBoxEditing editing;
  final TextBoxAnnotation box;

  void _lock() {
    final command = lockCommand([box], locked: true, now: DateTime.now());
    if (command != null) unawaited(editing.apply()?.call(command));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Material(
      key: const ValueKey('text-box-menu'),
      elevation: 4,
      borderRadius: BorderRadius.circular(24),
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!editing.typing)
              IconButton(
                icon: const Icon(TablerIcons.pencil),
                tooltip: l10n.textBoxEdit,
                onPressed: editing.type,
              ),
            IconButton(
              icon: const Icon(TablerIcons.palette),
              tooltip: l10n.toolStyle,
              onPressed: () =>
                  unawaited(showTextBoxStylePanel(context, editing: editing)),
            ),
            if (!editing.typing)
              IconButton(
                icon: const Icon(TablerIcons.lock),
                tooltip: l10n.annotationLock,
                onPressed: _lock,
              ),
            IconButton(
              icon: const Icon(TablerIcons.trash),
              tooltip: l10n.textBoxDelete,
              onPressed: editing.delete,
            ),
            IconButton(
              icon: Icon(editing.typing ? TablerIcons.check : TablerIcons.x),
              tooltip: editing.typing ? l10n.noteDone : l10n.selectionClose,
              onPressed: editing.finish,
            ),
          ],
        ),
      ),
    );
  }
}

/// Moves [child], the page and all over it, up while the keyboard would
/// cover the text box being typed in: a page that fits the screen has
/// nowhere to scroll.
class KeyboardLift extends StatelessWidget {
  const KeyboardLift({super.key, required this.editing, required this.child});

  final TextBoxEditing editing;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return ClipRect(
      child: LayoutBuilder(
        builder: (context, constraints) => FollowView(
          view: Listenable.merge([editing, editing.reader.repaint]),
          builder: (context) {
            final box = editing.typing && keyboard > 0 ? editing.box : null;
            final rect = box == null ? null : _screenRect(editing.reader, box);
            var up = 0.0;
            if (rect != null) {
              const gap = 16.0;
              final covered = rect.bottom + gap - _above(context, keyboard);
              // The end of a long text stays in view, else all of the box.
              up = math.max(0, covered);
            }
            return Transform.translate(offset: Offset(0, -up), child: child);
          },
        ),
      ),
    );
  }

  /// Where the keyboard starts, from the top of this widget.
  double _above(BuildContext context, double keyboard) {
    final screen = MediaQuery.sizeOf(context).height - keyboard;
    final render = context.findRenderObject();
    if (render is! RenderBox || !render.hasSize) return screen;
    return render.globalToLocal(Offset(0, screen)).dy;
  }
}
