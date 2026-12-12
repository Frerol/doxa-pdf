// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../src/icons/tabler_icons.g.dart';
import '../reader/annotation_layer.dart';
import '../reader/reader_controller.dart';
import '../settings/colour_picker.dart';
import 'annotation_lock.dart';
import 'annotation_toolbar.dart';
import 'annotation_tools.dart' show StudyColourLabels;
import 'lasso_menu.dart';
import 'markup_input.dart';
import 'preset_style_panel.dart';
import 'tool_glyph.dart';

/// Places a floating bar centred above [anchor], or below it when there is
/// no room above, kept inside the view and clear of [padding].
class FloatingBarLayout extends SingleChildLayoutDelegate {
  FloatingBarLayout(this.anchor, this.padding, {this.below = 0});
  final Rect anchor;
  final EdgeInsets padding;

  /// Extra room under [anchor], for selection handles.
  final double below;

  static const _gap = 12.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final top = padding.top + _gap;
    final bottom = size.height - padding.bottom - _gap - childSize.height;
    final above = anchor.top - _gap - childSize.height;
    final under = anchor.bottom + below + _gap;
    final y = above >= top ? above : under;
    final x = anchor.center.dx - childSize.width / 2;
    final maxX = size.width - padding.right - _gap - childSize.width;
    return Offset(
      x.clamp(padding.left + _gap, math.max(padding.left + _gap, maxX)),
      y.clamp(top, math.max(top, bottom)),
    );
  }

  @override
  bool shouldRelayout(FloatingBarLayout old) =>
      old.anchor != anchor || old.padding != padding || old.below != below;
}

String markupLabel(AppLocalizations l10n, MarkupKind kind) => switch (kind) {
  MarkupKind.highlight => l10n.markupHighlight,
  MarkupKind.underline => l10n.toolUnderline,
  MarkupKind.strikeOut => l10n.toolStrikeout,
  MarkupKind.squiggly => l10n.toolSquiggly,
};

/// The menu of a tapped markup (FR-MARK-005): change its type, write its
/// note (FR-NOTE-002), change its style (FR-MARK-008), lock it
/// (FR-ANNO-008) or delete it. A locked markup's menu offers only to
/// unlock it and to read its note. It follows the markup while the view moves
/// and closes when the markup is gone (deleted, or undone).
class MarkupMenu extends StatelessWidget {
  const MarkupMenu({
    super.key,
    required this.reader,
    required this.page,
    required this.id,
    required this.apply,
    required this.onClose,
    required this.onNote,
    this.colourLabels,
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;

  final ReaderController reader;
  final int page;
  final String id;
  final Future<void> Function(AnnotationCommand) apply;
  final VoidCallback onClose;

  /// Opens the markup's note in the note editor (FR-NOTE-002).
  final VoidCallback onNote;

  /// The names of study colours: the menu shows the markup's (FR-MARK-011).
  final StudyColourLabels? colourLabels;
  final DateTime Function() clock;

  void _lock(TextMarkup markup, {required bool locked}) {
    final command = lockCommand([markup], locked: locked, now: clock());
    if (command != null) unawaited(apply(command));
  }

  TextMarkup? get _markup => switch (reader.annotations.page(page)[id]) {
    final TextMarkup markup => markup,
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // FollowView, not a ListenableBuilder: the reader notifies while it is
    // laid out when its size changes (#304).
    final follow = FollowView(
      view: reader.repaint,
      builder: (context) {
        final markup = _markup;
        if (markup == null) return const SizedBox.shrink();
        final label = switch (markup.color) {
          final colour? => colourLabels?.of(colour),
          null => null,
        };
        final rect = reader.documentRect(page, markup.rect);
        if (rect == null) return const SizedBox.shrink();
        final screen = Rect.fromPoints(
          (rect.topLeft - reader.offset) * reader.zoom,
          (rect.bottomRight - reader.offset) * reader.zoom,
        );
        final colours = Theme.of(context).colorScheme;
        final menu = Material(
          key: const ValueKey('markup-menu'),
          elevation: 4,
          borderRadius: BorderRadius.circular(24),
          color: colours.surfaceContainerHigh,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (label != null) _ColourLabelText(label),
                ...markup.isLocked
                    ? [
                        if (hasMarkupNote(markup))
                          IconButton(
                            icon: const Icon(TablerIcons.dotsCircleHorizontal),
                            tooltip: l10n.toolNote,
                            onPressed: onNote,
                          ),
                        IconButton(
                          icon: const Icon(TablerIcons.lockOpen),
                          tooltip: l10n.annotationUnlock,
                          onPressed: () => _lock(markup, locked: false),
                        ),
                        IconButton(
                          icon: const Icon(TablerIcons.x),
                          tooltip: l10n.selectionClose,
                          onPressed: onClose,
                        ),
                      ]
                    : [
                        // An area highlight covers no words to underline.
                        for (final kind in MarkupKind.values)
                          if (!markup.area || kind == markup.kind)
                            IconButton(
                              icon: ToolGlyph(
                                tool: markupToolOf(kind),
                                colour: annotationColor(markup)
                                    .withValues(alpha: 1),
                                background: markup.kind == kind
                                    ? colours.secondaryContainer
                                    : colours.surfaceContainerHigh,
                              ),
                              tooltip: markupLabel(l10n, kind),
                              isSelected: markup.kind == kind,
                              style: IconButton.styleFrom(
                                backgroundColor: markup.kind == kind
                                    ? colours.secondaryContainer
                                    : null,
                              ),
                              onPressed: markup.kind == kind
                                  ? null
                                  : () => unawaited(
                                      apply(
                                        UpdateAnnotation(
                                          before: markup,
                                          after: markup.copyWith(kind: kind),
                                        ),
                                      ),
                                    ),
                            ),
                        const SizedBox(
                          height: 28,
                          child: VerticalDivider(width: 9),
                        ),
                        IconButton(
                          // The mark a markup with a note shows on the page.
                          icon: const Icon(TablerIcons.dotsCircleHorizontal),
                          tooltip: l10n.toolNote,
                          onPressed: onNote,
                        ),
                        IconButton(
                          icon: const Icon(TablerIcons.palette),
                          tooltip: l10n.toolStyle,
                          onPressed: () => unawaited(
                            showMarkupStylePanel(
                              context,
                              markup: () => _markup,
                              apply: apply,
                              colourLabels: colourLabels,
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(TablerIcons.lock),
                          tooltip: l10n.annotationLock,
                          onPressed: () => _lock(markup, locked: true),
                        ),
                        IconButton(
                          icon: const Icon(TablerIcons.trash),
                          tooltip: l10n.markupDelete,
                          onPressed: () {
                            onClose();
                            unawaited(apply(DeleteAnnotations([markup])));
                          },
                        ),
                        IconButton(
                          icon: const Icon(TablerIcons.x),
                          tooltip: l10n.selectionClose,
                          onPressed: onClose,
                        ),
                      ],
              ],
            ),
          ),
        );
        return CustomSingleChildLayout(
          delegate: FloatingBarLayout(screen, MediaQuery.paddingOf(context)),
          child: hasMarkupNote(markup)
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    menu,
                    const SizedBox(height: 8),
                    _NoteCard(text: markup.contents!.trim(), onTap: onNote),
                  ],
                )
              : menu,
        );
      },
    );
    final labels = colourLabels;
    if (labels == null) return follow;
    return ValueListenableBuilder(
      valueListenable: labels,
      builder: (context, _, _) => follow,
    );
  }
}

/// The label of the markup's colour at the start of its menu (FR-MARK-011).
class _ColourLabelText extends StatelessWidget {
  const _ColourLabelText(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 120),
    child: Padding(
      padding: const EdgeInsets.only(left: 12, right: 4),
      child: Text(
        label,
        key: const ValueKey('markup-colour-label'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.labelLarge,
      ),
    ),
  );
}

/// The note of a markup under its menu (FR-NOTE-002): its first lines; a
/// tap opens it in the note editor (maintainer decision 2026-12-10).
class _NoteCard extends StatelessWidget {
  const _NoteCard({required this.text, required this.onTap});

  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 360),
      child: Material(
        key: const ValueKey('markup-note-card'),
        elevation: 4,
        borderRadius: BorderRadius.circular(16),
        color: theme.colorScheme.surfaceContainerHigh,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Text(
              text,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium,
            ),
          ),
        ),
      ),
    );
  }
}

/// The style panel of one markup (FR-MARK-008): type, line style and
/// thickness (FR-MARK-014), colour and opacity.
/// Each change is one step to undo.
Future<void> showMarkupStylePanel(
  BuildContext context, {
  required TextMarkup? Function() markup,
  required Future<void> Function(AnnotationCommand) apply,
  StudyColourLabels? colourLabels,
}) {
  final panel = _MarkupStylePanel(
    markup: markup,
    apply: apply,
    colourLabels: colourLabels,
  );
  if (MediaQuery.sizeOf(context).width < compactToolbarWidth) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => SafeArea(child: panel),
    );
  }
  return showDialog<void>(
    context: context,
    builder: (context) => Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: panel,
      ),
    ),
  );
}

class _MarkupStylePanel extends StatefulWidget {
  const _MarkupStylePanel({
    required this.markup,
    required this.apply,
    this.colourLabels,
  });

  final TextMarkup? Function() markup;
  final Future<void> Function(AnnotationCommand) apply;
  final StudyColourLabels? colourLabels;

  @override
  State<_MarkupStylePanel> createState() => _MarkupStylePanelState();
}

class _MarkupStylePanelState extends State<_MarkupStylePanel> {
  // The markup as the last change left it: the session applies changes
  // asynchronously, so the panel does not wait to show them.
  TextMarkup? _current;
  double? _opacity;

  @override
  void initState() {
    super.initState();
    _current = widget.markup();
  }

  void _change(TextMarkup Function(TextMarkup) edit) {
    final before = widget.markup() ?? _current;
    if (before == null) return;
    final after = edit(before);
    if (after == before) return;
    setState(() => _current = after);
    unawaited(widget.apply(UpdateAnnotation(before: before, after: after)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final markup = _current;
    if (markup == null) return const SizedBox.shrink();
    final colour = 0xFF000000 | (markup.color ?? 0xFFD400);
    final opacity = _opacity ?? markup.opacity;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.toolStyle, style: text.titleMedium),
          const SizedBox(height: 12),
          SegmentedButton<MarkupKind>(
            showSelectedIcon: false,
            segments: [
              for (final kind in MarkupKind.values)
                ButtonSegment(
                  value: kind,
                  icon: ToolGlyph(
                    tool: markupToolOf(kind),
                    colour: Color(colour),
                  ),
                  tooltip: markupLabel(l10n, kind),
                ),
            ],
            selected: {markup.kind},
            onSelectionChanged: (kinds) =>
                _change((m) => m.copyWith(kind: kinds.single)),
          ),
          if (markup.kind.supportsLineStyle && !markup.area)
            ...markupLineControls(
              context,
              kind: markup.kind,
              lineStyle: markup.lineStyle,
              lineWeight: markup.lineWeight,
              onLineStyle: (style) =>
                  _change((m) => m.copyWith(lineStyle: style)),
              onLineWeight: (weight) =>
                  _change((m) => m.copyWith(lineWeight: weight)),
            ),
          const SizedBox(height: 16),
          Text(l10n.toolStyleColour, style: text.labelLarge),
          const SizedBox(height: 8),
          ColourSwatches(
            keyPrefix: 'markup-',
            colours: presetSwatchesFor(
              highlights: markup.kind == MarkupKind.highlight,
            ),
            selected: colour,
            labels: widget.colourLabels,
            onPick: (swatch) =>
                _change((m) => m.copyWith(color: swatch & 0xFFFFFF)),
            trailing: IconButton.filledTonal(
              icon: const Icon(TablerIcons.colorPicker),
              tooltip: l10n.toolStyleCustomColour,
              onPressed: () async {
                final picked = await showColourPicker(
                  context,
                  initial: Color(colour),
                  title: l10n.toolStyleCustomColour,
                );
                if (picked != null) {
                  _change(
                    (m) => m.copyWith(color: picked.toARGB32() & 0xFFFFFF),
                  );
                }
              },
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Text(l10n.toolStyleOpacity, style: text.labelLarge),
              ),
              Text('${(opacity * 100).round()} %'),
            ],
          ),
          Slider(
            value: opacity.clamp(0.1, 1),
            min: 0.1,
            divisions: 18,
            onChanged: (value) => setState(() => _opacity = value),
            // One undo step per slide.
            onChangeEnd: (value) {
              _opacity = null;
              _change((m) => m.copyWith(opacity: value));
            },
          ),
        ],
      ),
    );
  }
}
